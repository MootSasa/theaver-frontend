import 'package:flutter/material.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;

import '../../l10n/app_localizations.dart';
import '../../services/settings_service.dart';
import '../design_system/theav_design_system.dart';
import '../user/avatar_with_status.dart';
import 'privacy_visual_tokens.dart';

/// Borderless pastel live preview shown at the top of [PrivacyDetailScreen]
/// for rules where a visual preview makes the effect immediately clear
/// (Forwarded Messages, Last Seen, Profile Photo, Phone Number, Bio, Birthday).
class PrivacyLivePreviewCard extends StatelessWidget {
  final String ruleType;
  final PrivacyVisibility visibility;
  final PrivacyVisibility phoneDiscovery;
  final String displayName;
  final String? avatarUrl;
  final String? phone;
  final String? bio;
  final DateTime? birthday;

  const PrivacyLivePreviewCard({
    super.key,
    required this.ruleType,
    required this.visibility,
    this.phoneDiscovery = PrivacyVisibility.everybody,
    required this.displayName,
    this.avatarUrl,
    this.phone,
    this.bio,
    this.birthday,
  });

  static bool supportsRule(String ruleType) => const {
        'forwarded_messages',
        'last_seen',
        'profile_photo',
        'phone_number',
        'bio',
        'birthday',
      }.contains(ruleType);

  PrivacyTone _toneForRule() => PrivacyTone.primary;

