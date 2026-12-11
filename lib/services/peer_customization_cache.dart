import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../config/app_config.dart';
import '../l10n/app_localizations.dart';
import '../models/profile_customization.dart';
import 'auth_service.dart';
import 'database/app_database.dart';

/// Singleton synchronous cache + SharedPreferences LRU store (max 500 peers)
/// for peer avatar decorations, emoji statuses, badges, and customization catalogs.
class PeerCustomizationCache extends ChangeNotifier {
  static final PeerCustomizationCache instance = PeerCustomizationCache._internal();
  factory PeerCustomizationCache() => instance;
  PeerCustomizationCache._internal();

  static const int maxEntries = 500;
  static const String _legacyPrefsKey = 'peer_customizations_lru_v1';
  static String _prefsKeyFor(String uid) => 'peer_customizations_lru_v2_$uid';

  final Map<String, PeerCustomization> _peers = <String, PeerCustomization>{};
  List<AvatarDecorationPreset> _decorations = AvatarDecorationPreset.builtInDefaults;
  List<UserBadge> _badgesCatalog = UserBadge.builtInDefaults;

  bool _initialized = false;
  bool _catalogsFetched = false;
  Timer? _persistDebounce;
  String? _activeUserId;
  int _accountEpoch = 0;

  List<AvatarDecorationPreset> get decorationsCatalog => List.unmodifiable(_decorations);
  List<UserBadge> get badgesCatalog => List.unmodifiable(_badgesCatalog);

  String _resolveUserId([String? explicit]) {
    if (explicit != null && explicit.isNotEmpty) return explicit;
    final dbUid = AppDatabase.activeUserId;
    if (dbUid.isNotEmpty && dbUid != 'default') return dbUid;
    return _activeUserId ?? 'default';
  }

