import 'dart:async' as async;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;
import 'package:pretty_qr_code/pretty_qr_code.dart';

import '../../l10n/app_localizations.dart';
import '../../services/account_manager.dart';
import '../../services/auth_service.dart';
import '../../services/deep_link_service.dart';
import '../../services/glass_toast_service.dart';
import '../../utils/date_time_utils.dart';
import '../../utils/haptic_utils.dart';
import '../../utils/swipe_back_route.dart';
import '../../widgets/design_system/theav_design_system.dart';
import '../../widgets/privacy/privacy_visual_tokens.dart';
import '../../widgets/qr/qr_login_confirm_sheet.dart';
import '../../widgets/qr/theav_qr_scanner_view.dart';
import '../../widgets/settings/settings_floating_header.dart';
import '../auth/login_screen.dart';

/// Screen displaying all active device sessions for the current account.
/// Allows users to inspect, rename, and terminate sessions on other devices,
/// link new devices via QR/code, and configure automatic session termination TTL.
class DevicesScreen extends StatefulWidget {
  /// Optional pre-seeded sessions for tests or instant preview rendering.
  final List<DeviceSession>? initialSessions;

  /// Optional pre-seeded auto-termination TTL (in days).
  final int? initialTTLDays;

  /// Skips network session/TTL fetches on init when `true` (used in tests).
  final bool skipNetworkLoad;

  const DevicesScreen({
    super.key,
    this.initialSessions,
    this.initialTTLDays,
    this.skipNetworkLoad = false,
  });

  @override
  State<DevicesScreen> createState() => _DevicesScreenState();
}

class _DevicesScreenState extends State<DevicesScreen> {
  List<DeviceSession> _sessions = [];
  bool _isLoading = true;
  String? _error;
  int _sessionsTTLDays = 180;
  final AccountManager _accountManager = AccountManager();

  @override
  void initState() {
    super.initState();
    if (widget.initialSessions != null) {
      _sessions = List<DeviceSession>.from(widget.initialSessions!);
      _isLoading = false;
    }
    if (widget.initialTTLDays != null) {
      _sessionsTTLDays = widget.initialTTLDays!;
    }
    if (!widget.skipNetworkLoad) {
      _loadData();
    }
  }

  Future<void> _loadData({bool showSkeleton = true}) async {
    if (showSkeleton || _sessions.isEmpty) {
      setState(() {
        _isLoading = true;
        _error = null;
      });
    } else if (_error != null) {
      setState(() => _error = null);
    }

    await Future.wait([
      _loadSessions(),
      _loadTTL(),
    ]);

    if (mounted) {
      setState(() {
        _isLoading = false;
      });
    }
  }

  Future<void> _loadTTL() async {
    final ttl = await AuthService.getSessionsTTL();
    if (mounted) {
      setState(() {
        _sessionsTTLDays = ttl;
      });
    }
  }

