import 'package:flutter/material.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;
import 'package:provider/provider.dart';

import '../../l10n/app_localizations.dart';
import '../../services/contacts_service.dart';
import '../../services/glass_toast_service.dart';
import '../../services/privacy_settings_provider.dart';
import '../../services/settings_service.dart';
import '../../utils/swipe_back_route.dart';
import '../../widgets/design_system/theav_design_system.dart';
import '../../widgets/privacy/privacy_state_emblem.dart';
import '../../widgets/privacy/privacy_visual_tokens.dart';
import '../../widgets/settings/settings_floating_header.dart';
import '../../widgets/settings/user_search_picker_dialog.dart';
import '../../widgets/user/avatar_with_status.dart';
import '../chat/user_profile_screen.dart';

/// Blocked users management screen with non-flashing load state,
/// multi-select blocking, inline filtering, profile navigation, and
/// unified Theaver dialogs/toasts.
class BlockedUsersScreen extends StatefulWidget {
  const BlockedUsersScreen({super.key});

  @override
  State<BlockedUsersScreen> createState() => _BlockedUsersScreenState();
}

class _BlockedUsersScreenState extends State<BlockedUsersScreen> {
  final _searchCtrl = TextEditingController();
  String _query = '';
  bool _initialLoadPending = false;

  @override
  void initState() {
    super.initState();
    _initialLoadPending = !context.read<PrivacySettingsProvider>().hasLoadedBlocked;
    ContactsService.revisionNotifier.addListener(_onContactsRevisionChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      context.read<PrivacySettingsProvider>().loadBlockedUsers().whenComplete(() {
        if (mounted && _initialLoadPending) {
          setState(() => _initialLoadPending = false);
        }
      });
    });
  }

  void _onContactsRevisionChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    ContactsService.revisionNotifier.removeListener(_onContactsRevisionChanged);
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _addBlockedUsers() async {
    final l10n = context.l10n;
    final provider = context.read<PrivacySettingsProvider>();
    final exclude = provider.blockedUsers.map((u) => u.userId).toSet();
    final picked = await showMultiUserSearchPickerSheet(
      context,
      title: l10n.translate('blocked_add_user'),
      confirmLabelTemplate: l10n.translate('blocked_add_count_button'),
      excludeUserIds: exclude,
    );
    if (picked == null || picked.isEmpty || !mounted) return;
    final count =
        await provider.blockUsersBatch(picked.map((u) => u.id).toList());
    if (!mounted) return;
    if (count > 0) {
      GlassToastService().show(
        context,
        l10n
            .translate('blocked_users_added_toast')
            .replaceAll('{count}', '$count'),
        iconWidget: iconoir.Check(
          width: 16,
          height: 16,
          color: PrivacyPastelPalette.resolve(context, PrivacyTone.mint)
              .foreground,
        ),
      );
    } else {
      GlassToastService().showError(context, l10n.translate('common_error'));
    }
  }

  Future<void> _confirmUnblock(BlockedUser user, String resolvedName) async {
    final l10n = context.l10n;
    final confirmed = await showTheavDialog<bool>(
      context: context,
      title: l10n.translate('blocked_unblock_confirm_title'),
      message: l10n
          .translate('blocked_unblock_confirm_msg')
          .replaceAll('{name}', resolvedName),
      actions: [
        TheavDialogAction<bool>(
          label: l10n.translate('common_cancel'),
          result: false,
        ),
        TheavDialogAction<bool>(
          label: l10n.translate('blocked_unblock'),
          result: true,
          isPrimary: true,
        ),
      ],
    );
    if (confirmed != true || !mounted) return;
    final ok = await context
        .read<PrivacySettingsProvider>()
        .unblockUser(user.userId);
    if (!mounted) return;
    if (!ok) {
      GlassToastService().showError(context, l10n.translate('common_error'));
    } else {
      GlassToastService().show(
        context,
        l10n
            .translate('blocked_unblocked_toast')
            .replaceAll('{name}', resolvedName),
      );
    }
  }

  void _openProfile(BlockedUser user, String resolvedName, String? avatarUrl) {
    Navigator.of(context).push(
      SwipeBackPageRoute(
        builder: (_) => UserProfileScreen(
          userId: user.userId,
          initialName: resolvedName,
          initialAvatarUrl: avatarUrl,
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
      title: l10n.translate('security_blocked_users'),
      actions: [
        SettingsHeaderAction(
          icon: iconoir.UserPlus(width: 21, height: 21, color: headerFg),
          onTap: _addBlockedUsers,
          tooltip: l10n.translate('blocked_add_user'),
        ),
      ],
      body: Consumer<PrivacySettingsProvider>(
        builder: (context, provider, _) {
          final showSkeleton = !provider.hasLoadedBlocked &&
              (provider.isLoadingBlocked || _initialLoadPending);
          final allBlocked = provider.blockedUsers;

          final Widget content;
          if (allBlocked.isEmpty) {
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
                    const PrivacyStateEmblem(
                      kind: PrivacyEmblemKind.blockedEmpty,
                      progress: 1.0,
                      size: 88,
                    ),
                    const SizedBox(height: 18),
                    Text(
                      l10n.translate('blocked_empty'),
                      style: TextStyle(
                        color: palette.onSurface,
                        fontSize: 17,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      l10n.translate('blocked_empty_desc'),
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
                        label: l10n.translate('blocked_add_user'),
                        tonal: true,
                        tone: PrivacyTone.rose,
                        onPressed: _addBlockedUsers,
                      ),
                    ),
                  ],
                ),
              ),
            );
          } else {
            final q = _query.trim().toLowerCase();
            final filtered = q.isEmpty
                ? allBlocked
                : allBlocked.where((u) {
                    final name = ContactsService.resolvePeerName(
                      u.userId,
                      u.displayName.isNotEmpty ? u.displayName : u.username,
                    ).toLowerCase();
                    return name.contains(q) ||
                        u.username.toLowerCase().contains(q);
                  }).toList();

            content = ListView(
              padding: EdgeInsets.only(
                top: topClearance,
                bottom: 32,
              ),
              children: [
                if (allBlocked.length > 5)
                  TheavInsetGroup(
                    showBorder: false,
                    showShadow: false,
                    children: [
                      TheavInlineTextField(
                        controller: _searchCtrl,
                        placeholder: l10n.translate('privacy_search_user_hint'),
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
                  header:
                      '${l10n.translate('security_blocked_users')} (${filtered.length})',
                  footer: l10n.translate('blocked_list_footer'),
                  children: [
                    TheavListRow(
                      leading: const PrivacyIconBadge(
                        icon: iconoir.UserPlus(),
                        tone: PrivacyTone.rose,
                      ),
                      title: l10n.translate('blocked_add_user'),
                      showChevron: true,
                      onTap: _addBlockedUsers,
                    ),
                    for (final user in filtered) _buildBlockedRow(context, user),
                  ],
                ),
              ],
            );
          }

          if (showSkeleton) {
            return ListView(
              padding: EdgeInsets.only(top: topClearance, bottom: 32),
              children: [
                TheavInsetGroup(
                  children: [
                    TheavListRow(
                      leading: const PrivacyIconBadge(
                        icon: iconoir.UserPlus(),
                        tone: PrivacyTone.rose,
                      ),
                      title: l10n.translate('blocked_add_user'),
                      showChevron: true,
                      onTap: _addBlockedUsers,
                    ),
                  ],
                ),
                const TheavSkeleton(
                  loading: true,
                  showDelay: Duration.zero,
                  skeleton: TheavSettingsGroupSkeleton(
                    itemCount: 5,
                    headerWidth: 120,
                    leadingStyle: SkeletonLeadingStyle.circle,
                    leadingSize: 38,
                    showSubtitle: true,
                    showTrailingValue: true,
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

  Widget _buildBlockedRow(BuildContext context, BlockedUser user) {
    final l10n = context.l10n;
    final rose = PrivacyPastelPalette.resolve(context, PrivacyTone.rose);
    final resolvedName = ContactsService.resolvePeerName(
      user.userId,
      user.displayName.isNotEmpty ? user.displayName : user.username,
    );
    final avatarUrl = ContactsService.resolvePeerAvatarUrl(
      user.userId,
      user.avatarUrl,
    );

    return TheavListRow(
      leading: AvatarWithStatus(
        name: resolvedName,
        avatarUrl: avatarUrl,
        isOnline: false,
        radius: 19,
      ),
      title: resolvedName,
      subtitle: user.username.isNotEmpty ? '@${user.username}' : null,
      trailing: Material(
        color: rose.surface,
        borderRadius: BorderRadius.circular(999),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => _confirmUnblock(user, resolvedName),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
            child: Text(
              l10n.translate('blocked_unblock'),
              style: TextStyle(
                color: rose.foreground,
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
      ),
      onTap: () => _openProfile(user, resolvedName, avatarUrl),
    );
  }
}
