import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:liquid_glass_easy/liquid_glass_easy.dart';
import 'package:provider/provider.dart';
import '../../l10n/app_localizations.dart';
import '../../models/call_models.dart';
import '../../services/call_state_provider.dart';
import '../../services/chat_instant_cache.dart';
import '../../services/contacts_service.dart';
import '../../services/liquid_glass_provider.dart';
import 'call_banner_style.dart';

/// Compact Telegram-style top bar shown whenever an active call or community
/// voice/stage session is minimized (`callProvider.hasActiveCall && callProvider.isMinimized`).
/// Incoming calls are announced strictly via the native OS call notification.
///
/// When [child] is provided, the bar smoothly pushes [child] down instead of
/// overlapping the screen's [AppBar] / header controls.
///
/// Obeys the Liquid Glass animation contract:
/// - Outer reveal animates strictly via [ClipRect] + [Align] (`heightFactor`) + [SlideTransition].
/// - No [FadeTransition] or [Opacity] is ever applied to [LiquidGlassLens].
class ActiveCallTopBanner extends StatefulWidget {
  final VoidCallback onRestoreCall;
  final Widget? child;

  const ActiveCallTopBanner({
    super.key,
    required this.onRestoreCall,
    this.child,
  });

  @override
  State<ActiveCallTopBanner> createState() => _ActiveCallTopBannerState();
}

