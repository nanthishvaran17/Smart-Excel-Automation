import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../domain/entities/academic.dart';
import 'auth_security_service.dart';
import 'excel_service.dart';

/// Persisted configuration linking a Google Account and a Google Sheet to a
/// local `.xlsx` mirror workbook for offline-first scanning and cloud write-back.
class GoogleExcelAccountConfig {
  final String googleEmail;
  final String spreadsheetId;
  final String sheetUrl;
  final String sheetName;
  final String localMirrorPath;
  final String? accessToken;
  final String? appsScriptWebhookUrl;
  final bool isOfflineMirror;
  final DateTime connectedAt;

  const GoogleExcelAccountConfig({
    required this.googleEmail,
    required this.spreadsheetId,
    required this.sheetUrl,
    required this.sheetName,
    required this.localMirrorPath,
    this.accessToken,
    this.appsScriptWebhookUrl,
    this.isOfflineMirror = false,
    required this.connectedAt,
  });

  bool get supportsLiveWriteBack =>
      (appsScriptWebhookUrl != null && appsScriptWebhookUrl!.trim().isNotEmpty) ||
      (accessToken != null && accessToken!.trim().isNotEmpty);

  GoogleExcelAccountConfig copyWith({
    String? googleEmail,
    String? spreadsheetId,
    String? sheetUrl,
    String? sheetName,
    String? localMirrorPath,
    String? accessToken,
    String? appsScriptWebhookUrl,
    bool? isOfflineMirror,
    DateTime? connectedAt,
  }) {
    return GoogleExcelAccountConfig(
      googleEmail: googleEmail ?? this.googleEmail,
      spreadsheetId: spreadsheetId ?? this.spreadsheetId,
      sheetUrl: sheetUrl ?? this.sheetUrl,
      sheetName: sheetName ?? this.sheetName,
      localMirrorPath: localMirrorPath ?? this.localMirrorPath,
      accessToken: accessToken ?? this.accessToken,
      appsScriptWebhookUrl: appsScriptWebhookUrl ?? this.appsScriptWebhookUrl,
      isOfflineMirror: isOfflineMirror ?? this.isOfflineMirror,
      connectedAt: connectedAt ?? this.connectedAt,
    );
  }

  Map<String, dynamic> toJson() => {
        'googleEmail': googleEmail,
        'spreadsheetId': spreadsheetId,
        'sheetUrl': sheetUrl,
        'sheetName': sheetName,
        'localMirrorPath': localMirrorPath,
        'accessToken': accessToken,
        'appsScriptWebhookUrl': appsScriptWebhookUrl,
        'isOfflineMirror': isOfflineMirror,
        'connectedAt': connectedAt.toIso8601String(),
      };

  factory GoogleExcelAccountConfig.fromJson(Map<String, dynamic> json) {
    return GoogleExcelAccountConfig(
      googleEmail: json['googleEmail'] as String,
      spreadsheetId: json['spreadsheetId'] as String,
      sheetUrl: json['sheetUrl'] as String,
      sheetName: (json['sheetName'] as String?) ?? 'Marks',
      localMirrorPath: json['localMirrorPath'] as String,
      accessToken: json['accessToken'] as String?,
      appsScriptWebhookUrl: json['appsScriptWebhookUrl'] as String?,
      isOfflineMirror: (json['isOfflineMirror'] as bool?) ?? false,
      connectedAt: DateTime.parse(json['connectedAt'] as String),
    );
  }
}

class GoogleSheetConnectionException implements Exception {
  final String message;
  final bool requiresAuthOrSharing;
  final bool isOffline;

  const GoogleSheetConnectionException(
    this.message, {
    this.requiresAuthOrSharing = false,
    this.isOffline = false,
  });

  @override
  String toString() => message;
}

class GoogleSheetConnectOutcome {
  final GoogleExcelAccountConfig config;
  final ExcelWorkbookPreview preview;
  final bool downloadedFromCloud;

