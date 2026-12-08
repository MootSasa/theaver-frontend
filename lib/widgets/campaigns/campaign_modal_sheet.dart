import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:provider/provider.dart';

import '../../l10n/app_localizations.dart';
import '../../models/campaign_models.dart';
import '../../services/campaign_provider.dart';
import '../../services/campaign_service.dart';
import '../../services/deep_link_service.dart';
import '../../services/glass_toast_service.dart';
import '../../services/profile_theme_provider.dart';
import '../../utils/link_opener.dart';
import '../bot/mini_app_webview_sheet.dart';
import '../design_system/theav_design_system.dart';
import 'campaign_story_screen.dart';

/// Compact editorial modal sheet for `campaign_kind == 'modal'` announcements and alerts.
class CampaignModalSheet extends StatefulWidget {
  final CampaignRenderBundle bundle;

  const CampaignModalSheet({super.key, required this.bundle});

  static Future<void> show(
    BuildContext context,
    CampaignRenderBundle bundle,
  ) {
    final first = bundle.slides.isNotEmpty ? bundle.slides.first : null;
    return showTheavModalSheet<void>(
      context: context,
      title: first?.kicker.isNotEmpty == true ? first!.kicker : bundle.folioTitle,
      showCloseButton: true,
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
      builder: (_) => CampaignModalSheet(bundle: bundle),
    );
  }

  @override
  State<CampaignModalSheet> createState() => _CampaignModalSheetState();
}

class _CampaignModalSheetState extends State<CampaignModalSheet> {
  bool _isClaiming = false;
  CampaignRewardInfo? _reward;

  @override
  void initState() {
    super.initState();
    _reward = widget.bundle.reward;
    CampaignProvider.activeInstance?.markOpened(widget.bundle.slug);
    CampaignProvider.activeInstance?.markCompleted(widget.bundle.slug, 0);
  }

  Future<void> _runAction(CampaignAction action) async {
    HapticFeedback.selectionClick();
    switch (action.type) {
      case 'dismiss':
        Navigator.of(context).maybePop();
        break;
      case 'open_mini_app':
        final url = action.target.isNotEmpty ? action.target : widget.bundle.miniAppUrl;
        if (url.isNotEmpty) {
          Navigator.of(context).maybePop();
          await openMiniAppSheet(
            context,
            botId: action.botId.isNotEmpty ? action.botId : widget.bundle.miniAppBotId,
            url: url,
            buttonText: action.label,
          );
        }
        break;
      case 'open_deep_link':
        final uri = Uri.tryParse(action.target);
        if (uri != null) {
          Navigator.of(context).maybePop();
          unawaited(DeepLinkService().handleLink(uri));
        }
        break;
      case 'open_url':
        if (action.target.isNotEmpty) {
          await LinkOpener.openUrl(context, action.target);
        }
        break;
      case 'claim_reward':
        if (_isClaiming || _reward?.claimed == true) return;
        setState(() => _isClaiming = true);
        try {
          ProfileThemeProvider? themeProvider;
          try {
            themeProvider = context.read<ProfileThemeProvider>();
          } catch (_) {}
          final ok = await (CampaignProvider.activeInstance?.claimReward(
                widget.bundle.slug,
                equip: false,
                profileThemeProvider: themeProvider,
              ) ??
              Future<bool>.value(false));
          if (!mounted) return;
          if (ok) {
            setState(() => _reward = _reward?.copyWith(claimed: true));
            GlassToastService().show(
              context,
              context.trOr(
                'campaigns_reward_claimed_toast',
                'Награда добавлена в ваш профиль (Настройки → Внешний вид)',
              ),
            );
          }
        } finally {
          if (mounted) setState(() => _isClaiming = false);
        }
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final slide = widget.bundle.slides.isNotEmpty ? widget.bundle.slides.first : null;
    if (slide == null) return const SizedBox.shrink();
    final palette = context.theav;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (slide.title.isNotEmpty) ...[
          Text(
            slide.title,
            style: Theme.of(context).textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w600,
                  color: palette.onSurface,
                ),
          ),
          const SizedBox(height: 10),
        ],
        if (slide.bodyMarkdown.isNotEmpty)
          MarkdownBody(
            data: slide.bodyMarkdown,
            styleSheet: MarkdownStyleSheet(
              p: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: palette.subtext,
                    height: 1.5,
                  ),
            ),
          )
        else if (slide.subtitle.isNotEmpty)
          Text(
            slide.subtitle,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: palette.subtext,
                  height: 1.5,
                ),
          ),
        const SizedBox(height: 20),
        if (slide.actions.isNotEmpty)
          for (int i = 0; i < slide.actions.length; i++) ...[
            if (i > 0) const SizedBox(height: 8),
            SizedBox(
              height: 46,
              child: slide.actions[i].style == 'primary'
                  ? FilledButton(
                      onPressed: _isClaiming ? null : () => _runAction(slide.actions[i]),
                      style: FilledButton.styleFrom(
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      child: Text(slide.actions[i].label),
                    )
                  : OutlinedButton(
                      onPressed: _isClaiming ? null : () => _runAction(slide.actions[i]),
                      style: OutlinedButton.styleFrom(
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      child: Text(slide.actions[i].label),
                    ),
            ),
          ]
        else
          SizedBox(
            height: 46,
            child: FilledButton(
              onPressed: () => Navigator.of(context).maybePop(),
              style: FilledButton.styleFrom(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              child: Text(context.trOr('common_ok', 'Понятно')),
            ),
          ),
      ],
    );
  }
}

/// Unified entry point for launching any campaign from a banner, Settings hub, deep link, or auto-trigger.
class CampaignLauncher {
  static bool _isOpening = false;

  static Future<void> openSummary(
    BuildContext context,
    CampaignSummary summary,
  ) async {
    if (summary.campaignKind == 'mini_app' && summary.miniAppUrl.isNotEmpty) {
      CampaignProvider.activeInstance?.markOpened(summary.slug);
      await openMiniAppSheet(
        context,
        botId: summary.miniAppBotId,
        url: summary.miniAppUrl,
        buttonText: summary.banner?.title ?? summary.slug,
      );
      return;
    }
    await openBySlug(context, summary.slug);
  }

  static Future<void> openBySlug(
    BuildContext context,
    String slug,
  ) async {
    final cleanSlug = slug.trim().toLowerCase();
    if (cleanSlug.isEmpty || _isOpening) return;
    _isOpening = true;

    final localeCode = AppLocalizations.of(context)?.locale.languageCode;
    try {
      final bundle = await CampaignService.fetchRenderBundle(
        cleanSlug,
        localeOverride: localeCode,
      );
      if (!context.mounted) return;
      if (bundle == null) {
        GlassToastService().show(
          context,
          context.trOr(
            'campaigns_unavailable',
            'Событие сейчас недоступно',
          ),
        );
        return;
      }

      if (bundle.campaignKind == 'mini_app' && bundle.miniAppUrl.isNotEmpty) {
        CampaignProvider.activeInstance?.markOpened(bundle.slug);
        await openMiniAppSheet(
          context,
          botId: bundle.miniAppBotId,
          url: bundle.miniAppUrl,
          buttonText: bundle.folioTitle,
        );
        return;
      }

      if (bundle.campaignKind == 'modal') {
        await CampaignModalSheet.show(context, bundle);
        return;
      }

      if (bundle.slides.isEmpty) {
        GlassToastService().show(
          context,
          context.trOr('campaigns_unavailable', 'Событие сейчас недоступно'),
        );
        return;
      }

      await CampaignStoryScreen.show(context, bundle);
    } finally {
      _isOpening = false;
    }
  }
}
