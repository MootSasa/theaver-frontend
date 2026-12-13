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
import 'chat_media_recording_controller.dart';

/// Compact searchable bottom sheet for picking any of the 55+ `tinyasr`
/// languages (shared by the live recording `🌐 Русский ^` pill AND the
/// chat voice-message `RU ▾` re-transcribe chip!).
Future<String?> showSttLanguagePickerSheet(
  BuildContext context, {
  String? currentLangCode,
  bool includeAutoOption = false,
  Set<String> installedPackIds = const <String>{},
  List<String> preferredLangs = const <String>[],
  bool isOnDeviceMode = false,
}) {
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => _SttLanguagePickerSheet(
      currentLangCode: currentLangCode,
      includeAutoOption: includeAutoOption,
      installedPackIds: installedPackIds,
      preferredLangs: preferredLangs,
      isOnDeviceMode: isOnDeviceMode,
    ),
  );
}

class _SttLanguagePickerSheet extends StatefulWidget {
  const _SttLanguagePickerSheet({
    this.currentLangCode,
    required this.includeAutoOption,
    required this.installedPackIds,
    required this.preferredLangs,
    required this.isOnDeviceMode,
  });

  final String? currentLangCode;
  final bool includeAutoOption;
  final Set<String> installedPackIds;
  final List<String> preferredLangs;
  final bool isOnDeviceMode;

  @override
  State<_SttLanguagePickerSheet> createState() => _SttLanguagePickerSheetState();
}

class _SttLanguagePickerSheetState extends State<_SttLanguagePickerSheet> {
  final TextEditingController _searchCtrl = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.theav;
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final isRu =
        Localizations.localeOf(context).languageCode.toLowerCase().startsWith('ru');
    final normCurrent = normalizeSttLangCode(widget.currentLangCode ?? '');
    final catalog = OnDeviceSttModelManager.instance.catalog;

    final ordered = <String>[];
    void addUnique(String code) {
      final norm = normalizeSttLangCode(code);
      if (norm.isNotEmpty && kSttLanguageNames.containsKey(norm) && !ordered.contains(norm)) {
        ordered.add(norm);
      }
    }

    // Current + preferred + installed-pack languages first for 1-tap access.
    if (normCurrent.isNotEmpty) addUnique(normCurrent);
    for (final pref in widget.preferredLangs) {
      addUnique(pref);
    }
    for (final pack in catalog.languagePacks) {
      if (widget.installedPackIds.contains(pack.id)) {
        for (final lang in pack.languages) {
          addUnique(lang);
        }
      }
    }
    for (final lang in allSupportedSttLanguages) {
      addUnique(lang);
    }

    final q = _query.trim().toLowerCase();
    final filtered = ordered.where((code) {
      if (q.isEmpty) return true;
      final ru = sttLanguageDisplayName(code, isRu: true).toLowerCase();
      final en = sttLanguageDisplayName(code, isRu: false).toLowerCase();
      return code.contains(q) || ru.contains(q) || en.contains(q);
    }).toList(growable: false);

