import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../l10n/app_localizations.dart';
import '../navigation/main_shell.dart';
import '../providers/app_providers.dart';
import 'login_screen.dart';

class SplashOnboardingScreen extends ConsumerStatefulWidget {
  const SplashOnboardingScreen({super.key});

  @override
  ConsumerState<SplashOnboardingScreen> createState() =>
      _SplashOnboardingScreenState();
}

class _SplashOnboardingScreenState
    extends ConsumerState<SplashOnboardingScreen> {
  final PageController _pageController = PageController();
  Timer? _splashTimer;
  late final Future<void> _restoreFuture;
  bool _showSplash = true;
  int _pageIndex = 0;

  @override
  void initState() {
    super.initState();
    _restoreFuture = ref
        .read(authProvider.notifier)
        .restoreSession()
        .timeout(const Duration(seconds: 4))
        .catchError((_) {});
    _splashTimer = Timer(
      const Duration(milliseconds: 350),
      _finishBootstrapAfterSplash,
    );
  }

  Future<void> _finishBootstrapAfterSplash() async {
    try {
      await _restoreFuture;
      if (!mounted) return;
      final auth = ref.read(authProvider);
      if (auth.isAuthenticated) {
        final wsNotifier = ref.read(workspaceProvider.notifier);
        // Load local SQLite/workbook immediately without blocking on network silent auth.
        unawaited(
          wsNotifier.loadAll(skipGoogleSilentAuth: true).then((_) {
            wsNotifier.loadAll();
          }).catchError((_) {}),
        );
        Navigator.of(context).pushReplacement(
          MaterialPageRoute(builder: (_) => const MainShell()),
        );
        return;
      }
    } catch (_) {
      // Fall through cleanly to onboarding/login if session restore fails.
    }
    if (mounted) {
      setState(() => _showSplash = false);
    }
  }

  @override
  void dispose() {
    _splashTimer?.cancel();
    _pageController.dispose();
    super.dispose();
  }

  Future<void> _finishOnboarding() async {
    try {
      final ok = await ref.read(authProvider.notifier).loginOffline(name: 'User');
      if (!mounted) return;
      if (ok) {
        unawaited(
          ref.read(workspaceProvider.notifier).loadAll().catchError((_) {}),
        );
        Navigator.of(context).pushReplacement(
          MaterialPageRoute(builder: (_) => const MainShell()),
        );
        return;
      }
    } catch (_) {}
    if (!mounted) return;
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(builder: (_) => const LoginScreen()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final locale = ref.watch(localeProvider);
    final scheme = Theme.of(context).colorScheme;

    if (_showSplash) {
      return Scaffold(
        backgroundColor: scheme.primary,
        body: Center(
          child: TweenAnimationBuilder<double>(
            tween: Tween(begin: 0.85, end: 1.0),
            duration: const Duration(milliseconds: 600),
            curve: Curves.easeOutBack,
            builder: (context, scale, child) {
              return Transform.scale(scale: scale, child: child);
            },
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 92,
                  height: 92,
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(24),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.18),
                        blurRadius: 24,
                        offset: const Offset(0, 10),
                      ),
                    ],
                  ),
                  child: Icon(
                    Icons.document_scanner_rounded,
                    size: 48,
                    color: scheme.primary,
                  ),
                ),
                const SizedBox(height: AppTheme.s24),
                Text(
                  l10n.t('app_name'),
                  style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                        color: Colors.white,
                      ),
                ),
                const SizedBox(height: AppTheme.s8),
                Text(
                  l10n.t('hero_badge'),
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: Colors.white.withValues(alpha: 0.85),
                      ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final slides = [
      (
        Icons.crop_free_rounded,
        l10n.t('slide1_title'),
        l10n.t('slide1_desc'),
        scheme.primary,
      ),
      (
        Icons.table_chart_rounded,
        l10n.t('slide2_title'),
        l10n.t('slide2_desc'),
        scheme.secondary,
      ),
      (
        Icons.verified_user_rounded,
        l10n.t('slide3_title'),
        l10n.t('slide3_desc'),
        const Color(0xFF7C3AED),
      ),
    ];

    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppTheme.s24,
            vertical: AppTheme.s16,
          ),
          child: Column(
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  DropdownButtonHideUnderline(
                    child: DropdownButton<String>(
                      value: AppLocalizations.languageDisplayNames
                              .containsKey(locale.languageCode)
                          ? locale.languageCode
                          : 'en',
                      borderRadius: BorderRadius.circular(14),
                      icon: const Icon(Icons.language_rounded, size: 18),
                      items: AppLocalizations.languageDisplayNames.entries
                          .map(
                            (e) => DropdownMenuItem(
                              value: e.key,
                              child: Text(
                                e.value,
                                style: const TextStyle(fontWeight: FontWeight.w600),
                              ),
                            ),
                          )
                          .toList(),
                      onChanged: (code) {
                        if (code != null) {
                          ref
                              .read(localeProvider.notifier)
                              .setLocale(Locale(code));
                        }
                      },
                    ),
                  ),
                  TextButton(
                    onPressed: _finishOnboarding,
                    child: Text(l10n.t('skip')),
                  ),
                ],
              ),
              Expanded(
                child: PageView.builder(
                  controller: _pageController,
                  itemCount: slides.length,
                  onPageChanged: (i) => setState(() => _pageIndex = i),
                  itemBuilder: (context, index) {
                    final (icon, title, desc, color) = slides[index];
                    return Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Container(
                            width: 118,
                            height: 118,
                            decoration: BoxDecoration(
                              color: color.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(32),
                            ),
                            child: Icon(icon, size: 58, color: color),
                          ),
                          const SizedBox(height: AppTheme.s24),
                          Text(
                            title,
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.headlineMedium,
                          ),
                          const SizedBox(height: 12),
                          Text(
                            desc,
                            textAlign: TextAlign.center,
                            style: Theme.of(context)
                                .textTheme
                                .bodyMedium
                                ?.copyWith(
                                  fontSize: 14.5,
                                  color: scheme.onSurface.withValues(alpha: 0.7),
                                ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: List.generate(
                  slides.length,
                  (i) => AnimatedContainer(
                    duration: const Duration(milliseconds: 220),
                    margin: const EdgeInsets.symmetric(horizontal: 4),
                    width: _pageIndex == i ? 24 : 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: _pageIndex == i
                          ? scheme.primary
                          : scheme.outlineVariant,
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: AppTheme.s24),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: () {
                    if (_pageIndex < slides.length - 1) {
                      _pageController.nextPage(
                        duration: const Duration(milliseconds: 280),
                        curve: Curves.easeOutCubic,
                      );
                    } else {
                      _finishOnboarding();
                    }
                  },
                  child: Text(
                    _pageIndex == slides.length - 1
                        ? l10n.t('get_started')
                        : l10n.t('next'),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
