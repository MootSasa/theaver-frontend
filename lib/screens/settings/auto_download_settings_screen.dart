import 'package:flutter/material.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;
import 'package:provider/provider.dart';

import '../../l10n/app_localizations.dart';
import '../../services/settings_service.dart';
import '../../services/storage_settings_provider.dart';
import '../../utils/haptic_utils.dart';
import '../../widgets/design_system/theav_design_system.dart';
import '../../widgets/privacy/privacy_visual_tokens.dart';
import '../../widgets/settings/settings_floating_header.dart';
import '../../widgets/storage/storage_visual_tokens.dart';

/// Telegram-style per-network Auto-Download configuration screen
/// (Wi-Fi / Cellular / Roaming) with Low/Medium/High presets, per-chat-type
/// scope toggles, and configurable MB size limits.
class AutoDownloadSettingsScreen extends StatefulWidget {
  /// `'wifi' | 'cellular' | 'roaming'`
  final String networkKey;
  final StorageSettingsProvider? provider;

  const AutoDownloadSettingsScreen({
    super.key,
    required this.networkKey,
    this.provider,
  });

  @override
  State<AutoDownloadSettingsScreen> createState() =>
      _AutoDownloadSettingsScreenState();
}

class _AutoDownloadSettingsScreenState
    extends State<AutoDownloadSettingsScreen> {
  StorageSettingsProvider? _ownedProvider;

  StorageSettingsProvider _resolveProvider(BuildContext context) {
    if (widget.provider != null) return widget.provider!;
    try {
      return Provider.of<StorageSettingsProvider>(context, listen: false);
    } catch (_) {
      _ownedProvider ??= StorageSettingsProvider();
      return _ownedProvider!;
    }
  }

  @override
  void dispose() {
    _ownedProvider?.dispose();
    super.dispose();
  }

  String _screenTitle(AppLocalizations l10n) {
    switch (widget.networkKey) {
      case 'cellular':
        return l10n.translate('storage_on_cellular');
      case 'roaming':
        return l10n.translate('storage_on_roaming');
      case 'wifi':
      default:
        return l10n.translate('storage_on_wifi');
    }
  }

  Future<void> _applyPreset(
    StorageSettingsProvider provider,
    String preset,
  ) async {
    HapticUtils.selection();
    final AutoDownloadNetworkProfile next = switch (preset) {
      'low' => AutoDownloadNetworkProfile.low(),
      'high' => AutoDownloadNetworkProfile.high(),
      _ => AutoDownloadNetworkProfile.medium(),
    };
    await provider.updateNetworkProfile(widget.networkKey, next);
  }

  Future<void> _showRuleEditorSheet({
    required StorageSettingsProvider provider,
    required AutoDownloadNetworkProfile profile,
    required String mediaKey,
    required String title,
    required AutoDownloadRule initialRule,
  }) async {
    final l10n = context.l10n;
    bool enabled = initialRule.enabled;
    bool privateChats = initialRule.privateChats;
    bool groups = initialRule.groups;
    bool channels = initialRule.channels;
    int maxMb = initialRule.maxSizeMb;

    await showTheavModalSheet<void>(
      context: context,
      title: title,
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 20),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (modalCtx, setModalState) {
            const mbSteps = StorageVisualTokens.autoDownloadMbSteps;
            final mbLabels = [
              for (final mb in mbSteps)
                mb <= 0 ? l10n.translate('storage_no_limit') : '$mb MB',
            ];
            final mbTicks = [
              for (final mb in mbSteps)
                StorageVisualTokens.formatAutoDownloadMbTick(mb),
            ];
            final currentStepIdx =
                StorageVisualTokens.nearestAutoDownloadMbIndex(maxMb);

            Future<void> persist() async {
              final nextRule = AutoDownloadRule(
                enabled: enabled && (privateChats || groups || channels),
                privateChats: privateChats,
                groups: groups,
                channels: channels,
                maxSizeMb: maxMb,
              );
              final updatedProfile = switch (mediaKey) {
                'photos' => profile.copyWith(
                    preset: 'custom',
                    enabled: true,
                    photos: nextRule,
                  ),
                'videos' => profile.copyWith(
                    preset: 'custom',
                    enabled: true,
                    videos: nextRule,
                  ),
                'files' => profile.copyWith(
                    preset: 'custom',
                    enabled: true,
                    files: nextRule,
                  ),
                _ => profile.copyWith(
                    preset: 'custom',
                    enabled: true,
                    audio: nextRule,
                  ),
              };
              await provider.updateNetworkProfile(
                widget.networkKey,
                updatedProfile,
              );
            }

            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TheavInsetGroup(
                  margin: EdgeInsets.zero,
                  children: [
                    TheavListRow(
                      title: l10n.trOr('storage_enable_type', 'Загружать автоматически'),
                      trailing: TheavSwitch(
                        value: enabled,
                        onChanged: (v) async {
                          HapticUtils.selection();
                          setModalState(() => enabled = v);
                          await persist();
                        },
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                TheavInsetGroup(
                  margin: EdgeInsets.zero,
                  header: l10n.trOr('storage_chat_types_header', 'Типы чатов'),
                  children: [
                    TheavListRow(
                      leading: const PrivacyIconBadge(icon: iconoir.User()),
                      title: l10n.trOr('storage_scope_private', 'Личные чаты'),
                      trailing: TheavSwitch(
                        value: enabled && privateChats,
                        onChanged: enabled
                            ? (v) async {
                                HapticUtils.selection();
                                setModalState(() => privateChats = v);
                                await persist();
                              }
                            : null,
                      ),
                    ),
                    TheavListRow(
                      leading: const PrivacyIconBadge(icon: iconoir.Group()),
                      title: l10n.trOr('storage_scope_groups', 'Группы'),
                      trailing: TheavSwitch(
                        value: enabled && groups,
                        onChanged: enabled
                            ? (v) async {
                                HapticUtils.selection();
                                setModalState(() => groups = v);
                                await persist();
                              }
                            : null,
                      ),
                    ),
                    TheavListRow(
                      leading: const PrivacyIconBadge(icon: iconoir.Megaphone()),
                      title: l10n.trOr('storage_scope_channels', 'Каналы'),
                      trailing: TheavSwitch(
                        value: enabled && channels,
                        onChanged: enabled
                            ? (v) async {
                                HapticUtils.selection();
                                setModalState(() => channels = v);
                                await persist();
                              }
                            : null,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                TheavInsetGroup(
                  margin: EdgeInsets.zero,
                  header: l10n.trOr('storage_max_file_size', 'Максимальный размер файла'),
                  children: [
                    TheavSteppedSlider(
                      selectedIndex: currentStepIdx,
                      labels: mbLabels,
                      tickLabels: mbTicks,
                      title: l10n.trOr('storage_size_limit_label', 'Лимит'),
                      onChanged: enabled
                          ? (idx) async {
                              final nextMb = mbSteps[idx];
                              setModalState(() => maxMb = nextMb);
                              await persist();
                            }
                          : null,
                    ),
                  ],
                ),
              ],
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final provider = _resolveProvider(context);
    final topClearance = SettingsFloatingHeader.topClearanceOf(context) + 4;

    return SettingsFloatingScaffold(
      title: _screenTitle(l10n),
      body: ListenableBuilder(
        listenable: provider,
        builder: (context, _) {
          final profile = provider.settings.profileForNetwork(widget.networkKey);
          final presetIndex = switch (profile.preset) {
            'low' => 0,
            'medium' => 1,
            'high' => 2,
            _ => 1,
          };

          return ListView(
            physics: TheavScrollBehavior.settingsPhysicsOf(context),
            padding: EdgeInsets.only(
              top: topClearance,
              bottom: MediaQuery.paddingOf(context).bottom + 36,
            ),
            children: [
              // Master switch
              TheavInsetGroup(
                children: [
                  TheavListRow(
                    leading: const PrivacyIconBadge(icon: iconoir.CloudDownload()),
                    title: l10n.translate('storage_auto_download'),
                    subtitle: profile.enabled
                        ? StorageVisualTokens.formatPreset(l10n, profile.preset)
                        : l10n.trOr('storage_disabled', 'Отключено'),
                    trailing: TheavSwitch(
                      value: profile.enabled,
                      onChanged: (v) async {
                        HapticUtils.selection();
                        if (v &&
                            !profile.photos.enabled &&
                            !profile.videos.enabled &&
                            !profile.files.enabled &&
                            !profile.audio.enabled) {
                          final base = widget.networkKey == 'wifi'
                              ? AutoDownloadNetworkProfile.high()
                              : (widget.networkKey == 'roaming'
                                  ? AutoDownloadNetworkProfile.low()
                                  : AutoDownloadNetworkProfile.medium());
                          await provider.updateNetworkProfile(
                            widget.networkKey,
                            base,
                          );
                        } else {
                          await provider.updateNetworkProfile(
                            widget.networkKey,
                            profile.copyWith(enabled: v),
                          );
                        }
                      },
                    ),
                  ),
                ],
              ),

              if (profile.enabled) ...[
                // Preset selector
                TheavInsetGroup(
                  header: l10n.trOr('storage_data_usage_preset', 'Уровень загрузки'),
                  footer: l10n.trOr(
                    'storage_preset_footer',
                    'Выберите готовый профиль или настройте каждый тип медиа ниже.',
                  ),
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
                      child: TheavSegmentedControl<String>(
                        expand: true,
                        selected: profile.preset == 'custom'
                            ? 'medium'
                            : profile.preset,
                        options: [
                          TheavSegmentOption(
                            value: 'low',
                            label: l10n.trOr('storage_preset_low', 'Низкое'),
                          ),
                          TheavSegmentOption(
                            value: 'medium',
                            label: l10n.trOr('storage_preset_medium', 'Среднее'),
                          ),
                          TheavSegmentOption(
                            value: 'high',
                            label: l10n.trOr('storage_preset_high', 'Высокое'),
                          ),
                        ],
                        onChanged: (val) => _applyPreset(provider, val),
                      ),
                    ),
                    if (profile.preset == 'custom')
                      TheavListRow(
                        leading: const PrivacyIconBadge(icon: iconoir.Settings()),
                        title: l10n.trOr('storage_preset_custom', 'Свои настройки'),
                        valueText: [
                          l10n.trOr('storage_preset_low', 'Низкое'),
                          l10n.trOr('storage_preset_medium', 'Среднее'),
                          l10n.trOr('storage_preset_high', 'Высокое'),
                        ][presetIndex],
                      ),
                  ],
                ),

                // Per-media-type rules
                TheavInsetGroup(
                  header: l10n.trOr('storage_media_types_header', 'Типы медиа'),
                  children: [
                    TheavListRow(
                      leading: const PrivacyIconBadge(icon: iconoir.MediaImage()),
                      title: l10n.translate('storage_photos'),
                      subtitle: StorageVisualTokens.formatRuleSummary(
                        l10n,
                        profile.photos,
                      ),
                      trailing: TheavSwitch(
                        value: profile.photos.enabled,
                        onChanged: (v) async {
                          HapticUtils.selection();
                          await provider.updateNetworkProfile(
                            widget.networkKey,
                            profile.copyWith(
                              preset: 'custom',
                              photos: profile.photos.copyWith(enabled: v),
                            ),
                          );
                        },
                      ),
                      onTap: () => _showRuleEditorSheet(
                        provider: provider,
                        profile: profile,
                        mediaKey: 'photos',
                        title: l10n.translate('storage_photos'),
                        initialRule: profile.photos,
                      ),
                    ),
                    TheavListRow(
                      leading: const PrivacyIconBadge(icon: iconoir.MediaVideo()),
                      title: l10n.translate('storage_videos'),
                      subtitle: StorageVisualTokens.formatRuleSummary(
                        l10n,
                        profile.videos,
                      ),
                      trailing: TheavSwitch(
                        value: profile.videos.enabled,
                        onChanged: (v) async {
                          HapticUtils.selection();
                          await provider.updateNetworkProfile(
                            widget.networkKey,
                            profile.copyWith(
                              preset: 'custom',
                              videos: profile.videos.copyWith(enabled: v),
                            ),
                          );
                        },
                      ),
                      onTap: () => _showRuleEditorSheet(
                        provider: provider,
                        profile: profile,
                        mediaKey: 'videos',
                        title: l10n.translate('storage_videos'),
                        initialRule: profile.videos,
                      ),
                    ),
                    TheavListRow(
                      leading: const PrivacyIconBadge(icon: iconoir.Page()),
                      title: l10n.translate('storage_files'),
                      subtitle: StorageVisualTokens.formatRuleSummary(
                        l10n,
                        profile.files,
                      ),
                      trailing: TheavSwitch(
                        value: profile.files.enabled,
                        onChanged: (v) async {
                          HapticUtils.selection();
                          await provider.updateNetworkProfile(
                            widget.networkKey,
                            profile.copyWith(
                              preset: 'custom',
                              files: profile.files.copyWith(enabled: v),
                            ),
                          );
                        },
                      ),
                      onTap: () => _showRuleEditorSheet(
                        provider: provider,
                        profile: profile,
                        mediaKey: 'files',
                        title: l10n.translate('storage_files'),
                        initialRule: profile.files,
                      ),
                    ),
                    TheavListRow(
                      leading: const PrivacyIconBadge(icon: iconoir.Microphone()),
                      title: l10n.translate('storage_audio'),
                      subtitle: StorageVisualTokens.formatRuleSummary(
                        l10n,
                        profile.audio,
                      ),
                      trailing: TheavSwitch(
                        value: profile.audio.enabled,
                        onChanged: (v) async {
                          HapticUtils.selection();
                          await provider.updateNetworkProfile(
                            widget.networkKey,
                            profile.copyWith(
                              preset: 'custom',
                              audio: profile.audio.copyWith(enabled: v),
                            ),
                          );
                        },
                      ),
                      onTap: () => _showRuleEditorSheet(
                        provider: provider,
                        profile: profile,
                        mediaKey: 'audio',
                        title: l10n.translate('storage_audio'),
                        initialRule: profile.audio,
                      ),
                    ),
                  ],
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}
