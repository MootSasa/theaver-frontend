import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;
import 'package:lottie/lottie.dart';

import '../../l10n/app_localizations.dart';
import '../../models/campaign_models.dart';
import '../../services/campaign_service.dart';
import '../../utils/image_utils.dart';
import 'campaign_editorial_tokens.dart';
import 'campaign_share_card.dart';

/// Dispatcher rendering any server-driven [CampaignSlide] with strict editorial craft.
///
/// Unknown future slide types gracefully degrade to [_FallbackSlideView] so old
/// app versions never crash when the server introduces new slide layouts.
class CampaignSlideBody extends StatelessWidget {
  final CampaignSlide slide;
  final CampaignEditorialPalette palette;
  final bool reduceMotion;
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
    this.hideTopPeer = false,
    this.onHideTopPeerChanged,
    this.shareBoundaryKey,
    this.reward,
    this.isClaimingReward = false,
    this.onQuizRevealed,
  });

  @override
  Widget build(BuildContext context) {
    switch (slide.type) {
      case 'hero':
        return _HeroSlideView(slide: slide, palette: palette, onAction: onAction);
      case 'stat_counter':
        return _StatCounterSlideView(
          slide: slide,
          palette: palette,
          reduceMotion: reduceMotion,
        );
      case 'quiz_reveal':
        return _QuizRevealSlideView(
          slide: slide,
          palette: palette,
          onRevealed: onQuizRevealed,
        );
      case 'voice_artifact':
        return _VoiceArtifactSlideView(slide: slide, palette: palette);
      case 'hourly_chart':
        return _HourlyChartSlideView(
          slide: slide,
          palette: palette,
          reduceMotion: reduceMotion,
        );
      case 'top_list':
        return _TopListSlideView(slide: slide, palette: palette);
      case 'media_showcase':
        return _MediaShowcaseSlideView(slide: slide, palette: palette);
      case 'receipt_list':
        return _ReceiptListSlideView(slide: slide, palette: palette);
      case 'archetype_summary':
        return _ArchetypeSummarySlideView(
          slide: slide,
          palette: palette,
          hideTopPeer: hideTopPeer,
          onHideTopPeerChanged: onHideTopPeerChanged,
          shareBoundaryKey: shareBoundaryKey,
          reward: reward,
          isClaimingReward: isClaimingReward,
          onAction: onAction,
        );
      default:
        return _FallbackSlideView(
          slide: slide,
          palette: palette,
          onAction: onAction,
        );
    }
  }
}

/// 1. Cover / Hero Slide — oversized quiet editorial typography + user avatar.
class _HeroSlideView extends StatelessWidget {
  final CampaignSlide slide;
  final CampaignEditorialPalette palette;
  final void Function(CampaignAction action) onAction;

  const _HeroSlideView({
    required this.slide,
    required this.palette,
    required this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    final avatarProvider =
        slide.avatarUrl.isNotEmpty ? avatarImageProvider(slide.avatarUrl) : null;
    final initial = slide.metricUnit.trim().isNotEmpty
        ? slide.metricUnit.trim()[0].toUpperCase()
        : '?';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Spacer(flex: 2),
        if (slide.kicker.isNotEmpty) ...[
          Text(slide.kicker, style: palette.kickerStyle(context)),
          const SizedBox(height: 12),
        ],
        if (slide.title.isNotEmpty)
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              slide.title,
              style: palette.displayNumberStyle(
                context,
                size: slide.title.length <= 6 ? 88 : 42,
              ),
            ),
          ),
        const SizedBox(height: 20),
        Container(height: 1, color: palette.hairline),
        const SizedBox(height: 20),
        if (slide.metricUnit.isNotEmpty) ...[
          Row(
            children: [
              CircleAvatar(
                radius: 20,
                backgroundColor: palette.surface,
                backgroundImage: avatarProvider,
                child: avatarProvider == null
                    ? Text(
                        initial,
                        style: palette.tabularValueStyle(
                          context,
                          size: 15,
                          color: palette.textPrimary,
                        ),
                      )
                    : null,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  slide.metricUnit,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: palette.tabularValueStyle(context, size: 16),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
        ],
        if (slide.subtitle.isNotEmpty) ...[
          Text(slide.subtitle, style: palette.titleStyle(context, size: 24)),
          const SizedBox(height: 10),
        ],
        if (slide.footnote.isNotEmpty)
          Text(slide.footnote, style: palette.bodyStyle(context, size: 14.5)),
        if (slide.mediaUrl.isNotEmpty) ...[
          const SizedBox(height: 20),
          _CampaignMediaBox(
            url: slide.mediaUrl,
            kind: slide.mediaKind,
            maxHeight: 160,
          ),
        ],
        const Spacer(flex: 3),
        if (slide.actions.isNotEmpty) ...[
          _ActionButtonsBar(
            actions: slide.actions,
            palette: palette,
            onAction: onAction,
          ),
          const SizedBox(height: 12),
        ],
        if (slide.receiptFooter.isNotEmpty)
          Text(
            slide.receiptFooter,
            style: palette.folioStyle(context),
          ),
      ],
    );
  }
}

