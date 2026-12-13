import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/common_cards.dart';
import '../../domain/entities/academic.dart';
import '../../domain/entities/governance.dart';
import '../../domain/entities/scanning.dart';
import '../l10n/app_localizations.dart';
import '../providers/app_providers.dart';

class ResultBottomSheet extends ConsumerStatefulWidget {
  final String initialRegisterNumber;
  final String rawOcrText;
  final String detectedValue;
  final List<DigitConfidence> digitConfidences;
  final double overallConfidence;
  final Uint8List? croppedProofBytes;
  final String? bookletBarcode;
  final List<double> questionWiseMarks;
  final bool isDuplicate;
  final VoidCallback onRetake;

  const ResultBottomSheet({
    super.key,
    required this.initialRegisterNumber,
    required this.rawOcrText,
    required this.detectedValue,
    required this.digitConfidences,
    required this.overallConfidence,
    this.croppedProofBytes,
    this.bookletBarcode,
    this.questionWiseMarks = const [],
    this.isDuplicate = false,
    required this.onRetake,
  });

  @override
  ConsumerState<ResultBottomSheet> createState() => _ResultBottomSheetState();
}

class _ResultBottomSheetState extends ConsumerState<ResultBottomSheet> {
  late TextEditingController _valueController;
  late TextEditingController _regController;
  MarkSpecialStatus _specialStatus = MarkSpecialStatus.normal;
  bool _isEditing = false;
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    _valueController = TextEditingController(text: widget.detectedValue);
    _regController = TextEditingController(text: widget.initialRegisterNumber);

