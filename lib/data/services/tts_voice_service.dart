import 'package:flutter/services.dart';
import 'package:flutter_tts/flutter_tts.dart';

/// Reads detected scan values aloud in English or Tamil for hands-free confirmation.
class TtsVoiceService {
  final FlutterTts _tts = FlutterTts();
  bool _initialized = false;

  Future<void> speakConfirmation({
    required String label,
    required String value,
    required String languageCode,
  }) async {
    try {
      if (!_initialized) {
        await _tts.setSpeechRate(0.48);
        await _tts.setPitch(1.0);
        _initialized = true;
      }
      final cleanLabel = label.trim();
      if (languageCode == 'ta') {
        await _tts.setLanguage('ta-IN');
        await _tts.speak(
          cleanLabel.isEmpty
              ? 'மதிப்பு $value சேமிக்கப்பட்டது'
              : '$cleanLabel, மதிப்பு $value',
        );
      } else {
        await _tts.setLanguage('en-IN');
        await _tts.speak(
          cleanLabel.isEmpty ? 'Scanned $value' : '$cleanLabel, $value',
        );
      }
    } on MissingPluginException {
      // Safe no-op in headless test environments.
    } on PlatformException {
      // Safe no-op if TTS engine unavailable on device.
    }
  }

  Future<void> stop() async {
    try {
      await _tts.stop();
    } on MissingPluginException {
      // No-op.
    } on PlatformException {
      // No-op.
    }
  }
}