  @override
  Widget build(BuildContext context) {
    if (!supportsRule(ruleType)) return const SizedBox.shrink();
    final l10n = context.l10n;
    final palette = context.theav;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final tone = PrivacyPastelPalette.resolve(context, _toneForRule());
    final duration = PrivacyPastelPalette.motionDuration(
      context,
      milliseconds: 280,
    );

    final backdrop = Color.alphaBlend(
      tone.foreground.withValues(alpha: isDark ? 0.11 : 0.085),
      palette.surface,
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
      child: AnimatedContainer(
        duration: duration,
        curve: Curves.easeOutCubic,
        decoration: BoxDecoration(
          color: backdrop,
          borderRadius: BorderRadius.circular(20),
        ),
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(
                  l10n.translate('privacy_preview_as_others_see'),
                  style: TextStyle(
                    color: tone.foreground,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.2,
                  ),
                ),
                const Spacer(),
                AnimatedSwitcher(
                  duration: duration,
                  child: Container(
                    key: ValueKey<PrivacyVisibility>(visibility),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: tone.surface,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      _audienceChipLabel(l10n),
                      style: TextStyle(
                        color: tone.foreground,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            AnimatedSwitcher(
              duration: duration,
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeInCubic,
              child: KeyedSubtree(
                key: ValueKey<String>(
                  '${ruleType}_${visibility.name}_${phoneDiscovery.name}',
                ),
                child: _buildRulePreview(context, l10n, tone),
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _audienceChipLabel(AppLocalizations l10n) => switch (visibility) {
        PrivacyVisibility.everybody => l10n.translate('privacy_preview_visible'),
        PrivacyVisibility.contacts =>
          l10n.translate('privacy_preview_non_contacts_hidden'),
        PrivacyVisibility.nobody => l10n.translate('privacy_preview_hidden'),
      };

  bool get _isHiddenForStranger => visibility != PrivacyVisibility.everybody;

  Widget _buildRulePreview(
    BuildContext context,
    AppLocalizations l10n,
    PrivacyPastelPalette tone,
  ) {
    final palette = context.theav;
    final name = displayName.trim().isNotEmpty ? displayName.trim() : 'Alex';

    switch (ruleType) {
      case 'forwarded_messages':
        final linked = !_isHiddenForStranger;
        return Align(
          alignment: Alignment.centerLeft,
          child: Container(
            constraints: const BoxConstraints(maxWidth: 300),
            padding: const EdgeInsets.fromLTRB(13, 10, 14, 10),
            decoration: BoxDecoration(
              color: palette.surface,
              borderRadius: const BorderRadius.only(
                topLeft: Radius.circular(16),
                topRight: Radius.circular(16),
                bottomRight: Radius.circular(16),
                bottomLeft: Radius.circular(6),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 2.5,
                      height: 16,
                      decoration: BoxDecoration(
                        color: linked ? tone.foreground : palette.subtext,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                    const SizedBox(width: 7),
                    Flexible(
                      child: Text(
                        '${l10n.translate('privacy_preview_forwarded_from')} $name',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: linked ? tone.foreground : palette.subtext,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    if (linked) ...[
                      const SizedBox(width: 4),
                      iconoir.ArrowUpRight(
                        width: 12,
                        height: 12,
                        color: tone.foreground,
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 5),
                Text(
                  l10n.translate('privacy_preview_forwarded_sample'),
                  style: TextStyle(
                    color: palette.onSurface,
                    fontSize: 14,
                    height: 1.3,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  linked
                      ? l10n.translate('privacy_preview_link_active')
                      : l10n.translate('privacy_preview_link_hidden'),
                  style: TextStyle(
                    color: palette.subtext,
                    fontSize: 11.5,
                  ),
                ),
              ],
            ),
          ),
        );

      case 'last_seen':
        final exact = !_isHiddenForStranger;
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: palette.surface,
            borderRadius: BorderRadius.circular(15),
          ),
          child: Row(
            children: [
              AvatarWithStatus(
                name: name,
                avatarUrl: avatarUrl,
                isOnline: exact,
                radius: 20,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: palette.onSurface,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      exact
                          ? l10n.translate('online')
                          : l10n.translate('last_seen_recently'),
                      style: TextStyle(
                        color: exact ? tone.foreground : palette.subtext,
                        fontSize: 13,
                        fontWeight: exact ? FontWeight.w500 : FontWeight.w400,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );

      case 'profile_photo':
        final showRealPhoto = !_isHiddenForStranger;
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: palette.surface,
            borderRadius: BorderRadius.circular(15),
          ),
          child: Row(
            children: [
              if (showRealPhoto)
                AvatarWithStatus(
                  name: name,
                  avatarUrl: avatarUrl,
                  isOnline: false,
                  radius: 22,
                )
              else
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: tone.surface,
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    name.characters.first.toUpperCase(),
                    style: TextStyle(
                      color: tone.foreground,
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: palette.onSurface,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      showRealPhoto
                          ? l10n.translate('privacy_preview_photo_shown')
                          : l10n.translate('privacy_preview_photo_placeholder'),
                      style: TextStyle(
                        color: palette.subtext,
                        fontSize: 13,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );

      case 'phone_number':
        final showPhone = !_isHiddenForStranger;
        final displayPhone = (phone != null && phone!.trim().isNotEmpty)
            ? phone!.trim()
            : '+888 000 000 000';
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          decoration: BoxDecoration(
            color: palette.surface,
            borderRadius: BorderRadius.circular(15),
          ),
          child: Row(
            children: [
              PrivacyIconBadge(
                icon: iconoir.Phone(
                  width: 16,
                  height: 16,
                  color: tone.foreground,
                ),
                tone: PrivacyTone.mint,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      showPhone
                          ? displayPhone
                          : l10n.translate('privacy_preview_phone_hidden'),
                      style: TextStyle(
                        color: showPhone ? palette.onSurface : palette.subtext,
                        fontSize: 15,
                        fontWeight:
                            showPhone ? FontWeight.w600 : FontWeight.w400,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      visibility == PrivacyVisibility.nobody
                          ? (phoneDiscovery == PrivacyVisibility.contacts
                              ? l10n.translate(
                                  'privacy_preview_discovery_contacts')
                              : l10n.translate(
                                  'privacy_preview_discovery_everybody'))
                          : l10n.translate('privacy_phone_number'),
                      style: TextStyle(
                        color: palette.subtext,
                        fontSize: 12.5,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );

      case 'bio':
        final showBio = !_isHiddenForStranger;
        final resolvedBio = (bio != null && bio!.trim().isNotEmpty)
            ? bio!.trim()
            : l10n.translate('privacy_preview_bio_sample');
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          decoration: BoxDecoration(
            color: palette.surface,
            borderRadius: BorderRadius.circular(15),
          ),
          child: Row(
            children: [
              PrivacyIconBadge(
                icon: iconoir.User(
                  width: 16,
                  height: 16,
                  color: tone.foreground,
                ),
                tone: PrivacyTone.lavender,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  showBio
                      ? resolvedBio
                      : l10n.translate('privacy_preview_bio_hidden'),
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: showBio ? palette.onSurface : palette.subtext,
                    fontSize: 14,
                    height: 1.3,
                  ),
                ),
              ),
            ],
          ),
        );

      case 'birthday':
        final showBirthday = !_isHiddenForStranger;
        final resolvedBirthday = birthday != null
            ? _formatBirthday(birthday!, l10n)
            : l10n.translate('privacy_preview_birthday_sample');
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          decoration: BoxDecoration(
            color: palette.surface,
            borderRadius: BorderRadius.circular(15),
          ),
          child: Row(
            children: [
              PrivacyIconBadge(
                icon: iconoir.BirthdayCake(
                  width: 16,
                  height: 16,
                  color: tone.foreground,
                ),
                tone: PrivacyTone.peach,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  showBirthday
                      ? resolvedBirthday
                      : l10n.translate('privacy_preview_birthday_hidden'),
                  style: TextStyle(
                    color: showBirthday ? palette.onSurface : palette.subtext,
                    fontSize: 14.5,
                  ),
                ),
              ),
            ],
          ),
        );

      default:
        return const SizedBox.shrink();
    }
  }

  String _formatBirthday(DateTime date, AppLocalizations l10n) {
    final monthKey = 'profile_month_${date.month.clamp(1, 12)}';
    final monthName = l10n.translate(monthKey);
    if (monthName == monthKey) {
      return '${date.day.toString().padLeft(2, '0')}.${date.month.toString().padLeft(2, '0')}.${date.year}';
    }
    return '${date.day} $monthName ${date.year}';
  }
}
