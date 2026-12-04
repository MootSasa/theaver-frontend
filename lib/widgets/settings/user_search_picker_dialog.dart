import 'dart:async';

import 'package:flutter/material.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;

import '../../l10n/app_localizations.dart';
import '../../services/contacts_service.dart';
import '../../services/search_service.dart';
import '../../utils/haptic_utils.dart';
import '../auth/theav_auth_primitives.dart';
import '../design_system/theav_design_system.dart';
import '../privacy/privacy_visual_tokens.dart';
import '../user/avatar_with_status.dart';

/// Single-select user picker modal sheet via [SearchService.searchUsers].
Future<SearchResultUser?> showUserSearchPickerDialog(
  BuildContext context, {
  required String title,
  Set<String> excludeUserIds = const {},
}) {
  return showTheavModalSheet<SearchResultUser>(
    context: context,
    title: title,
    builder: (_) => _UserSearchPickerBody(
      excludeUserIds: excludeUserIds,
      multiSelect: false,
    ),
  );
}

/// Multi-select user picker modal sheet for batch-adding privacy exceptions
/// or blocked users in one action.
Future<List<SearchResultUser>?> showMultiUserSearchPickerSheet(
  BuildContext context, {
  required String title,
  String? confirmLabelTemplate,
  Set<String> excludeUserIds = const {},
}) {
  return showTheavModalSheet<List<SearchResultUser>>(
    context: context,
    title: title,
    builder: (_) => _UserSearchPickerBody(
      excludeUserIds: excludeUserIds,
      multiSelect: true,
      confirmLabelTemplate: confirmLabelTemplate,
    ),
  );
}

class _UserSearchPickerBody extends StatefulWidget {
  const _UserSearchPickerBody({
    required this.excludeUserIds,
    required this.multiSelect,
    this.confirmLabelTemplate,
  });

  final Set<String> excludeUserIds;
  final bool multiSelect;
  final String? confirmLabelTemplate;

  @override
  State<_UserSearchPickerBody> createState() => _UserSearchPickerBodyState();
}

