import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../config/app_config.dart';
import '../models/name_color_preset.dart';
import '../models/profile_customization.dart';
import 'account_manager.dart';
import 'auth_service.dart';
import 'avatar_color_extractor.dart';
import 'peer_customization_cache.dart';
import 'profile_instant_cache.dart';
import 'sticker_service.dart';

/// Модель палитры фона профиля
class ProfileColorPreset {
  final String id;
  final String nameKey;
  final Color backgroundColor;
  final List<Color>? gradientColors;
  final Color ringColor;
  final Color statusColor;
  final bool isCustom;
  final bool isPhotoAdaptive;

  bool get isGradient => gradientColors != null && gradientColors!.length > 1;

  const ProfileColorPreset({
    required this.id,
    required this.nameKey,
    required this.backgroundColor,
    this.gradientColors,
    required this.ringColor,
    required this.statusColor,
    this.isCustom = false,
    this.isPhotoAdaptive = false,
  });

  /// Разрешает адаптивный пресет «В цвет фото» в конкретные цвета для текущей
  /// аватарки и яркости темы (`isDark`). Обычные и кастомные пресеты
  /// возвращаются без изменений.
  ProfileColorPreset resolveForDisplay({
    required AvatarVisualMetrics? metrics,
    required bool isDark,
    Color? fallbackBackground,
  }) {
    if (!isPhotoAdaptive) return this;
    if (metrics != null) {
      return metrics.toResolvedPreset(
        isGradient: isGradient,
        isDark: isDark,
      );
    }
    final Color defaultSlate =
        isDark ? const Color(0xFF1F2D3A) : const Color(0xFF2F4459);
    final Color bg = (fallbackBackground != null &&
            fallbackBackground.computeLuminance() <= 0.45)
        ? fallbackBackground
        : defaultSlate;
    final Color bottomBg =
        Color.lerp(bg, Colors.black, 0.22) ?? bg;
    return ProfileColorPreset(
      id: id,
      nameKey: nameKey,
      backgroundColor: bg,
      gradientColors: isGradient ? <Color>[bg, bottomBg] : null,
      ringColor: ringColor,
      statusColor: Color.alphaBlend(Colors.white.withValues(alpha: 0.78), bg),
      isPhotoAdaptive: true,
    );
  }

  /// Возвращает цвет фона на вертикальной позиции `t` в `[0.0 .. 1.0]`
  /// (для бесшовного стыка размытой кромки фото с вертикальным градиентом).
  Color sampleColorAt(double t) {
    if (isGradient && gradientColors != null && gradientColors!.length >= 2) {
      return Color.lerp(
            gradientColors!.first,
            gradientColors!.last,
            t.clamp(0.0, 1.0),
          ) ??
          backgroundColor;
    }
    return backgroundColor;
  }

  /// Создание пользовательского пресета из выбранного цвета
  factory ProfileColorPreset.fromCustomColor(Color color) {
    final opaque = color.withValues(alpha: 1.0);
    final status = Color.alphaBlend(Colors.white.withValues(alpha: 0.7), opaque);
    final ring = Color.alphaBlend(Colors.white.withValues(alpha: 0.85), opaque);
    return ProfileColorPreset(
      id: 'custom_${opaque.toARGB32()}',
      nameKey: 'profile_color_custom',
      backgroundColor: opaque,
      ringColor: ring,
      statusColor: status,
      isCustom: true,
    );
  }

  /// Создание пользовательского градиентного пресета из двух выбранных цветов
  factory ProfileColorPreset.fromCustomGradient(Color color1, Color color2) {
    final c1 = color1.withValues(alpha: 1.0);
    final c2 = color2.withValues(alpha: 1.0);
    final status = Color.alphaBlend(Colors.white.withValues(alpha: 0.7), c1);
    final ring = Color.alphaBlend(Colors.white.withValues(alpha: 0.85), c1);
    return ProfileColorPreset(
      id: 'custom_grad_${c1.toARGB32()}_${c2.toARGB32()}',
      nameKey: 'profile_color_custom',
      backgroundColor: c1,
      gradientColors: [c1, c2],
      ringColor: ring,
      statusColor: status,
      isCustom: true,
    );
  }
}

/// 16 дизайнерских цветовых палитр профиля + адаптивные пресеты «В цвет фото»
class ProfileColorPresets {
  static const String autoPhotoId = 'auto_photo';
  static const String autoPhotoGradId = 'auto_photo_grad';

  /// Адаптивный сплошной цвет, извлекаемый из активной аватарки профиля.
  static const autoPhoto = ProfileColorPreset(
    id: autoPhotoId,
    nameKey: 'profile_color_auto_photo',
    backgroundColor: Color(0xFF1D2834),
    ringColor: Color(0xFF7FA6C9),
    statusColor: Color(0xFFC2D7EA),
    isPhotoAdaptive: true,
  );

  /// Адаптивный двухцветный градиент, извлекаемый из активной аватарки профиля.
  static const autoPhotoGrad = ProfileColorPreset(
    id: autoPhotoGradId,
    nameKey: 'profile_color_auto_photo_grad',
    backgroundColor: Color(0xFF283A4E),
    gradientColors: [Color(0xFF334960), Color(0xFF141D27)],
    ringColor: Color(0xFF8AB4DB),
    statusColor: Color(0xFFC8DDF0),
    isPhotoAdaptive: true,
  );

  // Ряд 1: Сплошные цвета
  static const blue = ProfileColorPreset(
    id: 'blue',
    nameKey: 'profile_color_blue',
    backgroundColor: Color(0xFF2B82C9),
    ringColor: Color(0xFF5AB6F0),
    statusColor: Color(0xFF9FD6FF),
  );

  static const green = ProfileColorPreset(
    id: 'green',
    nameKey: 'profile_color_green',
    backgroundColor: Color(0xFF3CAD3A),
    ringColor: Color(0xFF75DB73),
    statusColor: Color(0xFFB5F5B3),
  );

  static const orange = ProfileColorPreset(
    id: 'orange',
    nameKey: 'profile_color_orange',
    backgroundColor: Color(0xFFE58822),
    ringColor: Color(0xFFF7B152),
    statusColor: Color(0xFFFFD9A3),
  );

  static const red = ProfileColorPreset(
    id: 'red',
    nameKey: 'profile_color_red',
    backgroundColor: Color(0xFFD64D53),
    ringColor: Color(0xFFF57D82),
    statusColor: Color(0xFFFFBCC0),
  );

  static const purple = ProfileColorPreset(
    id: 'purple',
    nameKey: 'profile_color_purple',
    backgroundColor: Color(0xFF8B5CD6),
    ringColor: Color(0xFFB98DFB),
    statusColor: Color(0xFFDFCAFF),
  );

