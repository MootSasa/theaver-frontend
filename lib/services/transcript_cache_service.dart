import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/app_config.dart';
import 'chat_service.dart';
import 'database/app_database.dart';
import 'media_cache_manager.dart';

class _TranscriptCacheEntry {
  final String text;
  final String? language;
  final String? mediaKey;

  const _TranscriptCacheEntry({
    required this.text,
    this.language,
    this.mediaKey,
  });

  Map<String, dynamic> toJson() => <String, dynamic>{
        't': text,
        if (language != null && language!.isNotEmpty) 'l': language,
        if (mediaKey != null && mediaKey!.isNotEmpty) 'm': mediaKey,
      };

  static _TranscriptCacheEntry? fromJson(dynamic raw) {
    if (raw is String) {
      final clean = raw.trim();
      if (clean.isEmpty) return null;
      return _TranscriptCacheEntry(text: clean);
    }
    if (raw is Map) {
      final text = (raw['t'] ?? raw['text'] ?? '').toString().trim();
      if (text.isEmpty) return null;
      final langRaw = (raw['l'] ?? raw['lang'] ?? raw['language'] ?? '')
          .toString()
          .trim()
          .toLowerCase();
      final mediaRaw = (raw['m'] ?? raw['media_key'] ?? '').toString().trim();
      return _TranscriptCacheEntry(
        text: text,
        language: langRaw.isNotEmpty ? langRaw : null,
        mediaKey: mediaRaw.isNotEmpty ? mediaRaw : null,
      );
    }
    return null;
  }
}

/// Account-scoped persistent LRU cache for voice and video-note transcriptions.
///
/// Keyed by `messageId` with a secondary canonical remote-media index so
/// reopening a chat, restarting the app, or encountering a forwarded copy of
/// an already-transcribed audio/video note resolves instantaneously without
/// redundant network or Whisper requests.
///
/// Ephemeral messages (`isViewOnce`, `isBurned`, `ttlSeconds > 0`, or non-empty
/// `expiresAt`) MUST NEVER be read from or persisted into this cache.
class TranscriptCacheService {
  static final TranscriptCacheService instance =
      TranscriptCacheService._internal();
  factory TranscriptCacheService() => instance;
  TranscriptCacheService._internal();

  static const int maxEntries = 500;
  static String _prefsKeyFor(String uid) => 'voice_transcripts_lru_v1_$uid';

  final Map<String, _TranscriptCacheEntry> _entriesByMsgId =
      <String, _TranscriptCacheEntry>{};
  final Map<String, String> _msgIdByMediaKey = <String, String>{};

  bool _initialized = false;
  String? _activeUserId;
  int _accountEpoch = 0;
  Future<void>? _inFlightInit;
  Timer? _persistDebounce;

  /// Returns whether a [Message] is eligible for local transcript caching.
  /// Strictly rejects view-once, burned, TTL, and expiring messages.
  static bool isMessageCacheable(Message message) {
    if (message.isViewOnce || message.isBurned || message.ttlSeconds > 0) {
      return false;
    }
    final exp = message.expiresAt?.trim();
    if (exp != null && exp.isNotEmpty) {
      return false;
    }
    return true;
  }

  static const Set<String> _volatileAuthQueryParams = <String>{
    'token',
    'access_token',
    'auth',
    'sig',
    'signature',
    'expires',
    'exp',
  };

  /// Derives a stable canonical cache key for remote server media URLs.
  /// Returns `null` for empty strings or local filesystem paths.
  static String? canonicalRemoteMediaKey(String? rawUrl) {
    final trimmed = rawUrl?.trim() ?? '';
    if (trimmed.isEmpty || AppConfig.isLocalFilePath(trimmed)) {
      return null;
    }
    final isRemote = trimmed.startsWith('http://') ||
        trimmed.startsWith('https://') ||
        trimmed.startsWith('/api/') ||
        trimmed.startsWith('/media/') ||
        trimmed.startsWith('/uploads/');
    if (!isRemote) {
      return null;
    }
    final key = MediaCacheManager.instance.canonicalCacheKey(trimmed).trim();
    if (key.isEmpty || key.startsWith('local:')) {
      return null;
    }
    if (key.startsWith('url:')) {
      final uri = Uri.tryParse(key.substring(4));
      if (uri != null && uri.queryParametersAll.isNotEmpty) {
        final filtered = <String, List<String>>{};
        uri.queryParametersAll.forEach((k, values) {
          if (!_volatileAuthQueryParams.contains(k.toLowerCase())) {
            filtered[k] = values;
          }
        });
        final normalized = Uri(
          scheme: uri.scheme,
          userInfo: uri.userInfo,
          host: uri.host,
          port: uri.hasPort ? uri.port : null,
          path: uri.path,
          queryParameters: filtered.isEmpty ? null : filtered,
        );
        return 'url:${normalized.toString()}';
      }
    }
    return key;
  }

