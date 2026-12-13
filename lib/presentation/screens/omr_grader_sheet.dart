import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/common_cards.dart';
import '../../data/services/omr_auto_grader_service.dart';
import '../../domain/entities/scanning.dart';
import '../providers/app_providers.dart';

/// Offline OMR / MCQ Bubble Auto-Grader sheet powered by [OmrAutoGraderService].
class OmrGraderSheet extends ConsumerStatefulWidget {
  const OmrGraderSheet({super.key});

  @override
  ConsumerState<OmrGraderSheet> createState() => _OmrGraderSheetState();
}

class _OmrGraderSheetState extends ConsumerState<OmrGraderSheet> {
  final _regCtrl = TextEditingController();
  final _keyCtrl = TextEditingController(
    text: '1:A, 2:C, 3:B, 4:D, 5:A, 6:B, 7:C, 8:D, 9:A, 10:B',
  );
  final _marksPerCorrectCtrl = TextEditingController(text: '1');
  final _negPenaltyCtrl = TextEditingController(text: '0');

  bool _isEvaluating = false;
  OmrEvaluationResult? _result;
  Uint8List? _lastImageBytes;

  @override
  void dispose() {
    _regCtrl.dispose();
    _keyCtrl.dispose();
    _marksPerCorrectCtrl.dispose();
    _negPenaltyCtrl.dispose();
    super.dispose();
  }

  Future<void> _evaluateBytes(Uint8List bytes, {bool isSample = false}) async {
    setState(() {
      _isEvaluating = true;
      _lastImageBytes = bytes;
    });
    try {
      final answerKey = OmrAutoGraderService.parseAnswerKey(_keyCtrl.text);
      final qCount = answerKey.isEmpty ? 10 : answerKey.length;
      final res = await ref.read(omrAutoGraderServiceProvider).evaluateFromBytes(
            imageBytes: bytes,
            answerKey: answerKey,
            questionCount: qCount,
            marksPerCorrect:
                double.tryParse(_marksPerCorrectCtrl.text.trim()) ?? 1.0,
            negativePenalty:
                double.tryParse(_negPenaltyCtrl.text.trim()) ?? 0.0,
          );
      if (!isSample && _regCtrl.text.trim().isEmpty) {
        try {
          final ws = ref.read(workspaceProvider);
          final knownRegs = <String>{
            ...?ws.excelPreview?.registerToRowIndex.keys,
            ...ws.students.map((s) => s.registerNumber),
          };
          final ocr = await ref.read(ocrServiceProvider).recognizeFromBytes(
                imageBytes: bytes,
                valueType: ColumnValueType.registerNo,
                knownRegisterNumbers: knownRegs,
              );
          if (ocr.detectedRegisterNumber != null &&
              ocr.detectedRegisterNumber!.isNotEmpty) {
            _regCtrl.text = ocr.detectedRegisterNumber!;
          }
        } catch (_) {}
      }
      if (!mounted) return;
      setState(() => _result = res);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: AppTheme.danger,
            content: Text('Could not evaluate OMR image: $e'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isEvaluating = false);
    }
  }