class _ActiveCallTopBannerState extends State<ActiveCallTopBanner>
    with SingleTickerProviderStateMixin {
  static const double _barHeight = 34.0;

  late final AnimationController _visibilityCtrl;
  late final Animation<double> _heightFactor;
  late final Animation<Offset> _slideOffset;

  @override
  void initState() {
    super.initState();
    _visibilityCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
      reverseDuration: const Duration(milliseconds: 180),
    );
    final curve = CurvedAnimation(
      parent: _visibilityCtrl,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    _heightFactor = Tween<double>(begin: 0.0, end: 1.0).animate(curve);
    _slideOffset = Tween<Offset>(
      begin: const Offset(0, -1.0),
      end: Offset.zero,
    ).animate(curve);
  }

  String _resolveBannerCallTitle(
    CallStateProvider callProvider,
    CallSession call, {
    required bool isEn,
  }) {
    final fallback = call.title.isNotEmpty
        ? call.title
        : (isEn ? 'Active call' : 'Активный звонок');
    if (call.isGroupOrCommunity) return fallback;
    final myId = callProvider.currentUserId;
    String? peerId;
    for (final p in call.participants) {
      if (p.userId.isNotEmpty && p.userId != 'local' && p.userId != myId) {
        peerId = p.userId;
        break;
      }
    }
    peerId ??= ContactsService.shouldResolveUserIdentity(call.initiatorId)
        ? call.initiatorId
        : null;
    if (peerId == null && call.chatId.isNotEmpty) {
      final cachedChat = ChatInstantCache.instance.getSync(call.chatId)?.chat;
      if (cachedChat != null &&
          cachedChat.chatType == 'private' &&
          !cachedChat.isBot) {
        peerId = cachedChat.otherUserId;
      }
    }
    if (!ContactsService.shouldResolveUserIdentity(peerId)) return fallback;
    final resolved = ContactsService.resolvePeerName(peerId, call.title);
    return resolved.isNotEmpty ? resolved : fallback;
  }

  String _resolveDurationLabel(
    CallStateProvider callProvider,
    CallSession call, {
    required bool isEn,
  }) {
    if (call.status == 'ringing') {
      return isEn ? 'Calling…' : 'Вызов…';
    }
    return callProvider.formattedDuration;
  }

  @override
  void dispose() {
    _visibilityCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final callProvider = context.watch<CallStateProvider>();
    final shouldShow = callProvider.hasActiveCall && callProvider.isMinimized;

    if (shouldShow) {
      if (_visibilityCtrl.status != AnimationStatus.forward &&
          _visibilityCtrl.status != AnimationStatus.completed) {
        _visibilityCtrl.forward();
      }
    } else {
      if (_visibilityCtrl.status != AnimationStatus.reverse &&
          _visibilityCtrl.status != AnimationStatus.dismissed) {
        _visibilityCtrl.reverse();
      }
    }

    return AnimatedBuilder(
      animation: _visibilityCtrl,
      builder: (context, _) {
        final active = callProvider.activeCall;
        if ((_visibilityCtrl.isDismissed && !shouldShow) || active == null) {
          return widget.child ?? const SizedBox.shrink();
        }

        final isEn = (AppLocalizations.of(context)?.locale.languageCode ?? 'ru')
            .toLowerCase()
            .startsWith('en');
        final isDark = Theme.of(context).brightness == Brightness.dark;
        final glassProvider = Provider.of<LiquidGlassProvider?>(context);
        final useGlass = glassProvider?.enabled ?? false;
        final isFullGlass = glassProvider?.isFull ?? false;
        final mq = MediaQuery.of(context);
        final topInset = widget.child != null ? mq.padding.top : 0.0;

        final isScreenSharing = callProvider.isScreenSharing;
        final isMuted = callProvider.isMuted;
        final anyoneSpeaking = active.participants.any((p) => p.isSpeaking);

        final tone = CallBannerPalette.resolve(
          isDark: isDark,
          useGlass: useGlass,
          isScreenSharing: isScreenSharing,
          isMuted: isMuted,
        );

        final durationLabel = _resolveDurationLabel(
          callProvider,
          active,
          isEn: isEn,
        );

        final innerContent = Material(
          type: MaterialType.transparency,
          child: DefaultTextStyle.merge(
            style: const TextStyle(decoration: TextDecoration.none),
            child: Padding(
              padding: const EdgeInsets.only(right: 4),
              child: Row(
                children: [
                  Expanded(
                    child: Semantics(
                      button: true,
                      label: isEn ? 'Return to call' : 'Вернуться к звонку',
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () {
                          HapticFeedback.lightImpact();
                          widget.onRestoreCall();
                        },
                        child: Padding(
                          padding: const EdgeInsets.only(left: 12),
                          child: SizedBox(
                            height: _barHeight,
                            child: Row(
                            children: [
                              SizedBox(
                                width: 18,
                                height: 18,
                                child: Center(
                                  child: isScreenSharing
                                      ? Icon(
                                          Icons.present_to_all_rounded,
                                          size: 15,
                                          color: tone.foreground,
                                        )
                                      : CallVoiceWaveIndicator(
                                          color: tone.foreground,
                                          isSpeaking: anyoneSpeaking,
                                          isMuted: isMuted && !anyoneSpeaking,
                                          size: 13.5,
                                        ),
                                ),
                              ),
                              const SizedBox(width: 7),
                              Expanded(
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Flexible(
                                      child: ValueListenableBuilder<int>(
                                        valueListenable:
                                            ContactsService.revisionNotifier,
                                        builder: (_, __, ___) => Text(
                                          _resolveBannerCallTitle(
                                            callProvider,
                                            active,
                                            isEn: isEn,
                                          ),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 13.0,
                                            fontWeight: FontWeight.w600,
                                            letterSpacing: -0.1,
                                            height: 1.1,
                                            decoration: TextDecoration.none,
                                            color: tone.foreground,
                                          ),
                                        ),
                                      ),
                                    ),
                                    Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 5,
                                      ),
                                      child: Text(
                                        '·',
                                        style: TextStyle(
                                          fontSize: 13.0,
                                          fontWeight: FontWeight.w700,
                                          height: 1.1,
                                          decoration: TextDecoration.none,
                                          color: tone.secondaryForeground,
                                        ),
                                      ),
                                    ),
                                    Text(
                                      durationLabel,
                                      maxLines: 1,
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w500,
                                        height: 1.1,
                                        fontFeatures: const [
                                          ui.FontFeature.tabularFigures(),
                                        ],
                                        decoration: TextDecoration.none,
                                        color: tone.secondaryForeground,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                        ),
                      ),
                    ),
                  ),
                  if (isScreenSharing) ...[
                    const SizedBox(width: 2),
                    _CompactCallBarAction(
                      icon: Icons.stop_screen_share_rounded,
                      iconSize: 15.5,
                      color: tone.foreground,
                      fillColor: tone.controlFill,
                      tooltip: isEn
                          ? 'Stop screen sharing'
                          : 'Остановить демонстрацию экрана',
                      onTap: () {
                        HapticFeedback.mediumImpact();
                        callProvider.stopScreenShare();
                      },
                    ),
                  ],
                  const SizedBox(width: 2),
                  _CompactCallBarAction(
                    icon: isMuted ? Icons.mic_off_rounded : Icons.mic_rounded,
                    iconSize: 16.0,
                    color: tone.foreground,
                    fillColor: isMuted ? tone.controlFill : Colors.transparent,
                    tooltip: isMuted
                        ? (isEn ? 'Unmute microphone' : 'Включить микрофон')
                        : (isEn ? 'Mute microphone' : 'Выключить микрофон'),
                    onTap: () {
                      HapticFeedback.selectionClick();
                      callProvider.toggleMute();
                    },
                  ),
                ],
              ),
            ),
          ),
        );

        final bannerSection = ClipRect(
          child: Align(
            alignment: Alignment.topCenter,
            heightFactor: _heightFactor.value,
            child: SlideTransition(
              position: _slideOffset,
              child: Padding(
                padding: EdgeInsets.fromLTRB(8, topInset + 3, 8, 4),
                child: SizedBox(
                  height: _barHeight,
                  width: double.infinity,
                  child: useGlass && glassProvider != null
                      ? LiquidGlassLens(
                          style: glassProvider.createStyle(
                            context: context,
                            cornerRadius: CallBannerPalette.compactRadius,
                            color: tone.glassTint,
                            refractionIndex: isFullGlass ? 1.09 : 1.04,
                            refractionWidth: 18.0,
                          ),
                          touch: const LiquidGlassTouch.flexing(
                            LiquidGlassFlex(
                              stretch: 3,
                              squeeze: 0.78,
                              lean: 0.16,
                              grip: 0.45,
                            ),
                          ),
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(
                                CallBannerPalette.compactRadius,
                              ),
                              border: Border.all(
                                color: tone.border,
                                width: 0.6,
                              ),
                            ),
                            child: innerContent,
                          ),
                        )
                      : AnimatedContainer(
                          duration: const Duration(milliseconds: 220),
                          curve: Curves.easeOutCubic,
                          decoration: BoxDecoration(
                            color: tone.background,
                            borderRadius: BorderRadius.circular(
                              CallBannerPalette.compactRadius,
                            ),
                            border: Border.all(
                              color: tone.border,
                              width: 0.5,
                            ),
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(
                              CallBannerPalette.compactRadius,
                            ),
                            child: innerContent,
                          ),
                        ),
                ),
              ),
            ),
          ),
        );

        final wrappedBanner = Material(
          color: Theme.of(context).scaffoldBackgroundColor,
          child: DefaultTextStyle.merge(
            style: const TextStyle(decoration: TextDecoration.none),
            child: bannerSection,
          ),
        );

        if (widget.child == null) {
          return wrappedBanner;
        }

        final factor = (1.0 - _heightFactor.value).clamp(0.0, 1.0);
        return Column(
          children: [
            wrappedBanner,
            Expanded(
              child: MediaQuery(
                data: mq.copyWith(
                  padding: mq.padding.copyWith(
                    top: mq.padding.top * factor,
                  ),
                  viewPadding: mq.viewPadding.copyWith(
                    top: mq.viewPadding.top * factor,
                  ),
                ),
                child: widget.child!,
              ),
            ),
          ],
        );
      },
    );
  }
}

class _CompactCallBarAction extends StatelessWidget {
  final IconData icon;
  final double iconSize;
  final Color color;
  final Color fillColor;
  final String tooltip;
  final VoidCallback onTap;

  const _CompactCallBarAction({
    required this.icon,
    required this.iconSize,
    required this.color,
    required this.fillColor,
    required this.tooltip,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    // ActiveCallTopBanner is mounted inside MaterialApp.builder above Navigator,
    // where no Overlay ancestor exists; keep accessibility via Semantics instead
    // of Tooltip (which requires Overlay.of(context)).
    return Semantics(
      button: true,
      label: tooltip,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          width: 30,
          height: _ActiveCallTopBannerState._barHeight,
          child: Center(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              width: 26,
              height: 26,
              decoration: BoxDecoration(
                color: fillColor,
                borderRadius: BorderRadius.circular(13),
              ),
              child: Icon(
                icon,
                size: iconSize,
                color: color,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
