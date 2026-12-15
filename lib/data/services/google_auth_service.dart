import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:google_sign_in/google_sign_in.dart';

import 'auth_security_service.dart';

class GoogleAccountSession {
  final String email;
  final String? displayName;
  final String? photoUrl;
  final String accessToken;
  final DateTime signedInAt;

  const GoogleAccountSession({
    required this.email,
    this.displayName,
    this.photoUrl,
    required this.accessToken,
    required this.signedInAt,
  });

  bool get hasDriveAccess => accessToken.trim().isNotEmpty;

  GoogleAccountSession copyWith({
    String? email,
    String? displayName,
    String? photoUrl,
    String? accessToken,
    DateTime? signedInAt,
  }) {
    return GoogleAccountSession(
      email: email ?? this.email,
      displayName: displayName ?? this.displayName,
      photoUrl: photoUrl ?? this.photoUrl,
      accessToken: accessToken ?? this.accessToken,
      signedInAt: signedInAt ?? this.signedInAt,
    );
  }

  Map<String, dynamic> toJson() => {
        'email': email,
        'displayName': displayName,
        'photoUrl': photoUrl,
        'signedInAt': signedInAt.toIso8601String(),
      };

  factory GoogleAccountSession.fromJson(
    Map<String, dynamic> json, {
    required String accessToken,
  }) {
    return GoogleAccountSession(
      email: json['email'] as String,
      displayName: json['displayName'] as String?,
      photoUrl: json['photoUrl'] as String?,
      accessToken: accessToken,
      signedInAt:
          DateTime.tryParse((json['signedInAt'] as String?) ?? '') ??
              DateTime.now(),
    );
  }
}

class GoogleDriveFileEntry {
  final String id;
  final String name;
  final String mimeType;
  final DateTime? modifiedTime;

  const GoogleDriveFileEntry({
    required this.id,
    required this.name,
    required this.mimeType,
    this.modifiedTime,
  });

  bool get isGoogleSpreadsheet =>
      mimeType == 'application/vnd.google-apps.spreadsheet';

  bool get isXlsxFile =>
      mimeType ==
          'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet' ||
      name.toLowerCase().endsWith('.xlsx');

  factory GoogleDriveFileEntry.fromJson(Map<String, dynamic> json) {
    final modRaw = json['modifiedTime'] as String?;
    return GoogleDriveFileEntry(
      id: json['id'] as String,
      name: (json['name'] as String?) ?? 'Untitled Sheet',
      mimeType: (json['mimeType'] as String?) ?? '',
      modifiedTime: modRaw != null ? DateTime.tryParse(modRaw) : null,
    );
  }
}

class GoogleAuthException implements Exception {
  final String message;
  final bool isConfigMissing;
  final bool requiresScopeAuthorization;

  const GoogleAuthException(
    this.message, {
    this.isConfigMissing = false,
    this.requiresScopeAuthorization = false,
  });

  @override
  String toString() => message;
}

/// Manages automatic silent & 1-tap Google Account Authentication and OAuth2
/// Authorization (`google_sign_in` v7) for Google Drive & Google Sheets,
/// including automatic `401` token refresh & retry.
class GoogleAuthService {
  static const String _envWebClientId = String.fromEnvironment(
    'GOOGLE_WEB_CLIENT_ID',
    defaultValue:
        '390009903629-jbd67ug4qr54fi5k2fati026ijm1861s.apps.googleusercontent.com',
  );

  static const List<String> driveAndSheetsScopes = [
    'email',
    'https://www.googleapis.com/auth/drive.file',
    'https://www.googleapis.com/auth/drive.readonly',
    'https://www.googleapis.com/auth/spreadsheets',
  ];

  final AuthSecurityService _security;
  final HttpClient Function() _httpClientFactory;
  final Uri _driveBaseUri;

  bool _initialized = false;
  String? _initializedServerClientId;
  GoogleSignInAccount? _currentAccount;
  GoogleAccountSession? _cachedSession;

  GoogleAuthService(
    this._security, {
    HttpClient Function()? httpClientFactory,
    Uri? driveBaseUri,
  })  : _httpClientFactory = httpClientFactory ?? HttpClient.new,
        _driveBaseUri = driveBaseUri ?? Uri.parse('https://www.googleapis.com');

