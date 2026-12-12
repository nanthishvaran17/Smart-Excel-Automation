import 'dart:io';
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
  final _regCtrl = TextEditingController(text: '24CS001');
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

  Future<void> _evaluateBytes(Uint8List bytes) async {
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
      if (!mounted) return;
      setState(() => _result = res);
    } finally {
      if (mounted) setState(() => _isEvaluating = false);
    }
  }

  Future<void> _pickOmrImage(ImageSource source) async {
    final picked = await ImagePicker().pickImage(source: source);
    if (picked == null) return;
    final bytes = await File(picked.path).readAsBytes();
    await _evaluateBytes(bytes);
  }

  Future<void> _runSampleOmr() async {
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
    await _evaluateBytes(bytes);
  }

  Future<void> _saveOmrScoreToExcel() async {
    final res = _result;
    if (res == null) return;
    final reg = _regCtrl.text.trim().toUpperCase();
    if (reg.isEmpty) return;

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
        padding: const EdgeInsets.all(AppTheme.s16),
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
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _isEvaluating
                      ? null
                      : () => _pickOmrImage(ImageSource.camera),
                  icon: const Icon(Icons.camera_alt_outlined),
                  label: const Text('Camera'),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _isEvaluating
                      ? null
                      : () => _pickOmrImage(ImageSource.gallery),
                  icon: const Icon(Icons.photo_library_outlined),
                  label: const Text('Gallery'),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: FilledButton.tonalIcon(
                  onPressed: _isEvaluating ? null : _runSampleOmr,
                  icon: const Icon(Icons.auto_fix_high_rounded),
                  label: const Text('Sample'),
                ),
              ),
            ],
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
                      Text(
                        'Score: ${res.totalScore}',
                        style: Theme.of(context)
                            .textTheme
                            .headlineSmall
                            ?.copyWith(fontWeight: FontWeight.w800),
                      ),
                      const Spacer(),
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
            FilledButton.icon(
              onPressed: _saveOmrScoreToExcel,
              icon: const Icon(Icons.save_alt_rounded),
              label: const Text('Save OMR Score to Excel & Vault'),
            ),
          ],
        ],
      ),
    );
  }
}
