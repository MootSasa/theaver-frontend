import 'package:flutter/material.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;

import '../../l10n/app_localizations.dart';
import '../../services/auth_service.dart';
import '../../services/glass_toast_service.dart';
import '../../utils/haptic_utils.dart';
import '../auth/theav_auth_primitives.dart';
import '../design_system/theav_design_system.dart';

typedef QrPreviewFetcher = Future<Map<String, dynamic>> Function({
  String? token,
  String? shortCode,
});

typedef QrConfirmSubmitter = Future<Map<String, dynamic>> Function({
  String? token,
  String? shortCode,
});

/// Metadata returned by `POST /api/auth/qr/preview` before approving a QR login.
class QrLoginPreview {
  final String mode;
  final String scope;
  final String deviceName;
  final String deviceType;
  final String osName;
  final String osVersion;
  final String appVersion;
  final String clientAppName;
  final bool isOfficialClient;
  final String ipAddress;
  final String city;
  final String country;
  final bool requires2FA;

  const QrLoginPreview({
    required this.mode,
    required this.scope,
    required this.deviceName,
    required this.deviceType,
    required this.osName,
    required this.osVersion,
    required this.appVersion,
    required this.clientAppName,
    required this.isOfficialClient,
    required this.ipAddress,
    required this.city,
    required this.country,
    required this.requires2FA,
  });

  bool get isDeveloperPortal => scope == 'developer_portal';

  String get formattedOs {
    final parts = <String>[];
    if (osName.isNotEmpty) {
      parts.add(osVersion.isNotEmpty ? '$osName $osVersion' : osName);
    }
    if (appVersion.isNotEmpty) {
      parts.add('v$appVersion');
    }
    return parts.join(' • ');
  }

  String get formattedLocation {
    final locParts = <String>[];
    if (city.isNotEmpty) locParts.add(city);
    if (country.isNotEmpty) locParts.add(country);
    final place = locParts.join(', ');
    if (place.isNotEmpty && ipAddress.isNotEmpty) {
      return '$place • $ipAddress';
    }
    return place.isNotEmpty ? place : ipAddress;
  }

  factory QrLoginPreview.fromJson(Map<String, dynamic> json) {
    return QrLoginPreview(
      mode: json['mode']?.toString() ?? 'login',
      scope: json['scope']?.toString() ?? '',
      deviceName: json['device_name']?.toString().trim() ?? '',
      deviceType: json['device_type']?.toString().trim() ?? '',
      osName: json['os_name']?.toString().trim() ?? '',
      osVersion: json['os_version']?.toString().trim() ?? '',
      appVersion: json['app_version']?.toString().trim() ?? '',
      clientAppName: json['client_app_name']?.toString().trim() ?? '',
      isOfficialClient: json['is_official_client'] == true,
      ipAddress: json['ip_address']?.toString().trim() ?? '',
      city: json['city']?.toString().trim() ?? '',
      country: json['country']?.toString().trim() ?? '',
      requires2FA: json['requires_2fa'] == true,
    );
  }
}

/// Outcome of the two-step QR login preview & confirmation flow.
class QrLoginConfirmOutcome {
  final bool confirmed;
  final bool awaiting2FA;
  final bool cancelled;
  final String? errorCode;
  final String? errorMessage;

  const QrLoginConfirmOutcome({
    required this.confirmed,
    this.awaiting2FA = false,
    this.cancelled = false,
    this.errorCode,
    this.errorMessage,
  });
}