  const GoogleSheetConnectOutcome({
    required this.config,
    required this.preview,
    required this.downloadedFromCloud,
  });
}

/// Handles Google Account Excel (Google Sheets) linking, `.xlsx` download,
/// offline mirror fallback, secure credential persistence, and live write-back.
class GoogleSheetsService {
  final ExcelService _excelService;
  final AuthSecurityService _securityService;
  final Future<Directory> Function() _documentsDirectoryProvider;
  final HttpClient Function() _httpClientFactory;

  GoogleSheetsService(
    this._excelService,
    this._securityService, {
    Future<Directory> Function()? documentsDirectoryProvider,
    HttpClient Function()? httpClientFactory,
  })  : _documentsDirectoryProvider =
            documentsDirectoryProvider ?? getApplicationDocumentsDirectory,
        _httpClientFactory = httpClientFactory ?? HttpClient.new;

  static final RegExp _sheetUrlRegex = RegExp(
    r'spreadsheets/d/([a-zA-Z0-9_-]{10,})',
    caseSensitive: false,
  );
  static final RegExp _rawIdRegex = RegExp(r'^[a-zA-Z0-9_-]{15,}$');
  static final RegExp _emailRegex = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');

  /// Extracts a Google Spreadsheet ID from either a full URL or raw ID string.
  static String? extractSpreadsheetId(String input) {
    final trimmed = input.trim();
    if (trimmed.isEmpty) return null;
    final urlMatch = _sheetUrlRegex.firstMatch(trimmed);
    if (urlMatch != null) {
      return urlMatch.group(1);
    }
    if (_rawIdRegex.hasMatch(trimmed)) {
      return trimmed;
    }
    return null;
  }

  /// Validates that the entered Google account is a plausible email address.
  static bool isValidGoogleEmail(String email) {
    return _emailRegex.hasMatch(email.trim());
  }

