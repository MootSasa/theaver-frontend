import 'package:flutter/material.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;

import '../../l10n/app_localizations.dart';
import '../../services/cache_service.dart';
import '../../services/glass_toast_service.dart';
import '../../services/network_usage_service.dart';
import '../../utils/haptic_utils.dart';
import '../../widgets/design_system/theav_design_system.dart';
import '../../widgets/privacy/privacy_visual_tokens.dart';
import '../../widgets/settings/settings_floating_header.dart';

/// Telegram-style Network Usage screen tracking device-local received & sent
/// bytes across All / Mobile / Wi-Fi / Roaming plus photo compression savings.
class NetworkUsageScreen extends StatefulWidget {
  const NetworkUsageScreen({super.key});

  @override
  State<NetworkUsageScreen> createState() => _NetworkUsageScreenState();
}

class _NetworkUsageScreenState extends State<NetworkUsageScreen> {
  String _selectedTab = 'all'; // 'all' | 'cellular' | 'wifi' | 'roaming'

  NetworkTransport? get _activeTransport {
    switch (_selectedTab) {
      case 'cellular':
        return NetworkTransport.cellular;
      case 'wifi':
        return NetworkTransport.wifi;
      case 'roaming':
        return NetworkTransport.roaming;
      default:
        return null;
    }
  }