  Future<void> _loadSessions() async {
    final currentDeviceId = _accountManager.currentDeviceId ?? '';

    try {
      final result = await AuthService.getActiveSessions();

      if (result['success'] == true) {
        final serverSessions = result['sessions'] as List<dynamic>? ?? [];
        final sessions = <DeviceSession>[];

        for (final serverSession in serverSessions) {
          final sessionId = serverSession['id']?.toString() ?? '';
          final deviceId = serverSession['device_id']?.toString() ?? '';
          final deviceTypeStr =
              serverSession['device_type']?.toString() ?? 'unknown';
          final deviceType = _parseDeviceType(deviceTypeStr);

          final lastActive =
              DateTimeUtils.parseUtcDateTime(serverSession['last_active']) ??
                  DateTime.now();

          final createdAt =
              DateTimeUtils.parseUtcDateTime(serverSession['created_at']);

          final deviceName =
              serverSession['device_name']?.toString() ?? 'Unknown Device';

          // Prefer OS metadata directly from server
          String os = serverSession['os_name']?.toString() ?? '';
          String osVersion = serverSession['os_version']?.toString() ?? '';
          if (os.isEmpty) {
            final userAgent = serverSession['user_agent']?.toString() ?? '';
            if (userAgent.isNotEmpty) {
              final osInfo = _parseUserAgent(userAgent);
              os = osInfo['os'] ?? 'Unknown';
              osVersion = osInfo['osVersion'] ?? '';
            } else {
              os = deviceTypeStr.toUpperCase();
            }
          }

          final city = serverSession['city']?.toString();
          final country = serverSession['country']?.toString();
          final ip = serverSession['ip_address']?.toString();

          String? loc;
          if (city != null &&
              city.isNotEmpty &&
              country != null &&
              country.isNotEmpty) {
            loc = '$city, $country';
          } else if (city != null && city.isNotEmpty) {
            loc = city;
          } else if (country != null && country.isNotEmpty) {
            loc = country;
          }

          final isCurrentDevice = (serverSession['is_current'] == true) ||
              (currentDeviceId.isNotEmpty && deviceId == currentDeviceId);
          final isOnline =
              isCurrentDevice || (serverSession['is_online'] == true);

          sessions.add(
            DeviceSession(
              id: sessionId,
              deviceId: deviceId,
              userId: serverSession['user_id']?.toString() ?? '',
              deviceName: deviceName,
              deviceType: deviceType,
              os: os,
              osVersion: osVersion,
              lastActive: lastActive,
              createdAt: createdAt,
              isCurrent: isCurrentDevice,
              isOnline: isOnline,
              location: loc,
              ipAddress: ip,
              city: city,
              country: country,
              countryCode: serverSession['country_code']?.toString(),
              appVersion: serverSession['app_version']?.toString(),
              apiId: (serverSession['api_id'] as num?)?.toInt(),
              clientAppName: serverSession['client_app_name']?.toString(),
              isOfficialClient: serverSession['is_official_client'] != false,
            ),
          );
        }

        // Keep online devices near the top, then sort by most recent activity.
        sessions.sort((a, b) {
          if (a.isCurrent != b.isCurrent) return a.isCurrent ? -1 : 1;
          if (a.isOnline != b.isOnline) return a.isOnline ? -1 : 1;
          return b.lastActive.compareTo(a.lastActive);
        });

        if (mounted) {
          setState(() {
            _sessions = sessions;
          });
        }
      } else {
        final localSessions = _accountManager.getDeviceSessionsForAccount(
          _accountManager.currentAccount?.userId ?? '',
        );
        if (mounted) {
          setState(() {
            _sessions = localSessions;
          });
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString();
        });
      }
    }
  }

  Map<String, String> _parseUserAgent(String userAgent) {
    final result = <String, String>{'os': 'Unknown', 'osVersion': ''};
    if (userAgent.contains('Android')) {
      result['os'] = 'Android';
      final match = RegExp(r'Android\s+([0-9.]+)').firstMatch(userAgent);
      if (match != null) result['osVersion'] = match.group(1) ?? '';
    } else if (userAgent.contains('iPhone') || userAgent.contains('iPad')) {
      result['os'] = 'iOS';
      final match = RegExp(r'OS\s+([0-9_]+)').firstMatch(userAgent);
      if (match != null) {
        result['osVersion'] = match.group(1)?.replaceAll('_', '.') ?? '';
      }
    } else if (userAgent.contains('Windows')) {
      result['os'] = 'Windows';
      if (userAgent.contains('Windows NT 10.0')) result['osVersion'] = '10/11';
    } else if (userAgent.contains('Macintosh') || userAgent.contains('Mac OS')) {
      result['os'] = 'macOS';
      final match =
          RegExp(r'Mac OS X (\d+(?:[._]\d+)*)').firstMatch(userAgent);
      if (match != null) {
        result['osVersion'] = match.group(1)?.replaceAll('_', '.') ?? '';
      }
    } else if (userAgent.contains('Linux')) {
      result['os'] = 'Linux';
    }
    return result;
  }

  DeviceType _parseDeviceType(String? type) {
    switch (type?.toLowerCase()) {
      case 'android':
        return DeviceType.android;
      case 'ios':
        return DeviceType.ios;
      case 'web':
        return DeviceType.web;
      case 'windows':
        return DeviceType.windows;
      case 'macos':
        return DeviceType.macos;
      case 'linux':
        return DeviceType.linux;
      default:
        return DeviceType.unknown;
    }
  }

  void _showSuccessToast(String message) {
    if (!mounted) return;
    GlassToastService().show(
      context,
      message,
      iconWidget: iconoir.Check(
        width: 16,
        height: 16,
        color: PrivacyPastelPalette.resolve(context, PrivacyTone.mint)
            .foreground,
      ),
    );
  }

  Future<void> _copyIpAddress(String ip) async {
    final trimmed = ip.trim();
    if (trimmed.isEmpty) return;
    HapticUtils.selection();
    await Clipboard.setData(ClipboardData(text: trimmed));
    if (!mounted) return;
    _showSuccessToast(
      context.l10n.trOr('devices_ip_copied', 'IP-адрес скопирован'),
    );
  }

  Future<void> _handleLogout(String sessionId, String deviceId) async {
    final l10n = context.l10n;
    HapticUtils.selection();

    final isCurrent =
        _sessions.any((s) => s.deviceId == deviceId && s.isCurrent);

    final confirmed = await showTheavDialog<bool>(
      context: context,
      title: l10n.translate('devices_terminate_title'),
      message: isCurrent
          ? l10n.translate('devices_terminate_current_warning')
          : l10n.translate('devices_terminate_message'),
      actions: [
        TheavDialogAction<bool>(
          label: l10n.translate('common_cancel'),
          result: false,
        ),
        TheavDialogAction<bool>(
          label: l10n.translate('devices_terminate'),
          result: true,
          isDestructive: true,
        ),
      ],
    );

    if (confirmed != true || !mounted) return;

    if (isCurrent) {
      final nav = DeepLinkService().navigatorKey.currentState ??
          Navigator.of(context, rootNavigator: true);
      nav.pushAndRemoveUntil(
        SwipeBackPageRoute(builder: (_) => const LoginScreen()),
        (route) => false,
      );
      await AuthService.logout();
      return;
    }

    try {
      final res = await AuthService.logoutDeviceWithResult(
        deviceId,
        sessionId: sessionId,
      );
      if (!mounted) return;
      if (res['success'] == true) {
        _showSuccessToast(l10n.translate('devices_terminate_success'));
        await _loadSessions();
      } else {
        final isQuarantine = res['error'] == 'session_too_new';
        GlassToastService().showError(
          context,
          isQuarantine
              ? l10n.translate('devices_session_too_new')
              : l10n.translate('devices_terminate_error'),
        );
      }
    } catch (e) {
      if (!mounted) return;
      GlassToastService().showError(
        context,
        l10n.translate('devices_error').replaceAll('{error}', e.toString()),
      );
    }
  }

  Future<void> _handleTerminateOthers() async {
    final l10n = context.l10n;
    HapticUtils.selection();

    final currentDevice = _sessions.where((s) => s.isCurrent).firstOrNull;
    final currentDeviceId =
        currentDevice?.deviceId ?? _accountManager.currentDeviceId ?? '';
    final otherCount = _sessions.where((s) => !s.isCurrent).length;

    if (otherCount == 0) {
      GlassToastService().show(
        context,
        l10n.translate('devices_no_other_sessions'),
      );
      return;
    }

    final confirmed = await showTheavDialog<bool>(
      context: context,
      title: l10n.translate('devices_terminate_all_title'),
      message: l10n
          .translate('devices_terminate_all_message')
          .replaceAll('{count}', otherCount.toString()),
      actions: [
        TheavDialogAction<bool>(
          label: l10n.translate('common_cancel'),
          result: false,
        ),
        TheavDialogAction<bool>(
          label: l10n.translate('devices_terminate_all_short'),
          result: true,
          isDestructive: true,
        ),
      ],
    );

    if (confirmed != true || !mounted) return;

    try {
      final res =
          await AuthService.terminateOtherSessionsWithResult(currentDeviceId);
      if (!mounted) return;
      if (res['success'] == true) {
        final terminatedCount =
            (res['terminated_count'] as num?)?.toInt() ?? otherCount;
        _showSuccessToast(
          l10n
              .translate('devices_terminate_all_success')
              .replaceAll('{count}', terminatedCount.toString()),
        );
        await _loadSessions();
      } else {
        final isQuarantine = res['error'] == 'session_too_new';
        GlassToastService().showError(
          context,
          isQuarantine
              ? l10n.translate('devices_session_too_new')
              : l10n.translate('devices_terminate_error'),
        );
      }
    } catch (e) {
      if (!mounted) return;
      GlassToastService().showError(context, e.toString());
    }
  }

  Future<void> _handleRename(DeviceSession session) async {
    final l10n = context.l10n;
    HapticUtils.selection();

    final newName = await showTheavModalSheet<String>(
      context: context,
      title: l10n.translate('devices_rename_title'),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
      builder: (_) => _RenameDeviceSheetBody(initialName: session.deviceName),
    );

    if (newName == null ||
        newName.trim().isEmpty ||
        newName.trim() == session.deviceName.trim() ||
        !mounted) {
      return;
    }

    try {
      final res = await AuthService.renameDeviceSession(
        session.deviceId,
        newName.trim(),
      );
      if (!mounted) return;
      if (res['success'] == true) {
        _showSuccessToast(l10n.translate('devices_rename_success'));
        await _loadSessions();
      } else {
        GlassToastService().showError(
          context,
          l10n.translate('devices_rename_error'),
        );
      }
    } catch (e) {
      if (!mounted) return;
      GlassToastService().showError(context, e.toString());
    }
  }

  Future<void> _showSessionContextMenu(
    DeviceSession session,
    Offset anchorPosition,
  ) async {
    final l10n = context.l10n;
    final hasIp = session.ipAddress != null && session.ipAddress!.trim().isNotEmpty;
    final osText = session.osVersion.isNotEmpty
        ? '${session.os} ${session.osVersion}'
        : session.os;
    final appName = session.clientAppName?.trim() ?? '';
    final subtitle = appName.isNotEmpty && appName != osText
        ? '$appName • $osText'
        : osText;

    HapticUtils.selection();
    final choice = await showTheavContextMenu<String>(
      context: context,
      anchorPosition: anchorPosition,
      headerTitle: session.deviceName,
      headerSubtitle: subtitle,
      items: [
        TheavContextMenuItem(
          value: 'rename',
          label: l10n.translate('devices_rename_title'),
          icon: const iconoir.EditPencil(width: 18, height: 18),
        ),
        if (hasIp)
          TheavContextMenuItem(
            value: 'copy_ip',
            label: l10n.trOr('devices_copy_ip', 'Скопировать IP'),
            icon: const iconoir.Copy(width: 18, height: 18),
          ),
        if (!session.isCurrent)
          TheavContextMenuItem(
            value: 'terminate',
            label: l10n.translate('devices_terminate'),
            icon: const iconoir.LogOut(width: 18, height: 18),
            isDestructive: true,
            dividerBefore: true,
          ),
      ],
    );

    if (choice == null || !mounted) return;
    if (choice == 'rename') {
      await _handleRename(session);
    } else if (choice == 'copy_ip' && hasIp) {
      await _copyIpAddress(session.ipAddress!);
    } else if (choice == 'terminate') {
      await _handleLogout(session.id, session.deviceId);
    }
  }

  void _showTTLDialog() {
    final l10n = context.l10n;
    HapticUtils.selection();

    final options = [
      {'days': 7, 'label': l10n.translate('devices_ttl_1_week')},
      {'days': 30, 'label': l10n.translate('devices_ttl_1_month')},
      {'days': 90, 'label': l10n.translate('devices_ttl_3_months')},
      {'days': 180, 'label': l10n.translate('devices_ttl_6_months')},
      {'days': 365, 'label': l10n.translate('devices_ttl_1_year')},
    ];

    showTheavModalSheet<void>(
      context: context,
      title: l10n.translate('devices_auto_terminate_title'),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
      builder: (ctx) {
        return TheavInsetGroup(
          margin: EdgeInsets.zero,
          dividerIndent: 16,
          children: [
            for (final opt in options)
              TheavListRow(
                title: opt['label'] as String,
                trailing: TheavCheckCircle(
                  selected: _sessionsTTLDays == (opt['days'] as int),
                  size: 22,
                ),
                onTap: () async {
                  final days = opt['days'] as int;
                  Navigator.pop(ctx);
                  final prevDays = _sessionsTTLDays;
                  setState(() => _sessionsTTLDays = days);
                  final success = await AuthService.setSessionsTTL(days);
                  if (!mounted) return;
                  if (success) {
                    _showSuccessToast(l10n.translate('settings_saved'));
                  } else {
                    setState(() => _sessionsTTLDays = prevDays);
                    GlassToastService().showError(
                      context,
                      l10n.translate('common_error'),
                    );
                  }
                },
              ),
          ],
        );
      },
    );
  }

  String _formatTTLString(int days) {
    final l10n = context.l10n;
    switch (days) {
      case 7:
        return l10n.translate('devices_ttl_1_week');
      case 30:
        return l10n.translate('devices_ttl_1_month');
      case 90:
        return l10n.translate('devices_ttl_3_months');
      case 180:
        return l10n.translate('devices_ttl_6_months');
      case 365:
        return l10n.translate('devices_ttl_1_year');
      default:
        return '$days ${l10n.translate('devices_ttl_days')}';
    }
  }

  String _formatLastActive(DateTime lastActive) {
    final local = lastActive.toLocal();
    final now = DateTimeUtils.nowProvider();
    final difference = now.difference(local);
    final l10n = context.l10n;

    if (difference.isNegative || difference.inMinutes < 1) {
      return l10n.translate('devices_just_now');
    } else if (difference.inMinutes < 60) {
      return '${difference.inMinutes} ${l10n.translate('devices_minutes_ago')}';
    } else if (difference.inHours < 24) {
      return '${difference.inHours} ${l10n.translate('devices_hours_ago')}';
    } else if (difference.inDays < 7) {
      return '${difference.inDays} ${l10n.translate('devices_days_ago')}';
    } else {
      return '${local.day.toString().padLeft(2, '0')}.${local.month.toString().padLeft(2, '0')}.${local.year}';
    }
  }

  String _formatFullDateTime(DateTime dateTime) {
    final local = dateTime.toLocal();
    final dd = local.day.toString().padLeft(2, '0');
    final mm = local.month.toString().padLeft(2, '0');
    final hh = local.hour.toString().padLeft(2, '0');
    final min = local.minute.toString().padLeft(2, '0');
    return '$dd.$mm.${local.year}, $hh:$min';
  }

  Future<void> _showLinkDeviceSheet() async {
    final l10n = context.l10n;
    final result = await showTheavModalSheet<String>(
      context: context,
      title: l10n.translate('devices_link_desktop_title'),
      maxHeightFactor: 0.88,
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
      builder: (_) => const _LinkDeviceBottomSheet(),
    );
    if (!mounted || result == null) return;
    if (result != 'linked_handled') {
      _showSuccessToast(
        result == 'awaiting_2fa'
            ? l10n.translate('devices_link_awaiting_2fa')
            : l10n.translate('devices_link_success'),
      );
    }
    await _loadSessions();
  }

  Widget _buildDeviceIcon(DeviceType type, Color color, {double size = 22}) {
    switch (type) {
      case DeviceType.android:
      case DeviceType.ios:
        return iconoir.SmartphoneDevice(width: size, height: size, color: color);
      case DeviceType.web:
        return iconoir.Globe(width: size, height: size, color: color);
      case DeviceType.windows:
      case DeviceType.macos:
      case DeviceType.linux:
        return iconoir.Laptop(width: size, height: size, color: color);
      case DeviceType.unknown:
        return iconoir.HelpCircle(width: size, height: size, color: color);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final headerFg = SettingsFloatingHeader.foregroundColorOf(context);
    final topClearance = SettingsFloatingHeader.topClearanceOf(context) + 4;

    return SettingsFloatingScaffold(
      title: l10n.translate('devices_title'),
      actions: [
        SettingsHeaderAction(
          icon: iconoir.Refresh(width: 22, height: 22, color: headerFg),
          onTap: () => _loadData(showSkeleton: false),
          tooltip: l10n.translate('devices_refresh'),
        ),
      ],
      body: _buildBody(l10n, topClearance),
    );
  }

  Widget _buildBody(AppLocalizations l10n, double topClearance) {
    final palette = context.theav;

    if (_error != null) {
      return Center(
        child: Padding(
          padding: EdgeInsets.only(top: topClearance, left: 28, right: 28),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              iconoir.HelpCircle(
                width: 52,
                height: 52,
                color: palette.subtext.withValues(alpha: 0.6),
              ),
              const SizedBox(height: 14),
              Text(
                l10n.translate('devices_error').replaceAll('{error}', _error!),
                style: TextStyle(
                  color: palette.error,
                  fontSize: 14,
                  height: 1.35,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 18),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 220),
                child: PrivacyActionButton(
                  label: l10n.translate('devices_retry'),
                  tonal: true,
                  onPressed: _loadData,
                ),
              ),
            ],
          ),
        ),
      );
    }

    final currentSession = _sessions.where((s) => s.isCurrent).firstOrNull;
    final otherSessions = _sessions.where((s) => !s.isCurrent).toList();
    final bool loadingInitial = _isLoading && _sessions.isEmpty;

    return RefreshIndicator(
      edgeOffset: topClearance,
      color: palette.primary,
      onRefresh: () => _loadData(showSkeleton: false),
      child: SkeletonScope(
        active: loadingInitial,
        child: ListView(
          physics: AlwaysScrollableScrollPhysics(
            parent: TheavScrollBehavior.settingsPhysicsOf(context),
          ),
          padding: EdgeInsets.only(
            top: topClearance,
            bottom: MediaQuery.paddingOf(context).bottom + 32,
          ),
          children: [
            // 1. Current Device Group (independent section skeleton)
            TheavSkeleton(
              loading: loadingInitial,
              showDelay: Duration.zero,
              skeleton: const TheavSettingsGroupSkeleton(
                itemCount: 1,
                headerWidth: 112,
                showSubtitle: true,
                showTrailingValue: false,
              ),
              child: currentSession != null
                  ? TheavInsetGroup(
                      header: l10n.translate('devices_this_device'),
                      children: [
                        _buildSessionTile(
                          session: currentSession,
                          isCurrent: true,
                          onRename: () => _handleRename(currentSession),
                          onLogout: null,
                        ),
                      ],
                    )
                  : const SizedBox.shrink(),
            ),

            // 2. Link Device & Auto-Terminate TTL Group (static controls interactive immediately)
            TheavInsetGroup(
              header: l10n.translate('devices_link_section'),
              children: [
                TheavListRow(
                  leading: const PrivacyIconBadge(
                    icon: iconoir.QrCode(),
                    tone: PrivacyTone.sky,
                  ),
                  title: l10n.translate('devices_link_desktop_title'),
                  subtitle: l10n.translate('devices_link_desktop_subtitle'),
                  showChevron: true,
                  onTap: _showLinkDeviceSheet,
                ),
                TheavListRow(
                  leading: const PrivacyIconBadge(
                    icon: iconoir.Timer(),
                    tone: PrivacyTone.lilac,
                  ),
                  title: l10n.translate('devices_auto_terminate_title'),
                  valueText:
                      loadingInitial ? null : _formatTTLString(_sessionsTTLDays),
                  trailing: loadingInitial
                      ? const TheavInlineValueSkeleton(
                          loading: true,
                          width: 68,
                          child: SizedBox.shrink(),
                        )
                      : null,
                  showChevron: true,
                  onTap: _showTTLDialog,
                ),
              ],
            ),

            // 3. Other Sessions Group (independent section skeleton)
            TheavSkeleton(
              loading: loadingInitial,
              showDelay: Duration.zero,
              skeleton: const TheavSettingsGroupSkeleton(
                itemCount: 3,
                headerWidth: 132,
                showSubtitle: true,
                showTrailingValue: false,
              ),
              child: otherSessions.isNotEmpty
                  ? TheavInsetGroup(
                      header: l10n.translate('devices_other_sessions'),
                      footer: l10n.translate('devices_info_description'),
                      children: [
                        TheavListRow(
                          leading: const PrivacyIconBadge(
                            icon: iconoir.LogOut(),
                            isDestructive: true,
                          ),
                          title: l10n.translate('devices_terminate_all_short'),
                          isDestructive: true,
                          onTap: _handleTerminateOthers,
                        ),
                        ...otherSessions.map(
                          (session) => _buildSessionTile(
                            session: session,
                            isCurrent: false,
                            onRename: () => _handleRename(session),
                            onLogout: () =>
                                _handleLogout(session.id, session.deviceId),
                          ),
                        ),
                      ],
                    )
                  : Padding(
                      padding: const EdgeInsets.fromLTRB(32, 8, 32, 0),
                      child: Text(
                        l10n.translate('devices_info_description'),
                        style: TextStyle(
                          color: palette.subtext,
                          fontSize: 12.5,
                          height: 1.38,
                        ),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showSessionDetailsSheet(DeviceSession session) async {
    final l10n = context.l10n;
    final palette = context.theav;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final mintPalette = PrivacyPastelPalette.resolve(context, PrivacyTone.mint);
    final accentPalette = PrivacyPastelPalette.resolve(
      context,
      session.isCurrent ? PrivacyTone.mint : PrivacyTone.primary,
    );

    final osText = session.osVersion.isNotEmpty
        ? '${session.os} ${session.osVersion}'
        : session.os;
    final rawAppName = session.clientAppName?.trim() ?? '';
    final appBase = rawAppName.isNotEmpty ? rawAppName : osText;
    final appDisplay =
        session.appVersion != null && session.appVersion!.trim().isNotEmpty
            ? '$appBase v${session.appVersion!.trim()}'
            : appBase;
    final hasLocation =
        session.location != null && session.location!.trim().isNotEmpty;
    final hasIp =
        session.ipAddress != null && session.ipAddress!.trim().isNotEmpty;
    final isOnlineNow = session.isCurrent || session.isOnline;
    final statusLabel = isOnlineNow
        ? l10n.translate('devices_active_now')
        : _formatLastActive(session.lastActive);

    await showTheavModalSheet<void>(
      context: context,
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 22),
      builder: (sheetCtx) => SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Clean device identity header (full unconstrained name)
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 4, 8, 16),
              child: Column(
                children: [
                  Container(
                    width: 52,
                    height: 52,
                    decoration: BoxDecoration(
                      color: accentPalette.surface,
                      shape: BoxShape.circle,
                    ),
                    alignment: Alignment.center,
                    child: _buildDeviceIcon(
                      session.deviceType,
                      accentPalette.foreground,
                      size: 26,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    session.deviceName,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: palette.onSurface,
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      height: 1.25,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    statusLabel,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: isOnlineNow
                          ? mintPalette.foreground
                          : palette.subtext,
                      fontSize: 13.5,
                      fontWeight:
                          isOnlineNow ? FontWeight.w600 : FontWeight.w400,
                    ),
                  ),
                  if (!session.isOfficialClient) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: palette.onSurface.withValues(
                              alpha: isDark ? 0.12 : 0.08,
                            ),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            l10n.translate('devices_custom_client_badge'),
                            style: TextStyle(
                              color: palette.subtext,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        if (session.apiId != null && session.apiId! > 0)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: palette.onSurface.withValues(
                                alpha: isDark ? 0.08 : 0.05,
                              ),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              'api_id: ${session.apiId}',
                              style: TextStyle(
                                color: palette.subtext,
                                fontSize: 11.5,
                                fontFamily: 'monospace',
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),

            // Structured session metadata rows
            TheavInsetGroup(
              margin: EdgeInsets.zero,
              dividerIndent: 16,
              children: [
                _SessionDetailRow(
                  label: l10n.translate('devices_client_app_label'),
                  value: appDisplay,
                ),
                if (osText.isNotEmpty)
                  _SessionDetailRow(
                    label: l10n.trOr('devices_system', 'Система'),
                    value: osText,
                  ),
                if (hasLocation)
                  _SessionDetailRow(
                    label: l10n.trOr('devices_location', 'Местоположение'),
                    value: session.location!.trim(),
                  ),
                if (hasIp)
                  _SessionDetailRow(
                    label: l10n.trOr('devices_ip_address', 'IP-адрес'),
                    value: session.ipAddress!.trim(),
                    monospaceValue: true,
                    trailing: iconoir.Copy(
                      width: 16,
                      height: 16,
                      color: palette.subtext.withValues(alpha: 0.78),
                    ),
                    onTap: () => _copyIpAddress(session.ipAddress!),
                  ),
                _SessionDetailRow(
                  label: l10n.trOr('devices_last_active', 'Последняя активность'),
                  value: statusLabel,
                  valueColor: session.isCurrent ? mintPalette.foreground : null,
                ),
                if (session.createdAt != null)
                  _SessionDetailRow(
                    label: l10n.trOr('devices_first_login', 'Первый вход'),
                    value: _formatFullDateTime(session.createdAt!),
                  ),
              ],
            ),

            const SizedBox(height: 16),

            // Primary actions
            PrivacyActionButton(
              label: l10n.translate('devices_rename_title'),
              tonal: true,
              onPressed: () {
                Navigator.of(sheetCtx).pop();
                _handleRename(session);
              },
            ),
            if (!session.isCurrent) ...[
              const SizedBox(height: 10),
              PrivacyActionButton(
                label: l10n.translate('devices_terminate'),
                isDestructive: true,
                onPressed: () {
                  Navigator.of(sheetCtx).pop();
                  _handleLogout(session.id, session.deviceId);
                },
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildSessionTile({
    required DeviceSession session,
    required bool isCurrent,
    required VoidCallback onRename,
    required VoidCallback? onLogout,
  }) {
    return DeviceSessionTile(
      session: session,
      isCurrent: isCurrent,
      lastActiveLabel: _formatLastActive(session.lastActive),
      iconBuilder: (type, color) => _buildDeviceIcon(type, color),
      onTap: () => _showSessionDetailsSheet(session),
      onRename: onRename,
      onLogout: onLogout,
      onLongPressStart: (details) =>
          _showSessionContextMenu(session, details.globalPosition),
      onSecondaryTapUp: (details) =>
          _showSessionContextMenu(session, details.globalPosition),
    );
  }
}

/// Renders an active device session row with full-width device name legibility
/// (no competing trailing action buttons or title-row pills), subtle chevron,
/// and clean 3-line hierarchy.
class DeviceSessionTile extends StatelessWidget {
  final DeviceSession session;
  final bool isCurrent;
  final String lastActiveLabel;
  final Widget Function(DeviceType type, Color color)? iconBuilder;
  final VoidCallback? onTap;
  final VoidCallback onRename;
  final VoidCallback? onLogout;
  final GestureLongPressStartCallback? onLongPressStart;
  final GestureTapUpCallback? onSecondaryTapUp;

  const DeviceSessionTile({
    super.key,
    required this.session,
    required this.isCurrent,
    required this.lastActiveLabel,
    this.iconBuilder,
    this.onTap,
    required this.onRename,
    required this.onLogout,
    this.onLongPressStart,
    this.onSecondaryTapUp,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.theav;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final mintColor =
        PrivacyPastelPalette.resolve(context, PrivacyTone.mint).foreground;

    final osText = session.osVersion.isNotEmpty
        ? '${session.os} ${session.osVersion}'
        : session.os;
    final appName = session.clientAppName?.trim() ?? '';
    final appAndOsText =
        appName.isNotEmpty && appName != osText ? '$appName • $osText' : osText;

    final location = session.location?.trim() ?? '';
    final otherMetaText = location.isNotEmpty
        ? '$location • $lastActiveLabel'
        : lastActiveLabel;

    final iconColor =
        isCurrent ? palette.primary : palette.onSurface.withValues(alpha: 0.72);

    Widget rowContent = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          SizedBox(
            width: 26,
            child: Center(
              child: iconBuilder != null
                  ? iconBuilder!(session.deviceType, iconColor)
                  : iconoir.Laptop(width: 22, height: 22, color: iconColor),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Line 1: Full-width device name (up to 2 lines, zero competing pills)
                Text(
                  session.deviceName,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: palette.onSurface,
                    fontSize: 15.5,
                    fontWeight: FontWeight.w600,
                    height: 1.25,
                  ),
                ),

                // Line 2: Client app & OS (+ subtle badge only for third-party clients)
                if (appAndOsText.isNotEmpty || !session.isOfficialClient) ...[
                  const SizedBox(height: 3),
                  if (session.isOfficialClient)
                    Text(
                      appAndOsText,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: palette.onSurface.withValues(alpha: 0.76),
                        fontSize: 13.5,
                        height: 1.3,
                      ),
                    )
                  else
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (appAndOsText.isNotEmpty)
                          Text(
                            appAndOsText,
                            style: TextStyle(
                              color: palette.onSurface.withValues(alpha: 0.76),
                              fontSize: 13.5,
                              height: 1.3,
                            ),
                          ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 1.5,
                          ),
                          decoration: BoxDecoration(
                            color: palette.onSurface.withValues(
                              alpha: isDark ? 0.12 : 0.08,
                            ),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            l10n.translate('devices_custom_client_badge'),
                            style: TextStyle(
                              color: palette.subtext,
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              height: 1.2,
                            ),
                          ),
                        ),
                      ],
                    ),
                ],

                // Line 3: Status or location + last active (clean typography, no mini-icons/IP)
                const SizedBox(height: 2),
                if (isCurrent || session.isOnline)
                  Wrap(
                    spacing: 4,
                    runSpacing: 2,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        l10n.translate('devices_active_now'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: mintColor,
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                          height: 1.3,
                        ),
                      ),
                      if (location.isNotEmpty)
                        Text(
                          '• $location',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: palette.subtext,
                            fontSize: 13,
                            height: 1.3,
                          ),
                        ),
                    ],
                  )
                else
                  Text(
                    otherMetaText,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: palette.subtext,
                      fontSize: 13,
                      height: 1.3,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          iconoir.NavArrowRight(
            width: 18,
            height: 18,
            color: palette.subtext.withValues(alpha: 0.65),
          ),
        ],
      ),
    );

    Widget interactive = InkWell(
      onTap: onTap != null
          ? () {
              HapticUtils.tap();
              onTap!();
            }
          : null,
      onLongPress: onLongPressStart == null ? onRename : null,
      splashColor: palette.primary.withValues(alpha: 0.08),
      highlightColor: palette.onSurface.withValues(alpha: 0.04),
      child: rowContent,
    );

    if (onLongPressStart != null || onSecondaryTapUp != null) {
      interactive = GestureDetector(
        behavior: HitTestBehavior.translucent,
        onLongPressStart: onLongPressStart,
        onSecondaryTapUp: onSecondaryTapUp,
        child: interactive,
      );
    }

    return interactive;
  }
}

class _SessionDetailRow extends StatelessWidget {
  final String label;
  final String value;
  final Color? valueColor;
  final bool monospaceValue;
  final Widget? trailing;
  final VoidCallback? onTap;

  const _SessionDetailRow({
    required this.label,
    required this.value,
    this.valueColor,
    this.monospaceValue = false,
    this.trailing,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.theav;
    final row = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    color: palette.subtext,
                    fontSize: 12.5,
                    height: 1.25,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  value,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: valueColor ?? palette.onSurface,
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                    fontFamily: monospaceValue ? 'monospace' : null,
                    height: 1.3,
                  ),
                ),
              ],
            ),
          ),
          if (trailing != null) ...[
            const SizedBox(width: 12),
            trailing!,
          ],
        ],
      ),
    );

    if (onTap == null) return row;
    return InkWell(
      onTap: onTap,
      splashColor: palette.primary.withValues(alpha: 0.08),
      highlightColor: palette.onSurface.withValues(alpha: 0.04),
      child: row,
    );
  }
}

