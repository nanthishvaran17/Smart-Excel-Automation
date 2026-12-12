import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/app_theme.dart';

/// Displays a mobile notification-shade style drawer that slides smoothly down
/// from the top edge of the screen and supports swipe-up drag-to-dismiss.
Future<T?> showTopPullDownDrawer<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
}) {
  HapticFeedback.lightImpact();
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: Colors.black.withValues(alpha: 0.48),
    transitionDuration: const Duration(milliseconds: 300),
    pageBuilder: (dialogContext, _, __) {
      return _TopPullDownDrawerShell(
        child: Builder(builder: builder),
      );
    },
    transitionBuilder: (context, animation, secondaryAnimation, child) {
      final curved = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic,
      );
      return SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(0, -1),
          end: Offset.zero,
        ).animate(curved),
        child: FadeTransition(
          opacity: Tween<double>(begin: 0.65, end: 1.0).animate(curved),
          child: child,
        ),
      );
    },
  );
}

class _TopPullDownDrawerShell extends StatefulWidget {
  final Widget child;

  const _TopPullDownDrawerShell({required this.child});

  @override
  State<_TopPullDownDrawerShell> createState() =>
      _TopPullDownDrawerShellState();
}

class _TopPullDownDrawerShellState extends State<_TopPullDownDrawerShell> {
  double _dragOffsetY = 0;
  bool _isDragging = false;

  void _onDragUpdate(DragUpdateDetails details) {
    setState(() {
      _isDragging = true;
      _dragOffsetY = (_dragOffsetY + details.delta.dy).clamp(-260.0, 20.0);
    });
  }

  void _onDragEnd(DragEndDetails details) {
    final velocityY = details.primaryVelocity ?? 0;
    if (_dragOffsetY < -64 || velocityY < -420) {
      HapticFeedback.selectionClick();
      Navigator.of(context).maybePop();
      return;
    }
    setState(() {
      _isDragging = false;
      _dragOffsetY = 0;
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final media = MediaQuery.of(context);
    final maxDrawerHeight = media.size.height * 0.85;

    return Align(
      alignment: Alignment.topCenter,
      child: GestureDetector(
        onVerticalDragUpdate: _onDragUpdate,
        onVerticalDragEnd: _onDragEnd,
        child: AnimatedContainer(
          duration: _isDragging
              ? Duration.zero
              : const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          transform: Matrix4.translationValues(0, _dragOffsetY, 0),
          constraints: BoxConstraints(
            maxHeight: maxDrawerHeight,
            maxWidth: 640,
          ),
          width: double.infinity,
          decoration: BoxDecoration(
            color: scheme.surface,
            borderRadius: const BorderRadius.vertical(
              bottom: Radius.circular(28),
            ),
            border: Border(
              bottom: BorderSide(color: scheme.outlineVariant),
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.22),
                blurRadius: 28,
                offset: const Offset(0, 10),
              ),
            ],
          ),
          child: Material(
            color: Colors.transparent,
            borderRadius: const BorderRadius.vertical(
              bottom: Radius.circular(28),
            ),
            clipBehavior: Clip.antiAlias,
            child: SafeArea(
              bottom: false,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(child: widget.child),
                  // Notification-shade bottom pull handle (full-width hit target)
                  Container(
                    width: double.infinity,
                    color: Colors.transparent,
                    padding: const EdgeInsets.only(top: 8, bottom: 12),
                    alignment: Alignment.center,
                    child: Container(
                      width: 46,
                      height: 4.5,
                      decoration: BoxDecoration(
                        color: scheme.onSurface.withValues(alpha: 0.28),
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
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

/// Mobile-native modal bottom sheet helper with SafeArea, drag handle, and
/// automatic keyboard inset padding.
Future<T?> showMobileBottomSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool isScrollControlled = true,
  bool isDismissible = true,
  bool enableDrag = true,
}) {
  HapticFeedback.selectionClick();
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: isScrollControlled,
    isDismissible: isDismissible,
    enableDrag: enableDrag,
    useSafeArea: true,
    showDragHandle: true,
    builder: (sheetCtx) {
      final bottomInset = MediaQuery.viewInsetsOf(sheetCtx).bottom;
      return SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsets.only(bottom: bottomInset),
          child: Builder(builder: builder),
        ),
      );
    },
  );
}

/// Option item model for [showMobilePickerSheet].
class MobilePickerOption<T> {
  final T value;
  final String label;
  final String? subtitle;
  final IconData? icon;

  const MobilePickerOption({
    required this.value,
    required this.label,
    this.subtitle,
    this.icon,
  });
}

/// Opens a scrollable native mobile picker bottom sheet to choose an option
/// without cramped dropdown menu clipping on compact phones.
Future<T?> showMobilePickerSheet<T>({
  required BuildContext context,
  required String title,
  required List<MobilePickerOption<T>> options,
  T? selectedValue,
  IconData? headerIcon,
}) {
  return showMobileBottomSheet<T>(
    context: context,
    builder: (ctx) {
      final scheme = Theme.of(ctx).colorScheme;
      return ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(ctx).height * 0.72,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppTheme.s16,
                4,
                AppTheme.s16,
                AppTheme.s8,
              ),
              child: Row(
                children: [
                  if (headerIcon != null) ...[
                    Icon(headerIcon, color: scheme.primary, size: 22),
                    const SizedBox(width: 10),
                  ],
                  Expanded(
                    child: Text(
                      title,
                      style: Theme.of(ctx).textTheme.titleLarge,
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                padding: const EdgeInsets.symmetric(
                  horizontal: AppTheme.s8,
                  vertical: AppTheme.s8,
                ),
                itemCount: options.length,
                separatorBuilder: (_, __) => const SizedBox(height: 2),
                itemBuilder: (itemCtx, idx) {
                  final opt = options[idx];
                  final selected = opt.value == selectedValue;
                  return ListTile(
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                    selected: selected,
                    selectedTileColor: scheme.primary.withValues(alpha: 0.1),
                    leading: opt.icon != null
                        ? Icon(
                            opt.icon,
                            color: selected ? scheme.primary : null,
                          )
                        : null,
                    title: Text(
                      opt.label,
                      style: TextStyle(
                        fontWeight:
                            selected ? FontWeight.w700 : FontWeight.w500,
                        color: selected ? scheme.primary : null,
                      ),
                    ),
                    subtitle: opt.subtitle != null ? Text(opt.subtitle!) : null,
                    trailing: selected
                        ? Icon(Icons.check_circle_rounded, color: scheme.primary)
                        : null,
                    onTap: () {
                      HapticFeedback.selectionClick();
                      Navigator.of(ctx).pop(opt.value);
                    },
                  );
                },
              ),
            ),
          ],
        ),
      );
    },
  );
}

/// Tappable mobile-native input field that opens a bottom sheet picker instead
/// of a cramped floating dropdown menu.
class MobilePickerField extends StatelessWidget {
  final String label;
  final String valueText;
  final IconData? prefixIcon;
  final VoidCallback? onTap;

  const MobilePickerField({
    super.key,
    required this.label,
    required this.valueText,
    this.prefixIcon,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: InputDecorator(
        decoration: InputDecoration(
          labelText: label,
          prefixIcon: prefixIcon != null ? Icon(prefixIcon) : null,
          suffixIcon: Icon(
            Icons.keyboard_arrow_down_rounded,
            color: scheme.onSurface.withValues(alpha: 0.7),
          ),
        ),
        child: Text(
          valueText,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
        ),
      ),
    );
  }
}
