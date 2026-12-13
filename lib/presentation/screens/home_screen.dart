import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/common_cards.dart';
import '../../core/widgets/shimmer_loader.dart';
import '../../core/widgets/top_pull_down_drawer.dart';
import '../../domain/entities/scanning.dart';
import '../l10n/app_localizations.dart';
import '../providers/app_providers.dart';
import 'ai_assistant_sheet.dart';
import 'setup_screen.dart';

class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final auth = ref.watch(authProvider);
    final workspace = ref.watch(workspaceProvider);
    final scheme = Theme.of(context).colorScheme;
    final unreadCount =
        workspace.notifications.where((n) => !n.isRead).length;

    return Scaffold(
      appBar: AppBar(
        titleSpacing: AppTheme.s16,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${l10n.t('greeting')} ${auth.user?.name ?? 'Staff'}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.titleLarge,
            ),
            Text(
              '${auth.user?.role.displayName ?? 'Staff'} • ${auth.user?.department ?? 'CSE'} • Offline Ready',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: scheme.onSurface.withValues(alpha: 0.65),
                  ),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'MarkGPT AI Assistant',
            onPressed: () {
              showMobileBottomSheet(
                context: context,
                builder: (_) => const AiAssistantSheet(),
              );
            },
            icon: const Icon(Icons.auto_awesome_rounded),
          ),
          IconButton(
            tooltip: 'Notifications',
            onPressed: () => _showNotificationsSheet(context, ref),
            icon: Badge(
              isLabelVisible: unreadCount > 0,
              label: Text('$unreadCount'),
              child: const Icon(Icons.notifications_outlined),
            ),
          ),
          const SizedBox(width: AppTheme.s8),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () => ref.read(workspaceProvider.notifier).loadAll(),
        child: ListView(
          padding: const EdgeInsets.all(AppTheme.s16),
          children: [
            // Blinkit-inspired bold Start Scan hero CTA
            Container(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    scheme.primary,
                    Color.lerp(scheme.primary, Colors.black, 0.28) ??
                        scheme.primary,
                  ],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(20),
                boxShadow: [
                  BoxShadow(
                    color: scheme.primary.withValues(alpha: 0.28),
                    blurRadius: 18,
                    offset: const Offset(0, 8),
                  ),
                ],
              ),
              padding: const EdgeInsets.all(AppTheme.s24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const StatusPill(
                        label: 'ON-DEVICE OCR',
                        color: Colors.white,
                        icon: Icons.bolt_rounded,
                      ),
                      const Spacer(),
                      if (workspace.pendingSyncCount > 0)
                        StatusPill(
                          label: '${workspace.pendingSyncCount} Queued',
                          color: const Color(0xFFFDE68A),
                          icon: Icons.cloud_off_rounded,
                        ),
                    ],
                  ),
                  const SizedBox(height: AppTheme.s16),
                  Text(
                    l10n.t('start_scan'),
                    style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                          color: Colors.white,
                        ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    l10n.t('start_scan_sub'),
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: Colors.white.withValues(alpha: 0.88),
                        ),
                  ),
                  const SizedBox(height: AppTheme.s16),
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: AppTheme.accent,
                            foregroundColor: Colors.white,
                          ),
                          onPressed: () {
                            HapticFeedback.mediumImpact();
                            Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => const SetupScreen(),
                              ),
                            );
                          },
                          icon: const Icon(Icons.document_scanner_rounded),
                          label: Text(l10n.t('start_scan')),
                        ),
                      ),
                      const SizedBox(width: AppTheme.s8),
                      IconButton.filledTonal(
                        style: IconButton.styleFrom(
                          backgroundColor: Colors.white.withValues(alpha: 0.16),
                          foregroundColor: Colors.white,
                          minimumSize: const Size(52, 52),
                        ),
                        tooltip: 'Quick Camera',
                        onPressed: () {
                          ref.read(navIndexProvider.notifier).setIndex(1);
                        },
                        icon: const Icon(Icons.camera_alt_rounded),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppTheme.s24),

            // Quick Actions (Booklet, Table, Single Value)
            Text(
              l10n.t('quick_actions'),
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: AppTheme.s8),
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _QuickModeTile(
                    icon: Icons.menu_book_rounded,
                    label: l10n.t('mode_booklet'),
                    color: AppTheme.primary,
                    onTap: () => _openMode(context, ref, ScanMode.booklet),
                  ),
                  const SizedBox(width: AppTheme.s8),
                  _QuickModeTile(
                    icon: Icons.grid_on_rounded,
                    label: l10n.t('mode_table'),
                    color: AppTheme.accent,
                    onTap: () => _openMode(context, ref, ScanMode.table),
                  ),
                  const SizedBox(width: AppTheme.s8),
                  _QuickModeTile(
                    icon: Icons.pin_rounded,
                    label: l10n.t('mode_single'),
                    color: const Color(0xFF7C3AED),
                    onTap: () => _openMode(context, ref, ScanMode.singleValue),
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppTheme.s24),

            // Pending Booklet Progress Rings (Swiggy-inspired)
            Text(
              l10n.t('pending_booklets'),
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: AppTheme.s8),
            if (workspace.isLoading)
              const ShimmerLoader(height: 110)
            else
              SizedBox(
                height: 142,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: workspace.sessions.length,
                  separatorBuilder: (_, __) => const SizedBox(width: AppTheme.s8),
                  itemBuilder: (context, index) {
                    final s = workspace.sessions[index];
                    return SizedBox(
                      width: 240,
                      child: SmartCard(
                        onTap: () async {
                          await ref
                              .read(workspaceProvider.notifier)
                              .selectSession(s);
                          ref.read(navIndexProvider.notifier).setIndex(1);
                        },
                        child: Row(
                          children: [
                            ProgressRing(
                              progress: s.progress,
                              centerText: '${s.scannedCount}/${s.totalExpected}',
                            ),
                            const SizedBox(width: AppTheme.s16),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Text(
                                    s.subjectName,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleMedium
                                        ?.copyWith(fontSize: 14),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    '${s.pendingCount} pending • Col ${s.targetColumn}',
                                    style: Theme.of(context).textTheme.bodySmall,
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            const SizedBox(height: AppTheme.s24),

            // Recent Sessions as Flipkart cards
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Text(
                    l10n.t('recent_sessions'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                TextButton(
                  onPressed: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const SetupScreen()),
                    );
                  },
                  child: const Text('+ New'),
                ),
              ],
            ),
            const SizedBox(height: AppTheme.s8),
            if (workspace.isLoading)
              const ShimmerLoader(height: 92)
            else
              ...workspace.sessions.map(
                (s) => Padding(
                  padding: const EdgeInsets.only(bottom: AppTheme.s8),
                  child: SmartCard(
                    onTap: () async {
                      await ref
                          .read(workspaceProvider.notifier)
                          .selectSession(s);
                      ref.read(navIndexProvider.notifier).setIndex(1);
                    },
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                s.title,
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                            ),
                            StatusPill(
                              label: s.mode.label,
                              color: AppTheme.primary,
                            ),
                          ],
                        ),
                        const SizedBox(height: AppTheme.s8),
                        Row(
                          children: [
                            Icon(
                              Icons.table_view_rounded,
                              size: 16,
                              color: scheme.onSurface.withValues(alpha: 0.6),
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                '${s.excelFilePath.split('/').last.split('\\').last} • Sheet: ${s.sheetName} • Col ${s.targetColumn}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ),
                            StatusPill(
                              label: s.isSynced ? 'Synced' : 'Offline Saved',
                              color: s.isSynced
                                  ? AppTheme.accent
                                  : AppTheme.warning,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _openMode(
    BuildContext context,
    WidgetRef ref,
    ScanMode mode,
  ) async {
    HapticFeedback.selectionClick();
    await ref.read(workspaceProvider.notifier).updateActiveMode(mode);
    if (!context.mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => SetupScreen(initialMode: mode)),
    );
  }

  void _showNotificationsSheet(BuildContext context, WidgetRef ref) {
    final notifications = ref.read(workspaceProvider).notifications;
    showTopPullDownDrawer<void>(
      context: context,
      builder: (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppTheme.s16,
              AppTheme.s8,
              AppTheme.s8,
              AppTheme.s8,
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.notifications_active_outlined,
                  color: AppTheme.primary,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'HOD & Exam Cell Alerts',
                    style: Theme.of(ctx).textTheme.titleLarge,
                  ),
                ),
                if (notifications.isNotEmpty)
                  TextButton(
                    onPressed: () async {
                      HapticFeedback.selectionClick();
                      await ref
                          .read(storageRepositoryProvider)
                          .markAllNotificationsRead();
                      await ref.read(workspaceProvider.notifier).loadAll();
                      if (ctx.mounted) Navigator.pop(ctx);
                    },
                    child: const Text('Mark all read'),
                  ),
                IconButton(
                  onPressed: () => Navigator.pop(ctx),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          if (notifications.isEmpty)
            const Padding(
              padding: EdgeInsets.all(28),
              child: Center(child: Text('No alerts yet.')),
            )
          else
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                padding: const EdgeInsets.symmetric(
                  horizontal: AppTheme.s8,
                  vertical: AppTheme.s8,
                ),
                itemCount: notifications.length,
                separatorBuilder: (_, __) => const Divider(height: 1),
                itemBuilder: (_, idx) {
                  final n = notifications[idx];
                  return ListTile(
                    leading: Icon(
                      n.isRead
                          ? Icons.mark_email_read_outlined
                          : Icons.notifications_active_rounded,
                      color: n.isRead ? Colors.grey : AppTheme.primary,
                    ),
                    title: Text(n.title),
                    subtitle: Text(n.body),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}

class _QuickModeTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;

  const _QuickModeTile({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: SmartCard(
        onTap: onTap,
        padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 8),
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(icon, color: color, size: 26),
            ),
            const SizedBox(height: AppTheme.s8),
            Text(
              label,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
            ),
          ],
        ),
      ),
    );
  }
}
