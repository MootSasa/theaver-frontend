import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/widgets.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/app_config.dart';
import '../utils/date_time_utils.dart';
import '../utils/image_utils.dart';
import '../widgets/profile/profile_content_tabs.dart';
import 'account_manager.dart';
import 'auth_service.dart';
import 'avatar_color_extractor.dart';
import 'avatar_sync_service.dart';
import 'contacts_service.dart';
import 'database/app_database.dart';
import 'notification_settings_provider.dart';
import 'presence_store.dart';
import 'profile_theme_provider.dart';

/// Синхронный снимок данных профиля пользователя (своего или собеседника) для мгновенного открытия без lazy-загрузки.
class CachedUserProfileSnapshot {
  final String userId;
  final String name;
  final String surname;
  final String username;
  final String email;
  final String phone;
  final String? bio;
  final DateTime? birthday;
  final String? avatarUrl;
  final List<String> avatarUrls;
  final List<int> avatarIds;
  final bool isOnline;
  final DateTime? lastSeen;
  final String? lastSeenStatus;
  final String? musicTitle;
  final String? musicAuthor;
  final bool isMuted;
  final bool isBlocked;
  final String? resolvedChatId;
  final String? colorPresetId;

  const CachedUserProfileSnapshot({
    required this.userId,
    this.name = '',
    this.surname = '',
    this.username = '',
    this.email = '',
    this.phone = '',
    this.bio,
    this.birthday,
    this.avatarUrl,
    this.avatarUrls = const [],
    this.avatarIds = const [],
    this.isOnline = false,
    this.lastSeen,
    this.lastSeenStatus,
    this.musicTitle,
    this.musicAuthor,
    this.isMuted = false,
    this.isBlocked = false,
    this.resolvedChatId,
    this.colorPresetId,
  });

  CachedUserProfileSnapshot copyWith({
    String? name,
    String? surname,
    String? username,
    String? email,
    String? phone,
    String? bio,
    DateTime? birthday,
    String? avatarUrl,
    bool clearAvatarUrl = false,
    List<String>? avatarUrls,
    List<int>? avatarIds,
    bool? isOnline,
    DateTime? lastSeen,
    bool clearLastSeen = false,
    String? lastSeenStatus,
    String? musicTitle,
    String? musicAuthor,
    bool? isMuted,
    bool? isBlocked,
    String? resolvedChatId,
    String? colorPresetId,
  }) {
    return CachedUserProfileSnapshot(
      userId: userId,
      name: name ?? this.name,
      surname: surname ?? this.surname,
      username: username ?? this.username,
      email: email ?? this.email,
      phone: phone ?? this.phone,
      bio: bio ?? this.bio,
      birthday: birthday ?? this.birthday,
      avatarUrl: clearAvatarUrl ? null : (avatarUrl ?? this.avatarUrl),
      avatarUrls: avatarUrls ?? this.avatarUrls,
      avatarIds: avatarIds ?? this.avatarIds,
      isOnline: isOnline ?? this.isOnline,
      lastSeen: clearLastSeen ? null : (lastSeen ?? this.lastSeen),
      lastSeenStatus: lastSeenStatus ?? this.lastSeenStatus,
      musicTitle: musicTitle ?? this.musicTitle,
      musicAuthor: musicAuthor ?? this.musicAuthor,
      isMuted: isMuted ?? this.isMuted,
      isBlocked: isBlocked ?? this.isBlocked,
      resolvedChatId: resolvedChatId ?? this.resolvedChatId,
      colorPresetId: colorPresetId ?? this.colorPresetId,
    );
  }

  Map<String, dynamic> toJson() => {
        'userId': userId,
        'name': name,
        'surname': surname,
        'username': username,
        'email': email,
        'phone': phone,
        'bio': bio,
        'birthday': birthday?.toIso8601String(),
        'avatarUrl': avatarUrl,
        'avatarUrls': avatarUrls,
        'avatarIds': avatarIds,
        'isOnline': isOnline,
        'lastSeen': lastSeen?.toUtc().toIso8601String(),
        'lastSeenStatus': lastSeenStatus,
        'musicTitle': musicTitle,
        'musicAuthor': musicAuthor,
        'isMuted': isMuted,
        'isBlocked': isBlocked,
        'resolvedChatId': resolvedChatId,
        'colorPresetId': colorPresetId,
      };

  factory CachedUserProfileSnapshot.fromJson(Map<String, dynamic> json) {
    final rawAvatar = json['avatarUrl']?.toString();
    return CachedUserProfileSnapshot(
      userId: (json['userId'] ?? '').toString(),
      name: (json['name'] ?? '').toString(),
      surname: (json['surname'] ?? '').toString(),
      username: (json['username'] ?? '').toString(),
      email: (json['email'] ?? '').toString(),
      phone: (json['phone'] ?? '').toString(),
      bio: json['bio']?.toString(),
      birthday: json['birthday'] != null
          ? DateTime.tryParse(json['birthday'].toString())
          : null,
      avatarUrl: rawAvatar != null && rawAvatar.isNotEmpty
          ? (getValidAvatarUrl(rawAvatar) ?? rawAvatar)
          : rawAvatar,
      avatarUrls: (json['avatarUrls'] as List?)
              ?.map((e) => e.toString())
              .where((s) => s.isNotEmpty)
              .map((s) => getValidAvatarUrl(s) ?? s)
              .toList() ??
          const [],
      avatarIds: (json['avatarIds'] as List?)
              ?.map((e) => e is int ? e : (e as num).toInt())
              .toList() ??
          const [],
      isOnline: json['isOnline'] == true,
      lastSeen: json['lastSeen'] != null
          ? DateTimeUtils.parseUtcDateTime(json['lastSeen'])
          : null,
      lastSeenStatus: json['lastSeenStatus']?.toString(),
      musicTitle: json['musicTitle']?.toString(),
      musicAuthor: json['musicAuthor']?.toString(),
      isMuted: json['isMuted'] == true,
      isBlocked: json['isBlocked'] == true,
      resolvedChatId: json['resolvedChatId']?.toString(),
      colorPresetId: json['colorPresetId']?.toString(),
    );
  }
}

/// Синхронный снимок данных профиля группы или канала.
class CachedGroupProfileSnapshot {
  final String chatId;
  final String name;
  final String description;
  final String inviteLink;
  final bool isPublic;
  final bool historyForNew;
  final int slowModeInterval;
  final int memberCount;
  final String myRole;
  final String? avatarUrl;
  final List<ProfileMemberItem> members;
  final bool isMuted;

