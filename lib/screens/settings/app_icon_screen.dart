import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb, visibleForTesting;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;
import 'package:motor/motor.dart';
import 'package:provider/provider.dart';
import 'package:sensors_plus/sensors_plus.dart';

import '../../l10n/app_localizations.dart';
import '../../models/app_icon_variant.dart';
import '../../services/app_icon_service.dart';
import '../../services/glass_toast_service.dart';
import '../../services/liquid_glass_provider.dart';
import '../../services/os_shell_detector.dart';
import '../../theme/theme_provider.dart';
import '../../utils/haptic_utils.dart';
import '../../widgets/design_system/theav_design_system.dart';
import '../../widgets/settings/os_home_screen_preview.dart';
import '../../widgets/settings/os_standard_app_icons.dart' show SquircleBorder;

/// Full-screen immersive app icon gallery with:
/// - Dithered GLSL ambient radial glow (with instant Canvas fallback) scrubbed
///   continuously by swipe position — zero clipping and zero flicker;
/// - Gyroscope-driven 3D parallax & tactile press-to-tilt spring physics;
/// - Seamless shared-element morph transition into a full-screen,
///   platform-accurate OS desktop/home screen preview.
class AppIconScreen extends StatefulWidget {
  const AppIconScreen({super.key});

  /// Test-only synthetic gyroscope stream override to verify 3D tilt & parallax
  /// deterministically without hardware sensors.
  @visibleForTesting
  static Stream<GyroscopeEvent>? debugGyroscopeStreamOverride;

  @override
  State<AppIconScreen> createState() => _AppIconScreenState();
}

