/// Cloud sync queue & provider types for Smart Excel Scan.

enum CloudProviderType {
  googleDrive,
  oneDrive,
  localBundle;

  String get label {
    switch (this) {
      case CloudProviderType.googleDrive:
        return 'Google Drive';
      case CloudProviderType.oneDrive:
        return 'OneDrive';
      case CloudProviderType.localBundle:
        return 'Local Bundle';
    }
  }
}

class SyncQueueItem {
  final String id;
  final String payloadType; // session, result, proof_image, excel_file
  final String referenceId;
  final CloudProviderType provider;
  final bool isCompleted;
  final int retryCount;
  final String? lastError;
  final DateTime queuedAt;

  const SyncQueueItem({
    required this.id,
    required this.payloadType,
    required this.referenceId,
    required this.provider,
    this.isCompleted = false,
    this.retryCount = 0,
    this.lastError,
    required this.queuedAt,
  });
}
