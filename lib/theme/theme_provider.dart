import 'dart:async';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/app_icon_variant.dart';
import '../models/theav_theme.dart';
import '../services/account_manager.dart';
import '../services/app_icon_service.dart';
import '../services/theav_theme_service.dart';
import 'app_icon_theme_presets.dart';
import 'app_theme.dart';

class ThemeProvider extends ChangeNotifier {
  ThemeMode _themeMode = ThemeMode.system;
  bool _scheduleEnabled = false;
  TimeOfDay _darkStart = const TimeOfDay(hour: 22, minute: 0);
  TimeOfDay _darkEnd = const TimeOfDay(hour: 7, minute: 0);
  double _messageFontSize = 16.0;
  Timer? _scheduleTimer;

  final TheavThemeService _service = TheavThemeService();
  String? _currentUserId;
  String? _accountUidAtSwitch;
  int _switchEpoch = 0;
  bool _disposed = false;

  ThemeProvider() {
    _service.addListener(_onServiceChanged);
    _service.init();

    final accountManager = AccountManager();
    accountManager.removeListener(_onAccountManagerChanged);
    accountManager.addListener(_onAccountManagerChanged);

    final currentUid = accountManager.currentAccount?.userId;
    unawaited(_switchUserThemeMode(currentUid));
  }

  String? get currentUserId => _currentUserId;

  void _notifySafely() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  /// Verifies that a local persistence or in-memory mutation still belongs to
  /// the active owner. Allows isolated unit tests without [AccountManager]
  /// while immediately aborting stale writes during real multi-account switches
  /// (including the pre-notify window after [AccountManager.setCurrentAccount]).
  bool _isCurrentLocalOwner(int expectedEpoch, String? expectedUid) {
    if (_disposed) return false;
    if (expectedEpoch != _switchEpoch || _currentUserId != expectedUid) {
      return false;
    }
    final currentAccUid = AccountManager().currentAccount?.userId;
    if (currentAccUid != expectedUid && currentAccUid != _accountUidAtSwitch) {
      return false;
    }
    return true;
  }

  void _onServiceChanged() {
    _notifySafely();
  }

  void _onAccountManagerChanged() {
    if (_disposed) return;
    final newUid = AccountManager().currentAccount?.userId;
    if (newUid != _currentUserId) {
      unawaited(_switchUserThemeMode(newUid));
    } else if (_accountUidAtSwitch != newUid) {
      _accountUidAtSwitch = newUid;
    }
  }

  String _userKey(String? uid, String suffix) =>
      uid != null && uid.isNotEmpty ? 'user_${uid}_$suffix' : suffix;

  String _themeModeKey(String? uid) => _userKey(uid, 'theme_mode');

  /// Evaluates whether [now] falls inside the scheduled dark window `[start, end)`.
  static bool isTimeInDarkSchedule(
    DateTime now,
    TimeOfDay start,
    TimeOfDay end,
  ) {
    final nowMins = now.hour * 60 + now.minute;
    final startMins = start.hour * 60 + start.minute;
    final endMins = end.hour * 60 + end.minute;
    if (startMins == endMins) return false;
    if (startMins < endMins) {
      return nowMins >= startMins && nowMins < endMins;
    }
    // Overnight window, e.g. 22:00 -> 07:00
    return nowMins >= startMins || nowMins < endMins;
  }