  String _resolveUserId([String? explicit]) {
    final cleanExplicit = explicit?.trim() ?? '';
    if (cleanExplicit.isNotEmpty) return cleanExplicit;
    final dbUid = AppDatabase.activeUserId.trim();
    if (dbUid.isNotEmpty && dbUid != 'default') return dbUid;
    return _activeUserId ?? 'default';
  }

  Future<void> init({String? userId}) {
    final uid = _resolveUserId(userId);
    if (_initialized && _activeUserId == uid) {
      return _inFlightInit ?? Future<void>.value();
    }
    if (_activeUserId != null && _activeUserId != uid) {
      _accountEpoch++;
      _persistDebounce?.cancel();
      _persistDebounce = null;
      _entriesByMsgId.clear();
      _msgIdByMediaKey.clear();
    }
    _initialized = true;
    _activeUserId = uid;
    final epoch = _accountEpoch;

    final future = _loadFromDisk(uid, epoch);
    _inFlightInit = future;
    return future.whenComplete(() {
      if (identical(_inFlightInit, future)) {
        _inFlightInit = null;
      }
    });
  }

  Future<void> _loadFromDisk(String uid, int epoch) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (epoch != _accountEpoch || _activeUserId != uid) {
        return;
      }
      final raw = prefs.getString(_prefsKeyFor(uid));
      if (raw == null || raw.isEmpty) return;

      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;

      // Preserve any live entries added before disk hydration completed as MRU.
      final liveEntries = Map<String, _TranscriptCacheEntry>.from(_entriesByMsgId);
      _entriesByMsgId.clear();
      _msgIdByMediaKey.clear();

      decoded.forEach((key, value) {
        if (_entriesByMsgId.length >= maxEntries) return;
        final msgId = key?.toString().trim() ?? '';
        if (msgId.isEmpty) return;
        final parsed = _TranscriptCacheEntry.fromJson(value);
        if (parsed == null) return;
        _insertInternal(msgId, parsed);
      });

