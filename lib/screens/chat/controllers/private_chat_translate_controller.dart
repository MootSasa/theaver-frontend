import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../services/account_manager.dart';
import '../../../services/chat_service.dart';
import '../../../services/database/app_database.dart' show MessageSendStatus;
import '../../../services/dm_parity_service.dart';
import '../../../services/settings_service.dart';
import '../../../utils/translation_languages.dart';

typedef BatchTranslateFn = Future<BatchTranslateResult> Function(
  List<String> ids,
  String targetLang,
);

typedef DetectLanguagesFn = Future<DetectChatLanguagesResult> Function(
  List<String> ids,
  String targetLang,
  List<String> excludeLangs,
);

/// Unified controller managing per-account auto-translate state, server-backed
/// language-agnostic detection, "Do Not Translate" exclusions, and batched
/// (`<= 25`) in-RAM message translation across Private, Group, and Channel chats.
class PrivateChatTranslateController extends ChangeNotifier {
  static const int maxBatchSize = 25;
  static const int maxDetectBatchSize = 40;
  static const String _prefsKeyBase = 'auto_translate_chats';

  static final RegExp _urlRegex = RegExp(r'https?://\S+|www\.\S+', caseSensitive: false);
  static final RegExp _emailRegex = RegExp(r'\b[\w.+-]+@[\w-]+\.[\w.-]+\b');
  static final RegExp _mentionOrTagRegex = RegExp(r'(^|\s)[@#]\S+');
  static final RegExp _anyLetterRegex = RegExp(r'\p{L}', unicode: true);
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
  String _uiLang = 'ru';
  String _targetLang = 'ru';
  String? _ownerUserId;
  String? _accountUidAtSwitch;
  int _accountEpoch = 0;

  bool _autoTranslateEnabled = false;
  bool _showOriginal = false;
  bool _offerDismissed = false;
  bool _isTranslating = false;
  bool _isUnavailable = false;
  bool _detectionUnsupported = false;
  bool? _serverShouldOfferBanner;
  String _detectedDominantLang = '';
  String _lastDetectSignature = '';
  Timer? _detectDebounceTimer;
  bool _disposed = false;

  final Map<String, TranslationResult> _translations =
      <String, TranslationResult>{};
  final Map<String, DetectedMessageLanguage> _detectedLangByMsgId =
      <String, DetectedMessageLanguage>{};
  final Set<String> _inFlightIds = <String>{};
  final Set<String> _skippedIds = <String>{};
  final Set<String> _permanentlySkippedIds = <String>{};
  final Map<String, DateTime> _retryAfterById = <String, DateTime>{};

  String get chatId => _chatId;
  String get uiLang => _uiLang;
  String get targetLang => _targetLang;
  String get detectedDominantLang => _detectedDominantLang;
  bool get autoTranslateEnabled => _autoTranslateEnabled;
  bool get showOriginal => _showOriginal;
  bool get offerDismissed => _offerDismissed;
  bool get isTranslating => _isTranslating;
  bool get isUnavailable => _isUnavailable;

  Map<String, TranslationResult> get translations =>
      Map<String, TranslationResult>.unmodifiable(_translations);

  TranslationResult? translationFor(String messageId) =>
      _translations[messageId];

  bool isMessageInFlight(String messageId) => _inFlightIds.contains(messageId);

  DetectedMessageLanguage? detectedLanguageFor(String messageId) =>
      _detectedLangByMsgId[messageId];

  /// Effective list of excluded languages ("Do Not Translate" + active targetLang).
  List<String> effectiveExcludeLangs() {
    final excluded = SettingsService().effectiveDoNotTranslateLanguages(_uiLang);
    final baseTarget = TranslationLanguages.baseCode(_targetLang);
    final merged = <String>{
      ...excluded.map(TranslationLanguages.baseCode).where((e) => e.isNotEmpty),
      if (baseTarget.isNotEmpty) baseTarget,
    };
    return merged.toList()..sort();
  }

  /// Whether the Telegram-style "Translate to <Lang>" offer banner should show.
  bool shouldOfferBanner(List<Message> messages) {
    if (_autoTranslateEnabled || _offerDismissed || _isUnavailable) {
      return false;
    }
    if (!SettingsService().translateEntireChats) {
      return false;
    }
    if (_serverShouldOfferBanner != null) {
      return _serverShouldOfferBanner!;
    }
    if (_detectionUnsupported) {
      return hasForeignIncomingMessages(messages);
    }
    return false;
  }

