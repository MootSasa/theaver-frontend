import 'dart:convert';
import 'dart:io' show File, Platform;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../utils/date_time_utils.dart';
import 'account_manager.dart';
import 'chat_service.dart';

/// Supported export formats for chat history.
enum ChatExportFormat { html, json }

/// Date range preset for chat export.
enum ChatExportRange { all, last7Days, last30Days, custom }

/// Result returned by [ChatExportService.exportChat].
class ChatExportResult {
  final bool success;
  final int messageCount;
  final String? filePath;
  final String? content;
  final String? error;

  const ChatExportResult({
    required this.success,
    this.messageCount = 0,
    this.filePath,
    this.content,
    this.error,
  });
}

typedef ChatExportPageFetcher = Future<Map<String, dynamic>> Function({
  required String chatId,
  int limit,
  int offset,
});

typedef ChatExportSessionValidator = bool Function(
  String? ownerUserId,
  int? accountEpoch,
);

/// Service for securely exporting chat history to sanitized HTML or JSON files.
class ChatExportService {
  ChatExportService._();

  static const int maxExportMessages = 5000;
  static const int pageSize = 100;

  static const HtmlEscape _htmlElementEscape =
      HtmlEscape(HtmlEscapeMode.element);
  static const HtmlEscape _htmlAttrEscape =
      HtmlEscape(HtmlEscapeMode.attribute);

  static const Set<String> _sensitiveQueryKeys = <String>{
    'mt',
    'vt',
    'token',
    'view_token',
    'access_token',
    'auth',
    'sig',
    'signature',
    'expires',
    'x-amz-security-token',
    'x-amz-credential',
    'x-amz-signature',
  };

  /// Excludes view-once, burned, and expired TTL messages, filters by optional
  /// `[from, to]` date range, and sorts remaining messages chronologically
  /// ascending.
  static List<Message> sanitizeMessagesForExport(
    List<Message> messages, {
    DateTime? from,
    DateTime? to,
    DateTime? now,
  }) {
    final DateTime effectiveNowUtc = (now ?? DateTime.now()).toUtc();
    final DateTime? fromUtc = from?.toUtc();
    final DateTime? toUtc = to?.toUtc();

    final filtered = <Message>[];
    final seenIds = <String>{};

    for (final m in messages) {
      if (m.isViewOnce || m.isBurned) continue;

      if (m.expiresAt != null && m.expiresAt!.trim().isNotEmpty) {
        final expDt = DateTimeUtils.parseUtcDateTime(m.expiresAt);
        if (expDt == null || !expDt.toUtc().isAfter(effectiveNowUtc)) {
          continue;
        }
      }

      if (m.ttlSeconds > 0 &&
          m.viewedAt != null &&
          m.viewedAt!.trim().isNotEmpty) {
        final viewedDt = DateTimeUtils.parseUtcDateTime(m.viewedAt);
        if (viewedDt == null) continue;
        final expiresAtDt =
            viewedDt.toUtc().add(Duration(seconds: m.ttlSeconds));
        if (!expiresAtDt.isAfter(effectiveNowUtc)) {
          continue;
        }
      }

      final DateTime? msgDt = _resolveMessageDateTime(m);
      if (fromUtc != null) {
        if (msgDt == null || msgDt.isBefore(fromUtc)) continue;
      }
      if (toUtc != null) {
        if (msgDt == null || msgDt.isAfter(toUtc)) continue;
      }

      if (m.id.isNotEmpty && !seenIds.add(m.id)) {
        continue;
      }
      filtered.add(m);
    }

    filtered.sort((a, b) {
      final aMs = _resolveMessageEpochMs(a);
      final bMs = _resolveMessageEpochMs(b);
      final cmp = aMs.compareTo(bMs);
      if (cmp != 0) return cmp;
      return a.id.compareTo(b.id);
    });

    return filtered;
  }

