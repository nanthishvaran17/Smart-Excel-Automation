import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../../domain/entities/governance.dart';
import '../../domain/entities/reports.dart';
import '../../domain/entities/scanning.dart';
import '../../domain/entities/templates.dart';
import '../../domain/repositories/repositories.dart';
import '../services/auth_security_service.dart';

/// Modular Cloud Backup Adapter for Google Drive & local encrypted bundles.
abstract class CloudBackupProvider {
  CloudProviderType get providerType;
  Future<bool> isConnected();
  Future<String> uploadEncryptedArchive({
    required String fileName,
    required Uint8List encryptedBytes,
  });
}

class LocalEncryptedBackupProvider implements CloudBackupProvider {
  @override
  final CloudProviderType providerType;
  final Future<Directory> Function()? _directoryProvider;

  LocalEncryptedBackupProvider(
    this.providerType, {
    Future<Directory> Function()? directoryProvider,
  }) : _directoryProvider = directoryProvider;

  @override
  Future<bool> isConnected() async => true;

  @override
  Future<String> uploadEncryptedArchive({
    required String fileName,
    required Uint8List encryptedBytes,
  }) async {
    final dir =
        await (_directoryProvider ?? getApplicationDocumentsDirectory)();
    final backupDir = Directory(
      p.join(dir.path, 'cloud_staging', providerType.name),
    );
    if (!await backupDir.exists()) {
      await backupDir.create(recursive: true);
    }
    final outFile = File(p.join(backupDir.path, fileName));
    await outFile.writeAsBytes(encryptedBytes, flush: true);
    return outFile.path;
  }
}

/// Real Google Drive v3 multipart upload provider using OAuth2 Bearer token,
/// with optional 401 refresh callback.
class GoogleDriveRestBackupProvider implements CloudBackupProvider {
  final AuthSecurityService _security;
  final HttpClient Function() _httpClientFactory;
  final Future<String?> Function(String? expiredToken)? _onRefreshToken;

  GoogleDriveRestBackupProvider(
    this._security, {
    HttpClient Function()? httpClientFactory,
    Future<String?> Function(String? expiredToken)? onRefreshToken,
  })  : _httpClientFactory = httpClientFactory ?? HttpClient.new,
        _onRefreshToken = onRefreshToken;

  @override
  CloudProviderType get providerType => CloudProviderType.googleDrive;

  @override
  Future<bool> isConnected() async {
    final token = await _security.readCloudAccessToken(providerType.name);
    return token != null && token.trim().isNotEmpty;
  }

  @override
  Future<String> uploadEncryptedArchive({
    required String fileName,
    required Uint8List encryptedBytes,
  }) async {
    var token = await _security.readCloudAccessToken(providerType.name);
    if (token == null || token.trim().isEmpty) {
      throw StateError('Google Drive OAuth token not configured');
    }

    for (var attempt = 0; attempt < 2; attempt++) {
      final boundary = 'sms_boundary_${DateTime.now().millisecondsSinceEpoch}';
      final metadataJson = jsonEncode({
        'name': fileName,
        'mimeType': 'application/octet-stream',
      });

      final bodyBuilder = BytesBuilder();
      bodyBuilder.add(utf8.encode('--$boundary\r\n'));
      bodyBuilder.add(
        utf8.encode('Content-Type: application/json; charset=UTF-8\r\n\r\n'),
      );
      bodyBuilder.add(utf8.encode('$metadataJson\r\n'));
      bodyBuilder.add(utf8.encode('--$boundary\r\n'));
      bodyBuilder.add(
        utf8.encode('Content-Type: application/octet-stream\r\n\r\n'),
      );
      bodyBuilder.add(encryptedBytes);
      bodyBuilder.add(utf8.encode('\r\n--$boundary--\r\n'));

      final client = _httpClientFactory();
      client.connectionTimeout = const Duration(seconds: 12);
      try {
        final uri = Uri.parse(
          'https://www.googleapis.com/upload/drive/v3/files?uploadType=multipart',
        );
        final req = await client.postUrl(uri);
        req.headers.set('Authorization', 'Bearer ${token!.trim()}');
        req.headers.set(
          'Content-Type',
          'multipart/related; boundary=$boundary',
        );
        final payload = bodyBuilder.takeBytes();
        req.contentLength = payload.length;
        req.add(payload);

        final res = await req.close().timeout(const Duration(seconds: 25));
        final body = await res.transform(utf8.decoder).join();
        if (res.statusCode == 401 && attempt == 0 && _onRefreshToken != null) {
          final refreshed = await _onRefreshToken(token);
          if (refreshed != null && refreshed.trim().isNotEmpty) {
            token = refreshed.trim();
            continue;
          }
        }
        if (res.statusCode < 200 || res.statusCode >= 300) {
          throw HttpException(
            'Google Drive backup upload failed (HTTP ${res.statusCode}).',
            uri: uri,
          );
        }
        final parsed = jsonDecode(body) as Map<String, dynamic>;
        final fileId = parsed['id'] as String? ?? fileName;
        return 'gdrive://$fileId';
      } finally {
        client.close(force: true);
      }
    }
    throw StateError('Google Drive upload failed after token refresh.');
  }
}

