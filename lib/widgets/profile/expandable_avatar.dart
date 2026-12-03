import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;
import 'package:theav_blur/theav_blur.dart';
import '../../models/profile_customization.dart';
import '../../utils/haptic_utils.dart';
import '../../utils/image_utils.dart';
import '../../utils/swipe_back_route.dart';
import '../tiling/tile_viewport_scope.dart';
import '../user/avatar_decoration_frame.dart';

/// Аватарка с Theaver-подобной анимацией плавного раскрытия.
///
/// В свёрнутом состоянии — компактная круглая аватарка (~110dp).
/// При потягивании вниз — непрерывный и плавный морфинг в полноэкранный квадрат (1:1),
/// без пороговых рывков и без искусственных отражений.
///
/// Поддерживает несколько аватарок:
/// - Сегментированные индикаторы-полоски вверху (Stories-style)
/// - Горизонтальный свайп через нативный [PageView]
/// - Быстрое переключение по тапу на левую/правую треть фото
/// - Одиночный тап по центру для открытия полноэкранного просмотра
class ExpandableAvatar extends StatefulWidget {
  /// Список URL аватарок из сети (новейшая первая)
  final List<String> avatarUrls;

  /// Локальный файл аватарки (после выбора, до сохранения)
  final File? avatarFile;

  /// Коллбэк при нажатии на аватарку
  final VoidCallback? onTap;

  /// Непрерывный фактор морфинга в фирменном стиле: 0.0 = круглая аватарка, 1.0 = полноширинный квадрат 1:1
  final double expandFactor;

  /// Эластичное преднатяжение круглой аватарки при потягивании вниз до порога раскрытия (0.0 .. 1.0 -> 110..136dp круг)
  final double pullPreviewProgress;

  /// Опциональный диаметр свёрнутого состояния (используется для бесшовного стыка со скролл-метаболом)
  final double? collapsedDiameterOverride;

  /// Опциональная высота развёрнутого фото (в Theaver при скролле вверх фото сначала уходит/подрезается вверх
  /// по высоте без уменьшения ширины `screenWidth`, и только после порога `expandProgress < 0.33` сворачивается в круг)
  final double? expandedHeightOverride;

  /// Прогресс перетягивания вниз поверх уже раскрытой аватарки (0.0 .. 1.0) для Theaver-зума
  final double overExpandProgress;

  /// Величина опережения нижнего контента относительно аватарки при натяжении сворачивания (в dp),
  /// на которую поднимается нижняя граница альфа-растворения фото, чтобы имя не заходило под аватарку и её блюр
  final double bottomCollapseOverlap;

  /// Флаг направления (сохранён для обратной совместимости)
  final bool isCollapsing;

  /// Цвет тинта (сохранён для совместимости)
  final Color? tintColor;

  /// Цвет фона экрана
  final Color? backgroundColor;

  /// Декорация рамки вокруг круглой аватарки (плавно растворяется при раскрытии)
  final AvatarDecorationPreset? decoration;

  /// Показывать ли встроенный оверлей декорации внутри [ExpandableAvatar].
  /// Отключается, когда внешний слой метабола рисует рамку отдельным необрезаемым компаньоном.
  final bool showDecoration;

  /// Общий ключ декорации рамки для бесшовного переноса без перезапуска анимации
  /// между [ProfileAvatarMetaballLayer] и [ExpandableAvatar].
  final Key? decorationKey;

  /// Ключ сохранения фазы анимации рамки при временном скрытии (раскрытие/скролл).
  final String? decorationPhaseKey;

  /// Имя пользователя для плейсхолдера
  final String displayName;

  /// Префикс для Hero анимации
  final String? heroTagPrefix;

  /// Опциональный тег для плавной Hero анимации между чатом и экраном профиля
  final String? chatAvatarHeroTag;

  /// Опциональный контроллер страниц для синхронизации свайпов
  final PageController? pageController;

  /// Начальный/текущий индекс страницы для синхронизации с галереей
  final int? initialPage;

  /// Уведомление о смене активной аватарки
  final ValueChanged<int>? onPageChanged;

  /// Опциональный обработчик начала вертикального перетаскивания
  final GestureDragStartCallback? onVerticalDragStart;

  /// Опциональный обработчик вертикального перетаскивания (для плавного сворачивания/разворачивания)
  final GestureDragUpdateCallback? onVerticalDragUpdate;

  /// Опциональный билдер плейсхолдера вместо первой буквы [displayName]
  final Widget Function(BuildContext context, double iconSize)? fallbackBuilder;

  /// Включено ли оптическое прогрессивное размытие нижней кромки аватарки
  /// (при `false` сохраняется только плавное альфа-растворение).
  final bool enableBottomEdgeBlur;

  /// Высота нижней зеркальной «юбки» (в dp) под квадратным фото 1:1,
  /// поверх которой в раскрытом состоянии ложатся ник, статус и кнопки действий.
  /// При `0.0` (по умолчанию) виджет сохраняет строгое соотношение 1:1.
  final double mirrorSkirtHeight;

  /// Цвет фона профиля, к которому мягко подтягивается нижняя размытая зона
  /// раскрытой аватарки для гарантированной читаемости ника и бесшовного стыка.
  final Color? bottomDissolveTintColor;

  /// Сила цветового тинта в зоне растворения (`0.0 .. 1.0`).
  final double bottomDissolveTintOpacity;

  /// Сила мягкого тёмного защитного градиента (скрайма) за ником и статусом
  /// (`0.0 .. 1.0`, пик в зоне текста с плавным выходом в `0.0` сверху и снизу).
  final double textReadabilityScrimOpacity;

  /// Опциональный обработчик завершения вертикального перетаскивания
  final GestureDragEndCallback? onVerticalDragEnd;

