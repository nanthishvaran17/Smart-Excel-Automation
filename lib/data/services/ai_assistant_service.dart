import 'dart:convert';
import 'dart:io';

import '../../domain/entities/academic.dart';
import '../../domain/entities/governance.dart';
import '../../domain/entities/reports.dart';
import '../../domain/entities/scanning.dart';
import '../../domain/services/future_hooks.dart';

enum AiProviderMode {
  offlineSmart,
  openAiChatGpt,
  googleGemini;

  String get label {
    switch (this) {
      case AiProviderMode.offlineSmart:
        return 'Offline Exam AI';
      case AiProviderMode.openAiChatGpt:
        return 'Cloud ChatGPT';
      case AiProviderMode.googleGemini:
        return 'Cloud Gemini';
    }
  }
}

class AiChatMessage {
  final String id;
  final bool isUser;
  final String text;
  final String sourceTag;
  final DateTime timestamp;

  const AiChatMessage({
    required this.id,
    required this.isUser,
    required this.text,
    required this.sourceTag,
    required this.timestamp,
  });
}

/// MarkGPT — Offline-first Exam AI Assistant with optional Cloud ChatGPT / Gemini
/// support when an institutional or personal API key is configured in Settings.
class AiAssistantService {
  final HeuristicPerformancePredictor _predictor;

  AiAssistantService({HeuristicPerformancePredictor? predictor})
      : _predictor = predictor ?? HeuristicPerformancePredictor();

  /// Generates an answer using Cloud ChatGPT / Gemini if configured & online,
  /// otherwise falls back seamlessly to the on-device Offline Exam AI engine.
  Future<AiChatMessage> ask({
    required String prompt,
    required AiProviderMode mode,
    required String? apiKey,
    required String modelName,
    required bool replyInTamil,
    required InstitutionConfig institution,
    required ScanSession? session,
    required List<ScanResult> results,
    required ClassAnalytics analytics,
    required List<StudentResultSummary> studentSummaries,
    required GraceRule graceRule,
  }) async {
    final cleanKey = apiKey?.trim() ?? '';
    final contextSummary = buildCompactContext(
      institution: institution,
      session: session,
      results: results,
      analytics: analytics,
      studentSummaries: studentSummaries,
      graceRule: graceRule,
    );

    if (mode == AiProviderMode.openAiChatGpt && cleanKey.isNotEmpty) {
      final cloudReply = await _tryOpenAi(
        prompt: prompt,
        contextSummary: contextSummary,
        apiKey: cleanKey,
        modelName: modelName.isEmpty ? 'gpt-4o-mini' : modelName,
        replyInTamil: replyInTamil,
      );
      if (cloudReply != null) {
        return AiChatMessage(
          id: 'AI-${DateTime.now().microsecondsSinceEpoch}',
          isUser: false,
          text: cloudReply,
          sourceTag: 'Cloud ChatGPT',
          timestamp: DateTime.now(),
        );
      }
    }

    if (mode == AiProviderMode.googleGemini && cleanKey.isNotEmpty) {
      final cloudReply = await _tryGemini(
        prompt: prompt,
        contextSummary: contextSummary,
        apiKey: cleanKey,
        modelName: modelName.isEmpty ? 'gemini-2.5-flash' : modelName,
        replyInTamil: replyInTamil,
      );
      if (cloudReply != null) {
        return AiChatMessage(
          id: 'AI-${DateTime.now().microsecondsSinceEpoch}',
          isUser: false,
          text: cloudReply,
          sourceTag: 'Cloud Gemini',
          timestamp: DateTime.now(),
        );
      }
    }

    final offlineReply = await answerOffline(
      prompt: prompt,
      replyInTamil: replyInTamil,
      institution: institution,
      session: session,
      results: results,
      analytics: analytics,
      studentSummaries: studentSummaries,
      graceRule: graceRule,
    );

    final fallbackTag = mode == AiProviderMode.offlineSmart
        ? 'Offline Exam AI'
        : '${mode.label} (Offline Fallback)';

    return AiChatMessage(
      id: 'AI-${DateTime.now().microsecondsSinceEpoch}',
      isUser: false,
      text: offlineReply,
      sourceTag: fallbackTag,
      timestamp: DateTime.now(),
    );
  }