  /// Whether any text in [text] contains actual Unicode letters after stripping
  /// URLs, emails, and @mentions/#hashtags.
  static bool hasTranslatableLetters(String text) {
    final cleaned = text
        .replaceAll(_urlRegex, ' ')
        .replaceAll(_emailRegex, ' ')
        .replaceAll(_mentionOrTagRegex, ' ')
        .trim();
    if (cleaned.isEmpty) return false;
    return _anyLetterRegex.hasMatch(cleaned);
  }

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

    _detectDebounceTimer?.cancel();
    _detectDebounceTimer = null;

    final normalizedLang = TranslationLanguages.baseCode(targetLang).isEmpty
        ? 'en'
        : TranslationLanguages.baseCode(targetLang);
    final String prefsKey = _storageKeyFor(userId);
    final String? switchUid = AccountManager().currentAccount?.userId;

    _chatId = chatId;
    _uiLang = normalizedLang;
    _targetLang = normalizedLang;
    _ownerUserId = userId;
    _accountUidAtSwitch = switchUid;
    _accountEpoch = accountEpoch;
    _autoTranslateEnabled = false;
    _showOriginal = false;
    _offerDismissed = false;
    _isTranslating = false;
    _isUnavailable = false;
    _detectionUnsupported = false;
    _serverShouldOfferBanner = null;
    _detectedDominantLang = '';
    _lastDetectSignature = '';
    _translations.clear();
    _detectedLangByMsgId.clear();
    _inFlightIds.clear();
    _skippedIds.clear();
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

  /// Changes the target translation language for the current chat session
  /// ("Перевести на другой язык…") and clears cached translations.
  void setTargetLang(String newTargetLang) {
    if (_disposed) return;
    final norm = TranslationLanguages.baseCode(newTargetLang);
    if (norm.isEmpty || norm == _targetLang) return;
    _targetLang = norm;
    _showOriginal = false;
    _translations.clear();
    _skippedIds.clear();
    _inFlightIds.clear();
    _retryAfterById.clear();
    _lastDetectSignature = '';
    _recomputeOfferFromCachedDetections();
    notifyListeners();
  }

  /// Re-syncs exclusion state when the user changes Language / Do Not Translate
  /// settings (either from Settings screen or via the chat banner's menu).
  void onSettingsChanged({String? activeUiLang}) {
    if (_disposed) return;
    if (activeUiLang != null && activeUiLang.trim().isNotEmpty) {
      final normUi = TranslationLanguages.baseCode(activeUiLang);
      if (normUi.isNotEmpty) _uiLang = normUi;
    }
    final excluded = effectiveExcludeLangs().toSet();
    _translations.removeWhere((id, tr) {
      final src = TranslationLanguages.baseCode(tr.sourceLang);
      return src.isNotEmpty && excluded.contains(src);
    });
    _skippedIds.clear();
    _lastDetectSignature = '';
    _recomputeOfferFromCachedDetections();
    notifyListeners();
  }

  /// Adds [langCode] to the user's "Do Not Translate" list right from the chat
  /// banner menu and immediately updates the banner and cached translations.
  Future<void> excludeLanguage(String langCode) async {
    final norm = TranslationLanguages.baseCode(langCode);
    if (norm.isEmpty) return;
    await SettingsService().addDoNotTranslateLanguage(
      norm,
      activeUiLang: _uiLang,
    );
    if (_disposed) return;
    onSettingsChanged();
    if (_autoTranslateEnabled && _serverShouldOfferBanner == false) {
      await setAutoTranslateEnabled(false);
    }
  }

