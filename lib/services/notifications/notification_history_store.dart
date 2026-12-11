import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../database/app_database.dart';

/// One line of a MessagingStyle conversation notification.
class NotificationHistoryEntry {
  const NotificationHistoryEntry({
    required this.text,
    required this.senderName,
    required this.timestampMs,
    this.senderKey = '',
    this.isOwn = false,
    this.messageId,
  });

  final String text;
  final String senderName;
  final String senderKey;
  final int timestampMs;
  final bool isOwn;
  final String? messageId;

  Map<String, dynamic> toJson() => <String, dynamic>{
        't': text,
        's': senderName,
        'k': senderKey,
        'ts': timestampMs,
        if (isOwn) 'o': true,
        if (messageId != null) 'id': messageId,
      };

  static NotificationHistoryEntry? fromJson(dynamic json) {
    if (json is! Map) return null;
    final text = json['t']?.toString() ?? '';
    if (text.isEmpty) return null;
    return NotificationHistoryEntry(
      text: text,
      senderName: json['s']?.toString() ?? '',
      senderKey: json['k']?.toString() ?? '',
      timestampMs: json['ts'] is int ? json['ts'] as int : int.tryParse('${json['ts']}') ?? 0,
      isOwn: json['o'] == true,
      messageId: json['id']?.toString(),
    );
  }
}

/// Recent messages per chat for conversation-style notifications. Persisted in
/// SharedPreferences so the background isolate (inline reply) can rebuild the
/// same notification. Cleared when the chat notification is cancelled.
class NotificationHistoryStore {
  NotificationHistoryStore._();

  static const int maxEntries = 7;
  static const String _legacyPrefix = 'notif_history_v1_';
  static const String _legacyIndexKey = 'notif_history_v1_index';
  static const String _v2Prefix = 'notif_history_v2_';

  static String _resolveUserId([String? explicit]) {
    final trimmed = explicit?.trim() ?? '';
    if (trimmed.isNotEmpty) return trimmed;
    final dbUid = AppDatabase.activeUserId.trim();
    return dbUid.isNotEmpty ? dbUid : 'default';
  }

  static String _keyFor(String uid, String chatId) => '$_v2Prefix${uid}_$chatId';

  static String _indexKeyFor(String uid) => '$_v2Prefix${uid}_index';

