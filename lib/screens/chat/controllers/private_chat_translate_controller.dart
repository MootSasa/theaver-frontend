import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../services/account_manager.dart';
import '../../../services/chat_service.dart';
import '../../../services/database/app_database.dart' show MessageSendStatus;
import '../../../services/dm_parity_service.dart';

typedef BatchTranslateFn = Future<BatchTranslateResult> Function(
  List<String> ids,
  String targetLang,
);

/// Controller managing per-account local auto-translate state, foreign-language
/// detection, and batched (`<= 25`) in-RAM message translation.
class PrivateChatTranslateController extends ChangeNotifier {
  static const int maxBatchSize = 25;
  static const String _prefsKeyBase = 'auto_translate_chats';

  static final RegExp _urlRegex = RegExp(r'https?://\S+', caseSensitive: false);
  static final RegExp _mentionOrTagRegex = RegExp(r'(^|\s)[@#]\S+');
  static final RegExp _cyrillicRegex = RegExp(r'[\u0400-\u04FF]');
  static final RegExp _latinRegex = RegExp(r'[A-Za-z\u00C0-\u024F]');
  static final RegExp _arabicRegex = RegExp(r'[\u0600-\u06FF]');
  static final RegExp _hebrewRegex = RegExp(r'[\u0590-\u05FF]');
  static final RegExp _cjkRegex =
      RegExp(r'[\u4E00-\u9FFF\u3040-\u30FF\uAC00-\uD7AF]');
  static final RegExp _thaiRegex = RegExp(r'[\u0E00-\u0E7F]');
  static final RegExp _devanagariRegex = RegExp(r'[\u0900-\u097F]');

  static const Set<String> _cyrillicLangs = {
    'ru',
    'uk',
    'be',
    'bg',
    'sr',
    'mk',
    'kk',
    'ky',
    'tg',
    'mn',
  };
  static const Set<String> _arabicLangs = {'ar', 'fa', 'ur'};
  static const Set<String> _cjkLangs = {'zh', 'ja', 'ko'};

  String _chatId = '';
  String _targetLang = 'ru';
  String? _ownerUserId;
  String? _accountUidAtSwitch;
  int _accountEpoch = 0;

  bool _autoTranslateEnabled = false;
  bool _showOriginal = false;
  bool _offerDismissed = false;
  bool _isTranslating = false;
  bool _isUnavailable = false;
  bool _disposed = false;

  final Map<String, TranslationResult> _translations =
      <String, TranslationResult>{};
  final Set<String> _inFlightIds = <String>{};
  final Set<String> _permanentlySkippedIds = <String>{};
  final Map<String, DateTime> _retryAfterById = <String, DateTime>{};

  String get chatId => _chatId;
  String get targetLang => _targetLang;
  bool get autoTranslateEnabled => _autoTranslateEnabled;
  bool get showOriginal => _showOriginal;
  bool get offerDismissed => _offerDismissed;
  bool get isTranslating => _isTranslating;
  bool get isUnavailable => _isUnavailable;

  Map<String, TranslationResult> get translations =>
      Map<String, TranslationResult>.unmodifiable(_translations);

  TranslationResult? translationFor(String messageId) =>
      _translations[messageId];

  bool shouldOfferBanner(List<Message> messages) =>
      !_autoTranslateEnabled &&
      !_offerDismissed &&
      !_isUnavailable &&
      hasForeignIncomingMessages(messages);

  static String _storageKeyFor(String? userId) {
    if (userId != null && userId.isNotEmpty) {
      return 'user_${userId}_$_prefsKeyBase';
    }
    return 'device_$_prefsKeyBase';
  }

  bool _isCurrentLocalOwner(int expectedEpoch, String? expectedUid) {
    if (_disposed ||
        expectedEpoch != _accountEpoch ||
        _ownerUserId != expectedUid) {
      return false;
    }
    final currentAccUid = AccountManager().currentAccount?.userId;
    if (currentAccUid != expectedUid && currentAccUid != _accountUidAtSwitch) {
      return false;
    }
    return true;
  }