  void _recomputeOfferFromCachedDetections() {
    if (_detectedLangByMsgId.isEmpty) {
      _serverShouldOfferBanner = null;
      _detectedDominantLang = '';
      return;
    }
    final excluded = effectiveExcludeLangs().toSet();
    final counts = <String, int>{};
    for (final entry in _detectedLangByMsgId.values) {
      if (!entry.translatable) continue;
      final lang = TranslationLanguages.baseCode(entry.lang);
      if (lang.isEmpty || excluded.contains(lang)) continue;
      counts[lang] = (counts[lang] ?? 0) + 1;
    }
    if (counts.isEmpty) {
      _detectedDominantLang = '';
      _serverShouldOfferBanner = false;
      return;
    }
    String bestLang = '';
    int bestCount = 0;
    counts.forEach((lang, cnt) {
      if (cnt > bestCount) {
        bestCount = cnt;
        bestLang = lang;
      }
    });
    _detectedDominantLang = bestLang;
    // Let next debounced server detection confirm exact letter-weight threshold if >0.
    _serverShouldOfferBanner = bestCount >= 2;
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

  /// Debounced server-backed language detection across recent messages in the chat.
  void scheduleLanguageDetection(
    List<Message> messages, {
    Duration debounce = const Duration(milliseconds: 250),
    DetectLanguagesFn? detector,
  }) {
    if (_disposed || _isUnavailable || _chatId.isEmpty) return;
    if (!SettingsService().translateEntireChats && !_autoTranslateEnabled) {
      return;
    }
    final ids = _collectDetectableIds(messages);
    if (ids.isEmpty) return;

    final excludeLangs = effectiveExcludeLangs();
    final sig = '$_chatId|$_targetLang|${excludeLangs.join(',')}|${ids.join(',')}';
    if (sig == _lastDetectSignature) return;

    _detectDebounceTimer?.cancel();
    _detectDebounceTimer = Timer(debounce, () {
      if (_disposed) return;
      unawaited(detectLanguagesNow(messages, detector: detector));
    });
  }

  List<String> _collectDetectableIds(List<Message> messages) {
    final ids = <String>[];
    final seen = <String>{};
    // Collect up to 40 most recent sent text messages (order-agnostic: walk both ends if reversed)
    for (final m in messages) {
      if (ids.length >= maxDetectBatchSize) break;
      final id = m.id.trim();
      if (id.isEmpty || !seen.add(id)) continue;
      if (m.sendStatus != MessageSendStatus.sent.index) continue;
      if (m.isViewOnce || m.isBurned || m.messageType == 'system') continue;
      if (!hasTranslatableLetters(m.content)) continue;
      ids.add(id);
    }
    return ids;
  }

  /// Runs server-backed language detection immediately (used by debouncer & tests).
  Future<void> detectLanguagesNow(
    List<Message> messages, {
    DetectLanguagesFn? detector,
  }) async {
    if (_disposed || _isUnavailable || _chatId.isEmpty) return;
    if (!SettingsService().translateEntireChats && !_autoTranslateEnabled) {
      return;
    }

    final int epoch = _accountEpoch;
    final String? ownerUid = _ownerUserId;
    final String activeChatId = _chatId;
    final String activeLang = _targetLang;
    final List<String> excludeLangs = effectiveExcludeLangs();
    final List<String> ids = _collectDetectableIds(messages);
    if (ids.isEmpty) return;

    final sig = '$activeChatId|$activeLang|${excludeLangs.join(',')}|${ids.join(',')}';
    if (sig == _lastDetectSignature) return;
    _lastDetectSignature = sig;

    try {
      final DetectChatLanguagesResult res = detector != null
          ? await detector(ids, activeLang, excludeLangs)
          : await DmParityService.detectChatLanguages(
              chatId: activeChatId,
              messageIds: ids,
              targetLang: activeLang,
              excludeLangs: excludeLangs,
            );

      if (!_isCurrentLocalOwner(epoch, ownerUid) ||
          _chatId != activeChatId ||
          _targetLang != activeLang) {
        return;
      }

      if (res.notConfigured) {
        _isUnavailable = true;
        _serverShouldOfferBanner = false;
        notifyListeners();
        return;
      }

      if (!res.success) {
        // Allow retry on next message batch
        _lastDetectSignature = '';
        return;
      }

      if (res.unsupported) {
        _detectionUnsupported = true;
        _serverShouldOfferBanner = null;
        notifyListeners();
        return;
      }

      final excludeSet = excludeLangs.toSet();
      _detectedLangByMsgId.addAll(res.languages);
      for (final entry in res.languages.entries) {
        final info = entry.value;
        final lang = TranslationLanguages.baseCode(info.lang);
        if (!info.translatable || lang.isEmpty || excludeSet.contains(lang)) {
          _skippedIds.add(entry.key);
        }
      }
      _detectedDominantLang = res.dominantLang;
      _serverShouldOfferBanner = res.shouldOfferTranslate;
      notifyListeners();
    } catch (_) {
      if (_isCurrentLocalOwner(epoch, ownerUid) && _chatId == activeChatId) {
        _lastDetectSignature = '';
      }
    }
  }

  /// Fallback script heuristic used ONLY when upstream does not support `/detect-languages`.
  bool hasForeignIncomingMessages(List<Message> messages) {
    int foreignCount = 0;
    for (final m in messages) {
      if (m.isViewOnce || m.isBurned || m.messageType == 'system') continue;
      final text = m.content.trim();
      if (text.isEmpty) continue;
      if (looksForeignForTargetLang(text, _targetLang)) {
        foreignCount++;
        final cleaned = text
            .replaceAll(_urlRegex, ' ')
            .replaceAll(_emailRegex, ' ')
            .replaceAll(_mentionOrTagRegex, ' ')
            .trim();
        final words = cleaned.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).length;
        if (foreignCount >= 2 || (cleaned.length >= 20 && words >= 3)) {
          return true;
        }
      }
    }
    return false;
  }

