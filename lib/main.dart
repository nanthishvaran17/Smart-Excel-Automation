import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app.dart';

/// Bounded in-memory ring buffer of recent uncaught runtime errors for diagnostics.
final List<String> recentRuntimeErrors = <String>[];

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  FlutterError.onError = (details) {
    FlutterError.presentError(details);
    _recordRuntimeError(details.exception, details.stack);
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    _recordRuntimeError(error, stack);
    if (kDebugMode) {
      debugPrint('Uncaught async error: $error\n$stack');
    }
    return false;
  };
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  runApp(const ProviderScope(child: SmartMarkScanApp()));
}

void _recordRuntimeError(Object error, StackTrace? stack) {
  final entry = '[${DateTime.now().toIso8601String()}] $error';
  recentRuntimeErrors.add(entry);
  if (recentRuntimeErrors.length > 50) {
    recentRuntimeErrors.removeAt(0);
  }
}
