import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;

import '../../../models/theav_theme.dart';
import '../../../widgets/chat/bubble_shimmer_widgets.dart';
import '../../../widgets/design_system/theav_design_system.dart';
import '../../../widgets/user/avatar_with_status.dart';

String _pluralizeRussianGroups(int count) {
  final mod100 = count % 100;
  final mod10 = count % 10;
  if (mod100 >= 11 && mod100 <= 14) {
    return '$count общих групп';
  }
  if (mod10 == 1) {
    return '$count общая группа';
  }
  if (mod10 >= 2 && mod10 <= 4) {
    return '$count общие группы';
  }
  return '$count общих групп';
}

/// Centered frosted glass welcome card rendered inside an empty DM conversation.
/// Keeps text crisp and legible over dark, light, gradient, or photo wallpapers.
class PrivateChatDmEmptyCard extends StatelessWidget {
  final String peerName;
  final String? avatarUrl;
  final String? userId;
  final bool isInContacts;
  final int? mutualGroupsCount;
  final bool isMutualGroupsLoading;
  final bool isBlocked;
  final bool isDeleted;
  final VoidCallback? onWaveTap;

  const PrivateChatDmEmptyCard({
    super.key,
    required this.peerName,
    this.avatarUrl,
    this.userId,
    this.isInContacts = false,
    this.mutualGroupsCount,
    this.isMutualGroupsLoading = false,
    this.isBlocked = false,
    this.isDeleted = false,
    this.onWaveTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ext = theme.extension<TheavThemeExtension>();
    final palette = context.theav;
    final surfaceStyle = TheavSurfaceStyle.of(context);
    final isDark = theme.brightness == Brightness.dark;

    final Color cardFill = ext?.glassSurfaceColor ??
        palette.surface.withValues(alpha: isDark ? 0.80 : 0.86);
    final Color cardBorder = ext?.glassBorderColor ??
        palette.divider.withValues(alpha: isDark ? 0.5 : 0.4);
    final ImageFilter? blurFilter = surfaceStyle.getMaterialHudBlurFilter(sigma: 14.0);

    final String statusLabel;
    final Color statusColor;
    final Widget statusIcon;

    if (isDeleted) {
      statusLabel = 'Аккаунт удалён';
      statusColor = palette.subtext;
      statusIcon = iconoir.UserXmark(
        width: 14,
        height: 14,
        color: statusColor,
      );
    } else if (isBlocked) {
      statusLabel = 'Заблокирован';
      statusColor = palette.error;
      statusIcon = iconoir.Prohibition(
        width: 14,
        height: 14,
        color: statusColor,
      );
    } else if (isInContacts) {
      statusLabel = 'В ваших контактах';
      statusColor = palette.primary;
      statusIcon = iconoir.CheckCircle(
        width: 14,
        height: 14,
        color: statusColor,
      );
    } else {
      statusLabel = 'Не в контактах';
      statusColor = palette.subtext;
      statusIcon = iconoir.User(
        width: 14,
        height: 14,
        color: statusColor,
      );
    }

    final int groups = mutualGroupsCount ?? 0;
    final bool canWave = !isBlocked && !isDeleted && onWaveTap != null;

    Widget cardContent = Container(
      padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 22),
      decoration: BoxDecoration(
        color: cardFill,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: cardBorder, width: 1),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.24 : 0.12),
            blurRadius: 20,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AvatarWithStatus(
            avatarUrl: avatarUrl,
            name: peerName,
            userId: userId,
            radius: 36,
            isOnline: false,
            ignoreConnectionState: true,
          ),
          const SizedBox(height: 14),
          Text(
            peerName.trim().isNotEmpty ? peerName.trim() : 'Собеседник',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w700,
              color: palette.onSurface,
              letterSpacing: -0.2,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 6,
            runSpacing: 6,
            children: [
              _EmptyStateBadgePill(
                icon: statusIcon,
                label: statusLabel,
                tint: statusColor,
                textColor: isBlocked ? palette.error : palette.onSurface,
              ),
              if (groups > 0)
                _EmptyStateBadgePill(
                  icon: iconoir.Group(
                    width: 14,
                    height: 14,
                    color: palette.primary,
                  ),
                  label: _pluralizeRussianGroups(groups),
                  tint: palette.primary,
                  textColor: palette.onSurface,
                )
              else if (isMutualGroupsLoading && mutualGroupsCount == null)
                Semantics(
                  label: 'Общие группы...',
                  child: SkeletonTheme(
                    data: SkeletonThemeData(
                      baseColor: palette.subtext.withValues(alpha: 0.14),
                      highlightColor: palette.subtext.withValues(alpha: 0.30),
                      effect: SkeletonEffect.shimmer,
                      animate: TheavBubbleMotion.isEnabled(context),
                    ),
                    child: const SkeletonPill(
                      width: 118,
                      height: 26,
                    ),
                  ),
                ),
            ],
          ),
          if (canWave) ...[
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: onWaveTap,
                style: FilledButton.styleFrom(
                  backgroundColor: palette.primary,
                  foregroundColor: palette.onPrimary,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 12,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                child: const Text(
                  'Помахать 👋',
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );

    if (blurFilter != null) {
      cardContent = ClipRRect(
        borderRadius: BorderRadius.circular(24),
        child: BackdropFilter(
          filter: blurFilter,
          child: cardContent,
        ),
      );
    }

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 344),
          child: cardContent,
        ),
      ),
    );
  }
}

