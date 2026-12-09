import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;
import 'package:just_audio/just_audio.dart';
import 'package:provider/provider.dart';

import '../../config/app_config.dart';
import '../../l10n/app_localizations.dart';
import '../../models/campaign_models.dart';
import '../../services/campaign_provider.dart';
import '../../services/campaign_service.dart';
import '../../services/deep_link_service.dart';
import '../../services/glass_toast_service.dart';
import '../../services/power_saving_provider.dart';
import '../../services/profile_theme_provider.dart';
import '../../utils/link_opener.dart';
import '../bot/mini_app_webview_sheet.dart';
import 'campaign_editorial_tokens.dart';
import 'campaign_modal_sheet.dart';
import 'campaign_share_card.dart';
import 'campaign_slide_views.dart';

/// Fullscreen Story Deck for Server-Driven Campaigns & Year in Review.
///
/// - Adapts dynamically to the user's active app theme (`context.theav`).
/// - Supports full-bleed 9:16 per-slide background images (`slide.backgroundImageUrl`)
///   with a compact matte/frosted content card on top.
/// - Calm manual paging (no surprise auto-close on the final slide; desktop backdrop
///   dismiss + `←`/`→`/`Esc`; `Space` never hijacks focused buttons or checkboxes).
class CampaignStoryScreen extends StatefulWidget {
  final CampaignRenderBundle bundle;

  const CampaignStoryScreen({
    super.key,
    required this.bundle,
  });

  static Future<void> show(
    BuildContext context,
    CampaignRenderBundle bundle,
  ) {
    return Navigator.of(context, rootNavigator: true).push<void>(
      PageRouteBuilder<void>(
        opaque: false,
        barrierDismissible: true,
        barrierColor: Colors.black.withValues(alpha: 0.72),
        transitionDuration: CampaignEditorialPalette.kSlideFade,
        reverseTransitionDuration: const Duration(milliseconds: 180),
        pageBuilder: (_, __, ___) => CampaignStoryScreen(bundle: bundle),
        transitionsBuilder: (_, animation, __, child) {
          return FadeTransition(
            opacity: CurvedAnimation(
              parent: animation,
              curve: CampaignEditorialPalette.kCurve,
            ),
            child: child,
          );
        },
      ),
    );
  }

  @override
  State<CampaignStoryScreen> createState() => _CampaignStoryScreenState();
}