class SyncSummary {
  final int syncedCount;
  final int pendingCount;
  final String? latestBackupPath;
  final bool uploadedToCloud;
  final String statusMessage;

  const SyncSummary({
    required this.syncedCount,
    required this.pendingCount,
    this.latestBackupPath,
    this.uploadedToCloud = false,
    this.statusMessage = 'Encrypted local staging bundle saved.',
  });
}

class RestoreBackupSummary {
  final int sessionsRestored;
  final int resultsRestored;
  final int templatesRestored;
  final int auditsRestored;
  final String exportedAt;

  const RestoreBackupSummary({
    required this.sessionsRestored,
    required this.resultsRestored,
    required this.templatesRestored,
    required this.auditsRestored,
    required this.exportedAt,
  });
}

/// Offline-first sync & encrypted cloud backup coordinator.
/// Exports full sessions, results, templates, and audit logs into AES-256-CBC+HMAC
/// `.smsbackup.enc` archives and supports full restore.
class SyncBackupRepository {
  final LocalStorageRepository _storage;
  final AuthSecurityService _security;
  final Map<CloudProviderType, CloudBackupProvider> _providers;
  final Map<CloudProviderType, CloudBackupProvider> _localFallbacks;
  final _uuid = const Uuid();

  SyncBackupRepository(
    this._storage,
    this._security, {
    Map<CloudProviderType, CloudBackupProvider>? providers,
    Future<Directory> Function()? directoryProvider,
    Future<String?> Function(String? expiredToken)? onRefreshGoogleToken,
  })  : _localFallbacks = {
          CloudProviderType.googleDrive: LocalEncryptedBackupProvider(
            CloudProviderType.googleDrive,
            directoryProvider: directoryProvider,
          ),
          CloudProviderType.oneDrive: LocalEncryptedBackupProvider(
            CloudProviderType.oneDrive,
            directoryProvider: directoryProvider,
          ),
          CloudProviderType.localBundle: LocalEncryptedBackupProvider(
            CloudProviderType.localBundle,
            directoryProvider: directoryProvider,
          ),
        },
        _providers = providers ??
            {
              CloudProviderType.googleDrive: GoogleDriveRestBackupProvider(
                _security,
                onRefreshToken: onRefreshGoogleToken,
              ),
              CloudProviderType.localBundle: LocalEncryptedBackupProvider(
                CloudProviderType.localBundle,
                directoryProvider: directoryProvider,
              ),
            };

  Future<bool> isCloudProviderConnected(CloudProviderType type) async {
    if (type == CloudProviderType.localBundle) return true;
    final provider = _providers[type];
    return provider != null ? await provider.isConnected() : false;
  }

  Future<void> queueForSync({
    required String payloadType,
    required String referenceId,
    CloudProviderType provider = CloudProviderType.googleDrive,
  }) async {
    await _storage.enqueueSyncItem(
      SyncQueueItem(
        id: _uuid.v4(),
        payloadType: payloadType,
        referenceId: referenceId,
        provider: provider,
        queuedAt: DateTime.now(),
      ),
    );
  }