class _RenameDeviceSheetBody extends StatefulWidget {
  final String initialName;

  const _RenameDeviceSheetBody({required this.initialName});

  @override
  State<_RenameDeviceSheetBody> createState() => _RenameDeviceSheetBodyState();
}

class _RenameDeviceSheetBodyState extends State<_RenameDeviceSheetBody> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialName);
    _controller.selection = TextSelection(
      baseOffset: 0,
      extentOffset: widget.initialName.length,
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  bool get _canSubmit {
    final trimmed = _controller.text.trim();
    return trimmed.isNotEmpty && trimmed != widget.initialName.trim();
  }

  void _submit() {
    final trimmed = _controller.text.trim();
    if (trimmed.isEmpty) return;
    Navigator.of(context).pop(trimmed);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TheavInsetGroup(
          margin: EdgeInsets.zero,
          children: [
            TheavInlineTextField(
              controller: _controller,
              autofocus: true,
              maxLength: 100,
              showCounter: true,
              label: l10n.translate('devices_rename_label'),
              placeholder: widget.initialName,
              textInputAction: TextInputAction.done,
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) {
                if (_canSubmit) _submit();
              },
            ),
          ],
        ),
        const SizedBox(height: 16),
        PrivacyActionButton(
          label: l10n.translate('devices_rename_save'),
          onPressed: _canSubmit ? _submit : null,
        ),
      ],
    );
  }
}

