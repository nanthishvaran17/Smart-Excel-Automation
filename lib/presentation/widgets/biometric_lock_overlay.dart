import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/common_cards.dart';
import '../l10n/app_localizations.dart';
import '../providers/app_providers.dart';

/// Full-screen mobile biometric & PIN lock gate shown when resuming or opening
/// an already-authenticated session.
class BiometricLockOverlay extends ConsumerStatefulWidget {
  const BiometricLockOverlay({super.key});

  @override
  ConsumerState<BiometricLockOverlay> createState() =>
      _BiometricLockOverlayState();
}

class _BiometricLockOverlayState extends ConsumerState<BiometricLockOverlay> {
  final _pinController = TextEditingController();
  bool _showPinInput = false;
  bool _obscurePin = true;
  bool _busy = false;
  int _lockoutRemaining = 0;
  Timer? _lockoutTimer;
  String? _statusMessage;

  @override
  void initState() {
    super.initState();
    // Prompt mobile biometrics smoothly right after frame settles.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _syncLockoutState();
      _tryBiometric();
    });
  }

  @override
  void dispose() {
    _lockoutTimer?.cancel();
    _pinController.dispose();
    super.dispose();
  }

  Future<void> _syncLockoutState() async {
    final rem = await ref
        .read(authSecurityServiceProvider)
        .getPinLockoutRemainingSeconds();
    if (!mounted || rem <= 0) return;
    _startLockoutCountdown(rem);
  }

  void _startLockoutCountdown(int seconds) {
    _lockoutTimer?.cancel();
    setState(() {
      _lockoutRemaining = seconds;
      _statusMessage =
          'Too many wrong PIN attempts. Try again in ${seconds}s or use Fingerprint.';
    });
    _lockoutTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_lockoutRemaining <= 1) {
        timer.cancel();
        setState(() {
          _lockoutRemaining = 0;
          _statusMessage = null;
        });
      } else {
        setState(() {
          _lockoutRemaining -= 1;
          _statusMessage =
              'Too many wrong PIN attempts. Try again in ${_lockoutRemaining}s or use Fingerprint.';
        });
      }
    });
  }

  Future<void> _tryBiometric() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      if (_lockoutRemaining <= 0) {
        _statusMessage = null;
      }
    });
    HapticFeedback.lightImpact();

    final outcome = await ref.read(authProvider.notifier).unlockWithBiometric(
          AppLocalizations.of(context).t('biometric_reason'),
        );

    if (!mounted) return;
    setState(() {
      _busy = false;
      if (!outcome.isSuccess) {
        _statusMessage = outcome.message;
        _showPinInput = true;
      }
    });
  }

  Future<void> _tryPin() async {
    if (_busy || _lockoutRemaining > 0) return;
    final entered = _pinController.text.trim();
    if (entered.length < 4) {
      setState(() {
        _statusMessage = 'Enter your 4 to 6 digit PIN.';
      });
      return;
    }
    setState(() {
      _busy = true;
      _statusMessage = null;
    });
    final res = await ref.read(authProvider.notifier).unlockWithPin(entered);
    if (!mounted) return;
    _pinController.clear();
    setState(() {
      _busy = false;
    });
    if (!res.ok) {
      HapticFeedback.heavyImpact();
      if (res.lockoutSeconds > 0) {
        _startLockoutCountdown(res.lockoutSeconds);
      } else {
        setState(() {
          _statusMessage =
              'Incorrect PIN. ${res.remainingAttempts} ${res.remainingAttempts == 1 ? 'attempt' : 'attempts'} left.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final auth = ref.watch(authProvider);
    final user = auth.user;
    final scheme = Theme.of(context).colorScheme;

    return Material(
      color: Theme.of(context).scaffoldBackgroundColor,
      child: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(AppTheme.s24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: SmartCard(
                padding: const EdgeInsets.all(AppTheme.s24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 82,
                      height: 82,
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          colors: [AppTheme.primary, Color(0xFF1E40AF)],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                        shape: BoxShape.circle,
                        boxShadow: [
                          BoxShadow(
                            color: AppTheme.primary.withValues(alpha: 0.28),
                            blurRadius: 20,
                            offset: const Offset(0, 8),
                          ),
                        ],
                      ),
                      child: const Icon(
                        Icons.fingerprint_rounded,
                        size: 46,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(height: AppTheme.s16),
                    Text(
                      l10n.t('app_locked'),
                      style: Theme.of(context).textTheme.headlineMedium,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 6),
                    if (user != null)
                      StatusPill(
                        label: '${user.name} • ${user.role.displayName}',
                        color: AppTheme.primary,
                        icon: Icons.verified_user_outlined,
                      ),
                    const SizedBox(height: AppTheme.s16),
                    Text(
                      l10n.t('biometric_reason'),
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                            color: scheme.onSurface.withValues(alpha: 0.72),
                          ),
                    ),
                    if (_statusMessage != null) ...[
                      const SizedBox(height: AppTheme.s16),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: AppTheme.warning.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: AppTheme.warning.withValues(alpha: 0.4),
                          ),
                        ),
                        child: Text(
                          _statusMessage!,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: AppTheme.warning,
                            fontWeight: FontWeight.w600,
                            fontSize: 13,
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: AppTheme.s24),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: _busy ? null : _tryBiometric,
                        icon: const Icon(Icons.fingerprint_rounded),
                        label: Text(l10n.t('unlock_biometric')),
                      ),
                    ),
                    const SizedBox(height: AppTheme.s8),
                    if (!_showPinInput)
                      TextButton(
                        onPressed: () => setState(() => _showPinInput = true),
                        child: Text(l10n.t('use_pin_instead')),
                      )
                    else ...[
                      const SizedBox(height: AppTheme.s8),
                      TextField(
                        controller: _pinController,
                        enabled: !_busy && _lockoutRemaining == 0,
                        keyboardType: TextInputType.number,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                        ],
                        obscureText: _obscurePin,
                        maxLength: 6,
                        textAlign: TextAlign.center,
                        onSubmitted: (_) => _tryPin(),
                        decoration: InputDecoration(
                          labelText: l10n.t('enter_pin'),
                          prefixIcon: const Icon(Icons.pin_outlined),
                          suffixIcon: IconButton(
                            onPressed: () => setState(
                              () => _obscurePin = !_obscurePin,
                            ),
                            icon: Icon(
                              _obscurePin
                                  ? Icons.visibility_outlined
                                  : Icons.visibility_off_outlined,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: AppTheme.s8),
                      SizedBox(
                        width: double.infinity,
                        child: OutlinedButton.icon(
                          onPressed:
                              (_busy || _lockoutRemaining > 0) ? null : _tryPin,
                          icon: const Icon(Icons.lock_open_rounded),
                          label: Text(
                            _lockoutRemaining > 0
                                ? 'Locked (${_lockoutRemaining}s)'
                                : l10n.t('unlock_with_pin'),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
