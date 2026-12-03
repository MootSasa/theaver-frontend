import 'package:flutter/foundation.dart';

import '../utils/date_time_utils.dart';
import 'websocket_service.dart';

/// Immutable snapshot of a user's presence state, normalized strictly to UTC.
class UserPresence {
  final String userId;
  final bool isOnline;
  final DateTime? lastSeenUtc;
  final String? lastSeenStatus;
  final bool isBot;
  final DateTime updatedAt;

  const UserPresence({
    required this.userId,
    required this.isOnline,
    this.lastSeenUtc,
    this.lastSeenStatus,
    this.isBot = false,
    required this.updatedAt,
  });

  DateTime? get lastSeenLocal => lastSeenUtc?.toLocal();

  /// Always returns an RFC3339/ISO-8601 UTC string ending in 'Z' (or null).
  String? get lastSeenIsoUtc => lastSeenUtc?.toUtc().toIso8601String();

  bool get hasExactPresence => !isBot && (isOnline || lastSeenUtc != null);

  bool sameVisibleState(UserPresence other) {
    return isOnline == other.isOnline &&
        lastSeenUtc == other.lastSeenUtc &&
        lastSeenStatus == other.lastSeenStatus &&
        isBot == other.isBot;
  }
}

/// Centralized reactive store for all user online/last_seen/approximate statuses.
///
/// Single source of truth consumed by chat lists, chat headers, profiles, contacts,
/// group/community member panels, and global search results.
class PresenceStore extends ChangeNotifier {
  static final PresenceStore instance = PresenceStore._internal();
  factory PresenceStore() => instance;

  PresenceStore._internal() {
    WebSocketService().isConnectedNotifier.addListener(_onConnectionChanged);
  }

  final Map<String, UserPresence> _entries = <String, UserPresence>{};

  void _onConnectionChanged() {
    notifyListeners();
  }

  /// Raw cached presence for [userId] (without applying own-device connectivity mask).
  UserPresence? get(String? userId) {
    if (userId == null || userId.isEmpty) return null;
    return _entries[userId];
  }

  /// Whether [userId] should be rendered with an active green online indicator right now.
  /// Returns `false` when the local client's WebSocket connection is offline unless
  /// [ignoreConnectionState] is `true` (e.g. static theme showcase previews).
  bool isEffectivelyOnline(
    String? userId, {
    bool fallback = false,
    bool ignoreConnectionState = false,
  }) {
    if (!ignoreConnectionState &&
        !WebSocketService().isConnectedNotifier.value) {
      return false;
    }
    final entry = get(userId);
    if (entry != null) {
      return !entry.isBot && entry.isOnline;
    }
    return fallback;
  }

  /// Parses and applies an incoming WebSocket `user_status` payload.
  /// Never fabricates `DateTime.now()` when `last_seen` is omitted/null.
  UserPresence? applyWebSocketStatus(Map<String, dynamic> data) {
    final userId = data['user_id']?.toString().trim() ?? '';
    if (userId.isEmpty) return null;

    final existing = _entries[userId];
    final bool isOnline = data['is_online'] == true;
    final String? statusRaw = data['last_seen_status']?.toString().trim();
    final String? status =
        (statusRaw != null && statusRaw.isNotEmpty) ? statusRaw : null;
    final bool isBot =
        (data['is_bot'] == true) ||
        status == 'bot' ||
        status == 'бот' ||
        (existing?.isBot ?? false);

    DateTime? nextLastSeenUtc;
    if (isBot) {
      nextLastSeenUtc = null;
    } else if (data.containsKey('last_seen')) {
      final rawLs = data['last_seen'];
      if (rawLs != null && rawLs.toString().trim().isNotEmpty) {
        nextLastSeenUtc = DateTimeUtils.parseUtcDateTime(rawLs)?.toUtc();
      } else {
        // Server explicitly cleared last_seen (e.g. privacy changed or blocked).
        nextLastSeenUtc = null;
      }
    } else if (status != null && status != 'online') {
      // Approximate-only update without exact timestamp.
      nextLastSeenUtc = null;
    } else {
      nextLastSeenUtc = existing?.lastSeenUtc;
    }

    final next = UserPresence(
      userId: userId,
      isOnline: isBot ? false : isOnline,
      lastSeenUtc: nextLastSeenUtc,
      lastSeenStatus: isBot
          ? 'bot'
          : (status ?? (isOnline ? 'online' : existing?.lastSeenStatus)),
      isBot: isBot,
      updatedAt: DateTime.now().toUtc(),
    );

    final changed = existing == null || !existing.sameVisibleState(next);
    _entries[userId] = next;
    if (changed) {
      notifyListeners();
    }
    return next;
  }

  /// Ingests presence from a REST API response or local DB snapshot.
  void ingest(
    String? userId, {
    required bool isOnline,
    dynamic lastSeen,
    String? lastSeenStatus,
    bool? isBot,
    bool notify = true,
  }) {
    final uid = userId?.trim() ?? '';
    if (uid.isEmpty) return;
    final changed = _putInternal(
      uid,
      isOnline: isOnline,
      lastSeen: lastSeen,
      lastSeenStatus: lastSeenStatus,
      isBot: isBot,
    );
    if (changed && notify) {
      notifyListeners();
    }
  }

  /// Ingests many users in one pass and notifies listeners at most once.
  void ingestBatch(
    Iterable<({
      String? userId,
      bool isOnline,
      dynamic lastSeen,
      String? lastSeenStatus,
      bool? isBot,
    })>
    items,
  ) {
    bool anyChanged = false;
    for (final item in items) {
      final uid = item.userId?.trim() ?? '';
      if (uid.isEmpty) continue;
      if (_putInternal(
        uid,
        isOnline: item.isOnline,
        lastSeen: item.lastSeen,
        lastSeenStatus: item.lastSeenStatus,
        isBot: item.isBot,
      )) {
        anyChanged = true;
      }
    }
    if (anyChanged) {
      notifyListeners();
    }
  }

  bool _putInternal(
    String uid, {
    required bool isOnline,
    dynamic lastSeen,
    String? lastSeenStatus,
    bool? isBot,
  }) {
    final existing = _entries[uid];
    final normalizedStatus =
        (lastSeenStatus != null && lastSeenStatus.trim().isNotEmpty)
            ? lastSeenStatus.trim()
            : null;
    final effectiveBot =
        isBot ??
        (normalizedStatus == 'bot' ||
            normalizedStatus == 'бот' ||
            (existing?.isBot ?? false));

    final DateTime? parsedUtc = effectiveBot
        ? null
        : (lastSeen != null ? DateTimeUtils.parseUtcDateTime(lastSeen)?.toUtc() : null);

    final next = UserPresence(
      userId: uid,
      isOnline: effectiveBot ? false : isOnline,
      lastSeenUtc: parsedUtc,
      lastSeenStatus: effectiveBot
          ? 'bot'
          : (normalizedStatus ??
              (isOnline
                  ? 'online'
                  : (parsedUtc == null ? existing?.lastSeenStatus : null))),
      isBot: effectiveBot,
      updatedAt: DateTime.now().toUtc(),
    );

    final changed = existing == null || !existing.sameVisibleState(next);
    _entries[uid] = next;
    return changed;
  }

  /// Clears all cached presence entries (call on logout / account switch).
  void clear() {
    if (_entries.isEmpty) return;
    _entries.clear();
    notifyListeners();
  }
}