  String buildCompactContext({
    required InstitutionConfig institution,
    required ScanSession? session,
    required List<ScanResult> results,
    required ClassAnalytics analytics,
    required List<StudentResultSummary> studentSummaries,
    required GraceRule graceRule,
  }) {
    final lowConfRegs = results
        .where((r) => r.hasLowConfidenceDigits)
        .map((r) => '${r.registerNumber}(${r.confirmedValue})')
        .toList();
    final arrearStudents = studentSummaries
        .where((s) => s.hasArrears)
        .map((s) => '${s.registerNumber}: ${s.arrearSubjects.join(", ")}')
        .toList();
    return '''
Institution: ${institution.name} (${institution.code})
Session: ${session?.title ?? 'Current Batch'} (${session?.scannedCount ?? results.length}/${session?.totalExpected ?? results.length} scanned)
Analytics: Appeared=${analytics.appearedCount}, Pass=${analytics.passCount}, Fail=${analytics.failCount}, Absent=${analytics.absentCount}, Avg=${analytics.classAverage}, Topper=${analytics.topperName} (${analytics.topperRegisterNumber}, ${analytics.highestMark})
LowConfidenceMarks: ${lowConfRegs.isEmpty ? 'None' : lowConfRegs.join(', ')}
Arrears: ${arrearStudents.isEmpty ? 'None' : arrearStudents.join('; ')}
GraceRule: Max ${graceRule.maxGracePerSubject}/subject, ${graceRule.maxTotalGracePerSemester}/semester
''';
  }

  /// Deterministic, zero-latency offline Exam AI over live class data.
  Future<String> answerOffline({
    required String prompt,
    required bool replyInTamil,
    required InstitutionConfig institution,
    required ScanSession? session,
    required List<ScanResult> results,
    required ClassAnalytics analytics,
    required List<StudentResultSummary> studentSummaries,
    required GraceRule graceRule,
  }) async {
    final q = prompt.toLowerCase();

    if (q.contains('low') ||
        q.contains('mismatch') ||
        q.contains('error') ||
        q.contains('verify') ||
        q.contains('check')) {
      final lowConf = results.where((r) => r.hasLowConfidenceDigits).toList();
      final dual = results.where((r) => r.hasDualEntryMismatch).toList();
      final totalErr = results.where((r) => r.hasTotalMismatch).toList();
      if (replyInTamil) {
        return 'சரிபார்ப்பு சுருக்கம்:\n'
            '• குறைந்த நம்பிக்கை எண்கள்: ${lowConf.length} (${lowConf.map((e) => e.registerNumber).join(', ')})\n'
            '• இருவர் சரிபார்ப்பு முரண்பாடுகள்: ${dual.length}\n'
            '• கூட்டுத்தொகை முரண்பாடுகள்: ${totalErr.length}';
      }
      return 'Verification & Quality Check:\n'
          '• Low-confidence digits flagged: ${lowConf.length} ${lowConf.isEmpty ? "" : "(${lowConf.map((e) => "${e.registerNumber}: ${e.confirmedValue}").join(", ")})"}\n'
          '• Dual-entry mismatches: ${dual.length}\n'
          '• Auto-total mismatches: ${totalErr.length}\n'
          'Tip: Tap any flagged student in the Files tab to inspect their encrypted proof crop.';
    }

    if (q.contains('arrear') ||
        q.contains('fail') ||
        q.contains('grace') ||
        q.contains('risk') ||
        q.contains('predict')) {
      final arrears = studentSummaries.where((s) => s.hasArrears).toList();
      final preds = await _predictor.predictCohortRisk(
        historicalSummaries: studentSummaries,
      );
      final highRisk = preds.where((p) => p.riskBand != 'On Track').toList();

      if (replyInTamil) {
        return 'தேர்ச்சி & கருணை மதிப்பெண் பகுப்பாய்வு:\n'
            '• தோல்வி / அரியர் மாணவர்கள்: ${arrears.length}\n'
            '• கருணை விதி: பாடத்திற்கு அதிகபட்சம் ${graceRule.maxGracePerSubject.toStringAsFixed(0)} மதிப்பெண்\n'
            '• கவனம் தேவைப்படும் மாணவர்கள்: ${highRisk.map((e) => e.registerNumber).join(', ')}';
      }
      return 'Arrears, Grace & Risk Analysis:\n'
          '• Fail count in current sheet: ${analytics.failCount} | Students with arrears: ${arrears.length}\n'
          '• Active Grace Rule: up to ${graceRule.maxGracePerSubject.toStringAsFixed(0)} marks/subject (${graceRule.maxTotalGracePerSemester.toStringAsFixed(0)}/sem)\n'
          '• Students needing remedial attention: ${highRisk.isEmpty ? "None" : highRisk.map((p) => "${p.registerNumber} (${p.riskBand})").join(", ")}';
    }

    if (q.contains('hod') ||
        q.contains('draft') ||
        q.contains('report') ||
        q.contains('note')) {
      final passPct = analytics.passPercentage.toStringAsFixed(1);
      if (replyInTamil) {
        return 'HOD ஒப்புதல் குறிப்பு (${institution.name}):\n'
            'பாடம்: ${session?.subjectName ?? "Subject"} | தேர்வு: ${session?.examName ?? "Exam"}\n'
            'மொத்த மாணவர்கள்: ${analytics.totalStudents}, தேர்ச்சி: ${analytics.passCount} ($passPct%), சராசரி: ${analytics.classAverage}.\n'
            'அனைத்து மதிப்பெண்களும் எக்ஸெலில் பதிவு செய்யப்பட்டு சரிபார்க்கப்பட்டன.';
      }
      return 'HOD Approval Summary (${institution.name}):\n'
          'Subject: ${session?.subjectName ?? "Subject"} (${session?.examName ?? "Exam"})\n'
          '• Appeared: ${analytics.appearedCount} | Absent: ${analytics.absentCount}\n'
          '• Pass: ${analytics.passCount} ($passPct%) | Class Avg: ${analytics.classAverage}\n'
          '• Topper: ${analytics.topperName} (${analytics.topperRegisterNumber}) with ${analytics.highestMark.toStringAsFixed(0)} marks.\n'
          'All scanned booklet proofs are AES-256 archived and synced to Excel.';
    }

    // Default: executive class summary
    final passPct = analytics.passPercentage.toStringAsFixed(1);
    if (replyInTamil) {
      return '${session?.title ?? "வகுப்பு"} AI சுருக்கம்:\n'
          '• வகுப்பு சராசரி: ${analytics.classAverage} | தேர்ச்சி: $passPct%\n'
          '• முதலிடம்: ${analytics.topperName} (${analytics.highestMark.toStringAsFixed(0)})\n'
          '• வராதவர்கள்: ${analytics.absentCount} | தோல்வி: ${analytics.failCount}';
    }
    return 'MarkGPT Summary for ${session?.title ?? "Active Batch"}:\n'
        '• Progress: ${session?.scannedCount ?? results.length}/${session?.totalExpected ?? results.length} booklets\n'
        '• Class Average: ${analytics.classAverage} | Pass Rate: $passPct%\n'
        '• Topper: ${analytics.topperName} (${analytics.topperRegisterNumber}) — ${analytics.highestMark.toStringAsFixed(0)} marks\n'
        '• Absentees: ${analytics.absentCount} | Failed: ${analytics.failCount}\n'
        'Ask me: "Who needs grace?", "Check low confidence", or "Draft HOD note".';
  }