  const CachedGroupProfileSnapshot({
    required this.chatId,
    this.name = '',
    this.description = '',
    this.inviteLink = '',
    this.isPublic = false,
    this.historyForNew = true,
    this.slowModeInterval = 0,
    this.memberCount = 0,
    this.myRole = 'member',
    this.avatarUrl,
    this.members = const [],
    this.isMuted = false,
  });

  Map<String, dynamic> toJson() => {
        'chatId': chatId,
        'name': name,
        'description': description,
        'inviteLink': inviteLink,
        'isPublic': isPublic,
        'historyForNew': historyForNew,
        'slowModeInterval': slowModeInterval,
        'memberCount': memberCount,
        'myRole': myRole,
        'avatarUrl': avatarUrl,
        'isMuted': isMuted,
        'members': members
            .map((m) => {
                  'user_id': m.userId,
                  'name': m.name,
                  'surname': m.surname,
                  'username': m.username,
                  'avatar_url': m.avatarUrl,
                  'role': m.role,
                  'is_online': m.isOnline,
                  'last_seen': m.lastSeen,
                  'last_seen_status': m.lastSeenStatus,
                  'is_bot': m.isBot,
                })
            .toList(),
      };

  factory CachedGroupProfileSnapshot.fromJson(Map<String, dynamic> json) {
    final rawMembers = json['members'] as List?;
    return CachedGroupProfileSnapshot(
      chatId: (json['chatId'] ?? '').toString(),
      name: (json['name'] ?? '').toString(),
      description: (json['description'] ?? '').toString(),
      inviteLink: (json['inviteLink'] ?? '').toString(),
      isPublic: json['isPublic'] == true,
      historyForNew: json['historyForNew'] ?? true,
      slowModeInterval: (json['slowModeInterval'] as num?)?.toInt() ?? 0,
      memberCount: (json['memberCount'] as num?)?.toInt() ?? 0,
      myRole: (json['myRole'] ?? 'member').toString(),
      avatarUrl: json['avatarUrl']?.toString(),
      isMuted: json['isMuted'] == true,
      members: rawMembers
              ?.whereType<Map>()
              .map((m) =>
                  ProfileMemberItem.fromJson(Map<String, dynamic>.from(m)))
              .toList() ??
          const [],
    );
  }
}

/// Синхронный снимок вкладок общих материалов чата (Медиа, GIF, Файлы, Ссылки, Голосовые).
class CachedSharedContentSnapshot {
  final List<DbMessage> mediaMessages;
  final List<DbMessage> gifMessages;
  final List<DbMessage> fileMessages;
  final List<DbMessage> linkMessages;
  final List<DbMessage> voiceMessages;

  const CachedSharedContentSnapshot({
    this.mediaMessages = const [],
    this.gifMessages = const [],
    this.fileMessages = const [],
    this.linkMessages = const [],
    this.voiceMessages = const [],
  });
}

/// Глобальный in-memory + disk кэш профилей для мгновенного (0 мс, Frame 0) открытия `ProfileScreen`.
class ProfileInstantCache {
  static final ProfileInstantCache instance = ProfileInstantCache._internal();
  factory ProfileInstantCache() => instance;
  ProfileInstantCache._internal();

  static const String _legacyUserCachePrefix = 'instant_profile_user_v1_';
  static const String _legacyGroupCachePrefix = 'instant_profile_group_v1_';

  static String _userCachePrefixFor(String viewerId) =>
      'instant_profile_user_v2_${viewerId}_';
  static String _groupCachePrefixFor(String viewerId) =>
      'instant_profile_group_v2_${viewerId}_';

  final Map<String, CachedUserProfileSnapshot> _userSnapshots = {};
  final Map<String, CachedGroupProfileSnapshot> _groupSnapshots = {};
  final Map<String, CachedSharedContentSnapshot> _sharedContentSnapshots = {};
  final Map<String, ProfileColorPreset> _colorPresets = {};
  final Map<String, double> _avatarLuminanceCache = {};
  final Map<String, AvatarVisualMetrics> _avatarMetricsCache = {};
  final Set<String> _blockedUserIds = {};

  SharedPreferences? _prefs;
  bool _initialized = false;
  String? _activeViewerId;
  int _accountEpoch = 0;
  final Map<String, int> _persistSeq = {};

  int _bumpPersistSeq(String key) {
    final next = (_persistSeq[key] ?? 0) + 1;
    _persistSeq[key] = next;
    return next;
  }

  String _resolveViewerId([String? explicit]) {
    if (explicit != null && explicit.isNotEmpty) return explicit;
    final dbUid = AppDatabase.activeUserId;
    if (dbUid.isNotEmpty && dbUid != 'default') return dbUid;
    final accUid = AccountManager().currentAccount?.userId;
    if (accUid != null && accUid.isNotEmpty) return accUid;
    return _activeViewerId ?? 'default';
  }

  /// Очищает все in-memory снимки профилей при смене аккаунта / выходе.
  void clearMemory() {
    _accountEpoch++;
    for (final key in _persistSeq.keys.toList()) {
      _bumpPersistSeq(key);
    }
    _userSnapshots.clear();
    _groupSnapshots.clear();
    _sharedContentSnapshots.clear();
    _colorPresets.clear();
    _blockedUserIds.clear();
    _initialized = false;
    _activeViewerId = null;
  }

  /// Удаляет дисковый кэш профилей конкретного аккаунта (и legacy v1-ключи).
  Future<void> clearUserDisk(String viewerUserId) async {
    if (viewerUserId.isEmpty) return;
    final userPrefix = _userCachePrefixFor(viewerUserId);
    final groupPrefix = _groupCachePrefixFor(viewerUserId);
    for (final key in _persistSeq.keys.toList()) {
      if (key.startsWith(userPrefix) ||
          key.startsWith(groupPrefix) ||
          key.startsWith(_legacyUserCachePrefix) ||
          key.startsWith(_legacyGroupCachePrefix)) {
        _bumpPersistSeq(key);
      }
    }
    try {
      final prefs = _prefs ?? await SharedPreferences.getInstance();
      _prefs = prefs;
      final keysToRemove = prefs.getKeys().where((k) =>
          k.startsWith(userPrefix) ||
          k.startsWith(groupPrefix) ||
          k.startsWith(_legacyUserCachePrefix) ||
          k.startsWith(_legacyGroupCachePrefix)).toList();
      for (final k in keysToRemove) {
        _bumpPersistSeq(k);
        await prefs.remove(k);
      }
    } catch (_) {}
  }

