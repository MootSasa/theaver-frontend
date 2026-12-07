import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;

import '../../l10n/app_localizations.dart';
import '../../services/chat_swipe_service.dart';
import '../../utils/haptic_utils.dart';
import '../design_system/theav_design_system.dart';

/// Telegram-style interactive chat swipe-left action picker:
/// - Live animated mockup of a swiped chat row reflecting the selected action's
///   accent color and icon.
/// - Smooth scrollable vertical wheel ([ListWheelScrollView]) supporting touch,
///   mouse drag, trackpad, mouse wheel, and tap-to-select with soft edge fade.
class ChatSwipeSettingCard extends StatefulWidget {
  const ChatSwipeSettingCard({super.key});

  @override
  State<ChatSwipeSettingCard> createState() => _ChatSwipeSettingCardState();
}

class _ChatSwipeSettingCardState extends State<ChatSwipeSettingCard> {
  static const double _wheelItemExtent = 34.0;
  static const double _wheelHeight = 122.0;

  final ChatSwipeService _swipeService = ChatSwipeService();
  late final FixedExtentScrollController _wheelController;
  bool _isAnimatingTap = false;

  @override
  void initState() {
    super.initState();
    final initialIndex = ChatSwipeAction.values.indexOf(_swipeService.action);
    _wheelController = FixedExtentScrollController(
      initialItem: initialIndex < 0 ? 0 : initialIndex,
    );
    _swipeService.addListener(_onServiceChanged);
  }

  @override
  void dispose() {
    _swipeService.removeListener(_onServiceChanged);
    _wheelController.dispose();
    super.dispose();
  }

  void _onServiceChanged() {
    if (!mounted) return;
    final targetIndex = ChatSwipeAction.values.indexOf(_swipeService.action);
    if (!_isAnimatingTap &&
        targetIndex >= 0 &&
        _wheelController.hasClients &&
        _wheelController.selectedItem != targetIndex) {
      _wheelController.animateToItem(
        targetIndex,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
      );
    }
    setState(() {});
  }

  Future<void> _selectByTap(int index) async {
    const actions = ChatSwipeAction.values;
    if (index < 0 || index >= actions.length) return;
    final action = actions[index];
    HapticUtils.selection();
    _isAnimatingTap = true;
    await _swipeService.setAction(action);
    if (_wheelController.hasClients && _wheelController.selectedItem != index) {
      try {
        await _wheelController.animateToItem(
          index,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
        );
      } finally {
        _isAnimatingTap = false;
      }
    } else {
      _isAnimatingTap = false;
    }
  }

  void _onWheelSelectedItemChanged(int index) {
    if (_isAnimatingTap) return;
    const actions = ChatSwipeAction.values;
    if (index < 0 || index >= actions.length) return;
    final next = actions[index];
    if (_swipeService.action == next) return;
    HapticUtils.selection();
    _swipeService.setAction(next);
  }

  Widget _buildActionIcon(ChatSwipeAction action, Color color, double size) {
    switch (action) {
      case ChatSwipeAction.pin:
        return iconoir.Pin(
          key: const ValueKey<String>('pin'),
          color: color,
          width: size,
          height: size,
        );
      case ChatSwipeAction.read:
        return iconoir.ChatBubble(
          key: const ValueKey<String>('read'),
          color: color,
          width: size,
          height: size,
        );
      case ChatSwipeAction.archive:
        return iconoir.Archive(
          key: const ValueKey<String>('archive'),
          color: color,
          width: size,
          height: size,
        );
      case ChatSwipeAction.mute:
        return iconoir.BellOff(
          key: const ValueKey<String>('mute'),
          color: color,
          width: size,
          height: size,
        );
      case ChatSwipeAction.delete:
        return iconoir.Trash(
          key: const ValueKey<String>('delete'),
          color: color,
          width: size,
          height: size,
        );
    }
  }