/// 2. Stat Counter Slide — one quiet numerical count-up + hairline breakdown.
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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Spacer(flex: 2),
        if (slide.kicker.isNotEmpty) ...[
          Text(slide.kicker, style: palette.kickerStyle(context)),
          const SizedBox(height: 8),
        ],
        if (slide.title.isNotEmpty) ...[
          Text(slide.title, style: palette.titleStyle(context, size: 22)),
          const SizedBox(height: 24),
        ],
        TweenAnimationBuilder<double>(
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
                style: palette.displayNumberStyle(context, size: 68),
              ),
            );
          },
        ),
        if (slide.metricUnit.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(
            slide.metricUnit,
            style: palette.bodyStyle(context, size: 16, color: palette.textMuted),
          ),
        ],
        if (slide.subMetrics.isNotEmpty) ...[
          const SizedBox(height: 28),
          Container(height: 1, color: palette.hairline),
          const SizedBox(height: 16),
          _SubMetricsColumn(rows: slide.subMetrics, palette: palette),
        ],
        const Spacer(flex: 3),
        if (slide.footnote.isNotEmpty)
          Text(slide.footnote, style: palette.bodyStyle(context, size: 14.5)),
      ],
    );
  }
}

/// 3. Interactive Quiz Reveal — 3 real chats from the user's year, quiet tactile reveal.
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

  @override
  void didUpdateWidget(covariant _QuizRevealSlideView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.slide.id != widget.slide.id) {
      _selectedId = null;
    }
  }

  void _selectOption(CampaignQuizOption option) {
    if (_selectedId != null) return;
    HapticFeedback.selectionClick();
    setState(() => _selectedId = option.id);
    widget.onRevealed?.call();
  }

  @override
  Widget build(BuildContext context) {
    final palette = widget.palette;
    final revealed = _selectedId != null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Spacer(flex: 1),
        if (widget.slide.kicker.isNotEmpty) ...[
          Text(widget.slide.kicker, style: palette.kickerStyle(context)),
          const SizedBox(height: 8),
        ],
        Text(widget.slide.title, style: palette.titleStyle(context, size: 26)),
        if (widget.slide.subtitle.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(widget.slide.subtitle, style: palette.bodyStyle(context, size: 14.5)),
        ],
        const SizedBox(height: 24),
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
        const SizedBox(height: 20),
        AnimatedOpacity(
          opacity: revealed ? 1.0 : 0.0,
          duration: CampaignEditorialPalette.kSlideFade,
          curve: CampaignEditorialPalette.kCurve,
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: palette.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: palette.hairline, width: 1),
            ),
            child: Text(
              widget.slide.quizRevealMsg,
              style: palette.bodyStyle(
                context,
                size: 14,
                color: palette.textPrimary,
              ),
            ),
          ),
        ),
        const Spacer(flex: 2),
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
    final bool dimOther = revealed && !option.isCorrect && !isSelected;

    final Color borderColor = highlightWinner
        ? palette.accent
        : (isSelected ? palette.textSecondary : palette.hairline);

    return AnimatedOpacity(
      opacity: dimOther ? 0.45 : 1.0,
      duration: CampaignEditorialPalette.kSlideFade,
      curve: CampaignEditorialPalette.kCurve,
      child: Material(
        color: highlightWinner
            ? palette.accent.withValues(alpha: palette.isDark ? 0.16 : 0.10)
            : palette.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: borderColor, width: highlightWinner ? 1.5 : 1),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: revealed ? null : onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              children: [
                CircleAvatar(
                  radius: 18,
                  backgroundColor: palette.background,
                  backgroundImage: avatarProvider,
                  child: avatarProvider == null
                      ? Text(
                          initial,
                          style: palette.tabularValueStyle(
                            context,
                            size: 14,
                            color: palette.textPrimary,
                          ),
                        )
                      : null,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    option.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: palette.tabularValueStyle(context, size: 15),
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
                  const SizedBox(width: 8),
                  iconoir.Check(width: 16, height: 16, color: palette.accent),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 4. Voice & Round Video Artifact — miniature authentic Theaver voice message bubble.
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
      children: [
        const Spacer(flex: 2),
        if (slide.kicker.isNotEmpty) ...[
          Text(slide.kicker, style: palette.kickerStyle(context)),
          const SizedBox(height: 8),
        ],
        Text(slide.title, style: palette.titleStyle(context, size: 24)),
        const SizedBox(height: 24),

        // Real-world product artifact: clean tactile voice-note card
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: palette.surface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: palette.hairline, width: 1),
          ),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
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
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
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
                                          : palette.textMuted.withValues(alpha: 0.45),
                                      borderRadius: BorderRadius.circular(2),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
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
          const SizedBox(height: 24),
          _SubMetricsColumn(rows: slide.subMetrics, palette: palette),
        ],
        const Spacer(flex: 3),
        if (slide.footnote.isNotEmpty)
          Text(slide.footnote, style: palette.bodyStyle(context, size: 14.5)),
      ],
    );
  }
}

