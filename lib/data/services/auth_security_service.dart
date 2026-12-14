import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:encrypt/encrypt.dart' as enc;
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:local_auth/local_auth.dart';

import '../../domain/entities/user.dart';
import '../../domain/repositories/repositories.dart';

/// Biometric hardware & enrollment inspection result.
class BiometricCapability {
  final bool isDeviceSupported;
  final bool canCheckBiometrics;
  final bool hasFingerprint;
  final bool hasFace;
  final bool hasStrong;

  const BiometricCapability({
    required this.isDeviceSupported,
    required this.canCheckBiometrics,
    required this.hasFingerprint,
    required this.hasFace,
    required this.hasStrong,
  });

  bool get isReady =>
      isDeviceSupported &&
      (canCheckBiometrics || hasFingerprint || hasFace || hasStrong);

  String get displayLabel {
    if (hasFingerprint && hasFace) return 'Fingerprint & Face ID Ready';
    if (hasFingerprint) return 'Fingerprint Sensor Ready';
    if (hasFace) return 'Face Unlock Ready';
    if (canCheckBiometrics || isDeviceSupported) return 'Device Lock / Biometrics Ready';
    return 'PIN Lock Active';
  }
}

enum BiometricAuthStatus {
  success,
  notEnrolled,
  unavailable,
  lockedOut,
  cancelled,
  failed,
}

class BiometricAuthOutcome {
  final BiometricAuthStatus status;
  final String message;

  const BiometricAuthOutcome({
    required this.status,
    required this.message,
  });

  bool get isSuccess => status == BiometricAuthStatus.success;
}

/// Provides AES-256 encryption for marks & proof images, PIN hashing,
/// biometric lock (`local_auth`), and role-based authentication.
class AuthSecurityService implements AuthRepository {
  static const _pinHashKey = 'sms_pin_hash_v1';
  static const _pinFailedAttemptsKey = 'sms_pin_failed_attempts_v1';
  static const _pinLockoutUntilKey = 'sms_pin_lockout_until_v1';
  static const int maxFailedPinAttempts = 5;
  static const int pinLockoutSeconds = 30;
  static const _aesKeyStorageKey = 'sms_aes256_key_v1';
  static const _currentUserKey = 'sms_current_user_v1';
  static const _googleExcelConfigKey = 'sms_google_excel_config_v1';
  static const _sheetPoliciesKey = 'sms_sheet_access_policies_v1';
  static const _biometricEnabledKey = 'sms_biometric_lock_enabled_v1';
  static const _aiApiKeyStorageKey = 'sms_cloud_ai_api_key_v1';
  static const _cloudOAuthTokenPrefix = 'sms_cloud_oauth_token_v1_';
  static const _googleAccountMetaKey = 'sms_google_account_meta_v1';
  static const _googleWebClientIdKey = 'sms_google_web_client_id_v1';
  static const _excelFormattingKey = 'sms_excel_formatting_v1';
  static const _appPreferencesKey = 'sms_app_preferences_v1';
  static const _aiQuotaKey = 'sms_ai_quota_v1';
  static const _brandReportConfigKey = 'sms_brand_report_config_v1';
  static const _v2Magic = <int>[0x53, 0x4D, 0x53, 0x32]; // 'SMS2'

  final FlutterSecureStorage _secureStorage;
  final LocalAuthentication _localAuth;

  // In-memory fallback for unit/widget tests where secure storage channel is absent.
  final Map<String, String> _memoryFallback = {};

  AuthSecurityService({
    FlutterSecureStorage? secureStorage,
    LocalAuthentication? localAuth,
  })  : _secureStorage = secureStorage ?? const FlutterSecureStorage(),
        _localAuth = localAuth ?? LocalAuthentication();

  Future<String?> _readSecret(String key) async {
    try {
      final val = await _secureStorage.read(key: key);
      return val ?? _memoryFallback[key];
    } catch (_) {
      return _memoryFallback[key];
    }
  }

