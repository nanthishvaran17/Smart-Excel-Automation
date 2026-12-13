import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/top_pull_down_drawer.dart';
import '../../data/services/excel_service.dart';
import '../../data/services/google_auth_service.dart';
import '../providers/app_providers.dart';
import 'google_drive_picker_sheet.dart';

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
            '${preview.totalDataRows} rows',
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

/// Displays a clean mobile spreadsheet preview of an Excel workbook.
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
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: AppTheme.accent.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(
                    Icons.table_chart_rounded,
                    color: AppTheme.accent,
                    size: 20,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        preview.fileName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(ctx).textTheme.titleLarge,
                      ),
                      Text(
                        '${preview.activeSheet} • ${preview.totalDataRows} rows • $colCount cols',
                        style: Theme.of(ctx).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.pop(ctx),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (colCount == 0)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 28),
                child: Center(
                  child: Text('This worksheet tab is currently empty.'),
                ),
              )
            else
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.of(ctx).size.height * 0.52,
                ),
                child: Container(
                  decoration: BoxDecoration(
                    color: scheme.surface,
                    border: Border.all(color: scheme.outlineVariant),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: SingleChildScrollView(
                    scrollDirection: Axis.vertical,
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Table(
                        defaultColumnWidth: const IntrinsicColumnWidth(),
                        border: TableBorder.symmetric(
                          inside: BorderSide(
                            color: scheme.outlineVariant.withValues(alpha: 0.6),
                            width: 0.8,
                          ),
                        ),
                        children: [
                          // Spreadsheet Header Row
                          TableRow(
                            decoration: BoxDecoration(
                              color: scheme.primary.withValues(alpha: 0.08),
                            ),
                            children: [
                              const _ExcelCellBox(
                                text: '#',
                                isHeader: true,
                                width: 42,
                                alignCenter: true,
                              ),
                              for (var i = 0; i < colCount; i++)
                                _ExcelCellBox(
                                  text: () {
                                    final ltr =
                                        ExcelService.indexToColumnLetter(i);
                                    final h = i < preview.headers.length
                                        ? preview.headers[i].trim()
                                        : '';
                                    return h.isEmpty ? ltr : '$ltr • $h';
                                  }(),
                                  isHeader: true,
                                  minWidth: 100,
                                ),
                            ],
                          ),
                          // Spreadsheet Data Rows
                          for (var r = 0; r < preview.sampleRows.length; r++)
                            TableRow(
                              decoration: BoxDecoration(
                                color: r.isOdd
                                    ? scheme.surfaceContainerHighest
                                        .withValues(alpha: 0.25)
                                    : scheme.surface,
                              ),
                              children: [
                                _ExcelCellBox(
                                  text: '${r + 1}',
                                  isRowNumber: true,
                                  width: 42,
                                  alignCenter: true,
                                ),
                                for (var c = 0; c < colCount; c++)
                                  _ExcelCellBox(
                                    text: c < preview.sampleRows[r].length
                                        ? preview.sampleRows[r][c]
                                        : '',
                                    minWidth: 100,
                                  ),
                              ],
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            const SizedBox(height: 14),
            Consumer(
              builder: (c, ref, _) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    FilledButton.icon(
                      onPressed: () async {
                        try {
                          await ref
                              .read(workspaceProvider.notifier)
                              .syncActiveWorkbookToGoogleDrive(
                                convertToGoogleSheet: true,
                              );
                          if (!ctx.mounted) return;
                          Navigator.pop(ctx);
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              backgroundColor: AppTheme.accent,
                              content: Text(
                                'Converted Excel to Google Sheet in Drive!',
                              ),
                            ),
                          );
                        } on GoogleAuthException catch (e) {
                          if (!ctx.mounted) return;
                          if (e.requiresScopeAuthorization) {
                            Navigator.pop(ctx);
                            await showGoogleDrivePickerSheet(context, ref);
                          } else {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                backgroundColor: AppTheme.danger,
                                content: Text(e.message),
                              ),
                            );
                          }
                        } catch (e) {
                          if (!ctx.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              backgroundColor: AppTheme.danger,
                              content: Text('$e'),
                            ),
                          );
                        }
                      },
                      icon: const Icon(Icons.add_to_drive_rounded),
                      label: const Text('Convert to Google Sheet (Drive)'),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: () async {
                              final f = File(preview.filePath);
                              if (!await f.exists()) return;
                              await SharePlus.instance.share(
                                ShareParams(
                                  files: [XFile(preview.filePath)],
                                  text:
                                      '${preview.fileName} (${preview.activeSheet})',
                                ),
                              );
                            },
                            icon: const Icon(Icons.share_outlined, size: 18),
                            label: const Text('Share .xlsx'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: FilledButton.tonal(
                            onPressed: () => Navigator.pop(ctx),
                            child: const Text('Done'),
                          ),
                        ),
                      ],
                    ),
                  ],
                );
              },
            ),
          ],
        ),
      );
    },
  );
}

class _ExcelCellBox extends StatelessWidget {
  final String text;
  final bool isHeader;
  final bool isRowNumber;
  final bool alignCenter;
  final double? width;
  final double minWidth;

  const _ExcelCellBox({
    required this.text,
    this.isHeader = false,
    this.isRowNumber = false,
    this.alignCenter = false,
    this.width,
    this.minWidth = 88,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ConstrainedBox(
      constraints: BoxConstraints(
        minWidth: width ?? minWidth,
        maxWidth: width ?? 220,
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
        child: Text(
          text.isEmpty ? ' ' : text,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          textAlign: alignCenter ? TextAlign.center : TextAlign.start,
          style: TextStyle(
            fontSize: isHeader ? 12.5 : 13,
            fontWeight: isHeader
                ? FontWeight.w700
                : (isRowNumber ? FontWeight.w600 : FontWeight.w500),
            color: isHeader
                ? scheme.primary
                : (isRowNumber
                    ? scheme.onSurface.withValues(alpha: 0.5)
                    : scheme.onSurface),
          ),
        ),
      ),
    );
  }
}