  /// Initializes controller state for a chat/account session and loads the
  /// per-account persisted auto-translate chat set from [SharedPreferences].
  Future<void> initForSession({
    required String chatId,
    required String targetLang,
    String? userId,
    required int accountEpoch,
  }) async {
    if (_disposed) return;

    final normalizedLang =
        targetLang.trim().isEmpty ? 'ru' : targetLang.trim().toLowerCase();
    final String prefsKey = _storageKeyFor(userId);
    final String? switchUid = AccountManager().currentAccount?.userId;

    _chatId = chatId;
    _targetLang = normalizedLang;
    _ownerUserId = userId;
    _accountUidAtSwitch = switchUid;
    _accountEpoch = accountEpoch;
    _autoTranslateEnabled = false;
    _showOriginal = false;
    _offerDismissed = false;
    _isTranslating = false;
    _isUnavailable = false;
    _translations.clear();
    _inFlightIds.clear();
    _permanentlySkippedIds.clear();
    _retryAfterById.clear();
    notifyListeners();

    if (chatId.isEmpty) return;

    try {
      final prefs = await SharedPreferences.getInstance();
      if (!_isCurrentLocalOwner(accountEpoch, userId) || _chatId != chatId) {
        return;
      }
      final stored = prefs.getStringList(prefsKey) ?? const <String>[];
      final enabled = stored.contains(chatId);
      if (_autoTranslateEnabled != enabled) {
        _autoTranslateEnabled = enabled;
        notifyListeners();
      }
    } catch (_) {
      // Ignore storage errors; defaults to false in RAM.
    }
  }

  /// Enables or disables auto-translate for the active chat and persists the
  /// updated set under the pre-captured per-account [SharedPreferences] key.
  Future<void> setAutoTranslateEnabled(bool enabled) async {
    if (_disposed || _chatId.isEmpty) return;
    final int epoch = _accountEpoch;
    final String? ownerUid = _ownerUserId;
    final String activeChatId = _chatId;
    final String prefsKey = _storageKeyFor(ownerUid);

    _autoTranslateEnabled = enabled;
    if (enabled) {
      _showOriginal = false;
      _offerDismissed = false;
    }
    notifyListeners();

    try {
      final prefs = await SharedPreferences.getInstance();
      if (!_isCurrentLocalOwner(epoch, ownerUid)) {
        return;
      }
      final current =
          (prefs.getStringList(prefsKey) ?? const <String>[]).toSet();
      if (enabled) {
        current.add(activeChatId);
      } else {
        current.remove(activeChatId);
      }
      await prefs.setStringList(prefsKey, current.toList());
    } catch (_) {
      // Ignore storage write failures.
    }
  }

  /// Toggles displaying the original text instead of cached translations.
  void toggleShowOriginal() {
    if (_disposed) return;
    _showOriginal = !_showOriginal;
    notifyListeners();
  }

  /// Dismisses the auto-translate offer banner for the current chat session.
  void dismissOffer() {
    if (_disposed || _offerDismissed) return;
    _offerDismissed = true;
    notifyListeners();
  }

  /// Returns `true` when incoming non-empty text messages appear to use a
  /// script that differs from [targetLang].
  bool hasForeignIncomingMessages(List<Message> messages) {
    for (final m in messages) {
      if (m.isOwn) continue;
      if (_ownerUserId != null &&
          _ownerUserId!.isNotEmpty &&
          m.senderId == _ownerUserId) {
        continue;
      }
      if (m.isViewOnce || m.isBurned || m.messageType == 'system') continue;
      final text = m.content.trim();
      if (text.isEmpty) continue;
      if (looksForeignForTargetLang(text, _targetLang)) {
        return true;
      }
    }
    return false;
  }

  /// Heuristic script check determining whether [text] appears to be written in
  /// a script foreign to [targetLang].
  static bool looksForeignForTargetLang(String text, String targetLang) {
    final cleaned = text
        .replaceAll(_urlRegex, ' ')
        .replaceAll(_mentionOrTagRegex, ' ')
        .trim();
    if (cleaned.isEmpty) return false;

    final int cyrillicCount = _cyrillicRegex.allMatches(cleaned).length;
    final int latinCount = _latinRegex.allMatches(cleaned).length;
    final int arabicCount = _arabicRegex.allMatches(cleaned).length;
    final int hebrewCount = _hebrewRegex.allMatches(cleaned).length;
    final int cjkCount = _cjkRegex.allMatches(cleaned).length;
    final int thaiCount = _thaiRegex.allMatches(cleaned).length;
    final int devanagariCount = _devanagariRegex.allMatches(cleaned).length;

    final String baseLang =
        targetLang.trim().toLowerCase().split(RegExp(r'[-_]')).first;

    if (_cyrillicLangs.contains(baseLang)) {
      final int otherNonLatin =
          arabicCount + hebrewCount + cjkCount + thaiCount + devanagariCount;
      if (cyrillicCount == 0 && (latinCount >= 6 || otherNonLatin >= 2)) {
        return true;
      }
      if (otherNonLatin >= 3 && otherNonLatin > cyrillicCount) {
        return true;
      }
      return false;
    }

    if (_arabicLangs.contains(baseLang)) {
      return arabicCount == 0 &&
          (latinCount >= 6 || cyrillicCount >= 3 || cjkCount >= 2);
    }

    if (_cjkLangs.contains(baseLang)) {
      return cjkCount == 0 && (latinCount >= 6 || cyrillicCount >= 3);
    }

    return cyrillicCount >= 3 ||
        arabicCount >= 2 ||
        hebrewCount >= 2 ||
        cjkCount >= 2 ||
        thaiCount >= 2 ||
        devanagariCount >= 2;
  }

