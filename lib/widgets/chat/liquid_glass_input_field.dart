import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;
import 'package:liquid_glass_easy/liquid_glass_easy.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../l10n/app_localizations.dart';
import '../../models/name_color_preset.dart';
import '../../models/theav_theme.dart';
import '../../services/liquid_glass_provider.dart';
import '../../services/profile_theme_provider.dart';
import '../../services/settings_service.dart';
import '../../utils/blur_utils.dart';
import '../../utils/emoji_utils.dart';
import '../../utils/entity_parser.dart';
import '../../utils/haptic_utils.dart';
import '../design_system/theav_design_system.dart';
import '../message/spoiler_text_widget.dart';
import 'chat_foreground_overlay_scope.dart';
import 'chat_snow_shelf.dart';
import 'recording/chat_media_recording_controller.dart';
import 'recording/chat_recording_bar_content.dart';
import 'recording/voice_mono_ring.dart';
import 'rich_text_editing_controller.dart';
export 'rich_text_editing_controller.dart';

// --- НАСТРОЙКИ СТИЛЯ ПОЛЯ ВВОДА ---
/// Радиус скругления контейнера поля ввода (в классическом и стеклянном режимах).
const double _kInputFillBorderRadius = 24.0;
/// Внешний горизонтальный отступ всего блока ввода от краев экрана.
const double _kInputHorizontalPadding = 8.0;
/// Внешний вертикальный отступ всего блока ввода от краев экрана.
const double _kInputVerticalPadding = 8.0;

/// Размер круглых кнопок действий (скрепка, микрофон/отправить).
const double _kActionButtonSize = 38.0;
/// Размер иконок внутри кнопок действий.
const double _kActionIconSize = 24.0;

/// Размер кнопки эмодзи.
const double _kEmojiButtonSize = 38.0;
/// Размер иконки эмодзи.
const double _kEmojiIconSize = 26.0;

/// Размер шрифта в поле ввода.
const double _kInputFontSize = 17.0;

/// Мятный акцентный цвет для тулбара и цитат.
const Color _kMintAccent = Color(0xFF7BE5DA);

/// Максимальная высота поля ввода до появления скролла.
const double _kInputMaxHeight = 250.0;
// ----------------------------------

/// Плавающее овальное поле ввода с Liquid Glass эффектом.
class LiquidGlassInputField extends StatefulWidget {
  final bool enabled;
  final bool isLite;
  final TextEditingController controller;
  final FocusNode? focusNode;
  final String hintText;
  final ValueChanged<String>? onChanged;
  final VoidCallback? onSend;
  final VoidCallback? onAttach;
  final VoidCallback? onEmoji;
  final VoidCallback? onVoice;
  final VoidCallback? onStartVoiceRecord;
  final ValueChanged<Offset>? onVoiceRecordMove;
  final VoidCallback? onVoiceRecordEnd;
  final VoidCallback? onVoiceRecordCancel;
  final VoidCallback? onStartVideoRecord;
  final ValueChanged<Offset>? onVideoRecordMove;
  final VoidCallback? onVideoRecordEnd;
  final VoidCallback? onVideoRecordCancel;
  final bool isSending;
  final IconData attachIcon;
  final Widget? attachIconWidget;
  final bool hasAttachments;
  final VoidCallback? onEditLastMessage;
  final bool isEmojiPanelOpen;
  final VoidCallback? onTapInputWhenEmojiOpen;
  final bool showBotCommandsButton;
  final bool isBotCommandsOpen;
  final VoidCallback? onToggleBotCommands;
  final String? botMenuWebAppLabel;
  final VoidCallback? onOpenBotMenuWebApp;
  final bool hasReplyKeyboard;
  final bool isReplyKeyboardOpen;
  final VoidCallback? onToggleReplyKeyboard;
  final int slowmodeRemainingSeconds;
  final VoidCallback? onSendLongPress;
  final Widget? leadingIdentityWidget;
  final bool showSilentBroadcastToggle;
  final bool isSilentBroadcast;
  final VoidCallback? onToggleSilentBroadcast;
  final bool isEditing;
  final bool allowEmptySend;
  final ChatMediaRecordingController? recordingController;

  const LiquidGlassInputField({
    Key? key,
    required this.enabled,
    required this.controller,
    required this.hintText,
    this.focusNode,
    this.isLite = false,
    this.onChanged,
    this.onSend,
    this.onAttach,
    this.onEmoji,
    this.onVoice,
    this.onStartVoiceRecord,
    this.onVoiceRecordMove,
    this.onVoiceRecordEnd,
    this.onVoiceRecordCancel,
    this.onStartVideoRecord,
    this.onVideoRecordMove,
    this.onVideoRecordEnd,
    this.onVideoRecordCancel,
    this.isSending = false,
    this.attachIcon = Icons.attach_file,
    this.attachIconWidget,
    this.hasAttachments = false,
    this.onEditLastMessage,
    this.isEmojiPanelOpen = false,
    this.onTapInputWhenEmojiOpen,
    this.showBotCommandsButton = false,
    this.isBotCommandsOpen = false,
    this.onToggleBotCommands,
    this.botMenuWebAppLabel,
    this.onOpenBotMenuWebApp,
    this.hasReplyKeyboard = false,
    this.isReplyKeyboardOpen = false,
    this.onToggleReplyKeyboard,
    this.slowmodeRemainingSeconds = 0,
    this.onSendLongPress,
    this.leadingIdentityWidget,
    this.showSilentBroadcastToggle = false,
    this.isSilentBroadcast = false,
    this.onToggleSilentBroadcast,
    this.isEditing = false,
    this.allowEmptySend = false,
    this.recordingController,
  }) : super(key: key);

  @override
  State<LiquidGlassInputField> createState() => _LiquidGlassInputFieldState();
}

