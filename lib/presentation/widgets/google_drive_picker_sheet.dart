import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/common_cards.dart';
import '../../core/widgets/top_pull_down_drawer.dart';
import '../../data/services/google_auth_service.dart';
import '../../data/services/google_sheets_service.dart';
import '../providers/app_providers.dart';

/// Opens a bottom sheet for 1-tap Google Account Sign-In, browsing Google Drive
/// `.xlsx` / Google Sheets files, or uploading the active `.xlsx` workbook.
Future<GoogleSheetConnectOutcome?> showGoogleDrivePickerSheet(
  BuildContext context,
  WidgetRef ref,
) {
  return showMobileBottomSheet<GoogleSheetConnectOutcome?>(
    context: context,
    builder: (_) => const _GoogleDrivePickerSheet(),
  );
}

class _GoogleDrivePickerSheet extends ConsumerStatefulWidget {
  const _GoogleDrivePickerSheet();

  @override
  ConsumerState<_GoogleDrivePickerSheet> createState() =>
      _GoogleDrivePickerSheetState();
}

class _GoogleDrivePickerSheetState
    extends ConsumerState<_GoogleDrivePickerSheet> {
  final _searchCtrl = TextEditingController();
  final _webClientCtrl = TextEditingController();
  List<GoogleDriveFileEntry> _files = const [];
  bool _loading = false;
  bool _needsAuthz = false;
  bool _needsConfig = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final ws = ref.read(workspaceProvider);
    ref.read(workspaceProvider.notifier).readGoogleWebClientId().then((id) {
      if (mounted && id != null && id.isNotEmpty) {
        _webClientCtrl.text = id;
      }
    });
    if (ws.googleAccount != null && ws.googleAccount!.hasDriveAccess) {
      _loadDriveFiles();
    } else if (ws.googleAccount != null) {
      _needsAuthz = true;
    }
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _webClientCtrl.dispose();
    super.dispose();
  }

  Future<void> _signInAndLoad() async {
    setState(() {
      _loading = true;
      _error = null;
      _needsAuthz = false;
      _needsConfig = false;
    });
    try {
      final session =
          await ref.read(workspaceProvider.notifier).signInGoogleAccount();
      if (!session.hasDriveAccess) {
        if (!mounted) return;
        setState(() {
          _loading = false;
          _needsAuthz = true;
          _error =
              'Signed in to ${session.email}. Tap "Grant Drive & Excel Access" to authorize Drive & Sheets scopes.';
        });
        return;
      }
      await _loadDriveFiles();
    } on GoogleAuthException catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = e.message;
          _needsAuthz = e.requiresScopeAuthorization;
          _needsConfig = e.isConfigMissing;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Google sign-in failed: $e';
        });
      }
    }
  }

  Future<void> _grantDriveAccess() async {
    setState(() {
      _loading = true;
      _error = null;
      _needsAuthz = false;
      _needsConfig = false;
    });
    try {
      await ref.read(workspaceProvider.notifier).authorizeGoogleDriveAndSheets();
      await _loadDriveFiles();
    } on GoogleAuthException catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = e.message;
          _needsAuthz = e.requiresScopeAuthorization;
          _needsConfig = e.isConfigMissing;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Drive authorization failed: $e';
        });
      }
    }
  }

  Future<void> _saveWebClientId() async {
    await ref
        .read(workspaceProvider.notifier)
        .saveGoogleWebClientId(_webClientCtrl.text);
    if (!mounted) return;
    setState(() {
      _needsConfig = false;
      _error = null;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        backgroundColor: AppTheme.accent,
        content: Text('Android OAuth Web Client ID saved securely.'),
      ),
    );
  }

  Future<void> _loadDriveFiles() async {
    setState(() {
      _loading = true;
      _error = null;
      _needsAuthz = false;
    });
    try {
      final list =
          await ref.read(workspaceProvider.notifier).listMyDriveWorkbooks(
                searchQuery: _searchCtrl.text,
              );
      if (!mounted) return;
      setState(() {
        _files = list;
        _loading = false;
      });
    } on GoogleAuthException catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.message;
        _needsAuthz = e.requiresScopeAuthorization;
        _needsConfig = e.isConfigMissing;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Could not load Google Drive files: $e';
      });
    }
  }

  Future<void> _selectDriveFile(GoogleDriveFileEntry file) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final outcome = await ref
          .read(workspaceProvider.notifier)
          .connectDriveWorkbook(file);
      if (!mounted) return;
      Navigator.of(context).pop(outcome);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Could not open "${file.name}": $e';
      });
    }
  }

  Future<void> _uploadActiveExcel() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await ref
          .read(workspaceProvider.notifier)
          .syncActiveWorkbookToGoogleDrive();
      await _loadDriveFiles();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: AppTheme.accent,
          content: Text('Active Excel workbook uploaded & synced to Google Drive!'),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final ws = ref.watch(workspaceProvider);
    final account = ws.googleAccount;
    final scheme = Theme.of(context).colorScheme;

    return DraggableScrollableSheet(
      initialChildSize: 0.78,
      minChildSize: 0.48,
      maxChildSize: 0.94,
      expand: false,
      builder: (_, scrollCtrl) => ListView(
        controller: scrollCtrl,
        padding: const EdgeInsets.all(AppTheme.s16),
        children: [
          Row(
            children: [
              const Icon(Icons.add_to_drive_rounded, color: AppTheme.accent),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Google Account • Drive & Excel',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              if (account != null)
                TextButton(
                  onPressed: _loading
                      ? null
                      : () async {
                          await ref
                              .read(workspaceProvider.notifier)
                              .signOutGoogleAccount();
                          if (mounted) setState(() => _files = const []);
                        },
                  child: const Text('Sign Out'),
                ),
            ],
          ),
          const SizedBox(height: 10),
          if (account == null)
            SmartCard(
              borderColor: AppTheme.primary.withValues(alpha: 0.4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Automatic Google Sign-In',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Sign in once with your Google Account to auto-browse your Google Sheets & .xlsx files, sync marks back live, and store AES-256 backups in Google Drive.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: _loading ? null : _signInAndLoad,
                      icon: const Icon(Icons.login_rounded),
                      label: Text(
                        _loading ? 'Signing in...' : 'Continue with Google',
                      ),
                    ),
                  ),
                ],
              ),
            )
          else ...[
            SmartCard(
              borderColor: (account.hasDriveAccess
                      ? AppTheme.accent
                      : AppTheme.warning)
                  .withValues(alpha: 0.55),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      CircleAvatar(
                        backgroundColor: (account.hasDriveAccess
                                ? AppTheme.accent
                                : AppTheme.warning)
                            .withValues(alpha: 0.16),
                        child: Icon(
                          account.hasDriveAccess
                              ? Icons.verified_user_rounded
                              : Icons.lock_open_rounded,
                          color: account.hasDriveAccess
                              ? AppTheme.accent
                              : AppTheme.warning,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              account.displayName ?? 'Google Account Connected',
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            Text(
                              account.hasDriveAccess
                                  ? '${account.email} • Drive & Sheets Authorized'
                                  : '${account.email} • Drive & Excel Scope Needed',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: 'Refresh Drive files',
                        onPressed: _loading
                            ? null
                            : (account.hasDriveAccess
                                ? _loadDriveFiles
                                : _grantDriveAccess),
                        icon: const Icon(Icons.refresh_rounded),
                      ),
                    ],
                  ),
                  if (!account.hasDriveAccess) ...[
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: _loading ? null : _grantDriveAccess,
                        icon: const Icon(Icons.verified_outlined),
                        label: const Text('Grant Drive & Excel Access'),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (account.hasDriveAccess) ...[
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _searchCtrl,
                      decoration: InputDecoration(
                        isDense: true,
                        hintText: 'Search Drive .xlsx or Sheets...',
                        prefixIcon: const Icon(Icons.search_rounded),
                        suffixIcon: IconButton(
                          icon: const Icon(Icons.arrow_forward_rounded),
                          onPressed: _loading ? null : _loadDriveFiles,
                        ),
                      ),
                      onSubmitted: (_) => _loadDriveFiles(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filledTonal(
                    tooltip: 'Upload active .xlsx to Drive',
                    style: IconButton.styleFrom(
                      minimumSize: const Size(48, 48),
                    ),
                    onPressed: _loading ? null : _uploadActiveExcel,
                    icon: const Icon(Icons.cloud_upload_outlined),
                  ),
                ],
              ),
            ],
          ],
          const SizedBox(height: 8),
          if (_needsConfig) _buildOAuthSetupTile(context),
          if (_error != null) ...[
            const SizedBox(height: 10),
            SmartCard(
              borderColor: AppTheme.danger,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _error!,
                    style:
                        const TextStyle(color: AppTheme.danger, fontSize: 12.5),
                  ),
                  if (_needsAuthz && account != null) ...[
                    const SizedBox(height: 8),
                    FilledButton.tonalIcon(
                      onPressed: _loading ? null : _grantDriveAccess,
                      icon: const Icon(Icons.lock_open_rounded, size: 18),
                      label: const Text('Grant Drive Access'),
                    ),
                  ],
                ],
              ),
            ),
          ],
          if (_loading) ...[
            const SizedBox(height: 20),
            const Center(child: CircularProgressIndicator()),
          ],
          if (account != null &&
              account.hasDriveAccess &&
              !_loading &&
              _files.isEmpty &&
              _error == null)
            Padding(
              padding: const EdgeInsets.all(24),
              child: Center(
                child: Text(
                  'No Google Sheets or .xlsx files found in Drive.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            ),
          if (_files.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(
              'Select a Sheet / Excel File from Your Google Drive:',
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const SizedBox(height: 8),
            ..._files.map(
              (f) => Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: SmartCard(
                  onTap: () => _selectDriveFile(f),
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    children: [
                      Icon(
                        f.isGoogleSpreadsheet
                            ? Icons.table_chart_rounded
                            : Icons.description_outlined,
                        color: f.isGoogleSpreadsheet
                            ? AppTheme.accent
                            : scheme.primary,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              f.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            Text(
                              f.isGoogleSpreadsheet
                                  ? 'Google Sheet (Tap to Open & Edit)'
                                  : 'Excel Workbook (Tap to Open & Edit)',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                      const Icon(Icons.open_in_new_rounded, size: 20),
                    ],
                  ),
                ),
              ),
            ),
          ],
          if (!_needsConfig) ...[
            const SizedBox(height: 8),
            _buildOAuthSetupTile(context),
          ],
        ],
      ),
    );
  }

  Widget _buildOAuthSetupTile(BuildContext context) {
    return ExpansionTile(
      key: ValueKey('oauth_setup_$_needsConfig'),
      initiallyExpanded: _needsConfig,
      tilePadding: EdgeInsets.zero,
      title: Text(
        'Android OAuth Web Client ID (Setup)',
        style: Theme.of(context).textTheme.titleSmall,
      ),
      subtitle: Text(
        'Optional developer override (already configured)',
        style: Theme.of(context).textTheme.bodySmall,
      ),
      children: [
        TextField(
          controller: _webClientCtrl,
          decoration: const InputDecoration(
            isDense: true,
            labelText: 'Web OAuth Client ID (serverClientId)',
            hintText: '123456-abc.apps.googleusercontent.com',
          ),
        ),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerRight,
          child: FilledButton.tonalIcon(
            onPressed: _loading ? null : _saveWebClientId,
            icon: const Icon(Icons.save_outlined, size: 18),
            label: const Text('Save Client ID'),
          ),
        ),
      ],
    );
  }
}