    return SafeArea(
      top: false,
      child: Container(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.68,
        ),
        margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        decoration: BoxDecoration(
          color: p.surfaceElevated,
          borderRadius: BorderRadius.circular(22),
          border: Border.all(color: p.borderSubtle, width: 0.6),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.36 : 0.14),
              blurRadius: 20,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: Material(
          type: MaterialType.transparency,
          borderRadius: BorderRadius.circular(22),
          clipBehavior: Clip.antiAlias,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
            const SizedBox(height: 10),
            Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: p.textSecondary.withValues(alpha: 0.28),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Row(
                children: [
                  iconoir.Globe(width: 18, height: 18, color: theme.colorScheme.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      isRu ? 'Язык расшифровки' : 'Transcription language',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: p.textPrimary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
              child: TextField(
                controller: _searchCtrl,
                onChanged: (v) => setState(() => _query = v),
                decoration: InputDecoration(
                  isDense: true,
                  hintText: isRu ? 'Поиск языка...' : 'Search language...',
                  prefixIcon: const Icon(Icons.search_rounded, size: 18),
                  filled: true,
                  fillColor: p.surfaceSecondary.withValues(alpha: 0.7),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide.none,
                  ),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                ),
              ),
            ),
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
                itemCount: filtered.length + (widget.includeAutoOption && q.isEmpty ? 1 : 0),
                itemBuilder: (ctx, index) {
                  if (widget.includeAutoOption && q.isEmpty && index == 0) {
                    final selected = normCurrent.isEmpty;
                    return ListTile(
                      dense: true,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      title: Text(
                        isRu ? 'Автоопределение' : 'Auto-detect',
                        style: TextStyle(
                          fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                          color: p.textPrimary,
                        ),
                      ),
                      trailing: selected
                          ? Icon(Icons.check_rounded, color: theme.colorScheme.primary, size: 18)
                          : null,
                      onTap: () {
                        HapticUtils.selection();
                        Navigator.of(ctx).pop('auto');
                      },
                    );
                  }
                  final code = filtered[
                      index - (widget.includeAutoOption && q.isEmpty ? 1 : 0)];
                  final selected = code == normCurrent;
                  final display = sttLanguageDisplayName(code, isRu: isRu);
                  final isInstalled = !widget.isOnDeviceMode ||
                      catalog.findInstalledPackForLanguage(
                            code,
                            widget.installedPackIds,
                          ) !=
                          null;
                  return ListTile(
                    dense: true,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    title: Text(
                      display,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                        color: p.textPrimary,
                      ),
                    ),
                    subtitle: Text(
                      code.toUpperCase(),
                      style: TextStyle(
                        fontSize: 11.5,
                        color: p.textSecondary,
                      ),
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (widget.isOnDeviceMode && !isInstalled)
                          Padding(
                            padding: const EdgeInsetsDirectional.only(end: 6),
                            child: iconoir.CloudDownload(
                              width: 15,
                              height: 15,
                              color: p.textSecondary.withValues(alpha: 0.75),
                            ),
                          ),
                        if (selected)
                          Icon(
                            Icons.check_rounded,
                            color: theme.colorScheme.primary,
                            size: 18,
                          ),
                      ],
                    ),
                    onTap: () {
                      HapticUtils.selection();
                      Navigator.of(ctx).pop(code);
                    },
                  );
                },
              ),
            ),
          ],
          ),
        ),
      ),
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
  });

  final ChatMediaRecordingController controller;
  final Color accentColor;
  final bool glassEnabled;
  final bool isLite;
  final VoidCallback? onOpenSettings;
  final Future<void> Function(String langCode)? onRequestDownloadPackForLang;

  @override
  State<VoiceLiveTranscriptStack> createState() =>
      _VoiceLiveTranscriptStackState();
}

