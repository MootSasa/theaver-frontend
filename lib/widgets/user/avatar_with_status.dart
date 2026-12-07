import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/profile_customization.dart';
import '../../models/theav_theme.dart';
import '../../services/contacts_service.dart';
import '../../services/peer_customization_cache.dart';
import '../../services/presence_store.dart';
import '../../services/websocket_service.dart';
import '../../utils/image_utils.dart';
import 'avatar_decoration_frame.dart';

/// Computes a GPU-friendly single-path subtractive cutout for bottom-right
/// avatar corner badges (online dot, active call badge, selection checkmark).
///
/// - When [clipToCircle] is `true`, constructs an exact analytical 2-arc
///   `PathFillType.nonZero` path (avatar outer arc + concave cutout crescent).
/// - When [clipToCircle] is `false` (decorated avatars with 1.24x overflow,
///   active-call pulsing rings, or rounded-square community icons), constructs
///   a single `PathFillType.evenOdd` outer-rect minus circular-hole path.
///
/// Zero `Path.combine` and zero `saveLayer` allocations.
class AvatarBadgeCutoutClipper extends CustomClipper<Path> {
  final Offset center;
  final double cutoutRadius;
  final bool clipToCircle;

  const AvatarBadgeCutoutClipper({
    required this.center,
    required this.cutoutRadius,
    this.clipToCircle = true,
  });

  /// Canonical 45° bottom-right rim placement for any avatar [radius].
  static Offset defaultBadgeCenter(double radius) {
    final offset = radius * math.sqrt1_2;
    return Offset(radius + offset, radius + offset);
  }

  @override
  Path getClip(Size size) {
    if (!clipToCircle) {
      // Generous outer rect so 1.24x AvatarDecorationFrame / active call rings
      // are never clipped while punching a true transparent circular hole.
      final outerRect = Rect.fromLTRB(
        -size.width * 0.5,
        -size.height * 0.5,
        size.width * 1.5,
        size.height * 1.5,
      );
      final path = Path()
        ..fillType = PathFillType.evenOdd
        ..addRect(outerRect);
      if (cutoutRadius > 0) {
        path.addOval(Rect.fromCircle(center: center, radius: cutoutRadius));
      }
      return path;
    }

    final double radius = math.min(size.width, size.height) / 2.0;
    final Offset avatarCenter = Offset(size.width / 2.0, size.height / 2.0);
    final Rect avatarRect =
        Rect.fromCircle(center: avatarCenter, radius: radius);

    if (cutoutRadius <= 0 || radius <= 0) {
      return Path()..addOval(avatarRect);
    }

    final double dx = center.dx - avatarCenter.dx;
    final double dy = center.dy - avatarCenter.dy;
    final double d = math.sqrt(dx * dx + dy * dy);

    // Cutout does not intersect the avatar circle at all.
    if (d >= radius + cutoutRadius) {
      return Path()..addOval(avatarRect);
    }

    // Cutout completely covers the avatar circle.
    if (d + radius <= cutoutRadius) {
      return Path();
    }

    // Cutout lies strictly inside the avatar circle (no boundary intersection).
    if (d + cutoutRadius <= radius || d == 0) {
      return Path()
        ..fillType = PathFillType.evenOdd
        ..addOval(avatarRect)
        ..addOval(Rect.fromCircle(center: center, radius: cutoutRadius));
    }

    // Normal rim intersection: |radius - cutoutRadius| < d < radius + cutoutRadius.
    final double theta = math.atan2(dy, dx);
    final double cosAlpha =
        ((radius * radius + d * d - cutoutRadius * cutoutRadius) /
                (2.0 * radius * d))
            .clamp(-1.0, 1.0);
    final double cosBeta =
        ((cutoutRadius * cutoutRadius + d * d - radius * radius) /
                (2.0 * cutoutRadius * d))
            .clamp(-1.0, 1.0);
    final double alpha = math.acos(cosAlpha);
    final double beta = math.acos(cosBeta);

    final Rect cutoutRect =
        Rect.fromCircle(center: center, radius: cutoutRadius);

    // Arc 1: clockwise around the visible avatar exterior from P1 (theta+alpha)
    // to P2 (theta-alpha).
    // Arc 2: counter-clockwise along the inner concave crescent of the cutout
    // circle from P2 (theta+pi+beta) back to P1 (theta+pi-beta).
    final Path path = Path()..fillType = PathFillType.nonZero;
    path.arcTo(avatarRect, theta + alpha, 2.0 * math.pi - 2.0 * alpha, false);
    path.arcTo(cutoutRect, theta + math.pi + beta, -2.0 * beta, false);
    path.close();
    return path;
  }

  @override
  bool shouldReclip(covariant AvatarBadgeCutoutClipper oldClipper) {
    return oldClipper.center != center ||
        oldClipper.cutoutRadius != cutoutRadius ||
        oldClipper.clipToCircle != clipToCircle;
  }
}

