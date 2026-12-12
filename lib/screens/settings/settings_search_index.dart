import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import '../../utils/link_opener.dart';
import '../../utils/swipe_back_route.dart';
import '../auth/login_screen.dart';
import 'about_theaver_screen.dart';
import 'accounts_screen.dart';
import 'advanced_theme_colors_screen.dart';
import 'badge_settings_screen.dart';
import 'blocked_users_screen.dart';
import 'app_icon_screen.dart';
import 'app_lock_screen.dart';
import 'appearance_advanced_screen.dart';
import 'appearance_screen.dart';
import 'auto_delete_messages_screen.dart';
import 'auto_download_settings_screen.dart';
import 'bots_and_mini_apps_screen.dart';
import 'campaigns_hub_screen.dart';
import 'change_email_screen.dart';
import 'chat_advanced_settings_screen.dart';
import 'chat_settings_screen.dart';
import 'chat_type_notifications_screen.dart';
import 'devices_screen.dart';
import 'edit_profile_screen.dart';
import 'folder_edit_screen.dart';
import 'folders_screen.dart';
import 'in_app_browser_settings_screen.dart';
import 'language_screen.dart';
import 'network_usage_screen.dart';
import 'notification_exceptions_screen.dart';
import 'notifications_screen.dart';
import 'power_saving_screen.dart';
import 'privacy_screen.dart';
import 'profile_customization_screen.dart';
import 'profile_screen.dart';
import 'storage_screen.dart';
import 'storage_usage_screen.dart';
import 'two_factor_screen.dart';
import 'voice_audio_settings_screen.dart';
import 'wallpaper_screen.dart';

/// Descriptor for a searchable item inside SettingsScreen.
class SettingsSearchEntry {
  final String id;
  final String titleKey;
  final String fallbackTitle;
  final String sectionKey;
  final String fallbackSection;
  final List<String> keywords;
  final IconData icon;
  final bool isWebHidden;
  final void Function(BuildContext context)? onSelect;

  const SettingsSearchEntry({
    required this.id,
    required this.titleKey,
    required this.fallbackTitle,
    required this.sectionKey,
    required this.fallbackSection,
    required this.keywords,
    required this.icon,
    this.isWebHidden = false,
    this.onSelect,
  });

  String resolveTitle(String Function(String)? translate) {
    final t = translate?.call(titleKey);
    if (t == null || t == titleKey || t.trim().isEmpty) return fallbackTitle;
    return t;
  }

  String resolveSection(String Function(String)? translate) {
    final t = translate?.call(sectionKey);
    if (t == null || t == sectionKey || t.trim().isEmpty) {
      return fallbackSection;
    }
    return t;
  }
}

/// Centralized settings search catalog supporting localized RU/EN queries
/// and platform filtering (e.g. hiding native update entries on Web).
class SettingsSearchIndex {
  SettingsSearchIndex._();

  static void _push(BuildContext context, Widget screen) {
    Navigator.push(
      context,
      SwipeBackPageRoute(builder: (_) => screen),
    );
  }

