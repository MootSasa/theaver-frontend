import 'package:flutter/material.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;
import 'package:provider/provider.dart';

import '../../l10n/app_localizations.dart';
import '../../services/account_manager.dart';
import '../../services/contacts_service.dart';
import '../../services/glass_toast_service.dart';
import '../../services/privacy_settings_provider.dart';
import '../../services/profile_instant_cache.dart';
import '../../services/settings_service.dart';
import '../../widgets/design_system/theav_design_system.dart';
import '../../widgets/privacy/privacy_live_preview_card.dart';
import '../../widgets/privacy/privacy_visual_tokens.dart';
import '../../widgets/settings/settings_floating_header.dart';
import '../../widgets/settings/user_search_picker_dialog.dart';
import '../../widgets/user/avatar_with_status.dart';

/// Detail editor for an individual privacy rule: live interactive preview,
/// 2- or 3-tier visibility selector, optional phone discovery control, and
/// context-aware multi-select exception lists.
class PrivacyDetailScreen extends StatefulWidget {
  final String title;
  final String field;
  final String? _explicitRuleType;

  /// Rules like `messages` only support Everybody / Contacts.
  final bool allowNobody;

  const PrivacyDetailScreen({
    super.key,
    required this.title,
    required this.field,
    String? ruleType,
    this.allowNobody = true,
  }) : _explicitRuleType = ruleType;

  String get ruleType => _explicitRuleType ?? canonicalRuleType(field);

  static String canonicalRuleType(String field) {
    switch (field) {
      case 'last_seen_visibility':
        return 'last_seen';
      case 'profile_photo_visibility':
        return 'profile_photo';
      case 'phone_number_visibility':
        return 'phone_number';
      case 'phone_call_privacy':
      case 'call_privacy':
        return 'call';
      case 'groups_channels_privacy':
        return 'groups_channels';
      case 'bio_visibility':
        return 'bio';
      case 'birthday_visibility':
        return 'birthday';
      case 'forwarded_messages':
        return 'forwarded_messages';
      case 'voice_messages_privacy':
        return 'voice_messages';
      case 'messages_privacy':
        return 'messages';
      default:
        return field;
    }
  }

  @override
  State<PrivacyDetailScreen> createState() => _PrivacyDetailScreenState();
}