/// Maps backend QR error codes into clear, localized end-user messages.
String formatQrAuthError(
  BuildContext context,
  Map<String, dynamic> response, {
  required bool isClaimFlow,
}) {
  final l10n = context.l10n;
  final err = response['error']?.toString() ?? '';
  final mode = response['mode']?.toString() ?? '';

  if (err == 'qr_wrong_mode') {
    if (isClaimFlow || mode == 'login') {
      return l10n.trOr(
        'qr_error_wrong_mode_for_login',
        'Этот QR-код нужно сканировать с уже авторизованного устройства (Настройки → Устройства).',
      );
    }
    return l10n.trOr(
      'qr_error_wrong_mode_for_devices',
      'Этот QR-код предназначен для нового устройства. Отсканируйте его на экране входа.',
    );
  }
  if (err == 'qr_already_used') {
    return l10n.trOr(
      'qr_error_already_used',
      'Этот QR-код уже был использован. Обновите QR-код на новом устройстве.',
    );
  }
  if (err == 'too_many_attempts') {
    return l10n.trOr(
      'qr_error_too_many_attempts',
      'Слишком много неудачных попыток. Создайте новый QR-код.',
    );
  }
  if (err == 'invalid_2fa_password') {
    return l10n.trOr('email_error_invalid_2fa', 'Неверный облачный пароль');
  }
  if (err == 'qr_expired_or_invalid' || err == 'qr_not_found') {
    return l10n.trOr(
      'devices_link_error',
      'Код устарел или недействителен',
    );
  }
  if (err == 'network_error') {
    return l10n.trOr(
      'network_error',
      'Ошибка сети. Проверьте подключение и попробуйте снова.',
    );
  }
  final msg = response['message']?.toString().trim();
  if (msg != null && msg.isNotEmpty) return msg;
  return l10n.trOr(
    isClaimFlow ? 'qr_login_claim_failed' : 'devices_link_error',
    'Не удалось подтвердить QR-код',
  );
}

/// Executes the two-step QR login confirmation flow from an already signed-in device:
/// 1. Fetches session preview metadata (`POST /api/auth/qr/preview`).
/// 2. Displays a [TheavModalSheet] showing the target device, OS, location/IP,
///    and Developer Console / 2FA status.
/// 3. On user confirmation, calls `POST /api/auth/qr/confirm` and displays a
///    unified [GlassToastService] notification.
Future<QrLoginConfirmOutcome> confirmQrLoginWithPreview(
  BuildContext context, {
  required String rawInput,
  QrPreviewFetcher? previewFn,
  QrConfirmSubmitter? confirmFn,
  bool showToastOnResult = true,
}) async {
  final trimmed = rawInput.trim();
  if (trimmed.isEmpty) {
    return const QrLoginConfirmOutcome(
      confirmed: false,
      errorCode: 'token_or_code_required',
    );
  }

  final isUri = trimmed.contains('://') || trimmed.contains('token=');
  final fetchPreview = previewFn ?? AuthService.previewQrLoginSession;
  final submitConfirm = confirmFn ?? AuthService.confirmQrLogin;

  final previewRes = await fetchPreview(
    token: isUri ? trimmed : null,
    shortCode: isUri ? null : trimmed,
  );
  if (!context.mounted) {
    return const QrLoginConfirmOutcome(confirmed: false, cancelled: true);
  }

  if (previewRes['success'] != true) {
    final msg = formatQrAuthError(context, previewRes, isClaimFlow: false);
    if (showToastOnResult) {
      GlassToastService().showError(context, msg);
    }
    return QrLoginConfirmOutcome(
      confirmed: false,
      errorCode: previewRes['error']?.toString(),
      errorMessage: msg,
    );
  }

  final preview = QrLoginPreview.fromJson(previewRes);
  final l10n = context.l10n;
  final sheetTitle = preview.isDeveloperPortal
      ? l10n.trOr('qr_confirm_dev_portal_title', 'Вход в Developer Console')
      : l10n.trOr('qr_confirm_dialog_title', 'Подтвердить вход');

  final result = await showTheavModalSheet<QrLoginConfirmOutcome>(
    context: context,
    useRootNavigator: true,
    barrierDismissible: true,
    title: sheetTitle,
    showCloseButton: true,
    maxHeightFactor: 0.88,
    padding: const EdgeInsets.fromLTRB(16, 4, 16, 18),
    builder: (sheetCtx) => QrLoginConfirmSheet(
      preview: preview,
      onConfirm: () async {
        final confirmRes = await submitConfirm(
          token: isUri ? trimmed : null,
          shortCode: isUri ? null : trimmed,
        );
        if (!sheetCtx.mounted) {
          return const QrLoginConfirmOutcome(
            confirmed: false,
            cancelled: true,
          );
        }
        if (confirmRes['success'] == true) {
          return QrLoginConfirmOutcome(
            confirmed: true,
            awaiting2FA: confirmRes['status'] == 'awaiting_2fa',
          );
        }
        return QrLoginConfirmOutcome(
          confirmed: false,
          errorCode: confirmRes['error']?.toString(),
          errorMessage: formatQrAuthError(
            sheetCtx,
            confirmRes,
            isClaimFlow: false,
          ),
        );
      },
    ),
  );

  final outcome =
      result ?? const QrLoginConfirmOutcome(confirmed: false, cancelled: true);

  if (showToastOnResult && context.mounted) {
    if (outcome.confirmed) {
      HapticUtils.impact();
      if (outcome.awaiting2FA) {
        GlassToastService().show(
          context,
          l10n.trOr(
            'devices_link_awaiting_2fa',
            'Введите облачный пароль 2FA на новом устройстве для завершения входа',
          ),
          icon: Icons.lock_outline_rounded,
        );
      } else {
        GlassToastService().show(
          context,
          preview.isDeveloperPortal
              ? l10n.trOr(
                  'qr_confirm_dev_portal_success',
                  'Вход в Developer Console подтверждён',
                )
              : l10n.trOr(
                  'devices_link_success',
                  'Новое устройство успешно подключено',
                ),
          icon: Icons.check_circle_outline_rounded,
        );
      }
    } else if (!outcome.cancelled && outcome.errorMessage != null) {
      GlassToastService().showError(context, outcome.errorMessage!);
    }
  }

  return outcome;
}