  static const cyan = ProfileColorPreset(
    id: 'cyan',
    nameKey: 'profile_color_cyan',
    backgroundColor: Color(0xFF26B2BA),
    ringColor: Color(0xFF5BE0E8),
    statusColor: Color(0xFFA6FAFF),
  );

  static const pink = ProfileColorPreset(
    id: 'pink',
    nameKey: 'profile_color_pink',
    backgroundColor: Color(0xFFCF5088),
    ringColor: Color(0xFFF584B5),
    statusColor: Color(0xFFFFC0DC),
  );

  static const slate = ProfileColorPreset(
    id: 'slate',
    nameKey: 'profile_color_slate',
    backgroundColor: Color(0xFF708799),
    ringColor: Color(0xFF9AAEC0),
    statusColor: Color(0xFFCCD9E5),
  );

  // Ряд 2: Диагональные двухцветные полукруги
  static const skyBlueGrad = ProfileColorPreset(
    id: 'sky_blue_grad',
    nameKey: 'profile_color_sky_blue_grad',
    backgroundColor: Color(0xFF3C95DC),
    gradientColors: [Color(0xFF5AB6F0), Color(0xFF2575C0)],
    ringColor: Color(0xFF7ECBFB),
    statusColor: Color(0xFFBFE5FF),
  );

  static const limeGrad = ProfileColorPreset(
    id: 'lime_grad',
    nameKey: 'profile_color_lime_grad',
    backgroundColor: Color(0xFF5FB63C),
    gradientColors: [Color(0xFF8CD848), Color(0xFF389230)],
    ringColor: Color(0xFFA8EE6E),
    statusColor: Color(0xFFD4FFB0),
  );

  static const goldGrad = ProfileColorPreset(
    id: 'gold_grad',
    nameKey: 'profile_color_gold_grad',
    backgroundColor: Color(0xFFE8A02F),
    gradientColors: [Color(0xFFF6C844), Color(0xFFD9771A)],
    ringColor: Color(0xFFFAD76F),
    statusColor: Color(0xFFFFE8A3),
  );

  static const peachGrad = ProfileColorPreset(
    id: 'peach_grad',
    nameKey: 'profile_color_peach_grad',
    backgroundColor: Color(0xFFDF6055),
    gradientColors: [Color(0xFFF78A69), Color(0xFFC73641)],
    ringColor: Color(0xFFFFB099),
    statusColor: Color(0xFFFFD4C7),
  );

  static const violetGrad = ProfileColorPreset(
    id: 'violet_grad',
    nameKey: 'profile_color_violet_grad',
    backgroundColor: Color(0xFF9C4FD6),
    gradientColors: [Color(0xFFC76EF4), Color(0xFF702FB8)],
    ringColor: Color(0xFFDB95FF),
    statusColor: Color(0xFFF1C8FF),
  );

  static const aquaGrad = ProfileColorPreset(
    id: 'aqua_grad',
    nameKey: 'profile_color_aqua_grad',
    backgroundColor: Color(0xFF3CAFBB),
    gradientColors: [Color(0xFF5BD5CF), Color(0xFF1E8A99)],
    ringColor: Color(0xFF86F3ED),
    statusColor: Color(0xFFC7FFF9),
  );

  static const roseGrad = ProfileColorPreset(
    id: 'rose_grad',
    nameKey: 'profile_color_rose_grad',
    backgroundColor: Color(0xFFC5446F),
    gradientColors: [Color(0xFFE9658E), Color(0xFFA12450)],
    ringColor: Color(0xFFFF95B7),
    statusColor: Color(0xFFFFCBE0),
  );

  static const slateGrad = ProfileColorPreset(
    id: 'slate_grad',
    nameKey: 'profile_color_slate_grad',
    backgroundColor: Color(0xFF738799),
    gradientColors: [Color(0xFF9AAEC0), Color(0xFF4C5F70)],
    ringColor: Color(0xFFBCCCDA),
    statusColor: Color(0xFFE2EDF7),
  );

  static const List<ProfileColorPreset> row1Solids = [
    blue,
    green,
    orange,
    red,
    purple,
    cyan,
    pink,
    slate,
  ];

  static const List<ProfileColorPreset> row2Gradients = [
    skyBlueGrad,
    limeGrad,
    goldGrad,
    peachGrad,
    violetGrad,
    aquaGrad,
    roseGrad,
    slateGrad,
  ];

  static const List<ProfileColorPreset> allPresets = [
    ...row1Solids,
    ...row2Gradients,
  ];

  static ProfileColorPreset getById(String id) {
    if (id == autoPhotoId) {
      return autoPhoto;
    }
    if (id == autoPhotoGradId) {
      return autoPhotoGrad;
    }
    if (id.startsWith('custom_grad_')) {
      final parts = id.replaceFirst('custom_grad_', '').split('_');
      if (parts.length == 2) {
        final val1 = int.tryParse(parts[0]);
        final val2 = int.tryParse(parts[1]);
        if (val1 != null && val2 != null) {
          return ProfileColorPreset.fromCustomGradient(Color(val1), Color(val2));
        }
      }
    } else if (id.startsWith('custom_')) {
      final valueStr = id.replaceFirst('custom_', '');
      final val = int.tryParse(valueStr);
      if (val != null) {
        return ProfileColorPreset.fromCustomColor(Color(val));
      }
    }
    return allPresets.firstWhere(
      (preset) => preset.id == id,
      orElse: () => blue,
    );
  }
}

/// Провайдер состояния фона профиля пользователя, цвета имени и стиля полоски цитирования.
class ProfileThemeProvider extends ChangeNotifier {
  static const String _legacyPrefPresetKey = 'profile_color_preset_id';
  static const String _legacyPrefNameColorKey = 'user_name_color_preset_id';
  static const String _legacyPrefStripStyleKey = 'user_reply_strip_style';

  static String _prefPresetKey(String uid) => '${uid}_profile_color_preset_id';
  static String _prefNameColorKey(String uid) => '${uid}_user_name_color_preset_id';
  static String _prefStripStyleKey(String uid) => '${uid}_user_reply_strip_style';
  static String _prefCustomizationKey(String uid) => '${uid}_profile_customization_v1';

  ProfileThemeProvider()
      : _accountUidAtSwitch = AccountManager().currentAccount?.userId;

  String? _currentUserId;
  String? _accountUidAtSwitch;
  int _accountEpoch = 0;
  bool _disposed = false;
  ProfileColorPreset? _currentPreset = ProfileColorPresets.blue;
  NameColorPreset _currentNameColorPreset = NameColorPresets.red;
  ReplyStripStyle _currentStripStyle = ReplyStripStyle.solid;
  PeerCustomization _ownCustomization = const PeerCustomization();

