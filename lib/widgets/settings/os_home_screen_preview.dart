import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../models/app_icon_variant.dart';
import '../../services/os_shell_detector.dart';
import 'os_standard_app_icons.dart';

/// Full-screen, platform-accurate OS home screen / desktop preview with zero
/// extra HUD buttons. Automatically matches [isDark] brightness and supports
/// live gyroscope wallpaper parallax plus exact [theaverSlotKey] target geometry
/// for seamless shared-element morphing.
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
          // 1. OS-authentic artistic wallpaper with subtle gyroscope parallax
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

  Color get _labelColor => Colors.white;

  List<Shadow> get _labelShadows => [
        Shadow(
          color: Colors.black.withValues(alpha: isDark ? 0.55 : 0.42),
          blurRadius: 4,
          offset: const Offset(0, 1),
        ),
      ];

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
              darkSurfaceRim: isDark &&
                  (shell == OsHomeShell.ios ||
                      shell == OsHomeShell.ipadOs ||
                      shell == OsHomeShell.macOs),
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
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 4,
            height: 4,
            margin: const EdgeInsets.only(right: 4),
            decoration: const BoxDecoration(
              color: Color(0xFFE95420),
              shape: BoxShape.circle,
            ),
          ),
          iconCore,
        ],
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
              color: Colors.white.withValues(alpha: 0.85),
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
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: List.generate(count, (i) {
        final selected = i == active;
        return Container(
          width: selected ? 7 : 6,
          height: selected ? 7 : 6,
          margin: const EdgeInsets.symmetric(horizontal: 3.5),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: selected ? 0.95 : 0.40),
            shape: BoxShape.circle,
          ),
        );
      }),
    );
  }

  Widget _glassCard({
    required Widget child,
    double radius = 22,
    EdgeInsetsGeometry padding = const EdgeInsets.all(14),
    Color? tint,
    double blur = 18,
  }) {
    final bg = tint ??
        (isDark
            ? Colors.black.withValues(alpha: 0.34)
            : Colors.white.withValues(alpha: 0.34));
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
              color: Colors.white.withValues(alpha: isDark ? 0.16 : 0.34),
              width: 0.8,
            ),
          ),
          child: child,
        ),
      ),
    );
  }

  double _mobileIconSize(BoxConstraints c) {
    final s = ((c.maxWidth - 72) / 4.8).clamp(48.0, 62.0);
    return c.maxHeight < 660 ? math.min(s, 52.0) : s;
  }

  // ---------------------------------------------------------------------------
  // 1. iOS (iPhone)
  // ---------------------------------------------------------------------------

  Widget _buildIosHome(
    BuildContext context,
    BoxConstraints c,
    bool isRu,
  ) {
    final iconSize = _mobileIconSize(c);
    final compact = c.maxHeight < 700;
    return SafeArea(
      child: Column(
        children: [
          SizedBox(height: compact ? 8 : 16),
          // 2x2 iOS Widgets row (Weather + Calendar)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Row(
              children: [
                Expanded(
                  child: Container(
                    height: compact ? 124 : 148,
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(24),
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: isDark
                            ? const [Color(0xFF1A2A52), Color(0xFF28467A)]
                            : const [Color(0xFF2A7EE8), Color(0xFF63B4FA)],
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.20),
                          blurRadius: 16,
                          offset: const Offset(0, 6),
                        ),
                      ],
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              isRu ? 'Москва' : 'Cupertino',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            Text(
                              '22°',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: compact ? 32 : 38,
                                fontWeight: FontWeight.w300,
                                height: 1.05,
                              ),
                            ),
                          ],
                        ),
                        Row(
                          children: [
                            const Icon(Icons.wb_sunny_rounded,
                                size: 15, color: Color(0xFFFFD60A)),
                            const SizedBox(width: 5),
                            Flexible(
                              child: Text(
                                isRu ? 'Ясно' : 'Sunny',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white70,
                                  fontSize: 11.5,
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
                const SizedBox(width: 14),
                Expanded(
                  child: Container(
                    height: compact ? 124 : 148,
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(24),
                      color: isDark
                          ? const Color(0xFF1C1C22).withValues(alpha: 0.92)
                          : Colors.white.withValues(alpha: 0.92),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.18),
                          blurRadius: 16,
                          offset: const Offset(0, 6),
                        ),
                      ],
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _dateLabel(isRu).toUpperCase(),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Color(0xFFFF3B30),
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 0.3,
                              ),
                            ),
                            Text(
                              '${DateTime.now().day}',
                              style: TextStyle(
                                color: isDark
                                    ? Colors.white
                                    : const Color(0xFF1C1C1E),
                                fontSize: compact ? 30 : 34,
                                fontWeight: FontWeight.w400,
                                height: 1.05,
                              ),
                            ),
                          ],
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 5),
                          decoration: BoxDecoration(
                            color: const Color(0xFF0A84FF)
                                .withValues(alpha: isDark ? 0.24 : 0.14),
                            borderRadius: BorderRadius.circular(8),
                            border: const Border(
                              left: BorderSide(
                                  color: Color(0xFF0A84FF), width: 2.5),
                            ),
                          ),
                          child: Text(
                            isRu ? 'Встреча • 15:00' : 'Design sync • 15:00',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: isDark
                                  ? Colors.white
                                  : const Color(0xFF1E293B),
                              fontSize: 10.5,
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

          SizedBox(height: compact ? 14 : 22),

          // App grid
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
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
                  _mobileRow([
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
                      kind: OsStandardAppKind.store,
                      label: 'App Store',
                      size: iconSize,
                    ),
                    _appTile(
                      kind: OsStandardAppKind.settings,
                      label: isRu ? 'Настройки' : 'Settings',
                      size: iconSize,
                    ),
                  ]),
                  if (!compact)
                    _mobileRow([
                      _appTile(
                        kind: OsStandardAppKind.mail,
                        label: isRu ? 'Почта' : 'Mail',
                        size: iconSize,
                      ),
                      _appTile(
                        kind: OsStandardAppKind.files,
                        label: isRu ? 'Файлы' : 'Files',
                        size: iconSize,
                      ),
                      _appTile(
                        kind: OsStandardAppKind.weather,
                        label: isRu ? 'Погода' : 'Weather',
                        size: iconSize,
                      ),
                      _appTile(
                        kind: OsStandardAppKind.calculator,
                        label: isRu ? 'Кальк.' : 'Calc',
                        size: iconSize,
                      ),
                    ]),
                ],
              ),
            ),
          ),

          // Spotlight pill
          Padding(
            padding: const EdgeInsets.only(bottom: 12, top: 4),
            child: _glassCard(
              radius: 14,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.search_rounded,
                      size: 13, color: Colors.white70),
                  const SizedBox(width: 4),
                  Text(
                    isRu ? 'Поиск' : 'Search',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
          ),

          // iOS Frosted Dock
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: _glassCard(
              radius: 30,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: [
                  _appTile(
                    kind: OsStandardAppKind.phone,
                    label: '',
                    size: iconSize * 0.94,
                    showLabel: false,
                  ),
                  _appTile(
                    kind: OsStandardAppKind.safari,
                    label: '',
                    size: iconSize * 0.94,
                    showLabel: false,
                  ),
                  _appTile(
                    kind: OsStandardAppKind.messages,
                    label: '',
                    size: iconSize * 0.94,
                    showLabel: false,
                  ),
                  _appTile(
                    kind: OsStandardAppKind.music,
                    label: '',
                    size: iconSize * 0.94,
                    showLabel: false,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // 2. iPadOS
  // ---------------------------------------------------------------------------

  Widget _buildIpadOsHome(
    BuildContext context,
    BoxConstraints c,
    bool isRu,
  ) {
    final iconSize = (c.maxWidth / 12.5).clamp(54.0, 68.0);
    return SafeArea(
      child: Column(
        children: [
          const SizedBox(height: 18),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 36),
            child: Row(
              children: [
                Expanded(
                  flex: 2,
                  child: _glassCard(
                    radius: 26,
                    padding: const EdgeInsets.all(18),
                    child: SizedBox(
                      height: 112,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(
                                isRu ? 'Погода' : 'Weather',
                                style: const TextStyle(
                                  color: Colors.white70,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const Text(
                                '22°',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 44,
                                  fontWeight: FontWeight.w300,
                                  height: 1.05,
                                ),
                              ),
                            ],
                          ),
                          const Icon(Icons.wb_sunny_rounded,
                              size: 46, color: Color(0xFFFFD60A)),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 24),
                Expanded(
                  flex: 4,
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
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 26),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 36),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.start,
                children: [
                  _mobileRow([
                    _appTile(
                      kind: OsStandardAppKind.calendar,
                      label: isRu ? 'Календарь' : 'Calendar',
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
                    _appTile(
                      kind: OsStandardAppKind.clock,
                      label: isRu ? 'Часы' : 'Clock',
                      size: iconSize,
                    ),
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
                  ]),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: _pageDots(2, 0),
          ),
          Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: _glassCard(
              radius: 28,
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _appTile(
                    kind: OsStandardAppKind.safari,
                    label: '',
                    size: iconSize * 0.86,
                    showLabel: false,
                  ),
                  const SizedBox(width: 14),
                  _appTile(
                    kind: OsStandardAppKind.messages,
                    label: '',
                    size: iconSize * 0.86,
                    showLabel: false,
                  ),
                  const SizedBox(width: 14),
                  _appTile(
                    kind: OsStandardAppKind.mail,
                    label: '',
                    size: iconSize * 0.86,
                    showLabel: false,
                  ),
                  const SizedBox(width: 14),
                  _appTile(
                    kind: OsStandardAppKind.music,
                    label: '',
                    size: iconSize * 0.86,
                    showLabel: false,
                  ),
                  const SizedBox(width: 14),
                  _appTile(
                    kind: OsStandardAppKind.files,
                    label: '',
                    size: iconSize * 0.86,
                    showLabel: false,
                  ),
                  Container(
                    width: 1,
                    height: iconSize * 0.65,
                    margin: const EdgeInsets.symmetric(horizontal: 14),
                    color: Colors.white24,
                  ),
                  _appTile(
                    kind: OsStandardAppKind.notes,
                    label: '',
                    size: iconSize * 0.86,
                    showLabel: false,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // 3. macOS (Sequoia style)
  // ---------------------------------------------------------------------------

  Widget _buildMacOsDesktop(
    BuildContext context,
    BoxConstraints c,
    bool isRu,
  ) {
    final dockIconSize = (c.maxWidth / 18).clamp(38.0, 54.0);
    return Column(
      children: [
        // Translucent macOS Menu Bar
        ClipRect(
          child: BackdropFilter(
            filter: ui.ImageFilter.blur(sigmaX: 16, sigmaY: 16),
            child: Container(
              height: 28,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              color: (isDark ? Colors.black : Colors.white)
                  .withValues(alpha: isDark ? 0.36 : 0.28),
              child: Row(
                children: [
                  const Icon(Icons.apple, size: 15, color: Colors.white),
                  const SizedBox(width: 14),
                  const Text(
                    'Finder',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (c.maxWidth > 540) ...[
                    const SizedBox(width: 14),
                    Text(
                      isRu ? 'Файл' : 'File',
                      style: const TextStyle(color: Colors.white, fontSize: 12.5),
                    ),
                    const SizedBox(width: 14),
                    Text(
                      isRu ? 'Правка' : 'Edit',
                      style: const TextStyle(color: Colors.white, fontSize: 12.5),
                    ),
                    const SizedBox(width: 14),
                    Text(
                      isRu ? 'Вид' : 'View',
                      style: const TextStyle(color: Colors.white, fontSize: 12.5),
                    ),
                  ],
                  const Spacer(),
                  const Icon(Icons.wifi_rounded, size: 14, color: Colors.white),
                  const SizedBox(width: 10),
                  const Icon(Icons.search_rounded, size: 14, color: Colors.white),
                  const SizedBox(width: 10),
                  const Icon(Icons.tune_rounded, size: 14, color: Colors.white),
                  const SizedBox(width: 12),
                  Text(
                    '${_dateLabel(isRu)}  ${_timeString()}',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),

        // Desktop widgets & clean space
        Expanded(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Align(
              alignment: Alignment.topRight,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _glassCard(
                    radius: 22,
                    padding: const EdgeInsets.all(14),
                    child: SizedBox(
                      width: 132,
                      height: 112,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            _dateLabel(isRu),
                            style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const Text(
                            '22°',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 38,
                              fontWeight: FontWeight.w300,
                            ),
                          ),
                          Row(
                            children: [
                              const Icon(Icons.wb_sunny_rounded,
                                  size: 14, color: Color(0xFFFFD60A)),
                              const SizedBox(width: 6),
                              Text(
                                isRu ? 'Ясно' : 'Clear',
                                style: const TextStyle(
                                    color: Colors.white70, fontSize: 11.5),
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
        ),

        // Iconic macOS Dock
        Padding(
          padding: const EdgeInsets.only(bottom: 10, left: 16, right: 16),
          child: _glassCard(
            radius: 22,
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              physics: const NeverScrollableScrollPhysics(),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  _macDockApp(OsStandardAppKind.finder, dockIconSize, active: true),
                  _macDockApp(OsStandardAppKind.safari, dockIconSize),
                  _macDockApp(OsStandardAppKind.messages, dockIconSize),
                  _macDockApp(OsStandardAppKind.mail, dockIconSize),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 5),
                    child: _buildTheaverSlot(
                      size: dockIconSize,
                      showLabel: false,
                      runningDotBottom: true,
                    ),
                  ),
                  _macDockApp(OsStandardAppKind.photos, dockIconSize),
                  _macDockApp(OsStandardAppKind.music, dockIconSize),
                  _macDockApp(OsStandardAppKind.notes, dockIconSize),
                  _macDockApp(OsStandardAppKind.settings, dockIconSize),
                  Container(
                    width: 1,
                    height: dockIconSize * 0.72,
                    margin: const EdgeInsets.fromLTRB(6, 0, 6, 8),
                    color: Colors.white24,
                  ),
                  _macDockApp(OsStandardAppKind.trash, dockIconSize),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _macDockApp(OsStandardAppKind kind, double size,
      {bool active = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 5),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          OsStandardAppIcon(
            kind: kind,
            shell: shell,
            size: size,
            isDark: isDark,
          ),
          const SizedBox(height: 3),
          Container(
            width: 4,
            height: 4,
            decoration: BoxDecoration(
              color: active
                  ? Colors.white.withValues(alpha: 0.85)
                  : Colors.transparent,
              shape: BoxShape.circle,
            ),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // 4. Windows 11
  // ---------------------------------------------------------------------------

  Widget _buildWindows11Desktop(
    BuildContext context,
    BoxConstraints c,
    bool isRu,
  ) {
    final desktopIconSize = (c.maxWidth / 22).clamp(42.0, 52.0);
    return Column(
      children: [
        // Desktop shortcuts grid (top-left, Windows style)
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 22, 20, 12),
            child: Align(
              alignment: Alignment.topLeft,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 78,
                    child: _appTile(
                      kind: OsStandardAppKind.trash,
                      label: isRu ? 'Корзина' : 'Recycle Bin',
                      size: desktopIconSize,
                    ),
                  ),
                  const SizedBox(height: 18),
                  SizedBox(
                    width: 78,
                    child: _appTile(
                      kind: OsStandardAppKind.files,
                      label: isRu ? 'Проводник' : 'Explorer',
                      size: desktopIconSize,
                    ),
                  ),
                  const SizedBox(height: 18),
                  SizedBox(
                    width: 78,
                    child: _buildTheaverSlot(
                      size: desktopIconSize,
                      showLabel: true,
                    ),
                  ),
                  const SizedBox(height: 18),
                  SizedBox(
                    width: 78,
                    child: _appTile(
                      kind: OsStandardAppKind.edge,
                      label: 'Edge',
                      size: desktopIconSize,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),

        // Windows 11 Centered Acrylic Taskbar
        ClipRect(
          child: BackdropFilter(
            filter: ui.ImageFilter.blur(sigmaX: 20, sigmaY: 20),
            child: Container(
              height: 48,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: BoxDecoration(
                color: isDark
                    ? const Color(0xFF1A1E28).withValues(alpha: 0.82)
                    : const Color(0xFFF3F6FB).withValues(alpha: 0.84),
                border: Border(
                  top: BorderSide(
                    color: (isDark ? Colors.white : Colors.black)
                        .withValues(alpha: 0.12),
                    width: 0.8,
                  ),
                ),
              ),
              child: Stack(
                alignment: Alignment.center,
                children: [
                  // Left weather mini chip
                  if (c.maxWidth > 540)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.wb_sunny_rounded,
                              size: 18, color: Color(0xFFF59E0B)),
                          const SizedBox(width: 7),
                          Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '22°C',
                                style: TextStyle(
                                  color: isDark ? Colors.white : Colors.black87,
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              Text(
                                isRu ? 'Ясно' : 'Sunny',
                                style: TextStyle(
                                  color: isDark
                                      ? Colors.white60
                                      : Colors.black54,
                                  fontSize: 10,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),

                  // Centered Windows 11 icons
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _winTaskIcon(OsStandardAppKind.winStart),
                      if (c.maxWidth > 480)
                        Container(
                          width: 112,
                          height: 30,
                          margin: const EdgeInsets.symmetric(horizontal: 6),
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          decoration: BoxDecoration(
                            color: (isDark ? Colors.white : Colors.black)
                                .withValues(alpha: 0.08),
                            borderRadius: BorderRadius.circular(15),
                            border: Border.all(
                              color: (isDark ? Colors.white : Colors.black)
                                  .withValues(alpha: 0.10),
                            ),
                          ),
                          child: Row(
                            children: [
                              Icon(Icons.search_rounded,
                                  size: 14,
                                  color: isDark
                                      ? Colors.white70
                                      : Colors.black54),
                              const SizedBox(width: 6),
                              Text(
                                isRu ? 'Поиск' : 'Search',
                                style: TextStyle(
                                  color: isDark
                                      ? Colors.white70
                                      : Colors.black54,
                                  fontSize: 11.5,
                                ),
                              ),
                            ],
                          ),
                        ),
                      _winTaskIcon(OsStandardAppKind.files),
                      _winTaskIcon(OsStandardAppKind.edge),
                      // Pinned Theaver mini icon in taskbar with active indicator
                      Container(
                        margin: const EdgeInsets.symmetric(horizontal: 4),
                        padding: const EdgeInsets.fromLTRB(6, 5, 6, 3),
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
                            const SizedBox(height: 3),
                            Container(
                              width: 12,
                              height: 2.5,
                              decoration: BoxDecoration(
                                color: const Color(0xFF38BDF8),
                                borderRadius: BorderRadius.circular(2),
                              ),
                            ),
                          ],
                        ),
                      ),
                      _winTaskIcon(OsStandardAppKind.msStore),
                      _winTaskIcon(OsStandardAppKind.settings),
                    ],
                  ),

                  // Right System Tray
                  Align(
                    alignment: Alignment.centerRight,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (c.maxWidth > 420) ...[
                          Icon(Icons.wifi_rounded,
                              size: 14,
                              color: isDark ? Colors.white : Colors.black87),
                          const SizedBox(width: 7),
                          Icon(Icons.volume_up_rounded,
                              size: 14,
                              color: isDark ? Colors.white : Colors.black87),
                          const SizedBox(width: 10),
                        ],
                        Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text(
                              _timeString(),
                              style: TextStyle(
                                color: isDark ? Colors.white : Colors.black87,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            Text(
                              '${DateTime.now().day.toString().padLeft(2, '0')}.${DateTime.now().month.toString().padLeft(2, '0')}.${DateTime.now().year}',
                              style: TextStyle(
                                color: isDark ? Colors.white70 : Colors.black54,
                                fontSize: 10,
                              ),
                            ),
                          ],
                        ),
                      ],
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

  Widget _winTaskIcon(OsStandardAppKind kind) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: OsStandardAppIcon(
        kind: kind,
        shell: shell,
        size: 24,
        isDark: isDark,
        showShadow: false,
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // 5. Ubuntu 24.04 (GNOME)
  // ---------------------------------------------------------------------------

  Widget _buildUbuntuDesktop(
    BuildContext context,
    BoxConstraints c,
    bool isRu,
  ) {
    final dockIcon = (c.maxHeight / 15).clamp(36.0, 46.0);
    return Column(
      children: [
        // GNOME Top Panel
        Container(
          height: 28,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          color: const Color(0xE0141418),
          child: Stack(
            alignment: Alignment.center,
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 18,
                      height: 6,
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                    const SizedBox(width: 5),
                    Container(
                      width: 6,
                      height: 6,
                      decoration: const BoxDecoration(
                        color: Colors.white38,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ],
                ),
              ),
              Text(
                '${_dateLabel(isRu)}  ${_timeString()}',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const Align(
                alignment: Alignment.centerRight,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.wifi_rounded, size: 14, color: Colors.white),
                    SizedBox(width: 8),
                    Icon(Icons.volume_up_rounded, size: 14, color: Colors.white),
                    SizedBox(width: 8),
                    Icon(Icons.power_settings_new_rounded,
                        size: 14, color: Colors.white),
                  ],
                ),
              ),
            ],
          ),
        ),

        // Left Ubuntu Dock + clean desktop
        Expanded(
          child: Row(
            children: [
              Container(
                width: dockIcon + 20,
                padding: const EdgeInsets.symmetric(vertical: 12),
                color: const Color(0xCC1A151D),
                child: Column(
                  children: [
                    _ubuntuDockItem(OsStandardAppKind.firefox, dockIcon),
                    const SizedBox(height: 12),
                    _ubuntuDockItem(OsStandardAppKind.files, dockIcon),
                    const SizedBox(height: 12),
                    _buildTheaverSlot(
                      size: dockIcon,
                      showLabel: false,
                      runningDotLeft: true,
                    ),
                    const SizedBox(height: 12),
                    _ubuntuDockItem(OsStandardAppKind.terminal, dockIcon),
                    const SizedBox(height: 12),
                    _ubuntuDockItem(OsStandardAppKind.music, dockIcon),
                    const SizedBox(height: 12),
                    _ubuntuDockItem(OsStandardAppKind.settings, dockIcon),
                    const Spacer(),
                    OsStandardAppIcon(
                      kind: OsStandardAppKind.ubuntuApps,
                      shell: shell,
                      size: dockIcon * 0.84,
                      isDark: isDark,
                      showShadow: false,
                    ),
                  ],
                ),
              ),
              const Expanded(child: SizedBox.shrink()),
            ],
          ),
        ),
      ],
    );
  }

  Widget _ubuntuDockItem(OsStandardAppKind kind, double size) {
    return Padding(
      padding: const EdgeInsets.only(left: 8),
      child: OsStandardAppIcon(
        kind: kind,
        shell: shell,
        size: size,
        isDark: isDark,
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // 6. Material Android (Pixel)
  // ---------------------------------------------------------------------------

  Widget _buildPixelHome(
    BuildContext context,
    BoxConstraints c,
    bool isRu,
  ) {
    final iconSize = _mobileIconSize(c);
    final compact = c.maxHeight < 700;
    return SafeArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(height: compact ? 14 : 26),
          // Signature Pixel "At a Glance" header
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 26),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _dateLabel(isRu),
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: compact ? 22 : 26,
                    fontWeight: FontWeight.w400,
                    shadows: _labelShadows,
                  ),
                ),
                const SizedBox(height: 5),
                Row(
                  children: [
                    const Icon(Icons.wb_sunny_rounded,
                        size: 18, color: Color(0xFFFFD54F)),
                    const SizedBox(width: 6),
                    Text(
                      '22°C',
                      style: TextStyle(
                        color: Colors.white,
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

          const Spacer(),

          // Pixel circular icon grid sitting in lower ergonomic half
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
                    kind: OsStandardAppKind.maps,
                    label: isRu ? 'Карты' : 'Maps',
                    size: iconSize,
                  ),
                  _buildTheaverSlot(size: iconSize),
                  _appTile(
                    kind: OsStandardAppKind.youtube,
                    label: 'YouTube',
                    size: iconSize,
                  ),
                ]),
                SizedBox(height: compact ? 16 : 24),
                _mobileRow([
                  _appTile(
                    kind: OsStandardAppKind.calendar,
                    label: isRu ? 'Календарь' : 'Calendar',
                    size: iconSize,
                  ),
                  _appTile(
                    kind: OsStandardAppKind.clock,
                    label: isRu ? 'Часы' : 'Clock',
                    size: iconSize,
                  ),
                  _appTile(
                    kind: OsStandardAppKind.store,
                    label: 'Play Store',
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

          SizedBox(height: compact ? 16 : 26),
          Center(child: _pageDots(2, 0)),
          SizedBox(height: compact ? 12 : 18),

          // Pixel favorite dock row
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: _mobileRow([
              _appTile(
                kind: OsStandardAppKind.phone,
                label: '',
                size: iconSize * 0.94,
                showLabel: false,
              ),
              _appTile(
                kind: OsStandardAppKind.messages,
                label: '',
                size: iconSize * 0.94,
                showLabel: false,
              ),
              _appTile(
                kind: OsStandardAppKind.chrome,
                label: '',
                size: iconSize * 0.94,
                showLabel: false,
              ),
              _appTile(
                kind: OsStandardAppKind.camera,
                label: '',
                size: iconSize * 0.94,
                showLabel: false,
              ),
            ]),
          ),

          // Signature Pixel bottom Google Search Pill
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 14),
            child: Container(
              height: 48,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              decoration: BoxDecoration(
                color: isDark
                    ? const Color(0xFF20252E).withValues(alpha: 0.90)
                    : const Color(0xFFF3F6FC).withValues(alpha: 0.92),
                borderRadius: BorderRadius.circular(24),
              ),
              child: Row(
                children: [
                  const Text(
                    'G',
                    style: TextStyle(
                      color: Color(0xFF4285F4),
                      fontSize: 20,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const Spacer(),
                  Icon(Icons.mic_rounded,
                      size: 20,
                      color: isDark ? Colors.white70 : const Color(0xFF475569)),
                  const SizedBox(width: 14),
                  Icon(Icons.center_focus_strong_rounded,
                      size: 20,
                      color: isDark ? Colors.white70 : const Color(0xFF475569)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // 7. Xiaomi HyperOS (Xiaomi / Redmi / POCO)
  // ---------------------------------------------------------------------------

  Widget _buildHyperOsHome(
    BuildContext context,
    BoxConstraints c,
    bool isRu,
  ) {
    final iconSize = _mobileIconSize(c);
    final compact = c.maxHeight < 700;
    return SafeArea(
      child: Column(
        children: [
          SizedBox(height: compact ? 10 : 18),
          // HyperOS Bold Clock + Frosted Weather Pill
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 22),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _timeString(),
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: compact ? 40 : 48,
                          fontWeight: FontWeight.w300,
                          letterSpacing: -1.2,
                          height: 1.0,
                          shadows: _labelShadows,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        _dateLabel(isRu),
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.88),
                          fontSize: 13.5,
                          fontWeight: FontWeight.w500,
                          shadows: _labelShadows,
                        ),
                      ),
                    ],
                  ),
                ),
                _glassCard(
                  radius: 22,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.wb_sunny_rounded,
                          size: 24, color: Color(0xFFFFCA28)),
                      const SizedBox(height: 4),
                      const Text(
                        '22°',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 19,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        isRu ? 'Ясно' : 'Sunny',
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 10.5,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          SizedBox(height: compact ? 14 : 24),

          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  _mobileRow([
                    _appTile(
                      kind: OsStandardAppKind.photos,
                      label: isRu ? 'Галерея' : 'Gallery',
                      size: iconSize,
                    ),
                    _appTile(
                      kind: OsStandardAppKind.camera,
                      label: isRu ? 'Камера' : 'Camera',
                      size: iconSize,
                    ),
                    _buildTheaverSlot(size: iconSize),
                    _appTile(
                      kind: OsStandardAppKind.notes,
                      label: isRu ? 'Заметки' : 'Notes',
                      size: iconSize,
                    ),
                  ]),
                  _mobileRow([
                    _appTile(
                      kind: OsStandardAppKind.files,
                      label: isRu ? 'Проводник' : 'Files',
                      size: iconSize,
                    ),
                    _appTile(
                      kind: OsStandardAppKind.clock,
                      label: isRu ? 'Часы' : 'Clock',
                      size: iconSize,
                    ),
                    _appTile(
                      kind: OsStandardAppKind.store,
                      label: 'Play Store',
                      size: iconSize,
                    ),
                    _appTile(
                      kind: OsStandardAppKind.settings,
                      label: isRu ? 'Настройки' : 'Settings',
                      size: iconSize,
                    ),
                  ]),
                  if (!compact)
                    _mobileRow([
                      _appTile(
                        kind: OsStandardAppKind.weather,
                        label: isRu ? 'Погода' : 'Weather',
                        size: iconSize,
                      ),
                      _appTile(
                        kind: OsStandardAppKind.music,
                        label: isRu ? 'Музыка' : 'Music',
                        size: iconSize,
                      ),
                      _appTile(
                        kind: OsStandardAppKind.maps,
                        label: isRu ? 'Карты' : 'Maps',
                        size: iconSize,
                      ),
                      _appTile(
                        kind: OsStandardAppKind.calculator,
                        label: isRu ? 'Кальк.' : 'Calc',
                        size: iconSize,
                      ),
                    ]),
                ],
              ),
            ),
          ),

          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: _pageDots(3, 1),
          ),

          // HyperOS Translucent Dock
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
            child: _glassCard(
              radius: 26,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: [
                  _appTile(
                    kind: OsStandardAppKind.phone,
                    label: '',
                    size: iconSize * 0.94,
                    showLabel: false,
                  ),
                  _appTile(
                    kind: OsStandardAppKind.messages,
                    label: '',
                    size: iconSize * 0.94,
                    showLabel: false,
                  ),
                  _appTile(
                    kind: OsStandardAppKind.chrome,
                    label: '',
                    size: iconSize * 0.94,
                    showLabel: false,
                  ),
                  _appTile(
                    kind: OsStandardAppKind.camera,
                    label: '',
                    size: iconSize * 0.94,
                    showLabel: false,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // 8. Huawei EMUI / HarmonyOS
  // ---------------------------------------------------------------------------

  Widget _buildHarmonyOsHome(
    BuildContext context,
    BoxConstraints c,
    bool isRu,
  ) {
    final iconSize = _mobileIconSize(c);
    final compact = c.maxHeight < 700;
    return SafeArea(
      child: Column(
        children: [
          SizedBox(height: compact ? 10 : 18),
          // HarmonyOS Signature Service Card + Large Service Folder row
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Row(
              children: [
                // Service Weather Card
                Expanded(
                  child: _glassCard(
                    radius: 22,
                    padding: const EdgeInsets.all(14),
                    child: SizedBox(
                      height: compact ? 116 : 132,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Flexible(
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  alignment: Alignment.centerLeft,
                                  child: Text(
                                    _timeString(),
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 24,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              const Icon(Icons.wb_sunny_rounded,
                                  size: 22, color: Color(0xFFFFD54F)),
                            ],
                          ),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                '22°',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 22,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              Text(
                                _dateLabel(isRu),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white70,
                                  fontSize: 11,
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
                // Signature Huawei Large 2x2 Service Folder
                Expanded(
                  child: _glassCard(
                    radius: 22,
                    padding: const EdgeInsets.all(12),
                    child: SizedBox(
                      height: compact ? 120 : 136,
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.spaceAround,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceAround,
                            children: [
                              OsStandardAppIcon(
                                kind: OsStandardAppKind.mail,
                                shell: shell,
                                size: compact ? 42 : 46,
                                isDark: isDark,
                              ),
                              OsStandardAppIcon(
                                kind: OsStandardAppKind.notes,
                                shell: shell,
                                size: compact ? 42 : 46,
                                isDark: isDark,
                              ),
                            ],
                          ),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceAround,
                            children: [
                              OsStandardAppIcon(
                                kind: OsStandardAppKind.files,
                                shell: shell,
                                size: compact ? 42 : 46,
                                isDark: isDark,
                              ),
                              OsStandardAppIcon(
                                kind: OsStandardAppKind.calculator,
                                shell: shell,
                                size: compact ? 42 : 46,
                                isDark: isDark,
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),

          SizedBox(height: compact ? 14 : 24),

          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  _mobileRow([
                    _appTile(
                      kind: OsStandardAppKind.photos,
                      label: isRu ? 'Галерея' : 'Gallery',
                      size: iconSize,
                    ),
                    _appTile(
                      kind: OsStandardAppKind.camera,
                      label: isRu ? 'Камера' : 'Camera',
                      size: iconSize,
                    ),
                    _buildTheaverSlot(size: iconSize),
                    _appTile(
                      kind: OsStandardAppKind.store,
                      label: 'AppGallery',
                      size: iconSize,
                    ),
                  ]),
                  _mobileRow([
                    _appTile(
                      kind: OsStandardAppKind.calendar,
                      label: isRu ? 'Календарь' : 'Calendar',
                      size: iconSize,
                    ),
                    _appTile(
                      kind: OsStandardAppKind.clock,
                      label: isRu ? 'Часы' : 'Clock',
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
          ),

          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: _pageDots(2, 0),
          ),

          // Classic transparent EMUI / HarmonyOS dock
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 18),
            child: _mobileRow([
              _appTile(
                kind: OsStandardAppKind.phone,
                label: '',
                size: iconSize * 0.94,
                showLabel: false,
              ),
              _appTile(
                kind: OsStandardAppKind.messages,
                label: '',
                size: iconSize * 0.94,
                showLabel: false,
              ),
              _appTile(
                kind: OsStandardAppKind.chrome,
                label: '',
                size: iconSize * 0.94,
                showLabel: false,
              ),
              _appTile(
                kind: OsStandardAppKind.camera,
                label: '',
                size: iconSize * 0.94,
                showLabel: false,
              ),
            ]),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // 9. Samsung One UI
  // ---------------------------------------------------------------------------

  Widget _buildOneUiHome(
    BuildContext context,
    BoxConstraints c,
    bool isRu,
  ) {
    final iconSize = _mobileIconSize(c);
    final compact = c.maxHeight < 700;
    return SafeArea(
      child: Column(
        children: [
          SizedBox(height: compact ? 14 : 24),
          // One UI stacked Weather + Clock translucent pill card
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: _glassCard(
              radius: 26,
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _timeString(),
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: compact ? 32 : 38,
                            fontWeight: FontWeight.w500,
                            height: 1.0,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          _dateLabel(isRu),
                          style: const TextStyle(
                            color: Colors.white70,
                            fontSize: 13,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const Icon(Icons.wb_sunny_rounded,
                      size: 30, color: Color(0xFFFFD60A)),
                  const SizedBox(width: 8),
                  const Text(
                    '22°',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 30,
                      fontWeight: FontWeight.w400,
                    ),
                  ),
                ],
              ),
            ),
          ),

          const Spacer(),

          // One UI ergonomic lower icon grid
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
                SizedBox(height: compact ? 16 : 24),
                _mobileRow([
                  _appTile(
                    kind: OsStandardAppKind.calendar,
                    label: isRu ? 'Календарь' : 'Calendar',
                    size: iconSize,
                  ),
                  _appTile(
                    kind: OsStandardAppKind.clock,
                    label: isRu ? 'Часы' : 'Clock',
                    size: iconSize,
                  ),
                  _appTile(
                    kind: OsStandardAppKind.store,
                    label: 'Play Store',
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

          SizedBox(height: compact ? 16 : 24),
          _pageDots(3, 0),
          SizedBox(height: compact ? 12 : 16),

          // One UI Dock
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: _glassCard(
              radius: 28,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: [
                  _appTile(
                    kind: OsStandardAppKind.phone,
                    label: '',
                    size: iconSize * 0.94,
                    showLabel: false,
                  ),
                  _appTile(
                    kind: OsStandardAppKind.messages,
                    label: '',
                    size: iconSize * 0.94,
                    showLabel: false,
                  ),
                  _appTile(
                    kind: OsStandardAppKind.chrome,
                    label: '',
                    size: iconSize * 0.94,
                    showLabel: false,
                  ),
                  _appTile(
                    kind: OsStandardAppKind.camera,
                    label: '',
                    size: iconSize * 0.94,
                    showLabel: false,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // 10. ColorOS (BBK: OPPO / OnePlus / Realme / Vivo / iQOO)
  // ---------------------------------------------------------------------------

  Widget _buildColorOsHome(
    BuildContext context,
    BoxConstraints c,
    bool isRu,
  ) {
    final iconSize = _mobileIconSize(c);
    final compact = c.maxHeight < 700;
    return SafeArea(
      child: Column(
        children: [
          SizedBox(height: compact ? 10 : 18),
          // Aquamorphic Dual Fluid Widget
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: _glassCard(
              radius: 24,
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _timeString(),
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: compact ? 36 : 42,
                            fontWeight: FontWeight.w600,
                            letterSpacing: -1.0,
                            height: 1.0,
                          ),
                        ),
                        const SizedBox(height: 5),
                        Text(
                          _dateLabel(isRu),
                          style: const TextStyle(
                            color: Colors.white70,
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 10),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.wb_sunny_rounded,
                            size: 22, color: Color(0xFFFFD54F)),
                        SizedBox(width: 8),
                        Text(
                          '22°',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 22,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),

          SizedBox(height: compact ? 14 : 24),

          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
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
                  _mobileRow([
                    _appTile(
                      kind: OsStandardAppKind.notes,
                      label: isRu ? 'Заметки' : 'Notes',
                      size: iconSize,
                    ),
                    _appTile(
                      kind: OsStandardAppKind.music,
                      label: isRu ? 'Музыка' : 'Music',
                      size: iconSize,
                    ),
                    _appTile(
                      kind: OsStandardAppKind.store,
                      label: 'Play Store',
                      size: iconSize,
                    ),
                    _appTile(
                      kind: OsStandardAppKind.settings,
                      label: isRu ? 'Настройки' : 'Settings',
                      size: iconSize,
                    ),
                  ]),
                  if (!compact)
                    _mobileRow([
                      _appTile(
                        kind: OsStandardAppKind.youtube,
                        label: 'YouTube',
                        size: iconSize,
                      ),
                      _appTile(
                        kind: OsStandardAppKind.files,
                        label: isRu ? 'Файлы' : 'Files',
                        size: iconSize,
                      ),
                      _appTile(
                        kind: OsStandardAppKind.clock,
                        label: isRu ? 'Часы' : 'Clock',
                        size: iconSize,
                      ),
                      _appTile(
                        kind: OsStandardAppKind.calculator,
                        label: isRu ? 'Кальк.' : 'Calc',
                        size: iconSize,
                      ),
                    ]),
                ],
              ),
            ),
          ),

          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: _pageDots(2, 0),
          ),

          // ColorOS Clean Floating Dock
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: _glassCard(
              radius: 26,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: [
                  _appTile(
                    kind: OsStandardAppKind.phone,
                    label: '',
                    size: iconSize * 0.94,
                    showLabel: false,
                  ),
                  _appTile(
                    kind: OsStandardAppKind.messages,
                    label: '',
                    size: iconSize * 0.94,
                    showLabel: false,
                  ),
                  _appTile(
                    kind: OsStandardAppKind.chrome,
                    label: '',
                    size: iconSize * 0.94,
                    showLabel: false,
                  ),
                  _appTile(
                    kind: OsStandardAppKind.camera,
                    label: '',
                    size: iconSize * 0.94,
                    showLabel: false,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Paints rich, realistic OS-signature wallpapers (Windows 11 Bloom, Ubuntu
/// Noble Numbat curves, macOS Sequoia mountain dusk, iOS/iPadOS silk arcs,
/// Pixel Material You waves, HyperOS silk, HarmonyOS glass sphere, One UI
/// ribbon, ColorOS aquamorphic ripples) tailored for Dark and Light modes.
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

    // Rich diagonal base gradient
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

    if (shell == OsHomeShell.windows11) {
      _paintWindowsBloom(canvas, size, accent1, accent2);
    } else if (shell == OsHomeShell.macOs) {
      _paintMacMountainRidges(canvas, size, accent1, accent2);
    } else if (shell == OsHomeShell.harmonyOs) {
      _paintHarmonyOrb(canvas, size, accent1, accent2);
    } else {
      _paintOrganicRibbons(canvas, size, accent1, accent2);
    }
  }

  (Color, Color, Color, Color, Color) _paletteFor(
      OsHomeShell shell, bool dark) {
    switch (shell) {
      case OsHomeShell.ios:
      case OsHomeShell.ipadOs:
        return dark
            ? (
                const Color(0xFF0A1026),
                const Color(0xFF1A153E),
                const Color(0xFF0E1B36),
                const Color(0xFF6366F1),
                const Color(0xFFEC4899),
              )
            : (
                const Color(0xFF6BA6FF),
                const Color(0xFF9E8CFF),
                const Color(0xFFFFB7B2),
                const Color(0xFF38BDF8),
                const Color(0xFFF472B6),
              );
      case OsHomeShell.macOs:
        return dark
            ? (
                const Color(0xFF0B1426),
                const Color(0xFF1F2B4D),
                const Color(0xFF2E1E3F),
                const Color(0xFF38BDF8),
                const Color(0xFFF97316),
              )
            : (
                const Color(0xFF3A7BD5),
                const Color(0xFF6BA3D6),
                const Color(0xFFE8A87C),
                const Color(0xFF93C5FD),
                const Color(0xFFFDBA74),
              );
      case OsHomeShell.windows11:
        return dark
            ? (
                const Color(0xFF060E1F),
                const Color(0xFF0A1D3D),
                const Color(0xFF050B18),
                const Color(0xFF2563EB),
                const Color(0xFF38BDF8),
              )
            : (
                const Color(0xFFDCECFB),
                const Color(0xFFC5E1FA),
                const Color(0xFFEAF3FC),
                const Color(0xFF3B82F6),
                const Color(0xFF0284C7),
              );
      case OsHomeShell.ubuntu:
        return dark
            ? (
                const Color(0xFF2C001E),
                const Color(0xFF5E1B3E),
                const Color(0xFF1F091A),
                const Color(0xFFE95420),
                const Color(0xFF9B266D),
              )
            : (
                const Color(0xFF6B1E4E),
                const Color(0xFFA53052),
                const Color(0xFFE95420),
                const Color(0xFFF59E0B),
                const Color(0xFF77216F),
              );
      case OsHomeShell.pixel:
        return dark
            ? (
                const Color(0xFF0E1D21),
                const Color(0xFF19353B),
                const Color(0xFF102028),
                const Color(0xFF2DD4BF),
                const Color(0xFF60A5FA),
              )
            : (
                const Color(0xFF5FA8A0),
                const Color(0xFF7AB8C4),
                const Color(0xFFA7D4C5),
                const Color(0xFF14B8A6),
                const Color(0xFF3B82F6),
              );
      case OsHomeShell.hyperOs:
        return dark
            ? (
                const Color(0xFF0F1326),
                const Color(0xFF231942),
                const Color(0xFF12182C),
                const Color(0xFFFF6B35),
                const Color(0xFF38BDF8),
              )
            : (
                const Color(0xFF5792E8),
                const Color(0xFF8B99F2),
                const Color(0xFFF6B297),
                const Color(0xFFFF8A5B),
                const Color(0xFF60A5FA),
              );
      case OsHomeShell.harmonyOs:
        return dark
            ? (
                const Color(0xFF061523),
                const Color(0xFF0C2A42),
                const Color(0xFF091B2C),
                const Color(0xFF0EA5E9),
                const Color(0xFF34D399),
              )
            : (
                const Color(0xFF428CE6),
                const Color(0xFF5CC1E8),
                const Color(0xFF9ADED9),
                const Color(0xFF38BDF8),
                const Color(0xFF2DD4BF),
              );
      case OsHomeShell.oneUi:
        return dark
            ? (
                const Color(0xFF0D1126),
                const Color(0xFF1F2354),
                const Color(0xFF11152E),
                const Color(0xFF6366F1),
                const Color(0xFF38BDF8),
              )
            : (
                const Color(0xFF5C85E6),
                const Color(0xFF8F9BF2),
                const Color(0xFFC5B4F8),
                const Color(0xFF818CF8),
                const Color(0xFF60A5FA),
              );
      case OsHomeShell.colorOs:
        return dark
            ? (
                const Color(0xFF081D24),
                const Color(0xFF113842),
                const Color(0xFF1E2238),
                const Color(0xFF2DD4BF),
                const Color(0xFFFB7185),
              )
            : (
                const Color(0xFF3AA6B9),
                const Color(0xFF6FC7CF),
                const Color(0xFFF4A896),
                const Color(0xFF2DD4BF),
                const Color(0xFFFB7185),
              );
    }
  }

  void _paintWindowsBloom(Canvas canvas, Size size, Color a1, Color a2) {
    final c = Offset(size.width * 0.52, size.height * 0.46);
    final baseR = math.min(size.width, size.height) * 0.36;
    for (int i = 0; i < 5; i++) {
      final angle = -0.7 + i * 0.48;
      canvas.save();
      canvas.translate(c.dx, c.dy);
      canvas.rotate(angle);
      final oval = Rect.fromCenter(
        center: Offset(baseR * 0.32, 0),
        width: baseR * 1.45,
        height: baseR * 0.82,
      );
      canvas.drawOval(
        oval,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              a2.withValues(alpha: isDark ? 0.55 - i * 0.06 : 0.72 - i * 0.08),
              a1.withValues(alpha: isDark ? 0.48 - i * 0.05 : 0.58 - i * 0.07),
            ],
          ).createShader(oval),
      );
      canvas.restore();
    }
  }

  void _paintMacMountainRidges(Canvas canvas, Size size, Color a1, Color a2) {
    final w = size.width;
    final h = size.height;
    // Glowing dusk sun halo
    canvas.drawCircle(
      Offset(w * 0.64, h * 0.34),
      w * 0.32,
      Paint()
        ..shader = RadialGradient(
          colors: [
            a2.withValues(alpha: isDark ? 0.36 : 0.48),
            Colors.transparent,
          ],
        ).createShader(
          Rect.fromCircle(center: Offset(w * 0.64, h * 0.34), radius: w * 0.32),
        ),
    );
    // Layered silhouette mountain ridges
    for (int layer = 0; layer < 3; layer++) {
      final yBase = h * (0.56 + layer * 0.12);
      final path = Path()..moveTo(0, h);
      path.lineTo(0, yBase);
      path.quadraticBezierTo(
        w * (0.28 + layer * 0.08),
        yBase - h * (0.14 - layer * 0.025),
        w * (0.56 + layer * 0.05),
        yBase + h * 0.02,
      );
      path.quadraticBezierTo(
        w * 0.80,
        yBase - h * (0.12 - layer * 0.02),
        w,
        yBase + h * 0.04,
      );
      path.lineTo(w, h);
      path.close();
      canvas.drawPath(
        path,
        Paint()
          ..color = Color.lerp(
            isDark ? const Color(0xFF141D35) : const Color(0xFF3E6196),
            isDark ? const Color(0xFF070C18) : const Color(0xFF1D3557),
            layer / 2.0,
          )!
              .withValues(alpha: 0.72 + layer * 0.10),
      );
    }
  }

  void _paintHarmonyOrb(Canvas canvas, Size size, Color a1, Color a2) {
    final c = Offset(size.width * 0.5, size.height * 0.44);
    final r = math.min(size.width, size.height) * 0.44;
    canvas.drawCircle(
      c,
      r * 1.25,
      Paint()
        ..shader = RadialGradient(
          colors: [a1.withValues(alpha: 0.42), Colors.transparent],
        ).createShader(Rect.fromCircle(center: c, radius: r * 1.25)),
    );
    canvas.drawCircle(
      c,
      r * 0.78,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(-0.35, -0.35),
          colors: [
            Colors.white.withValues(alpha: isDark ? 0.35 : 0.65),
            a2.withValues(alpha: 0.55),
            a1.withValues(alpha: 0.28),
          ],
        ).createShader(Rect.fromCircle(center: c, radius: r * 0.78)),
    );
  }

  void _paintOrganicRibbons(Canvas canvas, Size size, Color a1, Color a2) {
    final w = size.width;
    final h = size.height;
    // Soft luminous atmospheric spheres
    canvas.drawCircle(
      Offset(w * 0.22, h * 0.26),
      w * 0.58,
      Paint()
        ..shader = RadialGradient(
          colors: [
            a1.withValues(alpha: isDark ? 0.42 : 0.48),
            Colors.transparent,
          ],
        ).createShader(
          Rect.fromCircle(center: Offset(w * 0.22, h * 0.26), radius: w * 0.58),
        ),
    );
    canvas.drawCircle(
      Offset(w * 0.82, h * 0.68),
      w * 0.62,
      Paint()
        ..shader = RadialGradient(
          colors: [
            a2.withValues(alpha: isDark ? 0.38 : 0.46),
            Colors.transparent,
          ],
        ).createShader(
          Rect.fromCircle(center: Offset(w * 0.82, h * 0.68), radius: w * 0.62),
        ),
    );
    // Flowing translucent silk ribbon curve across the middle
    final wave = Path()
      ..moveTo(-w * 0.1, h * 0.44)
      ..cubicTo(w * 0.26, h * 0.24, w * 0.62, h * 0.64, w * 1.1, h * 0.38)
      ..lineTo(w * 1.1, h * 0.72)
      ..cubicTo(w * 0.66, h * 0.92, w * 0.30, h * 0.50, -w * 0.1, h * 0.68)
      ..close();
    canvas.drawPath(
      wave,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            a1.withValues(alpha: isDark ? 0.24 : 0.28),
            a2.withValues(alpha: isDark ? 0.20 : 0.24),
          ],
        ).createShader(Offset.zero & size),
    );
  }

  @override
  bool shouldRepaint(covariant _OsWallpaperPainter oldDelegate) =>
      oldDelegate.shell != shell || oldDelegate.isDark != isDark;
}
