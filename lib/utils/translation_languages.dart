/// Shared language catalog and locale formatting helpers for Telegram-style
/// language-agnostic message and chat translation.
class TranslationLanguageOption {
  final String code;
  final String nativeName;
  final String englishName;
  final String russianName;
  final String russianAccusative;

  const TranslationLanguageOption({
    required this.code,
    required this.nativeName,
    required this.englishName,
    required this.russianName,
    required this.russianAccusative,
  });
}

class TranslationLanguages {
  TranslationLanguages._();

  static const List<TranslationLanguageOption> all = [
    TranslationLanguageOption(code: 'en', nativeName: 'English', englishName: 'English', russianName: 'Английский', russianAccusative: 'английский'),
    TranslationLanguageOption(code: 'ru', nativeName: 'Русский', englishName: 'Russian', russianName: 'Русский', russianAccusative: 'русский'),
    TranslationLanguageOption(code: 'uk', nativeName: 'Українська', englishName: 'Ukrainian', russianName: 'Украинский', russianAccusative: 'украинский'),
    TranslationLanguageOption(code: 'be', nativeName: 'Беларуская', englishName: 'Belarusian', russianName: 'Белорусский', russianAccusative: 'белорусский'),
    TranslationLanguageOption(code: 'kk', nativeName: 'Қазақша', englishName: 'Kazakh', russianName: 'Казахский', russianAccusative: 'казахский'),
    TranslationLanguageOption(code: 'de', nativeName: 'Deutsch', englishName: 'German', russianName: 'Немецкий', russianAccusative: 'немецкий'),
    TranslationLanguageOption(code: 'fr', nativeName: 'Français', englishName: 'French', russianName: 'Французский', russianAccusative: 'французский'),
    TranslationLanguageOption(code: 'es', nativeName: 'Español', englishName: 'Spanish', russianName: 'Испанский', russianAccusative: 'испанский'),
    TranslationLanguageOption(code: 'it', nativeName: 'Italiano', englishName: 'Italian', russianName: 'Итальянский', russianAccusative: 'итальянский'),
    TranslationLanguageOption(code: 'pt', nativeName: 'Português', englishName: 'Portuguese', russianName: 'Португальский', russianAccusative: 'португальский'),
    TranslationLanguageOption(code: 'pl', nativeName: 'Polski', englishName: 'Polish', russianName: 'Польский', russianAccusative: 'польский'),
    TranslationLanguageOption(code: 'nl', nativeName: 'Nederlands', englishName: 'Dutch', russianName: 'Нидерландский', russianAccusative: 'нидерландский'),
    TranslationLanguageOption(code: 'cs', nativeName: 'Čeština', englishName: 'Czech', russianName: 'Чешский', russianAccusative: 'чешский'),
    TranslationLanguageOption(code: 'sk', nativeName: 'Slovenčina', englishName: 'Slovak', russianName: 'Словацкий', russianAccusative: 'словацкий'),
    TranslationLanguageOption(code: 'bg', nativeName: 'Български', englishName: 'Bulgarian', russianName: 'Болгарский', russianAccusative: 'болгарский'),
    TranslationLanguageOption(code: 'sr', nativeName: 'Српски', englishName: 'Serbian', russianName: 'Сербский', russianAccusative: 'сербский'),
    TranslationLanguageOption(code: 'hr', nativeName: 'Hrvatski', englishName: 'Croatian', russianName: 'Хорватский', russianAccusative: 'хорватский'),
    TranslationLanguageOption(code: 'ro', nativeName: 'Română', englishName: 'Romanian', russianName: 'Румынский', russianAccusative: 'румынский'),
    TranslationLanguageOption(code: 'hu', nativeName: 'Magyar', englishName: 'Hungarian', russianName: 'Венгерский', russianAccusative: 'венгерский'),
    TranslationLanguageOption(code: 'el', nativeName: 'Ελληνικά', englishName: 'Greek', russianName: 'Греческий', russianAccusative: 'греческий'),
    TranslationLanguageOption(code: 'tr', nativeName: 'Türkçe', englishName: 'Turkish', russianName: 'Турецкий', russianAccusative: 'турецкий'),
    TranslationLanguageOption(code: 'fi', nativeName: 'Suomi', englishName: 'Finnish', russianName: 'Финский', russianAccusative: 'финский'),
    TranslationLanguageOption(code: 'sv', nativeName: 'Svenska', englishName: 'Swedish', russianName: 'Шведский', russianAccusative: 'шведский'),
    TranslationLanguageOption(code: 'no', nativeName: 'Norsk', englishName: 'Norwegian', russianName: 'Норвежский', russianAccusative: 'норвежский'),
    TranslationLanguageOption(code: 'da', nativeName: 'Dansk', englishName: 'Danish', russianName: 'Датский', russianAccusative: 'датский'),
    TranslationLanguageOption(code: 'et', nativeName: 'Eesti', englishName: 'Estonian', russianName: 'Эстонский', russianAccusative: 'эстонский'),
    TranslationLanguageOption(code: 'lv', nativeName: 'Latviešu', englishName: 'Latvian', russianName: 'Латышский', russianAccusative: 'латышский'),
    TranslationLanguageOption(code: 'lt', nativeName: 'Lietuvių', englishName: 'Lithuanian', russianName: 'Литовский', russianAccusative: 'литовский'),
    TranslationLanguageOption(code: 'ka', nativeName: 'ქართული', englishName: 'Georgian', russianName: 'Грузинский', russianAccusative: 'грузинский'),
    TranslationLanguageOption(code: 'hy', nativeName: 'Հայերեն', englishName: 'Armenian', russianName: 'Армянский', russianAccusative: 'армянский'),
    TranslationLanguageOption(code: 'az', nativeName: 'Azərbaycan', englishName: 'Azerbaijani', russianName: 'Азербайджанский', russianAccusative: 'азербайджанский'),
    TranslationLanguageOption(code: 'uz', nativeName: 'Oʻzbekcha', englishName: 'Uzbek', russianName: 'Узбекский', russianAccusative: 'узбекский'),
    TranslationLanguageOption(code: 'ar', nativeName: 'العربية', englishName: 'Arabic', russianName: 'Арабский', russianAccusative: 'арабский'),
    TranslationLanguageOption(code: 'he', nativeName: 'עברית', englishName: 'Hebrew', russianName: 'Иврит', russianAccusative: 'иврит'),
    TranslationLanguageOption(code: 'fa', nativeName: 'فارسی', englishName: 'Persian', russianName: 'Персидский', russianAccusative: 'персидский'),
    TranslationLanguageOption(code: 'hi', nativeName: 'हिन्दी', englishName: 'Hindi', russianName: 'Хинди', russianAccusative: 'хинди'),
    TranslationLanguageOption(code: 'bn', nativeName: 'বাংলা', englishName: 'Bengali', russianName: 'Бенгальский', russianAccusative: 'бенгальский'),
    TranslationLanguageOption(code: 'zh', nativeName: '中文', englishName: 'Chinese', russianName: 'Китайский', russianAccusative: 'китайский'),
    TranslationLanguageOption(code: 'ja', nativeName: '日本語', englishName: 'Japanese', russianName: 'Японский', russianAccusative: 'японский'),
    TranslationLanguageOption(code: 'ko', nativeName: '한국어', englishName: 'Korean', russianName: 'Корейский', russianAccusative: 'корейский'),
    TranslationLanguageOption(code: 'vi', nativeName: 'Tiếng Việt', englishName: 'Vietnamese', russianName: 'Вьетнамский', russianAccusative: 'вьетнамский'),
    TranslationLanguageOption(code: 'th', nativeName: 'ไทย', englishName: 'Thai', russianName: 'Тайский', russianAccusative: 'тайский'),
    TranslationLanguageOption(code: 'id', nativeName: 'Bahasa Indonesia', englishName: 'Indonesian', russianName: 'Индонезийский', russianAccusative: 'индонезийский'),
    TranslationLanguageOption(code: 'ms', nativeName: 'Bahasa Melayu', englishName: 'Malay', russianName: 'Малайский', russianAccusative: 'малайский'),
  ];