  Future<void> _writeSecret(String key, String value) async {
    _memoryFallback[key] = value;
    try {
      await _secureStorage.write(key: key, value: value);
    } catch (_) {
      // Fallback already persisted in memory for headless tests.
    }
  }

  Future<void> _deleteSecret(String key) async {
    _memoryFallback.remove(key);
    try {
      await _secureStorage.delete(key: key);
    } catch (_) {
      // No-op in headless tests.
    }
  }

  /// Generates or retrieves a persistent 256-bit (32-byte) AES key.
  Future<enc.Key> getOrCreateAesKey() async {
    final existing = await _readSecret(_aesKeyStorageKey);
    if (existing != null && existing.isNotEmpty) {
      return enc.Key.fromBase64(existing);
    }
    final random = Random.secure();
    final bytes = Uint8List.fromList(
      List<int>.generate(32, (_) => random.nextInt(256)),
    );
    final key = enc.Key(bytes);
    await _writeSecret(_aesKeyStorageKey, key.base64);
    return key;
  }

  ({enc.Key encKey, List<int> macKey}) _deriveSubKeys(enc.Key masterKey) {
    final encDigest = sha256.convert([...masterKey.bytes, ...utf8.encode('enc-v2')]);
    final macDigest = sha256.convert([...masterKey.bytes, ...utf8.encode('mac-v2')]);
    return (
      encKey: enc.Key(Uint8List.fromList(encDigest.bytes)),
      macKey: macDigest.bytes,
    );
  }

  /// Encrypts arbitrary bytes (e.g. cropped proof image or backup archive)
  /// using Encrypt-then-MAC: `'SMS2'` header + 16-byte IV + AES-256-CBC + 32-byte HMAC-SHA256.
  Future<Uint8List> encryptBytes(Uint8List plainBytes, {enc.Key? overrideKey}) async {
    final masterKey = overrideKey ?? await getOrCreateAesKey();
    final sub = _deriveSubKeys(masterKey);
    final iv = enc.IV.fromSecureRandom(16);
    final encrypter = enc.Encrypter(enc.AES(sub.encKey, mode: enc.AESMode.cbc));
    final encrypted = encrypter.encryptBytes(plainBytes, iv: iv);
    final mac = Hmac(sha256, sub.macKey)
        .convert([..._v2Magic, ...iv.bytes, ...encrypted.bytes])
        .bytes;

    final output = Uint8List(4 + 16 + encrypted.bytes.length + 32);
    output.setRange(0, 4, _v2Magic);
    output.setRange(4, 20, iv.bytes);
    output.setRange(20, 20 + encrypted.bytes.length, encrypted.bytes);
    output.setRange(20 + encrypted.bytes.length, output.length, mac);
    return output;
  }

  bool _constantTimeByteEquals(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }

  /// Decrypts `'SMS2'` authenticated payloads AND legacy v1 AES-256-CBC payloads.
  Future<Uint8List> decryptBytes(
    Uint8List payload, {
    enc.Key? overrideKey,
  }) async {
    if (payload.length <= 16) {
      throw ArgumentError('Encrypted payload too short');
    }
    final masterKey = overrideKey ?? await getOrCreateAesKey();

    final isV2 = payload.length > 52 &&
        payload[0] == _v2Magic[0] &&
        payload[1] == _v2Magic[1] &&
        payload[2] == _v2Magic[2] &&
        payload[3] == _v2Magic[3];
    if (isV2) {
      final sub = _deriveSubKeys(masterKey);
      final macStart = payload.length - 32;
      final authenticatedBody = payload.sublist(0, macStart);
      final providedMac = payload.sublist(macStart);
      final expectedMac = Hmac(sha256, sub.macKey).convert(authenticatedBody).bytes;
      if (!_constantTimeByteEquals(providedMac, expectedMac)) {
        throw StateError('Encrypted payload integrity verification failed.');
      }
      final iv = enc.IV(payload.sublist(4, 20));
      final cipherBytes = payload.sublist(20, macStart);
      final encrypter = enc.Encrypter(enc.AES(sub.encKey, mode: enc.AESMode.cbc));
      return Uint8List.fromList(
        encrypter.decryptBytes(enc.Encrypted(cipherBytes), iv: iv),
      );
    }

    // Legacy v1 fallback: 16-byte IV + AES-256-CBC ciphertext
    final iv = enc.IV(payload.sublist(0, 16));
    final cipherBytes = payload.sublist(16);
    final encrypter = enc.Encrypter(enc.AES(masterKey, mode: enc.AESMode.cbc));
    final decrypted = encrypter.decryptBytes(
      enc.Encrypted(cipherBytes),
      iv: iv,
    );
    return Uint8List.fromList(decrypted);
  }

