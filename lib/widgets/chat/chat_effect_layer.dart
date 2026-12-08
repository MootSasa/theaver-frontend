import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lottie/lottie.dart';
import 'package:provider/provider.dart';

import '../../models/chat_effect_models.dart';
import '../../models/theav_theme.dart';
import '../../services/chat_effects_provider.dart';
import '../../services/chat_effects_service.dart';
import '../../services/power_saving_provider.dart';
import 'chat_effect_particles_painter.dart';

/// Drop-in overlay layer rendering server-driven seasonal/event animations for a
/// specific `(surface, layer)` pair (e.g. `chat` / `behind_messages` or `above_messages`,
/// or `chat_list` / `header` / `background` / `foreground`).
///
/// Guarantees:
/// - Strictly `IgnorePointer` + `ExcludeSemantics` + `RepaintBoundary`
/// - Respects user toggle, `PowerSavingProvider.allowAnimations`, and OS Reduce Motion
/// - Unknown future renderers are silently skipped (forward-compatible).
class ChatEffectLayer extends StatefulWidget {
  final String surface;
  final String layer;
  final String? chatType;

  /// Set to `true` on exactly one layer per mounted screen/surface so `chat_open`
  /// and `scheduled_moment` burst triggers register once per surface instance.
  final bool registerHost;

  const ChatEffectLayer({
    super.key,
    required this.surface,
    required this.layer,
    this.chatType,
    this.registerHost = false,
  });

  /// Resolves whether particle colors should target a dark or light surface based on
  /// the active chat wallpaper luminance when [respectWallpaperContrast] is enabled.
  static bool resolveEffectiveIsDark(
    BuildContext context, {
    required String surface,
    required bool respectWallpaperContrast,
  }) {
    final themeDark = Theme.of(context).brightness == Brightness.dark;
    if (!respectWallpaperContrast || surface != 'chat') return themeDark;
    final wp = Theme.of(context).extension<TheavThemeExtension>()?.wallpaper;
    if (wp == null) return themeDark;

    final dimFactor = 1.0 - wp.dimming.clamp(0.0, 1.0);
    if (wp.type == 'image') {
      if (wp.dimming >= 0.42) return true;
      return themeDark;
    }
    final grad = wp.fourCornerGradient;
    if (grad != null) {
      final avgLum = 0.25 *
          (grad.topLeft.computeLuminance() +
              grad.topRight.computeLuminance() +
              grad.bottomLeft.computeLuminance() +
              grad.bottomRight.computeLuminance()) *
          dimFactor;
      return avgLum < 0.42;
    }
    return (wp.backgroundColor.computeLuminance() * dimFactor) < 0.42;
  }

  @override
  State<ChatEffectLayer> createState() => _ChatEffectLayerState();
}

class _ChatEffectLayerState extends State<ChatEffectLayer> {
  static int _hostCounter = 0;
  late final String _hostId = 'host_${++_hostCounter}';