  String? get currentUserId => _currentUserId;
  ProfileColorPreset? get currentPreset => _currentPreset;
  bool get hasCustomColor => _currentPreset != null;
  String? get selectedPresetId => _currentPreset?.id;
  Color get primaryColor => _currentPreset?.backgroundColor ?? const Color(0xFF2B82C9);
  Color get statusColor => _currentPreset?.statusColor ?? const Color(0xFF9FD6FF);

  NameColorPreset get currentNameColorPreset => _currentNameColorPreset;
  ReplyStripStyle get currentStripStyle => _currentStripStyle;
  Color get activeNameColor => _currentNameColorPreset.primaryColor;

  PeerCustomization get ownCustomization => _ownCustomization;
  AvatarDecorationPreset? get currentAvatarDecoration => _ownCustomization.avatarDecoration;
  EmojiStatusData? get currentEmojiStatus => _ownCustomization.activeEmojiStatus;
  ReplyEmojiData? get currentReplyEmoji => _ownCustomization.replyEmoji;
  String? get currentBannerUrl => _ownCustomization.profileBannerUrl;
  ProfileBannerLayout get currentBannerLayout => _ownCustomization.bannerLayout;
  UserBadge? get currentOwnBadge => _ownCustomization.badge;
  UserBadge? get currentVisibleBadge => _ownCustomization.visibleBadge;
  bool get isBadgeDisplayed => _ownCustomization.badgeIsDisplayed;