/// 5. 24-Hour Architectural Histogram — muted neutral bars, single peak bar in accent.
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

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Spacer(flex: 2),
        if (slide.kicker.isNotEmpty) ...[
          Text(slide.kicker, style: palette.kickerStyle(context)),
          const SizedBox(height: 8),
        ],
        Text(slide.title, style: palette.titleStyle(context, size: 24)),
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
        const SizedBox(height: 28),

        // Clean 24-bar histogram
        TweenAnimationBuilder<double>(
          tween: Tween<double>(begin: reduceMotion ? 1.0 : 0.0, end: 1.0),
          duration: reduceMotion ? Duration.zero : const Duration(milliseconds: 380),
          curve: CampaignEditorialPalette.kCurve,
          builder: (context, progress, _) {
            return Container(
              padding: const EdgeInsets.fromLTRB(14, 18, 14, 12),
              decoration: BoxDecoration(
                color: palette.surface,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: palette.hairline, width: 1),
              ),
              child: Column(
                children: [
                  SizedBox(
                    height: 132,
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
                                    0.06,
                                    (counts[h] / maxCount) * progress,
                                  ),
                                  child: Container(
                                    decoration: BoxDecoration(
                                      color: h == slide.peakHour
                                          ? palette.accent
                                          : palette.textMuted.withValues(alpha: 0.35),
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
        const Spacer(flex: 3),
        if (slide.footnote.isNotEmpty)
          Text(slide.footnote, style: palette.bodyStyle(context, size: 14.5)),
      ],
    );
  }
}

/// 6. Top-N Ranked List with thin horizontal proportion bars.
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
      children: [
        const Spacer(flex: 2),
        if (slide.kicker.isNotEmpty) ...[
          Text(slide.kicker, style: palette.kickerStyle(context)),
          const SizedBox(height: 8),
        ],
        Text(slide.title, style: palette.titleStyle(context, size: 24)),
        const SizedBox(height: 24),
        for (int i = 0; i < slide.topItems.length; i++) ...[
          if (i > 0) const SizedBox(height: 14),
          _TopListRow(item: slide.topItems[i], palette: palette),
        ],
        const Spacer(flex: 3),
        if (slide.footnote.isNotEmpty)
          Text(slide.footnote, style: palette.bodyStyle(context, size: 14.5)),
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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            SizedBox(
              width: 24,
              child: Text(
                item.rank.toString().padLeft(2, '0'),
                style: palette.folioStyle(context),
              ),
            ),
            Expanded(
              child: Text(
                item.label,
                maxLines: 1,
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
        ClipRRect(
          borderRadius: BorderRadius.circular(2),
          child: LinearProgressIndicator(
            value: item.share.clamp(0.05, 1.0),
            minHeight: 4,
            backgroundColor: palette.hairline,
            valueColor: AlwaysStoppedAnimation<Color>(
              item.rank == 1 ? palette.accent : palette.textMuted,
            ),
          ),
        ),
      ],
    );
  }
}

/// 7. Media Showcase — real favorite sticker or user reaction on calm matte space.
class _MediaShowcaseSlideView extends StatelessWidget {
  final CampaignSlide slide;
  final CampaignEditorialPalette palette;

  const _MediaShowcaseSlideView({
    required this.slide,
    required this.palette,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Spacer(flex: 2),
        if (slide.kicker.isNotEmpty) ...[
          Text(slide.kicker, style: palette.kickerStyle(context)),
          const SizedBox(height: 8),
        ],
        Text(slide.title, style: palette.titleStyle(context, size: 24)),
        const SizedBox(height: 28),
        Center(
          child: Container(
            width: 176,
            height: 176,
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: palette.surface,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: palette.hairline, width: 1),
            ),
            alignment: Alignment.center,
            child: slide.mediaUrl.isNotEmpty
                ? _CampaignMediaBox(
                    url: slide.mediaUrl,
                    kind: slide.mediaKind,
                    maxHeight: 140,
                  )
                : Text(
                    slide.emoji.isNotEmpty ? slide.emoji : '—',
                    style: const TextStyle(fontSize: 76, height: 1.1),
                  ),
          ),
        ),
        if (slide.subtitle.isNotEmpty) ...[
          const SizedBox(height: 16),
          Center(
            child: Text(
              slide.subtitle,
              style: palette.tabularValueStyle(context, size: 16),
            ),
          ),
        ],
        if (slide.subMetrics.isNotEmpty) ...[
          const SizedBox(height: 24),
          Container(height: 1, color: palette.hairline),
          const SizedBox(height: 14),
          _SubMetricsColumn(rows: slide.subMetrics, palette: palette),
        ],
        const Spacer(flex: 3),
      ],
    );
  }
}

