import 'package:flutter/material.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;

import '../../../l10n/app_localizations.dart';
import '../../../services/sound_preview_service.dart';
import '../../../utils/haptic_utils.dart';
import '../../../widgets/design_system/theav_design_system.dart';
import '../../../widgets/privacy/privacy_visual_tokens.dart';

class SoundOption {
  final String id;
  final String l10nKey;
  final String fallbackTitle;

  const SoundOption({
    required this.id,
    required this.l10nKey,
    required this.fallbackTitle,
  });

  String label(AppLocalizations? l10n) {
    if (l10n == null) return fallbackTitle;
    final translated = l10n.translate(l10nKey);
    return translated == l10nKey ? fallbackTitle : translated;
  }

  /// Backward-compatible getter returning the default Russian label.
  String get title => fallbackTitle;
}

/// Id «без звука». Пустой id ('') — звук по умолчанию.
const String kSilentSoundId = 'none';

/// Sentinel id representing "inherit global category sound" inside
/// [SoundPickerSheet] when `allowUseGlobal: true`.
const String kUseGlobalSoundId = '__use_global__';

const Set<String> kValidSoundIds = {
  '',
  'crystal',
  'aurora',
  'pulse',
  'bamboo',
  'chime',
  'ringtone_classic',
  kSilentSoundId,
};

const List<SoundOption> kAvailableNotificationSounds = [
  SoundOption(
    id: '',
    l10nKey: 'notif_sound_default',
    fallbackTitle: 'По умолчанию',
  ),
  SoundOption(
    id: 'crystal',
    l10nKey: 'notif_sound_crystal',
    fallbackTitle: 'Кристалл (Crystal)',
  ),
  SoundOption(
    id: 'aurora',
    l10nKey: 'notif_sound_aurora',
    fallbackTitle: 'Аврора (Aurora)',
  ),
  SoundOption(
    id: 'pulse',
    l10nKey: 'notif_sound_pulse',
    fallbackTitle: 'Импульс (Pulse)',
  ),
  SoundOption(
    id: 'bamboo',
    l10nKey: 'notif_sound_bamboo',
    fallbackTitle: 'Бамбук (Bamboo)',
  ),
  SoundOption(
    id: 'chime',
    l10nKey: 'notif_sound_chime',
    fallbackTitle: 'Перезвон (Chime)',
  ),
  SoundOption(
    id: kSilentSoundId,
    l10nKey: 'notif_sound_none',
    fallbackTitle: 'Без звука',
  ),
];

const List<SoundOption> kAvailableRingtones = [
  SoundOption(
    id: '',
    l10nKey: 'notif_sound_default',
    fallbackTitle: 'По умолчанию',
  ),
  SoundOption(
    id: 'ringtone_classic',
    l10nKey: 'notif_ringtone_classic',
    fallbackTitle: 'Классический рингтон',
  ),
  SoundOption(
    id: 'crystal',
    l10nKey: 'notif_sound_crystal',
    fallbackTitle: 'Кристалл (Crystal)',
  ),
  SoundOption(
    id: 'aurora',
    l10nKey: 'notif_sound_aurora',
    fallbackTitle: 'Аврора (Aurora)',
  ),
  SoundOption(
    id: 'pulse',
    l10nKey: 'notif_sound_pulse',
    fallbackTitle: 'Импульс (Pulse)',
  ),
  SoundOption(
    id: 'bamboo',
    l10nKey: 'notif_sound_bamboo',
    fallbackTitle: 'Бамбук (Bamboo)',
  ),
  SoundOption(
    id: 'chime',
    l10nKey: 'notif_sound_chime',
    fallbackTitle: 'Перезвон (Chime)',
  ),
  SoundOption(
    id: kSilentSoundId,
    l10nKey: 'notif_ringtone_none',
    fallbackTitle: 'Без мелодии',
  ),
];

/// Нормализует сохранённый id звука: неизвестные id сбрасываются на «По умолчанию».
String normalizeSoundId(String? id) {
  if (id == null || id.isEmpty || id == 'default') return '';
  return kValidSoundIds.contains(id) ? id : '';
}

/// Человекочитаемое локализованное название сохранённого звука.
String soundOptionLabel(
  String? id, {
  bool isRingtone = false,
  AppLocalizations? l10n,
}) {
  final normalized = normalizeSoundId(id);
  final options =
      isRingtone ? kAvailableRingtones : kAvailableNotificationSounds;
  final match = options.firstWhere(
    (o) => o.id == normalized,
    orElse: () => options.first,
  );
  return match.label(l10n);
}

/// Interactive sound/ringtone picker allowing users to audition & compare tones
/// without immediately dismissing the sheet; stops audio cleanly on close.
class SoundPickerSheet extends StatefulWidget {
  final String? currentSoundId;
  final List<SoundOption> options;
  final String title;
  final ValueChanged<String> onSelected;
  final VoidCallback? onSelectUseGlobal;
  final bool allowUseGlobal;
  final bool useGlobalInitially;
  final bool isRingtone;