  /// Инициализация при старте приложения: синхронно поднимает в RAM все сохранённые снимки профилей и цветов.
  Future<void> init({String? viewerUserId}) async {
    final viewerId = _resolveViewerId(viewerUserId);
    if (_initialized && _activeViewerId == viewerId) return;
    if (_activeViewerId != null && _activeViewerId != viewerId) {
      _accountEpoch++;
      for (final key in _persistSeq.keys.toList()) {
        _bumpPersistSeq(key);
      }
      _userSnapshots.clear();
      _groupSnapshots.clear();
      _sharedContentSnapshots.clear();
      _colorPresets.clear();
      _blockedUserIds.clear();
    }
    _initialized = true;
    _activeViewerId = viewerId;
    final epoch = _accountEpoch;
    final userPrefix = _userCachePrefixFor(viewerId);
    final groupPrefix = _groupCachePrefixFor(viewerId);
    try {
      final prefs = await SharedPreferences.getInstance();
      if (epoch != _accountEpoch ||
          _activeViewerId != viewerId ||
          _resolveViewerId() != viewerId) {
        return;
      }
      _prefs = prefs;

      for (final key in prefs.getKeys()) {
        if (key.startsWith(userPrefix)) {
          final raw = prefs.getString(key);
          if (raw != null && raw.isNotEmpty) {
            try {
              final map = jsonDecode(raw) as Map<String, dynamic>;
              final snap = CachedUserProfileSnapshot.fromJson(map);
              if (snap.userId.isNotEmpty) {
                _userSnapshots.putIfAbsent(snap.userId, () => snap);
                if (snap.colorPresetId != null &&
                    snap.colorPresetId!.isNotEmpty) {
                  _colorPresets.putIfAbsent(
                    snap.userId,
                    () => ProfileColorPresets.getById(snap.colorPresetId!),
                  );
                }
              }
            } catch (_) {}
          }
        } else if (key.startsWith(groupPrefix)) {
          final raw = prefs.getString(key);
          if (raw != null && raw.isNotEmpty) {
            try {
              final map = jsonDecode(raw) as Map<String, dynamic>;
              final snap = CachedGroupProfileSnapshot.fromJson(map);
              if (snap.chatId.isNotEmpty) {
                _groupSnapshots.putIfAbsent(snap.chatId, () => snap);
              }
            } catch (_) {}
          }
        } else if (key.endsWith('_profile_color_preset_id') &&
            key != 'profile_color_preset_id') {
          final uid =
              key.substring(0, key.length - '_profile_color_preset_id'.length);
          final presetId = prefs.getString(key);
          if (uid.isNotEmpty && presetId != null && presetId.isNotEmpty) {
            _colorPresets.putIfAbsent(
              uid,
              () => ProfileColorPresets.getById(presetId),
            );
          }
        }
      }

      // Сразу формируем начальный снимок текущего аккаунта
      _syncCurrentAccountToMemory(prefs);
    } catch (e) {
      debugPrint('[ProfileInstantCache] init error: $e');
    }
  }

  void _syncCurrentAccountToMemory([SharedPreferences? prefs]) {
    final acc = AccountManager().currentAccount;
    if (acc == null) return;
    final p = prefs ?? _prefs;
    final uid = acc.userId;
    final musicTitle = p?.getString('${uid}_profile_music_title');
    final musicAuthor = p?.getString('${uid}_profile_music_author');
    final presetId = p?.getString('${uid}_profile_color_preset_id');
    final localHistory =
        p?.getStringList('local_avatar_history_$uid') ?? const <String>[];

    final existing = _userSnapshots[uid];
    final combinedAvatars = <String>[
      ...localHistory.where((s) => s.isNotEmpty),
      if (existing != null) ...existing.avatarUrls,
      if (acc.avatarUrl != null && acc.avatarUrl!.isNotEmpty) acc.avatarUrl!,
    ];
    final dedupedAvatars = <String>[];
    for (final u in combinedAvatars) {
      if (u.isNotEmpty && !dedupedAvatars.contains(u)) {
        dedupedAvatars.add(u);
      }
    }

    _userSnapshots[uid] = CachedUserProfileSnapshot(
      userId: uid,
      name: acc.name ?? existing?.name ?? '',
      surname: acc.surname ?? existing?.surname ?? '',
      username: acc.username ?? existing?.username ?? '',
      email: acc.email ?? existing?.email ?? '',
      phone: acc.phone ?? existing?.phone ?? '',
      bio: acc.bio ?? existing?.bio,
      birthday: acc.birthday ?? existing?.birthday,
      avatarUrl: dedupedAvatars.isNotEmpty
          ? dedupedAvatars.first
          : (acc.avatarUrl ?? existing?.avatarUrl),
      avatarUrls: dedupedAvatars,
      avatarIds: existing?.avatarIds ?? const [],
      isOnline: true,
      musicTitle: musicTitle ?? existing?.musicTitle,
      musicAuthor: musicAuthor ?? existing?.musicAuthor,
      resolvedChatId: existing?.resolvedChatId,
      colorPresetId: presetId ?? existing?.colorPresetId,
    );
    if (presetId != null && presetId.isNotEmpty) {
      _colorPresets[uid] = ProfileColorPresets.getById(presetId);
    }
  }

  // ============================================================
  // Синхронные геттеры для Frame 0 в ProfileScreen.initState()
  // ============================================================

  CachedUserProfileSnapshot? getSelfSnapshotSync() {
    _syncCurrentAccountToMemory();
    final uid = AccountManager().currentAccount?.userId;
    if (uid == null || uid.isEmpty) return null;
    return _userSnapshots[uid];
  }

  CachedUserProfileSnapshot? getUserSnapshotSync(String userId) {
    if (userId.isEmpty) return null;
    return _userSnapshots[userId];
  }

  CachedGroupProfileSnapshot? getGroupSnapshotSync(String chatId) {
    if (chatId.isEmpty) return null;
    return _groupSnapshots[chatId];
  }

  CachedSharedContentSnapshot? getSharedContentSync(String? chatId) {
    if (chatId == null || chatId.isEmpty) return null;
    return _sharedContentSnapshots[chatId];
  }