  const ExpandableAvatar({
    Key? key,
    this.avatarUrls = const [],
    this.avatarFile,
    this.onTap,
    this.expandFactor = 0.0,
    this.pullPreviewProgress = 0.0,
    this.collapsedDiameterOverride,
    this.expandedHeightOverride,
    this.overExpandProgress = 0.0,
    this.bottomCollapseOverlap = 0.0,
    this.isCollapsing = false,
    this.tintColor,
    this.backgroundColor,
    this.decoration,
    this.showDecoration = true,
    this.decorationKey,
    this.decorationPhaseKey,
    this.enableBottomEdgeBlur = true,
    this.mirrorSkirtHeight = 0.0,
    this.bottomDissolveTintColor,
    this.bottomDissolveTintOpacity = 0.0,
    this.textReadabilityScrimOpacity = 0.0,
    this.displayName = '',
    this.heroTagPrefix = 'avatar_hero',
    this.chatAvatarHeroTag,
    this.pageController,
    this.initialPage,
    this.onPageChanged,
    this.onVerticalDragStart,
    this.onVerticalDragUpdate,
    this.onVerticalDragEnd,
    this.fallbackBuilder,
  }) : super(key: key);

  static const double baseCollapsedSize = 110.0;
  static const double maxPullPreviewExtraSize = 28.0;

  /// Вычисляет размер круглой аватарки с учётом эластичного потягивания вниз до порога раскрытия (`110 -> 136dp`),
  /// как в классическом мессенджере (`ProfileActivity`: `avatarScale` `96 -> 138` до срабатывания `isPulledDown`).
  static double calculateCollapsedPreviewSize({
    double baseSize = baseCollapsedSize,
    double pullPreviewProgress = 0.0,
    double expandFactor = 0.0,
  }) {
    final preview = Curves.easeOutQuad.transform(
      pullPreviewProgress.clamp(0.0, 1.0),
    );
    final fadeOut = (1.0 - expandFactor.clamp(0.0, 1.0));
    return baseSize + maxPullPreviewExtraSize * preview * fadeOut;
  }

  /// Гладкая линейная интерполяция размера между кругом и полноширинным квадратом (`1:1`) без излома на `0.38`
  /// (вся динамика разгона/торможения задаётся кривой/пружиной самого `expandFactor`, как в классическом мессенджере).
  static double calculateAvatarSize(
    double screenWidth,
    double expandFactor, {
    double pullPreviewProgress = 0.0,
    double? collapsedSizeOverride,
  }) {
    final p = expandFactor.clamp(0.0, 1.0);
    final startSize = calculateCollapsedPreviewSize(
      baseSize: collapsedSizeOverride ?? baseCollapsedSize,
      pullPreviewProgress: pullPreviewProgress,
      expandFactor: p,
    );
    return startSize + (screenWidth - startSize) * p;
  }

  /// Непрерывное скругление углов от полного круга (`size / 2` при `0.0`) до квадрата (`0.0` при `1.0`),
  /// начинающее скруглять квадрат с первой же миллисекунды сворачивания (`ProfileActivity.setRoundRadiusForExpand`).
  static double calculateBorderRadius(double size, double expandFactor) {
    final p = expandFactor.clamp(0.0, 1.0);
    return (size * 0.5) * (1.0 - p);
  }

  /// Прогресс проявления нижнего блюра и зеркальной юбки (`0.0` в круге, `1.0` в квадрате).
  static double calculateDissolveProgress(double expandFactor) {
    final p = expandFactor.clamp(0.0, 1.0);
    return Curves.easeInOutCubic.transform(((p - 0.15) / 0.85).clamp(0.0, 1.0));
  }

  /// Фактическая высота зеркальной юбки в текущий момент морфинга `expandFactor`.
  static double calculateActiveMirrorSkirt(
    double mirrorSkirtHeight,
    double expandFactor, {
    bool hasRealPhoto = true,
  }) {
    if (!hasRealPhoto || mirrorSkirtHeight <= 0.5) return 0.0;
    return mirrorSkirtHeight * calculateDissolveProgress(expandFactor);
  }

  @override
  State<ExpandableAvatar> createState() => ExpandableAvatarState();
}

class ExpandableAvatarState extends State<ExpandableAvatar> {
  static const int _kInfiniteLoopMultiplier = 10000;
  static const int _kInfiniteCenterBase = 5000;
  static const double _kHorizontalWheelFlipThreshold = 32.0;
  static const Duration _kHorizontalWheelCooldown = Duration(milliseconds: 240);
  static const Duration _kHorizontalWheelResetDelay = Duration(milliseconds: 260);

  final GlobalKey _pageViewKey = GlobalKey();
  late PageController _loopPageController;

  /// Текущий реальный индекс аватарки (0 .. avatarUrls.length - 1)
  int _currentPage = 0;

  /// Текущая виртуальная страница в бесконечном PageView
  int _currentVirtualPage = 0;

  /// Целевая виртуальная страница во время программной анимации переключения
  /// (позволяет не терять быстрые повторные нажатия по краю фото или стрелкам).
  int _targetVirtualPage = 0;
  bool _isProgrammaticFlipping = false;

  /// Аккумулятор горизонтальной прокрутки (колёсико, Shift+колёсико, трекпад Web/WSLg).
  double _horizontalScrollAccum = 0.0;
  bool _horizontalWheelCooldownActive = false;
  Timer? _horizontalWheelCooldownTimer;
  Timer? _horizontalScrollResetTimer;
  PointerEvent? _lastHandledPointerSignal;

  /// Количество аватарок при последней перестройке (для синхронизации виртуальной страницы)
  int _lastAvatarCount = 0;

  /// Основной URL аватарки (последняя / новейшая)
  String? get _primaryAvatarUrl {
    if (widget.avatarUrls.isNotEmpty) return widget.avatarUrls.first;
    if (widget.avatarFile != null) return widget.avatarFile!.path;
    return null;
  }

  int _virtualPageForRealIndex(int realIndex, int count) {
    if (count <= 1) return 0;
    final safeReal = ((realIndex % count) + count) % count;
    if (_currentVirtualPage > 0) {
      final currentReal = ((_currentVirtualPage % count) + count) % count;
      int diff = safeReal - currentReal;
      if (diff > count ~/ 2) diff -= count;
      if (diff < -(count ~/ 2)) diff += count;
      return _currentVirtualPage + diff;
    }
    return _kInfiniteCenterBase * count + safeReal;
  }