class _VoiceLiveTranscriptStackState extends State<VoiceLiveTranscriptStack>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _caretController;
  late final AnimationController _glowController;
  final ScrollController _scrollController = ScrollController();
  final TextEditingController _editController = TextEditingController();
  final FocusNode _editFocusNode = FocusNode();

  bool _appForeground = true;
  bool _reducedMotion = false;
  bool _syncingController = false;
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
    if (force || targetText != _lastSyncedPreviewText || _editController.text != targetText) {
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

  Future<void> _openLanguagePicker() async {
    final c = widget.controller;
    final settings = SettingsService();
    final uiLocale = Localizations.localeOf(context).languageCode;
    final prefs = settings.effectiveDoNotTranslateLanguages(uiLocale).toList();
    final installed = OnDeviceSttModelManager.instance.installedPackIds;

    final chosen = await showSttLanguagePickerSheet(
      context,
      currentLangCode: c.activeLiveLanguage,
      includeAutoOption: !c.isPreview,
      installedPackIds: installed,
      preferredLangs: prefs,
      isOnDeviceMode: settings.isOnDeviceSttEnabled,
    );
    if (!mounted || chosen == null || chosen.isEmpty) return;

    final ok = await c.switchLiveLanguage(chosen);
    if (!mounted) return;
    if (!ok &&
        chosen != 'auto' &&
        settings.isOnDeviceSttEnabled &&
        widget.onRequestDownloadPackForLang != null) {
      await widget.onRequestDownloadPackForLang!(chosen);
    }
  }

  Widget _buildGlassPill(
    BuildContext context, {
    required Widget child,
    double cornerRadius = 18.0,
    double? width,
    double? height,
  }) {
    final p = context.theav;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final glassProvider = LiquidGlassProvider.maybeOf(context);
    final bool useGlass = widget.glassEnabled && glassProvider != null;

    if (useGlass) {
      final lens = LiquidGlassLens(
        style: glassProvider.createStyle(
          context: context,
          cornerRadius: cornerRadius,
          refractionIndex: widget.isLite ? 1.04 : 1.10,
          refractionWidth: 18.0,
          isLiteOverride: widget.isLite,
        ),
        child: child,
      );
      if (width != null || height != null) {
        return SizedBox(width: width, height: height, child: lens);
      }
      return lens;
    }

    final blurEnabled = BlurUtils.shouldBlurMaterialHud(context);
    final baseBg = Theme.of(context).colorScheme.surface;
    final pillBg = BlurUtils.resolveMaterialHudColor(
      baseBg,
      isDark: isDark,
      blurEnabled: blurEnabled,
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(cornerRadius),
      child: BackdropFilter.grouped(
        filter: BlurUtils.createMaterialHudBlur(sigma: 14.0),
        child: Container(
          width: width,
          height: height,
          decoration: BoxDecoration(
            color: pillBg,
            borderRadius: BorderRadius.circular(cornerRadius),
            border: Border.all(color: p.borderSubtle, width: 0.55),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.22 : 0.10),
                blurRadius: 10,
                offset: const Offset(0, 3),
              ),
            ],
          ),
          child: child,
        ),
      ),
    );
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
    final isRu =
        Localizations.localeOf(context).languageCode.toLowerCase().startsWith('ru');
    final onAccent =
        ThemeData.estimateBrightnessForColor(widget.accentColor) == Brightness.dark
            ? Colors.white
            : Colors.black87;
    final reduced = MediaQuery.disableAnimationsOf(context);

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

        final sendShortLabel =
            l10n?.trOr('chat_voice_live_send_short', isRu ? 'Отправить' : 'Send') ??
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
        final Widget topRow = Padding(
          padding: const EdgeInsetsDirectional.only(
            start: 16,
            end: 16,
            bottom: 8,
          ),
          child: Row(
            children: [
              // Settings gear pill
              if (widget.onOpenSettings != null) ...[
                Semantics(
                  button: true,
                  label: isRu ? 'Настройки голоса и речи' : 'Voice & speech settings',
                  child: GestureDetector(
                    key: const ValueKey<String>('voice_live_settings_pill'),
                    onTap: () {
                      HapticUtils.selection();
                      widget.onOpenSettings?.call();
                    },
                    behavior: HitTestBehavior.opaque,
                    child: _buildGlassPill(
                      context,
                      width: 36,
                      height: 36,
                      cornerRadius: 18,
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
                  physics: const BouncingScrollPhysics(),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Semantics(
                        button: true,
                        label: '${isRu ? 'Язык' : 'Language'}: $langLabel',
                        child: GestureDetector(
                          key: const ValueKey<String>('voice_live_lang_pill'),
                          onTap: _openLanguagePicker,
                          behavior: HitTestBehavior.opaque,
                          child: _buildGlassPill(
                            context,
                            height: 36,
                            cornerRadius: 18,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 11),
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
                            ),
                          ),
                        ),
                      ),

                      // Animated "💬 Отправить" pill (appears in Locked once text arrives)
                      AnimatedSize(
                        duration: reduced
                            ? Duration.zero
                            : const Duration(milliseconds: 180),
                        curve: Curves.easeOutCubic,
                        alignment: AlignmentDirectional.centerStart,
                        child: showTopSendPill
                            ? Padding(
                                padding: const EdgeInsetsDirectional.only(start: 8),
                                child: Semantics(
                                  button: true,
                                  label: sendShortLabel,
                                  child: GestureDetector(
                                    key: const ValueKey<String>(
                                      'voice_live_stt_send_text_btn',
                                    ),
                                    onTap: () => c.sendTranscriptAsText(effectiveText),
                                    behavior: HitTestBehavior.opaque,
                                    child: _buildGlassPill(
                                      context,
                                      height: 36,
                                      cornerRadius: 18,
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
                              )
                            : const SizedBox.shrink(),
                      ),
                    ],
                  ),
                ),
              ),

              // Pause (⏸) <-> Resume (🎙️) circular glass pill aligned over Send button
              if (!isPreview || canResume) ...[
                const SizedBox(width: 8),
                Semantics(
                  button: true,
                  label: isPreview
                      ? (isRu ? 'Продолжить запись' : 'Resume recording')
                      : (isRu ? 'Пауза и предпросмотр' : 'Pause and preview'),
                  child: GestureDetector(
                    key: const ValueKey<String>('voice_live_pause_resume_pill'),
                    onTap: () {
                      HapticUtils.tap();
                      if (isPreview) {
                        unawaited(c.resumeFromPreview());
                      } else {
                        unawaited(c.pauseToPreview());
                      }
                    },
                    behavior: HitTestBehavior.opaque,
                    child: _buildGlassPill(
                      context,
                      width: 38,
                      height: 38,
                      cornerRadius: 19,
                      child: Center(
                        child: AnimatedSwitcher(
                          duration: reduced
                              ? Duration.zero
                              : const Duration(milliseconds: 220),
                          switchInCurve: Curves.easeOutCubic,
                          switchOutCurve: Curves.easeInCubic,
                          transitionBuilder: (child, anim) => ScaleTransition(
                            scale: Tween<double>(begin: 0.72, end: 1.0).animate(anim),
                            child: FadeTransition(opacity: anim, child: child),
                          ),
                          child: isPreview
                              ? iconoir.Microphone(
                                  key: const ValueKey<String>('pill_resume_mic'),
                                  width: 19,
                                  height: 19,
                                  color: widget.accentColor,
                                )
                              : Icon(
                                  Icons.pause_rounded,
                                  key: const ValueKey<String>('pill_pause_icon'),
                                  size: 21,
                                  color: widget.accentColor,
                                ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        );

        // ---- Tier 2: Middle live / editable transcript pill ----
        final Widget transcriptBody;
        if (isPreview) {
          transcriptBody = Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Padding(
                  padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 8, 8),
                  child: TextField(
                    key: const ValueKey<String>('voice_live_transcript_field'),
                    controller: _editController,
                    focusNode: _editFocusNode,
                    minLines: 1,
                    maxLines: 4,
                    onChanged: (val) {
                      if (_syncingController) return;
                      _lastSyncedPreviewText = val;
                      c.setManualTranscriptEdit(val);
                    },
                    style: TextStyle(
                      fontSize: 15.5,
                      height: 1.35,
                      fontWeight: FontWeight.w500,
                      color: p.textPrimary,
                    ),
                    decoration: InputDecoration(
                      isDense: true,
                      border: InputBorder.none,
                      contentPadding: const EdgeInsets.symmetric(vertical: 4),
                      hintText: placeholder,
                      hintStyle: TextStyle(
                        fontSize: 14.5,
                        color: p.textSecondary.withValues(alpha: 0.72),
                      ),
                    ),
                  ),
                ),
              ),
              AnimatedSize(
                duration: reduced
                    ? Duration.zero
                    : const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                child: showInlineSendBtn
                    ? Padding(
                        padding: const EdgeInsetsDirectional.only(
                          end: 6,
                          top: 5,
                          bottom: 5,
                        ),
                        child: Semantics(
                          button: true,
                          label: sendShortLabel,
                          child: GestureDetector(
                            key: const ValueKey<String>(
                              'voice_live_stt_send_text_btn',
                            ),
                            onTap: () {
                              final txt = _editController.text.trim().isNotEmpty
                                  ? _editController.text.trim()
                                  : effectiveText;
                              if (txt.isNotEmpty) {
                                c.sendTranscriptAsText(txt);
                              }
                            },
                            behavior: HitTestBehavior.opaque,
                            child: Container(
                              width: 38,
                              height: 38,
                              decoration: BoxDecoration(
                                color: widget.accentColor,
                                shape: BoxShape.circle,
                                boxShadow: [
                                  BoxShadow(
                                    color: widget.accentColor.withValues(alpha: 0.28),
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
                      )
                    : const SizedBox(width: 8),
              ),
            ],
          );
        } else {
          transcriptBody = Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 24, maxHeight: 112),
              child: SingleChildScrollView(
                controller: _scrollController,
                physics: const BouncingScrollPhysics(),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: Text.rich(
                        TextSpan(
                          children: [
                            if (effectiveText.isEmpty)
                              TextSpan(
                                text: placeholder,
                                style: TextStyle(
                                  fontSize: 14.5,
                                  height: 1.35,
                                  color: p.textSecondary.withValues(alpha: 0.76),
                                ),
                              )
                            else ...[
                              if (displayFinal.isNotEmpty)
                                TextSpan(
                                  text: displayFinal,
                                  style: TextStyle(
                                    fontSize: 15.5,
                                    height: 1.35,
                                    fontWeight: FontWeight.w500,
                                    color: p.textPrimary,
                                  ),
                                ),
                              if (displayFinal.isNotEmpty &&
                                  partialText.isNotEmpty &&
                                  !displayFinal.endsWith('\n'))
                                const TextSpan(text: ' '),
                              if (partialText.isNotEmpty)
                                TextSpan(
                                  text: partialText,
                                  style: TextStyle(
                                    fontSize: 15.5,
                                    height: 1.35,
                                    fontWeight: FontWeight.w500,
                                    color: p.textSecondary.withValues(alpha: 0.85),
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
                                      : (0.2 + 0.8 * _caretController.value);
                                  return Container(
                                    width: 2.0,
                                    height: 18.0,
                                    margin: const EdgeInsetsDirectional.only(start: 3),
                                    decoration: BoxDecoration(
                                      color: widget.accentColor.withValues(alpha: alpha),
                                      borderRadius: BorderRadius.circular(1),
                                    ),
                                  );
                                },
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        }

        final Widget transcriptPill = Padding(
          padding: const EdgeInsetsDirectional.only(
            start: 16,
            end: 16,
            bottom: 8,
          ),
          child: KeyedSubtree(
            key: const ValueKey<String>('voice_live_transcript_card'),
            child: CustomPaint(
              foregroundPainter: _TranscriptGlowBorderPainter(
                glowProgress: _glowController,
                accentColor: widget.accentColor,
                subtleColor: p.borderSubtle,
                cornerRadius: 24.0,
              ),
              child: _buildGlassPill(
                context,
                cornerRadius: 24.0,
                child: transcriptBody,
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
    required this.accentColor,
    required this.subtleColor,
    required this.cornerRadius,
  }) : super(repaint: glowProgress);

  final Animation<double> glowProgress;
  final Color accentColor;
  final Color subtleColor;
  final double cornerRadius;

  final Paint _strokePaint = Paint()..style = PaintingStyle.stroke;
  final Paint _haloPaint = Paint()
    ..style = PaintingStyle.stroke
    ..maskFilter = const ui.MaskFilter.blur(ui.BlurStyle.normal, 4.5);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    final t = glowProgress.value.clamp(0.0, 1.0);
    final rect = Offset.zero & size;
    final rrect = RRect.fromRectAndRadius(
      rect.deflate(0.8),
      Radius.circular(cornerRadius),
    );

    if (t > 0.02) {
      _haloPaint
        ..color = accentColor.withValues(alpha: 0.28 * t)
        ..strokeWidth = 3.2;
      canvas.drawRRect(rrect, _haloPaint);
    }

    _strokePaint
      ..color = Color.lerp(subtleColor, accentColor.withValues(alpha: 0.92), t)!
      ..strokeWidth = ui.lerpDouble(0.6, 1.6, t)!;
    canvas.drawRRect(rrect, _strokePaint);
  }

  @override
  bool shouldRepaint(covariant _TranscriptGlowBorderPainter oldDelegate) {
    return oldDelegate.accentColor != accentColor ||
        oldDelegate.subtleColor != subtleColor ||
        oldDelegate.cornerRadius != cornerRadius;
  }
}