  Future<void> _switchUserThemeMode(String? userId) async {
    if (_disposed) return;
    final epoch = ++_switchEpoch;
    _currentUserId = userId;
    _accountUidAtSwitch = AccountManager().currentAccount?.userId;

    // Pre-capture user-scoped SharedPreferences keys synchronously before any await.
    final userKey = _themeModeKey(userId);
    final scheduleKey = _userKey(userId, 'theme_schedule_enabled');
    final startKey = _userKey(userId, 'theme_dark_start');
    final endKey = _userKey(userId, 'theme_dark_end');
    final fontKey = _userKey(userId, 'message_font_size');

    final prefs = await SharedPreferences.getInstance();
    if (!_isCurrentLocalOwner(epoch, userId)) return;

    int? themeIndex = prefs.getInt(userKey);
    // Legacy migration: if user-scoped key is missing and legacy 'theme_mode' exists, migrate once
    if (themeIndex == null &&
        userId != null &&
        userId.isNotEmpty &&
        prefs.containsKey('theme_mode')) {
      themeIndex = prefs.getInt('theme_mode');
      if (themeIndex != null) {
        await prefs.setInt(userKey, themeIndex);
        if (!_isCurrentLocalOwner(epoch, userId)) return;
      }
    }

    if (themeIndex != null &&
        themeIndex >= 0 &&
        themeIndex < ThemeMode.values.length) {
      _themeMode = ThemeMode.values[themeIndex];
    } else {
      _themeMode = ThemeMode.system;
    }

    _scheduleEnabled = prefs.getBool(scheduleKey) ?? false;
    final startMins = prefs.getInt(startKey) ?? (22 * 60);
    final endMins = prefs.getInt(endKey) ?? (7 * 60);
    _darkStart = TimeOfDay(
      hour: (startMins ~/ 60) % 24,
      minute: startMins % 60,
    );
    _darkEnd = TimeOfDay(
      hour: (endMins ~/ 60) % 24,
      minute: endMins % 60,
    );

    final fontSize = prefs.getDouble(fontKey);
    _messageFontSize = (fontSize ?? 16.0).clamp(12.0, 24.0);

    _syncScheduleTimer();
    if (_scheduleEnabled) {
      _applyScheduledMode(notify: false);
    }
    _notifySafely();
  }

  void _syncScheduleTimer() {
    _scheduleTimer?.cancel();
    _scheduleTimer = null;
    if (_scheduleEnabled && !_disposed) {
      _scheduleTimer = Timer.periodic(
        const Duration(seconds: 60),
        (_) => _applyScheduledMode(notify: true),
      );
    }
  }

  void _applyScheduledMode({required bool notify}) {
    if (_disposed || !_scheduleEnabled) return;
    final target = isTimeInDarkSchedule(DateTime.now(), _darkStart, _darkEnd)
        ? ThemeMode.dark
        : ThemeMode.light;
    if (_themeMode != target) {
      _themeMode = target;
      if (notify) {
        _notifySafely();
      }
    }
  }

  ThemeMode get themeMode => _themeMode;
  bool get scheduleEnabled => _scheduleEnabled;
  TimeOfDay get darkStart => _darkStart;
  TimeOfDay get darkEnd => _darkEnd;
  double get messageFontSize => _messageFontSize;
  TheavThemeService get service => _service;

  TheavTheme get activeLightTheme => _service.activeLightTheme;
  TheavTheme get activeDarkTheme => _service.activeDarkTheme;

  TheavTheme get activeTheme =>
      _themeMode == ThemeMode.dark ? activeDarkTheme : activeLightTheme;

  /// Whether at least the active brightness is synced with the current app icon.
  bool get isSyncWithAppIcon =>
      _service.activeLightThemeId == TheavThemeService.iconAdaptiveLightId &&
      _service.activeDarkThemeId == TheavThemeService.iconAdaptiveDarkId;

  bool isSyncWithAppIconForBrightness(bool isDark) => isDark
      ? _service.activeDarkThemeId == TheavThemeService.iconAdaptiveDarkId
      : _service.activeLightThemeId == TheavThemeService.iconAdaptiveLightId;