/// Modal sheet body showing target device metadata before approving a QR login.
class QrLoginConfirmSheet extends StatefulWidget {
  final QrLoginPreview preview;
  final Future<QrLoginConfirmOutcome> Function() onConfirm;

  const QrLoginConfirmSheet({
    super.key,
    required this.preview,
    required this.onConfirm,
  });

  @override
  State<QrLoginConfirmSheet> createState() => _QrLoginConfirmSheetState();
}

class _QrLoginConfirmSheetState extends State<QrLoginConfirmSheet> {
  bool _submitting = false;
  String? _error;

  Future<void> _handleConfirm() async {
    if (_submitting) return;
    HapticUtils.tap();
    setState(() {
      _submitting = true;
      _error = null;
    });
    final outcome = await widget.onConfirm();
    if (!mounted) return;
    if (outcome.confirmed) {
      Navigator.of(context).pop(outcome);
      return;
    }
    setState(() {
      _submitting = false;
      _error = outcome.errorMessage ??
          context.trOr('devices_link_error', 'Не удалось подтвердить вход');
    });
  }

  Widget _buildHeroIcon(TheavPalette palette) {
    final type = widget.preview.deviceType.toLowerCase();
    final Color color = palette.primary;
    if (widget.preview.isDeveloperPortal) {
      return iconoir.Code(width: 28, height: 28, color: color);
    }
    if (type == 'android' || type == 'ios' || type == 'mobile') {
      return iconoir.SmartphoneDevice(width: 28, height: 28, color: color);
    }
    if (type == 'web') {
      return iconoir.Globe(width: 28, height: 28, color: color);
    }
    return iconoir.LaptopDevMode(width: 28, height: 28, color: color);
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.theav;
    final l10n = context.l10n;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final p = widget.preview;

    final displayName = p.deviceName.isNotEmpty
        ? p.deviceName
        : (p.clientAppName.isNotEmpty
            ? p.clientAppName
            : l10n.trOr('qr_confirm_unknown_device', 'Новое устройство'));

    final subtitleParts = <String>[];
    if (p.clientAppName.isNotEmpty &&
        p.clientAppName.toLowerCase() != displayName.toLowerCase()) {
      subtitleParts.add(p.clientAppName);
    }
    if (p.formattedOs.isNotEmpty) {
      subtitleParts.add(p.formattedOs);
    }

    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: palette.primary.withValues(alpha: isDark ? 0.18 : 0.12),
                borderRadius: BorderRadius.circular(15),
              ),
              alignment: Alignment.center,
              child: _buildHeroIcon(palette),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            p.isDeveloperPortal
                ? l10n.trOr(
                    'qr_confirm_dev_portal_body',
                    'Подтвердите вход в панель разработчика Theaver для вашего аккаунта.',
                  )
                : l10n.trOr(
                    'qr_confirm_dialog_body',
                    'Вы действительно хотите войти в аккаунт на этом устройстве?',
                  ),
            style: TextStyle(
              color: palette.subtext,
              fontSize: 13.5,
              height: 1.35,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 12),
          TheavInsetGroup(
            margin: EdgeInsets.zero,
            children: [
              _PreviewMetaRow(
                label: l10n.trOr('qr_confirm_device_label', 'Устройство'),
                value: displayName,
                subtitle:
                    subtitleParts.isNotEmpty ? subtitleParts.join(' • ') : null,
              ),
              if (p.formattedLocation.isNotEmpty)
                _PreviewMetaRow(
                  label: l10n.trOr('qr_confirm_location_label', 'Локация и IP'),
                  value: p.formattedLocation,
                ),
            ],
          ),
          if (p.requires2FA) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
              decoration: BoxDecoration(
                color: palette.primary.withValues(alpha: isDark ? 0.14 : 0.08),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 1),
                    child: iconoir.Lock(
                      width: 16,
                      height: 16,
                      color: palette.primary,
                    ),
                  ),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Text(
                      l10n.trOr(
                        'qr_confirm_2fa_notice',
                        'После подтверждения на новом устройстве потребуется ввести ваш облачный пароль 2FA.',
                      ),
                      style: TextStyle(
                        color: palette.onSurface.withValues(alpha: 0.85),
                        fontSize: 12.5,
                        height: 1.35,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              decoration: BoxDecoration(
                color: palette.error.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                _error!,
                style: TextStyle(
                  color: palette.error,
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                ),
                textAlign: TextAlign.center,
              ),
            ),
          ],
          const SizedBox(height: 18),
          TheavSpringButton(
            key: const ValueKey('qr_confirm_submit_button'),
            variant: TheavSpringButtonVariant.primary,
            isLoading: _submitting,
            label: l10n.trOr('qr_confirm_action', 'Подтвердить вход'),
            onPressed: _handleConfirm,
          ),
          const SizedBox(height: 8),
          TheavSpringButton(
            key: const ValueKey('qr_confirm_cancel_button'),
            variant: TheavSpringButtonVariant.glass,
            label: l10n.trOr('cancel', 'Отмена'),
            onPressed: _submitting
                ? null
                : () => Navigator.of(context).pop(
                      const QrLoginConfirmOutcome(
                        confirmed: false,
                        cancelled: true,
                      ),
                    ),
          ),
        ],
      ),
    );
  }
}

class _PreviewMetaRow extends StatelessWidget {
  final String label;
  final String value;
  final String? subtitle;

  const _PreviewMetaRow({
    required this.label,
    required this.value,
    this.subtitle,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.theav;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              color: palette.subtext,
              fontSize: 12,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            value,
            style: TextStyle(
              color: palette.onSurface,
              fontSize: 15,
              fontWeight: FontWeight.w600,
            ),
          ),
          if (subtitle != null && subtitle!.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(
              subtitle!,
              style: TextStyle(
                color: palette.subtext,
                fontSize: 12.5,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
