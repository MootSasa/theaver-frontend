/// Data models and default catalog for Theaver's on-device speech recognition
/// (`tinyasr` + `tinylid`, GPL-3.0-or-later).

enum OnDeviceSttAssetKind { core, languagePack }

class OnDeviceSttAsset {
  final String id;
  final String filename;
  final OnDeviceSttAssetKind kind;
  final String nameRu;
  final String nameEn;
  final List<String> languages;
  final int sizeBytes;
  final String url;
  final bool recommended;

  const OnDeviceSttAsset({
    required this.id,
    required this.filename,
    required this.kind,
    required this.nameRu,
    required this.nameEn,
    this.languages = const <String>[],
    required this.sizeBytes,
    required this.url,
    this.recommended = false,
  });

  /// Uncompressed filename stored on local disk (strips trailing `.gz`).
  String get localFilename =>
      filename.endsWith('.gz') ? filename.substring(0, filename.length - 3) : filename;

  String displayName(String localeCode) {
    final isRu = localeCode.toLowerCase().startsWith('ru');
    return isRu ? nameRu : nameEn;
  }

  bool supportsLanguage(String langCode) {
    final norm = normalizeSttLangCode(langCode);
    if (norm.isEmpty) return false;
    for (final lang in languages) {
      if (normalizeSttLangCode(lang) == norm) return true;
    }
    return false;
  }

  factory OnDeviceSttAsset.fromJson(Map<String, dynamic> json) {
    final kindRaw = (json['kind'] ?? '').toString();
    final langsRaw = json['languages'];
    final langs = <String>[];
    if (langsRaw is List) {
      for (final item in langsRaw) {
        final s = item?.toString().trim() ?? '';
        if (s.isNotEmpty) langs.add(s);
      }
    }
    final filename = (json['filename'] ?? '').toString().trim();
    return OnDeviceSttAsset(
      id: (json['id'] ?? '').toString().trim(),
      filename: filename,
      kind: kindRaw == 'core'
          ? OnDeviceSttAssetKind.core
          : OnDeviceSttAssetKind.languagePack,
      nameRu: (json['name_ru'] ?? json['id'] ?? '').toString().trim(),
      nameEn: (json['name_en'] ?? json['id'] ?? '').toString().trim(),
      languages: langs,
      sizeBytes: (json['size_bytes'] is num)
          ? (json['size_bytes'] as num).toInt()
          : int.tryParse((json['size_bytes'] ?? '0').toString()) ?? 0,
      url: (json['url'] ?? '/api/stt/models/$filename').toString().trim(),
      recommended: json['recommended'] == true,
    );
  }
}

class OnDeviceSttCatalog {
  final List<OnDeviceSttAsset> core;
  final List<OnDeviceSttAsset> languagePacks;

  const OnDeviceSttCatalog({
    required this.core,
    required this.languagePacks,
  });

  OnDeviceSttAsset? findPackById(String packId) {
    final clean = packId.trim();
    for (final p in languagePacks) {
      if (p.id == clean) return p;
    }
    return null;
  }

  OnDeviceSttAsset? findCoreById(String coreId) {
    final clean = coreId.trim();
    for (final c in core) {
      if (c.id == clean) return c;
    }
    return null;
  }

  /// Finds an installed language pack supporting [langCode].
  /// Prefers recommended packs (e.g., `en-ru-uk` for `en` when installed).
  OnDeviceSttAsset? findInstalledPackForLanguage(
    String langCode,
    Set<String> installedPackIds,
  ) {
    final norm = normalizeSttLangCode(langCode);
    if (norm.isEmpty || installedPackIds.isEmpty) return null;
    OnDeviceSttAsset? fallback;
    for (final pack in languagePacks) {
      if (!installedPackIds.contains(pack.id)) continue;
      if (pack.supportsLanguage(norm)) {
        if (pack.recommended) return pack;
        fallback ??= pack;
      }
    }
    return fallback;
  }

