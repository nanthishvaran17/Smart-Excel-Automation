import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

/// Listens for files opened via Android "Open With" or "Share to Smart Excel".
class IncomingFileService {
  static const MethodChannel _channel = MethodChannel('smart_excel/incoming_files');

  Future<String?> consumeInitialIncomingFile() async {
    if (!Platform.isAndroid && !Platform.isIOS) return null;
    try {
      final path = await _channel.invokeMethod<String>('getInitialIncomingFile');
      if (path != null && path.trim().isNotEmpty && await File(path).exists()) {
        return path;
      }
    } catch (_) {}
    return null;
  }

  void listenForIncomingFiles(void Function(String filePath) onFile) {
    if (!Platform.isAndroid && !Platform.isIOS) return;
    try {
      _channel.setMethodCallHandler((call) async {
        if (call.method == 'onIncomingFile') {
          final path = call.arguments as String?;
          if (path != null && path.trim().isNotEmpty) {
            onFile(path);
          }
        }
      });
    } catch (_) {}
  }

  static String fileNameOf(String filePath) => p.basename(filePath);
}