class _AppIconScreenState extends State<AppIconScreen>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  static const List<AppIconVariant> _variants = AppIconVariant.all;
  static const double _thumbExtent = 54.0;
  static const double _thumbSpacing = 12.0;
  static const double _heroBoxSize = 184.0;
  static const double _kGyroDeadzone = 0.06;
  static const double _kMaxGyroPitch = 0.22;
  static const double _kMaxGyroYaw = 0.24;

  static ui.FragmentProgram? _cachedGlowProgram;
  static Future<ui.FragmentProgram?>? _glowProgramFuture;

  final GlobalKey _rootStackKey = GlobalKey();
  final GlobalKey _activeHeroBoxKey = GlobalKey();
  final GlobalKey _homeSlotKey = GlobalKey();

  late final PageController _pageController;
  final ScrollController _thumbController = ScrollController();

  late final AnimationController _previewMorphController;
  late final Ticker _gyroTicker;
  StreamSubscription<GyroscopeEvent>? _gyroSub;

  // Live gyro angles stored as Offset(pitchX, yawY) in radians — avoids
  // full-screen setState on every 60/120Hz sensor frame.
  final ValueNotifier<Offset> _gyroTiltNotifier =
      ValueNotifier<Offset>(Offset.zero);
  double _gyroTargetPitch = 0.0;
  double _gyroTargetYaw = 0.0;
  double _gyroCurrentPitch = 0.0;
  double _gyroCurrentYaw = 0.0;

  // Pointer / hover 3D tilt & tactile press state.
  int? _pressedIndex;
  double _pointerTiltX = 0.0;
  double _pointerTiltY = 0.0;
  bool _isPointerInteracting = false;
  DateTime? _pressDownTime;
  Offset? _pressDownGlobalPos;
  bool _wasHoldInspecting = false;

  int _previewIndex = 0;
  double _pagePosition = 0.0;
  bool _isApplying = false;

  // Full-screen OS desktop morph state.
  bool _previewMounted = false;
  int? _lockedPreviewIndex;
  Rect? _morphStartRect;
  Rect? _morphTargetRect;
  Size? _morphViewportSize;
  OsHomeShell _detectedShell = OsHomeShell.ios;
  bool _shellInitStarted = false;

  // Controls the "Подстраивать тему под иконку" sync chip state.
  bool _syncTheme = true;
  bool _syncInitialized = false;

  ui.FragmentShader? _glowShader;

  bool get _shouldListenGyro {
    if (AppIconScreen.debugGyroscopeStreamOverride != null) return true;
    if (kIsWeb) return false;
    return defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    final activeIdx = AppIconVariant.indexOfId(
      AppIconService.instance.activeIconId,
    );
    _previewIndex = activeIdx;
    _pagePosition = activeIdx.toDouble();
    _pageController = PageController(
      initialPage: activeIdx,
      viewportFraction: 0.54,
    )..addListener(_onPageScroll);

    _previewMorphController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 520),
      reverseDuration: const Duration(milliseconds: 420),
    )..addStatusListener(_onMorphStatusChanged);

    _gyroTicker = createTicker(_onGyroTick);
    _startGyroListening();
    _loadGlowShader();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _scrollThumbToIndex(_previewIndex, animate: false);
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_syncInitialized) {
      final tp = _maybeThemeProvider(context, listen: false);
      if (tp != null) {
        final isDark = Theme.of(context).brightness == Brightness.dark;
        _syncTheme = tp.isSyncWithAppIconForBrightness(isDark);
      }
      _syncInitialized = true;
    }
    if (!_shellInitStarted) {
      _shellInitStarted = true;
      final size = MediaQuery.sizeOf(context);
      _detectedShell = OsShellDetector.guessSync(size);
      _resolveShellAsync(size);
    }
  }

  Future<void> _resolveShellAsync(Size viewportSize) async {
    final resolved = await OsShellDetector.detect(viewportSize);
    if (mounted && resolved != _detectedShell) {
      setState(() => _detectedShell = resolved);
    }
  }

  Future<void> _loadGlowShader() async {
    if (_cachedGlowProgram != null) {
      _glowShader = _cachedGlowProgram!.fragmentShader();
      return;
    }
    _glowProgramFuture ??= ui.FragmentProgram.fromAsset(
      'shaders/app_icon_glow.frag',
    ).then<ui.FragmentProgram?>((p) {
      _cachedGlowProgram = p;
      return p;
    }).catchError((_) => null);

    final program = await _glowProgramFuture;
    if (mounted && program != null) {
      setState(() {
        _glowShader?.dispose();
        _glowShader = program.fragmentShader();
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _startGyroListening();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden) {
      _stopGyroListening(resetTilt: false);
    }
  }

  void _startGyroListening() {
    if (!_shouldListenGyro || _gyroSub != null) return;
    try {
      final stream = AppIconScreen.debugGyroscopeStreamOverride ??
          gyroscopeEventStream(samplingPeriod: SensorInterval.uiInterval);
      _gyroSub = stream.listen(
        (GyroscopeEvent event) {
          if (!mounted) return;
          if (event.x.abs() < _kGyroDeadzone &&
              event.y.abs() < _kGyroDeadzone) {
            return;
          }
          _gyroTargetPitch = (_gyroTargetPitch - event.x * 0.026)
              .clamp(-_kMaxGyroPitch, _kMaxGyroPitch);
          _gyroTargetYaw = (_gyroTargetYaw + event.y * 0.030)
              .clamp(-_kMaxGyroYaw, _kMaxGyroYaw);
          if (!_gyroTicker.isActive) {
            _gyroTicker.start();
          }
        },
        onError: (_) {},
        cancelOnError: false,
      );
    } catch (_) {}
  }

  void _stopGyroListening({required bool resetTilt}) {
    _gyroSub?.cancel();
    _gyroSub = null;
    if (_gyroTicker.isActive) {
      _gyroTicker.stop();
    }
    if (resetTilt) {
      _gyroTargetPitch = 0.0;
      _gyroTargetYaw = 0.0;
      _gyroCurrentPitch = 0.0;
      _gyroCurrentYaw = 0.0;
      if (_gyroTiltNotifier.value != Offset.zero) {
        _gyroTiltNotifier.value = Offset.zero;
      }
    }
  }

  void _onGyroTick(Duration _) {
    if (!mounted) return;
    _gyroTargetPitch *= 0.968;
    _gyroTargetYaw *= 0.968;

    final nextPitch =
        _gyroCurrentPitch + (_gyroTargetPitch - _gyroCurrentPitch) * 0.22;
    final nextYaw =
        _gyroCurrentYaw + (_gyroTargetYaw - _gyroCurrentYaw) * 0.22;

    if ((nextPitch - _gyroCurrentPitch).abs() < 0.0004 &&
        (nextYaw - _gyroCurrentYaw).abs() < 0.0004 &&
        _gyroTargetPitch.abs() < 0.001 &&
        _gyroTargetYaw.abs() < 0.001) {
      _gyroCurrentPitch = 0.0;
      _gyroCurrentYaw = 0.0;
      _gyroTargetPitch = 0.0;
      _gyroTargetYaw = 0.0;
      _gyroTiltNotifier.value = Offset.zero;
      _gyroTicker.stop();
      return;
    }

    _gyroCurrentPitch = nextPitch;
    _gyroCurrentYaw = nextYaw;
    _gyroTiltNotifier.value = Offset(_gyroCurrentPitch, _gyroCurrentYaw);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stopGyroListening(resetTilt: false);
    _gyroTicker.dispose();
    _gyroTiltNotifier.dispose();
    _glowShader?.dispose();
    _glowShader = null;
    _previewMorphController.removeStatusListener(_onMorphStatusChanged);
    _previewMorphController.dispose();
    _pageController.removeListener(_onPageScroll);
    _pageController.dispose();
    _thumbController.dispose();
    super.dispose();
  }

  ThemeProvider? _maybeThemeProvider(
    BuildContext context, {
    required bool listen,
  }) {
    try {
      return Provider.of<ThemeProvider?>(context, listen: listen);
    } catch (_) {
      return null;
    }
  }

  void _onPageScroll() {
    if (!_pageController.hasClients) return;
    final p = _pageController.page ?? _previewIndex.toDouble();
    if ((p - _pagePosition).abs() > 0.0008) {
      setState(() => _pagePosition = p);
    }
  }

  void _onPageChanged(int index) {
    if (_previewIndex == index) return;
    HapticUtils.selection();
    setState(() {
      _previewIndex = index;
    });
    _scrollThumbToIndex(index, animate: true);
  }

  void _scrollThumbToIndex(int index, {required bool animate}) {
    if (!_thumbController.hasClients) return;
    final position = _thumbController.position;
    if (!position.hasViewportDimension) return;
    final viewport = position.viewportDimension;
    final itemCenter =
        index * (_thumbExtent + _thumbSpacing) + _thumbExtent / 2;
    final targetOffset =
        (itemCenter - viewport / 2).clamp(0.0, position.maxScrollExtent);
    if (animate) {
      _thumbController.animateTo(
        targetOffset,
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
      );
    } else {
      _thumbController.jumpTo(targetOffset);
    }
  }

  void _selectIndexFromThumb(int index) {
    if (index == _previewIndex) {
      HapticUtils.tap();
      return;
    }
    HapticUtils.selection();
    setState(() => _previewIndex = index);
    if (_pageController.hasClients) {
      _pageController.animateToPage(
        index,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOutCubic,
      );
    }
  }

  void _onMorphStatusChanged(AnimationStatus status) {
    if (!mounted) return;
    if (status == AnimationStatus.dismissed && _previewMounted) {
      final int returnIndex = _lockedPreviewIndex ?? _previewIndex;
      setState(() {
        _previewMounted = false;
        _lockedPreviewIndex = null;
        _previewIndex = returnIndex;
        _pagePosition = returnIndex.toDouble();
      });
      if (_pageController.hasClients) {
        final currentPage = _pageController.page;
        if (currentPage == null || (currentPage - returnIndex).abs() > 0.01) {
          _pageController.jumpToPage(returnIndex);
        }
      }
      _scrollThumbToIndex(returnIndex, animate: false);
    } else if (status == AnimationStatus.completed ||
        status == AnimationStatus.reverse ||
        status == AnimationStatus.forward) {
      // Rebuild on status transitions so OsHomeScreenPreview.showTheaverIcon
      // and the shared-element flying overlay swap instantaneously on frame 0
      // of both forward and reverse morphs.
      setState(() {});
    }
  }

  Rect? _measureKeyInRoot(GlobalKey key) {
    final targetBox = key.currentContext?.findRenderObject() as RenderBox?;
    final rootBox =
        _rootStackKey.currentContext?.findRenderObject() as RenderBox?;
    if (targetBox == null ||
        rootBox == null ||
        !targetBox.hasSize ||
        !rootBox.hasSize) {
      return null;
    }
    final topLeft = targetBox.localToGlobal(Offset.zero, ancestor: rootBox);
    return topLeft & targetBox.size;
  }

  void _openHomePreview() {
    if (_previewMounted) return;
    HapticUtils.tap();

    final int targetIdx = _previewIndex;
    if (_pageController.hasClients) {
      final currentPage = _pageController.page;
      if (currentPage != null && (currentPage - targetIdx).abs() > 0.005) {
        _pageController.jumpToPage(targetIdx);
      }
    }

    final size = MediaQuery.sizeOf(context);
    final measuredStart = _measureKeyInRoot(_activeHeroBoxKey);
    final fallbackStart = Rect.fromCenter(
      center: Offset(size.width / 2, size.height * 0.36),
      width: _heroBoxSize,
      height: _heroBoxSize,
    );

    // Ensure the controller starts cleanly stopped at dismissed (0.0) before
    // _previewMounted becomes true, so starting forward() can never emit a
    // stray dismissed status from a previous cycle.
    _previewMorphController.reset();

    setState(() {
      _pressedIndex = null;
      _pointerTiltX = 0.0;
      _pointerTiltY = 0.0;
      _isPointerInteracting = false;
      _pagePosition = targetIdx.toDouble();
      _lockedPreviewIndex = targetIdx;
      _morphViewportSize = size;
      _morphStartRect = measuredStart ?? fallbackStart;
      _morphTargetRect = null;
      _previewMounted = true;
    });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_previewMounted) return;
      final measuredTarget = _measureKeyInRoot(_homeSlotKey);
      setState(() {
        _morphTargetRect = measuredTarget ??
            Rect.fromCenter(
              center: Offset(size.width * 0.62, size.height * 0.44),
              width: 58,
              height: 58,
            );
      });
      _previewMorphController.forward();
    });
  }

  void _closeHomePreview() {
    if (!_previewMounted) return;
    if (_previewMorphController.status == AnimationStatus.reverse) return;
    HapticUtils.tap();

    // Only refresh the home slot rect at resting scale (completed) or if not
    // yet measured so interrupting an opening morph never samples a scaled rect.
    if (_previewMorphController.status == AnimationStatus.completed ||
        _morphTargetRect == null) {
      final currentTarget = _measureKeyInRoot(_homeSlotKey);
      if (currentTarget != null) {
        _morphTargetRect = currentTarget;
      }
    }

    // Preserve the exact unscaled resting carousel rect unless viewport size
    // changed (e.g., orientation flip while previewing).
    final currentSize = MediaQuery.sizeOf(context);
    if (_morphViewportSize != currentSize) {
      final scaledStart = _measureKeyInRoot(_activeHeroBoxKey);
      final rootBox =
          _rootStackKey.currentContext?.findRenderObject() as RenderBox?;
      final double uiScale = 1.0 - 0.04 * _previewMorphController.value;
      if (scaledStart != null &&
          rootBox != null &&
          rootBox.hasSize &&
          uiScale > 0.1) {
        final rootCenter = (Offset.zero & rootBox.size).center;
        final unscaledCenter =
            rootCenter + (scaledStart.center - rootCenter) / uiScale;
        _morphStartRect = Rect.fromCenter(
          center: unscaledCenter,
          width: _heroBoxSize,
          height: _heroBoxSize,
        );
      }
      _morphViewportSize = currentSize;
    }

    // If dismissed before the first forward morph tick started, stop the
    // controller and unmount cleanly so no background forward tick leaks.
    if (_morphTargetRect == null || _previewMorphController.value <= 0.0) {
      final int returnIndex = _lockedPreviewIndex ?? _previewIndex;
      setState(() {
        _previewMounted = false;
        _lockedPreviewIndex = null;
        _previewIndex = returnIndex;
        _pagePosition = returnIndex.toDouble();
      });
      _previewMorphController.reset();
      return;
    }

    // Triggers _onMorphStatusChanged(AnimationStatus.reverse) synchronously so
    // the static home-screen slot hides and Layer 4 flies the icon back smoothly.
    _previewMorphController.reverse();
  }

  void _updatePointerTilt(
    Offset localPos,
    double size, {
    bool isPress = false,
  }) {
    if (size <= 0) return;
    final nx = ((localPos.dx / size) * 2.0 - 1.0).clamp(-1.0, 1.0);
    final ny = ((localPos.dy / size) * 2.0 - 1.0).clamp(-1.0, 1.0);
    final double amp = isPress ? 0.25 : 0.19;
    setState(() {
      _isPointerInteracting = true;
      // Right-handed Matrix4 perspective (m[3][2] > 0): negative rotateY pushes
      // the right edge (+nx) into the screen, positive rotateX pushes the
      // bottom edge (+ny) into the screen so the touched corner depresses.
      _pointerTiltY = -nx * amp;
      _pointerTiltX = ny * amp;
    });
  }

  void _resetPointerTilt({bool clearPressed = true}) {
    if (!_isPointerInteracting &&
        _pointerTiltX == 0.0 &&
        _pointerTiltY == 0.0 &&
        (!clearPressed || _pressedIndex == null)) {
      return;
    }
    setState(() {
      _isPointerInteracting = false;
      _pointerTiltX = 0.0;
      _pointerTiltY = 0.0;
      if (clearPressed) {
        _pressedIndex = null;
      }
    });
  }

  Future<void> _applySelected() async {
    if (_isApplying) return;
    final selected = _variants[_previewIndex];
    final iconSvc = AppIconService.of(context, listen: false);
    final tp = _maybeThemeProvider(context, listen: false);

    setState(() => _isApplying = true);
    try {
      await iconSvc.applyIcon(selected.id);
      if (tp != null) {
        await tp.setSyncWithAppIcon(_syncTheme);
      }
      HapticUtils.tap();
      if (!mounted) return;
      final l10n = context.l10n;
      final iconName = l10n.trOr(selected.titleKey, selected.fallbackTitle);
      GlassToastService().show(
        context,
        l10n.trOr(
          'app_icon_applied_toast',
          'Иконка «{name}» применена',
          {'name': iconName},
        ),
        icon: Icons.check_rounded,
      );
    } finally {
      if (mounted) {
        setState(() => _isApplying = false);
      }
    }
  }

  (Color primary, Color secondary) _scrubbedGlowColors() {
    final clamped =
        _pagePosition.clamp(0.0, (_variants.length - 1).toDouble());
    final lowIdx = clamped.floor();
    final highIdx = clamped.ceil();
    final t = clamped - lowIdx;
    final primary = Color.lerp(
          _variants[lowIdx].glowPrimary,
          _variants[highIdx].glowPrimary,
          t,
        ) ??
        _variants[lowIdx].glowPrimary;
    final secondary = Color.lerp(
          _variants[lowIdx].glowSecondary,
          _variants[highIdx].glowSecondary,
          t,
        ) ??
        _variants[lowIdx].glowSecondary;
    return (primary, secondary);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final iconSvc = AppIconService.of(context);
    final tp = _maybeThemeProvider(context, listen: true);
    final bool isDarkBrightness =
        Theme.of(context).brightness == Brightness.dark;
    final bool currentlySynced =
        tp?.isSyncWithAppIconForBrightness(isDarkBrightness) ?? _syncTheme;
    final preview = _variants[_previewIndex];
    final String activeId = iconSvc.activeIconId;

    final bool hasChanges = preview.id != activeId ||
        (tp != null && _syncTheme != currentlySynced);

    final (liveGlowPrimary, liveGlowSecondary) = _scrubbedGlowColors();

    return PopScope(
      canPop: !_previewMounted,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _previewMounted) {
          _closeHomePreview();
        }
      },
      child: CallbackShortcuts(
        bindings: <ShortcutActivator, VoidCallback>{
          const SingleActivator(LogicalKeyboardKey.escape): () {
            if (_previewMounted) {
              _closeHomePreview();
            }
          },
        },
        child: Focus(
          autofocus: true,
          child: AnnotatedRegion<SystemUiOverlayStyle>(
            value: SystemUiOverlayStyle.light,
            child: ClipRect(
              key: const ValueKey<String>('app_icon_screen_clip'),
              child: Scaffold(
                backgroundColor: const Color(0xFF07070A),
                body: Stack(
                  key: _rootStackKey,
                  fit: StackFit.expand,
                  children: [
                  // 1. Banding-free dithered GLSL / Canvas ambient glow layer
                  //    Continuously scrubbed by _pagePosition + smooth gyroscope.
                  Positioned.fill(
                    child: RepaintBoundary(
                      child: ValueListenableBuilder<Offset>(
                        valueListenable: _gyroTiltNotifier,
                        builder: (context, gyro, _) {
                          final double shiftX =
                              (gyro.dy * 0.24).clamp(-0.08, 0.08);
                          final double shiftY =
                              (-gyro.dx * 0.20).clamp(-0.06, 0.06);
                          return CustomPaint(
                            key: const ValueKey<String>(
                              'app_icon_ambient_glow',
                            ),
                            painter: _AmbientGlowPainter(
                              shader: _glowShader,
                              primary: liveGlowPrimary,
                              secondary: liveGlowSecondary,
                              centerNormalized:
                                  Offset(0.5 + shiftX, 0.36 + shiftY),
                              boost: 0.0,
                            ),
                          );
                        },
                      ),
                    ),
                  ),

                  // 2. Main Picker UI (keeps stable tree depth so PageView
                  //    never unmounts/resets its active page on preview toggle;
                  //    Opacity == 1.0 skips saveLayer, and _CircularBackButton
                  //    suspends LiquidGlassLens before opacity drops below 1.0).
                  AnimatedBuilder(
                    animation: _previewMorphController,
                    builder: (context, child) {
                      final double t =
                          _previewMounted ? _previewMorphController.value : 0.0;
                      final double uiOpacity =
                          (1.0 - (t / 0.42).clamp(0.0, 1.0));
                      final double uiScale = 1.0 - 0.04 * t;
                      return IgnorePointer(
                        ignoring: _previewMounted,
                        child: Opacity(
                          opacity: uiOpacity,
                          child: Transform.scale(
                            scale: uiScale,
                            child: child,
                          ),
                        ),
                      );
                    },
                    child: SafeArea(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // 2a. Header bar
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
                            child: Row(
                              children: [
                                _CircularBackButton(
                                  key: const ValueKey<String>(
                                    'app_icon_back_button',
                                  ),
                                  suspendGlass: _previewMounted,
                                  onTap: () {
                                    HapticUtils.tap();
                                    Navigator.of(context).maybePop();
                                  },
                                ),
                                Expanded(
                                  child: Text(
                                    l10n.trOr(
                                      'app_icon_screen_title',
                                      'Иконка приложения',
                                    ),
                                    textAlign: TextAlign.center,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 18,
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: -0.2,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 44),
                              ],
                            ),
                          ),

                          // 2b. Unclipped full-height Hero Carousel stage
                          Expanded(
                            child: Stack(
                              clipBehavior: Clip.none,
                              fit: StackFit.expand,
                              children: [
                                // Static untransformed resting target for morph measurements.
                                Center(
                                  child: IgnorePointer(
                                    child: SizedBox(
                                      key: _activeHeroBoxKey,
                                      width: _heroBoxSize,
                                      height: _heroBoxSize,
                                    ),
                                  ),
                                ),
                                ScrollConfiguration(
                                  key: const ValueKey<String>(
                                    'app_icon_hero_carousel',
                                  ),
                                  behavior:
                                      ScrollConfiguration.of(context).copyWith(
                                    dragDevices: const {
                                      ui.PointerDeviceKind.touch,
                                      ui.PointerDeviceKind.mouse,
                                      ui.PointerDeviceKind.trackpad,
                                    },
                                  ),
                                  child: PageView.builder(
                                    key: const ValueKey<String>(
                                      'app_icon_hero_pageview',
                                    ),
                                    controller: _pageController,
                                    clipBehavior: Clip.none,
                                    physics: const BouncingScrollPhysics(),
                                    itemCount: _variants.length,
                                    onPageChanged: _onPageChanged,
                                    itemBuilder: (context, index) {
                                      return _buildHeroCarouselItem(
                                        context,
                                        variant: _variants[index],
                                        index: index,
                                      );
                                    },
                                  ),
                                ),
                              ],
                            ),
                          ),

                          // 2c. Selected icon title + 2-line caption/hint
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 28),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                AnimatedSwitcher(
                                  duration: const Duration(milliseconds: 180),
                                  child: Text(
                                    l10n.trOr(
                                      preview.titleKey,
                                      preview.fallbackTitle,
                                    ),
                                    key: ValueKey<String>('title_${preview.id}'),
                                    textAlign: TextAlign.center,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 25,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: -0.4,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 6),
                                AnimatedSwitcher(
                                  duration: const Duration(milliseconds: 180),
                                  child: Text(
                                    '${l10n.trOr(preview.noteKey, preview.fallbackNote)} ${l10n.trOr('app_icon_preview_toggle_hint', 'Нажмите на иконку для превью на экране.')}',
                                    key: ValueKey<String>('note_${preview.id}'),
                                    textAlign: TextAlign.center,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color:
                                          Colors.white.withValues(alpha: 0.62),
                                      fontSize: 13.5,
                                      height: 1.35,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),

                          const SizedBox(height: 14),

                          // 2d. Compact toggle chip for icon-adaptive theme sync
                          if (tp != null)
                            Center(
                              child: GestureDetector(
                                key: const ValueKey<String>(
                                  'app_icon_sync_theme_chip',
                                ),
                                onTap: () {
                                  HapticUtils.selection();
                                  setState(() => _syncTheme = !_syncTheme);
                                },
                                child: AnimatedContainer(
                                  duration: const Duration(milliseconds: 200),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 13,
                                    vertical: 7,
                                  ),
                                  decoration: BoxDecoration(
                                    color: _syncTheme
                                        ? preview.accentColor
                                            .withValues(alpha: 0.18)
                                        : Colors.white.withValues(alpha: 0.08),
                                    borderRadius: BorderRadius.circular(20),
                                    border: Border.all(
                                      color: _syncTheme
                                          ? preview.accentColor
                                              .withValues(alpha: 0.65)
                                          : Colors.white
                                              .withValues(alpha: 0.14),
                                      width: 1.0,
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      iconoir.Palette(
                                        width: 15,
                                        height: 15,
                                        color: _syncTheme
                                            ? preview.accentColor
                                            : Colors.white
                                                .withValues(alpha: 0.72),
                                      ),
                                      const SizedBox(width: 7),
                                      Text(
                                        l10n.trOr(
                                          'app_icon_sync_theme_chip',
                                          'Подстраивать тему под иконку',
                                        ),
                                        style: TextStyle(
                                          color: _syncTheme
                                              ? Colors.white
                                              : Colors.white
                                                  .withValues(alpha: 0.76),
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                      const SizedBox(width: 7),
                                      AnimatedContainer(
                                        duration:
                                            const Duration(milliseconds: 180),
                                        width: 16,
                                        height: 16,
                                        decoration: BoxDecoration(
                                          shape: BoxShape.circle,
                                          color: _syncTheme
                                              ? preview.accentColor
                                              : Colors.transparent,
                                          border: Border.all(
                                            color: _syncTheme
                                                ? preview.accentColor
                                                : Colors.white
                                                    .withValues(alpha: 0.35),
                                            width: 1.4,
                                          ),
                                        ),
                                        child: _syncTheme
                                            ? const Icon(
                                                Icons.check_rounded,
                                                size: 11,
                                                color: Colors.black,
                                              )
                                            : null,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),

                          const SizedBox(height: 16),

                          // 2e. Synchronized bottom thumbnail strip
                          SizedBox(
                            height: 66,
                            child: ScrollConfiguration(
                              behavior: ScrollConfiguration.of(context).copyWith(
                                dragDevices: const {
                                  ui.PointerDeviceKind.touch,
                                  ui.PointerDeviceKind.mouse,
                                  ui.PointerDeviceKind.trackpad,
                                },
                              ),
                              child: ListView.separated(
                                key: const ValueKey<String>(
                                  'app_icon_thumbnail_strip',
                                ),
                                controller: _thumbController,
                                scrollDirection: Axis.horizontal,
                                physics: const BouncingScrollPhysics(),
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 20),
                                itemCount: _variants.length,
                                separatorBuilder: (_, __) =>
                                    const SizedBox(width: _thumbSpacing),
                                itemBuilder: (context, index) {
                                  final v = _variants[index];
                                  final isSelected = index == _previewIndex;
                                  final isApplied = v.id == activeId;
                                  return GestureDetector(
                                    key: ValueKey<String>(
                                      'app_icon_thumb_${v.id}',
                                    ),
                                    onTap: () => _selectIndexFromThumb(index),
                                    child: Center(
                                      child: AnimatedContainer(
                                        duration:
                                            const Duration(milliseconds: 200),
                                        width: isSelected ? 60 : 54,
                                        height: isSelected ? 60 : 54,
                                        padding: const EdgeInsets.all(3),
                                        decoration: ShapeDecoration(
                                          shape: SquircleBorder(
                                            side: BorderSide(
                                              color: isSelected
                                                  ? preview.accentColor
                                                  : Colors.transparent,
                                              width: 2.2,
                                            ),
                                          ),
                                        ),
                                        child: Stack(
                                          fit: StackFit.expand,
                                          children: [
                                            ClipPath(
                                              clipper: const ShapeBorderClipper(
                                                shape: SquircleBorder(),
                                              ),
                                              child: Image.asset(
                                                v.assetPath,
                                                fit: BoxFit.cover,
                                                filterQuality:
                                                    FilterQuality.medium,
                                                gaplessPlayback: true,
                                              ),
                                            ),
                                            if (isApplied)
                                              Positioned(
                                                right: 2,
                                                bottom: 2,
                                                child: Container(
                                                  width: 16,
                                                  height: 16,
                                                  decoration: BoxDecoration(
                                                    color: preview.accentColor,
                                                    shape: BoxShape.circle,
                                                    border: Border.all(
                                                      color: const Color(
                                                        0xFF0A0A0E,
                                                      ),
                                                      width: 1.5,
                                                    ),
                                                  ),
                                                  child: const Icon(
                                                    Icons.check_rounded,
                                                    size: 10,
                                                    color: Colors.black,
                                                  ),
                                                ),
                                              ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  );
                                },
                              ),
                            ),
                          ),

                          // 2f. Wide tactile bottom Apply button
                          Padding(
                            padding: const EdgeInsets.fromLTRB(20, 14, 20, 18),
                            child: _ApplyIconButton(
                              key: const ValueKey<String>(
                                'app_icon_apply_button',
                              ),
                              buttonColor: preview.buttonColor,
                              hasChanges: hasChanges,
                              isApplying: _isApplying,
                              applyLabel:
                                  l10n.trOr('app_icon_apply', 'Применить'),
                              appliedLabel:
                                  l10n.trOr('app_icon_applied', 'Установлена'),
                              onPressed: hasChanges ? _applySelected : null,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),

                  // 3. Full-Screen Realistic OS Home Screen Preview Layer
                  if (_previewMounted)
                    AnimatedBuilder(
                      animation: _previewMorphController,
                      builder: (context, child) {
                        final double t = _previewMorphController.value;
                        final double bgOpacity =
                            ((t - 0.10) / 0.68).clamp(0.0, 1.0);
                        // Keep scale == 1.0 during the initial hidden measurement
                        // frame so _homeSlotKey yields exact resting coordinates.
                        final double bgScale = _morphTargetRect == null
                            ? 1.0
                            : 1.06 - 0.06 * Curves.easeOutCubic.transform(t);
                        return Opacity(
                          opacity: bgOpacity,
                          child: Transform.scale(
                            scale: bgScale,
                            child: child,
                          ),
                        );
                      },
                      child: OsHomeScreenPreview(
                        key: const ValueKey<String>('app_icon_home_preview'),
                        shell: _detectedShell,
                        variant: _variants[_lockedPreviewIndex ?? _previewIndex],
                        isDark: isDarkBrightness,
                        theaverSlotKey: _homeSlotKey,
                        showTheaverIcon: _previewMorphController.status ==
                            AnimationStatus.completed,
                        gyroTiltListenable: _gyroTiltNotifier,
                        onDismiss: _closeHomePreview,
                      ),
                    ),

                  // 4. Shared-Element Flying Theaver Icon Overlay
                  if (_previewMounted &&
                      _previewMorphController.status !=
                          AnimationStatus.completed &&
                      _morphStartRect != null &&
                      _morphTargetRect != null)
                    AnimatedBuilder(
                      animation: _previewMorphController,
                      builder: (context, _) {
                        final flyingVariant =
                            _variants[_lockedPreviewIndex ?? _previewIndex];
                        final double curved = Curves.easeInOutCubic.transform(
                          _previewMorphController.value,
                        );
                        final Rect rect = Rect.lerp(
                          _morphStartRect!,
                          _morphTargetRect!,
                          curved,
                        )!;
                        final ShapeBorder morphShape = _morphIconShape(
                          shell: _detectedShell,
                          size: rect.width,
                          t: curved,
                        );
                        final double glintAlpha = 0.16 * (1.0 - curved);
                        final double shadowAlpha =
                            ui.lerpDouble(0.38, 0.24, curved) ?? 0.28;

                        return Positioned.fromRect(
                          rect: rect,
                          child: IgnorePointer(
                            child: Container(
                              key: const ValueKey<String>(
                                'app_icon_flying_overlay',
                              ),
                              decoration: ShapeDecoration(
                                shape: morphShape,
                                shadows: [
                                  BoxShadow(
                                    color: Colors.black
                                        .withValues(alpha: shadowAlpha),
                                    blurRadius: ui.lerpDouble(
                                          26.0,
                                          rect.width * 0.18,
                                          curved,
                                        ) ??
                                        12.0,
                                    offset: Offset(
                                      0,
                                      ui.lerpDouble(
                                            14.0,
                                            rect.width * 0.06,
                                            curved,
                                          ) ??
                                          4.0,
                                    ),
                                  ),
                                ],
                              ),
                              child: ClipPath(
                                clipper: ShapeBorderClipper(shape: morphShape),
                                child: Stack(
                                  fit: StackFit.expand,
                                  children: [
                                    Image.asset(
                                      flyingVariant.assetPath,
                                      fit: BoxFit.cover,
                                      filterQuality: FilterQuality.high,
                                      gaplessPlayback: true,
                                    ),
                                    if (glintAlpha > 0.005)
                                      DecoratedBox(
                                        decoration: BoxDecoration(
                                          gradient: LinearGradient(
                                            begin: Alignment.topLeft,
                                            end: Alignment.bottomRight,
                                            colors: [
                                              Colors.white.withValues(
                                                alpha: glintAlpha,
                                              ),
                                              Colors.transparent,
                                            ],
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        );
                      },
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

  ShapeBorder _morphIconShape({
    required OsHomeShell shell,
    required double size,
    required double t,
  }) {
    if (shell == OsHomeShell.pixel) {
      // Smoothly morph superellipse squircle (n=4.6) into Pixel circle (n=2.0).
      return SquircleBorder(exponent: ui.lerpDouble(4.6, 2.0, t)!);
    }
    if (shell.usesSquircleMask) {
      final double targetExp = shell == OsHomeShell.oneUi ? 3.8 : 4.6;
      return SquircleBorder(exponent: ui.lerpDouble(4.6, targetExp, t)!);
    }
    if (t < 0.72) {
      return SquircleBorder(exponent: ui.lerpDouble(4.6, 5.6, t / 0.72)!);
    }
    return RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(size * shell.iconCornerRatio),
    );
  }

  Widget _buildHeroCarouselItem(
    BuildContext context, {
    required AppIconVariant variant,
    required int index,
  }) {
    final double delta = (_pagePosition - index);
    final double dist = delta.abs().clamp(0.0, 1.2);
    final double scale = (1.0 - dist * 0.28).clamp(0.68, 1.0);
    final double scrimAlpha = (dist * 0.54).clamp(0.0, 0.54);
    final double scrollYaw = (-delta * 0.18).clamp(-0.24, 0.24);
    // Smooth continuous focus curve (eliminates binary snap/flicker at 0.35!).
    final double focus =
        Curves.easeOutCubic.transform((1.0 - dist / 0.85).clamp(0.0, 1.0));
    final bool isActiveIndex = index == _previewIndex;
    final bool isPressed = _pressedIndex == index;

    final motion = _isPointerInteracting || isPressed
        ? const Motion.interactiveSpring(snapToEnd: true)
        : const Motion.bouncySpring(snapToEnd: true);

    return Center(
      child: Opacity(
        // Hide the active carousel copy while it is flying in the overlay.
        opacity: (_previewMounted && index == (_lockedPreviewIndex ?? _previewIndex))
            ? 0.0
            : 1.0,
        child: Transform.scale(
          scale: scale,
          child: SingleMotionBuilder(
            value: isPressed ? 0.935 : 1.0,
            motion: motion,
            builder: (context, pressScale, _) {
              final double pressProgress =
                  ((1.0 - pressScale) / 0.065).clamp(0.0, 1.0);
              return Transform.scale(
                scale: pressScale.clamp(0.88, 1.04),
                child: SingleMotionBuilder(
                  value: isActiveIndex ? _pointerTiltX : 0.0,
                  motion: motion,
                  builder: (context, ptrX, _) {
                    return SingleMotionBuilder(
                      value: isActiveIndex ? _pointerTiltY : 0.0,
                      motion: motion,
                      builder: (context, ptrY, _) {
                        return ValueListenableBuilder<Offset>(
                          valueListenable: _gyroTiltNotifier,
                          builder: (context, gyro, _) {
                            // Full gyro on centered icon, subtle 30% depth on side icons.
                            final double gyroFactor = 0.30 + 0.70 * focus;
                            final double effectivePitch =
                                (ptrX + gyro.dx * gyroFactor)
                                    .clamp(-0.34, 0.34);
                            final double effectiveYaw =
                                (ptrY + gyro.dy * gyroFactor + scrollYaw)
                                    .clamp(-0.36, 0.36);

                            final Matrix4 matrix = Matrix4.identity()
                              ..setEntry(3, 2, 0.0012)
                              ..rotateX(effectivePitch)
                              ..rotateY(effectiveYaw);

                            final double glintX =
                                (effectiveYaw * 2.3).clamp(-0.88, 0.88);
                            final double glintY =
                                (-effectivePitch * 2.3).clamp(-0.88, 0.88);

                            // Keep halo and specular brightness steady on press
                            // so touching the icon never flashes the screen.
                            final double haloAlpha = 0.36 * focus;
                            final double glintAlpha = 0.18 * focus;
                            final double borderAlpha = 0.07 + 0.15 * focus;

                            return SizedBox(
                              width: _heroBoxSize,
                              height: _heroBoxSize,
                              child: Stack(
                                clipBehavior: Clip.none,
                                alignment: Alignment.center,
                                children: [
                                  // Natural, unclipped two-stage squircle shadow
                                  // and colored ambient bounce painted directly on
                                  // the 2D canvas outside the 3D Matrix4 transform
                                  // (zero hard box cutoff and zero GPU shimmer).
                                  Positioned.fill(
                                    child: IgnorePointer(
                                      child: CustomPaint(
                                        painter: _NaturalSquircleShadowPainter(
                                          glowColor: variant.glowSecondary,
                                          haloAlpha: haloAlpha,
                                          farShadowAlpha: math.max(
                                            0.16,
                                            (0.40 + 0.04 * pressProgress) -
                                                dist * 0.22,
                                          ),
                                          nearShadowAlpha: math.max(
                                            0.12,
                                            (0.30 + 0.08 * pressProgress) -
                                                dist * 0.16,
                                          ),
                                          tiltOffset: Offset(
                                            -effectiveYaw * 22.0,
                                            effectivePitch * 16.0,
                                          ),
                                          pressProgress: pressProgress,
                                        ),
                                      ),
                                    ),
                                  ),

                              // Interactive 3D Icon Squircle
                              MouseRegion(
                                onHover: isActiveIndex
                                    ? (event) => _updatePointerTilt(
                                          event.localPosition,
                                          _heroBoxSize,
                                        )
                                    : null,
                                onExit: isActiveIndex
                                    ? (_) => _resetPointerTilt(
                                          clearPressed: false,
                                        )
                                    : null,
                                child: Listener(
                                  behavior: HitTestBehavior.translucent,
                                  onPointerDown: (event) {
                                    HapticUtils.selection();
                                    _pressDownTime = DateTime.now();
                                    _pressDownGlobalPos = event.position;
                                    _wasHoldInspecting = false;
                                    setState(() => _pressedIndex = index);
                                    if (isActiveIndex) {
                                      _updatePointerTilt(
                                        event.localPosition,
                                        _heroBoxSize,
                                        isPress: true,
                                      );
                                    }
                                  },
                                  onPointerMove: (event) {
                                    if (_pressedIndex != index) return;
                                    final downPos = _pressDownGlobalPos;
                                    final downAt = _pressDownTime;
                                    if (downPos != null &&
                                        (event.position - downPos).distance >
                                            14.0) {
                                      _wasHoldInspecting = true;
                                    }
                                    if (downAt != null &&
                                        DateTime.now()
                                                .difference(downAt)
                                                .inMilliseconds >
                                            260) {
                                      _wasHoldInspecting = true;
                                    }
                                    if (isActiveIndex) {
                                      _updatePointerTilt(
                                        event.localPosition,
                                        _heroBoxSize,
                                        isPress: true,
                                      );
                                    }
                                  },
                                  onPointerUp: (_) {
                                    final downAt = _pressDownTime;
                                    if (downAt != null &&
                                        DateTime.now()
                                                .difference(downAt)
                                                .inMilliseconds >
                                            260) {
                                      _wasHoldInspecting = true;
                                    }
                                    _resetPointerTilt();
                                  },
                                  onPointerCancel: (_) {
                                    _wasHoldInspecting = true;
                                    _resetPointerTilt();
                                  },
                                  child: GestureDetector(
                                    key: ValueKey<String>(
                                      'app_icon_hero_${variant.id}',
                                    ),
                                    onTap: () {
                                      if (_wasHoldInspecting) {
                                        _wasHoldInspecting = false;
                                        return;
                                      }
                                      if (!isActiveIndex) {
                                        _selectIndexFromThumb(index);
                                      } else {
                                        _openHomePreview();
                                      }
                                    },
                                    child: Transform(
                                      key: ValueKey<String>(
                                        'app_icon_transform_${variant.id}',
                                      ),
                                      alignment: Alignment.center,
                                      transform: matrix,
                                      child: SizedBox(
                                        width: _heroBoxSize,
                                        height: _heroBoxSize,
                                        child: ClipPath(
                                          clipper: const ShapeBorderClipper(
                                            shape: SquircleBorder(),
                                          ),
                                          child: Stack(
                                            fit: StackFit.expand,
                                            children: [
                                              Image.asset(
                                                variant.assetPath,
                                                key: ValueKey<String>(
                                                  'app_icon_img_${variant.id}',
                                                ),
                                                fit: BoxFit.cover,
                                                filterQuality:
                                                    FilterQuality.high,
                                                gaplessPlayback: true,
                                              ),
                                              if (glintAlpha > 0.004)
                                                IgnorePointer(
                                                  child: DecoratedBox(
                                                    decoration: BoxDecoration(
                                                      gradient: LinearGradient(
                                                        begin: Alignment(
                                                          -0.9 + glintX,
                                                          -0.9 + glintY,
                                                        ),
                                                        end: Alignment(
                                                          0.9 + glintX,
                                                          0.9 + glintY,
                                                        ),
                                                        colors: [
                                                          Colors.white
                                                              .withValues(
                                                            alpha: glintAlpha,
                                                          ),
                                                          Colors.white
                                                              .withValues(
                                                            alpha:
                                                                glintAlpha *
                                                                    0.22,
                                                          ),
                                                          Colors.transparent,
                                                        ],
                                                        stops: const [
                                                          0.0,
                                                          0.38,
                                                          0.74,
                                                        ],
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                              IgnorePointer(
                                                child: DecoratedBox(
                                                  decoration: ShapeDecoration(
                                                    shape: SquircleBorder(
                                                      side: BorderSide(
                                                        color: Colors.white
                                                            .withValues(
                                                          alpha: borderAlpha,
                                                        ),
                                                        width: 1.0,
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                              ),
                                              if (scrimAlpha > 0.008)
                                                IgnorePointer(
                                                  child: ColoredBox(
                                                    color: Colors.black
                                                        .withValues(
                                                      alpha: scrimAlpha,
                                                    ),
                                                  ),
                                                ),
                                              if (isActiveIndex)
                                                const ColoredBox(
                                                  key: ValueKey<String>(
                                                    'app_icon_hero_active',
                                                  ),
                                                  color: Colors.transparent,
                                                ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    );
                  },
                );
              },
            ),
              );
            },
          ),
        ),
      ),
    );
  }
}

/// Paints the full-bleed ambient glow using the dithered GLSL fragment shader
/// (`shaders/app_icon_glow.frag`), falling back seamlessly to an identical
/// dual-lobe Canvas radial gradient while the shader warms up or on software
/// embedders / tests.
class _AmbientGlowPainter extends CustomPainter {
  final ui.FragmentShader? shader;
  final Color primary;
  final Color secondary;
  final Offset centerNormalized;
  final double boost;

  const _AmbientGlowPainter({
    required this.shader,
    required this.primary,
    required this.secondary,
    required this.centerNormalized,
    required this.boost,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final activeShader = shader;
    if (activeShader != null) {
      try {
        activeShader
          ..setFloat(0, size.width)
          ..setFloat(1, size.height)
          ..setFloat(2, centerNormalized.dx)
          ..setFloat(3, centerNormalized.dy)
          ..setFloat(4, primary.r)
          ..setFloat(5, primary.g)
          ..setFloat(6, primary.b)
          ..setFloat(7, 1.0)
          ..setFloat(8, secondary.r)
          ..setFloat(9, secondary.g)
          ..setFloat(10, secondary.b)
          ..setFloat(11, 1.0)
          ..setFloat(12, boost);
        canvas.drawRect(rect, Paint()..shader = activeShader);
        return;
      } catch (_) {
        // Gracefully fall back to Canvas radial glow on unsupported renderers.
      }
    }

    // Identical Canvas fallback — zero visual snap when shader activates.
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF0B0B11), Color(0xFF07070A)],
        ).createShader(rect),
    );

    final align = Alignment(
      centerNormalized.dx * 2.0 - 1.0,
      centerNormalized.dy * 2.0 - 1.0,
    );
    canvas.drawRect(
      rect,
      Paint()
        ..shader = RadialGradient(
          center: align,
          radius: 1.05,
          colors: [
            primary.withValues(alpha: 0.72 + 0.08 * boost),
            primary.withValues(alpha: 0.34),
            Colors.transparent,
          ],
          stops: const [0.0, 0.42, 1.0],
        ).createShader(rect),
    );
    canvas.drawRect(
      rect,
      Paint()
        ..shader = RadialGradient(
          center: Alignment(align.x, align.y + 0.03),
          radius: 0.56,
          colors: [
            secondary.withValues(alpha: 0.28 + 0.12 * boost),
            Colors.transparent,
          ],
          stops: const [0.0, 1.0],
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(covariant _AmbientGlowPainter oldDelegate) =>
      oldDelegate.shader != shader ||
      oldDelegate.primary != primary ||
      oldDelegate.secondary != secondary ||
      oldDelegate.centerNormalized != centerNormalized ||
      oldDelegate.boost != boost;
}

/// Paints a natural, unclipped two-stage squircle elevation shadow plus a soft
/// colored ambient bounce hugging the exact [SquircleBorder] silhouette.
///
/// Rendered on an unclipped 2D [Canvas] behind (and outside) the 3D perspective
/// [Transform], so Gaussian blur tails extend freely without hard box borders
/// and without perspective-matrix shimmer.
class _NaturalSquircleShadowPainter extends CustomPainter {
  final Color glowColor;
  final double haloAlpha;
  final double farShadowAlpha;
  final double nearShadowAlpha;
  final Offset tiltOffset;
  final double pressProgress;

  const _NaturalSquircleShadowPainter({
    required this.glowColor,
    required this.haloAlpha,
    required this.farShadowAlpha,
    required this.nearShadowAlpha,
    required this.tiltOffset,
    required this.pressProgress,
  });

  static const SquircleBorder _squircle = SquircleBorder();

  @override
  void paint(Canvas canvas, Size size) {
    final Rect baseRect = Offset.zero & size;
    final double t = pressProgress.clamp(0.0, 1.0);

    // 1. Colored squircle bounce halo (follows exact squircle shape, soft Gaussian decay)
    if (haloAlpha > 0.004) {
      final Rect haloRect = baseRect.inflate(4.0).shift(
            Offset(tiltOffset.dx * 1.15, tiltOffset.dy * 1.15),
          );
      canvas.drawPath(
        _squircle.getOuterPath(haloRect),
        Paint()
          ..color = glowColor.withValues(alpha: haloAlpha * 0.68)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 34.0),
      );
    }

    // 2. Wide diffused elevation shadow (smoothly tightens as the icon depresses)
    final double farY = ui.lerpDouble(20.0, 11.0, t)!;
    final double farBlur = ui.lerpDouble(28.0, 17.0, t)!;
    final double farDeflate = ui.lerpDouble(2.0, 5.0, t)!;
    final Rect farRect = baseRect.deflate(farDeflate).shift(
          Offset(tiltOffset.dx, farY + tiltOffset.dy),
        );
    canvas.drawPath(
      _squircle.getOuterPath(farRect),
      Paint()
        ..color = Colors.black.withValues(alpha: farShadowAlpha)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, farBlur),
    );

    // 3. Crisp near ambient-occlusion contact shadow right under the squircle
    final double nearY = ui.lerpDouble(8.0, 4.0, t)!;
    final double nearBlur = ui.lerpDouble(10.0, 5.5, t)!;
    final Rect nearRect = baseRect.deflate(3.0).shift(
          Offset(tiltOffset.dx * 0.4, nearY + tiltOffset.dy * 0.4),
        );
    canvas.drawPath(
      _squircle.getOuterPath(nearRect),
      Paint()
        ..color = Colors.black.withValues(alpha: nearShadowAlpha)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, nearBlur),
    );
  }

  @override
  bool shouldRepaint(covariant _NaturalSquircleShadowPainter oldDelegate) =>
      oldDelegate.glowColor != glowColor ||
      oldDelegate.haloAlpha != haloAlpha ||
      oldDelegate.farShadowAlpha != farShadowAlpha ||
      oldDelegate.nearShadowAlpha != nearShadowAlpha ||
      oldDelegate.tiltOffset != tiltOffset ||
      oldDelegate.pressProgress != pressProgress;
}

class _CircularBackButton extends StatelessWidget {
  final VoidCallback onTap;
  final bool suspendGlass;

  const _CircularBackButton({
    super.key,
    required this.onTap,
    this.suspendGlass = false,
  });

  @override
  Widget build(BuildContext context) {
    final glassProvider = LiquidGlassProvider.maybeOf(context);
    final bool useGlass =
        !suspendGlass && glassProvider != null && glassProvider.enabled;

    if (useGlass) {
      // Force dark backdrop tokens so Liquid Glass renders smoked translucent
      // refraction with adaptive rim highlight over the dark ambient glow even
      // when the global app theme is Light.
      final darkGlassTheme = Theme.of(context).copyWith(
        brightness: Brightness.dark,
        scaffoldBackgroundColor: const Color(0xFF07070A),
      );
      return Theme(
        data: darkGlassTheme,
        child: SizedBox(
          width: 44,
          height: 44,
          child: TheavFloatingSurface(
            borderRadius: 22.0,
            child: Material(
              type: MaterialType.transparency,
              child: InkWell(
                borderRadius: BorderRadius.circular(22.0),
                onTap: onTap,
                child: const Center(
                  child: iconoir.NavArrowLeft(
                    width: 22,
                    height: 22,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.50),
          shape: BoxShape.circle,
          border: Border.all(
            color: Colors.white.withValues(alpha: 0.14),
            width: 0.9,
          ),
        ),
        child: const Center(
          child: iconoir.NavArrowLeft(
            width: 22,
            height: 22,
            color: Colors.white,
          ),
        ),
      ),
    );
  }
}

class _ApplyIconButton extends StatefulWidget {
  final Color buttonColor;
  final bool hasChanges;
  final bool isApplying;
  final String applyLabel;
  final String appliedLabel;
  final VoidCallback? onPressed;

  const _ApplyIconButton({
    super.key,
    required this.buttonColor,
    required this.hasChanges,
    required this.isApplying,
    required this.applyLabel,
    required this.appliedLabel,
    required this.onPressed,
  });

  @override
  State<_ApplyIconButton> createState() => _ApplyIconButtonState();
}

class _ApplyIconButtonState extends State<_ApplyIconButton> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final bool enabled = widget.hasChanges && !widget.isApplying;
    final Color fill = enabled
        ? widget.buttonColor
        : Colors.white.withValues(alpha: 0.12);
    final Color fg =
        enabled ? Colors.white : Colors.white.withValues(alpha: 0.72);

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: enabled ? (_) => setState(() => _pressed = true) : null,
      onTapUp: enabled ? (_) => setState(() => _pressed = false) : null,
      onTapCancel: () => setState(() => _pressed = false),
      onTap: enabled ? widget.onPressed : null,
      child: SingleMotionBuilder(
        value: _pressed ? 0.965 : 1.0,
        motion: _pressed
            ? const Motion.interactiveSpring(snapToEnd: true)
            : const Motion.bouncySpring(snapToEnd: true),
        builder: (context, scale, child) => Transform.scale(
          scale: scale.clamp(0.92, 1.03),
          child: child,
        ),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          height: 54,
          decoration: BoxDecoration(
            color: fill,
            borderRadius: BorderRadius.circular(27),
            boxShadow: enabled
                ? [
                    BoxShadow(
                      color: widget.buttonColor.withValues(alpha: 0.36),
                      blurRadius: 18,
                      offset: const Offset(0, 6),
                    ),
                  ]
                : null,
          ),
          child: Center(
            child: widget.isApplying
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.2,
                      valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                    ),
                  )
                : Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (!enabled) ...[
                        Icon(Icons.check_rounded, size: 18, color: fg),
                        const SizedBox(width: 8),
                      ],
                      Text(
                        enabled ? widget.applyLabel : widget.appliedLabel,
                        style: TextStyle(
                          color: fg,
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.1,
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