  /// Heuristic script check determining whether [text] appears to be written in
  /// a script foreign to [targetLang].
  static bool looksForeignForTargetLang(String text, String targetLang) {
    final cleaned = text
        .replaceAll(_urlRegex, ' ')
        .replaceAll(_emailRegex, ' ')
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

    final String baseLang = TranslationLanguages.baseCode(targetLang);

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

  /// Translates uncached eligible messages (both incoming and own, excluding
  /// non-text and excluded/same-language messages) in chunks of at most
  /// [maxBatchSize] (`25`), guarding every async boundary against chat/account
  /// switches and suppressing no-op/same-language results.
  Future<void> requestBatchTranslation(
    List<Message> visibleMessages, {
    BatchTranslateFn? batchTranslator,
  }) async {
    if (_disposed || _isUnavailable || _chatId.isEmpty) return;

    final int epoch = _accountEpoch;
    final String? ownerUid = _ownerUserId;
    final String activeChatId = _chatId;
    final String activeLang = _targetLang;
    final List<String> excludeLangs = effectiveExcludeLangs();
    final Set<String> excludeSet = excludeLangs.toSet();

    final now = DateTime.now();
    final List<String> pendingIds = <String>[];
    final Map<String, String> originalTextById = <String, String>{};
    final Set<String> seenIds = <String>{};
    for (final m in visibleMessages) {
      final id = m.id.trim();
      if (id.isEmpty || !seenIds.add(id)) continue;
      if (m.sendStatus != MessageSendStatus.sent.index) continue;
      if (m.isViewOnce || m.isBurned || m.messageType == 'system') continue;
      final trimmed = m.content.trim();
      if (trimmed.isEmpty || !hasTranslatableLetters(trimmed)) continue;
      if (_translations.containsKey(id) ||
          _inFlightIds.contains(id) ||
          _skippedIds.contains(id) ||
          _permanentlySkippedIds.contains(id)) {
        continue;
      }
      // If detection already told us this message is in an excluded/native language, skip it.
      final detected = _detectedLangByMsgId[id];
      if (detected != null) {
        final detLang = TranslationLanguages.baseCode(detected.lang);
        if (!detected.translatable ||
            detLang.isEmpty ||
            excludeSet.contains(detLang)) {
          _skippedIds.add(id);
          continue;
        }
      }
      final retryAfter = _retryAfterById[id];
      if (retryAfter != null && now.isBefore(retryAfter)) {
        continue;
      }
      originalTextById[id] = trimmed;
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
                excludeLangs: excludeLangs,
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
          if (result.skipped.isNotEmpty) {
            _skippedIds.addAll(result.skipped.keys);
          }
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
          bool changed = false;
          for (final entry in result.translations.entries) {
            final id = entry.key;
            final tr = entry.value;
            final srcBase = TranslationLanguages.baseCode(tr.sourceLang);
            final tgtBase = TranslationLanguages.baseCode(activeLang);
            final orig = originalTextById[id];
            final translatedTrimmed = tr.translatedText.trim();

            final bool isNoOp = translatedTrimmed.isEmpty ||
                (orig != null && translatedTrimmed == orig) ||
                (srcBase.isNotEmpty &&
                    (srcBase == tgtBase || excludeSet.contains(srcBase)));
            if (isNoOp) {
              _skippedIds.add(id);
              _retryAfterById.remove(id);
              continue;
            }
            _translations[id] = tr;
            _retryAfterById.remove(id);
            _permanentlySkippedIds.remove(id);
            changed = true;
          }
          if (changed) {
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
              !_skippedIds.contains(id) &&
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
    _detectDebounceTimer?.cancel();
    _detectDebounceTimer = null;
    _inFlightIds.clear();
    _translations.clear();
    _detectedLangByMsgId.clear();
    _skippedIds.clear();
    _permanentlySkippedIds.clear();
    _retryAfterById.clear();
    super.dispose();
  }
}