  /// Finds the best downloadable pack for [langCode] (even if not yet installed).
  OnDeviceSttAsset? findRecommendedPackForLanguage(String langCode) {
    final norm = normalizeSttLangCode(langCode);
    if (norm.isEmpty) return null;
    OnDeviceSttAsset? fallback;
    for (final pack in languagePacks) {
      if (pack.supportsLanguage(norm)) {
        if (pack.recommended) return pack;
        fallback ??= pack;
      }
    }
    return fallback;
  }

  /// Resolves the best installed pack to use for a live recording session given
  /// the user's current UI locale (falling back to any installed pack).
  OnDeviceSttAsset? resolveLivePack({
    required String uiLocaleCode,
    required Set<String> installedPackIds,
  }) {
    if (installedPackIds.isEmpty) return null;
    final byLocale = findInstalledPackForLanguage(uiLocaleCode, installedPackIds);
    if (byLocale != null) return byLocale;
    final byRu = findInstalledPackForLanguage('ru', installedPackIds);
    if (byRu != null) return byRu;
    final byEn = findInstalledPackForLanguage('en', installedPackIds);
    if (byEn != null) return byEn;
    for (final pack in languagePacks) {
      if (installedPackIds.contains(pack.id)) return pack;
    }
    return null;
  }

  static OnDeviceSttCatalog fromJson(Map<String, dynamic> json) {
    final coreList = <OnDeviceSttAsset>[];
    final packList = <OnDeviceSttAsset>[];
    if (json['core'] is List) {
      for (final item in (json['core'] as List)) {
        if (item is Map) {
          coreList.add(OnDeviceSttAsset.fromJson(Map<String, dynamic>.from(item)));
        }
      }
    }
    if (json['language_packs'] is List) {
      for (final item in (json['language_packs'] as List)) {
        if (item is Map) {
          packList.add(OnDeviceSttAsset.fromJson(Map<String, dynamic>.from(item)));
        }
      }
    }
    if (coreList.isEmpty || packList.isEmpty) {
      return embeddedDefault;
    }
    return OnDeviceSttCatalog(core: coreList, languagePacks: packList);
  }

