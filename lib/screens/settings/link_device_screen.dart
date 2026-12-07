import 'dart:async' as async;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;
import 'package:pretty_qr_code/pretty_qr_code.dart';

import '../../l10n/app_localizations.dart';
import '../../services/auth_service.dart';
import '../../services/glass_toast_service.dart';
import '../../utils/haptic_utils.dart';
import '../../widgets/design_system/theav_design_system.dart';
import '../../widgets/privacy/privacy_visual_tokens.dart';
import '../../widgets/qr/qr_login_confirm_sheet.dart';
import '../../widgets/qr/theav_qr_scanner_view.dart';
import '../../widgets/settings/settings_floating_header.dart';

enum _LinkDeviceTab { scan, code, myQr }

/// Dedicated full-screen flow for linking another device to the current account.
///
/// - On mobile (Android/iOS): defaults to a generous live camera QR scanner
///   with quick switches to manual link code entry or showing a reverse grant QR.
/// - On desktop/web: defaults to showing a reverse grant QR + copyable short
///   code, with a switch to scan from camera/screenshot or enter a link code.
class LinkDeviceScreen extends StatefulWidget {
  /// Skips automatic grant session network requests (for widget tests).
  final bool skipNetworkLoad;

  /// Optional camera override passed to [TheavQrScannerView] (for widget tests).
  final bool? enableCameraOverride;

  /// Optional platform mode override (for widget tests).
  final bool? isMobileOverride;

  const LinkDeviceScreen({
    super.key,
    this.skipNetworkLoad = false,
    this.enableCameraOverride,
    this.isMobileOverride,
  });

  @override
  State<LinkDeviceScreen> createState() => _LinkDeviceScreenState();
}

class _LinkDeviceScreenState extends State<LinkDeviceScreen> {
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

  bool get _isMobile =>
      widget.isMobileOverride ?? TheavQrScannerView.isMobilePlatform;

  @override
  void initState() {
    super.initState();
    _tab = _isMobile ? _LinkDeviceTab.scan : _LinkDeviceTab.myQr;
    if (_tab == _LinkDeviceTab.myQr && !widget.skipNetworkLoad) {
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
      if (widget.skipNetworkLoad) return;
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
      Navigator.of(context).pop('linked');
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
      Navigator.of(context).pop('linked_handled');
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
    final topClearance = SettingsFloatingHeader.topClearanceOf(context) + 8;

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

    return SettingsFloatingScaffold(
      title: l10n.translate('devices_link_desktop_title'),
      body: ListView(
        physics: TheavScrollBehavior.settingsPhysicsOf(context),
        padding: EdgeInsets.fromLTRB(
          16,
          topClearance,
          16,
          MediaQuery.paddingOf(context).bottom + 36,
        ),
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TheavSegmentedControl<_LinkDeviceTab>(
                    key: const ValueKey('devices_link_tab_control'),
                    expand: true,
                    selected: _tab,
                    options: options,
                    onChanged: _selectTab,
                  ),
                  const SizedBox(height: 20),
                  if (_tab == _LinkDeviceTab.scan)
                    TheavQrScannerView(
                      key: const ValueKey('devices_link_qr_scanner'),
                      height: 336,
                      isPaused: _processingQr,
                      enableCamera: widget.enableCameraOverride,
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
            ),
          ),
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
            SizedBox(height: 12),
            Center(
              child: SkeletonBox(
                width: 236,
                height: 236,
                borderRadius: 22,
              ),
            ),
            SizedBox(height: 20),
            Center(
              child: SkeletonPill(width: 172, height: 28),
            ),
            SizedBox(height: 14),
            Center(
              child: SkeletonBox(
                width: 240,
                height: 13,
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
        padding: const EdgeInsets.symmetric(vertical: 28),
        child: Column(
          children: [
            Text(
              _qrError!,
              style: TextStyle(color: palette.error, fontSize: 14),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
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
        padding: const EdgeInsets.symmetric(vertical: 28),
        child: Column(
          children: [
            Text(
              l10n.translate('auth_qr_expired'),
              style: TextStyle(color: palette.subtext, fontSize: 14),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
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
    return TheavInsetGroup(
      margin: EdgeInsets.zero,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 24, 20, 22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(22),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.08),
                        blurRadius: 14,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: SizedBox(
                    width: 212,
                    height: 212,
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
                const SizedBox(height: 18),
                Center(
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: _copyShortCode,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 9,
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
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 1.5,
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
              const SizedBox(height: 14),
              Text(
                l10n.translate('devices_link_qr_hint'),
                style: TextStyle(
                  color: palette.subtext,
                  fontSize: 13.5,
                  height: 1.4,
                ),
                textAlign: TextAlign.center,
              ),
            ],
          ),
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
            height: 230,
            isPaused: _processingQr,
            enableCamera: widget.enableCameraOverride,
            onScanned: (value) =>
                _handleConfirmInput(value, fromScanner: true),
          ),
          const SizedBox(height: 18),
        ],
        TheavInsetGroup(
          margin: EdgeInsets.zero,
          footer: l10n.translate('devices_link_desktop_hint'),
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
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text(
              _codeError!,
              style: TextStyle(
                color: palette.error,
                fontSize: 13,
                height: 1.3,
              ),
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
