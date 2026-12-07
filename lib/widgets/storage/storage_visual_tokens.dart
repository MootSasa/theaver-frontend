import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../services/settings_service.dart';

/// Harmonious Light/Dark adaptive palette for storage media categories and
/// shared label formatters used across all Data & Storage screens.
class StorageVisualTokens {
  StorageVisualTokens._();

  static const List<int> maxCacheSizeSteps = <int>[
    524288000, // 500 MB
    1073741824, // 1 GB
    2147483648, // 2 GB
    5368709120, // 5 GB
    17179869184, // 16 GB
    34359738368, // 32 GB
    0, // Unlimited
  ];

  static const List<int> compressionQualitySteps = <int>[60, 75, 85, 95];

  static const List<int> autoDownloadMbSteps = <int>[1, 3, 5, 10, 25, 50, 100, 0];

  static const List<String> keepPeriodValues = <String>[
    '1day',
    '3days',
    '1week',
    '1month',
    'forever',
  ];

  static Color categoryColor(BuildContext context, String categoryKey) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    switch (categoryKey) {
      case 'photos':
        return isDark ? const Color(0xFF66B8FF) : const Color(0xFF2E8AE6);
      case 'videos':
        return isDark ? const Color(0xFF9A98FF) : const Color(0xFF6360E8);
      case 'audio':
        return isDark ? const Color(0xFFFFB770) : const Color(0xFFE07D2A);
      case 'files':
        return isDark ? const Color(0xFFCFA0FA) : const Color(0xFF9152C7);
      case 'browser':
        return isDark ? const Color(0xFFFF94A6) : const Color(0xFFD14F65);
      case 'other':
      default:
        return isDark ? const Color(0xFF6AD9A8) : const Color(0xFF289969);
    }
  }

  static String categoryLabel(AppLocalizations l10n, String categoryKey) {
    switch (categoryKey) {
      case 'photos':
        return l10n.translate('storage_photos');
      case 'videos':
        return l10n.translate('storage_videos');
      case 'audio':
        return l10n.translate('storage_audio');
      case 'files':
        return l10n.translate('storage_files');
      case 'other':
      default:
        return l10n.translate('storage_other');
    }
  }

  static String formatKeepPeriod(AppLocalizations l10n, String period) {
    switch (period) {
      case '1day':
        return l10n.trOr('storage_keep_1day', '1 день');
      case '3days':
        return l10n.translate('storage_keep_3days');
      case '1week':
        return l10n.translate('storage_keep_1week');
      case '1month':
        return l10n.translate('storage_keep_1month');
      case 'forever':
      default:
        return l10n.translate('storage_keep_forever');
    }
  }

  static String formatMaxCacheStep(AppLocalizations l10n, int bytes) {
    if (bytes <= 0) return l10n.translate('storage_no_limit');
    if (bytes < 1073741824) {
      final mb = (bytes / (1024 * 1024)).round();
      return '$mb MB';
    }
    final gb = (bytes / (1024 * 1024 * 1024)).round();
    return '$gb GB';
  }

  /// Compact tick-axis label beneath the stepped cache-size slider so all stops
  /// remain crisp and never overflow on narrow screens or long locales.
  static String formatMaxCacheTick(int bytes) {
    if (bytes <= 0) return '∞';
    if (bytes < 1073741824) {
      final mb = (bytes / (1024 * 1024)).round();
      return '${mb}M';
    }
    final gb = (bytes / (1024 * 1024 * 1024)).round();
    return '${gb}G';
  }

  /// Compact tick-axis label beneath the auto-download size-cap slider.
  static String formatAutoDownloadMbTick(int mb) {
    if (mb <= 0) return '∞';
    return '$mb';
  }

  static int nearestMaxCacheStepIndex(int bytes) {
    if (bytes <= 0) return maxCacheSizeSteps.length - 1;
    var bestIdx = 0;
    var bestDiff = (maxCacheSizeSteps[0] - bytes).abs();
    for (int i = 1; i < maxCacheSizeSteps.length - 1; i++) {
      final diff = (maxCacheSizeSteps[i] - bytes).abs();
      if (diff < bestDiff) {
        bestDiff = diff;
        bestIdx = i;
      }
    }
    return bestIdx;
  }

  static int nearestQualityStepIndex(int quality) {
    var bestIdx = 0;
    var bestDiff = (compressionQualitySteps[0] - quality).abs();
    for (int i = 1; i < compressionQualitySteps.length; i++) {
      final diff = (compressionQualitySteps[i] - quality).abs();
      if (diff < bestDiff) {
        bestDiff = diff;
        bestIdx = i;
      }
    }
    return bestIdx;
  }

  static int nearestAutoDownloadMbIndex(int maxMb) {
    if (maxMb <= 0) return autoDownloadMbSteps.length - 1;
    var bestIdx = 0;
    var bestDiff = (autoDownloadMbSteps[0] - maxMb).abs();
    for (int i = 1; i < autoDownloadMbSteps.length - 1; i++) {
      final diff = (autoDownloadMbSteps[i] - maxMb).abs();
      if (diff < bestDiff) {
        bestDiff = diff;
        bestIdx = i;
      }
    }
    return bestIdx;
  }

  static String formatSizeCapMb(AppLocalizations l10n, int maxMb) {
    if (maxMb <= 0) return l10n.translate('storage_no_limit');
    return l10n
        .trOr('storage_up_to_mb', 'до {mb} MB')
        .replaceAll('{mb}', '$maxMb');
  }

  static String formatCallsLessData(AppLocalizations l10n, String mode) {
    switch (mode) {
      case 'cellular':
        return l10n.trOr('storage_calls_less_data_cellular', 'В мобильной сети');
      case 'always':
        return l10n.trOr('storage_calls_less_data_always', 'Всегда');
      case 'never':
      default:
        return l10n.trOr('storage_calls_less_data_never', 'Никогда');
    }
  }

  static String formatPreset(AppLocalizations l10n, String preset) {
    switch (preset) {
      case 'low':
        return l10n.trOr('storage_preset_low', 'Низкое');
      case 'medium':
        return l10n.trOr('storage_preset_medium', 'Среднее');
      case 'high':
        return l10n.trOr('storage_preset_high', 'Высокое');
      default:
        return l10n.trOr('storage_preset_custom', 'Свои настройки');
    }
  }

  static String formatAutoDownloadProfileSummary(
    AppLocalizations l10n,
    AutoDownloadNetworkProfile profile,
  ) {
    if (!profile.enabled) {
      return l10n.trOr('storage_disabled', 'Отключено');
    }
    final enabledParts = <String>[];
    if (profile.photos.enabled) {
      enabledParts.add(l10n.trOr('storage_short_photos', 'Фото'));
    }
    if (profile.videos.enabled) {
      enabledParts.add(l10n.trOr('storage_short_videos', 'Видео'));
    }
    if (profile.audio.enabled) {
      enabledParts.add(l10n.trOr('storage_short_audio', 'Аудио'));
    }
    if (profile.files.enabled) {
      enabledParts.add(l10n.trOr('storage_short_files', 'Файлы'));
    }
    if (enabledParts.isEmpty) {
      return l10n.trOr('storage_disabled', 'Отключено');
    }
    return enabledParts.join(', ');
  }

  static String formatRuleSummary(
    AppLocalizations l10n,
    AutoDownloadRule rule,
  ) {
    if (!rule.enabled) {
      return l10n.trOr('storage_disabled', 'Отключено');
    }
    final scopes = <String>[];
    if (rule.privateChats) {
      scopes.add(l10n.trOr('storage_scope_private', 'Личные'));
    }
    if (rule.groups) {
      scopes.add(l10n.trOr('storage_scope_groups', 'Группы'));
    }
    if (rule.channels) {
      scopes.add(l10n.trOr('storage_scope_channels', 'Каналы'));
    }
    final scopeText = scopes.isEmpty
        ? l10n.trOr('storage_disabled', 'Отключено')
        : scopes.join(', ');
    if (scopes.isEmpty) return scopeText;
    return '$scopeText • ${formatSizeCapMb(l10n, rule.maxSizeMb)}';
  }
}