  const SoundPickerSheet({
    super.key,
    required this.currentSoundId,
    required this.options,
    required this.title,
    required this.onSelected,
    this.onSelectUseGlobal,
    this.allowUseGlobal = false,
    this.useGlobalInitially = false,
    this.isRingtone = false,
  });

  static Future<void> show(
    BuildContext context, {
    required String? currentSoundId,
    required ValueChanged<String> onSelected,
    VoidCallback? onSelectUseGlobal,
    bool allowUseGlobal = false,
    bool useGlobalInitially = false,
    String? title,
    bool isRingtone = false,
  }) async {
    HapticUtils.tap();
    final l10n = AppLocalizations.of(context);
    final resolvedTitle = title ??
        (isRingtone
            ? (l10n?.translate('notif_call_ringtone') ?? 'Мелодия звонка')
            : (l10n?.translate('chat_notif_sound') ?? 'Звук уведомления'));
    try {
      await showTheavModalSheet<void>(
        context: context,
        title: resolvedTitle,
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
        builder: (ctx) => SoundPickerSheet(
          currentSoundId: normalizeSoundId(currentSoundId),
          options:
              isRingtone ? kAvailableRingtones : kAvailableNotificationSounds,
          title: resolvedTitle,
          onSelected: onSelected,
          onSelectUseGlobal: onSelectUseGlobal,
          allowUseGlobal: allowUseGlobal,
          useGlobalInitially: useGlobalInitially,
          isRingtone: isRingtone,
        ),
      );
    } finally {
      await SoundPreviewService.instance.stop();
    }
  }

  @override
  State<SoundPickerSheet> createState() => _SoundPickerSheetState();
}

class _SoundPickerSheetState extends State<SoundPickerSheet> {
  late String _selectedId;

  @override
  void initState() {
    super.initState();
    _selectedId = widget.allowUseGlobal && widget.useGlobalInitially
        ? kUseGlobalSoundId
        : (widget.currentSoundId ?? '');
  }

  @override
  void dispose() {
    SoundPreviewService.instance.stop();
    super.dispose();
  }

  void _selectUseGlobal() {
    HapticUtils.selection();
    SoundPreviewService.instance.stop();
    setState(() => _selectedId = kUseGlobalSoundId);
    widget.onSelectUseGlobal?.call();
  }

  void _selectOption(SoundOption opt) {
    HapticUtils.selection();
    setState(() => _selectedId = opt.id);
    SoundPreviewService.instance.preview(
      opt.id,
      isRingtone: widget.isRingtone,
    );
    widget.onSelected(opt.id);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final palette = context.theav;
    final doneLabel = l10n?.translate('common_done') ?? 'Готово';
    final useGlobalLabel =
        l10n?.translate('chat_notif_use_global') ?? 'Как в общих настройках';
    final previewTooltip =
        l10n?.translate('notif_sound_preview_tooltip') ?? 'Прослушать';

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 370),
          child: SingleChildScrollView(
            child: TheavInsetGroup(
              margin: EdgeInsets.zero,
              dividerIndent: 52,
              children: [
                if (widget.allowUseGlobal)
                  TheavListRow(
                    leading: const PrivacyIconBadge(
                      icon: iconoir.SoundHigh(),
                    ),
                    title: useGlobalLabel,
                    trailing: TheavCheckCircle(
                      selected: _selectedId == kUseGlobalSoundId,
                      size: 22,
                    ),
                    onTap: _selectUseGlobal,
                  ),
                for (final opt in widget.options)
                  TheavListRow(
                    leading: PrivacyIconBadge(
                      icon: opt.id == kSilentSoundId
                          ? const iconoir.SoundOff()
                          : const iconoir.SoundHigh(),
                    ),
                    title: opt.label(l10n),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (opt.id != kSilentSoundId)
                          Tooltip(
                            message: previewTooltip,
                            child: Material(
                              color: Colors.transparent,
                              shape: const CircleBorder(),
                              clipBehavior: Clip.antiAlias,
                              child: InkWell(
                                onTap: () {
                                  HapticUtils.selection();
                                  SoundPreviewService.instance.preview(
                                    opt.id,
                                    isRingtone: widget.isRingtone,
                                  );
                                },
                                child: Padding(
                                  padding: const EdgeInsets.all(6),
                                  child: iconoir.SoundHigh(
                                    width: 18,
                                    height: 18,
                                    color: _selectedId == opt.id
                                        ? palette.primary
                                        : palette.subtext,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        const SizedBox(width: 6),
                        TheavCheckCircle(
                          selected: _selectedId == opt.id,
                          size: 22,
                        ),
                      ],
                    ),
                    onTap: () => _selectOption(opt),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        PrivacyActionButton(
          label: doneLabel == 'common_done' ? 'Готово' : doneLabel,
          tonal: true,
          tone: PrivacyTone.primary,
          onPressed: () {
            SoundPreviewService.instance.stop();
            Navigator.of(context).pop();
          },
        ),
      ],
    );
  }
}
