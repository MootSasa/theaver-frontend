import 'dart:convert';
import 'dart:math' as math;
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;
import 'package:url_launcher/url_launcher.dart';

import '../../config/app_config.dart';
import '../../l10n/app_localizations.dart';
import '../../models/theav_media_item.dart';
import '../../services/contacts_service.dart';
import '../../services/database/app_database.dart';
import '../../services/dm_parity_service.dart';
import '../../services/file_service.dart';
import '../../services/glass_toast_service.dart';
import '../../services/media_cache_manager.dart';
import '../../services/media_playback_coordinator.dart';
import '../../services/presence_store.dart';
import '../../services/voice_playback_service.dart';
import '../../utils/date_time_utils.dart';
import '../../utils/entity_parser.dart';
import '../../utils/haptic_utils.dart';
import '../../utils/link_opener.dart';
import '../../utils/presence_formatter.dart';
import '../chat/sticker_item_widget.dart';
import '../design_system/theav_design_system.dart';
import '../media_viewer/theav_media_viewer.dart';
import '../message/blurred_media_placeholder.dart';
import '../user/avatar_with_status.dart';
import 'profile_material_surface.dart';
import 'profile_section_pill.dart';

/// Модель участника группы/канала для вкладки «Участники».
class ProfileMemberItem {
  final String userId;
  final String name;
  final String surname;
  final String username;
  final String? avatarUrl;
  final String role; // 'owner', 'admin', 'member'
  final bool isOnline;
  final bool isBot;
  final String? lastSeen;
  final String? lastSeenStatus;

  const ProfileMemberItem({
    required this.userId,
    required this.name,
    this.surname = '',
    this.username = '',
    this.avatarUrl,
    this.role = 'member',
    this.isOnline = false,
    this.isBot = false,
    this.lastSeen,
    this.lastSeenStatus,
  });

  String get displayName {
    final full = '$name $surname'.trim();
    if (full.isNotEmpty) return full;
    if (username.isNotEmpty) return '@$username';
    return 'Пользователь';
  }

  factory ProfileMemberItem.fromJson(Map<String, dynamic> json) {
    return ProfileMemberItem(
      userId: (json['user_id'] ?? json['id'] ?? '').toString(),
      name: (json['name'] ?? '').toString(),
      surname: (json['surname'] ?? '').toString(),
      username: (json['username'] ?? '').toString(),
      avatarUrl: json['avatar_url']?.toString(),
      role: (json['role'] ?? 'member').toString(),
      isOnline: json['is_online'] == true,
      isBot: json['is_bot'] == true,
      lastSeen: json['last_seen']?.toString(),
      lastSeenStatus: json['last_seen_status']?.toString(),
    );
  }
}

/// Контент одной страницы в `PageView` разделов профиля.
class ProfileSectionPageContent extends StatelessWidget {
  final ProfileSectionType sectionType;
  final bool glassEnabled;
  final bool isLite;
  final bool hasColoredTheme;
  final String chatId;
  final String chatType;
  final String chatTitle;
  final String? currentUserId;

  // Данные вкладок
  final List<ProfileMemberItem> members;
  final List<CommonGroupItem> commonGroups;
  final List<DbMessage> mediaMessages;
  final List<DbMessage> gifMessages;
  final List<DbMessage> fileMessages;
  final List<DbMessage> linkMessages;
  final List<DbMessage> voiceMessages;

  // Права и коллбэки для участников
  final bool canAddMembers;
  final bool canManageMembers;
  final VoidCallback? onAddMemberTap;
  final ValueChanged<ProfileMemberItem>? onMemberTap;
  final ValueChanged<CommonGroupItem>? onCommonGroupTap;
  final ValueChanged<ProfileMemberItem>? onToggleAdminRole;
  final ValueChanged<ProfileMemberItem>? onRemoveMember;

  // Коллбэк перехода к сообщению в чате
  final ValueChanged<DbMessage>? onJumpToMessage;
  final bool hasProtectedContent;

  const ProfileSectionPageContent({
    Key? key,
    required this.sectionType,
    required this.glassEnabled,
    this.isLite = false,
    this.hasColoredTheme = false,
    required this.chatId,
    this.chatType = 'private',
    this.chatTitle = '',
    this.currentUserId,
    this.members = const [],
    this.commonGroups = const [],
    this.mediaMessages = const [],
    this.gifMessages = const [],
    this.fileMessages = const [],
    this.linkMessages = const [],
    this.voiceMessages = const [],
    this.canAddMembers = false,
    this.canManageMembers = false,
    this.onAddMemberTap,
    this.onMemberTap,
    this.onCommonGroupTap,
    this.onToggleAdminRole,
    this.onRemoveMember,
    this.onJumpToMessage,
    this.hasProtectedContent = false,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: ContactsService.revisionNotifier,
      builder: (context, _, __) {
        switch (sectionType) {
          case ProfileSectionType.members:
            return _buildMembersTab(context);
          case ProfileSectionType.commonGroups:
            return _buildCommonGroupsTab(context);
          case ProfileSectionType.wall:
            return _buildEmptyState(
              context,
              iconBuilder: (color, size) => iconoir.ViewGrid(color: color, width: size, height: size),
              title: _tr(context, 'profile_wall_empty_title', 'Публикаций пока нет'),
              subtitle: _tr(context, 'profile_wall_empty_subtitle', 'Записи на стене профиля появятся здесь'),
            );
          case ProfileSectionType.gifts:
            return _buildEmptyState(
              context,
              iconBuilder: (color, size) => iconoir.Gift(color: color, width: size, height: size),
              title: _tr(context, 'profile_gifts_empty_title', 'Подарков пока нет'),
              subtitle: _tr(context, 'profile_gifts_empty_subtitle', 'Полученные подарки будут отображаться в этом разделе'),
            );
          case ProfileSectionType.media:
            return _buildMediaTab(context);
          case ProfileSectionType.gifs:
            return _buildGifsTab(context);
          case ProfileSectionType.files:
            return _buildFilesTab(context);
          case ProfileSectionType.links:
            return _buildLinksTab(context);
          case ProfileSectionType.voice:
            return _buildVoiceTab(context);
        }
      },
    );
  }

  String _tr(BuildContext context, String key, String fallback) {
    try {
      final val = context.l10n.translate(key);
      if (val.isNotEmpty && val != key) return val;
    } catch (_) {}
    return fallback;
  }