  void _notifySafely() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  /// Verifies that an async cloud sync/upload/mutation still belongs to the
  /// active profile owner and active [AccountManager] session.
  bool _isCurrentSyncOwner(int expectedEpoch, String? expectedUid) {
    if (_disposed) return false;
    if (expectedEpoch != _accountEpoch || _currentUserId != expectedUid) {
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

  /// Verifies that a local persistence or in-memory mutation still belongs to
  /// the active profile owner. Allows isolated unit tests that call
  /// [switchUser] without setting up [AccountManager] while immediately
  /// aborting stale writes during real multi-account switches (including the
  /// pre-notify window after [AccountManager.setCurrentAccount] mutates
  /// `currentAccount`).
  bool _isCurrentLocalOwner(int expectedEpoch, String? expectedUid) {
    if (_disposed) return false;
    if (expectedEpoch != _accountEpoch || _currentUserId != expectedUid) {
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

  Future<String?> _resolveOwnerToken(int epoch, String? targetUid) async {
    if (!_isCurrentSyncOwner(epoch, targetUid)) return null;
    if (targetUid == null || targetUid.isEmpty) return null;

    final currentAcc = AccountManager().currentAccount;
    if (currentAcc != null) {
      if (currentAcc.userId != targetUid || currentAcc.token.isEmpty) {
        return null;
      }
      return currentAcc.token;
    }

    // Fall back to AuthService ONLY when AccountManager().currentAccount == null.
    final token = await AuthService.getToken();
    if (!_isCurrentSyncOwner(epoch, targetUid)) return null;
    if (token == null || token.isEmpty) return null;

    final authUid = await AuthService.getUserId();
    if (!_isCurrentSyncOwner(epoch, targetUid)) return null;
    if (authUid != targetUid) return null;

    final liveAcc = AccountManager().currentAccount;
    if (liveAcc != null &&
        (liveAcc.userId != targetUid || liveAcc.token.isEmpty)) {
      return null;
    }

    return token;
  }

  Future<void> init() async {
    if (_disposed) return;
    final accountManager = AccountManager();
    accountManager.removeListener(_onAccountManagerChanged);
    accountManager.addListener(_onAccountManagerChanged);

    final currentUid = accountManager.currentAccount?.userId;
    await switchUser(currentUid, force: true);
  }

  void _onAccountManagerChanged() {
    if (_disposed) return;
    final newUid = AccountManager().currentAccount?.userId;
    if (newUid != _currentUserId) {
      unawaited(switchUser(newUid));
    } else if (_accountUidAtSwitch != newUid) {
      _accountUidAtSwitch = newUid;
    }
  }

  /// Переключение на настройки конкретного пользователя
  Future<void> switchUser(String? userId, {bool force = false}) async {
    if (_disposed) return;
    if (!force && _currentUserId == userId) return;
    final epoch = ++_accountEpoch;
    _currentUserId = userId;
    _accountUidAtSwitch = AccountManager().currentAccount?.userId;
    _peerPresetCache.clear();

    // Reset in-memory state immediately so outgoing account styling never flashes
    // while loading the incoming account's preferences.
    _currentPreset = ProfileColorPresets.blue;
    _currentNameColorPreset = NameColorPresets.red;
    _currentStripStyle = ReplyStripStyle.solid;
    _ownCustomization = const PeerCustomization();

    final hasUser = userId != null && userId.isNotEmpty;
    final presetKey = hasUser ? _prefPresetKey(userId) : null;
    final nameColorKey = hasUser ? _prefNameColorKey(userId) : null;
    final stripStyleKey = hasUser ? _prefStripStyleKey(userId) : null;
    final customizationKey = hasUser ? _prefCustomizationKey(userId) : null;

    if (hasUser) {
      final prefs = await SharedPreferences.getInstance();
      if (!_isCurrentLocalOwner(epoch, userId)) return;

      // Проверяем скоупированный ключ, либо мигрируем со старого общего ключа
      String? savedId = prefs.getString(presetKey!);
      if (savedId == null && prefs.containsKey(_legacyPrefPresetKey)) {
        savedId = prefs.getString(_legacyPrefPresetKey);
        if (savedId != null) {
          await prefs.setString(presetKey, savedId);
          if (!_isCurrentLocalOwner(epoch, userId)) return;
        }
      }
      final nextPreset = (savedId != null && savedId.isNotEmpty)
          ? ProfileColorPresets.getById(savedId)
          : ProfileColorPresets.blue;

      String? savedNameColorId = prefs.getString(nameColorKey!);
      if (savedNameColorId == null && prefs.containsKey(_legacyPrefNameColorKey)) {
        savedNameColorId = prefs.getString(_legacyPrefNameColorKey);
        if (savedNameColorId != null) {
          await prefs.setString(nameColorKey, savedNameColorId);
          if (!_isCurrentLocalOwner(epoch, userId)) return;
        }
      }
      final nextNameColorPreset =
          (savedNameColorId != null && savedNameColorId.isNotEmpty)
              ? NameColorPresets.getById(savedNameColorId)
              : NameColorPresets.red;

      String? savedStyleName = prefs.getString(stripStyleKey!);
      if (savedStyleName == null && prefs.containsKey(_legacyPrefStripStyleKey)) {
        savedStyleName = prefs.getString(_legacyPrefStripStyleKey);
        if (savedStyleName != null) {
          await prefs.setString(stripStyleKey, savedStyleName);
          if (!_isCurrentLocalOwner(epoch, userId)) return;
        }
      }
      final nextStripStyle =
          (savedStyleName != null && savedStyleName.isNotEmpty)
              ? ReplyStripStyle.values.firstWhere(
                  (s) => s.name == savedStyleName,
                  orElse: () => ReplyStripStyle.solid,
                )
              : ReplyStripStyle.solid;

      final savedCustRaw = prefs.getString(customizationKey!);
      final nextCustomization =
          PeerCustomization.tryParseJsonString(savedCustRaw) ??
              PeerCustomization(
                nameColorPresetId: nextNameColorPreset.id,
                replyStripStyle: nextStripStyle.name,
                profileColorPresetId: nextPreset.id,
              );

      if (!_isCurrentLocalOwner(epoch, userId)) return;
      _currentPreset = nextPreset;
      _currentNameColorPreset = nextNameColorPreset;
      _currentStripStyle = nextStripStyle;
      _ownCustomization = nextCustomization;
      PeerCustomizationCache.instance.put(
        userId,
        _ownCustomization,
        notify: false,
      );
    }

    if (!_isCurrentLocalOwner(epoch, userId)) return;
    _notifySafely();

    // Фоновая синхронизация с сервера для активного пользователя и каталогов
    if (hasUser && _isCurrentSyncOwner(epoch, userId)) {
      unawaited(_fetchFromServer(userId, expectedEpoch: epoch));
      unawaited(PeerCustomizationCache.instance.refreshCatalogs());
    }
  }

  /// Принудительно обновить оформление текущего пользователя с сервера.
  Future<void> refresh() =>
      _fetchFromServer(_currentUserId, expectedEpoch: _accountEpoch);

  Future<void> _fetchFromServer(
    String? targetUserId, {
    int? expectedEpoch,
  }) async {
    final epoch = expectedEpoch ?? _accountEpoch;
    final userId = targetUserId ?? _currentUserId;
    if (userId == null || userId.isEmpty) return;
    if (!_isCurrentSyncOwner(epoch, userId)) return;

    try {
      final token = await _resolveOwnerToken(epoch, userId);
      if (token == null || token.isEmpty) return;
      if (!_isCurrentSyncOwner(epoch, userId)) return;

      final response = await http.get(
        Uri.parse('${AppConfig.baseUrl}/api/user/appearance'),
        headers: {
          'Authorization': 'Bearer $token',
          'Content-Type': 'application/json',
        },
      );
      if (!_isCurrentSyncOwner(epoch, userId)) return;

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data is Map &&
            data['success'] == true &&
            data['appearance'] is Map) {
          final app = Map<String, dynamic>.from(data['appearance'] as Map);
          await _applyAppearanceUpdateForOwner(
            app,
            targetUserId: userId,
            expectedEpoch: epoch,
            requireActiveOwner: true,
          );
        }
      }
    } catch (e) {
      debugPrint('[ProfileThemeProvider] Error fetching appearance: $e');
    }
  }

  /// Применить частичное или полное обновление appearance (из REST или WebSocket `user_appearance_updated`).
  Future<void> applyAppearanceUpdateMap(
    Map<String, dynamic> app, {
    String? targetUserId,
  }) async {
    await _applyAppearanceUpdateForOwner(
      app,
      targetUserId: targetUserId,
      expectedEpoch: _accountEpoch,
      requireActiveOwner: false,
    );
  }

  Future<void> _applyAppearanceUpdateForOwner(
    Map<String, dynamic> app, {
    String? targetUserId,
    required int expectedEpoch,
    required bool requireActiveOwner,
  }) async {
    if (_disposed) return;
    final userId = targetUserId ?? app['user_id']?.toString() ?? _currentUserId;
    if (userId == null || userId.isEmpty) return;

    final pcId = app['profile_color_preset_id']?.toString();
    final ncId = app['name_color_preset_id']?.toString();
    final rs = app['reply_strip_style']?.toString();

    if (requireActiveOwner && !_isCurrentSyncOwner(expectedEpoch, userId)) {
      return;
    }

    if (userId != _currentUserId) {
      if (requireActiveOwner) return;
      final activeUid = _currentUserId;
      if (!_isCurrentLocalOwner(expectedEpoch, activeUid)) return;

      final peerPresetKey = _prefPresetKey(userId);
      PeerCustomizationCache.instance.mergeFromJson(userId, app);
      if (pcId != null && pcId.isNotEmpty) {
        final preset = ProfileColorPresets.getById(pcId);
        _peerPresetCache[userId] = preset;
        ProfileInstantCache.instance.putUserColorPreset(userId, preset);
        final prefs = await SharedPreferences.getInstance();
        if (!_isCurrentLocalOwner(expectedEpoch, activeUid)) return;
        await prefs.setString(peerPresetKey, pcId);
      }
      return;
    }

    if (!_isCurrentLocalOwner(expectedEpoch, userId)) return;

    // Pre-capture user-scoped SharedPreferences keys synchronously before any await.
    final presetKey = _prefPresetKey(userId);
    final nameColorKey = _prefNameColorKey(userId);
    final stripStyleKey = _prefStripStyleKey(userId);
    final customizationKey = _prefCustomizationKey(userId);

    final prefs = await SharedPreferences.getInstance();
    if (!_isCurrentLocalOwner(expectedEpoch, userId)) return;
    if (requireActiveOwner && !_isCurrentSyncOwner(expectedEpoch, userId)) {
      return;
    }

    final nextPreset = (pcId != null && pcId.isNotEmpty)
        ? ProfileColorPresets.getById(pcId)
        : _currentPreset;
    final nextNameColorPreset = (ncId != null && ncId.isNotEmpty)
        ? NameColorPresets.getById(ncId)
        : _currentNameColorPreset;
    final nextStripStyle = (rs != null && rs.isNotEmpty)
        ? ReplyStripStyle.values.firstWhere(
            (s) => s.name == rs,
            orElse: () => ReplyStripStyle.solid,
          )
        : _currentStripStyle;
    final nextCustomization = _ownCustomization.mergeAppearanceMap(app);
    final serializedCustomization = nextCustomization.toJsonString();

    if (pcId != null && pcId.isNotEmpty) {
      await prefs.setString(presetKey, pcId);
      if (!_isCurrentLocalOwner(expectedEpoch, userId)) return;
      if (requireActiveOwner && !_isCurrentSyncOwner(expectedEpoch, userId)) {
        return;
      }
    }
    if (ncId != null && ncId.isNotEmpty) {
      await prefs.setString(nameColorKey, ncId);
      if (!_isCurrentLocalOwner(expectedEpoch, userId)) return;
      if (requireActiveOwner && !_isCurrentSyncOwner(expectedEpoch, userId)) {
        return;
      }
    }
    if (rs != null && rs.isNotEmpty) {
      await prefs.setString(stripStyleKey, rs);
      if (!_isCurrentLocalOwner(expectedEpoch, userId)) return;
      if (requireActiveOwner && !_isCurrentSyncOwner(expectedEpoch, userId)) {
        return;
      }
    }
    await prefs.setString(customizationKey, serializedCustomization);
    if (!_isCurrentLocalOwner(expectedEpoch, userId)) return;
    if (requireActiveOwner && !_isCurrentSyncOwner(expectedEpoch, userId)) {
      return;
    }

    _currentPreset = nextPreset;
    _currentNameColorPreset = nextNameColorPreset;
    _currentStripStyle = nextStripStyle;
    _ownCustomization = nextCustomization;
    PeerCustomizationCache.instance.put(userId, _ownCustomization);
    _notifySafely();
  }

  @visibleForTesting
  void seedOwnCustomizationForTest(
    PeerCustomization value, {
    String? userId,
  }) {
    if (userId != null) {
      _accountEpoch++;
      _currentUserId = userId;
      _accountUidAtSwitch = AccountManager().currentAccount?.userId;
    }
    _ownCustomization = value;
    final uid = _currentUserId;
    if (uid != null && uid.isNotEmpty) {
      PeerCustomizationCache.instance.put(uid, value);
    }
    _notifySafely();
  }

  AvatarDecorationPreset? _resolveDecorationById(String id) {
    for (final preset in PeerCustomizationCache.instance.decorationsCatalog) {
      if (preset.id == id) return preset;
    }
    for (final preset in AvatarDecorationPreset.builtInDefaults) {
      if (preset.id == id) return preset;
    }
    return null;
  }

  Future<bool> updateCustomization({
    String? avatarDecorationId,
    AvatarDecorationPreset? optimisticDecoration,
    bool clearAvatarDecoration = false,
    String? emojiStatusUnicode,
    int? emojiStatusStickerId,
    EmojiStatusData? optimisticEmojiStatus,
    String? emojiStatusNote,
    DateTime? emojiStatusUntil,
    bool clearEmojiStatus = false,
    bool clearEmojiStatusUntil = false,
    bool clearProfileBanner = false,
    ProfileBannerLayout? bannerLayout,
    String? badgeId,
    UserBadge? optimisticBadge,
    bool clearBadge = false,
    bool? badgeIsDisplayed,
    String? profileColorPresetId,
    String? nameColorPresetId,
    String? replyStripStyle,
    int? replyEmojiStickerId,
    ReplyEmojiData? optimisticReplyEmoji,
    bool clearReplyEmoji = false,
  }) async {
    final epoch = _accountEpoch;
    final ownerUid = _currentUserId;
    if (!_isCurrentLocalOwner(epoch, ownerUid)) return false;

    final capturedOwnerToken = _captureOwnerTokenSync(ownerUid);
    final hasOwner = ownerUid != null && ownerUid.isNotEmpty;
    final customizationKey = hasOwner ? _prefCustomizationKey(ownerUid) : null;

    final previous = _ownCustomization;

    final AvatarDecorationPreset? nextDecoration = clearAvatarDecoration
        ? null
        : (optimisticDecoration ??
            (avatarDecorationId != null
                ? _resolveDecorationById(avatarDecorationId)
                : previous.avatarDecoration));

    EmojiStatusData? nextStatus = previous.activeEmojiStatus;
    if (clearEmojiStatus) {
      nextStatus = null;
    } else if (optimisticEmojiStatus != null) {
      nextStatus = optimisticEmojiStatus.activeOrNull;
    } else if (emojiStatusUnicode != null) {
      nextStatus = EmojiStatusData(
        type: 'unicode',
        emoji: emojiStatusUnicode,
        note: emojiStatusNote ?? nextStatus?.note ?? '',
        expiresAt: clearEmojiStatusUntil
            ? null
            : (emojiStatusUntil ?? nextStatus?.expiresAt),
      ).activeOrNull;
    } else if (emojiStatusStickerId != null) {
      nextStatus = EmojiStatusData(
        type: 'sticker',
        stickerId: emojiStatusStickerId,
        stickerUrl: nextStatus?.stickerId == emojiStatusStickerId
            ? nextStatus?.stickerUrl
            : null,
        thumbnailUrl: nextStatus?.stickerId == emojiStatusStickerId
            ? nextStatus?.thumbnailUrl
            : null,
        stickerFormat: nextStatus?.stickerId == emojiStatusStickerId
            ? nextStatus?.stickerFormat
            : null,
        note: emojiStatusNote ?? nextStatus?.note ?? '',
        expiresAt: clearEmojiStatusUntil
            ? null
            : (emojiStatusUntil ?? nextStatus?.expiresAt),
      ).activeOrNull;
    } else if (nextStatus != null &&
        (emojiStatusNote != null ||
            emojiStatusUntil != null ||
            clearEmojiStatusUntil)) {
      nextStatus = EmojiStatusData(
        type: nextStatus.type,
        emoji: nextStatus.emoji,
        stickerId: nextStatus.stickerId,
        stickerUrl: nextStatus.stickerUrl,
        thumbnailUrl: nextStatus.thumbnailUrl,
        stickerFormat: nextStatus.stickerFormat,
        note: emojiStatusNote ?? nextStatus.note,
        expiresAt: clearEmojiStatusUntil
            ? null
            : (emojiStatusUntil ?? nextStatus.expiresAt),
      ).activeOrNull;
    }

    ReplyEmojiData? nextReplyEmoji = previous.replyEmoji;
    if (clearReplyEmoji) {
      nextReplyEmoji = null;
    } else if (optimisticReplyEmoji != null) {
      nextReplyEmoji = optimisticReplyEmoji;
    } else if (replyEmojiStickerId != null && replyEmojiStickerId > 0) {
      final cached = StickerService.instance.getStickerByIdSync(replyEmojiStickerId);
      nextReplyEmoji = cached != null
          ? ReplyEmojiData.fromStickerItem(cached)
          : ReplyEmojiData(
              stickerId: replyEmojiStickerId,
              stickerUrl: nextReplyEmoji?.stickerId == replyEmojiStickerId
                  ? nextReplyEmoji?.stickerUrl
                  : null,
              thumbnailUrl: nextReplyEmoji?.stickerId == replyEmojiStickerId
                  ? nextReplyEmoji?.thumbnailUrl
                  : null,
              stickerFormat: nextReplyEmoji?.stickerId == replyEmojiStickerId
                  ? (nextReplyEmoji?.stickerFormat ?? 'webp')
                  : 'webp',
            );
    }

    final UserBadge? nextBadge = clearBadge
        ? null
        : (optimisticBadge ??
            (badgeId != null
                ? PeerCustomizationCache.instance.findBadgeById(badgeId) ?? previous.badge
                : previous.badge));

    final next = PeerCustomization(
      nameColorPresetId: nameColorPresetId ?? previous.nameColorPresetId,
      replyStripStyle: replyStripStyle ?? previous.replyStripStyle,
      profileColorPresetId:
          profileColorPresetId ?? previous.profileColorPresetId,
      avatarDecoration: nextDecoration,
      emojiStatus: nextStatus,
      badge: nextBadge,
      badgeIsDisplayed: badgeIsDisplayed ?? previous.badgeIsDisplayed,
      profileBannerUrl: clearProfileBanner ? null : previous.profileBannerUrl,
      bannerLayout: clearProfileBanner
          ? const ProfileBannerLayout()
          : (bannerLayout ?? previous.bannerLayout),
      replyEmoji: nextReplyEmoji,
    );

    _ownCustomization = next;
    if (hasOwner) {
      PeerCustomizationCache.instance.put(ownerUid, next);
    }
    _notifySafely();

    Future<bool> persistLocal(PeerCustomization value) async {
      if (customizationKey == null) return true;
      if (!_isCurrentLocalOwner(epoch, ownerUid)) return false;
      final encoded = value.toJsonString();
      final prefs = await SharedPreferences.getInstance();
      if (!_isCurrentLocalOwner(epoch, ownerUid)) return false;
      await prefs.setString(customizationKey, encoded);
      return _isCurrentLocalOwner(epoch, ownerUid);
    }

    try {
      final persisted = await persistLocal(next);
      if (!persisted || !_isCurrentLocalOwner(epoch, ownerUid)) return false;
      if (!hasOwner) return true;

      if (!_isCurrentSyncOwner(epoch, ownerUid)) return false;
      String? token;
      if (capturedOwnerToken != null && capturedOwnerToken.isNotEmpty) {
        final currentAcc = AccountManager().currentAccount;
        if (currentAcc == null ||
            currentAcc.userId != ownerUid ||
            currentAcc.token.isEmpty) {
          return false;
        }
        token = currentAcc.token;
      } else {
        token = await _resolveOwnerToken(epoch, ownerUid);
      }
      if (!_isCurrentSyncOwner(epoch, ownerUid)) return false;
      if (token == null || token.isEmpty) {
        return AccountManager().currentAccount == null;
      }

      final liveAcc = AccountManager().currentAccount;
      if (liveAcc != null && liveAcc.userId != ownerUid) return false;

      final body = <String, dynamic>{};
      if (clearAvatarDecoration) {
        body['clear_avatar_decoration'] = true;
      } else if (avatarDecorationId != null) {
        body['avatar_decoration_id'] = avatarDecorationId;
      }

      if (clearEmojiStatus) {
        body['clear_emoji_status'] = true;
      } else {
        if (emojiStatusUnicode != null) body['emoji_status_unicode'] = emojiStatusUnicode;
        if (emojiStatusStickerId != null) body['emoji_status_sticker_id'] = emojiStatusStickerId;
        if (emojiStatusNote != null) body['emoji_status_note'] = emojiStatusNote;
        if (clearEmojiStatusUntil) {
          body['clear_emoji_status_until'] = true;
        } else if (emojiStatusUntil != null) {
          body['emoji_status_until'] = emojiStatusUntil.toUtc().toIso8601String();
        }
      }

      if (clearProfileBanner) {
        body['clear_profile_banner'] = true;
      } else if (bannerLayout != null) {
        body.addAll(bannerLayout.toAppearanceFields());
      }
      if (clearBadge) {
        body['clear_badge'] = true;
      } else if (badgeId != null) {
        body['badge_id'] = badgeId;
      }
      if (badgeIsDisplayed != null) body['badge_is_displayed'] = badgeIsDisplayed;
      if (profileColorPresetId != null) body['profile_color_preset_id'] = profileColorPresetId;
      if (nameColorPresetId != null) body['name_color_preset_id'] = nameColorPresetId;
      if (replyStripStyle != null) body['reply_strip_style'] = replyStripStyle;
      if (clearReplyEmoji) {
        body['clear_reply_emoji'] = true;
      } else if (replyEmojiStickerId != null && replyEmojiStickerId > 0) {
        body['reply_emoji_sticker_id'] = replyEmojiStickerId;
      } else if (optimisticReplyEmoji != null && optimisticReplyEmoji.stickerId > 0) {
        body['reply_emoji_sticker_id'] = optimisticReplyEmoji.stickerId;
      }

      final response = await http.put(
        Uri.parse('${AppConfig.baseUrl}/api/user/appearance'),
        headers: {
          'Authorization': 'Bearer $token',
          'Content-Type': 'application/json',
        },
        body: jsonEncode(body),
      );
      if (!_isCurrentSyncOwner(epoch, ownerUid)) return false;

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data is Map && data['appearance'] is Map) {
          await _applyAppearanceUpdateForOwner(
            Map<String, dynamic>.from(data['appearance'] as Map),
            targetUserId: ownerUid,
            expectedEpoch: epoch,
            requireActiveOwner: true,
          );
        }
        return _isCurrentSyncOwner(epoch, ownerUid);
      }
      debugPrint('[ProfileThemeProvider] updateCustomization HTTP ${response.statusCode}: ${response.body}');
      if (_isCurrentLocalOwner(epoch, ownerUid) &&
          identical(_ownCustomization, next)) {
        _ownCustomization = previous;
        PeerCustomizationCache.instance.put(ownerUid, previous);
        await persistLocal(previous);
        if (_isCurrentLocalOwner(epoch, ownerUid)) {
          _notifySafely();
        }
      }
      return false;
    } catch (e) {
      debugPrint('[ProfileThemeProvider] updateCustomization failed: $e');
      if (_isCurrentLocalOwner(epoch, ownerUid) &&
          identical(_ownCustomization, next)) {
        _ownCustomization = previous;
        if (hasOwner) {
          PeerCustomizationCache.instance.put(ownerUid, previous);
        }
        await persistLocal(previous);
        if (_isCurrentLocalOwner(epoch, ownerUid)) {
          _notifySafely();
        }
      }
      return false;
    }
  }