  /// Creates an authenticated AES-256 encrypted JSON backup of all sessions,
  /// full scan results, templates, and audit entries; uploads via OAuth if
  /// connected/online, or stages locally for offline sync.
  Future<SyncSummary> runEncryptedBackupAndSync(
    CloudProviderType providerType,
  ) async {
    final pending = await _storage.getPendingSyncItems();
    final sessions = await _storage.getSessions();
    final allResults = await _storage.searchResults('');
    final areaTemplates = await _storage.getAreaTemplates();
    final tableTemplates = await _storage.getTableTemplates();
    final auditEntries = await _storage.getAuditEntries();

    final payload = {
      'version': 2,
      'exportedAt': DateTime.now().toIso8601String(),
      'provider': providerType.name,
      'sessions': sessions.map((s) => s.toJson()).toList(),
      'results': allResults.map((r) => r.toJson()).toList(),
      'areaTemplates': areaTemplates.map((t) => t.toJson()).toList(),
      'tableTemplates': tableTemplates.map((t) => t.toJson()).toList(),
      'auditEntries': auditEntries.map((a) => a.toJson()).toList(),
    };

    final plainBytes = Uint8List.fromList(utf8.encode(jsonEncode(payload)));
    final encryptedBytes = await _security.encryptBytes(plainBytes);

    final stamp = DateTime.now().millisecondsSinceEpoch;
    final fileName = 'smart_excel_scan_backup_$stamp.smsbackup.enc';

    // Always stage local encrypted bundle first so zero data is lost offline.
    final localFallback =
        _localFallbacks[providerType] ?? _localFallbacks[CloudProviderType.localBundle]!;
    final localPath = await localFallback.uploadEncryptedArchive(
      fileName: fileName,
      encryptedBytes: encryptedBytes,
    );

    var uploadedToCloud = false;
    var finalLocation = localPath;
    var statusMessage =
        'Offline / no OAuth token — full encrypted backup staged locally.';
    String? cloudFailureMessage;

    final cloudAdapter = _providers[providerType];
    if (providerType != CloudProviderType.localBundle &&
        cloudAdapter != null &&
        await cloudAdapter.isConnected()) {
      try {
        finalLocation = await cloudAdapter.uploadEncryptedArchive(
          fileName: fileName,
          encryptedBytes: encryptedBytes,
        );
        uploadedToCloud = true;
        statusMessage =
            'Encrypted backup uploaded to ${providerType.label} ($finalLocation).';
      } catch (e) {
        cloudFailureMessage = e.toString();
        statusMessage =
            'Cloud upload unavailable. Full encrypted backup staged locally.';
      }
    }

    var synced = 0;
    if (uploadedToCloud) {
      for (final item in pending.where((i) => i.provider == providerType)) {
        await _storage.markSyncItemCompleted(item.id);
        synced++;
      }
      for (final session in sessions) {
        if (!session.isSynced) {
          await _storage.saveSession(session.copyWith(isSynced: true));
        }
      }
    } else if (providerType == CloudProviderType.localBundle) {
      for (final item in pending.where((i) => i.provider == CloudProviderType.localBundle)) {
        await _storage.markSyncItemCompleted(item.id);
        synced++;
      }
    } else if (cloudFailureMessage != null) {
      for (final item in pending.where((i) => i.provider == providerType)) {
        await _storage.updateSyncItemFailure(
          id: item.id,
          retryCount: item.retryCount + 1,
          lastError: cloudFailureMessage,
        );
      }
    }

    final remaining = await _storage.getPendingSyncItems();
    return SyncSummary(
      syncedCount: synced,
      pendingCount: remaining.length,
      latestBackupPath: finalLocation,
      uploadedToCloud: uploadedToCloud,
      statusMessage: statusMessage,
    );
  }

  /// Decrypts and restores a `.smsbackup.enc` archive back into SQLite.
  Future<RestoreBackupSummary> restoreFromEncryptedBackup(
    Uint8List encryptedBytes,
  ) async {
    final plainBytes = await _security.decryptBytes(encryptedBytes);
    final decoded = jsonDecode(utf8.decode(plainBytes)) as Map<String, dynamic>;

    var sessionsRestored = 0;
    for (final raw in (decoded['sessions'] as List<dynamic>? ?? const [])) {
      if (raw is Map<String, dynamic>) {
        await _storage.saveSession(ScanSession.fromJson(raw));
        sessionsRestored++;
      }
    }

    var resultsRestored = 0;
    for (final raw in (decoded['results'] as List<dynamic>? ?? const [])) {
      if (raw is Map<String, dynamic>) {
        await _storage.saveScanResult(ScanResult.fromJson(raw));
        resultsRestored++;
      }
    }

    var templatesRestored = 0;
    for (final raw in (decoded['areaTemplates'] as List<dynamic>? ?? const [])) {
      if (raw is Map<String, dynamic>) {
        await _storage.saveAreaTemplate(AreaTemplate.fromJson(raw));
        templatesRestored++;
      }
    }
    for (final raw in (decoded['tableTemplates'] as List<dynamic>? ?? const [])) {
      if (raw is Map<String, dynamic>) {
        await _storage.saveTableTemplate(TableTemplate.fromJson(raw));
        templatesRestored++;
      }
    }

    var auditsRestored = 0;
    for (final raw in (decoded['auditEntries'] as List<dynamic>? ?? const [])) {
      if (raw is Map<String, dynamic>) {
        await _storage.addAuditEntry(AuditEntry.fromJson(raw));
        auditsRestored++;
      }
    }

    return RestoreBackupSummary(
      sessionsRestored: sessionsRestored,
      resultsRestored: resultsRestored,
      templatesRestored: templatesRestored,
      auditsRestored: auditsRestored,
      exportedAt: decoded['exportedAt'] as String? ?? '',
    );
  }
}
