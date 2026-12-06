import 'dart:async' as async;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:dio/dio.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:iconoir_flutter/regular/laptop.dart';
import 'package:iconoir_flutter/regular/smartphone_device.dart';
import 'package:iconoir_flutter/regular/globe.dart';
import 'package:iconoir_flutter/regular/help_circle.dart';
import 'package:iconoir_flutter/regular/log_out.dart';
import 'package:iconoir_flutter/regular/edit_pencil.dart';
import 'package:iconoir_flutter/regular/map_pin.dart';
import 'package:iconoir_flutter/regular/clock.dart';
import 'package:iconoir_flutter/regular/timer.dart';
import 'package:iconoir_flutter/regular/refresh.dart';
import 'package:iconoir_flutter/regular/check.dart';
import 'package:iconoir_flutter/regular/qr_code.dart' as iconoir_qr;

import '../../l10n/app_localizations.dart';
import '../../services/account_manager.dart';
import '../../services/auth_service.dart';
import '../../services/deep_link_service.dart';
import '../../services/glass_toast_service.dart';
import '../../config/app_config.dart';
import '../../widgets/design_system/theav_design_system.dart';
import '../../widgets/privacy/privacy_visual_tokens.dart';
import '../../widgets/settings/settings_floating_header.dart';
import '../../utils/swipe_back_route.dart';
import '../auth/login_screen.dart';

