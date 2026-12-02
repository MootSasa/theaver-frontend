import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../models/app_icon_variant.dart';
import '../../services/os_shell_detector.dart';
import 'os_standard_app_icons.dart';

/// Full-screen, late-2026 platform-accurate OS home screen / desktop preview
/// with zero extra HUD chrome. Automatically matches [isDark] brightness,
/// renders authentic late-2026 wallpapers, widgets, docks, taskbars, and stock
/// app icons across all 10 shells, and exposes [theaverSlotKey] for seamless
/// shared-element morphing.
class OsHomeScreenPreview extends StatelessWidget {
  final OsHomeShell shell;
  final AppIconVariant variant;
  final bool isDark;
  final GlobalKey theaverSlotKey;
  final bool showTheaverIcon;
  final ValueListenable<Offset> gyroTiltListenable;
  final VoidCallback onDismiss;

  const OsHomeScreenPreview({
    super.key,
    required this.shell,
    required this.variant,
    required this.isDark,
    required this.theaverSlotKey,
    required this.showTheaverIcon,
    required this.gyroTiltListenable,
    required this.onDismiss,
  });

  @override
  Widget build(BuildContext context) {
    final isRu = Localizations.localeOf(context).languageCode == 'ru';
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onDismiss,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // 1. OS-authentic late-2026 wallpaper with subtle gyroscope parallax
          ClipRect(
            child: ValueListenableBuilder<Offset>(
              valueListenable: gyroTiltListenable,
              builder: (context, tilt, child) {
                return Transform.scale(
                  scale: 1.07,
                  child: Transform.translate(
                    offset: Offset(
                      (tilt.dy * 56.0).clamp(-16.0, 16.0),
                      (-tilt.dx * 56.0).clamp(-16.0, 16.0),
                    ),
                    child: child,
                  ),
                );
              },
              child: RepaintBoundary(
                child: CustomPaint(
                  painter: _OsWallpaperPainter(
                    shell: shell,
                    isDark: isDark,
                  ),
                  size: Size.infinite,
                ),
              ),
            ),
          ),

          // 2. Shell-specific realistic desktop / home screen chrome & icons
          LayoutBuilder(
            builder: (context, constraints) {
              switch (shell) {
                case OsHomeShell.macOs:
                  return _buildMacOsDesktop(context, constraints, isRu);
                case OsHomeShell.windows11:
                  return _buildWindows11Desktop(context, constraints, isRu);
                case OsHomeShell.ubuntu:
                  return _buildUbuntuDesktop(context, constraints, isRu);
                case OsHomeShell.ipadOs:
                  return _buildIpadOsHome(context, constraints, isRu);
                case OsHomeShell.ios:
                  return _buildIosHome(context, constraints, isRu);
                case OsHomeShell.pixel:
                  return _buildPixelHome(context, constraints, isRu);
                case OsHomeShell.hyperOs:
                  return _buildHyperOsHome(context, constraints, isRu);
                case OsHomeShell.harmonyOs:
                  return _buildHarmonyOsHome(context, constraints, isRu);
                case OsHomeShell.oneUi:
                  return _buildOneUiHome(context, constraints, isRu);
                case OsHomeShell.colorOs:
                  return _buildColorOsHome(context, constraints, isRu);
              }
            },
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Shared Helpers
  // ---------------------------------------------------------------------------

  bool get _isApple =>
      shell == OsHomeShell.ios ||
      shell == OsHomeShell.ipadOs ||
      shell == OsHomeShell.macOs;

  String _timeString() {
    final now = DateTime.now();
    final hh = now.hour.toString().padLeft(2, '0');
    final mm = now.minute.toString().padLeft(2, '0');
    return '$hh:$mm';
  }

  String _dateLabel(bool isRu) {
    final now = DateTime.now();
    const ruDays = ['Пн', 'Вт', 'Ср', 'Чт', 'Пт', 'Сб', 'Вс'];
    const enDays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    const ruMonths = [
      'янв', 'фев', 'мар', 'апр', 'мая', 'июн',
      'июл', 'авг', 'сен', 'окт', 'ноя', 'дек',
    ];
    const enMonths = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    final wd = isRu ? ruDays[now.weekday - 1] : enDays[now.weekday - 1];
    final mo = isRu ? ruMonths[now.month - 1] : enMonths[now.month - 1];
    return '$wd, ${now.day} $mo';
  }

  String _shortWeekday(bool isRu) {
    final now = DateTime.now();
    const ru = ['ПОНЕДЕЛЬНИК', 'ВТОРНИК', 'СРЕДА', 'ЧЕТВЕРГ', 'ПЯТНИЦА', 'СУББОТА', 'ВОСКРЕСЕНЬЕ'];
    const en = ['MONDAY', 'TUESDAY', 'WEDNESDAY', 'THURSDAY', 'FRIDAY', 'SATURDAY', 'SUNDAY'];
    return isRu ? ru[now.weekday - 1] : en[now.weekday - 1];
  }

  bool get _usesDarkHomeChrome => !isDark && shell == OsHomeShell.colorOs;

  Color get _labelColor =>
      _usesDarkHomeChrome ? const Color(0xFF1C222D) : Colors.white;

  List<Shadow> get _labelShadows {
    if (_usesDarkHomeChrome) {
      return [
        Shadow(
          color: Colors.white.withValues(alpha: 0.72),
          blurRadius: 4,
          offset: const Offset(0, 1),
        ),
      ];
    }
    if (!isDark && shell == OsHomeShell.windows11) {
      return [
        Shadow(
          color: Colors.black.withValues(alpha: 0.72),
          blurRadius: 3.5,
          offset: const Offset(0, 1),
        ),
      ];
    }
    return [
      Shadow(
        color: Colors.black.withValues(alpha: isDark ? 0.62 : 0.48),
        blurRadius: 5,
        offset: const Offset(0, 1),
      ),
    ];
  }

  Widget _buildTheaverSlot({
    required double size,
    bool showLabel = true,
    bool showShadow = true,
    bool runningDotBottom = false,
    bool runningDotLeft = false,
  }) {
    final Widget iconCore = SizedBox(
      key: theaverSlotKey,
      width: size,
      height: size,
      child: showTheaverIcon
          ? OsIconClip(
              shell: shell,
              size: size,
              showShadow: showShadow,
              darkSurfaceRim: isDark && _isApple,
              liquidGlassRim: _isApple,
              child: Image.asset(
                variant.assetPath,
                fit: BoxFit.cover,
                filterQuality: FilterQuality.high,
                gaplessPlayback: true,
              ),
            )
          : const SizedBox.shrink(),
    );

    if (runningDotLeft) {
      // Full-width stack so Theaver stays pixel-aligned vertically with all other Ubuntu dock icons.
      return SizedBox(
        width: double.infinity,
        height: size,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Positioned(
              left: 3,
              child: Container(
                width: 4.5,
                height: 4.5,
                decoration: const BoxDecoration(
                  color: Color(0xFFE95420),
                  shape: BoxShape.circle,
                ),
              ),
            ),
            iconCore,
          ],
        ),
      );
    }

    if (runningDotBottom) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          iconCore,
          const SizedBox(height: 3),
          Container(
            width: 4,
            height: 4,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.88),
              shape: BoxShape.circle,
            ),
          ),
        ],
      );
    }

    if (!showLabel) return iconCore;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        iconCore,
        const SizedBox(height: 5),
        Text(
          'Theaver',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: _labelColor,
            fontSize: 11.5,
            fontWeight: FontWeight.w500,
            shadows: _labelShadows,
          ),
        ),
      ],
    );
  }

  Widget _appTile({
    required OsStandardAppKind kind,
    required String label,
    required double size,
    bool showLabel = true,
  }) {
    final icon = OsStandardAppIcon(
      kind: kind,
      shell: shell,
      size: size,
      isDark: isDark,
    );
    if (!showLabel) return icon;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        icon,
        const SizedBox(height: 5),
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: _labelColor,
            fontSize: 11.5,
            fontWeight: FontWeight.w500,
            shadows: _labelShadows,
          ),
        ),
      ],
    );
  }

  Widget _mobileRow(List<Widget> tiles) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final t in tiles) Expanded(child: Center(child: t)),
      ],
    );
  }

  Widget _pageDots(int count, int active) {
    final dotBase = _usesDarkHomeChrome ? const Color(0xFF1C222D) : Colors.white;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: List.generate(count, (i) {
        final selected = i == active;
        return Container(
          width: selected ? 7 : 6,
          height: selected ? 7 : 6,
          margin: const EdgeInsets.symmetric(horizontal: 3.5),
          decoration: BoxDecoration(
            color: dotBase.withValues(alpha: selected ? 0.92 : 0.36),
            shape: BoxShape.circle,
          ),
        );
      }),
    );
  }

  Widget _homeGestureBar({double width = 128}) {
    final barBase = _usesDarkHomeChrome ? const Color(0xFF1C222D) : Colors.white;
    return Container(
      width: width,
      height: 4.5,
      decoration: BoxDecoration(
        color: barBase.withValues(alpha: _usesDarkHomeChrome ? 0.65 : 0.84),
        borderRadius: BorderRadius.circular(3),
      ),
    );
  }

  Widget _glassCard({
    required Widget child,
    double radius = 22,
    EdgeInsetsGeometry padding = const EdgeInsets.all(14),
    Color? tint,
    double blur = 18,
    bool liquidGlass = false,
  }) {
    final bg = tint ??
        (isDark
            ? Colors.black.withValues(alpha: liquidGlass ? 0.28 : 0.34)
            : Colors.white.withValues(alpha: liquidGlass ? 0.26 : 0.34));
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: blur, sigmaY: blur),
        child: Container(
          padding: padding,
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(radius),
            border: Border.all(
              color: Colors.white.withValues(
                alpha: liquidGlass
                    ? (isDark ? 0.30 : 0.54)
                    : (isDark ? 0.16 : 0.36),
              ),
              width: liquidGlass ? 1.0 : 0.8,
            ),
          ),
          foregroundDecoration: liquidGlass
              ? BoxDecoration(
                  borderRadius: BorderRadius.circular(radius),
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      Colors.white.withValues(alpha: isDark ? 0.14 : 0.24),
                      Colors.white.withValues(alpha: 0.0),
                      Colors.white.withValues(alpha: isDark ? 0.07 : 0.12),
                    ],
                  ),
                )
              : null,
          child: child,
        ),
      ),
    );
  }

  Widget _googleSearchPill({
    required bool isRu,
    Color? bgColor,
    Color? iconColor,
    bool showAiMode = false,
  }) {
    final fill = bgColor ??
        (isDark
            ? const Color(0xFF1F232D).withValues(alpha: 0.84)
            : Colors.white.withValues(alpha: 0.88));
    final fg = iconColor ??
        (isDark ? Colors.white.withValues(alpha: 0.88) : const Color(0xFF3C4043));
    return Container(
      height: 46,
      padding: const EdgeInsets.symmetric(horizontal: 15),
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(
          color: Colors.white.withValues(alpha: isDark ? 0.12 : 0.40),
          width: 0.7,
        ),
      ),
      child: Row(
        children: [
          const Text(
            'G',
            style: TextStyle(
              color: Color(0xFF4285F4),
              fontSize: 20,
              fontWeight: FontWeight.w800,
              height: 1.0,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              isRu ? 'Поиск Google' : 'Search',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: fg.withValues(alpha: 0.56),
                fontSize: 13.5,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          if (showAiMode) ...[
            Icon(Icons.auto_awesome_rounded, color: fg, size: 18),
            const SizedBox(width: 11),
          ],
          Icon(Icons.mic_none_rounded, color: fg, size: 19),
          const SizedBox(width: 11),
          Icon(Icons.center_focus_weak_rounded, color: fg, size: 18),
        ],
      ),
    );
  }

  double _mobileIconSize(BoxConstraints c) {
    final s = ((c.maxWidth - 72) / 4.8).clamp(48.0, 62.0);
    return c.maxHeight < 680 ? math.min(s, 52.0) : s;
  }

  // ---------------------------------------------------------------------------
  // 1. Apple iOS 26 / 27 (Liquid Glass)
  // ---------------------------------------------------------------------------

  Widget _buildIosHome(
    BuildContext context,
    BoxConstraints c,
    bool isRu,
  ) {
    final iconSize = _mobileIconSize(c);
    final compact = c.maxHeight < 710;
    return SafeArea(
      child: Column(
        children: [
          SizedBox(height: compact ? 8 : 16),
          // 2x2 iOS 26 Liquid Glass Widgets row (Weather + Calendar)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Row(
              children: [
                Expanded(
                  child: AspectRatio(
                    aspectRatio: compact ? 1.24 : 1.08,
                    child: _glassCard(
                      radius: 24,
                      liquidGlass: true,
                      tint: isDark
                          ? const Color(0xFF0E2547).withValues(alpha: 0.58)
                          : const Color(0xFF2B7CEB).withValues(alpha: 0.56),
                      padding: const EdgeInsets.all(13),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            isRu ? 'Москва' : 'Cupertino',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const Spacer(),
                          const FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text(
                              '21°',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 34,
                                fontWeight: FontWeight.w300,
                                height: 1.0,
                              ),
                            ),
                          ),
                          const Spacer(),
                          Row(
                            children: [
                              const Icon(
                                Icons.wb_sunny_rounded,
                                color: Color(0xFFFFD60A),
                                size: 14,
                              ),
                              const SizedBox(width: 4),
                              Flexible(
                                child: Text(
                                  isRu ? 'Ясно · 24°/14°' : 'Sunny · 24°/14°',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: Colors.white.withValues(alpha: 0.90),
                                    fontSize: 11,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: AspectRatio(
                    aspectRatio: compact ? 1.24 : 1.08,
                    child: _glassCard(
                      radius: 24,
                      liquidGlass: true,
                      tint: isDark
                          ? const Color(0xFF181A22).withValues(alpha: 0.68)
                          : Colors.white.withValues(alpha: 0.72),
                      padding: const EdgeInsets.all(13),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _shortWeekday(isRu),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Color(0xFFFF3B30),
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.3,
                            ),
                          ),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text(
                              '${DateTime.now().day}',
                              style: TextStyle(
                                color: isDark
                                    ? Colors.white
                                    : const Color(0xFF1C1C1E),
                                fontSize: 28,
                                fontWeight: FontWeight.w500,
                                height: 1.08,
                              ),
                            ),
                          ),
                          const Spacer(),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFF0A84FF)
                                  .withValues(alpha: isDark ? 0.24 : 0.14),
                              borderRadius: BorderRadius.circular(8),
                              border: const Border(
                                left: BorderSide(
                                  color: Color(0xFF0A84FF),
                                  width: 2.5,
                                ),
                              ),
                            ),
                            child: Text(
                              isRu ? 'Дизайн-ревью' : 'Design Sync',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: isDark
                                    ? Colors.white.withValues(alpha: 0.92)
                                    : const Color(0xFF1C1C1E),
                                fontSize: 10.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),

          SizedBox(height: compact ? 14 : 20),

          // 4-column iOS 26 Liquid Glass App Grid
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Column(
              children: [
                _mobileRow([
                  _appTile(
                    kind: OsStandardAppKind.photos,
                    label: isRu ? 'Фото' : 'Photos',
                    size: iconSize,
                  ),
                  _appTile(
                    kind: OsStandardAppKind.camera,
                    label: isRu ? 'Камера' : 'Camera',
                    size: iconSize,
                  ),
                  _buildTheaverSlot(size: iconSize),
                  _appTile(
                    kind: OsStandardAppKind.maps,
                    label: isRu ? 'Карты' : 'Maps',
                    size: iconSize,
                  ),
                ]),
                SizedBox(height: compact ? 12 : 16),
                _mobileRow([
                  _appTile(
                    kind: OsStandardAppKind.clock,
                    label: isRu ? 'Часы' : 'Clock',
                    size: iconSize,
                  ),
                  _appTile(
                    kind: OsStandardAppKind.weather,
                    label: isRu ? 'Погода' : 'Weather',
                    size: iconSize,
                  ),
                  _appTile(
                    kind: OsStandardAppKind.notes,
                    label: isRu ? 'Заметки' : 'Notes',
                    size: iconSize,
                  ),
                  _appTile(
                    kind: OsStandardAppKind.mail,
                    label: isRu ? 'Почта' : 'Mail',
                    size: iconSize,
                  ),
                ]),
                if (!compact) ...[
                  const SizedBox(height: 16),
                  _mobileRow([
                    _appTile(
                      kind: OsStandardAppKind.calendar,
                      label: isRu ? 'Календарь' : 'Calendar',
                      size: iconSize,
                    ),
                    _appTile(
                      kind: OsStandardAppKind.store,
                      label: 'App Store',
                      size: iconSize,
                    ),
                    _appTile(
                      kind: OsStandardAppKind.facetime,
                      label: 'FaceTime',
                      size: iconSize,
                    ),
                    _appTile(
                      kind: OsStandardAppKind.settings,
                      label: isRu ? 'Настройки' : 'Settings',
                      size: iconSize,
                    ),
                  ]),
                ],
              ],
            ),
          ),

          const Spacer(),

          // iOS 26 Liquid Glass Search Pill
          _glassCard(
            radius: 18,
            liquidGlass: true,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.search_rounded,
                  size: 13.5,
                  color: Colors.white.withValues(alpha: 0.92),
                ),
                const SizedBox(width: 5),
                Text(
                  isRu ? 'Поиск' : 'Search',
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.94),
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          // iOS 26 Floating Liquid Glass 4-Icon Dock
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: _glassCard(
              radius: 30,
              liquidGlass: true,
              blur: 24,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  _appTile(
                    kind: OsStandardAppKind.phone,
                    label: '',
                    size: iconSize,
                    showLabel: false,
                  ),
                  _appTile(
                    kind: OsStandardAppKind.safari,
                    label: '',
                    size: iconSize,
                    showLabel: false,
                  ),
                  _appTile(
                    kind: OsStandardAppKind.messages,
                    label: '',
                    size: iconSize,
                    showLabel: false,
                  ),
                  _appTile(
                    kind: OsStandardAppKind.music,
                    label: '',
                    size: iconSize,
                    showLabel: false,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          _homeGestureBar(),
          const SizedBox(height: 6),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // 2. Apple iPadOS 26 / 27 (Landscape 6-Column Liquid Glass)
  // ---------------------------------------------------------------------------

  Widget _buildIpadOsHome(
    BuildContext context,
    BoxConstraints c,
    bool isRu,
  ) {
    final bool landscape = c.maxWidth >= c.maxHeight;
    final int cols = landscape ? 6 : 4;
    final double iconSize = landscape ? 56.0 : 58.0;
    final double dockIconSize = landscape ? 48.0 : 50.0;

    return SafeArea(
      child: Column(
        children: [
          const SizedBox(height: 18),
          // Top iPadOS 26 3-block Widget Row (Weather/Clock + Photos + Calendar)
          Padding(
            padding: EdgeInsets.symmetric(horizontal: landscape ? 44 : 28),
            child: SizedBox(
              height: landscape ? 176 : 156,
              child: Row(
                children: [
                  // Left: 2x1 Weather Liquid Glass Widget
                  Expanded(
                    flex: 2,
                    child: _glassCard(
                      radius: 24,
                      liquidGlass: true,
                      tint: isDark
                          ? const Color(0xFF10284A).withValues(alpha: 0.62)
                          : const Color(0xFF2882EB).withValues(alpha: 0.56),
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  isRu ? 'Москва' : 'San Francisco',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              const Icon(
                                Icons.wb_sunny_rounded,
                                color: Color(0xFFFFD60A),
                                size: 22,
                              ),
                            ],
                          ),
                          const Spacer(),
                          const Text(
                            '21°',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 42,
                              fontWeight: FontWeight.w300,
                              height: 1.0,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            isRu
                                ? 'Преимущественно ясно · 24° / 14°'
                                : 'Mostly Sunny · H:24° L:14°',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.88),
                              fontSize: 11.5,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 16),
                  // Center: 2x2 Scenic Photos Liquid Glass Widget
                  if (landscape) ...[
                    Expanded(
                      flex: 2,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(24),
                        child: Container(
                          decoration: BoxDecoration(
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.36),
                              width: 1.0,
                            ),
                            borderRadius: BorderRadius.circular(24),
                          ),
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              CustomPaint(
                                painter: _MiniScenicPhotoPainter(isDark: isDark),
                              ),
                              DecoratedBox(
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    begin: Alignment.topCenter,
                                    end: Alignment.bottomCenter,
                                    colors: [
                                      Colors.transparent,
                                      Colors.transparent,
                                      Colors.black.withValues(alpha: 0.56),
                                    ],
                                    stops: const [0.0, 0.45, 1.0],
                                  ),
                                ),
                              ),
                              Padding(
                                padding: const EdgeInsets.all(14),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Spacer(),
                                    Text(
                                      isRu ? 'Избранное' : 'Featured Photo',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: Colors.white.withValues(alpha: 0.96),
                                        fontSize: 14,
                                        fontWeight: FontWeight.w700,
                                        shadows: _labelShadows,
                                      ),
                                    ),
                                    Text(
                                      _dateLabel(isRu),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: Colors.white.withValues(alpha: 0.84),
                                        fontSize: 11.5,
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
                    const SizedBox(width: 16),
                  ],
                  // Right: Calendar Agenda Card
                  Expanded(
                    flex: 2,
                    child: _glassCard(
                      radius: 24,
                      liquidGlass: true,
                      tint: isDark
                          ? const Color(0xFF181A22).withValues(alpha: 0.70)
                          : Colors.white.withValues(alpha: 0.78),
                      padding: const EdgeInsets.all(15),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _shortWeekday(isRu),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Color(0xFFFF3B30),
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          Text(
                            '${DateTime.now().day}',
                            style: TextStyle(
                              color: isDark
                                  ? Colors.white
                                  : const Color(0xFF1C1C1E),
                              fontSize: 30,
                              fontWeight: FontWeight.w500,
                              height: 1.05,
                            ),
                          ),
                          const Spacer(),
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFF0A84FF)
                                  .withValues(alpha: isDark ? 0.25 : 0.14),
                              borderRadius: BorderRadius.circular(8),
                              border: const Border(
                                left: BorderSide(
                                  color: Color(0xFF0A84FF),
                                  width: 2.5,
                                ),
                              ),
                            ),
                            child: Text(
                              isRu ? 'Встреча команды · 14:00' : 'Team Sync · 2:00 PM',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: isDark
                                    ? Colors.white
                                    : const Color(0xFF1C1C1E),
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                              ),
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

          const SizedBox(height: 24),

          // 6-column x 2 rows iPadOS 26 App Grid
          Padding(
            padding: EdgeInsets.symmetric(horizontal: landscape ? 44 : 24),
            child: Column(
              children: [
                _mobileRow([
                  _appTile(
                    kind: OsStandardAppKind.facetime,
                    label: 'FaceTime',
                    size: iconSize,
                  ),
                  _appTile(
                    kind: OsStandardAppKind.calendar,
                    label: isRu ? 'Календарь' : 'Calendar',
                    size: iconSize,
                  ),
                  _appTile(
                    kind: OsStandardAppKind.photos,
                    label: isRu ? 'Фото' : 'Photos',
                    size: iconSize,
                  ),
                  _buildTheaverSlot(size: iconSize),
                  if (cols >= 6) ...[
                    _appTile(
                      kind: OsStandardAppKind.camera,
                      label: isRu ? 'Камера' : 'Camera',
                      size: iconSize,
                    ),
                    _appTile(
                      kind: OsStandardAppKind.clock,
                      label: isRu ? 'Часы' : 'Clock',
                      size: iconSize,
                    ),
                  ],
                ]),
                const SizedBox(height: 20),
                _mobileRow([
                  _appTile(
                    kind: OsStandardAppKind.maps,
                    label: isRu ? 'Карты' : 'Maps',
                    size: iconSize,
                  ),
                  _appTile(
                    kind: OsStandardAppKind.notes,
                    label: isRu ? 'Заметки' : 'Notes',
                    size: iconSize,
                  ),
                  _appTile(
                    kind: OsStandardAppKind.files,
                    label: isRu ? 'Файлы' : 'Files',
                    size: iconSize,
                  ),
                  _appTile(
                    kind: OsStandardAppKind.music,
                    label: isRu ? 'Музыка' : 'Music',
                    size: iconSize,
                  ),
                  if (cols >= 6) ...[
                    _appTile(
                      kind: OsStandardAppKind.store,
                      label: 'App Store',
                      size: iconSize,
                    ),
                    _appTile(
                      kind: OsStandardAppKind.settings,
                      label: isRu ? 'Настройки' : 'Settings',
                      size: iconSize,
                    ),
                  ],
                ]),
              ],
            ),
          ),

          const Spacer(),
          _pageDots(2, 0),
          const SizedBox(height: 14),

          // Centered iPadOS 26 Floating Liquid Glass Dock (7 apps + divider + App Library)
          _glassCard(
            radius: 28,
            liquidGlass: true,
            blur: 26,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _appTile(
                  kind: OsStandardAppKind.safari,
                  label: '',
                  size: dockIconSize,
                  showLabel: false,
                ),
                const SizedBox(width: 14),
                _appTile(
                  kind: OsStandardAppKind.messages,
                  label: '',
                  size: dockIconSize,
                  showLabel: false,
                ),
                const SizedBox(width: 14),
                _appTile(
                  kind: OsStandardAppKind.mail,
                  label: '',
                  size: dockIconSize,
                  showLabel: false,
                ),
                const SizedBox(width: 14),
                _appTile(
                  kind: OsStandardAppKind.music,
                  label: '',
                  size: dockIconSize,
                  showLabel: false,
                ),
                const SizedBox(width: 14),
                _appTile(
                  kind: OsStandardAppKind.files,
                  label: '',
                  size: dockIconSize,
                  showLabel: false,
                ),
                if (landscape) ...[
                  const SizedBox(width: 14),
                  _appTile(
                    kind: OsStandardAppKind.notes,
                    label: '',
                    size: dockIconSize,
                    showLabel: false,
                  ),
                  const SizedBox(width: 14),
                  _appTile(
                    kind: OsStandardAppKind.settings,
                    label: '',
                    size: dockIconSize,
                    showLabel: false,
                  ),
                ],
                Container(
                  width: 1,
                  height: dockIconSize * 0.72,
                  margin: const EdgeInsets.symmetric(horizontal: 14),
                  color: Colors.white.withValues(alpha: 0.34),
                ),
                // App Library 2x2 mini icon folder
                Container(
                  width: dockIconSize,
                  height: dockIconSize,
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.22),
                    borderRadius: BorderRadius.circular(13),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.35),
                      width: 0.7,
                    ),
                  ),
                  child: const Column(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          _MiniAppDot(Color(0xFF38BDF8)),
                          _MiniAppDot(Color(0xFF4ADE80)),
                        ],
                      ),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          _MiniAppDot(Color(0xFFFF6B6B)),
                          _MiniAppDot(Color(0xFFFACC15)),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          _homeGestureBar(width: 210),
          const SizedBox(height: 6),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // 3. Apple macOS 26 Tahoe / 27 (Transparent Menu Bar + Liquid Glass Dock)
  // ---------------------------------------------------------------------------

  Widget _buildMacOsDesktop(
    BuildContext context,
    BoxConstraints c,
    bool isRu,
  ) {
    final double dockIcon = (c.maxWidth / 22).clamp(42.0, 54.0);
    final bool wide = c.maxWidth >= 780;
    const Color menuFg = Colors.white;
    final List<Shadow> menuShadows = [
      Shadow(
        color: Colors.black.withValues(alpha: isDark ? 0.55 : 0.38),
        blurRadius: 4,
        offset: const Offset(0, 1),
      ),
    ];

    return Column(
      children: [
        // macOS 26 Tahoe: 100% transparent floating top menu bar!
        Container(
          height: 28,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Row(
            children: [
              const _AppleLogoMark(size: 13.5, color: menuFg),
              const SizedBox(width: 14),
              Text(
                'Finder',
                style: TextStyle(
                  color: menuFg,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  shadows: menuShadows,
                ),
              ),
              if (wide) ...[
                for (final item in isRu
                    ? const ['Файл', 'Правка', 'Вид', 'Переход', 'Окно', 'Справка']
                    : const ['File', 'Edit', 'View', 'Go', 'Window', 'Help']) ...[
                  const SizedBox(width: 14),
                  Text(
                    item,
                    style: TextStyle(
                      color: menuFg.withValues(alpha: 0.94),
                      fontSize: 12.5,
                      fontWeight: FontWeight.w500,
                      shadows: menuShadows,
                    ),
                  ),
                ],
              ],
              const Spacer(),
              const Icon(Icons.search_rounded, size: 15, color: menuFg),
              const SizedBox(width: 12),
              const Icon(Icons.tune_rounded, size: 15, color: menuFg),
              const SizedBox(width: 12),
              const Icon(Icons.wifi_rounded, size: 15, color: menuFg),
              const SizedBox(width: 12),
              const Icon(Icons.battery_full_rounded, size: 15, color: menuFg),
              const SizedBox(width: 12),
              Text(
                '${_dateLabel(isRu)}  ${_timeString()}',
                style: TextStyle(
                  color: menuFg,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  shadows: menuShadows,
                ),
              ),
            ],
          ),
        ),

        // Desktop body: Left Liquid Glass widgets
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 18, 24, 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (wide)
                  SizedBox(
                    width: 268,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: _glassCard(
                                radius: 20,
                                liquidGlass: true,
                                tint: isDark
                                    ? const Color(0xFF161A26).withValues(alpha: 0.66)
                                    : Colors.white.withValues(alpha: 0.72),
                                padding: const EdgeInsets.all(13),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      _shortWeekday(isRu),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: Color(0xFFFF3B30),
                                        fontSize: 9.5,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      '${DateTime.now().day}',
                                      style: TextStyle(
                                        color: isDark
                                            ? Colors.white
                                            : const Color(0xFF1C1C1E),
                                        fontSize: 30,
                                        fontWeight: FontWeight.w400,
                                        height: 1.05,
                                      ),
                                    ),
                                    const SizedBox(height: 6),
                                    Text(
                                      isRu ? 'Нет событий' : 'No more events',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: (isDark
                                                ? Colors.white
                                                : const Color(0xFF1C1C1E))
                                            .withValues(alpha: 0.68),
                                        fontSize: 10.5,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: _glassCard(
                                radius: 20,
                                liquidGlass: true,
                                tint: isDark
                                    ? const Color(0xFF10284E).withValues(alpha: 0.68)
                                    : const Color(0xFF287CE8).withValues(alpha: 0.68),
                                padding: const EdgeInsets.all(13),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      isRu ? 'Тахо' : 'Lake Tahoe',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    const Text(
                                      '18°',
                                      style: TextStyle(
                                        color: Colors.white,
                                        fontSize: 30,
                                        fontWeight: FontWeight.w300,
                                        height: 1.05,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Row(
                                      children: [
                                        const Icon(
                                          Icons.wb_sunny_rounded,
                                          size: 13,
                                          color: Color(0xFFFFD60A),
                                        ),
                                        const SizedBox(width: 4),
                                        Flexible(
                                          child: Text(
                                            isRu ? 'Ясно' : 'Clear',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              color: Colors.white
                                                  .withValues(alpha: 0.88),
                                              fontSize: 10.5,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                const Spacer(),
              ],
            ),
          ),
        ),

        // macOS 26 Tahoe Floating Liquid Glass Dock
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: _glassCard(
            radius: 22,
            liquidGlass: true,
            blur: 24,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _appTile(
                  kind: OsStandardAppKind.finder,
                  label: '',
                  size: dockIcon,
                  showLabel: false,
                ),
                const SizedBox(width: 10),
                _appTile(
                  kind: OsStandardAppKind.safari,
                  label: '',
                  size: dockIcon,
                  showLabel: false,
                ),
                const SizedBox(width: 10),
                _appTile(
                  kind: OsStandardAppKind.messages,
                  label: '',
                  size: dockIcon,
                  showLabel: false,
                ),
                const SizedBox(width: 10),
                _appTile(
                  kind: OsStandardAppKind.mail,
                  label: '',
                  size: dockIcon,
                  showLabel: false,
                ),
                if (wide) ...[
                  const SizedBox(width: 10),
                  _appTile(
                    kind: OsStandardAppKind.maps,
                    label: '',
                    size: dockIcon,
                    showLabel: false,
                  ),
                  const SizedBox(width: 10),
                  _appTile(
                    kind: OsStandardAppKind.photos,
                    label: '',
                    size: dockIcon,
                    showLabel: false,
                  ),
                  const SizedBox(width: 10),
                  _appTile(
                    kind: OsStandardAppKind.facetime,
                    label: '',
                    size: dockIcon,
                    showLabel: false,
                  ),
                  const SizedBox(width: 10),
                  _appTile(
                    kind: OsStandardAppKind.notes,
                    label: '',
                    size: dockIcon,
                    showLabel: false,
                  ),
                ],
                const SizedBox(width: 10),
                _buildTheaverSlot(
                  size: dockIcon,
                  showLabel: false,
                  runningDotBottom: true,
                ),
                const SizedBox(width: 10),
                _appTile(
                  kind: OsStandardAppKind.music,
                  label: '',
                  size: dockIcon,
                  showLabel: false,
                ),
                const SizedBox(width: 10),
                _appTile(
                  kind: OsStandardAppKind.store,
                  label: '',
                  size: dockIcon,
                  showLabel: false,
                ),
                const SizedBox(width: 10),
                _appTile(
                  kind: OsStandardAppKind.settings,
                  label: '',
                  size: dockIcon,
                  showLabel: false,
                ),
                Container(
                  width: 1,
                  height: dockIcon * 0.72,
                  margin: const EdgeInsets.symmetric(horizontal: 10),
                  color: Colors.white.withValues(alpha: 0.34),
                ),
                _appTile(
                  kind: OsStandardAppKind.trash,
                  label: '',
                  size: dockIcon,
                  showLabel: false,
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // 4. Microsoft Windows 11 (25H2 / 26H2 Bloom)
  // ---------------------------------------------------------------------------

  Widget _buildWindows11Desktop(
    BuildContext context,
    BoxConstraints c,
    bool isRu,
  ) {
    final bool wide = c.maxWidth >= 680;
    final Color barBg = isDark
        ? const Color(0xFF1A1E28).withValues(alpha: 0.86)
        : const Color(0xFFF3F7FD).withValues(alpha: 0.86);
    final Color barFg = isDark ? Colors.white : const Color(0xFF1A1D24);
    final now = DateTime.now();
    final dateStr =
        '${now.day.toString().padLeft(2, '0')}.${now.month.toString().padLeft(2, '0')}.${now.year}';

    return Column(
      children: [
        // Top-left Windows 11 Desktop Shortcuts column
        Expanded(
          child: Align(
            alignment: Alignment.topLeft,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 18, 18, 18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  SizedBox(
                    width: 78,
                    child: _appTile(
                      kind: OsStandardAppKind.trash,
                      label: isRu ? 'Корзина' : 'Recycle Bin',
                      size: 46,
                    ),
                  ),
                  const SizedBox(height: 18),
                  SizedBox(
                    width: 78,
                    child: _appTile(
                      kind: OsStandardAppKind.edge,
                      label: 'Edge',
                      size: 46,
                    ),
                  ),
                  const SizedBox(height: 18),
                  SizedBox(
                    width: 78,
                    child: _buildTheaverSlot(size: 46),
                  ),
                ],
              ),
            ),
          ),
        ),

        // Windows 11 Centered Frosted Acrylic Taskbar (48px)
        ClipRect(
          child: BackdropFilter(
            filter: ui.ImageFilter.blur(sigmaX: 22, sigmaY: 22),
            child: Container(
              height: 48,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                color: barBg,
                border: Border(
                  top: BorderSide(
                    color: (isDark ? Colors.white : Colors.black)
                        .withValues(alpha: 0.12),
                    width: 0.8,
                  ),
                ),
              ),
              child: Row(
                children: [
                  // Far Left: Windows 11 Live Weather Widgets Pill
                  Expanded(
                    child: wide
                        ? Align(
                            alignment: Alignment.centerLeft,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  Icons.wb_sunny_rounded,
                                  color: Color(0xFFF59E0B),
                                  size: 20,
                                ),
                                const SizedBox(width: 8),
                                Flexible(
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        '21°C',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: barFg,
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w600,
                                          height: 1.1,
                                        ),
                                      ),
                                      Text(
                                        isRu ? 'Ясно' : 'Mostly sunny',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: barFg.withValues(alpha: 0.68),
                                          fontSize: 10.5,
                                          height: 1.1,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          )
                        : const SizedBox.shrink(),
                  ),

                  // Center Cluster: Start + Search Pill + Explorer + Edge + Store + Theaver
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _appTile(
                        kind: OsStandardAppKind.winStart,
                        label: '',
                        size: 26,
                        showLabel: false,
                      ),
                      const SizedBox(width: 10),
                      if (wide)
                        Container(
                          width: 148,
                          height: 30,
                          padding: const EdgeInsets.symmetric(horizontal: 11),
                          decoration: BoxDecoration(
                            color: isDark
                                ? Colors.white.withValues(alpha: 0.10)
                                : Colors.white.withValues(alpha: 0.82),
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(
                              color: (isDark ? Colors.white : Colors.black)
                                  .withValues(alpha: 0.12),
                              width: 0.7,
                            ),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                Icons.search_rounded,
                                size: 15,
                                color: barFg.withValues(alpha: 0.72),
                              ),
                              const SizedBox(width: 7),
                              Text(
                                isRu ? 'Поиск' : 'Search',
                                style: TextStyle(
                                  color: barFg.withValues(alpha: 0.66),
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        )
                      else
                        Icon(
                          Icons.search_rounded,
                          size: 20,
                          color: barFg.withValues(alpha: 0.85),
                        ),
                      const SizedBox(width: 11),
                      // Windows 11 Task View icon (overlapping dark/light rounded windows)
                      SizedBox(
                        width: 22,
                        height: 22,
                        child: CustomPaint(
                          painter: _WinTaskViewPainter(isDark: isDark),
                        ),
                      ),
                      const SizedBox(width: 11),
                      _appTile(
                        kind: OsStandardAppKind.files,
                        label: '',
                        size: 26,
                        showLabel: false,
                      ),
                      const SizedBox(width: 12),
                      _appTile(
                        kind: OsStandardAppKind.edge,
                        label: '',
                        size: 26,
                        showLabel: false,
                      ),
                      const SizedBox(width: 12),
                      _appTile(
                        kind: OsStandardAppKind.msStore,
                        label: '',
                        size: 26,
                        showLabel: false,
                      ),
                      const SizedBox(width: 12),
                      // Active running Theaver taskbar indicator
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: (isDark ? Colors.white : Colors.black)
                              .withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            OsIconClip(
                              shell: shell,
                              size: 24,
                              showShadow: false,
                              child: Image.asset(
                                variant.assetPath,
                                fit: BoxFit.cover,
                                gaplessPlayback: true,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Container(
                              width: 14,
                              height: 2.5,
                              decoration: BoxDecoration(
                                color: const Color(0xFF38BDF8),
                                borderRadius: BorderRadius.circular(2),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),

                  // Far Right: System Tray (Chevron + Quick Settings + Stacked Clock/Date + Bell)
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerRight,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (wide) ...[
                              Icon(
                                Icons.keyboard_arrow_up_rounded,
                                size: 16,
                                color: barFg.withValues(alpha: 0.78),
                              ),
                              const SizedBox(width: 8),
                              Icon(Icons.wifi_rounded, size: 15, color: barFg),
                              const SizedBox(width: 7),
                              Icon(
                                Icons.volume_up_rounded,
                                size: 15,
                                color: barFg,
                              ),
                              const SizedBox(width: 10),
                            ],
                            Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Text(
                                  _timeString(),
                                  style: TextStyle(
                                    color: barFg,
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                    height: 1.12,
                                  ),
                                ),
                                Text(
                                  dateStr,
                                  style: TextStyle(
                                    color: barFg.withValues(alpha: 0.80),
                                    fontSize: 10.5,
                                    height: 1.12,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(width: 8),
                            Icon(
                              Icons.notifications_none_rounded,
                              size: 15,
                              color: barFg.withValues(alpha: 0.82),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // 5. Canonical Ubuntu 26.04 LTS "Resolute Raccoon" (GNOME 50)
  // ---------------------------------------------------------------------------

  Widget _buildUbuntuDesktop(
    BuildContext context,
    BoxConstraints c,
    bool isRu,
  ) {
    final double dockIcon = (c.maxHeight / 17.5).clamp(34.0, 44.0);
    return Column(
      children: [
        // Slim solid black GNOME 50 Top Bar (28px)
        Container(
          height: 28,
          color: const Color(0xFF121214),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            children: [
              // GNOME workspace pill indicator (— •)
              Container(
                width: 24,
                height: 7,
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
              const SizedBox(width: 5),
              Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.42),
                  shape: BoxShape.circle,
                ),
              ),
              const Spacer(),
              Text(
                '${_dateLabel(isRu)}  ${_timeString()}',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const Spacer(),
              const Icon(Icons.wifi_rounded, size: 15, color: Colors.white),
              const SizedBox(width: 10),
              const Icon(Icons.volume_up_rounded, size: 15, color: Colors.white),
              const SizedBox(width: 10),
              const Icon(
                Icons.power_settings_new_rounded,
                size: 15,
                color: Colors.white,
              ),
            ],
          ),
        ),

        // Body: Left Full-Height Charcoal Ubuntu Dock + Bottom-Right Home Folder
        Expanded(
          child: Row(
            children: [
              Container(
                width: dockIcon + 22,
                color: const Color(0xFF1A171C).withValues(alpha: 0.78),
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Column(
                  children: [
                    _appTile(
                      kind: OsStandardAppKind.firefox,
                      label: '',
                      size: dockIcon,
                      showLabel: false,
                    ),
                    const SizedBox(height: 10),
                    _appTile(
                      kind: OsStandardAppKind.thunderbird,
                      label: '',
                      size: dockIcon,
                      showLabel: false,
                    ),
                    const SizedBox(height: 10),
                    _appTile(
                      kind: OsStandardAppKind.files,
                      label: '',
                      size: dockIcon,
                      showLabel: false,
                    ),
                    const SizedBox(height: 10),
                    _appTile(
                      kind: OsStandardAppKind.rhythmbox,
                      label: '',
                      size: dockIcon,
                      showLabel: false,
                    ),
                    const SizedBox(height: 10),
                    _appTile(
                      kind: OsStandardAppKind.libreoffice,
                      label: '',
                      size: dockIcon,
                      showLabel: false,
                    ),
                    const SizedBox(height: 10),
                    _appTile(
                      kind: OsStandardAppKind.store,
                      label: '',
                      size: dockIcon,
                      showLabel: false,
                    ),
                    const SizedBox(height: 10),
                    _buildTheaverSlot(
                      size: dockIcon,
                      showLabel: false,
                      runningDotLeft: true,
                    ),
                    const SizedBox(height: 10),
                    _appTile(
                      kind: OsStandardAppKind.ubuntuHelp,
                      label: '',
                      size: dockIcon,
                      showLabel: false,
                    ),
                    const Spacer(),
                    _appTile(
                      kind: OsStandardAppKind.trash,
                      label: '',
                      size: dockIcon * 0.88,
                      showLabel: false,
                    ),
                    const SizedBox(height: 12),
                    _appTile(
                      kind: OsStandardAppKind.ubuntuApps,
                      label: '',
                      size: dockIcon * 0.86,
                      showLabel: false,
                    ),
                  ],
                ),
              ),
              // Desktop canvas with single bottom-right Home folder (Ubuntu 26.04 default)
              Expanded(
                child: Align(
                  alignment: Alignment.bottomRight,
                  child: Padding(
                    padding: const EdgeInsets.all(22),
                    child: SizedBox(
                      width: 68,
                      child: _appTile(
                        kind: OsStandardAppKind.ubuntuHome,
                        label: isRu ? 'Домашняя' : 'Home',
                        size: 46,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // 6. Google Pixel Android 17 (Material 3 Expressive Pixel Launcher)
  // ---------------------------------------------------------------------------

  Widget _buildPixelHome(
    BuildContext context,
    BoxConstraints c,
    bool isRu,
  ) {
    final iconSize = _mobileIconSize(c);
    final compact = c.maxHeight < 710;
    final Color m3Surface =
        isDark ? const Color(0xFF2B3527) : const Color(0xFFEFEBD2);
    final Color m3OnSurface =
        isDark ? const Color(0xFFE8EDDF) : const Color(0xFF202A1D);
    final Color m3AccentPill =
        isDark ? const Color(0xFF473A30) : const Color(0xFFF6D9C6);

    return SafeArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(height: compact ? 12 : 20),
          // Top-left plain floating At a Glance (NO card backdrop)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _dateLabel(isRu),
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 21,
                    fontWeight: FontWeight.w500,
                    shadows: _labelShadows,
                  ),
                ),
                const SizedBox(height: 4),
                Row(
                  children: [
                    const Icon(
                      Icons.wb_sunny_rounded,
                      color: Color(0xFFF59E0B),
                      size: 18,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      '22°C',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.94),
                        fontSize: 15,
                        fontWeight: FontWeight.w500,
                        shadows: _labelShadows,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),

          SizedBox(height: compact ? 14 : 22),

          // Material 3 Expressive Widgets Row: Asymmetrical Pebble Weather + Gemini Card
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: SizedBox(
              height: compact ? 132 : 154,
              child: Row(
                children: [
                  // Left 2x2: Organic asymmetrical pebble Weather widget
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.all(15),
                      decoration: BoxDecoration(
                        color: m3Surface,
                        borderRadius: const BorderRadius.only(
                          topLeft: Radius.circular(42),
                          topRight: Radius.circular(24),
                          bottomLeft: Radius.circular(26),
                          bottomRight: Radius.circular(46),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  '22°',
                                  style: TextStyle(
                                    color: m3OnSurface,
                                    fontSize: 34,
                                    fontWeight: FontWeight.w600,
                                    height: 1.0,
                                  ),
                                ),
                              ),
                              Container(
                                width: 32,
                                height: 32,
                                decoration: BoxDecoration(
                                  color: const Color(0xFFFBBF24),
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: const Color(0xFFEA580C),
                                    width: 1.6,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const Spacer(),
                          Text(
                            isRu ? 'Ясно' : 'Sunny',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: m3OnSurface.withValues(alpha: 0.80),
                              fontSize: 12.5,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 14),
                  // Right 2x2: Gemini Widget (Ask Gemini pill + Video & Live sub-tiles)
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: m3Surface,
                        borderRadius: BorderRadius.circular(28),
                      ),
                      child: Column(
                        children: [
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 9,
                            ),
                            decoration: BoxDecoration(
                              color: m3AccentPill,
                              borderRadius: BorderRadius.circular(18),
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  Icons.auto_awesome_rounded,
                                  size: 14,
                                  color: m3OnSurface,
                                ),
                                const SizedBox(width: 5),
                                Flexible(
                                  child: Text(
                                    isRu ? 'Спросить Gemini' : 'Ask Gemini',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: m3OnSurface,
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const Spacer(),
                          Row(
                            children: [
                              Expanded(
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 10,
                                  ),
                                  decoration: BoxDecoration(
                                    color: m3OnSurface.withValues(alpha: 0.08),
                                    borderRadius: BorderRadius.circular(16),
                                  ),
                                  child: Icon(
                                    Icons.videocam_outlined,
                                    size: 18,
                                    color: m3OnSurface,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 10,
                                  ),
                                  decoration: BoxDecoration(
                                    color: m3OnSurface.withValues(alpha: 0.08),
                                    borderRadius: BorderRadius.circular(16),
                                  ),
                                  child: Icon(
                                    Icons.graphic_eq_rounded,
                                    size: 18,
                                    color: m3OnSurface,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),

          SizedBox(height: compact ? 16 : 22),

          // 4-column Circular Icon Grid
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Column(
              children: [
                _mobileRow([
                  _appTile(
                    kind: OsStandardAppKind.store,
                    label: 'Play Store',
                    size: iconSize,
                  ),
                  _appTile(
                    kind: OsStandardAppKind.gmail,
                    label: 'Gmail',
                    size: iconSize,
                  ),
                  _appTile(
                    kind: OsStandardAppKind.photos,
                    label: isRu ? 'Фото' : 'Photos',
                    size: iconSize,
                  ),
                  _appTile(
                    kind: OsStandardAppKind.youtube,
                    label: 'YouTube',
                    size: iconSize,
                  ),
                ]),
                SizedBox(height: compact ? 14 : 18),
                _mobileRow([
                  _buildTheaverSlot(size: iconSize),
                  _appTile(
                    kind: OsStandardAppKind.maps,
                    label: isRu ? 'Карты' : 'Maps',
                    size: iconSize,
                  ),
                  _appTile(
                    kind: OsStandardAppKind.calendar,
                    label: isRu ? 'Календарь' : 'Calendar',
                    size: iconSize,
                  ),
                  _appTile(
                    kind: OsStandardAppKind.settings,
                    label: isRu ? 'Настройки' : 'Settings',
                    size: iconSize,
                  ),
                ]),
              ],
            ),
          ),

          const Spacer(),

          // Transparent 4-icon Dock (NO frosted bar behind it!)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: _mobileRow([
              _appTile(
                kind: OsStandardAppKind.phone,
                label: '',
                size: iconSize,
                showLabel: false,
              ),
              _appTile(
                kind: OsStandardAppKind.messages,
                label: '',
                size: iconSize,
                showLabel: false,
              ),
              _appTile(
                kind: OsStandardAppKind.chrome,
                label: '',
                size: iconSize,
                showLabel: false,
              ),
              _appTile(
                kind: OsStandardAppKind.camera,
                label: '',
                size: iconSize,
                showLabel: false,
              ),
            ]),
          ),

          const SizedBox(height: 16),

          // Google Search Pill BELOW the dock (with Android 17 AI Mode icon!)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: _googleSearchPill(
              isRu: isRu,
              bgColor: m3Surface,
              iconColor: m3OnSurface,
              showAiMode: true,
            ),
          ),
          const SizedBox(height: 12),
          Center(child: _homeGestureBar(width: 112)),
          const SizedBox(height: 6),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // 7. Xiaomi HyperOS 3 / HyperOS 4 ("Soft Light Glass")
  // ---------------------------------------------------------------------------

  Widget _buildHyperOsHome(
    BuildContext context,
    BoxConstraints c,
    bool isRu,
  ) {
    final iconSize = _mobileIconSize(c);
    final compact = c.maxHeight < 710;
    return SafeArea(
      child: Column(
        children: [
          SizedBox(height: compact ? 10 : 18),
          // HyperOS 3/4 centered date + bold digital clock
          Text(
            _dateLabel(isRu),
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.88),
              fontSize: 13.5,
              fontWeight: FontWeight.w500,
              shadows: _labelShadows,
            ),
          ),
          Text(
            _timeString(),
            style: TextStyle(
              color: Colors.white,
              fontSize: compact ? 46 : 54,
              fontWeight: FontWeight.w700,
              letterSpacing: -1.5,
              height: 1.05,
              shadows: _labelShadows,
            ),
          ),
          SizedBox(height: compact ? 12 : 18),

          // Soft Light Glass 2x1 Weather + 2x1 Calendar/Notes widgets
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18),
            child: Row(
              children: [
                Expanded(
                  child: _glassCard(
                    radius: 22,
                    tint: const Color(0xFF1F7AE0).withValues(alpha: 0.62),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.wb_sunny_rounded,
                          color: Color(0xFFFFD54F),
                          size: 26,
                        ),
                        const SizedBox(width: 10),
                        Flexible(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                '21°',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 20,
                                  fontWeight: FontWeight.w700,
                                  height: 1.05,
                                ),
                              ),
                              Text(
                                isRu ? 'Ясно' : 'Sunny',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: Colors.white.withValues(alpha: 0.86),
                                  fontSize: 11,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _glassCard(
                    radius: 22,
                    tint: isDark
                        ? Colors.black.withValues(alpha: 0.34)
                        : Colors.white.withValues(alpha: 0.72),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 30,
                          height: 30,
                          decoration: BoxDecoration(
                            color: const Color(0xFFFF6900),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Center(
                            child: Text(
                              '${DateTime.now().day}',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 15,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Flexible(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                isRu ? 'Календарь' : 'Calendar',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: isDark
                                      ? Colors.white
                                      : const Color(0xFF1C222D),
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              Text(
                                isRu ? 'Событий нет' : 'No events',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: (isDark
                                          ? Colors.white
                                          : const Color(0xFF1C222D))
                                      .withValues(alpha: 0.68),
                                  fontSize: 10.5,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),

          SizedBox(height: compact ? 16 : 22),

          // 4-column HyperOS 3/4 Squircle Icon Grid
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Column(
              children: [
                _mobileRow([
                  _appTile(
                    kind: OsStandardAppKind.photos,
                    label: isRu ? 'Галерея' : 'Gallery',
                    size: iconSize,
                  ),
                  _appTile(
                    kind: OsStandardAppKind.themes,
                    label: isRu ? 'Темы' : 'Themes',
                    size: iconSize,
                  ),
                  _buildTheaverSlot(size: iconSize),
                  _appTile(
                    kind: OsStandardAppKind.security,
                    label: isRu ? 'Безопасность' : 'Security',
                    size: iconSize,
                  ),
                ]),
                SizedBox(height: compact ? 14 : 18),
                _mobileRow([
                  _appTile(
                    kind: OsStandardAppKind.browser,
                    label: isRu ? 'Браузер' : 'Mi Browser',
                    size: iconSize,
                  ),
                  _appTile(
                    kind: OsStandardAppKind.notes,
                    label: isRu ? 'Заметки' : 'Notes',
                    size: iconSize,
                  ),
                  _appTile(
                    kind: OsStandardAppKind.clock,
                    label: isRu ? 'Часы' : 'Clock',
                    size: iconSize,
                  ),
                  _appTile(
                    kind: OsStandardAppKind.settings,
                    label: isRu ? 'Настройки' : 'Settings',
                    size: iconSize,
                  ),
                ]),
              ],
            ),
          ),

          const Spacer(),
          _pageDots(3, 1),
          const SizedBox(height: 12),

          // Subtle HyperOS Soft Light Glass Dock
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: _glassCard(
              radius: 26,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  _appTile(
                    kind: OsStandardAppKind.phone,
                    label: '',
                    size: iconSize,
                    showLabel: false,
                  ),
                  _appTile(
                    kind: OsStandardAppKind.messages,
                    label: '',
                    size: iconSize,
                    showLabel: false,
                  ),
                  _appTile(
                    kind: OsStandardAppKind.chrome,
                    label: '',
                    size: iconSize,
                    showLabel: false,
                  ),
                  _appTile(
                    kind: OsStandardAppKind.camera,
                    label: '',
                    size: iconSize,
                    showLabel: false,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
          _homeGestureBar(width: 118),
          const SizedBox(height: 6),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // 8. Huawei HarmonyOS 5 / HarmonyOS 6 (Service Widgets, Large Folder, Celia Dock)
  // ---------------------------------------------------------------------------

  Widget _buildHarmonyOsHome(
    BuildContext context,
    BoxConstraints c,
    bool isRu,
  ) {
    final iconSize = _mobileIconSize(c);
    final compact = c.maxHeight < 710;
    return SafeArea(
      child: Column(
        children: [
          SizedBox(height: compact ? 8 : 16),
          // Centered bold HarmonyOS 6 clock + date + weather
          Text(
            _timeString(),
            style: TextStyle(
              color: Colors.white,
              fontSize: compact ? 42 : 50,
              fontWeight: FontWeight.w700,
              height: 1.0,
              shadows: _labelShadows,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '${_dateLabel(isRu)}  ·  22°C',
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.90),
              fontSize: 13,
              fontWeight: FontWeight.w500,
              shadows: _labelShadows,
            ),
          ),
          SizedBox(height: compact ? 12 : 18),

          // Service Widget (Weather + Health steps) + 3x3 Large Folder
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18),
            child: SizedBox(
              height: compact ? 136 : 154,
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      children: [
                        Expanded(
                          flex: 3,
                          child: _glassCard(
                            radius: 20,
                            tint: const Color(0xFF1D6CE0)
                                .withValues(alpha: isDark ? 0.64 : 0.72),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 13,
                              vertical: 10,
                            ),
                            child: Row(
                              children: [
                                const Icon(
                                  Icons.wb_sunny_rounded,
                                  color: Color(0xFFFFD54F),
                                  size: 26,
                                ),
                                const SizedBox(width: 8),
                                Flexible(
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    alignment: Alignment.centerLeft,
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        const Text(
                                          '22°',
                                          style: TextStyle(
                                            color: Colors.white,
                                            fontSize: 22,
                                            fontWeight: FontWeight.w700,
                                            height: 1.0,
                                          ),
                                        ),
                                        Text(
                                          isRu ? 'Ясно' : 'Clear',
                                          style: TextStyle(
                                            color: Colors.white
                                                .withValues(alpha: 0.88),
                                            fontSize: 11,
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
                        const SizedBox(height: 10),
                        Expanded(
                          flex: 2,
                          child: _glassCard(
                            radius: 18,
                            tint: isDark
                                ? const Color(0xFF1E222E).withValues(alpha: 0.78)
                                : Colors.white.withValues(alpha: 0.84),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 6,
                            ),
                            child: Row(
                              children: [
                                const Icon(
                                  Icons.directions_run_rounded,
                                  color: Color(0xFFFF6D00),
                                  size: 18,
                                ),
                                const SizedBox(width: 7),
                                Flexible(
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    alignment: Alignment.centerLeft,
                                    child: Text(
                                      isRu ? '7 436 шагов' : '7,436 steps',
                                      style: TextStyle(
                                        color: isDark
                                            ? Colors.white
                                            : const Color(0xFF1C1C1E),
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  // Authentic HarmonyOS 3x3 Large Folder
                  Expanded(
                    child: _glassCard(
                      radius: 22,
                      padding: const EdgeInsets.all(10),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              OsStandardAppIcon(
                                kind: OsStandardAppKind.music,
                                shell: shell,
                                size: 30,
                                isDark: isDark,
                                showShadow: false,
                              ),
                              OsStandardAppIcon(
                                kind: OsStandardAppKind.notes,
                                shell: shell,
                                size: 30,
                                isDark: isDark,
                                showShadow: false,
                              ),
                              OsStandardAppIcon(
                                kind: OsStandardAppKind.calculator,
                                shell: shell,
                                size: 30,
                                isDark: isDark,
                                showShadow: false,
                              ),
                            ],
                          ),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              OsStandardAppIcon(
                                kind: OsStandardAppKind.clock,
                                shell: shell,
                                size: 30,
                                isDark: isDark,
                                showShadow: false,
                              ),
                              OsStandardAppIcon(
                                kind: OsStandardAppKind.weather,
                                shell: shell,
                                size: 30,
                                isDark: isDark,
                                showShadow: false,
                              ),
                              OsStandardAppIcon(
                                kind: OsStandardAppKind.files,
                                shell: shell,
                                size: 30,
                                isDark: isDark,
                                showShadow: false,
                              ),
                            ],
                          ),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              OsStandardAppIcon(
                                kind: OsStandardAppKind.maps,
                                shell: shell,
                                size: 30,
                                isDark: isDark,
                                showShadow: false,
                              ),
                              OsStandardAppIcon(
                                kind: OsStandardAppKind.themes,
                                shell: shell,
                                size: 30,
                                isDark: isDark,
                                showShadow: false,
                              ),
                              OsStandardAppIcon(
                                kind: OsStandardAppKind.settings,
                                shell: shell,
                                size: 30,
                                isDark: isDark,
                                showShadow: false,
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),

          SizedBox(height: compact ? 14 : 20),

          // 4-column HarmonyOS Squircle Icons
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Column(
              children: [
                _mobileRow([
                  _appTile(
                    kind: OsStandardAppKind.photos,
                    label: isRu ? 'Галерея' : 'Gallery',
                    size: iconSize,
                  ),
                  _appTile(
                    kind: OsStandardAppKind.store,
                    label: 'AppGallery',
                    size: iconSize,
                  ),
                  _buildTheaverSlot(size: iconSize),
                  _appTile(
                    kind: OsStandardAppKind.themes,
                    label: isRu ? 'Темы' : 'Themes',
                    size: iconSize,
                  ),
                ]),
                SizedBox(height: compact ? 12 : 16),
                _mobileRow([
                  _appTile(
                    kind: OsStandardAppKind.maps,
                    label: 'Petal Maps',
                    size: iconSize,
                  ),
                  _appTile(
                    kind: OsStandardAppKind.calendar,
                    label: isRu ? 'Календарь' : 'Calendar',
                    size: iconSize,
                  ),
                  _appTile(
                    kind: OsStandardAppKind.music,
                    label: isRu ? 'Музыка' : 'Music',
                    size: iconSize,
                  ),
                  _appTile(
                    kind: OsStandardAppKind.settings,
                    label: isRu ? 'Настройки' : 'Settings',
                    size: iconSize,
                  ),
                ]),
              ],
            ),
          ),

          const Spacer(),

          // HarmonyOS 6 Glowing Celia AI Pill above/with Dock
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [
                  const Color(0xFF0EA5E9).withValues(alpha: 0.36),
                  const Color(0xFF6366F1).withValues(alpha: 0.34),
                  const Color(0xFFF59E0B).withValues(alpha: 0.32),
                ],
              ),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.34),
                width: 0.9,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.auto_awesome_rounded,
                  size: 14,
                  color: Colors.white,
                ),
                const SizedBox(width: 6),
                Text(
                  isRu ? 'Селия · Слушаю вас...' : 'Celia · Listening...',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),

          // Frosted Glass HarmonyOS 6 Dock
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: _glassCard(
              radius: 28,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  _appTile(
                    kind: OsStandardAppKind.phone,
                    label: '',
                    size: iconSize,
                    showLabel: false,
                  ),
                  _appTile(
                    kind: OsStandardAppKind.messages,
                    label: '',
                    size: iconSize,
                    showLabel: false,
                  ),
                  _appTile(
                    kind: OsStandardAppKind.browser,
                    label: '',
                    size: iconSize,
                    showLabel: false,
                  ),
                  _appTile(
                    kind: OsStandardAppKind.camera,
                    label: '',
                    size: iconSize,
                    showLabel: false,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
          _homeGestureBar(width: 116),
          const SizedBox(height: 6),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // 9. Samsung One UI 8 / One UI 8.5 (Galaxy S26 Ultra)
  // ---------------------------------------------------------------------------

  Widget _buildOneUiHome(
    BuildContext context,
    BoxConstraints c,
    bool isRu,
  ) {
    final iconSize = _mobileIconSize(c);
    final compact = c.maxHeight < 710;
    return SafeArea(
      child: Column(
        children: [
          SizedBox(height: compact ? 10 : 18),
          // Top 4x2 Translucent Now Brief Card (One UI 8 / 8.5 signature)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18),
            child: _glassCard(
              radius: 24,
              tint: isDark
                  ? const Color(0xFF1A1B2E).withValues(alpha: 0.72)
                  : Colors.white.withValues(alpha: 0.80),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
              child: Row(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: const BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [Color(0xFF2DD4BF), Color(0xFF0EA5E9)],
                      ),
                    ),
                    child: const Icon(
                      Icons.wb_twilight_rounded,
                      color: Colors.white,
                      size: 19,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          isRu ? 'Сводка дня' : 'Now Brief',
                          style: TextStyle(
                            color: isDark
                                ? Colors.white.withValues(alpha: 0.74)
                                : const Color(0xFF525A6E),
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          isRu
                              ? 'День продолжается · ${_dateLabel(isRu)}'
                              : 'The day rolls on · ${_dateLabel(isRu)}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: isDark
                                ? Colors.white
                                : const Color(0xFF1B1F2A),
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),

          const SizedBox(height: 12),

          // Middle row: two 2x1 pill widgets (Blue Weather pill + Samsung Health pill)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18),
            child: Row(
              children: [
                Expanded(
                  child: Container(
                    height: 56,
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [Color(0xFF3B82F6), Color(0xFF2563EB)],
                      ),
                      borderRadius: BorderRadius.circular(28),
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.wb_sunny_rounded,
                          color: Color(0xFFFFD54F),
                          size: 22,
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                '18°',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                  height: 1.05,
                                ),
                              ),
                              Text(
                                isRu ? 'Москва' : 'Seoul',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: Colors.white.withValues(alpha: 0.88),
                                  fontSize: 10.5,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Container(
                    height: 56,
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    decoration: BoxDecoration(
                      color: isDark
                          ? const Color(0xFF1F2230).withValues(alpha: 0.90)
                          : Colors.white.withValues(alpha: 0.92),
                      borderRadius: BorderRadius.circular(28),
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.favorite_rounded,
                          color: Color(0xFF10B981),
                          size: 21,
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            isRu ? 'Здоровье' : 'Health',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: isDark
                                  ? Colors.white
                                  : const Color(0xFF1E222B),
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 12),

          // Frosted Google Search Pill
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18),
            child: _googleSearchPill(isRu: isRu),
          ),

          SizedBox(height: compact ? 14 : 20),

          // 4-column One UI 8.5 3D-Gradient Soft Superellipse Icons
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Column(
              children: [
                _mobileRow([
                  _appTile(
                    kind: OsStandardAppKind.photos,
                    label: isRu ? 'Галерея' : 'Gallery',
                    size: iconSize,
                  ),
                  _appTile(
                    kind: OsStandardAppKind.store,
                    label: 'Play Store',
                    size: iconSize,
                  ),
                  _buildTheaverSlot(size: iconSize),
                  _appTile(
                    kind: OsStandardAppKind.calendar,
                    label: isRu ? 'Календарь' : 'Calendar',
                    size: iconSize,
                  ),
                ]),
                SizedBox(height: compact ? 12 : 16),
                _mobileRow([
                  _appTile(
                    kind: OsStandardAppKind.clock,
                    label: isRu ? 'Часы' : 'Clock',
                    size: iconSize,
                  ),
                  _appTile(
                    kind: OsStandardAppKind.notes,
                    label: isRu ? 'Заметки' : 'Notes',
                    size: iconSize,
                  ),
                  _appTile(
                    kind: OsStandardAppKind.files,
                    label: isRu ? 'Мои файлы' : 'My Files',
                    size: iconSize,
                  ),
                  _appTile(
                    kind: OsStandardAppKind.settings,
                    label: isRu ? 'Настройки' : 'Settings',
                    size: iconSize,
                  ),
                ]),
              ],
            ),
          ),

          const Spacer(),

          // Authentic Samsung page indicator (= ⌂ •)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.view_agenda_outlined,
                size: 11,
                color: Colors.white.withValues(alpha: 0.48),
              ),
              const SizedBox(width: 8),
              const Icon(Icons.home_rounded, size: 12, color: Colors.white),
              const SizedBox(width: 8),
              Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.45),
                  shape: BoxShape.circle,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // Transparent 4-icon Dock (Phone, Messages, Samsung Internet, Camera)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: _mobileRow([
              _appTile(
                kind: OsStandardAppKind.phone,
                label: '',
                size: iconSize,
                showLabel: false,
              ),
              _appTile(
                kind: OsStandardAppKind.messages,
                label: '',
                size: iconSize,
                showLabel: false,
              ),
              _appTile(
                kind: OsStandardAppKind.browser,
                label: '',
                size: iconSize,
                showLabel: false,
              ),
              _appTile(
                kind: OsStandardAppKind.camera,
                label: '',
                size: iconSize,
                showLabel: false,
              ),
            ]),
          ),
          const SizedBox(height: 12),
          _homeGestureBar(width: 112),
          const SizedBox(height: 6),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // 10. OPPO ColorOS 16 / OnePlus OxygenOS 16 (Flux Home Screen)
  // ---------------------------------------------------------------------------

  Widget _buildColorOsHome(
    BuildContext context,
    BoxConstraints c,
    bool isRu,
  ) {
    final iconSize = _mobileIconSize(c);
    final compact = c.maxHeight < 710;
    return SafeArea(
      child: Column(
        children: [
          SizedBox(height: compact ? 8 : 16),
          // Centered ColorOS 16 date + weather + thin clock
          Text(
            '${_dateLabel(isRu)}  ·  22°',
            style: TextStyle(
              color: _labelColor.withValues(alpha: 0.88),
              fontSize: 13,
              fontWeight: FontWeight.w500,
              shadows: _labelShadows,
            ),
          ),
          Text(
            _timeString(),
            style: TextStyle(
              color: _labelColor,
              fontSize: compact ? 44 : 52,
              fontWeight: FontWeight.w300,
              letterSpacing: -1.0,
              height: 1.04,
              shadows: _labelShadows,
            ),
          ),
          SizedBox(height: compact ? 10 : 16),

          // ColorOS 16 Flux Widgets Row: 2x2 Weather Card + 2x2 Frosted Tools Folder
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18),
            child: SizedBox(
              height: compact ? 120 : 138,
              child: Row(
                children: [
                  Expanded(
                    child: _glassCard(
                      radius: 24,
                      tint: isDark
                          ? const Color(0xFF1F3858).withValues(alpha: 0.68)
                          : const Color(0xFF4CA2EA).withValues(alpha: 0.64),
                      padding: const EdgeInsets.all(13),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  '22°',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 30,
                                    fontWeight: FontWeight.w500,
                                    height: 1.0,
                                  ),
                                ),
                              ),
                              Icon(
                                Icons.wb_sunny_rounded,
                                color: Color(0xFFFFD54F),
                                size: 24,
                              ),
                            ],
                          ),
                          const Spacer(),
                          Text(
                            isRu ? 'Преимущественно ясно' : 'Mostly sunny',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.90),
                              fontSize: 11.5,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _glassCard(
                      radius: 24,
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceAround,
                            children: [
                              OsStandardAppIcon(
                                kind: OsStandardAppKind.clock,
                                shell: shell,
                                size: 36,
                                isDark: isDark,
                                showShadow: false,
                              ),
                              OsStandardAppIcon(
                                kind: OsStandardAppKind.calculator,
                                shell: shell,
                                size: 36,
                                isDark: isDark,
                                showShadow: false,
                              ),
                            ],
                          ),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceAround,
                            children: [
                              OsStandardAppIcon(
                                kind: OsStandardAppKind.files,
                                shell: shell,
                                size: 36,
                                isDark: isDark,
                                showShadow: false,
                              ),
                              OsStandardAppIcon(
                                kind: OsStandardAppKind.settings,
                                shell: shell,
                                size: 36,
                                isDark: isDark,
                                showShadow: false,
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),

          const SizedBox(height: 12),

          // Google Search Pill
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18),
            child: _googleSearchPill(isRu: isRu),
          ),

          SizedBox(height: compact ? 12 : 18),

          // 4-column ColorOS 16 Soft-3D Squircle Icons
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Column(
              children: [
                _mobileRow([
                  _appTile(
                    kind: OsStandardAppKind.photos,
                    label: isRu ? 'Фото' : 'Photos',
                    size: iconSize,
                  ),
                  _appTile(
                    kind: OsStandardAppKind.store,
                    label: 'App Market',
                    size: iconSize,
                  ),
                  _buildTheaverSlot(size: iconSize),
                  _appTile(
                    kind: OsStandardAppKind.notes,
                    label: isRu ? 'Заметки' : 'Notes',
                    size: iconSize,
                  ),
                ]),
                SizedBox(height: compact ? 12 : 16),
                _mobileRow([
                  _appTile(
                    kind: OsStandardAppKind.security,
                    label: isRu ? 'Диспетчер' : 'Manager',
                    size: iconSize,
                  ),
                  _appTile(
                    kind: OsStandardAppKind.browser,
                    label: isRu ? 'Интернет' : 'Internet',
                    size: iconSize,
                  ),
                  _appTile(
                    kind: OsStandardAppKind.calendar,
                    label: isRu ? 'Календарь' : 'Calendar',
                    size: iconSize,
                  ),
                  _appTile(
                    kind: OsStandardAppKind.settings,
                    label: isRu ? 'Настройки' : 'Settings',
                    size: iconSize,
                  ),
                ]),
              ],
            ),
          ),

          const Spacer(),
          _pageDots(4, 1),
          const SizedBox(height: 12),

          // Transparent 4-icon Dock
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: _mobileRow([
              _appTile(
                kind: OsStandardAppKind.phone,
                label: '',
                size: iconSize,
                showLabel: false,
              ),
              _appTile(
                kind: OsStandardAppKind.messages,
                label: '',
                size: iconSize,
                showLabel: false,
              ),
              _appTile(
                kind: OsStandardAppKind.chrome,
                label: '',
                size: iconSize,
                showLabel: false,
              ),
              _appTile(
                kind: OsStandardAppKind.camera,
                label: '',
                size: iconSize,
                showLabel: false,
              ),
            ]),
          ),
          const SizedBox(height: 12),
          _homeGestureBar(width: 114),
          const SizedBox(height: 6),
        ],
      ),
    );
  }
}

class _MiniAppDot extends StatelessWidget {
  final Color color;
  const _MiniAppDot(this.color);

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 15,
      height: 15,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(4.5),
      ),
    );
  }
}

/// Crisp vector Apple menu bar logo (zero dependency on macOS-only U+F8FF glyph).
class _AppleLogoMark extends StatelessWidget {
  final double size;
  final Color color;

  const _AppleLogoMark({
    required this.size,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _AppleLogoPainter(color: color),
      ),
    );
  }
}

class _AppleLogoPainter extends CustomPainter {
  final Color color;

  const _AppleLogoPainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final paint = Paint()..color = color;

    // Angled stem leaf
    final leaf = Path()
      ..moveTo(w * 0.52, h * 0.27)
      ..cubicTo(w * 0.51, h * 0.13, w * 0.62, h * 0.04, w * 0.72, h * 0.04)
      ..cubicTo(w * 0.72, h * 0.16, w * 0.62, h * 0.27, w * 0.52, h * 0.27)
      ..close();
    canvas.drawPath(leaf, paint);

    // Classic Apple body with crisp right-side bite
    final body = Path()
      ..moveTo(w * 0.50, h * 0.34)
      ..cubicTo(w * 0.42, h * 0.28, w * 0.26, h * 0.28, w * 0.17, h * 0.41)
      ..cubicTo(w * 0.08, h * 0.54, w * 0.14, h * 0.80, w * 0.28, h * 0.94)
      ..cubicTo(w * 0.34, h * 1.00, w * 0.42, h * 0.99, w * 0.50, h * 0.94)
      ..cubicTo(w * 0.58, h * 0.99, w * 0.66, h * 1.00, w * 0.73, h * 0.94)
      ..cubicTo(w * 0.80, h * 0.87, w * 0.85, h * 0.78, w * 0.88, h * 0.68)
      ..cubicTo(w * 0.75, h * 0.63, w * 0.73, h * 0.45, w * 0.85, h * 0.38)
      ..cubicTo(w * 0.78, h * 0.29, w * 0.62, h * 0.28, w * 0.50, h * 0.34)
      ..close();
    canvas.drawPath(body, paint);
  }

  @override
  bool shouldRepaint(covariant _AppleLogoPainter oldDelegate) =>
      oldDelegate.color != color;
}

/// Authentic Windows 11 Task View icon (two overlapping rounded desktops).
class _WinTaskViewPainter extends CustomPainter {
  final bool isDark;

  const _WinTaskViewPainter({required this.isDark});

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final backColor =
        isDark ? const Color(0xFF4B5563) : const Color(0xFF94A3B8);
    final frontColor =
        isDark ? const Color(0xFFE2E8F0) : const Color(0xFF334155);

    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(w * 0.08, h * 0.14, w * 0.56, h * 0.50),
        Radius.circular(w * 0.12),
      ),
      Paint()..color = backColor,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(w * 0.34, h * 0.34, w * 0.58, h * 0.52),
        Radius.circular(w * 0.12),
      ),
      Paint()..color = frontColor,
    );
  }

  @override
  bool shouldRepaint(covariant _WinTaskViewPainter oldDelegate) =>
      oldDelegate.isDark != isDark;
}

/// Mini scenic golden-hour alpine mountain & lake sunset for the iPadOS Photos widget.
class _MiniScenicPhotoPainter extends CustomPainter {
  final bool isDark;

  const _MiniScenicPhotoPainter({required this.isDark});

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final rect = Offset.zero & size;

    // Warm sunset / twilight alpine sky
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: isDark
              ? const [Color(0xFF1E2B58), Color(0xFF834D7E), Color(0xFFF09667)]
              : const [Color(0xFF2E7CE8), Color(0xFF7EC5FA), Color(0xFFFDE0A6)],
          stops: const [0.0, 0.48, 0.72],
        ).createShader(rect),
    );

    // Glowing setting sun on the horizon
    final sunC = Offset(w * 0.66, h * 0.44);
    canvas.drawCircle(
      sunC,
      h * 0.30,
      Paint()
        ..shader = RadialGradient(
          colors: [
            const Color(0xFFFFF7CC).withValues(alpha: 0.90),
            const Color(0xFFFDBA74).withValues(alpha: 0.28),
            Colors.transparent,
          ],
        ).createShader(Rect.fromCircle(center: sunC, radius: h * 0.30)),
    );
    canvas.drawCircle(sunC, h * 0.08, Paint()..color = const Color(0xFFFFFCE6));

    // Distant hazy mountain ridge
    final farPeak = Path()
      ..moveTo(0, h * 0.68)
      ..lineTo(w * 0.24, h * 0.42)
      ..lineTo(w * 0.48, h * 0.58)
      ..lineTo(w * 0.76, h * 0.36)
      ..lineTo(w, h * 0.56)
      ..lineTo(w, h)
      ..lineTo(0, h)
      ..close();
    canvas.drawPath(
      farPeak,
      Paint()
        ..color = isDark ? const Color(0xFF313966) : const Color(0xFF5D89C9),
    );

    // Closer dramatic silhouette peak
    final nearPeak = Path()
      ..moveTo(0, h * 0.72)
      ..lineTo(w * 0.16, h * 0.50)
      ..lineTo(w * 0.38, h * 0.65)
      ..lineTo(w * 0.62, h * 0.52)
      ..lineTo(w * 0.88, h * 0.64)
      ..lineTo(w, h * 0.58)
      ..lineTo(w, h)
      ..lineTo(0, h)
      ..close();
    canvas.drawPath(
      nearPeak,
      Paint()
        ..color = isDark ? const Color(0xFF1A2242) : const Color(0xFF2B528C),
    );

    // Shimmering reflective alpine lake water
    final waterRect = Rect.fromLTWH(0, h * 0.66, w, h * 0.34);
    canvas.drawRect(
      waterRect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: isDark
              ? const [Color(0xFF283A6E), Color(0xFF0E1730)]
              : const [Color(0xFF3E88DA), Color(0xFF1A428A)],
        ).createShader(waterRect),
    );
    // Sun shimmer ripples on lake
    final rippleP = Paint()
      ..color = const Color(0xFFFFF1C1).withValues(alpha: 0.45)
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 1.6;
    for (int i = 0; i < 4; i++) {
      final y = h * (0.71 + i * 0.055);
      final halfSpan = w * (0.14 - i * 0.022);
      canvas.drawLine(
        Offset(w * 0.66 - halfSpan, y),
        Offset(w * 0.66 + halfSpan, y),
        rippleP,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _MiniScenicPhotoPainter oldDelegate) =>
      oldDelegate.isDark != isDark;
}

/// Paints late-2026 OS-signature wallpapers matched to real screenshots:
/// - iOS 26 / iPadOS 26: aqua-to-cobalt curved Liquid Glass petal waves
/// - macOS 26 Tahoe: sunlit alpine mountain silhouettes & Lake Tahoe reflection
/// - Windows 11 25H2/26H2: layered 3D silk-folded Bloom rosette (Light & Dark)
/// - Ubuntu 26.04 LTS: Resolute Raccoon geometric mascot + starburst + origami folds
/// - Pixel Android 17: organic olive/forest ribbed fluted-glass texture
/// - Xiaomi HyperOS 3/4: copper-amber / aqua Soft Light Glass pill capsules
/// - Huawei HarmonyOS 5/6: midnight sapphire & gold/cyan orbital rings
/// - Samsung One UI 8/8.5: pastel lilac / deep violet vertical translucent glass ribbons
/// - OPPO ColorOS 16: warm bronze-amber / silver-gold metallic orbital glass arcs
class _OsWallpaperPainter extends CustomPainter {
  final OsHomeShell shell;
  final bool isDark;

  const _OsWallpaperPainter({
    required this.shell,
    required this.isDark,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final (Color c1, Color c2, Color c3, Color accent1, Color accent2) =
        _paletteFor(shell, isDark);

    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [c1, c2, c3],
          stops: const [0.0, 0.52, 1.0],
        ).createShader(rect),
    );

    switch (shell) {
      case OsHomeShell.ios:
      case OsHomeShell.ipadOs:
        _paintAppleLiquidGlassWaves(canvas, size, accent1, accent2);
        break;
      case OsHomeShell.macOs:
        _paintMacTahoeGlassRidges(canvas, size, accent1, accent2);
        break;
      case OsHomeShell.windows11:
        _paintWindowsBloom(canvas, size, accent1, accent2);
        break;
      case OsHomeShell.ubuntu:
        _paintUbuntuResoluteRaccoon(canvas, size);
        break;
      case OsHomeShell.pixel:
        _paintPixelFlutedGlass(canvas, size, accent1, accent2);
        break;
      case OsHomeShell.hyperOs:
        _paintHyperOsSoftGlass(canvas, size, accent1, accent2);
        break;
      case OsHomeShell.harmonyOs:
        _paintHarmonyOrbitalRings(canvas, size, accent1, accent2);
        break;
      case OsHomeShell.oneUi:
        _paintOneUiGlassRibbons(canvas, size, accent1, accent2);
        break;
      case OsHomeShell.colorOs:
        _paintColorOsMetallicArcs(canvas, size, accent1, accent2);
        break;
    }
  }

  (Color, Color, Color, Color, Color) _paletteFor(
    OsHomeShell shell,
    bool dark,
  ) {
    switch (shell) {
      case OsHomeShell.ios:
      case OsHomeShell.ipadOs:
        return dark
            ? (
                const Color(0xFF061630),
                const Color(0xFF0A2C5E),
                const Color(0xFF041428),
                const Color(0xFF22D3EE),
                const Color(0xFF2563EB),
              )
            : (
                const Color(0xFF26B6E8),
                const Color(0xFF3E8DF5),
                const Color(0xFF1F58C8),
                const Color(0xFF7CE8FF),
                const Color(0xFF60A5FA),
              );
      case OsHomeShell.macOs:
        return dark
            ? (
                const Color(0xFF060E24),
                const Color(0xFF122B62),
                const Color(0xFF071534),
                const Color(0xFF38BDF8),
                const Color(0xFF818CF8),
              )
            : (
                const Color(0xFF3D8BE6),
                const Color(0xFF87C5FA),
                const Color(0xFFF6D9A8),
                const Color(0xFF7DD3FC),
                const Color(0xFFFFE7A8),
              );
      case OsHomeShell.windows11:
        return dark
            ? (
                const Color(0xFF020818),
                const Color(0xFF07193A),
                const Color(0xFF030A1C),
                const Color(0xFF2563EB),
                const Color(0xFF38BDF8),
              )
            : (
                const Color(0xFFC8E0FA),
                const Color(0xFFD6E8FC),
                const Color(0xFFDFEEFD),
                const Color(0xFF1D62E8),
                const Color(0xFF38BDF8),
              );
      case OsHomeShell.ubuntu:
        return dark
            ? (
                const Color(0xFF26262A),
                const Color(0xFF34343A),
                const Color(0xFF222226),
                const Color(0xFF52525B),
                const Color(0xFF3F3F46),
              )
            : (
                const Color(0xFF4A123A),
                const Color(0xFF7C2254),
                const Color(0xFF5A1642),
                const Color(0xFFA8326C),
                const Color(0xFFE95420),
              );
      case OsHomeShell.pixel:
        return dark
            ? (
                const Color(0xFF1A2518),
                const Color(0xFF283623),
                const Color(0xFF172115),
                const Color(0xFF4F6B43),
                const Color(0xFF8AA874),
              )
            : (
                const Color(0xFF3A4E34),
                const Color(0xFF566E4C),
                const Color(0xFF33472E),
                const Color(0xFF84A676),
                const Color(0xFFD6DEC2),
              );
      case OsHomeShell.hyperOs:
        return dark
            ? (
                const Color(0xFF1A0D0A),
                const Color(0xFF4A2013),
                const Color(0xFF230E0A),
                const Color(0xFFFF8A3D),
                const Color(0xFFD9461F),
              )
            : (
                const Color(0xFF49A9F8),
                const Color(0xFF7AD7F7),
                const Color(0xFF5B86F5),
                const Color(0xFFA5F3FC),
                const Color(0xFF818CF8),
              );
      case OsHomeShell.harmonyOs:
        return dark
            ? (
                const Color(0xFF050D24),
                const Color(0xFF0B1F48),
                const Color(0xFF050F26),
                const Color(0xFFF5B749),
                const Color(0xFF38BDF8),
              )
            : (
                const Color(0xFF52A8F2),
                const Color(0xFF7AD5F5),
                const Color(0xFFAEDFF7),
                const Color(0xFF38BDF8),
                const Color(0xFFFDE68A),
              );
      case OsHomeShell.oneUi:
        return dark
            ? (
                const Color(0xFF14112B),
                const Color(0xFF27215A),
                const Color(0xFF161333),
                const Color(0xFF8B80F9),
                const Color(0xFFF4A8B8),
              )
            : (
                const Color(0xFF9EA6F6),
                const Color(0xFFB7A8F5),
                const Color(0xFFCBB6F2),
                const Color(0xFF818CF8),
                const Color(0xFFF4B6A4),
              );
      case OsHomeShell.colorOs:
        return dark
            ? (
                const Color(0xFF1A110C),
                const Color(0xFF482818),
                const Color(0xFF1F120C),
                const Color(0xFFE89A58),
                const Color(0xFFF5C98E),
              )
            : (
                const Color(0xFFDFE5EE),
                const Color(0xFFEDE2D6),
                const Color(0xFFD8DEE9),
                const Color(0xFFEAB676),
                const Color(0xFF93C5FD),
              );
    }
  }

  void _paintAppleLiquidGlassWaves(
    Canvas canvas,
    Size size,
    Color a1,
    Color a2,
  ) {
    final w = size.width;
    final h = size.height;
    for (int i = 0; i < 4; i++) {
      final y0 = h * (0.20 + i * 0.18);
      final path = Path()
        ..moveTo(-w * 0.1, y0)
        ..cubicTo(
          w * (0.25 + i * 0.05),
          y0 - h * 0.14,
          w * (0.68 - i * 0.04),
          y0 + h * 0.16,
          w * 1.1,
          y0 - h * 0.06,
        )
        ..lineTo(w * 1.1, h)
        ..lineTo(-w * 0.1, h)
        ..close();
      canvas.drawPath(
        path,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              (i.isEven ? a1 : a2).withValues(alpha: isDark ? 0.30 : 0.42),
              (i.isEven ? a2 : a1).withValues(alpha: isDark ? 0.12 : 0.18),
            ],
          ).createShader(Offset.zero & size),
      );
      // Specular glass edge highlight on each curved wave crest
      final rim = Path()
        ..moveTo(-w * 0.1, y0)
        ..cubicTo(
          w * (0.25 + i * 0.05),
          y0 - h * 0.14,
          w * (0.68 - i * 0.04),
          y0 + h * 0.16,
          w * 1.1,
          y0 - h * 0.06,
        );
      canvas.drawPath(
        rim,
        Paint()
          ..color = Colors.white.withValues(alpha: isDark ? 0.14 : 0.28)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6,
      );
    }
  }

  void _paintMacTahoeGlassRidges(
    Canvas canvas,
    Size size,
    Color a1,
    Color a2,
  ) {
    final w = size.width;
    final h = size.height;

    // 1. Vertical alpine Lake Tahoe sky gradient
    final skyRect = Rect.fromLTWH(0, 0, w, h * 0.62);
    canvas.drawRect(
      skyRect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: isDark
              ? const [Color(0xFF060E24), Color(0xFF10285C), Color(0xFF1E3E82)]
              : const [Color(0xFF307CE0), Color(0xFF6AB4F5), Color(0xFFFBE1B4)],
          stops: const [0.0, 0.56, 1.0],
        ).createShader(skyRect),
    );

    // 2. Luminous alpine glow behind the central Sierra Nevada saddle
    final glowC = Offset(w * 0.58, h * 0.40);
    canvas.drawCircle(
      glowC,
      w * 0.36,
      Paint()
        ..shader = RadialGradient(
          colors: [
            (isDark ? const Color(0xFF60A5FA) : const Color(0xFFFFF4D2))
                .withValues(alpha: isDark ? 0.24 : 0.72),
            Colors.transparent,
          ],
        ).createShader(Rect.fromCircle(center: glowC, radius: w * 0.36)),
    );

    // 3. Distant Sierra Nevada snow-tinted mountain range
    final farRange = Path()
      ..moveTo(0, h * 0.56)
      ..lineTo(w * 0.14, h * 0.36)
      ..lineTo(w * 0.28, h * 0.45)
      ..lineTo(w * 0.43, h * 0.31)
      ..lineTo(w * 0.58, h * 0.46)
      ..lineTo(w * 0.75, h * 0.33)
      ..lineTo(w * 0.90, h * 0.42)
      ..lineTo(w, h * 0.37)
      ..lineTo(w, h * 0.65)
      ..lineTo(0, h * 0.65)
      ..close();
    canvas.drawPath(
      farRange,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: isDark
              ? const [Color(0xFF28488C), Color(0xFF122552)]
              : const [Color(0xFF7CAEEB), Color(0xFF4277CC)],
        ).createShader(Rect.fromLTWH(0, h * 0.30, w, h * 0.35)),
    );

    // 4. Midground pine-clad alpine headland ridges framing the lake
    final midRange = Path()
      ..moveTo(0, h * 0.48)
      ..quadraticBezierTo(w * 0.16, h * 0.44, w * 0.36, h * 0.56)
      ..lineTo(w * 0.64, h * 0.57)
      ..quadraticBezierTo(w * 0.84, h * 0.45, w, h * 0.49)
      ..lineTo(w, h * 0.66)
      ..lineTo(0, h * 0.66)
      ..close();
    canvas.drawPath(
      midRange,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: isDark
              ? const [Color(0xFF162C5E), Color(0xFF0A1634)]
              : const [Color(0xFF2D65B8), Color(0xFF1A468E)],
        ).createShader(Rect.fromLTWH(0, h * 0.44, w, h * 0.22)),
    );

    // 5. Shimmering sapphire Lake Tahoe glassy water mirror (lower 42%)
    final waterRect = Rect.fromLTWH(0, h * 0.58, w, h * 0.42);
    canvas.drawRect(
      waterRect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: isDark
              ? const [Color(0xFF10285A), Color(0xFF09183B), Color(0xFF040A1C)]
              : const [Color(0xFF3E95EC), Color(0xFF1F63C8), Color(0xFF103784)],
        ).createShader(waterRect),
    );

    // Soft atmospheric shoreline mist blending mountains into Lake Tahoe
    canvas.drawRect(
      Rect.fromLTWH(0, h * 0.52, w, h * 0.12),
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Colors.transparent,
            (isDark ? const Color(0xFF38BDF8) : const Color(0xFFFFF3D6))
                .withValues(alpha: isDark ? 0.12 : 0.24),
            Colors.transparent,
          ],
        ).createShader(Rect.fromLTWH(0, h * 0.52, w, h * 0.12)),
    );

    // Wide diffused sunlit/moonlit reflection shimmer clipped cleanly to lake water (zero vertical edges)
    canvas.save();
    canvas.clipRect(waterRect);
    final glowRect = Rect.fromCenter(
      center: Offset(w * 0.56, h * 0.58),
      width: w * 0.92,
      height: h * 0.52,
    );
    canvas.drawOval(
      glowRect,
      Paint()
        ..shader = RadialGradient(
          colors: [
            (isDark ? const Color(0xFF38BDF8) : const Color(0xFFFFF4D2))
                .withValues(alpha: isDark ? 0.20 : 0.32),
            (isDark ? const Color(0xFF2563EB) : const Color(0xFF7DD3FC))
                .withValues(alpha: isDark ? 0.08 : 0.12),
            Colors.transparent,
          ],
          stops: const [0.0, 0.55, 1.0],
        ).createShader(glowRect),
    );
    canvas.restore();

    // Subtle specular glassy lake ripples
    final rippleP = Paint()
      ..color = Colors.white.withValues(alpha: isDark ? 0.10 : 0.22)
      ..strokeWidth = 1.2
      ..strokeCap = StrokeCap.round;
    for (int i = 0; i < 6; i++) {
      final y = h * (0.615 + i * 0.055);
      final span = w * (0.24 - i * 0.025);
      canvas.drawLine(
        Offset(w * 0.56 - span, y),
        Offset(w * 0.56 + span, y),
        rippleP,
      );
    }
  }

  void _paintWindowsBloom(Canvas canvas, Size size, Color a1, Color a2) {
    final w = size.width;
    final h = size.height;
    final c = Offset(w * 0.52, h * 0.48);
    final r = math.min(w, h) * 0.44;

    // Soft ambient radial glow behind the Bloom silk blossom
    canvas.drawCircle(
      c,
      r * 1.25,
      Paint()
        ..shader = RadialGradient(
          colors: [
            (isDark ? const Color(0xFF1D4ED8) : const Color(0xFF60A5FA))
                .withValues(alpha: isDark ? 0.36 : 0.34),
            Colors.transparent,
          ],
        ).createShader(Rect.fromCircle(center: c, radius: r * 1.25)),
    );

    // 5 wide, smoothly fanning curved silk petals (zero hard stem protrusions)
    final petalSpecs = [
      // (angleRad, radX, radY, offsetX, offsetY, hiColor, midColor, deepColor)
      (-0.92, 0.96, 0.54, 0.14, -0.08, const Color(0xFF56CCF2), const Color(0xFF2563EB), const Color(0xFF1E3A8A)),
      (-0.42, 1.06, 0.58, 0.18, -0.02, const Color(0xFF60A5FA), const Color(0xFF2563EB), const Color(0xFF172554)),
      (0.12, 1.08, 0.60, 0.16, 0.04, const Color(0xFF38BDF8), const Color(0xFF1D4ED8), const Color(0xFF0F2666)),
      (0.68, 1.02, 0.56, 0.10, 0.08, const Color(0xFF3B82F6), const Color(0xFF1E40AF), const Color(0xFF0B1C4D)),
      (1.26, 0.94, 0.52, 0.02, 0.08, const Color(0xFF7DD3FC), const Color(0xFF2563EB), const Color(0xFF172D73)),
    ];

    for (final (angle, rx, ry, ox, oy, hiC, midC, deepC) in petalSpecs) {
      canvas.save();
      canvas.translate(c.dx + r * ox * 0.4, c.dy + r * oy * 0.4);
      canvas.rotate(angle);

      // Broad curved silk ribbon lobe anchored smoothly inside the central fold
      final petal = Path()
        ..moveTo(-r * 0.22, -r * 0.12 * ry)
        ..cubicTo(
          r * 0.12,
          -r * 0.64 * ry,
          r * 0.78 * rx,
          -r * 0.60 * ry,
          r * 0.98 * rx,
          -r * 0.04 * ry,
        )
        ..cubicTo(
          r * 1.04 * rx,
          r * 0.42 * ry,
          r * 0.48 * rx,
          r * 0.64 * ry,
          -r * 0.10,
          r * 0.34 * ry,
        )
        ..cubicTo(
          -r * 0.32,
          r * 0.22 * ry,
          -r * 0.34,
          -r * 0.02 * ry,
          -r * 0.22,
          -r * 0.12 * ry,
        )
        ..close();

      // Soft recessed fold shadow behind each overlapping silk wave
      canvas.save();
      canvas.translate(-4, 6);
      canvas.drawPath(
        petal,
        Paint()
          ..color = const Color(0xFF061538).withValues(alpha: isDark ? 0.36 : 0.12)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8),
      );
      canvas.restore();

      final bounds = Rect.fromLTWH(-r * 0.36, -r * 0.68, r * 1.45, r * 1.36);
      canvas.drawPath(
        petal,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topRight,
            end: Alignment.bottomLeft,
            colors: isDark
                ? [
                    hiC.withValues(alpha: 0.92),
                    midC.withValues(alpha: 0.92),
                    deepC.withValues(alpha: 0.96),
                  ]
                : [
                    Color.lerp(hiC, Colors.white, 0.30)!.withValues(alpha: 0.92),
                    hiC.withValues(alpha: 0.90),
                    midC.withValues(alpha: 0.88),
                  ],
            stops: const [0.0, 0.50, 1.0],
          ).createShader(bounds),
      );
      canvas.restore();
    }

    // Soft curved inner silk fold cradling the left side of the blossom (no harsh oval)
    final innerFold = Path()
      ..moveTo(c.dx - r * 0.38, c.dy + r * 0.04)
      ..cubicTo(
        c.dx - r * 0.42,
        c.dy - r * 0.36,
        c.dx + r * 0.08,
        c.dy - r * 0.42,
        c.dx + r * 0.26,
        c.dy - r * 0.06,
      )
      ..cubicTo(
        c.dx + r * 0.34,
        c.dy + r * 0.18,
        c.dx + r * 0.06,
        c.dy + r * 0.38,
        c.dx - r * 0.20,
        c.dy + r * 0.30,
      )
      ..cubicTo(
        c.dx - r * 0.34,
        c.dy + r * 0.24,
        c.dx - r * 0.36,
        c.dy + r * 0.14,
        c.dx - r * 0.38,
        c.dy + r * 0.04,
      )
      ..close();
    canvas.save();
    canvas.translate(3, 5);
    canvas.drawPath(
      innerFold,
      Paint()
        ..color = const Color(0xFF04102E).withValues(alpha: isDark ? 0.38 : 0.14)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 10),
    );
    canvas.restore();
    canvas.drawPath(
      innerFold,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: isDark
              ? const [Color(0xFF38BDF8), Color(0xFF1D4ED8), Color(0xFF0B1F5C)]
              : const [Color(0xFF93D8FD), Color(0xFF3B82F6), Color(0xFF1D4ED8)],
        ).createShader(Rect.fromCircle(center: c, radius: r * 0.48)),
    );
  }

  void _paintUbuntuResoluteRaccoon(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final c = Offset(w * 0.52, h * 0.50);
    final r = math.min(w, h) * 0.30;

    // Origami curved-crease geometric folds across background
    for (int i = 0; i < 3; i++) {
      final fold = Path()
        ..moveTo(0, h * (0.20 + i * 0.28))
        ..quadraticBezierTo(w * 0.5, h * (0.05 + i * 0.32), w, h * (0.35 + i * 0.24))
        ..lineTo(w, h)
        ..lineTo(0, h)
        ..close();
      canvas.drawPath(
        fold,
        Paint()
          ..color = Colors.white.withValues(alpha: isDark ? 0.035 : 0.055),
      );
    }

    // 36-ray alternating radial starburst ring (Ubuntu 26.04 Resolute Raccoon motif)
    final rayPaint = Paint()
      ..color = const Color(0xFFE2D8F2).withValues(alpha: isDark ? 0.26 : 0.38)
      ..strokeWidth = 1.35
      ..strokeCap = StrokeCap.round;
    for (int i = 0; i < 36; i++) {
      final a = (i / 36.0) * math.pi * 2;
      final outerM = i.isEven ? 1.08 : 0.94;
      canvas.drawLine(
        Offset(c.dx + math.cos(a) * r * 0.72, c.dy + math.sin(a) * r * 0.72),
        Offset(c.dx + math.cos(a) * r * outerM, c.dy + math.sin(a) * r * outerM),
        rayPaint,
      );
    }

    // Geometric Resolute Raccoon head emblem with rounded ears, cheek tufts, bandit mask & bright eyes
    final lineColor =
        const Color(0xFFEFEAF7).withValues(alpha: isDark ? 0.48 : 0.64);
    final fillSoft =
        const Color(0xFFEFEAF7).withValues(alpha: isDark ? 0.08 : 0.12);
    final maskShade =
        const Color(0xFF140A1E).withValues(alpha: isDark ? 0.36 : 0.30);

    // Outer raccoon head silhouette (rounded ears + broad furred cheeks + tapered muzzle)
    final head = Path()
      ..moveTo(c.dx - r * 0.34, c.dy - r * 0.40) // Left ear crown
      ..quadraticBezierTo(c.dx - r * 0.20, c.dy - r * 0.42, c.dx - r * 0.14, c.dy - r * 0.26)
      ..lineTo(c.dx + r * 0.14, c.dy - r * 0.26) // Forehead bridge
      ..quadraticBezierTo(c.dx + r * 0.20, c.dy - r * 0.42, c.dx + r * 0.34, c.dy - r * 0.40) // Right ear crown
      ..quadraticBezierTo(c.dx + r * 0.46, c.dy - r * 0.30, c.dx + r * 0.40, c.dy - r * 0.12)
      ..lineTo(c.dx + r * 0.52, c.dy + r * 0.04) // Right cheek tuft
      ..lineTo(c.dx + r * 0.32, c.dy + r * 0.22)
      ..lineTo(c.dx, c.dy + r * 0.40) // Snout chin
      ..lineTo(c.dx - r * 0.32, c.dy + r * 0.22)
      ..lineTo(c.dx - r * 0.52, c.dy + r * 0.04) // Left cheek tuft
      ..lineTo(c.dx - r * 0.40, c.dy - r * 0.12)
      ..quadraticBezierTo(c.dx - r * 0.46, c.dy - r * 0.30, c.dx - r * 0.34, c.dy - r * 0.40)
      ..close();
    canvas.drawPath(head, Paint()..color = fillSoft);

    // Iconic raccoon dark bandit eye mask patches (left & right)
    final leftMask = Path()
      ..moveTo(c.dx - r * 0.42, c.dy - r * 0.08)
      ..lineTo(c.dx - r * 0.10, c.dy - r * 0.08)
      ..lineTo(c.dx - r * 0.08, c.dy + r * 0.11)
      ..lineTo(c.dx - r * 0.36, c.dy + r * 0.12)
      ..lineTo(c.dx - r * 0.48, c.dy + r * 0.03)
      ..close();
    final rightMask = Path()
      ..moveTo(c.dx + r * 0.42, c.dy - r * 0.08)
      ..lineTo(c.dx + r * 0.10, c.dy - r * 0.08)
      ..lineTo(c.dx + r * 0.08, c.dy + r * 0.11)
      ..lineTo(c.dx + r * 0.36, c.dy + r * 0.12)
      ..lineTo(c.dx + r * 0.48, c.dy + r * 0.03)
      ..close();
    canvas.drawPath(leftMask, Paint()..color = maskShade);
    canvas.drawPath(rightMask, Paint()..color = maskShade);

    // Geometric wireframe contour & subtle forehead/snout facets
    final strokeP = Paint()
      ..color = lineColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(head, strokeP);
    canvas.drawPath(leftMask, strokeP..strokeWidth = 1.4);
    canvas.drawPath(rightMask, strokeP..strokeWidth = 1.4);

    // Inner ear geometric triangles
    final leftEarIn = Path()
      ..moveTo(c.dx - r * 0.31, c.dy - r * 0.32)
      ..lineTo(c.dx - r * 0.21, c.dy - r * 0.22)
      ..lineTo(c.dx - r * 0.34, c.dy - r * 0.18)
      ..close();
    final rightEarIn = Path()
      ..moveTo(c.dx + r * 0.31, c.dy - r * 0.32)
      ..lineTo(c.dx + r * 0.21, c.dy - r * 0.22)
      ..lineTo(c.dx + r * 0.34, c.dy - r * 0.18)
      ..close();
    canvas.drawPath(leftEarIn, Paint()..color = maskShade);
    canvas.drawPath(rightEarIn, Paint()..color = maskShade);

    // Sleek angled resolute raccoon eyes inside the bandit mask
    final eyePaint = Paint()
      ..color = const Color(0xFFF6F2FC).withValues(alpha: isDark ? 0.78 : 0.90);
    final leftEye = Path()
      ..moveTo(c.dx - r * 0.28, c.dy - r * 0.025)
      ..lineTo(c.dx - r * 0.14, c.dy + r * 0.015)
      ..lineTo(c.dx - r * 0.20, c.dy + r * 0.048)
      ..close();
    final rightEye = Path()
      ..moveTo(c.dx + r * 0.28, c.dy - r * 0.025)
      ..lineTo(c.dx + r * 0.14, c.dy + r * 0.015)
      ..lineTo(c.dx + r * 0.20, c.dy + r * 0.048)
      ..close();
    canvas.drawPath(leftEye, eyePaint);
    canvas.drawPath(rightEye, eyePaint);

    // Subtle snout bridge & shiny nose triangle
    canvas.drawLine(
      Offset(c.dx, c.dy - r * 0.24),
      Offset(c.dx, c.dy + r * 0.20),
      Paint()
        ..color = lineColor.withValues(alpha: 0.36)
        ..strokeWidth = 1.3,
    );
    final nose = Path()
      ..moveTo(c.dx - r * 0.085, c.dy + r * 0.22)
      ..lineTo(c.dx + r * 0.085, c.dy + r * 0.22)
      ..lineTo(c.dx, c.dy + r * 0.32)
      ..close();
    canvas.drawPath(
      nose,
      Paint()
        ..color = const Color(0xFFF6F2FC).withValues(alpha: isDark ? 0.68 : 0.84),
    );
  }

  void _paintPixelFlutedGlass(
    Canvas canvas,
    Size size,
    Color a1,
    Color a2,
  ) {
    final w = size.width;
    final h = size.height;
    // Organic botanical glow behind fluted vertical glass ribs
    canvas.drawCircle(
      Offset(w * 0.56, h * 0.42),
      w * 0.62,
      Paint()
        ..shader = RadialGradient(
          colors: [a2.withValues(alpha: isDark ? 0.28 : 0.42), Colors.transparent],
        ).createShader(
          Rect.fromCircle(center: Offset(w * 0.56, h * 0.42), radius: w * 0.62),
        ),
    );
    // Subtle vertical fluted-glass bands (Pixel 11 Android 17 signature)
    const int ribs = 14;
    final double ribW = w / ribs;
    for (int i = 0; i < ribs; i++) {
      final rect = Rect.fromLTWH(i * ribW, 0, ribW, h);
      canvas.drawRect(
        rect,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.centerLeft,
            end: Alignment.centerRight,
            colors: [
              Colors.white.withValues(alpha: isDark ? 0.04 : 0.08),
              a1.withValues(alpha: isDark ? 0.08 : 0.12),
              Colors.black.withValues(alpha: isDark ? 0.12 : 0.06),
            ],
          ).createShader(rect),
      );
    }
  }

  void _paintHyperOsSoftGlass(
    Canvas canvas,
    Size size,
    Color a1,
    Color a2,
  ) {
    final w = size.width;
    final h = size.height;
    // 3D glowing Soft Light Glass capsules (HyperOS 3/4)
    for (int i = 0; i < 3; i++) {
      final rect = Rect.fromCenter(
        center: Offset(w * (0.28 + i * 0.22), h * (0.42 + (i - 1) * 0.12)),
        width: w * 0.42,
        height: h * 0.48,
      );
      final rr = RRect.fromRectAndRadius(rect, Radius.circular(w * 0.21));
      canvas.drawRRect(
        rr,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              a1.withValues(alpha: isDark ? 0.34 : 0.44),
              a2.withValues(alpha: isDark ? 0.18 : 0.24),
            ],
          ).createShader(rect),
      );
      canvas.drawRRect(
        rr,
        Paint()
          ..color = Colors.white.withValues(alpha: isDark ? 0.16 : 0.30)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4,
      );
    }
  }

  void _paintHarmonyOrbitalRings(
    Canvas canvas,
    Size size,
    Color a1,
    Color a2,
  ) {
    final c = Offset(size.width * 0.5, size.height * 0.46);
    final baseR = math.min(size.width, size.height) * 0.46;
    canvas.drawCircle(
      c,
      baseR * 1.2,
      Paint()
        ..shader = RadialGradient(
          colors: [a2.withValues(alpha: 0.34), Colors.transparent],
        ).createShader(Rect.fromCircle(center: c, radius: baseR * 1.2)),
    );
    // Concentric glowing HarmonyOS 6 gold & cyan orbital rings
    for (int i = 0; i < 3; i++) {
      final r = baseR * (0.58 + i * 0.22);
      canvas.drawCircle(
        c,
        r,
        Paint()
          ..shader = SweepGradient(
            colors: [
              a1.withValues(alpha: isDark ? 0.72 : 0.55),
              a2.withValues(alpha: isDark ? 0.64 : 0.62),
              Colors.white.withValues(alpha: isDark ? 0.35 : 0.65),
              a1.withValues(alpha: isDark ? 0.72 : 0.55),
            ],
          ).createShader(Rect.fromCircle(center: c, radius: r))
          ..style = PaintingStyle.stroke
          ..strokeWidth = (10.0 - i * 2.5),
      );
    }
  }

  void _paintOneUiGlassRibbons(
    Canvas canvas,
    Size size,
    Color a1,
    Color a2,
  ) {
    final w = size.width;
    final h = size.height;
    // Galaxy S26 Ultra One UI 8.5 vertical translucent folded glass ribbons
    for (int i = 0; i < 5; i++) {
      final x = w * (0.10 + i * 0.20);
      final ribbon = Path()
        ..moveTo(x - w * 0.08, 0)
        ..cubicTo(
          x + w * 0.14,
          h * 0.33,
          x - w * 0.12,
          h * 0.66,
          x + w * 0.08,
          h,
        )
        ..lineTo(x + w * 0.24, h)
        ..cubicTo(
          x + w * 0.04,
          h * 0.66,
          x + w * 0.28,
          h * 0.33,
          x + w * 0.08,
          0,
        )
        ..close();
      canvas.drawPath(
        ribbon,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              (i.isEven ? a1 : a2).withValues(alpha: isDark ? 0.24 : 0.34),
              (i.isEven ? a2 : a1).withValues(alpha: isDark ? 0.16 : 0.26),
            ],
          ).createShader(Offset.zero & size),
      );
    }
  }

  void _paintColorOsMetallicArcs(
    Canvas canvas,
    Size size,
    Color a1,
    Color a2,
  ) {
    final w = size.width;
    final h = size.height;
    final c = Offset(w * 0.55, h * 0.50);
    for (int i = 0; i < 4; i++) {
      final r = math.min(w, h) * (0.36 + i * 0.16);
      canvas.drawArc(
        Rect.fromCircle(center: c, radius: r),
        -math.pi * 0.7 + i * 0.22,
        math.pi * 1.25,
        false,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              a1.withValues(alpha: isDark ? 0.58 : 0.48),
              a2.withValues(alpha: isDark ? 0.32 : 0.42),
              Colors.transparent,
            ],
          ).createShader(Rect.fromCircle(center: c, radius: r))
          ..style = PaintingStyle.stroke
          ..strokeWidth = 22.0 - i * 3.0
          ..strokeCap = StrokeCap.round,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _OsWallpaperPainter oldDelegate) =>
      oldDelegate.shell != shell || oldDelegate.isDark != isDark;
}
