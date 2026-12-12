import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/common_cards.dart';
import '../../data/services/ai_assistant_service.dart';
import '../../domain/entities/academic.dart';
import '../providers/app_providers.dart';

/// ChatGPT-style MarkGPT AI Assistant sheet for staff, HODs, and Exam Cell.
class AiAssistantSheet extends ConsumerStatefulWidget {
  const AiAssistantSheet({super.key});

  @override
  ConsumerState<AiAssistantSheet> createState() => _AiAssistantSheetState();
}

class _AiAssistantSheetState extends ConsumerState<AiAssistantSheet> {
  final _inputCtrl = TextEditingController();
  final List<AiChatMessage> _messages = [];
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    _messages.add(
      AiChatMessage(
        id: 'WELCOME',
        isUser: false,
        text:
            'Hi! I am MarkGPT, your Smart Mark Scan assistant. Ask me about class averages, toppers, arrears, grace marks, low-confidence digits, or HOD approval notes.',
        sourceTag: 'Offline + Cloud Ready',
        timestamp: DateTime.now(),
      ),
    );
  }

  @override
  void dispose() {
    _inputCtrl.dispose();
    super.dispose();
  }

  Future<void> _send(String prompt) async {
    final trimmed = prompt.trim();
    if (trimmed.isEmpty || _sending) return;
    _inputCtrl.clear();
    HapticFeedback.selectionClick();

    setState(() {
      _sending = true;
      _messages.add(
        AiChatMessage(
          id: 'USR-${DateTime.now().microsecondsSinceEpoch}',
          isUser: true,
          text: trimmed,
          sourceTag: 'You',
          timestamp: DateTime.now(),
        ),
      );
    });

    final ws = ref.read(workspaceProvider);
    final settings = ref.read(appSettingsProvider);
    final inst = ref.read(institutionProvider);
    final resultEngine = ref.read(resultEngineProvider);
    final subject = ws.subjects.isNotEmpty ? ws.subjects.first : null;
    final analytics = resultEngine.computeClassAnalytics(
      results: ws.activeSessionResults,
      maxMarks: subject?.maxMarks ?? 100,
      passMarks: subject?.passMarks ?? 40,
    );

    final markByReg = {
      for (final r in ws.activeSessionResults) r.registerNumber: r.numericMark,
    };
    final absentRegs = {
      for (final r in ws.activeSessionResults)
        if (r.confirmedValue.toUpperCase() == 'AB') r.registerNumber,
    };

    final activeSubject = ws.subjects.firstWhere(
      (s) => s.id == (ws.activeSession?.subjectId ?? 'SUB-CS301'),
      orElse: () =>
          subject ??
          const Subject(
            id: 'SUB-CS301',
            code: 'CS301',
            name: 'Subject',
            credits: 4,
            maxMarks: 100,
            passMarks: 40,
            semester: 3,
          ),
    );
    final studentByReg = {
      for (final st in ws.students) st.registerNumber: st,
    };
    final recordedRegs = {
      ...markByReg.keys,
      ...absentRegs,
    }.toList();

    final summaries = recordedRegs.map((reg) {
      final st = studentByReg[reg] ??
          Student(
            id: 'STU-$reg',
            registerNumber: reg,
            name: ws.activeSessionResults
                .firstWhere((r) => r.registerNumber == reg)
                .studentName,
            department: activeSubject.code,
          );
      final rawMap = <String, double?>{
        activeSubject.id: markByReg[reg],
      };
      final absentSet = <String>{
        if (absentRegs.contains(reg)) activeSubject.id,
      };
      return resultEngine.computeStudentResult(
        student: st,
        subjects: [activeSubject],
        rawMarksBySubjectId: rawMap,
        absentSubjectIds: absentSet,
        graceRule: ws.graceRule,
      );
    }).toList();

    final apiKey = settings.aiProviderMode == AiProviderMode.offlineSmart
        ? null
        : await ref.read(authSecurityServiceProvider).readAiApiKey();
    final locale = ref.read(localeProvider);

    final reply = await ref.read(aiAssistantServiceProvider).ask(
          prompt: trimmed,
          mode: settings.aiProviderMode,
          apiKey: apiKey,
          modelName: settings.aiModelName,
          replyInTamil: settings.aiReplyInTamil || locale.languageCode == 'ta',
          institution: inst,
          session: ws.activeSession,
          results: ws.activeSessionResults,
          analytics: analytics,
          studentSummaries: summaries,
          graceRule: ws.graceRule,
        );

    if (!mounted) return;
    setState(() {
      _sending = false;
      _messages.add(reply);
    });
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(appSettingsProvider);
    final scheme = Theme.of(context).colorScheme;
    const quickPrompts = [
      'Class summary & topper',
      'Who failed or needs grace?',
      'Check low-confidence marks',
      'Draft HOD approval note',
    ];

    return Material(
      color: scheme.surface,
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.78,
        child: Padding(
          padding: EdgeInsets.only(
            left: AppTheme.s16,
            right: AppTheme.s16,
            top: AppTheme.s8,
            bottom: MediaQuery.of(context).viewInsets.bottom + AppTheme.s16,
          ),
          child: Column(
          children: [
            Row(
              children: [
                CircleAvatar(
                  backgroundColor: scheme.primary.withValues(alpha: 0.14),
                  child: Icon(Icons.auto_awesome_rounded, color: scheme.primary),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'MarkGPT Exam Assistant',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      Text(
                        settings.aiProviderMode.label,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                StatusPill(
                  label: settings.aiProviderMode == AiProviderMode.offlineSmart
                      ? 'OFFLINE'
                      : 'CLOUD + FALLBACK',
                  color: scheme.secondary,
                ),
              ],
            ),
            const SizedBox(height: AppTheme.s8),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: quickPrompts
                    .map(
                      (p) => Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ActionChip(
                          label: Text(p, style: const TextStyle(fontSize: 12)),
                          onPressed: () => _send(p),
                        ),
                      ),
                    )
                    .toList(),
              ),
            ),
            const SizedBox(height: AppTheme.s8),
            Expanded(
              child: ListView.separated(
                itemCount: _messages.length,
                separatorBuilder: (_, __) => const SizedBox(height: 8),
                itemBuilder: (context, index) {
                  final msg = _messages[index];
                  return Align(
                    alignment: msg.isUser
                        ? Alignment.centerRight
                        : Alignment.centerLeft,
                    child: Container(
                      constraints: const BoxConstraints(maxWidth: 320),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: msg.isUser
                            ? scheme.primary
                            : scheme.surfaceContainerHighest
                                .withValues(alpha: 0.65),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            msg.text,
                            style: TextStyle(
                              color: msg.isUser
                                  ? scheme.onPrimary
                                  : scheme.onSurface,
                              fontSize: 13.5,
                              height: 1.4,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                msg.sourceTag,
                                style: TextStyle(
                                  fontSize: 10,
                                  color: msg.isUser
                                      ? scheme.onPrimary.withValues(alpha: 0.75)
                                      : scheme.onSurface.withValues(alpha: 0.55),
                                ),
                              ),
                              if (!msg.isUser) ...[
                                const SizedBox(width: 8),
                                GestureDetector(
                                  onTap: () {
                                    Clipboard.setData(
                                      ClipboardData(text: msg.text),
                                    );
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(
                                        content: Text('Copied AI reply'),
                                      ),
                                    );
                                  },
                                  child: Icon(
                                    Icons.copy_rounded,
                                    size: 13,
                                    color: scheme.primary,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: AppTheme.s8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _inputCtrl,
                    onSubmitted: _send,
                    decoration: const InputDecoration(
                      hintText: 'Ask MarkGPT anything about this batch...',
                      isDense: true,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filled(
                  onPressed: _sending ? null : () => _send(_inputCtrl.text),
                  icon: _sending
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.send_rounded),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
    );
  }
}