/// Hosts an avatar and punches a true transparent subtractive cutout in the
/// bottom-right corner for an animated circular [badge] (online dot, active
/// call badge, or selection checkmark).
///
/// When [progress] is `<= 0` or [badge] is `null`, returns [avatar] directly
/// without adding a `ClipPath` node.
class AvatarCutoutBadgeHost extends StatelessWidget {
  final Widget avatar;
  final double size;
  final bool clipToCircle;
  final double badgeDiameter;
  final double gap;
  final double progress;
  final Widget? badge;
  final Offset? badgeCenterOverride;

  const AvatarCutoutBadgeHost({
    super.key,
    required this.avatar,
    required this.size,
    required this.badgeDiameter,
    required this.gap,
    required this.progress,
    this.clipToCircle = true,
    this.badge,
    this.badgeCenterOverride,
  });

  @override
  Widget build(BuildContext context) {
    final double clampedProgress = progress.clamp(0.0, 1.0);
    if (clampedProgress <= 0.0 || badge == null) {
      return avatar;
    }

    final double radius = size / 2.0;
    final Offset center =
        badgeCenterOverride ?? AvatarBadgeCutoutClipper.defaultBadgeCenter(radius);
    final double badgeRadius = badgeDiameter / 2.0;
    final double cutoutRadius = (badgeRadius + gap) * clampedProgress;

    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          ClipPath(
            clipper: AvatarBadgeCutoutClipper(
              center: center,
              cutoutRadius: cutoutRadius,
              clipToCircle: clipToCircle,
            ),
            child: avatar,
          ),
          Positioned(
            left: center.dx - badgeRadius,
            top: center.dy - badgeRadius,
            width: badgeDiameter,
            height: badgeDiameter,
            child: IgnorePointer(
              child: Transform.scale(
                scale: clampedProgress,
                alignment: Alignment.center,
                child: badge,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A widget that displays a user avatar with an animated online status dot
/// punched out of the avatar via a true transparent subtractive mask.
class AvatarWithStatus extends StatefulWidget {
  final String? avatarUrl;
  final String name;
  final double radius;
  final bool isOnline;
  final Color? backgroundColor;
  final VoidCallback? onTap;
  final String? userId;
  final AvatarDecorationPreset? decorationOverride;
  final bool showDecoration;
  final bool animateDecoration;
  final bool resolveContactOverride;

  /// When `true` and [userId] is non-empty, subscribes directly to
  /// [PresenceStore.instance] so live WebSocket status updates animate
  /// automatically without needing parent rebuilds.
  final bool watchPresence;

  /// Controls whether offline WebSocket state masks the green online dot.
  /// Defaults to `true` when [userId] is null/empty (static theme previews and
  /// standalone widget tests) and `false` when [userId] is provided.
  final bool? ignoreConnectionState;

  const AvatarWithStatus({
    Key? key,
    required this.avatarUrl,
    required this.name,
    this.radius = 22,
    this.isOnline = false,
    this.backgroundColor,
    this.onTap,
    this.userId,
    this.decorationOverride,
    this.showDecoration = true,
    this.animateDecoration = true,
    this.resolveContactOverride = true,
    this.watchPresence = false,
    this.ignoreConnectionState,
  }) : super(key: key);

  @override
  State<AvatarWithStatus> createState() => _AvatarWithStatusState();
}

class _AvatarWithStatusState extends State<AvatarWithStatus>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _animation;

  bool _listeningPresence = false;
  bool _listeningConnection = false;
  bool _effectiveOnline = false;

  bool get _hasUserId => widget.userId != null && widget.userId!.isNotEmpty;

  bool get _effectiveIgnoreConnection =>
      widget.ignoreConnectionState ?? !_hasUserId;

  bool _computeEffectiveOnline() {
    if (widget.watchPresence && _hasUserId) {
      return PresenceStore.instance.isEffectivelyOnline(
        widget.userId,
        fallback: widget.isOnline,
        ignoreConnectionState: _effectiveIgnoreConnection,
      );
    }
    if (!widget.isOnline) return false;
    if (_effectiveIgnoreConnection) return true;
    return WebSocketService().isConnectedNotifier.value;
  }

  void _syncSubscriptions() {
    final wantPresence = widget.watchPresence && _hasUserId;
    final wantConnection =
        !wantPresence && !_effectiveIgnoreConnection && widget.isOnline;

    if (wantPresence && !_listeningPresence) {
      PresenceStore.instance.addListener(_onPresenceOrConnectionChanged);
      _listeningPresence = true;
    } else if (!wantPresence && _listeningPresence) {
      PresenceStore.instance.removeListener(_onPresenceOrConnectionChanged);
      _listeningPresence = false;
    }

    if (wantConnection && !_listeningConnection) {
      WebSocketService()
          .isConnectedNotifier
          .addListener(_onPresenceOrConnectionChanged);
      _listeningConnection = true;
    } else if (!wantConnection && _listeningConnection) {
      WebSocketService()
          .isConnectedNotifier
          .removeListener(_onPresenceOrConnectionChanged);
      _listeningConnection = false;
    }
  }

  void _onPresenceOrConnectionChanged() {
    if (!mounted) return;
    final nextOnline = _computeEffectiveOnline();
    if (nextOnline == _effectiveOnline) return;
    _effectiveOnline = nextOnline;
    if (_effectiveOnline) {
      _controller.forward();
    } else {
      _controller.reverse();
    }
  }

  @override
  void initState() {
    super.initState();
    _effectiveOnline = _computeEffectiveOnline();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
      value: _effectiveOnline ? 1.0 : 0.0,
    );
    _animation = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    _syncSubscriptions();
  }

  @override
  void didUpdateWidget(covariant AvatarWithStatus oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncSubscriptions();
    final nextOnline = _computeEffectiveOnline();
    if (nextOnline != _effectiveOnline) {
      _effectiveOnline = nextOnline;
      if (_effectiveOnline) {
        _controller.forward();
      } else {
        _controller.reverse();
      }
    }
  }

  @override
  void dispose() {
    if (_listeningPresence) {
      PresenceStore.instance.removeListener(_onPresenceOrConnectionChanged);
      _listeningPresence = false;
    }
    if (_listeningConnection) {
      WebSocketService()
          .isConnectedNotifier
          .removeListener(_onPresenceOrConnectionChanged);
      _listeningConnection = false;
    }
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.resolveContactOverride &&
        ContactsService.shouldResolveUserIdentity(widget.userId)) {
      return ValueListenableBuilder<int>(
        valueListenable: ContactsService.revisionNotifier,
        builder: (context, _, __) {
          final effectiveAvatarUrl = ContactsService.resolvePeerAvatarUrl(
            widget.userId,
            widget.avatarUrl,
          );
          final effectiveName = ContactsService.resolvePeerName(
            widget.userId,
            widget.name,
          );
          return _buildAvatarContent(
            context,
            effectiveAvatarUrl: effectiveAvatarUrl,
            effectiveName: effectiveName,
          );
        },
      );
    }

    return _buildAvatarContent(
      context,
      effectiveAvatarUrl: widget.avatarUrl,
      effectiveName: widget.name,
    );
  }

  Widget _buildAvatarContent(
    BuildContext context, {
    required String? effectiveAvatarUrl,
    required String effectiveName,
  }) {
    final provider = avatarImageProvider(effectiveAvatarUrl);
    final theme = Theme.of(context);
    final themeExt = theme.extension<TheavThemeExtension>();
    final bgColor = widget.backgroundColor ??
        themeExt?.palette.primary ??
        const Color(0xFF0088CC);
    final textColor = themeExt?.palette.onPrimary ?? Colors.white;
    final onlineColor =
        themeExt?.palette.onlineIndicator ?? const Color(0xFF4CAF50);

    final size = widget.radius * 2;

    final avatar = SizedBox(
      width: size,
      height: size,
      child: CircleAvatar(
        radius: widget.radius,
        backgroundColor: bgColor,
        backgroundImage: provider,
        onBackgroundImageError: provider != null ? (_, __) {} : null,
        child: provider == null
            ? Text(
                effectiveName.isNotEmpty
                    ? effectiveName.characters.first.toUpperCase()
                    : '?',
                style: TextStyle(
                  color: textColor,
                  fontSize: widget.radius * 0.8,
                  fontWeight: FontWeight.bold,
                ),
              )
            : null,
      ),
    );

    AvatarDecorationPreset? decoration;
    if (widget.showDecoration) {
      decoration = widget.decorationOverride;
      if (decoration == null && _hasUserId) {
        try {
          decoration =
              context.select<PeerCustomizationCache, AvatarDecorationPreset?>(
            (c) => c.getSync(widget.userId)?.avatarDecoration,
          );
        } catch (_) {
          decoration = PeerCustomizationCache.instance
              .getSync(widget.userId)
              ?.avatarDecoration;
        }
      }
    }

    final Widget baseAvatar = decoration != null
        ? SizedBox(
            width: size,
            height: size,
            child: OverflowBox(
              minWidth: size * 1.24,
              maxWidth: size * 1.24,
              minHeight: size * 1.24,
              maxHeight: size * 1.24,
              child: AvatarDecorationFrame(
                decoration: decoration,
                avatarDiameter: size,
                animate: widget.animateDecoration,
                child: avatar,
              ),
            ),
          )
        : avatar;

    final double indicatorDiameter = (widget.radius * 0.52).clamp(8.0, 18.0);
    final double gap = (indicatorDiameter * 0.22).clamp(1.8, 3.0);

    final Widget content = RepaintBoundary(
      child: AnimatedBuilder(
        animation: _animation,
        builder: (context, _) {
          return AvatarCutoutBadgeHost(
            avatar: baseAvatar,
            size: size,
            clipToCircle: decoration == null,
            badgeDiameter: indicatorDiameter,
            gap: gap,
            progress: _animation.value,
            badge: DecoratedBox(
              key: const ValueKey('avatar_online_indicator'),
              decoration: BoxDecoration(
                color: onlineColor,
                shape: BoxShape.circle,
              ),
            ),
          );
        },
      ),
    );

    if (widget.onTap != null) {
      return GestureDetector(
        onTap: widget.onTap,
        child: content,
      );
    }

    return content;
  }
}
