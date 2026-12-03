import 'dart:async';
import 'dart:convert';
import 'dart:io' show File;
import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';
import 'package:path/path.dart' as path;
import 'package:shared_preferences/shared_preferences.dart';
import '../config/app_config.dart';
import '../models/call_models.dart';
import '../models/community_models.dart';
import 'auth_service.dart';
import 'database/app_database.dart';
import 'notification_service.dart';
import 'presence_store.dart';
import 'unread_count_provider.dart';

/// REST client for Theaver Communities (`/api/communities/*`).
class CommunityService {
  static const String _prefsKeyPrefix = 'cached_communities_v2_';
  static final Map<String, Community> _cache = {};
  static bool _loadedFromDisk = false;
  static String? _loadedUserId;

  /// Incremented whenever any cached community's channel unread count changes so
  /// MainScreen and other listeners can refresh community tiles & badges live.
  static final ValueNotifier<int> unreadRevision = ValueNotifier<int>(0);

  static Future<String> _currentPrefsKey() async {
    final userId = await AuthService.getUserId() ?? 'anon';
    if (_loadedUserId != null && _loadedUserId != userId) {
      _cache.clear();
      _loadedFromDisk = false;
    }
    _loadedUserId = userId;
    return '$_prefsKeyPrefix$userId';
  }

  /// Clears in-memory cache when switching accounts so communities from another
  /// account never leak into the active account.
  static void clearMemoryCache() {
    _cache.clear();
    _loadedFromDisk = false;
    _loadedUserId = null;
  }

  static Community _stripFakeLocalChannels(Community community) {
    final cleanCategories = community.categories
        .where((c) => !c.id.startsWith('cat_') && !c.id.startsWith('local_'))
        .toList();
    final cleanChannels = community.channels
        .where((ch) => !ch.id.startsWith('ch_') && !ch.id.startsWith('local_'))
        .toList();
    if (cleanCategories.length == community.categories.length &&
        cleanChannels.length == community.channels.length) {
      return community;
    }
    return community.copyWith(
      categories: cleanCategories,
      channels: cleanChannels,
    );
  }

  static void _clearRemovedCommunityState(
    String cleanId, {
    Community? previous,
    bool notifyRevision = true,
  }) {
    UnreadCountProvider.activeInstance?.removeCommunity('community_$cleanId');
    if (previous != null) {
      for (final ch in previous.channels) {
        unawaited(NotificationService().cancelChatNotifications(ch.id));
      }
    }
    if (notifyRevision) {
      unreadRevision.value++;
    }
  }

  static void _syncCommunityUnreadToProvider(Community community) {
    final provider = UnreadCountProvider.activeInstance;
    if (provider == null) return;
    final syntheticId = 'community_${community.id}';
    if (community.totalUnreadCount > 0) {
      provider.setCount(
        syntheticId,
        community.totalUnreadCount,
        chatType: 'community',
      );
    } else if (provider.getCount(syntheticId) > 0) {
      // Reset stale positive count to 0 while preserving local -1 mark-as-unread.
      provider.setCount(syntheticId, 0, chatType: 'community');
    }
  }

  /// Stores a [Community] in the in-memory lookup cache, persists to SharedPreferences,
  /// and syncs it to the local Drift [AppDatabase] `chats` table (`chatType: 'community'`)
  /// ONLY if the current user is actually a member (`community.isMember == true`).
  static void cacheCommunity(Community community, {bool syncUnread = true}) {
    if (community.id.isEmpty) return;
    final sanitized = _stripFakeLocalChannels(community);
    if (!sanitized.isMember) {
      final prev = _cache.remove(sanitized.id);
      unawaited(_persistCacheToDisk());
      unawaited(
        AppDatabase().deleteChat('community_${sanitized.id}').catchError((_) {}),
      );
      _clearRemovedCommunityState(sanitized.id, previous: prev);
      return;
    }
    final prev = _cache[sanitized.id];
    final merged = (prev != null &&
            sanitized.channels.isEmpty &&
            prev.channels.isNotEmpty)
        ? sanitized.copyWith(
            categories: sanitized.categories.isNotEmpty
                ? sanitized.categories
                : prev.categories,
            channels: prev.channels,
            roles: sanitized.roles.isNotEmpty ? sanitized.roles : prev.roles,
          )
        : sanitized;
    _cache[sanitized.id] = merged;
    if (syncUnread) {
      _syncCommunityUnreadToProvider(merged);
    }
    unawaited(_persistCacheToDisk());
    unawaited(_syncCommunityToDb(merged));
  }

  /// Removes a community from memory cache, SharedPreferences, and local Drift DB.
  static void removeCommunityFromCache(String communityId) {
    final cleanId = communityId.startsWith('community_')
        ? communityId.substring('community_'.length)
        : communityId;
    if (cleanId.isEmpty) return;
    final prev = _cache.remove(cleanId);
    unawaited(_persistCacheToDisk());
    unawaited(
      AppDatabase().deleteChat('community_$cleanId').catchError((_) {}),
    );
    _clearRemovedCommunityState(cleanId, previous: prev);
  }

  /// Preloads persisted communities into memory on app startup so
  /// [isCommunityChannelId] is ready before early WebSocket events arrive.
  static Future<void> warmCache() => _ensureDiskCacheLoaded();

  /// Increments (or sets) the unread count for a community channel and updates
  /// the aggregate unread badge on the `community_<id>` entry in Drift.
  static void incrementChannelUnread(String chatId, {int? absoluteUnread}) {
    if (chatId.isEmpty || chatId.startsWith('community_')) return;
    for (final entry in _cache.entries) {
      final comm = entry.value;
      final idx = comm.channels.indexWhere((ch) => ch.id == chatId);
      if (idx != -1) {
        final target = comm.channels[idx];
        final rawNext = absoluteUnread ?? (target.unreadCount + 1);
        final nextUnread = rawNext < 0 ? 0 : rawNext;
        if (nextUnread == target.unreadCount) return;
        final updatedChannels = List<CommunityChannel>.from(comm.channels);
        updatedChannels[idx] = target.copyWith(unreadCount: nextUnread);
        final updatedComm = comm.copyWith(channels: updatedChannels);
        _cache[entry.key] = updatedComm;
        final commKey = 'community_${updatedComm.id}';
        final provider = UnreadCountProvider.activeInstance;
        final nextTotal = updatedComm.totalUnreadCount;
        // Preserve manual -1 marker if aggregate unread is 0.
        if (nextTotal > 0 || !(provider?.isMarkedUnread(commKey) ?? false)) {
          provider?.setCount(commKey, nextTotal, chatType: 'community');
        }
        unreadRevision.value++;
        unawaited(_persistCacheToDisk());
        unawaited(_syncCommunityToDb(updatedComm));
        return;
      }
    }
  }