  Future<void> _pickOmrImage(ImageSource source) async {
    try {
      final picked = await ImagePicker().pickImage(source: source);
      if (picked == null) return;
      final bytes = await picked.readAsBytes();
      if (bytes.isEmpty) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Selected image file is empty.')),
          );
        }
        return;
      }
      await _evaluateBytes(bytes);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: AppTheme.danger,
            content: Text('Could not open OMR image: $e'),
          ),
        );
      }
    }
  }

  Future<void> _runSampleOmr() async {
    if (_regCtrl.text.trim().isEmpty) {
      _regCtrl.text = '24CS001';
    }
    final bytes = OmrAutoGraderService.generateSampleOmrSheetBytes(
      shadedAnswers: const {
        1: 'A',
        2: 'C',
        3: 'B',
        4: 'D',
        5: 'A',
        6: 'B',
        7: 'C',
        8: 'A', // intentional mismatch with key D
        9: 'A',
        10: 'B',
      },
    );
    await _evaluateBytes(bytes, isSample: true);
  }

  Future<void> _saveOmrScoreToExcel() async {
    final res = _result;
    if (res == null) return;
    final reg = _regCtrl.text.trim().toUpperCase();
    if (reg.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: AppTheme.danger,
          content: Text('Please enter Student Register Number before saving.'),
        ),
      );
      return;
    }

    final scoreStr = res.totalScore == res.totalScore.roundToDouble()
        ? res.totalScore.toStringAsFixed(0)
        : res.totalScore.toStringAsFixed(2);

    final digitConfs = scoreStr
        .split('')
        .map((c) => DigitConfidence(character: c, confidence: 0.96))
        .toList();

    final answerKey = OmrAutoGraderService.parseAnswerKey(_keyCtrl.text);
    final marksPerCorrect =
        double.tryParse(_marksPerCorrectCtrl.text.trim()) ?? 1.0;
    final negPenalty = double.tryParse(_negPenaltyCtrl.text.trim()) ?? 0.0;
    final questionMarks = res.detectedResponses.entries.map((e) {
      final expected = answerKey[e.key]?.trim().toUpperCase();
      if (expected == null || expected.isEmpty) return 0.0;
      return e.value.trim().toUpperCase() == expected
          ? marksPerCorrect
          : -negPenalty;
    }).toList();

    await ref.read(workspaceProvider.notifier).confirmAndSaveScanResult(
          registerNumber: reg,
          rawOcrText: scoreStr,
          confirmedValue: scoreStr,
          specialStatus: MarkSpecialStatus.normal,
          digitConfidences: digitConfs,
          overallConfidence: 0.96,
          croppedProofBytes: _lastImageBytes,
          questionWiseMarks: questionMarks,
          questionSum: res.totalScore,
        );

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: AppTheme.accent,
        content: Text('OMR score $scoreStr saved for $reg to Excel & Vault.'),
      ),
    );
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final res = _result;
    final answerKey = OmrAutoGraderService.parseAnswerKey(_keyCtrl.text);

    return DraggableScrollableSheet(
      initialChildSize: 0.86,
      minChildSize: 0.5,
      maxChildSize: 0.95,
      expand: false,
      builder: (context, scrollCtrl) => ListView(
        controller: scrollCtrl,
        padding: EdgeInsets.fromLTRB(
          AppTheme.s16,
          AppTheme.s8,
          AppTheme.s16,
          MediaQuery.viewInsetsOf(context).bottom + AppTheme.s24,
        ),
        children: [
          Row(
            children: [
              const Icon(Icons.ballot_outlined, color: AppTheme.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'OMR / MCQ Bubble Auto-Grader',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              const StatusPill(
                label: 'OFFLINE CV',
                color: AppTheme.accent,
              ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _regCtrl,
            textCapitalization: TextCapitalization.characters,
            decoration: const InputDecoration(
              labelText: 'Student Register Number',
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _keyCtrl,
            maxLines: 2,
            decoration: const InputDecoration(
              labelText: 'Answer Key (e.g. 1:A, 2:C, 3:B...)',
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _marksPerCorrectCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: '+Marks / Correct',
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _negPenaltyCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: '-Negative Penalty',
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: _OmrActionTile(
                    icon: Icons.camera_alt_outlined,
                    label: 'Camera',
                    onTap: _isEvaluating
                        ? null
                        : () => _pickOmrImage(ImageSource.camera),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _OmrActionTile(
                    icon: Icons.photo_library_outlined,
                    label: 'Gallery',
                    onTap: _isEvaluating
                        ? null
                        : () => _pickOmrImage(ImageSource.gallery),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _OmrActionTile(
                    icon: Icons.auto_fix_high_rounded,
                    label: 'Sample',
                    highlighted: true,
                    onTap: _isEvaluating ? null : _runSampleOmr,
                  ),
                ),
              ],
            ),
          ),
          if (_isEvaluating) ...[
            const SizedBox(height: 16),
            const Center(child: CircularProgressIndicator()),
          ],
          if (res != null) ...[
            const SizedBox(height: 16),
            SmartCard(
              borderColor: AppTheme.accent,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Score: ${res.totalScore}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context)
                              .textTheme
                              .headlineSmall
                              ?.copyWith(fontWeight: FontWeight.w800),
                        ),
                      ),
                      const SizedBox(width: 8),
                      StatusPill(
                        label: '${res.correctCount}✓  ${res.wrongCount}✗  ${res.unansweredCount}-',
                        color: AppTheme.primary,
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: res.detectedResponses.entries.map((e) {
                      final expected = answerKey[e.key]?.toUpperCase();
                      final isRight = expected != null && expected == e.value;
                      return StatusPill(
                        label: 'Q${e.key}:${e.value}${isRight ? "✓" : "✗"}',
                        color: isRight ? AppTheme.accent : AppTheme.danger,
                      );
                    }).toList(),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: _saveOmrScoreToExcel,
                icon: const Icon(Icons.save_alt_rounded),
                label: const Text('Save OMR Score to Excel & Vault'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _OmrActionTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool highlighted;
  final VoidCallback? onTap;

  const _OmrActionTile({
    required this.icon,
    required this.label,
    this.highlighted = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SmartCard(
      onTap: onTap,
      color: highlighted
          ? scheme.primary.withValues(alpha: 0.1)
          : scheme.surfaceContainerHighest.withValues(alpha: 0.35),
      borderColor: highlighted
          ? scheme.primary.withValues(alpha: 0.45)
          : scheme.outlineVariant,
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 6),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            icon,
            size: 22,
            color: highlighted ? scheme.primary : scheme.onSurface,
          ),
          const SizedBox(height: 4),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: highlighted ? scheme.primary : scheme.onSurface,
            ),
          ),
        ],
      ),
    );
  }
}
