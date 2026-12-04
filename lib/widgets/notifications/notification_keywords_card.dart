import 'package:flutter/material.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;

import '../../l10n/app_localizations.dart';
import '../../utils/haptic_utils.dart';
import '../design_system/theav_design_system.dart';

/// Shared borderless keyword chips + inline input section used inside
/// [TheavInsetGroup] on both `NotificationsScreen` and
/// `ChatNotificationSettingsScreen`.
class NotificationKeywordsCard extends StatefulWidget {
  final List<String> keywords;
  final ValueChanged<String> onAdd;
  final ValueChanged<String> onRemove;
  final String? hintText;
  final FocusNode? focusNode;

  const NotificationKeywordsCard({
    super.key,
    required this.keywords,
    required this.onAdd,
    required this.onRemove,
    this.hintText,
    this.focusNode,
  });

  @override
  State<NotificationKeywordsCard> createState() =>
      _NotificationKeywordsCardState();
}

class _NotificationKeywordsCardState extends State<NotificationKeywordsCard> {
  final _ctrl = TextEditingController();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _submit() {
    final raw = _ctrl.text.trim();
    if (raw.isEmpty) return;
    final lower = raw.toLowerCase();
    final exists = widget.keywords.any((k) => k.trim().toLowerCase() == lower);
    _ctrl.clear();
    setState(() {});
    if (exists) return;
    HapticUtils.selection();
    widget.onAdd(raw);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.theav;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final chipFill = palette.primary.withValues(alpha: isDark ? 0.18 : 0.11);
    final hasText = _ctrl.text.trim().isNotEmpty;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.keywords.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final kw in widget.keywords)
                  Material(
                    color: chipFill,
                    borderRadius: BorderRadius.circular(999),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: () {
                        HapticUtils.selection();
                        widget.onRemove(kw);
                      },
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(12, 6, 8, 6),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              kw,
                              style: TextStyle(
                                color: palette.primary,
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(width: 5),
                            iconoir.Xmark(
                              width: 14,
                              height: 14,
                              color: palette.primary,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        TheavInlineTextField(
          controller: _ctrl,
          focusNode: widget.focusNode,
          placeholder:
              widget.hintText ?? l10n.translate('chat_notif_keyword_hint'),
          textInputAction: TextInputAction.done,
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) => _submit(),
          suffix: Material(
            color: hasText
                ? palette.primary.withValues(alpha: isDark ? 0.22 : 0.13)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: hasText ? _submit : null,
              child: Padding(
                padding: const EdgeInsets.all(6),
                child: iconoir.Plus(
                  width: 18,
                  height: 18,
                  color: hasText
                      ? palette.primary
                      : palette.subtext.withValues(alpha: 0.45),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