  /// Resets the unread count for a community channel to 0 and updates the
  /// aggregate unread badge on the `community_<id>` entry in Drift.
  static void resetChannelUnread(String chatId) {
    incrementChannelUnread(chatId, absoluteUnread: 0);
  }

  /// Updates unread mentions and/or reactions badge counters on a cached community channel
  /// and notifies listeners via [unreadRevision].
  static void updateChannelBadges(
    String chatId, {
    int? unreadMentionsCount,
    int? unreadReactionsCount,
  }) {
    if (chatId.isEmpty || chatId.startsWith('community_')) return;
    if (unreadMentionsCount == null && unreadReactionsCount == null) return;
    for (final entry in _cache.entries) {
      final comm = entry.value;
      final idx = comm.channels.indexWhere((ch) => ch.id == chatId);
      if (idx != -1) {
        final target = comm.channels[idx];
        final nextMentions = unreadMentionsCount != null
            ? (unreadMentionsCount < 0 ? 0 : unreadMentionsCount)
            : target.unreadMentionsCount;
        final nextReactions = unreadReactionsCount != null
            ? (unreadReactionsCount < 0 ? 0 : unreadReactionsCount)
            : target.unreadReactionsCount;
        if (nextMentions == target.unreadMentionsCount &&
            nextReactions == target.unreadReactionsCount) {
          return;
        }
        final updatedChannels = List<CommunityChannel>.from(comm.channels);
        updatedChannels[idx] = target.copyWith(
          unreadMentionsCount: nextMentions,
          unreadReactionsCount: nextReactions,
        );
        final updatedComm = comm.copyWith(channels: updatedChannels);
        _cache[entry.key] = updatedComm;
        unreadRevision.value++;
        unawaited(_persistCacheToDisk());
        unawaited(_syncCommunityToDb(updatedComm));
        return;
      }
    }
  }

  /// Clears unread messages, mentions, and reactions for a community channel in one shot.
  static void clearChannelAllUnread(String chatId) {
    if (chatId.isEmpty || chatId.startsWith('community_')) return;
    for (final entry in _cache.entries) {
      final comm = entry.value;
      final idx = comm.channels.indexWhere((ch) => ch.id == chatId);
      if (idx != -1) {
        final target = comm.channels[idx];
        if (target.unreadCount == 0 &&
            target.unreadMentionsCount == 0 &&
            target.unreadReactionsCount == 0) {
          return;
        }
        final updatedChannels = List<CommunityChannel>.from(comm.channels);
        updatedChannels[idx] = target.copyWith(
          unreadCount: 0,
          unreadMentionsCount: 0,
          unreadReactionsCount: 0,
        );
        final updatedComm = comm.copyWith(channels: updatedChannels);
        _cache[entry.key] = updatedComm;
        final commKey = 'community_${updatedComm.id}';
        final provider = UnreadCountProvider.activeInstance;
        final nextTotal = updatedComm.totalUnreadCount;
        if (nextTotal > 0 || !(provider?.isMarkedUnread(commKey) ?? false)) {
          provider?.setCount(commKey, nextTotal, chatType: 'community');
        }
        unreadRevision.value++;
        unawaited(_persistCacheToDisk());
        unawaited(_syncCommunityToDb(updatedComm));
        return;
      }
    }
  }

  /// Retrieves a cached [Community] by ID, if available.
  static Community? getCachedCommunity(String communityId) {
    final cleanId = communityId.startsWith('community_')
        ? communityId.substring('community_'.length)
        : communityId;
    return _cache[cleanId];
  }

  /// Returns all currently cached communities the user is a member of.
  static List<Community> getCachedCommunitiesList() {
    return _cache.values.where((c) => c.isMember).toList();
  }

  /// Returns true if [chatId] belongs to a channel inside any known community.
  static bool isCommunityChannelId(String chatId) {
    if (chatId.isEmpty || chatId.startsWith('community_')) return false;
    for (final c in _cache.values) {
      for (final ch in c.channels) {
        if (ch.id == chatId) return true;
      }
    }
    return false;
  }

  /// Searches cached & persisted communities locally by name or description.
  static Future<List<Community>> searchCommunitiesLocal(
    String query, {
    int limit = 20,
  }) async {
    await _ensureDiskCacheLoaded();
    final qLower = query.trim().toLowerCase();
    if (qLower.isEmpty) return _cache.values.take(limit).toList();
    final matched = <Community>[];
    for (final c in _cache.values) {
      if (c.name.toLowerCase().contains(qLower) ||
          c.description.toLowerCase().contains(qLower)) {
        matched.add(c);
        if (matched.length >= limit) break;
      }
    }
    return matched;
  }

