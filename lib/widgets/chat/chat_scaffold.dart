import 'dart:math' as math;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:theav_blur/theav_blur.dart';
import '../../models/theav_theme.dart';
import '../../services/liquid_glass_provider.dart';
import '../../services/wallpaper_provider.dart';
import '../../utils/blur_utils.dart';
import '../../utils/swipe_back_route.dart';
import '../design_system/theav_status_bar_blur.dart';
import '../theme/baked_chat_wallpaper.dart';
import '../theme/motion_wallpaper_wrapper.dart';
import '../tiling/tile_viewport_scope.dart';
import 'chat_effect_layer.dart';
import 'chat_foreground_overlay_scope.dart';
import 'chat_snow_shelf.dart';


export '../theme/tiled_wallpaper_pattern.dart';

/// Unified scaffold for all chat screens (private chat, group chat, channel).
/// Supports custom wallpapers, floating glass AppBar, bottom input bars,
/// and smooth back navigation with keyboard dismissal.
class ChatScaffold extends StatelessWidget {
  final Widget body;
  final Widget? appBar;
  final Widget? bottomBar;
  final Widget? floatingActionButton;
  final Widget? customBackground;
  final Color? backgroundColor;
  final bool? canPop;
  final void Function(bool didPop, dynamic result)? onPopInvoked;
  final bool swipeBackBlocked;
  final bool enableStatusBarBlur;
  final bool enableBottomScrollEdge;
  final double? bottomScrollEdgeHeight;
  final String? effectChatType;
  final bool enableChatEffects;
  final Widget? modalBackdropOverlay;
  final Widget? floatingBottomOverlay;

  const ChatScaffold({
    Key? key,
    required this.body,
    this.appBar,
    this.bottomBar,
    this.floatingActionButton,
    this.customBackground,
    this.backgroundColor,
    this.canPop,
    this.onPopInvoked,
    this.swipeBackBlocked = false,
    this.enableStatusBarBlur = true,
    this.enableBottomScrollEdge = true,
    this.bottomScrollEdgeHeight,
    this.effectChatType,
    this.enableChatEffects = true,
    this.modalBackdropOverlay,
    this.floatingBottomOverlay,
  }) : super(key: key);

  /// Helper to calculate standard top padding for chat message lists
  /// when a floating glass app bar is positioned over the content.
  static double getTopContentPadding(BuildContext context) {
    return MediaQuery.of(context).padding.top + kToolbarHeight + 16.0;
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final bool isKeyboardVisible = bottomInset > 0;
    final defaultCanPop = canPop ?? !isKeyboardVisible;

    final Widget stackContent = Stack(
      fit: StackFit.expand,
      children: [
        // 1. Wallpaper background layer
        KeyedSubtree(
          key: const ValueKey<String>('chat_scaffold_background'),
          child: _buildBackground(context),
        ),

        // 1b. Server-driven seasonal/event animations behind messages
        if (enableChatEffects)
          Positioned.fill(
            key: const ValueKey<String>('chat_scaffold_effects_behind'),
            child: ChatEffectLayer(
              surface: 'chat',
              layer: 'behind_messages',
              chatType: effectChatType,
              registerHost: true,
            ),
          ),

        // 2. Main content layer
        Positioned.fill(
          key: const ValueKey<String>('chat_scaffold_body'),
          child: Column(
            children: [
              Expanded(child: body),
              if (bottomBar != null)
                SafeArea(
                  top: false,
                  child: bottomBar!,
                ),
            ],
          ),
        ),

        // 3. Top scroll edge / status bar blur
        Positioned(
          key: const ValueKey<String>('chat_scaffold_status_bar_blur'),
          top: 0,
          left: 0,
          right: 0,
          child: TheavStatusBarBlur(
            enabled: enableStatusBarBlur,
            requireGlass: true,
            useSharedBatch: true,
          ),
        ),

        // 4. Floating AppBar layer
        if (appBar != null)
          Positioned(
            key: const ValueKey<String>('chat_scaffold_app_bar'),
            top: 0,
            left: 0,
            right: 0,
            child: appBar!,
          ),

        // 5. Floating Action Button layer
        if (floatingActionButton != null)
          Positioned(
            key: const ValueKey<String>('chat_scaffold_fab'),
            right: 16,
            bottom: bottomInset + 80,
            child: floatingActionButton!,
          ),

        // 6. Server-driven burst/foreground animations strictly non-interactive
        if (enableChatEffects)
          Positioned.fill(
            key: const ValueKey<String>('chat_scaffold_effects_above'),
            child: ChatEffectLayer(
              surface: 'chat',
              layer: 'above_messages',
              chatType: effectChatType,
            ),
          ),

        // 7. Settled snow rims & shaken micro-crystals on background/header UI capsules
        if (enableChatEffects)
          Positioned.fill(
            key: const ValueKey<String>('chat_scaffold_snow_lower'),
            child: ChatSnowShelfOverlay(
              maxZIndex: floatingBottomOverlay != null ? 9 : null,
              includeDislodgedFlakes: true,
            ),
          ),

        // 8. Dimmed backdrop blur stage (e.g. round video recording) blurring messages, AppBar, falling snow, and lower snow caps
        if (modalBackdropOverlay != null)
          Positioned.fill(
            key: const ValueKey<String>('chat_scaffold_modal_backdrop'),
            child: modalBackdropOverlay!,
          ),

        // 9. Persistent floating bottom composer / emoji panel remaining crisp above any modal backdrop blur
        if (floatingBottomOverlay != null)
          Positioned.fill(
            key: const ValueKey<String>('chat_scaffold_floating_bottom'),
            child: floatingBottomOverlay!,
          ),

        // 10. Settled snow rims for crisp bottom composer capsules above modal backdrop blur
        if (enableChatEffects && floatingBottomOverlay != null)
          const Positioned.fill(
            key: ValueKey<String>('chat_scaffold_snow_upper'),
            child: ChatSnowShelfOverlay(
              minZIndex: 10,
              includeDislodgedFlakes: false,
            ),
          ),

        // 11. Screen-local foreground recording controls (enlarging record button, 3D voice ring, lock pill) above all chat effects & snow overlays
        const Positioned.fill(
          key: ValueKey<String>('chat_scaffold_foreground_overlay'),
          child: ChatForegroundOverlayLayer(),
        ),
      ],
    );

    final Widget scopedStack = ChatForegroundOverlayScope(
      child: ChatSnowShelfScope(
        surface: 'chat',
        enabled: enableChatEffects,
        child: stackContent,
      ),
    );

    final Widget batchedStack = BlurBatch(child: scopedStack);
    final Widget groupedStack = BackdropGroup.of(context) == null
        ? BackdropGroup(child: batchedStack)
        : batchedStack;

    return SwipeBackPopScope(
      swipeBackEnabled: !swipeBackBlocked,
      child: PopScope(
        canPop: defaultCanPop,
        onPopInvokedWithResult: (didPop, result) {
          if (!didPop) {
            if (isKeyboardVisible) {
              FocusScope.of(context).unfocus();
            }
            if (onPopInvoked != null) {
              onPopInvoked!(didPop, result);
            }
          }
        },
        child: Scaffold(
          resizeToAvoidBottomInset: false,
          backgroundColor:
              backgroundColor ?? Theme.of(context).scaffoldBackgroundColor,
          body: groupedStack,
        ),
      ),
    );
  }