  GoogleAccountSession? get currentSession => _cachedSession;

  Future<String?> readConfiguredWebClientId() async {
    final stored = await _security.readGoogleWebClientId();
    if (stored != null && stored.trim().isNotEmpty) return stored.trim();
    if (_envWebClientId.trim().isNotEmpty) return _envWebClientId.trim();
    return null;
  }

  Future<void> saveWebClientId(String clientId) async {
    await _security.saveGoogleWebClientId(clientId);
    // Allow re-initialization when the user updates their Web Client ID.
    _initialized = false;
  }

  Future<void> _ensureInitialized() async {
    final serverClientId = await readConfiguredWebClientId();
    if (_initialized && _initializedServerClientId == serverClientId) return;
    await GoogleSignIn.instance.initialize(serverClientId: serverClientId);
    _initialized = true;
    _initializedServerClientId = serverClientId;
  }

  Future<GoogleAccountSession?> _restoreCachedSession() async {
    try {
      final savedMeta = await _security.readGoogleAccountMetaJson();
      final savedToken =
          await _security.readCloudAccessToken('googleDrive') ?? '';
      if (savedMeta != null && savedMeta.isNotEmpty) {
        _cachedSession = GoogleAccountSession.fromJson(
          jsonDecode(savedMeta) as Map<String, dynamic>,
          accessToken: savedToken,
        );
        return _cachedSession;
      }
    } catch (_) {}
    return null;
  }

  /// Attempts automatic silent sign-in on startup ONLY if the user previously
  /// signed in with their Google Account. Never triggers an unprompted sign-in
  /// popup when offline or logged out.
  Future<GoogleAccountSession?> tryAutoSilentSignIn() async {
    try {
      final cached = await _restoreCachedSession();
      if (cached == null) return null;

      await _ensureInitialized().timeout(const Duration(seconds: 3));
      final attempt = GoogleSignIn.instance.attemptLightweightAuthentication();
      final account = attempt != null
          ? await attempt.timeout(const Duration(seconds: 3))
          : null;
      if (account == null) {
        return cached;
      }

      _currentAccount = account;
      String token = '';
      try {
        final authz = await account.authorizationClient
            .authorizationForScopes(driveAndSheetsScopes)
            .timeout(const Duration(seconds: 2));
        token = authz?.accessToken ?? '';
      } catch (_) {}
      if (token.isEmpty) {
        token = await _security.readCloudAccessToken('googleDrive') ?? '';
      }

      final session = GoogleAccountSession(
        email: account.email,
        displayName: account.displayName,
        photoUrl: account.photoUrl,
        accessToken: token,
        signedInAt: DateTime.now(),
      );
      _cachedSession = session;
      if (token.isNotEmpty) {
        await _security.saveCloudAccessToken('googleDrive', token);
      }
      await _security.saveGoogleAccountMetaJson(jsonEncode(session.toJson()));
      return session;
    } on MissingPluginException {
      return await _restoreCachedSession();
    } on PlatformException {
      return await _restoreCachedSession();
    } catch (_) {
      return await _restoreCachedSession();
    }
  }