  Future<GoogleExcelAccountConfig?> loadSavedConfig() async {
    final raw = await _securityService.readGoogleExcelConfigJson();
    if (raw == null || raw.isEmpty) return null;
    try {
      return GoogleExcelAccountConfig.fromJson(
        jsonDecode(raw) as Map<String, dynamic>,
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> saveConfig(GoogleExcelAccountConfig config) async {
    await _securityService.saveGoogleExcelConfigJson(jsonEncode(config.toJson()));
  }

  Future<void> disconnect() async {
    await _securityService.clearGoogleExcelConfig();
  }

  /// Connects to a Google Sheet via its export `.xlsx` endpoint, writes a local
  /// working `.xlsx` file, inspects its headers/rows, and persists the account link.
  Future<GoogleSheetConnectOutcome> connectAndDownloadSheet({
    required String googleEmail,
    required String sheetUrlOrId,
    String? preferredSheetName,
    String? accessToken,
    String? appsScriptWebhookUrl,
  }) async {
    final email = googleEmail.trim();
    if (!isValidGoogleEmail(email)) {
      throw const GoogleSheetConnectionException(
        'Enter a valid Google Account email (e.g. faculty@gmail.com).',
      );
    }

    final spreadsheetId = extractSpreadsheetId(sheetUrlOrId);
    if (spreadsheetId == null) {
      throw const GoogleSheetConnectionException(
        'Paste a valid Google Sheet link or Spreadsheet ID.',
      );
    }

    final canonicalUrl =
        'https://docs.google.com/spreadsheets/d/$spreadsheetId/edit';
    final exportUri = Uri.parse(
      'https://docs.google.com/spreadsheets/d/$spreadsheetId/export?format=xlsx',
    );

    final bytes = await _downloadXlsxBytes(
      exportUri,
      accessToken: accessToken?.trim(),
    );

    final ExcelWorkbookPreview preview;
    final outPath = await _mirrorPathFor(spreadsheetId);
    try {
      preview = _excelService.inspectWorkbookBytes(
        bytes: bytes,
        filePath: outPath,
        preferredSheet: preferredSheetName?.trim().isEmpty == true
            ? null
            : preferredSheetName?.trim(),
      );
    } catch (_) {
      throw const GoogleSheetConnectionException(
        'Google returned a sign-in page instead of a spreadsheet. '
        'Share the sheet as "Anyone with link" or provide an OAuth Access Token.',
        requiresAuthOrSharing: true,
      );
    }

    if (preview.sheetNames.isEmpty) {
      throw const GoogleSheetConnectionException(
        'Downloaded Google Sheet contains no readable worksheets.',
      );
    }

    await File(outPath).writeAsBytes(bytes, flush: true);

    final config = GoogleExcelAccountConfig(
      googleEmail: email,
      spreadsheetId: spreadsheetId,
      sheetUrl: canonicalUrl,
      sheetName: preview.activeSheet,
      localMirrorPath: outPath,
      accessToken: _nullIfEmpty(accessToken),
      appsScriptWebhookUrl: _nullIfEmpty(appsScriptWebhookUrl),
      isOfflineMirror: false,
      connectedAt: DateTime.now(),
    );
    await saveConfig(config);

    return GoogleSheetConnectOutcome(
      config: config,
      preview: preview,
      downloadedFromCloud: true,
    );
  }

  /// Links a Google Account & Sheet ID to a local `.xlsx` mirror workbook when
  /// offline or before Google sharing/OAuth access is enabled.
  Future<GoogleSheetConnectOutcome> createLinkedOfflineMirror({
    required String googleEmail,
    required String sheetUrlOrId,
    required List<Student> students,
    String? preferredSheetName,
    String? accessToken,
    String? appsScriptWebhookUrl,
  }) async {
    final email = googleEmail.trim();
    if (!isValidGoogleEmail(email)) {
      throw const GoogleSheetConnectionException(
        'Enter a valid Google Account email (e.g. faculty@gmail.com).',
      );
    }
    final spreadsheetId = extractSpreadsheetId(sheetUrlOrId);
    if (spreadsheetId == null) {
      throw const GoogleSheetConnectionException(
        'Paste a valid Google Sheet link or Spreadsheet ID.',
      );
    }

    final fileName = 'gsheet_${spreadsheetId}_mirror.xlsx';
    final docsDir = await _documentsDirectoryProvider();
    final path = await _excelService.createSampleCollegeWorkbook(
      students: students,
      fileName: fileName,
      overrideDirectory: docsDir,
    );
    final preview = await _excelService.inspectWorkbook(
      path,
      preferredSheet: preferredSheetName?.trim().isEmpty == true
          ? null
          : preferredSheetName?.trim(),
    );

    final config = GoogleExcelAccountConfig(
      googleEmail: email,
      spreadsheetId: spreadsheetId,
      sheetUrl: 'https://docs.google.com/spreadsheets/d/$spreadsheetId/edit',
      sheetName: preview.activeSheet,
      localMirrorPath: path,
      accessToken: _nullIfEmpty(accessToken),
      appsScriptWebhookUrl: _nullIfEmpty(appsScriptWebhookUrl),
      isOfflineMirror: true,
      connectedAt: DateTime.now(),
    );
    await saveConfig(config);

    return GoogleSheetConnectOutcome(
      config: config,
      preview: preview,
      downloadedFromCloud: false,
    );
  }

  /// Pushes a confirmed mark cell to the linked Google Sheet when an Apps Script
  /// webhook or OAuth access token is configured. Returns `false` when offline or
  /// when no write-back credential is present (local `.xlsx` + SQLite remain intact).
  Future<bool> pushCellUpdateToGoogleSheet({
    required GoogleExcelAccountConfig config,
    required String registerNumber,
    required String studentName,
    required String targetColumnLetter,
    required String value,
    int? excelRowIndex,
  }) async {
    final webhook = config.appsScriptWebhookUrl?.trim();
    final token = config.accessToken?.trim();

    if (webhook != null && webhook.isNotEmpty) {
      final client = _httpClientFactory()
        ..connectionTimeout = const Duration(seconds: 10);
      try {
        final req = await client.postUrl(Uri.parse(webhook));
        req.headers.contentType = ContentType.json;
        req.write(
          jsonEncode({
            'googleEmail': config.googleEmail,
            'spreadsheetId': config.spreadsheetId,
            'sheetName': config.sheetName,
            'registerNumber': registerNumber,
            'studentName': studentName,
            'targetColumn': targetColumnLetter,
            'excelRowIndex': excelRowIndex,
            'value': value,
          }),
        );
        final res = await req.close().timeout(const Duration(seconds: 10));
        await res.drain<void>();
        return res.statusCode >= 200 && res.statusCode < 300;
      } catch (_) {
        return false;
      } finally {
        client.close();
      }
    }

    if (token != null && token.isNotEmpty && excelRowIndex != null) {
      final oneBasedRow = excelRowIndex + 1;
      final range = Uri.encodeComponent(
        '${config.sheetName}!$targetColumnLetter$oneBasedRow',
      );
      final uri = Uri.parse(
        'https://sheets.googleapis.com/v4/spreadsheets/${config.spreadsheetId}'
        '/values/$range?valueInputOption=USER_ENTERED',
      );
      final client = _httpClientFactory()
        ..connectionTimeout = const Duration(seconds: 10);
      try {
        final req = await client.putUrl(uri);
        req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
        req.headers.contentType = ContentType.json;
        req.write(
          jsonEncode({
            'values': [
              [value],
            ],
          }),
        );
        final res = await req.close().timeout(const Duration(seconds: 10));
        await res.drain<void>();
        return res.statusCode >= 200 && res.statusCode < 300;
      } catch (_) {
        return false;
      } finally {
        client.close();
      }
    }

    return false;
  }

  Future<Uint8List> _downloadXlsxBytes(
    Uri uri, {
    String? accessToken,
  }) async {
    final client = _httpClientFactory()
      ..connectionTimeout = const Duration(seconds: 12);
    try {
      final req = await client.getUrl(uri);
      req.followRedirects = true;
      req.maxRedirects = 5;
      if (accessToken != null && accessToken.isNotEmpty) {
        req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $accessToken');
      }
      final res = await req.close().timeout(const Duration(seconds: 15));
      if (res.statusCode == 401 || res.statusCode == 403) {
        throw const GoogleSheetConnectionException(
          'Access denied by Google. Share the sheet with "Anyone with the link" '
          'or add an OAuth Access Token for your Google account.',
          requiresAuthOrSharing: true,
        );
      }
      if (res.statusCode == 404) {
        throw const GoogleSheetConnectionException(
          'Google Sheet not found. Check the Spreadsheet link or ID.',
        );
      }
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw GoogleSheetConnectionException(
          'Google Sheets returned HTTP ${res.statusCode}.',
        );
      }
      final builder = BytesBuilder(copy: false);
      await for (final chunk in res) {
        builder.add(chunk);
      }
      return builder.takeBytes();
    } on GoogleSheetConnectionException {
      rethrow;
    } on SocketException {
      throw const GoogleSheetConnectionException(
        'No internet connection to fetch the Google Sheet. '
        'You can create an offline linked mirror and sync later.',
        isOffline: true,
      );
    } on HttpException catch (e) {
      throw GoogleSheetConnectionException('Network error: ${e.message}');
    } finally {
      client.close();
    }
  }

  Future<String> _mirrorPathFor(String spreadsheetId) async {
    final dir = await _documentsDirectoryProvider();
    final excelDir = Directory(p.join(dir.path, 'excel_sheets'));
    if (!await excelDir.exists()) {
      await excelDir.create(recursive: true);
    }
    return p.join(excelDir.path, 'gsheet_$spreadsheetId.xlsx');
  }

  String? _nullIfEmpty(String? v) {
    final t = v?.trim();
    return (t == null || t.isEmpty) ? null : t;
  }
}