  /// Загружает баннер профиля (`POST /api/user/banner`) из файла или байтов.
  Future<String?> uploadBanner({
    String? filePath,
    Uint8List? bytes,
    String fileName = 'banner.jpg',
    ProfileBannerLayout? layout,
  }) async {
    final epoch = _accountEpoch;
    final ownerUid = _currentUserId;
    if (!_isCurrentSyncOwner(epoch, ownerUid)) return null;
    if (ownerUid == null || ownerUid.isEmpty) return null;
    final capturedOwnerToken = _captureOwnerTokenSync(ownerUid);

    try {
      String? token;
      if (capturedOwnerToken != null && capturedOwnerToken.isNotEmpty) {
        final currentAcc = AccountManager().currentAccount;
        if (currentAcc == null ||
            currentAcc.userId != ownerUid ||
            currentAcc.token.isEmpty) {
          return null;
        }
        token = currentAcc.token;
      } else {
        token = await _resolveOwnerToken(epoch, ownerUid);
      }
      if (token == null || token.isEmpty) return null;
      if (!_isCurrentSyncOwner(epoch, ownerUid)) return null;

      final request = http.MultipartRequest(
        'POST',
        Uri.parse('${AppConfig.baseUrl}/api/user/banner'),
      );
      request.headers['Authorization'] = 'Bearer $token';

      if (layout != null) {
        request.fields['scale'] = layout.scale.toStringAsFixed(3);
        request.fields['pos_x'] = layout.posX.toStringAsFixed(3);
        request.fields['pos_y'] = layout.posY.toStringAsFixed(3);
        request.fields['dim'] = layout.dim.toStringAsFixed(3);
        request.fields['blur'] = layout.blur.toStringAsFixed(2);
        request.fields['height'] = layout.heightMode.wireValue;
      }

      if (bytes != null) {
        request.files.add(http.MultipartFile.fromBytes('file', bytes, filename: fileName));
      } else if (filePath != null && filePath.isNotEmpty) {
        request.files.add(await http.MultipartFile.fromPath('file', filePath));
        if (!_isCurrentSyncOwner(epoch, ownerUid)) return null;
      } else {
        return null;
      }

      final streamed = await request.send();
      if (!_isCurrentSyncOwner(epoch, ownerUid)) return null;
      final bodyStr = await streamed.stream.bytesToString();
      if (!_isCurrentSyncOwner(epoch, ownerUid)) return null;

      if (streamed.statusCode == 200) {
        final decoded = jsonDecode(bodyStr);
        if (decoded is Map) {
          if (decoded['appearance'] is Map) {
            await _applyAppearanceUpdateForOwner(
              Map<String, dynamic>.from(decoded['appearance'] as Map),
              targetUserId: ownerUid,
              expectedEpoch: epoch,
              requireActiveOwner: true,
            );
          }
          if (!_isCurrentSyncOwner(epoch, ownerUid)) return null;
          return decoded['profile_banner_url']?.toString();
        }
      }
      debugPrint('[ProfileThemeProvider] uploadBanner failed HTTP ${streamed.statusCode}: $bodyStr');
      return null;
    } catch (e) {
      debugPrint('[ProfileThemeProvider] uploadBanner error: $e');
      return null;
    }
  }

