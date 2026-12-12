import 'package:flutter/material.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;

import '../../services/chat_export_service.dart';
import '../../services/glass_toast_service.dart';
import '../../utils/haptic_utils.dart';
import '../design_system/theav_design_system.dart';

/// Opens the dual-mode chat export modal sheet.
Future<ChatExportResult?> showChatExportSheet(
  BuildContext context, {
  required String chatId,
  required String chatTitle,
  String chatType = 'private',
  required bool hasProtectedContent,
  String? ownerUserId,
  int? accountEpoch,
  ChatExportSessionValidator? sessionValidator,
  ChatExportPageFetcher? pageFetcher,
}) {
  return showTheavModalSheet<ChatExportResult>(
    context: context,
    title: 'Экспорт чата',
    showCloseButton: true,
    builder: (ctx) => ChatExportSheet(
      chatId: chatId,
      chatTitle: chatTitle,
      chatType: chatType,
      hasProtectedContent: hasProtectedContent,
      ownerUserId: ownerUserId,
      accountEpoch: accountEpoch,
      sessionValidator: sessionValidator,
      pageFetcher: pageFetcher,
    ),
  );
}

/// Dual-mode modal sheet for configuring and running sanitized chat history
/// export in HTML or JSON format.
class ChatExportSheet extends StatefulWidget {
  final String chatId;
  final String chatTitle;
  final String chatType;
  final bool hasProtectedContent;
  final String? ownerUserId;
  final int? accountEpoch;
  final ChatExportSessionValidator? sessionValidator;
  final ChatExportPageFetcher? pageFetcher;

  const ChatExportSheet({
    super.key,
    required this.chatId,
    required this.chatTitle,
    this.chatType = 'private',
    required this.hasProtectedContent,
    this.ownerUserId,
    this.accountEpoch,
    this.sessionValidator,
    this.pageFetcher,
  });

  @override
  State<ChatExportSheet> createState() => _ChatExportSheetState();
}

class _ChatExportSheetState extends State<ChatExportSheet> {
  static const List<({ChatExportRange range, String label})> _rangeOptions = [
    (range: ChatExportRange.all, label: 'Всё время'),
    (range: ChatExportRange.last7Days, label: '7 дней'),
    (range: ChatExportRange.last30Days, label: '30 дней'),
  ];

  ChatExportFormat _format = ChatExportFormat.html;
  ChatExportRange _range = ChatExportRange.all;
  bool _isExporting = false;
  ChatExportResult? _lastResult;

  Future<void> _startExport() async {
    if (_isExporting || widget.hasProtectedContent) return;
    setState(() {
      _isExporting = true;
      _lastResult = null;
    });

    final result = await ChatExportService.exportChat(
      chatId: widget.chatId,
      chatTitle: widget.chatTitle,
      chatType: widget.chatType,
      hasProtectedContent: widget.hasProtectedContent,
      format: _format,
      range: _range,
      ownerUserId: widget.ownerUserId,
      accountEpoch: widget.accountEpoch,
      sessionValidator: widget.sessionValidator,
      pageFetcher: widget.pageFetcher,
    );

    if (!mounted) return;
    setState(() {
      _isExporting = false;
      _lastResult = result;
    });

    if (result.success) {
      GlassToastService().show(
        context,
        'Экспортировано сообщений: ${result.messageCount}',
      );
      Navigator.of(context).pop(result);
    } else if (result.error != null && result.error != 'Сохранение отменено') {
      GlassToastService().showError(context, result.error!);
    }
  }

