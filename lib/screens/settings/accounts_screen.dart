import 'package:flutter/material.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;

import '../../l10n/app_localizations.dart';
import '../../services/account_manager.dart';
import '../../services/account_switch_orchestrator.dart';
import '../../services/glass_toast_service.dart';
import '../../services/tiling_layout_controller.dart';
import '../../utils/haptic_utils.dart';
import '../../utils/image_utils.dart';
import '../../utils/swipe_back_route.dart';
import '../../widgets/design_system/theav_design_system.dart';
import '../../widgets/settings/settings_floating_header.dart';
import '../../widgets/tiling/tiling_workspace_scaffold.dart';
import '../auth/login_screen.dart';

enum _AccountMenuAction { switchAccount, removeAccount }

enum _ReLoginAction { login, remove }

/// Screen for managing multiple accounts in Theaver's unified design system.
///
/// Allows users to:
/// - View all signed-in accounts with animated active indicator
/// - Switch between accounts with a tap
/// - Add new accounts inline without a floating Material FAB
/// - Open a floating context menu (button, long-press, or right-click) to
///   switch or remove an account
class AccountsScreen extends StatefulWidget {
  const AccountsScreen({super.key});

  @override
  State<AccountsScreen> createState() => _AccountsScreenState();
}

class _AccountsScreenState extends State<AccountsScreen> {
  final AccountManager _accountManager = AccountManager();
  List<Account> _accounts = [];
  Account? _currentAccount;
  bool _isLoading = false;

  @override
  void initState() {
    super.initState();
    _accounts = _accountManager.accounts;
    _currentAccount = _accountManager.currentAccount;
    _accountManager.addListener(_onAccountsChanged);
  }

  @override
  void dispose() {
    _accountManager.removeListener(_onAccountsChanged);
    super.dispose();
  }

  void _onAccountsChanged() {
    if (!mounted) return;
    _syncAccounts();
  }

  void _syncAccounts() {
    setState(() {
      _accounts = _accountManager.accounts;
      _currentAccount = _accountManager.currentAccount;
    });
  }

  String _formatSwitchError(String? detail) {
    final base = context.l10n.translate('accounts_switch_error');
    final trimmed = detail?.trim() ?? '';
    return trimmed.isEmpty ? base : '$base: $trimmed';
  }

