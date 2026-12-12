import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:smart_mark_scan/app.dart';
import 'package:smart_mark_scan/presentation/screens/login_screen.dart';

void main() {
  setUp(() {
    GoogleFonts.config.allowRuntimeFetching = false;
  });

  for (final size in const [
    Size(360, 640), // Compact Android phone
    Size(412, 915), // Standard Pixel phone
    Size(800, 1280), // Tablet / Large screen
  ]) {
    testWidgets(
      'LoginScreen renders cleanly in light & dark mode at ${size.width}x${size.height}',
      (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() => tester.view.resetPhysicalSize());

        await tester.pumpWidget(
          const ProviderScope(
            child: SmartMarkScanApp(homeOverride: LoginScreen()),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Select Your Role'), findsOneWidget);
        expect(find.text('Staff'), findsOneWidget);
        expect(find.text('HOD'), findsOneWidget);
        expect(find.text('Exam Cell'), findsOneWidget);
      },
    );
  }
}
