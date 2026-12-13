import 'package:flutter/services.dart';
import 'package:speech_to_text/speech_to_text.dart';

/// #7 Hands-free voice dictation service wrapping `speech_to_text`.
/// Safely falls back when running in headless tests or devices without Speech APIs.
class VoiceEntryService {
  final SpeechToText _speech = SpeechToText();
  bool _initialized = false;
  bool _available = false;

  bool get isListening => _speech.isListening;
  bool get isAvailable => _available;

  Future<bool> initialize({
    void Function(String status)? onStatus,
    void Function(String error)? onError,
  }) async {
    if (_initialized) return _available;
    try {
      _available = await _speech.initialize(
        onStatus: onStatus,
        onError: (e) => onError?.call(e.errorMsg),
      );
      _initialized = true;
      return _available;
    } on MissingPluginException {
      _initialized = true;
      _available = false;
      return false;
    } on PlatformException {
      _initialized = true;
      _available = false;
      return false;
    } catch (_) {
      _initialized = true;
      _available = false;
      return false;
    }
  }

  Future<void> startListening({
    required void Function(String words, bool isFinal) onResult,
    String localeId = 'en_IN',
  }) async {
    final ok = await initialize();
    if (!ok) return;
    await _speech.listen(
      localeId: localeId,
      listenOptions: SpeechListenOptions(
        listenMode: ListenMode.dictation,
        partialResults: true,
        cancelOnError: true,
      ),
      onResult: (res) => onResult(res.recognizedWords, res.finalResult),
    );
  }

  Future<void> stop() async {
    try {
      await _speech.stop();
    } catch (_) {}
  }
}
