import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;
import 'package:liquid_glass_easy/liquid_glass_easy.dart';

import '../../../l10n/app_localizations.dart';
import '../../../models/theav_theme.dart';
import '../../../services/liquid_glass_provider.dart';
import '../../../services/on_device_stt_model_manager.dart';
import '../../../services/on_device_stt_models.dart';
import '../../../services/settings_service.dart';
import '../../../utils/blur_utils.dart';
import '../../../utils/haptic_utils.dart';
import '../../design_system/theav_morph_menu.dart';
import '../chat_snow_shelf.dart';
import 'chat_media_recording_controller.dart';

/// Opens a compact morphing Liquid Glass / spring-eased language list as ONE
/// single unified entity expanding smoothly from the trigger widget's [Rect].
///
/// - For floating Liquid Glass triggers (`🌐 Русский ^`), omit [startSurfaceColor]
///   to run two-blob [LiquidGlassMorph] directly.
/// - For inline bubble chips (`RU ▾`), pass [startSurfaceColor], [startBorderColor],
///   and [startCornerRadius] so the morph begins pixel-for-pixel identical to the
///   resting chip and smoothly crystallizes into Liquid Glass as it expands.
///
/// Intentionally minimal — just a narrow, clean scrollable list of languages
/// (no header, no search field) so it opens instantaneously with zero jank.
Future<String?> showSttLanguagePickerSheet(
  BuildContext anchorContext, {
  String? currentLangCode,
  bool includeAutoOption = false,
  Set<String> installedPackIds = const <String>{},
  List<String> preferredLangs = const <String>[],
  bool isOnDeviceMode = false,
  Color? startSurfaceColor,
  Color? startBorderColor,
  double? startCornerRadius,
  Widget Function(BuildContext context)? collapsedBuilder,
  VoidCallback? onSeeded,
  ValueChanged<String?>? onWillClose,
}) {
  final screenSize = MediaQuery.sizeOf(anchorContext);
  final double textScale =
      MediaQuery.textScalerOf(anchorContext).scale(14.0) / 14.0;
  final double menuW =
      (176.0 * textScale.clamp(1.0, 1.2)).clamp(160.0, screenSize.width - 24.0);
  final double menuH = (screenSize.height * 0.40).clamp(210.0, 296.0);

  return openTheavMorphPopover<String>(
    anchorContext: anchorContext,
    menuWidth: menuW,
    menuHeight: menuH,
    cornerRadius: 20.0,
    startSurfaceColor: startSurfaceColor,
    startBorderColor: startBorderColor,
    startCornerRadius: startCornerRadius,
    collapsedBuilder: collapsedBuilder,
    onSeeded: onSeeded,
    onWillClose: onWillClose,
    menuBuilder: (menuCtx, close) => _SttLanguageMorphMenuBody(
      currentLangCode: currentLangCode,
      includeAutoOption: includeAutoOption,
      installedPackIds: installedPackIds,
      preferredLangs: preferredLangs,
      isOnDeviceMode: isOnDeviceMode,
      onSelected: (code) => close(code),
    ),
  );
}

class _SttLanguageMorphMenuBody extends StatelessWidget {
  const _SttLanguageMorphMenuBody({
    this.currentLangCode,
    required this.includeAutoOption,
    required this.installedPackIds,
    required this.preferredLangs,
    required this.isOnDeviceMode,
    required this.onSelected,
  });

  final String? currentLangCode;
  final bool includeAutoOption;
  final Set<String> installedPackIds;
  final List<String> preferredLangs;
  final bool isOnDeviceMode;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) {
    final p = context.theav;
    final theme = Theme.of(context);
    final isRu = Localizations.localeOf(context)
        .languageCode
        .toLowerCase()
        .startsWith('ru');
    final normCurrent = normalizeSttLangCode(currentLangCode ?? '');
    final catalog = OnDeviceSttModelManager.instance.catalog;

    final ordered = <String>[];
    void addUnique(String code) {
      final norm = normalizeSttLangCode(code);
      if (norm.isNotEmpty &&
          kSttLanguageNames.containsKey(norm) &&
          !ordered.contains(norm)) {
        ordered.add(norm);
      }
    }

    if (normCurrent.isNotEmpty) addUnique(normCurrent);
    for (final pref in preferredLangs) {
      addUnique(pref);
    }
    for (final pack in catalog.languagePacks) {
      if (installedPackIds.contains(pack.id)) {
        for (final lang in pack.languages) {
          addUnique(lang);
        }
      }
    }
    for (final lang in allSupportedSttLanguages) {
      addUnique(lang);
    }

    final int itemCount = ordered.length + (includeAutoOption ? 1 : 0);

    return ListView.builder(
      key: const ValueKey<String>('stt_lang_popover_list'),
      padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
      physics: const ClampingScrollPhysics(),
      itemExtent: 38.0,
      itemCount: itemCount,
      itemBuilder: (ctx, index) {
        if (includeAutoOption && index == 0) {
          final selected = normCurrent.isEmpty;
          return _LanguagePopoverRow(
            key: const ValueKey<String>('stt_lang_row_auto'),
            title: isRu ? 'Авто' : 'Auto',
            selected: selected,
            showDownloadIcon: false,
            accentColor: theme.colorScheme.primary,
            textPrimary: p.textPrimary,
            textSecondary: p.textSecondary,
            onTap: () {
              HapticUtils.selection();
              onSelected('auto');
            },
          );
        }
        final code = ordered[index - (includeAutoOption ? 1 : 0)];
        final selected = code == normCurrent;
        final display = sttLanguageDisplayName(code, isRu: isRu);
        final isInstalled = !isOnDeviceMode ||
            catalog.findInstalledPackForLanguage(
                  code,
                  installedPackIds,
                ) !=
                null;
        return _LanguagePopoverRow(
          key: ValueKey<String>('stt_lang_row_$code'),
          title: display,
          selected: selected,
          showDownloadIcon: isOnDeviceMode && !isInstalled,
          accentColor: theme.colorScheme.primary,
          textPrimary: p.textPrimary,
          textSecondary: p.textSecondary,
          onTap: () {
            HapticUtils.selection();
            onSelected(code);
          },
        );
      },
    );
  }
}

