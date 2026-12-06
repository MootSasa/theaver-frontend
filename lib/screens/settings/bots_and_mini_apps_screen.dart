import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;

import '../../l10n/app_localizations.dart';
import '../../services/bot_service.dart';
import '../../services/chat_service.dart';
import '../../services/glass_toast_service.dart';
import '../../services/tiling_layout_controller.dart';
import '../../utils/haptic_utils.dart';
import '../../utils/image_utils.dart';
import '../../utils/swipe_back_route.dart';
import '../../widgets/bot/mini_app_webview_sheet.dart';
import '../../widgets/bot/thv_invoice_sheet.dart';
import '../../widgets/design_system/theav_design_system.dart';
import '../../widgets/settings/settings_floating_header.dart';
import '../chat/private_chat_screen.dart';

/// Clean catalog hub for discovering Bots, Inline Mode (`@bot`), and Mini Apps.
///
/// Bot creation and configuration are delegated directly to `@BotMother` and its
/// interactive **Bot Studio** Mini App (`@BotMother/studio`).
class BotsAndMiniAppsScreen extends StatefulWidget {
  /// Optional pre-seeded directory bots for widget tests.
  final List<BotInfo>? initialDirectory;

  /// Optional pre-seeded owned bots for widget tests.
  final List<BotInfo>? initialMyBots;

  /// Skips network fetching when `true` (used in widget tests).
  final bool skipLoad;

  /// Optional hook invoked when opening Bot Studio (used in widget tests).
  final VoidCallback? onLaunchStudioOverride;

  /// Optional hook invoked when opening a bot chat (used in widget tests).
  final ValueChanged<BotInfo>? onOpenBotChatOverride;

  const BotsAndMiniAppsScreen({
    super.key,
    this.initialDirectory,
    this.initialMyBots,
    this.skipLoad = false,
    this.onLaunchStudioOverride,
    this.onOpenBotChatOverride,
  });

  @override
  State<BotsAndMiniAppsScreen> createState() => _BotsAndMiniAppsScreenState();
}