/// 8. Paper Receipt Slide — minimalist dotted-leader receipt for micro-habits & global totals.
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
      children: [
        const Spacer(flex: 1),
        if (slide.kicker.isNotEmpty) ...[
          Text(slide.kicker, style: palette.kickerStyle(context)),
          const SizedBox(height: 8),
        ],
        Text(slide.title, style: palette.titleStyle(context, size: 24)),
        if (slide.subtitle.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(slide.subtitle, style: palette.bodyStyle(context, size: 14.5)),
        ],
        const SizedBox(height: 22),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: palette.surface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: palette.hairline, width: 1),
          ),
          child: Column(
            children: [
              for (int i = 0; i < slide.receiptRows.length; i++) ...[
                if (i > 0)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 11),
                    child: Container(height: 1, color: palette.hairline),
                  ),
                Row(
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
                        size: 15.5,
                        color: palette.textPrimary,
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
        const Spacer(flex: 2),
        if (slide.receiptFooter.isNotEmpty)
          Text(slide.receiptFooter, style: palette.bodyStyle(context, size: 14)),
      ],
    );
  }
}

/// 9. Archetype Summary Poster + Privacy Toggle + Share & Claim Reward buttons.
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

    return SingleChildScrollView(
      physics: const BouncingScrollPhysics(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (slide.kicker.isNotEmpty) ...[
            Text(slide.kicker, style: palette.kickerStyle(context)),
            const SizedBox(height: 12),
          ],
          if (shareData != null)
            RepaintBoundary(
              key: shareBoundaryKey,
              child: CampaignSharePosterCard(
                data: shareData,
                hideTopPeer: hideTopPeer,
                palette: CampaignEditorialPalette.paper,
              ),
            )
          else ...[
            Text(slide.title, style: palette.titleStyle(context, size: 28)),
            const SizedBox(height: 8),
            Text(slide.subtitle, style: palette.bodyStyle(context)),
          ],
          if (hasTopPeer && onHideTopPeerChanged != null) ...[
            const SizedBox(height: 12),
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => onHideTopPeerChanged!(!hideTopPeer),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  children: [
                    SizedBox(
                      width: 22,
                      height: 22,
                      child: Checkbox(
                        value: hideTopPeer,
                        onChanged: (v) => onHideTopPeerChanged!(v ?? false),
                        activeColor: palette.accent,
                        checkColor: palette.onAccent,
                        side: BorderSide(color: palette.textMuted, width: 1.5),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(5),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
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
          ],
          if (reward != null && reward!.description.isNotEmpty) ...[
            const SizedBox(height: 10),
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
            const SizedBox(height: 16),
            _ActionButtonsBar(
              actions: slide.actions,
              palette: palette,
              reward: reward,
              isClaimingReward: isClaimingReward,
              onAction: onAction,
            ),
          ],
        ],
      ),
    );
  }
}

