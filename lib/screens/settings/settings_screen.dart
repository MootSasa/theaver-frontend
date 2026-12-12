import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'about_theaver_screen.dart';
import 'profile_customization_screen.dart';
import 'profile_screen.dart';
import 'notifications_screen.dart';
import 'privacy_screen.dart';
import 'storage_screen.dart';
import 'devices_screen.dart';
import 'folders_screen.dart';
import 'power_saving_screen.dart';
import 'language_screen.dart';
import 'appearance_screen.dart';
import 'chat_settings_screen.dart';
import 'voice_audio_settings_screen.dart';
import 'accounts_screen.dart';
import 'bots_and_mini_apps_screen.dart';
import 'campaigns_hub_screen.dart';
import 'settings_search_index.dart';
import 'wallets_screen.dart';
import '../../config/app_config.dart';
import '../../l10n/app_localizations.dart';
import '../../services/account_manager.dart';
import '../../theme/theav_theme.dart';
import '../../utils/image_utils.dart';
import '../../utils/haptic_utils.dart';
import '../../services/auth_service.dart';
import '../../services/deep_link_service.dart';
import '../../services/settings_service.dart';
import '../../services/theav_theme_service.dart';
import '../../services/profile_instant_cache.dart';
import '../../widgets/chat/liquid_glass_bottom_bar.dart';
import '../../widgets/chat/classic_bottom_bar.dart';
import '../../widgets/common/glass_modal_sheet.dart';
import '../../widgets/design_system/theav_scroll_behavior.dart';
import '../../widgets/settings/settings_floating_header.dart';
import '../../widgets/settings/settings_group.dart';
import 'package:http/http.dart' as http;
import '../auth/login_screen.dart';
import '../../services/database/app_database.dart';
import '../../services/cache_service.dart';
import '../../services/websocket_service.dart';
import '../../services/notification_service.dart';
import '../../utils/swipe_back_route.dart';
import '../../services/update_service.dart';
import '../../services/tiling_layout_controller.dart';
import '../../services/notification_settings_provider.dart';
import '../../services/power_saving_provider.dart';
import '../../services/campaign_provider.dart';
import '../../theme/theme_provider.dart';

/// Экран настроек.
///
/// Когда [isEmbedded] = true, используется как страница внутри PageView
/// на главном экране — без собственного Scaffold и bottom bar.
/// Когда [isEmbedded] = false (по умолчанию), работает как самостоятельный экран.
class SettingsScreen extends StatefulWidget {
  final bool isEmbedded;

