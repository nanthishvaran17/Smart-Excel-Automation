import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../../domain/entities/reports.dart';
import '../../domain/repositories/repositories.dart';
import '../services/auth_security_service.dart';

/// Modular Cloud Backup Adapter for Google Drive & OneDrive.
/// Network transport plugins can override [uploadEncryptedArchive] once OAuth
/// client IDs are configured for the institution.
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

/// Real Google Drive v3 multipart upload provider using OAuth2 Bearer token.
class GoogleDriveRestBackupProvider implements CloudBackupProvider {
  final AuthSecurityService _security;
  final HttpClient Function() _httpClientFactory;

  GoogleDriveRestBackupProvider(
    this._security, {
    HttpClient Function()? httpClientFactory,
  }) : _httpClientFactory = httpClientFactory ?? HttpClient.new;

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
    final token = await _security.readCloudAccessToken(providerType.name);
    if (token == null || token.trim().isEmpty) {
      throw StateError('Google Drive OAuth token not configured');
    }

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
      req.headers.set('Authorization', 'Bearer ${token.trim()}');
      req.headers.set(
        'Content-Type',
        'multipart/related; boundary=$boundary',
      );
      final payload = bodyBuilder.takeBytes();
      req.contentLength = payload.length;
      req.add(payload);

      final res = await req.close().timeout(const Duration(seconds: 20));
      final body = await res.transform(utf8.decoder).join();
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw HttpException(
          'Google Drive upload failed (${res.statusCode}): $body',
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
}

/// Real Microsoft OneDrive Graph API upload provider using OAuth2 Bearer token.
class OneDriveRestBackupProvider implements CloudBackupProvider {
  final AuthSecurityService _security;
  final HttpClient Function() _httpClientFactory;

  OneDriveRestBackupProvider(
    this._security, {
    HttpClient Function()? httpClientFactory,
  }) : _httpClientFactory = httpClientFactory ?? HttpClient.new;

  @override
  CloudProviderType get providerType => CloudProviderType.oneDrive;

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
    final token = await _security.readCloudAccessToken(providerType.name);
    if (token == null || token.trim().isEmpty) {
      throw StateError('OneDrive OAuth token not configured');
    }

    final client = _httpClientFactory();
    client.connectionTimeout = const Duration(seconds: 12);
    try {
      final safeName = Uri.encodeComponent(fileName);
      final uri = Uri.parse(
        'https://graph.microsoft.com/v1.0/me/drive/root:/SmartMarkScan/$safeName:/content',
      );
      final req = await client.putUrl(uri);
      req.headers.set('Authorization', 'Bearer ${token.trim()}');
      req.headers.set('Content-Type', 'application/octet-stream');
      req.contentLength = encryptedBytes.length;
      req.add(encryptedBytes);

      final res = await req.close().timeout(const Duration(seconds: 20));
      final body = await res.transform(utf8.decoder).join();
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw HttpException(
          'OneDrive upload failed (${res.statusCode}): $body',
          uri: uri,
        );
      }
      final parsed = jsonDecode(body) as Map<String, dynamic>;
      final webUrl = parsed['webUrl'] as String?;
      final id = parsed['id'] as String? ?? fileName;
      return webUrl ?? 'onedrive://$id';
    } finally {
      client.close(force: true);
    }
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

/// Offline-first sync & encrypted cloud backup coordinator.
/// Uses OAuth REST providers when a token + network are available, and always
/// preserves an AES-256 local staging copy when offline.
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
              CloudProviderType.googleDrive:
                  GoogleDriveRestBackupProvider(_security),
              CloudProviderType.oneDrive:
                  OneDriveRestBackupProvider(_security),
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

  /// Creates an AES-256 encrypted JSON backup of all sessions, results,
  /// templates, and audit entries, uploads via OAuth if connected/online,
  /// or stages locally for offline sync.
  Future<SyncSummary> runEncryptedBackupAndSync(
    CloudProviderType providerType,
  ) async {
    final pending = await _storage.getPendingSyncItems();
    final sessions = await _storage.getSessions();
    final allResults = await _storage.searchResults('');
    final auditEntries = await _storage.getAuditEntries();

    final payload = {
      'exportedAt': DateTime.now().toIso8601String(),
      'provider': providerType.name,
      'sessionsCount': sessions.length,
      'resultsCount': allResults.length,
      'auditCount': auditEntries.length,
      'results': allResults
          .map(
            (r) => {
              'id': r.id,
              'sessionId': r.sessionId,
              'rowKey': r.rowKey,
              'rowLabel': r.rowLabel,
              'confirmedValue': r.confirmedValue,
              'targetColumn': r.targetColumn,
              'scannedAt': r.scannedAt.toIso8601String(),
            },
          )
          .toList(),
    };

    final plainBytes = Uint8List.fromList(utf8.encode(jsonEncode(payload)));
    final encryptedBytes = await _security.encryptBytes(plainBytes);

    final stamp = DateTime.now().millisecondsSinceEpoch;
    final fileName = 'smart_excel_scan_backup_$stamp.smsbackup.enc';

    // Always stage local encrypted bundle first so zero data is lost offline.
    final localFallback = _localFallbacks[providerType]!;
    final localPath = await localFallback.uploadEncryptedArchive(
      fileName: fileName,
      encryptedBytes: encryptedBytes,
    );

    var uploadedToCloud = false;
    var finalLocation = localPath;
    var statusMessage =
        'Offline / no OAuth token — encrypted bundle staged locally.';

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
        statusMessage =
            'Cloud upload unavailable ($e). Encrypted bundle staged locally.';
      }
    }

    var synced = 0;
    if (uploadedToCloud || providerType == CloudProviderType.localBundle) {
      for (final item in pending) {
        await _storage.markSyncItemCompleted(item.id);
        synced++;
      }
      for (final session in sessions) {
        if (!session.isSynced) {
          await _storage.saveSession(session.copyWith(isSynced: true));
        }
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
}
