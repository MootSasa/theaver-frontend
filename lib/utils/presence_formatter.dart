import 'dart:async';
import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../models/theav_theme.dart';
import '../widgets/chat/animated_ellipsis_text.dart';
import 'date_time_utils.dart';

/// Unified Telegram-style presence formatter shared across chat headers, profiles,
/// contacts, and group/community member lists.
class PresenceFormatter {
  static const List<String> _ruMonthsGenitive = [
    '',
    'января',
    'февраля',
    'марта',
    'апреля',
    'мая',
    'июня',
    'июля',
    'августа',
    'сентября',
    'октября',
    'ноября',
    'декабря',
  ];

  static String _tr(
    BuildContext context,
    String key,
    String fallback, [
    Map<String, String>? params,
  ]) {
    String raw = context.l10n.translate(key);
    if (raw.isEmpty || raw == key) {
      raw = fallback;
    }
    if (params != null && params.isNotEmpty) {
      params.forEach((k, v) {
        raw = raw.replaceAll('{$k}', v);
      });
    }
    return raw;
  }

  /// Formats a user's presence strictly following priority:
  /// 1. Bot (`isBot` or `lastSeenStatus == 'bot'`)
  /// 2. Online (`isOnline == true`)
  /// 3. Exact `lastSeen` timestamp (converted to local device timezone)
  /// 4. Approximate `lastSeenStatus` (`recently` / `within_week` / `within_month` / `long_time_ago`)
  static String format(
    BuildContext context, {
    required bool isOnline,
    DateTime? lastSeen,
    String? lastSeenStatus,
    bool isBot = false,
    DateTime? now,
  }) {
    final normalizedStatus = lastSeenStatus?.trim().toLowerCase() ?? '';
    if (isBot || normalizedStatus == 'bot' || normalizedStatus == 'бот') {
      return _tr(context, 'chat_status_bot', 'бот');
    }
    if (isOnline) {
      return _tr(context, 'chat_status_online', 'в сети');
    }
    if (lastSeen != null) {
      return formatExactLastSeen(lastSeen, context, now: now);
    }
    return formatApproximateStatus(normalizedStatus, context);
  }

  /// Formats an exact [lastSeen] timestamp in local device timezone across the full scale:
  /// just now -> N min ago -> today at HH:mm -> yesterday at HH:mm -> D month at HH:mm -> DD.MM.YYYY.
  static String formatExactLastSeen(
    DateTime lastSeen,
    BuildContext context, {
    DateTime? now,
  }) {
    final localLastSeen = lastSeen.toLocal();
    final currentNow = (now ?? DateTimeUtils.nowProvider()).toLocal();
    final difference = currentNow.difference(localLastSeen);

    if (difference.isNegative || difference.inSeconds < 60) {
      return _tr(context, 'chat_status_last_seen_just_now', 'был(а) только что');
    }

    if (difference.inMinutes < 60) {
      return _tr(
        context,
        'chat_status_last_seen_minutes',
        'был(а) {m} мин. назад',
        {'m': difference.inMinutes.toString()},
      );
    }

    final today = DateTimeUtils.startOfDay(currentNow);
    final yesterday = today.subtract(const Duration(days: 1));
    final lastSeenDay = DateTimeUtils.startOfDay(localLastSeen);

    final timeStr =
        '${localLastSeen.hour.toString().padLeft(2, '0')}:${localLastSeen.minute.toString().padLeft(2, '0')}';

    if (lastSeenDay == today) {
      return _tr(
        context,
        'chat_status_last_seen_today',
        'был(а) сегодня в {time}',
        {'time': timeStr},
      );
    }
    if (lastSeenDay == yesterday) {
      return _tr(
        context,
        'chat_status_last_seen_yesterday',
        'был(а) вчера в {time}',
        {'time': timeStr},
      );
    }

    if (localLastSeen.year == today.year) {
      final monthIdx = localLastSeen.month.clamp(1, 12);
      final monthName = _tr(
        context,
        'month_gen_$monthIdx',
        _ruMonthsGenitive[monthIdx],
      );
      return _tr(
        context,
        'chat_status_last_seen_date_time',
        'был(а) {day} {month} в {time}',
        {
          'day': localLastSeen.day.toString(),
          'month': monthName,
          'time': timeStr,
        },
      );
    }

    final dateStr =
        '${localLastSeen.day.toString().padLeft(2, '0')}.${localLastSeen.month.toString().padLeft(2, '0')}.${localLastSeen.year}';
    return _tr(
      context,
      'chat_status_last_seen_date_year',
      'был(а) {date}',
      {'date': dateStr},
    );
  }

  /// Formats an approximate privacy-masked presence status token.
  static String formatApproximateStatus(
    String? lastSeenStatus,
    BuildContext context,
  ) {
    switch (lastSeenStatus?.trim().toLowerCase()) {
      case 'bot':
      case 'бот':
        return _tr(context, 'chat_status_bot', 'бот');
      case 'within_week':
        return _tr(
          context,
          'chat_status_last_seen_within_week',
          'был(а) на этой неделе',
        );
      case 'within_month':
        return _tr(
          context,
          'chat_status_last_seen_within_month',
          'был(а) в этом месяце',
        );
      case 'long_time_ago':
        return _tr(
          context,
          'chat_status_last_seen_long_time_ago',
          'был(а) давно',
        );
      case 'recently':
      default:
        return _tr(
          context,
          'chat_status_last_seen_recently',
          'был(а) недавно',
        );
    }
  }

