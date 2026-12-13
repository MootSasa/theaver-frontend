import 'package:flutter/material.dart';

import '../services/on_device_stt_model_manager.dart';
import '../services/on_device_stt_models.dart';

/// Telegram-style bottom sheet prompted when On-Device (private) transcription
/// detects a language whose model pack is not yet downloaded locally.
///
/// Never sends audio to the server — lets the user download the pack in one tap
/// and returns `true` once installation succeeds so the caller immediately
/// retries transcription.
class OnDeviceSttPackPromptSheet extends StatefulWidget {
  final OnDeviceSttAsset pack;
  final String? detectedLanguageCode;
  final OnDeviceSttModelManager? modelManagerOverride;

  const OnDeviceSttPackPromptSheet({
    super.key,
    required this.pack,
    this.detectedLanguageCode,
    this.modelManagerOverride,
  });

  /// Shows the prompt sheet. Returns `true` if the user downloaded the pack
  /// successfully and the caller should immediately retry transcription.
  static Future<bool> show(
    BuildContext context, {
    required OnDeviceSttAsset pack,
    String? detectedLanguageCode,
    OnDeviceSttModelManager? modelManagerOverride,
  }) async {
    final result = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => OnDeviceSttPackPromptSheet(
        pack: pack,
        detectedLanguageCode: detectedLanguageCode,
        modelManagerOverride: modelManagerOverride,
      ),
    );
    return result == true;
  }

  @override
  State<OnDeviceSttPackPromptSheet> createState() =>
      _OnDeviceSttPackPromptSheetState();
}

class _OnDeviceSttPackPromptSheetState
    extends State<OnDeviceSttPackPromptSheet> {
  late final OnDeviceSttModelManager _manager =
      widget.modelManagerOverride ?? OnDeviceSttModelManager.instance;
  bool _startedHere = false;

  @override
  void initState() {
    super.initState();
    _manager.addListener(_onManagerChanged);
  }

  @override
  void dispose() {
    _manager.removeListener(_onManagerChanged);
    super.dispose();
  }

  void _onManagerChanged() {
    if (!mounted) return;
    setState(() {});
  }

  Future<void> _startDownload() async {
    setState(() => _startedHere = true);
    final ok = await _manager.downloadPack(widget.pack.id);
    if (!mounted) return;
    if (ok) {
      Navigator.of(context).pop(true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final locale = Localizations.localeOf(context).languageCode;
    final isRu = locale.toLowerCase().startsWith('ru');
    final packName = widget.pack.displayName(locale);
    final extraCoreBytes = _manager.hasAllCoreAssets ? 0 : 6524866;
    final totalSizeStr = formatSttBytes(widget.pack.sizeBytes + extraCoreBytes);

    final isDownloading = _manager.isPackDownloading(widget.pack.id);
    final progress = _manager.downloadProgressFor(widget.pack.id) ?? 0.0;
    final err = _startedHere ? _manager.lastErrorFor(widget.pack.id) : null;

    final title = isRu
        ? 'Скачать языковой пакет?'
        : 'Download language pack?';
    final subtitle = isRu
        ? 'Для приватной расшифровки на устройстве нужен пакет «$packName» ($totalSizeStr). Аудио не отправляется на сервер.'
        : 'Private on-device transcription needs the "$packName" pack ($totalSizeStr). Audio never leaves your device.';

    return SafeArea(
      top: false,
      child: Container(
        margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 18),
        decoration: BoxDecoration(
          color: colorScheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(
            color: colorScheme.outlineVariant.withValues(alpha: 0.35),
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                margin: const EdgeInsets.only(bottom: 16),
                decoration: BoxDecoration(
                  color: colorScheme.onSurfaceVariant.withValues(alpha: 0.35),
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
            ),
            Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: colorScheme.primary.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Icon(
                    Icons.lock_outline_rounded,
                    color: colorScheme.primary,
                    size: 22,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        packName,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colorScheme.primary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              subtitle,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colorScheme.onSurfaceVariant,
                height: 1.35,
              ),
            ),
            if (isDownloading) ...[
              const SizedBox(height: 16),
              ClipRRect(
                borderRadius: BorderRadius.circular(999),
                child: LinearProgressIndicator(
                  value: progress > 0.01 ? progress : null,
                  minHeight: 6,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                isRu
                    ? 'Загрузка модели… ${(progress * 100).round()}%'
                    : 'Downloading model… ${(progress * 100).round()}%',
                textAlign: TextAlign.center,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ],
            if (err != null && err.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(
                isRu
                    ? 'Не удалось скачать пакет. Проверьте подключение и попробуйте снова.'
                    : 'Download failed. Check your connection and try again.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.error,
                ),
              ),
            ],
            const SizedBox(height: 18),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () async {
                      if (isDownloading) {
                        await _manager.cancelDownload(widget.pack.id);
                      }
                      if (context.mounted) {
                        Navigator.of(context).pop(false);
                      }
                    },
                    child: Text(isRu ? 'Отмена' : 'Cancel'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 2,
                  child: FilledButton(
                    onPressed: isDownloading ? null : _startDownload,
                    child: Text(
                      isDownloading
                          ? (isRu ? 'Скачивание…' : 'Downloading…')
                          : (isRu
                              ? 'Скачать ($totalSizeStr)'
                              : 'Download ($totalSizeStr)'),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
