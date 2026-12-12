import 'package:flutter/services.dart';
import 'package:flutter_tts/flutter_tts.dart';

/// Reads detected marks aloud in English or Tamil for eyes-free confirmation.
class TtsVoiceService {
  final FlutterTts _tts = FlutterTts();
  bool _initialized = false;

  Future<void> speakConfirmation({
    required String registerNumber,
    required String value,
    required String languageCode,
  }) async {
    try {
      if (!_initialized) {
        await _tts.setSpeechRate(0.48);
        await _tts.setPitch(1.0);
        _initialized = true;
      }
      if (languageCode == 'ta') {
        await _tts.setLanguage('ta-IN');
        await _tts.speak('பதிவு எண் $registerNumber, மதிப்பெண் $value');
      } else {
        await _tts.setLanguage('en-IN');
        await _tts.speak('Register $registerNumber, mark $value');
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