  ({
    TheavPalette palette,
    Color textColor,
    Color subColor,
    Color accentColor,
    Color onAccentColor,
    Color dividerColor,
    Color thumbPlaceholder,
    bool isDark,
  }) _resolveTabColors(BuildContext context) {
    final palette = context.theav;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    if (hasColoredTheme) {
      final mat = ProfileMaterialStyle.of(context);
      final bool useTonal = !glassEnabled && mat.hasTonalBackdrop;
      return (
        palette: palette,
        textColor: Colors.white,
        subColor: Colors.white.withValues(alpha: 0.70),
        accentColor: useTonal ? mat.primary : Colors.white,
        onAccentColor: useTonal ? mat.onPrimary : palette.onPrimary,
        dividerColor: Colors.white.withValues(alpha: 0.14),
        thumbPlaceholder: useTonal
            ? mat.panelFill.withValues(alpha: 1.0)
            : (isDark ? const Color(0xFF2C2C2E) : const Color(0xFFE5E5EA)),
        isDark: isDark || useTonal,
      );
    }
    return (
      palette: palette,
      textColor: palette.onSurface,
      subColor: palette.subtext,
      accentColor: palette.primary,
      onAccentColor: palette.onPrimary,
      dividerColor: palette.divider,
      thumbPlaceholder: palette.surface,
      isDark: isDark,
    );
  }

  // ============================================================
  // 1b. Вкладка «Общие группы»
  // ============================================================

