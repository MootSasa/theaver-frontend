import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;
import 'package:just_audio/just_audio.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:record/record.dart';

import '../../l10n/app_localizations.dart';
import '../../services/audio_input_config_service.dart';
import '../../services/settings_service.dart';
import '../../utils/haptic_utils.dart';
import '../../widgets/design_system/theav_design_system.dart';
import '../../widgets/settings/settings_floating_header.dart';

/// Discord-style "Voice & Audio" settings screen:
/// - Full input microphone selector across all connected hardware inputs
///   (defaulting to device microphone without Bluetooth HFP/SCO)
/// - Live microphone level meter + record-and-playback self-test
/// - Noise suppression & Auto Gain Control toggles (shared across voice notes,
///   video notes, and WebRTC calls)
/// - Live voice transcription toggle
class VoiceAudioSettingsScreen extends StatefulWidget {
  @visibleForTesting
  final Future<List<InputDevice>> Function()? deviceLoaderOverride;

  const VoiceAudioSettingsScreen({
    super.key,
    this.deviceLoaderOverride,
  });

  @override
  State<VoiceAudioSettingsScreen> createState() =>
      _VoiceAudioSettingsScreenState();
}

class _VoiceAudioSettingsScreenState extends State<VoiceAudioSettingsScreen> {
  final AudioRecorder _testRecorder = AudioRecorder();
  final AudioPlayer _testPlayer = AudioPlayer();

  List<InputDevice> _devices = const [];
  bool _isLoadingDevices = true;

  bool _isTestingMic = false;
  bool _isPlayingTest = false;
  double _inputLevel = 0.0;
  String? _testClipPath;
  String? _testError;
  StreamSubscription<Amplitude>? _ampSub;
  StreamSubscription<PlayerState>? _playerStateSub;
  Timer? _autoStopTimer;

  @override
  void initState() {
    super.initState();
    _playerStateSub = _testPlayer.playerStateStream.listen((state) {
      if (!mounted) return;
      final playing = state.playing &&
          state.processingState != ProcessingState.completed;
      if (state.processingState == ProcessingState.completed) {
        unawaited(_testPlayer.pause());
        unawaited(_testPlayer.seek(Duration.zero));
      }
      if (_isPlayingTest != playing) {
        setState(() => _isPlayingTest = playing);
      }
    });
    unawaited(_refreshDevices());
  }

  @override
  void dispose() {
    _autoStopTimer?.cancel();
    unawaited(_ampSub?.cancel());
    unawaited(_playerStateSub?.cancel());
    unawaited(_stopMicTest(silent: true));
    unawaited(_testPlayer.dispose());
    unawaited(_testRecorder.dispose());
    _deleteTestClip(_testClipPath);
    super.dispose();
  }

  void _deleteTestClip(String? path) {
    if (path == null || path.isEmpty || kIsWeb) return;
    try {
      final f = File(path);
      if (f.existsSync()) f.deleteSync();
    } catch (_) {}
  }

  Future<void> _refreshDevices() async {
    if (mounted) {
      setState(() => _isLoadingDevices = true);
    }
    try {
      final loader = widget.deviceLoaderOverride ??
          () => AudioInputConfigService.listInputDevices(
                recorder: _testRecorder,
              );
      final list = await loader();
      if (!mounted) return;
      setState(() {
        _devices = list;
        _isLoadingDevices = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _devices = const [];
        _isLoadingDevices = false;
      });
    }
  }

  Future<void> _selectDevice(InputDevice? device) async {
    HapticUtils.tap();
    if (_isTestingMic) {
      await _stopMicTest();
    }
    await SettingsService().setAudioInputDevice(
      id: device?.id,
      label: device?.label,
    );
  }

  Future<bool> _ensureMicPermission() async {
    if (kIsWeb) return true;
    if (defaultTargetPlatform != TargetPlatform.android &&
        defaultTargetPlatform != TargetPlatform.iOS) {
      return true;
    }
    try {
      final status = await Permission.microphone.status;
      if (status.isGranted || status.isLimited) return true;
      final req = await Permission.microphone.request();
      return req.isGranted || req.isLimited;
    } catch (_) {
      return true;
    }
  }

  Future<void> _toggleMicTest() async {
    HapticUtils.tap();
    if (_isTestingMic) {
      await _stopMicTest();
      return;
    }
    await _startMicTest();
  }

