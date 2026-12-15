import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../domain/entities/governance.dart';
import 'auth_security_service.dart';
import 'excel_service.dart';

/// Persisted configuration linking a Google Account and a Google Sheet / Drive
/// workbook to a local `.xlsx` mirror for offline-first scanning and cloud sync.
class GoogleExcelAccountConfig {
  final String googleEmail;
  final String spreadsheetId;
  final String sheetUrl;
  final String sheetName;
  final String localMirrorPath;
  final String? accessToken;
  final String? appsScriptWebhookUrl;
  final bool isOfflineMirror;
  final bool isDriveXlsxFile;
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
    this.isDriveXlsxFile = false,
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
    bool? isDriveXlsxFile,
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
      isDriveXlsxFile: isDriveXlsxFile ?? this.isDriveXlsxFile,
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
        'isDriveXlsxFile': isDriveXlsxFile,
        'connectedAt': connectedAt.toIso8601String(),
      };

  factory GoogleExcelAccountConfig.fromJson(Map<String, dynamic> json) {
    return GoogleExcelAccountConfig(
      googleEmail: json['googleEmail'] as String,
      spreadsheetId: json['spreadsheetId'] as String,
      sheetUrl: json['sheetUrl'] as String,
      sheetName: (json['sheetName'] as String?) ?? 'Sheet1',
      localMirrorPath: json['localMirrorPath'] as String,
      accessToken: json['accessToken'] as String?,
      appsScriptWebhookUrl: json['appsScriptWebhookUrl'] as String?,
      isOfflineMirror: (json['isOfflineMirror'] as bool?) ?? false,
      isDriveXlsxFile: (json['isDriveXlsxFile'] as bool?) ?? false,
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

/// Handles Google Account Excel (Google Sheets) linking, creating new Google
/// Sheets, `.xlsx` download, offline mirror fallback, and live row/cell push.
class GoogleSheetsService {
  final ExcelService _excelService;
  final AuthSecurityService _securityService;
  final Future<Directory> Function() _documentsDirectoryProvider;
  final HttpClient Function() _httpClientFactory;
  final Uri _sheetsApiBaseUri;
  final Uri _driveExportBaseUri;

  GoogleSheetsService(
    this._excelService,
    this._securityService, {
    Future<Directory> Function()? documentsDirectoryProvider,
    HttpClient Function()? httpClientFactory,
    Uri? sheetsApiBaseUri,
    Uri? driveExportBaseUri,
  })  : _documentsDirectoryProvider =
            documentsDirectoryProvider ?? getApplicationDocumentsDirectory,
        _httpClientFactory = httpClientFactory ?? HttpClient.new,
        _sheetsApiBaseUri =
            sheetsApiBaseUri ?? Uri.parse('https://sheets.googleapis.com'),
        _driveExportBaseUri =
            driveExportBaseUri ?? Uri.parse('https://www.googleapis.com');

  static final RegExp _sheetUrlRegex = RegExp(
    r'spreadsheets/d/([a-zA-Z0-9_-]{10,})',
    caseSensitive: false,
  );
  static final RegExp _rawIdRegex = RegExp(r'^[a-zA-Z0-9_-]{15,}$');
  static final RegExp _emailRegex = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');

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

  /// Creates a brand-new Google Sheet via Sheets v4 API and saves a local
  /// `.xlsx` mirror workbook ready for immediate scanning.
  Future<GoogleSheetConnectOutcome> createGoogleSpreadsheet({
    required String googleEmail,
    required String accessToken,
    required String title,
    String sheetName = 'Sheet1',
    List<String> headers = const [],
  }) async {
    final cleanTab = sheetName.trim().isEmpty ? 'Sheet1' : sheetName.trim();
    final uri = _sheetsApiBaseUri.replace(path: '/v4/spreadsheets');
    final client = _httpClientFactory()
      ..connectionTimeout = const Duration(seconds: 12);
    String spreadsheetId;
    String spreadsheetUrl;
    try {
      final req = await client.postUrl(uri);
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer ${accessToken.trim()}');
      req.headers.contentType = ContentType.json;
      req.write(
        jsonEncode({
          'properties': {'title': title.trim().isEmpty ? 'Smart Scan Sheet' : title.trim()},
          'sheets': [
            {
              'properties': {'title': cleanTab},
            },
          ],
        }),
      );
      final res = await req.close().timeout(const Duration(seconds: 15));
      final body = await res.transform(utf8.decoder).join();
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw GoogleSheetConnectionException(
          'Could not create Google Sheet (HTTP ${res.statusCode}).',
          requiresAuthOrSharing: res.statusCode == 401 || res.statusCode == 403,
        );
      }
      final parsed = jsonDecode(body) as Map<String, dynamic>;
      spreadsheetId = parsed['spreadsheetId'] as String;
      spreadsheetUrl = (parsed['spreadsheetUrl'] as String?) ??
          'https://docs.google.com/spreadsheets/d/$spreadsheetId/edit';
    } on SocketException {
      throw const GoogleSheetConnectionException(
        'No internet connection to create Google Sheet.',
        isOffline: true,
      );
    } finally {
      client.close();
    }

    final mirrorPath = await _mirrorPathFor(spreadsheetId);
    final createdPath = await _excelService.createNewWorkbook(
      title: title,
      sheetName: cleanTab,
      headers: headers,
      exactFileName: p.basename(mirrorPath),
      overrideDirectory: Directory(p.dirname(p.dirname(mirrorPath))),
    );
    final preview = await _excelService.inspectWorkbook(
      createdPath,
      preferredSheet: cleanTab,
    );

    final config = GoogleExcelAccountConfig(
      googleEmail: googleEmail.trim(),
      spreadsheetId: spreadsheetId,
      sheetUrl: spreadsheetUrl,
      sheetName: cleanTab,
      localMirrorPath: createdPath,
      accessToken: accessToken.trim(),
      isOfflineMirror: false,
      connectedAt: DateTime.now(),
    );
    await saveConfig(config);

    if (headers.any((h) => h.trim().isNotEmpty)) {
      await appendRowsToGoogleSheet(
        config: config,
        rows: [headers],
        overrideAccessToken: accessToken,
      );
    }

    return GoogleSheetConnectOutcome(
      config: config,
      preview: preview,
      downloadedFromCloud: true,
    );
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
        'Enter a valid Google Account email (e.g. name@gmail.com).',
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
    final trimmedToken = accessToken?.trim();

    Uint8List bytes;
    try {
      bytes = await _downloadXlsxBytes(
        exportUri,
        accessToken: trimmedToken,
      );
    } on GoogleSheetConnectionException catch (_) {
      if (trimmedToken != null && trimmedToken.isNotEmpty) {
        final driveExportUri = _driveExportBaseUri.replace(
          path: '/drive/v3/files/$spreadsheetId/export',
          queryParameters: const {
            'mimeType':
                'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
          },
        );
        bytes = await _downloadXlsxBytes(
          driveExportUri,
          accessToken: trimmedToken,
        );
      } else {
        rethrow;
      }
    }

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
        'Share the sheet as "Anyone with link" or sign in with Google.',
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

  /// Connects a workbook downloaded directly via Google Drive OAuth.
  /// Supports native Google Sheets exports, Drive `.xlsx` files, and `.csv`
  /// files (converting CSV cleanly into an editable `.xlsx` mirror).
  Future<GoogleSheetConnectOutcome> connectFromDriveBytes({
    required String googleEmail,
    required String driveFileId,
    required String fileName,
    required Uint8List bytes,
    required bool isDriveXlsxFile,
    String? preferredSheetName,
    String? accessToken,
  }) async {
    if (bytes.length >= 4 &&
        bytes[0] == 0xD0 &&
        bytes[1] == 0xCF &&
        bytes[2] == 0x11 &&
        bytes[3] == 0xE0) {
      throw GoogleSheetConnectionException(
        '"$fileName" is a legacy .xls (97-2003) file. Open it in Google Sheets or save as .xlsx first.',
      );
    }

    var effectiveBytes = bytes;
    var outPath = await _mirrorPathFor(driveFileId, fileName: fileName);
    final isZipXlsx = bytes.length >= 2 && bytes[0] == 0x50 && bytes[1] == 0x4B;
    final lowerName = fileName.toLowerCase();

    // If Drive returned CSV content (or a .csv file), convert cleanly into .xlsx.
    if (!isZipXlsx && (lowerName.endsWith('.csv') || !lowerName.endsWith('.xlsx'))) {
      try {
        final dir = await _documentsDirectoryProvider();
        final convertedPath = await _excelService.persistUploadedWorkbook(
          bytes: bytes,
          originalFileName: lowerName.endsWith('.csv') ? fileName : '$fileName.csv',
          overrideDirectory: dir,
        );
        effectiveBytes = await File(convertedPath).readAsBytes();
        if (convertedPath != outPath) {
          await File(convertedPath).delete().catchError((_) => File(convertedPath));
        }
      } catch (_) {
        // Fall through to inspectWorkbookBytes or Sheets v4 API fallback.
      }
    }

    ExcelWorkbookPreview? preview;
    try {
      preview = _excelService.inspectWorkbookBytes(
        bytes: effectiveBytes,
        filePath: outPath,
        preferredSheet: preferredSheetName?.trim().isEmpty == true
            ? null
            : preferredSheetName?.trim(),
      );
    } catch (_) {
      // If a native Google Sheet's .xlsx export couldn't be decoded directly,
      // fall back to reading values directly via Google Sheets v4 API.
      if (!isDriveXlsxFile && accessToken != null && accessToken.trim().isNotEmpty) {
        final fallbackPath = await _fetchSpreadsheetViaApiToXlsx(
          spreadsheetId: driveFileId,
          title: fileName,
          accessToken: accessToken.trim(),
          targetPath: outPath,
        );
        if (fallbackPath != null) {
          outPath = fallbackPath;
          effectiveBytes = await File(outPath).readAsBytes();
          preview = _excelService.inspectWorkbookBytes(
            bytes: effectiveBytes,
            filePath: outPath,
            preferredSheet: preferredSheetName?.trim().isEmpty == true
                ? null
                : preferredSheetName?.trim(),
          );
        }
      }
    }

    if (preview == null) {
      throw GoogleSheetConnectionException(
        'Selected Drive file "$fileName" is not a readable .xlsx workbook.',
      );
    }

    if (preview.sheetNames.isEmpty) {
      throw const GoogleSheetConnectionException(
        'Selected Drive workbook contains no readable worksheets.',
      );
    }

    await File(outPath).writeAsBytes(effectiveBytes, flush: true);

    final url = isDriveXlsxFile
        ? 'https://drive.google.com/file/d/$driveFileId/view'
        : 'https://docs.google.com/spreadsheets/d/$driveFileId/edit';

    final config = GoogleExcelAccountConfig(
      googleEmail: googleEmail.trim(),
      spreadsheetId: driveFileId,
      sheetUrl: url,
      sheetName: preview.activeSheet,
      localMirrorPath: outPath,
      accessToken: _nullIfEmpty(accessToken),
      isOfflineMirror: false,
      isDriveXlsxFile: isDriveXlsxFile,
      connectedAt: DateTime.now(),
    );
    await saveConfig(config);

    return GoogleSheetConnectOutcome(
      config: config,
      preview: preview,
      downloadedFromCloud: true,
    );
  }

  Future<String?> _fetchSpreadsheetViaApiToXlsx({
    required String spreadsheetId,
    required String title,
    required String accessToken,
    required String targetPath,
  }) async {
    final metaUri = _sheetsApiBaseUri.replace(
      path: '/v4/spreadsheets/$spreadsheetId',
      queryParameters: const {'fields': 'properties.title,sheets.properties.title'},
    );
    final client = _httpClientFactory()
      ..connectionTimeout = const Duration(seconds: 12);
    try {
      final metaReq = await client.getUrl(metaUri);
      metaReq.headers.set(HttpHeaders.authorizationHeader, 'Bearer $accessToken');
      final metaRes = await metaReq.close().timeout(const Duration(seconds: 15));
      if (metaRes.statusCode < 200 || metaRes.statusCode >= 300) {
        await metaRes.drain<void>();
        return null;
      }
      final metaJson =
          jsonDecode(await metaRes.transform(utf8.decoder).join()) as Map<String, dynamic>;
      final rawSheets = (metaJson['sheets'] as List<dynamic>?) ?? const [];
      if (rawSheets.isEmpty) return null;
      final tabNames = rawSheets
          .map(
            (s) => ((s as Map<String, dynamic>)['properties']
                    as Map<String, dynamic>)['title'] as String? ??
                'Sheet1',
          )
          .toList();

      Future<List<List<String>>> fetchTabRows(String tab) async {
        final valUri = _sheetsApiBaseUri.replace(
          path:
              '/v4/spreadsheets/$spreadsheetId/values/${Uri.encodeComponent(_quoteSheetName(tab))}',
        );
        final valReq = await client.getUrl(valUri);
        valReq.headers.set(HttpHeaders.authorizationHeader, 'Bearer $accessToken');
        final valRes = await valReq.close().timeout(const Duration(seconds: 15));
        if (valRes.statusCode < 200 || valRes.statusCode >= 300) {
          await valRes.drain<void>();
          return const [];
        }
        final valJson = jsonDecode(await valRes.transform(utf8.decoder).join())
            as Map<String, dynamic>;
        final rawRows = (valJson['values'] as List<dynamic>?) ?? const [];
        return rawRows
            .map(
              (r) => (r as List<dynamic>)
                  .map((cell) => cell?.toString() ?? '')
                  .toList(),
            )
            .toList();
      }

      final firstTab = tabNames.first;
      final firstRows = await fetchTabRows(firstTab);
      final headers =
          firstRows.isNotEmpty ? firstRows.first : <String>['ID', 'Item', 'Value'];
      final dataRows =
          firstRows.length > 1 ? firstRows.sublist(1) : const <List<String>>[];
      final outPath = await _excelService.createNewWorkbook(
        title: title,
        sheetName: firstTab,
        headers: headers,
        initialRows: dataRows,
        exactFileName: p.basename(targetPath),
        overrideDirectory: Directory(p.dirname(p.dirname(targetPath))),
      );

      for (var i = 1; i < tabNames.length; i++) {
        final tab = tabNames[i];
        final rows = await fetchTabRows(tab);
        final tabHeaders = rows.isNotEmpty ? rows.first : const <String>[];
        await _excelService.createNewSheetTab(
          filePath: outPath,
          newSheetName: tab,
          headers: tabHeaders,
        );
        if (rows.length > 1) {
          for (final r in rows.sublist(1)) {
            final rowMap = <String, String>{
              for (var c = 0; c < r.length; c++)
                ExcelService.indexToColumnLetter(c): r[c],
            };
            if (rowMap.values.any((v) => v.trim().isNotEmpty)) {
              await _excelService.appendColumnValuesRow(
                filePath: outPath,
                sheetName: tab,
                columnValues: rowMap,
              );
            }
          }
        }
      }
      return outPath;
    } catch (_) {
      return null;
    } finally {
      client.close();
    }
  }

  /// Links a Google Account & Sheet ID to a local `.xlsx` mirror when offline.
  Future<GoogleSheetConnectOutcome> createLinkedOfflineMirror({
    required String googleEmail,
    required String sheetUrlOrId,
    String? preferredSheetName,
    List<String> headers = const ['ID / Key', 'Name / Item', 'Value / Amount'],
    String? accessToken,
    String? appsScriptWebhookUrl,
  }) async {
    final email = googleEmail.trim();
    if (!isValidGoogleEmail(email)) {
      throw const GoogleSheetConnectionException(
        'Enter a valid Google Account email (e.g. name@gmail.com).',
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
    final tabName = preferredSheetName?.trim().isNotEmpty == true
        ? preferredSheetName!.trim()
        : 'Sheet1';
    final path = await _excelService.createStarterWorkbook(
      fileName: fileName,
      sheetName: tabName,
      headers: headers,
      overrideDirectory: docsDir,
    );
    final preview = await _excelService.inspectWorkbook(
      path,
      preferredSheet: tabName,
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

  static String _quoteSheetName(String sheetName) {
    final escaped = sheetName.trim().replaceAll("'", "''");
    return "'$escaped'";
  }

  /// Appends one or more rows directly to the linked Google Sheet using
  /// Google Sheets v4 `values:append`.
  Future<bool> appendRowsToGoogleSheet({
    required GoogleExcelAccountConfig config,
    required List<List<String>> rows,
    String? overrideAccessToken,
    Future<String?> Function(String expiredToken)? onRefreshToken,
  }) async {
    if (rows.isEmpty) return true;
    var token = (overrideAccessToken ?? config.accessToken)?.trim();
    if (token == null || token.isEmpty) return false;

    final a1Range = '${_quoteSheetName(config.sheetName)}!A1';
    for (var attempt = 0; attempt < 2; attempt++) {
      final uri = _sheetsApiBaseUri.replace(
        path:
            '/v4/spreadsheets/${config.spreadsheetId}/values/${Uri.encodeComponent(a1Range)}:append',
        queryParameters: const {
          'valueInputOption': 'USER_ENTERED',
          'insertDataOption': 'INSERT_ROWS',
        },
      );
      final client = _httpClientFactory()
        ..connectionTimeout = const Duration(seconds: 10);
      try {
        final req = await client.postUrl(uri);
        req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
        req.headers.contentType = ContentType.json;
        req.write(jsonEncode({'values': rows}));
        final res = await req.close().timeout(const Duration(seconds: 12));
        await res.drain<void>();
        if (res.statusCode == 401 && attempt == 0 && onRefreshToken != null) {
          final nextToken = await onRefreshToken(token!);
          if (nextToken != null && nextToken.isNotEmpty) {
            token = nextToken;
            continue;
          }
        }
        return res.statusCode >= 200 && res.statusCode < 300;
      } catch (_) {
        return false;
      } finally {
        client.close();
      }
    }
    return false;
  }

  /// Pushes a cell update (or appends a new row if [excelRowIndex] is null and
  /// key lookup misses) to the linked Google Sheet.
  Future<bool> pushCellUpdateToGoogleSheet({
    required GoogleExcelAccountConfig config,
    required String rowKey,
    required String rowLabel,
    required String targetColumnLetter,
    required String value,
    int? excelRowIndex,
    String keyColumnLetter = 'A',
    String? overrideAccessToken,
    Future<String?> Function(String expiredToken)? onRefreshToken,
  }) async {
    final webhook = config.appsScriptWebhookUrl?.trim();
    var token = (overrideAccessToken ?? config.accessToken)?.trim();

    if (webhook != null && webhook.isNotEmpty) {
      final parsedWebhook = Uri.tryParse(webhook);
      final isLoopback = parsedWebhook != null &&
          (parsedWebhook.host == '127.0.0.1' || parsedWebhook.host == 'localhost');
      if (parsedWebhook == null ||
          (parsedWebhook.scheme != 'https' && !isLoopback)) {
        return false;
      }
      final client = _httpClientFactory()
        ..connectionTimeout = const Duration(seconds: 10);
      try {
        final req = await client.postUrl(parsedWebhook);
        req.headers.contentType = ContentType.json;
        req.write(
          jsonEncode({
            'googleEmail': config.googleEmail,
            'spreadsheetId': config.spreadsheetId,
            'sheetName': config.sheetName,
            'rowKey': rowKey,
            'rowLabel': rowLabel,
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

    if (token != null && token.isNotEmpty) {
      for (var attempt = 0; attempt < 2; attempt++) {
        var resolvedZeroBasedRow = excelRowIndex;
        if (resolvedZeroBasedRow == null && rowKey.trim().isNotEmpty) {
          final lookup = await _lookupRowIndexInGoogleSheet(
            spreadsheetId: config.spreadsheetId,
            sheetName: config.sheetName,
            keyColumnLetter: keyColumnLetter,
            rowKey: rowKey,
            token: token!,
          );
          if (lookup.unauthorized &&
              attempt == 0 &&
              onRefreshToken != null) {
            final nextToken = await onRefreshToken(token);
            if (nextToken != null && nextToken.isNotEmpty) {
              token = nextToken;
              continue;
            }
          }
          resolvedZeroBasedRow = lookup.rowIndex;
        }
        if (resolvedZeroBasedRow == null) {
          final keyIdx = ExcelService.columnLetterToIndex(keyColumnLetter);
          final targetIdx = ExcelService.columnLetterToIndex(targetColumnLetter);
          final labelIdx = (keyIdx == 1 || targetIdx == 1) ? 0 : 1;
          final maxCol = [
            if (rowKey.isNotEmpty) keyIdx,
            if (rowLabel.isNotEmpty) labelIdx,
            targetIdx,
          ].fold<int>(0, (a, b) => a > b ? a : b);
          final rowValues = List<String>.filled(maxCol + 1, '');
          if (rowKey.isNotEmpty) rowValues[keyIdx] = rowKey;
          if (rowLabel.isNotEmpty && rowValues[labelIdx].isEmpty) {
            rowValues[labelIdx] = rowLabel;
          }
          rowValues[targetIdx] = value;
          return appendRowsToGoogleSheet(
            config: config,
            rows: [rowValues],
            overrideAccessToken: token,
            onRefreshToken: onRefreshToken,
          );
        }

        final oneBasedRow = resolvedZeroBasedRow + 1;
        final a1Range =
            '${_quoteSheetName(config.sheetName)}!$targetColumnLetter$oneBasedRow';
        final uri = _sheetsApiBaseUri.replace(
          path:
              '/v4/spreadsheets/${config.spreadsheetId}/values/${Uri.encodeComponent(a1Range)}',
          queryParameters: const {'valueInputOption': 'USER_ENTERED'},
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
          if (res.statusCode == 401 &&
              attempt == 0 &&
              onRefreshToken != null) {
            final nextToken = await onRefreshToken(token!);
            if (nextToken != null && nextToken.isNotEmpty) {
              token = nextToken;
              continue;
            }
          }
          return res.statusCode >= 200 && res.statusCode < 300;
        } catch (_) {
          return false;
        } finally {
          client.close();
        }
      }
    }

    return false;
  }

  Future<({int? rowIndex, bool unauthorized})> _lookupRowIndexInGoogleSheet({
    required String spreadsheetId,
    required String sheetName,
    required String keyColumnLetter,
    required String rowKey,
    required String token,
  }) async {
    final target = rowKey.trim().toUpperCase();
    if (target.isEmpty) return (rowIndex: null, unauthorized: false);

    final a1Range =
        '${_quoteSheetName(sheetName)}!$keyColumnLetter:$keyColumnLetter';
    final uri = _sheetsApiBaseUri.replace(
      path:
          '/v4/spreadsheets/$spreadsheetId/values/${Uri.encodeComponent(a1Range)}',
    );
    final client = _httpClientFactory()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final req = await client.getUrl(uri);
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      final res = await req.close().timeout(const Duration(seconds: 10));
      final body = await res.transform(utf8.decoder).join();
      if (res.statusCode == 401) {
        return (rowIndex: null, unauthorized: true);
      }
      if (res.statusCode < 200 || res.statusCode >= 300) {
        return (rowIndex: null, unauthorized: false);
      }
      final parsed = jsonDecode(body) as Map<String, dynamic>;
      final values = (parsed['values'] as List<dynamic>?) ?? const [];
      for (var i = 0; i < values.length; i++) {
        final row = values[i] as List<dynamic>;
        if (row.isEmpty) continue;
        if (row.first.toString().trim().toUpperCase() == target) {
          return (rowIndex: i, unauthorized: false);
        }
      }
      return (rowIndex: null, unauthorized: false);
    } catch (_) {
      return (rowIndex: null, unauthorized: false);
    } finally {
      client.close();
    }
  }

  static String shareUrlFor({
    required String fileId,
    required SheetAccessMode mode,
    bool isDriveXlsxFile = false,
  }) {
    if (isDriveXlsxFile) {
      return 'https://drive.google.com/file/d/$fileId/view?usp=sharing';
    }
    return mode == SheetAccessMode.edit
        ? 'https://docs.google.com/spreadsheets/d/$fileId/edit?usp=sharing'
        : 'https://docs.google.com/spreadsheets/d/$fileId/view?usp=sharing';
  }

  /// Syncs Google Drive v3 sharing permissions (`anyone` reader/writer or
  /// email-restricted editors) for a linked Google Sheet or Drive `.xlsx` file.
  Future<({bool updatedRemote, String shareUrl, String message})>
      updateDriveSharePermission({
    required String fileId,
    required SheetAccessMode mode,
    String? accessToken,
    List<String> allowedEditorEmails = const [],
    bool isDriveXlsxFile = false,
    Future<String?> Function(String expiredToken)? onRefreshToken,
  }) async {
    final shareUrl = shareUrlFor(
      fileId: fileId,
      mode: mode,
      isDriveXlsxFile: isDriveXlsxFile,
    );
    var token = accessToken?.trim() ?? '';
    if (token.isEmpty) {
      return (
        updatedRemote: false,
        shareUrl: shareUrl,
        message:
            'Saved access locally. Sign in with Google Drive to update cloud link sharing.',
      );
    }

    Future<bool> attempt(String activeToken) async {
      final client = _httpClientFactory()
        ..connectionTimeout = const Duration(seconds: 12);
      try {
        final listUri = _driveExportBaseUri.replace(
          path: '/drive/v3/files/$fileId/permissions',
          queryParameters: const {
            'fields': 'permissions(id,type,role,emailAddress)',
            'supportsAllDrives': 'true',
          },
        );
        final listReq = await client.getUrl(listUri);
        listReq.headers.set(
          HttpHeaders.authorizationHeader,
          'Bearer $activeToken',
        );
        final listRes = await listReq.close().timeout(const Duration(seconds: 12));
        final listBody = await listRes.transform(utf8.decoder).join();
        if (listRes.statusCode == 401) return false;
        if (listRes.statusCode < 200 || listRes.statusCode >= 300) {
          throw GoogleSheetConnectionException(
            'Could not read Drive sharing permissions (HTTP ${listRes.statusCode}).',
            requiresAuthOrSharing:
                listRes.statusCode == 401 || listRes.statusCode == 403,
          );
        }

        final parsed = jsonDecode(listBody) as Map<String, dynamic>;
        final perms = (parsed['permissions'] as List<dynamic>? ?? const [])
            .whereType<Map<String, dynamic>>()
            .toList();

        Future<bool> deletePermission(String permId) async {
          final delUri = _driveExportBaseUri.replace(
            path: '/drive/v3/files/$fileId/permissions/$permId',
            queryParameters: const {'supportsAllDrives': 'true'},
          );
          final req = await client.deleteUrl(delUri);
          req.headers.set(
            HttpHeaders.authorizationHeader,
            'Bearer $activeToken',
          );
          final res = await req.close().timeout(const Duration(seconds: 12));
          await res.drain<void>();
          if (res.statusCode == 401) return false;
          if (res.statusCode < 200 || res.statusCode >= 300) {
            throw GoogleSheetConnectionException(
              'Could not update Drive permission (HTTP ${res.statusCode}).',
              requiresAuthOrSharing: res.statusCode == 403,
            );
          }
          return true;
        }

        Future<bool> sendJson(
          String method,
          Uri uri,
          Map<String, dynamic> payload,
        ) async {
          final req = await client.openUrl(method, uri);
          req.headers.set(
            HttpHeaders.authorizationHeader,
            'Bearer $activeToken',
          );
          req.headers.contentType = ContentType.json;
          req.write(jsonEncode(payload));
          final res = await req.close().timeout(const Duration(seconds: 12));
          await res.drain<void>();
          if (res.statusCode == 401) return false;
          if (res.statusCode < 200 || res.statusCode >= 300) {
            throw GoogleSheetConnectionException(
              'Could not save Drive sharing rule (HTTP ${res.statusCode}).',
              requiresAuthOrSharing: res.statusCode == 403,
            );
          }
          return true;
        }

        final anyonePerms = perms.where((p) => p['type'] == 'anyone').toList();

        if (mode == SheetAccessMode.restricted) {
          for (final perm in anyonePerms) {
            final id = perm['id'] as String?;
            if (id != null && id.isNotEmpty) {
              if (!await deletePermission(id)) return false;
            }
          }
          final existingWriters = perms
              .where(
                (p) =>
                    p['type'] == 'user' &&
                    (p['role'] == 'writer' || p['role'] == 'owner'),
              )
              .map((p) => (p['emailAddress'] as String? ?? '').trim().toLowerCase())
              .toSet();
          for (final rawEmail in allowedEditorEmails) {
            final clean = rawEmail.trim();
            if (!isValidGoogleEmail(clean)) continue;
            if (existingWriters.contains(clean.toLowerCase())) continue;
            final addUri = _driveExportBaseUri.replace(
              path: '/drive/v3/files/$fileId/permissions',
              queryParameters: const {
                'sendNotificationEmail': 'false',
                'supportsAllDrives': 'true',
              },
            );
            final ok = await sendJson('POST', addUri, {
              'type': 'user',
              'role': 'writer',
              'emailAddress': clean,
            });
            if (!ok) return false;
          }
        } else {
          final targetRole =
              mode == SheetAccessMode.edit ? 'writer' : 'reader';
          if (anyonePerms.isNotEmpty) {
            final first = anyonePerms.first;
            final permId = first['id'] as String? ?? '';
            if (permId.isNotEmpty && first['role'] != targetRole) {
              final patchUri = _driveExportBaseUri.replace(
                path: '/drive/v3/files/$fileId/permissions/$permId',
                queryParameters: const {'supportsAllDrives': 'true'},
              );
              final ok = await sendJson('PATCH', patchUri, {
                'role': targetRole,
              });
              if (!ok) return false;
            }
          } else {
            final createUri = _driveExportBaseUri.replace(
              path: '/drive/v3/files/$fileId/permissions',
              queryParameters: const {'supportsAllDrives': 'true'},
            );
            final ok = await sendJson('POST', createUri, {
              'type': 'anyone',
              'role': targetRole,
            });
            if (!ok) return false;
          }
        }
        return true;
      } on GoogleSheetConnectionException {
        rethrow;
      } on SocketException {
        throw const GoogleSheetConnectionException(
          'No internet connection to update Google Drive link sharing.',
          isOffline: true,
        );
      } finally {
        client.close();
      }
    }

    var succeeded = await attempt(token);
    if (!succeeded && onRefreshToken != null) {
      final refreshed = await onRefreshToken(token);
      if (refreshed != null && refreshed.trim().isNotEmpty) {
        token = refreshed.trim();
        succeeded = await attempt(token);
      }
    }
    if (!succeeded) {
      throw const GoogleSheetConnectionException(
        'Google Drive token expired. Reconnect Google Drive to update sharing.',
        requiresAuthOrSharing: true,
      );
    }

    final statusMsg = switch (mode) {
      SheetAccessMode.edit =>
        'Google link set to Anyone with link can Edit.',
      SheetAccessMode.viewOnly =>
        'Google link set to Anyone with link can View Only.',
      SheetAccessMode.restricted =>
        'Google link Restricted to owner & approved editors.',
    };
    return (updatedRemote: true, shareUrl: shareUrl, message: statusMsg);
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
          'or sign in with your Google Account.',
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

  Future<String> _mirrorPathFor(
    String spreadsheetId, {
    String? fileName,
  }) async {
    final dir = await _documentsDirectoryProvider();
    final excelDir = Directory(p.join(dir.path, 'excel_sheets'));
    if (!await excelDir.exists()) {
      await excelDir.create(recursive: true);
    }
    if (fileName != null && fileName.trim().isNotEmpty) {
      final base = fileName
          .trim()
          .replaceAll(RegExp(r'\.(xlsx|csv|xls)$', caseSensitive: false), '')
          .replaceAll(RegExp(r'[^a-zA-Z0-9_-]+'), '_')
          .replaceAll(RegExp(r'^_+|_+$'), '');
      final shortId = spreadsheetId.length > 8
          ? spreadsheetId.substring(0, 8)
          : spreadsheetId;
      final safeBase = base.isEmpty ? 'Drive_Sheet' : base;
      return p.join(excelDir.path, '${safeBase}_$shortId.xlsx');
    }
    return p.join(excelDir.path, 'gsheet_$spreadsheetId.xlsx');
  }

  String? _nullIfEmpty(String? v) {
    final t = v?.trim();
    return (t == null || t.isEmpty) ? null : t;
  }
}
