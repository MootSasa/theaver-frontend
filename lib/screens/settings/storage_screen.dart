import 'dart:io' show Platform;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;
import 'package:provider/provider.dart';

import '../../l10n/app_localizations.dart';
import '../../services/cache_service.dart';
import '../../services/glass_toast_service.dart';
import '../../services/network_usage_service.dart';
import '../../services/storage_settings_provider.dart';
import '../../utils/haptic_utils.dart';
import '../../utils/swipe_back_route.dart';
import '../../widgets/design_system/theav_design_system.dart';
import '../../widgets/privacy/privacy_visual_tokens.dart';
import '../../widgets/settings/settings_floating_header.dart';
import '../../widgets/storage/smart_cleanup_widgets.dart';
import '../../widgets/storage/storage_visual_tokens.dart';
import 'auto_download_settings_screen.dart';
import 'browser_vault_and_data_screen.dart';
import 'network_usage_screen.dart';
import 'storage_usage_screen.dart';

/// Unified Data & Storage hub in Theaver Design System (Material 3 & Liquid Glass),
/// structured like Telegram with drill-downs to Storage Usage, Network Usage,
/// and per-network Auto-Download screens.
class StorageScreen extends StatefulWidget {
  final bool skipNetworkLoad;
  final CacheBreakdown? initialBreakdown;

  const StorageScreen({
    super.key,
    this.skipNetworkLoad = false,
    this.initialBreakdown,
  });

  @override
  State<StorageScreen> createState() => _StorageScreenState();
}

class _StorageScreenState extends State<StorageScreen> {
  StorageSettingsProvider? _ownedProvider;
  bool _initialLoadTriggered = false;