  /// Enables or disables synchronizing the active light & dark themes with the
  /// selected app icon while preserving the user's [ThemeMode] and schedule.
  Future<void> setSyncWithAppIcon(bool enabled) async {
    final epoch = _switchEpoch;
    final targetUid = _currentUserId;
    if (!_isCurrentLocalOwner(epoch, targetUid)) return;
    final iconId = AppIconService.instance.activeIconId;
    if (enabled) {
      await _service.setActiveTheme(
        AppIconThemePresets.forIcon(
          iconId,
          isDark: false,
          bubbleRadius: activeLightTheme.bubbleRadius,
        ),
      );
      if (!_isCurrentLocalOwner(epoch, targetUid)) return;
      await _service.setActiveTheme(
        AppIconThemePresets.forIcon(
          iconId,
          isDark: true,
          bubbleRadius: activeDarkTheme.bubbleRadius,
        ),
      );
      if (!_isCurrentLocalOwner(epoch, targetUid)) return;
    } else {
      final variant = AppIconVariant.byId(iconId);
      if (_service.activeLightThemeId == TheavThemeService.iconAdaptiveLightId) {
        final snapshotLight = AppIconThemePresets.forIcon(
          iconId,
          isDark: false,
          bubbleRadius: activeLightTheme.bubbleRadius,
        ).copyWith(
          id: 'icon_locked_${iconId}_light',
          name: variant.fallbackTitle,
          isBuiltIn: false,
        );
        await _service.setActiveTheme(snapshotLight);
        if (!_isCurrentLocalOwner(epoch, targetUid)) return;
      }
      if (_service.activeDarkThemeId == TheavThemeService.iconAdaptiveDarkId) {
        final snapshotDark = AppIconThemePresets.forIcon(
          iconId,
          isDark: true,
          bubbleRadius: activeDarkTheme.bubbleRadius,
        ).copyWith(
          id: 'icon_locked_${iconId}_dark',
          name: variant.fallbackTitle,
          isBuiltIn: false,
        );
        await _service.setActiveTheme(snapshotDark);
        if (!_isCurrentLocalOwner(epoch, targetUid)) return;
      }
    }
    _notifySafely();
  }

  ThemeData get lightThemeData => AppTheme.fromTheavTheme(
        activeLightTheme,
        messageFontSize: _messageFontSize,
      );

  ThemeData get darkThemeData => AppTheme.fromTheavTheme(
        activeDarkTheme,
        messageFontSize: _messageFontSize,
      );

  Future<void> setThemeMode(ThemeMode mode) async {
    final epoch = _switchEpoch;
    final targetUid = _currentUserId;
    if (!_isCurrentLocalOwner(epoch, targetUid)) return;
    final modeKey = _themeModeKey(targetUid);
    final scheduleKey = _userKey(targetUid, 'theme_schedule_enabled');
    final disableSchedule = _scheduleEnabled;

    final prefs = await SharedPreferences.getInstance();
    if (!_isCurrentLocalOwner(epoch, targetUid)) return;

    await prefs.setInt(modeKey, mode.index);
    if (!_isCurrentLocalOwner(epoch, targetUid)) return;

    if (disableSchedule) {
      await prefs.setBool(scheduleKey, false);
      if (!_isCurrentLocalOwner(epoch, targetUid)) return;
    }

    _themeMode = mode;
    if (disableSchedule) {
      _scheduleEnabled = false;
      _syncScheduleTimer();
    }
    _notifySafely();
  }

  Future<void> setScheduleEnabled(bool enabled) async {
    final epoch = _switchEpoch;
    final targetUid = _currentUserId;
    if (!_isCurrentLocalOwner(epoch, targetUid)) return;
    final scheduleKey = _userKey(targetUid, 'theme_schedule_enabled');

    final prefs = await SharedPreferences.getInstance();
    if (!_isCurrentLocalOwner(epoch, targetUid)) return;

    await prefs.setBool(scheduleKey, enabled);
    if (!_isCurrentLocalOwner(epoch, targetUid)) return;

    _scheduleEnabled = enabled;
    _syncScheduleTimer();
    if (enabled) {
      _applyScheduledMode(notify: false);
    }
    _notifySafely();
  }

  Future<void> setDarkSchedule({TimeOfDay? start, TimeOfDay? end}) async {
    final epoch = _switchEpoch;
    final targetUid = _currentUserId;
    if (!_isCurrentLocalOwner(epoch, targetUid)) return;
    final startKey = _userKey(targetUid, 'theme_dark_start');
    final endKey = _userKey(targetUid, 'theme_dark_end');

    final prefs = await SharedPreferences.getInstance();
    if (!_isCurrentLocalOwner(epoch, targetUid)) return;

    if (start != null) {
      await prefs.setInt(startKey, start.hour * 60 + start.minute);
      if (!_isCurrentLocalOwner(epoch, targetUid)) return;
    }
    if (end != null) {
      await prefs.setInt(endKey, end.hour * 60 + end.minute);
      if (!_isCurrentLocalOwner(epoch, targetUid)) return;
    }

    if (start != null) _darkStart = start;
    if (end != null) _darkEnd = end;
    if (_scheduleEnabled) {
      _applyScheduledMode(notify: false);
    }
    _notifySafely();
  }

