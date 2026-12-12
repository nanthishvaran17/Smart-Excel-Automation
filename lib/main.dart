import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';

import 'app.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  // Ensure zero runtime network crashes in offline examination halls.
  GoogleFonts.config.allowRuntimeFetching = false;
  runApp(const ProviderScope(child: SmartMarkScanApp()));
}