  Future<String?> _tryOpenAi({
    required String prompt,
    required String contextSummary,
    required String apiKey,
    required String modelName,
    required bool replyInTamil,
  }) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final request = await client
          .postUrl(Uri.parse('https://api.openai.com/v1/chat/completions'));
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $apiKey');
      request.headers.set(HttpHeaders.contentTypeHeader, 'application/json');

      final langNote = replyInTamil
          ? 'Reply concisely in Tamil (தமிழ்) with clear bullet points.'
          : 'Reply concisely in clear English bullet points.';

      request.add(
        utf8.encode(
          jsonEncode({
            'model': modelName,
            'temperature': 0.3,
            'messages': [
              {
                'role': 'system',
                'content':
                    'You are MarkGPT, an academic assistant inside Smart Mark Scan for college staff and HODs. $langNote\n\nLive Exam Context:\n$contextSummary',
              },
              {'role': 'user', 'content': prompt},
            ],
          }),
        ),
      );

      final response = await request.close();
      final body = await response.transform(utf8.decoder).join();
      if (response.statusCode >= 200 && response.statusCode < 300) {
        final json = jsonDecode(body) as Map<String, dynamic>;
        final choices = json['choices'] as List<dynamic>?;
        if (choices != null && choices.isNotEmpty) {
          final msg = choices.first['message'] as Map<String, dynamic>?;
          return msg?['content']?.toString().trim();
        }
      }
      return null;
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  Future<String?> _tryGemini({
    required String prompt,
    required String contextSummary,
    required String apiKey,
    required String modelName,
    required bool replyInTamil,
  }) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final uri = Uri.parse(
        'https://generativelanguage.googleapis.com/v1beta/models/$modelName:generateContent?key=$apiKey',
      );
      final request = await client.postUrl(uri);
      request.headers.set(HttpHeaders.contentTypeHeader, 'application/json');

      final langNote = replyInTamil
          ? 'Respond concisely in Tamil (தமிழ்).'
          : 'Respond concisely in English.';

      request.add(
        utf8.encode(
          jsonEncode({
            'contents': [
              {
                'parts': [
                  {
                    'text':
                        'You are MarkGPT, a college exam assistant. $langNote\n\nLive Context:\n$contextSummary\n\nUser Question: $prompt',
                  },
                ],
              },
            ],
          }),
        ),
      );

      final response = await request.close();
      final body = await response.transform(utf8.decoder).join();
      if (response.statusCode >= 200 && response.statusCode < 300) {
        final json = jsonDecode(body) as Map<String, dynamic>;
        final candidates = json['candidates'] as List<dynamic>?;
        if (candidates != null && candidates.isNotEmpty) {
          final parts =
              candidates.first['content']?['parts'] as List<dynamic>?;
          if (parts != null && parts.isNotEmpty) {
            return parts.first['text']?.toString().trim();
          }
        }
      }
      return null;
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }
}
