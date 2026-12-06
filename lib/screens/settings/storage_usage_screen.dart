import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;
import 'package:provider/provider.dart';

import '../../l10n/app_localizations.dart';
import '../../services/cache_service.dart';
import '../../services/chat_instant_cache.dart';
import '../../services/contacts_service.dart';
import '../../services/database/app_database.dart';
import '../../services/glass_toast_service.dart';
import '../../services/storage_settings_provider.dart';
import '../../services/voice_playback_service.dart';
import '../../utils/haptic_utils.dart';
import '../../utils/image_utils.dart';
import '../../widgets/design_system/theav_design_system.dart';
import '../../widgets/privacy/privacy_visual_tokens.dart';
import '../../widgets/settings/settings_floating_header.dart';
import '../../widgets/storage/chat_cache_detail_sheet.dart';
import '../../widgets/storage/device_disk_bar.dart';
import '../../widgets/storage/smart_cleanup_widgets.dart';
import '../../widgets/storage/storage_donut_chart.dart';
import '../../widgets/storage/storage_media_explorer.dart';
import '../../widgets/storage/storage_visual_tokens.dart';
import '../../widgets/user/avatar_with_status.dart';

/// Telegram-style Storage Usage screen with animated donut chart, Device/Cloud
/// switcher, device disk bar, live category checklist, Smart Cleanup, per-chat-type
/// auto-remove + protected exceptions, cache limit slider, SQLite VACUUM,
/// browser cache clear, and tabbed Chats / Large / Media / Docs explorer.
class StorageUsageScreen extends StatefulWidget {
  final StorageSettingsProvider? provider;
  final bool skipNetworkLoad;
  final CacheBreakdown? initialBreakdown;

  const StorageUsageScreen({
    super.key,
    this.provider,
    this.skipNetworkLoad = false,
    this.initialBreakdown,
  });

  @override
  State<StorageUsageScreen> createState() => _StorageUsageScreenState();
}

class _StorageUsageScreenState extends State<StorageUsageScreen> {
  StorageSettingsProvider? _ownedProvider;
  bool _initialLoadTriggered = false;

  // 'device' | 'cloud'
  String _viewScope = kIsWeb ? 'cloud' : 'device';
  // 'chats' | 'large' | 'media' | 'docs'
  String _bottomTab = 'chats';

  // Live category checkboxes for donut + Clear Cache button
  bool _selPhotos = true;
  bool _selVideos = true;
  bool _selAudio = true;
  bool _selFiles = true;
  bool _selOther = true;

  // Multi-select paths & sort order in Large / Media / Docs tabs
  final Set<String> _selectedFilePaths = <String>{};
  StorageFileSort _fileSort = StorageFileSort.largest;

  StorageSettingsProvider _resolveProvider(BuildContext context) {
    if (widget.provider != null) return widget.provider!;
    try {
      return Provider.of<StorageSettingsProvider>(context, listen: false);
    } catch (_) {
      _ownedProvider ??= StorageSettingsProvider();
      return _ownedProvider!;
    }
  }

  @override
  void initState() {
    super.initState();
    ContactsService.revisionNotifier.addListener(_onContactsChanged);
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

  void _onContactsChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    ContactsService.revisionNotifier.removeListener(_onContactsChanged);
    _ownedProvider?.dispose();
    super.dispose();
  }

  bool get _allCategoriesSelected =>
      _selPhotos && _selVideos && _selAudio && _selFiles && _selOther;

  bool get _anyCategorySelected =>
      _selPhotos || _selVideos || _selAudio || _selFiles || _selOther;

  void _toggleSelectAllCategories() {
    HapticUtils.selection();
    final next = !_allCategoriesSelected;
    setState(() {
      _selPhotos = next;
      _selVideos = next;
      _selAudio = next;
      _selFiles = next;
      _selOther = next;
    });
  }

  ({
    String chatName,
    String? avatarUrl,
    String? peerUserId,
    bool isPrivateHuman,
    bool isPrivate,
  }) _resolveChatMeta(
    String chatId,
    String fallbackName,
    StorageSettingsProvider provider,
    AppLocalizations l10n,
  ) {
    final cachedChat = ChatInstantCache.instance.getSync(chatId)?.chat;
    final dbChat = provider.dbChatsById[chatId];
    final chatType = cachedChat?.chatType ?? dbChat?.chatType ?? '';
    final isBot = cachedChat?.isBot ?? dbChat?.isBot ?? false;
    final peerId = cachedChat?.otherUserId ?? dbChat?.otherUserId;
    final isPrivate = chatType == 'private';
    final isPrivateHuman = isPrivate &&
        !isBot &&
        ContactsService.shouldResolveUserIdentity(peerId);
    final resolvedName = chatType == 'saved'
        ? l10n.translate('chat_saved_messages')
        : (isPrivateHuman
            ? ContactsService.resolvePeerName(
                peerId,
                fallbackName,
                isBot: isBot,
              )
            : fallbackName);
    final rawAvatar = cachedChat?.avatarUrl ?? dbChat?.avatarUrl;
    final resolvedAvatar = isPrivateHuman
        ? ContactsService.resolvePeerAvatarUrl(
            peerId,
            rawAvatar,
            isBot: isBot,
          )
        : rawAvatar;
    return (
      chatName: resolvedName,
      avatarUrl: resolvedAvatar,
      peerUserId: peerId,
      isPrivateHuman: isPrivateHuman,
      isPrivate: isPrivate,
    );
  }

