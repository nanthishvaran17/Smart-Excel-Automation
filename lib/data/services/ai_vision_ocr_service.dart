import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import 'auth_security_service.dart';
import 'ocr_service.dart';
import 'table_detector_service.dart';

class AiVisionException implements Exception {
  final String message;
  final bool missingApiKey;

  const AiVisionException(this.message, {this.missingApiKey = false});

  @override
  String toString() => message;
}

class AiQuotaStatus {
  final int dailyLimit;
  final int usedToday;
  final String dateKey;
  final bool isProUnlocked;

  const AiQuotaStatus({
    this.dailyLimit = 10,
    this.usedToday = 0,
    required this.dateKey,
    this.isProUnlocked = false,
  });

  int get remainingFree =>
      isProUnlocked ? 999 : (dailyLimit - usedToday).clamp(0, dailyLimit);

  bool get canUseManagedAi => isProUnlocked || usedToday < dailyLimit;

  Map<String, dynamic> toJson() => {
        'dailyLimit': dailyLimit,
        'usedToday': usedToday,
        'dateKey': dateKey,
        'isProUnlocked': isProUnlocked,
      };

  factory AiQuotaStatus.fromJson(Map<String, dynamic> json, String todayKey) {
    final storedDate = json['dateKey'] as String? ?? '';
    final sameDay = storedDate == todayKey;
    return AiQuotaStatus(
      dailyLimit: (json['dailyLimit'] as num?)?.toInt() ?? 10,
      usedToday: sameDay ? ((json['usedToday'] as num?)?.toInt() ?? 0) : 0,
      dateKey: todayKey,
      isProUnlocked: json['isProUnlocked'] as bool? ?? false,
    );
  }
}

/// Cloud AI Vision OCR & Smart Column/Relation Predictor supporting:
/// 1. Zero-config Managed Cloud AI Proxy (`AI_PROXY_URL`, with 10 free scans/day)
/// 2. User BYOK Gemini (`x-goog-api-key` header) or OpenAI (`gpt-4o-mini`)
/// for handwritten Tamil, multilingual text, phone numbers, receipts & tables.
class AiVisionOcrService {
  static const String _envGeminiKey = String.fromEnvironment(
    'GEMINI_API_KEY',
    defaultValue: '',
  );
  static const String _envManagedProxyUrl = String.fromEnvironment(
    'AI_PROXY_URL',
    defaultValue: '',
  );

  final AuthSecurityService _security;
  final HttpClient Function() _httpClientFactory;
  final Uri? _geminiBaseUriOverride;
  final Uri? _managedProxyUriOverride;

  AiVisionOcrService(
    this._security, {
    HttpClient Function()? httpClientFactory,
    Uri? geminiBaseUriOverride,
    Uri? managedProxyUriOverride,
  })  : _httpClientFactory = httpClientFactory ?? HttpClient.new,
        _geminiBaseUriOverride = geminiBaseUriOverride,
        _managedProxyUriOverride = managedProxyUriOverride;

  Uri? get managedProxyUri {
    if (_managedProxyUriOverride != null) return _managedProxyUriOverride;
    if (_envManagedProxyUrl.trim().isNotEmpty) {
      return Uri.tryParse(_envManagedProxyUrl.trim());
    }
    return null;
  }

  Future<String?> readConfiguredApiKey() async {
    final stored = await _security.readAiApiKey();
    if (stored != null && stored.trim().isNotEmpty) return stored.trim();
    if (_envGeminiKey.trim().isNotEmpty) return _envGeminiKey.trim();
    return null;
  }

  Future<bool> hasConfiguredApiKey() async {
    final key = await readConfiguredApiKey();
    if (key != null && key.isNotEmpty) return true;
    return managedProxyUri != null;
  }

  Future<void> saveApiKey(String key) => _security.saveAiApiKey(key);

  Future<void> clearApiKey() => _security.clearAiApiKey();

  String _todayKey() {
    final now = DateTime.now();
    return '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
  }

