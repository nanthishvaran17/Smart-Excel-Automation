import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/top_pull_down_drawer.dart';
import '../../data/services/excel_service.dart';

enum FontFilterCategory {
  all('All'),
  sans('Sans'),
  serif('Serif'),
  mono('Mono'),
  display('Display'),
  tamil('Tamil');

  final String label;
  const FontFilterCategory(this.label);

  bool matches(String fontFamily) {
    if (this == FontFilterCategory.all) return true;
    final cat = ExcelFormattingOptions.fontCategoryFor(fontFamily);
    return switch (this) {
      FontFilterCategory.all => true,
      FontFilterCategory.serif => cat == 'serif',
      FontFilterCategory.mono => cat == 'mono',
      FontFilterCategory.tamil => cat == 'notoTamil',
      FontFilterCategory.display => cat == 'casual' || cat == 'display',
      FontFilterCategory.sans =>
        cat == 'sans' || cat == 'cleanSans' || cat == 'notoSans',
    };
  }
}

/// Compact single-row Font & Text Size selector with Filterable Popups so sheets
/// never balloon into 10-row chip walls on mobile screens.
class CompactFontAndSizePicker extends StatelessWidget {
  final String fontFamily;
  final int fontSize;
  final bool enabled;
  final ValueChanged<String> onFontChanged;
  final ValueChanged<int> onFontSizeChanged;
  final String fontLabel;
  final String sizeLabel;

  const CompactFontAndSizePicker({
    super.key,
    required this.fontFamily,
    required this.fontSize,
    required this.onFontChanged,
    required this.onFontSizeChanged,
    this.enabled = true,
    this.fontLabel = 'Font Family',
    this.sizeLabel = 'Text Size',
  });

  static const List<int> _quickSizes = [
    11,
    12,
    14,
    16,
    18,
    9,
    10,
    8,
    20,
    22,
    24,
    28,
    32,
    36,
    48,
    72,
  ];