  Widget _buildCommonGroupsTab(BuildContext context) {
    final colors = _resolveTabColors(context);
    final textColor = colors.textColor;
    final subColor = colors.subColor;
    final accentColor = colors.accentColor;

    if (commonGroups.isEmpty) {
      return _buildEmptyState(
        context,
        iconBuilder: (color, size) => iconoir.Group(color: color, width: size, height: size),
        title: 'Нет общих групп',
        subtitle: 'Общие группы с этим пользователем появятся здесь',
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (int i = 0; i < commonGroups.length; i++) ...[
          InkWell(
            onTap: () {
              HapticUtils.tap();
              onCommonGroupTap?.call(commonGroups[i]);
            },
            borderRadius: BorderRadius.circular(16),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Row(
                children: [
                  AvatarWithStatus(
                    avatarUrl: commonGroups[i].avatarUrl,
                    name: commonGroups[i].name,
                    radius: 21,
                    isOnline: false,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          commonGroups[i].name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w500,
                            color: textColor,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${commonGroups[i].participantsCount} участников',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12.5,
                            color: commonGroups[i].participantsCount > 0
                                ? subColor
                                : accentColor.withValues(alpha: 0.8),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 20,
                    color: subColor,
                  ),
                ],
              ),
            ),
          ),
          if (i < commonGroups.length - 1)
            Divider(
              height: 1,
              indent: 70,
              color: colors.dividerColor,
            ),
        ],
      ],
    );
  }

  // ============================================================
  // 1. Вкладка «Участники»
  // ============================================================

  Widget _buildMembersTab(BuildContext context) {
    final colors = _resolveTabColors(context);
    final accentColor = colors.accentColor;

    if (members.isEmpty && !canAddMembers) {
      return _buildEmptyState(
        context,
        iconBuilder: (color, size) => iconoir.Group(color: color, width: size, height: size),
        title: _tr(context, 'group_no_members', 'Нет участников'),
        subtitle: _tr(context, 'group_no_members_sub', 'Список участников пуст'),
      );
    }

    final content = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (canAddMembers && onAddMemberTap != null) ...[
          InkWell(
            onTap: () {
              HapticUtils.tap();
              onAddMemberTap!();
            },
            borderRadius: BorderRadius.circular(16),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Row(
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: accentColor.withValues(alpha: 0.15),
                      shape: BoxShape.circle,
                    ),
                    alignment: Alignment.center,
                    child: iconoir.UserPlus(
                      width: 20,
                      height: 20,
                      color: accentColor,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      _tr(context, 'group_add_members', 'Добавить участников'),
                      style: TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w500,
                        color: accentColor,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (members.isNotEmpty)
            Divider(
              height: 1,
              indent: 70,
              color: colors.dividerColor,
            ),
        ],
        for (int i = 0; i < members.length; i++) ...[
          _buildMemberRow(context, members[i], colors.isDark, accentColor),
          if (i < members.length - 1)
            Divider(
              height: 1,
              indent: 70,
              color: colors.dividerColor,
            ),
        ],
      ],
    );

    return content;
  }

  Widget _buildMemberRow(
    BuildContext context,
    ProfileMemberItem member,
    bool isDark,
    Color accentColor,
  ) {
    final colors = _resolveTabColors(context);
    final textColor = colors.textColor;
    final subColor = colors.subColor;

    final canEditThisMember = canManageMembers &&
        member.userId != currentUserId &&
        member.role != 'owner';
    final rawMemberName = member.displayName == 'Пользователь'
        ? _tr(context, 'profile_default_user', 'Пользователь')
        : member.displayName;
    final memberName = ContactsService.resolvePeerName(
      member.userId,
      rawMemberName,
      isBot: member.isBot,
    );
    final memberAvatarUrl = ContactsService.resolvePeerAvatarUrl(
      member.userId,
      member.avatarUrl,
      isBot: member.isBot,
    );

    String? roleBadge;
    if (member.role == 'owner') {
      roleBadge = _tr(context, 'role_owner', 'владелец');
    } else if (member.role == 'admin') {
      roleBadge = _tr(context, 'role_admin', 'админ');
    }

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        HapticUtils.tap();
        onMemberTap?.call(member);
      },
      onSecondaryTapUp: (details) {
        HapticUtils.selection();
        _showMemberContextMenuAtPosition(
          context,
          details.globalPosition,
          member,
          canEditThisMember: canEditThisMember,
        );
      },
      onLongPress: canEditThisMember
          ? () {
              HapticUtils.selection();
              _showMemberActionsSheet(context, member);
            }
          : null,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Row(
          children: [
            AvatarWithStatus(
              userId: member.userId,
              avatarUrl: memberAvatarUrl,
              name: memberName,
              radius: 22,
              isOnline: member.isOnline,
              watchPresence: !member.isBot,
              resolveContactOverride: !member.isBot,
              backgroundColor: accentColor.withValues(alpha: 0.2),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    memberName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w600,
                      color: textColor,
                    ),
                  ),
                  const SizedBox(height: 2),
                  AnimatedBuilder(
                    animation: PresenceStore.instance,
                    builder: (context, _) {
                      final effectiveOnline =
                          PresenceStore.instance.isEffectivelyOnline(
                        member.userId,
                        fallback: member.isOnline,
                      );
                      return Text(
                        _formatMemberPresence(context, member),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: effectiveOnline ? accentColor : subColor,
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
            if (roleBadge != null) ...[
              const SizedBox(width: 8),
              Text(
                roleBadge,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w500,
                  color: member.role == 'owner' ? accentColor : subColor,
                ),
              ),
            ],
            if (canEditThisMember) ...[
              const SizedBox(width: 6),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapUp: (details) {
                  HapticUtils.tap();
                  _showMemberContextMenuAtPosition(
                    context,
                    details.globalPosition,
                    member,
                    canEditThisMember: canEditThisMember,
                  );
                },
                child: Padding(
                  padding: const EdgeInsets.all(4.0),
                  child: iconoir.MoreVert(
                    width: 18,
                    height: 18,
                    color: subColor,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  String _formatMemberPresence(BuildContext context, ProfileMemberItem member) {
    final live = PresenceStore.instance.get(member.userId);
    final effectiveOnline = PresenceStore.instance.isEffectivelyOnline(
      member.userId,
      fallback: member.isOnline,
    );
    final parsedLastSeen =
        live?.lastSeenUtc ?? DateTimeUtils.parseUtcDateTime(member.lastSeen);
    return PresenceFormatter.format(
      context,
      isOnline: effectiveOnline,
      lastSeen: parsedLastSeen,
      lastSeenStatus: live?.lastSeenStatus ?? member.lastSeenStatus,
      isBot: member.isBot || (live?.isBot ?? false),
    );
  }

  void _showMemberActionsSheet(BuildContext context, ProfileMemberItem member) {
    final isAdmin = member.role == 'admin';
    final resolvedTitle = ContactsService.resolvePeerName(
      member.userId,
      member.displayName,
      isBot: member.isBot,
    );

    showTheavModalSheet<void>(
      context: context,
      title: resolvedTitle,
      showCloseButton: true,
      padding: const EdgeInsets.fromLTRB(0, 10, 0, 20),
      builder: (ctx) {
        final palette = ctx.theav;
        return TheavInsetGroup(
          children: [
            TheavListRow(
              leading: iconoir.User(
                width: 20,
                height: 20,
                color: palette.primary,
              ),
              title: _tr(context, 'open_profile', 'Открыть профиль'),
              onTap: () {
                Navigator.pop(ctx);
                onMemberTap?.call(member);
              },
            ),
            if (onToggleAdminRole != null)
              TheavListRow(
                leading: iconoir.Shield(
                  width: 20,
                  height: 20,
                  color: palette.primary,
                ),
                title: isAdmin
                    ? _tr(context, 'group_demote_admin', 'Снять права администратора')
                    : _tr(context, 'group_promote_admin', 'Назначить администратором'),
                onTap: () {
                  Navigator.pop(ctx);
                  onToggleAdminRole!(member);
                },
              ),
            if (onRemoveMember != null)
              TheavListRow(
                leading: iconoir.UserXmark(
                  width: 20,
                  height: 20,
                  color: palette.error,
                ),
                title: _tr(context, 'group_remove_member', 'Удалить из чата'),
                isDestructive: true,
                onTap: () {
                  Navigator.pop(ctx);
                  onRemoveMember!(member);
                },
              ),
          ],
        );
      },
    );
  }

  // ============================================================
  // 2. Вкладка «Медиа» (сетка 3xN, фото + видео без BackdropFilter)
  // ============================================================

  DbMessage? _findDbMessageForViewerItem(
    List<DbMessage> source,
    TheavMediaItem item,
  ) {
    final targetId = item.messageId ?? item.id;
    for (final m in source) {
      if ((m.serverId ?? m.localId) == targetId ||
          m.localId == targetId ||
          m.serverId == targetId) {
        return m;
      }
    }
    return null;
  }

  Widget _buildMediaTab(BuildContext context) {
    if (mediaMessages.isEmpty) {
      return _buildEmptyState(
        context,
        iconBuilder: (color, size) => iconoir.MediaImage(color: color, width: size, height: size),
        title: _tr(context, 'profile_media_empty_title', 'Медиафайлов пока нет'),
        subtitle: _tr(context, 'profile_media_empty_subtitle', 'Фотографии и видео из чата появятся здесь'),
      );
    }

    final colors = _resolveTabColors(context);
    final viewerItems = mediaMessages
        .map(
          (m) => TheavMediaItem.fromDbMessage(
            m,
            chatTitle: chatTitle,
            hasProtectedContent: hasProtectedContent,
          ),
        )
        .toList(growable: false);

    return ClipRRect(
      borderRadius: BorderRadius.circular(20),
      child: GridView.builder(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        padding: EdgeInsets.zero,
        itemCount: mediaMessages.length,
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 3,
          crossAxisSpacing: 2,
          mainAxisSpacing: 2,
          childAspectRatio: 1.0,
        ),
        itemBuilder: (context, index) {
          final msg = mediaMessages[index];
          final item = viewerItems[index];
          final resolvedUrl = item.resolvedUrl;
          final isVideo = item.kind == TheavMediaKind.video;

          return GestureDetector(
            onTap: () {
              HapticUtils.tap();
              TheavMediaViewer.open<void>(
                context,
                items: viewerItems,
                initialIndex: index,
                config: TheavMediaViewerConfig(
                  onJumpToMessage: onJumpToMessage != null
                      ? (viewerCtx, jumped) {
                          Navigator.of(viewerCtx).pop();
                          final match = _findDbMessageForViewerItem(
                            mediaMessages,
                            jumped,
                          );
                          if (match != null) onJumpToMessage!(match);
                        }
                      : null,
                ),
              );
            },
            onSecondaryTapUp: (details) {
              HapticUtils.selection();
              _showMessageContextMenuAtPosition(
                context,
                details.globalPosition,
                msg,
                resolvedUrl: resolvedUrl,
              );
            },
            onLongPress: () {
              HapticUtils.selection();
              _showMessageItemSheet(context, msg, resolvedUrl: resolvedUrl);
            },
            child: Stack(
              fit: StackFit.expand,
              children: [
                Hero(
                  tag: item.heroTag,
                  child: Container(
                    color: colors.thumbPlaceholder,
                    child: _buildSharedGridThumb(
                      item: item,
                      isDark: colors.isDark,
                    ),
                  ),
                ),
                if (isVideo)
                  Positioned(
                    left: 6,
                    bottom: 6,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xA6000000),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const iconoir.Play(
                            width: 11,
                            height: 11,
                            color: Colors.white,
                          ),
                          const SizedBox(width: 3),
                          Text(
                            _extractDurationText(msg) ??
                                _tr(context, 'chat_video', 'Видео'),
                            style: const TextStyle(
                              fontSize: 10.5,
                              color: Colors.white,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildSharedGridThumb({
    required TheavMediaItem item,
    required bool isDark,
  }) {
    final resolvedUrl = item.resolvedUrl;
    final cachedFile = resolvedUrl.isNotEmpty
        ? MediaCacheManager.instance.getCachedFileSync(resolvedUrl)
        : null;

    if (item.kind == TheavMediaKind.photo) {
      if (cachedFile != null) {
        return Image.file(
          cachedFile,
          fit: BoxFit.cover,
          cacheWidth: 360,
          filterQuality: FilterQuality.low,
          gaplessPlayback: true,
        );
      }
      if (resolvedUrl.startsWith('http://') ||
          resolvedUrl.startsWith('https://')) {
        return CachedNetworkImage(
          imageUrl: resolvedUrl,
          cacheKey: AppConfig.cacheKeyForUrl(resolvedUrl),
          httpHeaders: AppConfig.authHeadersForUrl(resolvedUrl),
          fit: BoxFit.cover,
          memCacheWidth: 360,
          filterQuality: FilterQuality.low,
          fadeInDuration: Duration.zero,
          fadeOutDuration: Duration.zero,
          errorWidget: (_, __, ___) => Center(
            child: iconoir.MediaImage(
              width: 24,
              height: 24,
              color: isDark ? Colors.white38 : Colors.black38,
            ),
          ),
        );
      }
      return Center(
        child: iconoir.MediaImage(
          width: 24,
          height: 24,
          color: isDark ? Colors.white38 : Colors.black38,
        ),
      );
    }

    // Video thumbnail chain: extracted first frame -> thumbUrl -> thumbBase64 -> icon
    if (cachedFile != null) {
      final firstFrame = MediaCacheManager.instance
          .getCachedVideoThumbnailSync(cachedFile.path);
      if (firstFrame != null) {
        return Image.memory(
          firstFrame,
          fit: BoxFit.cover,
          cacheWidth: 360,
          filterQuality: FilterQuality.low,
          gaplessPlayback: true,
        );
      }
    }
    final resolvedThumb = item.resolvedThumbUrl;
    if (resolvedThumb != null && resolvedThumb.startsWith('http')) {
      return CachedNetworkImage(
        imageUrl: resolvedThumb,
        cacheKey: AppConfig.cacheKeyForUrl(resolvedThumb),
        httpHeaders: AppConfig.authHeadersForUrl(resolvedThumb),
        fit: BoxFit.cover,
        memCacheWidth: 360,
        filterQuality: FilterQuality.low,
        fadeInDuration: Duration.zero,
        fadeOutDuration: Duration.zero,
        errorWidget: (_, __, ___) => Center(
          child: iconoir.VideoCamera(
            width: 26,
            height: 26,
            color: isDark ? Colors.white60 : Colors.black54,
          ),
        ),
      );
    }
    if (item.thumbBase64 != null && item.thumbBase64!.isNotEmpty) {
      return BlurredMediaPlaceholder(
        thumbBase64: item.thumbBase64,
        fit: BoxFit.cover,
      );
    }
    return Center(
      child: iconoir.VideoCamera(
        width: 28,
        height: 28,
        color: isDark ? Colors.white70 : Colors.black54,
      ),
    );
  }

  // ============================================================
  // 2b. Вкладка «GIF» (сетка 3xN)
  // ============================================================

  Widget _buildGifsTab(BuildContext context) {
    if (gifMessages.isEmpty) {
      return _buildEmptyState(
        context,
        iconBuilder: (color, size) => Icon(
          Icons.gif_box_outlined,
          color: color,
          size: size,
        ),
        title: _tr(context, 'profile_gifs_empty_title', 'GIF пока нет'),
        subtitle: _tr(
          context,
          'profile_gifs_empty_subtitle',
          'Отправленные в чате GIF-анимации появятся здесь',
        ),
      );
    }

    final colors = _resolveTabColors(context);
    final viewerItems = gifMessages
        .map(
          (m) => TheavMediaItem.fromDbMessage(
            m,
            heroTagOverride: 'profile_gif_${m.serverId ?? m.localId}',
            chatTitle: chatTitle,
            hasProtectedContent: hasProtectedContent,
          ),
        )
        .toList(growable: false);

    return ClipRRect(
      borderRadius: BorderRadius.circular(20),
      child: GridView.builder(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        padding: EdgeInsets.zero,
        itemCount: gifMessages.length,
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 3,
          crossAxisSpacing: 2,
          mainAxisSpacing: 2,
          childAspectRatio: 1.0,
        ),
        itemBuilder: (context, index) {
          final msg = gifMessages[index];
          final item = viewerItems[index];
          final resolvedUrl = item.resolvedUrl;
          final resolvedThumb = item.resolvedThumbUrl;

          return GestureDetector(
            onTap: () {
              HapticUtils.tap();
              TheavMediaViewer.open<void>(
                context,
                items: viewerItems,
                initialIndex: index,
                config: TheavMediaViewerConfig(
                  onJumpToMessage: onJumpToMessage != null
                      ? (viewerCtx, jumped) {
                          Navigator.of(viewerCtx).pop();
                          final match = _findDbMessageForViewerItem(
                            gifMessages,
                            jumped,
                          );
                          if (match != null) onJumpToMessage!(match);
                        }
                      : null,
                ),
              );
            },
            onSecondaryTapUp: (details) {
              HapticUtils.selection();
              _showMessageContextMenuAtPosition(
                context,
                details.globalPosition,
                msg,
                resolvedUrl: resolvedUrl,
              );
            },
            onLongPress: () {
              HapticUtils.selection();
              _showMessageItemSheet(context, msg, resolvedUrl: resolvedUrl);
            },
            child: Stack(
              fit: StackFit.expand,
              children: [
                Hero(
                  tag: item.heroTag,
                  child: Container(
                    color: colors.thumbPlaceholder,
                    child: !item.isVideoBackedGif && resolvedUrl.isNotEmpty
                        ? ControlledAnimatedNetworkImage(
                            url: resolvedUrl,
                            fit: BoxFit.cover,
                            cacheWidth: 320,
                            filterQuality: FilterQuality.low,
                            isAnimatedWebpOrGif: true,
                            animate: true,
                          )
                        : (resolvedThumb != null && resolvedThumb.startsWith('http')
                            ? CachedNetworkImage(
                                imageUrl: resolvedThumb,
                                cacheKey: AppConfig.cacheKeyForUrl(resolvedThumb),
                                httpHeaders: AppConfig.authHeadersForUrl(resolvedThumb),
                                fit: BoxFit.cover,
                                memCacheWidth: 320,
                                filterQuality: FilterQuality.low,
                              )
                            : BlurredMediaPlaceholder(
                                thumbBase64: item.thumbBase64,
                                fit: BoxFit.cover,
                              )),
                  ),
                ),
                Positioned(
                  left: 6,
                  top: 6,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 5,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xA6000000),
                      borderRadius: BorderRadius.circular(5),
                    ),
                    child: const Text(
                      'GIF',
                      style: TextStyle(
                        fontSize: 9.5,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  // ============================================================
  // 3. Вкладка «Файлы»
  // ============================================================

  Widget _buildFilesTab(BuildContext context) {
    if (fileMessages.isEmpty) {
      return _buildEmptyState(
        context,
        iconBuilder: (color, size) => iconoir.Page(color: color, width: size, height: size),
        title: _tr(context, 'profile_files_empty_title', 'Файлов пока нет'),
        subtitle: _tr(context, 'profile_files_empty_subtitle', 'Отправленные в чате документы появятся здесь'),
      );
    }

    final colors = _resolveTabColors(context);
    final accentColor = colors.accentColor;
    final textColor = colors.textColor;
    final subColor = colors.subColor;

    final content = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (int i = 0; i < fileMessages.length; i++) ...[
          Builder(
            builder: (context) {
              final msg = fileMessages[i];
              final fileName = (msg.fileName != null && msg.fileName!.isNotEmpty)
                  ? msg.fileName!
                  : (msg.content.isNotEmpty
                      ? msg.content
                      : _tr(context, 'profile_document_default', 'Документ'));
              final dateStr = _formatDateShort(context, msg.createdAt);

              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => _downloadAndOpenFile(context, msg, fileName),
                onSecondaryTapUp: (details) {
                  HapticUtils.selection();
                  _showMessageContextMenuAtPosition(
                    context,
                    details.globalPosition,
                    msg,
                    fileName: fileName,
                  );
                },
                onLongPress: () {
                  HapticUtils.selection();
                  _showMessageItemSheet(context, msg, fileName: fileName);
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                  child: Row(
                    children: [
                      Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: accentColor.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        alignment: Alignment.center,
                        child: iconoir.Page(
                          width: 22,
                          height: 22,
                          color: accentColor,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              fileName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                                color: textColor,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              dateStr,
                              style: TextStyle(
                                fontSize: 12.5,
                                color: subColor,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      if (hasProtectedContent)
                        iconoir.Lock(
                          width: 18,
                          height: 18,
                          color: subColor,
                        )
                      else
                        iconoir.Download(
                          width: 20,
                          height: 20,
                          color: accentColor,
                        ),
                    ],
                  ),
                ),
              );
            },
          ),
          if (i < fileMessages.length - 1)
            Divider(
              height: 1,
              indent: 72,
              color: colors.dividerColor,
            ),
        ],
      ],
    );

    return content;
  }

  Future<void> _downloadAndOpenFile(BuildContext context, DbMessage msg, String fileName) async {
    HapticUtils.tap();
    if (hasProtectedContent) {
      GlassToastService().show(
        context,
        'Сохранение и пересылка запрещены в этом чате',
        icon: Icons.lock_outline_rounded,
      );
      return;
    }
    final rawUrl = msg.fileUrl ?? '';
    if (rawUrl.isEmpty) return;

    if (kIsWeb) {
      final resolved = AppConfig.resolveMediaUrl(rawUrl) ?? rawUrl;
      final uri = Uri.tryParse(resolved);
      if (uri != null) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
      }
      return;
    }

    final fileService = FileService();
    try {
      final cached = await MediaCacheManager.instance.getCachedFile(rawUrl);
      if (cached != null && await cached.exists() && await cached.length() > 0) {
        await fileService.openFile(cached.path);
        return;
      }
    } catch (_) {}

    if (!context.mounted) return;
    GlassToastService().show(
      context,
      _tr(context, 'profile_downloading_file', 'Загрузка {file}...')
          .replaceAll('{file}', fileName),
      iconWidget: iconoir.Download(
        width: 18,
        height: 18,
        color: context.theav.onSurface,
      ),
    );

    int? expectedSize;
    final rawPayload = msg.mediaPayload;
    if (rawPayload != null && rawPayload.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawPayload);
        if (decoded is Map) {
          expectedSize = (decoded['file_size'] as num?)?.toInt();
        }
      } catch (_) {}
    }

    try {
      final downloaded = await MediaCacheManager.instance.downloadMedia(
        rawUrl,
        expectedTotalSize: expectedSize,
      );
      if (downloaded != null && await downloaded.exists()) {
        await fileService.openFile(downloaded.path);
        return;
      }
    } catch (_) {}

    final resolved = AppConfig.resolveMediaUrl(rawUrl) ?? rawUrl;
    final uri = Uri.tryParse(resolved);
    if (uri != null) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  // ============================================================
  // 4. Вкладка «Ссылки»
  // ============================================================

  Widget _buildLinksTab(BuildContext context) {
    if (linkMessages.isEmpty) {
      return _buildEmptyState(
        context,
        iconBuilder: (color, size) => iconoir.Link(color: color, width: size, height: size),
        title: _tr(context, 'profile_links_empty_title', 'Ссылок пока нет'),
        subtitle: _tr(context, 'profile_links_empty_subtitle', 'Ссылки из сообщений чата будут собраны здесь'),
      );
    }

    final colors = _resolveTabColors(context);
    final accentColor = colors.accentColor;
    final textColor = colors.textColor;
    final subColor = colors.subColor;

    final content = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (int i = 0; i < linkMessages.length; i++) ...[
          Builder(
            builder: (context) {
              final msg = linkMessages[i];
              final urls = EntityParser.extractUrls(msg.content);
              final primaryUrl = urls.isNotEmpty
                  ? urls.first
                  : EntityParser.normalizeUrl(msg.content);
              final host = Uri.tryParse(primaryUrl)?.host.replaceFirst('www.', '') ?? primaryUrl;

              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () async {
                  HapticUtils.tap();
                  await LinkOpener.openUrl(context, primaryUrl);
                },
                onSecondaryTapUp: (details) {
                  HapticUtils.selection();
                  _showMessageContextMenuAtPosition(
                    context,
                    details.globalPosition,
                    msg,
                    linkUrl: primaryUrl,
                  );
                },
                onLongPress: () {
                  HapticUtils.selection();
                  _showMessageItemSheet(context, msg, linkUrl: primaryUrl);
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: accentColor.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        alignment: Alignment.center,
                        child: iconoir.Link(
                          width: 22,
                          height: 22,
                          color: accentColor,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              host,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                                color: textColor,
                              ),
                            ),
                            const SizedBox(height: 2),
                            if (msg.content.trim() != primaryUrl)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 2),
                                child: Text(
                                  msg.content.trim(),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: subColor,
                                  ),
                                ),
                              ),
                            Text(
                              primaryUrl,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12.5,
                                color: accentColor,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
          if (i < linkMessages.length - 1)
            Divider(
              height: 1,
              indent: 72,
              color: colors.dividerColor,
            ),
        ],
      ],
    );

    return content;
  }

  // ============================================================
  // 5. Вкладка «Голосовые» (+ кружочки)
  // ============================================================

  Widget _buildVoiceTab(BuildContext context) {
    if (voiceMessages.isEmpty) {
      return _buildEmptyState(
        context,
        iconBuilder: (color, size) => iconoir.Microphone(color: color, width: size, height: size),
        title: _tr(context, 'profile_voice_empty_title', 'Голосовых сообщений нет'),
        subtitle: _tr(context, 'profile_voice_empty_subtitle', 'Голосовые сообщения и видеокружочки появятся здесь'),
      );
    }

    final colors = _resolveTabColors(context);
    final accentColor = colors.accentColor;
    final textColor = colors.textColor;
    final subColor = colors.subColor;

    final content = AnimatedBuilder(
      animation: Listenable.merge([
        MediaPlaybackCoordinator(),
        VoicePlaybackService(),
      ]),
      builder: (context, _) {
        final activeId = MediaPlaybackCoordinator().activeTrack?.messageId;
        final isPlayingVoice = VoicePlaybackService().isPlaying;

        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (int i = 0; i < voiceMessages.length; i++) ...[
              Builder(
                builder: (context) {
                  final msg = voiceMessages[i];
                  final msgId = msg.serverId ?? msg.localId;
                  final isRound = msg.isRound || msg.messageType == 'round';
                  final isActive = activeId == msgId && isPlayingVoice;
                  final isChannelChat = chatType == 'channel';
                  final voiceSenderId = isChannelChat
                      ? (msg.postAuthorId?.trim() ?? '')
                      : msg.senderId.trim();
                  final canResolveSender =
                      (!isChannelChat || voiceSenderId.isNotEmpty) &&
                          ContactsService.shouldResolveUserIdentity(
                            voiceSenderId,
                            senderChatId: msg.senderChatId,
                            isAnonymousAdmin: msg.isFromAnonymousAdmin,
                          );
                  final rawSender = msg.senderName ?? '';
                  final resolvedSender = canResolveSender
                      ? ContactsService.resolvePeerName(
                          voiceSenderId,
                          rawSender,
                          senderChatId: msg.senderChatId,
                          isAnonymousAdmin: msg.isFromAnonymousAdmin,
                        )
                      : rawSender;
                  final sender = resolvedSender.isNotEmpty
                      ? resolvedSender
                      : (isRound
                          ? _tr(context, 'chat_video_note', 'Видеосообщение')
                          : _tr(context, 'chat_voice_message', 'Голосовое сообщение'));
                  final durationStr = _extractDurationText(msg) ??
                      (isRound
                          ? _tr(context, 'profile_round_video', 'Кружочек')
                          : _tr(context, 'storage_audio', 'Аудио'));
                  final dateStr = _formatDateShort(context, msg.createdAt);

                  return GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => _playVoiceOrRound(msg),
                    onSecondaryTapUp: (details) {
                      HapticUtils.selection();
                      _showMessageContextMenuAtPosition(
                        context,
                        details.globalPosition,
                        msg,
                        resolvedUrl: msg.fileUrl,
                      );
                    },
                    onLongPress: () {
                      HapticUtils.selection();
                      _showMessageItemSheet(context, msg);
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                      child: Row(
                        children: [
                          Container(
                            width: 44,
                            height: 44,
                            decoration: BoxDecoration(
                              color: hasColoredTheme
                                  ? Colors.white.withValues(alpha: 0.22)
                                  : accentColor,
                              shape: BoxShape.circle,
                            ),
                            alignment: Alignment.center,
                            child: isActive
                                ? iconoir.Pause(
                                    width: 20,
                                    height: 20,
                                    color: hasColoredTheme
                                        ? Colors.white
                                        : colors.onAccentColor,
                                  )
                                : (isRound
                                    ? iconoir.VideoCamera(
                                        width: 20,
                                        height: 20,
                                        color: hasColoredTheme
                                            ? Colors.white
                                            : colors.onAccentColor,
                                      )
                                    : iconoir.Play(
                                        width: 20,
                                        height: 20,
                                        color: hasColoredTheme
                                            ? Colors.white
                                            : colors.onAccentColor,
                                      )),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  sender,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w600,
                                    color: textColor,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  '$durationStr • $dateStr',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    color: subColor,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
              if (i < voiceMessages.length - 1)
                Divider(
                  height: 1,
                  indent: 72,
                  color: colors.dividerColor,
                ),
            ],
          ],
        );
      },
    );

    return content;
  }

  void _playVoiceOrRound(DbMessage msg) {
    HapticUtils.tap();
    final rawUrl = msg.fileUrl ?? '';
    if (rawUrl.isEmpty) return;

    final msgId = msg.serverId ?? msg.localId;
    final coordinator = MediaPlaybackCoordinator();
    if (coordinator.activeTrack?.messageId == msgId && VoicePlaybackService().isPlaying) {
      VoicePlaybackService().pauseVoice();
      return;
    }

    final isRound = msg.isRound || msg.messageType == 'round';
    final isChannelChat = chatType == 'channel';
    final voiceSenderId = isChannelChat
        ? (msg.postAuthorId?.trim() ?? '')
        : msg.senderId.trim();
    final canResolveSender = (!isChannelChat || voiceSenderId.isNotEmpty) &&
        ContactsService.shouldResolveUserIdentity(
          voiceSenderId,
          senderChatId: msg.senderChatId,
          isAnonymousAdmin: msg.isFromAnonymousAdmin,
        );
    final resolvedSenderName = canResolveSender
        ? ContactsService.resolvePeerName(
            voiceSenderId,
            msg.senderName ?? '',
            senderChatId: msg.senderChatId,
            isAnonymousAdmin: msg.isFromAnonymousAdmin,
          )
        : msg.senderName;
    coordinator.startPlayback(
      track: PlaybackTrack(
        messageId: msgId,
        chatId: msg.chatId,
        chatType: chatType,
        mediaType: isRound ? 'video_note' : 'voice',
        mediaUrl: rawUrl,
        senderId: canResolveSender ? voiceSenderId : null,
        senderName: (resolvedSenderName != null && resolvedSenderName.isNotEmpty)
            ? resolvedSenderName
            : msg.senderName,
        chatTitle: chatTitle,
      ),
    );
  }

  // ============================================================
  // Компактное контекстное меню у курсора (ПКМ) и BottomSheet
  // ============================================================

  void _showMemberContextMenuAtPosition(
    BuildContext context,
    Offset globalPosition,
    ProfileMemberItem member, {
    required bool canEditThisMember,
  }) {
    final isAdmin = member.role == 'admin';
    final actions = <_ProfileContextMenuAction>[
      _ProfileContextMenuAction(
        label: _tr(context, 'open_profile', 'Открыть профиль'),
        iconBuilder: (color, size) => iconoir.User(
          width: size,
          height: size,
          color: color,
        ),
        onTap: () => onMemberTap?.call(member),
      ),
      if (canEditThisMember && onToggleAdminRole != null)
        _ProfileContextMenuAction(
          label: isAdmin
              ? _tr(context, 'group_demote_admin', 'Снять права администратора')
              : _tr(context, 'group_promote_admin', 'Назначить администратором'),
          iconBuilder: (color, size) => iconoir.Shield(
            width: size,
            height: size,
            color: color,
          ),
          onTap: () => onToggleAdminRole!(member),
        ),
      if (canEditThisMember && onRemoveMember != null)
        _ProfileContextMenuAction(
          label: _tr(context, 'group_remove_member', 'Удалить из чата'),
          isDestructive: true,
          iconBuilder: (color, size) => iconoir.UserXmark(
            width: size,
            height: size,
            color: color,
          ),
          onTap: () => onRemoveMember!(member),
        ),
    ];

    _showCompactContextMenu(context, globalPosition, actions);
  }

  void _showMessageContextMenuAtPosition(
    BuildContext context,
    Offset globalPosition,
    DbMessage msg, {
    String? resolvedUrl,
    String? fileName,
    String? linkUrl,
  }) {
    final actions = <_ProfileContextMenuAction>[
      if (onJumpToMessage != null)
        _ProfileContextMenuAction(
          label: _tr(context, 'jump_to_message', 'Перейти к сообщению в чате'),
          iconBuilder: (color, size) => iconoir.ChatBubble(
            width: size,
            height: size,
            color: color,
          ),
          onTap: () => onJumpToMessage!(msg),
        ),
      if (!hasProtectedContent && linkUrl != null)
        _ProfileContextMenuAction(
          label: _tr(context, 'copy_link', 'Скопировать ссылку'),
          iconBuilder: (color, size) => iconoir.Copy(
            width: size,
            height: size,
            color: color,
          ),
          onTap: () {
            Clipboard.setData(ClipboardData(text: linkUrl));
            GlassToastService().show(
              context,
              _tr(context, 'copied_to_clipboard', 'Скопировано в буфер обмена'),
              iconWidget: iconoir.Copy(
                width: 18,
                height: 18,
                color: context.theav.onSurface,
              ),
            );
          },
        ),
      if (!hasProtectedContent &&
          (fileName != null || (resolvedUrl != null && resolvedUrl.isNotEmpty)))
        _ProfileContextMenuAction(
          label: _tr(context, 'download_file', 'Скачать / Открыть'),
          iconBuilder: (color, size) => iconoir.Download(
            width: size,
            height: size,
            color: color,
          ),
          onTap: () {
            _downloadAndOpenFile(
              context,
              msg,
              fileName ?? 'media_${msg.localId}',
            );
          },
        ),
    ];

    if (actions.isEmpty) return;
    _showCompactContextMenu(context, globalPosition, actions);
  }

  void _showCompactContextMenu(
    BuildContext context,
    Offset globalPosition,
    List<_ProfileContextMenuAction> actions,
  ) {
    if (actions.isEmpty) return;
    final mat = ProfileMaterialStyle.of(context, listen: false);
    const double menuWidth = 248.0;
    const double itemHeight = 42.0;
    final double menuHeight = actions.length * itemHeight + 12.0;

    showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Dismiss',
      barrierColor: Colors.transparent,
      transitionDuration: const Duration(milliseconds: 150),
      pageBuilder: (dialogCtx, animation, secondaryAnimation) {
        final screenSize = MediaQuery.of(dialogCtx).size;
        final double left = globalPosition.dx.clamp(
          12.0,
          math.max(12.0, screenSize.width - menuWidth - 12.0),
        );
        final double top = globalPosition.dy.clamp(
          12.0,
          math.max(12.0, screenSize.height - menuHeight - 12.0),
        );
        final bool alignRight =
            globalPosition.dx + menuWidth + 12.0 > screenSize.width;
        final bool alignBottom =
            globalPosition.dy + menuHeight + 12.0 > screenSize.height;

        return Stack(
          children: [
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => Navigator.of(dialogCtx).pop(),
                onSecondaryTap: () => Navigator.of(dialogCtx).pop(),
                child: const SizedBox.expand(),
              ),
            ),
            Positioned(
              left: left,
              top: top,
              width: menuWidth,
              child: ScaleTransition(
                alignment: Alignment(
                  alignRight ? 1.0 : -1.0,
                  alignBottom ? 1.0 : -1.0,
                ),
                scale: CurvedAnimation(
                  parent: animation,
                  curve: Curves.easeOutCubic,
                  reverseCurve: Curves.easeInCubic,
                ),
                child: FadeTransition(
                  opacity: CurvedAnimation(
                    parent: animation,
                    curve: Curves.easeOut,
                  ),
                  child: Material(
                    color: Colors.transparent,
                    child: Container(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(16),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(
                              alpha: mat.isDark ? 0.34 : 0.14,
                            ),
                            blurRadius: 20,
                            offset: const Offset(0, 6),
                          ),
                        ],
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(16),
                        child: mat.wrapBlur(
                          sigma: 16.0,
                          child: Container(
                            padding: const EdgeInsets.symmetric(vertical: 6),
                            decoration: BoxDecoration(
                              color: mat.panelFill,
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(
                                color: mat.borderColor,
                                width: 0.5,
                              ),
                            ),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                for (final action in actions)
                                  _CompactContextMenuRow(
                                    action: action,
                                    materialStyle: mat,
                                    onSelect: () {
                                      Navigator.of(dialogCtx).pop();
                                      action.onTap();
                                    },
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  void _showMessageItemSheet(
    BuildContext context,
    DbMessage msg, {
    String? resolvedUrl,
    String? fileName,
    String? linkUrl,
  }) {
    final bool canCopyLink = !hasProtectedContent && linkUrl != null;
    final bool canDownload =
        !hasProtectedContent && (fileName != null || resolvedUrl != null);
    if (onJumpToMessage == null && !canCopyLink && !canDownload) {
      if (hasProtectedContent) {
        GlassToastService().show(
          context,
          'Сохранение и пересылка запрещены в этом чате',
          icon: Icons.lock_outline_rounded,
        );
      }
      return;
    }
    showTheavModalSheet<void>(
      context: context,
      title: fileName ?? 'Действия',
      showCloseButton: true,
      padding: const EdgeInsets.fromLTRB(0, 10, 0, 20),
      builder: (ctx) {
        final palette = ctx.theav;
        return TheavInsetGroup(
          children: [
            if (onJumpToMessage != null)
              TheavListRow(
                leading: iconoir.ChatBubble(
                  width: 20,
                  height: 20,
                  color: palette.primary,
                ),
                title: _tr(context, 'jump_to_message', 'Перейти к сообщению в чате'),
                onTap: () {
                  Navigator.pop(ctx);
                  onJumpToMessage!(msg);
                },
              ),
            if (canCopyLink)
              TheavListRow(
                leading: iconoir.Copy(
                  width: 20,
                  height: 20,
                  color: palette.primary,
                ),
                title: _tr(context, 'copy_link', 'Скопировать ссылку'),
                onTap: () {
                  Navigator.pop(ctx);
                  Clipboard.setData(ClipboardData(text: linkUrl));
                  GlassToastService().show(
                    context,
                    _tr(context, 'copied_to_clipboard', 'Скопировано в буфер обмена'),
                    iconWidget: iconoir.Copy(
                      width: 18,
                      height: 18,
                      color: palette.onSurface,
                    ),
                  );
                },
              ),
            if (canDownload)
              TheavListRow(
                leading: iconoir.Download(
                  width: 20,
                  height: 20,
                  color: palette.primary,
                ),
                title: _tr(context, 'download_file', 'Скачать / Открыть'),
                onTap: () {
                  Navigator.pop(ctx);
                  _downloadAndOpenFile(
                    context,
                    msg,
                    fileName ?? 'media_${msg.localId}',
                  );
                },
              ),
          ],
        );
      },
    );
  }

  // ============================================================
  // Empty State разделов (без карточных обёрток)
  // ============================================================

  Widget _buildEmptyState(
    BuildContext context, {
    required Widget Function(Color color, double size) iconBuilder,
    required String title,
    required String subtitle,
  }) {
    final colors = _resolveTabColors(context);
    final textColor = colors.textColor;
    final subColor = colors.subColor;
    final accentColor = colors.accentColor;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 36),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(
              color: accentColor.withValues(alpha: 0.14),
              shape: BoxShape.circle,
            ),
            alignment: Alignment.center,
            child: iconBuilder(accentColor, 26),
          ),
          const SizedBox(height: 14),
          Text(
            title,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w600,
              color: textColor,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            subtitle,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13.5,
              color: subColor,
              height: 1.35,
            ),
          ),
        ],
      ),
    );
  }

  String? _extractDurationText(DbMessage msg) {
    if (msg.mediaPayload == null || msg.mediaPayload!.isEmpty) return null;
    try {
      final map = jsonDecode(msg.mediaPayload!);
      if (map is Map) {
        final durSec = int.tryParse((map['duration'] ?? '').toString());
        if (durSec != null && durSec >= 0) {
          final mins = durSec ~/ 60;
          final secs = (durSec % 60).toString().padLeft(2, '0');
          return '$mins:$secs';
        }
      }
    } catch (_) {}
    return null;
  }

  String _formatDateShort(BuildContext context, String iso) {
    final dt = DateTime.tryParse(iso)?.toLocal();
    if (dt == null) return '';
    final d = dt.day.toString().padLeft(2, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final y = dt.year;
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    return _tr(context, 'profile_date_at_time', '{date} в {time}')
        .replaceAll('{date}', '$d.$m.$y')
        .replaceAll('{time}', '$hh:$mm');
  }
}

class _ProfileContextMenuAction {
  final String label;
  final bool isDestructive;
  final Widget Function(Color color, double size) iconBuilder;
  final VoidCallback onTap;

  const _ProfileContextMenuAction({
    required this.label,
    required this.iconBuilder,
    required this.onTap,
    this.isDestructive = false,
  });
}

class _CompactContextMenuRow extends StatefulWidget {
  final _ProfileContextMenuAction action;
  final ProfileMaterialStyle materialStyle;
  final VoidCallback onSelect;

  const _CompactContextMenuRow({
    required this.action,
    required this.materialStyle,
    required this.onSelect,
  });

  @override
  State<_CompactContextMenuRow> createState() => _CompactContextMenuRowState();
}

class _CompactContextMenuRowState extends State<_CompactContextMenuRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final mat = widget.materialStyle;
    final itemColor =
        widget.action.isDestructive ? mat.destructive : mat.foreground;
    final hoverBg =
        mat.primary.withValues(alpha: mat.isDark ? 0.14 : 0.08);

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          HapticUtils.tap();
          widget.onSelect();
        },
        child: Container(
          height: 42.0,
          margin: const EdgeInsets.symmetric(horizontal: 6),
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: _hovered ? hoverBg : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            children: [
              widget.action.iconBuilder(itemColor, 19.0),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  widget.action.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w500,
                    color: itemColor,
                    letterSpacing: -0.15,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