  /// Удаляет баннер профиля (`DELETE /api/user/banner`).
  Future<bool> deleteBanner() async {
    final epoch = _accountEpoch;
    final ownerUid = _currentUserId;
    if (!_isCurrentSyncOwner(epoch, ownerUid)) return false;
    if (ownerUid == null || ownerUid.isEmpty) return false;
    final capturedOwnerToken = _captureOwnerTokenSync(ownerUid);

    try {
      String? token;
      if (capturedOwnerToken != null && capturedOwnerToken.isNotEmpty) {
        final currentAcc = AccountManager().currentAccount;
        if (currentAcc == null ||
            currentAcc.userId != ownerUid ||
            currentAcc.token.isEmpty) {
          return false;
        }
        token = currentAcc.token;
      } else {
        token = await _resolveOwnerToken(epoch, ownerUid);
      }
      if (token == null || token.isEmpty) return false;
      if (!_isCurrentSyncOwner(epoch, ownerUid)) return false;

      final response = await http.delete(
        Uri.parse('${AppConfig.baseUrl}/api/user/banner'),
        headers: {'Authorization': 'Bearer $token'},
      );
      if (!_isCurrentSyncOwner(epoch, ownerUid)) return false;

      if (response.statusCode == 200) {
        await _applyAppearanceUpdateForOwner(
          {'profile_banner_url': null},
          targetUserId: ownerUid,
          expectedEpoch: epoch,
          requireActiveOwner: true,
        );
        return _isCurrentSyncOwner(epoch, ownerUid);
      }
      return false;
    } catch (e) {
      debugPrint('[ProfileThemeProvider] deleteBanner error: $e');
      return false;
    }
  }