  String _formatDate(DateTime dt) {
    final d = dt.day.toString().padLeft(2, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final y = dt.year.toString();
    return '$d.$m.$y';
  }

  Future<void> _confirmReset(AppLocalizations l10n) async {
    HapticUtils.tap();
    final confirmed = await showTheavDialog<bool>(
      context: context,
      title: l10n.trOr('storage_network_reset_title', 'Сбросить статистику?'),
      message: l10n.trOr(
        'storage_network_reset_confirm',
        'Все счётчики трафика и сэкономленных данных на этом устройстве будут обнулены.',
      ),
      actions: [
        TheavDialogAction<bool>(
          label: l10n.translate('storage_cancel'),
          result: false,
        ),
        TheavDialogAction<bool>(
          label: l10n.trOr('storage_network_reset_btn', 'Сбросить'),
          result: true,
          isDestructive: true,
        ),
      ],
    );
    if (confirmed != true || !mounted) return;
    await NetworkUsageService.instance.resetStats();
    if (!mounted) return;
    GlassToastService().show(
      context,
      l10n.trOr('storage_network_reset_done', 'Статистика сети сброшена'),
      iconWidget: iconoir.Check(
        width: 16,
        height: 16,
        color: PrivacyPastelPalette.resolve(context, PrivacyTone.mint).foreground,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final topClearance = SettingsFloatingHeader.topClearanceOf(context) + 4;

    return SettingsFloatingScaffold(
      title: l10n.trOr('storage_network_usage', 'Использование сети'),
      body: ListenableBuilder(
        listenable: NetworkUsageService.instance,
        builder: (context, _) {
          final svc = NetworkUsageService.instance;
          final transport = _activeTransport;
          final total = svc.totalBytes(transport: transport);
          final style = TheavSurfaceStyle.of(context);
          final palette = style.palette;
          final sky = PrivacyPastelPalette.resolve(context, PrivacyTone.sky);
          final mint = PrivacyPastelPalette.resolve(context, PrivacyTone.mint);

          final cardFill = style.isGlass
              ? palette.surface.withValues(alpha: style.isDark ? 0.72 : 0.84)
              : Color.alphaBlend(
                  palette.primary.withValues(alpha: style.isDark ? 0.06 : 0.04),
                  palette.surface,
                );

          final recvFlex = total.totalBytes > 0
              ? ((total.receivedBytes / total.totalBytes) * 1000)
                  .round()
                  .clamp(total.receivedBytes > 0 ? 40 : 0, 1000)
              : 0;
          final sentFlex = total.totalBytes > 0
              ? ((total.sentBytes / total.totalBytes) * 1000)
                  .round()
                  .clamp(total.sentBytes > 0 ? 40 : 0, 1000)
              : 0;

          final rows = <({
            TrafficCategory category,
            Widget icon,
            String title,
          })>[
            (
              category: TrafficCategory.photos,
              icon: const iconoir.MediaImage(),
              title: l10n.translate('storage_photos'),
            ),
            (
              category: TrafficCategory.videos,
              icon: const iconoir.MediaVideo(),
              title: l10n.translate('storage_videos'),
            ),
            (
              category: TrafficCategory.audio,
              icon: const iconoir.Microphone(),
              title: l10n.translate('storage_audio'),
            ),
            (
              category: TrafficCategory.files,
              icon: const iconoir.Page(),
              title: l10n.translate('storage_files'),
            ),
            (
              category: TrafficCategory.calls,
              icon: const iconoir.Phone(),
              title: l10n.trOr('storage_traffic_calls', 'Звонки'),
            ),
            (
              category: TrafficCategory.messages,
              icon: const iconoir.ChatBubble(),
              title: l10n.trOr('storage_traffic_messages', 'Сообщения и прочее'),
            ),
          ];

          return ListView(
            physics: TheavScrollBehavior.settingsPhysicsOf(context),
            padding: EdgeInsets.only(
              top: topClearance,
              bottom: MediaQuery.paddingOf(context).bottom + 36,
            ),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                child: TheavSegmentedControl<String>(
                  expand: true,
                  selected: _selectedTab,
                  options: [
                    TheavSegmentOption(
                      value: 'all',
                      label: l10n.trOr('storage_net_all', 'Всего'),
                    ),
                    TheavSegmentOption(
                      value: 'cellular',
                      label: l10n.trOr('storage_net_mobile', 'Мобильная'),
                    ),
                    const TheavSegmentOption(
                      value: 'wifi',
                      label: 'Wi-Fi',
                    ),
                    TheavSegmentOption(
                      value: 'roaming',
                      label: l10n.trOr('storage_net_roaming', 'Роуминг'),
                    ),
                  ],
                  onChanged: (v) {
                    HapticUtils.selection();
                    setState(() => _selectedTab = v);
                  },
                ),
              ),

              // Summary card
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                child: Container(
                  decoration: BoxDecoration(
                    color: cardFill,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  CacheService.formatBytes(total.totalBytes),
                                  style: TextStyle(
                                    fontSize: 24,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: -0.4,
                                    color: palette.textPrimary,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  l10n
                                      .trOr(
                                        'storage_network_since',
                                        'Статистика с {date}',
                                      )
                                      .replaceAll('{date}', _formatDate(svc.since)),
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: palette.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (svc.compressionSavedBytes > 0)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 6,
                              ),
                              decoration: BoxDecoration(
                                color: mint.surface,
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  iconoir.Sparks(
                                    width: 14,
                                    height: 14,
                                    color: mint.foreground,
                                  ),
                                  const SizedBox(width: 5),
                                  Text(
                                    '-${CacheService.formatBytes(svc.compressionSavedBytes)}',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      color: mint.foreground,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(5),
                        child: SizedBox(
                          height: 8,
                          child: total.totalBytes <= 0
                              ? Container(
                                  color: style.isDark
                                      ? Colors.white.withValues(alpha: 0.08)
                                      : Colors.black.withValues(alpha: 0.06),
                                )
                              : Row(
                                  children: [
                                    if (recvFlex > 0)
                                      Expanded(
                                        flex: recvFlex,
                                        child: Container(color: sky.foreground),
                                      ),
                                    if (recvFlex > 0 && sentFlex > 0)
                                      const SizedBox(width: 2),
                                    if (sentFlex > 0)
                                      Expanded(
                                        flex: sentFlex,
                                        child: Container(color: mint.foreground),
                                      ),
                                  ],
                                ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: _DirectionStat(
                              color: sky.foreground,
                              label: l10n.trOr('storage_received', 'Получено'),
                              value: CacheService.formatBytes(
                                total.receivedBytes,
                              ),
                            ),
                          ),
                          Expanded(
                            child: _DirectionStat(
                              color: mint.foreground,
                              label: l10n.trOr('storage_sent', 'Отправлено'),
                              value: CacheService.formatBytes(total.sentBytes),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),

              // Category breakdown
              TheavInsetGroup(
                header: l10n.trOr('storage_traffic_by_type', 'По категориям'),
                children: [
                  for (final row in rows)
                    Builder(
                      builder: (context) {
                        final bytes = svc.bytesForCategory(
                          row.category,
                          transport: transport,
                        );
                        return TheavListRow(
                          leading: PrivacyIconBadge(icon: row.icon),
                          title: row.title,
                          subtitle:
                              '↓ ${CacheService.formatBytes(bytes.receivedBytes)}   ↑ ${CacheService.formatBytes(bytes.sentBytes)}',
                          valueText: CacheService.formatBytes(bytes.totalBytes),
                        );
                      },
                    ),
                ],
              ),

              if (svc.compressionSavedBytes > 0)
                TheavInsetGroup(
                  header: l10n.trOr('storage_compression_stats', 'Экономия сжатием'),
                  children: [
                    TheavListRow(
                      leading: const PrivacyIconBadge(icon: iconoir.Sparks()),
                      title: l10n.trOr(
                        'storage_compression_saved_title',
                        'Сэкономлено при отправке фото',
                      ),
                      subtitle: l10n
                          .trOr(
                            'storage_compression_saved_count',
                            'Сжато фото: {count}',
                          )
                          .replaceAll('{count}', '${svc.compressedPhotosCount}'),
                      valueText: CacheService.formatBytes(
                        svc.compressionSavedBytes,
                      ),
                    ),
                  ],
                ),

              // Reset button
              TheavInsetGroup(
                children: [
                  TheavListRow(
                    leading: const PrivacyIconBadge(
                      icon: iconoir.Refresh(),
                      isDestructive: true,
                    ),
                    title: l10n.trOr(
                      'storage_network_reset_action',
                      'Сбросить статистику',
                    ),
                    isDestructive: true,
                    onTap: () => _confirmReset(l10n),
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

class _DirectionStat extends StatelessWidget {
  final Color color;
  final String label;
  final String value;

  const _DirectionStat({
    required this.color,
    required this.label,
    required this.value,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.theav;
    return Row(
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 6),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: TextStyle(fontSize: 11.5, color: palette.textSecondary),
            ),
            Text(
              value,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: palette.textPrimary,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      ],
    );
  }
}