  Future<void> _startMicTest() async {
    if (_isPlayingTest) {
      try {
        await _testPlayer.stop();
      } catch (_) {}
      if (mounted) setState(() => _isPlayingTest = false);
    }

    final granted = await _ensureMicPermission();
    if (!granted) {
      if (mounted) {
        setState(() {
          _testError = context.l10n.trOr(
            'voice_audio_mic_permission_denied',
            'Нет доступа к микрофону. Разрешите доступ в настройках системы.',
          );
        });
      }
      return;
    }

    _deleteTestClip(_testClipPath);
    _testClipPath = null;
    if (mounted) {
      setState(() {
        _testError = null;
        _inputLevel = 0.0;
      });
    }

    try {
      final resolved = await AudioInputConfigService.resolveRecordInput(
        recorder: _testRecorder,
        availableDevicesOverride: _devices.isNotEmpty ? _devices : null,
      );
      final dir = kIsWeb ? null : await getTemporaryDirectory();
      final ts = DateTime.now().millisecondsSinceEpoch;

      final candidates = <({RecordConfig config, String ext})>[
        (
          config: AudioInputConfigService.buildRecordConfig(
            encoder: AudioEncoder.aacLc,
            bitRate: 96000,
            sampleRate: AudioInputConfigService.highQualitySampleRate,
            numChannels: 1,
            input: resolved,
          ),
          ext: 'm4a',
        ),
        (
          config: AudioInputConfigService.buildRecordConfig(
            encoder: AudioEncoder.aacLc,
            bitRate: 64000,
            sampleRate: 44100,
            numChannels: 1,
            input: resolved,
          ),
          ext: 'm4a',
        ),
        (
          config: AudioInputConfigService.buildRecordConfig(
            encoder: AudioEncoder.wav,
            sampleRate: 48000,
            numChannels: 1,
            input: resolved,
          ),
          ext: 'wav',
        ),
      ];

      String? startedPath;
      Object? lastErr;
      for (final c in candidates) {
        final path = kIsWeb
            ? 'mic_test_$ts.m4a'
            : '${dir!.path}/theaver_mic_test_$ts.${c.ext}';
        try {
          await _testRecorder.start(c.config, path: path);
          startedPath = path;
          break;
        } catch (err) {
          lastErr = err;
          _deleteTestClip(path);
        }
      }

      if (startedPath == null) {
        throw lastErr ?? StateError('Unable to start microphone test');
      }

      _testClipPath = startedPath;
      await _ampSub?.cancel();
      _ampSub = _testRecorder
          .onAmplitudeChanged(const Duration(milliseconds: 60))
          .listen((amp) {
        if (!mounted || !_isTestingMic) return;
        final normalized =
            ((amp.current.clamp(-55.0, 0.0) + 55.0) / 55.0).clamp(0.0, 1.0);
        setState(() {
          // Smooth attack/decay feel like Discord's mic test bar.
          _inputLevel = normalized > _inputLevel
              ? normalized
              : (_inputLevel * 0.65 + normalized * 0.35);
        });
      });

      _autoStopTimer?.cancel();
      _autoStopTimer = Timer(const Duration(seconds: 20), () {
        if (mounted && _isTestingMic) {
          unawaited(_stopMicTest());
        }
      });

      if (mounted) {
        setState(() => _isTestingMic = true);
      }
    } catch (err) {
      if (mounted) {
        setState(() {
          _isTestingMic = false;
          _inputLevel = 0.0;
          _testError = err.toString();
        });
      }
    }
  }

  Future<void> _stopMicTest({bool silent = false}) async {
    _autoStopTimer?.cancel();
    _autoStopTimer = null;
    await _ampSub?.cancel();
    _ampSub = null;

    if (_isTestingMic) {
      try {
        final recordedPath = await _testRecorder.stop();
        if (recordedPath != null && recordedPath.isNotEmpty) {
          _testClipPath = recordedPath;
        }
      } catch (_) {}
    }

    if (!silent && mounted) {
      setState(() {
        _isTestingMic = false;
        _inputLevel = 0.0;
      });
    } else {
      _isTestingMic = false;
      _inputLevel = 0.0;
    }
  }

  Future<void> _togglePlaybackTest() async {
    HapticUtils.tap();
    final path = _testClipPath;
    if (path == null || path.isEmpty) return;

    if (_isPlayingTest) {
      try {
        await _testPlayer.stop();
      } catch (_) {}
      if (mounted) setState(() => _isPlayingTest = false);
      return;
    }

    if (_isTestingMic) {
      await _stopMicTest();
    }

    try {
      if (!kIsWeb && !File(path).existsSync()) {
        if (mounted) setState(() => _testClipPath = null);
        return;
      }
      if (kIsWeb) {
        await _testPlayer.setUrl(path);
      } else {
        await _testPlayer.setFilePath(path);
      }
      await _testPlayer.seek(Duration.zero);
      if (mounted) setState(() => _isPlayingTest = true);
      await _testPlayer.play();
    } catch (err) {
      if (mounted) {
        setState(() {
          _isPlayingTest = false;
          _testError = err.toString();
        });
      }
    }
  }

