import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;

import '../../../utils/translation_languages.dart';
import '../../../widgets/chat/bubble_shimmer_widgets.dart';
import '../../../widgets/design_system/theav_design_system.dart';

String _pluralizeMutualGroups(int count) {
  final mod100 = count % 100;
  final mod10 = count % 10;
  if (mod100 >= 11 && mod100 <= 14) {
    return '$count общих групп';
  }
  if (mod10 == 1) {
    return '$count общая группа';
  }
  if (mod10 >= 2 && mod10 <= 4) {
    return '$count общие группы';
  }
  return '$count общих групп';
}

Widget _buildGlassBannerShell(
  BuildContext context, {
  required Widget child,
  EdgeInsetsGeometry padding =
      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
  double borderRadius = 16,
  Color? borderColorOverride,
}) {
  final theme = Theme.of(context);
  final palette = context.theav;
  final surfaceStyle = TheavSurfaceStyle.of(context);
  final isDark = theme.brightness == Brightness.dark;
  final blur = surfaceStyle.getMaterialHudBlurFilter(sigma: 12.0);
  final Color fill = surfaceStyle.isGlass
      ? palette.surface.withValues(alpha: isDark ? 0.78 : 0.88)
      : surfaceStyle.hudFill;

  Widget body = Container(
    padding: padding,
    decoration: BoxDecoration(
      color: fill,
      borderRadius: BorderRadius.circular(borderRadius),
      border: Border.all(
        color: borderColorOverride ?? surfaceStyle.hudBorder,
        width: 0.8,
      ),
      boxShadow: surfaceStyle.floatingShadow,
    ),
    child: child,
  );

  if (blur != null) {
    body = ClipRRect(
      borderRadius: BorderRadius.circular(borderRadius),
      child: BackdropFilter(
        filter: blur,
        child: body,
      ),
    );
  }
  return body;
}

/// Compact top banner shown in a DM with someone not in the user's contacts.
class NonContactBanner extends StatelessWidget {
  final int? mutualGroupsCount;
  final VoidCallback? onAddContact;
  final VoidCallback? onBlock;
  final VoidCallback? onReport;
  final VoidCallback? onDismiss;
  final bool isBusy;