  String _hashLegacyPin(String pin) {
    final digest = sha256.convert(utf8.encode('smart_mark_scan::$pin'));
    return digest.toString();
  }

  String _deriveSaltedPinHash(
    String pin,
    Uint8List saltBytes, {
    int iterations = 32000,
    String prefix = 'v3',
  }) {
    final hmac = Hmac(sha256, saltBytes);
    var current = Uint8List.fromList(utf8.encode('smart_mark_scan::$pin'));
    for (var i = 0; i < iterations; i++) {
      current = Uint8List.fromList(hmac.convert(current).bytes);
    }
    final saltB64 = base64Encode(saltBytes);
    final hashB64 = base64Encode(current);
    return '$prefix\$$saltB64\$$hashB64';
  }

  bool _constantTimeEquals(String a, String b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return diff == 0;
  }

  /// Validates that a new PIN is 4–6 numeric digits and avoids trivial patterns.
  /// Returns null when valid, or a user-friendly error message when weak/invalid.
  static String? validateNewPin(String rawPin) {
    final pin = rawPin.trim();
    if (!RegExp(r'^\d{4,6}$').hasMatch(pin)) {
      return 'Enter a 4 to 6 digit numeric PIN.';
    }
    final allSame = pin.split('').toSet().length == 1;
    if (allSame) {
      return 'Avoid repeated digits like $pin. Choose a stronger PIN.';
    }
    const commonWeak = {
      '1234',
      '4321',
      '0123',
      '3210',
      '12345',
      '54321',
      '123456',
      '654321',
      '012345',
      '1122',
      '1212',
      '2580',
    };
    if (commonWeak.contains(pin)) {
      return 'PIN $pin is too easy to guess. Choose another combination.';
    }
    return null;
  }

  @override
  Future<bool> hasPinConfigured() async {
    final hash = await _readSecret(_pinHashKey);
    return hash != null && hash.isNotEmpty;
  }

  @override
  Future<void> savePin(String pin) async {
    final clean = pin.trim();
    final validationError = validateNewPin(clean);
    if (validationError != null) {
      throw ArgumentError(validationError);
    }
    final random = Random.secure();
    final salt = Uint8List.fromList(
      List<int>.generate(16, (_) => random.nextInt(256)),
    );
    await _writeSecret(_pinHashKey, _deriveSaltedPinHash(clean, salt));
    await resetPinAttempts();
  }

  Future<int> getPinLockoutRemainingSeconds() async {
    final rawUntil = await _readSecret(_pinLockoutUntilKey);
    if (rawUntil == null || rawUntil.isEmpty) return 0;
    final untilMs = int.tryParse(rawUntil);
    if (untilMs == null) return 0;
    final remainingMs = untilMs - DateTime.now().millisecondsSinceEpoch;
    if (remainingMs <= 0) {
      await _deleteSecret(_pinLockoutUntilKey);
      return 0;
    }
    return (remainingMs / 1000).ceil();
  }

  Future<int> getFailedPinAttempts() async {
    final raw = await _readSecret(_pinFailedAttemptsKey);
    return int.tryParse(raw ?? '') ?? 0;
  }

  Future<void> resetPinAttempts() async {
    await _deleteSecret(_pinFailedAttemptsKey);
    await _deleteSecret(_pinLockoutUntilKey);
  }