  /// Opens the native Google Account picker (Authentication) and checks for
  /// existing Drive + Sheets OAuth2 authorization silently so Google Sign-In
  /// completes without hitting an immediate OAuth scope verification block.
  Future<GoogleAccountSession> signInInteractive() async {
    try {
      await _ensureInitialized().timeout(const Duration(seconds: 5));
      if (!GoogleSignIn.instance.supportsAuthenticate()) {
        throw const GoogleAuthException(
          'Interactive Google Sign-In is unavailable on this platform.',
        );
      }
      final account = await GoogleSignIn.instance
          .authenticate(scopeHint: driveAndSheetsScopes)
          .timeout(const Duration(seconds: 45));
      _currentAccount = account;

      var token = '';
      try {
        token = await _authorizeAccountScopes(
          account,
          promptIfUnauthorized: false,
        ).timeout(const Duration(seconds: 4));
      } catch (_) {
        token = await _security.readCloudAccessToken('googleDrive') ?? '';
      }

      final session = GoogleAccountSession(
        email: account.email,
        displayName: account.displayName,
        photoUrl: account.photoUrl,
        accessToken: token,
        signedInAt: DateTime.now(),
      );
      _cachedSession = session;
      if (token.isNotEmpty) {
        await _security.saveCloudAccessToken('googleDrive', token);
      }
      await _security.saveGoogleAccountMetaJson(jsonEncode(session.toJson()));
      return session;
    } on TimeoutException {
      throw const GoogleAuthException(
        'Google sign-in timed out. Use Offline Mode or check Play Services & network.',
      );
    } on GoogleAuthException {
      rethrow;
    } on GoogleSignInException catch (e) {
      if (e.code == GoogleSignInExceptionCode.canceled) {
        throw const GoogleAuthException(
          'Google sign-in was cancelled. You can retry or continue directly with Offline Mode.',
        );
      }
      if (e.code == GoogleSignInExceptionCode.clientConfigurationError) {
        throw const GoogleAuthException(
          'Google OAuth Web Client ID or SHA-1 is not configured yet. '
          'Enter your Google Cloud Web Client ID below or continue with Offline Mode.',
          isConfigMissing: true,
        );
      }
      throw GoogleAuthException(
        e.description ?? 'Google sign-in failed (${e.code.name}).',
      );
    } on MissingPluginException {
      throw const GoogleAuthException(
        'Google Sign-In plugin is unavailable in this environment.',
      );
    } on PlatformException catch (e) {
      throw GoogleAuthException(
        e.message ?? 'Google Sign-In platform error.',
      );
    }
  }

  /// Explicitly requests Drive & Sheets scope authorization when the user is
  /// already authenticated but hasn't granted Drive/Sheets consent yet.
  Future<GoogleAccountSession> authorizeDriveAndSheets() async {
    if (_currentAccount == null) {
      return signInInteractive();
    }
    try {
      final token = await _authorizeAccountScopes(
        _currentAccount!,
        promptIfUnauthorized: true,
      ).timeout(const Duration(seconds: 45));
      final updated = (_cachedSession ??
              GoogleAccountSession(
                email: _currentAccount!.email,
                displayName: _currentAccount!.displayName,
                photoUrl: _currentAccount!.photoUrl,
                accessToken: token,
                signedInAt: DateTime.now(),
              ))
          .copyWith(accessToken: token);
      _cachedSession = updated;
      await _security.saveCloudAccessToken('googleDrive', token);
      await _security.saveGoogleAccountMetaJson(jsonEncode(updated.toJson()));
      return updated;
    } on TimeoutException {
      throw const GoogleAuthException(
        'Drive & Sheets authorization timed out. Local Excel saving continues to work.',
        requiresScopeAuthorization: true,
      );
    } on GoogleSignInException catch (e) {
      final desc = e.description ?? '';
      if (e.code == GoogleSignInExceptionCode.canceled ||
          desc.contains('403') ||
          desc.toLowerCase().contains('access_denied')) {
        throw const GoogleAuthException(
          'Google blocked Drive access (Error 403 / Test mode). Add your Gmail to '
          'OAuth consent screen -> Test users in Google Cloud Console, or keep using local .xlsx.',
          requiresScopeAuthorization: true,
        );
      }
      throw GoogleAuthException(
        desc.isNotEmpty
            ? desc
            : 'Drive & Sheets authorization failed (${e.code.name}).',
        requiresScopeAuthorization: true,
      );
    }
  }

  Future<String> _authorizeAccountScopes(
    GoogleSignInAccount account, {
    required bool promptIfUnauthorized,
  }) async {
    final existing = await account.authorizationClient
        .authorizationForScopes(driveAndSheetsScopes);
    if (existing != null && existing.accessToken.isNotEmpty) {
      return existing.accessToken;
    }
    if (!promptIfUnauthorized) return '';
    final consented = await account.authorizationClient
        .authorizeScopes(driveAndSheetsScopes);
    if (consented.accessToken.isEmpty) {
      throw const GoogleAuthException(
        'Google returned an empty OAuth access token for Drive & Sheets.',
        requiresScopeAuthorization: true,
      );
    }
    return consented.accessToken;
  }