  Future<void> _switchAccount(Account account) async {
    if (_isLoading || account.userId == _currentAccount?.userId) return;

    setState(() => _isLoading = true);

    try {
      final res = await AccountSwitchOrchestrator()
          .switchToAccount(context, account);

      if (!mounted) return;

      if (res.isSuccess) {
        final localNav = Navigator.of(context);
        if (TilingLayoutController.instance.isWorkspaceMounted &&
            localNav.canPop()) {
          localNav.popUntil((route) => route.isFirst);
        } else {
          Navigator.of(context, rootNavigator: true).pushAndRemoveUntil(
            SwipeBackPageRoute(builder: (_) => const TilingWorkspaceScaffold()),
            (route) => false,
          );
        }
      } else if (res.status == AccountSwitchStatus.sessionExpired) {
        await _showReLoginDialog(account);
      } else {
        GlassToastService().showError(
          context,
          _formatSwitchError(res.message),
        );
      }
    } catch (e) {
      if (mounted) {
        GlassToastService().showError(
          context,
          _formatSwitchError('$e'),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  Future<void> _showReLoginDialog(Account account) async {
    final l10n = context.l10n;
    final palette = context.theav;

    final action = await showTheavDialog<_ReLoginAction>(
      context: context,
      icon: iconoir.WarningTriangle(
        width: 28,
        height: 28,
        color: palette.error,
      ),
      title: l10n.translate('accounts_session_expired'),
      message: l10n
          .translate('accounts_session_expired_message')
          .replaceAll('{username}', account.username ?? account.userId),
      actions: [
        TheavDialogAction<_ReLoginAction>(
          label: l10n.translate('accounts_remove'),
          result: _ReLoginAction.remove,
          isDestructive: true,
        ),
        TheavDialogAction<_ReLoginAction>(
          label: l10n.translate('auth_login'),
          result: _ReLoginAction.login,
          isPrimary: true,
        ),
      ],
    );

    if (!mounted) return;
    if (action == _ReLoginAction.remove) {
      await _removeAccount(account);
    } else if (action == _ReLoginAction.login) {
      _navigateToLogin(forAccount: account);
    }
  }

  Future<void> _removeAccount(Account account) async {
    final l10n = context.l10n;
    final palette = context.theav;

    final confirmed = await showTheavDialog<bool>(
      context: context,
      icon: iconoir.LogOut(
        width: 28,
        height: 28,
        color: palette.error,
      ),
      title: l10n.translate('accounts_remove_title'),
      message: l10n
          .translate('accounts_remove_message')
          .replaceAll('{username}', account.username ?? account.userId),
      actions: [
        TheavDialogAction<bool>(
          label: l10n.translate('common_cancel'),
          result: false,
        ),
        TheavDialogAction<bool>(
          label: l10n.translate('accounts_remove'),
          result: true,
          isDestructive: true,
        ),
      ],
    );

    if (confirmed == true && mounted) {
      await AccountSwitchOrchestrator()
          .removeAccountAndRecover(context, account);
      if (mounted) {
        _syncAccounts();
        GlassToastService().show(
          context,
          context.l10n.translate('accounts_removed'),
          iconWidget: iconoir.Check(
            width: 19,
            height: 19,
            color: context.theav.primary,
          ),
        );
      }
    }
  }

  void _navigateToLogin({Account? forAccount}) {
    Navigator.of(context)
        .push(
      SwipeBackPageRoute(
        builder: (_) => LoginScreen(initialUsername: forAccount?.username),
        settings: RouteSettings(
          arguments: forAccount != null
              ? {'switchingAccount': true, 'userId': forAccount.userId}
              : null,
        ),
      ),
    )
        .then((_) {
      if (mounted) _syncAccounts();
    });
  }

  Future<void> _showAccountContextMenu(
    Account account,
    Offset anchorPosition,
  ) async {
    final l10n = context.l10n;
    final bool isCurrent = account.userId == _currentAccount?.userId;
    final String title = _accountDisplayTitle(account, l10n);
    final String handle = _accountHandle(account);

    final items = <TheavContextMenuItem<_AccountMenuAction>>[
      if (!isCurrent)
        TheavContextMenuItem<_AccountMenuAction>(
          value: _AccountMenuAction.switchAccount,
          label: l10n.translate('accounts_switch'),
          icon: const iconoir.Refresh(width: 19, height: 19),
        ),
      TheavContextMenuItem<_AccountMenuAction>(
        value: _AccountMenuAction.removeAccount,
        label: l10n.translate('accounts_remove'),
        icon: const iconoir.LogOut(width: 19, height: 19),
        isDestructive: true,
        dividerBefore: !isCurrent,
      ),
    ];

    HapticUtils.selection();
    final selected = await showTheavContextMenu<_AccountMenuAction>(
      context: context,
      anchorPosition: anchorPosition,
      headerTitle: title,
      headerSubtitle: handle,
      items: items,
    );

    if (!mounted || selected == null) return;
    switch (selected) {
      case _AccountMenuAction.switchAccount:
        await _switchAccount(account);
      case _AccountMenuAction.removeAccount:
        await _removeAccount(account);
    }
  }

  String _accountDisplayTitle(Account account, AppLocalizations l10n) {
    final displayName = account.displayName?.trim();
    if (displayName != null && displayName.isNotEmpty) return displayName;
    final username = account.username?.trim();
    if (username != null && username.isNotEmpty) return username;
    return l10n.translate('accounts_unknown');
  }

  String _accountHandle(Account account) {
    final username = account.username?.trim();
    if (username != null && username.isNotEmpty) return '@$username';
    return '@${account.userId}';
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.theav;
    final double topClearance = SettingsFloatingHeader.topClearanceOf(context);

    return SettingsFloatingScaffold(
      title: l10n.translate('accounts_title'),
      body: Stack(
        children: [
          _accounts.isEmpty
              ? _buildEmptyState(context, l10n, palette, topClearance)
              : _buildAccountsList(context, l10n, palette, topClearance),
          if (_isLoading)
            Positioned.fill(
              child: AbsorbPointer(
                child: ColoredBox(
                  color: palette.background.withValues(alpha: 0.48),
                  child: Center(
                    child: CircularProgressIndicator(
                      strokeWidth: 2.6,
                      color: palette.primary,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildEmptyState(
    BuildContext context,
    AppLocalizations l10n,
    TheavPalette palette,
    double topClearance,
  ) {
    return ListView(
      key: const ValueKey('accounts_empty_list'),
      physics: TheavScrollBehavior.settingsPhysicsOf(context),
      padding: EdgeInsets.fromLTRB(24, topClearance + 48, 24, 36),
      children: [
        Center(
          child: Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(
              color: palette.primary.withValues(alpha: 0.12),
              shape: BoxShape.circle,
            ),
            child: Center(
              child: iconoir.UserCircle(
                width: 36,
                height: 36,
                color: palette.primary,
              ),
            ),
          ),
        ),
        const SizedBox(height: 16),
        Text(
          l10n.translate('accounts_no_accounts'),
          textAlign: TextAlign.center,
          style: TextStyle(
            color: palette.onSurface,
            fontSize: 16.5,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          l10n.translate('accounts_info'),
          textAlign: TextAlign.center,
          style: TextStyle(
            color: palette.subtext,
            fontSize: 13.5,
            height: 1.35,
          ),
        ),
        const SizedBox(height: 22),
        Center(
          child: TheavFloatingPillButton(
            key: const ValueKey('accounts_empty_add_button'),
            isPrimary: true,
            icon: iconoir.UserPlus(
              width: 18,
              height: 18,
              color: palette.onPrimary,
            ),
            label: l10n.translate('settings_add_account'),
            onTap: () => _navigateToLogin(),
          ),
        ),
      ],
    );
  }

  Widget _buildAccountsList(
    BuildContext context,
    AppLocalizations l10n,
    TheavPalette palette,
    double topClearance,
  ) {
    return ListView(
      key: const ValueKey('accounts_list_view'),
      physics: TheavScrollBehavior.settingsPhysicsOf(context),
      padding: EdgeInsets.only(top: topClearance + 8, bottom: 36),
      children: [
        TheavInsetGroup(
          key: const ValueKey('accounts_inset_group'),
          header: l10n.translate('accounts_title'),
          footer: l10n.translate('accounts_info'),
          dividerIndent: 72.0,
          children: [
            for (final account in _accounts)
              _AccountRow(
                account: account,
                displayTitle: _accountDisplayTitle(account, l10n),
                handle: _accountHandle(account),
                activeLabel: l10n.translate('accounts_active'),
                isCurrent: account.userId == _currentAccount?.userId,
                onTap: () => _switchAccount(account),
                onOpenMenu: (anchor) => _showAccountContextMenu(account, anchor),
              ),
            TheavListRow(
              key: const ValueKey('accounts_add_row'),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
              minHeight: 58.0,
              leading: Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: palette.primary.withValues(alpha: 0.12),
                  shape: BoxShape.circle,
                ),
                child: Center(
                  child: iconoir.UserPlus(
                    width: 20,
                    height: 20,
                    color: palette.primary,
                  ),
                ),
              ),
              titleWidget: Text(
                l10n.translate('settings_add_account'),
                style: TextStyle(
                  color: palette.primary,
                  fontSize: 15.5,
                  fontWeight: FontWeight.w600,
                  height: 1.25,
                ),
              ),
              onTap: () => _navigateToLogin(),
            ),
          ],
        ),
      ],
    );
  }
}

class _AccountRow extends StatelessWidget {
  final Account account;
  final String displayTitle;
  final String handle;
  final String activeLabel;
  final bool isCurrent;
  final VoidCallback onTap;
  final ValueChanged<Offset> onOpenMenu;

  const _AccountRow({
    required this.account,
    required this.displayTitle,
    required this.handle,
    required this.activeLabel,
    required this.isCurrent,
    required this.onTap,
    required this.onOpenMenu,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.theav;
    final avatarProvider = avatarImageProvider(
      account.avatarUrl,
      localFallbackPath: account.localAvatarPath,
    );
    final rawInitial =
        displayTitle.isNotEmpty ? displayTitle[0].toUpperCase() : '?';

    return TheavListRow(
      key: ValueKey('account_row_${account.userId}'),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      minHeight: 62.0,
      leading: CircleAvatar(
        key: ValueKey(
          'account_avatar_${account.userId}_${account.avatarUrl}_${account.localAvatarPath}',
        ),
        radius: 21,
        backgroundImage: avatarProvider,
        backgroundColor: palette.primary,
        onBackgroundImageError: avatarProvider != null
            ? (e, s) {
                debugPrint(
                  '[_AccountRow] Avatar error for ${account.userId}: $e',
                );
              }
            : null,
        child: avatarProvider == null
            ? Text(
                rawInitial,
                style: TextStyle(
                  fontSize: 18,
                  color: palette.onPrimary,
                  fontWeight: FontWeight.w700,
                ),
              )
            : null,
      ),
      titleWidget: Row(
        children: [
          Flexible(
            child: Text(
              displayTitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: palette.onSurface,
                fontSize: 15.5,
                fontWeight: isCurrent ? FontWeight.w600 : FontWeight.w500,
                height: 1.25,
              ),
            ),
          ),
          if (isCurrent) ...[
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(
                color: palette.primary.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                activeLabel,
                style: TextStyle(
                  color: palette.primary,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  height: 1.15,
                ),
              ),
            ),
          ],
        ],
      ),
      subtitle: handle,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          TheavCheckCircle(
            key: ValueKey('account_check_${account.userId}'),
            selected: isCurrent,
            size: 22,
          ),
          const SizedBox(width: 4),
          Builder(
            builder: (buttonCtx) => Material(
              type: MaterialType.transparency,
              child: InkWell(
                key: ValueKey('account_more_${account.userId}'),
                borderRadius: BorderRadius.circular(16),
                onTap: () {
                  final box = buttonCtx.findRenderObject() as RenderBox?;
                  final anchor = box != null
                      ? box.localToGlobal(box.size.bottomRight(Offset.zero))
                      : Offset.zero;
                  onOpenMenu(anchor);
                },
                child: Padding(
                  padding: const EdgeInsets.all(6),
                  child: iconoir.MoreVert(
                    width: 19,
                    height: 19,
                    color: palette.subtext,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
      onTap: isCurrent ? null : onTap,
      onLongPressStart: (details) => onOpenMenu(details.globalPosition),
      onSecondaryTapUp: (details) => onOpenMenu(details.globalPosition),
    );
  }
}
