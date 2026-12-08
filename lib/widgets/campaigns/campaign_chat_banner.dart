import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;

import '../../l10n/app_localizations.dart';
import '../../models/campaign_models.dart';
import '../design_system/theav_design_system.dart';
import 'campaign_editorial_tokens.dart';

/// Quiet, tactile editorial banner embedded at the top of the chat list.
///
/// Designed without AI tropes: flat themed surface, 1px hairline border,
/// subtle 3px accent strip on the leading edge, single line icon (`iconoir`),
/// and accessible 44x44 dismiss target.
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
    final palette = surfaceStyle.palette;
    final accent = CampaignEditorialPalette.parseAccentHex(
      banner.accentColorHex,
      palette.primary,
    );
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final closeLabel = context.trOr('common_close', 'Закрыть');

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
      child: AnimatedScale(
        scale: (_isPressed && !reduceMotion) ? 0.985 : 1.0,
        duration: CampaignEditorialPalette.kPressDuration,
        curve: CampaignEditorialPalette.kCurve,
        child: Material(
          color: surfaceStyle.cardSurface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: surfaceStyle.hairlineBorder, width: 1),
          ),
          clipBehavior: Clip.antiAlias,
          child: Semantics(
            button: true,
            label: '${banner.title}. ${banner.subtitle}',
            child: InkWell(
              onTap: () {
                HapticFeedback.selectionClick();
                widget.onOpen();
              },
              onHighlightChanged: (v) {
                if (_isPressed != v) setState(() => _isPressed = v);
              },
              child: IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(width: 3, color: accent),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
                        child: Row(
                          children: [
                            Container(
                              width: 34,
                              height: 34,
                              decoration: BoxDecoration(
                                color: accent.withValues(alpha: surfaceStyle.isDark ? 0.16 : 0.10),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              alignment: Alignment.center,
                              child: _buildLeadingIcon(banner.iconName, accent),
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
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                                          fontSize: 14.5,
                                          fontWeight: FontWeight.w600,
                                          color: palette.onSurface,
                                          height: 1.2,
                                        ),
                                  ),
                                  if (banner.subtitle.isNotEmpty) ...[
                                    const SizedBox(height: 2),
                                    Text(
                                      banner.subtitle,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w400,
                                            color: palette.subtext,
                                            height: 1.25,
                                          ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                            const SizedBox(width: 4),
                            iconoir.NavArrowRight(
                              width: 16,
                              height: 16,
                              color: palette.subtext,
                            ),
                            if (banner.dismissible)
                              Semantics(
                                button: true,
                                label: closeLabel,
                                child: SizedBox(
                                  width: 44,
                                  height: 44,
                                  child: InkResponse(
                                    onTap: () {
                                      HapticFeedback.selectionClick();
                                      widget.onDismiss();
                                    },
                                    radius: 20,
                                    child: Center(
                                      child: iconoir.Xmark(
                                        width: 16,
                                        height: 16,
                                        color: palette.subtext,
                                      ),
                                    ),
                                  ),
                                ),
                              )
                            else
                              const SizedBox(width: 8),
                          ],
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