  Future<void> setMessageFontSize(double size, {bool persist = true}) async {
    final epoch = _switchEpoch;
    final targetUid = _currentUserId;
    if (!_isCurrentLocalOwner(epoch, targetUid)) return;
    final clamped = size.clamp(12.0, 24.0);
    final changed = _messageFontSize != clamped;
    if (!changed && !persist) return;
    final fontKey = _userKey(targetUid, 'message_font_size');

    _messageFontSize = clamped;
    if (changed) {
      _notifySafely();
    }
    if (!persist) return;
    final prefs = await SharedPreferences.getInstance();
    if (!_isCurrentLocalOwner(epoch, targetUid)) return;
    await prefs.setDouble(fontKey, clamped);
  }

  Future<void> setActiveTheme(
    TheavTheme theme, {
    bool syncCounterpart = false,
    bool preserveSystemMode = false,
  }) async {
    final epoch = _switchEpoch;
    final targetUid = _currentUserId;
    if (!_isCurrentLocalOwner(epoch, targetUid)) return;

    await _service.setActiveTheme(theme);
    if (!_isCurrentLocalOwner(epoch, targetUid)) return;

    if (syncCounterpart && theme.isBuiltIn) {
      final counterpart = _service.resolveCounterpartWithOverrides(theme.id);
      final oppositeActive = theme.isDark ? activeLightTheme : activeDarkTheme;
      if (counterpart != null && oppositeActive.isBuiltIn) {
        await _service.setActiveTheme(counterpart);
        if (!_isCurrentLocalOwner(epoch, targetUid)) return;
      }
    }

    if (!_isCurrentLocalOwner(epoch, targetUid)) return;
    final bool keepAutoMode =
        preserveSystemMode && (_themeMode == ThemeMode.system || _scheduleEnabled);
    if (keepAutoMode) {
      _notifySafely();
    } else if (theme.isDark && _themeMode != ThemeMode.dark) {
      await setThemeMode(ThemeMode.dark);
    } else if (!theme.isDark && _themeMode != ThemeMode.light) {
      await setThemeMode(ThemeMode.light);
    } else {
      _notifySafely();
    }
  }

  // Convenience methods for UI
  Future<void> setToSystem() => setThemeMode(ThemeMode.system);
  Future<void> setToLight() => setThemeMode(ThemeMode.light);
  Future<void> setToDark() => setThemeMode(ThemeMode.dark);

  /// Copies pre-login device theme mode preferences into [userId]'s namespace
  /// if that user does not already have saved theme preferences.
  static Future<void> adoptDeviceOnboardingAppearanceIfUnset(
    String userId,
  ) async {
    if (userId.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    final dstModeKey = 'user_${userId}_theme_mode';
    if (!prefs.containsKey(dstModeKey) && prefs.containsKey('theme_mode')) {
      final modeIndex = prefs.getInt('theme_mode');
      if (modeIndex != null) {
        await prefs.setInt(dstModeKey, modeIndex);
      }
    }
    const boolKeys = ['theme_schedule_enabled'];
    for (final k in boolKeys) {
      final dst = 'user_${userId}_$k';
      if (!prefs.containsKey(dst) && prefs.containsKey(k)) {
        final v = prefs.getBool(k);
        if (v != null) await prefs.setBool(dst, v);
      }
    }
    const intKeys = ['theme_dark_start', 'theme_dark_end'];
    for (final k in intKeys) {
      final dst = 'user_${userId}_$k';
      if (!prefs.containsKey(dst) && prefs.containsKey(k)) {
        final v = prefs.getInt(k);
        if (v != null) await prefs.setInt(dst, v);
      }
    }
    final dstFontKey = 'user_${userId}_message_font_size';
    if (!prefs.containsKey(dstFontKey) &&
        prefs.containsKey('message_font_size')) {
      final v = prefs.getDouble('message_font_size');
      if (v != null) await prefs.setDouble(dstFontKey, v);
    }
  }

  /// Reloads theme mode preferences for [userId].
  Future<void> reloadForUser(String? userId) => _switchUserThemeMode(userId);

  @override
  void dispose() {
    _disposed = true;
    _switchEpoch++;
    _scheduleTimer?.cancel();
    AccountManager().removeListener(_onAccountManagerChanged);
    _service.removeListener(_onServiceChanged);
    super.dispose();
  }
}