class _UserSearchPickerBodyState extends State<_UserSearchPickerBody> {
  final _queryCtrl = TextEditingController();
  Timer? _debounce;
  List<SearchResultUser> _results = [];
  final Map<String, SearchResultUser> _selected = {};
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    ContactsService.revisionNotifier.addListener(_onContactsRevisionChanged);
    _runSearch('');
  }

  void _onContactsRevisionChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    ContactsService.revisionNotifier.removeListener(_onContactsRevisionChanged);
    _debounce?.cancel();
    _queryCtrl.dispose();
    super.dispose();
  }

  Future<void> _runSearch(String query) async {
    setState(() => _loading = true);
    try {
      final list = await SearchService.searchUsers(query: query, limit: 30);
      if (!mounted) return;
      setState(() {
        _results = list
            .where((u) => !widget.excludeUserIds.contains(u.id))
            .toList();
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loading = false);
    }
  }

  void _onQueryChanged(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 240), () {
      _runSearch(value);
    });
  }

  void _toggleSelection(SearchResultUser user) {
    HapticUtils.selection();
    setState(() {
      if (_selected.containsKey(user.id)) {
        _selected.remove(user.id);
      } else {
        _selected[user.id] = user;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.theav;
    final accentTone =
        PrivacyPastelPalette.resolve(context, PrivacyTone.primary);
    final duration =
        PrivacyPastelPalette.motionDuration(context, milliseconds: 200);

    return SizedBox(
      height: 460,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TheavInsetGroup(
            margin: EdgeInsets.zero,
            showBorder: false,
            showShadow: false,
            children: [
              TheavInlineTextField(
                controller: _queryCtrl,
                autofocus: true,
                placeholder: l10n.translate('privacy_search_user_hint'),
                prefix: iconoir.Search(
                  width: 18,
                  height: 18,
                  color: palette.subtext,
                ),
                suffix: _queryCtrl.text.isNotEmpty
                    ? GestureDetector(
                        onTap: () {
                          _queryCtrl.clear();
                          _runSearch('');
                        },
                        child: iconoir.Xmark(
                          width: 18,
                          height: 18,
                          color: palette.subtext,
                        ),
                      )
                    : null,
                onChanged: (v) {
                  setState(() {});
                  _onQueryChanged(v);
                },
              ),
            ],
          ),
          if (widget.multiSelect)
            AnimatedSize(
              duration: duration,
              curve: Curves.easeOutCubic,
              child: _selected.isEmpty
                  ? const SizedBox.shrink()
                  : Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: SizedBox(
                        height: 36,
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          itemCount: _selected.length,
                          separatorBuilder: (_, __) => const SizedBox(width: 8),
                          itemBuilder: (ctx, i) {
                            final user = _selected.values.elementAt(i);
                            final name = ContactsService.resolvePeerName(
                              user.id,
                              user.name.isNotEmpty ? user.name : user.username,
                            );
                            return Material(
                              color: accentTone.surface,
                              borderRadius: BorderRadius.circular(999),
                              clipBehavior: Clip.antiAlias,
                              child: InkWell(
                                onTap: () => _toggleSelection(user),
                                child: Padding(
                                  padding:
                                      const EdgeInsets.fromLTRB(10, 0, 8, 0),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        name,
                                        style: TextStyle(
                                          color: accentTone.foreground,
                                          fontSize: 13,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                      const SizedBox(width: 4),
                                      iconoir.Xmark(
                                        width: 14,
                                        height: 14,
                                        color: accentTone.foreground,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ),
            ),
          const SizedBox(height: 10),
          Expanded(
            child: TheavSkeleton(
              loading: _loading,
              skipInitialDelay: true,
              showDelay: const Duration(milliseconds: 120),
              skeleton: const SingleChildScrollView(
                physics: NeverScrollableScrollPhysics(),
                child: TheavUserListSkeleton(
                  itemCount: 6,
                  inInsetGroup: false,
                ),
              ),
              child: _results.isEmpty
                  ? Center(
                      child: Text(
                        l10n.translate('privacy_no_users_found'),
                        style: TextStyle(
                          color: palette.subtext,
                          fontSize: 14.5,
                        ),
                      ),
                    )
                  : ListView.builder(
                      itemCount: _results.length,
                      itemBuilder: (ctx, index) {
                        final u = _results[index];
                        final resolvedName = ContactsService.resolvePeerName(
                          u.id,
                          u.name.isNotEmpty ? u.name : u.username,
                        );
                        final avatarUrl = ContactsService.resolvePeerAvatarUrl(
                          u.id,
                          u.avatarUrl,
                        );
                        final isSelected = _selected.containsKey(u.id);

                        return TheavListRow(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 9,
                          ),
                          leading: AvatarWithStatus(
                            name: resolvedName,
                            avatarUrl: avatarUrl,
                            isOnline: u.isOnline,
                            radius: 20,
                          ),
                          title: resolvedName,
                          subtitle:
                              u.username.isNotEmpty ? '@${u.username}' : null,
                          trailing: widget.multiSelect
                              ? TheavCheckCircle(
                                  selected: isSelected,
                                  size: 22,
                                )
                              : null,
                          onTap: () {
                            if (widget.multiSelect) {
                              _toggleSelection(u);
                            } else {
                              Navigator.of(context).pop(u);
                            }
                          },
                        );
                      },
                    ),
            ),
          ),
          if (widget.multiSelect) ...[
            const SizedBox(height: 12),
            TheavSpringButton(
              label: _selected.isEmpty
                  ? l10n.translate('privacy_picker_select_users')
                  : (widget.confirmLabelTemplate ??
                          l10n.translate('privacy_picker_add_count'))
                      .replaceAll('{count}', '${_selected.length}'),
              enabled: _selected.isNotEmpty,
              onPressed: _selected.isEmpty
                  ? null
                  : () => Navigator.of(context).pop(_selected.values.toList()),
            ),
          ],
        ],
      ),
    );
  }
}
