import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:record/record.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:theaver/l10n/app_localizations.dart';
import 'package:theaver/screens/settings/settings_search_index.dart';
import 'package:theaver/screens/settings/voice_audio_settings_screen.dart';
import 'package:theaver/services/audio_input_config_service.dart';
import 'package:theaver/services/live_stt_service.dart';
import 'package:theaver/services/settings_service.dart';

class _TestL10n extends AppLocalizations {
  _TestL10n(super.locale);

  @override
  String translate(String key, [Map<String, String>? params]) => key;
}

class _TestL10nDelegate extends LocalizationsDelegate<AppLocalizations> {
  const _TestL10nDelegate();

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<AppLocalizations> load(Locale locale) =>
      SynchronousFuture<AppLocalizations>(_TestL10n(locale));

  @override
  bool shouldReload(_TestL10nDelegate old) => false;
}

Widget _wrapScreen(
  Widget child, {
  Size size = const Size(390, 844),
  double textScale = 1.0,
}) {
  return MaterialApp(
    localizationsDelegates: const [
      _TestL10nDelegate(),
      DefaultMaterialLocalizations.delegate,
      DefaultWidgetsLocalizations.delegate,
    ],
    home: MediaQuery(
      data: MediaQueryData(
        size: size,
        textScaler: TextScaler.linear(textScale),
      ),
      child: child,
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SettingsService().init();
    await SettingsService().setAudioInputDevice(id: null, label: null);
    await SettingsService().setAudioNoiseSuppression(true);
    await SettingsService().setAudioAutoGain(true);
  });

  group('AudioInputConfigService Bluetooth guard and routing', () {
    test('classifies device labels into built-in, usb, wired, and bluetooth', () {
      expect(
        AudioInputConfigService.classifyLabel(
            'Sony WH-1000XM5 (Bluetooth telephony SCO)'),
        AudioInputDeviceType.bluetooth,
      );
      expect(
        AudioInputConfigService.classifyLabel('AirPods Pro Hands-Free'),
        AudioInputDeviceType.bluetooth,
      );
      expect(
        AudioInputConfigService.classifyLabel('HyperX SoloCast (USB device)'),
        AudioInputDeviceType.usb,
      );
      expect(
        AudioInputConfigService.classifyLabel('Wired headset (wired headset)'),
        AudioInputDeviceType.wired,
      );
      expect(
        AudioInputConfigService.classifyLabel('Phone (built-in microphone)'),
        AudioInputDeviceType.builtIn,
      );
    });

    test('default device mic disables Android BT SCO and iOS BT HFP', () async {
      final resolved = await AudioInputConfigService.resolveRecordInput(
        availableDevicesOverride: const [
          InputDevice(
            id: 'bt_1',
            label: 'AirPods Pro (Bluetooth telephony SCO)',
          ),
        ],
      );
      expect(resolved.device, isNull);
      expect(resolved.enableBluetoothSco, isFalse);

      final cfg = AudioInputConfigService.buildRecordConfig(
        encoder: AudioEncoder.pcm16bits,
        sampleRate: 48000,
        input: resolved,
      );
      expect(cfg.sampleRate, 48000);
      expect(cfg.noiseSuppress, isTrue);
      expect(cfg.autoGain, isTrue);
      expect(cfg.echoCancel, isFalse);
      expect(cfg.androidConfig.manageBluetooth, isFalse);
      expect(cfg.androidConfig.audioSource, AndroidAudioSource.mic);
      expect(cfg.androidConfig.audioManagerMode, AudioManagerMode.modeNormal);
      expect(
        cfg.iosConfig.categoryOptions,
        isNot(contains(IosAudioCategoryOption.allowBluetooth)),
      );
      expect(
        cfg.iosConfig.categoryOptions,
        contains(IosAudioCategoryOption.allowBluetoothA2DP),
      );
    });

    test('selecting Bluetooth headset explicitly enables BT SCO/HFP', () async {
      const bt = InputDevice(
        id: 'bt_42',
        label: 'Sony WF-1000XM5 (Bluetooth telephony SCO)',
      );
      await SettingsService().setAudioInputDevice(id: bt.id, label: bt.label);

      final resolved = await AudioInputConfigService.resolveRecordInput(
        availableDevicesOverride: const [bt],
      );
      expect(resolved.matchedSavedDevice, isTrue);
      expect(resolved.device?.id, 'bt_42');
      expect(resolved.enableBluetoothSco, isTrue);

      final cfg = AudioInputConfigService.buildRecordConfig(
        encoder: AudioEncoder.aacLc,
        input: resolved,
      );
      expect(cfg.androidConfig.manageBluetooth, isTrue);
      expect(
        cfg.androidConfig.audioManagerMode,
        AudioManagerMode.modeInCommunication,
      );
      expect(
        cfg.iosConfig.categoryOptions,
        contains(IosAudioCategoryOption.allowBluetooth),
      );
    });

    test('selecting USB mic routes to USB without enabling Bluetooth SCO',
        () async {
      const usb = InputDevice(id: 'usb_9', label: 'Shure MV7 (USB device)');
      await SettingsService().setAudioInputDevice(id: usb.id, label: usb.label);

      final resolved = await AudioInputConfigService.resolveRecordInput(
        availableDevicesOverride: const [usb],
      );
      expect(resolved.device?.id, 'usb_9');
      expect(resolved.enableBluetoothSco, isFalse);
    });

    test('unplugged saved mic gracefully falls back to device default',
        () async {
      await SettingsService().setAudioInputDevice(
        id: 'missing_bt',
        label: 'Old Headset (Bluetooth telephony SCO)',
      );
      final resolved = await AudioInputConfigService.resolveRecordInput(
        availableDevicesOverride: const [
          InputDevice(id: 'mic_1', label: 'Built-in Microphone'),
        ],
      );
      expect(resolved.device, isNull);
      expect(resolved.enableBluetoothSco, isFalse);
      expect(resolved.matchedSavedDevice, isFalse);
    });
  });

  group('PCM 48kHz -> 16kHz downsampler & WebRTC constraints', () {
    test('exact 3:1 downsampling reduces 48kHz PCM to 16kHz preserving DC level',
        () {
      // 300 samples at 48 kHz constant amplitude 12000 -> 100 samples at 16 kHz.
      const int inCount = 300;
      final Uint8List input = Uint8List(inCount * 2);
      final bd = ByteData.sublistView(input);
      for (int i = 0; i < inCount; i++) {
        bd.setInt16(i * 2, 12000, Endian.little);
      }

      final out = AudioInputConfigService.downsamplePcm16Mono(
        input,
        fromSampleRate: 48000,
        toSampleRate: 16000,
      );
      expect(out.length, 100 * 2);
      final outBd = ByteData.sublistView(out);
      for (int i = 0; i < 100; i++) {
        expect(outBd.getInt16(i * 2, Endian.little), closeTo(12000, 2));
      }
    });

    test('44.1kHz -> 16kHz downsampling and 16kHz passthrough work cleanly',
        () {
      const int inCount = 441;
      final Uint8List input = Uint8List(inCount * 2);
      final bd = ByteData.sublistView(input);
      for (int i = 0; i < inCount; i++) {
        bd.setInt16(i * 2, -8000, Endian.little);
      }

      final out441 = AudioInputConfigService.downsamplePcm16Mono(
        input,
        fromSampleRate: 44100,
        toSampleRate: 16000,
      );
      expect(out441.length, 160 * 2);
      final outBd = ByteData.sublistView(out441);
      expect(outBd.getInt16(10 * 2, Endian.little), closeTo(-8000, 5));

      final passthrough = AudioInputConfigService.downsamplePcm16Mono(
        input,
        fromSampleRate: 16000,
        toSampleRate: 16000,
      );
      expect(identical(passthrough, input), isTrue);
    });

    test('WebRTC audio constraints honor NS/AGC toggles and matched mic id',
        () async {
      await SettingsService().setAudioNoiseSuppression(false);
      await SettingsService().setAudioAutoGain(true);
      await SettingsService().setAudioInputDevice(
        id: 'rec_usb',
        label: 'HyperX QuadCast (USB device)',
      );

      final matched = AudioInputConfigService.matchWebRtcDeviceId(const [
        (kind: 'audiooutput', deviceId: 'spk_1', label: 'Speakers'),
        (kind: 'audioinput', deviceId: 'webrtc_hx', label: 'HyperX QuadCast'),
      ]);
      expect(matched, 'webrtc_hx');

      final constraints = AudioInputConfigService.buildWebRtcAudioConstraints(
        hiFiMusicMode: false,
        preferredWebRtcDeviceId: matched,
      );
      expect(constraints['noiseSuppression'], isFalse);
      expect(constraints['autoGainControl'], isTrue);
      expect(constraints['echoCancellation'], isTrue);
      expect(constraints['deviceId'], equals({'ideal': 'webrtc_hx'}));

      final hiFi = AudioInputConfigService.buildWebRtcAudioConstraints(
        hiFiMusicMode: true,
        preferredWebRtcDeviceId: matched,
      );
      expect(hiFi['noiseSuppression'], isFalse);
      expect(hiFi['autoGainControl'], isFalse);
      expect(hiFi['sampleRate'], 48000);
      expect(hiFi['deviceId'], equals({'ideal': 'webrtc_hx'}));
    });

    test('LiveSttService defaults to auto language for unified Whisper', () {
      expect(LiveSttService.resolveDefaultLanguage(), 'auto');
    });
  });

  group('VoiceAudioSettingsScreen & Search Index', () {
    testWidgets(
      'lists devices, switches microphone, toggles NS/AGC without overflow at 320px @ 1.3x',
      (tester) async {
        const fakeDevices = <InputDevice>[
          InputDevice(id: 'usb_1', label: 'Blue Yeti (USB device)'),
          InputDevice(
            id: 'bt_1',
            label: 'AirPods Pro (Bluetooth telephony SCO)',
          ),
        ];

        tester.view.physicalSize = const Size(320, 740);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await tester.pumpWidget(
          _wrapScreen(
            VoiceAudioSettingsScreen(
              deviceLoaderOverride: () async => fakeDevices,
            ),
            size: const Size(320, 740),
            textScale: 1.3,
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.byKey(const ValueKey('voice_audio_mic_default_tile')),
            findsOneWidget);
        expect(
            find.byKey(const ValueKey('voice_audio_mic_usb_1')), findsOneWidget);
        expect(
            find.byKey(const ValueKey('voice_audio_mic_bt_1')), findsOneWidget);

        // Select USB microphone and verify persistence.
        await tester.tap(find.byKey(const ValueKey('voice_audio_mic_usb_1')));
        await tester.pumpAndSettle();
        expect(SettingsService().audioInputDeviceId, 'usb_1');
        expect(SettingsService().audioInputDeviceLabel, 'Blue Yeti (USB device)');

        // Switch back to default device mic.
        await tester
            .tap(find.byKey(const ValueKey('voice_audio_mic_default_tile')));
        await tester.pumpAndSettle();
        expect(SettingsService().audioInputDeviceId, isNull);

        // Scroll to Discord-style mic test section.
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('voice_audio_mic_test_btn')),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.byKey(const ValueKey('voice_audio_mic_level_meter')),
            findsOneWidget);
        expect(find.byKey(const ValueKey('voice_audio_mic_test_btn')),
            findsOneWidget);

        // Scroll down and toggle Noise Suppression & Auto Gain.
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('voice_audio_noise_suppression_tile')),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(
            find.byKey(const ValueKey('voice_audio_noise_suppression_tile')));
        await tester.pumpAndSettle();
        expect(SettingsService().audioNoiseSuppression, isFalse);

        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('voice_audio_auto_gain_tile')),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester
            .tap(find.byKey(const ValueKey('voice_audio_auto_gain_tile')));
        await tester.pumpAndSettle();
        expect(SettingsService().audioAutoGain, isFalse);
        expect(tester.takeException(), isNull);
      },
    );

    test('SettingsSearchIndex discovers Voice & Audio in RU and EN', () {
      final entries = SettingsSearchIndex.defaultEntries();
      final ruMatch = entries.where(
        (e) =>
            e.id == 'voice_audio_settings' &&
            e.keywords.contains('микрофон') &&
            e.keywords.contains('шумоподавление'),
      );
      final enMatch = entries.where(
        (e) =>
            e.id == 'voice_audio_settings' &&
            e.keywords.contains('microphone') &&
            e.keywords.contains('bluetooth'),
      );
      expect(ruMatch, isNotEmpty);
      expect(enMatch, isNotEmpty);
    });

    test(
      'computeAdaptiveMicMeterSegmentCount scales proportionally for narrow and wide layouts',
      () {
        final int narrow = computeAdaptiveMicMeterSegmentCount(200);
        final int wide = computeAdaptiveMicMeterSegmentCount(640);
        expect(narrow, greaterThanOrEqualTo(12));
        expect(wide, greaterThan(narrow * 2));
        expect(computeAdaptiveMicMeterSegmentCount(0), equals(12));
        expect(computeAdaptiveMicMeterSegmentCount(5000), equals(120));
      },
    );
  });
}
