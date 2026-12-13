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
import '../../services/on_device_stt_engine.dart';
import '../../services/on_device_stt_model_manager.dart';
import '../../services/on_device_stt_models.dart';
import '../../services/settings_service.dart';
import '../../utils/haptic_utils.dart';
import '../../widgets/design_system/theav_design_system.dart';
import '../../widgets/on_device_stt_pack_prompt_sheet.dart';
import '../../widgets/on_device_stt_packs_sheet.dart';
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

  @visibleForTesting
  final OnDeviceSttModelManager? modelManagerOverride;

  @visibleForTesting
  final OnDeviceSttEngine? sttEngineOverride;

  const VoiceAudioSettingsScreen({
    super.key,
    this.deviceLoaderOverride,
    this.modelManagerOverride,
    this.sttEngineOverride,
  });

  @override
  State<VoiceAudioSettingsScreen> createState() =>
      _VoiceAudioSettingsScreenState();
}

class _VoiceAudioSettingsScreenState extends State<VoiceAudioSettingsScreen> {
  final AudioRecorder _testRecorder = AudioRecorder();
  final AudioPlayer _testPlayer = AudioPlayer();

  OnDeviceSttModelManager get _modelManager =>
      widget.modelManagerOverride ?? OnDeviceSttModelManager.instance;
  OnDeviceSttEngine get _sttEngine =>
      widget.sttEngineOverride ?? OnDeviceSttEngine.instance;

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
    _modelManager.addListener(_onModelManagerChanged);
    unawaited(_modelManager.init(refreshCatalogFromServer: false));
  }

  void _onModelManagerChanged() {
    if (!mounted) return;
    setState(() {});
  }

  @override
  void dispose() {
    _modelManager.removeListener(_onModelManagerChanged);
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

          // 4. Voice Messages & Speech Transcription (On-Device vs Server)
          ValueListenableBuilder<String>(
            valueListenable: SettingsService().sttEngineModeNotifier,
            builder: (context, sttMode, _) {
              final bool isOnDevice =
                  sttMode == SettingsService.sttEngineModeOnDevice;
              final bool engineAvailable = _sttEngine.isAvailable;
              final String localeCode =
                  Localizations.localeOf(context).languageCode;
              final OnDeviceSttAsset? recommendedPack =
                  _modelManager.catalog.findRecommendedPackForLanguage(
                        localeCode,
                      ) ??
                      _modelManager.catalog.findPackById('en-ru-uk');
              final int installedCount = _modelManager.installedPackIds.length;
              final int totalModelBytes = _modelManager.totalInstalledBytes;

              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TheavInsetGroup(
                    header: l10n.trOr(
                      'voice_audio_section_voice_notes',
                      'Расшифровка голосовых',
                    ),
                    footer: isOnDevice
                        ? l10n.trOr(
                            'voice_audio_stt_on_device_footer',
                            'В режиме «На устройстве» аудио расшифровывается локально (tinyasr + tinylid, GPL v3) и не передаётся на сервер. Языковые пакеты (~30 МБ) скачиваются один раз.',
                          )
                        : l10n.trOr(
                            'voice_audio_voice_notes_footer',
                            'Голосовые записываются в 48 кГц и автоматически сжимаются в компактный M4A; расшифровка поддерживает 55+ языков с автоопределением.',
                          ),
                    children: [
                      TheavListRow(
                        key: const ValueKey('voice_audio_stt_mode_on_device'),
                        leading: iconoir.ShieldCheck(
                          width: 22,
                          height: 22,
                          color: isOnDevice ? palette.primary : palette.subtext,
                        ),
                        title: l10n.trOr(
                          'voice_audio_stt_mode_on_device_title',
                          'На устройстве (приватно)',
                        ),
                        subtitle: l10n.trOr(
                          'voice_audio_stt_mode_on_device_subtitle',
                          'Расшифровка локально без отправки аудио на сервер · ~30 МБ на язык',
                        ),
                        trailing: isOnDevice
                            ? iconoir.Check(
                                width: 20,
                                height: 20,
                                color: palette.primary,
                              )
                            : null,
                        onTap: () {
                          HapticUtils.tap();
                          final bool wasOnDevice = isOnDevice;
                          unawaited(
                            SettingsService().setSttEngineMode(
                              SettingsService.sttEngineModeOnDevice,
                            ),
                          );
                          unawaited(
                            _modelManager.init(refreshCatalogFromServer: true),
                          );
                          if (!wasOnDevice &&
                              engineAvailable &&
                              _modelManager.installedPackIds.isEmpty &&
                              recommendedPack != null) {
                            WidgetsBinding.instance.addPostFrameCallback((_) {
                              if (!mounted) return;
                              unawaited(
                                OnDeviceSttPackPromptSheet.show(
                                  context,
                                  pack: recommendedPack,
                                  detectedLanguageCode: localeCode,
                                  modelManagerOverride: _modelManager,
                                ),
                              );
                            });
                          }
                        },
                      ),
                      TheavListRow(
                        key: const ValueKey('voice_audio_stt_mode_server'),
                        leading: iconoir.Globe(
                          width: 22,
                          height: 22,
                          color:
                              !isOnDevice ? palette.primary : palette.subtext,
                        ),
                        title: l10n.trOr(
                          'voice_audio_stt_mode_server_title',
                          'На сервере',
                        ),
                        subtitle: l10n.trOr(
                          'voice_audio_stt_mode_server_subtitle',
                          'Быстрая серверная расшифровка (55+ языков) · не занимает память устройства',
                        ),
                        trailing: !isOnDevice
                            ? iconoir.Check(
                                width: 20,
                                height: 20,
                                color: palette.primary,
                              )
                            : null,
                        onTap: () {
                          HapticUtils.tap();
                          unawaited(
                            SettingsService().setSttEngineMode(
                              SettingsService.sttEngineModeServer,
                            ),
                          );
                        },
                      ),
                      ValueListenableBuilder<bool>(
                        valueListenable:
                            SettingsService().liveVoiceTranscriptionNotifier,
                        builder: (context, liveStt, _) {
                          return TheavListRow(
                            key: const ValueKey('voice_audio_live_stt_tile'),
                            leading: iconoir.Microphone(
                              width: 22,
                              height: 22,
                              color:
                                  liveStt ? palette.primary : palette.subtext,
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
                              onChanged: (val) => SettingsService()
                                  .setLiveVoiceTranscription(val),
                            ),
                            onTap: () => SettingsService()
                                .setLiveVoiceTranscription(!liveStt),
                          );
                        },
                      ),
                    ],
                  ),
                  if (isOnDevice)
                    TheavInsetGroup(
                      header: l10n.trOr(
                        'voice_audio_stt_section_packs',
                        'Локальные модели (на устройстве)',
                      ),
                      footer: l10n.trOr(
                        'voice_audio_stt_packs_footer',
                        'Язык речи определяется автоматически. Если пакет для языка не скачан, приложение предложит загрузить его — аудио останется на устройстве.',
                      ),
                      children: [
                        if (!engineAvailable)
                          TheavListRow(
                            key: const ValueKey(
                              'voice_audio_stt_engine_unavailable',
                            ),
                            leading: iconoir.WarningTriangle(
                              width: 22,
                              height: 22,
                              color: theme.colorScheme.error,
                            ),
                            title: l10n.trOr(
                              'voice_audio_stt_engine_unavailable_title',
                              'Локальный движок недоступен',
                            ),
                            subtitle: _sttEngine.unavailableReason ??
                                l10n.trOr(
                                  'voice_audio_stt_engine_unavailable_subtitle',
                                  'Нативная библиотека распознавания не включена в эту сборку.',
                                ),
                          ),
                        if (recommendedPack != null)
                          _buildRecommendedPackRow(
                            context,
                            pack: recommendedPack,
                            localeCode: localeCode,
                            l10n: l10n,
                            theme: theme,
                          ),
                        TheavListRow(
                          key: const ValueKey('voice_audio_stt_manage_packs'),
                          leading: iconoir.Language(
                            width: 22,
                            height: 22,
                            color: installedCount > 0
                                ? palette.primary
                                : palette.subtext,
                          ),
                          title: l10n
                              .trOr(
                                'voice_audio_stt_all_packs_title',
                                'Все языки ({total} пакетов)',
                              )
                              .replaceAll(
                                '{total}',
                                '${_modelManager.catalog.languagePacks.length}',
                              ),
                          subtitle: installedCount > 0
                              ? l10n
                                  .trOr(
                                    'voice_audio_stt_packs_storage_summary',
                                    'Установлено: {count} · {size}',
                                  )
                                  .replaceAll('{count}', '$installedCount')
                                  .replaceAll(
                                    '{size}',
                                    formatSttBytes(totalModelBytes),
                                  )
                              : l10n.trOr(
                                  'voice_audio_stt_packs_none_installed',
                                  'Пакеты ещё не скачаны · выберите нужные языки',
                                ),
                          trailing: iconoir.NavArrowRight(
                            width: 20,
                            height: 20,
                            color: palette.subtext,
                          ),
                          onTap: () {
                            HapticUtils.tap();
                            unawaited(
                              OnDeviceSttPacksSheet.show(
                                context,
                                modelManager: _modelManager,
                              ),
                            );
                          },
                        ),
                        ValueListenableBuilder<bool>(
                          valueListenable: SettingsService()
                              .sttOnDeviceServerFallbackNotifier,
                          builder: (context, allowFallback, _) {
                            return TheavListRow(
                              key: const ValueKey(
                                'voice_audio_stt_fallback_tile',
                              ),
                              leading: iconoir.CloudDownload(
                                width: 22,
                                height: 22,
                                color: allowFallback
                                    ? palette.primary
                                    : palette.subtext,
                              ),
                              title: l10n.trOr(
                                'voice_audio_stt_fallback_title',
                                'Резервная расшифровка на сервере',
                              ),
                              subtitle: l10n.trOr(
                                'voice_audio_stt_fallback_subtitle',
                                'Отправлять аудио на сервер, если нужный языковой пакет ещё не скачан',
                              ),
                              trailing: TheavSwitch(
                                value: allowFallback,
                                onChanged: (val) => SettingsService()
                                    .setSttOnDeviceServerFallback(val),
                              ),
                              onTap: () => SettingsService()
                                  .setSttOnDeviceServerFallback(!allowFallback),
                            );
                          },
                        ),
                      ],
                    ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildRecommendedPackRow(
    BuildContext context, {
    required OnDeviceSttAsset pack,
    required String localeCode,
    required AppLocalizations l10n,
    required ThemeData theme,
  }) {
    final palette = context.theav;
    final bool installed = _modelManager.isPackInstalled(pack.id);
    final bool downloading = _modelManager.isPackDownloading(pack.id);
    final double progress = _modelManager.downloadProgressFor(pack.id) ?? 0.0;
    final String? downloadError = _modelManager.lastErrorFor(pack.id);
    final int extraCore = _modelManager.hasAllCoreAssets ? 0 : 6524866;
    final String sizeText = formatSttBytes(
      installed && _modelManager.installedBytesForPack(pack.id) > 0
          ? _modelManager.installedBytesForPack(pack.id)
          : (pack.sizeBytes + extraCore),
    );

    final String subtitle = downloading
        ? l10n
            .trOr(
              'voice_audio_stt_downloading_pct',
              'Загрузка модели… {pct}%',
            )
            .replaceAll('{pct}', '${(progress * 100).round()}')
        : (downloadError != null && downloadError.isNotEmpty && !installed
            ? l10n.trOr(
                'voice_audio_stt_pack_download_failed',
                'Ошибка загрузки — нажмите, чтобы повторить',
              )
            : (installed
                ? l10n
                    .trOr(
                      'voice_audio_stt_pack_ready_subtitle',
                      'Скачан и готов к работе · {size}',
                    )
                    .replaceAll('{size}', sizeText)
                : l10n
                    .trOr(
                      'voice_audio_stt_pack_recommended_subtitle',
                      'Рекомендуемый пакет · {size}',
                    )
                    .replaceAll('{size}', sizeText)));

    return TheavListRow(
      key: ValueKey('voice_audio_stt_recommended_${pack.id}'),
      leading: installed
          ? iconoir.CheckCircle(
              width: 22,
              height: 22,
              color: palette.primary,
            )
          : iconoir.Download(
              width: 22,
              height: 22,
              color: palette.primary,
            ),
      title: pack.displayName(localeCode),
      subtitle: subtitle,
      trailing: downloading
          ? SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(
                value: progress > 0.01 ? progress : null,
                strokeWidth: 2.4,
              ),
            )
          : installed
              ? IconButton(
                  tooltip: l10n.trOr('delete', 'Удалить'),
                  onPressed: () {
                    HapticUtils.tap();
                    unawaited(_modelManager.deletePack(pack.id));
                  },
                  icon: iconoir.Trash(
                    width: 19,
                    height: 19,
                    color: theme.colorScheme.error.withValues(alpha: 0.85),
                  ),
                )
              : FilledButton.tonal(
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                  ),
                  onPressed: () {
                    HapticUtils.tap();
                    unawaited(_modelManager.downloadPack(pack.id));
                  },
                  child: Text(l10n.trOr('download', 'Скачать')),
                ),
      onTap: downloading
          ? () {
              HapticUtils.tap();
              unawaited(_modelManager.cancelDownload(pack.id));
            }
          : (!installed
              ? () {
                  HapticUtils.tap();
                  unawaited(_modelManager.downloadPack(pack.id));
                }
              : null),
    );
  }
}

/// Computes the adaptive segment count for the microphone level meter so narrow
/// mobile screens and wide desktop settings panels render uniform crisp bars.
@visibleForTesting
int computeAdaptiveMicMeterSegmentCount(double width) {
  if (width <= 0) return 12;
  const double barW = 4.0;
  const double gap = 3.0;
  return ((width + gap) / (barW + gap)).floor().clamp(12, 120);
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

  @override
  Widget build(BuildContext context) {
    final double clamped = level.clamp(0.0, 1.0);

    return Semantics(
      label: active
          ? 'Уровень микрофона ${(clamped * 100).round()}%'
          : 'Проверка микрофона не активна',
      child: SizedBox(
        height: 14,
        width: double.infinity,
        child: ExcludeSemantics(
          child: RepaintBoundary(
            child: CustomPaint(
              painter: _MicLevelMeterPainter(
                level: clamped,
                active: active,
                trackColor: trackColor,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _MicLevelMeterPainter extends CustomPainter {
  _MicLevelMeterPainter({
    required this.level,
    required this.active,
    required this.trackColor,
  });

  final double level;
  final bool active;
  final Color trackColor;

  final Paint _barPaint = Paint()..style = PaintingStyle.fill;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    const double gap = 3.0;
    final int segmentCount = computeAdaptiveMicMeterSegmentCount(size.width);
    final double barW =
        ((size.width - (segmentCount - 1) * gap) / segmentCount).clamp(2.0, 6.0);
    final int litCount = active ? (level * segmentCount).round() : 0;
    final Radius radius = Radius.circular((barW * 0.5).clamp(1.5, 3.0));

    for (int i = 0; i < segmentCount; i++) {
      final bool isLit = i < litCount;
      if (isLit) {
        final double ratio = (i + 1) / segmentCount;
        _barPaint.color = ratio > 0.85
            ? const Color(0xFFEF4444)
            : (ratio > 0.65
                ? const Color(0xFFF59E0B)
                : const Color(0xFF22C55E));
      } else {
        _barPaint.color = trackColor;
      }
      final double x = i * (barW + gap);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x, 0, barW, size.height),
          radius,
        ),
        _barPaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _MicLevelMeterPainter oldDelegate) {
    return oldDelegate.level != level ||
        oldDelegate.active != active ||
        oldDelegate.trackColor != trackColor;
  }
}