class _LanguagePopoverRow extends StatelessWidget {
  const _LanguagePopoverRow({
    super.key,
    required this.title,
    required this.selected,
    required this.showDownloadIcon,
    required this.accentColor,
    required this.textPrimary,
    required this.textSecondary,
    required this.onTap,
  });

  final String title;
  final bool selected;
  final bool showDownloadIcon;
  final Color accentColor;
  final Color textPrimary;
  final Color textSecondary;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Row(
          children: [
            Expanded(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  color: selected ? accentColor : textPrimary,
                ),
              ),
            ),
            if (showDownloadIcon)
              Padding(
                padding: const EdgeInsetsDirectional.only(start: 6),
                child: iconoir.CloudDownload(
                  width: 14,
                  height: 14,
                  color: textSecondary.withValues(alpha: 0.72),
                ),
              ),
            if (selected)
              Padding(
                padding: const EdgeInsetsDirectional.only(start: 6),
                child: Icon(
                  Icons.check_rounded,
                  color: accentColor,
                  size: 16,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Clip-free, glass-safe asymmetric choreographed entrance/exit wrapper for
/// [VoiceLiveTranscriptStack] when transitioning `Hold → Locked` and closing.
///
/// Unlike `_GlassSafeAnimatedSection`, this NEVER slices floating Liquid Glass
/// pills with a `ClipRect` guillotine:
/// - **Lead (Tier 2 transcript card):** 240 ms `easeOutCubic` bloom (`scale 0.94 → 1.0`,
///   `translateY +14px → 0`, glass-safe `LiquidGlassLens.opacity 0 → 1`).
/// - **Support (Tier 1 control pills):** 35 ms overlap (`scale 0.93 → 1.0`,
///   `translateY +10px → 0`, glass-safe `lensOpacity 0 → 1`).
/// - **Exit:** decisive 150 ms simultaneous `easeInCubic` collapse; fully
///   interruptible on rapid Lock → Cancel → Lock.
/// - **Reduced motion:** collapses to instant state swap with zero movement.
class VoiceLiveTranscriptStackAnimator extends StatefulWidget {
  const VoiceLiveTranscriptStackAnimator({
    super.key,
    required this.visible,
    required this.controller,
    required this.accentColor,
    required this.glassEnabled,
    required this.isLite,
    this.onOpenSettings,
    this.onRequestDownloadPackForLang,
  });

  final bool visible;
  final ChatMediaRecordingController controller;
  final Color accentColor;
  final bool glassEnabled;
  final bool isLite;
  final VoidCallback? onOpenSettings;
  final Future<void> Function(String langCode)? onRequestDownloadPackForLang;

  @override
  State<VoiceLiveTranscriptStackAnimator> createState() =>
      _VoiceLiveTranscriptStackAnimatorState();
}

class _VoiceLiveTranscriptStackAnimatorState
    extends State<VoiceLiveTranscriptStackAnimator>
    with SingleTickerProviderStateMixin {
  late final AnimationController _anim;
  bool _reducedMotion = false;

  @override
  void initState() {
    super.initState();
    _anim = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 240),
      reverseDuration: const Duration(milliseconds: 150),
      value: widget.visible ? 1.0 : 0.0,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reducedMotion = MediaQuery.disableAnimationsOf(context);
    if (_reducedMotion) {
      _anim.value = widget.visible ? 1.0 : 0.0;
    }
  }

  @override
  void didUpdateWidget(covariant VoiceLiveTranscriptStackAnimator oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.visible != oldWidget.visible) {
      if (_reducedMotion) {
        _anim.value = widget.visible ? 1.0 : 0.0;
      } else if (widget.visible) {
        _anim.forward();
      } else {
        _anim.reverse();
      }
    }
  }

  @override
  void dispose() {
    _anim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _anim,
      builder: (context, _) {
        if (!widget.visible && _anim.isDismissed) {
          return const SizedBox.shrink();
        }
        final double raw = _anim.value.clamp(0.0, 1.0);
        final bool isReversing = _anim.status == AnimationStatus.reverse;
        final double leadT;
        final double supportT;
        if (_reducedMotion) {
          leadT = widget.visible ? 1.0 : 0.0;
          supportT = leadT;
        } else if (isReversing) {
          // Simultaneous crisp exit
          final t = Curves.easeInCubic.transform(raw);
          leadT = t;
          supportT = t;
        } else {
          // Asymmetric choreographed bloom: Lead transcript card + 35ms overlapped top pills
          leadT = Curves.easeOutCubic.transform(raw);
          final double supportRaw = ((raw - 0.14) / 0.86).clamp(0.0, 1.0);
          supportT = Curves.easeOutCubic.transform(supportRaw);
        }

        return IgnorePointer(
          ignoring: !widget.visible,
          child: VoiceLiveTranscriptStack(
            controller: widget.controller,
            accentColor: widget.accentColor,
            glassEnabled: widget.glassEnabled,
            isLite: widget.isLite,
            onOpenSettings: widget.onOpenSettings,
            onRequestDownloadPackForLang: widget.onRequestDownloadPackForLang,
            leadReveal: leadT,
            supportReveal: supportT,
          ),
        );
      },
    );
  }
}

/// Telegram-inspired 2-tier Liquid Glass live transcription & control stack
/// displayed above [LiquidGlassInputField] in Voice Locked (Ref 3) and
/// Paused/Preview (Ref 4) modes — adapted strictly to Theaver's design system,
/// without any AI rewrite button.
class VoiceLiveTranscriptStack extends StatefulWidget {
  const VoiceLiveTranscriptStack({
    super.key,
    required this.controller,
    required this.accentColor,
    required this.glassEnabled,
    required this.isLite,
    this.onOpenSettings,
    this.onRequestDownloadPackForLang,
    this.leadReveal = 1.0,
    this.supportReveal = 1.0,
  });

