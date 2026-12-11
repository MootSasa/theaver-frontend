import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../config/app_config.dart';
import '../models/theav_theme.dart';
import '../theme/app_icon_theme_presets.dart';
import 'account_manager.dart';
import 'app_icon_service.dart';
import 'auth_service.dart';

/// Service managing built-in presets, cloud-synced account themes,
/// local account active themes, and .theavtheme package import/export.
class TheavThemeService extends ChangeNotifier {
  static final TheavThemeService _instance = TheavThemeService._internal();
  factory TheavThemeService() => _instance;
  TheavThemeService._internal() {
    AppIconService.instance.addListener(_onAppIconChanged);
  }

  static const String iconAdaptiveLightId =
      AppIconThemePresets.iconAdaptiveLightId;
  static const String iconAdaptiveDarkId =
      AppIconThemePresets.iconAdaptiveDarkId;

  static const String _legacyKeyActiveLightId = 'device_active_light_theme_id';
  static const String _legacyKeyActiveDarkId = 'device_active_dark_theme_id';
  static const String _legacyKeyActiveLightThemeJson = 'device_active_light_theme_json';
  static const String _legacyKeyActiveDarkThemeJson = 'device_active_dark_theme_json';
  static const String _legacyKeyCachedCustomThemes = 'device_cached_custom_themes';
  static const String _legacyKeyThemeOverrides = 'device_theme_overrides_json';
  static const String _keyLegacyMigrated = 'device_themes_legacy_migrated';

  String? _currentUserId;
  String? _accountUidAtSwitch;
  bool _isInitialized = false;
  int _switchEpoch = 0;
  int _accountListenerSuppressionDepth = 0;

  String? get currentUserId => _currentUserId;

  String _prefKeyFor(String? uid, String base) {
    if (uid != null && uid.isNotEmpty) {
      return 'user_${uid}_$base';
    }
    return 'device_$base';
  }

  bool _isCurrentSyncOwner(int expectedEpoch, String? expectedUid) {
    if (expectedEpoch != _switchEpoch || _currentUserId != expectedUid) {
      return false;
    }
    final currentAccUid = AccountManager().currentAccount?.userId;
    if (currentAccUid != null &&
        currentAccUid.isNotEmpty &&
        expectedUid != null &&
        expectedUid.isNotEmpty &&
        currentAccUid != expectedUid) {
      return false;
    }
    if ((expectedUid == null || expectedUid.isEmpty) &&
        currentAccUid != null &&
        currentAccUid.isNotEmpty &&
        currentAccUid != _accountUidAtSwitch) {
      return false;
    }
    if (expectedUid != null &&
        expectedUid.isNotEmpty &&
        _accountUidAtSwitch == expectedUid &&
        (currentAccUid == null || currentAccUid.isEmpty)) {
      return false;
    }
    return true;
  }

  bool _isCurrentLocalOwner(int expectedEpoch, String? expectedUid) {
    if (expectedEpoch != _switchEpoch || _currentUserId != expectedUid) {
      return false;
    }
    final currentAccUid = AccountManager().currentAccount?.userId;
    if (currentAccUid != expectedUid && currentAccUid != _accountUidAtSwitch) {
      return false;
    }
    return true;
  }

  String? _captureOwnerTokenSync(String? targetUid) {
    if (targetUid == null || targetUid.isEmpty) return null;
    final currentAcc = AccountManager().currentAccount;
    if (currentAcc != null &&
        currentAcc.userId == targetUid &&
        currentAcc.token.isNotEmpty) {
      return currentAcc.token;
    }
    return null;
  }

  Future<String?> _resolveOwnerToken(
    int expectedEpoch,
    String? expectedUid, {
    String? capturedOwnerToken,
  }) async {
    if (!_isCurrentSyncOwner(expectedEpoch, expectedUid)) return null;
    if (expectedUid == null || expectedUid.isEmpty) return null;

    if (capturedOwnerToken != null && capturedOwnerToken.isNotEmpty) {
      final currentAcc = AccountManager().currentAccount;
      if (currentAcc == null ||
          currentAcc.userId != expectedUid ||
          currentAcc.token.isEmpty) {
        return null;
      }
      return currentAcc.token;
    }

    final currentAcc = AccountManager().currentAccount;
    if (currentAcc != null) {
      if (currentAcc.userId != expectedUid || currentAcc.token.isEmpty) {
        return null;
      }
      return currentAcc.token;
    }

    // Fall back to AuthService ONLY when AccountManager().currentAccount == null.
    final token = await AuthService.getToken();
    if (!_isCurrentSyncOwner(expectedEpoch, expectedUid)) return null;
    if (token == null || token.isEmpty) return null;

    final authUid = await AuthService.getUserId();
    if (!_isCurrentSyncOwner(expectedEpoch, expectedUid)) return null;
    if (authUid != expectedUid) return null;

    final liveAcc = AccountManager().currentAccount;
    if (liveAcc != null &&
        (liveAcc.userId != expectedUid || liveAcc.token.isEmpty)) {
      return null;
    }

    return token;
  }

  String _activeLightThemeId = iconAdaptiveLightId;
  String _activeDarkThemeId = iconAdaptiveDarkId;
  TheavTheme? _activeLightTheme;
  TheavTheme? _activeDarkTheme;
  Map<String, TheavTheme> _themeOverrides = {};
  List<TheavTheme> _customThemes = [];
  bool _isSyncing = false;

  String get activeLightThemeId => _activeLightThemeId;
  String get activeDarkThemeId => _activeDarkThemeId;
  List<TheavTheme> get customThemes => List.unmodifiable(_customThemes);
  bool get isSyncing => _isSyncing;

