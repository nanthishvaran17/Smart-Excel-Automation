import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/app_theme.dart';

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
