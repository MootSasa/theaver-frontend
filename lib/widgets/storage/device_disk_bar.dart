import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../services/cache_service.dart';
import '../../services/device_storage_info_service.dart';
import '../design_system/theav_design_system.dart';

/// Compact device disk usage bar comparing Theaver storage, other apps, and free space.
class DeviceDiskBar extends StatelessWidget {
  final DeviceDiskInfo diskInfo;
  final int appBytes;

  const DeviceDiskBar({
    super.key,
    required this.diskInfo,
    required this.appBytes,
  });

  @override
  Widget build(BuildContext context) {
    if (!diskInfo.isValid) return const SizedBox.shrink();
    final l10n = context.l10n;
    final palette = context.theav;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final total = diskInfo.totalBytes;
    final free = diskInfo.effectiveFreeBytes.clamp(0, total);
    final clampedApp = appBytes.clamp(0, total - free);
    final otherApps = (total - free - clampedApp).clamp(0, total);

    int toFlex(int val, {int minWhenPositive = 0}) {
      if (val <= 0) return 0;
      final f = (val / total * 1000).round();
      return f < minWhenPositive ? minWhenPositive : f;
    }

    final appFlex = toFlex(clampedApp, minWhenPositive: 18);
    final otherFlex = toFlex(otherApps, minWhenPositive: 8);
    final freeFlex = toFlex(free, minWhenPositive: 8);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(5),
          child: SizedBox(
            height: 8,
            child: Row(
              children: [
                if (appFlex > 0)
                  Expanded(
                    flex: appFlex,
                    child: Container(color: palette.primary),
                  ),
                if (appFlex > 0 && otherFlex > 0) const SizedBox(width: 2),
                if (otherFlex > 0)
                  Expanded(
                    flex: otherFlex,
                    child: Container(
                      color: isDark
                          ? Colors.white.withValues(alpha: 0.24)
                          : Colors.black.withValues(alpha: 0.20),
                    ),
                  ),
                if (otherFlex > 0 && freeFlex > 0) const SizedBox(width: 2),
                if (freeFlex > 0)
                  Expanded(
                    flex: freeFlex,
                    child: Container(
                      color: isDark
                          ? Colors.white.withValues(alpha: 0.08)
                          : Colors.black.withValues(alpha: 0.06),
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            _DotLegend(
              color: palette.primary,
              text: 'Theaver: ${CacheService.formatBytes(clampedApp)}',
            ),
            const Spacer(),
            Flexible(
              child: Text(
                l10n
                    .trOr('storage_disk_free_of', 'Свободно {free} из {total}')
                    .replaceAll('{free}', CacheService.formatBytes(free))
                    .replaceAll('{total}', CacheService.formatBytes(total)),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  color: palette.textSecondary,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _DotLegend extends StatelessWidget {
  final Color color;
  final String text;

  const _DotLegend({required this.color, required this.text});

  @override
  Widget build(BuildContext context) {
    final palette = context.theav;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 7,
          height: 7,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 5),
        Text(
          text,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
            color: palette.textPrimary,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}