  Future<int> recordFailedPinAttempt() async {
    final next = (await getFailedPinAttempts()) + 1;
    if (next >= maxFailedPinAttempts) {
      final until = DateTime.now()
          .add(const Duration(seconds: pinLockoutSeconds))
          .millisecondsSinceEpoch;
      await _writeSecret(_pinLockoutUntilKey, '$until');
      await _writeSecret(_pinFailedAttemptsKey, '0');
      return 0;
    }
    await _writeSecret(_pinFailedAttemptsKey, '$next');
    return maxFailedPinAttempts - next;
  }

  @override
  Future<bool> verifyPin(String pin) async {
    if (await getPinLockoutRemainingSeconds() > 0) {
      return false;
    }
    final clean = pin.trim();
    if (clean.isEmpty) return false;
    final stored = await _readSecret(_pinHashKey);
    if (stored == null || stored.isEmpty) {
      return false;
    }
    if (stored.startsWith('v3\$')) {
      final parts = stored.split('\$');
      if (parts.length != 3) return false;
      final saltBytes = base64Decode(parts[1]);
      final expected = _deriveSaltedPinHash(clean, saltBytes);
      return _constantTimeEquals(stored, expected);
    }
    if (stored.startsWith('v2\$')) {
      final parts = stored.split('\$');
      if (parts.length != 3) return false;
      final saltBytes = base64Decode(parts[1]);
      final expected = _deriveSaltedPinHash(
        clean,
        saltBytes,
        iterations: 4096,
        prefix: 'v2',
      );
      final ok = _constantTimeEquals(stored, expected);
      if (ok) {
        await savePin(clean);
      }
      return ok;
    }
    final ok = _constantTimeEquals(stored, _hashLegacyPin(clean));
    if (ok) {
      await savePin(clean);
    }
    return ok;
  }

  /// Detailed PIN verification with brute-force attempt tracking & lockout.
  Future<({bool ok, int remainingAttempts, int lockoutSeconds})>
      verifyPinWithLockout(String pin) async {
    final lockedFor = await getPinLockoutRemainingSeconds();
    if (lockedFor > 0) {
      return (ok: false, remainingAttempts: 0, lockoutSeconds: lockedFor);
    }
    final hasPin = await hasPinConfigured();
    if (!hasPin) {
      return (ok: false, remainingAttempts: maxFailedPinAttempts, lockoutSeconds: 0);
    }
    final ok = await verifyPin(pin);
    if (ok) {
      await resetPinAttempts();
      return (ok: true, remainingAttempts: maxFailedPinAttempts, lockoutSeconds: 0);
    }
    final remaining = await recordFailedPinAttempt();
    final newLockout = remaining == 0 ? await getPinLockoutRemainingSeconds() : 0;
    return (
      ok: false,
      remainingAttempts: remaining,
      lockoutSeconds: newLockout,
    );
  }

  /// Inspects Android / mobile biometric hardware & enrolled biometrics.
  Future<BiometricCapability> getBiometricCapability() async {
    try {
      final supported = await _localAuth.isDeviceSupported();
      final canCheck = await _localAuth.canCheckBiometrics;
      final available = await _localAuth.getAvailableBiometrics();
      return BiometricCapability(
        isDeviceSupported: supported,
        canCheckBiometrics: canCheck,
        hasFingerprint: available.contains(BiometricType.fingerprint),
        hasFace: available.contains(BiometricType.face),
        hasStrong: available.contains(BiometricType.strong),
      );
    } on MissingPluginException {
      return const BiometricCapability(
        isDeviceSupported: false,
        canCheckBiometrics: false,
        hasFingerprint: false,
        hasFace: false,
        hasStrong: false,
      );
    } on PlatformException {
      return const BiometricCapability(
        isDeviceSupported: false,
        canCheckBiometrics: false,
        hasFingerprint: false,
        hasFace: false,
        hasStrong: false,
      );
    } catch (_) {
      return const BiometricCapability(
        isDeviceSupported: false,
        canCheckBiometrics: false,
        hasFingerprint: false,
        hasFace: false,
        hasStrong: false,
      );
    }
  }