  const NonContactBanner({
    super.key,
    this.mutualGroupsCount,
    this.onAddContact,
    this.onBlock,
    this.onReport,
    this.onDismiss,
    this.isBusy = false,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.theav;
    final int groups = mutualGroupsCount ?? 0;
    final String subtitle = groups > 0
        ? 'Не в контактах · ${_pluralizeMutualGroups(groups)}'
        : 'Не в списке контактов';

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 2),
      child: _buildGlassBannerShell(
        context,
        padding: const EdgeInsets.fromLTRB(12, 8, 8, 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                iconoir.User(
                  width: 15,
                  height: 15,
                  color: palette.subtext,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: palette.onSurface,
                    ),
                  ),
                ),
                if (onDismiss != null)
                  _BannerIconButton(
                    tooltip: 'Скрыть',
                    onTap: isBusy ? null : onDismiss,
                    icon: iconoir.Xmark(
                      width: 16,
                      height: 16,
                      color: palette.subtext,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                _CompactActionPill(
                  label: 'В контакты',
                  icon: iconoir.UserPlus(
                    width: 14,
                    height: 14,
                    color: palette.primary,
                  ),
                  tint: palette.primary,
                  textColor: palette.primary,
                  onTap: isBusy ? null : onAddContact,
                ),
                _CompactActionPill(
                  label: 'Заблокировать',
                  icon: iconoir.Prohibition(
                    width: 14,
                    height: 14,
                    color: palette.error,
                  ),
                  tint: palette.error,
                  textColor: palette.error,
                  onTap: isBusy ? null : onBlock,
                ),
                _CompactActionPill(
                  label: 'Пожаловаться',
                  icon: iconoir.WarningCircle(
                    width: 14,
                    height: 14,
                    color: palette.subtext,
                  ),
                  tint: palette.onSurface,
                  textColor: palette.onSurface,
                  onTap: isBusy ? null : onReport,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Sender scope filter for [InlineChatSearchBar].
enum InlineChatSearchSenderFilter {
  all,
  me,
  peer,
}

/// Compact inline in-chat search bar with match counter, navigation arrows,
/// sender filter pills, date picker trigger, and Esc close action.
class InlineChatSearchBar extends StatelessWidget {
  final TextEditingController controller;
  final FocusNode? focusNode;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final int currentMatch;
  final int totalMatches;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;
  final InlineChatSearchSenderFilter senderFilter;
  final ValueChanged<InlineChatSearchSenderFilter>? onSenderFilterChanged;
  final VoidCallback? onDateFilterTap;
  final bool hasDateFilter;
  final VoidCallback? onClose;
  final bool isSearching;

  const InlineChatSearchBar({
    super.key,
    required this.controller,
    this.focusNode,
    this.onChanged,
    this.onSubmitted,
    this.currentMatch = 0,
    this.totalMatches = 0,
    this.onPrevious,
    this.onNext,
    this.senderFilter = InlineChatSearchSenderFilter.all,
    this.onSenderFilterChanged,
    this.onDateFilterTap,
    this.hasDateFilter = false,
    this.onClose,
    this.isSearching = false,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.theav;
    final bool hasMatches = totalMatches > 0;
    final String counterText = '$currentMatch / $totalMatches';

    Widget content = Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 4),
      child: _buildGlassBannerShell(
        context,
        padding: const EdgeInsets.fromLTRB(10, 6, 6, 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                TheavShimmerPulse(
                  active: isSearching,
                  child: iconoir.Search(
                    width: 17,
                    height: 17,
                    color: isSearching ? palette.primary : palette.subtext,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: controller,
                    focusNode: focusNode,
                    textInputAction: TextInputAction.search,
                    onChanged: onChanged,
                    onSubmitted: onSubmitted,
                    style: TextStyle(
                      fontSize: 14.5,
                      color: palette.onSurface,
                    ),
                    decoration: InputDecoration(
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(vertical: 6),
                      hintText: 'Поиск в чате...',
                      hintStyle: TextStyle(
                        fontSize: 14,
                        color: palette.subtext.withValues(alpha: 0.75),
                      ),
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Text(
                    counterText,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: hasMatches ? palette.onSurface : palette.subtext,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                _BannerIconButton(
                  tooltip: 'Предыдущее совпадение',
                  onTap: hasMatches ? onPrevious : null,
                  icon: iconoir.NavArrowUp(
                    width: 17,
                    height: 17,
                    color: hasMatches
                        ? palette.onSurface
                        : palette.subtext.withValues(alpha: 0.4),
                  ),
                ),
                _BannerIconButton(
                  tooltip: 'Следующее совпадение',
                  onTap: hasMatches ? onNext : null,
                  icon: iconoir.NavArrowDown(
                    width: 17,
                    height: 17,
                    color: hasMatches
                        ? palette.onSurface
                        : palette.subtext.withValues(alpha: 0.4),
                  ),
                ),
                _BannerIconButton(
                  tooltip: 'Закрыть (Esc)',
                  onTap: onClose,
                  icon: iconoir.Xmark(
                    width: 17,
                    height: 17,
                    color: palette.subtext,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                Expanded(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _FilterChipPill(
                          label: 'Все',
                          selected:
                              senderFilter == InlineChatSearchSenderFilter.all,
                          onTap: () => onSenderFilterChanged
                              ?.call(InlineChatSearchSenderFilter.all),
                        ),
                        const SizedBox(width: 6),
                        _FilterChipPill(
                          label: 'Мои',
                          selected:
                              senderFilter == InlineChatSearchSenderFilter.me,
                          onTap: () => onSenderFilterChanged
                              ?.call(InlineChatSearchSenderFilter.me),
                        ),
                        const SizedBox(width: 6),
                        _FilterChipPill(
                          label: 'Собеседник',
                          selected:
                              senderFilter == InlineChatSearchSenderFilter.peer,
                          onTap: () => onSenderFilterChanged
                              ?.call(InlineChatSearchSenderFilter.peer),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Tooltip(
                  message: 'Фильтр по дате',
                  child: InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: onDateFilterTap,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: hasDateFilter
                            ? palette.primary.withValues(alpha: 0.16)
                            : palette.onSurface.withValues(alpha: 0.06),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: hasDateFilter
                              ? palette.primary.withValues(alpha: 0.4)
                              : palette.divider.withValues(alpha: 0.5),
                          width: 0.6,
                        ),
                      ),
                      child: iconoir.Calendar(
                        width: 15,
                        height: 15,
                        color: hasDateFilter ? palette.primary : palette.subtext,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            TheavBannerShimmerStrip(
              active: isSearching,
              color: palette.primary,
            ),
          ],
        ),
      ),
    );

    if (onClose != null) {
      content = CallbackShortcuts(
        bindings: <ShortcutActivator, VoidCallback>{
          const SingleActivator(LogicalKeyboardKey.escape): onClose!,
        },
        child: content,
      );
    }
    return content;
  }
}

/// Top banner offering or controlling live automatic chat translation.
class ChatAutoTranslateBanner extends StatelessWidget {
  final bool isEnabled;
  final String langLabel;
  final String? targetLangCode;
  final String? detectedLangCode;
  final String uiLocale;
  final bool showingOriginal;
  final bool isTranslating;
  final VoidCallback? onTranslateTap;
  final VoidCallback? onToggleOriginalTap;
  final VoidCallback? onDisableTap;
  final VoidCallback? onDismissTap;
  final VoidCallback? onSelectTargetLanguageTap;
  final VoidCallback? onDoNotTranslateLangTap;

  const ChatAutoTranslateBanner({
    super.key,
    required this.isEnabled,
    this.langLabel = 'RU',
    this.targetLangCode,
    this.detectedLangCode,
    this.uiLocale = 'ru',
    this.showingOriginal = false,
    this.isTranslating = false,
    this.onTranslateTap,
    this.onToggleOriginalTap,
    this.onDisableTap,
    this.onDismissTap,
    this.onSelectTargetLanguageTap,
    this.onDoNotTranslateLangTap,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.theav;
    final resolvedTarget = (targetLangCode ?? langLabel).trim().toLowerCase();
    final String? cleanDetected =
        (detectedLangCode != null && detectedLangCode!.trim().isNotEmpty)
            ? TranslationLanguages.baseCode(detectedLangCode!)
            : null;
    final bool hasMenu = onSelectTargetLanguageTap != null ||
        (cleanDetected != null && onDoNotTranslateLangTap != null);

    final String titleText = isEnabled
        ? (showingOriginal
            ? TranslationLanguages.translateToLabel(
                resolvedTarget,
                uiLocale: uiLocale,
              )
            : '${TranslationLanguages.baseCode(uiLocale) == 'ru' ? 'Переведено на' : 'Translated to'} ${TranslationLanguages.targetAccusativeName(resolvedTarget, uiLocale: uiLocale)}')
        : TranslationLanguages.translateToLabel(
            resolvedTarget,
            uiLocale: uiLocale,
          );

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 2),
      child: _buildGlassBannerShell(
        context,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 6,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TheavShimmerPulse(
                      active: isEnabled && isTranslating,
                      child: iconoir.Translate(
                        width: 16,
                        height: 16,
                        color: palette.primary,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        titleText,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: palette.onSurface,
                        ),
                      ),
                    ),
                  ],
                ),
                if (!isEnabled)
                  Wrap(
                    spacing: 4,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      _CompactActionPill(
                        label: 'Перевести',
                        tint: palette.primary,
                        textColor: palette.primary,
                        onTap: onTranslateTap,
                      ),
                      if (hasMenu)
                        _buildOverflowMenu(
                          context,
                          cleanDetected: cleanDetected,
                          includeDisable: false,
                        ),
                      if (onDismissTap != null)
                        _BannerIconButton(
                          tooltip: 'Скрыть',
                          onTap: onDismissTap,
                          icon: iconoir.Xmark(
                            width: 16,
                            height: 16,
                            color: palette.subtext,
                          ),
                        ),
                    ],
                  )
                else
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      _CompactActionPill(
                        label: showingOriginal ? 'Перевод' : 'Оригинал',
                        tint:
                            showingOriginal ? palette.subtext : palette.primary,
                        textColor:
                            showingOriginal ? palette.subtext : palette.primary,
                        onTap: onToggleOriginalTap,
                      ),
                      if (hasMenu)
                        _buildOverflowMenu(
                          context,
                          cleanDetected: cleanDetected,
                          includeDisable: true,
                        )
                      else
                        _CompactActionPill(
                          label: 'Выкл',
                          tint: palette.error,
                          textColor: palette.error,
                          onTap: onDisableTap,
                        ),
                    ],
                  ),
              ],
            ),
            TheavBannerShimmerStrip(
              active: isEnabled && isTranslating,
              color: palette.primary,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildOverflowMenu(
    BuildContext context, {
    required String? cleanDetected,
    required bool includeDisable,
  }) {
    final palette = context.theav;
    final bool isRu = TranslationLanguages.baseCode(uiLocale) == 'ru';
    return PopupMenuButton<String>(
      key: const ValueKey<String>('translate_banner_menu_button'),
      tooltip: isRu ? 'Настройки перевода' : 'Translation options',
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
      iconSize: 18,
      icon: iconoir.MoreVert(
        width: 16,
        height: 16,
        color: palette.subtext,
      ),
      onSelected: (value) {
        if (value == 'change_lang') {
          onSelectTargetLanguageTap?.call();
        } else if (value == 'exclude_lang') {
          onDoNotTranslateLangTap?.call();
        } else if (value == 'disable') {
          onDisableTap?.call();
        }
      },
      itemBuilder: (context) => [
        if (onSelectTargetLanguageTap != null)
          PopupMenuItem<String>(
            value: 'change_lang',
            child: Text(
              isRu ? 'Перевести на другой язык…' : 'Translate to another language…',
            ),
          ),
        if (cleanDetected != null && onDoNotTranslateLangTap != null)
          PopupMenuItem<String>(
            value: 'exclude_lang',
            child: Text(
              TranslationLanguages.doNotTranslateLangLabel(
                cleanDetected,
                uiLocale: uiLocale,
              ),
            ),
          ),
        if (includeDisable && onDisableTap != null)
          PopupMenuItem<String>(
            value: 'disable',
            child: Text(
              isRu ? 'Выключить автоперевод' : 'Disable auto-translate',
              style: TextStyle(color: palette.error),
            ),
          ),
      ],
    );
  }
}

/// Modal bottom sheet allowing the user to pick any target language for
/// translating the current chat ("Перевести на другой язык…").
Future<String?> showTranslateTargetLanguageSheet(
  BuildContext context, {
  required String currentTargetLang,
  String uiLocale = 'ru',
}) {
  final String normCurrent = TranslationLanguages.baseCode(currentTargetLang);
  final bool isRu = TranslationLanguages.baseCode(uiLocale) == 'ru';
  String query = '';

  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (sheetCtx) {
      final palette = sheetCtx.theav;
      return StatefulBuilder(
        builder: (ctx, setSheetState) {
          final q = query.trim().toLowerCase();
          final filtered = TranslationLanguages.all.where((opt) {
            if (q.isEmpty) return true;
            return opt.nativeName.toLowerCase().contains(q) ||
                opt.englishName.toLowerCase().contains(q) ||
                opt.russianName.toLowerCase().contains(q) ||
                opt.code.contains(q);
          }).toList();

          return Container(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(ctx).height * 0.72,
            ),
            decoration: BoxDecoration(
              color: palette.surface,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(height: 10),
                Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: palette.subtext.withValues(alpha: 0.3),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          isRu ? 'Язык перевода' : 'Translate to',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: palette.onSurface,
                          ),
                        ),
                      ),
                      IconButton(
                        onPressed: () => Navigator.of(ctx).pop(),
                        icon: iconoir.Xmark(
                          width: 18,
                          height: 18,
                          color: palette.subtext,
                        ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: TextField(
                    onChanged: (v) => setSheetState(() => query = v),
                    decoration: InputDecoration(
                      hintText: isRu ? 'Поиск языка' : 'Search language',
                      prefixIcon: Padding(
                        padding: const EdgeInsets.all(12),
                        child: iconoir.Search(
                          width: 16,
                          height: 16,
                          color: palette.subtext,
                        ),
                      ),
                      isDense: true,
                      filled: true,
                      fillColor: palette.onSurface.withValues(alpha: 0.06),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                ),
                Flexible(
                  child: ListView.builder(
                    itemCount: filtered.length,
                    itemBuilder: (_, index) {
                      final opt = filtered[index];
                      final selected = opt.code == normCurrent;
                      final localized = TranslationLanguages.displayName(
                        opt.code,
                        uiLocale: uiLocale,
                      );
                      return ListTile(
                        dense: true,
                        title: Text(
                          opt.nativeName,
                          style: TextStyle(
                            color: palette.onSurface,
                            fontWeight:
                                selected ? FontWeight.w700 : FontWeight.w500,
                          ),
                        ),
                        subtitle: localized.toLowerCase() !=
                                opt.nativeName.toLowerCase()
                            ? Text(
                                localized,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: palette.subtext,
                                ),
                              )
                            : null,
                        trailing: selected
                            ? iconoir.Check(
                                width: 18,
                                height: 18,
                                color: palette.primary,
                              )
                            : null,
                        onTap: () => Navigator.of(ctx).pop(opt.code),
                      );
                    },
                  ),
                ),
              ],
            ),
          );
        },
      );
    },
  );
}

/// Banner indicating queued/failed outbox messages waiting for connectivity.
class ChatOutboxStatusBanner extends StatelessWidget {
  final int count;
  final bool isRetrying;
  final VoidCallback? onRetryAll;
  final VoidCallback? onCancel;

  const ChatOutboxStatusBanner({
    super.key,
    required this.count,
    this.isRetrying = false,
    this.onRetryAll,
    this.onCancel,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.theav;

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 2),
      child: _buildGlassBannerShell(
        context,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        borderColorOverride: palette.error.withValues(alpha: 0.32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 6,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TheavShimmerPulse(
                      active: isRetrying,
                      child: iconoir.Wifi(
                        width: 15,
                        height: 15,
                        color: isRetrying ? palette.primary : palette.error,
                      ),
                    ),
                    const SizedBox(width: 7),
                    Flexible(
                      child: Text(
                        isRetrying
                            ? 'Повторная отправка...'
                            : 'Ожидание сети · $count не отправлено',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: palette.onSurface,
                        ),
                      ),
                    ),
                  ],
                ),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    _CompactActionPill(
                      label: 'Повторить все',
                      tint: palette.primary,
                      textColor: palette.primary,
                      onTap: isRetrying ? null : onRetryAll,
                    ),
                    _CompactActionPill(
                      label: 'Отменить',
                      tint: palette.error,
                      textColor: palette.error,
                      onTap: onCancel,
                    ),
                  ],
                ),
              ],
            ),
            TheavBannerShimmerStrip(
              active: isRetrying,
              color: palette.primary,
            ),
          ],
        ),
      ),
    );
  }
}