  ProfileColorPreset? getUserColorPresetSync(String userId) {
    if (userId.isEmpty) return null;
    final fromMap = _colorPresets[userId];
    if (fromMap != null) return fromMap;
    final snap = _userSnapshots[userId];
    if (snap?.colorPresetId != null && snap!.colorPresetId!.isNotEmpty) {
      final preset = ProfileColorPresets.getById(snap.colorPresetId!);
      _colorPresets[userId] = preset;
      return preset;
    }
    final presetId = _prefs?.getString('${userId}_profile_color_preset_id');
    if (presetId != null && presetId.isNotEmpty) {
      final preset = ProfileColorPresets.getById(presetId);
      _colorPresets[userId] = preset;
      return preset;
    }
    return null;
  }

  bool isChatMutedSync(String? chatId, {String chatType = 'private'}) {
    if (chatId == null || chatId.isEmpty) return false;
    final provider = NotificationSettingsProvider.instance;
    if (provider.isInitialized) {
      return provider.isChatMuted(chatId, chatType: chatType);
    }
    return _groupSnapshots[chatId]?.isMuted ?? false;
  }

  bool isUserBlockedSync(String? userId) {
    if (userId == null || userId.isEmpty) return false;
    if (_blockedUserIds.contains(userId)) return true;
    return _userSnapshots[userId]?.isBlocked ?? false;
  }

  void setUserBlocked(String userId, bool blocked) {
    if (userId.isEmpty) return;
    if (blocked) {
      _blockedUserIds.add(userId);
    } else {
      _blockedUserIds.remove(userId);
    }
    final existing = _userSnapshots[userId];
    if (existing != null && existing.isBlocked != blocked) {
      final updated = existing.copyWith(isBlocked: blocked);
      _userSnapshots[userId] = updated;
      _persistUserSnapshot(updated);
    }
  }

  double? getAvatarLuminanceSync(String? urlOrPath) {
    if (urlOrPath == null || urlOrPath.isEmpty) return null;
    return _avatarMetricsCache[urlOrPath]?.topLuminance ??
        _avatarLuminanceCache[urlOrPath];
  }

  void setAvatarLuminance(String urlOrPath, double luminance) {
    if (urlOrPath.isEmpty) return;
    _avatarLuminanceCache[urlOrPath] = luminance;
  }

  AvatarVisualMetrics? getAvatarMetricsSync(String? urlOrPath) {
    if (urlOrPath == null || urlOrPath.isEmpty) return null;
    return _avatarMetricsCache[urlOrPath];
  }

  void setAvatarMetrics(String urlOrPath, AvatarVisualMetrics metrics) {
    if (urlOrPath.isEmpty) return;
    _avatarMetricsCache[urlOrPath] = metrics;
    _avatarLuminanceCache[urlOrPath] = metrics.topLuminance;
  }

  // ============================================================
  // Обновление снимков из UI / фоновых запросов
  // ============================================================

  void putUserSnapshot(CachedUserProfileSnapshot snapshot) {
    if (snapshot.userId.isEmpty) return;
    _userSnapshots[snapshot.userId] = snapshot;
    if (snapshot.colorPresetId != null && snapshot.colorPresetId!.isNotEmpty) {
      _colorPresets[snapshot.userId] =
          ProfileColorPresets.getById(snapshot.colorPresetId!);
    }
    _persistUserSnapshot(snapshot);
  }

  void putUserColorPreset(String userId, ProfileColorPreset preset) {
    if (userId.isEmpty) return;
    _colorPresets[userId] = preset;
    final existing = _userSnapshots[userId];
    if (existing != null) {
      final updated = existing.copyWith(colorPresetId: preset.id);
      _userSnapshots[userId] = updated;
      _persistUserSnapshot(updated);
    }
  }

  void putGroupSnapshot(CachedGroupProfileSnapshot snapshot) {
    if (snapshot.chatId.isEmpty) return;
    _groupSnapshots[snapshot.chatId] = snapshot;
    _persistGroupSnapshot(snapshot);
  }

  /// Applies or clears a local contact name/avatar override in RAM and `SharedPreferences`.
  void applyUserContactOverride(
    String userId, {
    String? customName,
    String? customAvatarUrl,
    String? originalDisplayName,
    String? originalAvatarUrl,
  }) {
    final uid = userId.trim();
    if (uid.isEmpty) return;

    final existing = _userSnapshots[uid];
    final cleanCustomName = customName?.trim() ?? '';
    final cleanOrigName = originalDisplayName?.trim() ?? '';
    final effectiveDisplayName =
        cleanCustomName.isNotEmpty ? cleanCustomName : cleanOrigName;

    String name = existing?.name ?? '';
    String surname = existing?.surname ?? '';
    if (effectiveDisplayName.isNotEmpty) {
      final parts = effectiveDisplayName.split(RegExp(r'\s+'));
      name = parts.first;
      surname = parts.length > 1 ? parts.sublist(1).join(' ') : '';
    }

    final cleanCustomAvatar = customAvatarUrl?.trim() ?? '';
    final cleanOrigAvatar = originalAvatarUrl?.trim() ?? '';
    final normalizedCustom = cleanCustomAvatar.isNotEmpty
        ? (getValidAvatarUrl(cleanCustomAvatar) ?? cleanCustomAvatar)
        : '';
    final normalizedOrig = cleanOrigAvatar.isNotEmpty
        ? (getValidAvatarUrl(cleanOrigAvatar) ?? cleanOrigAvatar)
        : '';

    final existingList = (existing?.avatarUrls ?? const <String>[])
        .where((u) => u.isNotEmpty)
        .toList();

    String? nextPrimaryAvatar;
    List<String> nextAvatarUrls;
    if (normalizedCustom.isNotEmpty) {
      nextPrimaryAvatar = normalizedCustom;
      nextAvatarUrls = <String>[
        normalizedCustom,
        if (normalizedOrig.isNotEmpty && normalizedOrig != normalizedCustom)
          normalizedOrig,
        ...existingList.where(
          (u) => u != normalizedCustom && u != normalizedOrig,
        ),
      ];
    } else {
      final filteredExisting = (customAvatarUrl != null &&
              existing?.avatarUrl != null &&
              existing!.avatarUrl!.isNotEmpty &&
              existing.avatarUrl != normalizedOrig)
          ? existingList.where((u) => u != existing.avatarUrl).toList()
          : existingList;
      if (normalizedOrig.isNotEmpty) {
        nextPrimaryAvatar = normalizedOrig;
        nextAvatarUrls = <String>[
          normalizedOrig,
          ...filteredExisting.where((u) => u != normalizedOrig),
        ];
      } else if (customAvatarUrl != null) {
        nextPrimaryAvatar =
            filteredExisting.isNotEmpty ? filteredExisting.first : null;
        nextAvatarUrls = filteredExisting;
      } else {
        nextPrimaryAvatar = existing?.avatarUrl;
        nextAvatarUrls = filteredExisting;
      }
    }

    final updated = existing != null
        ? existing.copyWith(
            name: name,
            surname: surname,
            avatarUrl: nextPrimaryAvatar,
            clearAvatarUrl: nextPrimaryAvatar == null,
            avatarUrls: nextAvatarUrls,
          )
        : CachedUserProfileSnapshot(
            userId: uid,
            name: name,
            surname: surname,
            avatarUrl: nextPrimaryAvatar,
            avatarUrls: nextAvatarUrls,
          );

    _userSnapshots[uid] = updated;
    _persistUserSnapshot(updated);
  }

