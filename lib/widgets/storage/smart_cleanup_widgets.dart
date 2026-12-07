import 'package:flutter/material.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;

import '../../l10n/app_localizations.dart';
import '../../services/cache_service.dart';
import '../../services/glass_toast_service.dart';
import '../../services/storage_settings_provider.dart';
import '../../utils/haptic_utils.dart';
import '../design_system/theav_design_system.dart';
import '../privacy/privacy_visual_tokens.dart';

/// Compact one-tap Smart Cleanup suggestion banner card in the Theaver style.
class SmartCleanupCard extends StatelessWidget {
  final SmartCleanupPlan plan;
  final VoidCallback onTap;

  const SmartCleanupCard({
    super.key,
    required this.plan,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    if (!plan.hasAnythingToClean) return const SizedBox.shrink();
    final l10n = context.l10n;
    final style = TheavSurfaceStyle.of(context);
    final palette = style.palette;
    final mint = PrivacyPastelPalette.resolve(context, PrivacyTone.mint);

    final cardFill = style.isGlass
        ? palette.surface.withValues(alpha: style.isDark ? 0.72 : 0.84)
        : Color.alphaBlend(
            mint.foreground.withValues(alpha: style.isDark ? 0.08 : 0.06),
            palette.surface,
          );

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: Material(
        color: cardFill,
        borderRadius: BorderRadius.circular(18),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () {
            HapticUtils.tap();
            onTap();
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
            child: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: mint.surface,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Center(
                    child: iconoir.Sparks(
                      width: 21,
                      height: 21,
                      color: mint.foreground,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        l10n.trOr('storage_smart_cleanup', 'Умная очистка'),
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: palette.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        l10n
                            .trOr(
                              'storage_smart_cleanup_subtitle',
                              'Безопасно освободить {size} (дубликаты, старый кэш)',
                            )
                            .replaceAll(
                              '{size}',
                              CacheService.formatBytes(
                                plan.totalReclaimableBytes,
                              ),
                            ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: palette.textSecondary,
                          height: 1.25,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Icon(
                  Icons.chevron_right_rounded,
                  color: palette.textSecondary.withValues(alpha: 0.65),
                  size: 20,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Interactive Smart Cleanup modal sheet with per-item toggles and live byte sum.
Future<void> showSmartCleanupSheet(
  BuildContext context,
  StorageSettingsProvider provider,
) async {
  final l10n = context.l10n;
  final plan = provider.smartCleanupPlan;

  bool clearStale = plan.staleBytes > 0;
  bool clearDuplicates = plan.duplicateBytes > 0;
  bool clearApks = plan.staleApksBytes > 0;
  bool clearStickers = plan.stickerEmojiBytes > 0;
  bool clearBrowser = plan.browserCacheBytes > 0;

  await showTheavModalSheet<void>(
    context: context,
    title: l10n.trOr('storage_smart_cleanup', 'Умная очистка'),
    padding: const EdgeInsets.fromLTRB(16, 6, 16, 20),
    builder: (ctx) {
      return StatefulBuilder(
        builder: (modalCtx, setModalState) {
          var totalSelected = 0;
          if (clearStale) totalSelected += plan.staleBytes;
          if (clearDuplicates) totalSelected += plan.duplicateBytes;
          if (clearApks) totalSelected += plan.staleApksBytes;
          if (clearStickers) totalSelected += plan.stickerEmojiBytes;
          if (clearBrowser) totalSelected += plan.browserCacheBytes;

          final anySelected = clearStale ||
              clearDuplicates ||
              clearApks ||
              clearStickers ||
              clearBrowser;

          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TheavInsetGroup(
                margin: EdgeInsets.zero,
                dividerIndent: 52,
                children: [
                  TheavListRow(
                    leading: const PrivacyIconBadge(icon: iconoir.Timer()),
                    title: l10n.trOr(
                      'storage_smart_stale_title',
                      'Старый кэш (>30 дней)',
                    ),
                    subtitle: '${plan.staleFiles.length} ${l10n.translate('storage_files_count')} • ${CacheService.formatBytes(plan.staleBytes)}',
                    trailing: TheavCheckCircle(
                      selected: clearStale,
                      size: 22,
                    ),
                    onTap: plan.staleBytes > 0
                        ? () {
                            HapticUtils.selection();
                            setModalState(() => clearStale = !clearStale);
                          }
                        : null,
                  ),
                  TheavListRow(
                    leading: const PrivacyIconBadge(icon: iconoir.Copy()),
                    title: l10n.trOr(
                      'storage_smart_duplicates_title',
                      'Дубликаты в кэше',
                    ),
                    subtitle: '${plan.duplicateFileCount} ${l10n.translate('storage_files_count')} • ${CacheService.formatBytes(plan.duplicateBytes)}',
                    trailing: TheavCheckCircle(
                      selected: clearDuplicates,
                      size: 22,
                    ),
                    onTap: plan.duplicateBytes > 0
                        ? () {
                            HapticUtils.selection();
                            setModalState(
                              () => clearDuplicates = !clearDuplicates,
                            );
                          }
                        : null,
                  ),
                  if (plan.staleApksBytes > 0)
                    TheavListRow(
                      leading: const PrivacyIconBadge(icon: iconoir.Download()),
                      title: l10n.trOr(
                        'storage_smart_apks_title',
                        'Устаревшие обновления (APK)',
                      ),
                      subtitle:
                          '${plan.staleApks.length} ${l10n.translate('storage_files_count')} • ${CacheService.formatBytes(plan.staleApksBytes)}',
                      trailing: TheavCheckCircle(
                        selected: clearApks,
                        size: 22,
                      ),
                      onTap: () {
                        HapticUtils.selection();
                        setModalState(() => clearApks = !clearApks);
                      },
                    ),
                  TheavListRow(
                    leading: const PrivacyIconBadge(icon: iconoir.Emoji()),
                    title: l10n.trOr(
                      'storage_smart_stickers_title',
                      'Кэш стикеров и эффектов',
                    ),
                    subtitle: CacheService.formatBytes(plan.stickerEmojiBytes),
                    trailing: TheavCheckCircle(
                      selected: clearStickers,
                      size: 22,
                    ),
                    onTap: plan.stickerEmojiBytes > 0
                        ? () {
                            HapticUtils.selection();
                            setModalState(() => clearStickers = !clearStickers);
                          }
                        : null,
                  ),
                  TheavListRow(
                    leading: const PrivacyIconBadge(icon: iconoir.Globe()),
                    title: l10n.trOr(
                      'storage_smart_browser_title',
                      'Кэш встроенного браузера',
                    ),
                    subtitle: CacheService.formatBytes(plan.browserCacheBytes),
                    trailing: TheavCheckCircle(
                      selected: clearBrowser,
                      size: 22,
                    ),
                    onTap: plan.browserCacheBytes > 0
                        ? () {
                            HapticUtils.selection();
                            setModalState(() => clearBrowser = !clearBrowser);
                          }
                        : null,
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                l10n.trOr(
                  'storage_smart_cleanup_note',
                  'Чаты из исключений «Хранить всегда» и все переписки в облаке не затрагиваются.',
                ),
                style: TextStyle(
                  fontSize: 12,
                  color: modalCtx.theav.textSecondary,
                  height: 1.3,
                ),
              ),
              const SizedBox(height: 16),
              PrivacyActionButton(
                label: totalSelected > 0
                    ? l10n
                        .trOr('storage_free_up_btn', 'Освободить {size}')
                        .replaceAll(
                          '{size}',
                          CacheService.formatBytes(totalSelected),
                        )
                    : l10n.trOr('storage_nothing_to_clean', 'Нечего очищать'),
                onPressed: anySelected && totalSelected > 0
                    ? () async {
                        Navigator.of(ctx).pop();
                        final freed = await provider.executeSmartCleanup(
                          clearStale: clearStale,
                          clearDuplicates: clearDuplicates,
                          clearApks: clearApks,
                          clearStickers: clearStickers,
                          clearBrowser: clearBrowser,
                        );
                        if (!context.mounted) return;
                        GlassToastService().show(
                          context,
                          '${l10n.translate('storage_cache_cleared')} (${CacheService.formatBytes(freed)})',
                          iconWidget: iconoir.Check(
                            width: 16,
                            height: 16,
                            color: PrivacyPastelPalette.resolve(
                              context,
                              PrivacyTone.mint,
                            ).foreground,
                          ),
                        );
                      }
                    : null,
              ),
            ],
          );
        },
      );
    },
  );
}