  const SettingsScreen({Key? key, this.isEmbedded = false}) : super(key: key);

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen>
    with AutomaticKeepAliveClientMixin {
  final AccountManager _accountManager = AccountManager();
  Account? _currentAccount;
  final TextEditingController _searchController = TextEditingController();
  final List<SettingsSearchEntry> _searchEntries =
      SettingsSearchIndex.defaultEntries();
  String _searchQuery = '';

  void _openAboutTheaver() {
    HapticUtils.tap();
    Navigator.push(
      context,
      SwipeBackPageRoute(builder: (_) => const AboutTheaverScreen()),
    );
  }

  Widget _buildVersionInfoSection(ThemeData theme) {
    final appVersion = AppConfig.currentVersion;
    final appBuild = AppConfig.currentBuildNumber;

    return Center(
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: _openAboutTheaver,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8.0, horizontal: 20.0),
          child: Text(
            'Theaver v$appVersion ($appBuild)',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.65),
            ),
            textAlign: TextAlign.center,
          ),
        ),
      ),
    );
  }

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _currentAccount = _accountManager.currentAccount;
    _accountManager.addListener(_onAccountChanged);
    ProfileInstantCache.instance.warmupSelf();
  }

  void _onAccountChanged() {
    if (mounted) {
      setState(() {
        _currentAccount = _accountManager.currentAccount;
      });
    }
  }

  @override
  void dispose() {
    _accountManager.removeListener(_onAccountChanged);
    _searchController.dispose();
    super.dispose();
  }

  static String _languageNativeName(String code) {
    const names = {
      'en': 'English',
      'ru': 'Русский',
      'es': 'Español',
      'fr': 'Français',
      'de': 'Deutsch',
      'it': 'Italiano',
      'pt': 'Português',
      'zh': '中文',
      'ja': '日本語',
      'ko': '한국어',
    };
    return names[code] ?? code.toUpperCase();
  }

  String _themeSubtitle(ThemeProvider themeProvider, AppLocalizations l10n) {
    final modeLabel = themeProvider.scheduleEnabled
        ? l10n.translate('theme_schedule_title')
        : switch (themeProvider.themeMode) {
            ThemeMode.light => l10n.translate('theme_light'),
            ThemeMode.dark => l10n.translate('theme_dark'),
            ThemeMode.system => l10n.translate('theme_system'),
          };
    final activeId = themeProvider.activeTheme.id;
    final isAdaptive = activeId == TheavThemeService.iconAdaptiveLightId ||
        activeId == TheavThemeService.iconAdaptiveDarkId;
    final themeName = isAdaptive
        ? l10n.trOr('theme_match_app_icon', 'Под иконку')
        : themeProvider.activeTheme.name;
    return '$themeName • $modeLabel';
  }

  @override
  Widget build(BuildContext context) {
    super.build(context); // AutomaticKeepAliveClientMixin
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final theav = TheavTheme.of(context);
    final accent = theav.accent;
    final headerFg = SettingsFloatingHeader.foregroundColorOf(context);
    final currentAccount = _currentAccount;
    final themeProvider = context.watch<ThemeProvider>();
    final notifProvider = context.watch<NotificationSettingsProvider>();
    final powerSaving = context.watch<PowerSavingProvider>();
    final localeProvider = context.watch<LocaleProvider>();
    final isSearching = _searchQuery.trim().isNotEmpty;
    final searchResults = isSearching
        ? SettingsSearchIndex.filter(
            _searchEntries,
            _searchQuery,
            translate: l10n.translate,
            isWeb: kIsWeb,
          )
        : const <SettingsSearchEntry>[];

    // Меню «три точки» — содержит «Выйти» и «Очистить данные»
    final popupMenuButton = PopupMenuButton<String>(
      padding: EdgeInsets.zero,
      onSelected: (value) {
        switch (value) {
          case 'logout':
            _handleLogout(context);
            break;
          case 'clear_data':
            _showClearDataDialog(context);
            break;
        }
      },
      itemBuilder: (context) => [
        PopupMenuItem(
          value: 'logout',
          child: ListTile(
            leading: iconoir.LogOut(
              width: 20,
              height: 20,
              color: theav.palette.error,
            ),
            title: Text(
              l10n.translate('menu_logout'),
              style: TextStyle(color: theav.palette.error),
            ),
            contentPadding: EdgeInsets.zero,
            minLeadingWidth: 24,
          ),
        ),
        PopupMenuItem(
          value: 'clear_data',
          child: ListTile(
            leading: const iconoir.Trash(
              width: 20,
              height: 20,
              color: Colors.orange,
            ),
            title: Text(
              l10n.translate('clear_data_title'),
              style: const TextStyle(color: Colors.orange),
            ),
            contentPadding: EdgeInsets.zero,
            minLeadingWidth: 24,
          ),
        ),
      ],
      icon: iconoir.MoreVert(
        width: 22,
        height: 22,
        color: headerFg,
      ),
    );
    final headerActions = [
      SettingsHeaderAction(child: popupMenuButton),
    ];

    // Содержимое списка настроек (без обёртки ListView)
    final listChildren = <Widget>[
      // Settings Search Bar
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
        child: TextField(
          key: const ValueKey<String>('settings_search_input'),
          controller: _searchController,
          decoration: InputDecoration(
            prefixIcon: const Icon(Icons.search, size: 20),
            hintText: l10n.trOr('settings_search_hint', 'Search settings...'),
            filled: true,
            fillColor: theme.cardColor,
            isDense: true,
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: BorderSide.none,
            ),
            suffixIcon: _searchQuery.isNotEmpty
                ? IconButton(
                    icon: const Icon(Icons.close, size: 18),
                    onPressed: () {
                      _searchController.clear();
                      setState(() => _searchQuery = '');
                    },
                  )
                : null,
          ),
          onChanged: (val) => setState(() => _searchQuery = val),
        ),
      ),

      if (isSearching) ...[
        if (searchResults.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 48),
            child: Column(
              children: [
                Icon(Icons.search_off, size: 48, color: Colors.grey[500]),
                const SizedBox(height: 12),
                Text(
                  l10n.translate('search_no_results'),
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.grey[500], fontSize: 15),
                ),
              ],
            ),
          )
        else
          SettingsGroup(
            children: searchResults.map((entry) {
              return ListTile(
                leading: Icon(entry.icon, color: accent),
                title: Text(entry.resolveTitle(l10n.translate)),
                subtitle: Text(
                  entry.resolveSection(l10n.translate),
                  style: TextStyle(fontSize: 12, color: Colors.grey[500]),
                ),
                trailing: const iconoir.NavArrowRight(
                  width: 18,
                  height: 18,
                  color: Colors.grey,
                ),
                onTap: () {
                  HapticUtils.tap();
                  entry.onSelect?.call(context);
                },
              );
            }).toList(),
          ),
      ] else ...[
      // Current Account Section
      if (currentAccount != null) ...[
        _buildCurrentAccountSection(theme, l10n, currentAccount),
        const SizedBox(height: 8),
      ],

      SettingsGroup(
        children: [
          // Profile Section
          ListTile(
            leading: iconoir.User(width: 22, height: 22, color: accent),
            title: Text(l10n.translate('settings_profile')),
            onTap: () {
              HapticUtils.tap();
              Navigator.push(
                context,
                SwipeBackPageRoute(
                  builder: (_) => const ProfileScreen(),
                ),
              ).then((_) {
                if (mounted) {
                  setState(() {
                    _currentAccount = _accountManager.currentAccount;
                  });
                }
              });
            },
          ),

          // Profile Customization Studio
          ListTile(
            leading: iconoir.Spark(width: 22, height: 22, color: accent),
            title: Text(
              translateOrFallback(
                context,
                'customizationTitle',
                'Profile Customization',
              ),
            ),
            onTap: () {
              HapticUtils.tap();
              Navigator.push(
                context,
                SwipeBackPageRoute(
                  builder: (_) => const ProfileCustomizationScreen(),
                ),
              );
            },
          ),

          // Accounts Section
          ListTile(
            leading: iconoir.UserCircle(width: 22, height: 22, color: accent),
            title: Text(l10n.translate('accounts_title')),
            subtitle: Text(
              '${_accountManager.accounts.length} ${l10n.translate('accounts_count')}',
            ),
            onTap: () {
              HapticUtils.tap();
              Navigator.push(
                context,
                SwipeBackPageRoute(
                  builder: (_) => const AccountsScreen(),
                ),
              ).then((_) {
                if (mounted) {
                  setState(() {
                    _currentAccount = _accountManager.currentAccount;
                  });
                }
              });
            },
          ),

          // Add Account Section
          ListTile(
            leading: iconoir.UserPlus(width: 22, height: 22, color: accent),
            title: Text(l10n.translate('settings_add_account')),
            onTap: () {
              HapticUtils.tap();
              Navigator.push(
                context,
                SwipeBackPageRoute(
                  builder: (_) => const LoginScreen(),
                ),
              );
            },
          ),
        ],
      ),

      SettingsGroup(
        children: [
          // Appearance Section (App Icon, Themes, Wallpaper, Liquid Glass)
          ListTile(
            key: const ValueKey('settings_appearance_tile'),
            leading: iconoir.Palette(width: 22, height: 22, color: accent),
            title: Text(l10n.trOr('settings_appearance', 'Оформление')),
            subtitle: Text(
              _themeSubtitle(themeProvider, l10n),
              style: TextStyle(fontSize: 12, color: Colors.grey[600]),
            ),
            onTap: () {
              HapticUtils.tap();
              Navigator.push(
                context,
                SwipeBackPageRoute(builder: (_) => const AppearanceScreen()),
              );
            },
          ),

          // Chat Settings Section (Folders, Swipe, Send, Raise to Listen, Browser)
          ListTile(
            key: const ValueKey('settings_chat_settings_tile'),
            leading: iconoir.ChatBubble(width: 22, height: 22, color: accent),
            title: Text(l10n.translate('settings_chat_settings')),
            subtitle: Text(
              l10n.trOr(
                'settings_chat_settings_subtitle',
                'Свайп, отправка, браузер',
              ),
              style: TextStyle(fontSize: 12, color: Colors.grey[600]),
            ),
            onTap: () {
              HapticUtils.tap();
              Navigator.push(
                context,
                SwipeBackPageRoute(builder: (_) => const ChatSettingsScreen()),
              );
            },
          ),

          // Voice & Audio Section (Discord-style microphone picker, mic test, NS/AGC)
          ValueListenableBuilder<String?>(
            valueListenable: SettingsService().audioInputDeviceLabelNotifier,
            builder: (context, micLabel, _) {
              final subtitleText = (micLabel != null && micLabel.isNotEmpty)
                  ? micLabel
                  : l10n.trOr(
                      'settings_voice_audio_subtitle',
                      'Микрофон устройства, шумоподавление',
                    );
              return ListTile(
                key: const ValueKey('settings_voice_audio_tile'),
                leading:
                    iconoir.Microphone(width: 22, height: 22, color: accent),
                title: Text(
                  l10n.trOr('settings_voice_audio', 'Голос и аудио'),
                ),
                subtitle: Text(
                  subtitleText,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: Colors.grey[600]),
                ),
                onTap: () {
                  HapticUtils.tap();
                  Navigator.push(
                    context,
                    SwipeBackPageRoute(
                      builder: (_) => const VoiceAudioSettingsScreen(),
                    ),
                  );
                },
              );
            },
          ),

          // Privacy & Security Section
          ListTile(
            leading: iconoir.ShieldCheck(width: 22, height: 22, color: accent),
            title: Text(l10n.translate('privacy_and_security_title')),
            onTap: () {
              HapticUtils.tap();
              Navigator.push(
                context,
                SwipeBackPageRoute(builder: (_) => const PrivacyScreen()),
              );
            },
          ),

          // Notifications Section
          ListTile(
            leading: iconoir.Bell(width: 22, height: 22, color: accent),
            title: Text(l10n.translate('settings_notifications')),
            subtitle: Text(
              notifProvider.globalSettings.notificationsEnabled
                  ? l10n.translate('settings_status_enabled')
                  : l10n.translate('settings_status_muted'),
              style: TextStyle(fontSize: 12, color: Colors.grey[600]),
            ),
            onTap: () {
              HapticUtils.tap();
              Navigator.push(
                context,
                SwipeBackPageRoute(builder: (_) => const NotificationsScreen()),
              );
            },
          ),
        ],
      ),

      SettingsGroup(
        children: [
          // Data & Storage Section
          ListTile(
            leading: iconoir.Database(width: 22, height: 22, color: accent),
            title: Text(l10n.translate('settings_data_storage')),
            onTap: () {
              HapticUtils.tap();
              Navigator.push(
                context,
                SwipeBackPageRoute(builder: (_) => const StorageScreen()),
              );
            },
          ),

          // Devices Section
          ListTile(
            leading: iconoir.Laptop(width: 22, height: 22, color: accent),
            title: Text(l10n.translate('settings_devices')),
            onTap: () {
              HapticUtils.tap();
              Navigator.push(
                context,
                SwipeBackPageRoute(builder: (_) => const DevicesScreen()),
              );
            },
          ),

          // Chat Folders Section
          ListTile(
            leading: iconoir.Folder(width: 22, height: 22, color: accent),
            title: Text(l10n.translate('settings_folders')),
            onTap: () {
              HapticUtils.tap();
              Navigator.push(
                context,
                SwipeBackPageRoute(builder: (_) => const FoldersScreen()),
              );
            },
          ),

          // Bots and Mini Apps Hub
          ListTile(
            leading: iconoir.AppWindow(width: 22, height: 22, color: accent),
            title: Text(
              l10n.trOr('settings_bots_mini_apps', 'Боты и Mini Apps'),
            ),
            subtitle: Text(
              l10n.trOr(
                'settings_bots_mini_apps_subtitle',
                '@BotMother, мини-приложения и inline-боты',
              ),
              style: TextStyle(fontSize: 12, color: Colors.grey[600]),
            ),
            onTap: () {
              HapticUtils.tap();
              Navigator.push(
                context,
                SwipeBackPageRoute(
                  builder: (_) => const BotsAndMiniAppsScreen(),
                ),
              );
            },
          ),
        ],
      ),

      SettingsGroup(
        children: [
          // Wallets and Cards Section
          ListTile(
            leading: iconoir.Wallet(width: 22, height: 22, color: accent),
            title: Text(l10n.translate('settings_wallets_cards')),
            onTap: () {
              HapticUtils.tap();
              Navigator.push(
                context,
                SwipeBackPageRoute(builder: (_) => const WalletsScreen()),
              );
            },
          ),
        ],
      ),

      SettingsGroup(
        children: [
          // Power Saving Section
          ListTile(
            leading: iconoir.BatteryCharging(width: 22, height: 22, color: accent),
            title: Text(l10n.translate('settings_power_saving')),
            subtitle: Text(
              powerSaving.isActive
                  ? l10n.translate('settings_status_enabled')
                  : (powerSaving.settings.mode == PowerSavingMode.auto
                      ? l10n.trOr(
                          'power_saving_status_below',
                          'Ниже {percent}%',
                          {
                            'percent':
                                powerSaving.settings.batteryThreshold.toString(),
                          },
                        )
                      : l10n.translate('settings_status_off')),
              style: TextStyle(fontSize: 12, color: Colors.grey[600]),
            ),
            onTap: () {
              HapticUtils.tap();
              Navigator.push(
                context,
                SwipeBackPageRoute(builder: (_) => const PowerSavingScreen()),
              );
            },
          ),

          // Language Section
          ListTile(
            leading: iconoir.Language(width: 22, height: 22, color: accent),
            title: Text(l10n.translate('settings_language')),
            subtitle: Text(
              _languageNativeName(localeProvider.locale.languageCode),
              style: TextStyle(fontSize: 12, color: Colors.grey[600]),
            ),
            onTap: () {
              HapticUtils.tap();
              Navigator.push(
                context,
                SwipeBackPageRoute(builder: (_) => const LanguageScreen()),
              );
            },
          ),

          // Events and Year in Review Hub
          Builder(
            builder: (ctx) {
              final hasNew =
                  ctx.watch<CampaignProvider?>()?.hasUnopenedCampaign ?? false;
              return ListTile(
                leading: iconoir.OpenBook(width: 22, height: 22, color: accent),
                title: Text(l10n.trOr('settings_events_hub', 'События и итоги')),
                trailing: hasNew
                    ? Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: accent,
                          shape: BoxShape.circle,
                        ),
                      )
                    : null,
                onTap: () {
                  HapticUtils.tap();
                  Navigator.push(
                    context,
                    SwipeBackPageRoute(builder: (_) => const CampaignsHubScreen()),
                  );
                },
              );
            },
          ),

          // About Theaver Section
          ListTile(
            leading: iconoir.InfoCircle(width: 22, height: 22, color: accent),
            title: Text(l10n.translate('settings_about_theaver')),
            trailing: kIsWeb
                ? null
                : ValueListenableBuilder<AppUpdateDownloadState>(
                    valueListenable: AppUpdateService.instance.stateNotifier,
                    builder: (context, state, _) {
                      final update = state.availableUpdate;
                      if (!state.hasAvailableUpdate || update == null) {
                        return const SizedBox.shrink();
                      }
                      return Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: theme.colorScheme.primary
                              .withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          'v${update.latestVersion}',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: theme.colorScheme.primary,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      );
                    },
                  ),
            onTap: _openAboutTheaver,
          ),
        ],
      ),
      ],

      const SizedBox(height: 24),
      _buildVersionInfoSection(theme),
      const SizedBox(height: 24),
    ];

    // Встроенный режим — используется внутри PageView на главном экране
    if (widget.isEmbedded) {
      return ListView(
        physics: TheavScrollBehavior.settingsPhysicsOf(context),
        padding: EdgeInsets.only(
          top: SettingsFloatingHeader.topClearanceOf(context),
          bottom: 100,
        ),
        children: listChildren,
      );
    }

    // Самостоятельный экран (не встроенный)
    final glassProvider = maybeLiquidGlassProvider(context);
    final glassEnabled = glassProvider?.enabled ?? false;
    final isLite = glassProvider?.isLite ?? false;

    return SettingsFloatingScaffold(
      title: l10n.translate('settings_title'),
      actions: headerActions,
      body: ListView(
        physics: TheavScrollBehavior.settingsPhysicsOf(context),
        padding: EdgeInsets.only(
          top: SettingsFloatingHeader.topClearanceOf(context) + 8,
          bottom: 24,
        ),
        children: listChildren,
      ),
      bottomNavigationBar: glassEnabled
          ? LiquidGlassBottomBar(
              selectedIndex: 0,
              onTabSelected: (index) {
                if (index != 0) {
                  Navigator.pop(context);
                }
              },
              isLite: isLite,
            )
          : ClassicBottomBar(
              selectedIndex: 0,
              onTabSelected: (index) {
                if (index != 0) {
                  Navigator.pop(context);
                }
              },
            ),
    );
  }

  Widget _buildCurrentAccountSection(ThemeData theme, AppLocalizations l10n, Account account) {
    return SettingsGroup(
      children: [
        InkWell(
          onTap: () {
            Navigator.push(
              context,
              SwipeBackPageRoute(
                builder: (_) => const AccountsScreen(),
              ),
            ).then((_) {
              if (mounted) {
                setState(() {
                  _currentAccount = _accountManager.currentAccount;
                });
              }
            });
          },
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Builder(
                  builder: (context) {
                    final avatarProvider = avatarImageProvider(
                      account.avatarUrl,
                      localFallbackPath: account.localAvatarPath,
                    );
                    final rawName = (account.displayName?.trim().isNotEmpty == true)
                        ? account.displayName!.trim()
                        : (account.username?.trim().isNotEmpty == true
                            ? account.username!.trim()
                            : '?');
                    return CircleAvatar(
                      key: ValueKey('settings_avatar_${account.userId}_${account.avatarUrl}_${account.localAvatarPath}'),
                      radius: 28,
                      backgroundImage: avatarProvider,
                      backgroundColor: const Color(0xFF0088CC),
                      onBackgroundImageError: avatarProvider != null
                          ? (e, s) {
                              debugPrint('[SettingsScreen] Failed to render avatar: $e');
                            }
                          : null,
                      child: avatarProvider == null
                          ? Text(
                              rawName[0].toUpperCase(),
                              style: const TextStyle(
                                fontSize: 28,
                                color: Colors.white,
                                fontWeight: FontWeight.bold,
                              ),
                            )
                          : null,
                    );
                  },
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        account.displayName ?? l10n.translate('accounts_unknown'),
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '@${account.username ?? account.userId}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                iconoir.NavArrowRight(
                  width: 18,
                  height: 18,
                  color: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _handleLogout(BuildContext context) async {
    final l10n = context.l10n;
    
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.translate('menu_logout')),
        content: Text(l10n.translate('accounts_logout_confirm')),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(l10n.translate('common_cancel')),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(context).pop(true),
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.red,
              foregroundColor: Colors.white,
            ),
            child: Text(l10n.translate('menu_logout')),
          ),
        ],
      ),
    );

    if (confirmed == true && context.mounted) {
      TilingLayoutController.instance.closeAllChats();
      // 1. Immediately kick user to LoginScreen using root navigator
      final nav = DeepLinkService().navigatorKey.currentState ??
          Navigator.of(context, rootNavigator: true);
      nav.pushAndRemoveUntil(
        SwipeBackPageRoute(builder: (_) => const LoginScreen()),
        (route) => false,
      );

      // 2. Perform logout and local data wipe in background
      await AuthService.logout();
    }
  }

  void _showClearDataDialog(BuildContext context) {
    final l10n = context.l10n;

    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.translate('clear_data_title')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(l10n.translate('clear_data_message')),
            const SizedBox(height: 12),
            Text(
              l10n.translate('clear_data_warning'),
              style: const TextStyle(
                color: Colors.red,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(l10n.translate('common_cancel')),
          ),
          ElevatedButton(
            onPressed: () async {
              Navigator.of(context).pop();
              await _clearAllData(context);
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.red,
              foregroundColor: Colors.white,
            ),
            child: Text(l10n.translate('clear_data_button')),
          ),
        ],
      ),
    );
  }

  Future<void> _clearAllData(BuildContext context) async {
    final l10n = context.l10n;
    final scaffoldMessenger = ScaffoldMessenger.of(context);

    try {
      showDialog(
        context: context,
        barrierDismissible: false,
        builder: (context) => const Center(child: CircularProgressIndicator()),
      );

      // 1. Disconnect WebSocket
      try {
        WebSocketService().disconnect();
      } catch (_) {}

      // 2. Unregister push tokens and notify server of logout
      try {
        await NotificationService().unregisterPushToken();
        final token = await AuthService.getToken();
        if (token != null) {
          await http.post(
            Uri.parse('${AppConfig.baseUrl}/api/auth/logout'),
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer $token',
            },
          );
        }
      } catch (e) {
        debugPrint('_clearAllData: server logout error: $e');
      }

      // 3. Clear SQLite database (all chats, messages, sync states, cards)
      try {
        await AppDatabase.deleteAllDatabases();
      } catch (e) {
        debugPrint('_clearAllData: error clearing AppDatabase: $e');
      }

      // 4. Clear disk, image cache, and permanent user directories (avatars, wallpapers)
      try {
        await CacheService().clearCache();
        await CacheService().clearAllPermanentUserDirs();
      } catch (e) {
        debugPrint('_clearAllData: error clearing CacheService: $e');
      }

      // 5. Clear all accounts
      await _accountManager.clearAll();

      // 6. Clear app settings
      final settingsService = SettingsService();
      await settingsService.clearAllSettings();

      final prefs = await SharedPreferences.getInstance();
      await prefs.clear();

      if (context.mounted) {
        Navigator.of(context).pop();
      }

      scaffoldMessenger.showSnackBar(
        SnackBar(content: Text(l10n.translate('clear_data_success'))),
      );

      TilingLayoutController.instance.closeAllChats();
      final nav = DeepLinkService().navigatorKey.currentState ??
          (context.mounted ? Navigator.of(context, rootNavigator: true) : null);
      nav?.pushAndRemoveUntil(
        SwipeBackPageRoute(builder: (_) => const LoginScreen()),
        (route) => false,
      );
    } catch (e) {
      if (context.mounted) {
        Navigator.of(context).pop();
      }

      scaffoldMessenger.showSnackBar(
        SnackBar(
          content: Text(l10n.translate('clear_data_error').replaceAll('{error}', e.toString())),
          backgroundColor: Colors.red,
        ),
      );
    }
  }
}