      liveEntries.forEach(_insertInternal);
    } catch (e) {
      debugPrint('[TranscriptCacheService] Failed to load cache: $e');
    }
  }

  /// Returns `true` when disk cache hydration for [userId] has already completed
  /// so callers can rely on synchronous [getSync] without an async hop.
  bool isReadyFor([String? userId]) {
    final uid = _resolveUserId(userId);
    return _initialized && _activeUserId == uid && _inFlightInit == null;
  }

  _TranscriptCacheEntry? _lookupSync({
    required String messageId,
    String? mediaUrl,
  }) {
    final cleanId = messageId.trim();
    if (cleanId.isNotEmpty) {
      final entry = _entriesByMsgId.remove(cleanId);
      if (entry != null) {
        _entriesByMsgId[cleanId] = entry;
        return entry;
      }
    }

    final mediaKey = canonicalRemoteMediaKey(mediaUrl);
    if (mediaKey != null) {
      final linkedMsgId = _msgIdByMediaKey[mediaKey];
      if (linkedMsgId != null) {
        final entry = _entriesByMsgId.remove(linkedMsgId);
        if (entry != null) {
          _entriesByMsgId[linkedMsgId] = entry;
          return entry;
        }
        _msgIdByMediaKey.remove(mediaKey);
      }
    }
    return null;
  }

  /// Synchronous lookup from the in-memory LRU cache.
  /// Returns `null` on miss or before [init] has hydrated disk state.
  String? getSync({
    required String messageId,
    String? mediaUrl,
  }) =>
      _lookupSync(messageId: messageId, mediaUrl: mediaUrl)?.text;

  /// Synchronous lookup returning both cached text and detected language code.
  ({String text, String? language})? getEntrySync({
    required String messageId,
    String? mediaUrl,
  }) {
    final entry = _lookupSync(messageId: messageId, mediaUrl: mediaUrl);
    if (entry == null) return null;
    return (text: entry.text, language: entry.language);
  }

  /// Ensures disk state is hydrated for the active account, then looks up the
  /// cached transcript by `messageId` or canonical remote `mediaUrl`.
  Future<String?> get({
    required String messageId,
    String? mediaUrl,
    String? userId,
  }) async {
    final entry = await getEntry(
      messageId: messageId,
      mediaUrl: mediaUrl,
      userId: userId,
    );
    return entry?.text;
  }

  /// Ensures disk state is hydrated and returns both cached text and language code.
  Future<({String text, String? language})?> getEntry({
    required String messageId,
    String? mediaUrl,
    String? userId,
  }) async {
    final uid = _resolveUserId(userId);
    if (!_initialized || _activeUserId != uid || _inFlightInit != null) {
      await init(userId: uid);
    }
    return getEntrySync(messageId: messageId, mediaUrl: mediaUrl);
  }

  /// Stores a verified non-empty transcript in memory and schedules a
  /// debounced disk write to `SharedPreferences`.
  void put({
    required String messageId,
    String? mediaUrl,
    required String text,
    String? language,
    String? userId,
  }) {
    final cleanId = messageId.trim();
    final cleanText = text.trim();
    if (cleanId.isEmpty || cleanText.isEmpty) return;

    final uid = _resolveUserId(userId);
    if (_activeUserId != null && _activeUserId != uid) {
      _accountEpoch++;
      _persistDebounce?.cancel();
      _persistDebounce = null;
      _entriesByMsgId.clear();
      _msgIdByMediaKey.clear();
      _initialized = false;
    }
    _activeUserId = uid;

    final cleanLang = language?.trim().toLowerCase();
    final mediaKey = canonicalRemoteMediaKey(mediaUrl);
    _insertInternal(
      cleanId,
      _TranscriptCacheEntry(
        text: cleanText,
        language: (cleanLang != null && cleanLang.isNotEmpty) ? cleanLang : null,
        mediaKey: mediaKey,
      ),
    );
    _schedulePersist(uid, _accountEpoch);
  }

  void _insertInternal(String msgId, _TranscriptCacheEntry entry) {
    final prev = _entriesByMsgId.remove(msgId);
    if (prev?.mediaKey != null &&
        _msgIdByMediaKey[prev!.mediaKey!] == msgId) {
      _msgIdByMediaKey.remove(prev.mediaKey!);
    }

    _entriesByMsgId[msgId] = entry;
    if (entry.mediaKey != null && entry.mediaKey!.isNotEmpty) {
      _msgIdByMediaKey[entry.mediaKey!] = msgId;
    }

    while (_entriesByMsgId.length > maxEntries) {
      final oldestId = _entriesByMsgId.keys.first;
      final evicted = _entriesByMsgId.remove(oldestId);
      if (evicted?.mediaKey != null &&
          _msgIdByMediaKey[evicted!.mediaKey!] == oldestId) {
        _msgIdByMediaKey.remove(evicted.mediaKey!);
      }
    }
  }

  void _schedulePersist(String uid, int epoch) {
    _persistDebounce?.cancel();
    _persistDebounce = Timer(const Duration(milliseconds: 250), () {
      unawaited(_persistNow(uid, epoch));
    });
  }

  Future<void> _persistNow(String uid, int epoch) async {
    if (epoch != _accountEpoch || _activeUserId != uid) return;
    try {
      final snapshot = <String, dynamic>{};
      _entriesByMsgId.forEach((key, value) {
        snapshot[key] = value.toJson();
      });
      final prefs = await SharedPreferences.getInstance();
      if (epoch != _accountEpoch || _activeUserId != uid) return;
      await prefs.setString(_prefsKeyFor(uid), jsonEncode(snapshot));
    } catch (e) {
      debugPrint('[TranscriptCacheService] Failed to persist LRU: $e');
    }
  }

  /// Clears in-memory state immediately (called on logout / account switch).
  void clearMemory() {
    _accountEpoch++;
    _persistDebounce?.cancel();
    _persistDebounce = null;
    _entriesByMsgId.clear();
    _msgIdByMediaKey.clear();
    _initialized = false;
    _activeUserId = null;
    _inFlightInit = null;
  }

  /// Removes persisted transcript cache for a specific account from disk.
  Future<void> clearUserDisk(String userId) async {
    final cleanUid = userId.trim();
    if (cleanUid.isEmpty) return;
    if (_activeUserId == cleanUid) {
      clearMemory();
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_prefsKeyFor(cleanUid));
    } catch (_) {}
  }

  @visibleForTesting
  int get length => _entriesByMsgId.length;

  @visibleForTesting
  Future<void> flushForTest() async {
    _persistDebounce?.cancel();
    _persistDebounce = null;
    final uid = _activeUserId;
    if (uid == null || uid.isEmpty) return;
    await _persistNow(uid, _accountEpoch);
  }

  @visibleForTesting
  void resetForTest() {
    clearMemory();
  }
}