/// Forward-compatible fallback renderer for unknown future slide types or markdown notices.
class _FallbackSlideView extends StatelessWidget {
  final CampaignSlide slide;
  final CampaignEditorialPalette palette;
  final void Function(CampaignAction action) onAction;

  const _FallbackSlideView({
    required this.slide,
    required this.palette,
    required this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Spacer(flex: 1),
        if (slide.kicker.isNotEmpty) ...[
          Text(slide.kicker, style: palette.kickerStyle(context)),
          const SizedBox(height: 8),
        ],
        if (slide.title.isNotEmpty) ...[
          Text(slide.title, style: palette.titleStyle(context, size: 26)),
          const SizedBox(height: 12),
        ],
        if (slide.mediaUrl.isNotEmpty) ...[
          _CampaignMediaBox(
            url: slide.mediaUrl,
            kind: slide.mediaKind,
            maxHeight: 180,
          ),
          const SizedBox(height: 16),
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
          Text(slide.subtitle, style: palette.bodyStyle(context, size: 15.5)),
        const Spacer(flex: 2),
        if (slide.actions.isNotEmpty)
          _ActionButtonsBar(
            actions: slide.actions,
            palette: palette,
            onAction: onAction,
          ),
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
          Row(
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
        ],
      ],
    );
  }
}

class _CampaignMediaBox extends StatelessWidget {
  final String url;
  final String kind;
  final double maxHeight;

  const _CampaignMediaBox({
    required this.url,
    required this.kind,
    this.maxHeight = 160,
  });

  @override
  Widget build(BuildContext context) {
    final resolved = CampaignService.resolveAssetUrl(url);
    if (resolved.isEmpty) return const SizedBox.shrink();
    final lower = resolved.toLowerCase();
    if (kind == 'lottie' || lower.endsWith('.json')) {
      return SizedBox(
        height: maxHeight,
        child: Lottie.network(
          resolved,
          fit: BoxFit.contain,
          repeat: true,
          errorBuilder: (_, __, ___) => const SizedBox.shrink(),
        ),
      );
    }
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: CachedNetworkImage(
          imageUrl: resolved,
          fit: BoxFit.contain,
          errorWidget: (_, __, ___) => const SizedBox.shrink(),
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

    final Color bg = isPrimary
        ? palette.accent
        : palette.surface;
    final Color fg = isPrimary
        ? palette.onAccent
        : (alreadyClaimed ? palette.textMuted : palette.textPrimary);

    return SizedBox(
      height: 48,
      child: Material(
        color: bg,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: isPrimary
              ? BorderSide.none
              : BorderSide(color: palette.hairline, width: 1),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: (isClaim && isClaimingReward) ? null : () => onAction(action),
          child: Center(
            child: (isClaim && isClaimingReward)
                ? SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: fg,
                    ),
                  )
                : Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (alreadyClaimed) ...[
                        iconoir.Check(width: 16, height: 16, color: fg),
                        const SizedBox(width: 6),
                      ],
                      Text(
                        label,
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              color: fg,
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