class _LiquidGlassInputFieldState extends State<LiquidGlassInputField>
    with TickerProviderStateMixin {
  final GlobalKey _fieldKey = GlobalKey();
  late final FocusNode _internalFocusNode = FocusNode();
  late final AnimationController _blinkController;
  late final AnimationController _spoilerController;
  late final AnimationController _mediaFlipController;
  late final ScrollController _scrollController;
  Timer? _italicBlinkResumeTimer;
  final List<SpoilerParticle> _spoilerParticles = [];
  String _lastRecordedText = '';
  TextSelection _lastSelection = const TextSelection.collapsed(offset: -1);
  bool _lastShowItalic = false;
  bool _lastHasSpoilers = false;
  bool _lastHasQuotes = false;
  bool _isVideoMode = false;

  final LayerLink _actionSlotLink = LayerLink();
  final LiquidGlassFlexController _capsuleFlexController =
      LiquidGlassFlexController();
  int? _forwardedFlexPointer;
  final Object _foregroundOverlayToken = Object();
  ChatForegroundOverlayController? _foregroundOverlay;
  ChatMediaRecordingController? _registeredRecController;
  final ValueNotifier<int> _foregroundSyncVersion = ValueNotifier<int>(0);
  bool _foregroundSyncScheduled = false;

  void _releaseForwardedFlexPointer() {
    final ptr = _forwardedFlexPointer;
    if (ptr == null) return;
    _forwardedFlexPointer = null;
    _capsuleFlexController.handlePointerUp(pointer: ptr);
  }

  FocusNode get _effectiveFocusNode => widget.focusNode ?? _internalFocusNode;

  static bool get _isMobilePlatform =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  bool _computeShowItalic() {
    final richCtrl = widget.controller is RichTextEditingController
        ? widget.controller as RichTextEditingController
        : null;
    final hasCursorVisible =
        _effectiveFocusNode.hasFocus || widget.isEmojiPanelOpen;
    return (richCtrl?.isCursorItalic ?? false) &&
        hasCursorVisible &&
        widget.controller.selection.isValid &&
        widget.controller.selection.isCollapsed;
  }

  bool _hasSpoilers() {
    final richCtrl = widget.controller is RichTextEditingController
        ? widget.controller as RichTextEditingController
        : null;
    return richCtrl?.spans.any((s) => s.type == 'spoiler') ?? false;
  }

  bool _hasQuotes() {
    final richCtrl = widget.controller is RichTextEditingController
        ? widget.controller as RichTextEditingController
        : null;
    return richCtrl?.spans.any((s) =>
            s.type == 'blockquote' ||
            s.type == 'quote' ||
            s.type == 'collapse') ??
        false;
  }

  void _ensureInputSpoilerParticles() {
    while (_spoilerParticles.length < 80) {
      _spoilerParticles.add(SpoilerParticle.create(300, 40));
    }
  }

  void _restartItalicBlink({bool pauseFirst = true}) {
    _italicBlinkResumeTimer?.cancel();
    _blinkController.stop();
    _blinkController.value = 1.0;
    if (pauseFirst) {
      _italicBlinkResumeTimer = Timer(const Duration(milliseconds: 450), () {
        if (mounted && _computeShowItalic()) {
          _blinkController.repeat(reverse: true);
        }
      });
    } else {
      _blinkController.repeat(reverse: true);
    }
  }

  @override
  void initState() {
    super.initState();
    _lastRecordedText = widget.controller.text;
    _lastSelection = widget.controller.selection;
    _lastShowItalic = _computeShowItalic();
    _lastHasQuotes = _hasQuotes();
    _scrollController = ScrollController();
    _blinkController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 530),
    );
    if (_lastShowItalic) {
      _blinkController.repeat(reverse: true);
    }

    _spoilerController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1000),
    );
    _lastHasSpoilers = _hasSpoilers();
    if (_lastHasSpoilers) {
      _ensureInputSpoilerParticles();
      _spoilerController.repeat();
    }

    widget.controller.addListener(_onControllerChanged);
    _effectiveFocusNode.addListener(_onFocusChanged);
    // Refresh text field when font loads
    EmojiUtils.isFontLoaded.addListener(_handleFontLoaded);

    _mediaFlipController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 300),
    );
    _loadMediaMode();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final nextOverlay = ChatForegroundOverlayScope.maybeOf(context);
    if (!identical(_foregroundOverlay, nextOverlay)) {
      _foregroundOverlay?.removeEntry(_foregroundOverlayToken);
      _foregroundOverlay = nextOverlay;
      _registeredRecController = null;
    }
    _syncForegroundOverlay();
  }

  void _syncForegroundOverlay() {
    final overlay = _foregroundOverlay;
    final rec = widget.recordingController;
    if (overlay == null || rec == null) {
      if (_registeredRecController != null) {
        overlay?.removeEntry(_foregroundOverlayToken);
        _registeredRecController = null;
      }
      return;
    }
    if (identical(_registeredRecController, rec)) {
      return;
    }
    _registeredRecController = rec;
    overlay.setEntry(_foregroundOverlayToken, (overlayContext) {
      if (!mounted) return const SizedBox.shrink();
      return Positioned(
        left: 0,
        top: 0,
        width: 50,
        height: 50,
        child: CompositedTransformFollower(
          link: _actionSlotLink,
          showWhenUnlinked: false,
          targetAnchor: Alignment.topLeft,
          followerAnchor: Alignment.topLeft,
          child: ListenableBuilder(
            listenable: Listenable.merge([rec, _foregroundSyncVersion]),
            builder: (followerContext, _) {
              if (!mounted) return const SizedBox.shrink();
              return _buildRecordingActionCluster(
                followerContext,
                rec: rec,
              );
            },
          ),
        ),
      );
    });
  }

  void _scheduleForegroundSync() {
    if (_foregroundOverlay == null ||
        widget.recordingController == null ||
        _foregroundSyncScheduled ||
        !mounted) {
      return;
    }
    _foregroundSyncScheduled = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _foregroundSyncScheduled = false;
      if (mounted) {
        _foregroundSyncVersion.value++;
      }
    });
  }

  @override
  void didUpdateWidget(covariant LiquidGlassInputField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onControllerChanged);
      widget.controller.addListener(_onControllerChanged);
      _lastRecordedText = widget.controller.text;
      _lastSelection = widget.controller.selection;
      _lastShowItalic = _computeShowItalic();
      _lastHasQuotes = _hasQuotes();
      final hasSpoilers = _hasSpoilers();
      if (hasSpoilers && !_spoilerController.isAnimating) {
        _ensureInputSpoilerParticles();
        _spoilerController.repeat();
      } else if (!hasSpoilers && _spoilerController.isAnimating) {
        _spoilerController.stop();
      }
      _lastHasSpoilers = hasSpoilers;
    }
    if (oldWidget.focusNode != widget.focusNode) {
      (oldWidget.focusNode ?? _internalFocusNode)
          .removeListener(_onFocusChanged);
      _effectiveFocusNode.addListener(_onFocusChanged);
    }
    if (oldWidget.isEmojiPanelOpen != widget.isEmojiPanelOpen) {
      if (!oldWidget.isEmojiPanelOpen &&
          widget.isEmojiPanelOpen &&
          _isMobilePlatform) {
        SystemChannels.textInput.invokeMethod('TextInput.hide');
      }
      _onFocusChanged();
    }
    _syncForegroundOverlay();
    _scheduleForegroundSync();
  }

  @override
  void dispose() {
    _releaseForwardedFlexPointer();
    _foregroundOverlay?.removeEntry(_foregroundOverlayToken);
    _foregroundOverlay = null;
    _registeredRecController = null;
    _foregroundSyncVersion.dispose();
    _italicBlinkResumeTimer?.cancel();
    widget.controller.removeListener(_onControllerChanged);
    _effectiveFocusNode.removeListener(_onFocusChanged);
    _internalFocusNode.dispose();
    _blinkController.dispose();
    _spoilerController.dispose();
    _mediaFlipController.dispose();
    _scrollController.dispose();
    EmojiUtils.isFontLoaded.removeListener(_handleFontLoaded);
    super.dispose();
  }

  Future<void> _loadMediaMode() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final mode = prefs.getString('chat_input_media_mode');
      if (mode == 'video' && mounted) {
        setState(() {
          _isVideoMode = true;
          _mediaFlipController.value = 1.0;
        });
        _scheduleForegroundSync();
      }
    } catch (_) {}
  }

  Future<void> _toggleMediaMode() async {
    HapticFeedback.selectionClick();
    setState(() {
      _isVideoMode = !_isVideoMode;
    });
    _scheduleForegroundSync();
    if (_isVideoMode) {
      _mediaFlipController.forward(from: 0.0);
    } else {
      _mediaFlipController.reverse(from: 1.0);
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
          'chat_input_media_mode', _isVideoMode ? 'video' : 'voice');
    } catch (_) {}
  }

  void _onControllerChanged() {
    final showItalic = _computeShowItalic();
    final textChanged = widget.controller.text != _lastRecordedText;
    final selectionChanged = widget.controller.selection != _lastSelection;

    if (showItalic) {
      if (textChanged || selectionChanged || !_lastShowItalic) {
        _restartItalicBlink(pauseFirst: true);
      } else if (!_blinkController.isAnimating &&
          (_italicBlinkResumeTimer == null ||
              !_italicBlinkResumeTimer!.isActive)) {
        _blinkController.repeat(reverse: true);
      }
    } else {
      _italicBlinkResumeTimer?.cancel();
      if (_blinkController.isAnimating) {
        _blinkController.stop();
      }
      _blinkController.value = 1.0;
    }

    final hasSpoilers = _hasSpoilers();
    if (hasSpoilers && !_spoilerController.isAnimating) {
      _ensureInputSpoilerParticles();
      _spoilerController.repeat();
    } else if (!hasSpoilers && _spoilerController.isAnimating) {
      _spoilerController.stop();
    }

    final hasQuotes = _hasQuotes();
    if (textChanged ||
        selectionChanged ||
        showItalic != _lastShowItalic ||
        hasSpoilers != _lastHasSpoilers ||
        hasQuotes != _lastHasQuotes) {
      _lastRecordedText = widget.controller.text;
      _lastSelection = widget.controller.selection;
      _lastShowItalic = showItalic;
      _lastHasSpoilers = hasSpoilers;
      _lastHasQuotes = hasQuotes;
      if (textChanged && widget.controller.text.isNotEmpty) {
        ChatSnowShelfScope.maybeOf(context)?.notifyWarmth(
          'chat_input_pill',
          amount: 0.18,
        );
      }
      if (mounted) setState(() {});
    }
  }

  void _onFocusChanged() {
    final showItalic = _computeShowItalic();
    if (showItalic) {
      _restartItalicBlink(pauseFirst: true);
    } else {
      _italicBlinkResumeTimer?.cancel();
      if (_blinkController.isAnimating) {
        _blinkController.stop();
      }
      _blinkController.value = 1.0;
    }
    _lastShowItalic = showItalic;
    if (mounted) setState(() {});
  }

  void _insertNewline() {
    final value = widget.controller.value;
    final selection = value.selection;
    final start =
        selection.isValid ? math.min(selection.start, selection.end) : value.text.length;
    final end =
        selection.isValid ? math.max(selection.start, selection.end) : value.text.length;
    final newText = value.text.replaceRange(start, end, '\n');
    widget.controller.value = TextEditingValue(
      text: newText,
      selection: TextSelection.collapsed(offset: start + 1),
    );
    widget.onChanged?.call(newText);
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }

    final hw = HardwareKeyboard.instance;
    final isShift = hw.isShiftPressed;
    final isCtrl = hw.isControlPressed || hw.isMetaPressed;
    final isAlt = hw.isAltPressed;
    final key = event.logicalKey;
    final physical = event.physicalKey;

    // 1. Enter / NumpadEnter: Send message vs Insert newline
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      final sendByEnter = SettingsService().sendByEnter;
      if (sendByEnter) {
        if (!isShift && !isCtrl && !isAlt) {
          if (event is KeyDownEvent &&
              !widget.isSending &&
              widget.slowmodeRemainingSeconds <= 0) {
            widget.onSend?.call();
          }
          return KeyEventResult.handled;
        }
        if ((isShift || isCtrl) && !isAlt) {
          _insertNewline();
          return KeyEventResult.handled;
        }
      } else {
        if (isCtrl && !isShift && !isAlt) {
          if (event is KeyDownEvent &&
              !widget.isSending &&
              widget.slowmodeRemainingSeconds <= 0) {
            widget.onSend?.call();
          }
          return KeyEventResult.handled;
        }
        if (!isCtrl && !isAlt) {
          _insertNewline();
          return KeyEventResult.handled;
        }
      }
    }

    // 2. ArrowUp in empty input field -> Edit last sent message
    if (key == LogicalKeyboardKey.arrowUp &&
        !isShift &&
        !isCtrl &&
        !isAlt &&
        event is KeyDownEvent) {
      if (widget.controller.text.isEmpty && widget.onEditLastMessage != null) {
        widget.onEditLastMessage!();
        return KeyEventResult.handled;
      }
    }

    // 3. Formatting shortcuts (Ctrl/Cmd + Key, works across Latin and Cyrillic layouts)
    if (isCtrl && !isAlt && event is KeyDownEvent) {
      if (!isShift) {
        if (key == LogicalKeyboardKey.keyB ||
            physical == PhysicalKeyboardKey.keyB) {
          TextFormattingUtils.applyFormatting(widget.controller, 'bold');
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.keyI ||
            physical == PhysicalKeyboardKey.keyI) {
          TextFormattingUtils.applyFormatting(widget.controller, 'italic');
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.keyU ||
            physical == PhysicalKeyboardKey.keyU) {
          TextFormattingUtils.applyFormatting(widget.controller, 'underline');
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.keyK ||
            physical == PhysicalKeyboardKey.keyK) {
          TextFormattingUtils.showLinkDialog(context, widget.controller);
          return KeyEventResult.handled;
        }
      } else {
        if (key == LogicalKeyboardKey.keyX ||
            physical == PhysicalKeyboardKey.keyX) {
          TextFormattingUtils.applyFormatting(
              widget.controller, 'strikethrough');
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.keyM ||
            physical == PhysicalKeyboardKey.keyM) {
          TextFormattingUtils.applyFormatting(widget.controller, 'code');
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.keyP ||
            physical == PhysicalKeyboardKey.keyP) {
          TextFormattingUtils.applyFormatting(widget.controller, 'spoiler');
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.period ||
            key == LogicalKeyboardKey.greater ||
            physical == PhysicalKeyboardKey.period) {
          TextFormattingUtils.applyFormatting(widget.controller, 'quote');
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.keyN ||
            physical == PhysicalKeyboardKey.keyN) {
          TextFormattingUtils.applyFormatting(widget.controller, 'clear');
          return KeyEventResult.handled;
        }
      }
    }

    return KeyEventResult.ignored;
  }

  void _handleFontLoaded() {
    if (mounted) {
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) {
      return _buildClassicInput(context);
    }
    return _buildGlassInput(context);
  }

  Widget _buildClassicInput(BuildContext context) {
    final theme = Theme.of(context);
    final themeExt = theme.extension<TheavThemeExtension>();
    final isDark = theme.brightness == Brightness.dark;
    final blurEnabled = BlurUtils.shouldBlurMaterialHud(context);
    final baseBg = themeExt?.palette.explicitChatInputBackground ??
        themeExt?.palette.surface ??
        (isDark ? const Color(0xFF1C1C1E) : Colors.white);
    final inputBg = BlurUtils.resolveMaterialHudColor(
      baseBg,
      isDark: isDark,
      blurEnabled: blurEnabled,
      darkAlpha: 0.56,
      lightAlpha: 0.68,
    );

    final Widget container = Container(
      decoration: BoxDecoration(
        color: inputBg,
        borderRadius: BorderRadius.circular(_kInputFillBorderRadius),
      ),
      foregroundDecoration: BoxDecoration(
        borderRadius: BorderRadius.circular(_kInputFillBorderRadius),
        border: Border.all(
          color: isDark ? Colors.white12 : Colors.black12,
          width: blurEnabled ? 0.6 : 0.5,
        ),
      ),
      child: _buildCapsuleBody(context),
    );

    final Widget shelf = ChatSnowShelf(
      shelfId: 'chat_input_pill',
      cornerRadius: _kInputFillBorderRadius,
      zIndex: 10,
      shakeOnPointerDown: false,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(_kInputFillBorderRadius),
        child: blurEnabled
            ? BackdropFilter.grouped(
                filter: BlurUtils.createMaterialHudBlur(sigma: 10.0),
                child: container,
              )
            : container,
      ),
    );

    return _buildPillWithRecordingStack(context, shelf);
  }

  Widget _buildGlassInput(BuildContext context) {
    final glassProvider = LiquidGlassProvider.maybeOf(context);
    if (glassProvider == null || !glassProvider.enabled) {
      return _buildClassicInput(context);
    }

    final style = glassProvider.createStyle(
      context: context,
      cornerRadius: _kInputFillBorderRadius,
      refractionIndex: 1.1,
      refractionWidth: 24,
      isLiteOverride: widget.isLite,
    );

    final bool disableAnim =
        MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final Widget shelf = ChatSnowShelf(
      shelfId: 'chat_input_pill',
      cornerRadius: _kInputFillBorderRadius,
      zIndex: 10,
      shakeOnPointerDown: false,
      child: LiquidGlassLens(
        style: style,
        flexController: disableAnim ? null : _capsuleFlexController,
        touch: disableAnim
            ? null
            : const LiquidGlassTouch.flexing(
                LiquidGlassFlex(
                  stretch: 4,
                  squeeze: 0.78,
                  lean: 0.16,
                  grip: 0.45,
                ),
              ),
        child: RepaintBoundary(
          child: _buildCapsuleBody(context),
        ),
      ),
    );

    return _buildPillWithRecordingStack(context, shelf);
  }

  double _resolveSingleLineBarHeight(BuildContext context) {
    final scaledLine =
        MediaQuery.textScalerOf(context).scale(_kInputFontSize) * 1.2;
    final boxHeight = math.max(_kActionButtonSize, scaledLine + 18.0);
    return math.max(kUnifiedRecordingBarMinHeight, boxHeight + 12.0);
  }

  Widget _buildCapsuleBody(BuildContext context) {
    final rec = widget.recordingController;
    if (rec == null) {
      return AnimatedSize(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        alignment: Alignment.bottomCenter,
        child: _buildInputRow(context),
      );
    }

    return ListenableBuilder(
      listenable: rec,
      builder: (context, _) {
        final theme = Theme.of(context);
        final themeExt = theme.extension<TheavThemeExtension>();
        final accentColor =
            themeExt?.palette.chatSendButton ?? theme.colorScheme.primary;
        final iconColor = themeExt?.palette.chatInputButtons ??
            theme.colorScheme.onSurface.withValues(alpha: 0.55);
        final textColor =
            themeExt?.palette.chatInputText ?? theme.colorScheme.onSurface;
        final bool isRecActive = rec.isActive;
        final bool reduced = MediaQuery.disableAnimationsOf(context);
        final double barHeight = _resolveSingleLineBarHeight(context);
        final double slotBottomOffset =
            isRecActive ? (barHeight - 50.0) / 2.0 : 0.0;

        return Stack(
          clipBehavior: Clip.none,
          children: [
            AnimatedCrossFade(
              duration: reduced
                  ? Duration.zero
                  : const Duration(milliseconds: 180),
              firstCurve: Curves.easeOutCubic,
              secondCurve: Curves.easeOutCubic,
              sizeCurve: Curves.easeOutCubic,
              alignment: Alignment.bottomCenter,
              crossFadeState: isRecActive
                  ? CrossFadeState.showSecond
                  : CrossFadeState.showFirst,
              firstChild: IgnorePointer(
                ignoring: isRecActive,
                child: ExcludeFocus(
                  excluding: isRecActive,
                  child: _buildInputRow(context),
                ),
              ),
              secondChild: isRecActive
                  ? ChatRecordingBarContent(
                      controller: rec,
                      accentColor: accentColor,
                      iconColor: iconColor,
                      textColor: textColor,
                      minHeight: barHeight,
                    )
                  : SizedBox(
                      width: double.infinity,
                      height: barHeight,
                    ),
            ),
            // Anchor lives INSIDE LiquidGlassLens so the foreground send/record
            // button inherits the capsule's exact flex deformation transform
            // (stretch, squeeze, lean) while remaining unclipped by ClipRRect.
            PositionedDirectional(
              key: const ValueKey<String>('input_unified_action_slot'),
              end: 0,
              bottom: slotBottomOffset,
              width: 50,
              height: 50,
              child: CompositedTransformTarget(
                link: _actionSlotLink,
                child: const SizedBox(width: 50, height: 50),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildRecordingActionCluster(
    BuildContext context, {
    required ChatMediaRecordingController rec,
  }) {
    final theme = Theme.of(context);
    final themeExt = theme.extension<TheavThemeExtension>();
    final rightButtonBg =
        themeExt?.palette.chatSendButton ?? theme.colorScheme.primary;
    final isDark = theme.brightness == Brightness.dark;
    final double barHeight = _resolveSingleLineBarHeight(context);

    final bool isHolding = rec.isHolding;
    final bool showVoiceRing = rec.isVoiceActive &&
        (rec.isHolding || (rec.isLocked && !rec.voiceRecorder.isPaused));
    final double lockDismissFactor =
        (1.0 - (rec.dragOffsetX.abs() / 60.0)).clamp(0.0, 1.0);
    final double lockLiftOffset = rec.dragOffsetY.clamp(-90.0, 0.0) * -0.5;
    final double lockSwipeProgress =
        (rec.dragOffsetY.abs() / ChatMediaRecordingController.kLockThreshold.abs())
            .clamp(0.0, 1.0);

    final double lockBaseGap = rec.isVoiceActive ? 30.0 : 16.0;

    return Stack(
      clipBehavior: Clip.none,
      alignment: Alignment.center,
      children: [
        if (rec.isVoiceActive)
          Positioned(
            key: const ValueKey<String>('input_voice_mono_ring_slot'),
            left: -71,
            top: -71,
            width: 192,
            height: 192,
            child: IgnorePointer(
              child: VoiceMonoRingView(
                amplitudeListenable: rec.voiceRecorder.currentAmplitudeListenable,
                accentColor: rightButtonBg,
                isDark: isDark,
                active: showVoiceRing,
                targetScale: rec.isLocked ? 0.56 : 1.0,
                size: 192.0,
                baseRadius: 46.0,
                maxRadius: 72.0,
              ),
            ),
          ),
        Positioned.fill(
          key: const ValueKey<String>('input_unified_action_button_fill'),
          child: OverflowBox(
            minWidth: 0,
            minHeight: 0,
            maxWidth: 96,
            maxHeight: 96,
            alignment: Alignment.center,
            child: _buildSendButton(
              rightButtonBg,
              recordingController: rec,
            ),
          ),
        ),
        PositionedDirectional(
          key: const ValueKey<String>('input_lock_pill_slot'),
          end: 5,
          bottom: (barHeight + 50.0) / 2.0 + lockBaseGap + lockLiftOffset,
          child: FloatingRecordLockPillAnimator(
            visible: rec.isActive && isHolding && lockDismissFactor > 0.02,
            isLockedExit: rec.isLocked,
            dismissFactor: lockDismissFactor,
            swipeProgress: lockSwipeProgress,
            glassEnabled: widget.enabled,
            isLite: widget.isLite,
          ),
        ),
      ],
    );
  }

  Widget _buildPillWithRecordingStack(BuildContext context, Widget capsule) {
    final rec = widget.recordingController;
    if (rec == null) {
      return Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: _kInputHorizontalPadding,
          vertical: _kInputVerticalPadding,
        ),
        child: capsule,
      );
    }

    final bool hasForegroundOverlay = _foregroundOverlay != null;

    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: _kInputHorizontalPadding,
        vertical: _kInputVerticalPadding,
      ),
      child: hasForegroundOverlay
          ? KeyedSubtree(
              key: const ValueKey<String>('input_capsule_slot'),
              child: capsule,
            )
          : Stack(
              clipBehavior: Clip.none,
              children: [
                KeyedSubtree(
                  key: const ValueKey<String>('input_capsule_slot'),
                  child: capsule,
                ),
                Positioned(
                  left: 0,
                  top: 0,
                  width: 50,
                  height: 50,
                  child: CompositedTransformFollower(
                    link: _actionSlotLink,
                    showWhenUnlinked: false,
                    targetAnchor: Alignment.topLeft,
                    followerAnchor: Alignment.topLeft,
                    child: ListenableBuilder(
                      listenable: rec,
                      builder: (followerContext, _) =>
                          _buildRecordingActionCluster(
                        followerContext,
                        rec: rec,
                      ),
                    ),
                  ),
                ),
              ],
            ),
    );
  }

  Widget _buildInputRow(BuildContext context) {
    final theme = Theme.of(context);
    final themeExt = theme.extension<TheavThemeExtension>();
    final rightButtonBg = themeExt?.palette.chatSendButton ?? theme.colorScheme.primary;
    final iconColor = themeExt?.palette.chatInputButtons ?? theme.colorScheme.onSurface.withValues(alpha: 0.5);
    final bool showLeadingIdentity =
        widget.leadingIdentityWidget != null && !widget.isEditing;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        AnimatedSize(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          alignment: Alignment.centerLeft,
          child: showLeadingIdentity
              ? Padding(
                  key: const ValueKey('input_pill_leading_identity'),
                  padding: const EdgeInsets.only(left: 6, top: 6, bottom: 6),
                  child: widget.leadingIdentityWidget!,
                )
              : const SizedBox.shrink(),
        ),
        Padding(
          padding: EdgeInsets.only(
            left: showLeadingIdentity ? 2 : 6,
            bottom: 6,
            top: 6,
          ),
          child: widget.onEmoji != null
              ? GestureDetector(
                  onTap: widget.onEmoji,
                  behavior: HitTestBehavior.opaque,
                  child: Container(
                    width: _kEmojiButtonSize,
                    height: _kEmojiButtonSize,
                    alignment: Alignment.center,
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 180),
                      switchInCurve: Curves.easeOutBack,
                      switchOutCurve: Curves.easeInCubic,
                      transitionBuilder: (child, animation) => ScaleTransition(
                        scale: Tween<double>(begin: 0.75, end: 1.0).animate(animation),
                        child: FadeTransition(opacity: animation, child: child),
                      ),
                      child: iconoir.Emoji(
                        key: ValueKey<bool>(widget.isEmojiPanelOpen),
                        width: _kEmojiIconSize,
                        height: _kEmojiIconSize,
                        color: widget.isEmojiPanelOpen ? rightButtonBg : iconColor,
                      ),
                    ),
                  ),
                )
              : const SizedBox.shrink(),
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          alignment: Alignment.centerLeft,
          child: (widget.botMenuWebAppLabel != null &&
                  widget.botMenuWebAppLabel!.isNotEmpty &&
                  widget.onOpenBotMenuWebApp != null)
              ? Padding(
                  padding: const EdgeInsets.only(left: 2, right: 4, bottom: 8, top: 8),
                  child: GestureDetector(
                    onTap: widget.onOpenBotMenuWebApp,
                    behavior: HitTestBehavior.opaque,
                    child: Container(
                      height: 30,
                      constraints: const BoxConstraints(maxWidth: 108),
                      padding: const EdgeInsets.symmetric(horizontal: 9),
                      decoration: BoxDecoration(
                        color: rightButtonBg,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const iconoir.AppWindow(
                            width: 14,
                            height: 14,
                            color: Colors.white,
                          ),
                          const SizedBox(width: 5),
                          Flexible(
                            child: Text(
                              widget.botMenuWebAppLabel!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                )
              : const SizedBox.shrink(),
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          alignment: Alignment.centerLeft,
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 200),
            switchInCurve: Curves.easeOutBack,
            switchOutCurve: Curves.easeInCubic,
            transitionBuilder: (child, animation) => ScaleTransition(
              scale: animation,
              child: FadeTransition(opacity: animation, child: child),
            ),
            child: widget.showBotCommandsButton
                ? Padding(
                    key: const ValueKey('bot_cmd_btn'),
                    padding: const EdgeInsets.only(left: 2, bottom: 8, top: 8),
                    child: GestureDetector(
                      onTap: widget.onToggleBotCommands,
                      behavior: HitTestBehavior.opaque,
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 200),
                        curve: Curves.easeOutCubic,
                        height: 30,
                        padding: const EdgeInsets.symmetric(horizontal: 9),
                        decoration: BoxDecoration(
                          color: widget.isBotCommandsOpen
                              ? rightButtonBg
                              : rightButtonBg.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        alignment: Alignment.center,
                        child: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 200),
                          switchInCurve: Curves.easeOutBack,
                          switchOutCurve: Curves.easeInCubic,
                          transitionBuilder: (child, animation) => RotationTransition(
                            turns: Tween<double>(begin: 0.85, end: 1.0).animate(animation),
                            child: ScaleTransition(
                              scale: Tween<double>(begin: 0.6, end: 1.0).animate(animation),
                              child: FadeTransition(opacity: animation, child: child),
                            ),
                          ),
                          child: widget.isBotCommandsOpen
                              ? const iconoir.Xmark(
                                  key: ValueKey('bot_cmd_close'),
                                  width: 16,
                                  height: 16,
                                  color: Colors.white,
                                )
                              : Text(
                                  '/',
                                  key: const ValueKey('bot_cmd_slash'),
                                  style: TextStyle(
                                    fontFamily: 'monospace',
                                    fontWeight: FontWeight.w800,
                                    fontSize: 16,
                                    color: rightButtonBg,
                                  ),
                                ),
                        ),
                      ),
                    ),
                  )
                : const SizedBox.shrink(key: ValueKey('bot_cmd_empty')),
          ),
        ),
        if (showLeadingIdentity ||
            widget.onEmoji != null ||
            widget.showBotCommandsButton ||
            (widget.botMenuWebAppLabel != null &&
                widget.botMenuWebAppLabel!.isNotEmpty))
          const SizedBox(width: 4),
        Expanded(
          child: _buildTextField(context),
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 200),
            switchInCurve: Curves.easeOutBack,
            switchOutCurve: Curves.easeInCubic,
            transitionBuilder: (child, animation) => ScaleTransition(
              scale: animation,
              child: FadeTransition(opacity: animation, child: child),
            ),
            child: widget.hasReplyKeyboard
                ? Padding(
                    key: const ValueKey('reply_kb_btn'),
                    padding: const EdgeInsets.only(left: 2, bottom: 6, top: 6),
                    child: GestureDetector(
                      onTap: widget.onToggleReplyKeyboard,
                      behavior: HitTestBehavior.opaque,
                      child: Container(
                        width: 34,
                        height: _kActionButtonSize,
                        alignment: Alignment.center,
                        child: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 180),
                          switchInCurve: Curves.easeOutBack,
                          switchOutCurve: Curves.easeInCubic,
                          transitionBuilder: (child, animation) => ScaleTransition(
                            scale: Tween<double>(begin: 0.8, end: 1.0).animate(animation),
                            child: FadeTransition(opacity: animation, child: child),
                          ),
                          child: iconoir.ViewGrid(
                            key: ValueKey<bool>(widget.isReplyKeyboardOpen),
                            width: 22,
                            height: 22,
                            color: widget.isReplyKeyboardOpen ? rightButtonBg : iconColor,
                          ),
                        ),
                      ),
                    ),
                  )
                : const SizedBox.shrink(key: ValueKey('reply_kb_empty')),
          ),
        ),
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: widget.controller,
          builder: (context, value, _) {
            final bool showSilentBell = widget.showSilentBroadcastToggle &&
                !widget.isEditing &&
                !widget.hasAttachments &&
                value.text.trim().isEmpty;
            final bool disableAnim =
                MediaQuery.maybeDisableAnimationsOf(context) ?? false;
            return AnimatedSize(
              duration: disableAnim
                  ? Duration.zero
                  : const Duration(milliseconds: 150),
              curve: Curves.easeOutCubic,
              child: AnimatedSwitcher(
                duration: disableAnim
                    ? Duration.zero
                    : const Duration(milliseconds: 150),
                switchInCurve: Curves.easeOutBack,
                switchOutCurve: Curves.easeInCubic,
                transitionBuilder: (child, animation) => ScaleTransition(
                  scale: animation,
                  child: child,
                ),
                child: showSilentBell
                    ? Padding(
                        key: const ValueKey('input_pill_silent_bell_slot'),
                        padding:
                            const EdgeInsets.only(left: 2, top: 6, bottom: 6),
                        child: Semantics(
                          button: true,
                          toggled: widget.isSilentBroadcast,
                          label: widget.isSilentBroadcast
                              ? 'Беззвучная публикация включена'
                              : 'Беззвучная публикация выключена',
                          child: Tooltip(
                            message: widget.isSilentBroadcast
                                ? 'Без звука'
                                : 'Со звуком',
                            child: GestureDetector(
                              key: const ValueKey(
                                'input_pill_silent_bell_button',
                              ),
                              behavior: HitTestBehavior.opaque,
                              onTap: () {
                                if (widget.onToggleSilentBroadcast != null) {
                                  HapticUtils.selection();
                                  widget.onToggleSilentBroadcast!();
                                }
                              },
                              child: SizedBox(
                                width: 36,
                                height: _kActionButtonSize,
                                child: Center(
                                  child: _CrossOutBellIcon(
                                    isSilent: widget.isSilentBroadcast,
                                    activeColor: rightButtonBg,
                                    inactiveColor: iconColor,
                                    size: 22.0,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      )
                    : const SizedBox.shrink(
                        key: ValueKey('input_pill_silent_bell_empty'),
                      ),
              ),
            );
          },
        ),
        if (widget.onAttach != null) const SizedBox(width: 2),
        Padding(
          padding: const EdgeInsets.only(bottom: 6, top: 6),
          child: widget.onAttach != null
              ? GestureDetector(
                  onTap: widget.onAttach,
                  behavior: HitTestBehavior.opaque,
                  child: Container(
                    width: _kActionButtonSize,
                    height: _kActionButtonSize,
                    alignment: Alignment.center,
                    child: widget.attachIconWidget ??
                        AnimatedSwitcher(
                          duration: const Duration(milliseconds: 200),
                          switchInCurve: Curves.easeOutBack,
                          switchOutCurve: Curves.easeInCubic,
                          transitionBuilder: (child, animation) => ScaleTransition(
                            scale: Tween<double>(begin: 0.7, end: 1.0).animate(animation),
                            child: FadeTransition(opacity: animation, child: child),
                          ),
                          child: widget.hasAttachments
                              ? iconoir.PlusCircle(
                                  key: const ValueKey('attach_plus'),
                                  width: _kActionIconSize,
                                  height: _kActionIconSize,
                                  color: rightButtonBg,
                                )
                              : (widget.attachIcon != Icons.attach_file
                                  ? Icon(
                                      widget.attachIcon,
                                      key: ValueKey(widget.attachIcon),
                                      size: _kActionIconSize,
                                      color: iconColor,
                                    )
                                  : iconoir.Attachment(
                                      key: const ValueKey('attach_clip'),
                                      width: _kActionIconSize,
                                      height: _kActionIconSize,
                                      color: iconColor,
                                    )),
                        ),
                  ),
                )
              : const SizedBox.shrink(),
        ),
        const SizedBox(width: 2),
        Padding(
          padding: const EdgeInsetsDirectional.only(end: 6, bottom: 6, top: 6),
          child: widget.recordingController != null
              ? const SizedBox(
                  width: _kActionButtonSize,
                  height: _kActionButtonSize,
                )
              : _buildSendButton(rightButtonBg),
        ),
      ],
    );
  }

  Widget _buildTextField(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final richCtrl = widget.controller is RichTextEditingController
        ? widget.controller as RichTextEditingController
        : null;
    final isItalic = richCtrl?.isCursorItalic ?? false;
    final isFocused = _effectiveFocusNode.hasFocus || widget.isEmojiPanelOpen;
    final hasCollapsedSelection = widget.controller.selection.isValid &&
        widget.controller.selection.isCollapsed;
    final showItalicCursor = isItalic && isFocused && hasCollapsedSelection;
    final hasSpoilers = richCtrl?.spans.any((s) => s.type == 'spoiler') ?? false;
    final spoilerColor = isDark ? Colors.white70 : Colors.black87;

    final themeExt = theme.extension<TheavThemeExtension>();
    final cursorColor = themeExt?.palette.primary ?? theme.colorScheme.primary;
    final selectionHandleColor = themeExt?.palette.primary ?? theme.colorScheme.primary;
    final selectionColor = (themeExt?.palette.primary ?? theme.colorScheme.primary).withValues(alpha: 0.28);

    final textSelectionTheme = theme.textSelectionTheme.copyWith(
      cursorColor: cursorColor,
      selectionHandleColor: selectionHandleColor,
      selectionColor: selectionColor,
    );

    final profileTheme = context.watch<ProfileThemeProvider?>();
    final userPreset = profileTheme?.currentNameColorPreset;
    final inputSurface = themeExt?.palette.chatInputBackground ??
        (isDark ? const Color(0xFF1C1F26) : Colors.white);
    final bool inputIsDark = inputSurface.computeLuminance() < 0.42;
    final quoteCardColor =
        userPreset?.getReplyCardBackgroundColor(isDark: inputIsDark) ??
            (inputIsDark ? const Color(0x22FFFFFF) : const Color(0x15000000));
    final quoteAccentColor = userPreset != null
        ? NameColorPreset.resolveReadableAccentColor(
            userPreset.resolveEffectiveCardSurface(
              isDark: inputIsDark,
              bubbleSurface: inputSurface,
            ),
            userPreset.primaryColor,
          )
        : _kMintAccent;

    return Theme(
      data: theme.copyWith(
        visualDensity: VisualDensity.standard,
        textSelectionTheme: textSelectionTheme,
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            minHeight: _kActionButtonSize,
            maxHeight: _kInputMaxHeight,
          ),
          child: Scrollbar(
            controller: _scrollController,
            child: ValueListenableBuilder<bool>(
              valueListenable: EmojiUtils.isFontLoaded,
              builder: (context, isLoaded, child) {
                final hasQuotes = _hasQuotes();
                return CustomPaint(
                  painter: hasQuotes && richCtrl != null
                      ? InputQuotePainter(
                          fieldKey: _fieldKey,
                          controller: richCtrl,
                          accentColor: quoteAccentColor,
                          cardColor: quoteCardColor,
                          repaint: Listenable.merge([richCtrl, _scrollController]),
                        )
                      : null,
                  foregroundPainter: hasSpoilers && richCtrl != null
                      ? InputSpoilerOverlayPainter(
                          fieldKey: _fieldKey,
                          controller: richCtrl,
                          color: spoilerColor,
                          particles: _spoilerParticles,
                          repaint: Listenable.merge([_spoilerController, _scrollController]),
                        )
                      : null,
                  child: CustomPaint(
                    foregroundPainter: showItalicCursor
                        ? ItalicCaretPainter(
                            fieldKey: _fieldKey,
                            controller: widget.controller,
                            color: cursorColor,
                            repaint: Listenable.merge([
                              _blinkController,
                              _scrollController,
                              widget.controller,
                            ]),
                            opacityAnimation: _blinkController,
                          )
                        : null,
                    child: Focus(
                      canRequestFocus: false,
                      skipTraversal: true,
                      onKeyEvent: _handleKeyEvent,
                      child: TextField(
                        key: _fieldKey,
                        controller: widget.controller,
                        focusNode: _effectiveFocusNode,
                        scrollController: _scrollController,
                        selectionControls: theavTextSelectionControls,
                        readOnly: widget.isEmojiPanelOpen && _isMobilePlatform,
                        showCursor: isFocused,
                        cursorColor:
                            showItalicCursor ? Colors.transparent : cursorColor,
                        cursorWidth: 2.0,
                        cursorRadius: const Radius.circular(1.0),
                        cursorOpacityAnimates: true,
                        textCapitalization: TextCapitalization.sentences,
                        maxLines: null,
                        keyboardType: widget.isEmojiPanelOpen && _isMobilePlatform
                            ? TextInputType.none
                            : TextInputType.multiline,
                        strutStyle: const StrutStyle(
                          fontSize: _kInputFontSize,
                          height: 1.2,
                          forceStrutHeight: true,
                        ),
                        onTap: () {
                          if (widget.isEmojiPanelOpen) {
                            widget.onTapInputWhenEmojiOpen?.call();
                          }
                        },
                        contextMenuBuilder: (context, editableTextState) {
                          if (!editableTextState
                              .textEditingValue.selection.isCollapsed) {
                            return ScrollableTextSelectionToolbar(
                              anchors: editableTextState.contextMenuAnchors,
                              buttonItems:
                                  editableTextState.contextMenuButtonItems,
                              controller: widget.controller,
                              onHideToolbar: editableTextState.hideToolbar,
                            );
                          }

                          return AdaptiveTextSelectionToolbar.buttonItems(
                            anchors: editableTextState.contextMenuAnchors,
                            buttonItems:
                                editableTextState.contextMenuButtonItems,
                          );
                        },
                        decoration: InputDecoration(
                          hintText: widget.hintText,
                          hintMaxLines: 1,
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          errorBorder: InputBorder.none,
                          disabledBorder: InputBorder.none,
                          focusedErrorBorder: InputBorder.none,
                          filled: false,
                          fillColor: Colors.transparent,
                          hoverColor: Colors.transparent,
                          focusColor: Colors.transparent,
                          isCollapsed: true,
                          contentPadding: const EdgeInsets.only(
                            left: 4,
                            right: 4,
                            top: 8,
                            bottom: 10,
                          ),
                          hintStyle: TextStyle(
                            color: theme.colorScheme.onSurface
                                .withValues(alpha: 0.4),
                            fontSize: _kInputFontSize,
                            height: 1.2,
                          ),
                        ),
                        style: TextStyle(
                          color: themeExt?.palette.chatInputText ??
                              theme.colorScheme.onSurface,
                          fontSize: _kInputFontSize,
                          height: 1.2,
                        ),
                        onChanged: (text) {
                          widget.onChanged?.call(text);
                        },
                        textAlignVertical: TextAlignVertical.center,
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSendButton(
    Color rightButtonBg, {
    ChatMediaRecordingController? recordingController,
  }) {
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: widget.controller,
      builder: (context, value, child) {
        final rec = recordingController;
        final isRecActive = rec != null && rec.isActive;
        final isRecSending = isRecActive && rec.isSending;
        final isRecCancelling = isRecActive && rec.isCancelling;
        final isSlowmodeLocked = widget.slowmodeRemainingSeconds > 0;
        final canSend = value.text.trim().isNotEmpty ||
            widget.hasAttachments ||
            widget.allowEmptySend;
        final bool isPressedIdle =
            rec != null && !isRecActive && !canSend && rec.isPressingRecord;

        final color = (widget.isSending ||
                isRecCancelling ||
                (!isRecActive && isSlowmodeLocked))
            ? Colors.grey
            : rightButtonBg;

        final bool isEnlargedHold = isRecActive && rec.isHolding;
        final double buttonDiameter;
        if (isEnlargedHold) {
          buttonDiameter = rec.isVoiceActive ? 80.0 : 56.0;
        } else if (isRecActive) {
          buttonDiameter = 40.0;
        } else {
          buttonDiameter = _kActionButtonSize;
        }

        final bool reducedMotion = MediaQuery.disableAnimationsOf(context);

        final BoxBorder? buttonBorder =
            (isEnlargedHold && rec.isVideoActive)
                ? Border.all(
                    color: Colors.white.withValues(alpha: 0.45),
                    width: 2.0,
                  )
                : null;

        final Widget activeIcon;
        if (widget.isSending || isRecSending) {
          activeIcon = const SizedBox(
            key: ValueKey('sending'),
            width: 20,
            height: 20,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: Colors.white,
            ),
          );
        } else if (isRecCancelling) {
          activeIcon = const iconoir.Trash(
            key: ValueKey('rec_cancelling'),
            width: 20,
            height: 20,
            color: Colors.white,
          );
        } else if (isRecActive && (rec.isLocked || rec.isPreview)) {
          activeIcon = const iconoir.SendSolid(
            key: ValueKey('rec_send'),
            width: 20,
            height: 20,
            color: Colors.white,
          );
        } else if (isRecActive && rec.isHolding && rec.isVideoActive) {
          activeIcon = const iconoir.VideoCamera(
            key: ValueKey('rec_hold_video'),
            width: 24,
            height: 24,
            color: Colors.white,
          );
        } else if (isRecActive && rec.isHolding && rec.isVoiceActive) {
          activeIcon = const iconoir.MicrophoneSolid(
            key: ValueKey('rec_hold_voice'),
            width: 30,
            height: 30,
            color: Colors.white,
          );
        } else if (isSlowmodeLocked) {
          activeIcon = Text(
            '${widget.slowmodeRemainingSeconds}s',
            key: const ValueKey('slowmode'),
            style: const TextStyle(
              color: Colors.white,
              fontSize: 11,
              fontWeight: FontWeight.w700,
            ),
          );
        } else if (canSend) {
          activeIcon = const iconoir.SendDiagonalSolid(
            key: ValueKey('send'),
            width: 22,
            height: 22,
            color: Colors.white,
          );
        } else {
          activeIcon = KeyedSubtree(
            key: const ValueKey('media_record'),
            child: AnimatedBuilder(
              animation: _mediaFlipController,
              builder: (context, child) {
                final angle = _mediaFlipController.value * math.pi;
                final isVideo = _mediaFlipController.value >= 0.5;
                return Transform(
                  alignment: Alignment.center,
                  transform: Matrix4.identity()
                    ..setEntry(3, 2, 0.002)
                    ..rotateY(angle + (isVideo ? math.pi : 0)),
                  child: isVideo
                      ? const iconoir.VideoCamera(
                          width: 22,
                          height: 22,
                          color: Colors.white,
                        )
                      : const iconoir.MicrophoneSolid(
                          width: 22,
                          height: 22,
                          color: Colors.white,
                        ),
                );
              },
            ),
          );
        }

        final Widget actionGesture = TextFieldTapRegion(
          child: GestureDetector(
            key: const ValueKey<String>('input_unified_action_button'),
            behavior: HitTestBehavior.opaque,
            onTapDown: (_) {
              if (rec != null &&
                  !isRecActive &&
                  !canSend &&
                  !widget.isSending &&
                  !isSlowmodeLocked) {
                rec.setPressingRecord(true);
              }
            },
            onTapUp: (_) => rec?.setPressingRecord(false),
            onTapCancel: () => rec?.setPressingRecord(false),
            onTap: () {
              rec?.setPressingRecord(false);
              if (isRecActive) {
                if (rec.isLocked || rec.isPreview) {
                  rec.send();
                }
                return;
              }
              if (widget.isSending || isSlowmodeLocked) return;
              if (canSend) {
                widget.onSend?.call();
              } else {
                _toggleMediaMode();
              }
            },
            onLongPressStart: (details) {
              rec?.setPressingRecord(false);
              _releaseForwardedFlexPointer();
              if (isRecActive || widget.isSending) return;
              if (canSend) {
                if (widget.onSendLongPress != null) {
                  HapticUtils.impact();
                  widget.onSendLongPress!();
                }
                return;
              }
              if (isSlowmodeLocked) return;
              if (_isVideoMode) {
                widget.onStartVideoRecord?.call();
              } else {
                widget.onStartVoiceRecord?.call();
                widget.onVoice?.call();
              }
            },
            onLongPressMoveUpdate: (details) {
              if (widget.isSending) return;
              if (isRecActive) {
                if (rec.isVideoActive) {
                  if (widget.onVideoRecordMove != null) {
                    widget.onVideoRecordMove!.call(details.offsetFromOrigin);
                  } else {
                    rec.updateDragOffset(details.offsetFromOrigin);
                  }
                } else if (rec.isVoiceActive) {
                  if (widget.onVoiceRecordMove != null) {
                    widget.onVoiceRecordMove!.call(details.offsetFromOrigin);
                  } else {
                    rec.updateDragOffset(details.offsetFromOrigin);
                  }
                }
                return;
              }
              if (canSend || isSlowmodeLocked) return;
              if (_isVideoMode) {
                widget.onVideoRecordMove?.call(details.offsetFromOrigin);
              } else {
                widget.onVoiceRecordMove?.call(details.offsetFromOrigin);
              }
            },
            onLongPressEnd: (details) {
              rec?.setPressingRecord(false);
              if (widget.isSending) return;
              if (isRecActive) {
                if (rec.isVideoActive) {
                  if (widget.onVideoRecordEnd != null) {
                    widget.onVideoRecordEnd!.call();
                  } else {
                    rec.handlePointerUp();
                  }
                } else if (rec.isVoiceActive) {
                  if (widget.onVoiceRecordEnd != null) {
                    widget.onVoiceRecordEnd!.call();
                  } else {
                    rec.handlePointerUp();
                  }
                }
                return;
              }
              if (canSend || isSlowmodeLocked) return;
              if (_isVideoMode) {
                widget.onVideoRecordEnd?.call();
              } else {
                widget.onVoiceRecordEnd?.call();
              }
            },
            onLongPressCancel: () {
              rec?.setPressingRecord(false);
              if (widget.isSending) return;
              if (isRecActive) {
                if (rec.isLocked || rec.isPreview) return;
                if (rec.isVideoActive) {
                  if (widget.onVideoRecordCancel != null) {
                    widget.onVideoRecordCancel!.call();
                  } else {
                    rec.cancel();
                  }
                } else if (rec.isVoiceActive) {
                  if (widget.onVoiceRecordCancel != null) {
                    widget.onVoiceRecordCancel!.call();
                  } else {
                    rec.cancel();
                  }
                }
                return;
              }
              if (canSend || isSlowmodeLocked) return;
              if (_isVideoMode) {
                widget.onVideoRecordCancel?.call();
              } else {
                widget.onVoiceRecordCancel?.call();
              }
            },
            child: AnimatedScale(
              scale: isPressedIdle ? 0.92 : 1.0,
              duration: reducedMotion
                  ? Duration.zero
                  : const Duration(milliseconds: 90),
              curve: Curves.easeOutCubic,
              child: AnimatedContainer(
                duration: reducedMotion
                    ? Duration.zero
                    : Duration(milliseconds: isEnlargedHold ? 220 : 180),
                curve: isEnlargedHold
                    ? Curves.easeOutBack
                    : Curves.easeOutCubic,
                width: buttonDiameter,
                height: buttonDiameter,
                decoration: BoxDecoration(
                  color: color,
                  shape: BoxShape.circle,
                  border: buttonBorder,
                  boxShadow: isEnlargedHold
                      ? [
                          BoxShadow(
                            color: color.withValues(alpha: 0.36),
                            blurRadius: rec.isVoiceActive ? 22 : 16,
                            spreadRadius: rec.isVoiceActive ? 2 : 1,
                          ),
                        ]
                      : null,
                ),
                alignment: Alignment.center,
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 180),
                  switchInCurve: Curves.easeOutBack,
                  switchOutCurve: Curves.easeInCubic,
                  transitionBuilder: (child, animation) => ScaleTransition(
                    scale: Tween<double>(begin: 0.4, end: 1.0).animate(animation),
                    child: FadeTransition(
                      opacity: animation,
                      child: child,
                    ),
                  ),
                  child: activeIcon,
                ),
              ),
            ),
          ),
        );

        if (rec == null) {
          return actionGesture;
        }

        // Forward pointer events into the capsule's LiquidGlassFlexController so
        // touching the Send/Mic button flexes the glass capsule just like any
        // interior control, while releasing flex the moment Hold starts.
        return Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: (event) {
            if (!rec.isHolding) {
              _forwardedFlexPointer = event.pointer;
              _capsuleFlexController.handleGlobalPointerDown(
                event.position,
                pointer: event.pointer,
              );
            }
          },
          onPointerMove: (event) {
            if (_forwardedFlexPointer == event.pointer) {
              if (rec.isHolding) {
                _releaseForwardedFlexPointer();
              } else {
                _capsuleFlexController.handlePointerMove(
                  event.delta,
                  pointer: event.pointer,
                );
              }
            }
          },
          onPointerUp: (event) {
            if (_forwardedFlexPointer == event.pointer) {
              _releaseForwardedFlexPointer();
            }
          },
          onPointerCancel: (event) {
            if (_forwardedFlexPointer == event.pointer) {
              _releaseForwardedFlexPointer();
            }
          },
          child: actionGesture,
        );
      },
    );
  }
}

/// Custom painter that draws a tilted (italic) caret matching the font slant.
class ItalicCaretPainter extends CustomPainter {
  final GlobalKey fieldKey;
  final TextEditingController controller;
  final Color color;
  final Animation<double> opacityAnimation;

  ItalicCaretPainter({
    required this.fieldKey,
    required this.controller,
    required this.color,
    required Listenable repaint,
    required this.opacityAnimation,
  }) : super(repaint: repaint);

  static RenderEditable? _findRenderEditable(RenderObject? root) {
    if (root == null) return null;
    if (root is RenderEditable) return root;
    RenderEditable? found;
    root.visitChildren((child) {
      if (found != null) return;
      found = _findRenderEditable(child);
    });
    return found;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final opacity = opacityAnimation.value;
    if (opacity <= 0.05) return;

    final renderBox = fieldKey.currentContext?.findRenderObject() as RenderBox?;
    if (renderBox == null || !renderBox.hasSize) return;

    final renderEditable = _findRenderEditable(renderBox);
    if (renderEditable == null) return;

    final sel = controller.selection;
    if (!sel.isValid || !sel.isCollapsed) return;

    final rawRect = renderEditable.getLocalRectForCaret(TextPosition(offset: sel.baseOffset));
    final globalTopLeft = renderEditable.localToGlobal(rawRect.topLeft);
    final localTopLeft = renderBox.globalToLocal(globalTopLeft);
    final caretRect = Rect.fromLTWH(
      localTopLeft.dx,
      localTopLeft.dy,
      math.max(rawRect.width, 2.0),
      rawRect.height,
    );

    final height = caretRect.height;
    final tilt = height * 0.23; // ~13 degrees forward tilt
    const width = 2.0;

    final path = Path()
      ..moveTo(caretRect.left + tilt, caretRect.top)
      ..lineTo(caretRect.left + tilt + width, caretRect.top)
      ..lineTo(caretRect.left + width, caretRect.bottom)
      ..lineTo(caretRect.left, caretRect.bottom)
      ..close();

    final paint = Paint()
      ..color = color.withValues(alpha: opacity)
      ..style = PaintingStyle.fill;

    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant ItalicCaretPainter oldDelegate) {
    return oldDelegate.color != color;
  }
}

/// Custom painter that renders a blockquote background, left accent strip,
/// and upper-right quote icon directly inside the TextField in-place.
class InputQuotePainter extends CustomPainter {
  final GlobalKey fieldKey;
  final RichTextEditingController controller;
  final Color accentColor;
  final Color cardColor;

  InputQuotePainter({
    required this.fieldKey,
    required this.controller,
    required this.accentColor,
    required this.cardColor,
    required Listenable repaint,
  }) : super(repaint: repaint);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;

    final renderBox = fieldKey.currentContext?.findRenderObject() as RenderBox?;
    if (renderBox == null || !renderBox.hasSize) return;

    final renderEditable = ItalicCaretPainter._findRenderEditable(renderBox);
    if (renderEditable == null) return;

    final text = controller.text;
    final quoteSpans = controller.spans
        .where((s) => s.type == 'blockquote' || s.type == 'quote' || s.type == 'collapse')
        .toList();
    if (quoteSpans.isEmpty) return;

    final editableTopLeft = renderBox.globalToLocal(renderEditable.localToGlobal(Offset.zero));
    final editableBottomRight = renderBox.globalToLocal(
      renderEditable.localToGlobal(Offset(renderEditable.size.width, renderEditable.size.height)),
    );

    canvas.save();
    canvas.clipRect(
      Rect.fromLTRB(
        0.0,
        math.max(0.0, editableTopLeft.dy - 3.0),
        size.width,
        math.min(size.height, editableBottomRight.dy + 3.0),
      ),
    );

    for (final span in quoteSpans) {
      final start = span.start.clamp(0, text.length);
      final end = span.end.clamp(start, text.length);
      if (start >= end) continue;

      final boxes = renderEditable.getBoxesForSelection(
        TextSelection(baseOffset: start, extentOffset: end),
      );
      if (boxes.isEmpty) continue;

      double minTop = double.infinity;
      double maxBottom = -double.infinity;
      double minLeft = double.infinity;
      double maxRight = -double.infinity;

      for (final box in boxes) {
        final rawRect = box.toRect();
        final globalTopLeft = renderEditable.localToGlobal(rawRect.topLeft);
        final localTopLeft = renderBox.globalToLocal(globalTopLeft);
        if (localTopLeft.dy < minTop) minTop = localTopLeft.dy;
        if (localTopLeft.dy + rawRect.height > maxBottom) {
          maxBottom = localTopLeft.dy + rawRect.height;
        }
        if (localTopLeft.dx < minLeft) minLeft = localTopLeft.dx;
        if (localTopLeft.dx + rawRect.width > maxRight) {
          maxRight = localTopLeft.dx + rawRect.width;
        }
      }

      if (minTop >= maxBottom) continue;

      final isMidLineStart = start > 0 && text[start - 1] != '\n';
      final isMidLineEnd = end < text.length && text[end] != '\n';
      final isSingleLineMidQuote = (isMidLineStart || isMidLineEnd) &&
          !EntityParser.safeSubstring(text, start, end).contains('\n');

      final double rectLeft = isSingleLineMidQuote && isMidLineStart
          ? (minLeft - 10.0).clamp(2.0, math.max(2.0, size.width - 28.0))
          : 2.0;
      final double rectRight = isSingleLineMidQuote && isMidLineEnd
          ? (maxRight + 22.0).clamp(math.min(rectLeft + 26.0, size.width - 2.0), size.width - 2.0)
          : size.width - 2.0;

      final quoteRect = Rect.fromLTRB(rectLeft, minTop - 2.0, rectRight, maxBottom + 2.0);
      final bgRRect = RRect.fromRectAndRadius(quoteRect, const Radius.circular(6.0));

      // 1. Draw card background
      canvas.drawRRect(bgRRect, Paint()..color = cardColor);

      // 2. Draw left vertical strip
      final stripRRect = RRect.fromRectAndRadius(
        Rect.fromLTWH(quoteRect.left + 4.0, quoteRect.top + 2.0, 3.5, quoteRect.height - 4.0),
        const Radius.circular(2.0),
      );
      canvas.drawRRect(stripRRect, Paint()..color = accentColor);

      // 3. Draw quote-solid icon in upper-right corner (and chevron if collapsible)
      final quotePath = Path();
      // Left quotation mark
      quotePath.moveTo(9.21, 12.75);
      quotePath.cubicTo(9.13, 13.52, 8.91, 14.14, 8.51, 14.69);
      quotePath.cubicTo(7.99, 15.42, 7.12, 16.10, 5.66, 16.83);
      quotePath.cubicTo(5.29, 17.01, 5.14, 17.46, 5.33, 17.84);
      quotePath.cubicTo(5.51, 18.21, 5.96, 18.36, 6.34, 18.17);
      quotePath.cubicTo(7.88, 17.40, 9.01, 16.58, 9.74, 15.56);
      quotePath.cubicTo(10.48, 14.52, 10.75, 13.36, 10.75, 12.0);
      quotePath.lineTo(10.75, 7.5);
      quotePath.cubicTo(10.75, 6.53, 9.97, 5.75, 9.0, 5.75);
      quotePath.lineTo(5.0, 5.75);
      quotePath.cubicTo(4.03, 5.75, 3.25, 6.53, 3.25, 7.5);
      quotePath.lineTo(3.25, 11.0);
      quotePath.cubicTo(3.25, 11.97, 4.03, 12.75, 5.0, 12.75);
      quotePath.close();

      // Right quotation mark
      quotePath.moveTo(19.21, 12.75);
      quotePath.cubicTo(19.13, 13.52, 18.91, 14.14, 18.51, 14.69);
      quotePath.cubicTo(17.99, 15.42, 17.12, 16.10, 15.66, 16.83);
      quotePath.cubicTo(15.29, 17.01, 15.14, 17.46, 15.33, 17.84);
      quotePath.cubicTo(15.51, 18.21, 15.96, 18.36, 16.34, 18.17);
      quotePath.cubicTo(17.88, 17.40, 19.01, 16.58, 19.74, 15.56);
      quotePath.cubicTo(20.48, 14.52, 20.75, 13.36, 20.75, 12.0);
      quotePath.lineTo(20.75, 7.5);
      quotePath.cubicTo(20.75, 6.53, 19.97, 5.75, 19.0, 5.75);
      quotePath.lineTo(15.0, 5.75);
      quotePath.cubicTo(14.03, 5.75, 13.25, 6.53, 13.25, 7.5);
      quotePath.lineTo(13.25, 11.0);
      quotePath.cubicTo(13.25, 11.97, 14.03, 12.75, 15.0, 12.75);
      quotePath.close();

      final isCollapsible = span.type == 'collapse';
      final quoteIconRightOffset = isCollapsible ? 32.0 : 22.0;

      canvas.save();
      canvas.translate(quoteRect.right - quoteIconRightOffset, quoteRect.top + 4.0);
      canvas.scale(14.0 / 24.0);
      canvas.drawPath(
        quotePath,
        Paint()
          ..color = accentColor.withValues(alpha: 0.40)
          ..style = PaintingStyle.fill,
      );
      canvas.restore();

      if (isCollapsible) {
        final chevronPaint = Paint()
          ..color = accentColor.withValues(alpha: 0.65)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round;
        final cx = quoteRect.right - 12.0;
        final cy = quoteRect.top + 11.0;
        final chevronPath = Path()
          ..moveTo(cx - 3.5, cy - 1.5)
          ..lineTo(cx, cy + 2.0)
          ..lineTo(cx + 3.5, cy - 1.5);
        canvas.drawPath(chevronPath, chevronPaint);
      }
    }

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant InputQuotePainter oldDelegate) {
    return oldDelegate.controller.text != controller.text ||
        oldDelegate.controller.spans != controller.spans ||
        oldDelegate.accentColor != accentColor ||
        oldDelegate.cardColor != cardColor;
  }
}

/// Custom painter that overlays shimmering spoiler particles over spoiler text spans
/// in the input field, exactly smoothly.
class InputSpoilerOverlayPainter extends CustomPainter {
  final GlobalKey fieldKey;
  final RichTextEditingController controller;
  final Color color;
  final List<SpoilerParticle> particles;

  static final List<List<SpoilerParticle>> _rectParticles = [];

  InputSpoilerOverlayPainter({
    required this.fieldKey,
    required this.controller,
    required this.color,
    required this.particles,
    required Listenable repaint,
  }) : super(repaint: repaint);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;

    final renderBox = fieldKey.currentContext?.findRenderObject() as RenderBox?;
    if (renderBox == null || !renderBox.hasSize) return;

    final renderEditable = ItalicCaretPainter._findRenderEditable(renderBox);
    if (renderEditable == null) return;

    final text = controller.text;
    final spoilerSpans = controller.spans.where((s) => s.type == 'spoiler').toList();
    if (spoilerSpans.isEmpty) return;

    final rects = <Rect>[];
    for (final span in spoilerSpans) {
      final start = span.start.clamp(0, text.length);
      final end = span.end.clamp(start, text.length);
      if (start >= end) continue;

      final boxes = renderEditable.getBoxesForSelection(
        TextSelection(baseOffset: start, extentOffset: end),
      );

      final spanRects = <Rect>[];
      for (final box in boxes) {
        final rawRect = box.toRect();
        final globalTopLeft = renderEditable.localToGlobal(rawRect.topLeft);
        final localTopLeft = renderBox.globalToLocal(globalTopLeft);
        final rect = Rect.fromLTWH(
          localTopLeft.dx,
          localTopLeft.dy,
          rawRect.width,
          rawRect.height,
        );
        if (rect.width > 0 && rect.height > 0) {
          spanRects.add(rect);
        }
      }
      rects.addAll(
        TheavSpoilerPainterUtils.normalizeAndMergeLineRects(spanRects),
      );
    }

    if (rects.isEmpty) return;

    canvas.save();
    canvas.clipRect(Offset.zero & size);

    TheavSpoilerPainterUtils.syncParticlesForRects(
      rects,
      _rectParticles,
      isMedia: false,
    );

    TheavSpoilerPainterUtils.paintSpoilerRects(
      canvas: canvas,
      rects: rects,
      rectParticles: _rectParticles,
      color: color,
      isMedia: false,
      revealProgress: 0.0,
    );

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant InputSpoilerOverlayPainter oldDelegate) {
    return oldDelegate.color != color || oldDelegate.controller != controller;
  }
}

/// Кастомные маркеры выделения текста в фирменном стиле.
/// Имеют размер 26px и увеличенную область нажатия, что обеспечивает
/// комфортное и точное перетаскивание на сенсорных экранах.
class TheavTextSelectionControls extends MaterialTextSelectionControls
    with TextSelectionHandleControls {
  TheavTextSelectionControls();

  static const double _kHandleSize = 26.0;

  @override
  Size getHandleSize(double textLineHeight) => const Size(_kHandleSize, _kHandleSize);

  @override
  Offset getHandleAnchor(TextSelectionHandleType type, double textLineHeight) {
    return switch (type) {
      TextSelectionHandleType.collapsed => const Offset(_kHandleSize / 2, -4),
      TextSelectionHandleType.left => const Offset(_kHandleSize, 0),
      TextSelectionHandleType.right => Offset.zero,
    };
  }

  @override
  Widget buildHandle(
    BuildContext context,
    TextSelectionHandleType type,
    double textHeight, [
    VoidCallback? onTap,
  ]) {
    final ThemeData theme = Theme.of(context);
    final Color handleColor =
        TextSelectionTheme.of(context).selectionHandleColor ?? theme.colorScheme.primary;
    final Widget handle = SizedBox(
      width: _kHandleSize,
      height: _kHandleSize,
      child: CustomPaint(
        painter: _TheavSelectionHandlePainter(color: handleColor),
        child: GestureDetector(onTap: onTap, behavior: HitTestBehavior.translucent),
      ),
    );

    return switch (type) {
      TextSelectionHandleType.left => Transform.rotate(
        angle: math.pi / 2.0,
        child: handle,
      ),
      TextSelectionHandleType.right => handle,
      TextSelectionHandleType.collapsed => Transform.rotate(
        angle: math.pi / 4.0,
        child: handle,
      ),
    };
  }
}

class _TheavSelectionHandlePainter extends CustomPainter {
  final Color color;
  _TheavSelectionHandlePainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    final double radius = size.width / 2.0;
    final circle = Rect.fromCircle(center: Offset(radius, radius), radius: radius);
    final point = Rect.fromLTWH(0.0, 0.0, radius, radius);
    final path = Path()
      ..addOval(circle)
      ..addRect(point);
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(_TheavSelectionHandlePainter oldPainter) {
    return color != oldPainter.color;
  }
}

final TextSelectionControls theavTextSelectionControls = TheavTextSelectionControls();

/// Theaver floating text selection toolbar with compact horizontal pill and expanded vertical menu.
class TheavTextSelectionToolbar extends StatefulWidget {
  final TextSelectionToolbarAnchors anchors;
  final List<ContextMenuButtonItem> buttonItems;
  final TextEditingController controller;
  final VoidCallback onHideToolbar;

  const TheavTextSelectionToolbar({
    Key? key,
    required this.anchors,
    required this.buttonItems,
    required this.controller,
    required this.onHideToolbar,
  }) : super(key: key);

  @override
  State<TheavTextSelectionToolbar> createState() =>
      _TheavTextSelectionToolbarState();
}

class _TheavTextSelectionToolbarState
    extends State<TheavTextSelectionToolbar> {
  static bool _persistedExpanded = false;
  static int _lastSelectionStart = -1;
  static int _lastSelectionEnd = -1;

  bool _isExpanded = false;

  static const Color _kDarkBg = Color(0xFF1E2225);
  static const Color _kMintAccent = Color(0xFF7BE5DA);

  @override
  void initState() {
    super.initState();
    final sel = widget.controller.selection;
    if (sel.isValid && !sel.isCollapsed && sel.start == _lastSelectionStart && sel.end == _lastSelectionEnd) {
      _isExpanded = _persistedExpanded;
    } else {
      _persistedExpanded = false;
      _isExpanded = false;
      _lastSelectionStart = sel.isValid ? sel.start : -1;
      _lastSelectionEnd = sel.isValid ? sel.end : -1;
    }
  }

  void _expand() {
    final sel = widget.controller.selection;
    _lastSelectionStart = sel.start;
    _lastSelectionEnd = sel.end;
    _persistedExpanded = true;
    setState(() => _isExpanded = true);
  }

  void _collapse() {
    _persistedExpanded = false;
    setState(() => _isExpanded = false);
  }

  void _hideToolbar() {
    _persistedExpanded = false;
    widget.onHideToolbar();
  }

  void _executeCut() {
    final cutItem = widget.buttonItems
        .where((b) => b.type == ContextMenuButtonType.cut)
        .firstOrNull;
    if (cutItem?.onPressed != null) {
      cutItem!.onPressed!();
      return;
    }
    final sel = widget.controller.selection;
    if (!sel.isValid || sel.isCollapsed) return;
    final start = EntityParser.snapUtf16Offset(widget.controller.text, sel.start);
    final end = EntityParser.snapUtf16Offset(widget.controller.text, sel.end);
    final text = EntityParser.safeSubstring(widget.controller.text, start, end);
    Clipboard.setData(ClipboardData(text: text));
    final newText = widget.controller.text.replaceRange(start, end, '');
    widget.controller.value = TextEditingValue(
      text: newText,
      selection: TextSelection.collapsed(offset: start),
    );
  }

  void _executeCopy() {
    final copyItem = widget.buttonItems
        .where((b) => b.type == ContextMenuButtonType.copy)
        .firstOrNull;
    if (copyItem?.onPressed != null) {
      copyItem!.onPressed!();
      return;
    }
    final sel = widget.controller.selection;
    if (!sel.isValid || sel.isCollapsed) return;
    final text =
        EntityParser.safeSubstring(widget.controller.text, sel.start, sel.end);
    Clipboard.setData(ClipboardData(text: text));
  }

  Future<void> _executePaste() async {
    final pasteItem = widget.buttonItems
        .where((b) => b.type == ContextMenuButtonType.paste)
        .firstOrNull;
    if (pasteItem?.onPressed != null) {
      pasteItem!.onPressed!();
      return;
    }
    await _executePastePlainText();
  }

  Future<void> _executePastePlainText() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (data?.text != null) {
      final sel = widget.controller.selection;
      final start = sel.isValid ? sel.start : widget.controller.text.length;
      final end = sel.isValid ? sel.end : start;
      final newText =
          widget.controller.text.replaceRange(start, end, data!.text!);
      widget.controller.value = TextEditingValue(
        text: newText,
        selection: TextSelection.collapsed(offset: start + data.text!.length),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return CustomSingleChildLayout(
      delegate: TextSelectionToolbarLayoutDelegate(
        anchorAbove: widget.anchors.primaryAnchor,
        anchorBelow:
            widget.anchors.secondaryAnchor ?? widget.anchors.primaryAnchor,
        fitsAbove: widget.anchors.primaryAnchor.dy >= 180 ? true : null,
      ),
      child: Material(
        elevation: 8.0,
        borderRadius: BorderRadius.circular(16.0),
        color: _kDarkBg,
        clipBehavior: Clip.antiAlias,
        child: Container(
          decoration: BoxDecoration(
            color: _kDarkBg,
            borderRadius: BorderRadius.circular(16.0),
            border: Border.all(color: Colors.white12, width: 0.8),
          ),
          child: AnimatedSize(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 220),
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeOutCubic,
              transitionBuilder: (child, animation) {
                return FadeTransition(
                  opacity: animation,
                  child: child,
                );
              },
              child: _isExpanded
                  ? KeyedSubtree(
                      key: const ValueKey('expanded'),
                      child: _buildExpandedVerticalMenu(),
                    )
                  : KeyedSubtree(
                      key: const ValueKey('compact'),
                      child: _buildCompactPill(),
                    ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCompactPill() {
    return Container(
      height: 44.0,
      padding: const EdgeInsets.symmetric(horizontal: 4.0),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          _buildPillButton('Вырезать', () {
            _executeCut();
            _hideToolbar();
          }),
          _buildPillButton('Цитировать', () {
            TextFormattingUtils.applyFormatting(widget.controller, 'quote');
            _hideToolbar();
          }),
          InkWell(
            borderRadius: BorderRadius.circular(12.0),
            onTap: _expand,
            child: const Padding(
              padding: EdgeInsets.symmetric(horizontal: 10.0, vertical: 8.0),
              child: iconoir.MoreVert(color: _kMintAccent, width: 22, height: 22),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPillButton(String label, VoidCallback onTap) {
    return InkWell(
      borderRadius: BorderRadius.circular(12.0),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14.0, vertical: 10.0),
        child: Text(
          label,
          style: const TextStyle(
            color: _kMintAccent,
            fontSize: 15,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }

  Widget _buildExpandedVerticalMenu() {
    return Container(
      width: 250.0,
      constraints: const BoxConstraints(maxHeight: 340.0),
      padding: const EdgeInsets.symmetric(vertical: 4.0),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Flexible(
            child: SingleChildScrollView(
              physics: const BouncingScrollPhysics(),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildMenuItem(
                    icon: const iconoir.Copy(color: _kMintAccent, width: 20, height: 20),
                    label: 'Копировать',
                    textStyle: const TextStyle(fontWeight: FontWeight.w500),
                    onTap: () {
                      _executeCopy();
                      _hideToolbar();
                    },
                  ),
                  _buildMenuItem(
                    icon: const iconoir.PasteClipboard(color: _kMintAccent, width: 20, height: 20),
                    label: 'Вставить',
                    textStyle: const TextStyle(fontWeight: FontWeight.w500),
                    onTap: () {
                      _executePaste();
                      _hideToolbar();
                    },
                  ),
                  _buildMenuItem(
                    icon: const iconoir.Text(color: _kMintAccent, width: 20, height: 20),
                    label: 'Обычный',
                    textStyle: const TextStyle(fontWeight: FontWeight.normal),
                    onTap: () {
                      TextFormattingUtils.applyFormatting(widget.controller, 'clear');
                      _hideToolbar();
                    },
                  ),
                  _buildMenuItem(
                    icon: const iconoir.Bold(color: _kMintAccent, width: 20, height: 20),
                    label: 'Жирный',
                    textStyle: const TextStyle(fontWeight: FontWeight.bold),
                    onTap: () {
                      TextFormattingUtils.applyFormatting(widget.controller, 'bold');
                      _hideToolbar();
                    },
                  ),
                  _buildMenuItem(
                    icon: const iconoir.Italic(color: _kMintAccent, width: 20, height: 20),
                    label: 'Курсив',
                    textStyle: const TextStyle(fontStyle: FontStyle.italic),
                    onTap: () {
                      TextFormattingUtils.applyFormatting(widget.controller, 'italic');
                      _hideToolbar();
                    },
                  ),
                  _buildMenuItem(
                    icon: const iconoir.Code(color: _kMintAccent, width: 20, height: 20),
                    label: 'Моно',
                    textStyle: const TextStyle(fontFamily: 'monospace'),
                    onTap: () {
                      TextFormattingUtils.applyFormatting(widget.controller, 'code');
                      _hideToolbar();
                    },
                  ),
                  _buildMenuItem(
                    icon: const iconoir.CodeBrackets(color: _kMintAccent, width: 20, height: 20),
                    label: 'Создать код',
                    textStyle: const TextStyle(fontWeight: FontWeight.w500),
                    onTap: () {
                      _hideToolbar();
                      TextFormattingUtils.showCodeDialog(context, widget.controller);
                    },
                  ),
                  _buildMenuItem(
                    icon: const iconoir.Strikethrough(color: _kMintAccent, width: 20, height: 20),
                    label: 'Зачёркнутый',
                    textStyle: const TextStyle(
                      decoration: TextDecoration.lineThrough,
                      decorationColor: _kMintAccent,
                    ),
                    onTap: () {
                      TextFormattingUtils.applyFormatting(widget.controller, 'strikethrough');
                      _hideToolbar();
                    },
                  ),
                  _buildMenuItem(
                    icon: const iconoir.Underline(color: _kMintAccent, width: 20, height: 20),
                    label: 'Подчёркнутый',
                    textStyle: const TextStyle(
                      decoration: TextDecoration.underline,
                      decorationColor: _kMintAccent,
                    ),
                    onTap: () {
                      TextFormattingUtils.applyFormatting(widget.controller, 'underline');
                      _hideToolbar();
                    },
                  ),
                  _buildMenuItem(
                    icon: const iconoir.EyeClosed(color: _kMintAccent, width: 20, height: 20),
                    label: 'Скрытый',
                    textStyle: const TextStyle(fontWeight: FontWeight.w500),
                    onTap: () {
                      TextFormattingUtils.applyFormatting(widget.controller, 'spoiler');
                      _hideToolbar();
                    },
                  ),
                  _buildMenuItem(
                    icon: const iconoir.QuoteSolid(color: _kMintAccent, width: 20, height: 20),
                    label: 'Цитировать',
                    textStyle: const TextStyle(fontWeight: FontWeight.w500),
                    onTap: () {
                      TextFormattingUtils.applyFormatting(widget.controller, 'quote');
                      _hideToolbar();
                    },
                  ),
                  _buildMenuItem(
                    icon: const iconoir.NavArrowDown(color: _kMintAccent, width: 20, height: 20),
                    label: 'Сворачиваемая цитата',
                    textStyle: const TextStyle(fontWeight: FontWeight.w500),
                    onTap: () {
                      TextFormattingUtils.applyFormatting(widget.controller, 'collapse');
                      _hideToolbar();
                    },
                  ),
                  _buildMenuItem(
                    icon: const iconoir.Link(color: _kMintAccent, width: 20, height: 20),
                    label: 'Добавить ссылку',
                    textStyle: const TextStyle(fontWeight: FontWeight.w500),
                    onTap: () {
                      _hideToolbar();
                      TextFormattingUtils.showLinkDialog(context, widget.controller);
                    },
                  ),
                ],
              ),
            ),
          ),
          const Divider(height: 1, thickness: 0.5, color: Colors.white12),
          InkWell(
            onTap: _collapse,
            child: const Padding(
              padding: EdgeInsets.symmetric(horizontal: 16.0, vertical: 11.0),
              child: Row(
                children: [
                  iconoir.NavArrowLeft(color: _kMintAccent, width: 18, height: 18),
                  SizedBox(width: 12),
                  Text(
                    'Назад',
                    style: TextStyle(
                      color: _kMintAccent,
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMenuItem({
    required Widget icon,
    required String label,
    TextStyle? textStyle,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 9.0),
        child: Row(
          children: [
            SizedBox(
              width: 20.0,
              height: 20.0,
              child: Center(child: icon),
            ),
            const SizedBox(width: 12.0),
            Expanded(
              child: Text(
                label,
                style: (textStyle ?? const TextStyle()).copyWith(
                  color: _kMintAccent,
                  fontSize: 15,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

typedef ScrollableTextSelectionToolbar = TheavTextSelectionToolbar;

/// Утилиты форматирования выделенного текста для контекстного меню
class TextFormattingUtils {
  static void applyFormatting(TextEditingController controller, String type,
      {String? url}) {
    if (controller is RichTextEditingController) {
      if (type == 'link' || type == 'text_link') {
        if (url != null && url.isNotEmpty) {
          controller.applyLinkToSelection(url);
        } else {
          controller.removeLinkFromSelection();
        }
      } else if (type == 'clear') {
        controller.clearFormatting();
      } else {
        controller.applyFormat(type, url: url);
      }
    } else {
      EntityParser.applyFormatting(
        controller: controller,
        formatType: type,
        url: url,
      );
    }
  }

  static void showCodeDialog(
      BuildContext context, TextEditingController controller) {
    final sel = controller.selection;
    final start = sel.isValid
        ? EntityParser.snapUtf16Offset(controller.text, math.min(sel.start, sel.end))
        : controller.text.length;
    final end = sel.isValid
        ? EntityParser.snapUtf16Offset(controller.text, math.max(sel.start, sel.end))
        : start;
    final String selectedText =
        (start < end) ? EntityParser.safeSubstring(controller.text, start, end) : '';

    final langController = TextEditingController();

    void submitCode() {
      final lang = langController.text.trim();
      Navigator.of(context, rootNavigator: false).maybePop();

      final codeBlock = '```$lang\n$selectedText\n```';
      final newText = controller.text.replaceRange(start, end, codeBlock);

      final cursorOffset = selectedText.isEmpty
          ? start + 4 + lang.length
          : start + codeBlock.length;

      controller.value = TextEditingValue(
        text: newText,
        selection: TextSelection.collapsed(offset: cursorOffset),
      );
    }

    showTheavDialog<bool>(
      context: context,
      title: 'Создать блок кода',
      content: TheavInsetGroup(
        children: [
          TheavInlineTextField(
            controller: langController,
            label: 'Язык программирования',
            placeholder: 'например: dart, python, js...',
            autofocus: true,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => submitCode(),
          ),
        ],
      ),
      actions: [
        const TheavDialogAction<bool>(
          label: 'Отмена',
          result: false,
        ),
        TheavDialogAction<bool>(
          label: 'Создать',
          result: true,
          isPrimary: true,
          onPressed: submitCode,
        ),
      ],
    ).whenComplete(() {
      Future.delayed(const Duration(milliseconds: 250), langController.dispose);
    });
  }

  static void showLinkDialog(
      BuildContext context, TextEditingController controller) {
    final sel = controller.selection;
    RichSpan? targetLink;
    if (controller is RichTextEditingController) {
      targetLink = controller.getLinkSpanForSelection(sel);
    }

    
    final bool isEditingExisting = targetLink != null;
    final String initialUrl = isEditingExisting
        ? (targetLink.url ?? 'https://')
        : (sel.isValid && !sel.isCollapsed
            ? (EntityParser.urlRegex.hasMatch(EntityParser.safeSubstring(
                    controller.text,
                    math.min(sel.start, sel.end),
                    math.max(sel.start, sel.end)))
                ? EntityParser.normalizeUrl(EntityParser.safeSubstring(
                    controller.text,
                    math.min(sel.start, sel.end),
                    math.max(sel.start, sel.end)))
                : 'https://')
            : 'https://');

    final bool showTextField =
        !isEditingExisting && (!sel.isValid || sel.isCollapsed);

    final urlController = TextEditingController(text: initialUrl);
    final textController = TextEditingController();

    void submitLink() {
      final url = urlController.text.trim();
      final label = textController.text.trim();
      Navigator.of(context).maybePop();
      if (url.isNotEmpty && url != 'https://') {
        if (controller is RichTextEditingController) {
          if (isEditingExisting) {
            
            controller.applyLinkToSelection(
              url,
              start: targetLink!.start,
              end: targetLink.end,
            );
          } else if (showTextField && label.isNotEmpty) {
            controller.applyLinkToSelection(
              url,
              replacementText: label,
            );
          } else {
            controller.applyLinkToSelection(url);
          }
        } else {
          applyFormatting(controller, 'link', url: url);
        }
      }
    }

    bool routeDisposalHooked = false;
    showTheavDialog<bool>(
      context: context,
      title: isEditingExisting
          ? 'Редактировать ссылку'
          : (AppLocalizations.of(context)?.translate('chat_action_link') ??
              'Ссылка'),
      content: Builder(
        builder: (dialogCtx) {
          if (!routeDisposalHooked) {
            routeDisposalHooked = true;
            final route = ModalRoute.of(dialogCtx);
            if (route != null) {
              route.completed.whenComplete(() {
                urlController.dispose();
                textController.dispose();
              });
            }
          }
          return TheavInsetGroup(
            children: [
              if (showTextField)
                TheavInlineTextField(
                  controller: textController,
                  label: 'Текст ссылки',
                  placeholder: 'Название ссылки',
                  autofocus: true,
                  textInputAction: TextInputAction.next,
                ),
              TheavInlineTextField(
                controller: urlController,
                label: isEditingExisting ? 'URL' : 'Адрес ссылки',
                placeholder: 'https://example.com',
                autofocus: !showTextField,
                keyboardType: TextInputType.url,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => submitLink(),
              ),
            ],
          );
        },
      ),
      actions: [
        if (isEditingExisting)
          TheavDialogAction<bool>(
            label: 'Удалить ссылку',
            isDestructive: true,
            onPressed: () {
              
              Navigator.of(context).maybePop();
              if (controller is RichTextEditingController) {
                controller.removeLinkFromSelection(
                  start: targetLink!.start,
                  end: targetLink.end,
                );
              }
            },
          ),
        TheavDialogAction<bool>(
          label: AppLocalizations.of(context)?.translate('cancel') ?? 'Отмена',
          result: false,
        ),
        TheavDialogAction<bool>(
          label: isEditingExisting ? 'Сохранить' : 'OK',
          isPrimary: true,
          onPressed: submitLink,
        ),
      ],
    );
  }
}

/// Theaver animated silent broadcast bell icon (`CrossOutDrawable` parity).
/// Animates `crossOutProgress` (`0.0 -> 1.0`) over `200ms` with a crisp mask gap
/// parallel to the diagonal strike-through.
class _CrossOutBellIcon extends StatelessWidget {
  final bool isSilent;
  final Color activeColor;
  final Color inactiveColor;
  final double size;

  const _CrossOutBellIcon({
    required this.isSilent,
    required this.activeColor,
    required this.inactiveColor,
    this.size = 22.0,
  });

  @override
  Widget build(BuildContext context) {
    final bool disableAnim =
        MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final double target = isSilent ? 1.0 : 0.0;
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: target, end: target),
      duration:
          disableAnim ? Duration.zero : const Duration(milliseconds: 200),
      curve: Curves.easeOutCubic,
      builder: (context, progress, _) {
        final Color resolvedColor =
            Color.lerp(inactiveColor, activeColor, progress) ?? inactiveColor;
        return CustomPaint(
          key: ValueKey<String>(
            isSilent ? 'silent_bell_off' : 'silent_bell_on',
          ),
          size: Size.square(size),
          painter: _CrossOutBellPainter(
            color: resolvedColor,
            crossOutProgress: progress,
          ),
        );
      },
    );
  }
}

class _CrossOutBellPainter extends CustomPainter {
  final Color color;
  final double crossOutProgress;

  const _CrossOutBellPainter({
    required this.color,
    required this.crossOutProgress,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final double w = size.width;
    final double h = size.height;
    final double strokeWidth = math.max(1.6, w * 0.082);

    final Paint strokePaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;

    final Path bellPath = Path()
      // Top finial / stem
      ..moveTo(w * 0.50, h * 0.11)
      ..lineTo(w * 0.50, h * 0.18)
      // Bell body + flared skirt
      ..moveTo(w * 0.27, h * 0.44)
      ..cubicTo(w * 0.27, h * 0.27, w * 0.37, h * 0.18, w * 0.50, h * 0.18)
      ..cubicTo(w * 0.63, h * 0.18, w * 0.73, h * 0.27, w * 0.73, h * 0.44)
      ..cubicTo(w * 0.73, h * 0.58, w * 0.79, h * 0.66, w * 0.82, h * 0.70)
      ..lineTo(w * 0.18, h * 0.70)
      ..cubicTo(w * 0.21, h * 0.66, w * 0.27, h * 0.58, w * 0.27, h * 0.44)
      ..close();

    final Path clapperPath = Path()
      ..addArc(
        Rect.fromCenter(
          center: Offset(w * 0.50, h * 0.75),
          width: w * 0.22,
          height: h * 0.18,
        ),
        0.15,
        math.pi - 0.30,
      );

    final double p = crossOutProgress.clamp(0.0, 1.0);
    if (p <= 0.001) {
      canvas.drawPath(bellPath, strokePaint);
      canvas.drawPath(clapperPath, strokePaint);
      return;
    }

    final Offset start = Offset(w * 0.16, h * 0.16);
    final Offset fullEnd = Offset(w * 0.84, h * 0.84);
    final Offset end = Offset.lerp(start, fullEnd, p)!;

    canvas.saveLayer(Offset.zero & size, Paint());
    canvas.drawPath(bellPath, strokePaint);
    canvas.drawPath(clapperPath, strokePaint);

    // Mask gap cutout parallel to the diagonal strike-through
    final Paint clearPaint = Paint()
      ..blendMode = BlendMode.clear
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth * 2.35
      ..strokeCap = StrokeCap.round
      ..isAntiAlias = true;
    final Offset gapShift = Offset(strokeWidth * 0.45, -strokeWidth * 0.45);
    canvas.drawLine(start + gapShift, end + gapShift, clearPaint);

    canvas.drawLine(start, end, strokePaint);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _CrossOutBellPainter oldDelegate) {
    return oldDelegate.color != color ||
        oldDelegate.crossOutProgress != crossOutProgress;
  }
}