  ChatEffectsProvider? _provider;
  StreamSubscription<ChatEffectBurstEvent>? _burstSub;
  final List<ChatEffectBurstEvent> _runningBursts = <ChatEffectBurstEvent>[];
  bool _registered = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final prov = _maybeProvider(context);
    if (!identical(prov, _provider)) {
      _detachProvider();
      _provider = prov;
      _attachProvider();
    }
  }

  @override
  void didUpdateWidget(covariant ChatEffectLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.surface != widget.surface ||
        oldWidget.chatType != widget.chatType ||
        oldWidget.registerHost != widget.registerHost) {
      if (_registered) {
        _provider?.unregisterSurfaceHost(_hostId);
        _registered = false;
      }
      _registerHostIfNeeded();
    }
  }

  ChatEffectsProvider? _maybeProvider(BuildContext context) {
    try {
      return Provider.of<ChatEffectsProvider>(context, listen: false);
    } catch (_) {
      return ChatEffectsProvider.activeInstance;
    }
  }

  void _attachProvider() {
    final prov = _provider;
    if (prov == null) return;
    _burstSub = prov.burstStream.listen(_onBurstEvent);
    _registerHostIfNeeded();
  }

  void _registerHostIfNeeded() {
    final prov = _provider;
    if (prov == null || !widget.registerHost || _registered) return;
    _registered = true;
    // Defer trigger evaluation until after first frame so sibling layers have subscribed to burstStream.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_registered) return;
      prov.registerSurfaceHost(
        _hostId,
        surface: widget.surface,
        chatType: widget.chatType,
      );
    });
  }

  void _detachProvider() {
    _burstSub?.cancel();
    _burstSub = null;
    if (_registered) {
      _provider?.unregisterSurfaceHost(_hostId);
      _registered = false;
    }
  }

  void _onBurstEvent(ChatEffectBurstEvent event) {
    if (!mounted) return;
    if (event.surface != widget.surface) return;
    if (!event.effect.matchesLayer(widget.layer, surface: widget.surface)) return;
    if (!event.effect.matchesChatType(widget.chatType)) return;
    if (MediaQuery.disableAnimationsOf(context)) return;

    setState(() {
      _runningBursts.add(event);
      // Safety cap on simultaneous burst overlays
      if (_runningBursts.length > 3) {
        _runningBursts.removeAt(0);
      }
    });
  }

  void _removeBurst(String runId) {
    if (!mounted) return;
    setState(() {
      _runningBursts.removeWhere((b) => b.runId == runId);
    });
  }

  @override
  void dispose() {
    _detachProvider();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final prov = _provider ?? _maybeProvider(context);
    if (prov == null) return const SizedBox.shrink();

    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (reduceMotion) return const SizedBox.shrink();

    return AnimatedBuilder(
      animation: Listenable.merge([prov, PowerSavingProvider.instance]),
      builder: (context, _) {
        if (!prov.isGloballyEnabled) {
          return const SizedBox.shrink();
        }
        final ambientEffects = prov.ambientEffectsFor(
          surface: widget.surface,
          layer: widget.layer,
          chatType: widget.chatType,
        );
        if (ambientEffects.isEmpty && _runningBursts.isEmpty) {
          return const SizedBox.shrink();
        }

        return IgnorePointer(
          child: ExcludeSemantics(
            child: RepaintBoundary(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  for (final effect in ambientEffects)
                    _buildEffectRenderer(
                      key: ValueKey('amb_${effect.slug}_r${effect.revision}'),
                      effect: effect,
                      isBurst: false,
                      isDark: ChatEffectLayer.resolveEffectiveIsDark(
                        context,
                        surface: widget.surface,
                        respectWallpaperContrast: effect.config.respectWallpaperContrast,
                      ),
                    ),
                  for (final burst in _runningBursts)
                    _buildEffectRenderer(
                      key: ValueKey('burst_${burst.runId}'),
                      effect: burst.effect,
                      isBurst: true,
                      isDark: ChatEffectLayer.resolveEffectiveIsDark(
                        context,
                        surface: widget.surface,
                        respectWallpaperContrast: burst.effect.config.respectWallpaperContrast,
                      ),
                      onCompleted: () => _removeBurst(burst.runId),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildEffectRenderer({
    required Key key,
    required ChatEffectModel effect,
    required bool isBurst,
    required bool isDark,
    VoidCallback? onCompleted,
  }) {
    switch (effect.renderer) {
      case 'particles':
        final p = effect.config.particles;
        if (p == null) {
          if (isBurst && onCompleted != null) {
            WidgetsBinding.instance.addPostFrameCallback((_) => onCompleted());
          }
          return const SizedBox.shrink();
        }
        return ChatEffectParticlesView(
          key: key,
          config: p,
          isBurst: isBurst,
          isDark: isDark,
          respectWallpaperContrast: effect.config.respectWallpaperContrast,
          onCompleted: onCompleted,
        );
      case 'lottie':
        final l = effect.config.lottie;
        if (l == null || l.url.isEmpty) {
          if (isBurst && onCompleted != null) {
            WidgetsBinding.instance.addPostFrameCallback((_) => onCompleted());
          }
          return const SizedBox.shrink();
        }
        return _ChatEffectLottieView(
          key: key,
          config: l,
          isBurst: isBurst,
          onCompleted: onCompleted,
        );
      default:
        // Forward-compatible: unknown future renderers fail silently without crashing
        if (isBurst && onCompleted != null) {
          WidgetsBinding.instance.addPostFrameCallback((_) => onCompleted());
        }
        return const SizedBox.shrink();
    }
  }
}

class _ChatEffectLottieView extends StatefulWidget {
  final ChatEffectLottieConfig config;
  final bool isBurst;
  final VoidCallback? onCompleted;

  const _ChatEffectLottieView({
    super.key,
    required this.config,
    required this.isBurst,
    this.onCompleted,
  });

  @override
  State<_ChatEffectLottieView> createState() => _ChatEffectLottieViewState();
}

class _ChatEffectLottieViewState extends State<_ChatEffectLottieView>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _controller;
  LottieComposition? _composition;
  bool _appPaused = false;
  bool _disposed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _controller = AnimationController(vsync: this);
    _controller.addStatusListener((status) {
      if (status == AnimationStatus.completed && widget.isBurst && !_disposed) {
        widget.onCompleted?.call();
      }
    });
    _load();
  }

  @override
  void didUpdateWidget(covariant _ChatEffectLottieView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.config.url != widget.config.url) {
      _load();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final shouldPause = state != AppLifecycleState.resumed;
    if (shouldPause == _appPaused) return;
    _appPaused = shouldPause;
    if (_composition == null) return;
    if (_appPaused) {
      _controller.stop(canceled: false);
    } else if (widget.config.loop && !widget.isBurst) {
      _controller.repeat();
    } else if (!_controller.isCompleted) {
      _controller.forward();
    }
  }

  Future<void> _load() async {
    final comp = await ChatEffectsService.loadLottieComposition(widget.config.url);
    if (!mounted || _disposed) return;
    if (comp == null) {
      if (widget.isBurst) widget.onCompleted?.call();
      return;
    }
    final speed = widget.config.speed.clamp(0.1, 4.0);
    final durMs = (comp.duration.inMilliseconds / speed).round().clamp(120, 60000);
    _controller.duration = Duration(milliseconds: durMs);
    setState(() => _composition = comp);
    if (!_appPaused) {
      if (widget.config.loop && !widget.isBurst) {
        _controller.repeat();
      } else {
        _controller.forward(from: 0.0);
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final comp = _composition;
    if (comp == null) return const SizedBox.shrink();
    return Opacity(
      opacity: widget.config.opacity.clamp(0.05, 1.0),
      child: Lottie(
        composition: comp,
        controller: _controller,
        fit: widget.config.boxFit,
        alignment: widget.config.resolvedAlignment,
        frameRate: FrameRate.max,
      ),
    );
  }
}
