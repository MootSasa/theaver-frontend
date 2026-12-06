import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;
import 'package:image_picker/image_picker.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../../l10n/app_localizations.dart';
import '../../services/qr_image_decoder.dart';
import '../../utils/haptic_utils.dart';
import '../auth/theav_auth_primitives.dart';
import '../design_system/theav_design_system.dart';

/// Opens a unified QR scanner sheet (live camera on Android/iOS/macOS/Web +
/// image/screenshot picker on every platform) and returns the decoded QR string
/// or `null` when dismissed.
Future<String?> showTheavQrScannerSheet(
  BuildContext context, {
  String? title,
  String? hintText,
}) {
  final effectiveTitle = (title != null && title.trim().isNotEmpty)
      ? title.trim()
      : context.trOr('qr_scanner_title', 'Сканировать QR-код');
  return showTheavModalSheet<String>(
    context: context,
    useRootNavigator: true,
    barrierDismissible: true,
    title: effectiveTitle,
    showCloseButton: true,
    maxHeightFactor: 0.86,
    padding: const EdgeInsets.fromLTRB(16, 6, 16, 18),
    builder: (sheetCtx) => _TheavQrScannerModalContent(
      hintText: hintText,
      onDecoded: (value) => Navigator.of(sheetCtx).pop(value),
    ),
  );
}

class _TheavQrScannerModalContent extends StatefulWidget {
  final String? hintText;
  final ValueChanged<String> onDecoded;

  const _TheavQrScannerModalContent({
    this.hintText,
    required this.onDecoded,
  });

  @override
  State<_TheavQrScannerModalContent> createState() =>
      _TheavQrScannerModalContentState();
}

class _TheavQrScannerModalContentState
    extends State<_TheavQrScannerModalContent> {
  bool _handled = false;

  @override
  Widget build(BuildContext context) {
    return TheavQrScannerView(
      hintText: widget.hintText,
      isPaused: _handled,
      height: 300,
      onScanned: (value) {
        if (_handled) return;
        setState(() => _handled = true);
        widget.onDecoded(value);
      },
    );
  }
}

/// Unified, cross-platform QR code scanner widget.
///
/// - On Android, iOS, macOS, and Web: renders a live `MobileScanner` camera
///   viewfinder with torch toggle, camera switcher, tap-to-focus, and a
///   gallery/file QR image decoder button.
/// - On Windows & Linux (and in widget tests or when camera permission is
///   denied): renders a clean file/screenshot QR decoder card powered by
///   [QrImageDecoder] (`zxing2` + `dart:ui`).
class TheavQrScannerView extends StatefulWidget {
  final ValueChanged<String> onScanned;
  final String? hintText;
  final double height;
  final bool isPaused;

  /// Override platform camera support (useful in widget tests or desktop previews).
  final bool? enableCamera;

  /// Optional custom file/image decode callback (for testing).
  final Future<String?> Function()? onPickImageOverride;

  const TheavQrScannerView({
    super.key,
    required this.onScanned,
    this.hintText,
    this.height = 248,
    this.isPaused = false,
    this.enableCamera,
    this.onPickImageOverride,
  });

  /// Whether the current platform supports native live camera QR scanning via `mobile_scanner`.
  static bool get supportsLiveCamera {
    if (kIsWeb) return true;
    return Platform.isAndroid || Platform.isIOS || Platform.isMacOS;
  }

  /// Whether the current device is a mobile phone/tablet (Android or iOS).
  static bool get isMobilePlatform {
    if (kIsWeb) return false;
    return Platform.isAndroid || Platform.isIOS;
  }

  @override
  State<TheavQrScannerView> createState() => _TheavQrScannerViewState();
}