  Widget _deviceIcon(AudioInputDeviceType type, Color color) {
    return switch (type) {
      AudioInputDeviceType.bluetooth =>
        iconoir.Bluetooth(width: 22, height: 22, color: color),
      AudioInputDeviceType.usb =>
        iconoir.Usb(width: 22, height: 22, color: color),
      AudioInputDeviceType.wired =>
        iconoir.Headset(width: 22, height: 22, color: color),
      AudioInputDeviceType.builtIn || AudioInputDeviceType.other =>
        iconoir.Microphone(width: 22, height: 22, color: color),
    };
  }

  String _deviceTypeSubtitle(
    AudioInputDeviceType type,
    AppLocalizations l10n,
  ) {
    return switch (type) {
      AudioInputDeviceType.bluetooth => l10n.trOr(
          'voice_audio_device_bt_subtitle',
          'Bluetooth-гарнитура · включает профиль HFP/SCO',
        ),
      AudioInputDeviceType.usb => l10n.trOr(
          'voice_audio_device_usb_subtitle',
          'USB-микрофон',
        ),
      AudioInputDeviceType.wired => l10n.trOr(
          'voice_audio_device_wired_subtitle',
          'Проводная гарнитура / линейный вход',
        ),
      AudioInputDeviceType.builtIn => l10n.trOr(
          'voice_audio_device_builtin_subtitle',
          'Встроенный микрофон устройства',
        ),
      AudioInputDeviceType.other => l10n.trOr(
          'voice_audio_device_other_subtitle',
          'Системный аудиовход',
        ),
    };
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.theav;
    final theme = Theme.of(context);
    final bool hasClip = _testClipPath != null && _testClipPath!.isNotEmpty;

    return SettingsFloatingScaffold(
      title: l10n.trOr('settings_voice_audio', 'Голос и аудио'),
      actions: [
        SettingsHeaderAction(
          tooltip: l10n.trOr('voice_audio_refresh_devices', 'Обновить список'),
          icon: const iconoir.Refresh(width: 20, height: 20),
          enabled: !_isLoadingDevices,
          onTap: () {
            HapticUtils.tap();
            unawaited(_refreshDevices());
          },
        ),
      ],
      body: ListView(
        physics: TheavScrollBehavior.settingsPhysicsOf(context),
        padding: EdgeInsets.only(
          top: SettingsFloatingHeader.topClearanceOf(context) + 8,
          bottom: 36,
        ),
        children: [
          // 1. Input Device Selection
          ValueListenableBuilder<String?>(
            valueListenable: SettingsService().audioInputDeviceIdNotifier,
            builder: (context, selectedId, _) {
              final bool isDefaultSelected =
                  selectedId == null || selectedId.isEmpty;

              return TheavInsetGroup(
                header: l10n.trOr(
                  'voice_audio_section_microphone',
                  'Устройство ввода (микрофон)',
                ),
                footer: l10n.trOr(
                  'voice_audio_microphone_footer',
                  'По умолчанию используется микрофон устройства, чтобы Bluetooth-наушники не переключались в телефонный режим (HFP/SCO) и не теряли качество звука.',
                ),
                children: [
                  TheavListRow(
                    key: const ValueKey('voice_audio_mic_default_tile'),
                    leading: iconoir.Microphone(
                      width: 22,
                      height: 22,
                      color: isDefaultSelected
                          ? palette.primary
                          : palette.subtext,
                    ),
                    title: l10n.trOr(
                      'voice_audio_mic_default_title',
                      'Микрофон устройства (по умолчанию)',
                    ),
                    subtitle: l10n.trOr(
                      'voice_audio_mic_default_subtitle',
                      'Без переключения Bluetooth в режим гарнитуры (HFP/SCO)',
                    ),
                    trailing: isDefaultSelected
                        ? iconoir.Check(
                            width: 20,
                            height: 20,
                            color: palette.primary,
                          )
                        : null,
                    onTap: () => _selectDevice(null),
                  ),
                  if (_isLoadingDevices)
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 14,
                      ),
                      child: SkeletonTheme(
                        data: SkeletonThemeData(
                          baseColor: palette.subtext.withValues(alpha: 0.14),
                          highlightColor:
                              palette.subtext.withValues(alpha: 0.28),
                          effect: SkeletonEffect.shimmer,
                        ),
                        child: const SkeletonScope(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              SkeletonBox(
                                width: 170,
                                height: 12,
                                borderRadius: 6,
                              ),
                              SizedBox(height: 8),
                              SkeletonBox(
                                width: 120,
                                height: 10,
                                borderRadius: 5,
                              ),
                            ],
                          ),
                        ),
                      ),
                    )
                  else
                    for (final device in _devices)
                      Builder(
                        builder: (context) {
                          final bool selected = selectedId == device.id;
                          final type =
                              AudioInputConfigService.classifyDevice(device);
                          return TheavListRow(
                            key: ValueKey('voice_audio_mic_${device.id}'),
                            leading: _deviceIcon(
                              type,
                              selected ? palette.primary : palette.subtext,
                            ),
                            title: device.label.isNotEmpty
                                ? device.label
                                : device.id,
                            subtitle: _deviceTypeSubtitle(type, l10n),
                            trailing: selected
                                ? iconoir.Check(
                                    width: 20,
                                    height: 20,
                                    color: palette.primary,
                                  )
                                : null,
                            onTap: () => _selectDevice(device),
                          );
                        },
                      ),
                ],
              );
            },
          ),

