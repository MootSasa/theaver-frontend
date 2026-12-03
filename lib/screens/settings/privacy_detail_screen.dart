import 'package:flutter/material.dart';
import '../../widgets/settings/settings_floating_header.dart';
import 'package:provider/provider.dart';
import '../../l10n/app_localizations.dart';
import '../../services/account_manager.dart';
import '../../services/contacts_service.dart';
import '../../services/privacy_settings_provider.dart';
import '../../services/settings_service.dart';
import '../../widgets/settings/user_search_picker_dialog.dart';
import '../../widgets/user/avatar_with_status.dart';

/// Экран детальной настройки одного правила приватности.
/// Выбор видимости + исключения (всегда/никогда для конкретных пользователей).
class PrivacyDetailScreen extends StatefulWidget {
  final String field;
  final String title;

  const PrivacyDetailScreen({super.key, required this.field, required this.title});

  /// Maps UI setting field names to backend canonical `rule_type` keys
  /// stored in `user_privacy_exceptions`.
  static String canonicalRuleType(String field) {
    switch (field) {
      case 'last_seen_visibility':
      case 'last_seen':
        return 'last_seen';
      case 'profile_photo_visibility':
      case 'profile_photo':
        return 'profile_photo';
      case 'phone_number_visibility':
      case 'phone_number':
        return 'phone_number';
      case 'phone_call_privacy':
      case 'phone_call':
        return 'phone_call';
      case 'call_privacy':
      case 'calls':
        return 'calls';
      case 'groups_channels_privacy':
      case 'groups_channels':
        return 'groups_channels';
      case 'bio_visibility':
      case 'bio':
        return 'bio';
      case 'birthday_visibility':
      case 'birthday':
        return 'birthday';
      case 'voice_messages_privacy':
      case 'voice_messages':
        return 'voice_messages';
      case 'messages_privacy':
      case 'messages':
        return 'messages';
      case 'forwarded_messages':
        return 'forwarded_messages';
      default:
        return field;
    }
  }

  @override
  State<PrivacyDetailScreen> createState() => _PrivacyDetailScreenState();
}

class _PrivacyDetailScreenState extends State<PrivacyDetailScreen> {
  List<PrivacyException> _alwaysExceptions = [];
  List<PrivacyException> _neverExceptions = [];
  bool _loading = true;

  String get _ruleType => PrivacyDetailScreen.canonicalRuleType(widget.field);

  @override
  void initState() {
    super.initState();
    _loadExceptions();
  }

  Future<void> _loadExceptions() async {
    final provider = context.read<PrivacySettingsProvider>();
    final exceptions = await provider.loadExceptions(_ruleType);
    if (mounted) {
      setState(() {
        _alwaysExceptions = exceptions.where((e) => e.exceptionType == 'always').toList();
        _neverExceptions = exceptions.where((e) => e.exceptionType == 'never').toList();
        _loading = false;
      });
    }
  }

