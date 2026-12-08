import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;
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
import 'campaign_editorial_tokens.dart';
import 'campaign_story_screen.dart';

/// Compact native modal sheet for `campaign_kind == 'modal'` announcements and alerts,
/// built with capsule buttons matching Theaver's design system.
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
      case 'open_campaign':
        final slug = action.slug.isNotEmpty ? action.slug : action.target;
        if (slug.trim().isNotEmpty) {
          final navCtx = context;
          Navigator.of(navCtx).maybePop();
          if (navCtx.mounted) {
            unawaited(CampaignLauncher.openBySlug(navCtx, slug));
          }
        }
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
        if (_isClaiming) return;
        if (_reward?.claimed == true) {
          GlassToastService().show(
            context,
            context.trOr(
              'campaigns_reward_already_in_profile',
              'Награда уже в профиле — её можно выбрать в настройках внешнего вида',
            ),
          );
          return;
        }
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
          } else {
            GlassToastService().show(
              context,
              context.trOr('common_error', 'Не удалось получить награду'),
            );
          }
        } finally {
          if (mounted) setState(() => _isClaiming = false);
        }
        break;
    }
  }

  Widget _buildPillActionButton(
    BuildContext context,
    CampaignAction action,
    CampaignEditorialPalette dyn,
  ) {
    final bool isClaim = action.type == 'claim_reward';
    final bool alreadyClaimed = isClaim && (_reward?.claimed == true);
    final bool isPrimary = action.style == 'primary';
    final String label = isClaim && _reward != null
        ? (alreadyClaimed && _reward!.claimedLabel.isNotEmpty
            ? _reward!.claimedLabel
            : (!alreadyClaimed && _reward!.claimLabel.isNotEmpty
                ? _reward!.claimLabel
                : action.label))
        : action.label;
    final Color bg = isPrimary ? dyn.accent : dyn.background;
    final Color fg = isPrimary
        ? dyn.onAccent
        : (alreadyClaimed ? dyn.textSecondary : dyn.textPrimary);

    return Semantics(
      button: true,
      enabled: !(isClaim && _isClaiming),
      label: label,
      child: Material(
        color: bg,
        shape: StadiumBorder(
          side: isPrimary ? BorderSide.none : BorderSide(color: dyn.hairline, width: 1),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: (isClaim && _isClaiming) ? null : () => _runAction(action),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
              child: Center(
                child: (isClaim && _isClaiming)
                    ? SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: fg,
                          semanticsLabel: context.trOr('campaigns_loading', 'Загрузка...'),
                        ),
                      )
                    : Row(
                        mainAxisSize: MainAxisSize.min,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          if (alreadyClaimed) ...[
                            ExcludeSemantics(
                              child: iconoir.Check(width: 16, height: 16, color: fg),
                            ),
                            const SizedBox(width: 6),
                          ],
                          Flexible(
                            child: Text(
                              label,
                              textAlign: TextAlign.center,
                              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w600,
                                    color: fg,
                                  ),
                            ),
                          ),
                        ],
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final slide = widget.bundle.slides.isNotEmpty ? widget.bundle.slides.first : null;
    if (slide == null) return const SizedBox.shrink();
    final dyn = CampaignEditorialPalette.fromContext(
      context,
      serverAccentHex: slide.accentColorHex,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (slide.title.isNotEmpty) ...[
          Semantics(
            header: true,
            child: Text(
              slide.title,
              style: Theme.of(context).textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.3,
                    color: dyn.textPrimary,
                  ),
            ),
          ),
          const SizedBox(height: 10),
        ],
        if (slide.bodyMarkdown.isNotEmpty)
          MarkdownBody(
            data: slide.bodyMarkdown,
            styleSheet: MarkdownStyleSheet(
              p: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: dyn.textSecondary,
                    height: 1.5,
                  ),
            ),
          )
        else if (slide.subtitle.isNotEmpty)
          Text(
            slide.subtitle,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: dyn.textSecondary,
                  height: 1.5,
                ),
          ),
        const SizedBox(height: 20),
        if (slide.actions.isNotEmpty)
          for (int i = 0; i < slide.actions.length; i++) ...[
            if (i > 0) const SizedBox(height: 8),
            _buildPillActionButton(context, slide.actions[i], dyn),
          ]
        else
          _buildPillActionButton(
            context,
            CampaignAction(
              type: 'dismiss',
              label: context.trOr('campaigns_got_it', 'Понятно'),
              style: 'primary',
            ),
            dyn,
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
    if (summary.campaignKind == 'banner_only') {
      final actType = summary.banner?.actionType ?? '';
      final actTarget = summary.banner?.actionTarget ?? '';
      if (actType.isEmpty) return;
      CampaignProvider.activeInstance?.markOpened(summary.slug);
      CampaignProvider.activeInstance?.markCompleted(summary.slug, 0);
      switch (actType) {
        case 'open_url':
          if (actTarget.isNotEmpty) {
            await LinkOpener.openUrl(context, actTarget);
          }
          return;
        case 'open_deep_link':
          final uri = Uri.tryParse(actTarget);
          if (uri != null) {
            unawaited(DeepLinkService().handleLink(uri, context: context));
          }
          return;
        case 'open_mini_app':
          if (actTarget.isNotEmpty) {
            await openMiniAppSheet(
              context,
              botId: summary.miniAppBotId,
              url: actTarget,
              buttonText: summary.banner?.title ?? summary.slug,
            );
          }
          return;
        case 'open_campaign':
          if (actTarget.isNotEmpty) {
            await openBySlug(context, actTarget);
          }
          return;
      }
      return;
    }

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
    final navigator = Navigator.of(context, rootNavigator: true);
    bool loaderOpen = false;
    final loadingLabel = context.trOr('campaigns_loading', 'Загрузка...');

    // Show a compact non-jarring spinner overlay if network/SQL takes >180ms
    final loaderTimer = Timer(const Duration(milliseconds: 180), () {
      if (!context.mounted || !_isOpening) return;
      loaderOpen = true;
      unawaited(
        showDialog<void>(
          context: context,
          useRootNavigator: true,
          barrierDismissible: false,
          barrierColor: Colors.black.withValues(alpha: 0.35),
          builder: (dCtx) {
            final p = dCtx.theav;
            return Center(
              child: Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: p.surface,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: p.divider, width: 0.8),
                ),
                child: SizedBox(
                  width: 28,
                  height: 28,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.6,
                    color: p.primary,
                    semanticsLabel: loadingLabel,
                  ),
                ),
              ),
            );
          },
        ),
      );
    });

    void dismissLoader() {
      loaderTimer.cancel();
      if (loaderOpen && navigator.canPop()) {
        loaderOpen = false;
        navigator.pop();
      }
    }

    try {
      final bundle = await CampaignService.fetchRenderBundle(
        cleanSlug,
        localeOverride: localeCode,
      );
      dismissLoader();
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
      dismissLoader();
      _isOpening = false;
    }
  }
}
