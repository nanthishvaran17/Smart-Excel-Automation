import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/common_cards.dart';
import '../../core/widgets/top_pull_down_drawer.dart';
import '../../data/services/excel_service.dart';
import '../providers/app_providers.dart';

/// Opens the system file picker for `.xlsx` / `.csv` without Android MIME-type
/// filtering bugs, persists the file into app storage, parses it, and gives
/// immediate user feedback via SnackBar.
Future<ExcelWorkbookPreview?> pickAndUploadExcelWorkbook(
  BuildContext context,
  WidgetRef ref, {
  bool activateOnCurrentSession = false,
}) async {
  try {
    await ref.read(permissionServiceProvider).ensureStoragePermission();
    final picked = await FilePicker.pickFile(
      type: FileType.any,
    );
    if (picked == null) return null;

    final pickedBytes = await picked.readAsBytes().catchError((_) => Uint8List(0));
    final preview = await ref
        .read(workspaceProvider.notifier)
        .uploadWorkbookFromPickedFile(
          sourcePath: picked.path,
          bytes: pickedBytes.isNotEmpty ? pickedBytes : null,
          originalFileName: picked.name,
          activateOnCurrentSession: activateOnCurrentSession,
        );

    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppTheme.accent,
          content: Text(
            'Loaded "${preview.fileName}" (${preview.activeSheet}) • '
            '${preview.registerToRowIndex.length} students matched',
          ),
        ),
      );
    }
    return preview;
  } on FormatException catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppTheme.danger,
          content: Text(e.message),
        ),
      );
    }
    return null;
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppTheme.danger,
          content: Text('Could not open Excel file: $e'),
        ),
      );
    }
    return null;
  }
}

/// Displays a scrollable preview of an uploaded Excel workbook's headers,
/// detected register/name/mark columns, and sample student rows.
Future<void> showExcelWorkbookPreviewSheet(
  BuildContext context,
  ExcelWorkbookPreview preview,
) {
  return showMobileBottomSheet<void>(
    context: context,
    builder: (ctx) {
      final scheme = Theme.of(ctx).colorScheme;
      final colCount = preview.headers.isNotEmpty
          ? preview.headers.length
          : (preview.sampleRows.isNotEmpty ? preview.sampleRows.first.length : 0);

      return Padding(
        padding: const EdgeInsets.fromLTRB(
          AppTheme.s16,
          AppTheme.s8,
          AppTheme.s16,
          AppTheme.s24,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.table_chart_rounded, color: AppTheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    preview.fileName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(ctx).textTheme.titleLarge,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'Sheet: ${preview.activeSheet} • '
              '${preview.totalDataRows} rows • '
              '${preview.registerToRowIndex.length} register numbers matched',
              style: Theme.of(ctx).textTheme.bodySmall,
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                StatusPill(
                  label: 'Reg No: Col ${preview.registerColumnLetter}',
                  color: AppTheme.primary,
                ),
                StatusPill(
                  label: 'Name: Col ${preview.studentNameColumnLetter}',
                  color: AppTheme.accent,
                ),
                if (preview.suggestedMarkColumnLetter != null)
                  StatusPill(
                    label: 'Mark: Col ${preview.suggestedMarkColumnLetter}',
                    color: const Color(0xFF7C3AED),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            if (colCount == 0)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 20),
                child: Text(
                  'This worksheet tab is currently empty.',
                ),
              )
            else
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.of(ctx).size.height * 0.45,
                ),
                child: Container(
                  decoration: BoxDecoration(
                    border: Border.all(color: scheme.outlineVariant),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: SingleChildScrollView(
                    scrollDirection: Axis.vertical,
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: DataTable(
                        columnSpacing: 18,
                        headingRowHeight: 40,
                        dataRowMinHeight: 36,
                        dataRowMaxHeight: 44,
                        columns: List.generate(colCount, (i) {
                          final letter = ExcelService.indexToColumnLetter(i);
                          final h = i < preview.headers.length
                              ? preview.headers[i].trim()
                              : '';
                          return DataColumn(
                            label: Text(
                              h.isEmpty ? 'Col $letter' : '$letter: $h',
                              style: const TextStyle(fontWeight: FontWeight.w700),
                            ),
                          );
                        }),
                        rows: preview.sampleRows.map((row) {
                          return DataRow(
                            cells: List.generate(colCount, (i) {
                              final val = i < row.length ? row[i] : '';
                              return DataCell(Text(val));
                            }),
                          );
                        }).toList(),
                      ),
                    ),
                  ),
                ),
              ),
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              child: FilledButton.tonal(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Close Preview'),
              ),
            ),
          ],
        ),
      );
    },
  );
}