  Future<AiQuotaStatus> getQuotaStatus() async {
    final today = _todayKey();
    final raw = await _security.readAiQuotaJson();
    if (raw == null || raw.isEmpty) {
      return AiQuotaStatus(dateKey: today);
    }
    try {
      return AiQuotaStatus.fromJson(
        jsonDecode(raw) as Map<String, dynamic>,
        today,
      );
    } catch (_) {
      return AiQuotaStatus(dateKey: today);
    }
  }

  Future<void> _consumeManagedQuota() async {
    final cur = await getQuotaStatus();
    final updated = AiQuotaStatus(
      dailyLimit: cur.dailyLimit,
      usedToday: cur.usedToday + 1,
      dateKey: cur.dateKey,
      isProUnlocked: cur.isProUnlocked,
    );
    await _security.saveAiQuotaJson(jsonEncode(updated.toJson()));
  }

  /// Compresses image cleanly inside a background isolate only when oversized or rotated.
  static Uint8List _prepareImagePayloadSync(Uint8List sourceBytes) {
    final hdr = OcrService.readImageHeaderFast(sourceBytes);
    if (hdr != null &&
        hdr.isJpeg &&
        hdr.orientation <= 1 &&
        hdr.width <= 1600 &&
        hdr.height <= 1600 &&
        sourceBytes.length <= 900 * 1024) {
      return sourceBytes;
    }
    try {
      final decoded = img.decodeImage(sourceBytes);
      if (decoded == null) return sourceBytes;
      final upright = decoded.exif.imageIfd.hasOrientation &&
              decoded.exif.imageIfd.orientation != 1
          ? img.bakeOrientation(decoded)
          : decoded;
      const maxDim = 1600;
      final resized = (upright.width > maxDim || upright.height > maxDim)
          ? (upright.width >= upright.height
              ? img.copyResize(upright, width: maxDim)
              : img.copyResize(upright, height: maxDim))
          : upright;
      return Uint8List.fromList(img.encodeJpg(resized, quality: 84));
    } catch (_) {
      return sourceBytes;
    }
  }

  Future<Uint8List> _prepareImagePayload(Uint8List sourceBytes) {
    if (sourceBytes.length < 4096) {
      return Future.value(_prepareImagePayloadSync(sourceBytes));
    }
    return Isolate.run(() => _prepareImagePayloadSync(sourceBytes));
  }

  /// Extracts clean table rows + AI-predicted column headers & relations.
  Future<DetectedTableGrid> extractStructuredTableWithAi({
    required Uint8List imageBytes,
    String? overrideApiKey,
    String? hintContext,
  }) async {
    final apiKey = (overrideApiKey ?? await readConfiguredApiKey())?.trim();
    final proxy = managedProxyUri;

    if ((apiKey == null || apiKey.isEmpty) && proxy == null) {
      throw const AiVisionException(
        'Configure a Gemini or OpenAI API key in Settings, or deploy your Managed AI Proxy URL.',
        missingApiKey: true,
      );
    }

    final jpegBytes = await _prepareImagePayload(imageBytes);
    final b64 = base64Encode(jpegBytes);
    final prompt = _buildStructuredExtractionPrompt(hintContext: hintContext);

    late final String rawJson;
    if (apiKey != null && apiKey.isNotEmpty) {
      if (apiKey.startsWith('sk-ant-')) {
        throw const AiVisionException(
          'Anthropic keys are not supported directly; use Gemini or OpenAI key.',
        );
      }
      rawJson = apiKey.startsWith('sk-')
          ? await _callOpenAiVision(apiKey: apiKey, base64Jpeg: b64, prompt: prompt)
          : await _callGeminiVision(apiKey: apiKey, base64Jpeg: b64, prompt: prompt);
    } else {
      final quota = await getQuotaStatus();
      if (!quota.canUseManagedAi) {
        throw const AiVisionException(
          'Daily free Cloud AI limit (10/day) reached. Add your own Gemini key or upgrade to Pro.',
          missingApiKey: true,
        );
      }
      rawJson = await _callManagedProxyVision(
        proxyUri: proxy!,
        base64Jpeg: b64,
        prompt: prompt,
        hintContext: hintContext,
      );
      await _consumeManagedQuota();
    }

    final parsed = parseStructuredTableJson(rawJson);
    if (parsed == null || parsed.cells.isEmpty) {
      throw const AiVisionException(
        'AI Vision could not read clear rows from this image. Try closer framing or brighter light.',
      );
    }
    return TableDetectorService.predictSemanticHeadersAndRelations(parsed);
  }