  Future<void> _syncWithBackend({
    required int expectedEpoch,
    required String ownerUid,
    String? capturedOwnerToken,
    String? profileColorPresetId,
    String? nameColorPresetId,
    String? replyStripStyle,
    String? bubbleStyle,
  }) async {
    if (!_isCurrentSyncOwner(expectedEpoch, ownerUid)) return;
    try {
      String? token;
      if (capturedOwnerToken != null && capturedOwnerToken.isNotEmpty) {
        final currentAcc = AccountManager().currentAccount;
        if (currentAcc == null ||
            currentAcc.userId != ownerUid ||
            currentAcc.token.isEmpty) {
          return;
        }
        token = currentAcc.token;
      } else {
        token = await _resolveOwnerToken(expectedEpoch, ownerUid);
      }
      if (token == null || token.isEmpty) return;
      if (!_isCurrentSyncOwner(expectedEpoch, ownerUid)) return;

      final liveAcc = AccountManager().currentAccount;
      if (liveAcc != null && liveAcc.userId != ownerUid) return;

      final body = <String, dynamic>{};
      if (profileColorPresetId != null) body['profile_color_preset_id'] = profileColorPresetId;
      if (nameColorPresetId != null) body['name_color_preset_id'] = nameColorPresetId;
      if (replyStripStyle != null) body['reply_strip_style'] = replyStripStyle;
      if (bubbleStyle != null) body['bubble_style'] = bubbleStyle;

      final response = await http.put(
        Uri.parse('${AppConfig.baseUrl}/api/user/appearance'),
        headers: {
          'Authorization': 'Bearer $token',
          'Content-Type': 'application/json',
        },
        body: jsonEncode(body),
      );
      debugPrint('[ProfileThemeProvider] Sync appearance status: ${response.statusCode}');
    } catch (e) {
      debugPrint('[ProfileThemeProvider] Failed to sync appearance: $e');
    }
  }

