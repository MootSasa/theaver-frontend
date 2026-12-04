import 'package:flutter/material.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;

import '../../l10n/app_localizations.dart';
import '../../services/cache_service.dart';
import '../../services/glass_toast_service.dart';
import '../../services/storage_settings_provider.dart';
import '../../utils/haptic_utils.dart';
import '../../utils/image_utils.dart';
import '../design_system/theav_design_system.dart';
import '../privacy/privacy_visual_tokens.dart';
import '../user/avatar_with_status.dart';
import 'storage_visual_tokens.dart';

/// Modal sheet inspecting per-category local cache for a single chat,
/// allowing selective clearing and toggling "Keep Forever" auto-cleanup protection.
Future<void> showChatCacheDetailSheet({
  required BuildContext context,
  required StorageSettingsProvider provider,
  required ChatCacheDetail chat,
  required String resolvedName,
  required String? resolvedAvatar,
  required String? peerUserId,
  required bool isPrivate,
  required bool isPrivateHuman,
}) async {
  final l10n = context.l10n;
  bool clearPhotos = chat.photosBytes > 0;
  bool clearVideos = chat.videosBytes > 0;
  bool clearAudio = chat.audioBytes > 0;
  bool clearFiles = chat.filesBytes > 0;
  bool clearOther = chat.otherBytes > 0;
  bool keepForever =
      provider.settings.keepExceptions[chat.chatId] == 'forever';

  await showTheavModalSheet<void>(
    context: context,
    padding: const EdgeInsets.fromLTRB(16, 6, 16, 20),
    builder: (ctx) {
      return StatefulBuilder(
        builder: (modalCtx, setModalState) {
          final palette = modalCtx.theav;
          var selectedBytes = 0;
          if (clearPhotos) selectedBytes += chat.photosBytes;
          if (clearVideos) selectedBytes += chat.videosBytes;
          if (clearAudio) selectedBytes += chat.audioBytes;
          if (clearFiles) selectedBytes += chat.filesBytes;
          if (clearOther) selectedBytes += chat.otherBytes;

          final nonPrivateProvider =
              !isPrivate ? avatarImageProvider(resolvedAvatar) : null;

          final cats = <({
            String key,
            int bytes,
            int count,
            bool value,
            VoidCallback onToggle,
          })>[
            if (chat.photosBytes > 0)
              (
                key: 'photos',
                bytes: chat.photosBytes,
                count: chat.photosCount,
                value: clearPhotos,
                onToggle: () => setModalState(() => clearPhotos = !clearPhotos),
              ),
            if (chat.videosBytes > 0)
              (
                key: 'videos',
                bytes: chat.videosBytes,
                count: chat.videosCount,
                value: clearVideos,
                onToggle: () => setModalState(() => clearVideos = !clearVideos),
              ),
            if (chat.audioBytes > 0)
              (
                key: 'audio',
                bytes: chat.audioBytes,
                count: chat.audioCount,
                value: clearAudio,
                onToggle: () => setModalState(() => clearAudio = !clearAudio),
              ),
            if (chat.filesBytes > 0)
              (
                key: 'files',
                bytes: chat.filesBytes,
                count: chat.filesCount,
                value: clearFiles,
                onToggle: () => setModalState(() => clearFiles = !clearFiles),
              ),
            if (chat.otherBytes > 0)
              (
                key: 'other',
                bytes: chat.otherBytes,
                count: chat.otherCount,
                value: clearOther,
                onToggle: () => setModalState(() => clearOther = !clearOther),
              ),
          ];

          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Chat header
              Row(
                children: [
                  if (isPrivate)
                    AvatarWithStatus(
                      userId: peerUserId,
                      avatarUrl: resolvedAvatar,
                      name: resolvedName,
                      radius: 22,
                      resolveContactOverride: isPrivateHuman,
                    )
                  else
                    CircleAvatar(
                      radius: 22,
                      backgroundColor: palette.primary.withValues(alpha: 0.14),
                      backgroundImage: nonPrivateProvider,
                      onBackgroundImageError:
                          nonPrivateProvider != null ? (_, __) {} : null,
                      child: nonPrivateProvider == null
                          ? iconoir.ChatBubble(
                              width: 20,
                              height: 20,
                              color: palette.primary,
                            )
                          : null,
                    ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          resolvedName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                            color: palette.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${chat.sizeHuman} • ${chat.fileCount} ${l10n.translate('storage_files_count')}',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: palette.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 14),

              // Mini category proportion strip
              if (chat.totalBytes > 0)
                ClipRRect(
                  borderRadius: BorderRadius.circular(5),
                  child: SizedBox(
                    height: 8,
                    child: Row(
                      children: [
                        for (int i = 0; i < cats.length; i++) ...[
                          if (i > 0) const SizedBox(width: 2),
                          Expanded(
                            flex: ((cats[i].bytes / chat.totalBytes) * 1000)
                                .round()
                                .clamp(25, 1000),
                            child: Container(
                              color: cats[i].value
                                  ? StorageVisualTokens.categoryColor(
                                      modalCtx,
                                      cats[i].key,
                                    )
                                  : StorageVisualTokens.categoryColor(
                                      modalCtx,
                                      cats[i].key,
                                    ).withValues(alpha: 0.25),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),

              const SizedBox(height: 14),

              if (cats.isNotEmpty)
                TheavInsetGroup(
                  margin: EdgeInsets.zero,
                  dividerIndent: 44,
                  children: [
                    for (final c in cats)
                      TheavListRow(
                        leading: Container(
                          width: 12,
                          height: 12,
                          decoration: BoxDecoration(
                            color: StorageVisualTokens.categoryColor(
                              modalCtx,
                              c.key,
                            ),
                            shape: BoxShape.circle,
                          ),
                        ),
                        title: StorageVisualTokens.categoryLabel(l10n, c.key),
                        subtitle:
                            '${c.count} ${l10n.translate('storage_files_count')}',
                        valueText: CacheService.formatBytes(c.bytes),
                        trailing: TheavCheckCircle(selected: c.value, size: 22),
                        onTap: () {
                          HapticUtils.selection();
                          c.onToggle();
                        },
                      ),
                  ],
                ),

              const SizedBox(height: 12),

              // Keep forever protection toggle
              TheavInsetGroup(
                margin: EdgeInsets.zero,
                children: [
                  TheavListRow(
                    leading: const PrivacyIconBadge(icon: iconoir.ShieldCheck()),
                    title: l10n.trOr(
                      'storage_protect_chat_title',
                      'Хранить кэш всегда',
                    ),
                    subtitle: l10n.trOr(
                      'storage_protect_chat_desc',
                      'Исключить этот чат из автоочистки и Умной очистки',
                    ),
                    trailing: TheavSwitch(
                      value: keepForever,
                      onChanged: (v) async {
                        HapticUtils.selection();
                        setModalState(() => keepForever = v);
                        await provider.setKeepException(
                          chat.chatId,
                          v ? 'forever' : null,
                        );
                      },
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 16),

              PrivacyActionButton(
                label: selectedBytes > 0
                    ? '${l10n.translate('storage_clear')} (${CacheService.formatBytes(selectedBytes)})'
                    : l10n.translate('storage_clear'),
                isDestructive: true,
                onPressed: selectedBytes > 0
                    ? () async {
                        Navigator.of(ctx).pop();
                        final freed = await provider.clearChatCategories(
                          chat.chatId,
                          photos: clearPhotos,
                          videos: clearVideos,
                          audio: clearAudio,
                          files: clearFiles,
                          other: clearOther,
                        );
                        if (!context.mounted) return;
                        GlassToastService().show(
                          context,
                          '${l10n.translate('storage_clear_success')} (${CacheService.formatBytes(freed)})',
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