  /// Computes the exact delay until the formatted status text will next change,
  /// or `null` if no future timer tick is required.
  static Duration? nextRefreshDelay({
    required bool isOnline,
    DateTime? lastSeen,
    bool isBot = false,
    DateTime? now,
  }) {
    if (isBot || isOnline || lastSeen == null) return null;

    final localLastSeen = lastSeen.toLocal();
    final currentNow = (now ?? DateTimeUtils.nowProvider()).toLocal();
    final diff = currentNow.difference(localLastSeen);

    if (diff.isNegative) {
      final untilPositive = (-diff) + const Duration(seconds: 60);
      return untilPositive > const Duration(hours: 1)
          ? const Duration(hours: 1)
          : untilPositive;
    }

    if (diff.inSeconds < 60) {
      return Duration(seconds: 60 - diff.inSeconds, milliseconds: 250);
    }

    if (diff.inMinutes < 60) {
      final secsIntoMinute = diff.inSeconds % 60;
      return Duration(seconds: 60 - secsIntoMinute, milliseconds: 250);
    }

    final today = DateTimeUtils.startOfDay(currentNow);
    final yesterday = today.subtract(const Duration(days: 1));
    final lastSeenDay = DateTimeUtils.startOfDay(localLastSeen);
    if (lastSeenDay == today || lastSeenDay == yesterday) {
      final nextMidnight = today.add(const Duration(days: 1));
      final untilMidnight = nextMidnight.difference(currentNow);
      return untilMidnight + const Duration(seconds: 1);
    }

    // Older than yesterday: label will only change at year rollover — no periodic timer needed.
    return null;
  }
}

/// Self-updating presence text widget using a single boundary-scheduled Timer
/// (zero wasted 3-second periodic polling when the label cannot change).
class AutoRefreshingPresenceText extends StatefulWidget {
  final bool isOnline;
  final DateTime? lastSeen;
  final String? lastSeenStatus;
  final bool isBot;
  final TextStyle? style;
  final Color? onlineColor;
  final Color? offlineColor;
  final int maxLines;
  final TextOverflow overflow;
  final TextAlign? textAlign;
  final bool useAnimatedEllipsis;

  const AutoRefreshingPresenceText({
    super.key,
    required this.isOnline,
    this.lastSeen,
    this.lastSeenStatus,
    this.isBot = false,
    this.style,
    this.onlineColor,
    this.offlineColor,
    this.maxLines = 1,
    this.overflow = TextOverflow.ellipsis,
    this.textAlign,
    this.useAnimatedEllipsis = false,
  });

  @override
  State<AutoRefreshingPresenceText> createState() =>
      _AutoRefreshingPresenceTextState();
}

class _AutoRefreshingPresenceTextState
    extends State<AutoRefreshingPresenceText> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _scheduleNextTick();
  }

  @override
  void didUpdateWidget(covariant AutoRefreshingPresenceText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isOnline != widget.isOnline ||
        oldWidget.lastSeen != widget.lastSeen ||
        oldWidget.lastSeenStatus != widget.lastSeenStatus ||
        oldWidget.isBot != widget.isBot) {
      _scheduleNextTick();
    }
  }

  void _scheduleNextTick() {
    _timer?.cancel();
    _timer = null;
    final delay = PresenceFormatter.nextRefreshDelay(
      isOnline: widget.isOnline,
      lastSeen: widget.lastSeen,
      isBot: widget.isBot,
    );
    if (delay == null) return;
    _timer = Timer(delay, () {
      if (!mounted) return;
      setState(() {});
      _scheduleNextTick();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final themeExt = theme.extension<TheavThemeExtension>();
    final isDark = theme.brightness == Brightness.dark;
    final resolvedOnlineColor =
        widget.onlineColor ??
        themeExt?.palette.onlineIndicator ??
        (isDark ? const Color(0xFF4ADE80) : const Color(0xFF2E7D32));
    final resolvedOfflineColor =
        widget.offlineColor ??
        themeExt?.palette.subtext ??
        (isDark
            ? Colors.white.withValues(alpha: 0.75)
            : const Color(0xFF4A4A4C));

    final effectiveOnline = !widget.isBot && widget.isOnline;
    final text = PresenceFormatter.format(
      context,
      isOnline: effectiveOnline,
      lastSeen: widget.lastSeen,
      lastSeenStatus: widget.lastSeenStatus,
      isBot: widget.isBot,
    );

    final baseStyle = widget.style ??
        const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500);
    final effectiveStyle = baseStyle.copyWith(
      color: baseStyle.color ??
          (effectiveOnline ? resolvedOnlineColor : resolvedOfflineColor),
    );

    if (widget.useAnimatedEllipsis) {
      return AnimatedEllipsisText(text: text, style: effectiveStyle);
    }

    return Text(
      text,
      maxLines: widget.maxLines,
      overflow: widget.overflow,
      textAlign: widget.textAlign,
      style: effectiveStyle,
    );
  }
}
