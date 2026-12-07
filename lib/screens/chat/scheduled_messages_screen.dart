import 'dart:async';

import 'package:flutter/material.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;
import 'package:theav_blur/theav_blur.dart';

import '../../models/media_album.dart';
import '../../services/chat_service.dart';
import '../../services/glass_toast_service.dart';
import '../../services/websocket_service.dart';
import '../../utils/haptic_utils.dart';
import '../../widgets/chat/send_options_popup.dart';
import '../../widgets/design_system/theav_design_system.dart';
import '../../widgets/settings/settings_floating_header.dart';

class _ScheduledGroup {
  final List<ScheduledMessage> items;
  final MediaAlbumKind? albumKind;

  const _ScheduledGroup({
    required this.items,
    this.albumKind,
  });

  ScheduledMessage get primary {
    for (final item in items) {
      if (item.content.trim().isNotEmpty) return item;
    }
    return items.first;
  }

  bool get isAlbum => items.length > 1;
  bool get sendWhenOnline => items.first.sendWhenOnline;
  DateTime? get scheduleAt => items.first.scheduleAt;
  bool get isSilent => items.any((i) => i.isSilent);
}

/// Screen displaying pending scheduled messages and send-when-online items for
/// a chat, grouping scheduled media/document/audio albums together and
/// supporting Send Now, Reschedule, and Delete actions.
class ScheduledMessagesScreen extends StatefulWidget {
  final String chatId;
  final String chatTitle;

  const ScheduledMessagesScreen({
    super.key,
    required this.chatId,
    required this.chatTitle,
  });

  @override
  State<ScheduledMessagesScreen> createState() =>
      _ScheduledMessagesScreenState();
}

class _ScheduledMessagesScreenState extends State<ScheduledMessagesScreen> {
  List<ScheduledMessage> _items = [];
  bool _loading = true;
  bool _busy = false;
  StreamSubscription<ChatRealtimeUpdate>? _realtimeSub;

  @override
  void initState() {
    super.initState();
    _load();
    _realtimeSub = ChatService.realtimeUpdates.listen((upd) {
      if (!mounted || upd.chatId != widget.chatId) return;
      if (upd.type == WebSocketEventType.scheduledMessagesUpdated) {
        _load();
      }
    });
  }

  @override
  void dispose() {
    _realtimeSub?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final list = await ChatService.getScheduledMessages(widget.chatId);
    if (!mounted) return;
    setState(() {
      _items = list;
      _loading = false;
    });
  }

  List<_ScheduledGroup> _groupScheduled(List<ScheduledMessage> list) {
    final result = <_ScheduledGroup>[];
    int i = 0;
    while (i < list.length) {
      final cur = list[i];
      final gid = cur.groupedId?.trim() ?? '';
      final kind = albumKindForMessageType(cur.messageType, isRound: cur.isRound);
      if (gid.isEmpty || kind == null) {
        result.add(_ScheduledGroup(items: [cur], albumKind: kind));
        i++;
        continue;
      }
      final bucket = <ScheduledMessage>[cur];
      int j = i + 1;
      while (j < list.length &&
          (list[j].groupedId?.trim() ?? '') == gid &&
          list[j].sendWhenOnline == cur.sendWhenOnline &&
          albumKindForMessageType(list[j].messageType, isRound: list[j].isRound) ==
              kind) {
        bucket.add(list[j]);
        j++;
      }
      result.add(_ScheduledGroup(items: bucket, albumKind: kind));
      i = j;
    }
    return result;
  }

  String _formatSchedule(ScheduledMessage item) {
    if (item.sendWhenOnline) return 'Когда будет в сети';
    final dt = item.scheduleAt?.toLocal();
    if (dt == null) return 'Запланировано';
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    return '${dt.day.toString().padLeft(2, '0')}.${dt.month.toString().padLeft(2, '0')}.${dt.year} в $hh:$mm';
  }