  static Future<String?> showFontFilterSheet(
    BuildContext context, {
    required String currentFont,
  }) {
    final searchCtrl = TextEditingController();
    var category = FontFilterCategory.all;
    return showMobileBottomSheet<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) {
          final scheme = Theme.of(ctx).colorScheme;
          final q = searchCtrl.text.trim().toLowerCase();
          final filtered = ExcelFormattingOptions.fontPresets.where((f) {
            if (!category.matches(f)) return false;
            if (q.isNotEmpty && !f.toLowerCase().contains(q)) return false;
            return true;
          }).toList();
          return ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(ctx).height * 0.78,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppTheme.s16,
                    AppTheme.s8,
                    AppTheme.s16,
                    0,
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.font_download_outlined, color: scheme.primary),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Filter & Choose Font (${filtered.length})',
                          style: Theme.of(ctx).textTheme.titleLarge,
                        ),
                      ),
                      IconButton(
                        onPressed: () => Navigator.pop(ctx),
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppTheme.s16,
                    8,
                    AppTheme.s16,
                    6,
                  ),
                  child: TextField(
                    controller: searchCtrl,
                    onChanged: (_) => setS(() {}),
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: 'Search font (e.g. Arial, Consolas, Tamil)...',
                      prefixIcon: const Icon(Icons.search_rounded, size: 18),
                      suffixIcon: searchCtrl.text.isNotEmpty
                          ? IconButton(
                              icon: const Icon(Icons.clear_rounded, size: 16),
                              onPressed: () {
                                searchCtrl.clear();
                                setS(() {});
                              },
                            )
                          : null,
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: AppTheme.s16),
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      for (final cat in FontFilterCategory.values)
                        ChoiceChip(
                          visualDensity: VisualDensity.compact,
                          labelPadding:
                              const EdgeInsets.symmetric(horizontal: 6),
                          label: Text(cat.label),
                          selected: category == cat,
                          onSelected: (_) => setS(() => category = cat),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 6),
                const Divider(height: 1),
                Flexible(
                  child: filtered.isEmpty
                      ? const Padding(
                          padding: EdgeInsets.all(24),
                          child: Center(child: Text('No fonts match filter.')),
                        )
                      : ListView.builder(
                          shrinkWrap: true,
                          padding: const EdgeInsets.fromLTRB(
                            AppTheme.s16,
                            6,
                            AppTheme.s16,
                            AppTheme.s24,
                          ),
                          itemCount: filtered.length,
                          itemBuilder: (_, idx) {
                            final f = filtered[idx];
                            final selected = f == currentFont;
                            return ListTile(
                              contentPadding:
                                  const EdgeInsets.symmetric(horizontal: 6),
                              dense: true,
                              selected: selected,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                              title: Text(
                                f,
                                style: AppTheme.excelTextStyleFor(
                                  f,
                                  fontSize: 15,
                                  fontWeight: selected
                                      ? FontWeight.w700
                                      : FontWeight.w600,
                                ),
                              ),
                              subtitle: Text(
                                f.toLowerCase().contains('tamil')
                                    ? 'தமிழ் & 12,345.00'
                                    : 'Smart Excel Abc 12,345.00',
                                style: AppTheme.excelTextStyleFor(
                                  f,
                                  fontSize: 12.5,
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                              trailing: selected
                                  ? Icon(
                                      Icons.check_circle_rounded,
                                      color: scheme.primary,
                                    )
                                  : null,
                              onTap: () => Navigator.pop(ctx, f),
                            );
                          },
                        ),
                ),
              ],
            ),
          );
        },
      ),
    ).whenComplete(searchCtrl.dispose);
  }

  static Future<int?> showSizeFilterSheet(
    BuildContext context, {
    required int currentSize,
  }) {
    var val = currentSize.clamp(6, 72);
    var filterBand = 'All';
    final customCtrl = TextEditingController(text: '$val');
    return showMobileBottomSheet<int>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) {
          final scheme = Theme.of(ctx).colorScheme;
          final bandSizes = switch (filterBand) {
            'Small' => const [6, 7, 8, 9, 10],
            'Body' => const [11, 12, 13, 14, 15],
            'Title' => const [16, 18, 20, 22, 24, 26],
            'Large' => const [28, 32, 36, 42, 48, 60, 72],
            _ => ExcelFormattingOptions.fontSizePresets,
          };
          return ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(ctx).height * 0.78,
            ),
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(
                AppTheme.s16,
                AppTheme.s8,
                AppTheme.s16,
                MediaQuery.viewInsetsOf(ctx).bottom + AppTheme.s24,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.format_size_rounded, color: scheme.primary),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Filter & Choose Text Size ($val pt)',
                          style: Theme.of(ctx).textTheme.titleLarge,
                        ),
                      ),
                      IconButton(
                        onPressed: () => Navigator.pop(ctx),
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color:
                          scheme.surfaceContainerHighest.withValues(alpha: 0.45),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: scheme.outlineVariant),
                    ),
                    child: Text(
                      'Abc 12,345 • ${val}pt',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: (val * 1.15).clamp(9.0, 52.0),
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      IconButton.outlined(
                        onPressed: val <= 6
                            ? null
                            : () => setS(() {
                                  val--;
                                  customCtrl.text = '$val';
                                }),
                        icon: const Icon(Icons.remove_rounded),
                      ),
                      Expanded(
                        child: Slider(
                          value: val.clamp(6, 72).toDouble(),
                          min: 6,
                          max: 72,
                          divisions: 66,
                          label: '$val pt',
                          onChanged: (v) => setS(() {
                            val = v.round();
                            customCtrl.text = '$val';
                          }),
                        ),
                      ),
                      IconButton.outlined(
                        onPressed: val >= 72
                            ? null
                            : () => setS(() {
                                  val++;
                                  customCtrl.text = '$val';
                                }),
                        icon: const Icon(Icons.add_rounded),
                      ),
                      const SizedBox(width: 6),
                      SizedBox(
                        width: 54,
                        child: TextField(
                          controller: customCtrl,
                          textAlign: TextAlign.center,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            isDense: true,
                            contentPadding: EdgeInsets.symmetric(
                              horizontal: 4,
                              vertical: 8,
                            ),
                          ),
                          onChanged: (raw) {
                            final n = int.tryParse(raw.trim());
                            if (n != null && n >= 6 && n <= 72) {
                              setS(() => val = n);
                            }
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    height: 36,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      children: [
                        for (final band in const [
                          'All',
                          'Small',
                          'Body',
                          'Title',
                          'Large',
                        ]) ...[
                          ChoiceChip(
                            visualDensity: VisualDensity.compact,
                            label: Text(band),
                            selected: filterBand == band,
                            onSelected: (_) => setS(() => filterBand = band),
                          ),
                          const SizedBox(width: 6),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final sz in bandSizes)
                        ChoiceChip(
                          label: Text('$sz pt'),
                          selected: val == sz,
                          onSelected: (_) => Navigator.pop(ctx, sz),
                        ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: () => Navigator.pop(ctx, val),
                      icon: const Icon(Icons.check_rounded),
                      label: Text('Use $val pt'),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    ).whenComplete(customCtrl.dispose);
  }

  static const List<String> _featuredFonts = [
    'Times New Roman',
    'Arial',
    'Calibri',
    'Cambria',
    'Georgia',
    'Verdana',
  ];

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final orderedFonts = <String>[
      if (!_featuredFonts.contains(fontFamily)) fontFamily,
      ..._featuredFonts,
      for (final f in ExcelFormattingOptions.fontPresets)
        if (!_featuredFonts.contains(f) && f != fontFamily) f,
    ];
    final orderedSizes = <int>[
      if (!_quickSizes.contains(fontSize)) fontSize,
      ..._quickSizes,
    ];

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                fontLabel,
                style: Theme.of(context).textTheme.titleSmall,
              ),
            ),
            InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: !enabled
                  ? null
                  : () async {
                      final picked = await showFontFilterSheet(
                        context,
                        currentFont: fontFamily,
                      );
                      if (picked != null) onFontChanged(picked);
                    },
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: scheme.primaryContainer.withValues(alpha: 0.7),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: scheme.primary.withValues(alpha: 0.35),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.filter_list_rounded,
                      size: 15,
                      color: scheme.primary,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      'All (${ExcelFormattingOptions.fontPresets.length})',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: scheme.primary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        SizedBox(
          height: 38,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: orderedFonts.length,
            separatorBuilder: (_, __) => const SizedBox(width: 6),
            itemBuilder: (_, idx) {
              final f = orderedFonts[idx];
              return ChoiceChip(
                visualDensity: VisualDensity.compact,
                labelPadding: const EdgeInsets.symmetric(horizontal: 6),
                label: Text(
                  f,
                  style: AppTheme.excelTextStyleFor(f, fontSize: 12),
                ),
                selected: fontFamily == f,
                onSelected: enabled ? (_) => onFontChanged(f) : null,
              );
            },
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: Text(
                sizeLabel,
                style: Theme.of(context).textTheme.titleSmall,
              ),
            ),
            IconButton.outlined(
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints.tightFor(width: 30, height: 30),
              padding: EdgeInsets.zero,
              onPressed: (!enabled || fontSize <= 6)
                  ? null
                  : () => onFontSizeChanged(fontSize - 1),
              icon: const Icon(Icons.remove_rounded, size: 16),
            ),
            const SizedBox(width: 4),
            InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: !enabled
                  ? null
                  : () async {
                      final picked = await showSizeFilterSheet(
                        context,
                        currentSize: fontSize,
                      );
                      if (picked != null) onFontSizeChanged(picked);
                    },
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: scheme.primaryContainer.withValues(alpha: 0.7),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: scheme.primary.withValues(alpha: 0.35),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '$fontSize pt',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w800,
                        color: scheme.primary,
                      ),
                    ),
                    const SizedBox(width: 2),
                    Icon(
                      Icons.arrow_drop_down_rounded,
                      size: 16,
                      color: scheme.primary,
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 4),
            IconButton.outlined(
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints.tightFor(width: 30, height: 30),
              padding: EdgeInsets.zero,
              onPressed: (!enabled || fontSize >= 72)
                  ? null
                  : () => onFontSizeChanged(fontSize + 1),
              icon: const Icon(Icons.add_rounded, size: 16),
            ),
          ],
        ),
        const SizedBox(height: 6),
        SizedBox(
          height: 36,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: orderedSizes.length,
            separatorBuilder: (_, __) => const SizedBox(width: 6),
            itemBuilder: (_, idx) {
              final sz = orderedSizes[idx];
              return ChoiceChip(
                visualDensity: VisualDensity.compact,
                label: Text('$sz'),
                selected: fontSize == sz,
                onSelected: enabled ? (_) => onFontSizeChanged(sz) : null,
              );
            },
          ),
        ),
      ],
    );
  }
}