  PrivacyVisibility _currentValue(PrivacySettings p) {
    switch (widget.field) {
      case 'last_seen_visibility': return p.lastSeenVisibility;
      case 'profile_photo_visibility': return p.profilePhotoVisibility;
      case 'phone_number_visibility': return p.phoneNumberVisibility;
      case 'phone_call_privacy': return p.phoneCallPrivacy;
      case 'call_privacy': return p.callPrivacy;
      case 'groups_channels_privacy': return p.groupsChannelsPrivacy;
      case 'bio_visibility': return p.bioVisibility;
      case 'birthday_visibility': return p.birthdayVisibility;
      case 'voice_messages_privacy': return p.voiceMessagesPrivacy;
      case 'messages_privacy': return p.messagesPrivacy;
      default: return PrivacyVisibility.everybody;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final privacy = context.watch<PrivacySettingsProvider>().privacy;
    final currentValue = _currentValue(privacy);

    return SettingsFloatingScaffold(
      title: widget.title,
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(children: [
              // Выбор видимости
              _sectionHeader(l10n.translate('privacy_who_can_see')),
              _radioTile(l10n.translate('privacy_everybody'), PrivacyVisibility.everybody, currentValue),
              _radioTile(l10n.translate('privacy_contacts'), PrivacyVisibility.contacts, currentValue),
              if (widget.field != 'messages_privacy')
                _radioTile(l10n.translate('privacy_nobody'), PrivacyVisibility.nobody, currentValue),
              if (widget.field == 'last_seen_visibility')
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                  child: Text(
                    l10n.translate('privacy_last_seen_hint'),
                    style: TextStyle(
                      fontSize: 12.5,
                      color: Colors.grey[600],
                      height: 1.35,
                    ),
                  ),
                ),

              const Divider(height: 32),

              // Исключения: всегда делиться
              _sectionHeader(l10n.translate('privacy_always_share_with')),
              if (_alwaysExceptions.isEmpty)
                _emptyHint(l10n.translate('privacy_no_exceptions')),
              ..._alwaysExceptions.map((e) => _exceptionTile(e, 'always')),

              ListTile(
                leading: const Icon(Icons.person_add, color: Colors.blue),
                title: Text(l10n.translate('privacy_add_exception')),
                onTap: () => _addException('always'),
              ),

              const Divider(height: 32),

              // Исключения: никогда не делиться
              _sectionHeader(l10n.translate('privacy_never_share_with')),
              if (_neverExceptions.isEmpty)
                _emptyHint(l10n.translate('privacy_no_exceptions')),
              ..._neverExceptions.map((e) => _exceptionTile(e, 'never')),

              ListTile(
                leading: const Icon(Icons.person_add, color: Colors.red),
                title: Text(l10n.translate('privacy_add_exception')),
                onTap: () => _addException('never'),
              ),
            ]),
    );
  }

  Widget _sectionHeader(String title) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
      child: Text(title,
          style: TextStyle(color: Theme.of(context).colorScheme.primary, fontWeight: FontWeight.w600, fontSize: 13)),
    );
  }

  Widget _radioTile(String label, PrivacyVisibility value, PrivacyVisibility current) {
    return RadioListTile<PrivacyVisibility>(
      title: Text(label),
      value: value,
      groupValue: current,
      onChanged: (v) {
        if (v != null) {
          context.read<PrivacySettingsProvider>().updatePrivacyField(widget.field, v);
        }
      },
    );
  }

  Widget _emptyHint(String text) {
    return Padding(padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8), child: Text(text, style: TextStyle(color: Colors.grey[500])));
  }

  Widget _exceptionTile(PrivacyException e, String type) {
    return ValueListenableBuilder<int>(
      valueListenable: ContactsService.revisionNotifier,
      builder: (context, _, __) {
        final resolvedName = ContactsService.resolvePeerName(
          e.targetUserId,
          e.targetUserName,
        );
        final resolvedAvatar = ContactsService.resolvePeerAvatarUrl(
          e.targetUserId,
          e.targetUserAvatarUrl,
        );
        return ListTile(
          leading: AvatarWithStatus(
            userId: e.targetUserId,
            avatarUrl: resolvedAvatar,
            name: resolvedName,
            radius: 20,
          ),
          title: Text(resolvedName),
          trailing: IconButton(
            icon: const Icon(Icons.close, size: 20),
            onPressed: () async {
              await context
                  .read<PrivacySettingsProvider>()
                  .removeException(e.id, _ruleType);
              _loadExceptions();
            },
          ),
        );
      },
    );
  }

  Future<void> _addException(String type) async {
    final l10n = context.l10n;
    final selfId = AccountManager().currentAccount?.userId;
    final exclude = <String>{
      if (selfId != null && selfId.isNotEmpty) selfId,
      ..._alwaysExceptions.map((e) => e.targetUserId),
      ..._neverExceptions.map((e) => e.targetUserId),
    };
    final picked = await showUserSearchPickerDialog(
      context,
      title: l10n.translate('privacy_add_exception'),
      excludeUserIds: exclude,
    );
    if (picked == null || !mounted) return;
    final ok = await context
        .read<PrivacySettingsProvider>()
        .addException(_ruleType, picked.id, type);
    if (!mounted) return;
    if (ok) {
      await _loadExceptions();
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(l10n.translate('common_error'))),
      );
    }
  }
}