  String _previewContent(_ScheduledGroup group) {
    final item = group.primary;
    final t = item.content.trim();
    if (group.isAlbum) {
      final count = group.items.length;
      final kindLabel = switch (group.albumKind) {
        MediaAlbumKind.documents => 'Документы ($count)',
        MediaAlbumKind.audio => 'Аудио ($count)',
        _ => 'Альбом ($count)',
      };
      return t.isNotEmpty ? '$kindLabel • $t' : kindLabel;
    }
    if (t.isNotEmpty) return t;
    switch (item.messageType) {
      case 'image':
      case 'photo':
        return 'Фотография';
      case 'video':
        return item.isRound ? 'Видеосообщение' : 'Видео';
      case 'voice':
        return 'Голосовое сообщение';
      case 'audio':
      case 'music':
        return item.fileName ?? 'Аудиозапись';
      case 'file':
      case 'document':
        return item.fileName ?? 'Документ';
      default:
        return 'Сообщение';
    }
  }

  Widget _leadingIcon(_ScheduledGroup group, TheavPalette palette) {
    if (group.isAlbum) {
      switch (group.albumKind) {
        case MediaAlbumKind.documents:
          return iconoir.Page(width: 20, height: 20, color: palette.primary);
        case MediaAlbumKind.audio:
          return iconoir.MusicDoubleNote(
            width: 20,
            height: 20,
            color: palette.primary,
          );
        case MediaAlbumKind.visual:
        case null:
          return iconoir.MediaImage(
            width: 20,
            height: 20,
            color: palette.primary,
          );
      }
    }
    return group.sendWhenOnline
        ? iconoir.Wifi(width: 20, height: 20, color: palette.primary)
        : iconoir.Calendar(width: 20, height: 20, color: palette.primary);
  }