class _CampaignStoryScreenState extends State<CampaignStoryScreen>
    with WidgetsBindingObserver {
  int _index = 0;
  bool _hideTopPeer = false;
  bool _isClaimingReward = false;
  bool _completedSent = false;
  bool _isMuted = false;
  CampaignRewardInfo? _reward;

  final GlobalKey _shareBoundaryKey = GlobalKey();
  final FocusNode _keyboardFocusNode = FocusNode();

  AudioPlayer? _bgPlayer;
  AudioPlayer? _sfxPlayer;
  double _verticalDragDy = 0.0;

  List<CampaignSlide> get _slides => widget.bundle.slides;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _reward = widget.bundle.reward;
    _isMuted = widget.bundle.audio?.defaultMuted ?? false;

    if (_slides.isEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Navigator.of(context).maybePop();
      });
      return;
    }

    CampaignProvider.activeInstance?.markOpened(widget.bundle.slug);
    if (_slides.length <= 1) {
      _markCompletedOnce();
    }
    unawaited(_initAudio());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _keyboardFocusNode.requestFocus();
    });
  }

  Future<void> _initAudio() async {
    final audio = widget.bundle.audio;
    if (audio == null || audio.backgroundUrl.isEmpty) return;
    final resolved = CampaignService.resolveAssetUrl(audio.backgroundUrl);
    if (resolved.isEmpty) return;
    try {
      final player = AudioPlayer();
      _bgPlayer = player;
      await player.setUrl(resolved);
      if (!mounted) {
        unawaited(player.dispose());
        return;
      }
      await player.setLoopMode(audio.loop ? LoopMode.one : LoopMode.off);
      await player.setVolume(_isMuted ? 0.0 : audio.volume);
      if (mounted && !_isMuted) {
        try {
          await player.play();
        } catch (playErr) {
          // Web browsers may block unmuted autoplay; reflect muted state honestly on the button
          debugPrint('[CampaignStoryScreen] autoplay blocked: $playErr');
          if (mounted) setState(() => _isMuted = true);
        }
      }
    } catch (e) {
      debugPrint('[CampaignStoryScreen] bg audio init error: $e');
    }
  }

  Future<void> _playSfx(String rawUrl) async {
    if (_isMuted || rawUrl.trim().isEmpty) return;
    final resolved = CampaignService.resolveAssetUrl(rawUrl);
    if (resolved.isEmpty) return;
    try {
      _sfxPlayer ??= AudioPlayer();
      await _sfxPlayer!.stop();
      await _sfxPlayer!.setUrl(resolved);
      await _sfxPlayer!.setVolume(0.65);
      unawaited(_sfxPlayer!.play());
    } catch (e) {
      debugPrint('[CampaignStoryScreen] sfx error: $e');
    }
  }

  void _toggleMute() {
    HapticFeedback.selectionClick();
    setState(() => _isMuted = !_isMuted);
    final player = _bgPlayer;
    if (player != null) {
      if (_isMuted) {
        unawaited(player.setVolume(0.0));
        unawaited(player.pause());
      } else {
        final vol = widget.bundle.audio?.volume ?? 0.35;
        unawaited(player.setVolume(vol));
        unawaited(player.play());
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final player = _bgPlayer;
    if (player == null) return;
    if (state == AppLifecycleState.paused || state == AppLifecycleState.inactive) {
      unawaited(player.pause());
    } else if (state == AppLifecycleState.resumed && !_isMuted) {
      unawaited(player.play());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _keyboardFocusNode.dispose();
    unawaited(_bgPlayer?.dispose());
    unawaited(_sfxPlayer?.dispose());
    super.dispose();
  }

  void _markCompletedOnce() {
    if (_completedSent) return;
    _completedSent = true;
    CampaignProvider.activeInstance?.markCompleted(
      widget.bundle.slug,
      _slides.isEmpty ? 0 : _slides.length - 1,
    );
  }

  void _goNext({bool allowCloseAtEnd = false}) {
    if (_slides.isEmpty) {
      Navigator.of(context).maybePop();
      return;
    }
    if (_index >= _slides.length - 1) {
      _markCompletedOnce();
      if (allowCloseAtEnd) {
        Navigator.of(context).maybePop();
      }
      return;
    }
    HapticFeedback.selectionClick();
    setState(() => _index++);
    CampaignProvider.activeInstance?.markSlideViewed(widget.bundle.slug, _index);
    if (_index == _slides.length - 1) {
      _markCompletedOnce();
    }
    final slideSfx = _slides[_index].sfxUrl;
    if (slideSfx.isNotEmpty) {
      unawaited(_playSfx(slideSfx));
    } else if (widget.bundle.audio?.transitionSfxUrl.isNotEmpty == true) {
      unawaited(_playSfx(widget.bundle.audio!.transitionSfxUrl));
    }
  }

  void _goPrev() {
    if (_index <= 0) return;
    HapticFeedback.selectionClick();
    setState(() => _index--);
  }

  Future<void> _handleAction(CampaignAction action) async {
    HapticFeedback.selectionClick();
    switch (action.type) {
      case 'dismiss':
        Navigator.of(context).maybePop();
        break;
      case 'open_campaign':
        final targetSlug = action.slug.isNotEmpty ? action.slug : action.target;
        if (targetSlug.trim().isNotEmpty) {
          final navContext = context;
          Navigator.of(navContext).maybePop();
          if (navContext.mounted) {
            unawaited(CampaignLauncher.openBySlug(navContext, targetSlug));
          }
        }
        break;
      case 'share_card':
        final slide = _slides[_index];
        if (slide.shareData != null) {
          await CampaignShareExporter.showShareOptions(
            context,
            boundaryKey: _shareBoundaryKey,
            data: slide.shareData!,
            onShared: () {
              CampaignProvider.activeInstance?.markShared(widget.bundle.slug);
            },
          );
        }
        break;
      case 'claim_reward':
        await _handleClaimReward();
        break;
      case 'open_mini_app':
        final targetUrl = action.target.isNotEmpty
            ? action.target
            : widget.bundle.miniAppUrl;
        if (targetUrl.isNotEmpty) {
          await openMiniAppSheet(
            context,
            botId: action.botId.isNotEmpty
                ? action.botId
                : widget.bundle.miniAppBotId,
            url: targetUrl,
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
    }
  }

  Future<void> _handleClaimReward() async {
    if (_isClaimingReward) return;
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
    setState(() => _isClaimingReward = true);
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
        setState(() {
          _reward = _reward?.copyWith(claimed: true);
        });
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
      if (mounted) setState(() => _isClaimingReward = false);
    }
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      Navigator.of(context).maybePop();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
      _goNext(allowCloseAtEnd: false);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
      _goPrev();
      return KeyEventResult.handled;
    }
    // Never hijack Space when keyboard focus sits on a button, quiz card, or checkbox
    if (event.logicalKey == LogicalKeyboardKey.space && node.hasPrimaryFocus) {
      _goNext(allowCloseAtEnd: false);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Widget _buildBackgroundLayer(
    CampaignSlide slide,
    CampaignEditorialPalette palette,
    bool reduceMotion,
  ) {
    final bgUrl = CampaignService.resolveAssetUrl(slide.backgroundImageUrl);
    if (bgUrl.isEmpty) {
      return const SizedBox.shrink();
    }
    final double dim = slide.backgroundDim > 0 ? slide.backgroundDim : 0.14;
    return Positioned.fill(
      child: ExcludeSemantics(
        child: AnimatedSwitcher(
          duration: reduceMotion ? Duration.zero : CampaignEditorialPalette.kSlideFade,
          child: Stack(
            key: ValueKey<String>(bgUrl),
            fit: StackFit.expand,
            children: [
              CachedNetworkImage(
                imageUrl: bgUrl,
                httpHeaders: AppConfig.authHeadersForUrl(bgUrl),
                fit: BoxFit.cover,
                errorWidget: (_, __, ___) => ColoredBox(color: palette.background),
              ),
              if (dim > 0)
                ColoredBox(
                  color: (palette.isDark ? Colors.black : Colors.black)
                      .withValues(alpha: dim),
                ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_slides.isEmpty) {
      return const SizedBox.shrink();
    }
    final slide = _slides[_index.clamp(0, _slides.length - 1)];
    final palette = CampaignEditorialPalette.fromContext(
      context,
      serverAccentHex: slide.accentColorHex,
    );
    final powerSaving = context.watch<PowerSavingProvider?>();
    final reduceMotion = MediaQuery.disableAnimationsOf(context) ||
        !(powerSaving?.allowAnimations ?? true);
    final size = MediaQuery.sizeOf(context);
    // Gate desktop 9:16 card on BOTH width and height so landscape phones never crush the layout
    final isWide = size.width >= 680 && size.height >= 600;
    final hasAudio = widget.bundle.hasSlideAudio;
    final hasBgImage = slide.backgroundImageUrl.trim().isNotEmpty;
    final bool isFirst = _index == 0;
    final bool isLast = _index >= _slides.length - 1;

    final prevLabel = context.trOr('campaigns_prev_slide', 'Предыдущий слайд');
    final nextLabel = context.trOr('campaigns_next_slide', 'Следующий слайд');
    final closeLabel = context.trOr('common_close', 'Закрыть');
    final muteLabel = _isMuted
        ? context.trOr('campaigns_audio_unmute', 'Включить звук')
        : context.trOr('campaigns_audio_mute', 'Выключить звук');
    final effectiveProgressAnnouncement = context.trOr(
      'campaigns_slide_progress',
      '{current} / {total}',
      {'current': '${_index + 1}', 'total': '${_slides.length}'},
    );

    final Widget headerControls = GestureDetector(
      behavior: HitTestBehavior.translucent,
      onVerticalDragUpdate: (details) {
        if (details.delta.dy > 0) {
          setState(() => _verticalDragDy = (_verticalDragDy + details.delta.dy).clamp(0, 160));
        }
      },
      onVerticalDragEnd: (details) {
        if (_verticalDragDy > 72 || (details.primaryVelocity ?? 0) > 650) {
          Navigator.of(context).maybePop();
        } else {
          setState(() => _verticalDragDy = 0.0);
        }
      },
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // 2px minimal segmented progress strip (excluded from semantics; announced via counter)
          ExcludeSemantics(
            child: Row(
              children: [
                for (int i = 0; i < _slides.length; i++) ...[
                  if (i > 0) const SizedBox(width: 4),
                  Expanded(
                    child: Container(
                      height: 2.5,
                      decoration: BoxDecoration(
                        color: i <= _index
                            ? (hasBgImage ? Colors.white : palette.accent)
                            : (hasBgImage
                                ? Colors.white.withValues(alpha: 0.35)
                                : palette.hairline),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 10),

          // Folio header inside a subtle matte pill when over artwork so it's always readable
          Container(
            padding: hasBgImage
                ? const EdgeInsets.symmetric(horizontal: 14, vertical: 2)
                : EdgeInsets.zero,
            decoration: hasBgImage
                ? BoxDecoration(
                    color: palette.cardOverImageSurface,
                    borderRadius: BorderRadius.circular(9999),
                    border: Border.all(color: palette.hairline, width: 0.8),
                  )
                : null,
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    slide.folioLabel.isNotEmpty
                        ? slide.folioLabel
                        : widget.bundle.folioTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: palette.folioStyle(context),
                  ),
                ),
                Semantics(
                  container: true,
                  liveRegion: true,
                  label: effectiveProgressAnnouncement,
                  excludeSemantics: true,
                  child: Text(
                    '${(_index + 1).toString().padLeft(2, '0')} / ${_slides.length.toString().padLeft(2, '0')}',
                    style: palette.folioStyle(context),
                  ),
                ),
                if (hasAudio) ...[
                  const SizedBox(width: 2),
                  Semantics(
                    container: true,
                    button: true,
                    toggled: _isMuted,
                    label: muteLabel,
                    child: Tooltip(
                      message: muteLabel,
                      excludeFromSemantics: true,
                      child: SizedBox(
                        width: 48,
                        height: 48,
                        child: InkResponse(
                          onTap: _toggleMute,
                          radius: 22,
                          child: Center(
                            child: ExcludeSemantics(
                              child: _isMuted
                                  ? iconoir.SoundOff(
                                      width: 18,
                                      height: 18,
                                      color: palette.textSecondary,
                                    )
                                  : iconoir.SoundHigh(
                                      width: 18,
                                      height: 18,
                                      color: palette.textPrimary,
                                    ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ] else
                  const SizedBox(width: 4),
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
                        onTap: () => Navigator.of(context).maybePop(),
                        radius: 22,
                        child: Center(
                          child: ExcludeSemantics(
                            child: iconoir.Xmark(
                              width: 18,
                              height: 18,
                              color: palette.textPrimary,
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
        ],
      ),
    );

    final cardContent = AnimatedContainer(
      duration: reduceMotion ? Duration.zero : CampaignEditorialPalette.kSlideFade,
      curve: CampaignEditorialPalette.kCurve,
      color: palette.background,
      child: Stack(
        fit: StackFit.expand,
        children: [
          _buildBackgroundLayer(slide, palette, reduceMotion),
          SafeArea(
            top: !isWide,
            bottom: !isWide,
            child: Stack(
              children: [
                // Background tap zones (right tap disabled on final slide so user never accidentally closes!
                // On wide desktop layouts, visible side nav buttons expose prev/next semantics so we avoid duplicate labels.)
                Positioned.fill(
                  child: ExcludeSemantics(
                    excluding: isWide,
                    child: Row(
                      children: [
                        Expanded(
                          flex: 1,
                          child: Semantics(
                            button: !isFirst,
                            enabled: !isFirst,
                            label: prevLabel,
                            child: GestureDetector(
                              behavior: HitTestBehavior.translucent,
                              onTap: isFirst ? null : _goPrev,
                            ),
                          ),
                        ),
                        Expanded(
                          flex: 2,
                          child: Semantics(
                            button: !isLast,
                            enabled: !isLast,
                            label: nextLabel,
                            child: GestureDetector(
                              behavior: HitTestBehavior.translucent,
                              onTap: isLast ? null : () => _goNext(allowCloseAtEnd: false),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      headerControls,
                      const SizedBox(height: 8),
                      Expanded(
                        child: AnimatedSwitcher(
                          duration: reduceMotion
                              ? Duration.zero
                              : CampaignEditorialPalette.kSlideFade,
                          switchInCurve: CampaignEditorialPalette.kCurve,
                          switchOutCurve: CampaignEditorialPalette.kCurve,
                          transitionBuilder: (child, anim) {
                            if (reduceMotion) return child;
                            final slideTween = Tween<Offset>(
                              begin: const Offset(0, 0.02),
                              end: Offset.zero,
                            ).animate(anim);
                            return FadeTransition(
                              opacity: anim,
                              child: SlideTransition(
                                position: slideTween,
                                child: child,
                              ),
                            );
                          },
                          child: KeyedSubtree(
                            key: ValueKey<String>('${slide.id}_$_index'),
                            child: CampaignSlideBody(
                              slide: slide,
                              palette: palette,
                              reduceMotion: reduceMotion,
                              hasBackgroundImage: hasBgImage,
                              hideTopPeer: _hideTopPeer,
                              onHideTopPeerChanged: (v) =>
                                  setState(() => _hideTopPeer = v),
                              shareBoundaryKey: _shareBoundaryKey,
                              reward: _reward,
                              isClaimingReward: _isClaimingReward,
                              onAction: _handleAction,
                              onQuizRevealed: () {
                                final sfx = widget.bundle.audio?.revealSfxUrl ?? '';
                                if (sfx.isNotEmpty) unawaited(_playSfx(sfx));
                              },
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );

    final double desktopMaxH = (size.height * 0.88).clamp(480.0, 780.0);

    final Widget stage = Transform.translate(
      offset: Offset(0, _verticalDragDy),
      child: isWide
          ? Stack(
              fit: StackFit.expand,
              children: [
                // Clicking dimmed scrim outside the 9:16 card dismisses cleanly on desktop/web
                Positioned.fill(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => Navigator.of(context).maybePop(),
                    child: const SizedBox.expand(),
                  ),
                ),
                Center(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _DesktopNavButton(
                        enabled: !isFirst,
                        label: prevLabel,
                        icon: const iconoir.NavArrowLeft(
                          width: 20,
                          height: 20,
                          color: Colors.white,
                        ),
                        onTap: _goPrev,
                      ),
                      const SizedBox(width: 20),
                      ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: 420,
                          maxHeight: desktopMaxH,
                        ),
                        child: AspectRatio(
                          aspectRatio: 9 / 16,
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(24),
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                border: Border.all(
                                  color: Colors.white.withValues(alpha: 0.14),
                                  width: 1,
                                ),
                                borderRadius: BorderRadius.circular(24),
                              ),
                              child: cardContent,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 20),
                      _DesktopNavButton(
                        enabled: !isLast,
                        label: nextLabel,
                        icon: const iconoir.NavArrowRight(
                          width: 20,
                          height: 20,
                          color: Colors.white,
                        ),
                        onTap: () => _goNext(allowCloseAtEnd: false),
                      ),
                    ],
                  ),
                ),
              ],
            )
          : cardContent,
    );

    return Focus(
      focusNode: _keyboardFocusNode,
      autofocus: true,
      onKeyEvent: _handleKeyEvent,
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: (hasBgImage || palette.isDark)
            ? SystemUiOverlayStyle.light
            : SystemUiOverlayStyle.dark,
        child: Material(
          type: MaterialType.transparency,
          child: stage,
        ),
      ),
    );
  }
}

class _DesktopNavButton extends StatelessWidget {
  final bool enabled;
  final String label;
  final Widget icon;
  final VoidCallback onTap;

  const _DesktopNavButton({
    required this.enabled,
    required this.label,
    required this.icon,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      button: true,
      enabled: enabled,
      label: label,
      child: Tooltip(
        message: label,
        excludeFromSemantics: true,
        child: AnimatedOpacity(
          opacity: enabled ? 0.90 : 0.25,
          duration: CampaignEditorialPalette.kSlideFade,
          child: SizedBox(
            width: 48,
            height: 48,
            child: Material(
              color: Colors.white.withValues(alpha: 0.14),
              shape: const CircleBorder(),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: enabled ? onTap : null,
                child: Center(child: ExcludeSemantics(child: icon)),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