  /// Persists whether Biometric App Lock is active on launch / resume.
  Future<bool> isBiometricLockEnabled() async {
    final raw = await _readSecret(_biometricEnabledKey);
    if (raw == null) return false; // Optional lock so quick scan stays frictionless
    return raw == 'true';
  }

  Future<void> setBiometricLockEnabled(bool enabled) async {
    await _writeSecret(_biometricEnabledKey, enabled ? 'true' : 'false');
  }

  /// Detailed biometric authentication with friendly Android error mapping.
  Future<BiometricAuthOutcome> authenticateBiometricDetailed(
    String localizedReason, {
    bool biometricOnly = false,
  }) async {
    try {
      final cap = await getBiometricCapability();
      if (!cap.isDeviceSupported && !cap.canCheckBiometrics) {
        return const BiometricAuthOutcome(
          status: BiometricAuthStatus.unavailable,
          message: 'Biometric hardware unavailable — unlock using your 4-digit PIN.',
        );
      }

      final ok = await _localAuth.authenticate(
        localizedReason: localizedReason,
        biometricOnly: biometricOnly,
        sensitiveTransaction: true,
        persistAcrossBackgrounding: true,
      );
      if (ok) {
        return const BiometricAuthOutcome(
          status: BiometricAuthStatus.success,
          message: 'Biometric verification succeeded.',
        );
      }
      return const BiometricAuthOutcome(
        status: BiometricAuthStatus.cancelled,
        message: 'Verification cancelled. Tap Fingerprint again or enter PIN.',
      );
    } on MissingPluginException {
      return const BiometricAuthOutcome(
        status: BiometricAuthStatus.unavailable,
        message: 'Biometric unavailable on this device — enter your PIN.',
      );
    } catch (e) {
      final lower = e.toString().toLowerCase();
      if (lower.contains('notenrolled') || lower.contains('nobiometrics')) {
        return const BiometricAuthOutcome(
          status: BiometricAuthStatus.notEnrolled,
          message: 'No fingerprint/face enrolled in Android Settings. Use PIN or enroll in device settings.',
        );
      }
      if (lower.contains('lockedout')) {
        return const BiometricAuthOutcome(
          status: BiometricAuthStatus.lockedOut,
          message: 'Too many biometric attempts. Unlock using your PIN.',
        );
      }
      if (lower.contains('cancel')) {
        return const BiometricAuthOutcome(
          status: BiometricAuthStatus.cancelled,
          message: 'Biometric prompt cancelled.',
        );
      }
      return const BiometricAuthOutcome(
        status: BiometricAuthStatus.failed,
        message: 'Biometric authentication failed — unlock using your PIN.',
      );
    }
  }

  @override
  Future<bool> authenticateBiometric(String localizedReason) async {
    final outcome = await authenticateBiometricDetailed(localizedReason);
    return outcome.isSuccess;
  }

  @override
  Future<User?> getCurrentUser() async {
    final raw = await _readSecret(_currentUserKey);
    if (raw == null || raw.isEmpty) return null;
    return User.fromJson(jsonDecode(raw) as Map<String, dynamic>);
  }

  @override
  Future<User> loginUser({
    required String name,
    String email = '',
    Role role = Role.owner,
  }) async {
    final cleanName = name.trim().isEmpty ? 'User' : name.trim();
    final cleanEmail = email.trim();
    final stableSuffix = cleanEmail.isNotEmpty
        ? sha256
            .convert(utf8.encode(cleanEmail.toLowerCase()))
            .toString()
            .substring(0, 12)
            .toUpperCase()
        : 'LOCAL-01';
    final user = User(
      id: 'USR-$stableSuffix',
      name: cleanName,
      email: cleanEmail,
      role: role,
      biometricEnabled: false,
    );
    await _writeSecret(_currentUserKey, jsonEncode(user.toJson()));
    return user;
  }