  /// Мгновенно обновляет аватар пользователя в in-memory и persistent кэше профилей и групп.
  void updateUserAvatar(String userId, String? avatarUrl) {
    if (userId.isEmpty) return;
    final normalized = (avatarUrl != null && avatarUrl.isNotEmpty)
        ? (getValidAvatarUrl(avatarUrl) ?? avatarUrl)
        : '';
    final contactOverride = ContactsService.getCached(userId);
    final rawCustom = contactOverride?.customAvatarUrl?.trim() ?? '';
    final customAvatar = rawCustom.isNotEmpty
        ? (getValidAvatarUrl(rawCustom) ?? rawCustom)
        : '';
    final hasCustomAvatar = customAvatar.isNotEmpty;
    final effectiveAvatar = hasCustomAvatar ? customAvatar : normalized;

    final existing = _userSnapshots[userId];
    if (existing != null) {
      final List<String> updatedUrls;
      if (hasCustomAvatar) {
        updatedUrls = <String>[
          customAvatar,
          if (normalized.isNotEmpty && normalized != customAvatar) normalized,
          ...existing.avatarUrls.where(
            (u) => u.isNotEmpty && u != customAvatar && u != normalized,
          ),
        ];
      } else {
        updatedUrls = normalized.isEmpty
            ? const []
            : <String>[
                normalized,
                ...existing.avatarUrls
                    .where((u) => u.isNotEmpty && u != normalized),
              ];
      }
      final updated = existing.copyWith(
        avatarUrl: effectiveAvatar,
        avatarUrls: updatedUrls,
      );
      _userSnapshots[userId] = updated;
      _persistUserSnapshot(updated);
    }

    for (final entry in _groupSnapshots.entries.toList()) {
      final snap = entry.value;
      bool changed = false;
      final updatedMembers = snap.members.map((m) {
        if (m.userId == userId && m.avatarUrl != effectiveAvatar) {
          changed = true;
          return ProfileMemberItem(
            userId: m.userId,
            name: m.name,
            surname: m.surname,
            username: m.username,
            avatarUrl: effectiveAvatar.isEmpty ? null : effectiveAvatar,
            role: m.role,
            isOnline: m.isOnline,
            lastSeen: m.lastSeen,
            lastSeenStatus: m.lastSeenStatus,
            isBot: m.isBot,
          );
        }
        return m;
      }).toList();
      if (changed) {
        final updatedGroup = CachedGroupProfileSnapshot(
          chatId: snap.chatId,
          name: snap.name,
          description: snap.description,
          inviteLink: snap.inviteLink,
          isPublic: snap.isPublic,
          historyForNew: snap.historyForNew,
          slowModeInterval: snap.slowModeInterval,
          memberCount: snap.memberCount,
          myRole: snap.myRole,
          avatarUrl: snap.avatarUrl,
          members: updatedMembers,
          isMuted: snap.isMuted,
        );
        _groupSnapshots[entry.key] = updatedGroup;
        _persistGroupSnapshot(updatedGroup);
      }
    }
  }

  void putSharedContent(String chatId, CachedSharedContentSnapshot content) {
    if (chatId.isEmpty) return;
    _sharedContentSnapshots[chatId] = content;
  }

  /// Updates cached presence of [userId] in RAM snapshots (user + group members) on live WS events.
  void updateUserPresence(
    String userId, {
    required bool isOnline,
    DateTime? lastSeenUtc,
    String? lastSeenStatus,
  }) {
    if (userId.isEmpty) return;
    final existing = _userSnapshots[userId];
    if (existing != null) {
      final updated = existing.copyWith(
        isOnline: isOnline,
        lastSeen: lastSeenUtc?.toLocal(),
        clearLastSeen: lastSeenUtc == null,
        lastSeenStatus: lastSeenStatus ?? (isOnline ? 'online' : existing.lastSeenStatus),
      );
      _userSnapshots[userId] = updated;
      _persistUserSnapshot(updated);
    }

    final isoUtc = lastSeenUtc?.toUtc().toIso8601String();
    for (final entry in _groupSnapshots.entries.toList()) {
      final snap = entry.value;
      bool changed = false;
      final updatedMembers = snap.members.map((m) {
        if (m.userId == userId) {
          changed = true;
          return ProfileMemberItem(
            userId: m.userId,
            name: m.name,
            surname: m.surname,
            username: m.username,
            avatarUrl: m.avatarUrl,
            role: m.role,
            isOnline: isOnline,
            lastSeen: isoUtc,
            lastSeenStatus: lastSeenStatus ?? (isOnline ? 'online' : m.lastSeenStatus),
            isBot: m.isBot,
          );
        }
        return m;
      }).toList();
      if (changed) {
        final updatedGroup = CachedGroupProfileSnapshot(
          chatId: snap.chatId,
          name: snap.name,
          description: snap.description,
          inviteLink: snap.inviteLink,
          isPublic: snap.isPublic,
          historyForNew: snap.historyForNew,
          slowModeInterval: snap.slowModeInterval,
          memberCount: snap.memberCount,
          myRole: snap.myRole,
          avatarUrl: snap.avatarUrl,
          members: updatedMembers,
          isMuted: snap.isMuted,
        );
        _groupSnapshots[entry.key] = updatedGroup;
      }
    }
  }

