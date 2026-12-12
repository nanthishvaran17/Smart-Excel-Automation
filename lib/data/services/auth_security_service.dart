import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:encrypt/encrypt.dart' as enc;
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:local_auth/local_auth.dart';

import '../../domain/entities/user.dart';
import '../../domain/repositories/repositories.dart';

/// Optional Firebase/SSO adapter hook so college institutional auth can plug in
/// without coupling offline mode to network availability.
abstract class CloudAuthAdapter {
  Future<User?> signInWithInstitutionalSso({
    required String email,
    required String password,
  });
}

/// Provides AES-256 encryption for marks & proof images, PIN hashing,
/// biometric lock (`local_auth`), and role-based authentication.
class AuthSecurityService implements AuthRepository {
  static const _pinHashKey = 'sms_pin_hash_v1';
  static const _aesKeyStorageKey = 'sms_aes256_key_v1';
  static const _currentUserKey = 'sms_current_user_v1';

  final FlutterSecureStorage _secureStorage;
  final LocalAuthentication _localAuth;
  final CloudAuthAdapter? cloudAuthAdapter;

  // In-memory fallback for unit/widget tests where secure storage channel is absent.
  final Map<String, String> _memoryFallback = {};

  AuthSecurityService({
    FlutterSecureStorage? secureStorage,
    LocalAuthentication? localAuth,
    this.cloudAuthAdapter,
  })  : _secureStorage = secureStorage ?? const FlutterSecureStorage(),
        _localAuth = localAuth ?? LocalAuthentication();

  Future<String?> _readSecret(String key) async {
    try {
      return await _secureStorage.read(key: key);
    } on MissingPluginException {
      return _memoryFallback[key];
    } on PlatformException {
      return _memoryFallback[key];
    }
  }

  Future<void> _writeSecret(String key, String value) async {
    _memoryFallback[key] = value;
    try {
      await _secureStorage.write(key: key, value: value);
    } on MissingPluginException {
      // Fallback already persisted in memory for headless tests.
    } on PlatformException {
      // Fallback already persisted in memory.
    }
  }

  Future<void> _deleteSecret(String key) async {
    _memoryFallback.remove(key);
    try {
      await _secureStorage.delete(key: key);
    } on MissingPluginException {
      // No-op in headless tests.
    } on PlatformException {
      // No-op.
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

  /// Encrypts arbitrary bytes (e.g. cropped proof image or backup archive)
  /// with AES-256-CBC and prepends the 16-byte random IV.
  Future<Uint8List> encryptBytes(Uint8List plainBytes, {enc.Key? overrideKey}) async {
    final key = overrideKey ?? await getOrCreateAesKey();
    final iv = enc.IV.fromSecureRandom(16);
    final encrypter = enc.Encrypter(enc.AES(key, mode: enc.AESMode.cbc));
    final encrypted = encrypter.encryptBytes(plainBytes, iv: iv);
    final output = Uint8List(16 + encrypted.bytes.length);
    output.setRange(0, 16, iv.bytes);
    output.setRange(16, output.length, encrypted.bytes);
    return output;
  }

  /// Decrypts AES-256-CBC payload produced by [encryptBytes].
  Future<Uint8List> decryptBytes(
    Uint8List cipherWithIv, {
    enc.Key? overrideKey,
  }) async {
    if (cipherWithIv.length <= 16) {
      throw ArgumentError('Encrypted payload too short');
    }
    final key = overrideKey ?? await getOrCreateAesKey();
    final iv = enc.IV(cipherWithIv.sublist(0, 16));
    final cipherBytes = cipherWithIv.sublist(16);
    final encrypter = enc.Encrypter(enc.AES(key, mode: enc.AESMode.cbc));
    final decrypted = encrypter.decryptBytes(
      enc.Encrypted(cipherBytes),
      iv: iv,
    );
    return Uint8List.fromList(decrypted);
  }

  Future<String> encryptText(String plainText, {enc.Key? overrideKey}) async {
    final bytes = Uint8List.fromList(utf8.encode(plainText));
    final encrypted = await encryptBytes(bytes, overrideKey: overrideKey);
    return base64Encode(encrypted);
  }

  Future<String> decryptText(String base64Cipher, {enc.Key? overrideKey}) async {
    final cipherWithIv = base64Decode(base64Cipher);
    final decrypted = await decryptBytes(cipherWithIv, overrideKey: overrideKey);
    return utf8.decode(decrypted);
  }

  String _hashPin(String pin) {
    final digest = sha256.convert(utf8.encode('smart_mark_scan::$pin'));
    return digest.toString();
  }

  @override
  Future<bool> hasPinConfigured() async {
    final hash = await _readSecret(_pinHashKey);
    return hash != null && hash.isNotEmpty;
  }

  @override
  Future<void> savePin(String pin) async {
    await _writeSecret(_pinHashKey, _hashPin(pin.trim()));
  }

  @override
  Future<bool> verifyPin(String pin) async {
    final stored = await _readSecret(_pinHashKey);
    if (stored == null || stored.isEmpty) {
      // Default demo PIN 1234 until staff sets a custom PIN.
      return pin.trim() == '1234';
    }
    return stored == _hashPin(pin.trim());
  }

  @override
  Future<bool> authenticateBiometric(String localizedReason) async {
    try {
      final supported = await _localAuth.isDeviceSupported();
      final canCheck = await _localAuth.canCheckBiometrics;
      if (!supported && !canCheck) return false;
      return await _localAuth.authenticate(
        localizedReason: localizedReason,
        options: const AuthenticationOptions(
          biometricOnly: false,
          stickyAuth: true,
          useErrorDialogs: true,
        ),
      );
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<User?> getCurrentUser() async {
    final raw = await _readSecret(_currentUserKey);
    if (raw == null || raw.isEmpty) return null;
    return User.fromJson(jsonDecode(raw) as Map<String, dynamic>);
  }

  @override
  Future<User> loginWithRole({
    required Role role,
    required String name,
    required String department,
  }) async {
    final user = User(
      id: 'USR-${role.name.toUpperCase()}-01',
      name: name.trim().isEmpty ? '${role.displayName} User' : name.trim(),
      email: '${role.name}@college.edu.in',
      role: role,
      department: department.trim().isEmpty ? 'Computer Science' : department.trim(),
      biometricEnabled: true,
    );
    await _writeSecret(_currentUserKey, jsonEncode(user.toJson()));
    return user;
  }

  @override
  Future<void> logout() async {
    await _deleteSecret(_currentUserKey);
  }
}
