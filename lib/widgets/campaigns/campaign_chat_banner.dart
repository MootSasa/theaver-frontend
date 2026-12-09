import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;

import '../../l10n/app_localizations.dart';
import '../../models/campaign_models.dart';
import '../design_system/theav_design_system.dart';
import 'campaign_editorial_tokens.dart';

/// Quiet, native-themed banner embedded at the top of the chat list.
///
/// Adapts directly to the user's active [TheavPalette] & [TheavSurfaceStyle],
/// separates primary action & dismiss button as clean sibling semantics nodes,
/// and enforces >= 48x48 touch targets.
class CampaignChatBanner extends StatefulWidget {
  final CampaignSummary campaign;
  final VoidCallback onOpen;
  final VoidCallback onDismiss;
  final VoidCallback? onVisible;

  const CampaignChatBanner({
    super.key,
    required this.campaign,
    required this.onOpen,
    required this.onDismiss,
    this.onVisible,
  });

  @override
  State<CampaignChatBanner> createState() => _CampaignChatBannerState();
}

class _CampaignChatBannerState extends State<CampaignChatBanner> {
  bool _reportedVisible = false;
  bool _isPressed = false;

  @override
  void initState() {
    super.initState();
    _reportVisibleOnce();
  }

  @override
  void didUpdateWidget(covariant CampaignChatBanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.campaign.slug != widget.campaign.slug) {
      _reportedVisible = false;
      _reportVisibleOnce();
    }
  }

  void _reportVisibleOnce() {
    if (_reportedVisible) return;
    _reportedVisible = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onVisible?.call();
    });
  }

  Widget _buildLeadingIcon(String iconName, Color color) {
    switch (iconName.trim().toLowerCase()) {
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
    final banner = widget.campaign.banner;
    if (banner == null || banner.title.isEmpty) {
      return const SizedBox.shrink();
    }

    final surfaceStyle = TheavSurfaceStyle.of(context);
    final dyn = CampaignEditorialPalette.fromContext(
      context,
      serverAccentHex: banner.accentColorHex,
    );
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final textScale = MediaQuery.textScalerOf(context).scale(1.0);
    final int maxLines = textScale > 1.25 ? 2 : 1;
    final closeLabel = context.trOr('common_close', 'Закрыть');

    final String actionType = banner.actionType.trim().toLowerCase();
    final bool hasExplicitAction =
        actionType.isNotEmpty && actionType != 'banner_only' && actionType != 'none';
    final bool isInteractive = widget.campaign.campaignKind != 'banner_only'
        ? actionType != 'banner_only' && actionType != 'none'
        : hasExplicitAction;

    final Widget mainBody = Padding(
      padding: EdgeInsets.fromLTRB(12, 10, banner.dismissible ? 4 : 12, 10),
      child: Row(
        children: [
          ExcludeSemantics(
            child: Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: dyn.accent.withValues(alpha: surfaceStyle.isDark ? 0.18 : 0.11),
                borderRadius: BorderRadius.circular(10),
              ),
              alignment: Alignment.center,
              child: _buildLeadingIcon(banner.iconName, dyn.accent),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  banner.title,
                  maxLines: maxLines,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                        color: dyn.textPrimary,
                        height: 1.22,
                      ),
                ),
                if (banner.subtitle.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    banner.subtitle,
                    maxLines: maxLines,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w400,
                          color: dyn.textMuted,
                          height: 1.25,
                        ),
                  ),
                ],
              ],
            ),
          ),
          if (isInteractive) ...[
            const SizedBox(width: 6),
            ExcludeSemantics(
              child: iconoir.NavArrowRight(
                width: 16,
                height: 16,
                color: dyn.textMuted,
              ),
            ),
          ],
        ],
      ),
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
      child: AnimatedScale(
        scale: (_isPressed && !reduceMotion) ? 0.985 : 1.0,
        duration: CampaignEditorialPalette.kPressDuration,
        curve: CampaignEditorialPalette.kCurve,
        child: Material(
          color: surfaceStyle.cardSurface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: surfaceStyle.hairlineBorder, width: 0.8),
          ),
          clipBehavior: Clip.antiAlias,
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(width: 3, color: dyn.accent),
                Expanded(
                  child: isInteractive
                      ? MergeSemantics(
                          child: Semantics(
                            button: true,
                            child: InkWell(
                              onTap: () {
                                HapticFeedback.selectionClick();
                                widget.onOpen();
                              },
                              onHighlightChanged: (v) {
                                if (_isPressed != v) setState(() => _isPressed = v);
                              },
                              child: mainBody,
                            ),
                          ),
                        )
                      : MergeSemantics(child: mainBody),
                ),
                if (banner.dismissible)
                  Semantics(
                    container: true,
                    button: true,
                    label: closeLabel,
                    child: Tooltip(
                      message: closeLabel,
                      excludeFromSemantics: true,
                      child: SizedBox(
                        width: 48,
                        height: 48,
                        child: InkResponse(
                          onTap: () {
                            HapticFeedback.selectionClick();
                            widget.onDismiss();
                          },
                          radius: 22,
                          child: Center(
                            child: ExcludeSemantics(
                              child: iconoir.Xmark(
                                width: 16,
                                height: 16,
                                color: dyn.textMuted,
                              ),
                            ),
                          ),
                        ),
                      ),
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
