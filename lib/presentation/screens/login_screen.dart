import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/common_cards.dart';
import '../../data/services/google_auth_service.dart';
import '../l10n/app_localizations.dart';
import '../navigation/main_shell.dart';
import '../providers/app_providers.dart';

class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key});

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  final _nameController = TextEditingController();
  bool _googleBusy = false;
  String? _googleError;

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _continueWithGoogle() async {
    if (_googleBusy) return;
    HapticFeedback.lightImpact();
    setState(() {
      _googleBusy = true;
      _googleError = null;
    });
    try {
      final session =
          await ref.read(workspaceProvider.notifier).signInGoogleAccount();
      await ref.read(authProvider.notifier).loginWithGoogleSession(session);
      await ref.read(workspaceProvider.notifier).loadAll();
      if (!mounted) return;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => const MainShell()),
      );
    } on GoogleAuthException catch (e) {
      if (!mounted) return;
      setState(() {
        _googleBusy = false;
        _googleError = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _googleBusy = false;
        _googleError = 'Google sign-in failed: $e';
      });
    }
  }

  Future<void> _continueOffline() async {
    HapticFeedback.lightImpact();
    final name = _nameController.text.trim().isEmpty
        ? 'User'
        : _nameController.text.trim();
    final ok = await ref.read(authProvider.notifier).loginOffline(name: name);
    if (!mounted) return;
    if (ok) {
      await ref.read(workspaceProvider.notifier).loadAll();
      if (!mounted) return;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => const MainShell()),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final authState = ref.watch(authProvider);
    final scheme = Theme.of(context).colorScheme;

    return Scaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(AppTheme.s24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: AppTheme.s16),
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: scheme.primary.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Icon(
                      Icons.document_scanner_rounded,
                      color: scheme.primary,
                      size: 30,
                    ),
                  ),
                  const SizedBox(width: AppTheme.s16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          l10n.t('login_title'),
                          style: Theme.of(context).textTheme.headlineMedium,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          l10n.t('login_subtitle'),
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppTheme.s24),

              // Primary Google Account Sign-In Card
              SmartCard(
                borderColor: AppTheme.accent.withValues(alpha: 0.5),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: AppTheme.accent.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: const Icon(
                            Icons.add_to_drive_rounded,
                            color: AppTheme.accent,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Google Account & Drive Sheets',
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                              Text(
                                'Auto-browse Google Sheets & save scans live',
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppTheme.s16),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(
                          backgroundColor: AppTheme.accent,
                          foregroundColor: Colors.white,
                        ),
                        onPressed:
                            (_googleBusy || authState.isLoading)
                                ? null
                                : _continueWithGoogle,
                        icon: _googleBusy
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Icon(Icons.login_rounded),
                        label: Text(
                          _googleBusy
                              ? 'Connecting Google Account...'
                              : 'Continue with Google',
                        ),
                      ),
                    ),
                    if (_googleError != null) ...[
                      const SizedBox(height: 10),
                      Text(
                        _googleError!,
                        style: TextStyle(
                          color: scheme.error,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: AppTheme.s24),

              Row(
                children: [
                  const Expanded(child: Divider()),
                  Flexible(
                    flex: 3,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      child: Text(
                        'OR CONTINUE OFFLINE',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                              color: scheme.onSurface.withValues(alpha: 0.55),
                              fontWeight: FontWeight.w700,
                            ),
                      ),
                    ),
                  ),
                  const Expanded(child: Divider()),
                ],
              ),
              const SizedBox(height: AppTheme.s16),

              TextField(
                controller: _nameController,
                decoration: InputDecoration(
                  labelText: l10n.t('enter_name'),
                  hintText: 'e.g. Nanthish (Optional)',
                  prefixIcon: const Icon(Icons.person_outline_rounded),
                ),
              ),
              const SizedBox(height: AppTheme.s16),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: authState.isLoading ? null : _continueOffline,
                  icon: const Icon(Icons.bolt_rounded),
                  label: Text(l10n.t('sign_in')),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