  Future<void> _persistUserSnapshot(CachedUserProfileSnapshot snapshot) async {
    final epoch = _accountEpoch;
    final viewerId = _resolveViewerId();
    final key = '${_userCachePrefixFor(viewerId)}${snapshot.userId}';
    final seq = _bumpPersistSeq(key);
    try {
      if (epoch != _accountEpoch || _persistSeq[key] != seq) return;
      final encoded = jsonEncode(snapshot.toJson());
      final prefs = _prefs ?? await SharedPreferences.getInstance();
      if (epoch != _accountEpoch || _persistSeq[key] != seq) return;
      _prefs = prefs;
      await prefs.setString(key, encoded);
    } catch (_) {}
  }

  Future<void> _persistGroupSnapshot(
      CachedGroupProfileSnapshot snapshot) async {
    final epoch = _accountEpoch;
    final viewerId = _resolveViewerId();
    final key = '${_groupCachePrefixFor(viewerId)}${snapshot.chatId}';
    final seq = _bumpPersistSeq(key);
    try {
      if (epoch != _accountEpoch || _persistSeq[key] != seq) return;
      final encoded = jsonEncode(snapshot.toJson());
      final prefs = _prefs ?? await SharedPreferences.getInstance();
      if (epoch != _accountEpoch || _persistSeq[key] != seq) return;
      _prefs = prefs;
      await prefs.setString(key, encoded);
    } catch (_) {}
  }

  // ============================================================
  // Фоновый прогрев (Prefetch) до нажатия на профиль
  // ============================================================

  /// Прогревает профиль текущего пользователя (вызывается при старте / входе в приложение).
  Future<void> warmupSelf({BuildContext? context}) async {
    final epoch = _accountEpoch;
    await init();
    if (epoch != _accountEpoch) return;
    final acc = AccountManager().currentAccount;
    if (acc == null) return;
    final uid = acc.userId;

    // 1. Загружаем общие материалы «Избранного» из локальной БД
    String? savedChatId = _userSnapshots[uid]?.resolvedChatId;
    try {
      final savedChat = await AppDatabase().getSavedChat();
      if (epoch != _accountEpoch || _resolveViewerId() != uid) return;
      if (savedChat != null) {
        savedChatId = savedChat.chatId;
        await prefetchSharedContent(savedChat.chatId);
        if (epoch != _accountEpoch || _resolveViewerId() != uid) return;
      }
    } catch (_) {}

    // 2. Загружаем профиль с сервера
    try {
      final result = await AuthService.getCurrentUser();
      if (epoch != _accountEpoch || _resolveViewerId() != uid) return;
      if (result['success'] == true && result['user'] is Map) {
        final user = Map<String, dynamic>.from(result['user'] as Map);
        final serverUrls = <String>[];
        final serverIds = <int>[];
        final serverIdsByUrl = <String, int>{};
        if (user['avatars'] is List) {
          for (final a in (user['avatars'] as List)) {
            if (a is Map) {
              final rawU = a['avatar_url']?.toString().trim() ?? '';
              final u = rawU.isNotEmpty
                  ? (getValidAvatarUrl(rawU) ?? rawU)
                  : '';
              final idVal = a['id'];
              final id = idVal is int
                  ? idVal
                  : (idVal is num ? idVal.toInt() : int.tryParse('$idVal') ?? 0);
              if (u.isNotEmpty) {
                serverUrls.add(u);
                serverIds.add(id);
                if (id > 0) {
                  serverIdsByUrl[u] = id;
                }
              }
            }
          }
        }
        final rawSrvAvatar = user['avatar_url']?.toString().trim();
        final normalizedSrvAvatar = (rawSrvAvatar != null && rawSrvAvatar.isNotEmpty)
            ? (getValidAvatarUrl(rawSrvAvatar) ?? rawSrvAvatar)
            : null;
        if (serverUrls.isEmpty &&
            normalizedSrvAvatar != null &&
            normalizedSrvAvatar.isNotEmpty) {
          serverUrls.add(normalizedSrvAvatar);
        }

        final combined = await AvatarSyncService().reconcileWithServerAvatars(
          uid,
          serverUrls,
          serverIdsByUrl: serverIdsByUrl,
        );
        if (epoch != _accountEpoch || _resolveViewerId() != uid) return;
        final primaryAvatar = preferAvatarUrlWithCrop(
          combined.isNotEmpty ? combined.first : (normalizedSrvAvatar ?? acc.avatarUrl),
          combined,
        );

        final prefs = _prefs ?? await SharedPreferences.getInstance();
        if (epoch != _accountEpoch || _resolveViewerId() != uid) return;
        _prefs = prefs;
        final musicTitle = prefs.getString('${uid}_profile_music_title');
        final musicAuthor = prefs.getString('${uid}_profile_music_author');
        final presetId = prefs.getString('${uid}_profile_color_preset_id');

        final snap = CachedUserProfileSnapshot(
          userId: uid,
          name: (user['name'] ?? acc.name ?? '').toString(),
          surname: (user['surname'] ?? acc.surname ?? '').toString(),
          username: (user['username'] ?? acc.username ?? '').toString(),
          email: (user['email'] ?? acc.email ?? '').toString(),
          phone: (user['phone'] ?? acc.phone ?? '').toString(),
          bio: user['bio']?.toString() ?? acc.bio,
          birthday: user['birthday'] != null
              ? DateTime.tryParse(user['birthday'].toString())
              : acc.birthday,
          avatarUrl: primaryAvatar,
          avatarUrls: combined,
          avatarIds: serverIds,
          isOnline: true,
          musicTitle: musicTitle,
          musicAuthor: musicAuthor,
          resolvedChatId: savedChatId,
          colorPresetId: presetId,
        );
        putUserSnapshot(snap);
        if (context != null && context.mounted) {
          _precacheAvatarImages(context, combined);
        }
      }
    } catch (_) {}
  }

