import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/common_cards.dart';
import '../../domain/entities/scanning.dart';
import '../providers/app_providers.dart';

/// Visual Area Template Designer allowing users to drag/resize the scan crop
/// region and persist it as an [AreaTemplate] in SQLite.
class TemplateDesignerScreen extends ConsumerStatefulWidget {
  final String initialColumn;

  const TemplateDesignerScreen({
    super.key,
    this.initialColumn = 'C',
  });

  @override
  ConsumerState<TemplateDesignerScreen> createState() =>
      _TemplateDesignerScreenState();
}

class _TemplateDesignerScreenState
    extends ConsumerState<TemplateDesignerScreen> {
  late TextEditingController _nameCtrl;
  late TextEditingController _columnCtrl;
  late NormalizedRect _scanBox;

  @override
  void initState() {
    super.initState();
    final ws = ref.read(workspaceProvider);
    _scanBox = ws.selectedArea;
    _nameCtrl = TextEditingController(
      text: 'Scan Box Col ${widget.initialColumn}',
    );
    _columnCtrl = TextEditingController(text: widget.initialColumn);
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _columnCtrl.dispose();
    super.dispose();
  }

  Future<void> _saveAndApply() async {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) return;
    await ref.read(workspaceProvider.notifier).saveCustomAreaTemplate(
          name: name,
          targetColumn:
              _columnCtrl.text.trim().isEmpty ? 'C' : _columnCtrl.text.trim(),
          valueType: ColumnValueType.text,
          area: _scanBox,
          applyImmediately: true,
        );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: AppTheme.accent,
        content: Text('Template "$name" saved & applied to scanner.'),
      ),
    );
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Scan Area Designer',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: AppTheme.s8),
            child: FilledButton.tonalIcon(
              style: FilledButton.styleFrom(
                minimumSize: const Size(44, 38),
                padding: const EdgeInsets.symmetric(horizontal: 12),
              ),
              onPressed: _saveAndApply,
              icon: const Icon(Icons.save_rounded, size: 18),
              label: const Text('Save'),
            ),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(
            AppTheme.s16,
            AppTheme.s16,
            AppTheme.s16,
            AppTheme.s24,
          ),
          children: [
            Text(
              'Drag the box to frame the region you scan most often (receipt total, table, or ID card).',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: AppTheme.s12),

            // Interactive Canvas
            AspectRatio(
              aspectRatio: 0.78,
              child: LayoutBuilder(
                builder: (context, box) {
                  final w = box.maxWidth;
                  final h = box.maxHeight;
                  final left = _scanBox.left * w;
                  final top = _scanBox.top * h;
                  final width = _scanBox.width * w;
                  final height = _scanBox.height * h;

                  return Container(
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(
                        color: scheme.outlineVariant,
                        width: 1.5,
                      ),
                    ),
                    child: Stack(
                      children: [
                        Positioned(
                          left: 18,
                          top: 16,
                          right: 18,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'DOCUMENT / SHEET PREVIEW',
                                style: TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 12,
                                  color: scheme.primary,
                                ),
                              ),
                              const Divider(),
                              Text(
                                'ID: INV-101  |  Item: Office Supplies',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: Colors.grey.shade700,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Positioned(
                          left: left,
                          top: top,
                          width: width,
                          height: height,
                          child: GestureDetector(
                            onPanUpdate: (d) {
                              final nextL = ((left + d.delta.dx) / w)
                                  .clamp(0.04, 0.96 - _scanBox.width);
                              final nextT = ((top + d.delta.dy) / h)
                                  .clamp(0.06, 0.94 - _scanBox.height);
                              setState(() {
                                _scanBox = _scanBox.copyWith(
                                  left: nextL,
                                  top: nextT,
                                );
                              });
                            },
                            child: Container(
                              decoration: BoxDecoration(
                                color: AppTheme.accent.withValues(alpha: 0.16),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: AppTheme.accent,
                                  width: 2.5,
                                ),
                              ),
                              child: Stack(
                                children: [
                                  Center(
                                    child: Text(
                                      'OCR Area (Col ${_columnCtrl.text})',
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w800,
                                        fontSize: 12,
                                        color: AppTheme.accent,
                                      ),
                                    ),
                                  ),
                                  Positioned(
                                    right: 0,
                                    bottom: 0,
                                    child: GestureDetector(
                                      onPanUpdate: (d) {
                                        final nextW = ((width + d.delta.dx) / w)
                                            .clamp(0.20, 0.92);
                                        final nextH = ((height + d.delta.dy) / h)
                                            .clamp(0.10, 0.80);
                                        setState(() {
                                          _scanBox = _scanBox.copyWith(
                                            width: nextW,
                                            height: nextH,
                                          );
                                        });
                                      },
                                      child: Container(
                                        width: 24,
                                        height: 24,
                                        decoration: const BoxDecoration(
                                          color: AppTheme.accent,
                                          borderRadius: BorderRadius.only(
                                            topLeft: Radius.circular(6),
                                            bottomRight: Radius.circular(8),
                                          ),
                                        ),
                                        child: const Icon(
                                          Icons.open_in_full_rounded,
                                          size: 14,
                                          color: Colors.white,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: AppTheme.s16),

            SmartCard(
              child: Column(
                children: [
                  TextField(
                    controller: _nameCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Template Name',
                      prefixIcon: Icon(Icons.bookmark_outline),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _columnCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Default Excel Column',
                      prefixIcon: Icon(Icons.view_column_outlined),
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppTheme.s16),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: _saveAndApply,
                icon: const Icon(Icons.check_rounded),
                label: const Text('Save & Apply Scan Box'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
