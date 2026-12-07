import 'package:flutter/material.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;
import 'package:provider/provider.dart';

import '../../l10n/app_localizations.dart';
import '../../services/contacts_service.dart';
import '../../services/database/app_database.dart';
import '../../services/glass_toast_service.dart';
import '../../services/notification_settings_provider.dart';
import '../../services/settings_service.dart';
import '../../utils/haptic_utils.dart';
import '../../utils/swipe_back_route.dart';
import '../../widgets/design_system/theav_design_system.dart';
import '../../widgets/notifications/chat_exception_picker_sheet.dart';
import '../../widgets/notifications/notification_exception_tile.dart';
import '../../widgets/privacy/privacy_visual_tokens.dart';
import '../../widgets/settings/settings_floating_header.dart';
import 'chat_notification_settings_screen.dart';

class NotificationExceptionsScreen extends StatefulWidget {
  const NotificationExceptionsScreen({super.key});

  @override
  State<NotificationExceptionsScreen> createState() =>
      _NotificationExceptionsScreenState();
}

class _NotificationExceptionsScreenState
    extends State<NotificationExceptionsScreen> {
  final _searchCtrl = TextEditingController();
  String _query = '';
  Map<String, DbChat> _dbChatsById = const {};
  bool _initialLoadPending = false;

  @override
  void initState() {
    super.initState();
    ContactsService.revisionNotifier.addListener(_onContactsRevisionChanged);
    final provider = context.read<NotificationSettingsProvider>();
    _initialLoadPending = !provider.hasLoadedExceptions;
    _loadDbChats();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      context
          .read<NotificationSettingsProvider>()
          .loadExceptionsFromServer()
          .whenComplete(() {
        if (mounted && _initialLoadPending) {
          setState(() => _initialLoadPending = false);
        }
      });
    });
  }

  void _onContactsRevisionChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _loadDbChats() async {
    try {
      final chats = await AppDatabase().getChats();
      if (!mounted) return;
      setState(() {
        _dbChatsById = {for (final c in chats) c.chatId: c};
      });
    } catch (_) {}
  }

  @override
  void dispose() {
    ContactsService.revisionNotifier.removeListener(_onContactsRevisionChanged);
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _addException() async {
    final l10n = context.l10n;
    final provider = context.read<NotificationSettingsProvider>();
    final picked = await showChatExceptionPickerSheet(
      context,
      title: l10n.translate('notif_add_exception'),
      excludeChatIds:
          provider.exceptions.map((e) => e.settings.chatId).toSet(),
    );
    if (picked == null || !mounted) return;
    await Navigator.of(context).push(
      SwipeBackPageRoute(
        builder: (_) => ChatNotificationSettingsScreen(
          chatId: picked.chatId,
          chatName: picked.title,
          isGroup: picked.isGroup,
          isChannel: picked.isChannel,
        ),
      ),
    );
  }

  Future<void> _showClearAllDialog(
    NotificationSettingsProvider provider,
  ) async {
    final l10n = context.l10n;
    HapticUtils.tap();
    final confirmed = await showTheavDialog<bool>(
      context: context,
      title: l10n.translate('notifications_reset_all'),
      message: l10n.translate('notifications_reset_confirm'),
      actions: [
        TheavDialogAction<bool>(
          label: l10n.translate('common_cancel'),
          result: false,
        ),
        TheavDialogAction<bool>(
          label: l10n.translate('notifications_reset_button'),
          result: true,
          isDestructive: true,
        ),
      ],
    );
    if (confirmed != true || !mounted) return;
    await provider.resetAllChatSettings();
    if (!mounted) return;
    GlassToastService().show(
      context,
      l10n.translate('notifications_reset_done'),
      iconWidget: iconoir.Check(
        width: 16,
        height: 16,
        color:
            PrivacyPastelPalette.resolve(context, PrivacyTone.mint).foreground,
      ),
    );
  }

  void _openChatSettings(ChatNotificationException ex) {
    final peer = ResolvedExceptionPeer.resolve(
      ex,
      dbChat: _dbChatsById[ex.settings.chatId],
    );
    Navigator.of(context).push(
      SwipeBackPageRoute(
        builder: (_) => ChatNotificationSettingsScreen(
          chatId: ex.settings.chatId,
          chatName: peer.title,
          isGroup: ex.chatType != 'private',
          isChannel: ex.chatType == 'channel',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.theav;
    final headerFg = SettingsFloatingHeader.foregroundColorOf(context);
    final topClearance = SettingsFloatingHeader.topClearanceOf(context) + 4;

    return SettingsFloatingScaffold(
      title: l10n.translate('notif_exceptions_short'),
      actions: [
        SettingsHeaderAction(
          icon: iconoir.Plus(width: 22, height: 22, color: headerFg),
          onTap: _addException,
          tooltip: l10n.translate('notif_add_exception'),
        ),
      ],
      body: Consumer<NotificationSettingsProvider>(
        builder: (context, provider, _) {
          final showSkeleton = !provider.hasLoadedExceptions &&
              (provider.isLoadingExceptions || _initialLoadPending);
          final allExceptions = provider.exceptions;

          final Widget content;
          if (allExceptions.isEmpty) {
            content = Center(
              child: Padding(
                padding: EdgeInsets.only(
                  top: topClearance,
                  left: 28,
                  right: 28,
                  bottom: 32,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    iconoir.FilterList(
                      width: 52,
                      height: 52,
                      color: palette.subtext.withValues(alpha: 0.65),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      l10n.translate('notif_exceptions_empty_title'),
                      style: TextStyle(
                        color: palette.onSurface,
                        fontSize: 17,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      l10n.translate('notif_exceptions_empty_hint'),
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: palette.subtext,
                        fontSize: 13.5,
                        height: 1.4,
                      ),
                    ),
                    const SizedBox(height: 22),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 260),
                      child: PrivacyActionButton(
                        label: l10n.translate('notif_add_exception'),
                        tonal: true,
                        tone: PrivacyTone.primary,
                        onPressed: _addException,
                      ),
                    ),
                  ],
                ),
              ),
            );
          } else {
            final q = _query.trim().toLowerCase();
            final filtered = q.isEmpty
                ? allExceptions
                : allExceptions.where((ex) {
                    final peer = ResolvedExceptionPeer.resolve(
                      ex,
                      dbChat: _dbChatsById[ex.settings.chatId],
                    );
                    return peer.title.toLowerCase().contains(q);
                  }).toList();

            final privateList =
                filtered.where((e) => e.chatType == 'private').toList();
            final groupList = filtered
                .where((e) => e.chatType == 'group' || e.chatType == 'supergroup')
                .toList();
            final channelList =
                filtered.where((e) => e.chatType == 'channel').toList();

            content = ListView(
              physics: TheavScrollBehavior.settingsPhysicsOf(context),
              padding: EdgeInsets.only(top: topClearance, bottom: 32),
              children: [
                if (allExceptions.length > 5)
                  TheavInsetGroup(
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
                TheavInsetGroup(
                  children: [
                    TheavListRow(
                      leading:
                          const PrivacyIconBadge(icon: iconoir.PlusCircle()),
                      title: l10n.translate('notif_add_exception'),
                      showChevron: true,
                      onTap: _addException,
                    ),
                  ],
                ),
                if (privateList.isNotEmpty)
                  TheavInsetGroup(
                    header:
                        '${l10n.translate('notifications_private_chats')} (${privateList.length})',
                    dividerIndent: 68,
                    children: [
                      for (final ex in privateList)
                        NotificationExceptionTile(
                          exception: ex,
                          dbChat: _dbChatsById[ex.settings.chatId],
                          onRemove: () =>
                              provider.removeChatSettings(ex.settings.chatId),
                          onTap: () => _openChatSettings(ex),
                        ),
                    ],
                  ),
                if (groupList.isNotEmpty)
                  TheavInsetGroup(
                    header:
                        '${l10n.translate('notifications_group_chats')} (${groupList.length})',
                    dividerIndent: 68,
                    children: [
                      for (final ex in groupList)
                        NotificationExceptionTile(
                          exception: ex,
                          dbChat: _dbChatsById[ex.settings.chatId],
                          onRemove: () =>
                              provider.removeChatSettings(ex.settings.chatId),
                          onTap: () => _openChatSettings(ex),
                        ),
                    ],
                  ),
                if (channelList.isNotEmpty)
                  TheavInsetGroup(
                    header:
                        '${l10n.translate('notifications_channels')} (${channelList.length})',
                    dividerIndent: 68,
                    children: [
                      for (final ex in channelList)
                        NotificationExceptionTile(
                          exception: ex,
                          dbChat: _dbChatsById[ex.settings.chatId],
                          onRemove: () =>
                              provider.removeChatSettings(ex.settings.chatId),
                          onTap: () => _openChatSettings(ex),
                        ),
                    ],
                  ),
                TheavInsetGroup(
                  children: [
                    TheavListRow(
                      leading: const PrivacyIconBadge(
                        icon: iconoir.Undo(),
                        isDestructive: true,
                      ),
                      title: l10n.translate('notifications_reset_all'),
                      subtitle: l10n.translate('notifications_reset_all_desc'),
                      isDestructive: true,
                      onTap: () => _showClearAllDialog(provider),
                    ),
                  ],
                ),
              ],
            );
          }

          if (showSkeleton) {
            return ListView(
              physics: TheavScrollBehavior.settingsPhysicsOf(context),
              padding: EdgeInsets.only(top: topClearance, bottom: 32),
              children: [
                TheavInsetGroup(
                  children: [
                    TheavListRow(
                      leading:
                          const PrivacyIconBadge(icon: iconoir.PlusCircle()),
                      title: l10n.translate('notif_add_exception'),
                      showChevron: true,
                      onTap: _addException,
                    ),
                  ],
                ),
                const TheavSkeleton(
                  loading: true,
                  showDelay: Duration.zero,
                  skeleton: TheavSettingsGroupSkeleton(
                    itemCount: 5,
                    headerWidth: 112,
                    leadingStyle: SkeletonLeadingStyle.circle,
                    leadingSize: 38,
                    showSubtitle: true,
                    showTrailingValue: false,
                  ),
                  child: SizedBox.shrink(),
                ),
              ],
            );
          }

          return content;
        },
      ),
    );
  }
}