  static final Map<String, TranslationLanguageOption> _byCode = {
    for (final opt in all) opt.code: opt,
  };

  static String baseCode(String raw) {
    final cleaned = raw.trim().toLowerCase().replaceAll('_', '-');
    if (cleaned.isEmpty) return '';
    return cleaned.split('-').first;
  }

  static TranslationLanguageOption? find(String raw) => _byCode[baseCode(raw)];

  static String displayName(String raw, {String uiLocale = 'ru'}) {
    final code = baseCode(raw);
    final opt = _byCode[code];
    if (opt == null) return code.toUpperCase();
    return baseCode(uiLocale) == 'ru' ? opt.russianName : opt.englishName;
  }

  static String targetAccusativeName(String raw, {String uiLocale = 'ru'}) {
    final code = baseCode(raw);
    final opt = _byCode[code];
    if (opt == null) return code.toUpperCase();
    return baseCode(uiLocale) == 'ru' ? opt.russianAccusative : opt.englishName;
  }

  static String translateToLabel(String targetLang, {String uiLocale = 'ru'}) {
    final targetName = targetAccusativeName(targetLang, uiLocale: uiLocale);
    if (baseCode(uiLocale) == 'ru') {
      return 'Перевести на $targetName';
    }
    return 'Translate to $targetName';
  }

  static String doNotTranslateLangLabel(String langCode, {String uiLocale = 'ru'}) {
    final name = targetAccusativeName(langCode, uiLocale: uiLocale);
    if (baseCode(uiLocale) == 'ru') {
      return 'Не переводить $name';
    }
    return 'Do not translate $name';
  }
}