  final ChatMediaRecordingController controller;
  final Color accentColor;
  final bool glassEnabled;
  final bool isLite;
  final VoidCallback? onOpenSettings;
  final Future<void> Function(String langCode)? onRequestDownloadPackForLang;
  final double leadReveal;
  final double supportReveal;

  @override
  State<VoiceLiveTranscriptStack> createState() =>
      _VoiceLiveTranscriptStackState();
}

/// Uniform height of all Tier 1 control pills so no vertical micro-shifts occur.
const double _kTopRowPillHeight = 38.0;

/// Single-line height of the Tier 2 transcript capsule (matching the bottom input bar).
const double _kTranscriptPillMinHeight = 50.0;

/// Horizontal edge margin matching `LiquidGlassInputField`'s `_kInputHorizontalPadding = 8.0`.
const double _kStackHorizontalInset = 8.0;

/// Liquid glass touch-stretch presets matching `FloatingGlassAppBar` & `PinnedMessageBanner`.
const LiquidGlassTouch _kCirclePillTouch = LiquidGlassTouch.flexing(
  LiquidGlassFlex(stretch: 6, squeeze: 0.65, lean: 0.3, grip: 0.5),
);
const LiquidGlassTouch _kCapsulePillTouch = LiquidGlassTouch.flexing(
  LiquidGlassFlex(stretch: 5, squeeze: 0.70, lean: 0.25, grip: 0.45),
);
const LiquidGlassTouch _kWideCardTouch = LiquidGlassTouch.flexing(
  LiquidGlassFlex(stretch: 4, squeeze: 0.75, lean: 0.2, grip: 0.5),
);