  /// Returns the latest valid OAuth token, refreshing silently when possible.
  /// When [forceRefreshAfter401] is true and [expiredToken] is supplied, clears
  /// the stale cached token and requests a fresh authorization token.
  Future<String?> getValidAccessToken({
    bool forceRefreshAfter401 = false,
    String? expiredToken,
    bool promptIfUnauthorized = false,
  }) async {
    if (_currentAccount == null) {
      await tryAutoSilentSignIn();
    }
    if (_currentAccount != null) {
      try {
        if (forceRefreshAfter401 &&
            expiredToken != null &&
            expiredToken.isNotEmpty) {
          await _currentAccount!.authorizationClient
              .clearAuthorizationToken(accessToken: expiredToken);
        }
        final refreshed = await _authorizeAccountScopes(
          _currentAccount!,
          promptIfUnauthorized: promptIfUnauthorized,
        );
        if (refreshed.isNotEmpty) {
          await _security.saveCloudAccessToken('googleDrive', refreshed);
          if (_cachedSession != null) {
            _cachedSession = _cachedSession!.copyWith(accessToken: refreshed);
          }
          return refreshed;
        }
      } catch (_) {}
    }
    if (forceRefreshAfter401) {
      return null;
    }
    final stored = await _security.readCloudAccessToken('googleDrive');
    return (stored != null && stored.trim().isNotEmpty) ? stored.trim() : null;
  }

  Future<void> signOut() async {
    _currentAccount = null;
    _cachedSession = null;
    await _security.clearCloudAccessToken('googleDrive');
    await _security.clearGoogleAccountMeta();
    try {
      await _ensureInitialized();
      await GoogleSignIn.instance.signOut();
    } catch (_) {}
  }

  Uri _buildDriveUri(String path, [Map<String, String>? queryParameters]) {
    return _driveBaseUri.replace(
      path: path,
      queryParameters: queryParameters,
    );
  }

  /// Lists Google Sheets & `.xlsx` Excel workbooks in the user's Google Drive.
  Future<List<GoogleDriveFileEntry>> listDriveWorkbooks({
    String? searchQuery,
    String? overrideToken,
  }) async {
    var token = overrideToken ?? await getValidAccessToken();
    if (token == null || token.isEmpty) {
      throw const GoogleAuthException(
        'Sign in & grant Google Drive access first.',
        requiresScopeAuthorization: true,
      );
    }

    final filterParts = <String>[
      'trashed = false',
      "(mimeType = 'application/vnd.google-apps.spreadsheet' "
          "or mimeType = 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet' "
          "or mimeType = 'text/csv' "
          "or name contains '.xlsx' "
          "or name contains '.csv')",
    ];
    final cleanQ = searchQuery
        ?.trim()
        .replaceAll('\\', '\\\\')
        .replaceAll("'", "\\'");
    if (cleanQ != null && cleanQ.isNotEmpty) {
      filterParts.add("name contains '$cleanQ'");
    }

    final uri = _buildDriveUri('/drive/v3/files', {
      'q': filterParts.join(' and '),
      'fields': 'files(id,name,mimeType,modifiedTime)',
      'orderBy': 'modifiedTime desc',
      'pageSize': '50',
      'supportsAllDrives': 'true',
      'includeItemsFromAllDrives': 'true',
    });

    for (var attempt = 0; attempt < 2; attempt++) {
      final client = _httpClientFactory()
        ..connectionTimeout = const Duration(seconds: 12);
      try {
        final req = await client.getUrl(uri);
        req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
        final res = await req.close().timeout(const Duration(seconds: 15));
        final body = await res.transform(utf8.decoder).join();
        if (res.statusCode == 401 && attempt == 0 && overrideToken == null) {
          final refreshed = await getValidAccessToken(
            forceRefreshAfter401: true,
            expiredToken: token,
          );
          if (refreshed != null && refreshed.isNotEmpty) {
            token = refreshed;
            continue;
          }
        }
        if (res.statusCode == 401 || res.statusCode == 403) {
          throw const GoogleAuthException(
            'Google Drive authorization expired or missing Drive scope. Tap "Grant Drive Access" to re-authorize.',
            requiresScopeAuthorization: true,
          );
        }
        if (res.statusCode < 200 || res.statusCode >= 300) {
          throw GoogleAuthException(
            'Google Drive returned HTTP ${res.statusCode}: $body',
          );
        }
        final parsed = jsonDecode(body) as Map<String, dynamic>;
        final rawFiles = (parsed['files'] as List<dynamic>?) ?? const [];
        return rawFiles
            .map((e) => GoogleDriveFileEntry.fromJson(e as Map<String, dynamic>))
            .toList();
      } on SocketException {
        throw const GoogleAuthException(
          'No internet connection to browse Google Drive.',
        );
      } finally {
        client.close();
      }
    }
    return const [];
  }