          // 2. Discord-style Microphone Level Meter & Playback Self-Test
          TheavInsetGroup(
            header: l10n.trOr(
              'voice_audio_section_test',
              'Проверка микрофона',
            ),
            footer: l10n.trOr(
              'voice_audio_test_footer',
              'Запишите короткую фразу и прослушайте её, чтобы проверить громкость, выбранный микрофон и шумоподавление.',
            ),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _MicLevelMeterBar(
                      key: const ValueKey('voice_audio_mic_level_meter'),
                      level: _isTestingMic ? _inputLevel : 0.0,
                      active: _isTestingMic,
                      trackColor: palette.subtext.withValues(alpha: 0.16),
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 10,
                      runSpacing: 8,
                      children: [
                        FilledButton.icon(
                          key: const ValueKey('voice_audio_mic_test_btn'),
                          onPressed: _toggleMicTest,
                          icon: _isTestingMic
                              ? iconoir.Square(
                                  width: 16,
                                  height: 16,
                                  color: theme.colorScheme.onPrimary,
                                )
                              : iconoir.MicrophoneSpeaking(
                                  width: 18,
                                  height: 18,
                                  color: theme.colorScheme.onPrimary,
                                ),
                          label: Text(
                            _isTestingMic
                                ? l10n.trOr(
                                    'voice_audio_test_stop',
                                    'Остановить проверку',
                                  )
                                : l10n.trOr(
                                    'voice_audio_test_start',
                                    'Проверить микрофон',
                                  ),
                          ),
                        ),
                        if (hasClip && !_isTestingMic)
                          OutlinedButton.icon(
                            key: const ValueKey('voice_audio_mic_playback_btn'),
                            onPressed: _togglePlaybackTest,
                            icon: _isPlayingTest
                                ? iconoir.Square(
                                    width: 15,
                                    height: 15,
                                    color: palette.primary,
                                  )
                                : iconoir.Play(
                                    width: 16,
                                    height: 16,
                                    color: palette.primary,
                                  ),
                            label: Text(
                              _isPlayingTest
                                  ? l10n.trOr(
                                      'voice_audio_test_stop_play',
                                      'Стоп',
                                    )
                                  : l10n.trOr(
                                      'voice_audio_test_play',
                                      'Прослушать запись',
                                    ),
                            ),
                          ),
                      ],
                    ),
                    if (_testError != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        _testError!,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.error,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),

          // 3. Audio Processing (shared across voice notes, video notes, WebRTC calls)
          TheavInsetGroup(
            header: l10n.trOr(
              'voice_audio_section_processing',
              'Обработка звука',
            ),
            footer: l10n.trOr(
              'voice_audio_processing_footer',
              'Настройки применяются к голосовым сообщениям, видеокружкам и звонкам (кроме Hi-Fi музыкального режима).',
            ),
            children: [
              ValueListenableBuilder<bool>(
                valueListenable:
                    SettingsService().audioNoiseSuppressionNotifier,
                builder: (context, enabled, _) {
                  return TheavListRow(
                    key: const ValueKey('voice_audio_noise_suppression_tile'),
                    leading: iconoir.SoundHigh(
                      width: 22,
                      height: 22,
                      color: enabled ? palette.primary : palette.subtext,
                    ),
                    title: l10n.trOr(
                      'voice_audio_noise_suppression_title',
                      'Шумоподавление',
                    ),
                    subtitle: l10n.trOr(
                      'voice_audio_noise_suppression_subtitle',
                      'Снижает фоновый шум и гул во время записи и звонков',
                    ),
                    trailing: TheavSwitch(
                      value: enabled,
                      onChanged: (val) =>
                          SettingsService().setAudioNoiseSuppression(val),
                    ),
                    onTap: () =>
                        SettingsService().setAudioNoiseSuppression(!enabled),
                  );
                },
              ),
              ValueListenableBuilder<bool>(
                valueListenable: SettingsService().audioAutoGainNotifier,
                builder: (context, enabled, _) {
                  return TheavListRow(
                    key: const ValueKey('voice_audio_auto_gain_tile'),
                    leading: iconoir.MicrophoneSpeaking(
                      width: 22,
                      height: 22,
                      color: enabled ? palette.primary : palette.subtext,
                    ),
                    title: l10n.trOr(
                      'voice_audio_auto_gain_title',
                      'Автоусиление (AGC)',
                    ),
                    subtitle: l10n.trOr(
                      'voice_audio_auto_gain_subtitle',
                      'Выравнивает громкость тихой речи для чёткого звука и расшифровки',
                    ),
                    trailing: TheavSwitch(
                      value: enabled,
                      onChanged: (val) =>
                          SettingsService().setAudioAutoGain(val),
                    ),
                    onTap: () => SettingsService().setAudioAutoGain(!enabled),
                  );
                },
              ),
            ],
          ),

          // 4. Voice Messages & Unified Whisper STT
          if (!kIsWeb)
            TheavInsetGroup(
              header: l10n.trOr(
                'voice_audio_section_voice_notes',
                'Голосовые сообщения и расшифровка',
              ),
              footer: l10n.trOr(
                'voice_audio_voice_notes_footer',
                'Голосовые записываются в 48 кГц и автоматически сжимаются в компактный M4A; расшифровка работает на всех языках через единую модель Whisper.',
              ),
              children: [
                ValueListenableBuilder<bool>(
                  valueListenable:
                      SettingsService().liveVoiceTranscriptionNotifier,
                  builder: (context, liveStt, _) {
                    return TheavListRow(
                      key: const ValueKey('voice_audio_live_stt_tile'),
                      leading: iconoir.Microphone(
                        width: 22,
                        height: 22,
                        color: liveStt ? palette.primary : palette.subtext,
                      ),
                      title: l10n.trOr(
                        'settings_live_voice_stt_title',
                        'Живая расшифровка голоса',
                      ),
                      subtitle: l10n.trOr(
                        'settings_live_voice_stt_subtitle',
                        'Показывать распознанный текст в реальном времени при записи',
                      ),
                      trailing: TheavSwitch(
                        value: liveStt,
                        onChanged: (val) =>
                            SettingsService().setLiveVoiceTranscription(val),
                      ),
                      onTap: () => SettingsService()
                          .setLiveVoiceTranscription(!liveStt),
                    );
                  },
                ),
              ],
            ),
        ],
      ),
    );
  }
}