class _PrivacyDetailScreenState extends State<PrivacyDetailScreen> {
  @override
  void initState() {
    super.initState();
    ContactsService.revisionNotifier.addListener(_onContactsRevisionChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      context.read<PrivacySettingsProvider>().loadExceptions(widget.ruleType);
      _refreshSelfProfileIfNeeded();
    });
  }

  void _refreshSelfProfileIfNeeded() {
    final acc = AccountManager().currentAccount;
    if (acc == null) return;
    final snap = ProfileInstantCache.instance.getSelfSnapshotSync();
    final needsRefresh = switch (widget.ruleType) {
      'bio' => (acc.bio == null || acc.bio!.trim().isEmpty) &&
          (snap?.bio == null || snap!.bio!.trim().isEmpty),
      'birthday' => acc.birthday == null && snap?.birthday == null,
      'phone_number' => (acc.phone == null || acc.phone!.trim().isEmpty) &&
          (snap == null || snap.phone.trim().isEmpty),
      _ => false,
    };
    if (needsRefresh) {
      ProfileInstantCache.instance.warmupSelf().then((_) {
        if (mounted) setState(() {});
      });
    }
  }

  void _onContactsRevisionChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    ContactsService.revisionNotifier.removeListener(_onContactsRevisionChanged);
    super.dispose();
  }

  PrivacyVisibility _currentValue(PrivacySettings p) {
    switch (widget.field) {
      case 'last_seen_visibility':
        return p.lastSeenVisibility;
      case 'profile_photo_visibility':
        return p.profilePhotoVisibility;
      case 'phone_number_visibility':
        return p.phoneNumberVisibility;
      case 'phone_call_privacy':
      case 'call_privacy':
        return p.callPrivacy;
      case 'groups_channels_privacy':
        return p.groupsChannelsPrivacy;
      case 'bio_visibility':
        return p.bioVisibility;
      case 'birthday_visibility':
        return p.birthdayVisibility;
      case 'forwarded_messages':
        return p.forwardedMessages;
      case 'voice_messages_privacy':
        return p.voiceMessagesPrivacy;
      case 'messages_privacy':
        return p.messagesPrivacy;
      default:
        return PrivacyVisibility.everybody;
    }
  }

  String _sectionHeader(AppLocalizations l10n) {
    switch (widget.ruleType) {
      case 'forwarded_messages':
        return l10n.translate('privacy_header_forwarded');
      case 'call':
        return l10n.translate('privacy_header_calls');
      case 'voice_messages':
        return l10n.translate('privacy_header_voice');
      case 'messages':
        return l10n.translate('privacy_header_messages');
      case 'groups_channels':
        return l10n.translate('privacy_header_groups');
      default:
        return l10n.translate('privacy_who_can_see');
    }
  }

  String? _ruleFooter(AppLocalizations l10n, PrivacyVisibility current) {
    switch (widget.ruleType) {
      case 'last_seen':
        return current == PrivacyVisibility.everybody
            ? l10n.translate('privacy_footer_last_seen_everybody')
            : l10n.translate('privacy_footer_last_seen_restricted');
      case 'forwarded_messages':
        return current == PrivacyVisibility.nobody
            ? l10n.translate('privacy_footer_forwarded_nobody')
            : l10n.translate('privacy_footer_forwarded_general');
      case 'phone_number':
        return current == PrivacyVisibility.nobody
            ? l10n.translate('privacy_footer_phone_nobody')
            : null;
      case 'call':
        return l10n.translate('privacy_footer_calls');
      case 'groups_channels':
        return l10n.translate('privacy_footer_groups');
      case 'messages':
        return l10n.translate('privacy_footer_messages');
      default:
        return null;
    }
  }

  Future<void> _setVisibility(PrivacyVisibility value) async {
    final l10n = context.l10n;
    final provider = context.read<PrivacySettingsProvider>();
    if (_currentValue(provider.privacy) == value) return;
    final ok = await provider.updatePrivacyField(widget.field, value);
    if (!mounted) return;
    if (!ok) {
      GlassToastService().showError(context, l10n.translate('common_error'));
    }
  }

  Future<void> _setPhoneDiscovery(PrivacyVisibility value) async {
    final l10n = context.l10n;
    final provider = context.read<PrivacySettingsProvider>();
    if (provider.privacy.phoneDiscovery == value) return;
    final ok = await provider.updatePrivacyField('phone_discovery', value);
    if (!mounted) return;
    if (!ok) {
      GlassToastService().showError(context, l10n.translate('common_error'));
    }
  }

  Future<void> _addExceptions(String exceptionType) async {
    final l10n = context.l10n;
    final provider = context.read<PrivacySettingsProvider>();
    final existingIds = provider
        .exceptionsFor(widget.ruleType)
        .where((e) => e.exceptionType == exceptionType)
        .map((e) => e.targetUserId)
        .toSet();
    final pickedList = await showMultiUserSearchPickerSheet(
      context,
      title: exceptionType == 'always'
          ? l10n.translate('privacy_always_allow')
          : l10n.translate('privacy_never_allow'),
      excludeUserIds: existingIds,
    );
    if (pickedList == null || pickedList.isEmpty || !mounted) return;
    final ids = pickedList.map((u) => u.id).toList();
    final addedCount = await provider.addExceptionsBatch(
      widget.ruleType,
      ids,
      exceptionType,
    );
    if (!mounted) return;
    if (addedCount == 0) {
      GlassToastService().showError(context, l10n.translate('common_error'));
    } else {
      GlassToastService().show(
        context,
        l10n
            .translate('privacy_exceptions_added_toast')
            .replaceAll('{count}', '$addedCount'),
        iconWidget: iconoir.Check(
          width: 16,
          height: 16,
          color: PrivacyPastelPalette.resolve(context, PrivacyTone.mint)
              .foreground,
        ),
      );
    }
  }

  Future<void> _removeException(PrivacyException ex) async {
    final l10n = context.l10n;
    final ok = await context
        .read<PrivacySettingsProvider>()
        .removeException(ex.id, widget.ruleType);
    if (!mounted) return;
    if (!ok) {
      GlassToastService().showError(context, l10n.translate('common_error'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.theav;
    final acc = AccountManager().currentAccount;
    final selfSnap = ProfileInstantCache.instance.getSelfSnapshotSync();
    final profile = SettingsService().userProfile;
    final accDisplayName = acc?.displayName ?? '';
    final displayName = accDisplayName.isNotEmpty
        ? accDisplayName
        : [profile?.name ?? '', profile?.surname ?? '']
            .where((s) => s.trim().isNotEmpty)
            .join(' ');
    final rawAvatar = acc?.avatarUrl ?? selfSnap?.avatarUrl ?? profile?.avatarUrl;
    final avatarUrl =
        (rawAvatar != null && rawAvatar.isNotEmpty) ? rawAvatar : null;
    final rawBio = (acc?.bio != null && acc!.bio!.trim().isNotEmpty)
        ? acc.bio!.trim()
        : (selfSnap?.bio != null && selfSnap!.bio!.trim().isNotEmpty
            ? selfSnap.bio!.trim()
            : null);
    final rawPhone = (acc?.phone != null && acc!.phone!.trim().isNotEmpty)
        ? acc.phone!.trim()
        : (selfSnap != null && selfSnap.phone.trim().isNotEmpty
            ? selfSnap.phone.trim()
            : (profile != null && profile.phone.trim().isNotEmpty
                ? profile.phone.trim()
                : null));
    final realBirthday = acc?.birthday ?? selfSnap?.birthday;
    final motionDuration =
        PrivacyPastelPalette.motionDuration(context, milliseconds: 260);

    final topClearance = SettingsFloatingHeader.topClearanceOf(context) + 4;

    return SettingsFloatingScaffold(
      title: widget.title,
      body: Consumer<PrivacySettingsProvider>(
        builder: (context, provider, _) {
          final current = _currentValue(provider.privacy);
          final ruleExceptions = provider.exceptionsFor(widget.ruleType);
          final alwaysList = ruleExceptions
              .where((e) => e.exceptionType == 'always')
              .toList();
          final neverList = ruleExceptions
              .where((e) => e.exceptionType == 'never')
              .toList();

          // Like Telegram: only show exception groups that can actually change the rule.
          final showAlwaysSection = current != PrivacyVisibility.everybody;
          final showNeverSection = current != PrivacyVisibility.nobody;
          final showPhoneDiscovery = widget.ruleType == 'phone_number' &&
              current == PrivacyVisibility.nobody;

          return ListView(
            padding: EdgeInsets.only(
              top: topClearance,
              bottom: 32,
            ),
            children: [
              if (PrivacyLivePreviewCard.supportsRule(widget.ruleType))
                PrivacyLivePreviewCard(
                  ruleType: widget.ruleType,
                  visibility: current,
                  phoneDiscovery: provider.privacy.phoneDiscovery,
                  displayName: displayName,
                  avatarUrl: avatarUrl,
                  phone: rawPhone,
                  bio: rawBio,
                  birthday: realBirthday,
                ),
              TheavInsetGroup(
                header: _sectionHeader(l10n),
                footer: _ruleFooter(l10n, current),
                dividerIndent: 16,
                children: [
                  TheavListRow(
                    title: l10n.translate('privacy_everybody'),
                    trailing: TheavCheckCircle(
                      selected: current == PrivacyVisibility.everybody,
                      size: 22,
                    ),
                    onTap: () => _setVisibility(PrivacyVisibility.everybody),
                  ),
                  TheavListRow(
                    title: l10n.translate('privacy_contacts'),
                    trailing: TheavCheckCircle(
                      selected: current == PrivacyVisibility.contacts,
                      size: 22,
                    ),
                    onTap: () => _setVisibility(PrivacyVisibility.contacts),
                  ),
                  if (widget.allowNobody)
                    TheavListRow(
                      title: l10n.translate('privacy_nobody'),
                      trailing: TheavCheckCircle(
                        selected: current == PrivacyVisibility.nobody,
                        size: 22,
                      ),
                      onTap: () => _setVisibility(PrivacyVisibility.nobody),
                    ),
                ],
              ),
              AnimatedSize(
                duration: motionDuration,
                curve: Curves.easeOutCubic,
                alignment: Alignment.topCenter,
                child: showPhoneDiscovery
                    ? TheavInsetGroup(
                        header: l10n.translate('privacy_phone_discovery_title'),
                        footer: provider.privacy.phoneDiscovery ==
                                PrivacyVisibility.contacts
                            ? l10n.translate(
                                'privacy_phone_discovery_footer_contacts')
                            : l10n.translate(
                                'privacy_phone_discovery_footer_everybody'),
                        dividerIndent: 16,
                        children: [
                          TheavListRow(
                            title: l10n.translate('privacy_everybody'),
                            trailing: TheavCheckCircle(
                              selected: provider.privacy.phoneDiscovery ==
                                  PrivacyVisibility.everybody,
                              size: 22,
                            ),
                            onTap: () =>
                                _setPhoneDiscovery(PrivacyVisibility.everybody),
                          ),
                          TheavListRow(
                            title: l10n.translate('privacy_contacts'),
                            trailing: TheavCheckCircle(
                              selected: provider.privacy.phoneDiscovery ==
                                  PrivacyVisibility.contacts,
                              size: 22,
                            ),
                            onTap: () =>
                                _setPhoneDiscovery(PrivacyVisibility.contacts),
                          ),
                        ],
                      )
                    : const SizedBox.shrink(),
              ),
              AnimatedSize(
                duration: motionDuration,
                curve: Curves.easeOutCubic,
                alignment: Alignment.topCenter,
                child: showAlwaysSection
                    ? _buildExceptionsGroup(
                        context: context,
                        title: l10n.translate('privacy_always_allow'),
                        items: alwaysList,
                        exceptionType: 'always',
                        tone: PrivacyTone.mint,
                        loading: provider.isLoadingExceptions &&
                            ruleExceptions.isEmpty,
                      )
                    : const SizedBox.shrink(),
              ),
              AnimatedSize(
                duration: motionDuration,
                curve: Curves.easeOutCubic,
                alignment: Alignment.topCenter,
                child: showNeverSection
                    ? _buildExceptionsGroup(
                        context: context,
                        title: l10n.translate('privacy_never_allow'),
                        items: neverList,
                        exceptionType: 'never',
                        tone: PrivacyTone.rose,
                        loading: provider.isLoadingExceptions &&
                            ruleExceptions.isEmpty,
                      )
                    : const SizedBox.shrink(),
              ),
              if (showAlwaysSection || showNeverSection)
                Padding(
                  padding: const EdgeInsets.fromLTRB(32, 6, 32, 0),
                  child: Text(
                    l10n.translate('privacy_exceptions_footer'),
                    style: TextStyle(
                      color: palette.subtext,
                      fontSize: 12.5,
                      height: 1.35,
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildExceptionsGroup({
    required BuildContext context,
    required String title,
    required List<PrivacyException> items,
    required String exceptionType,
    required PrivacyTone tone,
    required bool loading,
  }) {
    final l10n = context.l10n;
    final palette = context.theav;
    final resolvedTone = PrivacyPastelPalette.resolve(context, tone);

    return TheavInsetGroup(
      header: items.isEmpty ? title : '$title (${items.length})',
      children: [
        TheavListRow(
          leading: PrivacyIconBadge(
            icon: iconoir.UserPlus(
              width: 16,
              height: 16,
              color: resolvedTone.foreground,
            ),
            tone: tone,
          ),
          title: l10n.translate('privacy_add_users'),
          showChevron: true,
          onTap: () => _addExceptions(exceptionType),
        ),
        if (loading)
          const TheavSkeleton(
            loading: true,
            skeleton: Padding(
              padding: EdgeInsets.symmetric(horizontal: 10, vertical: 2),
              child: TheavUserListSkeleton(
                itemCount: 2,
                inInsetGroup: false,
                avatarSize: 34,
              ),
            ),
            child: SizedBox.shrink(),
          )
        else
          for (final ex in items) _buildExceptionRow(context, ex, palette),
      ],
    );
  }

  Widget _buildExceptionRow(
    BuildContext context,
    PrivacyException ex,
    TheavPalette palette,
  ) {
    final resolvedName = ContactsService.resolvePeerName(
      ex.targetUserId,
      ex.targetUserName,
    );
    final fullAvatarUrl = ContactsService.resolvePeerAvatarUrl(
      ex.targetUserId,
      ex.targetUserAvatarUrl,
    );

    return TheavListRow(
      leading: AvatarWithStatus(
        name: resolvedName,
        avatarUrl: fullAvatarUrl,
        isOnline: false,
        radius: 17,
      ),
      title: resolvedName,
      trailing: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _removeException(ex),
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: iconoir.Xmark(
            width: 18,
            height: 18,
            color: palette.subtext,
          ),
        ),
      ),
    );
  }
}
