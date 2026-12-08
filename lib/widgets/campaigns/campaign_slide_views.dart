import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;
import 'package:lottie/lottie.dart';

import '../../config/app_config.dart';
import '../../l10n/app_localizations.dart';
import '../../models/campaign_models.dart';
import '../../services/app_icon_service.dart';
import '../../services/campaign_service.dart';
import '../../utils/image_utils.dart';
import '../chat/sticker_item_widget.dart';
import '../settings/os_standard_app_icons.dart' show SquircleBorder;
import 'campaign_editorial_tokens.dart';
import 'campaign_share_card.dart';

/// Dispatcher rendering any server-driven [CampaignSlide] using the user's
/// dynamic theme, optional compact matte card over 9:16 slide artwork, full
/// vertical scroll safety at 200% font scale, and strict WCAG AA compliance.
class CampaignSlideBody extends StatelessWidget {
  final CampaignSlide slide;
  final CampaignEditorialPalette palette;
  final bool reduceMotion;
  final bool hasBackgroundImage;
  final bool hideTopPeer;
  final ValueChanged<bool>? onHideTopPeerChanged;
  final GlobalKey? shareBoundaryKey;
  final CampaignRewardInfo? reward;
  final bool isClaimingReward;
  final void Function(CampaignAction action) onAction;
  final VoidCallback? onQuizRevealed;

  const CampaignSlideBody({
    super.key,
    required this.slide,
    required this.palette,
    required this.reduceMotion,
    required this.onAction,
    this.hasBackgroundImage = false,
    this.hideTopPeer = false,
    this.onHideTopPeerChanged,
    this.shareBoundaryKey,
    this.reward,
    this.isClaimingReward = false,
    this.onQuizRevealed,
  });