  Future<void> init({String? userId}) async {
    final uid = _resolveUserId(userId);
    if (_initialized && _activeUserId == uid) return;
    if (_activeUserId != null && _activeUserId != uid) {
      _accountEpoch++;
      _persistDebounce?.cancel();
      _peers.clear();
    }
    _initialized = true;
    _activeUserId = uid;
    final epoch = _accountEpoch;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (epoch != _accountEpoch ||
          _activeUserId != uid ||
          _resolveUserId() != uid) {
        return;
      }
      final raw = prefs.getString(_prefsKeyFor(uid));
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          final liveKeys = _peers.keys.toList();
          decoded.forEach((key, value) {
            if (key != null && value is Map) {
              final peerId = key.toString();
              if (peerId.isEmpty ||
                  _peers.containsKey(peerId) ||
                  _peers.length >= maxEntries) {
                return;
              }
              _peers[peerId] = PeerCustomization.fromJson(
                Map<String, dynamic>.from(value),
              );
            }
          });
          for (final liveId in liveKeys) {
            final liveVal = _peers.remove(liveId);
            if (liveVal != null) {
              _peers[liveId] = liveVal;
            }
          }
        }
      }
      notifyListeners();
    } catch (e) {
      debugPrint('[PeerCustomizationCache] Failed to load cache: $e');
    }
  }

  void clearMemory() {
    _accountEpoch++;
    _persistDebounce?.cancel();
    _peers.clear();
    _initialized = false;
    _activeUserId = null;
    notifyListeners();
  }

  Future<void> clearUserDisk(String userId) async {
    if (userId.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_prefsKeyFor(userId));
      await prefs.remove(_legacyPrefsKey);
    } catch (_) {}
  }

  void _putInternal(String userId, PeerCustomization value) {
    if (userId.isEmpty) return;
    _peers.remove(userId);
    _peers[userId] = value;
    while (_peers.length > maxEntries) {
      _peers.remove(_peers.keys.first);
    }
  }

  /// Synchronously retrieves cached peer customization (or `null`), filtering expired emoji status.
  PeerCustomization? getSync(String? userId) {
    if (userId == null || userId.isEmpty) return null;
    final entry = _peers[userId];
    if (entry == null) return null;
    // Touch LRU entry cleanly
    _peers.remove(userId);
    _peers[userId] = entry;
    if (entry.emojiStatus != null && entry.emojiStatus!.isExpired) {
      final cleaned = PeerCustomization(
        nameColorPresetId: entry.nameColorPresetId,
        replyStripStyle: entry.replyStripStyle,
        profileColorPresetId: entry.profileColorPresetId,
        avatarDecoration: entry.avatarDecoration,
        emojiStatus: null,
        badge: entry.badge,
        badgeIsDisplayed: entry.badgeIsDisplayed,
        profileBannerUrl: entry.profileBannerUrl,
        bannerLayout: entry.bannerLayout,
        replyEmoji: entry.replyEmoji,
      );
      _peers[userId] = cleaned;
      return cleaned;
    }
    return entry;
  }

  void put(String userId, PeerCustomization value, {bool notify = true}) {
    if (userId.isEmpty) return;
    _putInternal(userId, value);
    _schedulePersist();
    if (notify) {
      notifyListeners();
    }
  }

  void mergeFromJson(String userId, Map<String, dynamic> map, {bool notify = true}) {
    if (userId.isEmpty) return;
    final existing = _peers[userId];
    final next = existing != null
        ? existing.mergeAppearanceMap(map)
        : PeerCustomization.fromJson(map);
    put(userId, next, notify: notify);
  }

  void putFromJsonString(String? userId, String? rawJson, {bool notify = false}) {
    if (userId == null || userId.isEmpty || rawJson == null || rawJson.isEmpty) return;
    final parsed = PeerCustomization.tryParseJsonString(rawJson);
    if (parsed != null) {
      put(userId, parsed, notify: notify);
    }
  }

  AvatarDecorationPreset? findDecorationById(String? id) {
    if (id == null || id.isEmpty) return null;
    for (final d in _decorations) {
      if (d.id == id) return d;
    }
    return null;
  }

  UserBadge? findBadgeById(String? id) {
    if (id == null || id.isEmpty) return null;
    for (final b in _badgesCatalog) {
      if (b.id == id) return b;
    }
    return null;
  }

  void _schedulePersist() {
    _persistDebounce?.cancel();
    final epoch = _accountEpoch;
    final uid = _resolveUserId();
    _persistDebounce = Timer(const Duration(milliseconds: 500), () {
      _persistNow(expectedEpoch: epoch, expectedUserId: uid);
    });
  }

  Future<void> _persistNow({int? expectedEpoch, String? expectedUserId}) async {
    final uid = expectedUserId ?? _resolveUserId();
    if (expectedEpoch != null && expectedEpoch != _accountEpoch) return;
    if (_resolveUserId() != uid) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (expectedEpoch != null && expectedEpoch != _accountEpoch) return;
      if (_resolveUserId() != uid) return;
      final serialized = <String, dynamic>{};
      _peers.forEach((peerUid, cust) {
        serialized[peerUid] = cust.toJson();
      });
      await prefs.setString(_prefsKeyFor(uid), jsonEncode(serialized));
    } catch (e) {
      debugPrint('[PeerCustomizationCache] Failed to persist LRU: $e');
    }
  }

  /// Refreshes `/api/decorations` and `/api/badges/catalog` from the server.
  Future<void> refreshCatalogs({
    String? token,
    bool force = false,
    String? localeOverride,
  }) async {
    if (_catalogsFetched && !force) return;
    try {
      final authToken = token ?? await AuthService.getToken();
      if (authToken == null || authToken.isEmpty) return;
      final localeCode = (localeOverride != null && localeOverride.trim().isNotEmpty)
          ? localeOverride.trim()
          : (AppLocalizations.current?.locale.languageCode ?? 'ru');
      final headers = {
        'Authorization': 'Bearer $authToken',
        'Content-Type': 'application/json',
        'X-App-Locale': localeCode.isNotEmpty ? localeCode : 'ru',
      };

      final responses = await Future.wait([
        http.get(Uri.parse('${AppConfig.baseUrl}/api/decorations'), headers: headers),
        http.get(Uri.parse('${AppConfig.baseUrl}/api/badges/catalog'), headers: headers),
      ]);

      bool updated = false;
      if (responses[0].statusCode == 200) {
        final decBody = jsonDecode(responses[0].body);
        if (decBody is Map && decBody['decorations'] is List) {
          final loaded = (decBody['decorations'] as List)
              .whereType<Map>()
              .map((m) => AvatarDecorationPreset.fromJson(Map<String, dynamic>.from(m)))
              .where((d) => d.id.isNotEmpty)
              .toList();
          if (loaded.isNotEmpty) {
            _decorations = loaded;
            updated = true;
          }
        }
      }
      if (responses[1].statusCode == 200) {
        final badgeBody = jsonDecode(responses[1].body);
        if (badgeBody is Map && badgeBody['badges'] is List) {
          final loaded = (badgeBody['badges'] as List)
              .whereType<Map>()
              .map((m) => UserBadge.fromJson(Map<String, dynamic>.from(m)))
              .where((b) => b.id.isNotEmpty)
              .toList();
          if (loaded.isNotEmpty) {
            _badgesCatalog = loaded;
            updated = true;
          }
        }
      }
      _catalogsFetched = true;
      if (updated) {
        notifyListeners();
      }
    } catch (e) {
      debugPrint('[PeerCustomizationCache] refreshCatalogs error: $e');
    }
  }

  @visibleForTesting
  void setCatalogsForTesting({
    List<AvatarDecorationPreset>? decorations,
    List<UserBadge>? badges,
  }) {
    if (decorations != null) {
      _decorations = List<AvatarDecorationPreset>.from(decorations);
    }
    if (badges != null) {
      _badgesCatalog = List<UserBadge>.from(badges);
    }
    notifyListeners();
  }

  @visibleForTesting
  void clearForTesting() {
    _persistDebounce?.cancel();
    _peers.clear();
    _decorations = AvatarDecorationPreset.builtInDefaults;
    _badgesCatalog = UserBadge.builtInDefaults;
    _catalogsFetched = false;
  }
}