  /// Embedded offline fallback catalog matching `backend/api/handlers_stt_models.go`.
  static const OnDeviceSttCatalog embeddedDefault = OnDeviceSttCatalog(
    core: <OnDeviceSttAsset>[
      OnDeviceSttAsset(
        id: 'silero_vad',
        filename: 'silero_vad.onnx.gz',
        kind: OnDeviceSttAssetKind.core,
        nameRu: 'Детектор речи (Silero VAD)',
        nameEn: 'Voice Activity Detector (Silero VAD)',
        sizeBytes: 1936861,
        url: '/api/stt/models/silero_vad.onnx.gz',
      ),
      OnDeviceSttAsset(
        id: 'tinylid',
        filename: 'tinylid.bin.gz',
        kind: OnDeviceSttAssetKind.core,
        nameRu: 'Определитель языка речи (58 языков)',
        nameEn: 'Spoken Language ID (58 languages)',
        sizeBytes: 3873157,
        url: '/api/stt/models/tinylid.bin.gz',
      ),
      OnDeviceSttAsset(
        id: 'tinypar',
        filename: 'tinypar.tpar.gz',
        kind: OnDeviceSttAssetKind.core,
        nameRu: 'Форматирование абзацев (tinypar)',
        nameEn: 'Paragraph formatter (tinypar)',
        sizeBytes: 714848,
        url: '/api/stt/models/tinypar.tpar.gz',
      ),
    ],
    languagePacks: <OnDeviceSttAsset>[
      OnDeviceSttAsset(
        id: 'en-ru-uk',
        filename: 'en-ru-uk.tzf.gz',
        kind: OnDeviceSttAssetKind.languagePack,
        nameRu: 'Русский, Английский, Украинский',
        nameEn: 'English, Russian, Ukrainian',
        languages: <String>['ru', 'en', 'uk'],
        sizeBytes: 33400935,
        url: '/api/stt/models/en-ru-uk.tzf.gz',
        recommended: true,
      ),
      OnDeviceSttAsset(
        id: 'fr-de',
        filename: 'fr-de.tzf.gz',
        kind: OnDeviceSttAssetKind.languagePack,
        nameRu: 'Французский, Немецкий',
        nameEn: 'French, German',
        languages: <String>['fr', 'de'],
        sizeBytes: 32274593,
        url: '/api/stt/models/fr-de.tzf.gz',
      ),
      OnDeviceSttAsset(
        id: 'en-es-it-pt',
        filename: 'en-es-it-pt.tzf.gz',
        kind: OnDeviceSttAssetKind.languagePack,
        nameRu: 'Испанский, Итальянский, Португальский, Английский',
        nameEn: 'Spanish, Italian, Portuguese, English',
        languages: <String>['es', 'it', 'pt', 'en'],
        sizeBytes: 32201841,
        url: '/api/stt/models/en-es-it-pt.tzf.gz',
      ),
      OnDeviceSttAsset(
        id: 'tr-az',
        filename: 'tr-az.tzf.gz',
        kind: OnDeviceSttAssetKind.languagePack,
        nameRu: 'Турецкий, Азербайджанский',
        nameEn: 'Turkish, Azerbaijani',
        languages: <String>['tr', 'az'],
        sizeBytes: 31313514,
        url: '/api/stt/models/tr-az.tzf.gz',
      ),
      OnDeviceSttAsset(
        id: 'kk-ky',
        filename: 'kk-ky.tzf.gz',
        kind: OnDeviceSttAssetKind.languagePack,
        nameRu: 'Казахский, Киргизский',
        nameEn: 'Kazakh, Kyrgyz',
        languages: <String>['kk', 'ky'],
        sizeBytes: 37758501,
        url: '/api/stt/models/kk-ky.tzf.gz',
      ),
      OnDeviceSttAsset(
        id: 'uz',
        filename: 'uz.tzf.gz',
        kind: OnDeviceSttAssetKind.languagePack,
        nameRu: 'Узбекский',
        nameEn: 'Uzbek',
        languages: <String>['uz'],
        sizeBytes: 34192850,
        url: '/api/stt/models/uz.tzf.gz',
      ),
      OnDeviceSttAsset(
        id: 'ka-hy',
        filename: 'ka-hy.tzf.gz',
        kind: OnDeviceSttAssetKind.languagePack,
        nameRu: 'Грузинский, Армянский',
        nameEn: 'Georgian, Armenian',
        languages: <String>['ka', 'hy'],
        sizeBytes: 36813389,
        url: '/api/stt/models/ka-hy.tzf.gz',
      ),
      OnDeviceSttAsset(
        id: 'pl-cs-sk',
        filename: 'pl-cs-sk.tzf.gz',
        kind: OnDeviceSttAssetKind.languagePack,
        nameRu: 'Польский, Чешский, Словацкий',
        nameEn: 'Polish, Czech, Slovak',
        languages: <String>['pl', 'cs', 'sk'],
        sizeBytes: 31813790,
        url: '/api/stt/models/pl-cs-sk.tzf.gz',
      ),
      OnDeviceSttAsset(
        id: 'bg-sr-hr-bs-sl-mk',
        filename: 'bg-sr-hr-bs-sl-mk.tzf.gz',
        kind: OnDeviceSttAssetKind.languagePack,
        nameRu: 'Болгарский, Сербский, Хорватский, Боснийский, Словенский, Македонский',
        nameEn: 'Bulgarian, Serbian, Croatian, Bosnian, Slovenian, Macedonian',
        languages: <String>['bg', 'sr', 'hr', 'bs', 'sl', 'mk'],
        sizeBytes: 36792926,
        url: '/api/stt/models/bg-sr-hr-bs-sl-mk.tzf.gz',
      ),
      OnDeviceSttAsset(
        id: 'nl-sv-no-da-is-af',
        filename: 'nl-sv-no-da-is-af.tzf.gz',
        kind: OnDeviceSttAssetKind.languagePack,
        nameRu: 'Нидерландский, Шведский, Норвежский, Датский, Исландский, Африкаанс',
        nameEn: 'Dutch, Swedish, Norwegian, Danish, Icelandic, Afrikaans',
        languages: <String>['nl', 'sv', 'no', 'nb', 'nn', 'da', 'is', 'af'],
        sizeBytes: 38278216,
        url: '/api/stt/models/nl-sv-no-da-is-af.tzf.gz',
      ),
      OnDeviceSttAsset(
        id: 'zh',
        filename: 'zh.tzf.gz',
        kind: OnDeviceSttAssetKind.languagePack,
        nameRu: 'Китайский (мандаринский)',
        nameEn: 'Chinese (Mandarin)',
        languages: <String>['zh'],
        sizeBytes: 37248441,
        url: '/api/stt/models/zh.tzf.gz',
      ),
      OnDeviceSttAsset(
        id: 'yue',
        filename: 'yue.tzf.gz',
        kind: OnDeviceSttAssetKind.languagePack,
        nameRu: 'Кантонский',
        nameEn: 'Cantonese',
        languages: <String>['yue'],
        sizeBytes: 39728127,
        url: '/api/stt/models/yue.tzf.gz',
      ),
      OnDeviceSttAsset(
        id: 'ja',
        filename: 'ja.tzf.gz',
        kind: OnDeviceSttAssetKind.languagePack,
        nameRu: 'Японский',
        nameEn: 'Japanese',
        languages: <String>['ja'],
        sizeBytes: 38764152,
        url: '/api/stt/models/ja.tzf.gz',
      ),
      OnDeviceSttAsset(
        id: 'ko',
        filename: 'ko.tzf.gz',
        kind: OnDeviceSttAssetKind.languagePack,
        nameRu: 'Корейский',
        nameEn: 'Korean',
        languages: <String>['ko'],
        sizeBytes: 37771646,
        url: '/api/stt/models/ko.tzf.gz',
      ),
      OnDeviceSttAsset(
        id: 'ar',
        filename: 'ar.tzf.gz',
        kind: OnDeviceSttAssetKind.languagePack,
        nameRu: 'Арабский',
        nameEn: 'Arabic',
        languages: <String>['ar'],
        sizeBytes: 31288207,
        url: '/api/stt/models/ar.tzf.gz',
      ),
      OnDeviceSttAsset(
        id: 'he',
        filename: 'he.tzf.gz',
        kind: OnDeviceSttAssetKind.languagePack,
        nameRu: 'Иврит',
        nameEn: 'Hebrew',
        languages: <String>['he', 'iw'],
        sizeBytes: 37799563,
        url: '/api/stt/models/he.tzf.gz',
      ),
      OnDeviceSttAsset(
        id: 'en-fa',
        filename: 'en-fa.tzf.gz',
        kind: OnDeviceSttAssetKind.languagePack,
        nameRu: 'Персидский (фарси), Английский',
        nameEn: 'Persian (Farsi), English',
        languages: <String>['fa', 'en'],
        sizeBytes: 30111631,
        url: '/api/stt/models/en-fa.tzf.gz',
      ),
      OnDeviceSttAsset(
        id: 'hi-mr-ur',
        filename: 'hi-mr-ur.tzf.gz',
        kind: OnDeviceSttAssetKind.languagePack,
        nameRu: 'Хинди, Маратхи, Урду',
        nameEn: 'Hindi, Marathi, Urdu',
        languages: <String>['hi', 'mr', 'ur'],
        sizeBytes: 31845599,
        url: '/api/stt/models/hi-mr-ur.tzf.gz',
      ),
      OnDeviceSttAsset(
        id: 'vi',
        filename: 'vi.tzf.gz',
        kind: OnDeviceSttAssetKind.languagePack,
        nameRu: 'Вьетнамский',
        nameEn: 'Vietnamese',
        languages: <String>['vi'],
        sizeBytes: 36794081,
        url: '/api/stt/models/vi.tzf.gz',
      ),
      OnDeviceSttAsset(
        id: 'id-ms',
        filename: 'id-ms.tzf.gz',
        kind: OnDeviceSttAssetKind.languagePack,
        nameRu: 'Индонезийский, Малайский',
        nameEn: 'Indonesian, Malay',
        languages: <String>['id', 'ms'],
        sizeBytes: 31307751,
        url: '/api/stt/models/id-ms.tzf.gz',
      ),
      OnDeviceSttAsset(
        id: 'th-lo',
        filename: 'th-lo.tzf.gz',
        kind: OnDeviceSttAssetKind.languagePack,
        nameRu: 'Тайский, Лаосский',
        nameEn: 'Thai, Lao',
        languages: <String>['th', 'lo'],
        sizeBytes: 36804890,
        url: '/api/stt/models/th-lo.tzf.gz',
      ),
      OnDeviceSttAsset(
        id: 'hu-fi-et',
        filename: 'hu-fi-et.tzf.gz',
        kind: OnDeviceSttAssetKind.languagePack,
        nameRu: 'Венгерский, Финский, Эстонский',
        nameEn: 'Hungarian, Finnish, Estonian',
        languages: <String>['hu', 'fi', 'et'],
        sizeBytes: 37774766,
        url: '/api/stt/models/hu-fi-et.tzf.gz',
      ),
      OnDeviceSttAsset(
        id: 'ro-sq',
        filename: 'ro-sq.tzf.gz',
        kind: OnDeviceSttAssetKind.languagePack,
        nameRu: 'Румынский, Албанский',
        nameEn: 'Romanian, Albanian',
        languages: <String>['ro', 'sq'],
        sizeBytes: 36809390,
        url: '/api/stt/models/ro-sq.tzf.gz',
      ),
      OnDeviceSttAsset(
        id: 'el',
        filename: 'el.tzf.gz',
        kind: OnDeviceSttAssetKind.languagePack,
        nameRu: 'Греческий',
        nameEn: 'Greek',
        languages: <String>['el'],
        sizeBytes: 35845004,
        url: '/api/stt/models/el.tzf.gz',
      ),
      OnDeviceSttAsset(
        id: 'lt-lv',
        filename: 'lt-lv.tzf.gz',
        kind: OnDeviceSttAssetKind.languagePack,
        nameRu: 'Литовский, Латышский',
        nameEn: 'Lithuanian, Latvian',
        languages: <String>['lt', 'lv'],
        sizeBytes: 36807639,
        url: '/api/stt/models/lt-lv.tzf.gz',
      ),
      OnDeviceSttAsset(
        id: 'en-km',
        filename: 'en-km.tzf.gz',
        kind: OnDeviceSttAssetKind.languagePack,
        nameRu: 'Кхмерский, Английский',
        nameEn: 'Khmer, English',
        languages: <String>['km', 'en'],
        sizeBytes: 30127841,
        url: '/api/stt/models/en-km.tzf.gz',
      ),
      OnDeviceSttAsset(
        id: 'my',
        filename: 'my.tzf.gz',
        kind: OnDeviceSttAssetKind.languagePack,
        nameRu: 'Бирманский',
        nameEn: 'Burmese',
        languages: <String>['my'],
        sizeBytes: 35838550,
        url: '/api/stt/models/my.tzf.gz',
      ),
      OnDeviceSttAsset(
        id: 'gu-bn-pa-si-or-as',
        filename: 'gu-bn-pa-si-or-as.tzf.gz',
        kind: OnDeviceSttAssetKind.languagePack,
        nameRu: 'Гуджарати, Бенгальский, Пенджаби, Сингальский, Ория, Ассамский',
        nameEn: 'Gujarati, Bengali, Punjabi, Sinhala, Odia, Assamese',
        languages: <String>['gu', 'bn', 'pa', 'si', 'or', 'as'],
        sizeBytes: 38290793,
        url: '/api/stt/models/gu-bn-pa-si-or-as.tzf.gz',
      ),
      OnDeviceSttAsset(
        id: 'ta-te-kn-ml',
        filename: 'ta-te-kn-ml.tzf.gz',
        kind: OnDeviceSttAssetKind.languagePack,
        nameRu: 'Тамильский, Телугу, Каннада, Малаялам',
        nameEn: 'Tamil, Telugu, Kannada, Malayalam',
        languages: <String>['ta', 'te', 'kn', 'ml'],
        sizeBytes: 38749394,
        url: '/api/stt/models/ta-te-kn-ml.tzf.gz',
      ),
    ],
  );
}