  static Future<List<NotificationHistoryEntry>> read(
    String chatId, {
    String? userId,
  }) async {
    final uid = _resolveUserId(userId);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      return _decode(prefs.getString(_keyFor(uid, chatId)));
    } catch (_) {
      return <NotificationHistoryEntry>[];
    }
  }

  /// Appends [entry] (deduplicated by message ID) and returns the updated list.
  static Future<List<NotificationHistoryEntry>> append(
    String chatId,
    NotificationHistoryEntry entry, {
    String? userId,
  }) async {
    final uid = _resolveUserId(userId);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      final key = _keyFor(uid, chatId);
      final idxKey = _indexKeyFor(uid);
      final list = _decode(prefs.getString(key));
      if (entry.messageId != null &&
          list.any((e) => e.messageId == entry.messageId)) {
        return list;
      }
      list.add(entry);
      while (list.length > maxEntries) {
        list.removeAt(0);
      }
      await prefs.setString(
          key, jsonEncode(list.map((e) => e.toJson()).toList()));
      final index = prefs.getStringList(idxKey) ?? <String>[];
      if (!index.contains(chatId)) {
        index.add(chatId);
        await prefs.setStringList(idxKey, index);
      }
      return list;
    } catch (_) {
      return <NotificationHistoryEntry>[entry];
    }
  }

  /// Removes any entries matching [messageIds]. Returns null if nothing changed,
  /// or an empty list when all non-own entries were removed and the chat was cleared.
  static Future<List<NotificationHistoryEntry>?> removeMessages(
    String chatId,
    Set<String> messageIds, {
    String? userId,
  }) async {
    if (chatId.isEmpty || messageIds.isEmpty) return null;
    final uid = _resolveUserId(userId);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      final key = _keyFor(uid, chatId);
      final current = _decode(prefs.getString(key));
      final filtered = current
          .where((e) => e.messageId == null || !messageIds.contains(e.messageId))
          .toList();
      if (filtered.length == current.length) return null;
      if (!filtered.any((e) => !e.isOwn)) {
        await clear(chatId, userId: uid);
        return <NotificationHistoryEntry>[];
      }
      await prefs.setString(
          key, jsonEncode(filtered.map((e) => e.toJson()).toList()));
      return filtered;
    } catch (_) {
      return null;
    }
  }

  /// Replaces the text of the stored entry matching [messageId], or returns null if not found.
  static Future<List<NotificationHistoryEntry>?> editMessage(
    String chatId,
    String messageId,
    String newText, {
    String? userId,
  }) async {
    if (chatId.isEmpty || messageId.isEmpty) return null;
    final uid = _resolveUserId(userId);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      final key = _keyFor(uid, chatId);
      final current = _decode(prefs.getString(key));
      var changed = false;
      final updated = current.map((e) {
        if (e.messageId == messageId) {
          changed = true;
          return NotificationHistoryEntry(
            text: newText,
            senderName: e.senderName,
            senderKey: e.senderKey,
            timestampMs: e.timestampMs,
            isOwn: e.isOwn,
            messageId: e.messageId,
          );
        }
        return e;
      }).toList();
      if (!changed) return null;
      await prefs.setString(
          key, jsonEncode(updated.map((e) => e.toJson()).toList()));
      return updated;
    } catch (_) {
      return null;
    }
  }

  static Future<void> clear(String chatId, {String? userId}) async {
    final uid = _resolveUserId(userId);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_keyFor(uid, chatId));
      await prefs.remove('$_legacyPrefix$chatId');
      final idxKey = _indexKeyFor(uid);
      final index = prefs.getStringList(idxKey) ?? <String>[];
      if (index.remove(chatId)) {
        await prefs.setStringList(idxKey, index);
      }
    } catch (_) {}
  }

  /// Removes all persisted notification history entries belonging to [userId].
  static Future<void> clearForUser(String userId) async {
    final uid = userId.trim();
    if (uid.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final idxKey = _indexKeyFor(uid);
      final index = prefs.getStringList(idxKey) ?? <String>[];
      for (final chatId in index) {
        await prefs.remove(_keyFor(uid, chatId));
      }
      await prefs.remove(idxKey);
      final userPrefix = '$_v2Prefix${uid}_';
      final leftover =
          prefs.getKeys().where((k) => k.startsWith(userPrefix)).toList();
      for (final k in leftover) {
        await prefs.remove(k);
      }
    } catch (_) {}
  }

  static Future<void> clearAll({String? userId}) async {
    if (userId != null && userId.trim().isNotEmpty) {
      await clearForUser(userId);
      return;
    }
    final uid = _resolveUserId();
    try {
      await clearForUser(uid);
      final prefs = await SharedPreferences.getInstance();
      final legacyIndex = prefs.getStringList(_legacyIndexKey) ?? <String>[];
      for (final chatId in legacyIndex) {
        await prefs.remove('$_legacyPrefix$chatId');
      }
      await prefs.remove(_legacyIndexKey);
    } catch (_) {}
  }

  /// Chats that currently have a conversation notification.
  static Future<List<String>> activeChats({String? userId}) async {
    final uid = _resolveUserId(userId);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      return prefs.getStringList(_indexKeyFor(uid)) ?? <String>[];
    } catch (_) {
      return <String>[];
    }
  }

  static List<NotificationHistoryEntry> _decode(String? raw) {
    if (raw == null || raw.isEmpty) return <NotificationHistoryEntry>[];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return <NotificationHistoryEntry>[];
      return decoded
          .map(NotificationHistoryEntry.fromJson)
          .whereType<NotificationHistoryEntry>()
          .toList();
    } catch (_) {
      return <NotificationHistoryEntry>[];
    }
  }
}
