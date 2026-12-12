import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:smart_mark_scan/app.dart';
import 'package:smart_mark_scan/data/services/auth_security_service.dart';
import 'package:smart_mark_scan/data/services/excel_service.dart';
import 'package:smart_mark_scan/data/services/google_sheets_service.dart';
import 'package:smart_mark_scan/domain/entities/academic.dart';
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
        GoogleSheetsService.isValidGoogleEmail('faculty@college.edu.in'),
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
        googleEmail: 'hod.cse@gmail.com',
        sheetUrlOrId:
            'https://docs.google.com/spreadsheets/d/1AbCdEfGhIjKlMnOpQrStUvWxYz12345/edit',
        students: const [
          Student(
            id: 'S1',
            registerNumber: '24CS001',
            name: 'Aarav Krishnan',
            department: 'CSE',
          ),
        ],
      );

      expect(outcome.downloadedFromCloud, isFalse);
      expect(outcome.config.googleEmail, 'hod.cse@gmail.com');
      expect(outcome.config.spreadsheetId, '1AbCdEfGhIjKlMnOpQrStUvWxYz12345');
      expect(outcome.config.isOfflineMirror, isTrue);
      expect(File(outcome.config.localMirrorPath).existsSync(), isTrue);

      final reloaded = await service.loadSavedConfig();
      expect(reloaded?.googleEmail, 'hod.cse@gmail.com');
      expect(reloaded?.spreadsheetId, '1AbCdEfGhIjKlMnOpQrStUvWxYz12345');

      await service.disconnect();
      expect(await service.loadSavedConfig(), isNull);
    });
  });

  testWidgets(
    'SetupScreen shows Normal vs Google Account Excel popup and opens Google dialog',
    (tester) async {
      await tester.pumpWidget(
        const ProviderScope(
          child: SmartMarkScanApp(homeOverride: SetupScreen()),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Choose Excel Source'));
      await tester.pumpAndSettle();

      expect(find.text('Normal Local Excel (.xlsx)'), findsOneWidget);
      expect(find.text('Google Account Excel'), findsOneWidget);

      await tester.tap(find.text('Google Account Excel'));
      await tester.pumpAndSettle();

      expect(find.text('Connect Google Account Excel'), findsOneWidget);
      expect(find.text('Google Account Email'), findsOneWidget);
      expect(find.text('Google Sheet URL or ID'), findsOneWidget);
    },
  );
}