  static List<SettingsSearchEntry> defaultEntries() {
    return [
      SettingsSearchEntry(
        id: 'profile',
        titleKey: 'settings_profile',
        fallbackTitle: 'Мой профиль',
        sectionKey: 'accounts_title',
        fallbackSection: 'Профиль и аккаунт',
        keywords: const ['profile', 'профиль', 'аватар', 'био', 'имя', 'юзернейм'],
        icon: Icons.person_outline,
        onSelect: (c) => _push(c, const ProfileScreen()),
      ),
      SettingsSearchEntry(
        id: 'edit_profile',
        titleKey: 'edit_profile',
        fallbackTitle: 'Редактировать профиль',
        sectionKey: 'settings_profile',
        fallbackSection: 'Профиль и аккаунт',
        keywords: const ['edit', 'name', 'birthday', 'редактировать', 'день рождения', 'имя', 'о себе'],
        icon: Icons.edit_outlined,
        onSelect: (c) => _push(c, const EditProfileScreen()),
      ),
      SettingsSearchEntry(
        id: 'accounts',
        titleKey: 'accounts_title',
        fallbackTitle: 'Аккаунты',
        sectionKey: 'accounts_title',
        fallbackSection: 'Профиль и аккаунт',
        keywords: const ['accounts', 'switch', 'аккаунты', 'переключить', 'несколько'],
        icon: Icons.manage_accounts_outlined,
        onSelect: (c) => _push(c, const AccountsScreen()),
      ),
      SettingsSearchEntry(
        id: 'add_account',
        titleKey: 'settings_add_account',
        fallbackTitle: 'Добавить аккаунт',
        sectionKey: 'accounts_title',
        fallbackSection: 'Профиль и аккаунт',
        keywords: const ['add', 'login', 'войти', 'добавить аккаунт'],
        icon: Icons.person_add_outlined,
        onSelect: (c) => _push(c, const LoginScreen()),
      ),
      SettingsSearchEntry(
        id: 'privacy',
        titleKey: 'privacy_and_security_title',
        fallbackTitle: 'Приватность и безопасность',
        sectionKey: 'settings_privacy',
        fallbackSection: 'Приватность и безопасность',
        keywords: const [
          'privacy',
          'security',
          'last seen',
          'birthday',
          'phone discovery',
          'forwarded',
          'приватность',
          'безопасность',
          'был в сети',
          'фото',
          'пересылка',
          'поиск по номеру',
        ],
        icon: Icons.shield_outlined,
        onSelect: (c) => _push(c, const PrivacyScreen()),
      ),
      SettingsSearchEntry(
        id: 'security_2fa',
        titleKey: 'security_2fa',
        fallbackTitle: 'Облачный пароль (2FA)',
        sectionKey: 'settings_privacy',
        fallbackSection: 'Приватность и безопасность',
        keywords: const [
          '2fa',
          'two-factor',
          'password',
          'hint',
          'recovery',
          'двухфакторная',
          'пароль',
          'облачный',
          'подсказка',
        ],
        icon: Icons.security_outlined,
        onSelect: (c) => _push(c, const TwoFactorScreen()),
      ),
      SettingsSearchEntry(
        id: 'passcode_lock',
        titleKey: 'security_app_lock',
        fallbackTitle: 'Код-пароль и блокировка',
        sectionKey: 'settings_privacy',
        fallbackSection: 'Приватность и безопасность',
        keywords: const [
          'pin',
          'passcode',
          'biometric',
          'lock',
          'screenshot',
          'код',
          'пин',
          'биометрия',
          'блокировка',
          'скриншоты',
        ],
        icon: Icons.pin_outlined,
        onSelect: (c) => _push(c, const AppLockScreen()),
      ),
      SettingsSearchEntry(
        id: 'auto_delete_messages',
        titleKey: 'privacy_auto_delete_title',
        fallbackTitle: 'Автоудаление сообщений',
        sectionKey: 'settings_privacy',
        fallbackSection: 'Приватность и безопасность',
        keywords: const [
          'auto delete',
          'timer',
          'disappearing',
          'автоудаление',
          'таймер',
          'сообщения',
        ],
        icon: Icons.timer_outlined,
        onSelect: (c) => _push(c, const AutoDeleteMessagesScreen()),
      ),
      SettingsSearchEntry(
        id: 'recovery_email',
        titleKey: 'email_screen_title',
        fallbackTitle: 'Почта аккаунта',
        sectionKey: 'settings_privacy',
        fallbackSection: 'Приватность и безопасность',
        keywords: const ['email', 'mail', 'otp', 'почта', 'сменить почту', 'подтвердить'],
        icon: Icons.mail_outline,
        onSelect: (c) => _push(c, const ChangeEmailScreen()),
      ),
      SettingsSearchEntry(
        id: 'blocked_users',
        titleKey: 'security_blocked_users',
        fallbackTitle: 'Чёрный список',
        sectionKey: 'settings_privacy',
        fallbackSection: 'Приватность и безопасность',
        keywords: const ['blocked', 'ban', 'чёрный список', 'заблокированные'],
        icon: Icons.block_outlined,
        onSelect: (c) => _push(c, const BlockedUsersScreen()),
      ),
      SettingsSearchEntry(
        id: 'voice_audio_settings',
        titleKey: 'settings_voice_audio',
        fallbackTitle: 'Голос и аудио',
        sectionKey: 'settings_voice_audio',
        fallbackSection: 'Голос и аудио',
        keywords: const [
          'voice',
          'audio',
          'microphone',
          'mic',
          'bluetooth',
          'hfp',
          'sco',
          'headset',
          'noise suppression',
          'agc',
          'auto gain',
          'test mic',
          'голос',
          'аудио',
          'микрофон',
          'блютуз',
          'гарнитура',
          'шумоподавление',
          'автоусиление',
          'проверка микрофона',
          'transcription',
          'speech to text',
          'stt',
          'whisper',
          'tinyasr',
          'on-device',
          'offline',
          'private',
          'language packs',
          'расшифровка',
          'транскрибация',
          'на устройстве',
          'приватно',
          'локально',
          'языковые пакеты',
        ],
        icon: Icons.mic_none_outlined,
        onSelect: (c) => _push(c, const VoiceAudioSettingsScreen()),
      ),
      SettingsSearchEntry(
        id: 'delete_account',
        titleKey: 'security_delete_account_title',
        fallbackTitle: 'Удалить аккаунт',
        sectionKey: 'settings_privacy',
        fallbackSection: 'Приватность и безопасность',
        keywords: const ['delete account', 'remove account', 'удалить аккаунт', 'удаление'],
        icon: Icons.delete_outline,
        onSelect: (c) => _push(c, const PrivacyScreen()),
      ),
      SettingsSearchEntry(
        id: 'devices',
        titleKey: 'settings_devices',
        fallbackTitle: 'Устройства и QR-вход',
        sectionKey: 'settings_devices',
        fallbackSection: 'Сессии и устройства',
        keywords: const ['devices', 'sessions', 'qr', 'устройства', 'сессии', 'подключить'],
        icon: Icons.devices_outlined,
        onSelect: (c) => _push(c, const DevicesScreen()),
      ),
      SettingsSearchEntry(
        id: 'notifications',
        titleKey: 'settings_notifications',
        fallbackTitle: 'Уведомления и звуки',
        sectionKey: 'settings_notifications',
        fallbackSection: 'Уведомления',
        keywords: const [
          'notifications',
          'sound',
          'ringtone',
          'keywords',
          'archived',
          'dnd',
          'quiet hours',
          'vpn',
          'background',
          'reactions',
          'test',
          'push',
          'уведомления',
          'звук',
          'мелодия',
          'рингтон',
          'ключевые слова',
          'тихие часы',
          'не беспокоить',
          'реакции',
          'фоновое подключение',
          'тест',
        ],
        icon: Icons.notifications_none_outlined,
        onSelect: (c) => _push(c, const NotificationsScreen()),
      ),
      SettingsSearchEntry(
        id: 'notif_private',
        titleKey: 'notifications_private_chats',
        fallbackTitle: 'Уведомления: Личные чаты',
        sectionKey: 'settings_notifications',
        fallbackSection: 'Уведомления',
        keywords: const ['private', 'личные', 'звонки', 'уведомления'],
        icon: Icons.person_outline,
        onSelect: (c) => _push(
          c,
          const ChatTypeNotificationsScreen(
            category: ChatCategory.privateChats,
          ),
        ),
      ),
      SettingsSearchEntry(
        id: 'notif_groups',
        titleKey: 'notifications_groups',
        fallbackTitle: 'Уведомления: Группы',
        sectionKey: 'settings_notifications',
        fallbackSection: 'Уведомления',
        keywords: const ['groups', 'группы', 'упоминания', 'уведомления'],
        icon: Icons.group_outlined,
        onSelect: (c) => _push(
          c,
          const ChatTypeNotificationsScreen(
            category: ChatCategory.groupChats,
          ),
        ),
      ),
      SettingsSearchEntry(
        id: 'notif_channels',
        titleKey: 'notifications_channels',
        fallbackTitle: 'Уведомления: Каналы',
        sectionKey: 'settings_notifications',
        fallbackSection: 'Уведомления',
        keywords: const ['channels', 'каналы', 'уведомления'],
        icon: Icons.campaign_outlined,
        onSelect: (c) => _push(
          c,
          const ChatTypeNotificationsScreen(
            category: ChatCategory.channels,
          ),
        ),
      ),
      SettingsSearchEntry(
        id: 'notif_badges',
        titleKey: 'notifications_badges',
        fallbackTitle: 'Счётчик и бейджи',
        sectionKey: 'settings_notifications',
        fallbackSection: 'Уведомления',
        keywords: const ['badge', 'counter', 'unread', 'бейдж', 'счётчик', 'непрочитанные'],
        icon: Icons.mark_chat_unread_outlined,
        onSelect: (c) => _push(c, const BadgeSettingsScreen()),
      ),
      SettingsSearchEntry(
        id: 'notif_exceptions',
        titleKey: 'notifications_exceptions',
        fallbackTitle: 'Исключения уведомлений',
        sectionKey: 'settings_notifications',
        fallbackSection: 'Уведомления',
        keywords: const ['exceptions', 'mute', 'исключения', 'чаты', 'без звука'],
        icon: Icons.tune_outlined,
        onSelect: (c) => _push(c, const NotificationExceptionsScreen()),
      ),
      SettingsSearchEntry(
        id: 'appearance',
        titleKey: 'settings_appearance',
        fallbackTitle: 'Оформление',
        sectionKey: 'settings_appearance',
        fallbackSection: 'Оформление',
        keywords: const [
          'appearance',
          'theme',
          'dark mode',
          'schedule',
          'font size',
          'bubble',
          'glass',
          'liquid glass',
          'оформление',
          'тема',
          'тёмная',
          'расписание',
          'размер шрифта',
          'стекло',
        ],
        icon: Icons.palette_outlined,
        onSelect: (c) => _push(c, const AppearanceScreen()),
      ),
      SettingsSearchEntry(
        id: 'appearance_seasonal_effects',
        titleKey: 'settings_seasonal_effects_title',
        fallbackTitle: 'Сезонные эффекты в чатах',
        sectionKey: 'settings_appearance',
        fallbackSection: 'Оформление',
        keywords: const [
          'seasonal',
          'effects',
          'animations',
          'snow',
          'fireworks',
          'holiday',
          'сезонные',
          'эффекты',
          'анимации',
          'снег',
          'салют',
          'праздник',
        ],
        icon: Icons.auto_awesome_outlined,
        onSelect: (c) => _push(c, const AppearanceScreen()),
      ),
      SettingsSearchEntry(
        id: 'appearance_advanced',
        titleKey: 'appearance_advanced_title',
        fallbackTitle: 'Расширенные настройки оформления',
        sectionKey: 'settings_appearance',
        fallbackSection: 'Оформление',
        keywords: const [
          'advanced',
          'colors',
          'palette',
          'import',
          'export',
          'theavtheme',
          'create theme',
          'light angle',
          'blur',
          'shader',
          'расширенные',
          'цвета',
          'палитра',
          'импорт',
          'экспорт',
          'создать тему',
          'угол света',
          'размытие',
          'шейдер',
        ],
        icon: Icons.tune_outlined,
        onSelect: (c) => _push(c, const AppearanceAdvancedScreen()),
      ),
      SettingsSearchEntry(
        id: 'color_palette',
        titleKey: 'theme_advanced_settings',
        fallbackTitle: 'Палитра цветов',
        sectionKey: 'settings_appearance',
        fallbackSection: 'Оформление',
        keywords: const [
          'palette',
          'color palette',
          'colors',
          'hex',
          'bubbles',
          'accent',
          'палитра',
          'палитра цветов',
          'цвета',
          'пузыри',
          'акцент',
        ],
        icon: Icons.palette_outlined,
        onSelect: (c) => _push(c, const AdvancedThemeColorsScreen()),
      ),
      SettingsSearchEntry(
        id: 'app_icon',
        titleKey: 'settings_app_icon_title',
        fallbackTitle: 'Иконка приложения',
        sectionKey: 'settings_appearance',
        fallbackSection: 'Оформление',
        keywords: const [
          'icon',
          'app icon',
          'launcher',
          'weasel',
          'иконка',
          'значок',
          'ярлык',
          'ласка',
        ],
        icon: Icons.apps_rounded,
        onSelect: (c) => _push(c, const AppIconScreen()),
      ),
      SettingsSearchEntry(
        id: 'chat_settings',
        titleKey: 'settings_chat_settings',
        fallbackTitle: 'Настройки чатов',
        sectionKey: 'settings_chat_settings',
        fallbackSection: 'Настройки чатов',
        keywords: const [
          'chat',
          'swipe',
          'reaction',
          'quick reaction',
          'enter',
          'raise',
          'listen',
          'haptic',
          'чат',
          'свайп',
          'реакция',
          'быстрая реакция',
          'отправка',
          'вибрация',
        ],
        icon: Icons.chat_bubble_outline,
        onSelect: (c) => _push(c, const ChatSettingsScreen()),
      ),
      SettingsSearchEntry(
        id: 'chat_advanced',
        titleKey: 'chat_settings_advanced_title',
        fallbackTitle: 'Расширенные настройки чатов',
        sectionKey: 'settings_chat_settings',
        fallbackSection: 'Настройки чатов',
        keywords: const [
          'haptic',
          'vibration',
          'emoji',
          'dice',
          'uniform',
          'вибрация',
          'отклик',
          'эмодзи',
          'кубики',
          'расширенные',
        ],
        icon: Icons.tune_outlined,
        onSelect: (c) => _push(c, const ChatAdvancedSettingsScreen()),
      ),
      SettingsSearchEntry(
        id: 'quick_reaction',
        titleKey: 'settings_quick_reaction_title',
        fallbackTitle: 'Быстрая реакция',
        sectionKey: 'settings_chat_settings',
        fallbackSection: 'Настройки чатов',
        keywords: const [
          'quick reaction',
          'reaction',
          'reactions',
          'double tap',
          'emoji',
          'heart',
          'like',
          'быстрая реакция',
          'реакция',
          'реакции',
          'двойной тап',
          'двойное нажатие',
          'эмодзи',
          'сердечко',
          'лайк',
        ],
        icon: Icons.favorite_border_rounded,
        onSelect: (c) => _push(
          c,
          const ChatSettingsScreen(openQuickReactionPicker: true),
        ),
      ),
      SettingsSearchEntry(
        id: 'in_app_browser',
        titleKey: 'settings_in_app_browser_title',
        fallbackTitle: 'Встроенный браузер',
        sectionKey: 'settings_chat_settings',
        fallbackSection: 'Настройки чатов',
        keywords: const [
          'browser',
          'links',
          'webview',
          'cookies',
          'history',
          'passwords',
          'браузер',
          'ссылки',
          'история',
          'куки',
          'пароли',
        ],
        icon: Icons.public_outlined,
        isWebHidden: true,
        onSelect: (c) => _push(
          c,
          LinkOpener.isInAppBrowserSupported
              ? const InAppBrowserSettingsScreen()
              : const ChatSettingsScreen(),
        ),
      ),
      SettingsSearchEntry(
        id: 'profile_customization',
        titleKey: 'customizationTitle',
        fallbackTitle: 'Кастомизация профиля',
        sectionKey: 'settings_profile',
        fallbackSection: 'Профиль',
        keywords: const [
          'customization',
          'frame',
          'status',
          'banner',
          'badge',
          'color',
          'рамка',
          'статус',
          'баннер',
          'бейдж',
          'кастомизация',
          'профиль',
        ],
        icon: Icons.auto_awesome_outlined,
        onSelect: (c) => _push(c, const ProfileCustomizationScreen()),
      ),
      SettingsSearchEntry(
        id: 'wallpaper',
        titleKey: 'wallpaper_title',
        fallbackTitle: 'Обои чатов',
        sectionKey: 'settings_appearance',
        fallbackSection: 'Оформление',
        keywords: const ['wallpaper', 'background', 'обои', 'фон', 'паттерн'],
        icon: Icons.wallpaper_outlined,
        onSelect: (c) => _push(c, const WallpaperScreen()),
      ),
      SettingsSearchEntry(
        id: 'folders',
        titleKey: 'settings_folders',
        fallbackTitle: 'Папки с чатами',
        sectionKey: 'settings_folders',
        fallbackSection: 'Папки',
        keywords: const ['folders', 'tabs', 'папки', 'вкладки', 'фильтры'],
        icon: Icons.folder_outlined,
        onSelect: (c) => _push(c, const FoldersScreen()),
      ),
      SettingsSearchEntry(
        id: 'bots_mini_apps',
        titleKey: 'settings_bots_mini_apps',
        fallbackTitle: 'Боты и Mini Apps',
        sectionKey: 'settings_bots_mini_apps',
        fallbackSection: 'Боты и приложения',
        keywords: const [
          'bots',
          'botmother',
          'mini app',
          'webapp',
          'inline',
          'боты',
          'мини-приложения',
          'приложения',
          'инлайн',
        ],
        icon: Icons.apps_outlined,
        onSelect: (c) => _push(c, const BotsAndMiniAppsScreen()),
      ),
      SettingsSearchEntry(
        id: 'new_folder',
        titleKey: 'folders_new_folder',
        fallbackTitle: 'Создать папку чатов',
        sectionKey: 'settings_folders',
        fallbackSection: 'Папки',
        keywords: const ['new folder', 'create folder', 'новая папка', 'создать папку'],
        icon: Icons.create_new_folder_outlined,
        onSelect: (c) => _push(c, const FolderEditScreen()),
      ),
      SettingsSearchEntry(
        id: 'storage',
        titleKey: 'settings_data_storage',
        fallbackTitle: 'Данные и память',
        sectionKey: 'settings_data_storage',
        fallbackSection: 'Данные и память',
        keywords: const [
          'storage',
          'data',
          'cache',
          'clear',
          'compression',
          'gallery',
          'calls less data',
          'память',
          'данные',
          'кэш',
          'очистить',
          'автозагрузка',
          'сжатие',
          'галерея',
        ],
        icon: Icons.storage_outlined,
        onSelect: (c) => _push(c, const StorageScreen()),
      ),
      SettingsSearchEntry(
        id: 'storage_usage',
        titleKey: 'storage_usage_title',
        fallbackTitle: 'Использование памяти',
        sectionKey: 'settings_data_storage',
        fallbackSection: 'Данные и память',
        keywords: const [
          'storage usage',
          'disk',
          'smart cleanup',
          'duplicates',
          'database',
          'vacuum',
          'cache limit',
          'keep media',
          'использование памяти',
          'диск',
          'умная очистка',
          'дубликаты',
          'база данных',
          'лимит кэша',
          'автоудаление',
          'очистка',
        ],
        icon: Icons.pie_chart_outline,
        onSelect: (c) => _push(c, const StorageUsageScreen()),
      ),
      SettingsSearchEntry(
        id: 'network_usage',
        titleKey: 'storage_network_usage',
        fallbackTitle: 'Использование сети',
        sectionKey: 'settings_data_storage',
        fallbackSection: 'Данные и память',
        keywords: const [
          'network usage',
          'traffic',
          'mobile data',
          'wifi',
          'roaming',
          'bytes',
          'использование сети',
          'трафик',
          'мобильная сеть',
          'роуминг',
          'экономия трафика',
        ],
        icon: Icons.data_usage_outlined,
        onSelect: (c) => _push(c, const NetworkUsageScreen()),
      ),
      SettingsSearchEntry(
        id: 'auto_download',
        titleKey: 'storage_auto_download',
        fallbackTitle: 'Автозагрузка медиа',
        sectionKey: 'settings_data_storage',
        fallbackSection: 'Данные и память',
        keywords: const [
          'auto download',
          'autodownload',
          'wifi',
          'cellular',
          'roaming',
          'photos',
          'videos',
          'автозагрузка',
          'медиа',
          'вайфай',
          'мобильная сеть',
          'роуминг',
        ],
        icon: Icons.download_for_offline_outlined,
        onSelect: (c) =>
            _push(c, const AutoDownloadSettingsScreen(networkKey: 'wifi')),
      ),
      SettingsSearchEntry(
        id: 'power_saving',
        titleKey: 'settings_power_saving',
        fallbackTitle: 'Энергосбережение',
        sectionKey: 'settings_power_saving',
        fallbackSection: 'Питание и производительность',
        keywords: const [
          'power',
          'battery',
          'animations',
          'blur',
          'liquid glass',
          'autoplay',
          'haptics',
          'vibration',
          'brightness',
          'энергия',
          'батарея',
          'заряд',
          'анимации',
          'размытие',
          'автовоспроизведение',
          'вибрация',
          'яркость',
        ],
        icon: Icons.battery_charging_full_outlined,
        onSelect: (c) => _push(c, const PowerSavingScreen()),
      ),
      SettingsSearchEntry(
        id: 'language',
        titleKey: 'settings_language',
        fallbackTitle: 'Язык',
        sectionKey: 'settings_language',
        fallbackSection: 'Язык',
        keywords: const [
          'language',
          'locale',
          'system language',
          'russian',
          'english',
          'язык',
          'как в системе',
          'локализация',
        ],
        icon: Icons.language_outlined,
        onSelect: (c) => _push(c, const LanguageScreen()),
      ),
      SettingsSearchEntry(
        id: 'events_hub',
        titleKey: 'settings_events_hub',
        fallbackTitle: 'События и итоги',
        sectionKey: 'settings_events_hub',
        fallbackSection: 'События и итоги',
        keywords: const [
          'events',
          'recap',
          'year in review',
          'wrapped',
          'almanac',
          'rewards',
          'итоги года',
          'события',
          'альманах',
          'награды',
        ],
        icon: Icons.auto_stories_outlined,
        onSelect: (c) => _push(c, const CampaignsHubScreen()),
      ),
      SettingsSearchEntry(
        id: 'about',
        titleKey: 'settings_about_theaver',
        fallbackTitle: 'О Theaver',
        sectionKey: 'settings_about_theaver',
        fallbackSection: 'О приложении',
        keywords: const ['about', 'version', 'changelog', 'версия', 'о приложении'],
        icon: Icons.info_outline,
        onSelect: (c) => _push(c, const AboutTheaverScreen()),
      ),
      SettingsSearchEntry(
        id: 'app_updates',
        titleKey: 'about_updates_title',
        fallbackTitle: 'Обновления приложения',
        sectionKey: 'settings_about_theaver',
        fallbackSection: 'О приложении',
        keywords: const ['update', 'version', 'channel', 'beta', 'обновление', 'версия', 'канал'],
        icon: Icons.system_update_outlined,
        isWebHidden: true,
        onSelect: (c) => _push(c, const AboutTheaverScreen()),
      ),
    ];
  }

  /// Filters [entries] using tokenized substring matching on localized title,
  /// section, fallback text, and keywords, hiding [isWebHidden] rows on Web.
  static List<SettingsSearchEntry> filter(
    List<SettingsSearchEntry> entries,
    String query, {
    String Function(String key)? translate,
    bool isWeb = kIsWeb,
  }) {
    final normalized = query.trim().toLowerCase();
    final visible = entries.where((e) => !(isWeb && e.isWebHidden));
    if (normalized.isEmpty) {
      return visible.toList();
    }

    final tokens =
        normalized.split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();

    return visible.where((entry) {
      final haystack = <String>[
        entry.resolveTitle(translate).toLowerCase(),
        entry.fallbackTitle.toLowerCase(),
        entry.resolveSection(translate).toLowerCase(),
        entry.fallbackSection.toLowerCase(),
        ...entry.keywords.map((k) => k.toLowerCase()),
      ].join(' ');
      return tokens.every((token) => haystack.contains(token));
    }).toList();
  }
}