/// A single timed word emitted by `tinyasr` (both offline and live streaming).
class SttTimedWord {
  final String text;
  final double startSec;
  final double endSec;
  final bool join;

  const SttTimedWord({
    required this.text,
    required this.startSec,
    required this.endSec,
    this.join = false,
  });

  double get midSec => (startSec + endSec) * 0.5;

  factory SttTimedWord.fromJson(Map<dynamic, dynamic> json) {
    final startRaw = json['start'] ?? json['start_sec'] ?? 0;
    final endRaw = json['end'] ?? json['end_sec'] ?? startRaw;
    return SttTimedWord(
      text: (json['text'] ?? '').toString(),
      startSec: startRaw is num ? startRaw.toDouble() : double.tryParse('$startRaw') ?? 0.0,
      endSec: endRaw is num ? endRaw.toDouble() : double.tryParse('$endRaw') ?? 0.0,
      join: json['join'] == true,
    );
  }

  static List<SttTimedWord> listFromJson(dynamic raw) {
    if (raw is! List) return const <SttTimedWord>[];
    final out = <SttTimedWord>[];
    for (final item in raw) {
      if (item is Map) {
        final w = SttTimedWord.fromJson(item);
        if (w.text.isNotEmpty) {
          out.add(w);
        }
      }
    }
    return out;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SttTimedWord &&
          text == other.text &&
          startSec == other.startSec &&
          endSec == other.endSec &&
          join == other.join;

  @override
  int get hashCode => Object.hash(text, startSec, endSec, join);
}

/// Joins [words] into natural formatted text (preserving `tinypar` `\n\n` breaks
/// and `join` flags), optionally slicing strictly to words whose midpoint falls
/// inside `[trimStartSec, trimEndSec]`.
String joinSttTimedWords(
  List<SttTimedWord> words, {
  double? trimStartSec,
  double? trimEndSec,
}) {
  if (words.isEmpty) return '';
  final buf = StringBuffer();
  String lastChar = '';
  for (final w in words) {
    if (w.text.isEmpty) continue;
    if (trimStartSec != null && w.midSec < trimStartSec - 1e-4) continue;
    if (trimEndSec != null && w.midSec > trimEndSec + 1e-4) continue;
    if (buf.isEmpty && w.text.trim().isEmpty) continue;
    if (buf.isNotEmpty && !w.join && lastChar != '\n') {
      buf.write(' ');
    }
    buf.write(w.text);
    lastChar = w.text[w.text.length - 1];
  }
  return buf.toString().trim();
}

class OnDeviceSttLidResult {
  final bool ok;
  final String language;
  final double probability;
  final List<({String lang, double prob})> top;
  final String? error;