enum _LinkDeviceTab { scan, code, myQr }

class _LinkDeviceBottomSheet extends StatefulWidget {
  const _LinkDeviceBottomSheet();

  @override
  State<_LinkDeviceBottomSheet> createState() => _LinkDeviceBottomSheetState();
}

class _LinkDeviceBottomSheetState extends State<_LinkDeviceBottomSheet> {
  late _LinkDeviceTab _tab;
  bool _qrLoading = false;
  bool _qrExpired = false;
  bool _grantPollingInFlight = false;
  String? _qrError;
  String? _token;
  String? _secret;
  String? _shortCode;
  String? _qrUrl;
  async.Timer? _pollTimer;

  final _codeCtrl = TextEditingController();
  bool _processingQr = false;
  String? _codeError;
  bool _copiedFeedback = false;

  bool get _isMobile => TheavQrScannerView.isMobilePlatform;

  @override
  void initState() {
    super.initState();
    _tab = _isMobile ? _LinkDeviceTab.scan : _LinkDeviceTab.myQr;
    if (_tab == _LinkDeviceTab.myQr) {
      _createGrantSession();
    }
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _codeCtrl.dispose();
    super.dispose();
  }

  void _selectTab(_LinkDeviceTab next) {
    if (_tab == next) return;
    HapticUtils.selection();
    setState(() {
      _tab = next;
      _codeError = null;
    });
    if (next == _LinkDeviceTab.myQr) {
      if (_token == null || _qrExpired || _qrError != null) {
        _createGrantSession();
      } else if (_pollTimer == null || !_pollTimer!.isActive) {
        _pollTimer = async.Timer.periodic(
          const Duration(seconds: 2),
          (_) => _pollGrantStatus(),
        );
      }
    } else {
      _pollTimer?.cancel();
      _pollTimer = null;
    }
  }