  /// Converts an AI-extracted [DetectedTableGrid] into an [OcrRecognitionResult]
  /// when scanning in Form / Document / Quick Cell mode.
  static OcrRecognitionResult gridToOcrResult(DetectedTableGrid grid) {
    final headers = grid.detectedHeaders;
    final lines = <String>[];
    final kv = <String, String>{};

    for (var r = 0; r < grid.cells.length; r++) {
      final row = grid.cells[r];
      final nonEmpty = row.where((c) => c.trim().isNotEmpty).toList();
      if (nonEmpty.isEmpty) continue;
      lines.add(nonEmpty.join(' | '));
      if (r == 0) {
        for (var c = 0; c < row.length; c++) {
          final v = row[c].trim();
          if (v.isEmpty) continue;
          final h = (c < headers.length && headers[c].trim().isNotEmpty)
              ? headers[c].trim()
              : 'Field ${c + 1}';
          kv[h] = v;
        }
      } else if (row.length == 2 &&
          row[0].trim().isNotEmpty &&
          row[1].trim().isNotEmpty &&
          !kv.containsKey(row[0].trim())) {
        kv[row[0].trim()] = row[1].trim();
      }
    }

    final firstRow = grid.cells.isNotEmpty ? grid.cells.first : const <String>[];
    final nonEmptyFirst = firstRow.where((c) => c.trim().isNotEmpty).toList();
    final primaryValue = nonEmptyFirst.firstWhere(
      (c) => RegExp(r'\d').hasMatch(c),
      orElse: () =>
          nonEmptyFirst.isNotEmpty ? nonEmptyFirst.last : lines.join(' | '),
    );
    return OcrRecognitionResult(
      rawText: lines.join('\n'),
      filteredValue: primaryValue,
      detectedKey: nonEmptyFirst.isNotEmpty ? nonEmptyFirst.first : null,
      detectedLabel: nonEmptyFirst.length > 1 ? nonEmptyFirst[1] : null,
      extractedLines: lines,
      extractedKeyValues: kv,
      digitConfidences: const [],
      overallConfidence: 0.96,
    );
  }

  static String _buildStructuredExtractionPrompt({String? hintContext}) {
    final extra = (hintContext != null && hintContext.trim().isNotEmpty)
        ? '\nContext hint from user sheet: ${hintContext.trim()}'
        : '';
    return '''
You are an expert OCR & spreadsheet structuring engine.
Carefully read ALL handwritten and printed text in this image (Tamil, English, numbers, phone numbers, tables, notebooks, bills, student rosters).
Rules:
1. Read every single row accurately without skipping lines or guessing random letters.
2. Preserve Tamil Unicode words accurately (e.g. "சந்திரேசன்", "நந்தா", "தீர்த்தமலை", "சேலம்", "ஈசர்", "கலெக்டர் ஆபீஸ்").
3. Read phone numbers & digits with 100% precision. Remove trailing dots/commas (e.g. "8940251663." -> "8940251663"). If one entry has two phone numbers, join cleanly with " / ".
4. Predict semantic column headers ("headers") and split values into matching columns automatically based on the text relationship:
   - Example: handwritten list with names, 10-digit numbers, and towns/roles -> headers: ["Name", "Phone Number", "Place / Relation"] (include "S.No" only if numbered list).
   - Example: marks/student sheet -> ["Reg No", "Name", "Section", "Mark"].
   - Example: receipt/bill -> ["Item", "Qty", "Rate", "Amount"].
5. Every row in "rows" MUST have the exact same length as "headers".$extra

Return ONLY valid JSON with this exact schema:
{"headers": ["Col1", "Col2"], "rows": [["val1", "val2"]]}
''';
  }

