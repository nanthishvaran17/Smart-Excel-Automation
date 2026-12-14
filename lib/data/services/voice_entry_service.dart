import 'package:flutter/services.dart';
import 'package:speech_to_text/speech_to_text.dart';

import 'permission_service.dart';

/// Hands-free voice dictation service wrapping `speech_to_text`.
/// Safely falls back when running in headless tests or devices without Speech APIs.
class VoiceEntryService {
  final SpeechToText _speech = SpeechToText();
  final PermissionService _permissions;
  bool _available = false;

  VoiceEntryService({PermissionService? permissionService})
      : _permissions = permissionService ?? PermissionService();

  bool get isListening => _speech.isListening;
  bool get isAvailable => _available;

  static String speechLocaleForApp(String languageCode) {
    switch (languageCode) {
      case 'ta':
        return 'ta_IN';
      case 'hi':
        return 'hi_IN';
      case 'es':
        return 'es_ES';
      case 'ar':
        return 'ar_SA';
      case 'fr':
        return 'fr_FR';
      default:
        return 'en_IN';
    }
  }

  Future<bool> initialize({
    void Function(String status)? onStatus,
    void Function(String error)? onError,
  }) async {
    if (_available) return true;
    try {
      final perm = await _permissions.ensureMicrophonePermission();
      if (perm != AppPermissionStatus.granted) {
        onError?.call('Microphone permission is required for voice entry.');
        return false;
      }
      _available = await _speech.initialize(
        onStatus: onStatus,
        onError: (e) => onError?.call(e.errorMsg),
      );
      return _available;
    } on MissingPluginException {
      _available = false;
      return false;
    } on PlatformException {
      _available = false;
      return false;
    } catch (_) {
      _available = false;
      return false;
    }
  }

  Future<void> startListening({
    required void Function(String words, bool isFinal) onResult,
    void Function(String status)? onStatus,
    void Function(String error)? onError,
    String localeId = 'en_IN',
  }) async {
    final ok = await initialize(onStatus: onStatus, onError: onError);
    if (!ok) return;
    try {
      await _speech.listen(
        // ignore: deprecated_member_use
        localeId: localeId,
        listenOptions: SpeechListenOptions(
          listenMode: ListenMode.dictation,
          partialResults: true,
          cancelOnError: true,
        ),
        onResult: (res) => onResult(res.recognizedWords, res.finalResult),
      );
    } catch (e) {
      onError?.call(e.toString());
    }
  }

  Future<void> stop() async {
    try {
      await _speech.stop();
    } catch (_) {}
  }
}