/// Floating pill rendered above the scroll-to-bottom FAB after jumping to a quoted reply.
class ReplyJumpBackChip extends StatelessWidget {
  final VoidCallback onTap;
  final String label;

  const ReplyJumpBackChip({
    super.key,
    required this.onTap,
    this.label = 'Вернуться к ответу',
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.theav;
    return TheavFloatingSurface(
      borderRadius: 20,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.keyboard_return_rounded,
                  size: 16,
                  color: palette.primary,
                ),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: palette.onSurface,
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

/// Dual-zone desktop drag-and-drop overlay allowing the user to send files
/// compressed as photo/video or uncompressed as raw documents.
class DesktopDropOverlay extends StatelessWidget {
  final bool visible;
  final bool asDocumentZone;

  const DesktopDropOverlay({
    super.key,
    this.visible = true,
    this.asDocumentZone = false,
  });

  @override
  Widget build(BuildContext context) {
    if (!visible) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final palette = context.theav;
    final isDark = theme.brightness == Brightness.dark;

    return Positioned.fill(
      child: IgnorePointer(
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
          child: Container(
            color: (isDark ? Colors.black : Colors.white).withValues(alpha: 0.45),
            padding: const EdgeInsets.all(24),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final bool useRow = constraints.maxWidth >= 560;
                final mediaZone = Expanded(
                  child: _DropZoneCard(
                    active: !asDocumentZone,
                    icon: iconoir.MediaImage(
                      width: 34,
                      height: 34,
                      color: !asDocumentZone ? palette.primary : palette.subtext,
                    ),
                    title: 'Отправить как фото/видео (со сжатием)',
                    subtitle: 'Быстрая отправка с превью в ленте',
                    palette: palette,
                  ),
                );
                final docZone = Expanded(
                  child: _DropZoneCard(
                    active: asDocumentZone,
                    icon: iconoir.Page(
                      width: 34,
                      height: 34,
                      color: asDocumentZone ? palette.primary : palette.subtext,
                    ),
                    title: 'Отправить как файл (без сжатия)',
                    subtitle: 'Оригинальное качество и имя файла',
                    palette: palette,
                  ),
                );

                return useRow
                    ? Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          mediaZone,
                          const SizedBox(width: 16),
                          docZone,
                        ],
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          mediaZone,
                          const SizedBox(height: 16),
                          docZone,
                        ],
                      );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _DropZoneCard extends StatelessWidget {
  final bool active;
  final Widget icon;
  final String title;
  final String subtitle;
  final TheavPalette palette;

  const _DropZoneCard({
    required this.active,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.palette,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      curve: Curves.easeOutCubic,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: active
            ? palette.primary.withValues(alpha: 0.16)
            : palette.surface.withValues(alpha: 0.80),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(
          color: active ? palette.primary : palette.divider,
          width: active ? 2.2 : 1.0,
        ),
        boxShadow: active
            ? [
                BoxShadow(
                  color: palette.primary.withValues(alpha: 0.18),
                  blurRadius: 18,
                  offset: const Offset(0, 4),
                ),
              ]
            : null,
      ),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                color: (active ? palette.primary : palette.subtext)
                    .withValues(alpha: 0.14),
                shape: BoxShape.circle,
              ),
              alignment: Alignment.center,
              child: icon,
            ),
            const SizedBox(height: 14),
            Text(
              title,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 15.5,
                fontWeight: FontWeight.w700,
                color: active ? palette.primary : palette.onSurface,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12.5,
                color: palette.subtext,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CompactActionPill extends StatelessWidget {
  final String label;
  final Widget? icon;
  final Color tint;
  final Color textColor;
  final VoidCallback? onTap;

  const _CompactActionPill({
    required this.label,
    this.icon,
    required this.tint,
    required this.textColor,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        borderRadius: BorderRadius.circular(11),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: tint.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(11),
            border: Border.all(
              color: tint.withValues(alpha: 0.25),
              width: 0.7,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                icon!,
                const SizedBox(width: 5),
              ],
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: onTap == null
                        ? textColor.withValues(alpha: 0.45)
                        : textColor,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FilterChipPill extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback? onTap;

  const _FilterChipPill({
    required this.label,
    required this.selected,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.theav;
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4.5),
        decoration: BoxDecoration(
          color: selected
              ? palette.primary.withValues(alpha: 0.18)
              : palette.onSurface.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: selected
                ? palette.primary.withValues(alpha: 0.45)
                : palette.divider.withValues(alpha: 0.4),
            width: 0.7,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? palette.primary : palette.subtext,
          ),
        ),
      ),
    );
  }
}

class _BannerIconButton extends StatelessWidget {
  final Widget icon;
  final VoidCallback? onTap;
  final String? tooltip;

  const _BannerIconButton({
    required this.icon,
    this.onTap,
    this.tooltip,
  });

  @override
  Widget build(BuildContext context) {
    final btn = InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.all(6),
        child: icon,
      ),
    );
    if (tooltip != null && tooltip!.isNotEmpty) {
      return Tooltip(message: tooltip!, child: btn);
    }
    return btn;
  }
}
