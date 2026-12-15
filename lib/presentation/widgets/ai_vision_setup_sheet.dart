import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/top_pull_down_drawer.dart';
import '../providers/app_providers.dart';

/// Opens a bottom sheet where the user can configure or toggle Cloud AI Vision
/// OCR (Gemini / OpenAI) for handwritten Tamil, multilingual notes, and
/// automatic semantic column/relation prediction.
///
/// Returns `true` if a key or setting was updated.
Future<bool> showAiVisionSetupSheet(
  BuildContext context,
  WidgetRef ref,
) async {
  final aiSvc = ref.read(aiVisionOcrServiceProvider);
  final existingKey = await aiSvc.readConfiguredApiKey();
  if (!context.mounted) return false;

  final keyCtrl = TextEditingController();
  final hasExisting = existingKey != null && existingKey.isNotEmpty;
  final maskedHint = hasExisting
      ? '${existingKey.substring(0, existingKey.length.clamp(0, 6))}••••${existingKey.length > 4 ? existingKey.substring(existingKey.length - 4) : ''}'
      : 'AIza... (Gemini) or sk-... (OpenAI)';

  var error = '';
  final changed = await showMobileBottomSheet<bool>(
    context: context,
    builder: (ctx) => Consumer(
      builder: (ctx, sheetRef, _) {
        final settings = sheetRef.watch(appSettingsProvider);
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            return ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(ctx).height * 0.85,
              ),
              child: SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(
                  AppTheme.s16,
                  AppTheme.s8,
                  AppTheme.s16,
                  MediaQuery.viewInsetsOf(ctx).bottom + AppTheme.s16,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(
                          Icons.auto_awesome_rounded,
                          color: Color(0xFF0F766E),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'AI Handwriting & Tamil OCR',
                            style: Theme.of(ctx).textTheme.titleLarge,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Reads handwritten Tamil, English, phone notebooks, and bills cleanly into columns like Name, Phone Number & Place / Relation. Get a free Gemini key at aistudio.google.com/apikey — falls back offline if no internet.',
                      style: Theme.of(ctx).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 12),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Use AI Vision when online'),
                      subtitle: const Text('Improves handwriting & Tamil accuracy'),
                      value: settings.useAiVisionOcr,
                      onChanged: (v) => sheetRef
                          .read(appSettingsProvider.notifier)
                          .setUseAiVisionOcr(v),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: keyCtrl,
                      obscureText: true,
                      autocorrect: false,
                      enableSuggestions: false,
                      decoration: InputDecoration(
                        labelText: hasExisting
                            ? 'Replace API Key (Saved: $maskedHint)'
                            : 'Gemini (AIza...) or OpenAI (sk-...) API Key',
                        hintText: maskedHint,
                        prefixIcon: const Icon(Icons.key_rounded),
                      ),
                    ),
                    if (error.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        error,
                        style: TextStyle(
                          color: Theme.of(ctx).colorScheme.error,
                          fontSize: 12,
                        ),
                      ),
                    ],
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        if (hasExisting) ...[
                          Expanded(
                            child: OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                padding: const EdgeInsets.symmetric(horizontal: 8),
                              ),
                              onPressed: () async {
                                await aiSvc.clearApiKey();
                                if (ctx.mounted) Navigator.of(ctx).pop(true);
                              },
                              icon: const Icon(
                                Icons.delete_outline_rounded,
                                size: 17,
                              ),
                              label: const FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text('Remove', maxLines: 1),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                        ],
                        Expanded(
                          child: OutlinedButton(
                            onPressed: () => Navigator.of(ctx).pop(false),
                            child: const FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text('Close', maxLines: 1),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          flex: 2,
                          child: FilledButton.icon(
                            onPressed: () async {
                              final val = keyCtrl.text.trim();
                              if (val.isEmpty) {
                                if (hasExisting) {
                                  Navigator.of(ctx).pop(true);
                                  return;
                                }
                                setSheetState(() {
                                  error =
                                      'Paste a Gemini (AIza...) or OpenAI (sk-...) key.';
                                });
                                return;
                              }
                              await aiSvc.saveApiKey(val);
                              sheetRef
                                  .read(appSettingsProvider.notifier)
                                  .setUseAiVisionOcr(true);
                              if (ctx.mounted) Navigator.of(ctx).pop(true);
                            },
                            icon: const Icon(Icons.check_rounded, size: 18),
                            label: const FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text('Save Key', maxLines: 1),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    ),
  );
  keyCtrl.dispose();
  return changed == true;
}
