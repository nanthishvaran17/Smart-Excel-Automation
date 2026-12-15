import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:excel/excel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_mark_scan/app.dart';
import 'package:smart_mark_scan/data/services/auth_security_service.dart';
import 'package:smart_mark_scan/data/services/excel_service.dart';
import 'package:smart_mark_scan/data/services/google_auth_service.dart';
import 'package:smart_mark_scan/data/services/google_sheets_service.dart';
import 'package:smart_mark_scan/domain/entities/governance.dart';
import 'package:smart_mark_scan/presentation/providers/app_providers.dart';
import 'package:smart_mark_scan/presentation/widgets/google_drive_picker_sheet.dart';

Uint8List _sampleWorkbookBytes() {
  final book = Excel.createExcel();
  final sheet = book['Marks'];
  sheet.appendRow([
    TextCellValue('Register No'),
    TextCellValue('Student Name'),
    TextCellValue('External Mark (100)'),
  ]);
  sheet.appendRow([
    TextCellValue('24CS001'),
    TextCellValue('Aarav'),
    TextCellValue(''),
  ]);
  return Uint8List.fromList(book.save()!);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
      });

  test('GoogleDriveFileEntry identifies Google Sheets and .xlsx files accurately',
      () {
    final gSheet = GoogleDriveFileEntry.fromJson({
      'id': '1AbC_SheetId',
      'name': 'CS301 Marks',
      'mimeType': 'application/vnd.google-apps.spreadsheet',
      'modifiedTime': '2026-12-12T10:00:00Z',
    });
    expect(gSheet.isGoogleSpreadsheet, isTrue);
    expect(gSheet.isXlsxFile, isFalse);

    final xlsx = GoogleDriveFileEntry.fromJson({
      'id': '1XyZ_XlsxId',
      'name': 'Internal_Marks.xlsx',
      'mimeType':
          'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    });
    expect(xlsx.isGoogleSpreadsheet, isFalse);
    expect(xlsx.isXlsxFile, isTrue);
  });

  test('GoogleAuthService restores cached Google Account session silently',
      () async {
    final emptySecurity = AuthSecurityService();
    final coldAuthSvc = GoogleAuthService(emptySecurity);
    expect(await coldAuthSvc.tryAutoSilentSignIn(), isNull);

    final security = AuthSecurityService();
    await security.saveCloudAccessToken('googleDrive', 'ya29.cached-token');
    await security.saveGoogleAccountMetaJson(
      jsonEncode({
        'email': 'hod.cse@college.edu.in',
        'displayName': 'Dr. Kavitha S',
        'photoUrl': null,
        'signedInAt': '2026-12-12T09:30:00.000',
      }),
    );

    final authSvc = GoogleAuthService(security);
    final restored = await authSvc.tryAutoSilentSignIn();
    expect(restored, isNotNull);
    expect(restored!.email, 'hod.cse@college.edu.in');
    expect(restored.hasDriveAccess, isTrue);
    expect(restored.accessToken, 'ya29.cached-token');
    expect(await authSvc.getValidAccessToken(), 'ya29.cached-token');

    await authSvc.saveWebClientId('123456-web.apps.googleusercontent.com');
    expect(
      await authSvc.readConfiguredWebClientId(),
      '123456-web.apps.googleusercontent.com',
    );

    await authSvc.signOut();
    expect(await authSvc.getValidAccessToken(), isNull);
  });

  test(
      'GoogleAuthService list, download (xlsx + Sheet export), upload & PATCH verify Bearer auth',
      () async {
    final prevHttp = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = prevHttp);

    final sampleXlsx = _sampleWorkbookBytes();
    final requests = <Map<String, String>>[];
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));

    server.listen((req) async {
      final authHeader = req.headers.value(HttpHeaders.authorizationHeader) ?? '';
      requests.add({
        'method': req.method,
        'path': req.uri.path,
        'query': req.uri.query,
        'auth': authHeader,
      });

      if (authHeader != 'Bearer ya29.valid-drive') {
        req.response
          ..statusCode = HttpStatus.unauthorized
          ..write('{"error":"invalid_token"}');
        await req.response.close();
        return;
      }

      if (req.method == 'GET' && req.uri.path == '/drive/v3/files') {
        req.response
          ..statusCode = HttpStatus.ok
          ..headers.contentType = ContentType.json
          ..write(
            jsonEncode({
              'files': [
                {
                  'id': 'sheet-01',
                  'name': 'End Sem Sheet',
                  'mimeType': 'application/vnd.google-apps.spreadsheet',
                },
                {
                  'id': 'xlsx-02',
                  'name': 'Lab_Marks.xlsx',
                  'mimeType':
                      'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
                },
              ],
            }),
          );
      } else if (req.method == 'GET' &&
          req.uri.path == '/drive/v3/files/sheet-01/export') {
        req.response
          ..statusCode = HttpStatus.ok
          ..add(sampleXlsx);
      } else if (req.method == 'GET' &&
          req.uri.path == '/drive/v3/files/xlsx-02') {
        req.response
          ..statusCode = HttpStatus.ok
          ..add(sampleXlsx);
      } else if (req.method == 'POST' &&
          req.uri.path == '/upload/drive/v3/files') {
        await req.drain<void>();
        req.response
          ..statusCode = HttpStatus.ok
          ..headers.contentType = ContentType.json
          ..write(jsonEncode({'id': 'new-drive-id-99'}));
      } else if (req.method == 'PATCH' &&
          req.uri.path == '/upload/drive/v3/files/new-drive-id-99') {
        await req.drain<void>();
        req.response
          ..statusCode = HttpStatus.ok
          ..headers.contentType = ContentType.json
          ..write(jsonEncode({'id': 'new-drive-id-99'}));
      } else {
        req.response.statusCode = HttpStatus.notFound;
      }
      await req.response.close();
    });

    final security = AuthSecurityService();
    await security.saveCloudAccessToken('googleDrive', 'ya29.valid-drive');
    await security.saveGoogleAccountMetaJson(
      jsonEncode({'email': 'staff@college.edu.in'}),
    );
    final authSvc = GoogleAuthService(
      security,
      driveBaseUri: Uri.parse('http://127.0.0.1:${server.port}'),
    );

    final files = await authSvc.listDriveWorkbooks(searchQuery: 'Marks');
    expect(files.length, 2);
    expect(files.first.isGoogleSpreadsheet, isTrue);
    expect(files.last.isXlsxFile, isTrue);

    final sheetBytes = await authSvc.downloadDriveWorkbookBytes(files.first);
    final xlsxBytes = await authSvc.downloadDriveWorkbookBytes(files.last);
    expect(sheetBytes, sampleXlsx);
    expect(xlsxBytes, sampleXlsx);

    final uploadedId = await authSvc.uploadWorkbookToDrive(
      fileName: 'Lab_Marks.xlsx',
      xlsxBytes: sampleXlsx,
    );
    expect(uploadedId, 'new-drive-id-99');

    final patchedId = await authSvc.uploadWorkbookToDrive(
      fileName: 'Lab_Marks.xlsx',
      xlsxBytes: sampleXlsx,
      existingDriveFileId: uploadedId,
    );
    expect(patchedId, 'new-drive-id-99');

    expect(
      requests.every((r) => r['auth'] == 'Bearer ya29.valid-drive'),
      isTrue,
    );

    // Expired/revoked token triggers 401 cleanup + typed scope exception
    await security.saveCloudAccessToken('googleDrive', 'ya29.expired');
    await expectLater(
      authSvc.listDriveWorkbooks(),
      throwsA(
        isA<GoogleAuthException>().having(
          (e) => e.requiresScopeAuthorization,
          'requiresScopeAuthorization',
          isTrue,
        ),
      ),
    );
  });

  test(
      'GoogleSheetsService row lookup, 401 token refresh, PUT cell update & Drive OAuth export fallback',
      () async {
    final prevHttp = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = prevHttp);

    final sampleXlsx = _sampleWorkbookBytes();
    final tempDir = await Directory.systemTemp.createTemp('sms_sheets_http_');
    addTearDown(() => tempDir.delete(recursive: true));

    final callLog = <String>[];
    String? putBody;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));

    server.listen((req) async {
      final auth = req.headers.value(HttpHeaders.authorizationHeader) ?? '';
      callLog.add('${req.method} ${req.uri.path} [$auth]');

      if (req.uri.path.startsWith('/v4/spreadsheets/')) {
        if (auth != 'Bearer ya29.refreshed') {
          req.response
            ..statusCode = HttpStatus.unauthorized
            ..write('{"error":"expired"}');
          await req.response.close();
          return;
        }
        if (req.method == 'GET') {
          req.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..write(
              jsonEncode({
                'values': [
                  ['Register No'],
                  ['24CS001'],
                  ['24CS002'],
                ],
              }),
            );
        } else if (req.method == 'PUT') {
          putBody = await utf8.decoder.bind(req).join();
          req.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..write('{"updatedCells":1}');
        } else {
          req.response.statusCode = HttpStatus.badRequest;
        }
        await req.response.close();
        return;
      }

      if (req.uri.path == '/drive/v3/files/sheet-priv-1/export') {
        if (auth == 'Bearer ya29.refreshed') {
          req.response
            ..statusCode = HttpStatus.ok
            ..add(sampleXlsx);
        } else {
          req.response.statusCode = HttpStatus.unauthorized;
        }
        await req.response.close();
        return;
      }

      req.response.statusCode = HttpStatus.notFound;
      await req.response.close();
    });

    final base = Uri.parse('http://127.0.0.1:${server.port}');
    final sheetsSvc = GoogleSheetsService(
      ExcelService(documentsDirectoryProvider: () async => tempDir),
      AuthSecurityService(),
      documentsDirectoryProvider: () async => tempDir,
      sheetsApiBaseUri: base,
      driveExportBaseUri: base,
    );

    final cfg = GoogleExcelAccountConfig(
      googleEmail: 'faculty@college.edu.in',
      spreadsheetId: 'sheet-priv-1',
      sheetUrl: 'https://docs.google.com/spreadsheets/d/sheet-priv-1/edit',
      sheetName: 'End Sem Marks',
      localMirrorPath: '${tempDir.path}/mirror.xlsx',
      accessToken: 'ya29.stale',
      connectedAt: DateTime.now(),
    );

    var refreshCount = 0;
    final ok = await sheetsSvc.pushCellUpdateToGoogleSheet(
      config: cfg,
      rowKey: '24CS002',
      rowLabel: 'Bala',
      targetColumnLetter: 'C',
      value: '92',
      excelRowIndex: null,
      keyColumnLetter: 'A',
      onRefreshToken: (expired) async {
        expect(expired, 'ya29.stale');
        refreshCount++;
        return 'ya29.refreshed';
      },
    );

    expect(ok, isTrue);
    expect(refreshCount, 1);
    expect(putBody, isNotNull);
    expect(jsonDecode(putBody!)['values'], [
      ['92'],
    ]);
    expect(
      callLog.any((e) =>
          e.startsWith('PUT /v4/spreadsheets/sheet-priv-1/values/') &&
          e.contains('C3') &&
          e.contains('Bearer ya29.refreshed')),
      isTrue,
    );

    final outcome = await sheetsSvc.connectAndDownloadSheet(
      googleEmail: 'faculty@college.edu.in',
      sheetUrlOrId: 'https://docs.google.com/spreadsheets/d/sheet-priv-1/edit',
      accessToken: 'ya29.refreshed',
    );
    expect(outcome.downloadedFromCloud, isTrue);
    expect(outcome.preview.keyToRowIndex['24CS001'], 1);
  });

  test('GoogleSheetsService connectFromDriveBytes inspects & mirrors Drive .xlsx',
      () async {
    final tempDir = await Directory.systemTemp.createTemp('sms_drive_xlsx_');
    addTearDown(() => tempDir.delete(recursive: true));

    final bytes = _sampleWorkbookBytes();
    final security = AuthSecurityService();
    final sheetsSvc = GoogleSheetsService(
      ExcelService(documentsDirectoryProvider: () async => tempDir),
      security,
      documentsDirectoryProvider: () async => tempDir,
    );

    final outcome = await sheetsSvc.connectFromDriveBytes(
      googleEmail: 'faculty@gmail.com',
      driveFileId: 'drive-file-123',
      fileName: 'CS301_Drive.xlsx',
      bytes: bytes,
      isDriveXlsxFile: true,
      accessToken: 'ya29.drive-token',
    );

    expect(outcome.downloadedFromCloud, isTrue);
    expect(outcome.config.isDriveXlsxFile, isTrue);
    expect(outcome.config.googleEmail, 'faculty@gmail.com');
    expect(outcome.preview.keyToRowIndex['24CS001'], 1);
    expect(await File(outcome.config.localMirrorPath).exists(), isTrue);
  });

  testWidgets(
      'GoogleDrivePickerSheet renders Sign-In UI cleanly when signed out',
      (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    await tester.pumpWidget(
      ProviderScope(
        child: SmartMarkScanApp(
          homeOverride: Scaffold(
            body: Consumer(
              builder: (context, ref, _) => Center(
                child: FilledButton(
                  onPressed: () => showGoogleDrivePickerSheet(context, ref),
                  child: const Text('Open Drive Picker'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Open Drive Picker'));
    await tester.pumpAndSettle();

    expect(find.text('Google Account • Drive & Excel'), findsOneWidget);
    expect(find.text('Continue with Google'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'GoogleDrivePickerSheet renders Auth vs Authz UI cleanly at 360x640',
      (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    final security = AuthSecurityService();
    await tester.runAsync(() async {
      await security.saveGoogleAccountMetaJson(
        jsonEncode({
          'email': 'staff@college.edu.in',
          'displayName': 'Prof. Meena',
          'signedInAt': DateTime(2026, 12, 1).toIso8601String(),
        }),
      );
    });

    final container = ProviderContainer(
      overrides: [
        authSecurityServiceProvider.overrideWithValue(security),
      ],
    );
    addTearDown(container.dispose);

    await tester.runAsync(() async {
      await container.read(workspaceProvider.notifier).refreshGoogleAccount();
    });

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: SmartMarkScanApp(
          homeOverride: Scaffold(
            body: Consumer(
              builder: (context, ref, _) => Center(
                child: FilledButton(
                  onPressed: () => showGoogleDrivePickerSheet(context, ref),
                  child: const Text('Open Drive Picker'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Open Drive Picker'));
    await tester.pumpAndSettle();

    expect(find.text('Google Account • Drive & Excel'), findsOneWidget);
    expect(find.text('Grant Drive & Excel Access'), findsOneWidget);
    expect(find.text('Android OAuth Web Client ID (Setup)'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('GoogleSheetsService opens Drive CSV/xlsx bytes cleanly with readable filename and ExcelService edits cells', () async {
    final tempDir = await Directory.systemTemp.createTemp('sms_drive_open_edit_');
    addTearDown(() => tempDir.delete(recursive: true));

    final security = AuthSecurityService();
    final excelSvc = ExcelService(documentsDirectoryProvider: () async => tempDir);
    final sheetsSvc = GoogleSheetsService(
      excelSvc,
      security,
      documentsDirectoryProvider: () async => tempDir,
    );

    final csvBytes = Uint8List.fromList(utf8.encode('Reg,Name,Mark\n21CS101,Arun,88\n'));
    final outcome = await sheetsSvc.connectFromDriveBytes(
      googleEmail: 'user@gmail.com',
      driveFileId: 'drive-csv-id-1234',
      fileName: 'Semester_Marks.csv',
      bytes: csvBytes,
      isDriveXlsxFile: true,
      accessToken: 'ya29.test',
    );

    expect(outcome.preview.fileName, contains('Semester_Marks'));
    expect(outcome.preview.fileName.endsWith('.xlsx'), isTrue);
    expect(outcome.preview.headers, ['Reg', 'Name', 'Mark']);
    expect(outcome.preview.sampleRows.first, ['21CS101', 'Arun', '88']);

    final editedPreview = await excelSvc.updateCellDirect(
      filePath: outcome.config.localMirrorPath,
      sheetName: outcome.preview.activeSheet,
      rowIndex: 1,
      colIndex: 2,
      value: '96',
    );
    expect(editedPreview.sampleRows.first, ['21CS101', 'Arun', '96']);
  });

  test('GoogleSheetsService.updateDriveSharePermission syncs View Only, Edit, and Restricted rules', () async {
    final prevHttp = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = prevHttp);

    final tempDir = await Directory.systemTemp.createTemp('sms_drive_perms_');
    addTearDown(() => tempDir.delete(recursive: true));

    final recorded = <Map<String, dynamic>>[];
    final perms = <Map<String, dynamic>>[];
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));

    server.listen((req) async {
      final body = await utf8.decoder.bind(req).join();
      recorded.add({
        'method': req.method,
        'path': req.uri.path,
        'body': body.isEmpty ? null : jsonDecode(body),
      });
      if (req.method == 'GET' && req.uri.path.endsWith('/permissions')) {
        req.response
          ..statusCode = 200
          ..headers.contentType = ContentType.json
          ..write(jsonEncode({'permissions': perms}));
      } else if (req.method == 'POST' && req.uri.path.endsWith('/permissions')) {
        final payload = jsonDecode(body) as Map<String, dynamic>;
        final created = {
          'id': 'perm-${perms.length + 1}',
          ...payload,
        };
        perms.add(created);
        req.response
          ..statusCode = 200
          ..headers.contentType = ContentType.json
          ..write(jsonEncode(created));
      } else if (req.method == 'PATCH') {
        final permId = req.uri.path.split('/').last;
        final payload = jsonDecode(body) as Map<String, dynamic>;
        for (final p in perms) {
          if (p['id'] == permId) {
            p['role'] = payload['role'];
          }
        }
        req.response
          ..statusCode = 200
          ..headers.contentType = ContentType.json
          ..write(jsonEncode({'id': permId, ...payload}));
      } else if (req.method == 'DELETE') {
        final permId = req.uri.path.split('/').last;
        perms.removeWhere((p) => p['id'] == permId);
        req.response.statusCode = 204;
      } else {
        req.response.statusCode = 404;
      }
      await req.response.close();
    });

    final sheetsSvc = GoogleSheetsService(
      ExcelService(documentsDirectoryProvider: () async => tempDir),
      AuthSecurityService(),
      documentsDirectoryProvider: () async => tempDir,
      driveExportBaseUri: Uri.parse('http://127.0.0.1:${server.port}'),
    );

    final viewRes = await sheetsSvc.updateDriveSharePermission(
      fileId: 'sheet-xyz-1234',
      mode: SheetAccessMode.viewOnly,
      accessToken: 'tok-valid',
    );
    expect(viewRes.updatedRemote, isTrue);
    expect(viewRes.shareUrl, contains('/view?usp=sharing'));
    expect(perms.single['type'], 'anyone');
    expect(perms.single['role'], 'reader');

    final editRes = await sheetsSvc.updateDriveSharePermission(
      fileId: 'sheet-xyz-1234',
      mode: SheetAccessMode.edit,
      accessToken: 'tok-valid',
    );
    expect(editRes.updatedRemote, isTrue);
    expect(editRes.shareUrl, contains('/edit?usp=sharing'));
    expect(perms.single['role'], 'writer');

    final restrictedRes = await sheetsSvc.updateDriveSharePermission(
      fileId: 'sheet-xyz-1234',
      mode: SheetAccessMode.restricted,
      accessToken: 'tok-valid',
      allowedEditorEmails: ['editor1@gmail.com'],
    );
    expect(restrictedRes.updatedRemote, isTrue);
    expect(perms.any((p) => p['type'] == 'anyone'), isFalse);
    expect(
      perms.any(
        (p) =>
            p['type'] == 'user' &&
            p['role'] == 'writer' &&
            p['emailAddress'] == 'editor1@gmail.com',
      ),
      isTrue,
    );
    expect(recorded, isNotEmpty);
  });
}
