import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/common_cards.dart';
import '../../data/services/auth_security_service.dart';
import '../../domain/entities/user.dart';
import '../l10n/app_localizations.dart';
import '../navigation/main_shell.dart';
import '../providers/app_providers.dart';

class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key});

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  Role _selectedRole = Role.staff;
  final _nameController = TextEditingController();
  final _deptController = TextEditingController(text: 'Computer Science');
  final _pinController = TextEditingController(text: '1234');
  BiometricCapability? _bioCapability;

  @override
  void initState() {
    super.initState();
    _loadBiometrics();
  }

  Future<void> _loadBiometrics() async {
    final cap =
        await ref.read(authSecurityServiceProvider).getBiometricCapability();
    if (mounted) {
      setState(() => _bioCapability = cap);
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _deptController.dispose();
    _pinController.dispose();
    super.dispose();
  }

  Future<void> _submit({bool biometric = false}) async {
    HapticFeedback.lightImpact();
    if (biometric) {
      final outcome = await ref
          .read(authSecurityServiceProvider)
          .authenticateBiometricDetailed('Unlock Smart Mark Scan');
      if (!outcome.isSuccess && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(outcome.message)),
        );
        return;
      }
    }

    final resolvedName = _nameController.text.trim().isEmpty
        ? '${_selectedRole.displayName} User'
        : _nameController.text.trim();
    final success = await ref.read(authProvider.notifier).login(
          role: _selectedRole,
          name: resolvedName,
          department: _deptController.text,
          pin: _pinController.text,
          skipPinViaBiometric: biometric,
        );
    if (!mounted) return;
    if (success) {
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
              const SizedBox(height: AppTheme.s8),
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: scheme.primary.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Icon(
                      Icons.verified_user_rounded,
                      color: scheme.primary,
                      size: 28,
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

              // Role Selector Cards (Flipkart/Swiggy card style)
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: Role.values.map((role) {
                    final selected = _selectedRole == role;
                    final icon = switch (role) {
                      Role.staff => Icons.badge_rounded,
                      Role.hod => Icons.supervisor_account_rounded,
                      Role.examCell => Icons.admin_panel_settings_rounded,
                    };
                    return Expanded(
                      child: Padding(
                        padding: EdgeInsets.only(
                          right: role != Role.examCell ? AppTheme.s8 : 0,
                        ),
                        child: SmartCard(
                          onTap: () {
                            HapticFeedback.selectionClick();
                            setState(() => _selectedRole = role);
                          },
                          color: selected
                              ? scheme.primary.withValues(alpha: 0.1)
                              : scheme.surface,
                          borderColor:
                              selected ? scheme.primary : scheme.outlineVariant,
                          padding: const EdgeInsets.symmetric(
                            vertical: 14,
                            horizontal: 8,
                          ),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                icon,
                                color: selected
                                    ? scheme.primary
                                    : scheme.onSurface.withValues(alpha: 0.65),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                l10n.isTamil
                                    ? role.displayNameTamil
                                    : role.displayName,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 13,
                                  color: selected ? scheme.primary : null,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ),
              const SizedBox(height: AppTheme.s16),

              // Role Permissions Preview
              SmartCard(
                color: scheme.surfaceContainerHighest.withValues(alpha: 0.4),
                padding: const EdgeInsets.all(12),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    const StatusPill(
                      label: 'Scan & OCR',
                      color: AppTheme.accent,
                      icon: Icons.check_circle_outline,
                    ),
                    if (_selectedRole.permissions.canApproveResults)
                      const StatusPill(
                        label: 'Approve & Grace Rules',
                        color: AppTheme.primary,
                        icon: Icons.verified_outlined,
                      ),
                    if (_selectedRole.permissions.canExportOfficialPdf)
                      const StatusPill(
                        label: 'Official Result PDF',
                        color: Color(0xFF7C3AED),
                        icon: Icons.picture_as_pdf_outlined,
                      ),
                  ],
                ),
              ),
              const SizedBox(height: AppTheme.s16),

              TextField(
                controller: _nameController,
                decoration: InputDecoration(
                  labelText: l10n.t('enter_name'),
                  hintText: 'e.g. Faculty Name',
                  prefixIcon: const Icon(Icons.person_outline_rounded),
                ),
              ),
              const SizedBox(height: AppTheme.s16),
              TextField(
                controller: _deptController,
                decoration: InputDecoration(
                  labelText: l10n.t('enter_dept'),
                  prefixIcon: const Icon(Icons.school_outlined),
                ),
              ),
              const SizedBox(height: AppTheme.s16),
              TextField(
                controller: _pinController,
                keyboardType: TextInputType.number,
                obscureText: true,
                maxLength: 6,
                decoration: InputDecoration(
                  labelText: l10n.t('enter_pin'),
                  prefixIcon: const Icon(Icons.lock_outline_rounded),
                ),
              ),

              if (authState.errorMessage != null) ...[
                const SizedBox(height: AppTheme.s8),
                Text(
                  authState.errorMessage!,
                  style: TextStyle(
                    color: scheme.error,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
              const SizedBox(height: AppTheme.s16),

              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: authState.isLoading ? null : () => _submit(),
                  icon: const Icon(Icons.login_rounded),
                  label: Text(l10n.t('sign_in')),
                ),
              ),
              const SizedBox(height: AppTheme.s16),
              // Mobile Biometric Quick-Unlock Card
              SmartCard(
                onTap: authState.isLoading
                    ? null
                    : () => _submit(biometric: true),
                color: (_bioCapability?.isReady ?? false)
                    ? AppTheme.accent.withValues(alpha: 0.08)
                    : scheme.surfaceContainerHighest.withValues(alpha: 0.35),
                borderColor: (_bioCapability?.isReady ?? false)
                    ? AppTheme.accent.withValues(alpha: 0.5)
                    : scheme.outlineVariant,
                child: Row(
                  children: [
                    Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        color: AppTheme.accent.withValues(alpha: 0.16),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.fingerprint_rounded,
                        color: AppTheme.accent,
                        size: 28,
                      ),
                    ),
                    const SizedBox(width: AppTheme.s16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            l10n.t('unlock_biometric'),
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            _bioCapability?.displayLabel ??
                                'Checking mobile biometrics...',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                    const Icon(
                      Icons.arrow_forward_ios_rounded,
                      size: 16,
                      color: AppTheme.accent,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
