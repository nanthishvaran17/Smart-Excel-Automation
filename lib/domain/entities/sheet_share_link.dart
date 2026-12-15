import 'dart:convert';
import 'dart:io';

import '../../data/services/excel_service.dart';
import 'governance.dart';

/// Self-contained shareable workbook payload encoded into `smartexcel://sheet`
/// links so users can always create a working link (Edit / View Only /
/// Restricted) even when Google Drive cloud sync is unavailable or offline.
class SheetShareLinkPayload {
  final String linkId;
  final String title;
  final String sheetName;
  final List<String> headers;
  final List<List<String>> rows;
  final SheetAccessMode accessMode;
  final String ownerName;
  final String ownerEmail;
  final List<String> allowedEditorEmails;
  final ExcelFormattingOptions? formatting;
  final Map<String, ExcelCellStyleInfo> cellStyles;
  final DateTime createdAt;

  const SheetShareLinkPayload({
    required this.linkId,
    required this.title,
    required this.sheetName,
    required this.headers,
    required this.rows,
    required this.accessMode,
    required this.ownerName,
    required this.ownerEmail,
    this.allowedEditorEmails = const [],
    this.formatting,
    this.cellStyles = const {},
    required this.createdAt,
  });

  /// Builds a payload from an inspected [ExcelWorkbookPreview] and policy.
  /// Caps rows cleanly so links stay compact for messaging apps.
  factory SheetShareLinkPayload.fromPreview({
    required ExcelWorkbookPreview preview,
    required String linkId,
    required SheetAccessMode accessMode,
    String ownerName = 'Sheet Owner',
    String ownerEmail = 'owner@gmail.com',
    List<String> allowedEditorEmails = const [],
    ExcelFormattingOptions? formatting,
    int maxRows = 400,
  }) {
    final cleanTitle = ExcelService.cleanDisplayTitle(preview.fileName);
    final rowsSlice = preview.sampleRows.length > maxRows
        ? preview.sampleRows.sublist(0, maxRows)
        : preview.sampleRows;
    return SheetShareLinkPayload(
      linkId: linkId,
      title: cleanTitle.isEmpty ? 'Shared_Sheet' : cleanTitle,
      sheetName: preview.activeSheet.trim().isEmpty
          ? 'Sheet1'
          : preview.activeSheet.trim(),
      headers: List<String>.from(preview.headers),
      rows: rowsSlice.map((r) => List<String>.from(r)).toList(),
      accessMode: accessMode,
      ownerName: ownerName.trim().isEmpty ? 'Sheet Owner' : ownerName.trim(),
      ownerEmail: ownerEmail.trim().isEmpty
          ? 'owner@gmail.com'
          : ownerEmail.trim(),
      allowedEditorEmails: allowedEditorEmails
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList(),
      formatting: formatting,
      cellStyles: preview.cellStyles,
      createdAt: DateTime.now(),
    );
  }

  Map<String, dynamic> toJson() => {
        'v': 1,
        'id': linkId,
        't': title,
        's': sheetName,
        'h': headers,
        'r': rows,
        'm': accessMode.name,
        'on': ownerName,
        'oe': ownerEmail,
        if (allowedEditorEmails.isNotEmpty) 'ae': allowedEditorEmails,
        if (formatting != null) 'fmt': formatting!.toJson(),
        if (cellStyles.isNotEmpty)
          'cs': cellStyles.map((k, v) => MapEntry(k, v.toJson())),
        'ts': createdAt.toIso8601String(),
      };

  factory SheetShareLinkPayload.fromJson(Map<String, dynamic> json) {
    final rawHeaders = (json['h'] as List<dynamic>? ?? const [])
        .map((e) => e?.toString() ?? '')
        .toList();
    final rawRows = (json['r'] as List<dynamic>? ?? const [])
        .map(
          (row) => (row as List<dynamic>? ?? const [])
              .map((c) => c?.toString() ?? '')
              .toList(),
        )
        .toList();
    final rawCellStyles = json['cs'] as Map<String, dynamic>?;
    final parsedStyles = <String, ExcelCellStyleInfo>{};
    if (rawCellStyles != null) {
      for (final entry in rawCellStyles.entries) {
        if (entry.value is Map<String, dynamic>) {
          parsedStyles[entry.key] = ExcelCellStyleInfo.fromJson(
            entry.value as Map<String, dynamic>,
          );
        }
      }
    }
    return SheetShareLinkPayload(
      linkId: (json['id'] as String?) ?? 'LNK-01',
      title: (json['t'] as String?) ?? 'Shared_Sheet',
      sheetName: (json['s'] as String?) ?? 'Sheet1',
      headers: rawHeaders,
      rows: rawRows,
      accessMode: SheetAccessMode.fromName(json['m'] as String?),
      ownerName: (json['on'] as String?) ?? 'Sheet Owner',
      ownerEmail: (json['oe'] as String?) ?? 'owner@gmail.com',
      allowedEditorEmails: (json['ae'] as List<dynamic>? ?? const [])
          .map((e) => e.toString())
          .where((e) => e.isNotEmpty)
          .toList(),
      formatting: json['fmt'] is Map<String, dynamic>
          ? ExcelFormattingOptions.fromJson(json['fmt'] as Map<String, dynamic>)
          : null,
      cellStyles: parsedStyles,
      createdAt:
          DateTime.tryParse(json['ts'] as String? ?? '') ?? DateTime.now(),
    );
  }

  String toShareableLink() {
    final compressed = gzip.encode(utf8.encode(jsonEncode(toJson())));
    final encoded = base64UrlEncode(compressed).replaceAll('=', '');
    return 'smartexcel://sheet?v=1&d=$encoded';
  }

  static SheetShareLinkPayload? tryParseShareableLink(String raw) {
    var trimmed = raw.trim();
    if (trimmed.isEmpty) return null;

    // Extract embedded smartexcel://sheet?... or https://smartexcel.app/... from
    // shared WhatsApp/SMS messages containing surrounding descriptive text.
    final embeddedMatch = RegExp(
      r'(smartexcel://sheet\S+|https://smartexcel\.app/open\S+)',
      caseSensitive: false,
    ).firstMatch(trimmed);
    if (embeddedMatch != null) {
      trimmed = embeddedMatch.group(1)!.replaceAll(RegExp(r'[.,;)\]]+$'), '');
    }

    try {
      String? encoded;
      if (trimmed.startsWith('{')) {
        return SheetShareLinkPayload.fromJson(
          jsonDecode(trimmed) as Map<String, dynamic>,
        );
      }
      final uri = Uri.tryParse(trimmed);
      if (uri != null &&
          ((uri.scheme == 'smartexcel' && uri.host == 'sheet') ||
              (uri.host == 'smartexcel.app'))) {
        encoded = uri.queryParameters['d'] ?? uri.queryParameters['sheet'];
      }
      if (encoded == null || encoded.isEmpty) return null;
      final pad = encoded.length % 4 == 0
          ? encoded
          : '$encoded${'=' * (4 - encoded.length % 4)}';
      final rawBytes = base64Url.decode(pad);
      final jsonBytes =
          (rawBytes.length >= 2 && rawBytes[0] == 0x1F && rawBytes[1] == 0x8B)
              ? gzip.decode(rawBytes)
              : rawBytes;
      final decoded =
          jsonDecode(utf8.decode(jsonBytes)) as Map<String, dynamic>;
      return SheetShareLinkPayload.fromJson(decoded);
    } catch (_) {
      return null;
    }
  }
}