  Future<void> _createGrantSession() async {
    _pollTimer?.cancel();
    if (!mounted) return;
    setState(() {
      _qrLoading = true;
      _qrExpired = false;
      _qrError = null;
      _token = null;
      _secret = null;
      _shortCode = null;
      _qrUrl = null;
    });

    final created = await AuthService.createQrGrantSession();
    if (!mounted) return;

    if (created['success'] != true || created['token'] == null) {
      setState(() {
        _qrLoading = false;
        _qrError = created['message']?.toString().isNotEmpty == true
            ? created['message'].toString()
            : context.l10n.translate('common_error');
      });
      return;
    }

    setState(() {
      _qrLoading = false;
      _token = created['token']?.toString();
      _secret = created['qr_secret']?.toString();
      _shortCode = created['short_code']?.toString();
      _qrUrl = created['qr_url']?.toString();
    });

    _pollTimer = async.Timer.periodic(
      const Duration(seconds: 2),
      (_) => _pollGrantStatus(),
    );
  }

  Future<void> _pollGrantStatus() async {
    final tok = _token;
    final sec = _secret;
    if (!mounted || tok == null || sec == null) {
      _pollTimer?.cancel();
      return;
    }
    if (_grantPollingInFlight) return;
    _grantPollingInFlight = true;
    late final Map<String, dynamic> res;
    try {
      res = await AuthService.pollQrLoginStatus(token: tok, qrSecret: sec);
    } finally {
      _grantPollingInFlight = false;
    }
    if (!mounted) return;
    final status = res['status']?.toString() ?? '';
    if (status == 'expired') {
      _pollTimer?.cancel();
      setState(() => _qrExpired = true);
    } else if (status == 'claimed') {
      _pollTimer?.cancel();
      Navigator.pop(context, 'linked');
    }
  }

