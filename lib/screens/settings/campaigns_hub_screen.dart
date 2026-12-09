import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;
import 'package:provider/provider.dart';

import '../../l10n/app_localizations.dart';
import '../../models/campaign_models.dart';
import '../../services/campaign_provider.dart';
import '../../widgets/campaigns/campaign_editorial_tokens.dart';
import '../../widgets/campaigns/campaign_modal_sheet.dart';
import '../../widgets/design_system/theav_design_system.dart';
import '../../widgets/settings/settings_floating_header.dart';

/// Settings screen listing active and past seasonal events / Year in Review issues,
/// built with [SettingsFloatingScaffold] and [TheavInsetGroup] to match the rest
/// of Theaver's settings UI and preserve proper keyboard/screen-reader focus order.
class CampaignsHubScreen extends StatefulWidget {
  const CampaignsHubScreen({super.key});

  @override
  State<CampaignsHubScreen> createState() => _CampaignsHubScreenState();
}

class _CampaignsHubScreenState extends State<CampaignsHubScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final localeCode = AppLocalizations.of(context)?.locale.languageCode;
      unawaited(context.read<CampaignProvider>().loadHub(localeOverride: localeCode));
    });
  }

  Widget _buildIcon(String name, Color color) {
    switch (name.trim().toLowerCase()) {
      case 'gift':
        return iconoir.Gift(width: 18, height: 18, color: color);
      case 'calendar':
        return iconoir.Calendar(width: 18, height: 18, color: color);
      case 'bookmark':
        return iconoir.Bookmark(width: 18, height: 18, color: color);
      case 'info':
        return iconoir.InfoCircle(width: 18, height: 18, color: color);
      case 'book':
      default:
        return iconoir.OpenBook(width: 18, height: 18, color: color);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final provider = context.watch<CampaignProvider>();
    final palette = context.theav;
    final dyn = CampaignEditorialPalette.fromContext(context);
    final items = provider.hubCampaigns;
    final title = l10n.trOr('settings_events_hub', 'События и итоги');
    final topClearance = SettingsFloatingHeader.topClearanceOf(context) + 4;

    return SettingsFloatingScaffold(
      title: title,
      body: RefreshIndicator(
        edgeOffset: topClearance,
        onRefresh: () => provider.loadHub(
          localeOverride: AppLocalizations.of(context)?.locale.languageCode,
        ),
        child: ListView(
          physics: AlwaysScrollableScrollPhysics(
            parent: TheavScrollBehavior.settingsPhysicsOf(context),
          ),
          padding: EdgeInsets.only(
            top: topClearance,
            bottom: MediaQuery.paddingOf(context).bottom + 36,
          ),
          children: [
            if (provider.isLoadingHub && items.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 48),
                child: Center(
                  child: CircularProgressIndicator(
                    semanticsLabel: l10n.trOr('campaigns_loading', 'Загрузка...'),
                  ),
                ),
              )
            else if (items.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 64, horizontal: 24),
                child: Column(
                  children: [
                    ExcludeSemantics(
                      child: iconoir.OpenBook(
                        width: 40,
                        height: 40,
                        color: palette.subtext.withValues(alpha: 0.6),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      l10n.trOr('campaigns_hub_empty_title', 'Пока нет активных событий'),
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                            color: dyn.textPrimary,
                          ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      l10n.trOr(
                        'campaigns_hub_empty_subtitle',
                        'Здесь появляются ежегодные итоги и праздничные выпуски Theaver',
                      ),
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: dyn.textMuted,
                            height: 1.45,
                          ),
                    ),
                  ],
                ),
              )
            else
              TheavInsetGroup(
                dividerIndent: 66,
                children: [
                  for (final item in items) _buildCampaignRow(context, item, dyn),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildCampaignRow(
    BuildContext context,
    CampaignSummary item,
    CampaignEditorialPalette dyn,
  ) {
    final l10n = context.l10n;
    final banner = item.banner;
    final statusNote = item.rewardClaimed
        ? l10n.trOr('campaigns_status_reward_claimed', 'Награда получена')
        : item.isCompleted
            ? l10n.trOr('campaigns_status_viewed', 'Просмотрено')
            : item.status == 'archived'
                ? l10n.trOr('campaigns_status_archived', 'Архив')
                : l10n.trOr('campaigns_status_available', 'Доступно');

    return MergeSemantics(
      child: Semantics(
        button: true,
        child: InkWell(
          onTap: () {
            HapticFeedback.selectionClick();
            unawaited(CampaignLauncher.openSummary(context, item));
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Row(
              children: [
                ExcludeSemantics(
                  child: Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: dyn.accent.withValues(alpha: dyn.isDark ? 0.18 : 0.11),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    alignment: Alignment.center,
                    child: _buildIcon(banner?.iconName ?? 'book', dyn.accent),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        banner?.title.isNotEmpty == true ? banner!.title : item.slug,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              color: dyn.textPrimary,
                            ),
                      ),
                      if (banner?.subtitle.isNotEmpty == true) ...[
                        const SizedBox(height: 2),
                        Text(
                          banner!.subtitle,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                color: dyn.textMuted,
                                height: 1.35,
                              ),
                        ),
                      ],
                      const SizedBox(height: 4),
                      Text(
                        statusNote,
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                              // Always use theme-safe WCAG-verified accent/muted color
                              color: item.isOpened ? dyn.textMuted : dyn.accent,
                              fontWeight: FontWeight.w600,
                            ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                ExcludeSemantics(
                  child: iconoir.NavArrowRight(
                    width: 16,
                    height: 16,
                    color: dyn.textMuted,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