  Widget _buildBackground(BuildContext context) {
    if (customBackground != null) {
      return customBackground!;
    }

    final themeExt = Theme.of(context).extension<TheavThemeExtension>();
    final wp = themeExt?.wallpaper;
    final wallpaperPath = context.watch<WallpaperProvider?>()?.wallpaperPath;

    if (wp != null) {
      final bool hasSvgPattern = wp.patternOpacity > 0 &&
          ((wp.assetSvgPath != null && wp.assetSvgPath!.isNotEmpty) ||
              (!kIsWeb &&
                  wp.customSvgPath != null &&
                  wp.customSvgPath!.isNotEmpty));
      final bool isPureSolid = wp.type != 'image' &&
          wp.fourCornerGradient == null &&
          !hasSvgPattern;

      if (isPureSolid) {
        return Positioned.fill(
          child: ColoredBox(color: wp.backgroundColor),
        );
      }

      final Widget content = BakedChatWallpaper(
        wallpaper: wp,
        fallbackWallpaperPath: wallpaperPath,
      );

      if (wp.motionEnabled) {
        return Positioned.fill(
          child: MotionWallpaperWrapper(
            enabled: true,
            child: content,
          ),
        );
      }

      return Positioned.fill(
        child: RepaintBoundary(child: content),
      );
    }

    if (!kIsWeb && wallpaperPath != null && wallpaperPath.isNotEmpty) {
      return Positioned.fill(
        child: RepaintBoundary(
          child: BakedChatWallpaper(
            fallbackWallpaperPath: wallpaperPath,
          ),
        ),
      );
    }

    return const SizedBox.shrink();
  }
}

/// Fading bottom scroll edge blur placed under the input field (above messages, below input).
class ChatBottomScrollEdge extends StatelessWidget {
  final double? height;

  const ChatBottomScrollEdge({Key? key, this.height}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    if (TileViewportScope.hasBottomNeighborOf(context)) {
      return const SizedBox.shrink();
    }
    final glassProvider = LiquidGlassProvider.maybeOf(context);
    final isGlass = glassProvider?.enabled ?? false;
    if (!isGlass || !BlurUtils.shouldBlurMaterialHud(context)) {
      return const SizedBox.shrink();
    }

    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    // Hide bottom scroll edge when virtual keyboard is visible
    if (bottomInset > 0) return const SizedBox.shrink();

    final double rawBlur = glassProvider?.blur ?? 8.0;
    if (rawBlur <= 0.0) return const SizedBox.shrink();

    final safeBottom = MediaQuery.paddingOf(context).bottom;
    final edgeHeight = height ?? math.max(safeBottom + 52.0, 52.0);
    final double effectiveBlur = math.max(rawBlur, 8.0);

    return Positioned(
      bottom: 0,
      left: 0,
      right: 0,
      height: edgeHeight,
      child: ProgressiveEdgeBlur(
        edge: BlurEdge.bottom,
        sigma: effectiveBlur,
        tintColor: Colors.transparent,
      ),
    );
  }
}