class _BotsAndMiniAppsScreenState extends State<BotsAndMiniAppsScreen>
    with WidgetsBindingObserver {
  bool _isLoading = true;
  bool _isOpeningChat = false;
  List<BotInfo> _directory = const [];
  List<BotInfo> _myBots = const [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.initialDirectory != null) {
      _directory = List<BotInfo>.from(widget.initialDirectory!);
    }
    if (widget.initialMyBots != null) {
      _myBots = List<BotInfo>.from(widget.initialMyBots!);
    }
    if (widget.skipLoad) {
      _isLoading = false;
    } else {
      unawaited(_loadData(showSkeleton: _directory.isEmpty && _myBots.isEmpty));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !widget.skipLoad) {
      unawaited(_loadData(showSkeleton: false));
    }
  }

  Future<void> _loadData({
    bool forceRefresh = true,
    bool showSkeleton = true,
  }) async {
    if (showSkeleton && mounted) {
      setState(() => _isLoading = true);
    }
    try {
      final results = await Future.wait([
        BotService.getBotsDirectory(forceRefresh: forceRefresh),
        BotService.getMyBots(),
      ]);
      if (!mounted) return;
      setState(() {
        _directory = results[0];
        _myBots = results[1];
        _isLoading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  BotInfo? get _botMother {
    for (final b in _directory) {
      if ((b.username ?? '').toLowerCase() == 'botmother') {
        return b;
      }
    }
    return null;
  }

  BotInfo? get _waltBot {
    for (final b in _directory) {
      if ((b.username ?? '').toLowerCase() == 'walt') {
        return b;
      }
    }
    return null;
  }

  List<BotInfo> get _featuredAppsAndInlineBots {
    return _directory.where((b) {
      final uname = (b.username ?? '').toLowerCase();
      final isSystem = uname == 'botmother' || uname == 'walt';
      return !isSystem && (b.hasAnyWebApp || b.supportsInlineQueries);
    }).toList();
  }

  Future<void> _openBotChat(BotInfo bot) async {
    if (widget.onOpenBotChatOverride != null) {
      HapticUtils.tap();
      widget.onOpenBotChatOverride!(bot);
      return;
    }
    if (_isOpeningChat || bot.userId.isEmpty) return;
    HapticUtils.tap();
    setState(() => _isOpeningChat = true);
    try {
      final res = await ChatService.createChat(
        chatType: 'private',
        participantIds: [bot.userId],
      );
      if (!mounted) return;
      if (res['success'] == true && res['chat'] is Chat) {
        final chat = res['chat'] as Chat;
        final title = bot.displayName.isNotEmpty
            ? bot.displayName
            : '@${bot.username ?? 'bot'}';
        if (TilingLayoutController.instance.isWorkspaceMounted) {
          TilingLayoutController.instance.openChatInActiveTile(
            chatId: chat.id,
            chatType: 'private',
            chatName: title,
            avatarUrl: bot.avatarUrl,
            otherUserId: bot.userId,
          );
          return;
        }
        await Navigator.of(context).push(
          SwipeBackPageRoute(
            builder: (_) => PrivateChatScreen(
              chatId: chat.id,
              otherUserId: bot.userId,
              otherUserName: title,
              otherUserAvatar: bot.avatarUrl,
              otherUserOnline: false,
            ),
          ),
        );
        if (mounted && !widget.skipLoad) {
          unawaited(_loadData(showSkeleton: false));
        }
      } else {
        GlassToastService().showError(
          context,
          res['message']?.toString() ??
              context.l10n.trOr(
                'bots_open_chat_error',
                'Не удалось открыть чат с ботом',
              ),
        );
      }
    } finally {
      if (mounted) setState(() => _isOpeningChat = false);
    }
  }

  Future<void> _launchBotMiniApp(
    BotInfo bot, {
    String? url,
    String? shortName,
    String mode = 'menu',
  }) async {
    if (bot.userId.isEmpty) return;
    HapticUtils.tap();
    await openMiniAppSheet(
      context,
      botId: bot.userId,
      botName: bot.displayName,
      botUsername: bot.username,
      isVerified: bot.isVerified,
      url: url ?? bot.effectiveWebAppUrl,
      appShortName: shortName,
      mode: mode,
      buttonText: bot.menuButton.text,
    );
    if (mounted && !widget.skipLoad) {
      unawaited(_loadData(showSkeleton: false));
    }
  }

  /// Opens `@BotMother/studio` Mini App (preferred) or falls back to `@BotMother` chat.
  Future<void> _openBotStudioOrMother() async {
    if (widget.onLaunchStudioOverride != null) {
      HapticUtils.tap();
      widget.onLaunchStudioOverride!();
      return;
    }
    final mother = _botMother;
    if (mother == null) {
      final resolved = await BotService.resolveBotByUsername('BotMother');
      if (!mounted) return;
      if (resolved == null) {
        GlassToastService().showError(
          context,
          context.l10n.trOr(
            'bots_open_chat_error',
            'Не удалось открыть чат с ботом',
          ),
        );
        return;
      }
      if (resolved.hasAnyWebApp) {
        await _launchBotMiniApp(resolved, shortName: 'studio', mode: 'menu');
      } else {
        await _openBotChat(resolved);
      }
      return;
    }

    if (mother.hasAnyWebApp) {
      await _launchBotMiniApp(mother, shortName: 'studio', mode: 'menu');
    } else {
      await _openBotChat(mother);
    }
  }

  Future<void> _showBotContextMenu(
    BuildContext context,
    BotInfo bot,
    Offset anchor, {
    required bool isOwned,
  }) async {
    final l10n = context.l10n;
    HapticUtils.selection();
    final items = <TheavContextMenuItem<String>>[
      TheavContextMenuItem<String>(
        value: 'chat',
        label: l10n.trOr('bots_action_open_chat', 'Открыть чат'),
        icon: const iconoir.ChatBubble(width: 19, height: 19),
      ),
      if (bot.hasAnyWebApp)
        TheavContextMenuItem<String>(
          value: 'app',
          label: l10n.trOr('bots_action_launch_app', 'Запустить Mini App'),
          icon: const iconoir.AppWindow(width: 19, height: 19),
        ),
      if (isOwned)
        TheavContextMenuItem<String>(
          value: 'studio',
          label: l10n.trOr('bots_action_manage_studio', 'Настроить в Bot Studio'),
          icon: const iconoir.Settings(width: 19, height: 19),
        ),
      if (isOwned && bot.token != null && bot.token!.isNotEmpty)
        TheavContextMenuItem<String>(
          value: 'copy_token',
          label: l10n.trOr('bots_action_copy_token', 'Скопировать Bot Token'),
          icon: const iconoir.Key(width: 19, height: 19),
          dividerBefore: true,
        ),
    ];

    final action = await showTheavContextMenu<String>(
      context: context,
      anchorPosition: anchor,
      headerTitle: bot.displayName.isNotEmpty
          ? bot.displayName
          : '@${bot.username ?? 'bot'}',
      headerSubtitle:
          bot.username != null && bot.username!.isNotEmpty ? '@${bot.username}' : null,
      items: items,
    );
    if (!mounted || action == null) return;

    switch (action) {
      case 'chat':
        await _openBotChat(bot);
      case 'app':
        await _launchBotMiniApp(bot);
      case 'studio':
        await _openBotStudioOrMother();
      case 'copy_token':
        if (bot.token != null && bot.token!.isNotEmpty) {
          await Clipboard.setData(ClipboardData(text: bot.token!));
          if (!mounted) return;
          GlassToastService().show(
            this.context,
            l10n.trOr('bots_token_copied', 'Токен скопирован'),
            icon: Icons.check,
          );
        }
    }
  }

  Widget _buildHeroHeader(BuildContext context, AppLocalizations l10n) {
    final palette = context.theav;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 6, 24, 14),
      child: Column(
        children: [
          Container(
            width: 54,
            height: 54,
            decoration: BoxDecoration(
              color: palette.primary.withValues(alpha: isDark ? 0.18 : 0.12),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: palette.primary.withValues(alpha: 0.25),
                width: 1.0,
              ),
            ),
            alignment: Alignment.center,
            child: iconoir.AppWindow(
              width: 26,
              height: 26,
              color: palette.primary,
            ),
          ),
          const SizedBox(height: 12),
          Text(
            l10n.trOr(
              'bots_hero_description',
              'Управляйте мини-приложениями, запускайте inline-ботов через @ и создавайте собственных ботов в Bot Studio.',
            ),
            textAlign: TextAlign.center,
            style: TextStyle(
              color: palette.subtext,
              fontSize: 13.5,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSkeletonBody(BuildContext context, double topClearance) {
    return SkeletonScope(
      active: true,
      child: ListView(
        physics: TheavScrollBehavior.settingsPhysicsOf(context),
        padding: EdgeInsets.only(
          top: topClearance,
          bottom: MediaQuery.paddingOf(context).bottom + 36,
        ),
        children: const [
          SizedBox(height: 8),
          TheavSkeleton(
            loading: true,
            showDelay: Duration.zero,
            skeleton: TheavSettingsGroupSkeleton(
              itemCount: 2,
              headerWidth: 120,
              showSubtitle: true,
              showTrailingValue: false,
            ),
            child: SizedBox.shrink(),
          ),
          SizedBox(height: 12),
          TheavSkeleton(
            loading: true,
            showDelay: Duration.zero,
            skeleton: TheavSettingsGroupSkeleton(
              itemCount: 3,
              headerWidth: 100,
              showSubtitle: true,
              showTrailingValue: false,
            ),
            child: SizedBox.shrink(),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.theav;
    final mother = _botMother;
    final walt = _waltBot;
    final directoryBots = _featuredAppsAndInlineBots;
    final topClearance = SettingsFloatingHeader.topClearanceOf(context) + 4;
    final showSkeleton = _isLoading && _directory.isEmpty && _myBots.isEmpty;

    return SettingsFloatingScaffold(
      title: l10n.trOr('settings_bots_mini_apps', 'Боты и Mini Apps'),
      actions: [
        SettingsHeaderAction(
          tooltip: l10n.trOr('bots_create_bot', 'Создать бота'),
          icon: iconoir.Plus(
            width: 22,
            height: 22,
            color: SettingsFloatingHeader.foregroundColorOf(context),
          ),
          onTap: _openBotStudioOrMother,
        ),
      ],
      body: showSkeleton
          ? _buildSkeletonBody(context, topClearance)
          : ListView(
              physics: TheavScrollBehavior.settingsPhysicsOf(context),
              padding: EdgeInsets.only(
                top: topClearance,
                bottom: MediaQuery.paddingOf(context).bottom + 36,
              ),
              children: [
                _buildHeroHeader(context, l10n),

                // 1. System BotMother & Bot Studio
                TheavInsetGroup(
                  header: l10n.trOr('bots_section_system', 'Системная студия'),
                  footer: l10n.trOr(
                    'bots_directory_footer',
                    'Введите @BotMother в начале сообщения в любом чате, чтобы протестировать Inline-режим и запуск Mini Apps.',
                  ),
                  children: [
                    TheavListRow(
                      key: const ValueKey('bots_row_botmother'),
                      leading: iconoir.ChatBubble(
                        width: 22,
                        height: 22,
                        color: palette.primary,
                      ),
                      title: '@BotMother',
                      subtitle: l10n.trOr(
                        'bots_botmother_desc',
                        'Создание ботов, настройка команд, Webhook и Mini Apps',
                      ),
                      showChevron: true,
                      onTap: mother != null
                          ? () => _openBotChat(mother)
                          : _openBotStudioOrMother,
                    ),
                    TheavListRow(
                      key: const ValueKey('bots_row_studio'),
                      leading: iconoir.AppWindow(
                        width: 22,
                        height: 22,
                        color: palette.primary,
                      ),
                      title: l10n.trOr('bots_studio_title', 'Bot Studio'),
                      subtitle: l10n.trOr(
                        'bots_studio_desc',
                        'Интерактивная студия управления ботами (@BotMother/studio)',
                      ),
                      trailing: TheavFloatingPillButton(
                        label: l10n.trOr('bots_open_action', 'Открыть'),
                        height: 32,
                        isPrimary: true,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        onTap: _openBotStudioOrMother,
                      ),
                      onTap: _openBotStudioOrMother,
                    ),
                  ],
                ),

                // 2. Official Walt Wallet
                if (walt != null)
                  TheavInsetGroup(
                    header: l10n.trOr(
                      'bots_section_wallet',
                      'Кошелёк и Theav (THV)',
                    ),
                    footer: l10n.trOr(
                      'bots_wallet_footer',
                      'Официальный мультивалютный кошелёк @walt: внутренняя валюта Theav (THV), криптоактивы, переводы и чеки.',
                    ),
                    children: [
                      TheavListRow(
                        key: const ValueKey('bots_row_walt'),
                        leading: iconoir.Wallet(
                          width: 22,
                          height: 22,
                          color: palette.primary,
                        ),
                        title: '@walt',
                        subtitle: l10n.trOr(
                          'bots_walt_desc',
                          'Чат с ботом кошелька, чеки и уведомления',
                        ),
                        showChevron: true,
                        onTap: () => _openBotChat(walt),
                      ),
                      TheavListRow(
                        key: const ValueKey('bots_row_walt_app'),
                        leading: ThvCrystalIcon(
                          size: 22,
                          color: palette.primary,
                        ),
                        title: l10n.trOr(
                          'bots_walt_app_title',
                          'Walt Кошелёк',
                        ),
                        subtitle: l10n.trOr(
                          'bots_walt_app_desc',
                          'Балансы THV и криптоактивов, переводы и обмен',
                        ),
                        trailing: TheavFloatingPillButton(
                          label: l10n.trOr('bots_open_action', 'Открыть'),
                          height: 32,
                          isPrimary: true,
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          onTap: () => _launchBotMiniApp(
                            walt,
                            shortName: 'wallet',
                            mode: 'menu',
                          ),
                        ),
                        onTap: () => _launchBotMiniApp(
                          walt,
                          shortName: 'wallet',
                          mode: 'menu',
                        ),
                      ),
                    ],
                  ),

                // 3. Featured Directory Mini Apps & Inline Bots
                if (directoryBots.isNotEmpty)
                  TheavInsetGroup(
                    header: l10n.trOr(
                      'bots_section_directory',
                      'Mini Apps и Inline-боты',
                    ),
                    children: [
                      for (final bot in directoryBots)
                        TheavListRow(
                          key: ValueKey('bots_dir_${bot.userId}'),
                          leading: _botAvatar(bot, palette),
                          title: bot.displayName.isNotEmpty
                              ? bot.displayName
                              : '@${bot.username ?? 'bot'}',
                          subtitle: _buildBotSubtitle(bot),
                          trailing: bot.hasAnyWebApp
                              ? TheavFloatingPillButton(
                                  label:
                                      l10n.trOr('bots_open_action', 'Открыть'),
                                  height: 32,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                  ),
                                  onTap: () => _launchBotMiniApp(bot),
                                )
                              : null,
                          showChevron: !bot.hasAnyWebApp,
                          onTap: () => _openBotChat(bot),
                          onLongPressStart: (details) => _showBotContextMenu(
                            context,
                            bot,
                            details.globalPosition,
                            isOwned: false,
                          ),
                          onSecondaryTapUp: (details) => _showBotContextMenu(
                            context,
                            bot,
                            details.globalPosition,
                            isOwned: false,
                          ),
                        ),
                    ],
                  ),

                // 4. User's Owned Bots (managed in Bot Studio / @BotMother)
                TheavInsetGroup(
                  header: l10n.trOr('bots_section_my_bots', 'Мои боты'),
                  children: [
                    if (_myBots.isEmpty)
                      TheavListRow(
                        key: const ValueKey('bots_create_first_row'),
                        leading: iconoir.PlusCircle(
                          width: 22,
                          height: 22,
                          color: palette.primary,
                        ),
                        title: l10n.trOr(
                          'bots_create_first_bot',
                          'Создать первого бота',
                        ),
                        subtitle: l10n.trOr(
                          'bots_create_first_bot_desc',
                          'Настройте Mini App, команды и Inline-режим в Bot Studio',
                        ),
                        showChevron: true,
                        onTap: _openBotStudioOrMother,
                      )
                    else ...[
                      for (final bot in _myBots)
                        TheavListRow(
                          key: ValueKey('bots_my_${bot.userId}'),
                          leading: _botAvatar(bot, palette),
                          title: bot.displayName.isNotEmpty
                              ? bot.displayName
                              : '@${bot.username ?? 'bot'}',
                          subtitle: _buildBotSubtitle(bot),
                          showChevron: true,
                          onTap: _openBotStudioOrMother,
                          onLongPressStart: (details) => _showBotContextMenu(
                            context,
                            bot,
                            details.globalPosition,
                            isOwned: true,
                          ),
                          onSecondaryTapUp: (details) => _showBotContextMenu(
                            context,
                            bot,
                            details.globalPosition,
                            isOwned: true,
                          ),
                        ),
                      TheavListRow(
                        key: const ValueKey('bots_create_row'),
                        leading: iconoir.PlusCircle(
                          width: 22,
                          height: 22,
                          color: palette.primary,
                        ),
                        titleWidget: Text(
                          l10n.trOr('bots_create_bot', 'Создать бота'),
                          style: TextStyle(
                            color: palette.primary,
                            fontSize: 15.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        showChevron: true,
                        onTap: _openBotStudioOrMother,
                      ),
                    ],
                  ],
                ),
              ],
            ),
    );
  }

  Widget _botAvatar(BotInfo bot, TheavPalette palette) {
    final provider = avatarImageProvider(bot.avatarUrl);
    final label = bot.displayName.isNotEmpty
        ? bot.displayName
        : (bot.username ?? 'B');
    final initial = label.trim().isNotEmpty
        ? String.fromCharCode(label.trim().runes.first).toUpperCase()
        : 'B';
    return CircleAvatar(
      radius: 18,
      backgroundColor: palette.primary.withValues(alpha: 0.14),
      backgroundImage: provider,
      child: provider == null
          ? Text(
              initial,
              style: TextStyle(
                color: palette.primary,
                fontWeight: FontWeight.w700,
              ),
            )
          : null,
    );
  }

  String _buildBotSubtitle(BotInfo bot) {
    final tags = <String>[
      if (bot.username != null && bot.username!.isNotEmpty) '@${bot.username}',
      if (bot.hasAnyWebApp) 'Mini App',
      if (bot.supportsInlineQueries) 'Inline',
    ];
    return tags.join(' · ');
  }
}