/// Screen displaying all active device sessions for the current account.
/// Allows users to view, rename, and terminate sessions on other devices,
/// and configure automatic session termination TTL.
class DevicesScreen extends StatefulWidget {
  const DevicesScreen({Key? key}) : super(key: key);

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
    _loadData();
  }

  Future<void> _loadData() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });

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
          final deviceTypeStr = serverSession['device_type']?.toString() ?? 'unknown';
          final deviceType = _parseDeviceType(deviceTypeStr);

          DateTime lastActive;
          try {
            lastActive = DateTime.parse(serverSession['last_active']?.toString() ?? '');
          } catch (_) {
            lastActive = DateTime.now();
          }

          final deviceName = serverSession['device_name']?.toString() ?? 'Unknown Device';
          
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
          if (city != null && city.isNotEmpty && country != null && country.isNotEmpty) {
            loc = '$city, $country';
          } else if (city != null && city.isNotEmpty) {
            loc = city;
          } else if (country != null && country.isNotEmpty) {
            loc = country;
          }

          final isCurrentDevice = (serverSession['is_current'] == true) || (deviceId == currentDeviceId);

          sessions.add(DeviceSession(
            id: sessionId,
            deviceId: deviceId,
            userId: serverSession['user_id']?.toString() ?? '',
            deviceName: deviceName,
            deviceType: deviceType,
            os: os,
            osVersion: osVersion,
            lastActive: lastActive,
            isCurrent: isCurrentDevice,
            location: loc,
            ipAddress: ip,
            city: city,
            country: country,
            countryCode: serverSession['country_code']?.toString(),
            appVersion: serverSession['app_version']?.toString(),
            apiId: (serverSession['api_id'] as num?)?.toInt(),
            clientAppName: serverSession['client_app_name']?.toString(),
            isOfficialClient: serverSession['is_official_client'] != false,
          ));
        }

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
      if (match != null) result['osVersion'] = match.group(1)?.replaceAll('_', '.') ?? '';
    } else if (userAgent.contains('Windows')) {
      result['os'] = 'Windows';
      if (userAgent.contains('Windows NT 10.0')) result['osVersion'] = '10/11';
    } else if (userAgent.contains('Macintosh') || userAgent.contains('Mac OS')) {
      result['os'] = 'macOS';
      final match = RegExp(r'Mac OS X (\d+(?:[._]\d+)*)').firstMatch(userAgent);
      if (match != null) result['osVersion'] = match.group(1)?.replaceAll('_', '.') ?? '';
    } else if (userAgent.contains('Linux')) {
      result['os'] = 'Linux';
    }
    return result;
  }

  DeviceType _parseDeviceType(String? type) {
    switch (type?.toLowerCase()) {
      case 'android': return DeviceType.android;
      case 'ios': return DeviceType.ios;
      case 'web': return DeviceType.web;
      case 'windows': return DeviceType.windows;
      case 'macos': return DeviceType.macos;
      case 'linux': return DeviceType.linux;
      default: return DeviceType.unknown;
    }
  }

  Future<void> _handleLogout(String sessionId, String deviceId) async {
    final l10n = context.l10n;
    HapticFeedback.lightImpact();

    final isCurrent = _sessions.any((s) => s.deviceId == deviceId && s.isCurrent);

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.translate('devices_terminate_title')),
        content: Text(isCurrent
            ? l10n.translate('devices_terminate_current_warning')
            : l10n.translate('devices_terminate_message')),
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
            child: Text(l10n.translate('devices_terminate')),
          ),
        ],
      ),
    );

    if (confirmed == true && mounted) {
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

      final scaffoldMessenger = ScaffoldMessenger.of(context);
      try {
        final res = await AuthService.logoutDeviceWithResult(
          deviceId,
          sessionId: sessionId,
        );
        if (!mounted) return;
        if (res['success'] == true) {
          scaffoldMessenger.showSnackBar(
            SnackBar(content: Text(l10n.translate('devices_terminate_success'))),
          );
          await _loadSessions();
        } else {
          final isQuarantine = res['error'] == 'session_too_new';
          scaffoldMessenger.showSnackBar(
            SnackBar(
              content: Text(
                isQuarantine
                    ? l10n.translate('devices_session_too_new')
                    : l10n.translate('devices_terminate_error'),
              ),
              backgroundColor: Colors.red,
            ),
          );
        }
      } catch (e) {
        if (!mounted) return;
        scaffoldMessenger.showSnackBar(
          SnackBar(content: Text(l10n.translate('devices_error').replaceAll('{error}', e.toString())), backgroundColor: Colors.red),
        );
      }
    }
  }

  Future<void> _handleTerminateOthers() async {
    final l10n = context.l10n;
    HapticFeedback.lightImpact();

    final currentDevice = _sessions.where((s) => s.isCurrent).firstOrNull;
    final currentDeviceId = currentDevice?.deviceId ?? _accountManager.currentDeviceId ?? '';
    final otherCount = _sessions.where((s) => !s.isCurrent).length;

    if (otherCount == 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(l10n.translate('devices_no_other_sessions'))),
      );
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.translate('devices_terminate_all_title')),
        content: Text(l10n.translate('devices_terminate_all_message')
            .replaceAll('{count}', otherCount.toString())),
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
            child: Text(l10n.translate('devices_terminate_all_short')),
          ),
        ],
      ),
    );

    if (confirmed == true && mounted) {
      final scaffoldMessenger = ScaffoldMessenger.of(context);
      try {
        final res = await AuthService.terminateOtherSessionsWithResult(currentDeviceId);
        if (!mounted) return;
        if (res['success'] == true) {
          scaffoldMessenger.showSnackBar(
            SnackBar(content: Text(l10n.translate('devices_terminate_all_success'))),
          );
          await _loadSessions();
        } else {
          final isQuarantine = res['error'] == 'session_too_new';
          scaffoldMessenger.showSnackBar(
            SnackBar(
              content: Text(
                isQuarantine
                    ? l10n.translate('devices_session_too_new')
                    : l10n.translate('devices_terminate_error'),
              ),
              backgroundColor: Colors.red,
            ),
          );
        }
      } catch (e) {
        if (!mounted) return;
        scaffoldMessenger.showSnackBar(
          SnackBar(content: Text(e.toString()), backgroundColor: Colors.red),
        );
      }
    }
  }

  Future<void> _handleRename(DeviceSession session) async {
    final l10n = context.l10n;
    HapticFeedback.lightImpact();

    final controller = TextEditingController(text: session.deviceName);

    final newName = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.translate('devices_rename_title')),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 100,
          decoration: InputDecoration(
            labelText: l10n.translate('devices_rename_label'),
            hintText: session.deviceName,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(null),
            child: Text(l10n.translate('common_cancel')),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(context).pop(controller.text.trim()),
            child: Text(l10n.translate('devices_rename_save')),
          ),
        ],
      ),
    );

    if (newName != null && newName.isNotEmpty && mounted) {
      final scaffoldMessenger = ScaffoldMessenger.of(context);
      try {
        final token = await AuthService.getToken();
        final dio = Dio();
        final response = await dio.put(
          '${AppConfig.baseUrl}/api/auth/sessions/${session.deviceId}/rename',
          data: {'device_name': newName},
          options: Options(headers: {'Authorization': 'Bearer $token'}),
        );
        if (!mounted) return;
        if (response.data['success'] == true) {
          scaffoldMessenger.showSnackBar(
            SnackBar(content: Text(l10n.translate('devices_rename_success'))),
          );
          await _loadSessions();
        } else {
          scaffoldMessenger.showSnackBar(
            SnackBar(content: Text(l10n.translate('devices_rename_error')), backgroundColor: Colors.red),
          );
        }
      } catch (e) {
        if (!mounted) return;
        scaffoldMessenger.showSnackBar(
          SnackBar(content: Text(e.toString()), backgroundColor: Colors.red),
        );
      }
    }
  }

  void _showTTLDialog() {
    final l10n = context.l10n;
    HapticFeedback.lightImpact();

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
                    GlassToastService().show(
                      context,
                      l10n.translate('settings_saved'),
                      iconWidget: Check(
                        width: 16,
                        height: 16,
                        color: PrivacyPastelPalette.resolve(
                          context,
                          PrivacyTone.mint,
                        ).foreground,
                      ),
                    );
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
    final now = DateTime.now();
    final difference = now.difference(local);
    final l10n = context.l10n;

    if (difference.inMinutes < 1) {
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

  Future<void> _showLinkDeviceSheet() async {
    final l10n = context.l10n;
    final result = await showTheavModalSheet<String>(
      context: context,
      title: l10n.translate('devices_link_desktop_title'),
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
      builder: (_) => const _LinkDeviceBottomSheet(),
    );
    if (!mounted || result == null) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          result == 'awaiting_2fa'
              ? l10n.translate('devices_link_awaiting_2fa')
              : l10n.translate('devices_link_success'),
        ),
      ),
    );
    await _loadSessions();
  }

  Widget _buildDeviceIcon(DeviceType type, Color color) {
    switch (type) {
      case DeviceType.android:
      case DeviceType.ios:
        return SmartphoneDevice(width: 24, height: 24, color: color);
      case DeviceType.web:
        return Globe(width: 24, height: 24, color: color);
      case DeviceType.windows:
      case DeviceType.macos:
      case DeviceType.linux:
        return Laptop(width: 24, height: 24, color: color);
      case DeviceType.unknown:
        return HelpCircle(width: 24, height: 24, color: color);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final headerFg = SettingsFloatingHeader.foregroundColorOf(context);
    final topClearance = SettingsFloatingHeader.topClearanceOf(context) + 4;

    return SettingsFloatingScaffold(
      title: l10n.translate('devices_title'),
      actions: [
        SettingsHeaderAction(
          icon: Refresh(width: 22, height: 22, color: headerFg),
          onTap: _loadData,
          tooltip: l10n.translate('devices_refresh'),
        ),
      ],
      body: _buildBody(theme, l10n, topClearance),
    );
  }

  Widget _buildBody(
    ThemeData theme,
    AppLocalizations l10n,
    double topClearance,
  ) {
    final Widget content;
    if (_error != null) {
      content = Center(
        child: Padding(
          padding: EdgeInsets.only(top: topClearance, left: 24, right: 24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              HelpCircle(width: 64, height: 64, color: Colors.grey[400]),
              const SizedBox(height: 16),
              Text(
                l10n.translate('devices_error').replaceAll('{error}', _error!),
                style: const TextStyle(color: Colors.red),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              ElevatedButton(
                onPressed: _loadData,
                child: Text(l10n.translate('devices_retry')),
              ),
            ],
          ),
        ),
      );
    } else {
      final currentSession = _sessions.where((s) => s.isCurrent).firstOrNull;
      final otherSessions = _sessions.where((s) => !s.isCurrent).toList();
      final bool loadingInitial = _isLoading && _sessions.isEmpty;

      content = SkeletonScope(
        active: loadingInitial,
        child: ListView(
          padding: EdgeInsets.only(
            top: topClearance,
            bottom: 32,
          ),
          children: [
          // Current Device Group (independent section skeleton)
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

          // Link Desktop / Web Device & Auto-Terminate TTL Group (static rows immediate)
          TheavInsetGroup(
            header: l10n.translate('devices_link_section'),
            children: [
              TheavListRow(
                leading: const PrivacyIconBadge(
                  icon: iconoir_qr.QrCode(),
                  tone: PrivacyTone.sky,
                ),
                title: l10n.translate('devices_link_desktop_title'),
                subtitle: l10n.translate('devices_link_desktop_subtitle'),
                showChevron: true,
                onTap: _showLinkDeviceSheet,
              ),
              TheavListRow(
                leading: const PrivacyIconBadge(
                  icon: Timer(),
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

          // Other Sessions Group (independent section skeleton)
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
                          icon: LogOut(),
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
                        color: context.theav.subtext,
                        fontSize: 12.5,
                        height: 1.38,
                      ),
                    ),
                  ),
          ),
        ],
        ),
      );
    }

    return content;
  }

  Future<void> _showSessionDetailsSheet(DeviceSession session) async {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final osText = session.osVersion.isNotEmpty
        ? '${session.os} ${session.osVersion}'
        : session.os;
    final locationDisplay = <String>[
      if (session.location != null && session.location!.isNotEmpty) session.location!,
      if (session.ipAddress != null && session.ipAddress!.isNotEmpty) session.ipAddress!,
    ];
    final appTitle = (session.clientAppName != null && session.clientAppName!.isNotEmpty)
        ? session.clientAppName!
        : osText;

    await showTheavModalSheet<void>(
      context: context,
      title: session.deviceName,
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
      builder: (sheetCtx) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                l10n.translate('devices_client_app_label'),
                style: theme.textTheme.labelMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  appTitle,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (!session.isOfficialClient) ...[
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.secondaryContainer,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    l10n.translate('devices_custom_client_badge'),
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSecondaryContainer,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ],
          ),
          if (!session.isOfficialClient && session.apiId != null) ...[
            const SizedBox(height: 6),
            Text(
              'api_id: ${session.apiId}',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
          const SizedBox(height: 8),
          Text(
            session.appVersion != null && session.appVersion!.isNotEmpty
                ? '$osText • v${session.appVersion}'
                : osText,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            _formatLastActive(session.lastActive),
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          if (locationDisplay.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              locationDisplay.join(' • '),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
          if (!session.isCurrent) ...[
            const SizedBox(height: 18),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: () {
                  Navigator.of(sheetCtx).pop();
                  _handleLogout(session.id, session.deviceId);
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.red,
                  foregroundColor: Colors.white,
                ),
                child: Text(l10n.translate('devices_terminate')),
              ),
            ),
          ],
        ],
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
    );
  }
}