  Future<void> _confirmAndClearSelected(
    StorageSettingsProvider provider,
    int selectedBytes,
  ) async {
    final l10n = context.l10n;
    HapticUtils.tap();
    final confirmed = await showTheavDialog<bool>(
      context: context,
      title: l10n.translate('storage_clear_cache_title'),
      message:
          '${l10n.translate('storage_cloud_note')}\n\n${l10n.translate('storage_clear')} (${CacheService.formatBytes(selectedBytes)})?',
      actions: [
        TheavDialogAction<bool>(
          label: l10n.translate('storage_cancel'),
          result: false,
        ),
        TheavDialogAction<bool>(
          label: l10n.translate('storage_clear'),
          result: true,
          isDestructive: true,
        ),
      ],
    );
    if (confirmed != true || !mounted) return;
    final freed = await provider.clearSelectedCategories(
      photos: _selPhotos,
      videos: _selVideos,
      audio: _selAudio,
      files: _selFiles,
      other: _selOther,
    );
    if (!mounted) return;
    setState(() => _selectedFilePaths.clear());
    GlassToastService().show(
      context,
      '${l10n.translate('storage_cache_cleared')} (${CacheService.formatBytes(freed)})',
      iconWidget: iconoir.Check(
        width: 16,
        height: 16,
        color:
            PrivacyPastelPalette.resolve(context, PrivacyTone.mint).foreground,
      ),
    );
  }