  Future<void> setPreset(ProfileColorPreset? preset) async {
    final epoch = _accountEpoch;
    final ownerUid = _currentUserId;
    if (!_isCurrentLocalOwner(epoch, ownerUid)) return;
    if (_currentPreset?.id == preset?.id) return;

    final hasOwner = ownerUid != null && ownerUid.isNotEmpty;
    final ownerToken = _captureOwnerTokenSync(ownerUid);
    final presetKey = hasOwner ? _prefPresetKey(ownerUid) : null;

    final prefs = await SharedPreferences.getInstance();
    if (!_isCurrentLocalOwner(epoch, ownerUid)) return;

    if (presetKey != null) {
      if (preset != null) {
        await prefs.setString(presetKey, preset.id);
      } else {
        await prefs.remove(presetKey);
      }
      if (!_isCurrentLocalOwner(epoch, ownerUid)) return;
    }

    _currentPreset = preset;
    _notifySafely();

    if (hasOwner && _isCurrentSyncOwner(epoch, ownerUid)) {
      unawaited(
        _syncWithBackend(
          expectedEpoch: epoch,
          ownerUid: ownerUid,
          capturedOwnerToken: ownerToken,
          profileColorPresetId: preset?.id ?? 'blue',
        ),
      );
    }
  }

  Future<void> setNameColorAndStyle(NameColorPreset preset, ReplyStripStyle style) async {
    final epoch = _accountEpoch;
    final ownerUid = _currentUserId;
    if (!_isCurrentLocalOwner(epoch, ownerUid)) return;

    final hasOwner = ownerUid != null && ownerUid.isNotEmpty;
    final ownerToken = _captureOwnerTokenSync(ownerUid);
    final nameColorKey = hasOwner ? _prefNameColorKey(ownerUid) : null;
    final stripStyleKey = hasOwner ? _prefStripStyleKey(ownerUid) : null;

    final prefs = await SharedPreferences.getInstance();
    if (!_isCurrentLocalOwner(epoch, ownerUid)) return;

    if (hasOwner) {
      await prefs.setString(nameColorKey!, preset.id);
      if (!_isCurrentLocalOwner(epoch, ownerUid)) return;
      await prefs.setString(stripStyleKey!, style.name);
      if (!_isCurrentLocalOwner(epoch, ownerUid)) return;
    }

    _currentNameColorPreset = preset;
    _currentStripStyle = style;
    _notifySafely();

    if (hasOwner && _isCurrentSyncOwner(epoch, ownerUid)) {
      unawaited(
        _syncWithBackend(
          expectedEpoch: epoch,
          ownerUid: ownerUid,
          capturedOwnerToken: ownerToken,
          nameColorPresetId: preset.id,
          replyStripStyle: style.name,
        ),
      );
    }
  }

  final Map<String, ProfileColorPreset> _peerPresetCache = {};

  /// Получить закэшированный пресет оформления чужого пользователя синхронно (Frame 0)
  ProfileColorPreset? getCachedUserPreset(String userId) {
    if (userId.isEmpty) return null;
    if (userId == _currentUserId) return _currentPreset;
    return _peerPresetCache[userId] ??
        ProfileInstantCache.instance.getUserColorPresetSync(userId);
  }

  /// Загрузить пресет оформления конкретного пользователя с кэшированием в SharedPreferences и памяти
  Future<ProfileColorPreset?> fetchUserPreset(String userId) async {
    if (_disposed || userId.isEmpty) return null;
    if (userId == _currentUserId) return _currentPreset;

    final epoch = _accountEpoch;
    final viewerUid = _currentUserId;
    if (!_isCurrentLocalOwner(epoch, viewerUid)) return null;
    final peerPresetKey = _prefPresetKey(userId);

    try {
      final prefs = await SharedPreferences.getInstance();
      if (!_isCurrentLocalOwner(epoch, viewerUid)) return null;

      final cachedId = prefs.getString(peerPresetKey);
      if (cachedId != null && cachedId.isNotEmpty) {
        final preset = ProfileColorPresets.getById(cachedId);
        _peerPresetCache[userId] = preset;
        ProfileInstantCache.instance.putUserColorPreset(userId, preset);
      }

      if (!_isCurrentSyncOwner(epoch, viewerUid)) {
        return _peerPresetCache[userId] ??
            ProfileInstantCache.instance.getUserColorPresetSync(userId);
      }
      final token = await _resolveOwnerToken(epoch, viewerUid);
      if (token != null &&
          token.isNotEmpty &&
          _isCurrentSyncOwner(epoch, viewerUid)) {
        final response = await http.get(
          Uri.parse('${AppConfig.baseUrl}/api/user/appearance/$userId'),
          headers: {
            'Authorization': 'Bearer $token',
            'Content-Type': 'application/json',
          },
        );
        if (!_isCurrentSyncOwner(epoch, viewerUid)) return null;
        if (response.statusCode == 200) {
          final data = jsonDecode(response.body);
          if (data is Map &&
              data['success'] == true &&
              data['appearance'] is Map) {
            final app = Map<String, dynamic>.from(data['appearance'] as Map);
            PeerCustomizationCache.instance.mergeFromJson(userId, app);
            final pcId = app['profile_color_preset_id']?.toString();
            if (pcId != null && pcId.isNotEmpty) {
              await prefs.setString(peerPresetKey, pcId);
              if (!_isCurrentSyncOwner(epoch, viewerUid)) return null;
              final preset = ProfileColorPresets.getById(pcId);
              _peerPresetCache[userId] = preset;
              ProfileInstantCache.instance.putUserColorPreset(userId, preset);
              return preset;
            }
          }
        }
      }
    } catch (e) {
      debugPrint('[ProfileThemeProvider] Error fetching peer preset for $userId: $e');
    }
    return _peerPresetCache[userId] ??
        ProfileInstantCache.instance.getUserColorPresetSync(userId);
  }

  Future<bool> setReplyBackgroundEmoji(StickerItem? sticker) {
    if (sticker == null) {
      return updateCustomization(clearReplyEmoji: true);
    }
    return updateCustomization(
      replyEmojiStickerId: sticker.id,
      optimisticReplyEmoji: ReplyEmojiData.fromStickerItem(sticker),
    );
  }

  Future<void> resetToDefault() async {
    final epoch = _accountEpoch;
    final ownerUid = _currentUserId;
    if (!_isCurrentLocalOwner(epoch, ownerUid)) return;
    await setPreset(ProfileColorPresets.blue);
    if (!_isCurrentLocalOwner(epoch, ownerUid)) return;
    await setNameColorAndStyle(NameColorPresets.red, ReplyStripStyle.solid);
    if (!_isCurrentLocalOwner(epoch, ownerUid)) return;
    if (_ownCustomization.replyEmoji != null) {
      await updateCustomization(clearReplyEmoji: true);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _accountEpoch++;
    AccountManager().removeListener(_onAccountManagerChanged);
    super.dispose();
  }
}