/// Renders an active device session row, displaying custom client attribution when present.
class DeviceSessionTile extends StatelessWidget {
  final DeviceSession session;
  final bool isCurrent;
  final String lastActiveLabel;
  final Widget Function(DeviceType type, Color color)? iconBuilder;
  final VoidCallback? onTap;
  final VoidCallback onRename;
  final VoidCallback? onLogout;

  const DeviceSessionTile({
    Key? key,
    required this.session,
    required this.isCurrent,
    required this.lastActiveLabel,
    this.iconBuilder,
    this.onTap,
    required this.onRename,
    required this.onLogout,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;

    final locationDisplay = <String>[];
    if (session.location != null && session.location!.isNotEmpty) {
      locationDisplay.add(session.location!);
    }
    if (session.ipAddress != null && session.ipAddress!.isNotEmpty) {
      locationDisplay.add(session.ipAddress!);
    }
    final locationText = locationDisplay.join(' • ');

    final osText = session.osVersion.isNotEmpty
        ? '${session.os} ${session.osVersion}'
        : session.os;
    final appName = session.clientAppName?.trim() ?? '';
    final appAndOsText = appName.isNotEmpty && appName != osText
        ? '$appName • $osText'
        : osText;

    final palette = context.theav;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final iconColor = isCurrent ? palette.primary : palette.subtext;

    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      leading: SizedBox(
        width: 28,
        height: 28,
        child: Center(
          child: iconBuilder != null
              ? iconBuilder!(session.deviceType, iconColor)
              : Laptop(width: 22, height: 22, color: iconColor),
        ),
      ),
      title: Row(
        children: [
          Expanded(
            child: Text(
              session.deviceName,
              style: TextStyle(
                color: palette.onSurface,
                fontSize: 15.5,
                fontWeight: isCurrent ? FontWeight.w600 : FontWeight.w500,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (!session.isOfficialClient)
            Container(
              margin: const EdgeInsets.only(left: 6),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: palette.onSurface.withValues(alpha: isDark ? 0.12 : 0.08),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                l10n.translate('devices_custom_client_badge'),
                style: TextStyle(
                  color: palette.subtext,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          if (isCurrent)
            Container(
              margin: const EdgeInsets.only(left: 8),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: palette.primary.withValues(alpha: isDark ? 0.18 : 0.12),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                l10n.translate('devices_active_now'),
                style: TextStyle(
                  color: palette.primary,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
        ],
      ),
      subtitle: Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              appAndOsText,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 2),
            Row(
              children: [
                Clock(
                  width: 14,
                  height: 14,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                const SizedBox(width: 4),
                Text(
                  lastActiveLabel,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                if (locationText.isNotEmpty) ...[
                  const SizedBox(width: 8),
                  MapPin(
                    width: 14,
                    height: 14,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      locationText,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
      trailing: isCurrent
          ? IconButton(
              icon: EditPencil(
                width: 20,
                height: 20,
                color: theme.colorScheme.onSurfaceVariant,
              ),
              onPressed: onRename,
              tooltip: l10n.translate('devices_rename_title'),
            )
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  icon: EditPencil(
                    width: 20,
                    height: 20,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                  onPressed: onRename,
                  tooltip: l10n.translate('devices_rename_title'),
                ),
                IconButton(
                  icon: const LogOut(
                    width: 20,
                    height: 20,
                    color: Colors.red,
                  ),
                  onPressed: onLogout,
                  tooltip: l10n.translate('devices_terminate'),
                ),
              ],
            ),
      onTap: onTap,
      onLongPress: onRename,
    );
  }
}

class _LinkDeviceBottomSheet extends StatefulWidget {
  const _LinkDeviceBottomSheet();

  @override
  State<_LinkDeviceBottomSheet> createState() => _LinkDeviceBottomSheetState();
}

class _LinkDeviceBottomSheetState extends State<_LinkDeviceBottomSheet> {
  int _tabIndex = 0;
  bool _qrLoading = true;
  bool _qrExpired = false;
  String? _qrError;
  String? _token;
  String? _secret;
  String? _shortCode;
  String? _qrUrl;
  async.Timer? _pollTimer;

  final _codeCtrl = TextEditingController();
  bool _submittingCode = false;
  String? _codeError;
  bool _copiedFeedback = false;

  @override
  void initState() {
    super.initState();
    _createGrantSession();
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _codeCtrl.dispose();
    super.dispose();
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
    final res = await AuthService.pollQrLoginStatus(token: tok, qrSecret: sec);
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

  Future<void> _submitManualCode() async {
    final l10n = context.l10n;
    final raw = _codeCtrl.text.trim();
    if (raw.isEmpty || _submittingCode) return;

    setState(() {
      _submittingCode = true;
      _codeError = null;
    });

    String? token;
    String? shortCode;
    if (raw.contains('token=')) {
      final uri = Uri.tryParse(raw);
      token = uri?.queryParameters['token'];
    }
    if (token == null || token.isEmpty) {
      shortCode = raw.replaceAll('-', '').replaceAll(' ', '').toUpperCase();
    }

    final res = await AuthService.confirmQrLogin(
      token: token,
      shortCode: shortCode,
    );
    if (!mounted) return;

    if (res['success'] == true) {
      _pollTimer?.cancel();
      Navigator.pop(
        context,
        res['status'] == 'awaiting_2fa' ? 'awaiting_2fa' : 'linked',
      );
      return;
    }

    final errCode = res['error']?.toString() ?? '';
    setState(() {
      _submittingCode = false;
      _codeError = errCode == 'qr_expired_or_invalid'
          ? l10n.translate('devices_link_error')
          : (res['message']?.toString().isNotEmpty == true
              ? res['message'].toString()
              : l10n.translate('devices_link_error'));
    });
  }

  void _copyShortCode() {
    final code = _shortCode;
    if (code == null || code.isEmpty) return;
    Clipboard.setData(ClipboardData(text: code));
    setState(() => _copiedFeedback = true);
    Future.delayed(const Duration(seconds: 2), () {
      if (mounted) setState(() => _copiedFeedback = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);

    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
            SegmentedButton<int>(
              segments: [
                ButtonSegment<int>(
                  value: 0,
                  icon: const Icon(Icons.qr_code_2, size: 18),
                  label: Text(l10n.translate('devices_link_tab_qr')),
                ),
                ButtonSegment<int>(
                  value: 1,
                  icon: const Icon(Icons.keyboard_outlined, size: 18),
                  label: Text(l10n.translate('devices_link_tab_code')),
                ),
              ],
              selected: {_tabIndex},
              onSelectionChanged: (sel) {
                setState(() => _tabIndex = sel.first);
              },
            ),
            const SizedBox(height: 18),
            if (_tabIndex == 0) ...[
              if (_qrLoading)
                const TheavSkeleton(
                  loading: true,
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
                )
              else if (_qrError != null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 24),
                  child: Column(
                    children: [
                      Text(
                        _qrError!,
                        style: const TextStyle(color: Colors.red),
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 12),
                      OutlinedButton(
                        onPressed: _createGrantSession,
                        child: Text(l10n.translate('devices_retry')),
                      ),
                    ],
                  ),
                )
              else if (_qrExpired)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 24),
                  child: Column(
                    children: [
                      Text(
                        l10n.translate('auth_qr_expired'),
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 12),
                      FilledButton.icon(
                        onPressed: _createGrantSession,
                        icon: const Icon(Icons.refresh),
                        label: Text(l10n.translate('auth_qr_refresh')),
                      ),
                    ],
                  ),
                )
              else if (_qrUrl != null) ...[
                Center(
                  child: Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: QrImageView(
                      data: _qrUrl!,
                      version: QrVersions.auto,
                      size: 188,
                      backgroundColor: Colors.white,
                    ),
                  ),
                ),
                if (_shortCode != null && _shortCode!.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  Center(
                    child: InkWell(
                      borderRadius: BorderRadius.circular(10),
                      onTap: _copyShortCode,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 6,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '${l10n.translate('auth_qr_code_label')}: $_shortCode',
                              style: const TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                                letterSpacing: 1.5,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Icon(
                              _copiedFeedback ? Icons.check : Icons.copy_rounded,
                              size: 16,
                              color: _copiedFeedback
                                  ? Colors.green
                                  : theme.colorScheme.onSurfaceVariant,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  if (_copiedFeedback)
                    Center(
                      child: Text(
                        l10n.translate('auth_qr_code_copied'),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: Colors.green,
                        ),
                      ),
                    ),
                ],
                const SizedBox(height: 10),
                Text(
                  l10n.translate('devices_link_qr_hint'),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                  textAlign: TextAlign.center,
                ),
              ],
            ] else ...[
              Text(
                l10n.translate('devices_link_desktop_hint'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _codeCtrl,
                autofocus: true,
                textCapitalization: TextCapitalization.characters,
                decoration: InputDecoration(
                  labelText: l10n.translate('devices_link_code_label'),
                  hintText: 'ABCD1234',
                  suffixIcon: IconButton(
                    icon: const Icon(Icons.paste),
                    onPressed: () async {
                      final data = await Clipboard.getData(Clipboard.kTextPlain);
                      if (data?.text != null) {
                        _codeCtrl.text = data!.text!.trim();
                      }
                    },
                  ),
                ),
                onSubmitted: (_) => _submitManualCode(),
              ),
              if (_codeError != null) ...[
                const SizedBox(height: 10),
                Text(
                  _codeError!,
                  style: const TextStyle(color: Colors.red, fontSize: 13),
                ),
              ],
              const SizedBox(height: 16),
              FilledButton(
                onPressed: _submittingCode ? null : _submitManualCode,
                child: _submittingCode
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Text(l10n.translate('devices_link_confirm')),
              ),
            ],
          ],
      ),
    );
  }
}