  Future<void> _showKeepPeriodPicker({
    required StorageSettingsProvider provider,
    required String title,
    required String current,
    required Future<void> Function(String period) onPicked,
  }) async {
    final l10n = context.l10n;
    HapticUtils.tap();
    await showTheavModalSheet<void>(
      context: context,
      title: title,
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 20),
      builder: (ctx) => TheavInsetGroup(
        margin: EdgeInsets.zero,
        dividerIndent: 16,
        children: [
          for (final period in StorageVisualTokens.keepPeriodValues)
            TheavListRow(
              title: StorageVisualTokens.formatKeepPeriod(l10n, period),
              trailing: TheavCheckCircle(selected: period == current, size: 22),
              onTap: () async {
                HapticUtils.selection();
                Navigator.of(ctx).pop();
                await onPicked(period);
              },
            ),
        ],
      ),
    );
  }

  Future<void> _showExceptionsSheet(StorageSettingsProvider provider) async {
    final l10n = context.l10n;
    HapticUtils.tap();
    await showTheavModalSheet<void>(
      context: context,
      title: l10n.trOr('storage_keep_exceptions', 'Исключения'),
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 20),
      builder: (ctx) {
        return ListenableBuilder(
          listenable: provider,
          builder: (modalCtx, _) {
            final exceptions = provider.settings.keepExceptions;
            final availableChats = provider.dbChatsById.values.toList()
              ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));

            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (exceptions.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: Text(
                      l10n.trOr(
                        'storage_exceptions_empty',
                        'Нет исключений. Добавьте важные чаты, чтобы их кэш не удалялся автоматически.',
                      ),
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 13.5,
                        color: modalCtx.theav.textSecondary,
                      ),
                    ),
                  )
                else
                  TheavInsetGroup(
                    margin: EdgeInsets.zero,
                    children: [
                      for (final entry in exceptions.entries)
                        Builder(
                          builder: (c) {
                            final dbChat = provider.dbChatsById[entry.key];
                            final meta = _resolveChatMeta(
                              entry.key,
                              dbChat?.name ?? entry.key,
                              provider,
                              l10n,
                            );
                            return TheavListRow(
                              leading: const PrivacyIconBadge(
                                icon: iconoir.ShieldCheck(),
                              ),
                              title: meta.chatName,
                              valueText: StorageVisualTokens.formatKeepPeriod(
                                l10n,
                                entry.value,
                              ),
                              trailing: IconButton(
                                icon: iconoir.Trash(
                                  width: 18,
                                  height: 18,
                                  color: c.theav.error,
                                ),
                                onPressed: () {
                                  HapticUtils.selection();
                                  provider.setKeepException(entry.key, null);
                                },
                              ),
                            );
                          },
                        ),
                    ],
                  ),
                const SizedBox(height: 14),
                PrivacyActionButton(
                  label: l10n.trOr('storage_add_exception', 'Добавить чат'),
                  tonal: true,
                  onPressed: availableChats.isEmpty
                      ? null
                      : () async {
                          await _showAddExceptionChatPicker(
                            provider,
                            availableChats,
                          );
                        },
                ),
              ],
            );
          },
        );
      },
    );
  }

  Future<void> _showAddExceptionChatPicker(
    StorageSettingsProvider provider,
    List<DbChat> chats,
  ) async {
    final l10n = context.l10n;
    String query = '';
    await showTheavModalSheet<void>(
      context: context,
      title: l10n.trOr('storage_add_exception', 'Добавить чат'),
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 20),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (modalCtx, setModalState) {
            final filtered = chats.where((c) {
              if (query.trim().isEmpty) return true;
              final meta = _resolveChatMeta(c.chatId, c.name, provider, l10n);
              return meta.chatName.toLowerCase().contains(
                    query.trim().toLowerCase(),
                  );
            }).take(30).toList();

            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TheavInlineTextField(
                  placeholder: l10n.trOr('common_search', 'Поиск'),
                  onChanged: (v) => setModalState(() => query = v),
                ),
                const SizedBox(height: 12),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 340),
                  child: ListView.builder(
                    shrinkWrap: true,
                    padding: EdgeInsets.zero,
                    itemCount: filtered.length,
                    itemBuilder: (context, idx) {
                      final chat = filtered[idx];
                      final meta = _resolveChatMeta(
                        chat.chatId,
                        chat.name,
                        provider,
                        l10n,
                      );
                      final existing =
                          provider.settings.keepExceptions[chat.chatId];
                      return TheavListRow(
                        title: meta.chatName,
                        valueText: existing != null
                            ? StorageVisualTokens.formatKeepPeriod(
                                l10n,
                                existing,
                              )
                            : null,
                        showChevron: true,
                        onTap: () async {
                          Navigator.of(ctx).pop();
                          await _showKeepPeriodPicker(
                            provider: provider,
                            title: meta.chatName,
                            current: existing ?? 'forever',
                            onPicked: (period) =>
                                provider.setKeepException(chat.chatId, period),
                          );
                        },
                      );
                    },
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Future<void> _handleOptimizeDatabase(StorageSettingsProvider provider) async {
    final l10n = context.l10n;
    HapticUtils.tap();
    final res = await provider.optimizeDatabase();
    if (!mounted) return;
    final freed = (res.beforeBytes - res.afterBytes).clamp(0, res.beforeBytes);
    final msg = freed > 0
        ? l10n
            .trOr('storage_db_optimized_freed', 'База оптимизирована (освобождено {size})')
            .replaceAll('{size}', CacheService.formatBytes(freed))
        : l10n.trOr('storage_db_optimized_ok', 'База данных уже оптимальна');
    GlassToastService().show(
      context,
      msg,
      iconWidget: iconoir.Check(
        width: 16,
        height: 16,
        color:
            PrivacyPastelPalette.resolve(context, PrivacyTone.mint).foreground,
      ),
    );
  }

  Future<void> _handleClearBrowserCache(StorageSettingsProvider provider) async {
    final l10n = context.l10n;
    HapticUtils.tap();
    final freed = await provider.clearBrowserCache();
    if (!mounted) return;
    GlassToastService().show(
      context,
      '${l10n.trOr('storage_browser_cache_cleared', 'Кэш браузера очищен')} (${CacheService.formatBytes(freed)})',
      iconWidget: iconoir.Check(
        width: 16,
        height: 16,
        color:
            PrivacyPastelPalette.resolve(context, PrivacyTone.mint).foreground,
      ),
    );
  }

  Future<bool> _handleDeleteSingleFile(
    StorageSettingsProvider provider,
    CachedFileEntry entry,
  ) async {
    final l10n = context.l10n;
    HapticUtils.tap();
    final voiceSvc = VoicePlaybackService();
    if (voiceSvc.activeMessageId == 'storage_audio_${entry.path}') {
      await voiceSvc.stopVoice();
    }
    final freed = await provider.deleteFiles([entry.path]);
    if (!mounted) return true;
    setState(() => _selectedFilePaths.remove(entry.path));
    GlassToastService().show(
      context,
      '${l10n.translate('storage_clear_success')} (${CacheService.formatBytes(freed)})',
      iconWidget: iconoir.Check(
        width: 16,
        height: 16,
        color:
            PrivacyPastelPalette.resolve(context, PrivacyTone.mint).foreground,
      ),
    );
    return true;
  }

  Future<void> _showChatRowContextMenu({
    required BuildContext context,
    required Offset anchorPosition,
    required StorageSettingsProvider provider,
    required ChatCacheDetail chat,
    required String resolvedName,
    required bool isProtected,
  }) async {
    final l10n = context.l10n;
    HapticUtils.selection();
    final choice = await showTheavContextMenu<String>(
      context: context,
      anchorPosition: anchorPosition,
      headerTitle: resolvedName,
      headerSubtitle:
          '${chat.sizeHuman} • ${chat.fileCount} ${l10n.translate('storage_files_count')}',
      items: [
        TheavContextMenuItem(
          value: 'open_chat',
          label: l10n.trOr('storage_menu_open_chat', 'Открыть чат'),
          icon: const iconoir.ChatLines(width: 18, height: 18),
        ),
        TheavContextMenuItem(
          value: 'toggle_protect',
          label: isProtected
              ? l10n.trOr('storage_menu_unprotect_chat', 'Отключить защиту')
              : l10n.trOr(
                  'storage_protect_chat_title',
                  'Хранить кэш всегда',
                ),
          icon: const iconoir.ShieldCheck(width: 18, height: 18),
        ),
        TheavContextMenuItem(
          value: 'clear_chat',
          label: l10n.trOr('storage_menu_clear_chat_cache', 'Очистить кэш чата'),
          icon: const iconoir.Trash(width: 18, height: 18),
          isDestructive: true,
          dividerBefore: true,
        ),
      ],
    );
    if (choice == null || !mounted) return;
    if (choice == 'open_chat') {
      await StorageMediaActions.openChatOrMessage(
        this.context,
        chatId: chat.chatId,
        fallbackChatName: resolvedName,
        dbChatsById: provider.dbChatsById,
      );
      return;
    }
    if (choice == 'toggle_protect') {
      await provider.setKeepException(
        chat.chatId,
        isProtected ? null : 'forever',
      );
      if (!mounted) return;
      GlassToastService().show(
        this.context,
        isProtected
            ? l10n.trOr(
                'storage_chat_unprotected_toast',
                'Защита кэша отключена',
              )
            : l10n.trOr(
                'storage_chat_protected_toast',
                'Кэш чата защищён от автоочистки',
              ),
        iconWidget: iconoir.Check(
          width: 16,
          height: 16,
          color: PrivacyPastelPalette.resolve(this.context, PrivacyTone.mint)
              .foreground,
        ),
      );
      return;
    }
    if (choice == 'clear_chat') {
      final confirmed = await showTheavDialog<bool>(
        context: this.context,
        title: l10n.trOr(
          'storage_menu_clear_chat_cache',
          'Очистить кэш чата',
        ),
        message: '$resolvedName (${chat.sizeHuman})?',
        actions: [
          TheavDialogAction<bool>(
            label: l10n.translate('storage_cancel'),
            result: false,
          ),
          TheavDialogAction<bool>(
            label: l10n.translate('storage_clear'),
            result: true,
            isDestructive: true,
          ),
        ],
      );
      if (confirmed != true || !mounted) return;
      final freed = await provider.clearChatCategories(
        chat.chatId,
        photos: true,
        videos: true,
        audio: true,
        files: true,
        other: true,
      );
      if (!mounted) return;
      GlassToastService().show(
        this.context,
        '${l10n.translate('storage_clear_success')} (${CacheService.formatBytes(freed)})',
        iconWidget: iconoir.Check(
          width: 16,
          height: 16,
          color: PrivacyPastelPalette.resolve(this.context, PrivacyTone.mint)
              .foreground,
        ),
      );
    }
  }

  Future<void> _handleDeleteSelectedFiles(
    StorageSettingsProvider provider,
  ) async {
    if (_selectedFilePaths.isEmpty) return;
    final l10n = context.l10n;
    HapticUtils.tap();
    final paths = _selectedFilePaths.toList();
    final voiceSvc = VoicePlaybackService();
    for (final p in paths) {
      if (voiceSvc.activeMessageId == 'storage_audio_$p') {
        await voiceSvc.stopVoice();
        break;
      }
    }
    final freed = await provider.deleteFiles(paths);
    if (!mounted) return;
    setState(() => _selectedFilePaths.clear());
    GlassToastService().show(
      context,
      '${l10n.translate('storage_clear_success')} (${CacheService.formatBytes(freed)})',
      iconWidget: iconoir.Check(
        width: 16,
        height: 16,
        color:
            PrivacyPastelPalette.resolve(context, PrivacyTone.mint).foreground,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final provider = _resolveProvider(context);
    final topClearance = SettingsFloatingHeader.topClearanceOf(context) + 4;

    return SettingsFloatingScaffold(
      title: l10n.trOr('storage_usage_title', 'Использование памяти'),
      body: ListenableBuilder(
        listenable: provider,
        builder: (context, _) {
          final isDeviceMode = _viewScope == 'device' && !kIsWeb;
          final summaryLoading = isDeviceMode
              ? provider.showLocalSummarySkeleton
              : provider.showCloudSkeleton;
          final diskBarLoading = isDeviceMode && provider.showDiskInfoSkeleton;
          final breakdown = provider.cacheBreakdown;
          final cloud = provider.cloudStats;
          final settings = provider.settings;

          final pBytes = isDeviceMode
              ? breakdown.photos.sizeBytes
              : cloud.bytesFor('photos');
          final vBytes = isDeviceMode
              ? breakdown.videos.sizeBytes
              : cloud.bytesFor('videos');
          final aBytes = isDeviceMode
              ? breakdown.audio.sizeBytes
              : cloud.bytesFor('audio');
          final fBytes = isDeviceMode
              ? breakdown.files.sizeBytes
              : cloud.bytesFor('files');
          final oBytes = isDeviceMode
              ? breakdown.other.sizeBytes
              : cloud.bytesFor('other');

          final pCount = isDeviceMode
              ? breakdown.photos.fileCount
              : cloud.countFor('photos');
          final vCount = isDeviceMode
              ? breakdown.videos.fileCount
              : cloud.countFor('videos');
          final aCount = isDeviceMode
              ? breakdown.audio.fileCount
              : cloud.countFor('audio');
          final fCount = isDeviceMode
              ? breakdown.files.fileCount
              : cloud.countFor('files');
          final oCount = isDeviceMode
              ? breakdown.other.fileCount
              : cloud.countFor('other');

          var selectedBytes = 0;
          if (_selPhotos) selectedBytes += pBytes;
          if (_selVideos) selectedBytes += vBytes;
          if (_selAudio) selectedBytes += aBytes;
          if (_selFiles) selectedBytes += fBytes;
          if (_selOther) selectedBytes += oBytes;

          final donutSegments = <StorageDonutSegment>[
            StorageDonutSegment(
              key: 'photos',
              label: l10n.translate('storage_photos'),
              bytes: pBytes,
              fileCount: pCount,
              color: StorageVisualTokens.categoryColor(context, 'photos'),
              selected: !isDeviceMode || _selPhotos,
            ),
            StorageDonutSegment(
              key: 'videos',
              label: l10n.translate('storage_videos'),
              bytes: vBytes,
              fileCount: vCount,
              color: StorageVisualTokens.categoryColor(context, 'videos'),
              selected: !isDeviceMode || _selVideos,
            ),
            StorageDonutSegment(
              key: 'audio',
              label: l10n.translate('storage_audio'),
              bytes: aBytes,
              fileCount: aCount,
              color: StorageVisualTokens.categoryColor(context, 'audio'),
              selected: !isDeviceMode || _selAudio,
            ),
            StorageDonutSegment(
              key: 'files',
              label: l10n.translate('storage_files'),
              bytes: fBytes,
              fileCount: fCount,
              color: StorageVisualTokens.categoryColor(context, 'files'),
              selected: !isDeviceMode || _selFiles,
            ),
            StorageDonutSegment(
              key: 'other',
              label: l10n.translate('storage_other'),
              bytes: oBytes,
              fileCount: oCount,
              color: StorageVisualTokens.categoryColor(context, 'other'),
              selected: !isDeviceMode || _selOther,
            ),
          ];

          const cacheSteps = StorageVisualTokens.maxCacheSizeSteps;
          final cacheStepLabels = [
            for (final step in cacheSteps)
              StorageVisualTokens.formatMaxCacheStep(l10n, step),
          ];
          final cacheStepTicks = [
            for (final step in cacheSteps)
              StorageVisualTokens.formatMaxCacheTick(step),
          ];
          final currentCacheIdx = StorageVisualTokens.nearestMaxCacheStepIndex(
            settings.maxCacheSizeBytes,
          );

          final anySectionLoading = summaryLoading ||
              diskBarLoading ||
              (isDeviceMode && provider.showChatsSkeleton);

          return SkeletonScope(
            active: anySectionLoading,
            child: Stack(
              children: [
              ListView(
                physics: TheavScrollBehavior.settingsPhysicsOf(context),
                padding: EdgeInsets.only(
                  top: topClearance,
                  bottom: MediaQuery.paddingOf(context).bottom +
                      (_selectedFilePaths.isNotEmpty ? 104 : 36),
                ),
                children: [
                  // Device / Cloud segmented switcher (interactive immediately)
                  if (!kIsWeb)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
                      child: TheavSegmentedControl<String>(
                        expand: true,
                        selected: _viewScope,
                        options: [
                          TheavSegmentOption(
                            value: 'device',
                            label: l10n.trOr(
                              'storage_scope_on_device',
                              'На устройстве',
                            ),
                          ),
                          TheavSegmentOption(
                            value: 'cloud',
                            label: l10n.trOr(
                              'storage_scope_in_cloud',
                              'В облаке',
                            ),
                          ),
                        ],
                        onChanged: (v) {
                          HapticUtils.selection();
                          setState(() {
                            _viewScope = v;
                            _selectedFilePaths.clear();
                          });
                        },
                      ),
                    ),

                  // Interactive Donut Chart + Device Disk Bar (independent skeletons)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                    child: Column(
                      children: [
                        TheavSkeleton(
                          loading: summaryLoading,
                          showDelay: Duration.zero,
                          skeleton: const TheavStorageDonutSectionSkeleton(),
                          child: StorageDonutChart(
                            segments: donutSegments,
                            centerSubtitle: isDeviceMode
                                ? l10n.trOr(
                                    'storage_selected_to_clear',
                                    'выбрано к очистке',
                                  )
                                : l10n.trOr(
                                    'storage_in_cloud_subtitle',
                                    'в облаке Theaver',
                                  ),
                            emptyLabel: l10n.trOr(
                              'storage_cache_empty',
                              'Кэш чист',
                            ),
                          ),
                        ),
                        if (isDeviceMode &&
                            (diskBarLoading || provider.diskInfo != null)) ...[
                          const SizedBox(height: 18),
                          TheavSkeleton(
                            loading: diskBarLoading,
                            showDelay: Duration.zero,
                            skeleton: const TheavStorageDiskBarSkeleton(),
                            child: provider.diskInfo != null
                                ? DeviceDiskBar(
                                    diskInfo: provider.diskInfo!,
                                    appBytes:
                                        provider.localStats.totalWithDbBytes,
                                  )
                                : const SizedBox.shrink(),
                          ),
                        ],
                      ],
                    ),
                  ),

                  // Categories checklist + Clear CTA (inline value skeletons while loading)
                  TheavInsetGroup(
                    header: isDeviceMode
                        ? l10n.translate('storage_device_cache')
                        : l10n.trOr('storage_cloud_media', 'Медиа в облаке'),
                    headerTrailing: isDeviceMode && !summaryLoading
                        ? GestureDetector(
                            onTap: _toggleSelectAllCategories,
                            child: Text(
                              _allCategoriesSelected
                                  ? l10n.translate('storage_deselect_all')
                                  : l10n.translate('storage_select_all'),
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: context.theav.primary,
                              ),
                            ),
                          )
                        : null,
                    footer: l10n.translate('storage_cloud_note'),
                    children: [
                      _categoryRow(
                        keyName: 'photos',
                        bytes: pBytes,
                        count: pCount,
                        selected: _selPhotos,
                        selectable: isDeviceMode,
                        loading: summaryLoading,
                        onToggle: () =>
                            setState(() => _selPhotos = !_selPhotos),
                      ),
                      _categoryRow(
                        keyName: 'videos',
                        bytes: vBytes,
                        count: vCount,
                        selected: _selVideos,
                        selectable: isDeviceMode,
                        loading: summaryLoading,
                        onToggle: () =>
                            setState(() => _selVideos = !_selVideos),
                      ),
                      _categoryRow(
                        keyName: 'audio',
                        bytes: aBytes,
                        count: aCount,
                        selected: _selAudio,
                        selectable: isDeviceMode,
                        loading: summaryLoading,
                        onToggle: () => setState(() => _selAudio = !_selAudio),
                      ),
                      _categoryRow(
                        keyName: 'files',
                        bytes: fBytes,
                        count: fCount,
                        selected: _selFiles,
                        selectable: isDeviceMode,
                        loading: summaryLoading,
                        onToggle: () => setState(() => _selFiles = !_selFiles),
                      ),
                      _categoryRow(
                        keyName: 'other',
                        bytes: oBytes,
                        count: oCount,
                        selected: _selOther,
                        selectable: isDeviceMode,
                        loading: summaryLoading,
                        onToggle: () => setState(() => _selOther = !_selOther),
                      ),
                    ],
                  ),

                  if (isDeviceMode)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                      child: PrivacyActionButton(
                        label: !summaryLoading && selectedBytes > 0
                            ? '${l10n.translate('storage_clear_cache')} (${CacheService.formatBytes(selectedBytes)})'
                            : l10n.translate('storage_clear_cache'),
                        isDestructive: true,
                        isLoading: provider.isClearing,
                        onPressed: !summaryLoading &&
                                _anyCategorySelected &&
                                selectedBytes > 0
                            ? () => _confirmAndClearSelected(
                                  provider,
                                  selectedBytes,
                                )
                            : null,
                      ),
                    ),

                    // Smart Cleanup card (device mode)
                    if (isDeviceMode &&
                        provider.smartCleanupPlan.hasAnythingToClean)
                      SmartCleanupCard(
                        plan: provider.smartCleanupPlan,
                        onTap: () => showSmartCleanupSheet(context, provider),
                      ),

                    // Auto-remove cached media (per chat type + exceptions)
                    if (isDeviceMode) ...[
                      TheavInsetGroup(
                        header: l10n.trOr(
                          'storage_auto_remove_header',
                          'Автоудаление кэшированных медиа',
                        ),
                        footer: l10n.translate('storage_keep_media_desc'),
                        children: [
                          TheavListRow(
                            leading: const PrivacyIconBadge(icon: iconoir.User()),
                            title: l10n.trOr(
                              'storage_scope_private',
                              'Личные чаты',
                            ),
                            valueText: StorageVisualTokens.formatKeepPeriod(
                              l10n,
                              settings.keepPrivateChats,
                            ),
                            showChevron: true,
                            onTap: () => _showKeepPeriodPicker(
                              provider: provider,
                              title: l10n.trOr(
                                'storage_scope_private',
                                'Личные чаты',
                              ),
                              current: settings.keepPrivateChats,
                              onPicked: (p) =>
                                  provider.setKeepPeriod(privateChats: p),
                            ),
                          ),
                          TheavListRow(
                            leading:
                                const PrivacyIconBadge(icon: iconoir.Group()),
                            title: l10n.trOr('storage_scope_groups', 'Группы'),
                            valueText: StorageVisualTokens.formatKeepPeriod(
                              l10n,
                              settings.keepGroups,
                            ),
                            showChevron: true,
                            onTap: () => _showKeepPeriodPicker(
                              provider: provider,
                              title: l10n.trOr('storage_scope_groups', 'Группы'),
                              current: settings.keepGroups,
                              onPicked: (p) => provider.setKeepPeriod(groups: p),
                            ),
                          ),
                          TheavListRow(
                            leading: const PrivacyIconBadge(
                              icon: iconoir.Megaphone(),
                            ),
                            title:
                                l10n.trOr('storage_scope_channels', 'Каналы'),
                            valueText: StorageVisualTokens.formatKeepPeriod(
                              l10n,
                              settings.keepChannels,
                            ),
                            showChevron: true,
                            onTap: () => _showKeepPeriodPicker(
                              provider: provider,
                              title: l10n.trOr(
                                'storage_scope_channels',
                                'Каналы',
                              ),
                              current: settings.keepChannels,
                              onPicked: (p) =>
                                  provider.setKeepPeriod(channels: p),
                            ),
                          ),
                          TheavListRow(
                            leading: const PrivacyIconBadge(
                              icon: iconoir.ShieldCheck(),
                            ),
                            title: l10n.trOr(
                              'storage_keep_exceptions',
                              'Исключения',
                            ),
                            valueText: settings.keepExceptions.isEmpty
                                ? l10n.trOr('privacy_none', 'Нет')
                                : '${settings.keepExceptions.length}',
                            showChevron: true,
                            onTap: () => _showExceptionsSheet(provider),
                          ),
                        ],
                      ),

                      // Maximum Cache Size stepped slider
                      TheavInsetGroup(
                        header: l10n.translate('storage_max_cache_size'),
                        footer: l10n.translate('storage_max_cache_size_desc'),
                        children: [
                          TheavSteppedSlider(
                            selectedIndex: currentCacheIdx,
                            labels: cacheStepLabels,
                            tickLabels: cacheStepTicks,
                            title: l10n.trOr(
                              'storage_cache_limit_label',
                              'Лимит кэша',
                            ),
                            onChanged: (idx) {
                              HapticUtils.selection();
                              provider.setMaxCacheSize(cacheSteps[idx]);
                            },
                          ),
                        ],
                      ),

                      // Local SQLite DB & Browser Cache
                      TheavInsetGroup(
                        header: l10n.trOr(
                          'storage_db_and_browser_header',
                          'База данных и браузер',
                        ),
                        children: [
                          TheavListRow(
                            leading: const PrivacyIconBadge(
                              icon: iconoir.DatabaseScript(),
                            ),
                            title: l10n.trOr(
                              'storage_local_db_title',
                              'Локальная база сообщений',
                            ),
                            subtitleWidget: TheavInlineValueSkeleton(
                              loading: provider.showLocalSummarySkeleton,
                              width: 58,
                              height: 12,
                              child: Text(
                                CacheService.formatBytes(
                                  provider.localStats.databaseBytes,
                                ),
                                style: TextStyle(
                                  color: context.theav.subtext,
                                  fontSize: 13,
                                  height: 1.3,
                                ),
                              ),
                            ),
                            trailing: TextButton(
                              onPressed: provider.isOptimizingDb
                                  ? null
                                  : () => _handleOptimizeDatabase(provider),
                              child: Text(
                                provider.isOptimizingDb
                                    ? '...'
                                    : l10n.trOr(
                                        'storage_db_optimize_btn',
                                        'Оптимизировать',
                                      ),
                                style: TextStyle(
                                  fontWeight: FontWeight.w600,
                                  color: context.theav.primary,
                                ),
                              ),
                            ),
                          ),
                          TheavListRow(
                            leading:
                                const PrivacyIconBadge(icon: iconoir.Globe()),
                            title: l10n.trOr(
                              'storage_smart_browser_title',
                              'Кэш встроенного браузера',
                            ),
                            subtitleWidget: TheavInlineValueSkeleton(
                              loading: provider.showLocalSummarySkeleton,
                              width: 54,
                              height: 12,
                              child: Text(
                                CacheService.formatBytes(
                                  provider.localStats.browserCacheBytes,
                                ),
                                style: TextStyle(
                                  color: context.theav.subtext,
                                  fontSize: 13,
                                  height: 1.3,
                                ),
                              ),
                            ),
                            trailing: TextButton(
                              onPressed: provider.isClearing
                                  ? null
                                  : () => _handleClearBrowserCache(provider),
                              child: Text(
                                l10n.translate('storage_clear'),
                                style: TextStyle(
                                  fontWeight: FontWeight.w600,
                                  color: context.theav.error,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],

                    // Bottom Tabbed Explorer (Chats / Large / Media / Docs)
                    _buildBottomExplorer(context, provider, l10n, isDeviceMode),
                  ],
                ),

                // Floating multi-select delete bar for Large / Media / Docs tabs
                if (_selectedFilePaths.isNotEmpty)
                  Positioned(
                    left: 16,
                    right: 16,
                    bottom: MediaQuery.of(context).padding.bottom + 14,
                    child: Builder(
                      builder: (ctx) {
                        final selectedBytes = provider
                            .localStats.userVisibleFiles
                            .where((f) => _selectedFilePaths.contains(f.path))
                            .fold<int>(0, (acc, f) => acc + f.sizeBytes);
                        final baseLabel = l10n
                            .trOr(
                              'storage_delete_selected_files',
                              'Удалить выбранные ({count})',
                            )
                            .replaceAll(
                              '{count}',
                              '${_selectedFilePaths.length}',
                            );
                        return PrivacyActionButton(
                          label: selectedBytes > 0
                              ? '$baseLabel • ${CacheService.formatBytes(selectedBytes)}'
                              : baseLabel,
                          isDestructive: true,
                          isLoading: provider.isClearing,
                          onPressed: () => _handleDeleteSelectedFiles(provider),
                        );
                      },
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _categoryRow({
    required String keyName,
    required int bytes,
    required int count,
    required bool selected,
    required bool selectable,
    bool loading = false,
    required VoidCallback onToggle,
  }) {
    final l10n = context.l10n;
    final color = StorageVisualTokens.categoryColor(context, keyName);
    return TheavListRow(
      leading: Container(
        width: 12,
        height: 12,
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      ),
      title: StorageVisualTokens.categoryLabel(l10n, keyName),
      subtitle: (!loading && count > 0)
          ? '$count ${l10n.translate('storage_files_count')}'
          : null,
      subtitleWidget: loading
          ? const TheavInlineValueSkeleton(
              loading: true,
              width: 62,
              height: 11,
              child: SizedBox.shrink(),
            )
          : null,
      valueText: loading ? null : CacheService.formatBytes(bytes),
      trailing: loading
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const TheavInlineValueSkeleton(
                  loading: true,
                  width: 50,
                  child: SizedBox.shrink(),
                ),
                if (selectable) ...[
                  const SizedBox(width: 8),
                  TheavCheckCircle(selected: selected, size: 22),
                ],
              ],
            )
          : (selectable ? TheavCheckCircle(selected: selected, size: 22) : null),
      onTap: (selectable && !loading)
          ? () {
              HapticUtils.selection();
              onToggle();
            }
          : null,
    );
  }

  Widget _buildBottomExplorer(
    BuildContext context,
    StorageSettingsProvider provider,
    AppLocalizations l10n,
    bool isDeviceMode,
  ) {
    if (!isDeviceMode) {
      final cloudChats = provider.cloudStats.byChat;
      return TheavSkeleton(
        loading: provider.showCloudSkeleton,
        showDelay: Duration.zero,
        skeleton: const TheavStorageChatsListSkeleton(showHeader: true),
        child: cloudChats.isEmpty
            ? const SizedBox.shrink()
            : TheavInsetGroup(
                header: l10n.translate('storage_chats'),
                children: [
                  for (final chat in cloudChats)
                    Builder(
                      builder: (c) {
                        final meta = _resolveChatMeta(
                          chat.chatId,
                          chat.chatName,
                          provider,
                          l10n,
                        );
                        return TheavListRow(
                          leading: _buildChatAvatar(c, meta),
                          title: meta.chatName,
                          subtitle:
                              '${chat.fileCount} ${l10n.translate('storage_files_count')}',
                          valueText: chat.sizeHuman,
                        );
                      },
                    ),
                ],
              ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
          child: TheavSegmentedControl<String>(
            expand: true,
            selected: _bottomTab,
            options: [
              TheavSegmentOption(
                value: 'chats',
                label: l10n.trOr('storage_tab_chats', 'Чаты'),
              ),
              TheavSegmentOption(
                value: 'large',
                label: l10n.trOr('storage_tab_large', 'Крупные'),
              ),
              TheavSegmentOption(
                value: 'media',
                label: l10n.trOr('storage_tab_media', 'Медиа'),
              ),
              TheavSegmentOption(
                value: 'docs',
                label: l10n.trOr('storage_tab_docs', 'Файлы'),
              ),
            ],
            onChanged: (v) {
              HapticUtils.selection();
              setState(() {
                _bottomTab = v;
                _selectedFilePaths.clear();
              });
            },
          ),
        ),
        switch (_bottomTab) {
          'large' => TheavSkeleton(
              loading: provider.showLocalSummarySkeleton,
              showDelay: Duration.zero,
              skeleton: const TheavStorageFilesListSkeleton(),
              child: _buildFilesTabSection(
                context,
                provider,
                StorageMediaActions.sortEntries(
                  provider.localStats.userVisibleFiles,
                  _fileSort,
                ).take(60).toList(),
                l10n,
                isMediaGrid: false,
              ),
            ),
          'media' => TheavSkeleton(
              loading: provider.showLocalSummarySkeleton,
              showDelay: Duration.zero,
              skeleton: const TheavStorageMediaGridSkeleton(),
              child: _buildFilesTabSection(
                context,
                provider,
                StorageMediaActions.sortEntries(
                  provider.localStats.userVisibleFiles
                      .where(
                        (f) => f.category == 'photos' || f.category == 'videos',
                      )
                      .toList(),
                  _fileSort,
                ).take(90).toList(),
                l10n,
                isMediaGrid: true,
              ),
            ),
          'docs' => TheavSkeleton(
              loading: provider.showLocalSummarySkeleton,
              showDelay: Duration.zero,
              skeleton: const TheavStorageFilesListSkeleton(),
              child: _buildFilesTabSection(
                context,
                provider,
                StorageMediaActions.sortEntries(
                  provider.localStats.userVisibleFiles
                      .where(
                        (f) => f.category == 'files' || f.category == 'audio',
                      )
                      .toList(),
                  _fileSort,
                ).take(60).toList(),
                l10n,
                isMediaGrid: false,
              ),
            ),
          _ => TheavSkeleton(
              loading: provider.showChatsSkeleton,
              showDelay: Duration.zero,
              skeleton: const TheavStorageChatsListSkeleton(),
              child: _buildLocalChatsGroup(context, provider, l10n),
            ),
        },
      ],
    );
  }

  Widget _buildLocalChatsGroup(
    BuildContext context,
    StorageSettingsProvider provider,
    AppLocalizations l10n,
  ) {
    final chats = provider.chatCacheDetails;
    if (chats.isEmpty) {
      return _emptyTabPlaceholder(
        context,
        l10n.trOr('storage_no_cached_chats', 'В кэше пока нет медиа из чатов'),
      );
    }
    return TheavInsetGroup(
      children: [
        for (final chat in chats)
          Builder(
            builder: (c) {
              final meta = _resolveChatMeta(
                chat.chatId,
                chat.chatName,
                provider,
                l10n,
              );
              final isProtected =
                  provider.settings.keepExceptions[chat.chatId] == 'forever';
              return TheavListRow(
                leading: _buildChatAvatar(c, meta),
                title: meta.chatName,
                subtitle:
                    '${chat.fileCount} ${l10n.translate('storage_files_count')}${isProtected ? ' • ${l10n.trOr('storage_protected_short', 'Защищён')}' : ''}',
                valueText: chat.sizeHuman,
                showChevron: true,
                onTap: () => showChatCacheDetailSheet(
                  context: context,
                  provider: provider,
                  chat: chat,
                  resolvedName: meta.chatName,
                  resolvedAvatar: meta.avatarUrl,
                  peerUserId: meta.peerUserId,
                  isPrivate: meta.isPrivate,
                  isPrivateHuman: meta.isPrivateHuman,
                ),
                onLongPressStart: (details) => _showChatRowContextMenu(
                  context: c,
                  anchorPosition: details.globalPosition,
                  provider: provider,
                  chat: chat,
                  resolvedName: meta.chatName,
                  isProtected: isProtected,
                ),
                onSecondaryTapUp: (details) => _showChatRowContextMenu(
                  context: c,
                  anchorPosition: details.globalPosition,
                  provider: provider,
                  chat: chat,
                  resolvedName: meta.chatName,
                  isProtected: isProtected,
                ),
              );
            },
          ),
      ],
    );
  }

  void _toggleBottomFileSelection(CachedFileEntry entry) {
    setState(() {
      if (_selectedFilePaths.contains(entry.path)) {
        _selectedFilePaths.remove(entry.path);
      } else {
        _selectedFilePaths.add(entry.path);
      }
    });
  }

  Widget _buildFilesTabSection(
    BuildContext context,
    StorageSettingsProvider provider,
    List<CachedFileEntry> files,
    AppLocalizations l10n, {
    required bool isMediaGrid,
  }) {
    final totalBytes = files.fold<int>(0, (acc, f) => acc + f.sizeBytes);
    final allSelected = files.isNotEmpty &&
        files.every((f) => _selectedFilePaths.contains(f.path));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        StorageExplorerToolbar(
          itemCount: files.length,
          totalBytes: totalBytes,
          sort: _fileSort,
          onSortChanged: (s) => setState(() => _fileSort = s),
          allSelected: allSelected,
          onToggleSelectAll: files.isEmpty
              ? null
              : () {
                  setState(() {
                    if (allSelected) {
                      for (final f in files) {
                        _selectedFilePaths.remove(f.path);
                      }
                    } else {
                      for (final f in files) {
                        _selectedFilePaths.add(f.path);
                      }
                    }
                  });
                },
        ),
        if (isMediaGrid)
          CachedMediaThumbnailGrid(
            files: files,
            selectedPaths: _selectedFilePaths,
            onToggleSelect: _toggleBottomFileSelection,
            onDeleteEntry: (entry) => _handleDeleteSingleFile(provider, entry),
            dbChatsById: provider.dbChatsById,
            emptyMessage: l10n.trOr(
              'storage_no_cached_media',
              'Нет кэшированных фото и видео',
            ),
          )
        else
          CachedFilesListSection(
            files: files,
            selectedPaths: _selectedFilePaths,
            onToggleSelect: _toggleBottomFileSelection,
            onDeleteEntry: (entry) => _handleDeleteSingleFile(provider, entry),
            dbChatsById: provider.dbChatsById,
            showChatNameInSubtitle: true,
            emptyMessage: l10n.trOr(
              'storage_no_cached_files',
              'Нет файлов в этой категории',
            ),
          ),
      ],
    );
  }

  Widget _emptyTabPlaceholder(BuildContext context, String message) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 26),
      child: Text(
        message,
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: 13.5,
          color: context.theav.textSecondary,
        ),
      ),
    );
  }

  Widget _buildChatAvatar(
    BuildContext context,
    ({
      String chatName,
      String? avatarUrl,
      String? peerUserId,
      bool isPrivateHuman,
      bool isPrivate,
    }) meta,
  ) {
    if (meta.isPrivate) {
      return AvatarWithStatus(
        userId: meta.peerUserId,
        avatarUrl: meta.avatarUrl,
        name: meta.chatName,
        radius: 19,
        resolveContactOverride: meta.isPrivateHuman,
      );
    }
    final provider = avatarImageProvider(meta.avatarUrl);
    return CircleAvatar(
      radius: 19,
      backgroundColor: context.theav.primary.withValues(alpha: 0.14),
      backgroundImage: provider,
      onBackgroundImageError: provider != null ? (_, __) {} : null,
      child: provider == null
          ? iconoir.ChatBubble(
              width: 18,
              height: 18,
              color: context.theav.primary,
            )
          : null,
    );
  }
}