  /// Downloads a Google Sheet (exported as `.xlsx`) or a Drive `.xlsx` file.
  Future<Uint8List> downloadDriveWorkbookBytes(
    GoogleDriveFileEntry file, {
    String? overrideToken,
  }) async {
    var token = overrideToken ?? await getValidAccessToken();
    if (token == null || token.isEmpty) {
      throw const GoogleAuthException(
        'Sign in & grant Google Drive access first to download.',
        requiresScopeAuthorization: true,
      );
    }

    final uri = file.isGoogleSpreadsheet
        ? _buildDriveUri('/drive/v3/files/${file.id}/export', {
            'mimeType':
                'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
            'supportsAllDrives': 'true',
          })
        : _buildDriveUri('/drive/v3/files/${file.id}', {
            'alt': 'media',
            'supportsAllDrives': 'true',
          });

    for (var attempt = 0; attempt < 2; attempt++) {
      final client = _httpClientFactory()
        ..connectionTimeout = const Duration(seconds: 15);
      try {
        final req = await client.getUrl(uri);
        req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
        final res = await req.close().timeout(const Duration(seconds: 20));
        if (res.statusCode == 401 && attempt == 0 && overrideToken == null) {
          await res.drain<void>();
          final refreshed = await getValidAccessToken(
            forceRefreshAfter401: true,
            expiredToken: token,
          );
          if (refreshed != null && refreshed.isNotEmpty) {
            token = refreshed;
            continue;
          }
        }
        if (res.statusCode == 401 || res.statusCode == 403) {
          await res.drain<void>();
          throw const GoogleAuthException(
            'Access denied by Google Drive. Re-authorize Drive & Sheets access.',
            requiresScopeAuthorization: true,
          );
        }
        if (res.statusCode < 200 || res.statusCode >= 300) {
          await res.drain<void>();
          throw GoogleAuthException(
            'Failed to download "${file.name}" from Drive (HTTP ${res.statusCode}).',
          );
        }
        final builder = BytesBuilder(copy: false);
        await for (final chunk in res.timeout(const Duration(seconds: 25))) {
          builder.add(chunk);
        }
        return builder.takeBytes();
      } on SocketException {
        throw const GoogleAuthException(
          'No internet connection to download from Google Drive.',
        );
      } finally {
        client.close();
      }
    }
    throw const GoogleAuthException('Failed to download workbook from Drive.');
  }