  Future<String> _callGeminiVision({
    required String apiKey,
    required String base64Jpeg,
    required String prompt,
  }) async {
    final base = _geminiBaseUriOverride ??
        Uri.parse('https://generativelanguage.googleapis.com');
    final uri = base.replace(
      path: '/v1beta/models/gemini-2.5-flash:generateContent',
    );

    final client = _httpClientFactory()
      ..connectionTimeout = const Duration(seconds: 6);
    try {
      final req = await client.postUrl(uri);
      req.headers.contentType = ContentType.json;
      req.headers.set('x-goog-api-key', apiKey);
      req.write(
        jsonEncode({
          'contents': [
            {
              'parts': [
                {'text': prompt},
                {
                  'inline_data': {
                    'mime_type': 'image/jpeg',
                    'data': base64Jpeg,
                  },
                },
              ],
            },
          ],
          'generationConfig': {
            'temperature': 0.1,
            'responseMimeType': 'application/json',
          },
        }),
      );
      final res = await req.close().timeout(const Duration(seconds: 18));
      final body = await res.transform(utf8.decoder).join().timeout(const Duration(seconds: 15));
      if (res.statusCode == 400 || res.statusCode == 401 || res.statusCode == 403) {
        throw const AiVisionException(
          'Gemini API key was rejected. Check your API key in Settings.',
        );
      }
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw AiVisionException(
          'AI Vision OCR returned HTTP ${res.statusCode}.',
        );
      }
      final parsed = jsonDecode(body) as Map<String, dynamic>;
      final candidates = parsed['candidates'] as List<dynamic>?;
      if (candidates == null || candidates.isEmpty) {
        throw const AiVisionException('AI Vision returned no candidates.');
      }
      final content = (candidates.first as Map<String, dynamic>)['content']
          as Map<String, dynamic>?;
      final parts = content?['parts'] as List<dynamic>?;
      if (parts == null || parts.isEmpty) {
        throw const AiVisionException('AI Vision returned empty content.');
      }
      return (parts.first as Map<String, dynamic>)['text'] as String? ?? '';
    } on SocketException {
      throw const AiVisionException('Offline — using on-device OCR instead.');
    } finally {
      client.close();
    }
  }

  Future<String> _callManagedProxyVision({
    required Uri proxyUri,
    required String base64Jpeg,
    required String prompt,
    String? hintContext,
  }) async {
    final client = _httpClientFactory()
      ..connectionTimeout = const Duration(seconds: 6);
    try {
      final req = await client.postUrl(
        proxyUri.replace(path: '${proxyUri.path.replaceAll(RegExp(r'/+$'), '')}/v1/vision-ocr'),
      );
      req.headers.contentType = ContentType.json;
      req.write(
        jsonEncode({
          'imageBase64': base64Jpeg,
          'prompt': prompt,
          'hintContext': hintContext ?? '',
        }),
      );
      final res = await req.close().timeout(const Duration(seconds: 18));
      final body = await res.transform(utf8.decoder).join().timeout(const Duration(seconds: 15));
      if (res.statusCode == 429) {
        throw const AiVisionException(
          'Managed Cloud AI rate limit reached. Add your own key or retry shortly.',
        );
      }
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw AiVisionException(
          'Managed AI Proxy returned HTTP ${res.statusCode}.',
        );
      }
      return body;
    } on SocketException {
      throw const AiVisionException('Offline — using on-device OCR instead.');
    } finally {
      client.close();
    }
  }

  /// Sends a text-only structured JSON prompt to Gemini/OpenAI/Proxy for
  /// "Talk to Your Sheet" AI Copilot commands. Returns null when unconfigured/offline.
  Future<String?> runTextCopilotPrompt({required String prompt}) async {
    final apiKey = (await readConfiguredApiKey())?.trim();
    final proxy = managedProxyUri;
    if ((apiKey == null || apiKey.isEmpty) && proxy == null) return null;

    final client = _httpClientFactory()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      if (apiKey != null && apiKey.isNotEmpty) {
        if (apiKey.startsWith('sk-') && !apiKey.startsWith('sk-ant-')) {
          final req = await client.postUrl(
            Uri.parse('https://api.openai.com/v1/chat/completions'),
          );
          req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $apiKey');
          req.headers.contentType = ContentType.json;
          req.write(jsonEncode({
            'model': 'gpt-4o-mini',
            'temperature': 0.1,
            'response_format': {'type': 'json_object'},
            'messages': [
              {'role': 'user', 'content': prompt},
            ],
          }));
          final res = await req.close().timeout(const Duration(seconds: 20));
          final body = await res.transform(utf8.decoder).join();
          if (res.statusCode >= 200 && res.statusCode < 300) {
            final parsed = jsonDecode(body) as Map<String, dynamic>;
            final choices = parsed['choices'] as List<dynamic>?;
            final msg = (choices?.first as Map<String, dynamic>?)?['message']
                as Map<String, dynamic>?;
            return msg?['content'] as String?;
          }
          return null;
        }
        final base = _geminiBaseUriOverride ??
            Uri.parse('https://generativelanguage.googleapis.com');
        final uri = base.replace(
          path: '/v1beta/models/gemini-2.5-flash:generateContent',
        );
        final req = await client.postUrl(uri);
        req.headers.contentType = ContentType.json;
        req.headers.set('x-goog-api-key', apiKey);
        req.write(jsonEncode({
          'contents': [
            {
              'parts': [
                {'text': prompt},
              ],
            },
          ],
          'generationConfig': {
            'temperature': 0.1,
            'responseMimeType': 'application/json',
          },
        }));
        final res = await req.close().timeout(const Duration(seconds: 20));
        final body = await res.transform(utf8.decoder).join();
        if (res.statusCode >= 200 && res.statusCode < 300) {
          final parsed = jsonDecode(body) as Map<String, dynamic>;
          final candidates = parsed['candidates'] as List<dynamic>?;
          final content = (candidates?.first as Map<String, dynamic>?)?['content']
              as Map<String, dynamic>?;
          final parts = content?['parts'] as List<dynamic>?;
          return (parts?.first as Map<String, dynamic>?)?['text'] as String?;
        }
      } else if (proxy != null) {
        final quota = await getQuotaStatus();
        if (!quota.canUseManagedAi) return null;
        final uri = proxy.replace(
          path: '${proxy.path.replaceAll(RegExp(r'/+$'), '')}/v1/text-prompt',
        );
        final req = await client.postUrl(uri);
        req.headers.contentType = ContentType.json;
        req.write(jsonEncode({'prompt': prompt}));
        final res = await req.close().timeout(const Duration(seconds: 25));
        final body = await res.transform(utf8.decoder).join();
        if (res.statusCode >= 200 && res.statusCode < 300 && body.trim().isNotEmpty) {
          await _consumeManagedQuota();
          return body;
        }
      }
      return null;
    } catch (_) {
      return null;
    } finally {
      client.close();
    }
  }

  Future<String> _callOpenAiVision({
    required String apiKey,
    required String base64Jpeg,
    required String prompt,
  }) async {
    final uri = Uri.parse('https://api.openai.com/v1/chat/completions');
    final client = _httpClientFactory()
      ..connectionTimeout = const Duration(seconds: 6);
    try {
      final req = await client.postUrl(uri);
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $apiKey');
      req.headers.contentType = ContentType.json;
      req.write(
        jsonEncode({
          'model': 'gpt-4o-mini',
          'temperature': 0.1,
          'response_format': {'type': 'json_object'},
          'messages': [
            {
              'role': 'user',
              'content': [
                {'type': 'text', 'text': prompt},
                {
                  'type': 'image_url',
                  'image_url': {'url': 'data:image/jpeg;base64,$base64Jpeg'},
                },
              ],
            },
          ],
        }),
      );
      final res = await req.close().timeout(const Duration(seconds: 35));
      final body = await res.transform(utf8.decoder).join();
      if (res.statusCode == 401 || res.statusCode == 403) {
        throw const AiVisionException(
          'OpenAI API key was rejected. Check your key in Settings.',
        );
      }
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw AiVisionException(
          'AI Vision OCR returned HTTP ${res.statusCode}.',
        );
      }
      final parsed = jsonDecode(body) as Map<String, dynamic>;
      final choices = parsed['choices'] as List<dynamic>?;
      if (choices == null || choices.isEmpty) {
        throw const AiVisionException('AI Vision returned no choices.');
      }
      final msg = (choices.first as Map<String, dynamic>)['message']
          as Map<String, dynamic>?;
      return msg?['content'] as String? ?? '';
    } on SocketException {
      throw const AiVisionException('Offline — using on-device OCR instead.');
    } finally {
      client.close();
    }
  }

  /// Parses raw JSON (or fenced ```json ... ```) returned by Gemini/OpenAI Vision
  /// into a clean [DetectedTableGrid].
  static DetectedTableGrid? parseStructuredTableJson(String rawText) {
    var cleaned = rawText.trim();
    if (cleaned.isEmpty) return null;

    final fenceMatch =
        RegExp(r'```(?:json)?\s*([\s\S]*?)\s*```').firstMatch(cleaned);
    if (fenceMatch != null) {
      cleaned = fenceMatch.group(1)!.trim();
    }
    final firstBrace = cleaned.indexOf('{');
    final lastBrace = cleaned.lastIndexOf('}');
    if (firstBrace >= 0 && lastBrace > firstBrace) {
      cleaned = cleaned.substring(firstBrace, lastBrace + 1);
    }

    dynamic decoded;
    try {
      decoded = jsonDecode(cleaned);
    } catch (_) {
      return null;
    }
    if (decoded is! Map<String, dynamic>) return null;

    final rawHeaders = (decoded['headers'] as List<dynamic>?)
            ?.map((e) => e.toString().trim())
            .toList() ??
        <String>[];
    final rawRows = (decoded['rows'] as List<dynamic>?) ?? const [];

    final cells = <List<String>>[];
    var maxCols = rawHeaders.length;
    for (final r in rawRows) {
      if (r is! List) continue;
      final row = r.map((c) => c.toString().trim()).toList();
      if (row.every((c) => c.isEmpty)) continue;
      if (row.length > maxCols) maxCols = row.length;
      cells.add(row);
    }
    if (cells.isEmpty || maxCols == 0) return null;

    final normalizedHeaders = List<String>.generate(
      maxCols,
      (i) => (i < rawHeaders.length && rawHeaders[i].isNotEmpty)
          ? rawHeaders[i]
          : 'Col ${i + 1}',
    );
    final normalizedCells = cells
        .map(
          (row) => List<String>.generate(
            maxCols,
            (c) => c < row.length ? row[c] : '',
          ),
        )
        .toList();
    final confidences = List<List<double>>.generate(
      normalizedCells.length,
      (_) => List<double>.filled(maxCols, 0.96),
    );
    final rDivs = List<double>.generate(
      normalizedCells.length + 1,
      (i) => double.parse((0.04 + 0.92 * i / normalizedCells.length).toStringAsFixed(3)),
    );
    final cDivs = List<double>.generate(
      maxCols + 1,
      (i) => double.parse((0.04 + 0.92 * i / maxCols).toStringAsFixed(3)),
    );

    return DetectedTableGrid(
      rowDividers: rDivs,
      colDividers: cDivs,
      detectedHeaders: normalizedHeaders,
      cells: normalizedCells,
      cellConfidences: confidences,
    );
  }
}