  /// Sanitize filename for safe cross-platform saving while allowing any valid characters
  /// (Cyrillic, spaces, Unicode, punctuation, etc.).
  static String sanitizeFileName(String name, {String fallback = 'theme'}) {
    // Only strip filesystem-prohibited characters: \ / : * ? " < > | and control chars 0x00-0x1F
    var safe = name.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]'), '_').trim();
    // Remove trailing dots and spaces (forbidden on Windows/FAT32)
    safe = safe.replaceAll(RegExp(r'[. ]+$'), '');
    if (safe.isEmpty || safe.replaceAll('_', '').trim().isEmpty) {
      return fallback;
    }
    return safe;
  }

  static const TheavTheme _theaverClassicLight = TheavTheme(
    id: 'theaver_classic',
    name: 'Theaver Classic',
    author: 'Theaver Team',
    isDark: false,
    isBuiltIn: true,
    bubbleRadius: 16.0,
    palette: TheavPalette(
      primary: Color(0xFF0088CC),
      onPrimary: Colors.white,
      background: Color(0xFFFFFFFF),
      surface: Color(0xFFF3F6F9),
      onSurface: Color(0xFF16191D),
      appBarBackground: Color(0xFFFAFBFD),
      appBarForeground: Color(0xFF16191D),
      chatBubbleOutgoing: Color(0xFF0082C4),
      chatBubbleOutgoingGradient: [Color(0xFF009CE3), Color(0xFF0077B8)],
      chatBubbleOutgoingText: Colors.white,
      chatBubbleOutgoingSubtext: Color(0xCCFFFFFF),
      chatBubbleIncoming: Color(0xFFFFFFFF),
      chatBubbleIncomingText: Color(0xFF16191D),
      chatBubbleIncomingSubtext: Color(0xFF727C88),
      chatDateBadge: Color(0x3D0A2E44),
      chatDateBadgeText: Colors.white,
    ),
    wallpaper: TheavWallpaper(
      type: 'pattern',
      patternName: 'science',
      backgroundColor: Color(0xFFE7F2FA),
      patternColor: Color(0xFF0088CC),
      patternOpacity: 0.13,
      fourCornerGradient: FourCornerGradient(
        topLeft: Color(0xFFD3ECFB),
        topRight: Color(0xFFEAF1F8),
        bottomLeft: Color(0xFFC8E3F6),
        bottomRight: Color(0xFFDCEBF7),
      ),
      motionEnabled: true,
    ),
  );

  static const TheavTheme _darkSlateTheme = TheavTheme(
    id: 'dark_slate',
    name: 'Dark Slate',
    author: 'Theaver Team',
    isDark: true,
    isBuiltIn: true,
    bubbleRadius: 16.0,
    palette: TheavPalette(
      primary: Color(0xFF2EA6FF),
      onPrimary: Colors.white,
      background: Color(0xFF16181C),
      surface: Color(0xFF22252B),
      onSurface: Color(0xFFECEFF4),
      appBarBackground: Color(0xFF1C1F24),
      appBarForeground: Color(0xFFECEFF4),
      chatBubbleOutgoing: Color(0xFF007AB8),
      chatBubbleOutgoingGradient: [Color(0xFF1896DB), Color(0xFF006CA8)],
      chatBubbleOutgoingText: Colors.white,
      chatBubbleOutgoingSubtext: Color(0xCCD8EEFA),
      chatBubbleIncoming: Color(0xFF252930),
      chatBubbleIncomingText: Color(0xFFECEFF4),
      chatBubbleIncomingSubtext: Color(0xFF8C94A0),
      chatDateBadge: Color(0x660A0C10),
      chatDateBadgeText: Colors.white,
    ),
    wallpaper: TheavWallpaper(
      type: 'pattern',
      patternName: 'space',
      backgroundColor: Color(0xFF13171D),
      patternColor: Color(0xFF5CB8E6),
      patternOpacity: 0.12,
      fourCornerGradient: FourCornerGradient(
        topLeft: Color(0xFF13171D),
        topRight: Color(0xFF1B222C),
        bottomLeft: Color(0xFF0F1217),
        bottomRight: Color(0xFF1A2535),
      ),
      motionEnabled: true,
    ),
  );

  static const TheavTheme _arcticFrostLight = TheavTheme(
    id: 'arctic_frost',
    name: 'Arctic Frost',
    author: 'Theaver Team',
    isDark: false,
    isBuiltIn: true,
    bubbleRadius: 18.0,
    palette: TheavPalette(
      primary: Color(0xFF0284C7),
      onPrimary: Colors.white,
      background: Color(0xFFF3F9FD),
      surface: Color(0xFFE4F2FA),
      onSurface: Color(0xFF132433),
      appBarBackground: Color(0xFFECF6FC),
      appBarForeground: Color(0xFF132433),
      chatBubbleOutgoing: Color(0xFF0284C7),
      chatBubbleOutgoingGradient: [Color(0xFF0EA5E9), Color(0xFF0369A1)],
      chatBubbleOutgoingText: Colors.white,
      chatBubbleOutgoingSubtext: Color(0xCCE0F2FE),
      chatBubbleIncoming: Color(0xFFFFFFFF),
      chatBubbleIncomingText: Color(0xFF132433),
      chatBubbleIncomingSubtext: Color(0xFF567084),
      chatDateBadge: Color(0x3D0C4A6E),
      chatDateBadgeText: Colors.white,
    ),
    wallpaper: TheavWallpaper(
      type: 'pattern',
      patternName: 'christmas',
      backgroundColor: Color(0xFFEBF6FC),
      patternColor: Color(0xFF0284C7),
      patternOpacity: 0.13,
      fourCornerGradient: FourCornerGradient(
        topLeft: Color(0xFFDDF2FC),
        topRight: Color(0xFFE4F7F6),
        bottomLeft: Color(0xFFC2E8FA),
        bottomRight: Color(0xFFE7EEFA),
      ),
      motionEnabled: true,
    ),
  );

  static const TheavTheme _emeraldNatureLight = TheavTheme(
    id: 'emerald_nature',
    name: 'Emerald Nature',
    author: 'Theaver Team',
    isDark: false,
    isBuiltIn: true,
    bubbleRadius: 16.0,
    palette: TheavPalette(
      primary: Color(0xFF1F7A4C),
      onPrimary: Colors.white,
      background: Color(0xFFF4FAF6),
      surface: Color(0xFFE5F3EA),
      onSurface: Color(0xFF14261B),
      appBarBackground: Color(0xFFECF7F0),
      appBarForeground: Color(0xFF14261B),
      chatBubbleOutgoing: Color(0xFF1B7045),
      chatBubbleOutgoingGradient: [Color(0xFF28965A), Color(0xFF196B40)],
      chatBubbleOutgoingText: Colors.white,
      chatBubbleOutgoingSubtext: Color(0xCCDDF4E4),
      chatBubbleIncoming: Color(0xFFFFFFFF),
      chatBubbleIncomingText: Color(0xFF14261B),
      chatBubbleIncomingSubtext: Color(0xFF537560),
      chatDateBadge: Color(0x3D14532D),
      chatDateBadgeText: Colors.white,
    ),
    wallpaper: TheavWallpaper(
      type: 'pattern',
      patternName: 'flowers',
      backgroundColor: Color(0xFFE6F4EC),
      patternColor: Color(0xFF228B54),
      patternOpacity: 0.14,
      fourCornerGradient: FourCornerGradient(
        topLeft: Color(0xFFE1F5E8),
        topRight: Color(0xFFF0F8EA),
        bottomLeft: Color(0xFFC6EAD3),
        bottomRight: Color(0xFFDDF0D2),
      ),
      motionEnabled: true,
    ),
  );

  static const TheavTheme _midnightNeonDark = TheavTheme(
    id: 'midnight_neon',
    name: 'Midnight Neon',
    author: 'Theaver Team',
    isDark: true,
    isBuiltIn: true,
    bubbleRadius: 20.0,
    palette: TheavPalette(
      primary: Color(0xFF8B5CF6),
      onPrimary: Colors.white,
      background: Color(0xFF06060B),
      surface: Color(0xFF131320),
      onSurface: Color(0xFFF1EFFE),
      appBarBackground: Color(0xFF0C0C15),
      appBarForeground: Color(0xFFF1EFFE),
      chatBubbleOutgoing: Color(0xFF651FFF),
      chatBubbleOutgoingGradient: [Color(0xFF8B5CF6), Color(0xFF5B21B6)],
      chatBubbleOutgoingText: Colors.white,
      chatBubbleOutgoingSubtext: Color(0xCCEDE9FE),
      chatBubbleIncoming: Color(0xFF1B1B29),
      chatBubbleIncomingText: Color(0xFFF1EFFE),
      chatBubbleIncomingSubtext: Color(0xFF9E9BB8),
      chatDateBadge: Color(0x664C1D95),
      chatDateBadgeText: Colors.white,
    ),
    wallpaper: TheavWallpaper(
      type: 'pattern',
      patternName: 'science',
      backgroundColor: Color(0xFF06060B),
      patternColor: Color(0xFF22D3EE),
      patternOpacity: 0.14,
      fourCornerGradient: FourCornerGradient(
        topLeft: Color(0xFF140529),
        topRight: Color(0xFF04182B),
        bottomLeft: Color(0xFF26051E),
        bottomRight: Color(0xFF052424),
      ),
      motionEnabled: true,
    ),
  );

  static const TheavTheme _warmRomanceLight = TheavTheme(
    id: 'warm_romance',
    name: 'Warm Romance',
    author: 'Theaver Team',
    isDark: false,
    isBuiltIn: true,
    bubbleRadius: 16.0,
    palette: TheavPalette(
      primary: Color(0xFFD81B60),
      onPrimary: Colors.white,
      background: Color(0xFFFFF7F9),
      surface: Color(0xFFFAEAF0),
      onSurface: Color(0xFF2B141E),
      appBarBackground: Color(0xFFFDF0F5),
      appBarForeground: Color(0xFF2B141E),
      chatBubbleOutgoing: Color(0xFFC2185B),
      chatBubbleOutgoingGradient: [Color(0xFFEC407A), Color(0xFFC2185B)],
      chatBubbleOutgoingText: Colors.white,
      chatBubbleOutgoingSubtext: Color(0xCCFCE4EC),
      chatBubbleIncoming: Color(0xFFFFFFFF),
      chatBubbleIncomingText: Color(0xFF2B141E),
      chatBubbleIncomingSubtext: Color(0xFF885A6C),
      chatDateBadge: Color(0x3D880E4F),
      chatDateBadgeText: Colors.white,
    ),
    wallpaper: TheavWallpaper(
      type: 'pattern',
      patternName: 'love',
      backgroundColor: Color(0xFFFCE9F0),
      patternColor: Color(0xFFD81B60),
      patternOpacity: 0.14,
      fourCornerGradient: FourCornerGradient(
        topLeft: Color(0xFFFDE8F0),
        topRight: Color(0xFFFFF2E6),
        bottomLeft: Color(0xFFF9D1E1),
        bottomRight: Color(0xFFFFEBF0),
      ),
      motionEnabled: true,
    ),
  );

  static const TheavTheme _theaverClassicDark = TheavTheme(
    id: 'theaver_classic_dark',
    name: 'Theaver Classic',
    author: 'Theaver Team',
    isDark: true,
    isBuiltIn: true,
    bubbleRadius: 16.0,
    palette: TheavPalette(
      primary: Color(0xFF2EA6FF),
      onPrimary: Colors.white,
      background: Color(0xFF0E1621),
      surface: Color(0xFF17222E),
      onSurface: Color(0xFFEAF1F8),
      appBarBackground: Color(0xFF131D28),
      appBarForeground: Color(0xFFEAF1F8),
      chatBubbleOutgoing: Color(0xFF255078),
      chatBubbleOutgoingGradient: [Color(0xFF2E6DA4), Color(0xFF224B73)],
      chatBubbleOutgoingText: Colors.white,
      chatBubbleOutgoingSubtext: Color(0xCCD4EBF8),
      chatBubbleIncoming: Color(0xFF182534),
      chatBubbleIncomingText: Color(0xFFEAF1F8),
      chatBubbleIncomingSubtext: Color(0xFF8194A8),
      chatDateBadge: Color(0x6609111A),
      chatDateBadgeText: Colors.white,
    ),
    wallpaper: TheavWallpaper(
      type: 'pattern',
      patternName: 'science',
      backgroundColor: Color(0xFF0E1621),
      patternColor: Color(0xFF4FA8E8),
      patternOpacity: 0.13,
      fourCornerGradient: FourCornerGradient(
        topLeft: Color(0xFF0E1621),
        topRight: Color(0xFF132234),
        bottomLeft: Color(0xFF0B121B),
        bottomRight: Color(0xFF162A3E),
      ),
      motionEnabled: true,
    ),
  );

  static const TheavTheme _lightSlateTheme = TheavTheme(
    id: 'light_slate',
    name: 'Light Slate',
    author: 'Theaver Team',
    isDark: false,
    isBuiltIn: true,
    bubbleRadius: 16.0,
    palette: TheavPalette(
      primary: Color(0xFF356785),
      onPrimary: Colors.white,
      background: Color(0xFFF6F8FA),
      surface: Color(0xFFEAEFF4),
      onSurface: Color(0xFF1B2129),
      appBarBackground: Color(0xFFF0F4F8),
      appBarForeground: Color(0xFF1B2129),
      chatBubbleOutgoing: Color(0xFF356785),
      chatBubbleOutgoingGradient: [Color(0xFF477E9E), Color(0xFF2E5C78)],
      chatBubbleOutgoingText: Colors.white,
      chatBubbleOutgoingSubtext: Color(0xCCE1EDF5),
      chatBubbleIncoming: Color(0xFFFFFFFF),
      chatBubbleIncomingText: Color(0xFF1B2129),
      chatBubbleIncomingSubtext: Color(0xFF637080),
      chatDateBadge: Color(0x3D263238),
      chatDateBadgeText: Colors.white,
    ),
    wallpaper: TheavWallpaper(
      type: 'pattern',
      patternName: 'space',
      backgroundColor: Color(0xFFE9EFF4),
      patternColor: Color(0xFF446375),
      patternOpacity: 0.13,
      fourCornerGradient: FourCornerGradient(
        topLeft: Color(0xFFE6ECF3),
        topRight: Color(0xFFF1F4F8),
        bottomLeft: Color(0xFFDCE4ED),
        bottomRight: Color(0xFFE8EEF5),
      ),
      motionEnabled: true,
    ),
  );

  static const TheavTheme _arcticFrostDark = TheavTheme(
    id: 'arctic_frost_dark',
    name: 'Arctic Frost',
    author: 'Theaver Team',
    isDark: true,
    isBuiltIn: true,
    bubbleRadius: 18.0,
    palette: TheavPalette(
      primary: Color(0xFF38BDF8),
      onPrimary: Color(0xFF061B26),
      background: Color(0xFF0A1720),
      surface: Color(0xFF122634),
      onSurface: Color(0xFFE8F6FD),
      appBarBackground: Color(0xFF0E1E2A),
      appBarForeground: Color(0xFFE8F6FD),
      chatBubbleOutgoing: Color(0xFF0277BD),
      chatBubbleOutgoingGradient: [Color(0xFF039BE5), Color(0xFF0166A6)],
      chatBubbleOutgoingText: Colors.white,
      chatBubbleOutgoingSubtext: Color(0xCCE1F5FE),
      chatBubbleIncoming: Color(0xFF152D3D),
      chatBubbleIncomingText: Color(0xFFE8F6FD),
      chatBubbleIncomingSubtext: Color(0xFF83AABF),
      chatDateBadge: Color(0x6606121A),
      chatDateBadgeText: Color(0xFFE8F6FD),
    ),
    wallpaper: TheavWallpaper(
      type: 'pattern',
      patternName: 'christmas',
      backgroundColor: Color(0xFF0B1922),
      patternColor: Color(0xFF7DD3FC),
      patternOpacity: 0.14,
      fourCornerGradient: FourCornerGradient(
        topLeft: Color(0xFF0B1922),
        topRight: Color(0xFF0E252A),
        bottomLeft: Color(0xFF0D2538),
        bottomRight: Color(0xFF121F32),
      ),
      motionEnabled: true,
    ),
  );

  static const TheavTheme _emeraldNatureDark = TheavTheme(
    id: 'emerald_nature_dark',
    name: 'Emerald Nature',
    author: 'Theaver Team',
    isDark: true,
    isBuiltIn: true,
    bubbleRadius: 16.0,
    palette: TheavPalette(
      primary: Color(0xFF34B368),
      onPrimary: Color(0xFF071C10),
      background: Color(0xFF0B1811),
      surface: Color(0xFF13271D),
      onSurface: Color(0xFFE7F5EC),
      appBarBackground: Color(0xFF0F2017),
      appBarForeground: Color(0xFFE7F5EC),
      chatBubbleOutgoing: Color(0xFF1F6E3F),
      chatBubbleOutgoingGradient: [Color(0xFF288E53), Color(0xFF1A6238)],
      chatBubbleOutgoingText: Colors.white,
      chatBubbleOutgoingSubtext: Color(0xCCDCEDC8),
      chatBubbleIncoming: Color(0xFF183024),
      chatBubbleIncomingText: Color(0xFFE7F5EC),
      chatBubbleIncomingSubtext: Color(0xFF88B498),
      chatDateBadge: Color(0x6608120D),
      chatDateBadgeText: Color(0xFFE7F5EC),
    ),
    wallpaper: TheavWallpaper(
      type: 'pattern',
      patternName: 'flowers',
      backgroundColor: Color(0xFF0C1912),
      patternColor: Color(0xFF66BB6A),
      patternOpacity: 0.14,
      fourCornerGradient: FourCornerGradient(
        topLeft: Color(0xFF0C1912),
        topRight: Color(0xFF122417),
        bottomLeft: Color(0xFF0F261A),
        bottomRight: Color(0xFF16291A),
      ),
      motionEnabled: true,
    ),
  );

  static const TheavTheme _daylightNeonLight = TheavTheme(
    id: 'daylight_neon',
    name: 'Daylight Neon',
    author: 'Theaver Team',
    isDark: false,
    isBuiltIn: true,
    bubbleRadius: 20.0,
    palette: TheavPalette(
      primary: Color(0xFF6D28D9),
      onPrimary: Colors.white,
      background: Color(0xFFF8F6FF),
      surface: Color(0xFFECE7FE),
      onSurface: Color(0xFF1B1433),
      appBarBackground: Color(0xFFF2EFFE),
      appBarForeground: Color(0xFF1B1433),
      chatBubbleOutgoing: Color(0xFF6D28D9),
      chatBubbleOutgoingGradient: [Color(0xFF7C3AED), Color(0xFF4F46E5)],
      chatBubbleOutgoingText: Colors.white,
      chatBubbleOutgoingSubtext: Color(0xCCE9E2FF),
      chatBubbleIncoming: Color(0xFFFFFFFF),
      chatBubbleIncomingText: Color(0xFF1B1433),
      chatBubbleIncomingSubtext: Color(0xFF665A8A),
      chatDateBadge: Color(0x3D5B21B6),
      chatDateBadgeText: Colors.white,
    ),
    wallpaper: TheavWallpaper(
      type: 'pattern',
      patternName: 'science',
      backgroundColor: Color(0xFFF1EDFF),
      patternColor: Color(0xFF0891B2),
      patternOpacity: 0.14,
      fourCornerGradient: FourCornerGradient(
        topLeft: Color(0xFFEDE7FF),
        topRight: Color(0xFFE0F7FA),
        bottomLeft: Color(0xFFFCE7F3),
        bottomRight: Color(0xFFE4F8F5),
      ),
      motionEnabled: true,
    ),
  );

  static const TheavTheme _warmRomanceDark = TheavTheme(
    id: 'warm_romance_dark',
    name: 'Warm Romance',
    author: 'Theaver Team',
    isDark: true,
    isBuiltIn: true,
    bubbleRadius: 16.0,
    palette: TheavPalette(
      primary: Color(0xFFF06292),
      onPrimary: Color(0xFF240914),
      background: Color(0xFF1A0D14),
      surface: Color(0xFF28141F),
      onSurface: Color(0xFFFCE8F0),
      appBarBackground: Color(0xFF211019),
      appBarForeground: Color(0xFFFCE8F0),
      chatBubbleOutgoing: Color(0xFFB81D58),
      chatBubbleOutgoingGradient: [Color(0xFFD81B60), Color(0xFF9C174A)],
      chatBubbleOutgoingText: Colors.white,
      chatBubbleOutgoingSubtext: Color(0xCCF8BBD0),
      chatBubbleIncoming: Color(0xFF301826),
      chatBubbleIncomingText: Color(0xFFFCE8F0),
      chatBubbleIncomingSubtext: Color(0xFFC48EA2),
      chatDateBadge: Color(0x6614080F),
      chatDateBadgeText: Color(0xFFFCE8F0),
    ),
    wallpaper: TheavWallpaper(
      type: 'pattern',
      patternName: 'love',
      backgroundColor: Color(0xFF1D0E16),
      patternColor: Color(0xFFF06292),
      patternOpacity: 0.14,
      fourCornerGradient: FourCornerGradient(
        topLeft: Color(0xFF24101B),
        topRight: Color(0xFF261714),
        bottomLeft: Color(0xFF2E1220),
        bottomRight: Color(0xFF1F1017),
      ),
      motionEnabled: true,
    ),
  );

  static List<TheavTheme> get _staticBuiltInThemes => [
        _theaverClassicLight,
        _darkSlateTheme,
        AppIconThemePresets.staticThemeFromIcon(
          iconId: 'bordo_ivory',
          themeId: 'bordo_amber',
          name: 'Bordo Amber',
          isDark: false,
        ),
        AppIconThemePresets.staticThemeFromIcon(
          iconId: 'bordo_ivory',
          themeId: 'bordo_amber_dark',
          name: 'Bordo Amber',
          isDark: true,
        ),
        AppIconThemePresets.staticThemeFromIcon(
          iconId: 'latte_crema',
          themeId: 'espresso_latte',
          name: 'Espresso Latte',
          isDark: false,
        ),
        AppIconThemePresets.staticThemeFromIcon(
          iconId: 'latte_crema',
          themeId: 'espresso_latte_dark',
          name: 'Espresso Latte',
          isDark: true,
        ),
        AppIconThemePresets.staticThemeFromIcon(
          iconId: 'gta6_vice',
          themeId: 'vice_sunset',
          name: 'Vice Sunset',
          isDark: false,
        ),
        AppIconThemePresets.staticThemeFromIcon(
          iconId: 'gta6_vice',
          themeId: 'vice_sunset_dark',
          name: 'Vice Sunset',
          isDark: true,
        ),
        _arcticFrostLight,
        _emeraldNatureLight,
        _midnightNeonDark,
        _warmRomanceLight,
        _theaverClassicDark,
        _lightSlateTheme,
        _arcticFrostDark,
        _emeraldNatureDark,
        _daylightNeonLight,
        _warmRomanceDark,
      ];

  /// Dynamic list of all 20 built-in preset themes (`10` Light <-> Dark families).
  static List<TheavTheme> get builtInThemes {
    final activeIconId = AppIconService.instance.activeIconId;
    return [
      _theaverClassicLight,
      _darkSlateTheme,
      AppIconThemePresets.forIcon(activeIconId, isDark: false),
      AppIconThemePresets.forIcon(activeIconId, isDark: true),
      ..._staticBuiltInThemes.skip(2),
    ];
  }

  /// Symmetric Light <-> Dark mapping across all 10 built-in theme families.
  static const Map<String, String> builtInCounterpartIds = {
    iconAdaptiveLightId: iconAdaptiveDarkId,
    iconAdaptiveDarkId: iconAdaptiveLightId,
    'bordo_amber': 'bordo_amber_dark',
    'bordo_amber_dark': 'bordo_amber',
    'espresso_latte': 'espresso_latte_dark',
    'espresso_latte_dark': 'espresso_latte',
    'vice_sunset': 'vice_sunset_dark',
    'vice_sunset_dark': 'vice_sunset',
    'theaver_classic': 'theaver_classic_dark',
    'theaver_classic_dark': 'theaver_classic',
    'light_slate': 'dark_slate',
    'dark_slate': 'light_slate',
    'arctic_frost': 'arctic_frost_dark',
    'arctic_frost_dark': 'arctic_frost',
    'emerald_nature': 'emerald_nature_dark',
    'emerald_nature_dark': 'emerald_nature',
    'daylight_neon': 'midnight_neon',
    'midnight_neon': 'daylight_neon',
    'warm_romance': 'warm_romance_dark',
    'warm_romance_dark': 'warm_romance',
  };

  static const List<String> _lightFamilyOrder = [
    iconAdaptiveLightId,
    'bordo_amber',
    'espresso_latte',
    'vice_sunset',
    'theaver_classic',
    'light_slate',
    'arctic_frost',
    'emerald_nature',
    'daylight_neon',
    'warm_romance',
  ];

  static const List<String> _darkFamilyOrder = [
    iconAdaptiveDarkId,
    'bordo_amber_dark',
    'espresso_latte_dark',
    'vice_sunset_dark',
    'theaver_classic_dark',
    'dark_slate',
    'arctic_frost_dark',
    'emerald_nature_dark',
    'midnight_neon',
    'warm_romance_dark',
  ];

  /// Returns the opposite-brightness counterpart for built-in [themeId], if any.
  static TheavTheme? getBuiltInCounterpart(String themeId) {
    final counterpartId = builtInCounterpartIds[themeId];
    if (counterpartId == null) return null;
    for (final t in builtInThemes) {
      if (t.id == counterpartId) return t;
    }
    return null;
  }

  /// Returns the built-in themes matching [isDark] in canonical family order.
  static List<TheavTheme> builtInThemesForBrightness(bool isDark) {
    final order = isDark ? _darkFamilyOrder : _lightFamilyOrder;
    final all = builtInThemes;
    return [
      for (final id in order) all.firstWhere((t) => t.id == id),
    ];
  }

  /// Initialize service, register account listener, load preferences, and sync with cloud
  Future<void> init() async {
    if (_isInitialized) return;
    _isInitialized = true;

    final accountManager = AccountManager();
    accountManager.removeListener(_onAccountManagerChanged);
    accountManager.addListener(_onAccountManagerChanged);

    final currentUid =
        accountManager.currentAccount?.userId ?? await AuthService.getUserId();
    final resolvedUid = accountManager.currentAccount?.userId ?? currentUid;
    await switchUser(resolvedUid, force: true);
  }

  void _onAppIconChanged() {
    final iconId = AppIconService.instance.activeIconId;
    if (_activeLightThemeId == iconAdaptiveLightId) {
      final radius = _activeLightTheme?.bubbleRadius ??
          _themeOverrides[iconAdaptiveLightId]?.bubbleRadius ??
          16.0;
      _activeLightTheme = AppIconThemePresets.forIcon(
        iconId,
        isDark: false,
        bubbleRadius: radius,
      );
    }
    if (_activeDarkThemeId == iconAdaptiveDarkId) {
      final radius = _activeDarkTheme?.bubbleRadius ??
          _themeOverrides[iconAdaptiveDarkId]?.bubbleRadius ??
          16.0;
      _activeDarkTheme = AppIconThemePresets.forIcon(
        iconId,
        isDark: true,
        bubbleRadius: radius,
      );
    }
    notifyListeners();
  }

  /// Temporarily suppresses automatic [AccountManager] listener reactions while
  /// an explicit coordinator activates an account and then invokes [switchUser].
  Future<T> runWithoutAccountListener<T>(Future<T> Function() action) async {
    final beforeAccUid = AccountManager().currentAccount?.userId;
    _accountListenerSuppressionDepth++;
    try {
      return await action();
    } finally {
      _accountListenerSuppressionDepth--;
      final afterAccUid = AccountManager().currentAccount?.userId;
      if (afterAccUid != beforeAccUid) {
        if (afterAccUid != _currentUserId) {
          _switchEpoch++;
          _isSyncing = false;
        } else if (_accountUidAtSwitch != afterAccUid) {
          _accountUidAtSwitch = afterAccUid;
        }
      }
    }
  }

  void _onAccountManagerChanged() {
    final newUid = AccountManager().currentAccount?.userId;
    if (_accountListenerSuppressionDepth > 0) {
      if (newUid != _currentUserId) {
        _switchEpoch++;
        _isSyncing = false;
      } else if (_accountUidAtSwitch != newUid) {
        _accountUidAtSwitch = newUid;
      }
      return;
    }
    if (newUid != _currentUserId) {
      unawaited(switchUser(newUid));
    } else if (_accountUidAtSwitch != newUid) {
      _accountUidAtSwitch = newUid;
    }
  }

  /// Switch theme preferences and cache to a specific user account
  Future<void> switchUser(
    String? userId, {
    bool force = false,
    bool syncCloud = true,
  }) async {
    if (!force && _currentUserId == userId) return;
    final targetUserId = userId;
    final epoch = ++_switchEpoch;
    _currentUserId = targetUserId;
    _accountUidAtSwitch = AccountManager().currentAccount?.userId;
    _isSyncing = false;

    final prefs = await SharedPreferences.getInstance();
    if (!_isCurrentLocalOwner(epoch, targetUserId)) return;

    final keyActiveLightId = _prefKeyFor(targetUserId, 'active_light_theme_id');
    final keyActiveDarkId = _prefKeyFor(targetUserId, 'active_dark_theme_id');
    final keyActiveLightThemeJson =
        _prefKeyFor(targetUserId, 'active_light_theme_json');
    final keyActiveDarkThemeJson =
        _prefKeyFor(targetUserId, 'active_dark_theme_json');
    final keyCachedCustomThemes =
        _prefKeyFor(targetUserId, 'cached_custom_themes');
    final keyThemeOverrides =
        _prefKeyFor(targetUserId, 'theme_overrides_json');

    // Perform one-time migration of legacy device keys to the first logged-in user
    if (targetUserId != null && targetUserId.isNotEmpty) {
      final isMigrated = prefs.getBool(_keyLegacyMigrated) ?? false;
      final hasUserData = prefs.containsKey(keyActiveLightId);
      if (!isMigrated && !hasUserData && prefs.containsKey(_legacyKeyActiveLightId)) {
        final legacyLightId = prefs.getString(_legacyKeyActiveLightId);
        final legacyDarkId = prefs.getString(_legacyKeyActiveDarkId);
        final legacyLightJson = prefs.getString(_legacyKeyActiveLightThemeJson);
        final legacyDarkJson = prefs.getString(_legacyKeyActiveDarkThemeJson);
        final legacyOverrides = prefs.getString(_legacyKeyThemeOverrides);
        final legacyCustom = prefs.getString(_legacyKeyCachedCustomThemes);

        if (legacyLightId != null) {
          await prefs.setString(keyActiveLightId, legacyLightId);
          if (!_isCurrentLocalOwner(epoch, targetUserId)) return;
        }
        if (legacyDarkId != null) {
          await prefs.setString(keyActiveDarkId, legacyDarkId);
          if (!_isCurrentLocalOwner(epoch, targetUserId)) return;
        }
        if (legacyLightJson != null) {
          await prefs.setString(keyActiveLightThemeJson, legacyLightJson);
          if (!_isCurrentLocalOwner(epoch, targetUserId)) return;
        }
        if (legacyDarkJson != null) {
          await prefs.setString(keyActiveDarkThemeJson, legacyDarkJson);
          if (!_isCurrentLocalOwner(epoch, targetUserId)) return;
        }
        if (legacyOverrides != null) {
          await prefs.setString(keyThemeOverrides, legacyOverrides);
          if (!_isCurrentLocalOwner(epoch, targetUserId)) return;
        }
        if (legacyCustom != null) {
          await prefs.setString(keyCachedCustomThemes, legacyCustom);
          if (!_isCurrentLocalOwner(epoch, targetUserId)) return;
        }

        await prefs.setBool(_keyLegacyMigrated, true);
        if (!_isCurrentLocalOwner(epoch, targetUserId)) return;
      }
    }

    if (!_isCurrentLocalOwner(epoch, targetUserId)) return;

    _activeLightThemeId = prefs.getString(keyActiveLightId) ?? iconAdaptiveLightId;
    _activeDarkThemeId = prefs.getString(keyActiveDarkId) ?? iconAdaptiveDarkId;
    _activeLightTheme = null;
    _activeDarkTheme = null;
    _themeOverrides = {};
    _customThemes = [];

    // Load theme overrides (customized wallpapers, bubble radiuses, etc.)
    final overridesJson = prefs.getString(keyThemeOverrides);
    if (overridesJson != null && overridesJson.isNotEmpty) {
      try {
        final Map<String, dynamic> map = jsonDecode(overridesJson);
        _themeOverrides = map.map((k, v) => MapEntry(k, TheavTheme.fromJson(v as Map<String, dynamic>)));
      } catch (e) {
        debugPrint('TheavThemeService: Error loading theme overrides: $e');
      }
    }

    // Load cached custom themes
    final cachedJson = prefs.getString(keyCachedCustomThemes);
    if (cachedJson != null && cachedJson.isNotEmpty) {
      try {
        final List<dynamic> list = jsonDecode(cachedJson);
        _customThemes = list.map((item) => TheavTheme.fromJson(item as Map<String, dynamic>)).toList();
      } catch (e) {
        debugPrint('TheavThemeService: Error loading cached custom themes: $e');
      }
    }

    // Load active light theme
    final activeLightJson = prefs.getString(keyActiveLightThemeJson);
    if (activeLightJson != null && activeLightJson.isNotEmpty) {
      try {
        _activeLightTheme = TheavTheme.fromJson(jsonDecode(activeLightJson));
      } catch (e) {
        debugPrint('TheavThemeService: Error loading active light theme: $e');
      }
    }

    // Load active dark theme
    final activeDarkJson = prefs.getString(keyActiveDarkThemeJson);
    if (activeDarkJson != null && activeDarkJson.isNotEmpty) {
      try {
        _activeDarkTheme = TheavTheme.fromJson(jsonDecode(activeDarkJson));
      } catch (e) {
        debugPrint('TheavThemeService: Error loading active dark theme: $e');
      }
    }

    if (!_isCurrentLocalOwner(epoch, targetUserId)) return;
    notifyListeners();

    // Background sync from server for the active account
    if (syncCloud &&
        targetUserId != null &&
        targetUserId.isNotEmpty &&
        _isCurrentLocalOwner(epoch, targetUserId) &&
        _isCurrentSyncOwner(epoch, targetUserId)) {
      unawaited(syncCloudThemes());
    }
  }

  static TheavTheme _resolveAdaptiveTheme({
    required bool isDark,
    double bubbleRadius = 16.0,
  }) {
    return AppIconThemePresets.forIcon(
      AppIconService.instance.activeIconId,
      isDark: isDark,
      bubbleRadius: bubbleRadius,
    );
  }

  /// Get all available themes (built-ins with overrides + custom/cloud)
  List<TheavTheme> getAllThemes() {
    final builtInsWithOverrides = builtInThemes.map((b) {
      if (b.id == iconAdaptiveLightId || b.id == iconAdaptiveDarkId) {
        final radius = _themeOverrides[b.id]?.bubbleRadius ?? b.bubbleRadius;
        return _resolveAdaptiveTheme(isDark: b.isDark, bubbleRadius: radius);
      }
      return _themeOverrides[b.id] ?? b;
    }).toList();
    final customList =
        _customThemes.where((c) => !builtInThemes.any((b) => b.id == c.id)).toList();
    return [...builtInsWithOverrides, ...customList];
  }

  /// Returns built-in themes matching [isDark] (with user overrides applied)
  /// followed by custom themes.
  List<TheavTheme> getAllThemesForBrightness(bool isDark) {
    final builtInsWithOverrides = builtInThemesForBrightness(isDark).map((b) {
      if (b.id == iconAdaptiveLightId || b.id == iconAdaptiveDarkId) {
        final radius = _themeOverrides[b.id]?.bubbleRadius ?? b.bubbleRadius;
        return _resolveAdaptiveTheme(isDark: isDark, bubbleRadius: radius);
      }
      return _themeOverrides[b.id] ?? b;
    }).toList();
    final customList =
        _customThemes.where((c) => !builtInThemes.any((b) => b.id == c.id)).toList();
    return [...builtInsWithOverrides, ...customList];
  }

  /// Resolves the opposite-brightness counterpart for built-in [themeId],
  /// including any local/cloud overrides.
  TheavTheme? resolveCounterpartWithOverrides(String themeId) {
    final counterpart = getBuiltInCounterpart(themeId);
    if (counterpart == null) return null;
    if (counterpart.id == iconAdaptiveLightId ||
        counterpart.id == iconAdaptiveDarkId) {
      final radius = _themeOverrides[counterpart.id]?.bubbleRadius ?? 16.0;
      return _resolveAdaptiveTheme(
        isDark: counterpart.isDark,
        bubbleRadius: radius,
      );
    }
    return _themeOverrides[counterpart.id] ?? counterpart;
  }

  /// Get active theme for light mode
  TheavTheme get activeLightTheme {
    if (_activeLightThemeId == iconAdaptiveLightId) {
      final radius = _activeLightTheme?.bubbleRadius ??
          _themeOverrides[iconAdaptiveLightId]?.bubbleRadius ??
          16.0;
      return _resolveAdaptiveTheme(isDark: false, bubbleRadius: radius);
    }
    if (_activeLightTheme != null) return _activeLightTheme!;
    return getAllThemes().firstWhere(
      (t) => t.id == _activeLightThemeId,
      orElse: () => _resolveAdaptiveTheme(isDark: false),
    );
  }

  /// Get active theme for dark mode
  TheavTheme get activeDarkTheme {
    if (_activeDarkThemeId == iconAdaptiveDarkId) {
      final radius = _activeDarkTheme?.bubbleRadius ??
          _themeOverrides[iconAdaptiveDarkId]?.bubbleRadius ??
          16.0;
      return _resolveAdaptiveTheme(isDark: true, bubbleRadius: radius);
    }
    if (_activeDarkTheme != null) return _activeDarkTheme!;
    return getAllThemes().firstWhere(
      (t) => t.id == _activeDarkThemeId,
      orElse: () => _resolveAdaptiveTheme(isDark: true),
    );
  }

  /// Set active theme for this specific device
  Future<void> setActiveTheme(TheavTheme theme) async {
    final epoch = _switchEpoch;
    final ownerUid = _currentUserId;
    if (!_isCurrentLocalOwner(epoch, ownerUid)) return;

    final keyActiveId = _prefKeyFor(
      ownerUid,
      theme.isDark ? 'active_dark_theme_id' : 'active_light_theme_id',
    );
    final keyActiveThemeJson = _prefKeyFor(
      ownerUid,
      theme.isDark ? 'active_dark_theme_json' : 'active_light_theme_json',
    );
    final encodedTheme = jsonEncode(theme.toJson());

    final prefs = await SharedPreferences.getInstance();
    if (!_isCurrentLocalOwner(epoch, ownerUid)) return;

    if (theme.isDark) {
      _activeDarkThemeId = theme.id;
      _activeDarkTheme = theme;
    } else {
      _activeLightThemeId = theme.id;
      _activeLightTheme = theme;
    }
    await prefs.setString(keyActiveId, theme.id);
    if (!_isCurrentLocalOwner(epoch, ownerUid)) return;
    await prefs.setString(keyActiveThemeJson, encodedTheme);
    if (!_isCurrentLocalOwner(epoch, ownerUid)) return;

    _themeOverrides[theme.id] = theme;
    await _persistThemeOverrides();
    if (!_isCurrentLocalOwner(epoch, ownerUid)) return;

    if (!theme.isBuiltIn) {
      final idx = _customThemes.indexWhere((t) => t.id == theme.id);
      if (idx != -1) {
        _customThemes[idx] = theme;
      } else {
        _customThemes.add(theme);
      }
      await _persistCustomThemes();
      if (!_isCurrentLocalOwner(epoch, ownerUid)) return;
    }

    notifyListeners();
  }

  Future<void> _persistThemeOverrides() async {
    final epoch = _switchEpoch;
    final targetUid = _currentUserId;
    if (!_isCurrentLocalOwner(epoch, targetUid)) return;
    final key = _prefKeyFor(targetUid, 'theme_overrides_json');
    final encoded = jsonEncode(
      _themeOverrides.map((k, v) => MapEntry(k, v.toJson())),
    );
    final prefs = await SharedPreferences.getInstance();
    if (!_isCurrentLocalOwner(epoch, targetUid)) return;
    await prefs.setString(key, encoded);
  }

  /// Sync custom themes from server account
  Future<void> syncCloudThemes() async {
    final syncUserId = _currentUserId;
    final epoch = _switchEpoch;

    if (!_isCurrentSyncOwner(epoch, syncUserId)) return;
    if (syncUserId == null || syncUserId.isEmpty) return;

    final token = await _resolveOwnerToken(epoch, syncUserId);
    if (token == null || token.isEmpty) return;
    if (!_isCurrentSyncOwner(epoch, syncUserId)) return;

    _isSyncing = true;
    notifyListeners();

    try {
      final res = await http.get(
        Uri.parse('${AppConfig.baseUrl}/api/user/themes'),
        headers: {'Authorization': 'Bearer $token'},
      );

      if (!_isCurrentSyncOwner(epoch, syncUserId)) {
        // Discard result if user switched accounts while syncing
        return;
      }

      if (res.statusCode == 200) {
        final Map<String, dynamic> body = jsonDecode(res.body);
        if (body['success'] == true && body['themes'] is List) {
          final List<dynamic> cloudList = body['themes'];
          final List<TheavTheme> fetched = [];

          for (final item in cloudList) {
            final themeId = item['theme_id'] as String;
            final themeData = item['theme_data'] as Map<String, dynamic>? ?? {};
            themeData['id'] = themeId;
            themeData['name'] = item['name'] ?? themeData['name'];
            themeData['isDark'] = item['is_dark'] ?? themeData['isDark'];

            fetched.add(TheavTheme.fromJson(themeData, isCloudSaved: true));
          }

          if (!_isCurrentSyncOwner(epoch, syncUserId)) return;

          // Merge fetched cloud themes with local themes and built-in overrides
          final Map<String, TheavTheme> map = {};
          for (final t in _customThemes) {
            map[t.id] = t;
          }
          for (final c in fetched) {
            final isBuiltIn = builtInThemes.any((b) => b.id == c.id);
            final existing = isBuiltIn ? _themeOverrides[c.id] : map[c.id];
            TheavTheme toStore = c.copyWith(isBuiltIn: isBuiltIn);
            if (!kIsWeb && existing != null) {
              // If local existing theme has an image file that exists on disk, keep imagePath
              if (c.wallpaper.type == 'image' &&
                  (c.wallpaper.imagePath == null || !File(c.wallpaper.imagePath!).existsSync()) &&
                  existing.wallpaper.imagePath != null &&
                  File(existing.wallpaper.imagePath!).existsSync()) {
                toStore = toStore.copyWith(
                  wallpaper: toStore.wallpaper.copyWith(imagePath: existing.wallpaper.imagePath),
                );
              }
            }

            if (isBuiltIn) {
              _themeOverrides[c.id] = toStore;
            } else {
              map[c.id] = toStore;
            }

            // Trigger background download of cloud wallpaper image if needed
            if (!kIsWeb &&
                toStore.wallpaper.type == 'image' &&
                (toStore.wallpaper.imageUrl != null && toStore.wallpaper.imageUrl!.isNotEmpty) &&
                (toStore.wallpaper.imagePath == null || !File(toStore.wallpaper.imagePath!).existsSync())) {
              unawaited(
                _downloadCloudWallpaperIfNeeded(
                  toStore,
                  syncEpoch: epoch,
                  syncUserId: syncUserId,
                  capturedOwnerToken: _captureOwnerTokenSync(syncUserId),
                ),
              );
            }
          }

          if (!_isCurrentSyncOwner(epoch, syncUserId)) return;

          await _persistThemeOverrides();
          if (!_isCurrentSyncOwner(epoch, syncUserId)) return;
          _customThemes = map.values.toList();
          await _persistCustomThemes();
          if (!_isCurrentSyncOwner(epoch, syncUserId)) return;

          // Update active themes if they match synced cloud custom themes or overrides
          final keyActiveLightThemeJson =
              _prefKeyFor(syncUserId, 'active_light_theme_json');
          final keyActiveDarkThemeJson =
              _prefKeyFor(syncUserId, 'active_dark_theme_json');
          final prefs = await SharedPreferences.getInstance();
          if (!_isCurrentSyncOwner(epoch, syncUserId)) return;
          if (_activeLightTheme != null) {
            final updatedLight = _themeOverrides[_activeLightTheme!.id] ?? map[_activeLightTheme!.id];
            if (updatedLight != null) {
              _activeLightTheme = updatedLight;
              await prefs.setString(keyActiveLightThemeJson, jsonEncode(_activeLightTheme!.toJson()));
              if (!_isCurrentSyncOwner(epoch, syncUserId)) return;
            }
          }
          if (_activeDarkTheme != null) {
            final updatedDark = _themeOverrides[_activeDarkTheme!.id] ?? map[_activeDarkTheme!.id];
            if (updatedDark != null) {
              _activeDarkTheme = updatedDark;
              await prefs.setString(keyActiveDarkThemeJson, jsonEncode(_activeDarkTheme!.toJson()));
              if (!_isCurrentSyncOwner(epoch, syncUserId)) return;
            }
          }
        }
      }
    } catch (e) {
      debugPrint('TheavThemeService: syncCloudThemes error: $e');
    } finally {
      if (epoch == _switchEpoch && _currentUserId == syncUserId) {
        _isSyncing = false;
        if (_isCurrentLocalOwner(epoch, syncUserId)) {
          notifyListeners();
        }
      }
    }
  }

  /// Download cloud wallpaper image to local storage for offline use
  Future<void> _downloadCloudWallpaperIfNeeded(
    TheavTheme theme, {
    int? syncEpoch,
    String? syncUserId,
    String? capturedOwnerToken,
  }) async {
    if (kIsWeb) return;
    if (theme.wallpaper.type != 'image' || theme.wallpaper.imageUrl == null) return;
    final url = theme.wallpaper.imageUrl!;
    if (url.isEmpty) return;
    final expectedEpoch = syncEpoch ?? _switchEpoch;
    final expectedUserId = syncUserId ?? _currentUserId;
    if (!_isCurrentSyncOwner(expectedEpoch, expectedUserId)) return;
    if (expectedUserId == null || expectedUserId.isEmpty) return;

    try {
      final appDir = await getApplicationDocumentsDirectory();
      if (!_isCurrentSyncOwner(expectedEpoch, expectedUserId)) return;
      final wallpaperDir = Directory('${appDir.path}/wallpapers');
      if (!await wallpaperDir.exists()) {
        if (!_isCurrentSyncOwner(expectedEpoch, expectedUserId)) return;
        await wallpaperDir.create(recursive: true);
      }
      if (!_isCurrentSyncOwner(expectedEpoch, expectedUserId)) return;
      final userPrefix = '${expectedUserId}_';
      final sanitizedId = theme.id.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
      final targetFile = File('${wallpaperDir.path}/theme_wp_$userPrefix$sanitizedId.png');
      if (await targetFile.exists() && await targetFile.length() > 0) {
        if (!_isCurrentSyncOwner(expectedEpoch, expectedUserId)) return;
        _updateThemeWallpaperPath(
          theme.id,
          targetFile.path,
          expectedEpoch,
          expectedUserId,
        );
        return;
      }
      if (!_isCurrentSyncOwner(expectedEpoch, expectedUserId)) return;

      Uint8List? bytes;
      if (url.startsWith('data:')) {
        final commaIdx = url.indexOf(',');
        if (commaIdx != -1) {
          bytes = base64Decode(url.substring(commaIdx + 1));
        }
      } else {
        final fullUrl = AppConfig.resolveMediaUrl(url) ?? url;
        if (!_isCurrentSyncOwner(expectedEpoch, expectedUserId)) return;
        final token = await _resolveOwnerToken(
          expectedEpoch,
          expectedUserId,
          capturedOwnerToken: capturedOwnerToken,
        );
        if (token == null || token.isEmpty) return;
        if (!_isCurrentSyncOwner(expectedEpoch, expectedUserId)) return;
        final res = await http.get(
          Uri.parse(fullUrl),
          headers: {'Authorization': 'Bearer $token'},
        );
        if (!_isCurrentSyncOwner(expectedEpoch, expectedUserId)) return;
        if (res.statusCode == 200) {
          bytes = res.bodyBytes;
        }
      }

      if (bytes != null && bytes.isNotEmpty) {
        if (!_isCurrentSyncOwner(expectedEpoch, expectedUserId)) return;
        await targetFile.writeAsBytes(bytes);
        if (!_isCurrentSyncOwner(expectedEpoch, expectedUserId)) return;
        _updateThemeWallpaperPath(
          theme.id,
          targetFile.path,
          expectedEpoch,
          expectedUserId,
        );
      }
    } catch (e) {
      debugPrint('TheavThemeService: Error downloading cloud wallpaper for theme ${theme.id}: $e');
    }
  }

  void _updateThemeWallpaperPath(
    String themeId,
    String path,
    int syncEpoch,
    String? syncUserId,
  ) {
    if (!_isCurrentSyncOwner(syncEpoch, syncUserId)) return;
    if (_themeOverrides.containsKey(themeId)) {
      _themeOverrides[themeId] = _themeOverrides[themeId]!.copyWith(
        wallpaper: _themeOverrides[themeId]!.wallpaper.copyWith(imagePath: path),
      );
      _persistThemeOverrides();
    }
    final idx = _customThemes.indexWhere((t) => t.id == themeId);
    if (idx != -1) {
      _customThemes[idx] = _customThemes[idx].copyWith(
        wallpaper: _customThemes[idx].wallpaper.copyWith(imagePath: path),
      );
      _persistCustomThemes();
    }
    if (_activeLightTheme?.id == themeId) {
      _activeLightTheme = _activeLightTheme!.copyWith(
        wallpaper: _activeLightTheme!.wallpaper.copyWith(imagePath: path),
      );
    }
    if (_activeDarkTheme?.id == themeId) {
      _activeDarkTheme = _activeDarkTheme!.copyWith(
        wallpaper: _activeDarkTheme!.wallpaper.copyWith(imagePath: path),
      );
    }
    notifyListeners();
  }

  /// Save or update a theme in account cloud and local list
  Future<bool> saveTheme(TheavTheme theme, {bool saveToCloud = true}) async {
    final epoch = _switchEpoch;
    final ownerUid = _currentUserId;
    if (!_isCurrentLocalOwner(epoch, ownerUid)) return false;
    final capturedOwnerToken = _captureOwnerTokenSync(ownerUid);
    final keyActiveLightThemeJson =
        _prefKeyFor(ownerUid, 'active_light_theme_json');
    final keyActiveDarkThemeJson =
        _prefKeyFor(ownerUid, 'active_dark_theme_json');

    var themeToSave = theme;
    if (saveToCloud) {
      themeToSave = themeToSave.copyWith(isCloudSaved: true);
    }

    // If saving to cloud and wallpaper is a local image without a remote imageUrl, upload it
    if (!kIsWeb &&
        saveToCloud &&
        ownerUid != null &&
        ownerUid.isNotEmpty &&
        themeToSave.wallpaper.type == 'image' &&
        _isCurrentSyncOwner(epoch, ownerUid)) {
      final imgPath = themeToSave.wallpaper.imagePath;
      if (imgPath != null &&
          (themeToSave.wallpaper.imageUrl == null || themeToSave.wallpaper.imageUrl!.isEmpty)) {
        final file = File(imgPath);
        if (await file.exists()) {
          if (!_isCurrentLocalOwner(epoch, ownerUid)) return false;
          final ownerToken = await _resolveOwnerToken(
            epoch,
            ownerUid,
            capturedOwnerToken: capturedOwnerToken,
          );
          if (!_isCurrentLocalOwner(epoch, ownerUid)) return false;
          if (ownerToken != null &&
              ownerToken.isNotEmpty &&
              _isCurrentSyncOwner(epoch, ownerUid)) {
            try {
              final uploadRes = await AuthService.uploadWallpaper(
                imgPath,
                token: ownerToken,
              );
              if (!_isCurrentLocalOwner(epoch, ownerUid)) return false;
              if (uploadRes['success'] == true && uploadRes['wallpaper_url'] != null) {
                final serverUrl = uploadRes['wallpaper_url'] as String;
                themeToSave = themeToSave.copyWith(
                  wallpaper: themeToSave.wallpaper.copyWith(imageUrl: serverUrl),
                );
                debugPrint('TheavThemeService: Uploaded theme wallpaper image to $serverUrl');
              }
            } catch (e) {
              debugPrint('TheavThemeService: Error uploading theme wallpaper: $e');
            }
          }
          if (!_isCurrentLocalOwner(epoch, ownerUid)) return false;
        }
      }
    }

    final prefs = await SharedPreferences.getInstance();
    if (!_isCurrentLocalOwner(epoch, ownerUid)) return false;

    _themeOverrides[themeToSave.id] = themeToSave;
    await _persistThemeOverrides();
    if (!_isCurrentLocalOwner(epoch, ownerUid)) return false;

    final encodedTheme = jsonEncode(themeToSave.toJson());
    if (themeToSave.id == _activeLightThemeId || (!themeToSave.isDark && _activeLightTheme?.id == themeToSave.id)) {
      _activeLightTheme = themeToSave;
      await prefs.setString(keyActiveLightThemeJson, encodedTheme);
      if (!_isCurrentLocalOwner(epoch, ownerUid)) return false;
    }
    if (themeToSave.id == _activeDarkThemeId || (themeToSave.isDark && _activeDarkTheme?.id == themeToSave.id)) {
      _activeDarkTheme = themeToSave;
      await prefs.setString(keyActiveDarkThemeJson, encodedTheme);
      if (!_isCurrentLocalOwner(epoch, ownerUid)) return false;
    }

    // 1. Update local custom themes list if custom theme
    if (!themeToSave.isBuiltIn) {
      final idx = _customThemes.indexWhere((t) => t.id == themeToSave.id);
      if (idx != -1) {
        _customThemes[idx] = themeToSave.copyWith(isCloudSaved: saveToCloud || themeToSave.isCloudSaved);
      } else {
        _customThemes.add(themeToSave.copyWith(isCloudSaved: saveToCloud));
      }
      await _persistCustomThemes();
      if (!_isCurrentLocalOwner(epoch, ownerUid)) return false;
    }
    notifyListeners();

    // 2. Upload to server if requested
    if (saveToCloud &&
        ownerUid != null &&
        ownerUid.isNotEmpty &&
        _isCurrentSyncOwner(epoch, ownerUid)) {
      try {
        final token = await _resolveOwnerToken(
          epoch,
          ownerUid,
          capturedOwnerToken: capturedOwnerToken,
        );
        if (!_isCurrentSyncOwner(epoch, ownerUid)) return false;
        if (token != null && token.isNotEmpty) {
          final res = await http.post(
            Uri.parse('${AppConfig.baseUrl}/api/user/themes'),
            headers: {
              'Authorization': 'Bearer $token',
              'Content-Type': 'application/json; charset=UTF-8',
            },
            body: jsonEncode({
              'theme_id': themeToSave.id,
              'name': themeToSave.name,
              'is_dark': themeToSave.isDark,
              'theme_data': themeToSave.toJson(),
            }),
          );
          if (!_isCurrentSyncOwner(epoch, ownerUid)) return false;
          if (res.statusCode == 200) {
            debugPrint('TheavThemeService: Successfully saved theme ${themeToSave.id} to cloud');
            return true;
          }
        }
      } catch (e) {
        debugPrint('TheavThemeService: Error saving theme to cloud: $e');
      }
    }
    return true;
  }

  /// Delete a theme locally and from server
  Future<void> deleteTheme(String themeId) async {
    final epoch = _switchEpoch;
    final ownerUid = _currentUserId;
    if (!_isCurrentLocalOwner(epoch, ownerUid)) return;
    final capturedOwnerToken = _captureOwnerTokenSync(ownerUid);
    final keyActiveLightId = _prefKeyFor(ownerUid, 'active_light_theme_id');
    final keyActiveLightThemeJson =
        _prefKeyFor(ownerUid, 'active_light_theme_json');
    final keyActiveDarkId = _prefKeyFor(ownerUid, 'active_dark_theme_id');
    final keyActiveDarkThemeJson =
        _prefKeyFor(ownerUid, 'active_dark_theme_json');

    _customThemes.removeWhere((t) => t.id == themeId);
    _themeOverrides.remove(themeId);
    await _persistCustomThemes();
    if (!_isCurrentLocalOwner(epoch, ownerUid)) return;
    await _persistThemeOverrides();
    if (!_isCurrentLocalOwner(epoch, ownerUid)) return;

    final prefs = await SharedPreferences.getInstance();
    if (!_isCurrentLocalOwner(epoch, ownerUid)) return;

    // If active theme was deleted, reset to default icon-adaptive theme
    if (_activeLightThemeId == themeId) {
      _activeLightThemeId = iconAdaptiveLightId;
      _activeLightTheme = _resolveAdaptiveTheme(isDark: false);
      final encodedLight = jsonEncode(_activeLightTheme!.toJson());
      await prefs.setString(keyActiveLightId, _activeLightThemeId);
      if (!_isCurrentLocalOwner(epoch, ownerUid)) return;
      await prefs.setString(keyActiveLightThemeJson, encodedLight);
      if (!_isCurrentLocalOwner(epoch, ownerUid)) return;
    }
    if (_activeDarkThemeId == themeId) {
      _activeDarkThemeId = iconAdaptiveDarkId;
      _activeDarkTheme = _resolveAdaptiveTheme(isDark: true);
      final encodedDark = jsonEncode(_activeDarkTheme!.toJson());
      await prefs.setString(keyActiveDarkId, _activeDarkThemeId);
      if (!_isCurrentLocalOwner(epoch, ownerUid)) return;
      await prefs.setString(keyActiveDarkThemeJson, encodedDark);
      if (!_isCurrentLocalOwner(epoch, ownerUid)) return;
    }
    notifyListeners();

    // Delete from cloud
    if (ownerUid == null || ownerUid.isEmpty) return;
    if (!_isCurrentSyncOwner(epoch, ownerUid)) return;
    try {
      final token = await _resolveOwnerToken(
        epoch,
        ownerUid,
        capturedOwnerToken: capturedOwnerToken,
      );
      if (!_isCurrentSyncOwner(epoch, ownerUid)) return;
      if (token != null && token.isNotEmpty) {
        await http.delete(
          Uri.parse('${AppConfig.baseUrl}/api/user/themes/$themeId'),
          headers: {'Authorization': 'Bearer $token'},
        );
      }
    } catch (e) {
      debugPrint('TheavThemeService: Error deleting theme from cloud: $e');
    }
  }

  Future<void> _persistCustomThemes() async {
    final epoch = _switchEpoch;
    final targetUid = _currentUserId;
    if (!_isCurrentLocalOwner(epoch, targetUid)) return;
    final key = _prefKeyFor(targetUid, 'cached_custom_themes');
    final encoded = jsonEncode(_customThemes.map((t) => t.toJson()).toList());
    final prefs = await SharedPreferences.getInstance();
    if (!_isCurrentLocalOwner(epoch, targetUid)) return;
    await prefs.setString(key, encoded);
  }

  /// Extracts theme code from text if it contains a theaver.app/addtheme/{code} link.
  static String? extractThemeCode(String text) {
    if (text.isEmpty) return null;
    final reg = RegExp(r'(?:https?:\/\/)?(?:www\.)?theaver\.app\/addtheme\/([a-zA-Z0-9]+)|theaver:\/\/addtheme\/([a-zA-Z0-9]+)', caseSensitive: false);
    final match = reg.firstMatch(text);
    if (match != null) {
      return match.group(1) ?? match.group(2);
    }
    return null;
  }

  /// Share a theme publicly and get the public URL (https://theaver.app/addtheme/{code})
  Future<String?> sharePublicTheme(TheavTheme theme) async {
    final epoch = _switchEpoch;
    final ownerUid = _currentUserId;
    if (!_isCurrentSyncOwner(epoch, ownerUid)) return null;
    try {
      final token = await _resolveOwnerToken(epoch, ownerUid);
      if (token == null || token.isEmpty) return null;
      if (!_isCurrentSyncOwner(epoch, ownerUid)) return null;

      final res = await http.post(
        Uri.parse('${AppConfig.baseUrl}/api/user/themes/share'),
        headers: {
          'Authorization': 'Bearer $token',
          'Content-Type': 'application/json; charset=UTF-8',
        },
        body: jsonEncode({
          'theme_id': theme.id,
          'name': theme.name,
          'is_dark': theme.isDark,
          'theme_data': theme.toJson(),
        }),
      );
      if (!_isCurrentSyncOwner(epoch, ownerUid)) return null;

      if (res.statusCode == 200) {
        final data = jsonDecode(utf8.decode(res.bodyBytes));
        if (data['success'] == true && data['url'] != null) {
          return data['url'] as String;
        }
      }
    } catch (e) {
      debugPrint('TheavThemeService: Error sharing public theme: $e');
    }
    return null;
  }

  /// Fetch public theme details by code
  Future<Map<String, dynamic>?> fetchPublicTheme(String code) async {
    try {
      final res = await http.get(
        Uri.parse('${AppConfig.baseUrl}/api/themes/public/$code'),
      );
      if (res.statusCode == 200) {
        final data = jsonDecode(utf8.decode(res.bodyBytes));
        if (data['success'] == true && data['theme'] != null) {
          return data['theme'] as Map<String, dynamic>;
        }
      }
    } catch (e) {
      debugPrint('TheavThemeService: Error fetching public theme $code: $e');
    }
    return null;
  }

  /// Increment install count for a public theme
  Future<bool> installPublicTheme(String code) async {
    try {
      final res = await http.post(
        Uri.parse('${AppConfig.baseUrl}/api/themes/public/$code/install'),
      );
      return res.statusCode == 200;
    } catch (e) {
      debugPrint('TheavThemeService: Error installing public theme $code: $e');
      return false;
    }
  }

  /// Package a TheavTheme into a .theavtheme ZIP archive
  Future<Uint8List> exportThemePackage(TheavTheme theme) async {
    final archive = Archive();

    // 1. theme.json
    final manifestBytes = utf8.encode(jsonEncode(theme.toJson()));
    archive.addFile(ArchiveFile('theme.json', manifestBytes.length, manifestBytes));

    // 2. Custom wallpaper asset if present
    if (!kIsWeb && theme.wallpaper.imagePath != null && await File(theme.wallpaper.imagePath!).exists()) {
      final file = File(theme.wallpaper.imagePath!);
      final imgBytes = await file.readAsBytes();
      archive.addFile(ArchiveFile('wallpaper.png', imgBytes.length, imgBytes));
    } else if (theme.wallpaper.imageUrl != null && theme.wallpaper.imageUrl!.isNotEmpty) {
      try {
        final url = theme.wallpaper.imageUrl!;
        Uint8List? imgBytes;
        if (url.startsWith('data:')) {
          final commaIdx = url.indexOf(',');
          if (commaIdx != -1) {
            imgBytes = base64Decode(url.substring(commaIdx + 1));
          }
        } else {
          var fullUrl = url;
          if (fullUrl.startsWith('/')) {
            fullUrl = '${AppConfig.baseUrl}$fullUrl';
          }
          final epoch = _switchEpoch;
          final ownerUid = _currentUserId;
          final token = await _resolveOwnerToken(epoch, ownerUid);
          if (token != null || AccountManager().currentAccount == null) {
            final res = await http.get(
              Uri.parse(fullUrl),
              headers: (token != null && token.isNotEmpty)
                  ? {'Authorization': 'Bearer $token'}
                  : null,
            );
            if (res.statusCode == 200) {
              imgBytes = res.bodyBytes;
            }
          }
        }
        if (imgBytes != null && imgBytes.isNotEmpty) {
          archive.addFile(ArchiveFile('wallpaper.png', imgBytes.length, imgBytes));
        }
      } catch (e) {
        debugPrint('TheavThemeService: Error bundling remote wallpaper: $e');
      }
    } else if (!kIsWeb && theme.wallpaper.customSvgPath != null) {
      final file = File(theme.wallpaper.customSvgPath!);
      if (await file.exists()) {
        final svgBytes = await file.readAsBytes();
        archive.addFile(ArchiveFile('wallpaper.svg', svgBytes.length, svgBytes));
      }
    }

    final encoder = ZipEncoder();
    final zipData = encoder.encode(archive);
    return Uint8List.fromList(zipData ?? []);
  }

  /// Import a TheavTheme from a .theavtheme ZIP archive
  Future<TheavTheme> importThemePackage(Uint8List zipBytes, {String? defaultName}) async {
    final decoder = ZipDecoder();
    final archive = decoder.decodeBytes(zipBytes);

    ArchiveFile? manifestFile;
    ArchiveFile? wallpaperFile;

    for (final file in archive) {
      if (file.name == 'theme.json') {
        manifestFile = file;
      } else if (file.name == 'wallpaper.png' || file.name == 'wallpaper.svg') {
        wallpaperFile = file;
      }
    }

    if (manifestFile == null) {
      throw Exception('Invalid .theavtheme: theme.json manifest missing');
    }

    final jsonStr = utf8.decode(manifestFile.content as List<int>);
    final Map<String, dynamic> data = jsonDecode(jsonStr);

    String? localWallpaperPath;
    if (!kIsWeb && wallpaperFile != null) {
      final appDir = await getApplicationDocumentsDirectory();
      final targetDir = Directory('${appDir.path}/imported_wallpapers');
      if (!await targetDir.exists()) {
        await targetDir.create(recursive: true);
      }
      final savedFile = File('${targetDir.path}/${DateTime.now().millisecondsSinceEpoch}_${wallpaperFile.name}');
      await savedFile.writeAsBytes(wallpaperFile.content as List<int>);
      localWallpaperPath = savedFile.path;
    }

    var importedTheme = TheavTheme.fromJson(data);
    if (importedTheme.name.trim().isEmpty && defaultName != null && defaultName.trim().isNotEmpty) {
      importedTheme = importedTheme.copyWith(name: defaultName.trim());
    }
    if (localWallpaperPath != null) {
      if (wallpaperFile!.name.endsWith('.svg')) {
        importedTheme = importedTheme.copyWith(
          wallpaper: importedTheme.wallpaper.copyWith(customSvgPath: localWallpaperPath),
        );
      } else {
        importedTheme = importedTheme.copyWith(
          wallpaper: importedTheme.wallpaper.copyWith(imagePath: localWallpaperPath),
        );
      }
    }

    return importedTheme;
  }

  /// Copies pre-login device theme selections into [userId]'s namespace if
  /// that account does not have saved theme preferences yet.
  Future<void> adoptDeviceOnboardingAppearanceIfUnset(String userId) async {
    if (userId.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    const suffixes = [
      'active_light_theme_id',
      'active_dark_theme_id',
      'active_light_theme_json',
      'active_dark_theme_json',
      'theme_overrides_json',
    ];
    for (final suffix in suffixes) {
      final dstKey = 'user_${userId}_$suffix';
      final srcKey = 'device_$suffix';
      if (!prefs.containsKey(dstKey) && prefs.containsKey(srcKey)) {
        final v = prefs.getString(srcKey);
        if (v != null) {
          await prefs.setString(dstKey, v);
        }
      }
    }
  }
}
