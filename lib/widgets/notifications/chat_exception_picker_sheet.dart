import 'package:flutter/material.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;

import '../../l10n/app_localizations.dart';
import '../../services/contacts_service.dart';
import '../../services/database/app_database.dart';
import '../../utils/image_utils.dart';
import '../design_system/theav_design_system.dart';
import '../user/avatar_with_status.dart';

/// Selected chat target returned by [showChatExceptionPickerSheet].
class PickedExceptionChat {
  final String chatId;
  final String title;
  final String chatType;

  const PickedExceptionChat({
    required this.chatId,
    required this.title,
    required this.chatType,
  });

  bool get isGroup => chatType != 'private';
  bool get isChannel => chatType == 'channel';
}

/// Modal sheet letting users pick an existing chat to add a per-chat
/// notification exception (filtered optionally by [allowedChatTypes]).
Future<PickedExceptionChat?> showChatExceptionPickerSheet(
  BuildContext context, {
  required String title,
  Set<String>? allowedChatTypes,
  Set<String> excludeChatIds = const {},
}) {
  return showTheavModalSheet<PickedExceptionChat>(
    context: context,
    title: title,
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 18),
    builder: (_) => _ChatExceptionPickerBody(
      allowedChatTypes: allowedChatTypes,
      excludeChatIds: excludeChatIds,
    ),
  );
}

class _ChatExceptionPickerBody extends StatefulWidget {
  final Set<String>? allowedChatTypes;
  final Set<String> excludeChatIds;

  const _ChatExceptionPickerBody({
    this.allowedChatTypes,
    required this.excludeChatIds,
  });

  @override
  State<_ChatExceptionPickerBody> createState() =>
      _ChatExceptionPickerBodyState();
}

class _ChatExceptionPickerBodyState extends State<_ChatExceptionPickerBody> {
  final _searchCtrl = TextEditingController();
  bool _loading = true;
  String _query = '';
  List<DbChat> _chats = const [];

  @override
  void initState() {
    super.initState();
    ContactsService.revisionNotifier.addListener(_onContactsChanged);
    _loadChats();
  }

  void _onContactsChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    ContactsService.revisionNotifier.removeListener(_onContactsChanged);
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadChats() async {
    try {
      final all = await AppDatabase().getChats();
      if (!mounted) return;
      final allowed = widget.allowedChatTypes;
      final filtered = all.where((c) {
        if (c.chatType == 'system' || c.chatType == 'saved') return false;
        if (widget.excludeChatIds.contains(c.chatId)) return false;
        if (allowed != null && !allowed.contains(c.chatType)) return false;
        return true;
      }).toList();
      setState(() {
        _chats = filtered;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loading = false);
    }
  }

  String _resolvedTitle(DbChat chat) {
    final isPrivate = chat.chatType == 'private';
    final canResolve = isPrivate &&
        !chat.isBot &&
        ContactsService.shouldResolveUserIdentity(chat.otherUserId);
    return canResolve
        ? ContactsService.resolvePeerName(
            chat.otherUserId,
            chat.name,
            isBot: chat.isBot,
          )
        : chat.name;
  }

  String? _resolvedAvatar(DbChat chat) {
    final isPrivate = chat.chatType == 'private';
    final canResolve = isPrivate &&
        !chat.isBot &&
        ContactsService.shouldResolveUserIdentity(chat.otherUserId);
    return canResolve
        ? ContactsService.resolvePeerAvatarUrl(
            chat.otherUserId,
            chat.avatarUrl,
            isBot: chat.isBot,
          )
        : chat.avatarUrl;
  }

  String _typeSubtitle(AppLocalizations l10n, String chatType) {
    switch (chatType) {
      case 'private':
        return l10n.translate('notifications_private_chats');
      case 'channel':
        return l10n.translate('notifications_channels');
      default:
        return l10n.translate('notifications_group_chats');
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.theav;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final q = _query.trim().toLowerCase();
    final visible = q.isEmpty
        ? _chats
        : _chats.where((c) {
            final title = _resolvedTitle(c).toLowerCase();
            final handle = (c.username ?? '').toLowerCase();
            return title.contains(q) || handle.contains(q);
          }).toList();

    return SizedBox(
      height: 440,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TheavInsetGroup(
            margin: EdgeInsets.zero,
            showBorder: false,
            showShadow: false,
            children: [
              TheavInlineTextField(
                controller: _searchCtrl,
                placeholder: l10n.translate('notif_picker_search_hint'),
                prefix: iconoir.Search(
                  width: 18,
                  height: 18,
                  color: palette.subtext,
                ),
                suffix: _query.isNotEmpty
                    ? GestureDetector(
                        onTap: () {
                          _searchCtrl.clear();
                          setState(() => _query = '');
                        },
                        child: iconoir.Xmark(
                          width: 18,
                          height: 18,
                          color: palette.subtext,
                        ),
                      )
                    : null,
                onChanged: (v) => setState(() => _query = v),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Expanded(
            child: TheavSkeleton(
              loading: _loading,
              skipInitialDelay: true,
              skeleton: const SingleChildScrollView(
                physics: NeverScrollableScrollPhysics(),
                child: TheavUserListSkeleton(
                  itemCount: 6,
                  inInsetGroup: false,
                ),
              ),
              child: visible.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 24),
                        child: Text(
                          l10n.translate('notif_picker_empty'),
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: palette.subtext,
                            fontSize: 14,
                            height: 1.35,
                          ),
                        ),
                      ),
                    )
                  : ListView.builder(
                      itemCount: visible.length,
                      itemBuilder: (ctx, i) {
                        final c = visible[i];
                        final title = _resolvedTitle(c);
                        final avatarUrl = _resolvedAvatar(c);
                        final isPrivate = c.chatType == 'private';
                        final avatarProvider = !isPrivate
                            ? avatarImageProvider(avatarUrl)
                            : null;

                        final Widget leading = isPrivate
                            ? AvatarWithStatus(
                                userId: c.otherUserId,
                                avatarUrl: avatarUrl,
                                name: title,
                                radius: 19,
                                isOnline: false,
                                resolveContactOverride: !c.isBot,
                              )
                            : CircleAvatar(
                                radius: 19,
                                backgroundColor: palette.primary
                                    .withValues(alpha: isDark ? 0.2 : 0.13),
                                backgroundImage: avatarProvider,
                                onBackgroundImageError: avatarProvider != null
                                    ? (_, __) {}
                                    : null,
                                child: avatarProvider == null
                                    ? Text(
                                        title.trim().isNotEmpty
                                            ? title
                                                .trim()
                                                .characters
                                                .first
                                                .toUpperCase()
                                            : '?',
                                        style: TextStyle(
                                          color: palette.primary,
                                          fontWeight: FontWeight.w600,
                                          fontSize: 15,
                                        ),
                                      )
                                    : null,
                              );

                        return TheavListRow(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 9,
                          ),
                          leading: leading,
                          title: title,
                          subtitle: widget.allowedChatTypes == null
                              ? _typeSubtitle(l10n, c.chatType)
                              : (c.username != null && c.username!.isNotEmpty
                                  ? '@${c.username}'
                                  : null),
                          showChevron: true,
                          onTap: () {
                            Navigator.of(context).pop(
                              PickedExceptionChat(
                                chatId: c.chatId,
                                title: title,
                                chatType: c.chatType,
                              ),
                            );
                          },
                        );
                      },
                    ),
            ),
          ),
        ],
      ),
    );
  }
}