  Future<void> _openGroupActions(_ScheduledGroup group) async {
    final choice = await showTheavModalSheet<String>(
      context: context,
      title: _formatSchedule(group.primary),
      showCloseButton: true,
      builder: (ctx) {
        final palette = ctx.theav;
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TheavInsetGroup(
              margin: const EdgeInsets.only(bottom: 8),
              children: [
                TheavListRow(
                  leading: iconoir.Send(
                    width: 20,
                    height: 20,
                    color: palette.primary,
                  ),
                  title: group.isAlbum
                      ? 'Отправить группу сейчас'
                      : 'Отправить сейчас',
                  onTap: () => Navigator.of(ctx).pop('send_now'),
                ),
                if (!group.sendWhenOnline)
                  TheavListRow(
                    leading: iconoir.Calendar(
                      width: 20,
                      height: 20,
                      color: palette.primary,
                    ),
                    title: 'Изменить время',
                    onTap: () => Navigator.of(ctx).pop('reschedule'),
                  ),
                TheavListRow(
                  leading: iconoir.Trash(
                    width: 20,
                    height: 20,
                    color: palette.error,
                  ),
                  title: group.isAlbum ? 'Удалить группу' : 'Удалить',
                  isDestructive: true,
                  onTap: () => Navigator.of(ctx).pop('delete'),
                ),
              ],
            ),
          ],
        );
      },
    );

    if (choice == null || !mounted) return;
    if (choice == 'send_now') {
      await _sendNowGroup(group);
    } else if (choice == 'reschedule') {
      await _rescheduleGroup(group);
    } else if (choice == 'delete') {
      await _deleteGroup(group);
    }
  }

  Future<void> _sendNowGroup(_ScheduledGroup group) async {
    if (_busy) return;
    setState(() => _busy = true);
    bool anyOk = false;
    final sentIds = <String>{};
    for (final item in group.items) {
      final sent = await ChatService.sendScheduledMessageNow(
        chatId: widget.chatId,
        schedId: item.id,
      );
      if (sent != null) {
        anyOk = true;
        sentIds.add(item.id);
      }
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _items.removeWhere((e) => sentIds.contains(e.id));
    });
    if (anyOk) {
      GlassToastService().show(
        context,
        group.isAlbum ? 'Группа отправлена' : 'Сообщение отправлено',
      );
      if (_items.isEmpty && mounted) {
        Navigator.of(context).pop(true);
      }
    } else {
      GlassToastService().showError(context, 'Не удалось отправить сообщение');
    }
  }

  Future<void> _rescheduleGroup(_ScheduledGroup group) async {
    final newDt = await showTheavScheduleSheet(
      context: context,
      initialDateTime: group.scheduleAt,
      confirmLabel: 'Сохранить',
    );
    if (newDt == null || !mounted) return;
    setState(() => _busy = true);
    bool anyOk = false;
    for (final item in group.items) {
      final updated = await ChatService.updateScheduledMessage(
        chatId: widget.chatId,
        schedId: item.id,
        scheduleAt: newDt,
      );
      if (updated != null && mounted) {
        anyOk = true;
        final idx = _items.indexWhere((e) => e.id == item.id);
        if (idx >= 0) _items[idx] = updated;
      }
    }
    if (!mounted) return;
    setState(() => _busy = false);
    if (anyOk) {
      GlassToastService().show(context, 'Время отправки обновлено');
    } else {
      GlassToastService().showError(context, 'Не удалось изменить время');
    }
  }

  Future<void> _deleteGroup(_ScheduledGroup group) async {
    if (_busy) return;
    setState(() => _busy = true);
    final deletedIds = <String>{};
    for (final item in group.items) {
      final ok = await ChatService.deleteScheduledMessage(
        chatId: widget.chatId,
        schedId: item.id,
      );
      if (ok) deletedIds.add(item.id);
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _items.removeWhere((e) => deletedIds.contains(e.id));
    });
    if (deletedIds.isNotEmpty) {
      GlassToastService().show(
        context,
        group.isAlbum
            ? 'Отложенная группа удалена'
            : 'Отложенное сообщение удалено',
      );
    } else {
      GlassToastService().showError(context, 'Не удалось удалить сообщение');
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.theav;
    final topClearance = SettingsFloatingHeader.topClearanceOf(context);
    final onlineGroups = _groupScheduled(
      _items.where((i) => i.sendWhenOnline).toList(),
    );
    final timedGroups = _groupScheduled(
      _items.where((i) => !i.sendWhenOnline).toList(),
    );

    return Scaffold(
      backgroundColor: palette.background,
      body: BlurBatch(
        child: Stack(
          children: [
          if (_loading)
            const Center(child: CircularProgressIndicator())
          else if (_items.isEmpty)
            Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    iconoir.Calendar(
                      width: 44,
                      height: 44,
                      color: palette.subtext.withValues(alpha: 0.55),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Нет отложенных сообщений',
                      style: TextStyle(
                        color: palette.onSurface,
                        fontSize: 16.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            )
          else
            ListView(
              padding: EdgeInsets.fromLTRB(0, topClearance + 8, 0, 28),
              children: [
                if (onlineGroups.isNotEmpty)
                  TheavInsetGroup(
                    header: 'Когда будет в сети',
                    children: onlineGroups
                        .map((group) => _buildRow(group, palette))
                        .toList(),
                  ),
                if (timedGroups.isNotEmpty)
                  TheavInsetGroup(
                    header: 'Запланировано (${timedGroups.length})',
                    children: timedGroups
                        .map((group) => _buildRow(group, palette))
                        .toList(),
                  ),
              ],
            ),
          const Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: TheavStatusBarBlur(),
          ),
          const Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: SettingsFloatingHeader(
              title: 'Отложенные',
            ),
          ),
        ],
      ),
      ),
    );
  }

  Widget _buildRow(_ScheduledGroup group, TheavPalette palette) {
    return TheavListRow(
      leading: _leadingIcon(group, palette),
      title: _previewContent(group),
      subtitle: _formatSchedule(group.primary),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (group.isSilent)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: iconoir.BellOff(
                width: 16,
                height: 16,
                color: palette.subtext,
              ),
            ),
          iconoir.MoreVert(
            width: 18,
            height: 18,
            color: palette.subtext,
          ),
        ],
      ),
      onTap: () {
        HapticUtils.tap();
        _openGroupActions(group);
      },
    );
  }
}