  @override
  Widget build(BuildContext context) {
    final style = TheavSurfaceStyle.of(context);
    final palette = style.palette;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.hasProtectedContent) ...[
          TheavInsetGroup(
            margin: const EdgeInsets.only(bottom: 12),
            children: [
              TheavListRow(
                leading: iconoir.Lock(
                  width: 20,
                  height: 20,
                  color: palette.error,
                ),
                title: 'Экспорт недоступен',
                subtitle:
                    'Экспорт запрещён настройками защиты контента этого чата.',
                isDestructive: true,
              ),
            ],
          ),
        ] else ...[
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: TheavSegmentedControl<ChatExportFormat>(
              expand: true,
              useGlass: false,
              selected: _format,
              onChanged: _isExporting
                  ? (_) {}
                  : (next) => setState(() {
                        _format = next;
                        _lastResult = null;
                      }),
              options: const [
                TheavSegmentOption(
                  value: ChatExportFormat.html,
                  label: 'HTML',
                  icon: iconoir.Page(width: 16, height: 16),
                ),
                TheavSegmentOption(
                  value: ChatExportFormat.json,
                  label: 'JSON',
                  icon: iconoir.Code(width: 16, height: 16),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final item in _rangeOptions)
                  _RangeChip(
                    label: item.label,
                    selected: _range == item.range,
                    enabled: !_isExporting,
                    onTap: () {
                      HapticUtils.selection();
                      setState(() {
                        _range = item.range;
                        _lastResult = null;
                      });
                    },
                  ),
              ],
            ),
          ),
          TheavInsetGroup(
            margin: const EdgeInsets.only(bottom: 12),
            children: [
              TheavListRow(
                leading: iconoir.Page(
                  width: 20,
                  height: 20,
                  color: palette.primary,
                ),
                title: _format == ChatExportFormat.html
                    ? 'Веб-страница (HTML)'
                    : 'Структурированные данные (JSON)',
                subtitle: _format == ChatExportFormat.html
                    ? 'Удобно просматривать в любом браузере'
                    : 'Подходит для архивирования и автоматической обработки',
              ),
              TheavListRow(
                leading: iconoir.ShieldCheck(
                  width: 20,
                  height: 20,
                  color: palette.primary,
                ),
                title: 'Безопасность экспорта',
                subtitle:
                    'Одноразовые (view-once), сгоревшие и истёкшие сообщения, а также временные токены медиа автоматически исключаются.',
              ),
            ],
          ),
        ],
        if (_lastResult != null &&
            !_lastResult!.success &&
            _lastResult!.error != null) ...[
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: palette.error.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: palette.error.withValues(alpha: 0.25),
                  width: 0.5,
                ),
              ),
              child: Row(
                children: [
                  iconoir.WarningCircle(
                    width: 18,
                    height: 18,
                    color: palette.error,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      _lastResult!.error!,
                      style: TextStyle(
                        color: palette.error,
                        fontSize: 13,
                        height: 1.35,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
        TheavFloatingPillButton(
          label: _isExporting
              ? 'Подготовка файла...'
              : (widget.hasProtectedContent
                  ? 'Экспорт запрещён'
                  : 'Экспортировать ${_format == ChatExportFormat.html ? 'HTML' : 'JSON'}'),
          icon: _isExporting
              ? SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: palette.onPrimary,
                  ),
                )
              : iconoir.Download(
                  width: 18,
                  height: 18,
                  color: palette.onPrimary,
                ),
          isPrimary: true,
          enabled: !_isExporting && !widget.hasProtectedContent,
          onTap: _startExport,
        ),
      ],
    );
  }
}

class _RangeChip extends StatelessWidget {
  final String label;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;

  const _RangeChip({
    required this.label,
    required this.selected,
    required this.enabled,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final style = TheavSurfaceStyle.of(context);
    final palette = style.palette;
    final Color bgColor = selected
        ? palette.primary.withValues(alpha: style.isDark ? 0.24 : 0.14)
        : style.trackFill;
    final Color borderColor = selected
        ? palette.primary.withValues(alpha: 0.45)
        : style.hairlineBorder;
    final Color fgColor = selected ? palette.primary : palette.onSurface;

    return Material(
      color: bgColor,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: enabled ? onTap : null,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: borderColor, width: 0.5),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (selected) ...[
                iconoir.CheckCircle(
                  width: 15,
                  height: 15,
                  color: fgColor,
                ),
                const SizedBox(width: 6),
              ] else ...[
                iconoir.Calendar(
                  width: 15,
                  height: 15,
                  color: palette.subtext,
                ),
                const SizedBox(width: 6),
              ],
              Text(
                label,
                style: TextStyle(
                  color: enabled ? fgColor : fgColor.withValues(alpha: 0.45),
                  fontSize: 13.5,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
