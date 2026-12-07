import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;

import '../../l10n/app_localizations.dart';
import '../../utils/haptic_utils.dart';
import '../design_system/theav_design_system.dart';
import '../qr/theav_qr_scanner_view.dart';

/// Opens a dual-mode Liquid-Glass-safe QR scanner sheet for Mini Apps
/// (`Theaver.WebApp.showScanQrPopup`), returning the scanned (via live camera
/// or image decode) or manually entered QR payload string, or `null` if cancelled.
Future<String?> showMiniAppQrScannerSheet(
  BuildContext context, {
  String? title,
  String? hintText,
}) {
  final effectiveTitle =
      (title != null && title.trim().isNotEmpty)
          ? title.trim()
          : context.trOr('miniapp_qr_title', 'Сканирование QR-кода');
  return showTheavModalSheet<String>(
    context: context,
    useRootNavigator: true,
    barrierDismissible: true,
    title: effectiveTitle,
    showCloseButton: true,
    maxHeightFactor: 0.88,
    padding: const EdgeInsets.fromLTRB(16, 6, 16, 18),
    builder: (_) => MiniAppQrScannerSheet(hintText: hintText),
  );
}

/// Interactive QR scanner sheet for Mini Apps backed by [TheavQrScannerView]
/// (real live camera QR decoding on Android/iOS/macOS/Web + image/screenshot
/// decoding on all platforms), plus clipboard paste and manual QR submission.
class MiniAppQrScannerSheet extends StatefulWidget {
  final String? hintText;

  const MiniAppQrScannerSheet({
    super.key,
    this.hintText,
  });

  @override
  State<MiniAppQrScannerSheet> createState() => _MiniAppQrScannerSheetState();
}

class _MiniAppQrScannerSheetState extends State<MiniAppQrScannerSheet> {
  final TextEditingController _manualController = TextEditingController();
  bool _handledScan = false;
  String? _validationError;

  @override
  void dispose() {
    _manualController.dispose();
    super.dispose();
  }

  void _onQrDecoded(String value) {
    final trimmed = value.trim();
    if (_handledScan || trimmed.isEmpty || !mounted) return;
    setState(() => _handledScan = true);
    HapticUtils.tap();
    Navigator.of(context).pop(trimmed);
  }

  Future<void> _pasteFromClipboard() async {
    try {
      final clip = await Clipboard.getData(Clipboard.kTextPlain);
      if (!mounted) return;
      final text = clip?.text?.trim() ?? '';
      if (text.isEmpty) {
        setState(
          () => _validationError = context.trOr(
            'miniapp_qr_clipboard_empty',
            'Буфер обмена пуст',
          ),
        );
        return;
      }
      HapticUtils.selection();
      _manualController.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
      setState(() => _validationError = null);
    } catch (_) {
      if (mounted) {
        setState(
          () => _validationError = context.trOr(
            'miniapp_qr_clipboard_error',
            'Не удалось прочитать буфер обмена',
          ),
        );
      }
    }
  }

  void _submitManualCode() {
    final value = _manualController.text.trim();
    if (value.isEmpty) {
      HapticUtils.selection();
      setState(
        () => _validationError = context.trOr(
          'miniapp_qr_empty_error',
          'Введите или вставьте данные QR-кода',
        ),
      );
      return;
    }
    _onQrDecoded(value);
  }

  @override
  Widget build(BuildContext context) {
    final style = TheavSurfaceStyle.of(context);
    final palette = style.palette;
    final hint = widget.hintText?.trim() ?? '';

    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (hint.isNotEmpty) ...[
            Text(
              hint,
              style: TextStyle(
                color: palette.subtext,
                fontSize: 13.5,
                height: 1.35,
              ),
            ),
            const SizedBox(height: 10),
          ],
          KeyedSubtree(
            key: const ValueKey('mini_app_qr_camera_viewport'),
            child: TheavQrScannerView(
              height: 224,
              isPaused: _handledScan,
              onScanned: _onQrDecoded,
            ),
          ),
          const SizedBox(height: 12),
          TheavInsetGroup(
            margin: EdgeInsets.zero,
            children: [
              TheavInlineTextField(
                key: const ValueKey('mini_app_qr_manual_input'),
                controller: _manualController,
                placeholder: context.trOr(
                  'miniapp_qr_manual_placeholder',
                  'Содержимое QR-кода (URL, токен, текст)...',
                ),
                textInputAction: TextInputAction.done,
                prefix: iconoir.QrCode(
                  width: 18,
                  height: 18,
                  color: palette.subtext,
                ),
                suffix: _manualController.text.isNotEmpty
                    ? GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () {
                          _manualController.clear();
                          setState(() => _validationError = null);
                        },
                        child: iconoir.Xmark(
                          width: 16,
                          height: 16,
                          color: palette.subtext,
                        ),
                      )
                    : null,
                onChanged: (_) {
                  if (_validationError != null) {
                    setState(() => _validationError = null);
                  } else {
                    setState(() {});
                  }
                },
                onSubmitted: (_) => _submitManualCode(),
              ),
              TheavListRow(
                key: const ValueKey('mini_app_qr_paste_button'),
                leading: iconoir.PasteClipboard(
                  width: 19,
                  height: 19,
                  color: palette.primary,
                ),
                title: context.trOr(
                  'miniapp_qr_paste_clipboard',
                  'Вставить из буфера обмена',
                ),
                showChevron: false,
                onTap: _pasteFromClipboard,
              ),
            ],
          ),
          if (_validationError != null) ...[
            const SizedBox(height: 6),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Text(
                _validationError!,
                style: TextStyle(
                  color: palette.error,
                  fontSize: 12.5,
                ),
              ),
            ),
          ],
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: TheavFloatingPillButton(
                  key: const ValueKey('mini_app_qr_cancel_button'),
                  label: context.trOr('common_cancel', 'Отмена'),
                  isPrimary: false,
                  onTap: () => Navigator.of(context).pop(null),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TheavFloatingPillButton(
                  key: const ValueKey('mini_app_qr_submit_button'),
                  label: context.trOr(
                    'miniapp_qr_submit_btn',
                    'Отправить код',
                  ),
                  isPrimary: true,
                  onTap: _submitManualCode,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
