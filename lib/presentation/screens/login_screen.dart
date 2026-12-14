import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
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
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(AppTheme.s24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: Container(
                      width: 68,
                      height: 68,
                      decoration: BoxDecoration(
                        color: scheme.primary.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Icon(
                        Icons.document_scanner_rounded,
                        color: scheme.primary,
                        size: 34,
                      ),
                    ),
                  ),
                  const SizedBox(height: AppTheme.s16),
                  Text(
                    l10n.t('login_title'),
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.headlineMedium,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    l10n.t('login_subtitle'),
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: scheme.onSurface.withValues(alpha: 0.65),
                        ),
                  ),
                  const SizedBox(height: AppTheme.s32),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: AppTheme.accent,
                      foregroundColor: Colors.white,
                    ),
                    onPressed: (_googleBusy || authState.isLoading)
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
                          ? l10n.t('connecting_google')
                          : l10n.t('continue_google'),
                    ),
                  ),
                  if (_googleError != null) ...[
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: scheme.error.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: scheme.error.withValues(alpha: 0.3),
                        ),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(
                            Icons.info_outline_rounded,
                            size: 18,
                            color: scheme.error,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              _googleError!,
                              style: TextStyle(
                                color: scheme.error,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: AppTheme.s24),
                  Row(
                    children: [
                      const Expanded(child: Divider()),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: Text(
                          l10n.t('or_divider'),
                          style: Theme.of(context).textTheme.labelSmall?.copyWith(
                                color: scheme.onSurface.withValues(alpha: 0.5),
                                fontWeight: FontWeight.w700,
                              ),
                        ),
                      ),
                      const Expanded(child: Divider()),
                    ],
                  ),
                  const SizedBox(height: AppTheme.s24),
                  TextField(
                    controller: _nameController,
                    textInputAction: TextInputAction.done,
                    decoration: InputDecoration(
                      labelText: l10n.t('enter_name'),
                      hintText: l10n.t('enter_name'),
                      prefixIcon: const Icon(Icons.person_outline_rounded),
                    ),
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    onPressed: authState.isLoading ? null : _continueOffline,
                    icon: const Icon(Icons.bolt_rounded),
                    label: Text(l10n.t('sign_in')),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
