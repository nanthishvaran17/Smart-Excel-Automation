import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/common_cards.dart';
import '../../domain/entities/scanning.dart';
import '../providers/app_providers.dart';

/// Visual Front-Page Booklet Template Designer allowing staff to drag/resize
/// the target mark region (Total / Register / Part-A) and persist it as an
/// [AreaTemplate] in SQLite.
class TemplateDesignerScreen extends ConsumerStatefulWidget {
  final String initialSubjectCode;
  final String initialColumn;

  const TemplateDesignerScreen({
    super.key,
    this.initialSubjectCode = 'CS301',
    this.initialColumn = 'C',
  });

  @override
  ConsumerState<TemplateDesignerScreen> createState() =>
      _TemplateDesignerScreenState();
}

class _TemplateDesignerScreenState
    extends ConsumerState<TemplateDesignerScreen> {
  late TextEditingController _nameCtrl;
  late TextEditingController _subjectCtrl;
  late TextEditingController _columnCtrl;
  late TextEditingController _maxMarksCtrl;

  String _activeZone = 'Total Mark Box';
  late NormalizedRect _totalBox;
  NormalizedRect _regBox = const NormalizedRect(
    left: 0.14,
    top: 0.18,
    width: 0.45,
    height: 0.12,
  );
  NormalizedRect _omrBox = const NormalizedRect(
    left: 0.14,
    top: 0.56,
    width: 0.72,
    height: 0.26,
  );

  @override
  void initState() {
    super.initState();
    final ws = ref.read(workspaceProvider);
    _totalBox = ws.selectedArea;
    _nameCtrl = TextEditingController(
      text: '${widget.initialSubjectCode} Front-Page Format',
    );
    _subjectCtrl = TextEditingController(text: widget.initialSubjectCode);
    _columnCtrl = TextEditingController(text: widget.initialColumn);
    _maxMarksCtrl = TextEditingController(text: '100');
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _subjectCtrl.dispose();
    _columnCtrl.dispose();
    _maxMarksCtrl.dispose();
    super.dispose();
  }

  NormalizedRect get _currentBox => switch (_activeZone) {
        'Register No Box' => _regBox,
        'Part-A / OMR Box' => _omrBox,
        _ => _totalBox,
      };

  void _updateCurrentBox(NormalizedRect next) {
    setState(() {
      switch (_activeZone) {
        case 'Register No Box':
          _regBox = next;
          break;
        case 'Part-A / OMR Box':
          _omrBox = next;
          break;
        default:
          _totalBox = next;
      }
    });
  }

  Future<void> _saveAndApply() async {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) return;
    await ref.read(workspaceProvider.notifier).saveCustomAreaTemplate(
          name: name,
          subjectCode: _subjectCtrl.text.trim().isEmpty
              ? 'CS301'
              : _subjectCtrl.text.trim(),
          targetColumn:
              _columnCtrl.text.trim().isEmpty ? 'C' : _columnCtrl.text.trim(),
          valueType: ColumnValueType.number,
          area: _totalBox,
          maxMarks: double.tryParse(_maxMarksCtrl.text.trim()) ?? 100,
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
          'Booklet Template Designer',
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
          SmartCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Drag & Resize Front-Page Regions',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 6),
                Text(
                  'Select a region chip below, then drag the highlighted box over the sample answer booklet front page.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    'Total Mark Box',
                    'Register No Box',
                    'Part-A / OMR Box',
                  ].map((zone) {
                    return ChoiceChip(
                      label: Text(zone),
                      selected: _activeZone == zone,
                      onSelected: (_) => setState(() => _activeZone = zone),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 12),
                AspectRatio(
                  aspectRatio: 0.78,
                  child: LayoutBuilder(
                    builder: (context, box) {
                      final w = box.maxWidth;
                      final h = box.maxHeight;
                      return Container(
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: Colors.grey.shade400),
                        ),
                        child: Stack(
                          children: [
                            // Mock Answer Booklet Front Page Layout
                            Positioned.fill(
                              child: Padding(
                                padding: const EdgeInsets.all(14),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Center(
                                      child: Text(
                                        'UNIVERSITY ANSWER BOOKLET',
                                        style: TextStyle(
                                          color: Colors.indigo.shade900,
                                          fontWeight: FontWeight.w800,
                                          fontSize: 12,
                                        ),
                                      ),
                                    ),
                                    const Divider(),
                                    const SizedBox(height: 12),
                                    Text(
                                      'REG NO: [ 24CS001 ]',
                                      style: TextStyle(
                                        color: Colors.grey.shade800,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    const SizedBox(height: 24),
                                    Container(
                                      padding: const EdgeInsets.all(10),
                                      decoration: BoxDecoration(
                                        border: Border.all(
                                          color: Colors.grey.shade400,
                                        ),
                                      ),
                                      child: Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.spaceBetween,
                                        children: [
                                          Flexible(
                                            child: Text(
                                              'GRAND TOTAL',
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                color: Colors.grey.shade800,
                                                fontSize: 12,
                                                fontWeight: FontWeight.w700,
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          const Flexible(
                                            child: FittedBox(
                                              fit: BoxFit.scaleDown,
                                              child: Text(
                                                '85 / 100',
                                                style: TextStyle(
                                                  color: Colors.black87,
                                                  fontWeight: FontWeight.w900,
                                                  fontSize: 15,
                                                ),
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(height: 28),
                                    Text(
                                      'PART-A OMR / QUESTION GRID',
                                      style: TextStyle(
                                        color: Colors.grey.shade700,
                                        fontSize: 11,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    const SizedBox(height: 6),
                                    Expanded(
                                      child: Container(
                                        decoration: BoxDecoration(
                                          border: Border.all(
                                            color: Colors.grey.shade300,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            _buildDraggableZone(
                              label: 'Reg No',
                              rect: _regBox,
                              color: Colors.blue,
                              active: _activeZone == 'Register No Box',
                              w: w,
                              h: h,
                              onTap: () =>
                                  setState(() => _activeZone = 'Register No Box'),
                              onChanged: (r) => setState(() => _regBox = r),
                            ),
                            _buildDraggableZone(
                              label: 'Total Mark',
                              rect: _totalBox,
                              color: scheme.secondary,
                              active: _activeZone == 'Total Mark Box',
                              w: w,
                              h: h,
                              onTap: () =>
                                  setState(() => _activeZone = 'Total Mark Box'),
                              onChanged: (r) => setState(() => _totalBox = r),
                            ),
                            _buildDraggableZone(
                              label: 'Part-A OMR',
                              rect: _omrBox,
                              color: Colors.deepPurple,
                              active: _activeZone == 'Part-A / OMR Box',
                              w: w,
                              h: h,
                              onTap: () => setState(
                                () => _activeZone = 'Part-A / OMR Box',
                              ),
                              onChanged: (r) => setState(() => _omrBox = r),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  '$_activeZone: left ${(100 * _currentBox.left).round()}% • top ${(100 * _currentBox.top).round()}% • width ${(100 * _currentBox.width).round()}% • height ${(100 * _currentBox.height).round()}%',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    TextButton.icon(
                      onPressed: () =>
                          _updateCurrentBox(NormalizedRect.defaultBookletBox),
                      icon: const Icon(Icons.restart_alt_rounded, size: 18),
                      label: const Text('Reset Zone'),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: AppTheme.s16),
          SmartCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Template Metadata',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _nameCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Template Name',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _subjectCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Subject Code',
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _columnCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Excel Col (e.g. C)',
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _maxMarksCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Max Marks',
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: _saveAndApply,
                    icon: const Icon(Icons.check_circle_outline_rounded),
                    label: const Text('Save Template & Apply to Scanner'),
                  ),
                ),
              ],
            ),
          ),
        ],
        ),
      ),
    );
  }

  Widget _buildDraggableZone({
    required String label,
    required NormalizedRect rect,
    required Color color,
    required bool active,
    required double w,
    required double h,
    required VoidCallback onTap,
    required ValueChanged<NormalizedRect> onChanged,
  }) {
    final left = rect.left * w;
    final top = rect.top * h;
    final width = rect.width * w;
    final height = rect.height * h;

    return Positioned(
      left: left,
      top: top,
      width: width,
      height: height,
      child: GestureDetector(
        onTap: onTap,
        onPanUpdate: (d) {
          onTap();
          final nextLeft =
              ((left + d.delta.dx) / w).clamp(0.02, 0.98 - rect.width);
          final nextTop =
              ((top + d.delta.dy) / h).clamp(0.02, 0.98 - rect.height);
          onChanged(rect.copyWith(left: nextLeft, top: nextTop));
        },
        child: Container(
          decoration: BoxDecoration(
            color: color.withValues(alpha: active ? 0.22 : 0.08),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: color,
              width: active ? 2.5 : 1.4,
            ),
          ),
          child: Stack(
            children: [
              Positioned(
                left: 6,
                top: 4,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: color,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    label,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
              if (active)
                Positioned(
                  right: 0,
                  bottom: 0,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onPanUpdate: (d) {
                      final nextW = ((width + d.delta.dx) / w)
                          .clamp(0.18, 0.95 - rect.left);
                      final nextH = ((height + d.delta.dy) / h)
                          .clamp(0.08, 0.95 - rect.top);
                      onChanged(rect.copyWith(width: nextW, height: nextH));
                    },
                    child: SizedBox(
                      width: 40,
                      height: 40,
                      child: Align(
                        alignment: Alignment.bottomRight,
                        child: Container(
                          width: 26,
                          height: 26,
                          decoration: BoxDecoration(
                            color: color,
                            borderRadius: const BorderRadius.only(
                              topLeft: Radius.circular(8),
                              bottomRight: Radius.circular(8),
                            ),
                          ),
                          child: const Icon(
                            Icons.open_in_full_rounded,
                            size: 15,
                            color: Colors.white,
                          ),
                        ),
                      ),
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