class _EmptyStateBadgePill extends StatelessWidget {
  final Widget icon;
  final String label;
  final Color tint;
  final Color textColor;

  const _EmptyStateBadgePill({
    required this.icon,
    required this.label,
    required this.tint,
    required this.textColor,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: tint.withValues(alpha: 0.13),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: tint.withValues(alpha: 0.25),
          width: 0.7,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          icon,
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: textColor,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Centered frosted card shown when «Избранное» (Saved Messages) has no messages.
class PrivateChatSavedEmptyCard extends StatelessWidget {
  const PrivateChatSavedEmptyCard({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ext = theme.extension<TheavThemeExtension>();
    final palette = context.theav;
    final surfaceStyle = TheavSurfaceStyle.of(context);
    final isDark = theme.brightness == Brightness.dark;

    final Color cardFill = ext?.glassSurfaceColor ??
        palette.surface.withValues(alpha: isDark ? 0.80 : 0.88);
    final Color cardBorder = ext?.glassBorderColor ??
        palette.divider.withValues(alpha: isDark ? 0.5 : 0.4);
    final ImageFilter? blurFilter = surfaceStyle.getMaterialHudBlurFilter(sigma: 14.0);

    Widget cardContent = Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: cardFill,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: cardBorder, width: 1),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.24 : 0.12),
            blurRadius: 20,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: palette.primary.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(14),
                ),
                alignment: Alignment.center,
                child: iconoir.Bookmark(
                  width: 22,
                  height: 22,
                  color: palette.primary,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Избранное',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: palette.onSurface,
                      ),
                    ),
                    Text(
                      'Личное облачное хранилище',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: palette.primary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          _SavedHintRow(
            icon: iconoir.Label(width: 17, height: 17, color: palette.primary),
            title: 'Теги-фильтры',
            description:
                'Добавляйте цветные эмодзи-теги к заметкам для мгновенного поиска.',
            palette: palette,
          ),
          const SizedBox(height: 11),
          _SavedHintRow(
            icon: iconoir.Folder(width: 17, height: 17, color: palette.primary),
            title: 'Режим «По чатам»',
            description:
                'Просматривайте сохранённое с группировкой по исходным диалогам.',
            palette: palette,
          ),
          const SizedBox(height: 11),
          _SavedHintRow(
            icon: iconoir.Forward(width: 17, height: 17, color: palette.primary),
            title: 'Пересылка из любых диалогов',
            description:
                'Сохраняйте сюда важные сообщения, ссылки, файлы и голосовые.',
            palette: palette,
          ),
          const SizedBox(height: 11),
          _SavedHintRow(
            icon: iconoir.Bell(width: 17, height: 17, color: palette.primary),
            title: 'Напоминания',
            description:
                'Удерживайте кнопку отправки, чтобы запланировать напоминание себе.',
            palette: palette,
          ),
        ],
      ),
    );

    if (blurFilter != null) {
      cardContent = ClipRRect(
        borderRadius: BorderRadius.circular(24),
        child: BackdropFilter(
          filter: blurFilter,
          child: cardContent,
        ),
      );
    }

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: cardContent,
        ),
      ),
    );
  }
}

class _SavedHintRow extends StatelessWidget {
  final Widget icon;
  final String title;
  final String description;
  final TheavPalette palette;

  const _SavedHintRow({
    required this.icon,
    required this.title,
    required this.description,
    required this.palette,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: icon,
        ),
        const SizedBox(width: 10),
        Expanded(
          child: RichText(
            text: TextSpan(
              style: TextStyle(
                fontSize: 13,
                height: 1.35,
                color: palette.subtext,
              ),
              children: [
                TextSpan(
                  text: '$title — ',
                  style: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: palette.onSurface,
                  ),
                ),
                TextSpan(text: description),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