  void _ensureLoopControllerSynced() {
    final count = widget.avatarUrls.length;
    if (count <= 1) return;
    if (_currentVirtualPage <= 0) {
      _currentVirtualPage =
          _kInfiniteCenterBase * count + _currentPage.clamp(0, count - 1);
    }
    if (!_loopPageController.hasClients &&
        _loopPageController.initialPage != _currentVirtualPage) {
      _loopPageController.dispose();
      _loopPageController = PageController(initialPage: _currentVirtualPage);
    }
  }

  @override
  void initState() {
    super.initState();
    _lastAvatarCount = widget.avatarUrls.length;
    if (widget.initialPage != null && _lastAvatarCount > 0) {
      _currentPage = widget.initialPage!.clamp(0, _lastAvatarCount - 1);
    }
    _currentVirtualPage = _lastAvatarCount > 1
        ? _kInfiniteCenterBase * _lastAvatarCount + _currentPage
        : 0;
    _targetVirtualPage = _currentVirtualPage;
    _loopPageController = PageController(initialPage: _currentVirtualPage);
  }

  void _notifyPageChangedAfterFrame(int page) {
    if (widget.onPageChanged == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _currentPage != page) return;
      widget.onPageChanged?.call(page);
    });
  }

  @override
  void didUpdateWidget(ExpandableAvatar oldWidget) {
    super.didUpdateWidget(oldWidget);
    final count = widget.avatarUrls.length;
    // При начале сворачивания из квадрата в круг плавно возвращаем карусель к главному фото (0)
    // и уведомляем родителя, чтобы адаптивный фон синхронно вернулся к первой аватарке.
    if (widget.expandFactor < 0.98 && oldWidget.expandFactor >= 0.98) {
      if (_currentPage != 0 && count > 1) {
        _currentPage = 0;
        _currentVirtualPage = _virtualPageForRealIndex(0, count);
        _targetVirtualPage = _currentVirtualPage;
        _isProgrammaticFlipping = false;
        if (_loopPageController.hasClients) {
          _loopPageController.animateToPage(
            _currentVirtualPage,
            duration: const Duration(milliseconds: 300),
            curve: Curves.easeInOutCubic,
          );
        }
        _notifyPageChangedAfterFrame(0);
      }
    }

    if (count != _lastAvatarCount) {
      _lastAvatarCount = count;
      if (count == 0 || _currentPage >= count) {
        _currentPage = 0;
      }
      _currentVirtualPage =
          count > 1 ? _kInfiniteCenterBase * count + _currentPage : 0;
      _targetVirtualPage = _currentVirtualPage;
      _isProgrammaticFlipping = false;
      if (_loopPageController.hasClients && count > 1) {
        _loopPageController.jumpToPage(_currentVirtualPage);
      } else {
        _loopPageController.dispose();
        _loopPageController = PageController(initialPage: _currentVirtualPage);
      }
    } else if (widget.initialPage != null &&
        widget.initialPage != oldWidget.initialPage &&
        count > 0) {
      final targetReal = widget.initialPage!.clamp(0, count - 1);
      if (targetReal != _currentPage) {
        _currentPage = targetReal;
        if (count > 1) {
          _currentVirtualPage = _virtualPageForRealIndex(targetReal, count);
          _targetVirtualPage = _currentVirtualPage;
          _isProgrammaticFlipping = false;
          if (_loopPageController.hasClients) {
            final bool isCoveredByFullscreenViewer =
                ModalRoute.of(context)?.isCurrent == false;
            if (widget.expandFactor < 0.98 && !isCoveredByFullscreenViewer) {
              _loopPageController.animateToPage(
                _currentVirtualPage,
                duration: const Duration(milliseconds: 300),
                curve: Curves.easeInOutCubic,
              );
            } else {
              _loopPageController.jumpToPage(_currentVirtualPage);
            }
          } else {
            _loopPageController.dispose();
            _loopPageController =
                PageController(initialPage: _currentVirtualPage);
          }
        }
      }
    }
  }

  @override
  void dispose() {
    _horizontalScrollResetTimer?.cancel();
    _horizontalWheelCooldownTimer?.cancel();
    _loopPageController.dispose();
    super.dispose();
  }

  /// Переключает карусель аватарок на предыдущее фото (циклически).
  void previousPhoto() => _prevPhoto();

  /// Переключает карусель аватарок на следующее фото (циклически).
  void nextPhoto() => _nextPhoto();

  void _stepPhoto(int delta, {int? baseVirtualOverride}) {
    final count = widget.avatarUrls.length;
    if (count <= 1) return;
    if (_loopPageController.hasClients) {
      final baseVirtual = baseVirtualOverride ??
          (_isProgrammaticFlipping
              ? _targetVirtualPage
              : (_loopPageController.page?.round() ?? _currentVirtualPage));
      final targetVirtual = baseVirtual + delta;
      _targetVirtualPage = targetVirtual;
      _isProgrammaticFlipping = true;
      _loopPageController
          .animateToPage(
            targetVirtual,
            duration: const Duration(milliseconds: 240),
            curve: Curves.easeOutCubic,
          )
          .whenComplete(() {
        if (mounted && _targetVirtualPage == targetVirtual) {
          _isProgrammaticFlipping = false;
        }
      });
    } else {
      final targetPage = ((_currentPage + delta) % count + count) % count;
      setState(() {
        _currentPage = targetPage;
        _currentVirtualPage = _virtualPageForRealIndex(targetPage, count);
        _targetVirtualPage = _currentVirtualPage;
      });
      widget.onPageChanged?.call(targetPage);
    }
    HapticUtils.selection();
  }

  void _prevPhoto({int? baseVirtualOverride}) =>
      _stepPhoto(-1, baseVirtualOverride: baseVirtualOverride);

  void _nextPhoto({int? baseVirtualOverride}) =>
      _stepPhoto(1, baseVirtualOverride: baseVirtualOverride);

  void _handleAvatarPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    if (widget.avatarUrls.length <= 1 || widget.expandFactor < 0.85) return;

    final PointerEvent originalEvent = event.original ?? event;
    if (identical(_lastHandledPointerSignal, originalEvent)) return;

    final isShiftPressed = HardwareKeyboard.instance.isShiftPressed;
    final dx = isShiftPressed && event.scrollDelta.dx == 0.0
        ? event.scrollDelta.dy
        : event.scrollDelta.dx;
    final dy = isShiftPressed && event.scrollDelta.dx == 0.0
        ? 0.0
        : event.scrollDelta.dy;

    if (dx.abs() <= dy.abs() || dx.abs() <= 0.5) return;

    _lastHandledPointerSignal = originalEvent;

    // Фиксируем базовую виртуальную страницу ДО возможного pointerScroll внутри PageView
    // (во время доводки пружины Scrollable включает IgnorePointer на Viewport и сам
    // регистрируется в pointerSignalResolver раньше внешнего Listener).
    final int? baseVirtualBeforeScroll = _loopPageController.hasClients
        ? (_isProgrammaticFlipping
            ? _targetVirtualPage
            : (_loopPageController.page?.round() ?? _currentVirtualPage))
        : null;

    bool resolvedByUs = false;
    // Перехватываем горизонтальный PointerScrollEvent раньше PageView/Scrollable,
    // чтобы PageScrollPhysics не оставляла страницу «полупрокрученной» на мелких тиках.
    GestureBinding.instance.pointerSignalResolver.register(
      event,
      (PointerSignalEvent resolved) {
        resolvedByUs = true;
        resolved.respond(allowPlatformDefault: false);
        _consumeHorizontalWheelDelta(
          dx,
          baseVirtualOverride: baseVirtualBeforeScroll,
        );
      },
    );

    // Если PageView ещё докручивал инерцию (Scrollable.IgnorePointer == true) и сам успел
    // занять pointerSignalResolver, перехватываем сразу после resolve в том же кадре.
    scheduleMicrotask(() {
      if (resolvedByUs || !mounted) return;
      _consumeHorizontalWheelDelta(
        dx,
        baseVirtualOverride: baseVirtualBeforeScroll,
      );
    });
  }

  void _consumeHorizontalWheelDelta(
    double dx, {
    int? baseVirtualOverride,
  }) {
    if (!mounted || widget.avatarUrls.length <= 1) return;
    if (_horizontalWheelCooldownActive) {
      return;
    }

    if ((_horizontalScrollAccum > 0 && dx < 0) ||
        (_horizontalScrollAccum < 0 && dx > 0)) {
      _horizontalScrollAccum = 0.0;
    }
    _horizontalScrollAccum += dx;

    _horizontalScrollResetTimer?.cancel();
    _horizontalScrollResetTimer = Timer(_kHorizontalWheelResetDelay, () {
      _horizontalScrollAccum = 0.0;
    });

    if (_horizontalScrollAccum >= _kHorizontalWheelFlipThreshold) {
      _horizontalScrollAccum = 0.0;
      _startHorizontalWheelCooldown();
      _nextPhoto(baseVirtualOverride: baseVirtualOverride);
    } else if (_horizontalScrollAccum <= -_kHorizontalWheelFlipThreshold) {
      _horizontalScrollAccum = 0.0;
      _startHorizontalWheelCooldown();
      _prevPhoto(baseVirtualOverride: baseVirtualOverride);
    }
  }

  void _startHorizontalWheelCooldown() {
    _horizontalWheelCooldownActive = true;
    _horizontalWheelCooldownTimer?.cancel();
    _horizontalWheelCooldownTimer = Timer(_kHorizontalWheelCooldown, () {
      _horizontalWheelCooldownActive = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    final screenWidth = TileViewportScope.widthOf(context);
    final largeSize = screenWidth;
    final progress = widget.expandFactor.clamp(0.0, 1.0);
    final extraOverPullSize = 36.0 *
        Curves.easeOutCubic
            .transform(widget.overExpandProgress.clamp(0.0, 1.0));

    final boxWidth = ExpandableAvatar.calculateAvatarSize(
          largeSize,
          progress,
          pullPreviewProgress: widget.pullPreviewProgress,
          collapsedSizeOverride: widget.collapsedDiameterOverride,
        ) +
        extraOverPullSize;
    final fullExpandedHeight = widget.expandedHeightOverride ?? largeSize;
    final boxHeight = ExpandableAvatar.calculateAvatarSize(
          fullExpandedHeight,
          progress,
          pullPreviewProgress: widget.pullPreviewProgress,
          collapsedSizeOverride: widget.collapsedDiameterOverride,
        ) +
        extraOverPullSize;

    final minBoxDim = math.min(boxWidth, boxHeight);
    final borderRadius =
        ExpandableAvatar.calculateBorderRadius(minBoxDim, progress);

    // Размер иконки/буквы плейсхолдера
    final iconProgress = Curves.easeInOutCubic.transform(progress);
    final iconSize = lerpDouble(50.0, 120.0, iconProgress);

    // Цвет фона плейсхолдера
    final bgColor = widget.backgroundColor ?? (isDark ? const Color(0xFF2C2C2E) : const Color(0xFFE0E0E0));

    // Сброс страницы на первую при полном сворачивании
    if (progress < 0.01 && _currentPage != 0) {
      _currentPage = 0;
      if (widget.avatarUrls.length > 1) {
        _currentVirtualPage =
            _kInfiniteCenterBase * widget.avatarUrls.length;
      }
      _notifyPageChangedAfterFrame(0);
    }

    final isFullyExpanded = progress >= 0.85;
    final primaryUrl = _primaryAvatarUrl;
    final currentUrl = (widget.avatarUrls.isNotEmpty && _currentPage < widget.avatarUrls.length)
        ? widget.avatarUrls[_currentPage]
        : primaryUrl;
    final targetUrl = currentUrl ?? primaryUrl;

    // В развёрнутом режиме (или когда внешний тег отключён для открытия просмотрщика)
    // включаем внутренний Hero для плавного перелёта самой аватарки в полноэкранный просмотр.
    final bool enableInnerHero =
        widget.chatAvatarHeroTag == null || isFullyExpanded;

    Widget avatarContent;

    if (isFullyExpanded && widget.avatarUrls.length > 1) {
      avatarContent = _buildPageView(boxWidth, boxHeight, iconSize, bgColor, isDark, Alignment.center, enableInnerHero);
    } else if (_currentPage != 0 && targetUrl != null && primaryUrl != null && targetUrl != primaryUrl) {
      avatarContent = AnimatedSwitcher(
        duration: const Duration(milliseconds: 300),
        switchInCurve: Curves.easeInOutCubic,
        switchOutCurve: Curves.easeInOutCubic,
        child: SizedBox.expand(
          key: ValueKey(targetUrl),
          child: _buildAvatarImage(targetUrl, boxWidth, boxHeight, bgColor, iconSize, isDark, Alignment.center, enableInnerHero),
        ),
      );
    } else {
      avatarContent = (primaryUrl != null && primaryUrl.isNotEmpty
          ? _buildAvatarImage(primaryUrl, boxWidth, boxHeight, bgColor, iconSize, isDark, Alignment.center, enableInnerHero)
          : (widget.avatarFile != null
              ? Image.file(
                  widget.avatarFile!,
                  fit: BoxFit.cover,
                  alignment: Alignment.center,
                  width: boxWidth,
                  height: boxHeight,
                )
              : const SizedBox.expand()));
    }

    final dissolveProgress =
        ExpandableAvatar.calculateDissolveProgress(progress);

    final bool hasRealPhoto =
        widget.avatarUrls.isNotEmpty || widget.avatarFile != null;
    final double activeMirrorSkirt =
        ExpandableAvatar.calculateActiveMirrorSkirt(
      widget.mirrorSkirtHeight,
      progress,
      hasRealPhoto: hasRealPhoto,
    );
    final double totalHeight = boxHeight + activeMirrorSkirt;

    final bool willUseShaderBlur = widget.enableBottomEdgeBlur &&
        BlurConfig.enabled &&
        BlurShaders.supportsWidgetShader &&
        BlurShaders.isLoaded;

    Widget photoLayer = Stack(
      clipBehavior: Clip.hardEdge,
      fit: StackFit.expand,
      children: [
        // 1. Основное изображение аватарки (честный квадрат 1:1 в верхней области)
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          height: boxHeight,
          child: Container(
            key: const ValueKey<String>('expandable_avatar_primary_photo'),
            color: bgColor,
            child: avatarContent,
          ),
        ),

        // 1.5. Зеркальное продолжение нижней кромки только для fallback без GPU-шейдера
        // (на Impeller зеркалирование выполняет сам шейдер theav_blur без дублирования виджетов).
        if (activeMirrorSkirt > 0.5 && !willUseShaderBlur)
          Positioned(
            top: boxHeight,
            left: 0,
            right: 0,
            height: activeMirrorSkirt,
            child: IgnorePointer(
              child: ClipRect(
                child: OverflowBox(
                  alignment: Alignment.topCenter,
                  minHeight: boxHeight,
                  maxHeight: boxHeight,
                  minWidth: boxWidth,
                  maxWidth: boxWidth,
                  child: Transform(
                    alignment: Alignment.center,
                    transform: Matrix4.diagonal3Values(1.0, -1.0, 1.0),
                    child: targetUrl != null && targetUrl.isNotEmpty
                        ? _buildAvatarImage(
                            targetUrl,
                            boxWidth,
                            boxHeight,
                            bgColor,
                            iconSize,
                            isDark,
                            Alignment.center,
                            false,
                          )
                        : (widget.avatarFile != null
                            ? Image.file(
                                widget.avatarFile!,
                                fit: BoxFit.cover,
                                alignment: Alignment.center,
                                width: boxWidth,
                                height: boxHeight,
                              )
                            : ColoredBox(color: bgColor)),
                  ),
                ),
              ),
            ),
          ),

        // 2. Плейсхолдер если нет фото
        if (!hasRealPhoto)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: boxHeight,
            child: Center(
              child: widget.fallbackBuilder != null
                  ? widget.fallbackBuilder!(context, iconSize)
                  : Text(
                      widget.displayName.isNotEmpty
                          ? widget.displayName[0].toUpperCase()
                          : '?',
                      style: TextStyle(
                        color: bgColor.computeLuminance() > 0.5
                            ? Colors.black54
                            : Colors.white70,
                        fontSize: iconSize,
                        fontWeight: FontWeight.w300,
                      ),
                    ),
            ),
          ),
      ],
    );

    // Прогрессивный 2-pass Gaussian блюр + зеркальная юбка + чистое плавное
    // альфа-растворение нижней кромки без BackdropFilter readback.
    if (dissolveProgress > 0.001) {
      final double safeSquareHeight = math.max(1.0, boxHeight);
      final double overlapShift =
          (widget.bottomCollapseOverlap * dissolveProgress)
              .clamp(0.0, safeSquareHeight * 0.45);
      final bool hasMirrorSkirt = activeMirrorSkirt > 0.5;
      // Блюр плавно нарастает выше границы 1:1 (~25% высоты квадрата),
      // полностью скрывая стык зеркального отражения, и доходит до низа юбки.
      final double blurExtent = hasMirrorSkirt
          ? (activeMirrorSkirt + safeSquareHeight * 0.25 + overlapShift)
          : ((safeSquareHeight * 0.24).clamp(48.0, 96.0) + overlapShift);
      // Растворение начинается мягко с середины ника (0 производная у d=1)
      // и плавно тает через статус и весь ряд кнопок до самого низа юбки (0 у d=0).
      final double dissolveExtent = hasMirrorSkirt
          ? (activeMirrorSkirt + 20.0 + overlapShift)
          : ((safeSquareHeight * 0.20).clamp(52.0, 88.0) + overlapShift);
      final Color effectiveTint = (widget.bottomDissolveTintColor != null &&
              widget.bottomDissolveTintOpacity > 0.001)
          ? widget.bottomDissolveTintColor!.withValues(
              alpha: widget.bottomDissolveTintOpacity.clamp(0.0, 1.0),
            )
          : const Color(0x00000000);

      photoLayer = WidgetEdgeBlur(
        edge: BlurEdge.bottom,
        blurExtent: blurExtent,
        dissolveExtent: dissolveExtent,
        mirrorExtension: activeMirrorSkirt,
        sigma: hasMirrorSkirt ? 26.0 : 14.0,
        progress: dissolveProgress,
        blurCurve: Curves.easeInOutCubic,
        dissolveCurve: Curves.easeInOutQuad,
        tintColor: effectiveTint,
        enabled: widget.enableBottomEdgeBlur,
        child: photoLayer,
      );
    }

    final double scrimPeak =
        (widget.textReadabilityScrimOpacity * dissolveProgress).clamp(0.0, 0.70);

    final Widget innerStack = Stack(
      clipBehavior: Clip.hardEdge,
      fit: StackFit.expand,
      children: [
        Positioned.fill(child: photoLayer),

        // 2.5. Мягкий защитный градиент-скрайм за ником и статусом (0 -> пик -> 0,
        // без резких границ сверху и снизу, не смещает старт прогрессивного блюра).
        if (activeMirrorSkirt > 0.5 && scrimPeak > 0.005)
          Positioned(
            bottom: 0,
            left: 0,
            right: 0,
            height: math.min(totalHeight, activeMirrorSkirt + 136.0),
            child: IgnorePointer(
              child: DecoratedBox(
                key: const ValueKey<String>('expandable_avatar_readability_scrim'),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: const <double>[0.0, 0.26, 0.46, 0.66, 0.86, 1.0],
                    colors: <Color>[
                      Colors.black.withValues(alpha: 0.0),
                      Colors.black.withValues(alpha: scrimPeak * 0.45),
                      Colors.black.withValues(alpha: scrimPeak),
                      Colors.black.withValues(alpha: scrimPeak * 0.62),
                      Colors.black.withValues(alpha: scrimPeak * 0.14),
                      Colors.black.withValues(alpha: 0.0),
                    ],
                  ),
                ),
              ),
            ),
          ),

        // 3. Верхний градиентный скрайм для контраста индикаторов историй
        _buildTopGradientScrim(progress),

        // 4. Stories-style индикаторы нескольких фото
        _buildStoryIndicators(context, progress),
      ],
    );

    Widget avatarContentBox = Container(
      width: boxWidth,
      height: totalHeight,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(borderRadius),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(borderRadius),
        child: innerStack,
      ),
    );

    if (widget.chatAvatarHeroTag != null && !isFullyExpanded) {
      avatarContentBox = Hero(
        tag: widget.chatAvatarHeroTag!,
        flightShuttleBuilder: (
          flightContext,
          animation,
          flightDirection,
          fromHeroContext,
          toHeroContext,
        ) {
          final targetWidget = flightDirection == HeroFlightDirection.push
              ? toHeroContext.widget
              : fromHeroContext.widget;
          return ClipOval(
            child: Material(
              type: MaterialType.transparency,
              child: FittedBox(
                fit: BoxFit.cover,
                child: targetWidget,
              ),
            ),
          );
        },
        child: avatarContentBox,
      );
    }

    Widget finalChild = avatarContentBox;
    final dec = widget.decoration;
    if (widget.showDecoration && dec != null && progress < 0.28) {
      final frameOpacity =
          (1.0 - (progress / 0.26).clamp(0.0, 1.0)).clamp(0.0, 1.0);
      if (frameOpacity > 0.001) {
        const double baseD = ExpandableAvatar.baseCollapsedSize;
        final double ringScale = minBoxDim / baseD;
        finalChild = Stack(
          alignment: Alignment.center,
          clipBehavior: Clip.none,
          children: [
            avatarContentBox,
            IgnorePointer(
              child: Transform.scale(
                scale: ringScale,
                alignment: Alignment.center,
                child: AvatarDecorationFrame(
                  key: widget.decorationKey,
                  phaseKey: widget.decorationPhaseKey,
                  decoration: dec,
                  avatarDiameter: baseD,
                  opacity: frameOpacity,
                  child: const SizedBox(width: baseD, height: baseD),
                ),
              ),
            ),
          ],
        );
      }
    }

    final bool blocksSwipeBack = isFullyExpanded && widget.avatarUrls.length > 1;
    return SwipeBackBlocker(
      enabled: blocksSwipeBack,
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerSignal: _handleAvatarPointerSignal,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: blocksSwipeBack ? null : widget.onTap,
          onVerticalDragStart: widget.onVerticalDragStart,
          onVerticalDragUpdate: widget.onVerticalDragUpdate,
          onVerticalDragEnd: widget.onVerticalDragEnd,
          child: finalChild,
        ),
      ),
    );
  }

  /// Stories-style сегментированные индикаторы вверху фото
  Widget _buildStoryIndicators(
    BuildContext context,
    double progress, [
    double overPullFade = 1.0,
  ]) {
    if (widget.avatarUrls.length <= 1) return const SizedBox.shrink();

    // Плавно проявляются при приближении к полному раскрытию (от 0.65 до 1.0)
    final opacity = Curves.easeIn
            .transform(((progress - 0.65) / 0.35).clamp(0.0, 1.0)) *
        overPullFade;
    if (opacity <= 0.001) return const SizedBox.shrink();

    final topPadding = MediaQuery.of(context).padding.top;
    final topOffset = topPadding > 0 ? topPadding + 6.0 : 12.0;

    return Positioned(
      top: topOffset,
      left: 14.0,
      right: 14.0,
      child: IgnorePointer(
        child: Opacity(
          opacity: opacity,
          child: Row(
            children: List.generate(widget.avatarUrls.length, (index) {
              final isCurrent = index == _currentPage;
              return Expanded(
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  curve: Curves.easeOutCubic,
                  margin: const EdgeInsets.symmetric(horizontal: 2.0),
                  height: 2.5,
                  decoration: BoxDecoration(
                    color: isCurrent
                        ? Colors.white
                        : Colors.white.withValues(alpha: 0.38),
                    borderRadius: BorderRadius.circular(2.0),
                  ),
                ),
              );
            }),
          ),
        ),
      ),
    );
  }

  /// Градиентный скрайм в верхней части для гарантированной читаемости индикаторов и элементов шапки
  Widget _buildTopGradientScrim(double progress, [double overPullFade = 1.0]) {
    final opacity =
        Curves.easeIn.transform(((progress - 0.5) / 0.5).clamp(0.0, 1.0)) *
            overPullFade;
    if (opacity <= 0.001) return const SizedBox.shrink();

    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      height: 72.0,
      child: IgnorePointer(
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [
                Colors.black.withValues(alpha: 0.40 * opacity),
                Colors.transparent,
              ],
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
            ),
          ),
        ),
      ),
    );
  }

  /// Строит PageView для плавного бесконечного свайпа аватарок в развёрнутом режиме
  Widget _buildPageView(
    double width,
    double height,
    double iconSize,
    Color bgColor,
    bool isDark, [
    Alignment imgAlignment = Alignment.center,
    bool enableHero = true,
  ]) {
    _ensureLoopControllerSynced();
    final count = widget.avatarUrls.length;
    return SwipeBackBlocker(
      child: ScrollConfiguration(
        behavior: ScrollConfiguration.of(context).copyWith(
          scrollbars: false,
          dragDevices: const <PointerDeviceKind>{
            PointerDeviceKind.touch,
            PointerDeviceKind.mouse,
            PointerDeviceKind.trackpad,
            PointerDeviceKind.stylus,
            PointerDeviceKind.invertedStylus,
            PointerDeviceKind.unknown,
          },
        ),
        child: PageView.builder(
          key: _pageViewKey,
          controller: _loopPageController,
          physics: const BouncingScrollPhysics(),
          itemCount: count * _kInfiniteLoopMultiplier,
          onPageChanged: (virtualIndex) {
            if (count == 0) return;
            _currentVirtualPage = virtualIndex;
            if (!_isProgrammaticFlipping) {
              _targetVirtualPage = virtualIndex;
            }
            final realIndex = ((virtualIndex % count) + count) % count;
            if (_currentPage != realIndex) {
              setState(() {
                _currentPage = realIndex;
              });
              widget.onPageChanged?.call(realIndex);
            }
          },
          itemBuilder: (context, virtualIndex) {
            if (count == 0) return const SizedBox.shrink();
            final realIndex = ((virtualIndex % count) + count) % count;
            final url = widget.avatarUrls[realIndex];
            final currentVirtual = _loopPageController.hasClients
                ? (_loopPageController.page?.round() ??
                    _virtualPageForRealIndex(_currentPage, count))
                : _virtualPageForRealIndex(_currentPage, count);
            final isActiveVirtualPage = virtualIndex == currentVirtual;
            return Listener(
              behavior: HitTestBehavior.translucent,
              onPointerSignal: _handleAvatarPointerSignal,
              child: MouseRegion(
                cursor: SystemMouseCursors.click,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapUp: (details) {
                    final dx = details.localPosition.dx;
                    final w = width;
                    if (count > 1) {
                      if (dx < w * 0.30) {
                        _prevPhoto();
                      } else if (dx > w * 0.70) {
                        _nextPhoto();
                      } else {
                        widget.onTap?.call();
                      }
                    } else {
                      widget.onTap?.call();
                    }
                  },
                  child: _buildAvatarImage(
                    url,
                    width,
                    height,
                    bgColor,
                    iconSize,
                    isDark,
                    imgAlignment,
                    enableHero && isActiveVirtualPage,
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  /// Линейная интерполяция double
  static double lerpDouble(double a, double b, double t) {
    return a + (b - a) * t;
  }

  Widget _buildRawAvatarSource(
    String cleanUrl, {
    required double width,
    required double height,
    required BoxFit fit,
    required Alignment alignment,
    required Color bgColor,
    required double iconSize,
    required bool isDark,
  }) {
    final ImageProvider? provider = avatarFullImageProvider(cleanUrl);
    if (provider != null) {
      return Image(
        image: provider,
        fit: fit,
        alignment: alignment,
        width: width,
        height: height,
        gaplessPlayback: true,
        frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
          if (wasSynchronouslyLoaded || frame != null) {
            return child;
          }
          return Container(
            width: width,
            height: height,
            color: bgColor,
          );
        },
        errorBuilder: (context, error, stackTrace) =>
            _avatarErrorWidget(bgColor, iconSize, isDark),
      );
    }

    return _avatarErrorWidget(bgColor, iconSize, isDark);
  }

  Widget _buildFramedAvatarBox({
    required String cleanUrl,
    required AvatarCropSpec? miniCrop,
    required double boxWidth,
    required double boxHeight,
    required double expandT,
    required bool lockToSquareScale,
    required Color bgColor,
    required double iconSize,
    required bool isDark,
    required Alignment imgAlignment,
  }) {
    final double safeW = math.max(1.0, boxWidth);
    final double safeH = math.max(1.0, boxHeight);
    final bool hasSubCrop = miniCrop != null && !miniCrop.isFullSquare;

    if (hasSubCrop) {
      final double imgAspect = miniCrop.imageAspectRatio.clamp(0.2, 5.0);
      final double wCover;
      final double hCover;
      final double x1;
      final double y1;
      final double cx1;
      final double cy1;
      final double refSide;

      if (lockToSquareScale) {
        final double squareSide = math.max(safeW, safeH);
        wCover = imgAspect >= 1.0 ? squareSide * imgAspect : squareSide;
        hCover = imgAspect >= 1.0 ? squareSide : squareSide / imgAspect;
        x1 = (squareSide * 0.5 - miniCrop.cx * wCover)
            .clamp(squareSide - wCover, 0.0);
        y1 = (squareSide * 0.5 - miniCrop.cy * hCover)
            .clamp(squareSide - hCover, 0.0);
        cx1 = (squareSide * 0.5 - x1) / math.max(1e-6, wCover);
        cy1 = (squareSide * 0.5 - y1) / math.max(1e-6, hCover);
        refSide = squareSide;
      } else {
        final double boxAspect = safeW / safeH;
        wCover = imgAspect >= boxAspect ? safeH * imgAspect : safeW;
        hCover = imgAspect >= boxAspect ? safeH : safeW / imgAspect;
        x1 = (safeW * 0.5 - miniCrop.cx * wCover).clamp(safeW - wCover, 0.0);
        y1 = (safeH * 0.5 - miniCrop.cy * hCover).clamp(safeH - hCover, 0.0);
        cx1 = (safeW * 0.5 - x1) / math.max(1e-6, wCover);
        cy1 = (safeH * 0.5 - y1) / math.max(1e-6, hCover);
        refSide = math.min(safeW, safeH);
      }

      final double miniSideAtCover = math.max(1e-6, miniCrop.nw * wCover);
      final double zoom0 = math.max(1.0, refSide / miniSideAtCover);
      final double t = expandT.clamp(0.0, 1.0);
      final double invZoom = lerpDouble(1.0 / zoom0, 1.0, t);
      final double zoom = invZoom > 1e-6 ? (1.0 / invZoom) : 1.0;
      final double wRender = wCover * zoom;
      final double hRender = hCover * zoom;
      final double focusX = lerpDouble(miniCrop.cx, cx1, t);
      final double focusY = lerpDouble(miniCrop.cy, cy1, t);
      final double xRender =
          (safeW * 0.5 - focusX * wRender).clamp(safeW - wRender, 0.0);
      final double yRender =
          (safeH * 0.5 - focusY * hRender).clamp(safeH - hRender, 0.0);

      return SizedBox(
        width: safeW,
        height: safeH,
        child: ClipRect(
          child: Stack(
            clipBehavior: Clip.hardEdge,
            children: [
              Positioned(
                left: xRender,
                top: yRender,
                width: wRender,
                height: hRender,
                child: _buildRawAvatarSource(
                  cleanUrl,
                  width: wRender,
                  height: hRender,
                  fit: BoxFit.fill,
                  alignment: Alignment.center,
                  bgColor: bgColor,
                  iconSize: iconSize,
                  isDark: isDark,
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (lockToSquareScale && safeH < safeW - 0.5) {
      final double squareSide = safeW;
      return SizedBox(
        width: safeW,
        height: safeH,
        child: ClipRect(
          child: Stack(
            clipBehavior: Clip.hardEdge,
            children: [
              Positioned(
                left: (safeW - squareSide) * 0.5,
                top: (safeH - squareSide) * 0.5,
                width: squareSide,
                height: squareSide,
                child: _buildRawAvatarSource(
                  cleanUrl,
                  width: squareSide,
                  height: squareSide,
                  fit: BoxFit.cover,
                  alignment: imgAlignment,
                  bgColor: bgColor,
                  iconSize: iconSize,
                  isDark: isDark,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return _buildRawAvatarSource(
      cleanUrl,
      width: safeW,
      height: safeH,
      fit: BoxFit.cover,
      alignment: imgAlignment,
      bgColor: bgColor,
      iconSize: iconSize,
      isDark: isDark,
    );
  }

  /// Построение виджета изображения аватарки с поддержкой data:, file: и network URL
  Widget _buildAvatarImage(
    String url,
    double width,
    double height,
    Color bgColor,
    double iconSize,
    bool isDark, [
    Alignment imgAlignment = Alignment.center,
    bool enableHero = true,
  ]) {
    final ({String? cleanUrl, AvatarCropSpec? crop}) split =
        AvatarCropSpec.split(url);
    final String cleanUrl = split.cleanUrl ?? url;
    final AvatarCropSpec? miniCrop = split.crop;
    final double clampedExpand = widget.expandFactor.clamp(0.0, 1.0);

    final Widget imageWidget = _buildFramedAvatarBox(
      cleanUrl: cleanUrl,
      miniCrop: miniCrop,
      boxWidth: width,
      boxHeight: height,
      expandT: clampedExpand,
      lockToSquareScale: true,
      bgColor: bgColor,
      iconSize: iconSize,
      isDark: isDark,
      imgAlignment: imgAlignment,
    );

    if (!enableHero) {
      return imageWidget;
    }

    final tag = widget.heroTagPrefix != null
        ? '${widget.heroTagPrefix}_$url'
        : 'avatar_hero_$url';

    final double initialRadius = ExpandableAvatar.calculateBorderRadius(
      math.min(width, height),
      clampedExpand,
    );

    return Hero(
      tag: tag,
      createRectTween: (begin, end) => RectTween(begin: begin, end: end),
      placeholderBuilder: (context, heroSize, child) {
        if (clampedExpand >= 0.85) {
          // Keep the 1:1 photo painted behind the fading black viewer backdrop
          // so WidgetEdgeBlur's mirrored skirt never flashes solid bgColor
          // or disappears while the Hero lifts off or lands back.
          return SizedBox(
            width: heroSize.width,
            height: heroSize.height,
            child: child,
          );
        }
        return SizedBox(
          width: heroSize.width,
          height: heroSize.height,
        );
      },
      flightShuttleBuilder: (
        flightContext,
        animation,
        flightDirection,
        fromHeroContext,
        toHeroContext,
      ) {
        return RepaintBoundary(
          child: AnimatedBuilder(
            animation: animation,
            builder: (context, child) {
              final double rawT = animation.value.clamp(0.0, 1.0);
              final double tFlight = flightDirection == HeroFlightDirection.push
                  ? Curves.easeOutCubic.transform(rawT)
                  : Curves.easeInCubic.transform(rawT);
              final double currentRadius = lerpDouble(initialRadius, 0.0, tFlight);
              final double shuttleExpand = lerpDouble(clampedExpand, 1.0, tFlight);
              return ClipRRect(
                borderRadius: BorderRadius.circular(currentRadius),
                child: Material(
                  type: MaterialType.transparency,
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final double bw = constraints.maxWidth.isFinite &&
                              constraints.maxWidth > 0.0
                          ? constraints.maxWidth
                          : math.max(1.0, width);
                      final double bh = constraints.maxHeight.isFinite &&
                              constraints.maxHeight > 0.0
                          ? constraints.maxHeight
                          : math.max(1.0, height);
                      return _buildFramedAvatarBox(
                        cleanUrl: cleanUrl,
                        miniCrop: miniCrop,
                        boxWidth: bw,
                        boxHeight: bh,
                        expandT: shuttleExpand,
                        lockToSquareScale: false,
                        bgColor: bgColor,
                        iconSize: iconSize,
                        isDark: isDark,
                        imgAlignment: imgAlignment,
                      );
                    },
                  ),
                ),
              );
            },
          ),
        );
      },
      child: imageWidget,
    );
  }

  Widget _avatarErrorWidget(Color bgColor, double iconSize, bool isDark) {
    final color = bgColor.computeLuminance() > 0.5 ? Colors.black38 : Colors.white38;
    return Container(
      color: bgColor,
      child: Center(
        child: iconoir.MediaImage(
          color: color,
          width: iconSize,
          height: iconSize,
        ),
      ),
    );
  }
}