    // Auto voice confirm on open if enabled in Settings
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (ref.read(appSettingsProvider).autoVoiceConfirm) {
        _speakCurrent();
      }
    });
  }

  @override
  void dispose() {
    _valueController.dispose();
    _regController.dispose();
    super.dispose();
  }

  Future<void> _speakCurrent() async {
    final locale = ref.read(localeProvider);
    await ref.read(ttsVoiceServiceProvider).speakConfirmation(
          registerNumber: _regController.text,
          value: _valueController.text,
          languageCode: locale.languageCode,
        );
  }

  void _applySpecialStatus(MarkSpecialStatus status) {
    HapticFeedback.selectionClick();
    setState(() {
      _specialStatus = status;
      if (status != MarkSpecialStatus.normal) {
        _valueController.text = status.code;
      } else {
        _valueController.text = widget.detectedValue;
      }
    });
  }

  Future<void> _confirmAndSave() async {
    final regNo = _regController.text.trim().toUpperCase();
    if (regNo.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: AppTheme.danger,
          content: Text('Please enter or scan the student Register Number.'),
        ),
      );
      return;
    }

    final ws = ref.read(workspaceProvider);
    final session = ws.activeSession;
    if (session == null) return;

    final validation = ref.read(validationEngineProvider);
    final subject = ws.subjects.cast<Subject?>().firstWhere(
          (s) => s?.id == session.subjectId,
          orElse: () => ws.subjects.isNotEmpty ? ws.subjects.first : null,
        );

    final outcome = validation.validateValue(
      rawValue: _valueController.text,
      valueType: session.valueType,
      maxMarks: subject?.maxMarks ?? 100.0,
      specialStatus: _specialStatus,
    );

    if (!outcome.isValid) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppTheme.danger,
          content: Text(outcome.issues.first.message),
        ),
      );
      return;
    }

    setState(() => _isSaving = true);
    HapticFeedback.heavyImpact();

    final qSum = widget.questionWiseMarks.isEmpty
        ? null
        : widget.questionWiseMarks.fold(0.0, (a, b) => a + b);

    try {
      final saved =
          await ref.read(workspaceProvider.notifier).confirmAndSaveScanResult(
                registerNumber: regNo,
                rawOcrText: widget.rawOcrText,
                confirmedValue: outcome.normalizedValue,
                specialStatus: _specialStatus,
                digitConfidences: widget.digitConfidences,
                overallConfidence: widget.overallConfidence,
                croppedProofBytes: widget.croppedProofBytes,
                bookletBarcode: widget.bookletBarcode,
                questionWiseMarks: widget.questionWiseMarks,
                questionSum: qSum,
              );

      if (!mounted) return;
      Navigator.of(context).pop(saved);
    } catch (e) {
      if (!mounted) return;
      setState(() => _isSaving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppTheme.danger,
          content: Text('Could not save to Excel: $e'),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final ws = ref.watch(workspaceProvider);
    final user = ref.watch(authProvider).user;
    final policy = ws.activeSheetPolicy;
    final canEdit = policy?.canEdit(user) ?? true;
    final scheme = Theme.of(context).colorScheme;
    final hasLowConf = widget.digitConfidences.any((d) => d.isLowConfidence);

    final qSum = widget.questionWiseMarks.isEmpty
        ? null
        : widget.questionWiseMarks.fold(0.0, (a, b) => a + b);
    final parsedMark = double.tryParse(_valueController.text);
    final totalMismatch = qSum != null &&
        parsedMark != null &&
        (qSum - parsedMark).abs() > 0.01;

    return Padding(
      padding: EdgeInsets.only(
        left: AppTheme.s16,
        right: AppTheme.s16,
        top: AppTheme.s8,
        bottom: MediaQuery.of(context).viewInsets.bottom + AppTheme.s24,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Header + Proof Thumbnail
            Row(
              children: [
                if (widget.croppedProofBytes != null)
                  ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: Image.memory(
                      widget.croppedProofBytes!,
                      width: 72,
                      height: 48,
                      fit: BoxFit.cover,
                    ),
                  ),
                if (widget.croppedProofBytes != null)
                  const SizedBox(width: AppTheme.s16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Col ${ws.activeSession?.targetColumn ?? 'C'} • ${(widget.overallConfidence * 100).round()}% confidence',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      const SizedBox(height: 4),
                      TextField(
                        controller: _regController,
                        decoration: const InputDecoration(
                          isDense: true,
                          labelText: 'Register No',
                          prefixIcon: Icon(Icons.badge_outlined, size: 18),
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton.filledTonal(
                  tooltip: l10n.t('voice_confirm'),
                  onPressed: _speakCurrent,
                  icon: const Icon(Icons.volume_up_rounded),
                ),
              ],
            ),
            const SizedBox(height: AppTheme.s16),

            // Duplicate / Auto-Total / Low-Confidence Alert Banners
            if (widget.isDuplicate) ...[
              const StatusPill(
                label: 'Duplicate Alert: Booklet already scanned in this batch',
                color: AppTheme.warning,
                icon: Icons.warning_amber_rounded,
              ),
              const SizedBox(height: AppTheme.s8),
            ],
            if (totalMismatch) ...[
              StatusPill(
                label:
                    'Auto-Total Mismatch: Question sum ${qSum.toStringAsFixed(0)} != $parsedMark',
                color: AppTheme.danger,
                icon: Icons.calculate_outlined,
              ),
              const SizedBox(height: AppTheme.s8),
            ],
            if (!canEdit && policy != null) ...[
              StatusPill(
                label: policy.editDeniedReason(user),
                color: policy.accessMode == SheetAccessMode.viewOnly
                    ? AppTheme.warning
                    : AppTheme.danger,
                icon: Icons.lock_outline_rounded,
              ),
              const SizedBox(height: AppTheme.s8),
            ],

            // Large Detected Mark Display with Per-Digit Red Highlights
            SmartCard(
              color: scheme.surfaceContainerHighest.withValues(alpha: 0.35),
              child: Column(
                children: [
                  if (_isEditing)
                    TextField(
                      controller: _valueController,
                      autofocus: true,
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                            fontSize: 38,
                          ),
                      keyboardType: TextInputType.text,
                      onChanged: (_) => setState(() {}),
                    )
                  else
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: _specialStatus != MarkSpecialStatus.normal
                          ? [
                              Text(
                                _specialStatus.code,
                                style: Theme.of(context)
                                    .textTheme
                                    .headlineMedium
                                    ?.copyWith(
                                      fontSize: 44,
                                      color: AppTheme.danger,
                                    ),
                              ),
                            ]
                          : widget.digitConfidences.isEmpty
                              ? [
                                  Text(
                                    _valueController.text.isEmpty
                                        ? '--'
                                        : _valueController.text,
                                    style: Theme.of(context)
                                        .textTheme
                                        .headlineMedium
                                        ?.copyWith(fontSize: 44),
                                  ),
                                ]
                              : widget.digitConfidences.map((dc) {
                                  final low = dc.isLowConfidence;
                                  return Container(
                                    margin: const EdgeInsets.symmetric(
                                      horizontal: 3,
                                    ),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 4,
                                    ),
                                    decoration: BoxDecoration(
                                      color: low
                                          ? AppTheme.danger.withValues(alpha: 0.14)
                                          : Colors.transparent,
                                      borderRadius: BorderRadius.circular(10),
                                      border: low
                                          ? Border.all(
                                              color: AppTheme.danger,
                                              width: 1.5,
                                            )
                                          : null,
                                    ),
                                    child: Text(
                                      dc.character,
                                      style: Theme.of(context)
                                          .textTheme
                                          .headlineMedium
                                          ?.copyWith(
                                            fontSize: 44,
                                            color: low
                                                ? AppTheme.danger
                                                : scheme.onSurface,
                                          ),
                                    ),
                                  );
                                }).toList(),
                    ),
                  if (hasLowConf && !_isEditing) ...[
                    const SizedBox(height: AppTheme.s8),
                    Text(
                      l10n.t('low_conf_warning'),
                      style: const TextStyle(
                        color: AppTheme.danger,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                  if (widget.questionWiseMarks.isNotEmpty) ...[
                    const SizedBox(height: AppTheme.s8),
                    Text(
                      'Q-Marks: ${widget.questionWiseMarks.map((e) => e.toStringAsFixed(0)).join(' + ')} = ${qSum?.toStringAsFixed(0)}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: AppTheme.s16),

            // One-Tap Absent / Malpractice / Withheld Chips
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                ChoiceChip(
                  label: Text(l10n.t('absent')),
                  selected: _specialStatus == MarkSpecialStatus.absent,
                  onSelected: (s) => _applySpecialStatus(
                    s ? MarkSpecialStatus.absent : MarkSpecialStatus.normal,
                  ),
                ),
                ChoiceChip(
                  label: Text(l10n.t('malpractice')),
                  selected: _specialStatus == MarkSpecialStatus.malpractice,
                  onSelected: (s) => _applySpecialStatus(
                    s
                        ? MarkSpecialStatus.malpractice
                        : MarkSpecialStatus.normal,
                  ),
                ),
                ChoiceChip(
                  label: Text(l10n.t('withheld')),
                  selected: _specialStatus == MarkSpecialStatus.withheld,
                  onSelected: (s) => _applySpecialStatus(
                    s ? MarkSpecialStatus.withheld : MarkSpecialStatus.normal,
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppTheme.s16),

            // Confirm, Edit, Retake Action Row
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () {
                      Navigator.of(context).pop();
                      widget.onRetake();
                    },
                    icon: const Icon(Icons.refresh_rounded),
                    label: Text(l10n.t('retake')),
                  ),
                ),
                const SizedBox(width: AppTheme.s8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: canEdit
                        ? () => setState(() => _isEditing = !_isEditing)
                        : null,
                    icon: Icon(
                      _isEditing ? Icons.check_rounded : Icons.edit_rounded,
                    ),
                    label: Text(_isEditing ? 'Done' : l10n.t('edit')),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppTheme.s8),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: canEdit ? AppTheme.accent : AppTheme.warning,
                ),
                onPressed: (!canEdit || _isSaving) ? null : _confirmAndSave,
                icon: _isSaving
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : Icon(
                        canEdit
                            ? Icons.check_circle_rounded
                            : Icons.lock_outline_rounded,
                      ),
                label: Text(
                  canEdit
                      ? l10n.t('confirm')
                      : 'Locked (${policy?.accessMode.label ?? 'View Only'})',
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