class _VoiceLiveTranscriptStackState extends State<VoiceLiveTranscriptStack>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _caretController;
  late final AnimationController _glowController;
  final ScrollController _scrollController = ScrollController();
  final TextEditingController _editController = TextEditingController();
  final FocusNode _editFocusNode = FocusNode();
  final GlobalKey _langPillKey = GlobalKey();

  bool _appForeground = true;
  bool _reducedMotion = false;
  bool _syncingController = false;
  bool _isLangMenuOpening = false;
  bool _isLangMenuOpen = false;
  bool _inlineSendPressed = false;
  String _lastLiveScrolledText = '';
  String _lastSyncedPreviewText = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _caretController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );
    _glowController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
      value: widget.controller.isPreview ? 0.0 : 1.0,
    );
    widget.controller.addListener(_onControllerChanged);
    _syncPreviewEditField(force: true);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reducedMotion = MediaQuery.disableAnimationsOf(context);
    _syncAnimations();
  }

  @override
  void didUpdateWidget(covariant VoiceLiveTranscriptStack oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onControllerChanged);
      widget.controller.addListener(_onControllerChanged);
    }
    _syncAnimations();
    _syncPreviewEditField();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appForeground = state == AppLifecycleState.resumed;
    _syncAnimations();
  }

  void _onControllerChanged() {
    if (!mounted) return;
    _syncAnimations();
    _syncPreviewEditField();
    if (!widget.controller.isPreview) {
      final liveText = widget.controller.effectiveLiveTranscript;
      if (liveText != _lastLiveScrolledText) {
        _lastLiveScrolledText = liveText;
        ChatSnowShelfScope.maybeOf(context)?.notifyWarmth(
          'voice_live_transcript_pill',
          amount: 0.26,
        );
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || !_scrollController.hasClients) return;
          _scrollController.animateTo(
            _scrollController.position.maxScrollExtent,
            duration: const Duration(milliseconds: 140),
            curve: Curves.easeOutCubic,
          );
        });
      }
    }
  }

  void _syncPreviewEditField({bool force = false}) {
    final c = widget.controller;
    if (!c.isPreview) return;
    final targetText = c.effectiveLiveTranscript;
    if (!force &&
        c.manualTranscriptEdit != null &&
        _editFocusNode.hasFocus) {
      return;
    }
    if (force ||
        targetText != _lastSyncedPreviewText ||
        _editController.text != targetText) {
      _lastSyncedPreviewText = targetText;
      _syncingController = true;
      _editController.value = TextEditingValue(
        text: targetText,
        selection: TextSelection.collapsed(offset: targetText.length),
      );
      _syncingController = false;
    }
  }

  void _syncAnimations() {
    if (!mounted) return;
    final c = widget.controller;
    final bool activeListening = c.isLocked && !c.isPaused && !c.isPreview;

    // 1. Blinking caret with explicit stop conditions
    final bool shouldBlink = !_reducedMotion &&
        _appForeground &&
        TickerMode.valuesOf(context).enabled &&
        activeListening;
    if (shouldBlink && !_caretController.isAnimating) {
      _caretController.repeat(reverse: true);
    } else if (!shouldBlink && _caretController.isAnimating) {
      _caretController.stop();
      _caretController.value = 1.0;
    }

    // 2. Glowing border transition (Locked 1.0 -> Paused/Preview 0.0)
    final double targetGlow = activeListening ? 1.0 : 0.0;
    if (_reducedMotion) {
      _glowController.value = targetGlow;
    } else if ((_glowController.value - targetGlow).abs() > 0.01) {
      _glowController.animateTo(
        targetGlow,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
      );
    }
  }

  Widget _buildLangPillInner(BuildContext context, String langLabel) {
    final p = context.theav;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          iconoir.Globe(
            width: 16,
            height: 16,
            color: p.textPrimary,
          ),
          const SizedBox(width: 6),
          Text(
            langLabel,
            maxLines: 1,
            softWrap: false,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: p.textPrimary,
            ),
          ),
          const SizedBox(width: 4),
          iconoir.NavArrowUp(
            width: 14,
            height: 14,
            color: p.textSecondary,
          ),
        ],
      ),
    );
  }

  Future<void> _openLanguagePicker(String langLabel) async {
    if (_isLangMenuOpening || _isLangMenuOpen) return;
    _isLangMenuOpening = true;
    final c = widget.controller;
    final settings = SettingsService();
    final anchorCtx = _langPillKey.currentContext ?? context;
    final uiLocale = Localizations.localeOf(anchorCtx).languageCode;
    final isRu = uiLocale.toLowerCase().startsWith('ru');
    final prefs = settings.effectiveDoNotTranslateLanguages(uiLocale).toList();
    final installed = OnDeviceSttModelManager.instance.installedPackIds;

    HapticUtils.tap();
    String displayLangLabel = langLabel;
    bool handledEarly = false;
    Future<void> applySelection(String code) async {
      if (handledEarly || code.isEmpty || !mounted) return;
      handledEarly = true;
      final ok = await c.switchLiveLanguage(code);
      if (!mounted) return;
      if (!ok &&
          code != 'auto' &&
          settings.isOnDeviceSttEnabled &&
          widget.onRequestDownloadPackForLang != null) {
        await widget.onRequestDownloadPackForLang!(code);
      }
    }

    String? chosen;
    try {
      chosen = await showSttLanguagePickerSheet(
        anchorCtx,
        currentLangCode: c.activeLiveLanguage,
        includeAutoOption: !c.isPreview,
        installedPackIds: installed,
        preferredLangs: prefs,
        isOnDeviceMode: settings.isOnDeviceSttEnabled,
        collapsedBuilder: (ctx) => Center(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: _buildLangPillInner(ctx, displayLangLabel),
          ),
        ),
        onSeeded: () {
          if (mounted) {
            setState(() => _isLangMenuOpen = true);
          }
        },
        onWillClose: (selected) {
          if (selected != null && selected.isNotEmpty) {
            displayLangLabel = selected == 'auto'
                ? (isRu ? 'Авто' : 'Auto')
                : sttLanguageDisplayName(selected, isRu: isRu);
            unawaited(applySelection(selected));
          }
        },
      );
    } finally {
      _isLangMenuOpening = false;
      if (mounted) {
        setState(() => _isLangMenuOpen = false);
      }
    }
    if (!mounted || chosen == null || chosen.isEmpty) return;
    await applySelection(chosen);
  }

  Widget _buildGlassPill(
    BuildContext context, {
    required Widget child,
    double cornerRadius = 19.0,
    double? width,
    double? height,
    double lensOpacity = 1.0,
    LiquidGlassTouch? touch,
    String? snowShelfId,
    bool snowEnabled = true,
    bool shakeOnPointerDown = true,
    CustomPainter? foregroundPainter,
  }) {
    final p = context.theav;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final glassProvider = LiquidGlassProvider.maybeOf(context);
    final bool useGlass = widget.glassEnabled && glassProvider != null;
    final double op = lensOpacity.clamp(0.0, 1.0);
    final Widget innerChild = foregroundPainter != null
        ? CustomPaint(foregroundPainter: foregroundPainter, child: child)
        : child;

    Widget surface;
    if (useGlass) {
      final baseStyle = glassProvider.createStyle(
        context: context,
        cornerRadius: cornerRadius,
        refractionIndex: widget.isLite ? 1.06 : 1.10,
        refractionWidth: 20.0,
        isLiteOverride: widget.isLite,
      );
      final Widget lens = LiquidGlassLens(
        opacity: op,
        style: glassProvider.scaleStyleForLensOpacity(baseStyle, op),
        touch: (!_reducedMotion && op > 0.85) ? touch : null,
        child: op < 0.999 ? Opacity(opacity: op, child: innerChild) : innerChild,
      );
      surface = (width != null || height != null)
          ? SizedBox(width: width, height: height, child: lens)
          : lens;
    } else {
      final blurEnabled = BlurUtils.shouldBlurMaterialHud(context);
      final baseBg = Theme.of(context).colorScheme.surface;
      final pillBg = BlurUtils.resolveMaterialHudColor(
        baseBg,
        isDark: isDark,
        blurEnabled: blurEnabled,
        darkAlpha: 0.56,
        lightAlpha: 0.68,
      );
      final Widget matSurface = ClipRRect(
        borderRadius: BorderRadius.circular(cornerRadius),
        child: BackdropFilter.grouped(
          filter: BlurUtils.createMaterialHudBlur(sigma: 12.0),
          child: Container(
            width: width,
            height: height,
            decoration: BoxDecoration(
              color: pillBg,
              borderRadius: BorderRadius.circular(cornerRadius),
              border: Border.all(
                color: p.borderSubtle,
                width: blurEnabled ? 0.6 : 0.5,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: isDark ? 0.18 : 0.08),
                  blurRadius: 10,
                  offset: const Offset(0, 3),
                ),
              ],
            ),
            child: innerChild,
          ),
        ),
      );
      surface = op < 0.999 ? Opacity(opacity: op, child: matSurface) : matSurface;
    }

    if (snowShelfId != null) {
      return ChatSnowShelf(
        shelfId: snowShelfId,
        cornerRadius: cornerRadius,
        zIndex: 10,
        enabled: snowEnabled && op > 0.55,
        shakeOnPointerDown: shakeOnPointerDown,
        child: surface,
      );
    }
    return surface;
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    WidgetsBinding.instance.removeObserver(this);
    _caretController.dispose();
    _glowController.dispose();
    _scrollController.dispose();
    _editController.dispose();
    _editFocusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.theav;
    final l10n = AppLocalizations.of(context);
    final isRu = Localizations.localeOf(context)
        .languageCode
        .toLowerCase()
        .startsWith('ru');
    final onAccent =
        ThemeData.estimateBrightnessForColor(widget.accentColor) ==
                Brightness.dark
            ? Colors.white
            : Colors.black87;
    final reduced = MediaQuery.disableAnimationsOf(context);
    final double leadT = widget.leadReveal.clamp(0.0, 1.0);
    final double supportT = widget.supportReveal.clamp(0.0, 1.0);

    // Unified typography + strut shared by Locked `Text.rich` and Preview `TextField`
    // so the text baseline & pill height NEVER jump by even 0.5 px on Pause/Resume.
    final TextStyle transcriptStyle = TextStyle(
      fontSize: 15.5,
      height: 1.35,
      fontWeight: FontWeight.w500,
      color: p.textPrimary,
    );
    const StrutStyle transcriptStrut = StrutStyle(
      fontSize: 15.5,
      height: 1.35,
      forceStrutHeight: true,
    );

    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final c = widget.controller;
        final bool isPreview = c.isPreview;
        final String effectiveText = c.effectiveLiveTranscript;
        final String finalText = c.voiceRecorder.liveTranscriptFinal.trim();
        final String partialText = c.voiceRecorder.liveTranscriptPartial.trim();
        final String displayFinal = finalText.isNotEmpty
            ? finalText
            : (partialText.isEmpty ? effectiveText : '');

        final String rawLang = c.activeLiveLanguage;
        final String langLabel = rawLang.isNotEmpty
            ? sttLanguageDisplayName(rawLang, isRu: isRu)
            : sttLanguageDisplayName(
                Localizations.localeOf(context).languageCode,
                isRu: isRu,
              );

        final bool showTopSendPill =
            !isPreview && effectiveText.isNotEmpty && c.onSendVoiceAsText != null;
        final bool showInlineSendBtn =
            isPreview && effectiveText.isNotEmpty && c.onSendVoiceAsText != null;
        final bool canResume = c.canResumeFromPreview;

        final sendShortLabel = l10n?.trOr(
                'chat_voice_live_send_short', isRu ? 'Отправить' : 'Send') ??
            (isRu ? 'Отправить' : 'Send');
        final placeholder = l10n?.trOr(
                'chat_voice_live_stt_placeholder',
                isRu
                    ? 'Говорите — текст появится здесь...'
                    : 'Speak — text will appear here...') ??
            (isRu
                ? 'Говорите — текст появится здесь...'
                : 'Speak — text will appear here...');

        // ---- Tier 1: Top mini-pills row (⚙ | 🌐 Русский ^ | 💬 Отправить ... ⏸/🎙️) ----
        // Fixed 38px height + exact 8px side margin aligned with bottom input capsule,
        // and ⏸/🎙️ centered at end: 8 + 6 + 19 = 33px directly over the Send button center!
        final Widget topRow = Transform.translate(
          offset: Offset(0, reduced ? 0.0 : (1.0 - supportT) * 10.0),
          child: Transform.scale(
            scale: reduced ? 1.0 : (0.93 + 0.07 * supportT),
            alignment: Alignment.bottomCenter,
            child: Padding(
              padding: const EdgeInsetsDirectional.only(
                start: _kStackHorizontalInset,
                end: _kStackHorizontalInset,
                bottom: 8,
              ),
              child: SizedBox(
                height: _kTopRowPillHeight,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    // Settings gear pill (38x38)
                    if (widget.onOpenSettings != null) ...[
                      Semantics(
                        button: true,
                        label: isRu
                            ? 'Настройки голоса и речи'
                            : 'Voice & speech settings',
                        child: GestureDetector(
                          key: const ValueKey<String>(
                            'voice_live_settings_pill',
                          ),
                          onTap: () {
                            HapticUtils.selection();
                            ChatSnowShelfScope.maybeOf(context)?.triggerImpulse(
                              'voice_live_settings_pill',
                              intensity: 0.45,
                            );
                            widget.onOpenSettings?.call();
                          },
                          behavior: HitTestBehavior.opaque,
                          child: _buildGlassPill(
                            context,
                            width: _kTopRowPillHeight,
                            height: _kTopRowPillHeight,
                            cornerRadius: _kTopRowPillHeight / 2,
                            lensOpacity: supportT,
                            touch: _kCirclePillTouch,
                            snowShelfId: 'voice_live_settings_pill',
                            child: Center(
                              child: iconoir.Settings(
                                width: 18,
                                height: 18,
                                color: p.textPrimary,
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                    ],

                    // Language picker pill + conditional Locked "Send text" pill
                    Expanded(
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        clipBehavior: Clip.none,
                        physics: const BouncingScrollPhysics(),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Semantics(
                              button: true,
                              label:
                                  '${isRu ? 'Язык' : 'Language'}: $langLabel',
                              child: Visibility(
                                key: _langPillKey,
                                visible: !_isLangMenuOpen,
                                maintainSize: true,
                                maintainAnimation: true,
                                maintainState: true,
                                child: GestureDetector(
                                  key: const ValueKey<String>(
                                    'voice_live_lang_pill',
                                  ),
                                  onTap: () {
                                    ChatSnowShelfScope.maybeOf(context)
                                        ?.triggerImpulse(
                                      'voice_live_lang_pill',
                                      intensity: 0.50,
                                    );
                                    _openLanguagePicker(langLabel);
                                  },
                                  behavior: HitTestBehavior.opaque,
                                  child: _buildGlassPill(
                                    context,
                                    height: _kTopRowPillHeight,
                                    cornerRadius: _kTopRowPillHeight / 2,
                                    lensOpacity: supportT,
                                    touch: _isLangMenuOpen
                                        ? null
                                        : _kCapsulePillTouch,
                                    snowShelfId: 'voice_live_lang_pill',
                                    snowEnabled: !_isLangMenuOpen,
                                    child: _buildLangPillInner(
                                      context,
                                      langLabel,
                                    ),
                                  ),
                                ),
                              ),
                            ),

                            // Clip-free springy "💬 Отправить" pill (Locked only;
                            // sits to the right of 🌐 so left pills NEVER shift)
                            _SpringInlineRevealSlot(
                              visible: showTopSendPill,
                              alignment: AlignmentDirectional.centerStart,
                              builder: (ctx, revealT) => Padding(
                                padding: const EdgeInsetsDirectional.only(
                                  start: 8,
                                ),
                                child: Semantics(
                                  button: true,
                                  label: sendShortLabel,
                                  child: GestureDetector(
                                    key: showTopSendPill
                                        ? const ValueKey<String>(
                                            'voice_live_stt_send_text_btn',
                                          )
                                        : null,
                                    onTap: () {
                                      final snow =
                                          ChatSnowShelfScope.maybeOf(context);
                                      snow?.triggerImpulse(
                                        'voice_live_send_text_pill',
                                        intensity: 0.80,
                                      );
                                      snow?.triggerImpulse(
                                        'voice_live_transcript_pill',
                                        intensity: 0.72,
                                      );
                                      c.sendTranscriptAsText(
                                        effectiveText,
                                      );
                                    },
                                    behavior: HitTestBehavior.opaque,
                                    child: _buildGlassPill(
                                      context,
                                      height: _kTopRowPillHeight,
                                      cornerRadius: _kTopRowPillHeight / 2,
                                      lensOpacity: supportT * revealT,
                                      touch: _kCapsulePillTouch,
                                      snowShelfId: 'voice_live_send_text_pill',
                                      snowEnabled: showTopSendPill,
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 12,
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            iconoir.ChatBubble(
                                              width: 15,
                                              height: 15,
                                              color: widget.accentColor,
                                            ),
                                            const SizedBox(width: 6),
                                            Text(
                                              sendShortLabel,
                                              maxLines: 1,
                                              softWrap: false,
                                              style: TextStyle(
                                                fontSize: 13,
                                                fontWeight: FontWeight.w600,
                                                color: p.textPrimary,
                                              ),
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
                      ),
                    ),

                    // Pause (⏸) <-> Resume (🎙️) circular glass pill aligned on exact
                    // 33px vertical axis with the Send button below it (8 + 6 + 19 = 33).
                    if (!isPreview || canResume) ...[
                      const SizedBox(width: 8),
                      Padding(
                        padding: const EdgeInsetsDirectional.only(end: 6),
                        child: Semantics(
                          button: true,
                          label: isPreview
                              ? (isRu
                                  ? 'Продолжить запись'
                                  : 'Resume recording')
                              : (isRu
                                  ? 'Пауза и предпросмотр'
                                  : 'Pause and preview'),
                          child: GestureDetector(
                            key: const ValueKey<String>(
                              'voice_live_pause_resume_pill',
                            ),
                            onTap: () {
                              HapticUtils.tap();
                              final snow = ChatSnowShelfScope.maybeOf(context);
                              snow?.triggerImpulse(
                                'voice_live_pause_resume_pill',
                                intensity: 0.55,
                              );
                              snow?.triggerImpulse(
                                'voice_live_transcript_pill',
                                intensity: 0.35,
                              );
                              if (isPreview) {
                                unawaited(c.resumeFromPreview());
                              } else {
                                unawaited(c.pauseToPreview());
                              }
                            },
                            behavior: HitTestBehavior.opaque,
                            child: _buildGlassPill(
                              context,
                              width: _kTopRowPillHeight,
                              height: _kTopRowPillHeight,
                              cornerRadius: _kTopRowPillHeight / 2,
                              lensOpacity: supportT,
                              touch: _kCirclePillTouch,
                              snowShelfId: 'voice_live_pause_resume_pill',
                              child: Center(
                                child: AnimatedSwitcher(
                                  duration: reduced
                                      ? Duration.zero
                                      : const Duration(milliseconds: 180),
                                  switchInCurve: const Cubic(0.23, 1.0, 0.32, 1.0),
                                  switchOutCurve:
                                      const Cubic(0.23, 1.0, 0.32, 1.0).flipped,
                                  transitionBuilder: (child, anim) =>
                                      ScaleTransition(
                                    scale: Tween<double>(begin: 0.84, end: 1.0)
                                        .animate(anim),
                                    child: FadeTransition(
                                      opacity: anim,
                                      child: child,
                                    ),
                                  ),
                                  child: isPreview
                                      ? iconoir.Microphone(
                                          key: const ValueKey<String>(
                                            'pill_resume_mic',
                                          ),
                                          width: 19,
                                          height: 19,
                                          color: widget.accentColor,
                                        )
                                      : Icon(
                                          Icons.pause_rounded,
                                          key: const ValueKey<String>(
                                            'pill_pause_icon',
                                          ),
                                          size: 21,
                                          color: widget.accentColor,
                                        ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        );

        // ---- Tier 2: Middle live / editable transcript pill ----
        // Fixed minHeight: 50.0, identical text padding (16, 14, 12, 14) & strut across
        // Locked & Preview -> ZERO vertical/horizontal baseline jump AND 100% transparent
        // editable TextField (overrides app_theme.dart inputDecorationTheme.filled = true!).
        final Widget transcriptBody = ConstrainedBox(
          constraints: const BoxConstraints(
            minHeight: _kTranscriptPillMinHeight,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Padding(
                  padding: EdgeInsetsDirectional.fromSTEB(
                    16,
                    14,
                    showInlineSendBtn ? 8 : 16,
                    14,
                  ),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 104.0),
                    child: isPreview
                        ? TextField(
                            key: const ValueKey<String>(
                              'voice_live_transcript_field',
                            ),
                            controller: _editController,
                            focusNode: _editFocusNode,
                            maxLines: null,
                            strutStyle: transcriptStrut,
                          onChanged: (val) {
                            if (_syncingController) return;
                            _lastSyncedPreviewText = val;
                            ChatSnowShelfScope.maybeOf(context)?.notifyWarmth(
                              'voice_live_transcript_pill',
                              amount: 0.28,
                            );
                            c.setManualTranscriptEdit(val);
                          },
                          style: transcriptStyle,
                          decoration: InputDecoration(
                            isCollapsed: true,
                            filled: false,
                            fillColor: Colors.transparent,
                            hoverColor: Colors.transparent,
                            focusColor: Colors.transparent,
                            border: InputBorder.none,
                            enabledBorder: InputBorder.none,
                            focusedBorder: InputBorder.none,
                            disabledBorder: InputBorder.none,
                            errorBorder: InputBorder.none,
                            focusedErrorBorder: InputBorder.none,
                            contentPadding: EdgeInsets.zero,
                            hintText: placeholder,
                            hintMaxLines: 1,
                            hintStyle: TextStyle(
                              fontSize: 15.0,
                              height: 1.35,
                              color: p.textSecondary.withValues(alpha: 0.72),
                            ),
                          ),
                        )
                      : SingleChildScrollView(
                          controller: _scrollController,
                          physics: const BouncingScrollPhysics(),
                          child: Text.rich(
                            strutStyle: transcriptStrut,
                            maxLines: effectiveText.isEmpty ? 1 : null,
                            overflow: effectiveText.isEmpty
                                ? TextOverflow.ellipsis
                                : TextOverflow.visible,
                            TextSpan(
                              children: [
                                if (effectiveText.isEmpty)
                                  TextSpan(
                                    text: placeholder,
                                    style: TextStyle(
                                      fontSize: 15.0,
                                      height: 1.35,
                                      color: p.textSecondary
                                          .withValues(alpha: 0.76),
                                    ),
                                  )
                                else ...[
                                  if (displayFinal.isNotEmpty)
                                    TextSpan(
                                      text: displayFinal,
                                      style: transcriptStyle,
                                    ),
                                  if (displayFinal.isNotEmpty &&
                                      partialText.isNotEmpty &&
                                      !displayFinal.endsWith('\n'))
                                    const TextSpan(text: ' '),
                                  if (partialText.isNotEmpty)
                                    TextSpan(
                                      text: partialText,
                                      style: transcriptStyle.copyWith(
                                        color: p.textSecondary
                                            .withValues(alpha: 0.85),
                                      ),
                                    ),
                                ],
                                WidgetSpan(
                                  alignment: PlaceholderAlignment.middle,
                                  child: AnimatedBuilder(
                                    animation: _caretController,
                                    builder: (context, _) {
                                      final alpha = _reducedMotion
                                          ? 0.9
                                          : (0.2 +
                                              0.8 * _caretController.value);
                                      return Container(
                                        width: 2.0,
                                        height: 18.0,
                                        margin:
                                            const EdgeInsetsDirectional.only(
                                          start: 3,
                                        ),
                                        decoration: BoxDecoration(
                                          color: widget.accentColor
                                              .withValues(alpha: alpha),
                                          borderRadius:
                                              BorderRadius.circular(1),
                                        ),
                                      );
                                    },
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                  ),
                ),
              ),
              _SpringInlineRevealSlot(
                visible: showInlineSendBtn,
                alignment: AlignmentDirectional.centerEnd,
                applyChildOpacity: true,
                builder: (ctx, _) => Padding(
                  padding: const EdgeInsetsDirectional.only(
                    end: 6,
                    top: 6,
                    bottom: 6,
                  ),
                  child: Semantics(
                    button: true,
                    label: sendShortLabel,
                    child: GestureDetector(
                      key: showInlineSendBtn
                          ? const ValueKey<String>(
                              'voice_live_stt_send_text_btn',
                            )
                          : null,
                      onTapDown: (_) {
                        if (!_inlineSendPressed) {
                          setState(() => _inlineSendPressed = true);
                        }
                      },
                      onTapUp: (_) {
                        if (_inlineSendPressed) {
                          setState(() => _inlineSendPressed = false);
                        }
                      },
                      onTapCancel: () {
                        if (_inlineSendPressed) {
                          setState(() => _inlineSendPressed = false);
                        }
                      },
                      onTap: () {
                        final txt = _editController.text.trim().isNotEmpty
                            ? _editController.text.trim()
                            : effectiveText;
                        if (txt.isNotEmpty) {
                          final snow = ChatSnowShelfScope.maybeOf(context);
                          snow?.triggerImpulse(
                            'voice_live_transcript_pill',
                            intensity: 0.85,
                          );
                          snow?.triggerImpulse(
                            'chat_input_pill',
                            intensity: 0.65,
                          );
                          c.sendTranscriptAsText(txt);
                        }
                      },
                      behavior: HitTestBehavior.opaque,
                      child: AnimatedScale(
                        scale: (!reduced && _inlineSendPressed) ? 0.90 : 1.0,
                        duration: reduced
                            ? Duration.zero
                            : const Duration(milliseconds: 100),
                        curve: const Cubic(0.23, 1.0, 0.32, 1.0),
                        child: Container(
                          width: 38,
                          height: 38,
                          decoration: BoxDecoration(
                            color: widget.accentColor,
                            shape: BoxShape.circle,
                            boxShadow: [
                              BoxShadow(
                                color: widget.accentColor
                                    .withValues(alpha: 0.26),
                                blurRadius: 8,
                                offset: const Offset(0, 2),
                              ),
                            ],
                          ),
                          child: Center(
                            child: iconoir.SendSolid(
                              width: 19,
                              height: 19,
                              color: onAccent,
                            ),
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

        final Widget transcriptPill = Transform.translate(
          offset: Offset(0, reduced ? 0.0 : (1.0 - leadT) * 14.0),
          child: Transform.scale(
            scale: reduced ? 1.0 : (0.94 + 0.06 * leadT),
            alignment: Alignment.bottomCenter,
            child: Padding(
              padding: const EdgeInsetsDirectional.only(
                start: _kStackHorizontalInset,
                end: _kStackHorizontalInset,
                bottom: 8,
              ),
              child: KeyedSubtree(
                key: const ValueKey<String>('voice_live_transcript_card'),
                child: _buildGlassPill(
                  context,
                  cornerRadius: 24.0,
                  lensOpacity: leadT,
                  touch: _kWideCardTouch,
                  snowShelfId: 'voice_live_transcript_pill',
                  shakeOnPointerDown: !isPreview,
                  foregroundPainter: _TranscriptGlowBorderPainter(
                    glowProgress: _glowController,
                    revealOpacity: leadT,
                    accentColor: widget.accentColor,
                    subtleColor: p.borderSubtle,
                    cornerRadius: 24.0,
                  ),
                  child: transcriptBody,
                ),
              ),
            ),
          ),
        );

        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            topRow,
            transcriptPill,
          ],
        );
      },
    );
  }
}

/// Renders the glowing active accent border (Ref 3) morphing smoothly into a
/// calm subtle border on Pause/Preview (Ref 4) without ever wrapping `LiquidGlassLens`
/// in an `Opacity` layer.
class _TranscriptGlowBorderPainter extends CustomPainter {
  _TranscriptGlowBorderPainter({
    required this.glowProgress,
    required this.revealOpacity,
    required this.accentColor,
    required this.subtleColor,
    required this.cornerRadius,
  }) : super(repaint: glowProgress);

  final Animation<double> glowProgress;
  final double revealOpacity;
  final Color accentColor;
  final Color subtleColor;
  final double cornerRadius;

  final Paint _strokePaint = Paint()..style = PaintingStyle.stroke;
  final Paint _haloPaint = Paint()
    ..style = PaintingStyle.stroke
    ..maskFilter = const ui.MaskFilter.blur(ui.BlurStyle.normal, 4.5);

  @override
  void paint(Canvas canvas, Size size) {
    final op = revealOpacity.clamp(0.0, 1.0);
    if (size.width <= 0 || size.height <= 0 || op <= 0.02) return;
    final t = glowProgress.value.clamp(0.0, 1.0);
    final rect = Offset.zero & size;
    final rrect = RRect.fromRectAndRadius(
      rect.deflate(0.8),
      Radius.circular(cornerRadius),
    );

    if (t > 0.02) {
      _haloPaint
        ..color = accentColor.withValues(alpha: 0.28 * t * op)
        ..strokeWidth = 3.2;
      canvas.drawRRect(rrect, _haloPaint);
    }

    final Color baseStroke =
        Color.lerp(subtleColor, accentColor.withValues(alpha: 0.92), t)!;
    _strokePaint
      ..color = baseStroke.withValues(alpha: baseStroke.a * op)
      ..strokeWidth = ui.lerpDouble(0.6, 1.6, t)!;
    canvas.drawRRect(rrect, _strokePaint);
  }

  @override
  bool shouldRepaint(covariant _TranscriptGlowBorderPainter oldDelegate) {
    return oldDelegate.revealOpacity != revealOpacity ||
        oldDelegate.accentColor != accentColor ||
        oldDelegate.subtleColor != subtleColor ||
        oldDelegate.cornerRadius != cornerRadius;
  }
}

/// Clip-free spring reveal slot for inline action pills (e.g. top `💬 Отправить`
/// glass pill and inline circular send button inside the transcript card).
///
/// Allocates horizontal space smoothly via `Align(widthFactor: ...)` without
/// `Clip.hardEdge` slicing, keeps the child mounted during the fast exit
/// collapse, and exposes [revealT] so `LiquidGlassLens` fades glass-safely via
/// `lensOpacity` instead of an `Opacity` layer.
class _SpringInlineRevealSlot extends StatefulWidget {
  const _SpringInlineRevealSlot({
    required this.visible,
    required this.alignment,
    required this.builder,
    this.applyChildOpacity = false,
  });

  final bool visible;
  final AlignmentGeometry alignment;
  final Widget Function(BuildContext context, double revealT) builder;
  final bool applyChildOpacity;

  @override
  State<_SpringInlineRevealSlot> createState() =>
      _SpringInlineRevealSlotState();
}

class _SpringInlineRevealSlotState extends State<_SpringInlineRevealSlot>
    with SingleTickerProviderStateMixin {
  static const Curve _kSpringIn = Cubic(0.22, 1.12, 0.36, 1.0);
  static const Curve _kEaseOut = Cubic(0.23, 1.0, 0.32, 1.0);

  late final AnimationController _anim;
  bool _reducedMotion = false;

  @override
  void initState() {
    super.initState();
    _anim = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
      reverseDuration: const Duration(milliseconds: 140),
      value: widget.visible ? 1.0 : 0.0,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reducedMotion = MediaQuery.disableAnimationsOf(context);
    if (_reducedMotion) {
      _anim.value = widget.visible ? 1.0 : 0.0;
    }
  }

  @override
  void didUpdateWidget(covariant _SpringInlineRevealSlot oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.visible != oldWidget.visible) {
      if (_reducedMotion) {
        _anim.value = widget.visible ? 1.0 : 0.0;
      } else if (widget.visible) {
        _anim.forward();
      } else {
        _anim.reverse();
      }
    }
  }

  @override
  void dispose() {
    _anim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _anim,
      builder: (context, _) {
        if (!widget.visible && _anim.isDismissed) {
          return const SizedBox.shrink();
        }
        if (_reducedMotion) {
          return widget.visible
              ? widget.builder(context, 1.0)
              : const SizedBox.shrink();
        }
        final double raw = _anim.value.clamp(0.0, 1.0);
        if (raw >= 0.999 && widget.visible) {
          return widget.builder(context, 1.0);
        }
        final bool isReversing = _anim.status == AnimationStatus.reverse;
        final double exitT = _kEaseOut.flipped.transform(raw);
        final double t = isReversing ? exitT : _kSpringIn.transform(raw);
        final double opacity = isReversing
            ? exitT.clamp(0.0, 1.0)
            : (raw / 0.55).clamp(0.0, 1.0);
        final double scale = (0.84 + 0.16 * t).clamp(0.82, 1.05);
        final double widthFactor =
            (isReversing ? exitT : _kEaseOut.transform(raw)).clamp(0.0, 1.0);

        Widget built = widget.builder(context, opacity);
        if (widget.applyChildOpacity) {
          built = Opacity(opacity: opacity, child: built);
        }
        return IgnorePointer(
          ignoring: !widget.visible,
          child: Align(
            alignment: widget.alignment,
            widthFactor: widthFactor,
            child: Transform.scale(
              scale: scale,
              alignment: Alignment.center,
              child: built,
            ),
          ),
        );
      },
    );
  }
}