class _MicLevelMeterBar extends StatelessWidget {
  final double level;
  final bool active;
  final Color trackColor;

  const _MicLevelMeterBar({
    super.key,
    required this.level,
    required this.active,
    required this.trackColor,
  });

  static const int _segmentCount = 24;

  @override
  Widget build(BuildContext context) {
    final double clamped = level.clamp(0.0, 1.0);
    final int litCount = active ? (clamped * _segmentCount).round() : 0;

    return Semantics(
      label: active
          ? 'Уровень микрофона ${(clamped * 100).round()}%'
          : 'Проверка микрофона не активна',
      child: SizedBox(
        height: 14,
        child: Row(
          children: List<Widget>.generate(_segmentCount, (index) {
            final bool isLit = index < litCount;
            final double ratio = (index + 1) / _segmentCount;
            final Color activeColor = ratio > 0.85
                ? const Color(0xFFEF4444)
                : (ratio > 0.65
                    ? const Color(0xFFF59E0B)
                    : const Color(0xFF22C55E));
            return Expanded(
              child: Padding(
                padding: EdgeInsets.only(
                  right: index == _segmentCount - 1 ? 0 : 3,
                ),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: isLit ? activeColor : trackColor,
                    borderRadius: BorderRadius.circular(3),
                  ),
                  child: const SizedBox.expand(),
                ),
              ),
            );
          }),
        ),
      ),
    );
  }
}