  static Future<void> _ensureDiskCacheLoaded() async {
    final key = await _currentPrefsKey();
    if (_loadedFromDisk) return;
    _loadedFromDisk = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(key);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          for (final item in decoded) {
            if (item is Map) {
              final comm = _stripFakeLocalChannels(
                Community.fromJson(Map<String, dynamic>.from(item)),
              );
              if (comm.id.isNotEmpty &&
                  comm.isMember &&
                  !_cache.containsKey(comm.id)) {
                _cache[comm.id] = comm;
                unawaited(_syncCommunityToDb(comm));
              }
            }
          }
          final loadedChannelIds = <String>{
            for (final c in _cache.values)
              for (final ch in c.channels)
                if (ch.id.isNotEmpty) ch.id,
          };
          UnreadCountProvider.activeInstance?.pruneCommunityChannelIds(
            loadedChannelIds,
          );
        }
      }
    } catch (e) {
      debugPrint('[CommunityService] _ensureDiskCacheLoaded error: $e');
    }
  }

  static Future<void> _persistCacheToDisk() async {
    try {
      final key = await _currentPrefsKey();
      final prefs = await SharedPreferences.getInstance();
      final list =
          _cache.values.where((c) => c.isMember).map((c) => c.toJson()).toList();
      await prefs.setString(key, jsonEncode(list));
    } catch (e) {
      debugPrint('[CommunityService] _persistCacheToDisk error: $e');
    }
  }

  static Future<void> _syncCommunityToDb(Community c) async {
    if (!c.isMember) return;
    try {
      final db = AppDatabase();
      // Ensure individual community channels are never stored as standalone chats on the main screen
      for (final ch in c.channels) {
        if (ch.id.isNotEmpty) {
          unawaited(db.deleteChat(ch.id).catchError((_) {}));
        }
      }
      final activeVoice = c.activeVoiceCount;
      final subtitle = activeVoice > 0
          ? '🔊 $activeVoice в голосовом • ${c.memberCount} участн.'
          : (c.description.isNotEmpty
              ? c.description
              : '${c.memberCount} участн. • ${c.channels.length} кан.');
      final commChatId = 'community_${c.id}';
      final existingDbChat = await db.getChat(commChatId);
      final providerMarked =
          UnreadCountProvider.activeInstance?.isMarkedUnread(commChatId) ??
              false;
      final effectiveUnread =
          c.totalUnreadCount == 0 &&
                  (existingDbChat?.unreadCount == -1 || providerMarked)
              ? -1
              : c.totalUnreadCount;
      await db.saveChats([
        ChatsCompanion(
          chatId: Value(commChatId),
          chatType: const Value('community'),
          name: Value(c.name),
          avatarUrl: Value(c.avatarUrl),
          hasActiveCall: Value(activeVoice > 0),
          lastMessage: Value(subtitle),
          lastMessageTime: Value(c.createdAt.toIso8601String()),
          lastMessageType: const Value('text'),
          updatedAt: Value(c.createdAt.toIso8601String()),
          unreadCount: Value(effectiveUnread),
          unreadMentionsCount: Value(c.totalUnreadMentionsCount),
          unreadReactionsCount: Value(c.totalUnreadReactionsCount),
          otherUserId: Value(c.id),
        ),
      ]);
    } catch (_) {}
  }

  static Future<Map<String, String>> _headers() async {
    final token = await AuthService.getToken();
    return {
      'Content-Type': 'application/json',
      if (token != null && token.isNotEmpty) 'Authorization': 'Bearer $token',
    };
  }

  /// Lists all communities the current user belongs to (`GET /api/communities`).
  static Future<List<Community>> getCommunities() async {
    await _ensureDiskCacheLoaded();
    try {
      final response = await http.get(
        Uri.parse('${AppConfig.baseUrl}/api/communities'),
        headers: await _headers(),
      );
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        List<Community> serverList = const [];
        if (data is Map<String, dynamic> && data['communities'] is List) {
          serverList = (data['communities'] as List)
              .whereType<Map>()
              .map((m) => _stripFakeLocalChannels(
                    Community.fromJson(Map<String, dynamic>.from(m))
                        .copyWith(isMember: true),
                  ))
              .toList();
        } else if (data is List) {
          serverList = data
              .whereType<Map>()
              .map((m) => _stripFakeLocalChannels(
                    Community.fromJson(Map<String, dynamic>.from(m))
                        .copyWith(isMember: true),
                  ))
              .toList();
        }
        final serverIds = serverList.map((c) => c.id).toSet();
        // Remove any stale cached communities that the user is no longer a member of
        final staleIds =
            _cache.keys.where((id) => !serverIds.contains(id)).toList();
        for (final staleId in staleIds) {
          final prev = _cache.remove(staleId);
          unawaited(
            AppDatabase().deleteChat('community_$staleId').catchError((_) {}),
          );
          _clearRemovedCommunityState(
            staleId,
            previous: prev,
            notifyRevision: false,
          );
        }
        for (final c in serverList) {
          cacheCommunity(c, syncUnread: false);
        }
        final activeMembers = _cache.values.where((c) => c.isMember).toList();
        final activeIds = activeMembers.map((c) => 'community_${c.id}').toSet();
        final allChannelIds = <String>{
          for (final c in activeMembers)
            for (final ch in c.channels)
              if (ch.id.isNotEmpty) ch.id,
        };
        UnreadCountProvider.activeInstance?.pruneStaleCommunities(activeIds);
        UnreadCountProvider.activeInstance?.pruneCommunityChannelIds(
          allChannelIds,
        );
        for (final c in activeMembers) {
          _syncCommunityUnreadToProvider(c);
        }
        unreadRevision.value++;
        return activeMembers;
      }
    } catch (e) {
      debugPrint('[CommunityService] getCommunities error: $e');
    }
    return _cache.values.where((c) => c.isMember).toList();
  }

  /// Creates a new community (`POST /api/communities`).
  static Future<Community?> createCommunity({
    required String name,
    String description = '',
    String? avatarUrl,
    bool isPublic = true,
    bool skipDefaultChannels = false,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('${AppConfig.baseUrl}/api/communities'),
        headers: await _headers(),
        body: jsonEncode({
          'name': name,
          'description': description,
          'is_public': isPublic,
          'skip_default_channels': skipDefaultChannels,
          if (avatarUrl != null && avatarUrl.isNotEmpty) ...{
            'avatar_url': avatarUrl,
            'icon_url': avatarUrl,
          },
        }),
      );
      if (response.statusCode == 200 || response.statusCode == 201) {
        final data = jsonDecode(response.body);
        if (data is Map<String, dynamic>) {
          final map = data['community'] is Map<String, dynamic>
              ? data['community'] as Map<String, dynamic>
              : data;
          final comm = Community.fromJson(map).copyWith(isMember: true);
          cacheCommunity(comm);
          return comm;
        }
      }
    } catch (e) {
      debugPrint('[CommunityService] createCommunity error: $e');
    }
    return null;
  }

  /// Fetches full community details (`GET /api/communities/:communityId`).
  /// For non-members viewing a public community, returns the preview payload
  /// (`isMember == false`) WITHOUT adding it to the joined communities cache.
  static Future<Community?> getCommunity(String communityId) async {
    await _ensureDiskCacheLoaded();
    final cleanId = communityId.startsWith('community_')
        ? communityId.substring('community_'.length)
        : communityId;
    if (cleanId.startsWith('local_')) {
      return _cache[cleanId];
    }
    try {
      final response = await http.get(
        Uri.parse('${AppConfig.baseUrl}/api/communities/$cleanId'),
        headers: await _headers(),
      );
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data is Map<String, dynamic>) {
          final map = data['community'] is Map<String, dynamic>
              ? data['community'] as Map<String, dynamic>
              : data;
          final comm = _stripFakeLocalChannels(Community.fromJson(map));
          if (comm.isMember) {
            cacheCommunity(comm);
          } else {
            final prev = _cache.remove(cleanId);
            unawaited(_persistCacheToDisk());
            unawaited(
              AppDatabase().deleteChat('community_$cleanId').catchError((_) {}),
            );
            _clearRemovedCommunityState(cleanId, previous: prev);
          }
          return comm;
        }
      }
    } catch (e) {
      debugPrint('[CommunityService] getCommunity error: $e');
    }
    return _cache[cleanId];
  }

  /// Updates community metadata (`PATCH /api/communities/:communityId`).
  static Future<Community?> updateCommunity(
    String communityId, {
    String? name,
    String? description,
    String? avatarUrl,
    bool? isPublic,
  }) async {
    final cleanId = communityId.startsWith('community_')
        ? communityId.substring('community_'.length)
        : communityId;
    if (cleanId.startsWith('local_') && _cache.containsKey(cleanId)) {
      final updated = _cache[cleanId]!.copyWith(
        name: name,
        description: description,
        avatarUrl: avatarUrl,
        isPublic: isPublic,
      );
      cacheCommunity(updated);
      return updated;
    }
    try {
      final response = await http.patch(
        Uri.parse('${AppConfig.baseUrl}/api/communities/$cleanId'),
        headers: await _headers(),
        body: jsonEncode({
          if (name != null) 'name': name,
          if (description != null) 'description': description,
          if (isPublic != null) 'is_public': isPublic,
          if (avatarUrl != null) ...{
            'avatar_url': avatarUrl,
            'icon_url': avatarUrl,
          },
        }),
      );
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data is Map<String, dynamic>) {
          final map = data['community'] is Map<String, dynamic>
              ? data['community'] as Map<String, dynamic>
              : data;
          final comm = Community.fromJson(map);
          cacheCommunity(comm);
          return comm;
        }
      }
    } catch (e) {
      debugPrint('[CommunityService] updateCommunity error: $e');
    }
    if (_cache.containsKey(cleanId)) {
      final updated = _cache[cleanId]!.copyWith(
        name: name,
        description: description,
        avatarUrl: avatarUrl,
      );
      cacheCommunity(updated);
      return updated;
    }
    return null;
  }

  static MediaType _imageMediaType(String fileName) {
    final ext = path.extension(fileName).toLowerCase();
    switch (ext) {
      case '.png':
        return MediaType('image', 'png');
      case '.gif':
        return MediaType('image', 'gif');
      case '.webp':
        return MediaType('image', 'webp');
      default:
        return MediaType('image', 'jpeg');
    }
  }

  /// Uploads a new avatar image for a community (`POST /api/communities/:communityId/avatar`).
  static Future<Community?> uploadCommunityAvatar(
    String communityId,
    File file, {
    Uint8List? bytes,
    String? fileName,
    String? avatarCrop,
  }) async {
    final cleanId = communityId.startsWith('community_')
        ? communityId.substring('community_'.length)
        : communityId;
    if (cleanId.isEmpty) return null;

    try {
      final token = await AuthService.getToken();
      if (token == null || token.isEmpty) return null;

      final request = http.MultipartRequest(
        'POST',
        Uri.parse('${AppConfig.baseUrl}/api/communities/$cleanId/avatar'),
      );
      request.headers['Authorization'] = 'Bearer $token';
      if (avatarCrop != null && avatarCrop.trim().isNotEmpty) {
        request.fields['avatar_crop'] = avatarCrop.trim();
      }

      if (bytes != null) {
        final resolvedName = (fileName != null && fileName.trim().isNotEmpty)
            ? path.basename(fileName.trim())
            : (file.path.isNotEmpty
                ? path.basename(file.path)
                : 'avatar.jpg');
        request.files.add(
          http.MultipartFile.fromBytes(
            'avatar',
            bytes,
            filename: resolvedName,
            contentType: _imageMediaType(resolvedName),
          ),
        );
      } else {
        if (!await file.exists()) return null;
        final resolvedName = (fileName != null && fileName.trim().isNotEmpty)
            ? path.basename(fileName.trim())
            : path.basename(file.path);
        request.files.add(
          await http.MultipartFile.fromPath(
            'avatar',
            file.path,
            filename: resolvedName,
            contentType: _imageMediaType(resolvedName),
          ),
        );
      }

      final streamed = await request.send().timeout(
        const Duration(seconds: 60),
        onTimeout: () => throw TimeoutException('Upload timed out'),
      );
      final response = await http.Response.fromStream(streamed)
          .timeout(const Duration(seconds: 30));
      if (response.statusCode == 200 || response.statusCode == 201) {
        final decoded = jsonDecode(response.body);
        if (decoded is Map<String, dynamic>) {
          if (decoded['community'] is Map) {
            final comm = Community.fromJson(
              Map<String, dynamic>.from(decoded['community'] as Map),
            );
            cacheCommunity(comm);
            return comm;
          }
          final avatarUrl =
              (decoded['avatar_url'] ?? decoded['icon_url'])?.toString().trim();
          if (avatarUrl != null && avatarUrl.isNotEmpty) {
            final existing = _cache[cleanId];
            if (existing != null) {
              final updated = existing.copyWith(avatarUrl: avatarUrl);
              cacheCommunity(updated);
              return updated;
            }
            return await getCommunity(cleanId);
          }
        }
      }
    } catch (e) {
      debugPrint('[CommunityService] uploadCommunityAvatar error: $e');
    }
    return null;
  }

  /// Deletes the avatar of a community (`DELETE /api/communities/:communityId/avatar`).
  static Future<bool> deleteCommunityAvatar(String communityId) async {
    final cleanId = communityId.startsWith('community_')
        ? communityId.substring('community_'.length)
        : communityId;
    if (cleanId.isEmpty) return false;

    try {
      final response = await http.delete(
        Uri.parse('${AppConfig.baseUrl}/api/communities/$cleanId/avatar'),
        headers: await _headers(),
      );
      if (response.statusCode == 200) {
        final decoded = response.body.trim().isNotEmpty
            ? jsonDecode(response.body)
            : null;
        if (decoded is Map<String, dynamic> && decoded['community'] is Map) {
          final comm = Community.fromJson(
            Map<String, dynamic>.from(decoded['community'] as Map),
          );
          cacheCommunity(comm);
        } else if (_cache.containsKey(cleanId)) {
          final prev = _cache[cleanId]!;
          final clearedMap = prev.toJson()
            ..remove('avatar_url')
            ..remove('icon_url');
          final updated = Community.fromJson(clearedMap);
          cacheCommunity(updated);
        } else {
          try {
            await AppDatabase().updateChatAvatar('community_$cleanId', null);
          } catch (_) {}
        }
        return true;
      }
    } catch (e) {
      debugPrint('[CommunityService] deleteCommunityAvatar error: $e');
    }
    return false;
  }

  /// Deletes a community (`DELETE /api/communities/:communityId`).
  static Future<bool> deleteCommunity(String communityId) async {
    final cleanId = communityId.startsWith('community_')
        ? communityId.substring('community_'.length)
        : communityId;
    final prev = _cache.remove(cleanId);
    unawaited(_persistCacheToDisk());
    try {
      await AppDatabase().deleteChat('community_$cleanId');
    } catch (_) {}
    _clearRemovedCommunityState(cleanId, previous: prev);
    if (cleanId.startsWith('local_')) {
      return true;
    }
    try {
      final response = await http.delete(
        Uri.parse('${AppConfig.baseUrl}/api/communities/$cleanId'),
        headers: await _headers(),
      );
      return response.statusCode == 200 || response.statusCode == 404;
    } catch (e) {
      debugPrint('[CommunityService] deleteCommunity error: $e');
      return true;
    }
  }

  /// Joins a public community by ID (`POST /api/communities/:communityId/join`).
  static Future<Community?> joinCommunity(String communityId) async {
    final cleanId = communityId.startsWith('community_')
        ? communityId.substring('community_'.length)
        : communityId;
    try {
      final response = await http.post(
        Uri.parse('${AppConfig.baseUrl}/api/communities/$cleanId/join'),
        headers: await _headers(),
      );
      if (response.statusCode == 200 || response.statusCode == 201) {
        final data = jsonDecode(response.body);
        if (data is Map<String, dynamic>) {
          final map = data['community'] is Map<String, dynamic>
              ? data['community'] as Map<String, dynamic>
              : data;
          final comm =
              _stripFakeLocalChannels(Community.fromJson(map)).copyWith(
            isMember: true,
          );
          cacheCommunity(comm);
          return comm;
        }
      }
    } catch (e) {
      debugPrint('[CommunityService] joinCommunity error: $e');
    }
    return null;
  }

  /// Leaves a community (`POST /api/communities/:communityId/leave`).
  static Future<bool> leaveCommunity(String communityId) async {
    final cleanId = communityId.startsWith('community_')
        ? communityId.substring('community_'.length)
        : communityId;
    try {
      final response = await http.post(
        Uri.parse('${AppConfig.baseUrl}/api/communities/$cleanId/leave'),
        headers: await _headers(),
      );
      if (response.statusCode == 200) {
        final prev = _cache.remove(cleanId);
        unawaited(_persistCacheToDisk());
        try {
          await AppDatabase().deleteChat('community_$cleanId');
        } catch (_) {}
        _clearRemovedCommunityState(cleanId, previous: prev);
        return true;
      }
    } catch (e) {
      debugPrint('[CommunityService] leaveCommunity error: $e');
    }
    return false;
  }

  /// Joins a community via invite code (`POST /api/communities/join/:code`).
  static Future<Community?> joinByCode(String code) async {
    try {
      final response = await http.post(
        Uri.parse('${AppConfig.baseUrl}/api/communities/join/$code'),
        headers: await _headers(),
      );
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data is Map<String, dynamic>) {
          final map = data['community'] is Map<String, dynamic>
              ? data['community'] as Map<String, dynamic>
              : data;
          final comm =
              _stripFakeLocalChannels(Community.fromJson(map)).copyWith(
            isMember: true,
          );
          cacheCommunity(comm);
          return comm;
        }
      }
    } catch (e) {
      debugPrint('[CommunityService] joinByCode error: $e');
    }
    return null;
  }

  /// Creates a category (`POST /api/communities/:communityId/categories`).
  static Future<CommunityCategory?> createCategory(
    String communityId, {
    required String name,
    int position = 0,
  }) async {
    try {
      final response = await http.post(
        Uri.parse(
          '${AppConfig.baseUrl}/api/communities/$communityId/categories',
        ),
        headers: await _headers(),
        body: jsonEncode({'name': name, 'position': position}),
      );
      if (response.statusCode == 200 || response.statusCode == 201) {
        final data = jsonDecode(response.body);
        if (data is Map<String, dynamic>) {
          final map = data['category'] is Map<String, dynamic>
              ? data['category'] as Map<String, dynamic>
              : data;
          return CommunityCategory.fromJson(map);
        }
      }
    } catch (e) {
      debugPrint('[CommunityService] createCategory error: $e');
    }
    return null;
  }

  /// Updates a category (`PATCH /api/communities/:communityId/categories/:categoryId`).
  static Future<bool> updateCategory(
    String communityId,
    String categoryId, {
    String? name,
    int? position,
    bool? isPrivate,
  }) async {
    try {
      final response = await http.patch(
        Uri.parse(
          '${AppConfig.baseUrl}/api/communities/$communityId/categories/$categoryId',
        ),
        headers: await _headers(),
        body: jsonEncode({
          if (name != null) 'name': name,
          if (position != null) 'position': position,
          if (isPrivate != null) 'is_private': isPrivate,
        }),
      );
      return response.statusCode == 200;
    } catch (e) {
      debugPrint('[CommunityService] updateCategory error: $e');
      return false;
    }
  }

  /// Deletes a category (`DELETE /api/communities/:communityId/categories/:categoryId`).
  static Future<bool> deleteCategory(
    String communityId,
    String categoryId,
  ) async {
    try {
      final response = await http.delete(
        Uri.parse(
          '${AppConfig.baseUrl}/api/communities/$communityId/categories/$categoryId',
        ),
        headers: await _headers(),
      );
      return response.statusCode == 200;
    } catch (e) {
      debugPrint('[CommunityService] deleteCategory error: $e');
      return false;
    }
  }

  /// Creates a channel inside a community (`POST /api/communities/:communityId/channels`).
  static Future<CommunityChannel?> createChannel(
    String communityId, {
    required String name,
    String channelType = 'text', // 'text' | 'voice' | 'stage' | 'announcement'
    String? categoryId,
    String topic = '',
  }) async {
    try {
      final parsedCatId =
          categoryId != null ? int.tryParse(categoryId.trim()) : null;
      final response = await http.post(
        Uri.parse('${AppConfig.baseUrl}/api/communities/$communityId/channels'),
        headers: await _headers(),
        body: jsonEncode({
          'name': name,
          'channel_kind': channelType,
          'channel_type': channelType,
          'type': channelType,
          if (parsedCatId != null)
            'category_id': parsedCatId
          else if (categoryId != null && categoryId.isNotEmpty)
            'category_id': categoryId,
          if (topic.isNotEmpty) ...{
            'topic': topic,
            'description': topic,
          },
        }),
      );
      if (response.statusCode == 200 || response.statusCode == 201) {
        final data = jsonDecode(response.body);
        if (data is Map<String, dynamic>) {
          final map = data['channel'] is Map<String, dynamic>
              ? data['channel'] as Map<String, dynamic>
              : data;
          return CommunityChannel.fromJson(map);
        }
      }
    } catch (e) {
      debugPrint('[CommunityService] createChannel error: $e');
    }
    return null;
  }

  /// Updates a channel inside a community (`PATCH /api/communities/:communityId/channels/:chatId`).
  static Future<CommunityChannel?> updateChannel(
    String communityId,
    String chatId, {
    String? name,
    String? topic,
    String? categoryId,
    bool clearCategory = false,
    String? channelType,
    int? position,
    int? slowModeSeconds,
    int? voiceBitrateKbps,
    int? voiceUserLimit,
  }) async {
    try {
      final parsedCatId =
          categoryId != null ? int.tryParse(categoryId.trim()) : null;
      final response = await http.patch(
        Uri.parse('${AppConfig.baseUrl}/api/communities/$communityId/channels/$chatId'),
        headers: await _headers(),
        body: jsonEncode({
          if (name != null) 'name': name,
          if (topic != null) ...{
            'topic': topic,
            'description': topic,
          },
          if (clearCategory)
            'category_id': 0
          else if (parsedCatId != null)
            'category_id': parsedCatId,
          if (channelType != null) 'channel_kind': channelType,
          if (position != null) 'position': position,
          if (slowModeSeconds != null) 'slow_mode_seconds': slowModeSeconds,
          if (voiceBitrateKbps != null) 'voice_bitrate_kbps': voiceBitrateKbps,
          if (voiceUserLimit != null) 'voice_user_limit': voiceUserLimit,
        }),
      );
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data is Map<String, dynamic>) {
          final map = data['channel'] is Map<String, dynamic>
              ? data['channel'] as Map<String, dynamic>
              : data;
          return CommunityChannel.fromJson(map);
        }
      }
    } catch (e) {
      debugPrint('[CommunityService] updateChannel error: $e');
    }
    return null;
  }

  /// Reorders channels inside a community (`PATCH /api/communities/:communityId/channels/reorder`).
  static Future<bool> reorderChannels(
    String communityId,
    List<({String chatId, String? categoryId, int position})> items,
  ) async {
    try {
      final payload = items
          .map(
            (e) => {
              'chat_id': int.tryParse(e.chatId) ?? 0,
              'category_id':
                  e.categoryId != null ? int.tryParse(e.categoryId!) : null,
              'position': e.position,
            },
          )
          .where((e) => (e['chat_id'] as int) > 0)
          .toList();
      final response = await http.patch(
        Uri.parse(
          '${AppConfig.baseUrl}/api/communities/$communityId/channels/reorder',
        ),
        headers: await _headers(),
        body: jsonEncode({'channels': payload}),
      );
      return response.statusCode == 200;
    } catch (e) {
      debugPrint('[CommunityService] reorderChannels error: $e');
      return false;
    }
  }

  /// Deletes a channel inside a community (`DELETE /api/communities/:communityId/channels/:chatId`).
  static Future<bool> deleteChannel(String communityId, String chatId) async {
    try {
      final response = await http.delete(
        Uri.parse('${AppConfig.baseUrl}/api/communities/$communityId/channels/$chatId'),
        headers: await _headers(),
      );
      return response.statusCode == 200;
    } catch (e) {
      debugPrint('[CommunityService] deleteChannel error: $e');
      return false;
    }
  }

  /// Lists roles (`GET /api/communities/:communityId/roles`).
  static Future<List<CommunityRole>> getRoles(String communityId) async {
    try {
      final response = await http.get(
        Uri.parse('${AppConfig.baseUrl}/api/communities/$communityId/roles'),
        headers: await _headers(),
      );
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data is Map<String, dynamic> && data['roles'] is List) {
          return (data['roles'] as List)
              .whereType<Map<String, dynamic>>()
              .map(CommunityRole.fromJson)
              .toList();
        }
      }
    } catch (e) {
      debugPrint('[CommunityService] getRoles error: $e');
    }
    return const [];
  }

  /// Creates a role (`POST /api/communities/:communityId/roles`).
  static Future<CommunityRole?> createRole(
    String communityId, {
    required String name,
    String colorHex = '#5C6BC0',
    int position = 1,
    int permissions = 0,
    bool isHoisted = false,
    bool isMentionable = true,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('${AppConfig.baseUrl}/api/communities/$communityId/roles'),
        headers: await _headers(),
        body: jsonEncode({
          'name': name,
          'color': colorHex,
          'position': position,
          'permissions': permissions,
          'is_hoisted': isHoisted,
          'is_mentionable': isMentionable,
        }),
      );
      if (response.statusCode == 200 || response.statusCode == 201) {
        final data = jsonDecode(response.body);
        if (data is Map<String, dynamic>) {
          final map = data['role'] is Map<String, dynamic>
              ? data['role'] as Map<String, dynamic>
              : data;
          return CommunityRole.fromJson(map);
        }
      }
    } catch (e) {
      debugPrint('[CommunityService] createRole error: $e');
    }
    return null;
  }

  /// Updates a role (`PATCH /api/communities/:communityId/roles/:roleId`).
  static Future<CommunityRole?> updateRole(
    String communityId,
    String roleId, {
    String? name,
    String? colorHex,
    int? position,
    int? permissions,
    bool? isHoisted,
    bool? isMentionable,
  }) async {
    try {
      final response = await http.patch(
        Uri.parse(
          '${AppConfig.baseUrl}/api/communities/$communityId/roles/$roleId',
        ),
        headers: await _headers(),
        body: jsonEncode({
          if (name != null) 'name': name,
          if (colorHex != null) 'color': colorHex,
          if (position != null) 'position': position,
          if (permissions != null) 'permissions': permissions,
          if (isHoisted != null) 'is_hoisted': isHoisted,
          if (isMentionable != null) 'is_mentionable': isMentionable,
        }),
      );
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data is Map<String, dynamic>) {
          if (data['role'] is Map<String, dynamic>) {
            return CommunityRole.fromJson(data['role'] as Map<String, dynamic>);
          }
          return CommunityRole(
            id: roleId,
            communityId: communityId,
            name: name ?? 'Роль',
            colorHex: colorHex ?? '#5C6BC0',
            permissions: permissions ?? 0,
          );
        }
      }
    } catch (e) {
      debugPrint('[CommunityService] updateRole error: $e');
    }
    return null;
  }

  /// Deletes a role (`DELETE /api/communities/:communityId/roles/:roleId`).
  static Future<bool> deleteRole(String communityId, String roleId) async {
    try {
      final response = await http.delete(
        Uri.parse(
          '${AppConfig.baseUrl}/api/communities/$communityId/roles/$roleId',
        ),
        headers: await _headers(),
      );
      return response.statusCode == 200;
    } catch (e) {
      debugPrint('[CommunityService] deleteRole error: $e');
      return false;
    }
  }

  /// Lists community members (`GET /api/communities/:communityId/members`).
  static Future<List<CommunityMember>> getMembers(String communityId) async {
    try {
      final response = await http.get(
        Uri.parse('${AppConfig.baseUrl}/api/communities/$communityId/members'),
        headers: await _headers(),
      );
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data is Map<String, dynamic> && data['members'] is List) {
          final members = (data['members'] as List)
              .whereType<Map>()
              .map((m) => CommunityMember.fromJson(Map<String, dynamic>.from(m)))
              .toList();
          if (members.isNotEmpty) {
            PresenceStore.instance.ingestBatch(
              members
                  .where((m) => m.userId.isNotEmpty)
                  .map(
                    (m) => (
                      userId: m.userId,
                      isOnline: m.isOnline,
                      lastSeen: m.lastSeen,
                      lastSeenStatus: m.lastSeenStatus,
                      isBot: m.isBot,
                    ),
                  ),
            );
          }
          return members;
        }
      }
    } catch (e) {
      debugPrint('[CommunityService] getMembers error: $e');
    }
    return const [];
  }

  /// Assigns roles to a community member (`PUT /api/communities/:communityId/members/:userId/roles`).
  static Future<bool> setMemberRoles(
    String communityId,
    String userId,
    List<String> roleIds,
  ) async {
    try {
      final intIds = roleIds
          .map((id) => int.tryParse(id))
          .whereType<int>()
          .toList();
      final response = await http.put(
        Uri.parse(
          '${AppConfig.baseUrl}/api/communities/$communityId/members/$userId/roles',
        ),
        headers: await _headers(),
        body: jsonEncode({'role_ids': intIds}),
      );
      return response.statusCode == 200;
    } catch (e) {
      debugPrint('[CommunityService] setMemberRoles error: $e');
      return false;
    }
  }

  /// Kicks a member from the community (`POST /api/communities/:communityId/members/:userId/kick`).
  static Future<bool> kickMember(String communityId, String userId) async {
    try {
      final response = await http.post(
        Uri.parse(
          '${AppConfig.baseUrl}/api/communities/$communityId/members/$userId/kick',
        ),
        headers: await _headers(),
      );
      return response.statusCode == 200;
    } catch (e) {
      debugPrint('[CommunityService] kickMember error: $e');
      return false;
    }
  }

  /// Bans a member from the community (`POST /api/communities/:communityId/members/:userId/ban`).
  static Future<bool> banMember(
    String communityId,
    String userId, {
    String reason = '',
  }) async {
    try {
      final response = await http.post(
        Uri.parse(
          '${AppConfig.baseUrl}/api/communities/$communityId/members/$userId/ban',
        ),
        headers: await _headers(),
        body: jsonEncode({'reason': reason}),
      );
      return response.statusCode == 200;
    } catch (e) {
      debugPrint('[CommunityService] banMember error: $e');
      return false;
    }
  }

  /// Generates an invite code (`POST /api/communities/:communityId/invites`).
  static Future<String?> createInviteCode(String communityId) async {
    try {
      final response = await http.post(
        Uri.parse('${AppConfig.baseUrl}/api/communities/$communityId/invites'),
        headers: await _headers(),
        body: jsonEncode({'max_uses': 0, 'expires_in_seconds': 604800}),
      );
      if (response.statusCode == 200 || response.statusCode == 201) {
        final data = jsonDecode(response.body);
        if (data is Map<String, dynamic>) {
          return (data['code'] ?? data['invite_code'])?.toString();
        }
      }
    } catch (e) {
      debugPrint('[CommunityService] createInviteCode error: $e');
    }
    return null;
  }

  /// Lists soundboard sounds for community (`GET /api/communities/:communityId/soundboard`).
  static Future<List<SoundboardItem>> getSoundboardSounds(String communityId) async {
    try {
      final response = await http.get(
        Uri.parse('${AppConfig.baseUrl}/api/communities/$communityId/soundboard'),
        headers: await _headers(),
      );
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data is Map<String, dynamic> && data['sounds'] is List) {
          return (data['sounds'] as List)
              .whereType<Map>()
              .map((s) => SoundboardItem.fromJson(Map<String, dynamic>.from(s)))
              .toList();
        }
      }
    } catch (e) {
      debugPrint('[CommunityService] getSoundboardSounds error: $e');
    }
    return [];
  }

  /// Creates a custom soundboard clip (`POST /api/communities/:communityId/soundboard`).
  static Future<SoundboardItem?> createSoundboardSound(
    String communityId, {
    required String name,
    required String fileUrl,
    String emoji = '🔊',
    int durationMs = 2000,
    double volume = 1.0,
  }) async {
    try {
      final response = await http.post(
        Uri.parse('${AppConfig.baseUrl}/api/communities/$communityId/soundboard'),
        headers: await _headers(),
        body: jsonEncode({
          'name': name,
          'emoji': emoji,
          'file_url': fileUrl,
          'duration_ms': durationMs,
          'volume': volume,
        }),
      );
      if (response.statusCode == 200 || response.statusCode == 201) {
        final data = jsonDecode(response.body);
        if (data is Map<String, dynamic>) {
          final map = data['sound'] is Map
              ? Map<String, dynamic>.from(data['sound'] as Map)
              : data;
          return SoundboardItem.fromJson(map);
        }
      }
    } catch (e) {
      debugPrint('[CommunityService] createSoundboardSound error: $e');
    }
    return null;
  }

  /// Deletes a custom soundboard clip (`DELETE /api/communities/:communityId/soundboard/:soundId`).
  static Future<bool> deleteSoundboardSound(
    String communityId,
    String soundId,
  ) async {
    try {
      final response = await http.delete(
        Uri.parse(
          '${AppConfig.baseUrl}/api/communities/$communityId/soundboard/$soundId',
        ),
        headers: await _headers(),
      );
      return response.statusCode == 200;
    } catch (e) {
      debugPrint('[CommunityService] deleteSoundboardSound error: $e');
      return false;
    }
  }

  /// Fetches channel permission overwrites (`GET /api/communities/:communityId/channels/:chatId/overwrites`).
  static Future<List<CommunityPermissionOverwrite>> getChannelOverwrites(
    String communityId,
    String chatId,
  ) async {
    try {
      final response = await http.get(
        Uri.parse(
          '${AppConfig.baseUrl}/api/communities/$communityId/channels/$chatId/overwrites',
        ),
        headers: await _headers(),
      );
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data is Map<String, dynamic> && data['overwrites'] is List) {
          return (data['overwrites'] as List)
              .whereType<Map>()
              .map(
                (m) => CommunityPermissionOverwrite.fromJson(
                  Map<String, dynamic>.from(m),
                ),
              )
              .toList();
        }
      }
    } catch (e) {
      debugPrint('[CommunityService] getChannelOverwrites error: $e');
    }
    return const [];
  }

  /// Replaces channel permission overwrites (`PUT /api/communities/:communityId/channels/:chatId/overwrites`).
  static Future<bool> setChannelOverwrites(
    String communityId,
    String chatId,
    List<CommunityPermissionOverwrite> overwrites,
  ) async {
    try {
      final response = await http.put(
        Uri.parse(
          '${AppConfig.baseUrl}/api/communities/$communityId/channels/$chatId/overwrites',
        ),
        headers: await _headers(),
        body: jsonEncode({
          'overwrites': overwrites.map((o) => o.toJson()).toList(),
        }),
      );
      return response.statusCode == 200;
    } catch (e) {
      debugPrint('[CommunityService] setChannelOverwrites error: $e');
      return false;
    }
  }

  /// Fetches category permission overwrites (`GET /api/communities/:communityId/categories/:categoryId/overwrites`).
  static Future<List<CommunityPermissionOverwrite>> getCategoryOverwrites(
    String communityId,
    String categoryId,
  ) async {
    try {
      final response = await http.get(
        Uri.parse(
          '${AppConfig.baseUrl}/api/communities/$communityId/categories/$categoryId/overwrites',
        ),
        headers: await _headers(),
      );
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data is Map<String, dynamic> && data['overwrites'] is List) {
          return (data['overwrites'] as List)
              .whereType<Map>()
              .map(
                (m) => CommunityPermissionOverwrite.fromJson(
                  Map<String, dynamic>.from(m),
                ),
              )
              .toList();
        }
      }
    } catch (e) {
      debugPrint('[CommunityService] getCategoryOverwrites error: $e');
    }
    return const [];
  }

  /// Replaces category permission overwrites (`PUT /api/communities/:communityId/categories/:categoryId/overwrites`).
  static Future<bool> setCategoryOverwrites(
    String communityId,
    String categoryId,
    List<CommunityPermissionOverwrite> overwrites,
  ) async {
    try {
      final response = await http.put(
        Uri.parse(
          '${AppConfig.baseUrl}/api/communities/$communityId/categories/$categoryId/overwrites',
        ),
        headers: await _headers(),
        body: jsonEncode({
          'overwrites': overwrites.map((o) => o.toJson()).toList(),
        }),
      );
      return response.statusCode == 200;
    } catch (e) {
      debugPrint('[CommunityService] setCategoryOverwrites error: $e');
      return false;
    }
  }

  /// Lists banned community members (`GET /api/communities/:communityId/bans`).
  static Future<List<CommunityBan>> getBans(String communityId) async {
    try {
      final response = await http.get(
        Uri.parse('${AppConfig.baseUrl}/api/communities/$communityId/bans'),
        headers: await _headers(),
      );
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data is Map<String, dynamic> && data['bans'] is List) {
          return (data['bans'] as List)
              .whereType<Map>()
              .map(
                (m) => CommunityBan.fromJson(Map<String, dynamic>.from(m)),
              )
              .toList();
        }
      }
    } catch (e) {
      debugPrint('[CommunityService] getBans error: $e');
    }
    return const [];
  }

  /// Unbans a user from the community (`DELETE /api/communities/:communityId/members/:userId/ban`).
  static Future<bool> unbanMember(String communityId, String userId) async {
    try {
      final response = await http.delete(
        Uri.parse(
          '${AppConfig.baseUrl}/api/communities/$communityId/members/$userId/ban',
        ),
        headers: await _headers(),
      );
      return response.statusCode == 200;
    } catch (e) {
      debugPrint('[CommunityService] unbanMember error: $e');
      return false;
    }
  }

  /// Lists invites for a community (`GET /api/communities/:communityId/invites`).
  static Future<List<CommunityInvite>> listInvites(String communityId) async {
    try {
      final response = await http.get(
        Uri.parse('${AppConfig.baseUrl}/api/communities/$communityId/invites'),
        headers: await _headers(),
      );
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data is Map<String, dynamic> && data['invites'] is List) {
          return (data['invites'] as List)
              .whereType<Map>()
              .map(
                (m) => CommunityInvite.fromJson(Map<String, dynamic>.from(m)),
              )
              .toList();
        }
      }
    } catch (e) {
      debugPrint('[CommunityService] listInvites error: $e');
    }
    return const [];
  }

  /// Revokes an invite (`DELETE /api/communities/:communityId/invites/:inviteId`).
  static Future<bool> deleteInvite(String communityId, String inviteId) async {
    try {
      final response = await http.delete(
        Uri.parse(
          '${AppConfig.baseUrl}/api/communities/$communityId/invites/$inviteId',
        ),
        headers: await _headers(),
      );
      return response.statusCode == 200;
    } catch (e) {
      debugPrint('[CommunityService] deleteInvite error: $e');
      return false;
    }
  }
}