  /// Прогревает профиль собеседника (цвет, био, день рождения, аватарки, общие медиа) при входе в чат.
  Future<void> prefetchUser(
    String userId, {
    String? chatId,
    ProfileThemeProvider? themeProvider,
    BuildContext? context,
  }) async {
    if (userId.isEmpty) return;
    final epoch = _accountEpoch;
    final viewerId = _resolveViewerId();
    await init();
    if (epoch != _accountEpoch || _resolveViewerId() != viewerId) return;

    String? resolvedCid = chatId ?? _userSnapshots[userId]?.resolvedChatId;
    if (resolvedCid == null || resolvedCid.isEmpty) {
      try {
        final dbChat = await AppDatabase().getPrivateChatWithUser(userId);
        if (epoch != _accountEpoch || _resolveViewerId() != viewerId) return;
        if (dbChat != null) {
          resolvedCid = dbChat.chatId;
        }
      } catch (_) {}
    }

    if (resolvedCid != null && resolvedCid.isNotEmpty) {
      prefetchSharedContent(resolvedCid);
    }

    // Параллельно загружаем цветовой пресет и данные профиля пользователя
    final presetFuture = themeProvider != null
        ? themeProvider.fetchUserPreset(userId)
        : _fetchUserPresetDirect(
            userId,
            expectedEpoch: epoch,
            expectedViewerId: viewerId,
          );
    final profileFuture = AuthService.getUserProfile(userId);

    try {
      final results = await Future.wait([presetFuture, profileFuture]);
      if (epoch != _accountEpoch || _resolveViewerId() != viewerId) return;
      final preset = results[0] as ProfileColorPreset?;
      final res = results[1] as Map<String, dynamic>;

      if (preset != null) {
        _colorPresets[userId] = preset;
      }

      if (res['success'] == true && res['user'] is Map) {
        final u = Map<String, dynamic>.from(res['user'] as Map);
        final existing = _userSnapshots[userId];

        String name = existing?.name ?? '';
        String surname = existing?.surname ?? '';
        final displayName =
            u['display_name']?.toString() ?? u['name']?.toString();
        if (displayName != null && displayName.isNotEmpty) {
          final parts = displayName.trim().split(' ');
          name = parts.first;
          surname = parts.length > 1
              ? parts.sublist(1).join(' ')
              : (u['surname']?.toString() ?? '');
        }

        final urls = <String>[];
        if (u['avatars'] is List) {
          for (final a in (u['avatars'] as List)) {
            if (a is Map) {
              final rawStr = a['avatar_url']?.toString() ?? '';
              final urlStr = rawStr.isNotEmpty
                  ? (getValidAvatarUrl(rawStr) ?? rawStr)
                  : '';
              if (urlStr.isNotEmpty && !urls.contains(urlStr)) {
                urls.add(urlStr);
              }
            }
          }
        }
        final rawSrvAvatar = u['avatar_url']?.toString();
        final srvAvatar = (rawSrvAvatar != null && rawSrvAvatar.isNotEmpty)
            ? (getValidAvatarUrl(rawSrvAvatar) ?? rawSrvAvatar)
            : null;
        if (srvAvatar != null &&
            srvAvatar.isNotEmpty &&
            !urls.contains(srvAvatar)) {
          urls.insert(0, srvAvatar);
        }

        final isMuted = resolvedCid != null && resolvedCid.isNotEmpty
            ? isChatMutedSync(resolvedCid, chatType: 'private')
            : (existing?.isMuted ?? false);

        final contactOverride = ContactsService.getCached(userId);
        if (contactOverride != null && contactOverride.hasCustomName) {
          final customParts =
              contactOverride.customName.trim().split(RegExp(r'\s+'));
          name = customParts.first;
          surname = customParts.length > 1
              ? customParts.sublist(1).join(' ')
              : '';
        }

        String? effectiveAvatar =
            srvAvatar ?? (urls.isNotEmpty ? urls.first : existing?.avatarUrl);
        List<String> effectiveUrls =
            urls.isNotEmpty ? urls : (existing?.avatarUrls ?? const []);
        if (contactOverride != null && contactOverride.hasCustomAvatar) {
          final customUrl = getValidAvatarUrl(contactOverride.customAvatarUrl) ??
              contactOverride.customAvatarUrl!;
          effectiveAvatar = customUrl;
          effectiveUrls = <String>[
            customUrl,
            ...effectiveUrls.where((u) => u.isNotEmpty && u != customUrl),
          ];
        }

        final snap = CachedUserProfileSnapshot(
          userId: userId,
          name: name,
          surname: surname,
          username: (u['username'] ?? existing?.username ?? '').toString(),
          phone: (u['phone'] ?? existing?.phone ?? '').toString(),
          bio: u['bio']?.toString() ?? existing?.bio,
          birthday: u['birthday'] != null
              ? DateTime.tryParse(u['birthday'].toString())
              : existing?.birthday,
          avatarUrl: effectiveAvatar,
          avatarUrls: effectiveUrls,
          isOnline: u['is_online'] is bool
              ? (u['is_online'] as bool)
              : (existing?.isOnline ?? false),
          lastSeen: u['last_seen'] != null
              ? DateTimeUtils.parseUtcDateTime(u['last_seen'])
              : null,
          lastSeenStatus: u['last_seen_status']?.toString(),
          isMuted: isMuted,
          isBlocked:
              _blockedUserIds.contains(userId) || (existing?.isBlocked ?? false),
          resolvedChatId: resolvedCid,
          colorPresetId: preset?.id ?? existing?.colorPresetId,
        );
        PresenceStore.instance.ingest(
          userId,
          isOnline: snap.isOnline,
          lastSeen: snap.lastSeen,
          lastSeenStatus: snap.lastSeenStatus,
          isBot: u['is_bot'] == true,
        );
        putUserSnapshot(snap);
        if (context != null && context.mounted) {
          _precacheAvatarImages(context, snap.avatarUrls);
        }
      }
    } catch (_) {}
  }

  Future<ProfileColorPreset?> _fetchUserPresetDirect(
    String userId, {
    required int expectedEpoch,
    required String expectedViewerId,
  }) async {
    try {
      final token = await AuthService.getToken();
      if (expectedEpoch != _accountEpoch ||
          _resolveViewerId() != expectedViewerId) {
        return null;
      }
      if (token == null) return _colorPresets[userId];
      final dio = Dio();
      final resp = await dio.get(
        '${AppConfig.baseUrl}/api/user/appearance/$userId',
        options: Options(headers: {'Authorization': 'Bearer $token'}),
      );
      if (expectedEpoch != _accountEpoch ||
          _resolveViewerId() != expectedViewerId) {
        return null;
      }
      if (resp.statusCode == 200 && resp.data is Map) {
        final data = resp.data as Map;
        if (data['success'] == true && data['appearance'] is Map) {
          final app = data['appearance'] as Map;
          final pcId = app['profile_color_preset_id']?.toString();
          if (pcId != null && pcId.isNotEmpty) {
            final prefs = _prefs ?? await SharedPreferences.getInstance();
            if (expectedEpoch != _accountEpoch ||
                _resolveViewerId() != expectedViewerId) {
              return null;
            }
            _prefs = prefs;
            await prefs.setString('${userId}_profile_color_preset_id', pcId);
            if (expectedEpoch != _accountEpoch ||
                _resolveViewerId() != expectedViewerId) {
              return null;
            }
            final preset = ProfileColorPresets.getById(pcId);
            _colorPresets[userId] = preset;
            return preset;
          }
        }
      }
    } catch (_) {}
    if (expectedEpoch != _accountEpoch ||
        _resolveViewerId() != expectedViewerId) {
      return null;
    }
    return _colorPresets[userId];
  }