  const OnDeviceSttLidResult({
    required this.ok,
    this.language = '',
    this.probability = 0.0,
    this.top = const <({String lang, double prob})>[],
    this.error,
  });

  static List<({String lang, double prob})> parseTop(dynamic raw) {
    if (raw is! List) return const <({String lang, double prob})>[];
    final out = <({String lang, double prob})>[];
    for (final item in raw) {
      if (item is Map) {
        final lang = normalizeSttLangCode((item['lang'] ?? '').toString());
        final prob = item['prob'] is num ? (item['prob'] as num).toDouble() : 0.0;
        if (lang.isNotEmpty) {
          out.add((lang: lang, prob: prob));
        }
      }
    }
    return out;
  }
}

class OnDeviceSttTranscript {
  final bool ok;
  final String text;
  final String language;
  final double? score;
  final List<SttTimedWord> words;
  final String? error;

  const OnDeviceSttTranscript({
    required this.ok,
    this.text = '',
    this.language = '',
    this.score,
    this.words = const <SttTimedWord>[],
    this.error,
  });
}

enum OnDeviceSttLiveEventType { commit, replace, partial, language }

class OnDeviceSttLiveEvent {
  final OnDeviceSttLiveEventType type;
  final String text;
  final String language;
  final List<SttTimedWord> words;