  /// Translates uncached eligible messages in chunks of at most [maxBatchSize]
  /// (`25`) and stores results in RAM, guarding every async boundary against
  /// chat/account switches and handling `notConfigured` gracefully.
  Future<void> requestBatchTranslation(
    List<Message> visibleMessages, {
    BatchTranslateFn? batchTranslator,
  }) async {
    if (_disposed || _isUnavailable || _chatId.isEmpty) return;

    final int epoch = _accountEpoch;
    final String? ownerUid = _ownerUserId;
    final String activeChatId = _chatId;
    final String activeLang = _targetLang;

    final now = DateTime.now();
    final List<String> pendingIds = <String>[];
    final Set<String> seenIds = <String>{};
    for (final m in visibleMessages) {
      final id = m.id.trim();
      if (id.isEmpty || !seenIds.add(id)) continue;
      if (m.sendStatus != MessageSendStatus.sent.index) continue;
      if (m.isViewOnce || m.isBurned || m.messageType == 'system') continue;
      if (m.content.trim().isEmpty) continue;
      if (_translations.containsKey(id) ||
          _inFlightIds.contains(id) ||
          _permanentlySkippedIds.contains(id)) {
        continue;
      }
      final retryAfter = _retryAfterById[id];
      if (retryAfter != null && now.isBefore(retryAfter)) {
        continue;
      }
      pendingIds.add(id);
    }

    if (pendingIds.isEmpty) return;

    _inFlightIds.addAll(pendingIds);
    _isTranslating = true;
    notifyListeners();

    try {
      for (int offset = 0;
          offset < pendingIds.length;
          offset += maxBatchSize) {
        if (!_isCurrentLocalOwner(epoch, ownerUid) ||
            _chatId != activeChatId ||
            _targetLang != activeLang) {
          return;
        }
        final int end = (offset + maxBatchSize < pendingIds.length)
            ? offset + maxBatchSize
            : pendingIds.length;
        final List<String> chunk = pendingIds.sublist(offset, end);

        final BatchTranslateResult result = batchTranslator != null
            ? await batchTranslator(chunk, activeLang)
            : await DmParityService.translateMessagesBatch(
                chatId: activeChatId,
                messageIds: chunk,
                targetLang: activeLang,
              );

        if (!_isCurrentLocalOwner(epoch, ownerUid) ||
            _chatId != activeChatId ||
            _targetLang != activeLang) {
          return;
        }

        if (result.notConfigured) {
          _isUnavailable = true;
          notifyListeners();
          return;
        }

        if (result.success) {
          for (final entry in result.errors.entries) {
            final errLower = entry.value.toLowerCase();
            if (errLower.contains('provider') ||
                errLower.contains('timeout') ||
                errLower.contains('not configured')) {
              _retryAfterById[entry.key] =
                  DateTime.now().add(const Duration(seconds: 30));
            } else {
              _permanentlySkippedIds.add(entry.key);
            }
          }
          if (result.translations.isNotEmpty) {
            _translations.addAll(result.translations);
            for (final id in result.translations.keys) {
              _retryAfterById.remove(id);
              _permanentlySkippedIds.remove(id);
            }
            notifyListeners();
          }
        } else {
          final cooldownUntil =
              DateTime.now().add(const Duration(seconds: 15));
          for (final id in chunk) {
            _retryAfterById[id] = cooldownUntil;
          }
        }
      }
    } catch (_) {
      final cooldownUntil = DateTime.now().add(const Duration(seconds: 15));
      if (_isCurrentLocalOwner(epoch, ownerUid) &&
          _chatId == activeChatId &&
          _targetLang == activeLang) {
        for (final id in pendingIds) {
          if (!_translations.containsKey(id) &&
              !_permanentlySkippedIds.contains(id)) {
            _retryAfterById[id] = cooldownUntil;
          }
        }
      }
    } finally {
      if (_isCurrentLocalOwner(epoch, ownerUid) &&
          _chatId == activeChatId &&
          _targetLang == activeLang) {
        _inFlightIds.removeAll(pendingIds);
        _isTranslating = _inFlightIds.isNotEmpty;
        notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _inFlightIds.clear();
    _translations.clear();
    _permanentlySkippedIds.clear();
    _retryAfterById.clear();
    super.dispose();
  }
}