  /// Прогревает профиль группы или канала и общие медиа при входе в чат.
  Future<void> prefetchGroupOrChannel(
    String chatId, {
    BuildContext? context,
  }) async {
    if (chatId.isEmpty) return;
    final epoch = _accountEpoch;
    final viewerId = _resolveViewerId();
    await init();
    if (epoch != _accountEpoch || _resolveViewerId() != viewerId) return;
    prefetchSharedContent(chatId);

    try {
      final token = await AuthService.getToken();
      if (token == null ||
          epoch != _accountEpoch ||
          _resolveViewerId() != viewerId) {
        return;
      }
      final dio = Dio();
      final results = await Future.wait([
        dio
            .get(
              '${AppConfig.baseUrl}/api/chats/$chatId/group-settings',
              options: Options(headers: {'Authorization': 'Bearer $token'}),
            )
            .catchError((_) => Response(
                  requestOptions: RequestOptions(path: ''),
                  statusCode: 400,
                )),
        dio
            .get(
              '${AppConfig.baseUrl}/api/chats/$chatId/members',
              options: Options(headers: {'Authorization': 'Bearer $token'}),
            )
            .catchError((_) => Response(
                  requestOptions: RequestOptions(path: ''),
                  statusCode: 400,
                )),
      ]);
      if (epoch != _accountEpoch || _resolveViewerId() != viewerId) return;

      final settingsResp = results[0];
      final membersResp = results[1];
      final existing = _groupSnapshots[chatId];
      final currentUid = AccountManager().currentAccount?.userId;

      String name = existing?.name ?? '';
      String description = existing?.description ?? '';
      String inviteLink = existing?.inviteLink ?? '';
      bool isPublic = existing?.isPublic ?? false;
      bool historyForNew = existing?.historyForNew ?? true;
      int slowModeInterval = existing?.slowModeInterval ?? 0;
      int memberCount = existing?.memberCount ?? 0;
      String? avatarUrl = existing?.avatarUrl;
      List<ProfileMemberItem> members = existing?.members ?? const [];
      String myRole = existing?.myRole ?? 'member';

      if (settingsResp.statusCode == 200 && settingsResp.data is Map) {
        final data = settingsResp.data as Map;
        if (data['name'] != null && data['name'].toString().isNotEmpty) {
          name = data['name'].toString();
        }
        description = (data['description'] ?? '').toString();
        inviteLink = (data['invite_link'] ?? '').toString();
        isPublic = data['is_public'] == true;
        historyForNew = data['history_for_new'] ?? true;
        slowModeInterval = (data['slow_mode_interval'] as num?)?.toInt() ?? 0;
        memberCount = (data['member_count'] as num?)?.toInt() ?? 0;
        final srvAvatar = data['avatar_url']?.toString();
        if (srvAvatar != null && srvAvatar.isNotEmpty) {
          avatarUrl = srvAvatar;
        }
      }

      if (membersResp.statusCode == 200 && membersResp.data is Map) {
        final rawMembers = membersResp.data['members'] as List?;
        if (rawMembers != null) {
          members = rawMembers
              .whereType<Map>()
              .map((m) =>
                  ProfileMemberItem.fromJson(Map<String, dynamic>.from(m)))
              .toList();
          if (memberCount == 0) {
            memberCount = members.length;
          }
          if (currentUid != null) {
            final me =
                members.where((m) => m.userId == currentUid).firstOrNull;
            if (me != null) {
              myRole = me.role;
            }
          }
        }
      }

      final resolvedChatType =
          (settingsResp.statusCode == 200 && settingsResp.data is Map
                  ? (settingsResp.data as Map)['chat_type']?.toString()
                  : null) ??
              'group';
      final isMuted = isChatMutedSync(
        chatId,
        chatType: resolvedChatType,
      );
      final snap = CachedGroupProfileSnapshot(
        chatId: chatId,
        name: name,
        description: description,
        inviteLink: inviteLink,
        isPublic: isPublic,
        historyForNew: historyForNew,
        slowModeInterval: slowModeInterval,
        memberCount: memberCount,
        myRole: myRole,
        avatarUrl: avatarUrl,
        members: members,
        isMuted: isMuted,
      );
      putGroupSnapshot(snap);
      if (context != null &&
          context.mounted &&
          avatarUrl != null &&
          avatarUrl.isNotEmpty) {
        _precacheAvatarImages(context, [avatarUrl]);
      }
    } catch (_) {}
  }

  /// Прогревает вкладки «Медиа», «Файлы», «Ссылки», «Голосовые» из SQLite для чата.
  Future<void> prefetchSharedContent(String chatId) async {
    if (chatId.isEmpty) return;
    final epoch = _accountEpoch;
    final viewerId = _resolveViewerId();
    try {
      final db = AppDatabase();
      final results = await Future.wait([
        db.getSharedMediaForChat(chatId),
        db.getSharedFilesForChat(chatId),
        db.getSharedLinksForChat(chatId),
        db.getSharedVoiceForChat(chatId),
        db.getSharedGifsForChat(chatId),
      ]);
      if (epoch != _accountEpoch || _resolveViewerId() != viewerId) return;
      _sharedContentSnapshots[chatId] = CachedSharedContentSnapshot(
        mediaMessages: results[0],
        gifMessages: results[4],
        fileMessages: results[1],
        linkMessages: results[2],
        voiceMessages: results[3],
      );
    } catch (_) {}
  }

  void _precacheAvatarImages(BuildContext context, List<String> urls) {
    for (final raw in urls.take(3)) {
      final resolved = AppConfig.resolveMediaUrl(raw) ?? raw;
      final clean = stripAvatarCropFragment(resolved) ?? resolved;
      if (clean.startsWith('http://') || clean.startsWith('https://')) {
        try {
          precacheImage(
            CachedNetworkImageProvider(
              clean,
              cacheKey: AppConfig.cacheKeyForUrl(clean),
              headers: AppConfig.authHeadersForUrl(clean),
            ),
            context,
          );
        } catch (_) {}
      }
    }
  }
}