  const OnDeviceSttLiveEvent({
    required this.type,
    this.text = '',
    this.language = '',
    this.words = const <SttTimedWord>[],
  });
}

String normalizeSttLangCode(String raw) {
  final trimmed = raw.trim().toLowerCase();
  if (trimmed.isEmpty) return '';
  final sep = trimmed.indexOf(RegExp(r'[-_]'));
  final base = sep >= 0 ? trimmed.substring(0, sep) : trimmed;
  if (base == 'auto' ||
      base == 'any' ||
      base == 'all' ||
      base == 'other' ||
      base == 'nospeech') {
    return '';
  }
  if (base == 'iw') return 'he';
  if (base == 'in') return 'id';
  if (base == 'mo') return 'ro';
  if (base == 'nb' || base == 'nn') return 'no';
  return base;
}

/// Maps an unsupported language code to its closest supported sister language in
/// `tinyasr`'s 29-pack catalog. Already-supported codes are returned as-is.
String resolveSisterLanguageFallback(
  String rawCode, {
  List<String> preferredLangs = const <String>[],
}) {
  final code = normalizeSttLangCode(rawCode);
  if (code.isEmpty) return '';
  if (OnDeviceSttCatalog.embeddedDefault.findRecommendedPackForLanguage(code) !=
      null) {
    return code;
  }
  switch (code) {
    case 'be':
      final normPrefs = preferredLangs.map(normalizeSttLangCode).toList();
      final ukPos = normPrefs.indexOf('uk');
      final ruPos = normPrefs.indexOf('ru');
      if (ukPos >= 0 && (ruPos < 0 || ukPos < ruPos)) {
        return 'uk';
      }
      return 'ru';
    case 'ca':
    case 'gl':
    case 'eu':
      return 'es';
    case 'tg':
      return 'fa';
    case 'tk':
      return 'tr';
    case 'tt':
    case 'ba':
    case 'mn':
      return 'ru';
    case 'ne':
      return 'hi';
    case 'tl':
    case 'cy':
    case 'ga':
    case 'mt':
    case 'sw':
      return 'en';
    default:
      return code;
  }
}

/// Canonical display names (RU / EN) for all 55+ languages supported by `tinyasr`.
const Map<String, ({String ru, String en})> kSttLanguageNames =
    <String, ({String ru, String en})>{
  'ru': (ru: 'Русский', en: 'Russian'),
  'en': (ru: 'Английский', en: 'English'),
  'uk': (ru: 'Украинский', en: 'Ukrainian'),
  'de': (ru: 'Немецкий', en: 'German'),
  'fr': (ru: 'Французский', en: 'French'),
  'es': (ru: 'Испанский', en: 'Spanish'),
  'it': (ru: 'Итальянский', en: 'Italian'),
  'pt': (ru: 'Португальский', en: 'Portuguese'),
  'tr': (ru: 'Турецкий', en: 'Turkish'),
  'az': (ru: 'Азербайджанский', en: 'Azerbaijani'),
  'kk': (ru: 'Казахский', en: 'Kazakh'),
  'ky': (ru: 'Киргизский', en: 'Kyrgyz'),
  'uz': (ru: 'Узбекский', en: 'Uzbek'),
  'ka': (ru: 'Грузинский', en: 'Georgian'),
  'hy': (ru: 'Армянский', en: 'Armenian'),
  'pl': (ru: 'Польский', en: 'Polish'),
  'cs': (ru: 'Чешский', en: 'Czech'),
  'sk': (ru: 'Словацкий', en: 'Slovak'),
  'bg': (ru: 'Болгарский', en: 'Bulgarian'),
  'sr': (ru: 'Сербский', en: 'Serbian'),
  'hr': (ru: 'Хорватский', en: 'Croatian'),
  'bs': (ru: 'Боснийский', en: 'Bosnian'),
  'sl': (ru: 'Словенский', en: 'Slovenian'),
  'mk': (ru: 'Македонский', en: 'Macedonian'),
  'nl': (ru: 'Нидерландский', en: 'Dutch'),
  'sv': (ru: 'Шведский', en: 'Swedish'),
  'no': (ru: 'Норвежский', en: 'Norwegian'),
  'da': (ru: 'Датский', en: 'Danish'),
  'is': (ru: 'Исландский', en: 'Icelandic'),
  'af': (ru: 'Африкаанс', en: 'Afrikaans'),
  'zh': (ru: 'Китайский', en: 'Chinese'),
  'yue': (ru: 'Кантонский', en: 'Cantonese'),
  'ja': (ru: 'Японский', en: 'Japanese'),
  'ko': (ru: 'Корейский', en: 'Korean'),
  'ar': (ru: 'Арабский', en: 'Arabic'),
  'he': (ru: 'Иврит', en: 'Hebrew'),
  'fa': (ru: 'Персидский', en: 'Persian'),
  'hi': (ru: 'Хинди', en: 'Hindi'),
  'mr': (ru: 'Маратхи', en: 'Marathi'),
  'ur': (ru: 'Урду', en: 'Urdu'),
  'vi': (ru: 'Вьетнамский', en: 'Vietnamese'),
  'id': (ru: 'Индонезийский', en: 'Indonesian'),
  'ms': (ru: 'Малайский', en: 'Malay'),
  'th': (ru: 'Тайский', en: 'Thai'),
  'lo': (ru: 'Лаосский', en: 'Lao'),
  'hu': (ru: 'Венгерский', en: 'Hungarian'),
  'fi': (ru: 'Финский', en: 'Finnish'),
  'et': (ru: 'Эстонский', en: 'Estonian'),
  'ro': (ru: 'Румынский', en: 'Romanian'),
  'sq': (ru: 'Албанский', en: 'Albanian'),
  'el': (ru: 'Греческий', en: 'Greek'),
  'lt': (ru: 'Литовский', en: 'Lithuanian'),
  'lv': (ru: 'Латышский', en: 'Latvian'),
  'km': (ru: 'Кхмерский', en: 'Khmer'),
  'my': (ru: 'Бирманский', en: 'Burmese'),
  'gu': (ru: 'Гуджарати', en: 'Gujarati'),
  'bn': (ru: 'Бенгальский', en: 'Bengali'),
  'pa': (ru: 'Пенджаби', en: 'Punjabi'),
  'si': (ru: 'Сингальский', en: 'Sinhala'),
  'or': (ru: 'Ория', en: 'Odia'),
  'as': (ru: 'Ассамский', en: 'Assamese'),
  'ta': (ru: 'Тамильский', en: 'Tamil'),
  'te': (ru: 'Телугу', en: 'Telugu'),
  'kn': (ru: 'Каннада', en: 'Kannada'),
  'ml': (ru: 'Малаялам', en: 'Malayalam'),
};

List<String> get allSupportedSttLanguages =>
    kSttLanguageNames.keys.toList(growable: false);

String sttLanguageDisplayName(String rawCode, {bool isRu = true}) {
  final code = normalizeSttLangCode(rawCode);
  if (code.isEmpty) {
    return isRu ? 'Авто' : 'Auto';
  }
  final entry = kSttLanguageNames[code];
  if (entry != null) {
    return isRu ? entry.ru : entry.en;
  }
  return code.toUpperCase();
}

String formatSttBytes(int bytes, {bool isRu = true}) {
  if (bytes <= 0) return isRu ? '0 МБ' : '0 MB';
  final mb = bytes / (1024 * 1024);
  if (mb >= 100) {
    return '${mb.toStringAsFixed(0)} ${isRu ? 'МБ' : 'MB'}';
  }
  return '${mb.toStringAsFixed(1)} ${isRu ? 'МБ' : 'MB'}';
}