  @override
  Future<void> logout() async {
    await _deleteSecret(_currentUserKey);
  }

  /// Persists the linked Google Account & Google Sheet configuration securely.
  Future<void> saveGoogleExcelConfigJson(String json) async {
    await _writeSecret(_googleExcelConfigKey, json);
  }

  /// Reads the linked Google Account & Google Sheet configuration, if any.
  Future<String?> readGoogleExcelConfigJson() async {
    return _readSecret(_googleExcelConfigKey);
  }

  /// Disconnects and removes the stored Google Account & Google Sheet config.
  Future<void> clearGoogleExcelConfig() async {
    await _deleteSecret(_googleExcelConfigKey);
  }

  /// Saves serialized sheet access & ownership policies map.
  Future<void> saveSheetAccessPoliciesJson(String json) async {
    await _writeSecret(_sheetPoliciesKey, json);
  }

  /// Reads serialized sheet access & ownership policies map.
  Future<String?> readSheetAccessPoliciesJson() async {
    return _readSecret(_sheetPoliciesKey);
  }

  /// Stores an optional user-provided Cloud AI (OpenAI ChatGPT / Gemini) API key securely.
  Future<void> saveAiApiKey(String apiKey) async {
    await _writeSecret(_aiApiKeyStorageKey, apiKey.trim());
  }

  Future<String?> readAiApiKey() async {
    return _readSecret(_aiApiKeyStorageKey);
  }

  Future<void> clearAiApiKey() async {
    await _deleteSecret(_aiApiKeyStorageKey);
  }

  /// Stores an OAuth2 Bearer access token for Google Drive or OneDrive backup.
  Future<void> saveCloudAccessToken(String providerName, String token) async {
    final trimmed = token.trim();
    if (trimmed.isEmpty) {
      await _deleteSecret('$_cloudOAuthTokenPrefix$providerName');
      return;
    }
    await _writeSecret('$_cloudOAuthTokenPrefix$providerName', trimmed);
  }

  Future<String?> readCloudAccessToken(String providerName) async {
    return _readSecret('$_cloudOAuthTokenPrefix$providerName');
  }

  Future<void> clearCloudAccessToken(String providerName) async {
    await _deleteSecret('$_cloudOAuthTokenPrefix$providerName');
  }

  Future<void> saveGoogleAccountMetaJson(String json) async {
    await _writeSecret(_googleAccountMetaKey, json);
  }

  Future<String?> readGoogleAccountMetaJson() async {
    return _readSecret(_googleAccountMetaKey);
  }

  Future<void> clearGoogleAccountMeta() async {
    await _deleteSecret(_googleAccountMetaKey);
  }

  Future<void> saveGoogleWebClientId(String clientId) async {
    final trimmed = clientId.trim();
    if (trimmed.isEmpty) {
      await _deleteSecret(_googleWebClientIdKey);
      return;
    }
    await _writeSecret(_googleWebClientIdKey, trimmed);
  }

  Future<String?> readGoogleWebClientId() async {
    return _readSecret(_googleWebClientIdKey);
  }

  Future<void> saveExcelFormattingJson(String json) async {
    await _writeSecret(_excelFormattingKey, json);
  }

  Future<String?> readExcelFormattingJson() async {
    return _readSecret(_excelFormattingKey);
  }

  Future<void> saveAppPreferencesJson(String json) async {
    await _writeSecret(_appPreferencesKey, json);
  }

  Future<String?> readAppPreferencesJson() async {
    return _readSecret(_appPreferencesKey);
  }

  Future<void> saveAiQuotaJson(String json) async {
    await _writeSecret(_aiQuotaKey, json);
  }

  Future<String?> readAiQuotaJson() async {
    return _readSecret(_aiQuotaKey);
  }

  Future<void> saveBrandReportConfigJson(String json) async {
    await _writeSecret(_brandReportConfigKey, json);
  }

  Future<String?> readBrandReportConfigJson() async {
    return _readSecret(_brandReportConfigKey);
  }
}
