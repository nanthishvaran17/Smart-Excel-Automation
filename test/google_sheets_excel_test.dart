import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:smart_mark_scan/app.dart';
import 'package:smart_mark_scan/data/services/auth_security_service.dart';
import 'package:smart_mark_scan/data/services/excel_service.dart';
import 'package:smart_mark_scan/data/services/google_sheets_service.dart';
import 'package:smart_mark_scan/presentation/screens/setup_screen.dart';

void main() {
  setUp(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  group('GoogleSheetsService unit tests', () {
    test('extractSpreadsheetId parses URLs and raw IDs accurately', () {
      expect(
        GoogleSheetsService.extractSpreadsheetId(
          'https://docs.google.com/spreadsheets/d/1BxiMVs0XRA5nFMdKvBdBZjgmUUqptlbs74OgvE2upms/edit#gid=0',
        ),
        '1BxiMVs0XRA5nFMdKvBdBZjgmUUqptlbs74OgvE2upms',
      );
      expect(
        GoogleSheetsService.extractSpreadsheetId(
          '1BxiMVs0XRA5nFMdKvBdBZjgmUUqptlbs74OgvE2upms',
        ),
        '1BxiMVs0XRA5nFMdKvBdBZjgmUUqptlbs74OgvE2upms',
      );
      expect(GoogleSheetsService.extractSpreadsheetId('short'), isNull);
      expect(GoogleSheetsService.extractSpreadsheetId(''), isNull);
    });

    test('isValidGoogleEmail validates email format', () {
      expect(
        GoogleSheetsService.isValidGoogleEmail('user@gmail.com'),
        isTrue,
      );
      expect(GoogleSheetsService.isValidGoogleEmail('not-an-email'), isFalse);
    });

    test('createLinkedOfflineMirror creates .xlsx and persists config', () async {
      final tempDir = await Directory.systemTemp.createTemp('sms_gsheet_test_');
      addTearDown(() => tempDir.delete(recursive: true));

      final security = AuthSecurityService();
      final excel = ExcelService();
      final service = GoogleSheetsService(
        excel,
        security,
        documentsDirectoryProvider: () async => tempDir,
      );

      final outcome = await service.createLinkedOfflineMirror(
        googleEmail: 'user@gmail.com',
        sheetUrlOrId:
            'https://docs.google.com/spreadsheets/d/1AbCdEfGhIjKlMnOpQrStUvWxYz12345/edit',
      );

      expect(outcome.downloadedFromCloud, isFalse);
      expect(outcome.config.googleEmail, 'user@gmail.com');
      expect(outcome.config.spreadsheetId, '1AbCdEfGhIjKlMnOpQrStUvWxYz12345');
      expect(outcome.config.isOfflineMirror, isTrue);
      expect(File(outcome.config.localMirrorPath).existsSync(), isTrue);

      final reloaded = await service.loadSavedConfig();
      expect(reloaded?.googleEmail, 'user@gmail.com');
      expect(reloaded?.spreadsheetId, '1AbCdEfGhIjKlMnOpQrStUvWxYz12345');

      await service.disconnect();
      expect(await service.loadSavedConfig(), isNull);
    });

    test('createGoogleSpreadsheet and appendRowsToGoogleSheet call Sheets v4 API cleanly', () async {
      final prevHttp = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = prevHttp);

      final tempDir = await Directory.systemTemp.createTemp('sms_gsheet_api_');
      addTearDown(() => tempDir.delete(recursive: true));

      final calls = <String>[];
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      server.listen((req) async {
        calls.add('${req.method} ${req.uri.path}');
        final body = await utf8.decoder.bind(req).join();
        if (req.method == 'POST' && req.uri.path == '/v4/spreadsheets') {
          final parsed = jsonDecode(body) as Map<String, dynamic>;
          expect(parsed['properties']['title'], 'Expense Tracker');
          req.response
            ..statusCode = HttpStatus.ok
            ..write(
              jsonEncode({
                'spreadsheetId': 'created-sheet-999',
                'spreadsheetUrl':
                    'https://docs.google.com/spreadsheets/d/created-sheet-999/edit',
              }),
            );
          await req.response.close();
          return;
        }
        if (req.method == 'POST' && req.uri.path.contains(':append')) {
          req.response
            ..statusCode = HttpStatus.ok
            ..write('{"updates":{"updatedRows":1}}');
          await req.response.close();
          return;
        }
        req.response.statusCode = HttpStatus.notFound;
        await req.response.close();
      });

      final service = GoogleSheetsService(
        ExcelService(documentsDirectoryProvider: () async => tempDir),
        AuthSecurityService(),
        documentsDirectoryProvider: () async => tempDir,
        sheetsApiBaseUri: Uri.parse('http://127.0.0.1:${server.port}'),
      );

      final created = await service.createGoogleSpreadsheet(
        googleEmail: 'user@gmail.com',
        accessToken: 'ya29.test',
        title: 'Expense Tracker',
        sheetName: 'Sheet1',
        headers: const ['ID', 'Item', 'Amount'],
      );
      expect(created.config.spreadsheetId, 'created-sheet-999');
      expect(File(created.config.localMirrorPath).existsSync(), isTrue);
      expect(calls.any((c) => c == 'POST /v4/spreadsheets'), isTrue);
      expect(calls.any((c) => c.contains(':append')), isTrue);
    });
  });

  testWidgets(
    'SetupScreen shows Sheet Source popup and opens Google dialog',
    (tester) async {
      await tester.pumpWidget(
        const ProviderScope(
          child: SmartMarkScanApp(homeOverride: SetupScreen()),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Choose Sheet Source'));
      await tester.pumpAndSettle();

      expect(find.text('Local Excel / CSV'), findsOneWidget);
      expect(find.text('Google Account Sheet'), findsOneWidget);

      await tester.tap(find.text('Google Account Sheet'));
      await tester.pumpAndSettle();

      expect(find.text('Connect Google Account Excel'), findsOneWidget);
      expect(find.text('Google Account Email'), findsOneWidget);
      expect(find.text('Google Sheet URL or ID'), findsOneWidget);
    },
  );
}