class _TheavQrScannerViewState extends State<TheavQrScannerView>
    with SingleTickerProviderStateMixin {
  MobileScannerController? _controller;
  late final AnimationController _scanLineCtrl;
  bool _decodingImage = false;
  String? _inlineError;
  String? _lastScannedValue;
  DateTime? _lastScannedAt;
  bool _cameraErrored = false;

  bool get _useCamera =>
      (widget.enableCamera ?? TheavQrScannerView.supportsLiveCamera) &&
      !_cameraErrored;

  @override
  void initState() {
    super.initState();
    _scanLineCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2200),
    );

    if (widget.enableCamera ?? TheavQrScannerView.supportsLiveCamera) {
      _controller = _createController();
    }
    _syncScanLineAnimation();
  }

  void _syncScanLineAnimation() {
    if (_useCamera && !widget.isPaused) {
      if (!_scanLineCtrl.isAnimating) {
        _scanLineCtrl.repeat(reverse: true);
      }
    } else if (_scanLineCtrl.isAnimating) {
      _scanLineCtrl.stop();
    }
  }

  MobileScannerController _createController() {
    return MobileScannerController(
      formats: const [BarcodeFormat.qrCode],
      detectionSpeed: DetectionSpeed.normal,
      detectionTimeoutMs: 450,
      facing: CameraFacing.back,
      autoStart: true,
    );
  }

  @override
  void didUpdateWidget(covariant TheavQrScannerView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.isPaused && oldWidget.isPaused) {
      // Allow re-scanning a code after a modal is dismissed.
      _lastScannedValue = null;
      _lastScannedAt = null;
    }
    _syncScanLineAnimation();
  }

  @override
  void dispose() {
    _scanLineCtrl.dispose();
    final ctrl = _controller;
    _controller = null;
    if (ctrl != null) {
      unawaited(ctrl.dispose());
    }
    super.dispose();
  }

  void _handleBarcodeCapture(BarcodeCapture capture) {
    if (widget.isPaused || !mounted) return;
    for (final barcode in capture.barcodes) {
      final raw = barcode.rawValue?.trim();
      if (raw == null || raw.isEmpty) continue;
      final now = DateTime.now();
      if (_lastScannedValue == raw &&
          _lastScannedAt != null &&
          now.difference(_lastScannedAt!) < const Duration(milliseconds: 2500)) {
        return;
      }
      _lastScannedValue = raw;
      _lastScannedAt = now;
      if (_inlineError != null) {
        setState(() => _inlineError = null);
      }
      HapticUtils.tap();
      widget.onScanned(raw);
      return;
    }
  }

  Future<void> _pickAndDecodeImage() async {
    if (_decodingImage || widget.isPaused) return;
    HapticUtils.selection();
    setState(() {
      _decodingImage = true;
      _inlineError = null;
    });

    try {
      String? decoded;
      if (widget.onPickImageOverride != null) {
        decoded = await widget.onPickImageOverride!();
      } else if (TheavQrScannerView.isMobilePlatform) {
        final picker = ImagePicker();
        final picked = await picker.pickImage(source: ImageSource.gallery);
        if (picked == null) {
          if (mounted) setState(() => _decodingImage = false);
          return;
        }
        // Try native ML Kit / Vision analyzer first when available, then fall back to pure-Dart zxing2.
        final ctrl = _controller;
        if (ctrl != null && picked.path.isNotEmpty) {
          try {
            final capture = await ctrl.analyzeImage(picked.path);
            if (capture != null) {
              for (final b in capture.barcodes) {
                final v = b.rawValue?.trim();
                if (v != null && v.isNotEmpty) {
                  decoded = v;
                  break;
                }
              }
            }
          } catch (_) {
            // Fall through to pure-Dart zxing2 decoder below.
          }
        }
        if (decoded == null || decoded.isEmpty) {
          final bytes = await picked.readAsBytes();
          decoded = await QrImageDecoder.decodeFromBytes(bytes);
        }
      } else {
        final result = await FilePicker.platform.pickFiles(
          type: FileType.image,
          withData: true,
        );
        if (result == null || result.files.isEmpty) {
          if (mounted) setState(() => _decodingImage = false);
          return;
        }
        final picked = result.files.first;
        Uint8List? bytes = picked.bytes;
        if (bytes == null && !kIsWeb && picked.path != null) {
          bytes = await File(picked.path!).readAsBytes();
        }
        if (bytes != null) {
          decoded = await QrImageDecoder.decodeFromBytes(bytes);
        }
      }

      if (!mounted) return;
      setState(() => _decodingImage = false);

      if (decoded != null && decoded.trim().isNotEmpty) {
        HapticUtils.tap();
        widget.onScanned(decoded.trim());
      } else {
        setState(() {
          _inlineError = context.trOr(
            'qr_scanner_not_found_in_image',
            'На выбранном изображении не найден QR-код',
          );
        });
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _decodingImage = false;
        _inlineError = context.trOr(
          'qr_scanner_image_error',
          'Не удалось прочитать изображение',
        );
      });
    }
  }

  Future<void> _retryCamera() async {
    HapticUtils.selection();
    final oldCtrl = _controller;
    _controller = _createController();
    setState(() {
      _cameraErrored = false;
      _inlineError = null;
    });
    if (oldCtrl != null) {
      unawaited(oldCtrl.dispose());
    }
  }

  @override
  Widget build(BuildContext context) {
    final style = TheavSurfaceStyle.of(context);
    final palette = style.palette;
    final l10n = context.l10n;
    final disableAnimations = MediaQuery.disableAnimationsOf(context);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_useCamera && _controller != null)
          _buildCameraViewport(style, palette, l10n, disableAnimations)
        else
          _buildImageOnlyViewport(style, palette, l10n),
        if (_inlineError != null) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            decoration: BoxDecoration(
              color: palette.error.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              _inlineError!,
              style: TextStyle(
                color: palette.error,
                fontSize: 13,
                fontWeight: FontWeight.w500,
              ),
              textAlign: TextAlign.center,
            ),
          ),
        ],
        if (widget.hintText != null && widget.hintText!.trim().isNotEmpty) ...[
          const SizedBox(height: 10),
          Text(
            widget.hintText!.trim(),
            style: TextStyle(
              color: palette.subtext,
              fontSize: 13,
              height: 1.35,
            ),
            textAlign: TextAlign.center,
          ),
        ],
      ],
    );
  }

  Widget _buildCameraViewport(
    TheavSurfaceStyle style,
    TheavPalette palette,
    AppLocalizations l10n,
    bool disableAnimations,
  ) {
    final ctrl = _controller!;
    return Container(
      key: const ValueKey('theav_qr_camera_viewport'),
      height: widget.height,
      decoration: BoxDecoration(
        color: Colors.black,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: style.hairlineBorder,
          width: 0.6,
        ),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(20),
        child: Stack(
          fit: StackFit.expand,
          children: [
            MobileScanner(
              controller: ctrl,
              fit: BoxFit.cover,
              tapToFocus: true,
              onDetect: _handleBarcodeCapture,
              placeholderBuilder: (_) => Center(
                child: SizedBox(
                  width: 26,
                  height: 26,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.3,
                    color: palette.primary,
                  ),
                ),
              ),
              errorBuilder: (ctx, error) => _buildCameraErrorFallback(
                palette,
                l10n,
                error,
              ),
            ),
            IgnorePointer(
              child: CustomPaint(
                painter: _QrViewfinderPainter(
                  accentColor: palette.primary,
                  frameSize: (widget.height * 0.66).clamp(132.0, 210.0),
                ),
              ),
            ),
            if (!disableAnimations && !widget.isPaused)
              IgnorePointer(
                child: AnimatedBuilder(
                  animation: _scanLineCtrl,
                  builder: (_, __) {
                    final frameSize =
                        (widget.height * 0.66).clamp(132.0, 210.0);
                    final travel = frameSize - 24;
                    final offsetY =
                        (_scanLineCtrl.value - 0.5) * travel;
                    return Center(
                      child: Transform.translate(
                        offset: Offset(0, offsetY),
                        child: Container(
                          width: frameSize - 26,
                          height: 2.2,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(2),
                            gradient: LinearGradient(
                              colors: [
                                palette.primary.withValues(alpha: 0.0),
                                palette.primary.withValues(alpha: 0.92),
                                palette.primary.withValues(alpha: 0.0),
                              ],
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: palette.primary.withValues(alpha: 0.55),
                                blurRadius: 8,
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            if (widget.isPaused || _decodingImage)
              Container(
                color: Colors.black.withValues(alpha: 0.48),
                alignment: Alignment.center,
                child: const SizedBox(
                  width: 28,
                  height: 28,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.5,
                    color: Colors.white,
                  ),
                ),
              ),
            // Top-right camera controls (torch + switch camera)
            Positioned(
              top: 10,
              right: 10,
              child: ValueListenableBuilder<MobileScannerState>(
                valueListenable: ctrl,
                builder: (_, state, __) {
                  final showTorch =
                      state.torchState != TorchState.unavailable;
                  final torchOn = state.torchState == TorchState.on;
                  final showSwitch = (state.availableCameras ?? 0) >= 2;
                  return Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (showTorch)
                        _OverlayIconButton(
                          tooltip: l10n.trOr('qr_scanner_torch', 'Фонарик'),
                          active: torchOn,
                          onTap: () {
                            HapticUtils.selection();
                            unawaited(ctrl.toggleTorch());
                          },
                          icon: iconoir.Flash(
                            width: 18,
                            height: 18,
                            color: torchOn ? Colors.amberAccent : Colors.white,
                          ),
                        ),
                      if (showTorch && showSwitch) const SizedBox(width: 8),
                      if (showSwitch)
                        _OverlayIconButton(
                          tooltip: l10n.trOr(
                            'qr_scanner_switch_camera',
                            'Переключить камеру',
                          ),
                          onTap: () {
                            HapticUtils.selection();
                            unawaited(ctrl.switchCamera());
                          },
                          icon: const iconoir.RefreshDouble(
                            width: 18,
                            height: 18,
                            color: Colors.white,
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
            // Bottom-left gallery/image picker pill
            Positioned(
              bottom: 10,
              left: 10,
              child: _OverlayPillButton(
                key: const ValueKey('theav_qr_pick_image_button'),
                label: l10n.trOr('qr_scanner_from_gallery', 'Из галереи'),
                loading: _decodingImage,
                onTap: _pickAndDecodeImage,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCameraErrorFallback(
    TheavPalette palette,
    AppLocalizations l10n,
    MobileScannerException error,
  ) {
    final isDenied =
        error.errorCode == MobileScannerErrorCode.permissionDenied;
    final message = isDenied
        ? l10n.trOr(
            'qr_scanner_permission_denied',
            'Нет доступа к камере. Разрешите доступ в настройках или выберите фото с QR-кодом.',
          )
        : l10n.trOr(
            'qr_scanner_camera_unavailable',
            'Камера недоступна. Вы можете выбрать изображение или скриншот с QR-кодом.',
          );
    return Container(
      color: const Color(0xFF14151A),
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.no_photography_outlined,
            size: 30,
            color: Colors.white.withValues(alpha: 0.72),
          ),
          const SizedBox(height: 10),
          Text(
            message,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.85),
              fontSize: 13,
              height: 1.35,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.center,
            children: [
              _OverlayPillButton(
                label: l10n.trOr('qr_scanner_from_gallery', 'Из галереи'),
                loading: _decodingImage,
                onTap: _pickAndDecodeImage,
              ),
              GestureDetector(
                onTap: _retryCamera,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 7,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: Text(
                    l10n.trOr('devices_retry', 'Повторить'),
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildImageOnlyViewport(
    TheavSurfaceStyle style,
    TheavPalette palette,
    AppLocalizations l10n,
  ) {
    final isDark = style.isDark;
    return Container(
      key: const ValueKey('theav_qr_image_fallback_viewport'),
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 22),
      decoration: BoxDecoration(
        color: palette.onSurface.withValues(alpha: isDark ? 0.06 : 0.04),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: style.hairlineBorder,
          width: 0.8,
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              color: palette.primary.withValues(alpha: isDark ? 0.18 : 0.12),
              borderRadius: BorderRadius.circular(16),
            ),
            alignment: Alignment.center,
            child: iconoir.ScanQrCode(
              width: 26,
              height: 26,
              color: palette.primary,
            ),
          ),
          const SizedBox(height: 12),
          Text(
            l10n.trOr(
              'qr_scanner_pick_image_title',
              'Сканировать QR из изображения',
            ),
            style: TextStyle(
              color: palette.onSurface,
              fontSize: 15,
              fontWeight: FontWeight.w600,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 4),
          Text(
            l10n.trOr(
              'qr_scanner_pick_image_subtitle',
              'Выберите скриншот или фото с QR-кодом с компьютера',
            ),
            style: TextStyle(
              color: palette.subtext,
              fontSize: 13,
              height: 1.35,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 14),
          TheavSpringButton(
            key: const ValueKey('theav_qr_pick_image_button'),
            variant: TheavSpringButtonVariant.glass,
            isLoading: _decodingImage,
            label: l10n.trOr(
              'qr_scanner_choose_image',
              'Выбрать изображение',
            ),
            onPressed: _pickAndDecodeImage,
          ),
        ],
      ),
    );
  }
}

class _OverlayIconButton extends StatelessWidget {
  final Widget icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool active;

  const _OverlayIconButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.active = false,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: active
            ? Colors.black.withValues(alpha: 0.72)
            : Colors.black.withValues(alpha: 0.48),
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: SizedBox(
            width: 36,
            height: 36,
            child: Center(child: icon),
          ),
        ),
      ),
    );
  }
}

class _OverlayPillButton extends StatelessWidget {
  final String label;
  final bool loading;
  final VoidCallback onTap;

  const _OverlayPillButton({
    super.key,
    required this.label,
    required this.loading,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.black.withValues(alpha: 0.56),
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: loading ? null : onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (loading)
                const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                )
              else
                const iconoir.MediaImage(
                  width: 15,
                  height: 15,
                  color: Colors.white,
                ),
              const SizedBox(width: 6),
              Text(
                label,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _QrViewfinderPainter extends CustomPainter {
  final Color accentColor;
  final double frameSize;

  const _QrViewfinderPainter({
    required this.accentColor,
    required this.frameSize,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final cutoutRect = Rect.fromCenter(
      center: rect.center,
      width: frameSize,
      height: frameSize,
    );
    const radius = Radius.circular(20);
    final cutoutRRect = RRect.fromRectAndRadius(cutoutRect, radius);

    final overlayPath = Path.combine(
      PathOperation.difference,
      Path()..addRect(rect),
      Path()..addRRect(cutoutRRect),
    );
    canvas.drawPath(
      overlayPath,
      Paint()..color = Colors.black.withValues(alpha: 0.44),
    );

    // Subtle full frame outline
    canvas.drawRRect(
      cutoutRRect,
      Paint()
        ..color = Colors.white.withValues(alpha: 0.28)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2,
    );

    // Crisp corner brackets
    final bracketPaint = Paint()
      ..color = accentColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.2
      ..strokeCap = StrokeCap.round;
    const cornerLen = 22.0;
    const r = 18.0;

    final l = cutoutRect.left;
    final t = cutoutRect.top;
    final right = cutoutRect.right;
    final b = cutoutRect.bottom;

    // Top-left
    canvas.drawPath(
      Path()
        ..moveTo(l, t + cornerLen)
        ..lineTo(l, t + r)
        ..quadraticBezierTo(l, t, l + r, t)
        ..lineTo(l + cornerLen, t),
      bracketPaint,
    );
    // Top-right
    canvas.drawPath(
      Path()
        ..moveTo(right - cornerLen, t)
        ..lineTo(right - r, t)
        ..quadraticBezierTo(right, t, right, t + r)
        ..lineTo(right, t + cornerLen),
      bracketPaint,
    );
    // Bottom-left
    canvas.drawPath(
      Path()
        ..moveTo(l, b - cornerLen)
        ..lineTo(l, b - r)
        ..quadraticBezierTo(l, b, l + r, b)
        ..lineTo(l + cornerLen, b),
      bracketPaint,
    );
    // Bottom-right
    canvas.drawPath(
      Path()
        ..moveTo(right - cornerLen, b)
        ..lineTo(right - r, b)
        ..quadraticBezierTo(right, b, right, b - r)
        ..lineTo(right, b - cornerLen),
      bracketPaint,
    );
  }

  @override
  bool shouldRepaint(covariant _QrViewfinderPainter oldDelegate) =>
      oldDelegate.accentColor != accentColor ||
      oldDelegate.frameSize != frameSize;
}