  Future<void> _handleConfirmInput(
    String rawInput, {
    required bool fromScanner,
  }) async {
    final raw = rawInput.trim();
    if (raw.isEmpty || _processingQr) return;

    final lower = raw.toLowerCase();
    if (lower.startsWith('theaver://') &&
        !lower.contains('qr-login') &&
        !lower.contains('qrlogin')) {
      final msg = context.l10n.trOr(
        'qr_error_not_login_code',
        'Этот QR-код не предназначен для входа в аккаунт.',
      );
      if (fromScanner) {
        GlassToastService().showError(context, msg);
      } else {
        setState(() => _codeError = msg);
      }
      return;
    }

    setState(() {
      _processingQr = true;
      _codeError = null;
    });

    final outcome = await confirmQrLoginWithPreview(
      context,
      rawInput: raw,
      showToastOnResult: true,
    );
    if (!mounted) return;

    setState(() => _processingQr = false);

    if (outcome.confirmed) {
      _pollTimer?.cancel();
      Navigator.pop(context, 'linked_handled');
      return;
    }

    if (!outcome.cancelled && !fromScanner && outcome.errorMessage != null) {
      setState(() => _codeError = outcome.errorMessage);
    }
  }

  void _copyShortCode() {
    final code = _shortCode;
    if (code == null || code.isEmpty) return;
    HapticUtils.selection();
    Clipboard.setData(ClipboardData(text: code));
    setState(() => _copiedFeedback = true);
    Future.delayed(const Duration(seconds: 2), () {
      if (mounted) setState(() => _copiedFeedback = false);
    });
  }

