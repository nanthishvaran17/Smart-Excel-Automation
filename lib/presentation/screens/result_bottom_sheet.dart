import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/common_cards.dart';
import '../../domain/entities/governance.dart';
import '../../domain/entities/scanning.dart';
import '../l10n/app_localizations.dart';
import '../providers/app_providers.dart';

/// Quick review sheet for single-entry scans (with per-character low-confidence
/// highlights, voice readback, and 1-tap save to Excel/Google Sheet).
class ResultBottomSheet extends ConsumerStatefulWidget {
  final String initialKey;
  final String initialLabel;
  final String rawOcrText;
  final String detectedValue;
  final List<DigitConfidence> digitConfidences;
  final double overallConfidence;
  final Uint8List? croppedProofBytes;
  final String? barcodeValue;
  final VoidCallback onRetake;

  const ResultBottomSheet({
    super.key,
    this.initialKey = '',
    this.initialLabel = '',
    required this.rawOcrText,
    required this.detectedValue,
    required this.digitConfidences,
    required this.overallConfidence,
    this.croppedProofBytes,
    this.barcodeValue,
    required this.onRetake,
  });

  @override
  ConsumerState<ResultBottomSheet> createState() => _ResultBottomSheetState();
}

class _ResultBottomSheetState extends ConsumerState<ResultBottomSheet> {
  late TextEditingController _valueController;
  late TextEditingController _keyController;
  late TextEditingController _labelController;
  bool _isEditing = false;
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    _valueController = TextEditingController(text: widget.detectedValue);
    _keyController = TextEditingController(text: widget.initialKey);
    _labelController = TextEditingController(text: widget.initialLabel);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (ref.read(appSettingsProvider).autoVoiceConfirm) {
        _speakCurrent();
      }
    });
  }

  @override
  void dispose() {
    _valueController.dispose();
    _keyController.dispose();
    _labelController.dispose();
    super.dispose();
  }

  Future<void> _speakCurrent() async {
    final locale = ref.read(localeProvider);
    await ref.read(ttsVoiceServiceProvider).speakConfirmation(
          label: _labelController.text.isNotEmpty
              ? _labelController.text
              : _keyController.text,
          value: _valueController.text,
          languageCode: locale.languageCode,
        );
  }

  Future<void> _confirmAndSave() async {
    final ws = ref.read(workspaceProvider);
    final session = ws.activeSession;
    if (session == null) return;

    final validation = ref.read(validationEngineProvider);
    final outcome = validation.validateValue(
      rawValue: _valueController.text,
      valueType: session.valueType,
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

    try {
      final saved =
          await ref.read(workspaceProvider.notifier).convertScanToSheet(
                rowKey: _keyController.text.trim(),
                rowLabel: _labelController.text.trim(),
                rawOcrText: widget.rawOcrText,
                confirmedValue: outcome.normalizedValue,
                digitConfidences: widget.digitConfidences,
                overallConfidence: widget.overallConfidence,
                croppedProofBytes: widget.croppedProofBytes,
                barcodeValue: widget.barcodeValue,
              );

      if (!mounted) return;
      Navigator.of(context).pop(saved);
    } catch (e) {
      if (!mounted) return;
      setState(() => _isSaving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppTheme.danger,
          content: Text('Could not save to sheet: $e'),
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
            Row(
              children: [
                if (widget.croppedProofBytes != null) ...[
                  ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: Image.memory(
                      widget.croppedProofBytes!,
                      width: 72,
                      height: 48,
                      fit: BoxFit.cover,
                    ),
                  ),
                  const SizedBox(width: AppTheme.s16),
                ],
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
                        controller: _keyController,
                        decoration: const InputDecoration(
                          isDense: true,
                          labelText: 'ID / Key (Optional)',
                          prefixIcon: Icon(Icons.tag_rounded, size: 18),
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
            const SizedBox(height: AppTheme.s8),
            TextField(
              controller: _labelController,
              decoration: const InputDecoration(
                isDense: true,
                labelText: 'Label / Item (Optional)',
                prefixIcon: Icon(Icons.label_outline_rounded, size: 18),
              ),
            ),
            const SizedBox(height: AppTheme.s16),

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
                            fontSize: 32,
                          ),
                      keyboardType: TextInputType.text,
                      onChanged: (_) => setState(() {}),
                    )
                  else
                    Wrap(
                      alignment: WrapAlignment.center,
                      children: widget.digitConfidences.isEmpty ||
                              _valueController.text.length > 16
                          ? [
                              Text(
                                _valueController.text.isEmpty
                                    ? '--'
                                    : _valueController.text,
                                textAlign: TextAlign.center,
                                style: Theme.of(context)
                                    .textTheme
                                    .headlineMedium
                                    ?.copyWith(fontSize: 30),
                              ),
                            ]
                          : widget.digitConfidences.map((dc) {
                              final low = dc.isLowConfidence;
                              return Container(
                                margin: const EdgeInsets.symmetric(
                                  horizontal: 2,
                                ),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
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
                                        fontSize: 36,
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
                ],
              ),
            ),
            const SizedBox(height: AppTheme.s16),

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