  @override
  Widget build(BuildContext context) {
    final Widget inner = switch (slide.type) {
      'hero' => _HeroSlideView(
          slide: slide,
          palette: palette,
          reduceMotion: reduceMotion,
          onAction: onAction,
        ),
      'stat_counter' => _StatCounterSlideView(
          slide: slide,
          palette: palette,
          reduceMotion: reduceMotion,
        ),
      'quiz_reveal' => _QuizRevealSlideView(
          slide: slide,
          palette: palette,
          onRevealed: onQuizRevealed,
        ),
      'voice_artifact' => _VoiceArtifactSlideView(
          slide: slide,
          palette: palette,
        ),
      'hourly_chart' => _HourlyChartSlideView(
          slide: slide,
          palette: palette,
          reduceMotion: reduceMotion,
        ),
      'top_list' => _TopListSlideView(
          slide: slide,
          palette: palette,
        ),
      'media_showcase' => _MediaShowcaseSlideView(
          slide: slide,
          palette: palette,
          reduceMotion: reduceMotion,
        ),
      'receipt_list' => _ReceiptListSlideView(
          slide: slide,
          palette: palette,
        ),
      'archetype_summary' => _ArchetypeSummarySlideView(
          slide: slide,
          palette: palette,
          hideTopPeer: hideTopPeer,
          onHideTopPeerChanged: onHideTopPeerChanged,
          shareBoundaryKey: shareBoundaryKey,
          reward: reward,
          isClaimingReward: isClaimingReward,
          onAction: onAction,
        ),
      _ => _FallbackSlideView(
          slide: slide,
          palette: palette,
          reduceMotion: reduceMotion,
          onAction: onAction,
        ),
    };

    return LayoutBuilder(
      builder: (context, constraints) {
        final double minH = constraints.hasBoundedHeight
            ? constraints.maxHeight
            : 0.0;

        if (hasBackgroundImage) {
          // Leave upper 24–30% breathing room for the 9:16 artwork above the compact matte card
          final double topShowcaseSpace = slide.type == 'archetype_summary'
              ? math.max(12.0, minH * 0.06)
              : math.max(24.0, minH * 0.24);
          return SingleChildScrollView(
            physics: const BouncingScrollPhysics(),
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: minH),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.end,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(height: topShowcaseSpace),
                  Container(
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      color: palette.cardOverImageSurface,
                      borderRadius: BorderRadius.circular(24),
                      border: Border.all(color: palette.hairline, width: 1),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(
                            alpha: palette.isDark ? 0.34 : 0.10,
                          ),
                          blurRadius: 24,
                          offset: const Offset(0, 8),
                        ),
                      ],
                    ),
                    child: inner,
                  ),
                ],
              ),
            ),
          );
        }

        // Standard dynamic-theme layout without background artwork (always scrollable for 200% font scale)
        return SingleChildScrollView(
          physics: const BouncingScrollPhysics(),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: minH),
            child: Column(
              mainAxisAlignment: slide.type == 'archetype_summary'
                  ? MainAxisAlignment.start
                  : MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SizedBox(height: 8),
                inner,
                const SizedBox(height: 8),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Compact squircle emblem rendering the user's active Theaver app icon (`AppIconService`).
class CampaignAppIconEmblem extends StatelessWidget {
  final double size;

  const CampaignAppIconEmblem({super.key, this.size = 36});

  @override
  Widget build(BuildContext context) {
    final iconService = AppIconService.of(context, listen: false);
    final variant = iconService.activeVariant;
    return ExcludeSemantics(
      child: SizedBox(
        width: size,
        height: size,
        child: ClipPath(
          clipper: const ShapeBorderClipper(shape: SquircleBorder()),
          child: Image.asset(
            variant.assetPath,
            fit: BoxFit.cover,
            filterQuality: FilterQuality.high,
            errorBuilder: (_, __, ___) => Container(
              color: const Color(0xFF002A49),
              alignment: Alignment.center,
              child: iconoir.OpenBook(
                width: size * 0.52,
                height: size * 0.52,
                color: const Color(0xFFFFB37F),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 1. Cover / Hero Slide — user's app icon + display year/title + identity row.
class _HeroSlideView extends StatelessWidget {
  final CampaignSlide slide;
  final CampaignEditorialPalette palette;
  final bool reduceMotion;
  final void Function(CampaignAction action) onAction;

  const _HeroSlideView({
    required this.slide,
    required this.palette,
    required this.reduceMotion,
    required this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    final avatarProvider =
        slide.avatarUrl.isNotEmpty ? avatarImageProvider(slide.avatarUrl) : null;
    final initial = slide.metricUnit.trim().isNotEmpty
        ? slide.metricUnit.trim()[0].toUpperCase()
        : '?';
    final bool isShortDisplay = slide.title.length <= 6;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            const CampaignAppIconEmblem(size: 40),
            const SizedBox(width: 12),
            if (slide.kicker.isNotEmpty)
              Expanded(
                child: Text(slide.kicker, style: palette.kickerStyle(context)),
              ),
          ],
        ),
        const SizedBox(height: 16),
        if (slide.title.isNotEmpty)
          Semantics(
            header: true,
            child: isShortDisplay
                ? FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      slide.title,
                      style: palette.displayNumberStyle(context, size: 78),
                    ),
                  )
                : Text(
                    slide.title,
                    style: palette.titleStyle(context, size: 30),
                  ),
          ),
        const SizedBox(height: 16),
        Container(height: 1, color: palette.hairline),
        const SizedBox(height: 16),
        if (slide.metricUnit.isNotEmpty) ...[
          Row(
            children: [
              CircleAvatar(
                radius: 20,
                backgroundColor: palette.surface,
                backgroundImage: avatarProvider,
                child: avatarProvider == null
                    ? ExcludeSemantics(
                        child: Text(
                          initial,
                          style: palette.tabularValueStyle(
                            context,
                            size: 15,
                            color: palette.textPrimary,
                          ),
                        ),
                      )
                    : null,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  slide.metricUnit,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: palette.tabularValueStyle(context, size: 16),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
        ],
        if (slide.subtitle.isNotEmpty) ...[
          Text(slide.subtitle, style: palette.titleStyle(context, size: 22)),
          const SizedBox(height: 8),
        ],
        if (slide.footnote.isNotEmpty)
          Text(slide.footnote, style: palette.bodyStyle(context, size: 14.5)),
        if (slide.mediaUrl.isNotEmpty) ...[
          const SizedBox(height: 16),
          _CampaignMediaBox(
            url: slide.mediaUrl,
            kind: slide.mediaKind,
            maxHeight: 150,
            reduceMotion: reduceMotion,
          ),
        ],
        if (slide.actions.isNotEmpty) ...[
          const SizedBox(height: 18),
          _ActionButtonsBar(
            actions: slide.actions,
            palette: palette,
            onAction: onAction,
          ),
        ],
        if (slide.receiptFooter.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text(
            slide.receiptFooter,
            style: palette.folioStyle(context),
          ),
        ],
      ],
    );
  }
}

/// 2. Stat Counter Slide — count-up figure + reply speed / DM balance breakdown.
class _StatCounterSlideView extends StatelessWidget {
  final CampaignSlide slide;
  final CampaignEditorialPalette palette;
  final bool reduceMotion;

  const _StatCounterSlideView({
    required this.slide,
    required this.palette,
    required this.reduceMotion,
  });

  String _formatSpaced(int val) {
    final s = val.toString();
    final buf = StringBuffer();
    final rem = s.length % 3;
    if (rem > 0) {
      buf.write(s.substring(0, rem));
      if (s.length > rem) buf.write(' ');
    }
    for (int i = rem; i < s.length; i += 3) {
      buf.write(s.substring(i, i + 3));
      if (i + 3 < s.length) buf.write(' ');
    }
    return buf.toString();
  }

  @override
  Widget build(BuildContext context) {
    final target = slide.metricValue.round();
    final finalLabel = '${_formatSpaced(target)}${slide.metricSuffix}';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (slide.kicker.isNotEmpty) ...[
          Text(slide.kicker, style: palette.kickerStyle(context)),
          const SizedBox(height: 8),
        ],
        if (slide.title.isNotEmpty) ...[
          Semantics(
            header: true,
            child: Text(slide.title, style: palette.titleStyle(context, size: 22)),
          ),
          const SizedBox(height: 18),
        ],
        Semantics(
          label: slide.metricUnit.isNotEmpty ? '$finalLabel ${slide.metricUnit}' : finalLabel,
          excludeSemantics: true,
          child: TweenAnimationBuilder<double>(
            tween: Tween<double>(
              begin: reduceMotion ? target.toDouble() : 0.0,
              end: target.toDouble(),
            ),
            duration: reduceMotion
                ? Duration.zero
                : CampaignEditorialPalette.kCounterDuration,
            curve: CampaignEditorialPalette.kCurve,
            builder: (context, value, _) {
              return FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  '${_formatSpaced(value.round())}${slide.metricSuffix}',
                  style: palette.displayNumberStyle(context, size: 64),
                ),
              );
            },
          ),
        ),
        if (slide.metricUnit.isNotEmpty) ...[
          const SizedBox(height: 4),
          ExcludeSemantics(
            child: Text(
              slide.metricUnit,
              style: palette.bodyStyle(context, size: 15, color: palette.textMuted),
            ),
          ),
        ],
        if (slide.subMetrics.isNotEmpty) ...[
          const SizedBox(height: 20),
          Container(height: 1, color: palette.hairline),
          const SizedBox(height: 14),
          _SubMetricsColumn(rows: slide.subMetrics, palette: palette),
        ],
        if (slide.footnote.isNotEmpty) ...[
          const SizedBox(height: 18),
          Text(slide.footnote, style: palette.bodyStyle(context, size: 14.5)),
        ],
      ],
    );
  }
}

/// 3. Interactive Quiz Reveal — distinct copy for correct vs wrong pick, strict WCAG contrast.
class _QuizRevealSlideView extends StatefulWidget {
  final CampaignSlide slide;
  final CampaignEditorialPalette palette;
  final VoidCallback? onRevealed;

  const _QuizRevealSlideView({
    required this.slide,
    required this.palette,
    this.onRevealed,
  });

  @override
  State<_QuizRevealSlideView> createState() => _QuizRevealSlideViewState();
}

class _QuizRevealSlideViewState extends State<_QuizRevealSlideView> {
  String? _selectedId;
  bool _pickedCorrect = false;

  @override
  void didUpdateWidget(covariant _QuizRevealSlideView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.slide.id != widget.slide.id) {
      _selectedId = null;
      _pickedCorrect = false;
    }
  }

  void _selectOption(CampaignQuizOption option) {
    if (_selectedId != null) return;
    HapticFeedback.selectionClick();
    setState(() {
      _selectedId = option.id;
      _pickedCorrect = option.isCorrect;
    });
    widget.onRevealed?.call();
  }

  String _resolvedRevealMessage() {
    if (_pickedCorrect && widget.slide.quizCorrectMsg.isNotEmpty) {
      return widget.slide.quizCorrectMsg;
    }
    if (!_pickedCorrect && widget.slide.quizWrongMsg.isNotEmpty) {
      return widget.slide.quizWrongMsg;
    }
    return widget.slide.quizRevealMsg;
  }

  @override
  Widget build(BuildContext context) {
    final palette = widget.palette;
    final revealed = _selectedId != null;
    final revealText = _resolvedRevealMessage();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.slide.kicker.isNotEmpty) ...[
          Text(widget.slide.kicker, style: palette.kickerStyle(context)),
          const SizedBox(height: 8),
        ],
        Semantics(
          header: true,
          child: Text(widget.slide.title, style: palette.titleStyle(context, size: 24)),
        ),
        if (widget.slide.subtitle.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(widget.slide.subtitle, style: palette.bodyStyle(context, size: 14.5)),
        ],
        const SizedBox(height: 18),
        for (int i = 0; i < widget.slide.quizOptions.length; i++) ...[
          if (i > 0) const SizedBox(height: 10),
          _QuizOptionCard(
            option: widget.slide.quizOptions[i],
            palette: palette,
            revealed: revealed,
            isSelected: _selectedId == widget.slide.quizOptions[i].id,
            onTap: () => _selectOption(widget.slide.quizOptions[i]),
          ),
        ],
        if (revealed && revealText.isNotEmpty) ...[
          const SizedBox(height: 16),
          Semantics(
            container: true,
            liveRegion: true,
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: palette.background,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: palette.hairline, width: 1),
              ),
              child: Text(
                revealText,
                style: palette.bodyStyle(
                  context,
                  size: 14,
                  color: palette.textPrimary,
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _QuizOptionCard extends StatelessWidget {
  final CampaignQuizOption option;
  final CampaignEditorialPalette palette;
  final bool revealed;
  final bool isSelected;
  final VoidCallback onTap;

  const _QuizOptionCard({
    required this.option,
    required this.palette,
    required this.revealed,
    required this.isSelected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final avatarProvider =
        option.avatarUrl.isNotEmpty ? avatarImageProvider(option.avatarUrl) : null;
    final initial =
        option.label.trim().isNotEmpty ? option.label.trim()[0].toUpperCase() : '?';

    final bool highlightWinner = revealed && option.isCorrect;
    final Color borderColor = highlightWinner
        ? palette.accent
        : (isSelected ? palette.textSecondary : palette.hairline);
    final Color cardBg = highlightWinner
        ? Color.alphaBlend(
            palette.accent.withValues(alpha: palette.isDark ? 0.16 : 0.09),
            palette.background,
          )
        : palette.background;
    final correctLabel = context.trOr('campaigns_quiz_correct_badge', 'Верный ответ');

    return MergeSemantics(
      child: Semantics(
        button: true,
        selected: isSelected,
        enabled: !revealed,
        hint: highlightWinner ? correctLabel : null,
        child: Material(
          color: cardBg,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: borderColor, width: highlightWinner ? 1.8 : 1),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: revealed ? null : onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 52),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                child: Row(
                  children: [
                    CircleAvatar(
                      radius: 18,
                      backgroundColor: palette.surface,
                      backgroundImage: avatarProvider,
                      child: avatarProvider == null
                          ? ExcludeSemantics(
                              child: Text(
                                initial,
                                style: palette.tabularValueStyle(
                                  context,
                                  size: 14,
                                  color: palette.textPrimary,
                                ),
                              ),
                            )
                          : null,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        option.label,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: palette.tabularValueStyle(
                          context,
                          size: 15,
                          color: highlightWinner || !revealed
                              ? palette.textPrimary
                              : palette.textSecondary,
                        ),
                      ),
                    ),
                    if (revealed && option.statLabel.isNotEmpty) ...[
                      const SizedBox(width: 8),
                      Text(
                        option.statLabel,
                        style: palette.folioStyle(context).copyWith(
                              color: highlightWinner
                                  ? palette.accent
                                  : palette.textSecondary,
                            ),
                      ),
                    ],
                    if (highlightWinner) ...[
                      const SizedBox(width: 6),
                      ExcludeSemantics(
                        child: iconoir.Check(width: 16, height: 16, color: palette.accent),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 4. Voice & Round Video Artifact — miniature authentic voice bubble (or 0-voice roast).
class _VoiceArtifactSlideView extends StatelessWidget {
  final CampaignSlide slide;
  final CampaignEditorialPalette palette;

  const _VoiceArtifactSlideView({
    required this.slide,
    required this.palette,
  });

  @override
  Widget build(BuildContext context) {
    final bars = slide.voiceBars.isNotEmpty
        ? slide.voiceBars
        : const [0.35, 0.7, 0.5, 0.9, 0.4, 0.65, 0.85, 0.45, 0.6, 0.3, 0.75, 0.55, 0.8, 0.4, 0.6, 0.35];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (slide.kicker.isNotEmpty) ...[
          Text(slide.kicker, style: palette.kickerStyle(context)),
          const SizedBox(height: 8),
        ],
        Semantics(
          header: true,
          child: Text(slide.title, style: palette.titleStyle(context, size: 24)),
        ),
        const SizedBox(height: 20),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: palette.background,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: palette.hairline, width: 1),
          ),
          child: Row(
            children: [
              ExcludeSemantics(
                child: Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: palette.accent,
                    shape: BoxShape.circle,
                  ),
                  alignment: Alignment.center,
                  child: iconoir.Microphone(
                    width: 18,
                    height: 18,
                    color: palette.onAccent,
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ExcludeSemantics(
                      child: SizedBox(
                        height: 30,
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            for (int i = 0; i < bars.length; i++)
                              Expanded(
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: 1.2),
                                  child: FractionallySizedBox(
                                    heightFactor: bars[i].clamp(0.18, 1.0),
                                    child: Container(
                                      decoration: BoxDecoration(
                                        color: i < (bars.length * 0.62)
                                            ? palette.accent
                                            : palette.chartInactiveBar,
                                        borderRadius: BorderRadius.circular(2),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      slide.voiceDuration,
                      style: palette.tabularValueStyle(
                        context,
                        size: 18,
                        color: palette.textPrimary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (slide.subMetrics.isNotEmpty) ...[
          const SizedBox(height: 18),
          _SubMetricsColumn(rows: slide.subMetrics, palette: palette),
        ],
        if (slide.footnote.isNotEmpty) ...[
          const SizedBox(height: 18),
          Text(slide.footnote, style: palette.bodyStyle(context, size: 14.5)),
        ],
      ],
    );
  }
}

/// 5. 24-Hour Activity Histogram — WCAG 1.4.11 compliant bars + accessible summary.
class _HourlyChartSlideView extends StatelessWidget {
  final CampaignSlide slide;
  final CampaignEditorialPalette palette;
  final bool reduceMotion;

  const _HourlyChartSlideView({
    required this.slide,
    required this.palette,
    required this.reduceMotion,
  });

  @override
  Widget build(BuildContext context) {
    final counts = slide.hourlyCounts.length == 24
        ? slide.hourlyCounts
        : List<int>.filled(24, 0);
    final maxCount = counts.fold<int>(1, math.max);
    final bool hasAny = counts.any((c) => c > 0);
    final chartSummary = slide.subtitle.isNotEmpty
        ? '${slide.title}. ${slide.subtitle}. ${slide.footnote}'
        : '${slide.title}. ${slide.footnote}';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (slide.kicker.isNotEmpty) ...[
          Text(slide.kicker, style: palette.kickerStyle(context)),
          const SizedBox(height: 8),
        ],
        Semantics(
          header: true,
          child: Text(slide.title, style: palette.titleStyle(context, size: 24)),
        ),
        if (slide.subtitle.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(
            slide.subtitle,
            style: palette.tabularValueStyle(
              context,
              size: 16,
              color: palette.accent,
            ),
          ),
        ],
        const SizedBox(height: 20),
        Semantics(
          label: chartSummary,
          excludeSemantics: true,
          child: TweenAnimationBuilder<double>(
            tween: Tween<double>(begin: reduceMotion ? 1.0 : 0.0, end: 1.0),
            duration: reduceMotion ? Duration.zero : const Duration(milliseconds: 380),
            curve: CampaignEditorialPalette.kCurve,
            builder: (context, progress, _) {
              return Container(
                padding: const EdgeInsets.fromLTRB(14, 16, 14, 12),
                decoration: BoxDecoration(
                  color: palette.background,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: palette.hairline, width: 1),
                ),
                child: Column(
                  children: [
                    SizedBox(
                      height: 120,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          for (int h = 0; h < 24; h++)
                            Expanded(
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 1.5),
                                child: Align(
                                  alignment: Alignment.bottomCenter,
                                  child: FractionallySizedBox(
                                    heightFactor: math.max(
                                      0.08,
                                      (counts[h] / maxCount) * progress,
                                    ),
                                    child: Container(
                                      decoration: BoxDecoration(
                                        color: (hasAny && h == slide.peakHour)
                                            ? palette.accent
                                            : palette.chartInactiveBar,
                                        borderRadius: BorderRadius.circular(2),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                    Container(height: 1, color: palette.hairline),
                    const SizedBox(height: 8),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text('00', style: palette.folioStyle(context)),
                        Text('06', style: palette.folioStyle(context)),
                        Text('12', style: palette.folioStyle(context)),
                        Text('18', style: palette.folioStyle(context)),
                        Text('23', style: palette.folioStyle(context)),
                      ],
                    ),
                  ],
                ),
              );
            },
          ),
        ),
        if (slide.footnote.isNotEmpty) ...[
          const SizedBox(height: 18),
          Text(slide.footnote, style: palette.bodyStyle(context, size: 14.5)),
        ],
      ],
    );
  }
}

/// 6. Top-N Ranked List with thin horizontal proportion bars & merged semantics.
class _TopListSlideView extends StatelessWidget {
  final CampaignSlide slide;
  final CampaignEditorialPalette palette;

  const _TopListSlideView({
    required this.slide,
    required this.palette,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (slide.kicker.isNotEmpty) ...[
          Text(slide.kicker, style: palette.kickerStyle(context)),
          const SizedBox(height: 8),
        ],
        Semantics(
          header: true,
          child: Text(slide.title, style: palette.titleStyle(context, size: 24)),
        ),
        const SizedBox(height: 20),
        for (int i = 0; i < slide.topItems.length; i++) ...[
          if (i > 0) const SizedBox(height: 14),
          _TopListRow(item: slide.topItems[i], palette: palette),
        ],
        if (slide.footnote.isNotEmpty) ...[
          const SizedBox(height: 18),
          Text(slide.footnote, style: palette.bodyStyle(context, size: 14.5)),
        ],
      ],
    );
  }
}

class _TopListRow extends StatelessWidget {
  final CampaignTopItem item;
  final CampaignEditorialPalette palette;

  const _TopListRow({required this.item, required this.palette});

  @override
  Widget build(BuildContext context) {
    return MergeSemantics(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 24),
                child: Text(
                  item.rank.toString().padLeft(2, '0'),
                  style: palette.folioStyle(context),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  item.label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: palette.tabularValueStyle(context, size: 15),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                item.value,
                style: palette.folioStyle(context).copyWith(color: palette.textSecondary),
              ),
            ],
          ),
          const SizedBox(height: 6),
          ExcludeSemantics(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: LinearProgressIndicator(
                value: item.share.clamp(0.05, 1.0),
                minHeight: 4,
                backgroundColor: palette.hairline,
                valueColor: AlwaysStoppedAnimation<Color>(
                  item.rank == 1 ? palette.accent : palette.chartInactiveBar,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 7. Media Showcase — renders real .tgs/.webp/.json stickers via [StickerMediaView] or emoji.
class _MediaShowcaseSlideView extends StatelessWidget {
  final CampaignSlide slide;
  final CampaignEditorialPalette palette;
  final bool reduceMotion;

  const _MediaShowcaseSlideView({
    required this.slide,
    required this.palette,
    required this.reduceMotion,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (slide.kicker.isNotEmpty) ...[
          Text(slide.kicker, style: palette.kickerStyle(context)),
          const SizedBox(height: 8),
        ],
        Semantics(
          header: true,
          child: Text(slide.title, style: palette.titleStyle(context, size: 24)),
        ),
        const SizedBox(height: 20),
        Center(
          child: Container(
            width: 164,
            height: 164,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: palette.background,
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: palette.hairline, width: 1),
            ),
            alignment: Alignment.center,
            child: slide.mediaUrl.isNotEmpty
                ? _CampaignMediaBox(
                    url: slide.mediaUrl,
                    kind: slide.mediaKind,
                    maxHeight: 132,
                    reduceMotion: reduceMotion,
                  )
                : FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      slide.emoji.isNotEmpty ? slide.emoji : '—',
                      style: const TextStyle(fontSize: 72, height: 1.1),
                    ),
                  ),
          ),
        ),
        if (slide.subtitle.isNotEmpty) ...[
          const SizedBox(height: 14),
          Center(
            child: Text(
              slide.subtitle,
              textAlign: TextAlign.center,
              style: palette.tabularValueStyle(context, size: 16),
            ),
          ),
        ],
        if (slide.subMetrics.isNotEmpty) ...[
          const SizedBox(height: 18),
          Container(height: 1, color: palette.hairline),
          const SizedBox(height: 14),
          _SubMetricsColumn(rows: slide.subMetrics, palette: palette),
        ],
        if (slide.footnote.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text(slide.footnote, style: palette.bodyStyle(context, size: 14.5)),
        ],
      ],
    );
  }
}

/// 8. Paper Receipt Slide — micro-habits & "sin receipt".
class _ReceiptListSlideView extends StatelessWidget {
  final CampaignSlide slide;
  final CampaignEditorialPalette palette;

  const _ReceiptListSlideView({
    required this.slide,
    required this.palette,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (slide.kicker.isNotEmpty) ...[
          Text(slide.kicker, style: palette.kickerStyle(context)),
          const SizedBox(height: 8),
        ],
        Semantics(
          header: true,
          child: Text(slide.title, style: palette.titleStyle(context, size: 24)),
        ),
        if (slide.subtitle.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(slide.subtitle, style: palette.bodyStyle(context, size: 14.5)),
        ],
        const SizedBox(height: 18),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: palette.background,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: palette.hairline, width: 1),
          ),
          child: Column(
            children: [
              for (int i = 0; i < slide.receiptRows.length; i++) ...[
                if (i > 0)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    child: Container(height: 1, color: palette.hairline),
                  ),
                MergeSemantics(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Expanded(
                        child: Text(
                          slide.receiptRows[i].label,
                          style: palette.bodyStyle(
                            context,
                            size: 14,
                            color: palette.textSecondary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Text(
                        slide.receiptRows[i].value,
                        style: palette.tabularValueStyle(
                          context,
                          size: 15,
                          color: palette.textPrimary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
        if (slide.receiptFooter.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text(slide.receiptFooter, style: palette.bodyStyle(context, size: 14)),
        ],
      ],
    );
  }
}

/// 9. Archetype Diagnosis Poster + Accessible Privacy Toggle + Capsule CTA Buttons.
class _ArchetypeSummarySlideView extends StatelessWidget {
  final CampaignSlide slide;
  final CampaignEditorialPalette palette;
  final bool hideTopPeer;
  final ValueChanged<bool>? onHideTopPeerChanged;
  final GlobalKey? shareBoundaryKey;
  final CampaignRewardInfo? reward;
  final bool isClaimingReward;
  final void Function(CampaignAction action) onAction;

  const _ArchetypeSummarySlideView({
    required this.slide,
    required this.palette,
    required this.hideTopPeer,
    required this.onAction,
    this.onHideTopPeerChanged,
    this.shareBoundaryKey,
    this.reward,
    this.isClaimingReward = false,
  });

  @override
  Widget build(BuildContext context) {
    final shareData = slide.shareData;
    final hasTopPeer = shareData != null && shareData.topPeerName.isNotEmpty;
    final hideLabel = context.trOr(
      'campaigns_hide_top_peer',
      'Скрыть имя собеседника на карточке',
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (slide.kicker.isNotEmpty) ...[
          Text(slide.kicker, style: palette.kickerStyle(context)),
          const SizedBox(height: 10),
        ],
        if (shareData != null)
          RepaintBoundary(
            key: shareBoundaryKey,
            child: CampaignSharePosterCard(
              data: shareData,
              hideTopPeer: hideTopPeer,
              palette: palette,
            ),
          )
        else ...[
          Semantics(
            header: true,
            child: Text(slide.title, style: palette.titleStyle(context, size: 26)),
          ),
          const SizedBox(height: 8),
          Text(slide.subtitle, style: palette.bodyStyle(context)),
        ],
        if (hasTopPeer && onHideTopPeerChanged != null) ...[
          const SizedBox(height: 8),
          MergeSemantics(
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () => onHideTopPeerChanged!(!hideTopPeer),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 48),
                  child: Row(
                    children: [
                      Checkbox(
                        value: hideTopPeer,
                        onChanged: (v) => onHideTopPeerChanged!(v ?? false),
                        activeColor: palette.accent,
                        checkColor: palette.onAccent,
                        side: BorderSide(color: palette.textMuted, width: 1.6),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(5),
                        ),
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          hideLabel,
                          style: palette.bodyStyle(
                            context,
                            size: 13.5,
                            color: palette.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
        if (reward != null && reward!.description.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(
            reward!.description,
            style: palette.bodyStyle(
              context,
              size: 12.5,
              color: palette.textMuted,
            ),
          ),
        ],
        if (slide.actions.isNotEmpty) ...[
          const SizedBox(height: 14),
          _ActionButtonsBar(
            actions: slide.actions,
            palette: palette,
            reward: reward,
            isClaimingReward: isClaimingReward,
            onAction: onAction,
          ),
        ],
      ],
    );
  }
}

/// Forward-compatible fallback renderer for unknown future slide types or markdown notices.
class _FallbackSlideView extends StatelessWidget {
  final CampaignSlide slide;
  final CampaignEditorialPalette palette;
  final bool reduceMotion;
  final void Function(CampaignAction action) onAction;

  const _FallbackSlideView({
    required this.slide,
    required this.palette,
    required this.reduceMotion,
    required this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (slide.kicker.isNotEmpty) ...[
          Text(slide.kicker, style: palette.kickerStyle(context)),
          const SizedBox(height: 8),
        ],
        if (slide.title.isNotEmpty) ...[
          Semantics(
            header: true,
            child: Text(slide.title, style: palette.titleStyle(context, size: 24)),
          ),
          const SizedBox(height: 12),
        ],
        if (slide.mediaUrl.isNotEmpty) ...[
          _CampaignMediaBox(
            url: slide.mediaUrl,
            kind: slide.mediaKind,
            maxHeight: 160,
            reduceMotion: reduceMotion,
          ),
          const SizedBox(height: 14),
        ],
        if (slide.bodyMarkdown.isNotEmpty)
          MarkdownBody(
            data: slide.bodyMarkdown,
            styleSheet: MarkdownStyleSheet(
              p: palette.bodyStyle(context, size: 15),
              strong: palette.tabularValueStyle(context, size: 15),
            ),
          )
        else if (slide.subtitle.isNotEmpty)
          Text(slide.subtitle, style: palette.bodyStyle(context, size: 15)),
        if (slide.actions.isNotEmpty) ...[
          const SizedBox(height: 18),
          _ActionButtonsBar(
            actions: slide.actions,
            palette: palette,
            onAction: onAction,
          ),
        ],
      ],
    );
  }
}

class _SubMetricsColumn extends StatelessWidget {
  final List<CampaignReceiptRow> rows;
  final CampaignEditorialPalette palette;

  const _SubMetricsColumn({required this.rows, required this.palette});

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        for (int i = 0; i < rows.length; i++) ...[
          if (i > 0) const SizedBox(height: 10),
          MergeSemantics(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Text(
                    rows[i].label,
                    style: palette.bodyStyle(
                      context,
                      size: 14,
                      color: palette.textMuted,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Text(
                  rows[i].value,
                  style: palette.tabularValueStyle(context, size: 15),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _CampaignMediaBox extends StatelessWidget {
  final String url;
  final String kind;
  final double maxHeight;
  final bool reduceMotion;

  const _CampaignMediaBox({
    required this.url,
    required this.kind,
    this.maxHeight = 160,
    this.reduceMotion = false,
  });

  @override
  Widget build(BuildContext context) {
    final resolved = CampaignService.resolveAssetUrl(url);
    if (resolved.isEmpty) return const SizedBox.shrink();
    final lower = resolved.toLowerCase();
    final fmt = kind.trim().toLowerCase();

    // Render stickers (including .tgs gzipped Lottie, .webp, animated_webp, .gif) via StickerMediaView
    if (fmt == 'tgs' ||
        fmt == 'sticker' ||
        fmt == 'webp' ||
        lower.endsWith('.tgs') ||
        lower.endsWith('.webp')) {
      return ExcludeSemantics(
        child: StickerMediaView(
          fileUrl: resolved,
          format: fmt == 'sticker' ? 'webp' : (fmt.isNotEmpty ? fmt : 'webp'),
          width: maxHeight,
          height: maxHeight,
          animate: !reduceMotion,
          repeat: !reduceMotion,
          fit: BoxFit.contain,
        ),
      );
    }

    if (fmt == 'lottie' || lower.endsWith('.json')) {
      return ExcludeSemantics(
        child: SizedBox(
          height: maxHeight,
          child: Lottie.network(
            resolved,
            fit: BoxFit.contain,
            animate: !reduceMotion,
            repeat: !reduceMotion,
            errorBuilder: (_, __, ___) => const SizedBox.shrink(),
          ),
        ),
      );
    }

    return ExcludeSemantics(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: CachedNetworkImage(
            imageUrl: resolved,
            httpHeaders: AppConfig.authHeadersForUrl(resolved),
            fit: BoxFit.contain,
            errorWidget: (_, __, ___) => const SizedBox.shrink(),
          ),
        ),
      ),
    );
  }
}

class _ActionButtonsBar extends StatelessWidget {
  final List<CampaignAction> actions;
  final CampaignEditorialPalette palette;
  final CampaignRewardInfo? reward;
  final bool isClaimingReward;
  final void Function(CampaignAction action) onAction;

  const _ActionButtonsBar({
    required this.actions,
    required this.palette,
    required this.onAction,
    this.reward,
    this.isClaimingReward = false,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (int i = 0; i < actions.length; i++) ...[
          if (i > 0) const SizedBox(height: 10),
          _buildButton(context, actions[i]),
        ],
      ],
    );
  }

  Widget _buildButton(BuildContext context, CampaignAction action) {
    final bool isClaim = action.type == 'claim_reward';
    final bool alreadyClaimed = isClaim && (reward?.claimed == true);
    final bool isPrimary = action.style == 'primary';
    final String label = isClaim && reward != null
        ? (alreadyClaimed && reward!.claimedLabel.isNotEmpty
            ? reward!.claimedLabel
            : (!alreadyClaimed && reward!.claimLabel.isNotEmpty
                ? reward!.claimLabel
                : action.label))
        : action.label;

    final Color bg = isPrimary ? palette.accent : palette.background;
    final Color fg = isPrimary
        ? palette.onAccent
        : (alreadyClaimed ? palette.textSecondary : palette.textPrimary);
    final loadingLabel = context.trOr('campaigns_loading', 'Загрузка...');

    return Semantics(
      button: true,
      enabled: !(isClaim && isClaimingReward),
      label: label,
      child: Material(
        color: bg,
        shape: StadiumBorder(
          side: isPrimary
              ? BorderSide.none
              : BorderSide(color: palette.hairline, width: 1),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: (isClaim && isClaimingReward) ? null : () => onAction(action),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
              child: Center(
                child: (isClaim && isClaimingReward)
                    ? SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: fg,
                          semanticsLabel: loadingLabel,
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
}