  Widget _buildSwipedChatMockup(
    BuildContext context,
    ChatSwipeAction currentAction,
    TheavPalette palette,
    bool isDark,
  ) {
    final innerChatBg = Color.alphaBlend(
      palette.onSurface.withValues(alpha: isDark ? 0.05 : 0.03),
      palette.background,
    );
    final placeholderPrimary =
        palette.onSurface.withValues(alpha: isDark ? 0.24 : 0.16);
    final placeholderSecondary =
        palette.onSurface.withValues(alpha: isDark ? 0.14 : 0.10);

    return RepaintBoundary(
      child: Container(
        height: 70,
        decoration: BoxDecoration(
          color: innerChatBg,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: palette.divider,
            width: 0.6,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Row(
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Row(
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: palette.primary.withValues(
                          alpha: isDark ? 0.24 : 0.16,
                        ),
                        shape: BoxShape.circle,
                      ),
                      child: Center(
                        child: iconoir.User(
                          width: 18,
                          height: 18,
                          color: palette.primary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 9),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            height: 7,
                            width: 56,
                            decoration: BoxDecoration(
                              color: placeholderPrimary,
                              borderRadius: BorderRadius.circular(4),
                            ),
                          ),
                          const SizedBox(height: 7),
                          Container(
                            height: 6,
                            width: double.infinity,
                            decoration: BoxDecoration(
                              color: placeholderSecondary,
                              borderRadius: BorderRadius.circular(3),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            AnimatedContainer(
              duration: const Duration(milliseconds: 240),
              curve: Curves.easeOutCubic,
              width: 58,
              height: double.infinity,
              color: currentAction.color,
              child: Center(
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 180),
                  transitionBuilder: (child, anim) => ScaleTransition(
                    scale: Tween<double>(begin: 0.78, end: 1.0).animate(anim),
                    child: FadeTransition(opacity: anim, child: child),
                  ),
                  child: _buildActionIcon(currentAction, Colors.white, 22),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildScrollableWheel(
    BuildContext context,
    ChatSwipeAction currentAction,
    TheavPalette palette,
    bool isDark,
  ) {
    final l10n = context.l10n;
    const actions = ChatSwipeAction.values;

    return SizedBox(
      height: _wheelHeight,
      child: Stack(
        alignment: Alignment.center,
        children: [
          // Subtle Telegram-style center highlight band
          IgnorePointer(
            child: Container(
              height: _wheelItemExtent,
              decoration: BoxDecoration(
                color: palette.primary.withValues(alpha: isDark ? 0.14 : 0.10),
                borderRadius: BorderRadius.circular(10),
              ),
            ),
          ),
          ShaderMask(
            blendMode: BlendMode.dstIn,
            shaderCallback: (bounds) => const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: <Color>[
                Color(0x00000000),
                Color(0xFFFFFFFF),
                Color(0xFFFFFFFF),
                Color(0x00000000),
              ],
              stops: <double>[0.0, 0.24, 0.76, 1.0],
            ).createShader(bounds),
            child: ScrollConfiguration(
              behavior: ScrollConfiguration.of(context).copyWith(
                scrollbars: false,
                dragDevices: const {
                  ui.PointerDeviceKind.touch,
                  ui.PointerDeviceKind.mouse,
                  ui.PointerDeviceKind.trackpad,
                },
              ),
              child: ListWheelScrollView.useDelegate(
                key: const ValueKey<String>('chat_swipe_wheel'),
                controller: _wheelController,
                itemExtent: _wheelItemExtent,
                diameterRatio: 2.1,
                perspective: 0.0025,
                squeeze: 1.05,
                physics: const FixedExtentScrollPhysics(),
                onSelectedItemChanged: _onWheelSelectedItemChanged,
                childDelegate: ListWheelChildBuilderDelegate(
                  childCount: actions.length,
                  builder: (context, index) {
                    final action = actions[index];
                    final isSelected = action == currentAction;
                    return GestureDetector(
                      key: ValueKey<String>('chat_swipe_option_${action.name}'),
                      behavior: HitTestBehavior.opaque,
                      onTap: () => _selectByTap(index),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            _buildActionIcon(
                              action,
                              isSelected ? action.color : palette.subtext,
                              15,
                            ),
                            const SizedBox(width: 7),
                            Flexible(
                              child: Text(
                                action.localizedLabel(l10n),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: isSelected ? 14.5 : 13.5,
                                  fontWeight: isSelected
                                      ? FontWeight.w600
                                      : FontWeight.w400,
                                  color: isSelected
                                      ? palette.onSurface
                                      : palette.subtext,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.theav;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final currentAction = _swipeService.action;

    return TheavInsetGroup(
      header: l10n.trOr(
        'chat_swipe_title',
        'Смахивание влево в списке чатов',
      ),
      footer: l10n.trOr(
        'chat_swipe_footer',
        'Выберите действие при смахивании чата влево на главном экране.',
      ),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final bool stacked = constraints.maxWidth < 310;
              final mockup = _buildSwipedChatMockup(
                context,
                currentAction,
                palette,
                isDark,
              );
              final wheel = _buildScrollableWheel(
                context,
                currentAction,
                palette,
                isDark,
              );
              if (stacked) {
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    mockup,
                    const SizedBox(height: 12),
                    wheel,
                  ],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(flex: 11, child: mockup),
                  const SizedBox(width: 12),
                  Expanded(flex: 10, child: wheel),
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}