  /// Uploads or updates an `.xlsx` workbook in the signed-in user's Google Drive.
  /// When [convertToGoogleSheet] is true, Google Drive converts the `.xlsx`
  /// directly into a native Google Spreadsheet.
  Future<String> uploadWorkbookToDrive({
    required String fileName,
    required Uint8List xlsxBytes,
    String? existingDriveFileId,
    String? overrideToken,
    bool convertToGoogleSheet = false,
  }) async {
    var token = overrideToken ?? await getValidAccessToken();
    if (token == null || token.isEmpty) {
      throw const GoogleAuthException(
        'Sign in & grant Google Drive access to upload Excel.',
        requiresScopeAuthorization: true,
      );
    }

    for (var attempt = 0; attempt < 2; attempt++) {
      final client = _httpClientFactory()
        ..connectionTimeout = const Duration(seconds: 15);
      try {
        if (!convertToGoogleSheet &&
            existingDriveFileId != null &&
            existingDriveFileId.isNotEmpty) {
          final patchUri = _buildDriveUri(
            '/upload/drive/v3/files/$existingDriveFileId',
            {
              'uploadType': 'media',
              'supportsAllDrives': 'true',
            },
          );
          final req = await client.patchUrl(patchUri);
          req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
          req.headers.set(
            'Content-Type',
            'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
          );
          req.contentLength = xlsxBytes.length;
          req.add(xlsxBytes);
          final res = await req.close().timeout(const Duration(seconds: 20));
          final body = await res.transform(utf8.decoder).join();
          if (res.statusCode == 401 && attempt == 0 && overrideToken == null) {
            final refreshed = await getValidAccessToken(
              forceRefreshAfter401: true,
              expiredToken: token,
            );
            if (refreshed != null && refreshed.isNotEmpty) {
              token = refreshed;
              continue;
            }
          }
          if (res.statusCode >= 200 && res.statusCode < 300) {
            final parsed = jsonDecode(body) as Map<String, dynamic>;
            return (parsed['id'] as String?) ?? existingDriveFileId;
          }
          if (res.statusCode == 401 || res.statusCode == 403) {
            throw const GoogleAuthException(
              'Google Drive update authorization denied. Tap "Grant Drive Access" and try again.',
              requiresScopeAuthorization: true,
            );
          }
          throw GoogleAuthException(
            'Google Drive file update failed (HTTP ${res.statusCode}).',
          );
        }

        final boundary = 'sms_xlsx_${DateTime.now().millisecondsSinceEpoch}';
        final cleanTitle = fileName.replaceAll(
          RegExp(r'\.(xlsx|csv)$', caseSensitive: false),
          '',
        );
        final metadataJson = jsonEncode({
          'name': convertToGoogleSheet
              ? cleanTitle
              : (fileName.endsWith('.xlsx') ? fileName : '$fileName.xlsx'),
          'mimeType': convertToGoogleSheet
              ? 'application/vnd.google-apps.spreadsheet'
              : 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
        });

        final bodyBuilder = BytesBuilder();
        bodyBuilder.add(utf8.encode('--$boundary\r\n'));
        bodyBuilder.add(
          utf8.encode('Content-Type: application/json; charset=UTF-8\r\n\r\n'),
        );
        bodyBuilder.add(utf8.encode('$metadataJson\r\n'));
        bodyBuilder.add(utf8.encode('--$boundary\r\n'));
        bodyBuilder.add(
          utf8.encode(
            'Content-Type: application/vnd.openxmlformats-officedocument.spreadsheetml.sheet\r\n\r\n',
          ),
        );
        bodyBuilder.add(xlsxBytes);
        bodyBuilder.add(utf8.encode('\r\n--$boundary--\r\n'));

        final postUri = _buildDriveUri(
          '/upload/drive/v3/files',
          {
            'uploadType': 'multipart',
            'supportsAllDrives': 'true',
          },
        );
        final req = await client.postUrl(postUri);
        req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
        req.headers.set(
          'Content-Type',
          'multipart/related; boundary=$boundary',
        );
        final payload = bodyBuilder.takeBytes();
        req.contentLength = payload.length;
        req.add(payload);

        final res = await req.close().timeout(const Duration(seconds: 20));
        final body = await res.transform(utf8.decoder).join();
        if (res.statusCode == 401 && attempt == 0 && overrideToken == null) {
          final refreshed = await getValidAccessToken(
            forceRefreshAfter401: true,
            expiredToken: token,
          );
          if (refreshed != null && refreshed.isNotEmpty) {
            token = refreshed;
            continue;
          }
        }
        if (res.statusCode == 401 || res.statusCode == 403) {
          throw const GoogleAuthException(
            'Google Drive upload authorization denied. Tap "Grant Drive Access" and try again.',
            requiresScopeAuthorization: true,
          );
        }
        if (res.statusCode < 200 || res.statusCode >= 300) {
          throw GoogleAuthException(
            'Google Drive Excel upload failed (HTTP ${res.statusCode}): $body',
          );
        }
        final parsed = jsonDecode(body) as Map<String, dynamic>;
        return (parsed['id'] as String?) ?? fileName;
      } on SocketException {
        throw const GoogleAuthException(
          'No internet connection to upload workbook to Google Drive.',
        );
      } finally {
        client.close();
      }
    }
    throw const GoogleAuthException('Google Drive upload failed.');
  }
}