  StorageSettingsProvider _resolveProvider(BuildContext context) {
    try {
      return Provider.of<StorageSettingsProvider>(context, listen: false);
    } catch (_) {
      _ownedProvider ??= StorageSettingsProvider();
      return _ownedProvider!;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_initialLoadTriggered) {
      _initialLoadTriggered = true;
      final provider = _resolveProvider(context);
      if (widget.initialBreakdown != null) {
        provider.seedForTesting(
          breakdown: widget.initialBreakdown,
          notify: false,
        );
      } else if (!provider.hasLoaded && !provider.isLoading) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            provider.loadAll(skipNetworkLoad: widget.skipNetworkLoad);
          }
        });
      } else if (provider.hasLoaded) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            provider.refreshIfLoaded(refreshCloud: !widget.skipNetworkLoad);
          }
        });
      }
    }
  }

  @override
  void dispose() {
    _ownedProvider?.dispose();
    super.dispose();
  }

  void _push(Widget screen) {
    HapticUtils.tap();
    Navigator.of(context).push(SwipeBackPageRoute(builder: (_) => screen));
  }

  Future<void> _selectDownloadPath(StorageSettingsProvider provider) async {
    if (kIsWeb) return;
    final l10n = context.l10n;
    HapticUtils.tap();
    final selectedDirectory = await FilePicker.platform.getDirectoryPath();
    if (selectedDirectory != null && mounted) {
      await provider.setDownloadPath(selectedDirectory);
      if (!mounted) return;
      GlassToastService().show(
        context,
        '${l10n.translate('storage_download_path_set')}: $selectedDirectory',
        iconWidget: iconoir.Check(
          width: 16,
          height: 16,
          color: PrivacyPastelPalette.resolve(context, PrivacyTone.mint)
              .foreground,
        ),
      );
    }
  }

  Future<void> _confirmResetAutoDownload(
    StorageSettingsProvider provider,
  ) async {
    final l10n = context.l10n;
    HapticUtils.tap();
    final confirmed = await showTheavDialog<bool>(
      context: context,
      title: l10n.trOr(
        'storage_reset_auto_download_title',
        'Сбросить автозагрузку?',
      ),
      message: l10n.trOr(
        'storage_reset_auto_download_confirm',
        'Все настройки автозагрузки для Wi-Fi, мобильной сети и роуминга будут сброшены к значениям по умолчанию.',
      ),
      actions: [
        TheavDialogAction<bool>(
          label: l10n.translate('storage_cancel'),
          result: false,
        ),
        TheavDialogAction<bool>(
          label: l10n.trOr('storage_network_reset_btn', 'Сбросить'),
          result: true,
          isDestructive: true,
        ),
      ],
    );
    if (confirmed != true || !mounted) return;
    await provider.resetAutoDownload();
    if (!mounted) return;
    GlassToastService().show(
      context,
      l10n.trOr(
        'storage_reset_auto_download_done',
        'Настройки автозагрузки сброшены',
      ),
      iconWidget: iconoir.Check(
        width: 16,
        height: 16,
        color:
            PrivacyPastelPalette.resolve(context, PrivacyTone.mint).foreground,
      ),
    );
  }

  Future<void> _showCallsLessDataPicker(
    StorageSettingsProvider provider,
  ) async {
    final l10n = context.l10n;
    final current = provider.settings.callsUseLessData;
    HapticUtils.tap();
    const modes = ['never', 'cellular', 'always'];
    await showTheavModalSheet<void>(
      context: context,
      title: l10n.trOr('storage_calls_less_data', 'Экономия трафика в звонках'),
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 20),
      builder: (ctx) => TheavInsetGroup(
        margin: EdgeInsets.zero,
        dividerIndent: 16,
        children: [
          for (final mode in modes)
            TheavListRow(
              title: StorageVisualTokens.formatCallsLessData(l10n, mode),
              trailing: TheavCheckCircle(selected: mode == current, size: 22),
              onTap: () async {
                HapticUtils.selection();
                Navigator.of(ctx).pop();
                await provider.updateSettings(
                  provider.settings.copyWith(callsUseLessData: mode),
                );
              },
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final provider = _resolveProvider(context);
    final topClearance = SettingsFloatingHeader.topClearanceOf(context) + 4;
    final isMobile = !kIsWeb && (Platform.isAndroid || Platform.isIOS);

    return SettingsFloatingScaffold(
      title: l10n.translate('storage_title'),
      body: ListenableBuilder(
        listenable: Listenable.merge([provider, NetworkUsageService.instance]),
        builder: (context, _) {
          final summaryLoading = kIsWeb
              ? provider.showCloudSkeleton
              : provider.showLocalSummarySkeleton;
          final settings = provider.settings;
          final breakdown = provider.cacheBreakdown;
          final netTotal = NetworkUsageService.instance.totalBytes();
          final compressionSaved =
              NetworkUsageService.instance.compressionSavedBytes;
          const qualitySteps = StorageVisualTokens.compressionQualitySteps;
          final qualityLabels = [for (final q in qualitySteps) '$q%'];
          final currentQualityIdx = StorageVisualTokens.nearestQualityStepIndex(
            settings.imageCompressionQuality,
          );

          final totalDisplay = kIsWeb
              ? provider.cloudStats.totalHuman
              : breakdown.totalHuman;

          return SkeletonScope(
            active: summaryLoading,
            child: ListView(
              physics: TheavScrollBehavior.settingsPhysicsOf(context),
              padding: EdgeInsets.only(
                top: topClearance,
                bottom: MediaQuery.paddingOf(context).bottom + 36,
              ),
              children: [
              // 1. Compact Hub Summary Card (independent section skeleton)
              TheavSkeleton(
                loading: summaryLoading,
                showDelay: Duration.zero,
                skeleton: const TheavHeaderBannerSkeleton(showBottomBar: true),
                child: _StorageHubSummaryCard(
                  breakdown: breakdown,
                  totalHuman: totalDisplay,
                  compressionSavedBytes: compressionSaved,
                  onOpenUsage: () => _push(
                    StorageUsageScreen(
                      provider: provider,
                      skipNetworkLoad: widget.skipNetworkLoad,
                      initialBreakdown: widget.initialBreakdown,
                    ),
                  ),
                ),
              ),

              // 2. Disk & Network group
              TheavInsetGroup(
                header: l10n.trOr('storage_disk_and_network', 'Диск и сеть'),
                children: [
                  TheavListRow(
                    leading: const PrivacyIconBadge(icon: iconoir.Database()),
                    title: l10n.trOr(
                      'storage_usage_title',
                      'Использование памяти',
                    ),
                    subtitle: l10n.translate('storage_device_cache_desc'),
                    valueText: summaryLoading ? null : totalDisplay,
                    trailing: summaryLoading
                        ? const TheavInlineValueSkeleton(
                            loading: true,
                            width: 56,
                            child: SizedBox.shrink(),
                          )
                        : null,
                    showChevron: true,
                    onTap: () => _push(
                      StorageUsageScreen(
                        provider: provider,
                        skipNetworkLoad: widget.skipNetworkLoad,
                        initialBreakdown: widget.initialBreakdown,
                      ),
                    ),
                  ),
                    TheavListRow(
                      leading: const PrivacyIconBadge(
                        icon: iconoir.StatsUpSquare(),
                      ),
                      title: l10n.trOr(
                        'storage_network_usage',
                        'Использование сети',
                      ),
                      subtitle:
                          '↓ ${CacheService.formatBytes(netTotal.receivedBytes)}   ↑ ${CacheService.formatBytes(netTotal.sentBytes)}',
                      valueText: CacheService.formatBytes(netTotal.totalBytes),
                      showChevron: true,
                      onTap: () => _push(const NetworkUsageScreen()),
                    ),
                    if (!kIsWeb &&
                        provider.smartCleanupPlan.hasAnythingToClean)
                      TheavListRow(
                        leading: const PrivacyIconBadge(icon: iconoir.Sparks()),
                        title: l10n.trOr(
                          'storage_smart_cleanup',
                          'Умная очистка',
                        ),
                        subtitle: l10n.trOr(
                          'storage_smart_cleanup_hub_desc',
                          'Старый кэш, дубликаты и временные файлы',
                        ),
                        valueText:
                            '-${CacheService.formatBytes(provider.smartCleanupPlan.totalReclaimableBytes)}',
                        showChevron: true,
                        onTap: () => showSmartCleanupSheet(context, provider),
                      ),
                  ],
                ),

                // 3. Auto-Download Media group
                TheavInsetGroup(
                  header: l10n.translate('storage_auto_download'),
                  children: [
                    TheavListRow(
                      leading: const PrivacyIconBadge(icon: iconoir.SmartphoneDevice()),
                      title: l10n.translate('storage_on_cellular'),
                      subtitle:
                          StorageVisualTokens.formatAutoDownloadProfileSummary(
                        l10n,
                        settings.cellularProfile,
                      ),
                      showChevron: true,
                      onTap: () => _push(
                        AutoDownloadSettingsScreen(
                          networkKey: 'cellular',
                          provider: provider,
                        ),
                      ),
                    ),
                    TheavListRow(
                      leading: const PrivacyIconBadge(icon: iconoir.Wifi()),
                      title: l10n.translate('storage_on_wifi'),
                      subtitle:
                          StorageVisualTokens.formatAutoDownloadProfileSummary(
                        l10n,
                        settings.wifiProfile,
                      ),
                      showChevron: true,
                      onTap: () => _push(
                        AutoDownloadSettingsScreen(
                          networkKey: 'wifi',
                          provider: provider,
                        ),
                      ),
                    ),
                    TheavListRow(
                      leading: const PrivacyIconBadge(icon: iconoir.Globe()),
                      title: l10n.translate('storage_on_roaming'),
                      subtitle:
                          StorageVisualTokens.formatAutoDownloadProfileSummary(
                        l10n,
                        settings.roamingProfile,
                      ),
                      showChevron: true,
                      onTap: () => _push(
                        AutoDownloadSettingsScreen(
                          networkKey: 'roaming',
                          provider: provider,
                        ),
                      ),
                    ),
                    TheavListRow(
                      leading: const PrivacyIconBadge(
                        icon: iconoir.Refresh(),
                        isDestructive: true,
                      ),
                      title: l10n.trOr(
                        'storage_reset_auto_download',
                        'Сбросить настройки автозагрузки',
                      ),
                      isDestructive: true,
                      onTap: () => _confirmResetAutoDownload(provider),
                    ),
                  ],
                ),

                // 4. Auto-Play, Streaming & Compression group
                TheavInsetGroup(
                  header: l10n.trOr(
                    'storage_autoplay_and_media',
                    'Автовоспроизведение и медиа',
                  ),
                  children: [
                    TheavListRow(
                      leading: const PrivacyIconBadge(icon: iconoir.GifFormat()),
                      title: l10n.trOr('storage_autoplay_gifs', 'GIF-анимации'),
                      trailing: TheavSwitch(
                        value: settings.autoplayGifs,
                        onChanged: (v) {
                          HapticUtils.selection();
                          provider.updateSettings(
                            settings.copyWith(autoplayGifs: v),
                          );
                        },
                      ),
                    ),
                    TheavListRow(
                      leading: const PrivacyIconBadge(icon: iconoir.MediaVideo()),
                      title: l10n.translate('storage_videos'),
                      trailing: TheavSwitch(
                        value: settings.autoplayVideos,
                        onChanged: (v) {
                          HapticUtils.selection();
                          provider.updateSettings(
                            settings.copyWith(autoplayVideos: v),
                          );
                        },
                      ),
                    ),
                    TheavListRow(
                      leading: const PrivacyIconBadge(icon: iconoir.Play()),
                      title: l10n.trOr(
                        'storage_stream_videos',
                        'Стриминг видео и аудио',
                      ),
                      subtitle: l10n.trOr(
                        'storage_stream_videos_desc',
                        'Воспроизводить медиа до завершения загрузки',
                      ),
                      trailing: TheavSwitch(
                        value: settings.streamVideos,
                        onChanged: (v) {
                          HapticUtils.selection();
                          provider.updateSettings(
                            settings.copyWith(streamVideos: v),
                          );
                        },
                      ),
                    ),
                    TheavListRow(
                      leading:
                          const PrivacyIconBadge(icon: iconoir.MediaImage()),
                      title: l10n.translate('storage_compress_images'),
                      subtitle: compressionSaved > 0
                          ? l10n
                              .trOr(
                                'storage_saved_by_compression',
                                'Сэкономлено сжатием: {size}',
                              )
                              .replaceAll(
                                '{size}',
                                CacheService.formatBytes(compressionSaved),
                              )
                          : l10n.translate('storage_compress_images_desc'),
                      trailing: TheavSwitch(
                        value: settings.compressImages,
                        onChanged: (v) {
                          HapticUtils.selection();
                          provider.updateSettings(
                            settings.copyWith(compressImages: v),
                          );
                        },
                      ),
                    ),
                    if (settings.compressImages)
                      TheavSteppedSlider(
                        selectedIndex: currentQualityIdx,
                        labels: qualityLabels,
                        title: l10n.trOr(
                          'storage_compression_quality',
                          'Качество сжатия фото',
                        ),
                        onChanged: (idx) {
                          HapticUtils.selection();
                          provider.updateSettings(
                            settings.copyWith(
                              imageCompressionQuality: qualitySteps[idx],
                            ),
                          );
                        },
                      ),
                  ],
                ),

                // 5. Save to Gallery (mobile only)
                if (isMobile)
                  TheavInsetGroup(
                    header: l10n.trOr(
                      'storage_save_to_gallery',
                      'Сохранять в галерею',
                    ),
                    children: [
                      TheavListRow(
                        leading: const PrivacyIconBadge(icon: iconoir.User()),
                        title: l10n.trOr('storage_scope_private', 'Личные чаты'),
                        trailing: TheavSwitch(
                          value: settings.saveToGalleryPrivate,
                          onChanged: (v) {
                            HapticUtils.selection();
                            provider.updateSettings(
                              settings.copyWith(saveToGalleryPrivate: v),
                            );
                          },
                        ),
                      ),
                      TheavListRow(
                        leading: const PrivacyIconBadge(icon: iconoir.Group()),
                        title: l10n.trOr('storage_scope_groups', 'Группы'),
                        trailing: TheavSwitch(
                          value: settings.saveToGalleryGroups,
                          onChanged: (v) {
                            HapticUtils.selection();
                            provider.updateSettings(
                              settings.copyWith(saveToGalleryGroups: v),
                            );
                          },
                        ),
                      ),
                      TheavListRow(
                        leading:
                            const PrivacyIconBadge(icon: iconoir.Megaphone()),
                        title: l10n.trOr('storage_scope_channels', 'Каналы'),
                        trailing: TheavSwitch(
                          value: settings.saveToGalleryChannels,
                          onChanged: (v) {
                            HapticUtils.selection();
                            provider.updateSettings(
                              settings.copyWith(saveToGalleryChannels: v),
                            );
                          },
                        ),
                      ),
                    ],
                  ),

                // 6. Calls, Download Path & In-App Browser Data
                TheavInsetGroup(
                  header: l10n.trOr('storage_calls_and_other', 'Звонки и файлы'),
                  children: [
                    TheavListRow(
                      leading: const PrivacyIconBadge(icon: iconoir.Phone()),
                      title: l10n.trOr(
                        'storage_calls_less_data',
                        'Экономия трафика в звонках',
                      ),
                      valueText: StorageVisualTokens.formatCallsLessData(
                        l10n,
                        settings.callsUseLessData,
                      ),
                      showChevron: true,
                      onTap: () => _showCallsLessDataPicker(provider),
                    ),
                    if (!kIsWeb)
                      TheavListRow(
                        leading: const PrivacyIconBadge(icon: iconoir.Folder()),
                        title: l10n.translate('storage_download_path'),
                        subtitle: settings.downloadPath ??
                            l10n.translate('storage_download_path_default'),
                        trailing: settings.downloadPath != null
                            ? IconButton(
                                icon: iconoir.Xmark(
                                  width: 18,
                                  height: 18,
                                  color: context.theav.textSecondary,
                                ),
                                onPressed: () {
                                  HapticUtils.selection();
                                  provider.setDownloadPath(null);
                                },
                              )
                            : null,
                        showChevron: settings.downloadPath == null,
                        onTap: () => _selectDownloadPath(provider),
                      ),
                    if (!kIsWeb)
                      TheavListRow(
                        leading: const PrivacyIconBadge(icon: iconoir.Globe()),
                        title: l10n.trOr(
                          'storage_browser_data',
                          'Данные встроенного браузера',
                        ),
                        showChevron: true,
                        onTap: () => _push(const BrowserVaultAndDataScreen()),
                      ),
                  ],
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _StorageHubSummaryCard extends StatelessWidget {
  final CacheBreakdown breakdown;
  final String totalHuman;
  final int compressionSavedBytes;
  final VoidCallback onOpenUsage;

  const _StorageHubSummaryCard({
    required this.breakdown,
    required this.totalHuman,
    required this.compressionSavedBytes,
    required this.onOpenUsage,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final style = TheavSurfaceStyle.of(context);
    final palette = style.palette;
    final mint = PrivacyPastelPalette.resolve(context, PrivacyTone.mint);

    final cardFill = style.isGlass
        ? palette.surface.withValues(alpha: style.isDark ? 0.72 : 0.84)
        : Color.alphaBlend(
            palette.primary.withValues(alpha: style.isDark ? 0.06 : 0.04),
            palette.surface,
          );

    final total = breakdown.totalBytes;
    final parts = <({String key, int bytes})>[
      (key: 'photos', bytes: breakdown.photos.sizeBytes),
      (key: 'videos', bytes: breakdown.videos.sizeBytes),
      (key: 'audio', bytes: breakdown.audio.sizeBytes),
      (key: 'files', bytes: breakdown.files.sizeBytes),
      (key: 'other', bytes: breakdown.other.sizeBytes),
    ].where((p) => p.bytes > 0).toList();

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: Material(
        color: cardFill,
        borderRadius: BorderRadius.circular(20),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onOpenUsage,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: palette.primary.withValues(
                          alpha: style.isDark ? 0.20 : 0.12,
                        ),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Center(
                        child: iconoir.Database(
                          width: 22,
                          height: 22,
                          color: palette.primary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            l10n.translate('storage_device_cache'),
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                              color: palette.textSecondary,
                            ),
                          ),
                          const SizedBox(height: 1),
                          Text(
                            totalHuman,
                            style: TextStyle(
                              fontSize: 22,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.4,
                              color: palette.textPrimary,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 7,
                      ),
                      decoration: BoxDecoration(
                        color: palette.primary.withValues(
                          alpha: style.isDark ? 0.22 : 0.12,
                        ),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        l10n.trOr('storage_manage_btn', 'Управлять'),
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: palette.primary,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                ClipRRect(
                  borderRadius: BorderRadius.circular(5),
                  child: SizedBox(
                    height: 8,
                    child: total <= 0 || parts.isEmpty
                        ? Container(
                            color: style.isDark
                                ? Colors.white.withValues(alpha: 0.08)
                                : Colors.black.withValues(alpha: 0.06),
                          )
                        : Row(
                            children: [
                              for (int i = 0; i < parts.length; i++) ...[
                                if (i > 0) const SizedBox(width: 2),
                                Expanded(
                                  flex: ((parts[i].bytes / total) * 1000)
                                      .round()
                                      .clamp(25, 1000),
                                  child: Container(
                                    color: StorageVisualTokens.categoryColor(
                                      context,
                                      parts[i].key,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                  ),
                ),
                if (compressionSavedBytes > 0) ...[
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      iconoir.Sparks(
                        width: 14,
                        height: 14,
                        color: mint.foreground,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          l10n
                              .trOr(
                                'storage_saved_by_compression',
                                'Сэкономлено сжатием: {size}',
                              )
                              .replaceAll(
                                '{size}',
                                CacheService.formatBytes(compressionSavedBytes),
                              ),
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: mint.foreground,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