  /// Strips secret query tokens from attachment URLs and permits only `http` /
  /// `https` URLs. Returns `null` for unsafe or malformed URLs.
  static String? sanitizeExportUrl(String? rawUrl) {
    if (rawUrl == null) return null;
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) return null;

    final uri = Uri.tryParse(trimmed);
    if (uri == null) return null;
    final scheme = uri.scheme.toLowerCase();
    if ((scheme != 'http' && scheme != 'https') || uri.host.trim().isEmpty) {
      return null;
    }

    if (uri.queryParametersAll.isEmpty) {
      return uri.replace(query: null).toString();
    }

    final safeParams = <String, List<String>>{};
    for (final entry in uri.queryParametersAll.entries) {
      if (_sensitiveQueryKeys.contains(entry.key.toLowerCase())) {
        continue;
      }
      safeParams[entry.key] = entry.value;
    }

    if (safeParams.isEmpty) {
      return uri.replace(query: null).toString();
    }
    return uri.replace(queryParameters: safeParams).toString();
  }

  /// Builds a sanitized JSON export string containing no view-once, burned, or
  /// expired messages and no raw access/view tokens.
  static String buildJsonExport({
    required String chatTitle,
    required String chatId,
    required String chatType,
    required List<Message> messages,
  }) {
    final sanitized = sanitizeMessagesForExport(messages);
    final payload = <String, dynamic>{
      'chat_id': chatId,
      'chat_title': chatTitle,
      'chat_type': chatType,
      'exported_at': DateTime.now().toUtc().toIso8601String(),
      'message_count': sanitized.length,
      'messages': [
        for (final m in sanitized) _serializeMessageForJson(m),
      ],
    };
    return const JsonEncoder.withIndent('  ').convert(payload);
  }

  static Map<String, dynamic> _serializeMessageForJson(Message m) {
    final safeUrl = sanitizeExportUrl(m.fileUrl);
    final safeFileName = _nonEmptyOrNull(m.fileName);
    final safeQuote = _nonEmptyOrNull(m.quoteText);
    final safeForwardName = _nonEmptyOrNull(m.forwardFromName);

    return <String, dynamic>{
      'id': m.id,
      'sender_id': m.senderId,
      'sender_name': m.senderName,
      'created_at': m.createdAt,
      'message_type': m.messageType,
      'content': m.content,
      'is_edited': m.isEdited,
      'is_forward': m.isForward,
      if (safeForwardName != null) 'forward_from_name': safeForwardName,
      if (m.replyToMessageId != null && m.replyToMessageId!.isNotEmpty)
        'reply_to_message_id': m.replyToMessageId,
      if (safeQuote != null) 'quote_text': safeQuote,
      if (safeFileName != null) 'file_name': safeFileName,
      if (safeUrl != null) 'file_url': safeUrl,
    };
  }

  /// Builds a self-contained HTML5 export document with strict HTML element and
  /// attribute escaping on every user-controlled field.
  static String buildHtmlExport({
    required String chatTitle,
    required String chatId,
    required String chatType,
    required List<Message> messages,
  }) {
    final sanitized = sanitizeMessagesForExport(messages);
    final escapedTitle = _escapeElement(chatTitle.isEmpty ? 'Chat' : chatTitle);
    final escapedChatId = _escapeElement(chatId);
    final escapedChatType = _escapeElement(chatType);
    final exportedAtStr = _escapeElement(
      _formatTimestamp(DateTime.now().toUtc().toIso8601String()),
    );

    final buf = StringBuffer()
      ..writeln('<!DOCTYPE html>')
      ..writeln('<html lang="ru">')
      ..writeln('<head>')
      ..writeln('<meta charset="utf-8">')
      ..writeln(
        '<meta name="viewport" content="width=device-width, initial-scale=1">',
      )
      ..writeln('<title>$escapedTitle — Экспорт чата</title>')
      ..writeln('<style>')
      ..writeln(
        ':root{color-scheme:light dark;--bg:#f5f6f8;--card:#ffffff;--text:#181a1f;--sub:#636b78;--border:#e2e5ec;--accent:#2b6ef2;--quote:#eef3ff;}',
      )
      ..writeln(
        '@media(prefers-color-scheme:dark){:root{--bg:#111318;--card:#1a1d24;--text:#eef1f6;--sub:#9aa3b2;--border:#2a2f3a;--accent:#6ea1ff;--quote:#222a3a;}}',
      )
      ..writeln(
        '*{box-sizing:border-box}body{margin:0;padding:24px 16px;font-family:-apple-system,BlinkMacSystemFont,"Segoe UI",Roboto,sans-serif;background:var(--bg);color:var(--text);line-height:1.45;}',
      )
      ..writeln(
        '.wrap{max-width:820px;margin:0 auto;}.header{background:var(--card);border:1px solid var(--border);border-radius:16px;padding:18px 20px;margin-bottom:16px;}',
      )
      ..writeln(
        '.header h1{margin:0 0 6px;font-size:20px;}.meta{color:var(--sub);font-size:13px;}',
      )
      ..writeln(
        '.msg{background:var(--card);border:1px solid var(--border);border-radius:14px;padding:12px 16px;margin-bottom:10px;}',
      )
      ..writeln(
        '.msg-head{display:flex;justify-content:space-between;gap:12px;margin-bottom:6px;font-size:13px;}',
      )
      ..writeln(
        '.sender{font-weight:600;color:var(--accent);}.time{color:var(--sub);white-space:nowrap;}',
      )
      ..writeln(
        '.quote{border-left:3px solid var(--accent);background:var(--quote);padding:6px 10px;border-radius:6px;margin-bottom:8px;font-size:13px;color:var(--sub);}',
      )
      ..writeln(
        '.content{white-space:pre-wrap;word-break:break-word;font-size:14.5px;}',
      )
      ..writeln(
        '.attach{margin-top:8px;font-size:13px;color:var(--sub);}.attach a{color:var(--accent);text-decoration:none;}.attach a:hover{text-decoration:underline;}',
      )
      ..writeln('.badge{display:inline-block;padding:2px 7px;border-radius:999px;border:1px solid var(--border);font-size:11.5px;color:var(--sub);margin-right:6px;}')
      ..writeln('</style>')
      ..writeln('</head>')
      ..writeln('<body>')
      ..writeln('<div class="wrap">')
      ..writeln('<div class="header">')
      ..writeln('<h1>$escapedTitle</h1>')
      ..writeln(
        '<div class="meta">Тип: $escapedChatType · ID: $escapedChatId · Сообщений: ${sanitized.length} · Экспортировано: $exportedAtStr</div>',
      )
      ..writeln('</div>');

    for (final m in sanitized) {
      final senderLabel = m.senderName.trim().isNotEmpty
          ? _escapeElement(m.senderName.trim())
          : _escapeElement(m.senderId.isNotEmpty ? m.senderId : 'Участник');
      final timeLabel = _escapeElement(_formatTimestamp(m.createdAt));
      final typeLabel = _escapeElement(m.messageType);

      buf
        ..writeln('<div class="msg">')
        ..writeln('<div class="msg-head">')
        ..writeln('<span class="sender">$senderLabel</span>')
        ..writeln(
          '<span class="time">$timeLabel${m.isEdited ? ' · ред.' : ''}</span>',
        )
        ..writeln('</div>');

      if (m.isForward &&
          m.forwardFromName != null &&
          m.forwardFromName!.trim().isNotEmpty) {
        final fwd = _escapeElement(m.forwardFromName!.trim());
        buf.writeln('<div class="meta">Переслано от $fwd</div>');
      }

      if (m.quoteText != null && m.quoteText!.trim().isNotEmpty) {
        final qt = _escapeElement(m.quoteText!.trim());
        buf.writeln('<div class="quote">$qt</div>');
      } else if (m.replyInfo != null && m.replyInfo!.content.trim().isNotEmpty) {
        final replyPreview = _escapeElement(
          '${m.replyInfo!.senderName}: ${m.replyInfo!.content}',
        );
        buf.writeln('<div class="quote">$replyPreview</div>');
      }

      if (m.content.trim().isNotEmpty) {
        buf.writeln(
          '<div class="content">${_escapeElement(m.content)}</div>',
        );
      } else if (m.messageType != 'text') {
        buf.writeln('<div class="content"><span class="badge">$typeLabel</span></div>');
      }

      final safeUrl = sanitizeExportUrl(m.fileUrl);
      final rawFileName = _nonEmptyOrNull(m.fileName);
      if (rawFileName != null || safeUrl != null) {
        final displayFile = _escapeElement(rawFileName ?? 'Вложение');
        if (safeUrl != null) {
          final attrUrl = _escapeAttribute(safeUrl);
          buf.writeln(
            '<div class="attach"><span class="badge">$typeLabel</span><a href="$attrUrl" target="_blank" rel="noopener noreferrer">$displayFile</a></div>',
          );
        } else {
          buf.writeln(
            '<div class="attach"><span class="badge">$typeLabel</span>$displayFile</div>',
          );
        }
      }

      buf.writeln('</div>');
    }

    buf
      ..writeln('</div>')
      ..writeln('</body>')
      ..writeln('</html>');
    return buf.toString();
  }

  /// Exports a chat's sanitized message history to HTML or JSON and saves/shares
  /// it according to the current platform.
  static Future<ChatExportResult> exportChat({
    required String chatId,
    required String chatTitle,
    String chatType = 'private',
    required bool hasProtectedContent,
    ChatExportFormat format = ChatExportFormat.html,
    ChatExportRange range = ChatExportRange.all,
    DateTime? customFrom,
    DateTime? customTo,
    String? ownerUserId,
    int? accountEpoch,
    ChatExportSessionValidator? sessionValidator,
    ChatExportPageFetcher? pageFetcher,
    List<Message>? preloadedMessages,
    bool saveToFile = true,
  }) async {
    if (hasProtectedContent) {
      return const ChatExportResult(
        success: false,
        error: 'Экспорт запрещён настройками защиты контента этого чата',
      );
    }
    if (chatId.trim().isEmpty) {
      return const ChatExportResult(
        success: false,
        error: 'Некорректный идентификатор чата',
      );
    }

    final (DateTime? from, DateTime? to) = _resolveRange(
      range,
      customFrom: customFrom,
      customTo: customTo,
    );

    final List<Message> collected;
    if (preloadedMessages != null) {
      collected = preloadedMessages;
    } else {
      final fetcher = pageFetcher ?? _defaultPageFetcher;
      final fetched = <Message>[];
      final seenIds = <String>{};
      int offset = 0;

      while (fetched.length < maxExportMessages) {
        if (!_isSessionValid(ownerUserId, accountEpoch, sessionValidator)) {
          return const ChatExportResult(
            success: false,
            error: 'Экспорт отменён из-за смены аккаунта',
          );
        }

        final remaining = maxExportMessages - fetched.length;
        final batchLimit = remaining < pageSize ? remaining : pageSize;
        final res = await fetcher(
          chatId: chatId,
          limit: batchLimit,
          offset: offset,
        );

        if (!_isSessionValid(ownerUserId, accountEpoch, sessionValidator)) {
          return const ChatExportResult(
            success: false,
            error: 'Экспорт отменён из-за смены аккаунта',
          );
        }

        if (res['success'] != true) {
          if (fetched.isEmpty) {
            return ChatExportResult(
              success: false,
              error: res['message']?.toString() ??
                  'Не удалось загрузить историю сообщений',
            );
          }
          break;
        }

        final pageRaw = res['messages'];
        final page = pageRaw is List<Message>
            ? pageRaw
            : (pageRaw is List ? pageRaw.whereType<Message>().toList() : const <Message>[]);
        if (page.isEmpty) break;

        int addedInPage = 0;
        for (final m in page) {
          if (m.id.isEmpty || seenIds.add(m.id)) {
            fetched.add(m);
            addedInPage++;
          }
        }

        final hasMore = res['has_more'] == true;
        if (!hasMore || page.length < batchLimit || addedInPage == 0) {
          break;
        }
        offset += page.length;
      }
      collected = fetched;
    }

    final sanitized = sanitizeMessagesForExport(
      collected,
      from: from,
      to: to,
    );

    final String content = format == ChatExportFormat.json
        ? buildJsonExport(
            chatTitle: chatTitle,
            chatId: chatId,
            chatType: chatType,
            messages: sanitized,
          )
        : buildHtmlExport(
            chatTitle: chatTitle,
            chatId: chatId,
            chatType: chatType,
            messages: sanitized,
          );

    if (!saveToFile) {
      return ChatExportResult(
        success: true,
        messageCount: sanitized.length,
        content: content,
      );
    }

    try {
      final ext = format == ChatExportFormat.json ? 'json' : 'html';
      final mimeType = format == ChatExportFormat.json
          ? 'application/json'
          : 'text/html';
      final fileName = '${_sanitizeFileName(chatTitle, chatId)}.$ext';
      final bytes = Uint8List.fromList(utf8.encode(content));

      final bool isDesktop = !kIsWeb &&
          (Platform.isWindows || Platform.isMacOS || Platform.isLinux);
      if (isDesktop) {
        final selectedPath = await FilePicker.platform.saveFile(
          dialogTitle: 'Сохранить экспорт чата',
          fileName: fileName,
          type: FileType.custom,
          allowedExtensions: <String>[ext],
          bytes: bytes,
        );
        if (selectedPath == null || selectedPath.trim().isEmpty) {
          return ChatExportResult(
            success: false,
            messageCount: sanitized.length,
            content: content,
            error: 'Сохранение отменено',
          );
        }
        final outFile = File(selectedPath);
        await outFile.writeAsBytes(bytes, flush: true);
        return ChatExportResult(
          success: true,
          messageCount: sanitized.length,
          filePath: outFile.path,
          content: content,
        );
      }

      if (kIsWeb) {
        await SharePlus.instance.share(
          ShareParams(
            files: [
              XFile.fromData(bytes, name: fileName, mimeType: mimeType),
            ],
            text: chatTitle,
          ),
        );
        return ChatExportResult(
          success: true,
          messageCount: sanitized.length,
          content: content,
        );
      }

      final tempDir = await getTemporaryDirectory();
      final tempFile = File('${tempDir.path}/$fileName');
      await tempFile.writeAsBytes(bytes, flush: true);
      await SharePlus.instance.share(
        ShareParams(
          files: [
            XFile(tempFile.path, name: fileName, mimeType: mimeType),
          ],
          text: chatTitle,
        ),
      );
      return ChatExportResult(
        success: true,
        messageCount: sanitized.length,
        filePath: tempFile.path,
        content: content,
      );
    } catch (e) {
      debugPrint('ChatExportService.exportChat save/share error: $e');
      return ChatExportResult(
        success: false,
        messageCount: sanitized.length,
        content: content,
        error: e.toString(),
      );
    }
  }

  static Future<Map<String, dynamic>> _defaultPageFetcher({
    required String chatId,
    int limit = pageSize,
    int offset = 0,
  }) {
    return ChatService.getMessages(
      chatId: chatId,
      limit: limit,
      offset: offset,
    );
  }

  static bool _isSessionValid(
    String? ownerUserId,
    int? accountEpoch,
    ChatExportSessionValidator? validator,
  ) {
    if (validator != null && !validator(ownerUserId, accountEpoch)) {
      return false;
    }
    if (ownerUserId != null && ownerUserId.isNotEmpty) {
      final liveUid = AccountManager().currentAccount?.userId;
      if (liveUid != null && liveUid.isNotEmpty && liveUid != ownerUserId) {
        return false;
      }
    }
    return true;
  }

  static (DateTime?, DateTime?) _resolveRange(
    ChatExportRange range, {
    DateTime? customFrom,
    DateTime? customTo,
  }) {
    final now = DateTime.now().toUtc();
    switch (range) {
      case ChatExportRange.all:
        return (null, null);
      case ChatExportRange.last7Days:
        return (now.subtract(const Duration(days: 7)), now);
      case ChatExportRange.last30Days:
        return (now.subtract(const Duration(days: 30)), now);
      case ChatExportRange.custom:
        return (customFrom, customTo);
    }
  }

  static DateTime? _resolveMessageDateTime(Message m) {
    final parsed = DateTimeUtils.parseUtcDateTime(m.createdAt);
    if (parsed != null) return parsed.toUtc();
    if (m.createdAtEpochMs > 0) {
      return DateTime.fromMillisecondsSinceEpoch(
        m.createdAtEpochMs,
        isUtc: true,
      );
    }
    return null;
  }

  static int _resolveMessageEpochMs(Message m) {
    if (m.createdAtEpochMs > 0) return m.createdAtEpochMs;
    return DateTimeUtils.parseUtcDateTime(m.createdAt)?.millisecondsSinceEpoch ??
        0;
  }

  static String _escapeElement(String value) =>
      _htmlElementEscape.convert(value);

  static String _escapeAttribute(String value) =>
      _htmlAttrEscape.convert(value);

  static String? _nonEmptyOrNull(String? value) {
    if (value == null) return null;
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  static String _formatTimestamp(String rawCreatedAt) {
    final dt = DateTimeUtils.parseUtcDateTime(rawCreatedAt);
    if (dt == null) return rawCreatedAt;
    final y = dt.year.toString().padLeft(4, '0');
    final mo = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    final h = dt.hour.toString().padLeft(2, '0');
    final mi = dt.minute.toString().padLeft(2, '0');
    return '$d.$mo.$y $h:$mi';
  }

  @visibleForTesting
  static String sanitizeExportFileNameForTest(String chatTitle, String chatId) =>
      _sanitizeFileName(chatTitle, chatId);

  static String _stripLoneSurrogates(String input) => String.fromCharCodes(
        input.runes.where((r) => r < 0xD800 || r > 0xDFFF),
      );

  static String _sanitizeFileName(String chatTitle, String chatId) {
    final forbidden = RegExp(r'[\\/:*?"<>|\x00-\x1F\x7F]+');
    final safeTitleRaw = _stripLoneSurrogates(chatTitle);
    final safeChatIdRaw = _stripLoneSurrogates(chatId);
    final cleanedTitle = safeTitleRaw
        .trim()
        .replaceAll(forbidden, '_')
        .replaceAll(RegExp(r'\.{2,}'), '_')
        .replaceAll(RegExp(r'\s+'), '_')
        .replaceAll(RegExp(r'_+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    final cleanedChatId = safeChatIdRaw
        .trim()
        .replaceAll(forbidden, '_')
        .replaceAll(RegExp(r'\.{2,}'), '_')
        .replaceAll(RegExp(r'\s+'), '_')
        .replaceAll(RegExp(r'_+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    final fallbackId = cleanedChatId.isEmpty ? 'export' : cleanedChatId;
    final base = cleanedTitle.isEmpty ? 'chat_$fallbackId' : cleanedTitle;
    final now = DateTime.now();
    final stamp =
        '${now.year.toString().padLeft(4, '0')}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}_${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}';
    final truncated = String.fromCharCodes(base.runes.take(48));
    return '${truncated}_export_$stamp';
  }
}