  Future<void> _pasteCode() async {
    HapticUtils.selection();
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (!mounted || data?.text == null) return;
    setState(() {
      _codeCtrl.text = data!.text!.trim();
      _codeError = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.theav;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final mintColor =
        PrivacyPastelPalette.resolve(context, PrivacyTone.mint).foreground;

    final options = _isMobile
        ? [
            TheavSegmentOption<_LinkDeviceTab>(
              value: _LinkDeviceTab.scan,
              label: l10n.trOr('devices_link_tab_scan', 'Сканировать'),
            ),
            TheavSegmentOption<_LinkDeviceTab>(
              value: _LinkDeviceTab.code,
              label: l10n.translate('devices_link_tab_code'),
            ),
            TheavSegmentOption<_LinkDeviceTab>(
              value: _LinkDeviceTab.myQr,
              label: l10n.trOr('devices_link_tab_my_qr', 'Мой QR'),
            ),
          ]
        : [
            TheavSegmentOption<_LinkDeviceTab>(
              value: _LinkDeviceTab.myQr,
              label: l10n.translate('devices_link_tab_qr'),
            ),
            TheavSegmentOption<_LinkDeviceTab>(
              value: _LinkDeviceTab.code,
              label: l10n.trOr('devices_link_tab_confirm', 'Подтвердить'),
            ),
          ];

    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TheavSegmentedControl<_LinkDeviceTab>(
            key: const ValueKey('devices_link_tab_control'),
            expand: true,
            selected: _tab,
            options: options,
            onChanged: _selectTab,
          ),
          const SizedBox(height: 18),
          if (_tab == _LinkDeviceTab.scan)
            TheavQrScannerView(
              key: const ValueKey('devices_link_qr_scanner'),
              height: 276,
              isPaused: _processingQr,
              hintText: l10n.trOr(
                'devices_link_scan_hint',
                'Наведите камеру на QR-код на экране входа нового устройства или в Developer Console.',
              ),
              onScanned: (value) =>
                  _handleConfirmInput(value, fromScanner: true),
            )
          else if (_tab == _LinkDeviceTab.myQr)
            _buildMyGrantQrSection(l10n, palette, isDark, mintColor)
          else
            _buildConfirmCodeSection(l10n, palette),
        ],
      ),
    );
  }

  Widget _buildMyGrantQrSection(
    AppLocalizations l10n,
    TheavPalette palette,
    bool isDark,
    Color mintColor,
  ) {
    if (_qrLoading) {
      return const TheavSkeleton(
        loading: true,
        showDelay: Duration.zero,
        skeleton: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Center(
              child: SkeletonBox(
                width: 216,
                height: 216,
                borderRadius: 18,
              ),
            ),
            SizedBox(height: 18),
            Center(
              child: SkeletonPill(width: 156, height: 22),
            ),
            SizedBox(height: 12),
            Center(
              child: SkeletonBox(
                width: 210,
                height: 12,
                borderRadius: 6,
              ),
            ),
          ],
        ),
        child: SizedBox.shrink(),
      );
    }
    if (_qrError != null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 20),
        child: Column(
          children: [
            Text(
              _qrError!,
              style: TextStyle(color: palette.error, fontSize: 14),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 14),
            PrivacyActionButton(
              label: l10n.translate('devices_retry'),
              tonal: true,
              onPressed: _createGrantSession,
            ),
          ],
        ),
      );
    }
    if (_qrExpired) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 20),
        child: Column(
          children: [
            Text(
              l10n.translate('auth_qr_expired'),
              style: TextStyle(color: palette.subtext, fontSize: 14),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 14),
            PrivacyActionButton(
              label: l10n.translate('auth_qr_refresh'),
              onPressed: _createGrantSession,
            ),
          ],
        ),
      );
    }
    if (_qrUrl == null) {
      return const SizedBox.shrink();
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(20),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.08),
                  blurRadius: 12,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: SizedBox(
              width: 188,
              height: 188,
              child: PrettyQrView.data(
                data: _qrUrl!,
                errorCorrectLevel: QrErrorCorrectLevel.M,
                decoration: const PrettyQrDecoration(
                  shape: PrettyQrSmoothSymbol(
                    color: Color(0xFF1C1C1E),
                  ),
                ),
              ),
            ),
          ),
        ),
        if (_shortCode != null && _shortCode!.isNotEmpty) ...[
          const SizedBox(height: 14),
          Center(
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: _copyShortCode,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: palette.onSurface.withValues(
                    alpha: isDark ? 0.09 : 0.06,
                  ),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '${l10n.translate('auth_qr_code_label')}: $_shortCode',
                      style: TextStyle(
                        color: palette.onSurface,
                        fontFamily: 'monospace',
                        fontSize: 15.5,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.4,
                      ),
                    ),
                    const SizedBox(width: 8),
                    _copiedFeedback
                        ? iconoir.Check(
                            width: 16,
                            height: 16,
                            color: mintColor,
                          )
                        : iconoir.Copy(
                            width: 16,
                            height: 16,
                            color: palette.subtext,
                          ),
                  ],
                ),
              ),
            ),
          ),
          if (_copiedFeedback) ...[
            const SizedBox(height: 6),
            Center(
              child: Text(
                l10n.translate('auth_qr_code_copied'),
                style: TextStyle(
                  color: mintColor,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ],
        ],
        const SizedBox(height: 10),
        Text(
          l10n.translate('devices_link_qr_hint'),
          style: TextStyle(
            color: palette.subtext,
            fontSize: 13,
            height: 1.35,
          ),
          textAlign: TextAlign.center,
        ),
      ],
    );
  }

  Widget _buildConfirmCodeSection(
    AppLocalizations l10n,
    TheavPalette palette,
  ) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!_isMobile) ...[
          TheavQrScannerView(
            key: const ValueKey('devices_desktop_qr_scanner'),
            height: 210,
            isPaused: _processingQr,
            onScanned: (value) =>
                _handleConfirmInput(value, fromScanner: true),
          ),
          const SizedBox(height: 16),
        ],
        Text(
          l10n.translate('devices_link_desktop_hint'),
          style: TextStyle(
            color: palette.subtext,
            fontSize: 13.5,
            height: 1.35,
          ),
        ),
        const SizedBox(height: 12),
        TheavInsetGroup(
          margin: EdgeInsets.zero,
          children: [
            TheavInlineTextField(
              controller: _codeCtrl,
              autofocus: _isMobile,
              label: l10n.translate('devices_link_code_label'),
              placeholder: 'ABCD-1234',
              textInputAction: TextInputAction.done,
              onChanged: (_) => setState(() => _codeError = null),
              onSubmitted: (_) => _handleConfirmInput(
                _codeCtrl.text,
                fromScanner: false,
              ),
              suffix: InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: _pasteCode,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 4,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      iconoir.PasteClipboard(
                        width: 17,
                        height: 17,
                        color: palette.primary,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        l10n.trOr('devices_paste_code', 'Вставить'),
                        style: TextStyle(
                          color: palette.primary,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
        if (_codeError != null) ...[
          const SizedBox(height: 10),
          Text(
            _codeError!,
            style: TextStyle(
              color: palette.error,
              fontSize: 13,
              height: 1.3,
            ),
          ),
        ],
        const SizedBox(height: 16),
        PrivacyActionButton(
          label: l10n.translate('devices_link_confirm'),
          isLoading: _processingQr,
          onPressed: _codeCtrl.text.trim().isEmpty || _processingQr
              ? null
              : () => _handleConfirmInput(_codeCtrl.text, fromScanner: false),
        ),
      ],
    );
  }
}
