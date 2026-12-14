// ignore_for_file: depend_on_referenced_packages
import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;
import 'package:liquid_glass_easy/liquid_glass_easy.dart';
import 'package:motor/motor.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';
import 'package:theaver/l10n/app_localizations.dart';
import 'package:theaver/services/chat_service.dart';
import 'package:theaver/services/liquid_glass_provider.dart';
import 'package:theaver/services/profile_theme_provider.dart';
import 'package:theaver/services/settings_service.dart';
import 'package:theaver/services/video_note_recorder_service.dart';
import 'package:theaver/services/voice_note_recorder_service.dart';
import 'package:theaver/widgets/chat/chat_effect_layer.dart';
import 'package:theaver/widgets/chat/chat_foreground_overlay_scope.dart';
import 'package:theaver/widgets/chat/chat_input_bar.dart';
import 'package:theaver/widgets/chat/chat_scaffold.dart';
import 'package:theaver/widgets/chat/chat_snow_shelf.dart';
import 'package:theaver/widgets/chat/recording/chat_media_recording_controller.dart';
import 'package:theaver/widgets/chat/recording/chat_recording_bar_content.dart';
import 'package:theaver/widgets/chat/recording/round_video_recording_stage.dart';
import 'package:theaver/widgets/chat/recording/voice_live_transcript_stack.dart';
import 'package:theaver/widgets/chat/recording/voice_mono_ring.dart';
import 'package:theaver/widgets/chat/recording/voice_trim_waveform_bar.dart';
import 'package:theaver/widgets/message/voice_message_widget.dart';

class _TestAppLocalizations extends AppLocalizations {
  _TestAppLocalizations(super.locale);

  @override
  String translate(String key, [Map<String, String>? params]) {
    switch (key) {
      case 'chat_voice_swipe_cancel':
      case 'chat_video_note_swipe_cancel':
        return 'Slide to cancel';
      case 'chat_type_message':
        return 'Сообщение';
      case 'chat_voice_too_short':
        return 'Hold to record voice';
      case 'chat_video_note_too_short':
        return 'Hold to record video';
      case 'chat_voice_discard':
        return 'Delete';
      default:
        return key;
    }
  }
}

class _TestAppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _TestAppLocalizationsDelegate();

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<AppLocalizations> load(Locale locale) async =>
      _TestAppLocalizations(locale);

  @override
  bool shouldReload(_TestAppLocalizationsDelegate old) => false;
}

class _MockVoiceRecorder extends VoiceNoteRecorderService {
  _MockVoiceRecorder();

  bool _recording = false;
  bool _paused = false;
  bool _locked = false;
  Duration _elapsed = Duration.zero;
  final List<double> _amps = <double>[0.2, 0.55, 0.85, 0.4];
  bool cancelCalled = false;
  bool stopCalled = false;
  bool pauseCalled = false;
  bool resumeCalled = false;
  File? mockFile;
  String mockLiveFinal = '';
  String mockLivePartial = '';
  String mockLiveLang = 'ru';
  bool mockLiveActive = false;

  @override
  bool get isRecording => _recording;

  @override
  bool get isPaused => _paused;

  @override
  bool get isLocked => _locked;

  @override
  Duration get elapsed => _elapsed;

  @override
  List<double> get liveAmplitudes => List.unmodifiable(_amps);

  @override
  bool get isLiveTranscriptActive => mockLiveActive;

  @override
  String get liveTranscriptFinal => mockLiveFinal;

  @override
  String get liveTranscriptPartial => mockLivePartial;

  @override
  String get liveTranscriptText {
    if (mockLiveFinal.isNotEmpty && mockLivePartial.isNotEmpty) {
      return '$mockLiveFinal $mockLivePartial';
    }
    return mockLiveFinal.isNotEmpty ? mockLiveFinal : mockLivePartial;
  }

  @override
  String get liveTranscriptLanguage => mockLiveLang;

  @override
  bool get canResumeFromPreview => _paused;

  @override
  Future<VoiceRecordResult?> pauseToPreview() async {
    pauseCalled = true;
    _recording = false;
    _paused = true;
    final file = mockFile ??
        File('${Directory.systemTemp.path}/theaver_voice_pause_${DateTime.now().microsecondsSinceEpoch}.wav');
    if (!file.existsSync()) {
      file.writeAsBytesSync(const <int>[1, 2, 3, 4]);
    }
    final res = VoiceRecordResult(
      file: file,
      duration: _elapsed,
      waveform: List<int>.filled(36, 15),
      liveTranscript: liveTranscriptText.isNotEmpty ? liveTranscriptText : null,
      liveLanguage: mockLiveLang,
    );
    debugSetPreviewForTest(result: res, locked: true);
    return res;
  }

  @override
  Future<bool> resumeFromPausePreview() async {
    resumeCalled = true;
    _recording = true;
    _paused = false;
    _locked = true;
    notifyListeners();
    return true;
  }

  void startMock({
    Duration elapsed = const Duration(seconds: 3),
    File? file,
  }) {
    _recording = true;
    _paused = false;
    _elapsed = elapsed;
    mockFile = file;
    notifyListeners();
  }

  @override
  void setLocked(bool locked) {
    _locked = locked;
    notifyListeners();
  }

  @override
  Future<void> pauseRecording() async {
    pauseCalled = true;
    _paused = true;
    debugSetAmplitudeForTest(0.0);
    notifyListeners();
  }

  @override
  Future<void> resumeRecording() async {
    resumeCalled = true;
    _paused = false;
    notifyListeners();
  }

  @override
  Future<VoiceRecordResult?> stopForPreview() async {
    _recording = false;
    _paused = false;
    final file = mockFile ??
        File('${Directory.systemTemp.path}/theaver_voice_prev_${DateTime.now().microsecondsSinceEpoch}.wav');
    if (!file.existsSync()) {
      file.writeAsBytesSync(const <int>[1, 2, 3, 4]);
    }
    final res = VoiceRecordResult(
      file: file,
      duration: _elapsed,
      waveform: List<int>.filled(36, 14),
      liveTranscript: liveTranscriptText.isNotEmpty ? liveTranscriptText : null,
    );
    debugSetPreviewForTest(result: res, locked: true);
    return res;
  }

  @override
  Future<VoiceRecordResult?> stopRecording() async {
    stopCalled = true;
    _recording = false;
    _paused = false;
    _locked = false;
    final file = mockFile ??
        File('${Directory.systemTemp.path}/theaver_voice_send_${DateTime.now().microsecondsSinceEpoch}.wav');
    if (!file.existsSync()) {
      file.writeAsBytesSync(const <int>[1, 2, 3, 4]);
    }
    notifyListeners();
    return VoiceRecordResult(
      file: file,
      duration: _elapsed,
      waveform: List<int>.filled(36, 16),
    );
  }

  @override
  Future<void> cancelRecording() async {
    cancelCalled = true;
    _recording = false;
    _paused = false;
    _locked = false;
    _elapsed = Duration.zero;
    debugSetAmplitudeForTest(0.0);
    if (mockFile != null && mockFile!.existsSync()) {
      try {
        mockFile!.deleteSync();
      } catch (_) {}
    }
    notifyListeners();
  }
}

class _FakeCameraController extends CameraController {
  _FakeCameraController(CameraValue initialValue)
      : super(initialValue.description, ResolutionPreset.medium) {
    value = initialValue;
  }

  int buildPreviewCount = 0;

  @override
  Widget buildPreview() {
    buildPreviewCount++;
    return const SizedBox(
      key: ValueKey<String>('fake_camera_preview_texture'),
      width: 100,
      height: 100,
    );
  }
}

class _MockVideoRecorder extends VideoNoteRecorderService {
  bool _recording = false;
  bool _paused = false;
  bool _preview = false;
  Duration _elapsed = Duration.zero;
  bool cancelCalled = false;
  bool stopCalled = false;
  bool flipCalled = false;
  bool hardwareZoomActive = false;
  Completer<void>? pendingFlipCompleter;
  final List<double> setZoomCalls = <double>[];
  CameraController? mockCameraController;
  File? mockFile;

  @override
  CameraController? get cameraController => mockCameraController;

  @override
  bool get isHardwareZoomActive => hardwareZoomActive;

  @override
  double get maxSupportedZoom => 3.0;

  @override
  bool get isRecording => _recording;

  @override
  bool get isPaused => _paused;

  @override
  bool get isPreview => _preview;

  @override
  Duration get elapsed => _elapsed;

  @override
  Future<void> setZoom(double zoom, {bool notify = true}) async {
    setZoomCalls.add(zoom);
    return super.setZoom(zoom, notify: notify);
  }

  void startMock({
    Duration elapsed = const Duration(seconds: 4),
    File? file,
  }) {
    _recording = true;
    _paused = false;
    _preview = false;
    _elapsed = elapsed;
    mockFile = file;
    notifyListeners();
  }

  @override
  Future<void> flipCamera() async {
    flipCalled = true;
    if (pendingFlipCompleter != null) {
      await pendingFlipCompleter!.future;
    }
    notifyListeners();
  }

  @override
  Future<void> pauseRecording() async {
    _paused = true;
    notifyListeners();
  }

  @override
  Future<void> resumeRecording() async {
    _paused = false;
    notifyListeners();
  }

  @override
  Future<File?> stopForPreview() async {
    _recording = false;
    _preview = true;
    final file = mockFile ??
        File('${Directory.systemTemp.path}/theaver_vid_prev_${DateTime.now().microsecondsSinceEpoch}.mp4');
    if (!file.existsSync()) {
      file.writeAsBytesSync(const <int>[1, 2, 3, 4]);
    }
    notifyListeners();
    return file;
  }

  @override
  Future<File?> stopRecording() async {
    stopCalled = true;
    _recording = false;
    _preview = false;
    final file = mockFile ??
        File('${Directory.systemTemp.path}/theaver_vid_send_${DateTime.now().microsecondsSinceEpoch}.mp4');
    if (!file.existsSync()) {
      file.writeAsBytesSync(const <int>[1, 2, 3, 4]);
    }
    notifyListeners();
    return file;
  }

  @override
  Future<void> cancelRecording() async {
    cancelCalled = true;
    _recording = false;
    _paused = false;
    _preview = false;
    _elapsed = Duration.zero;
    if (mockFile != null && mockFile!.existsSync()) {
      try {
        mockFile!.deleteSync();
      } catch (_) {}
    }
    notifyListeners();
  }
}

Widget _wrapTestApp({
  required Widget child,
  ThemeData? theme,
  double width = 400,
  double textScale = 1.0,
  bool disableAnimations = false,
  bool tickerEnabled = true,
}) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<LiquidGlassProvider>(
        create: (_) => LiquidGlassProvider(),
      ),
      ChangeNotifierProvider<ProfileThemeProvider>(
        create: (_) => ProfileThemeProvider(),
      ),
    ],
    child: MaterialApp(
      theme: theme ?? ThemeData.dark(),
      localizationsDelegates: const [_TestAppLocalizationsDelegate()],
      home: TickerMode(
        enabled: tickerEnabled,
        child: MediaQuery(
          data: MediaQueryData(
            size: Size(width, 760),
            textScaler: TextScaler.linear(textScale),
            disableAnimations: disableAnimations,
          ),
          child: Scaffold(
            body: Center(
              child: SizedBox(width: width, child: child),
            ),
          ),
        ),
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await SettingsService().init();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => Directory.systemTemp.path,
    );
  });

  group('VoiceMonoRing tests', () {
    test('shouldRepaint strictly compares immutable VoiceMonoRingScene', () {
      final motion = VoiceMonoRingMotion();
      const sceneA = VoiceMonoRingScene(
        frontColor: Colors.white,
        midColor: Colors.blue,
        backColor: Colors.grey,
        baseRadius: 28,
        maxRadius: 48,
        reducedMotion: false,
      );
      const sceneB = VoiceMonoRingScene(
        frontColor: Colors.white,
        midColor: Colors.blue,
        backColor: Colors.grey,
        baseRadius: 28,
        maxRadius: 48,
        reducedMotion: false,
      );
      const sceneC = VoiceMonoRingScene(
        frontColor: Colors.amber,
        midColor: Colors.orange,
        backColor: Colors.brown,
        baseRadius: 28,
        maxRadius: 48,
        reducedMotion: false,
      );

      final painterA = VoiceMonoRingPainter(scene: sceneA, motion: motion);
      final painterB = VoiceMonoRingPainter(scene: sceneB, motion: motion);
      final painterC = VoiceMonoRingPainter(scene: sceneC, motion: motion);

      expect(painterA.shouldRepaint(painterB), isFalse);
      expect(painterA.shouldRepaint(painterC), isTrue);
      motion.dispose();
    });

    testWidgets(
      'VoiceMonoRingView stops ticker cleanly when inactive, paused in background, TickerMode off, and reducedMotion on',
      (WidgetTester tester) async {
        final amp = ValueNotifier<double>(0.6);
        addTearDown(amp.dispose);

        Widget buildRing({
          required bool active,
          bool disableAnimations = false,
          bool tickerEnabled = true,
          ThemeData? theme,
        }) {
          return _wrapTestApp(
            theme: theme ?? ThemeData.dark(),
            disableAnimations: disableAnimations,
            tickerEnabled: tickerEnabled,
            child: VoiceMonoRingView(
              amplitudeListenable: amp,
              accentColor: const Color(0xFF4CA7F8),
              isDark: (theme?.brightness ?? Brightness.dark) == Brightness.dark,
              active: active,
            ),
          );
        }

        // 1. Active in Dark theme -> ticker running
        await tester.pumpWidget(buildRing(active: true, theme: ThemeData.dark()));
        await tester.pump(const Duration(milliseconds: 60));
        final state = tester.state<VoiceMonoRingViewState>(
          find.byType(VoiceMonoRingView),
        );
        expect(state.debugIsTickerActive, isTrue);

        // 2. App backgrounded -> ticker stops
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        await tester.pump();
        expect(state.debugIsTickerActive, isFalse);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await tester.pump();
        expect(state.debugIsTickerActive, isTrue);

        // 3. Reduced motion -> ticker stops even when active, static rings paint in Light theme cleanly
        await tester.pumpWidget(
          buildRing(
            active: true,
            disableAnimations: true,
            theme: ThemeData.light(),
          ),
        );
        await tester.pump();
        expect(state.debugIsTickerActive, isFalse);

        // 4. Re-enable animations, then TickerMode(false) -> stops
        await tester.pumpWidget(
          buildRing(active: true, disableAnimations: false, tickerEnabled: false),
        );
        await tester.pump();
        expect(state.debugIsTickerActive, isFalse);

        // 5. Re-enable TickerMode, then deactivate -> decays to 0 and stops ticker
        await tester.pumpWidget(
          buildRing(active: true, tickerEnabled: true),
        );
        await tester.pump(const Duration(milliseconds: 80));
        await tester.pumpWidget(
          buildRing(active: false, tickerEnabled: true),
        );
        await tester.pump(const Duration(milliseconds: 260));
        expect(state.debugIsTickerActive, isFalse);
      },
    );
  });

  group('ChatMediaRecordingController lifecycle & state transitions', () {
    testWidgets(
      'handles Hold -> TooShort discard, Locked -> Background auto-pause, and dispose auto-cancel',
      (WidgetTester tester) async {
        final voice = _MockVoiceRecorder();
        final video = _MockVideoRecorder();
        bool voiceTooShortFired = false;
        VoiceRecordResult? sentVoice;

        final tempShort = File(
          '${Directory.systemTemp.path}/theaver_ctrl_short_${DateTime.now().microsecondsSinceEpoch}.wav',
        )..writeAsStringSync('x');
        final tempDispose = File(
          '${Directory.systemTemp.path}/theaver_ctrl_disp_${DateTime.now().microsecondsSinceEpoch}.wav',
        )..writeAsStringSync('x');

        final controller = ChatMediaRecordingController(
          voiceRecorder: voice,
          videoRecorder: video,
          onVoiceTooShort: () => voiceTooShortFired = true,
          onSendVoice: (r) async => sentVoice = r,
        );

        // Short release (< 1s) discards & deletes temp file
        voice.startMock(
          elapsed: const Duration(milliseconds: 350),
          file: tempShort,
        );
        controller.beginVoiceHolding();
        expect(controller.isHolding, isTrue);
        controller.handlePointerUp();
        await tester.pump();
        expect(voiceTooShortFired, isTrue);
        expect(controller.isActive, isFalse);
        expect(tempShort.existsSync(), isFalse);
        expect(sentVoice, isNull);

        // App paused while Holding -> auto-locks & pauses
        voice.startMock(
          elapsed: const Duration(seconds: 3),
          file: tempDispose,
        );
        controller.beginVoiceHolding();
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        await tester.pump();
        expect(controller.isLocked, isTrue);
        expect(voice.pauseCalled, isTrue);
        expect(voice.isPaused, isTrue);

        // Dispose cancels active un-sent recording
        controller.dispose();
        await tester.pump();
        expect(voice.cancelCalled, isTrue);
        expect(tempDispose.existsSync(), isFalse);

        voice.dispose();
        video.dispose();
      },
    );
  });

  group('ChatInputBar In-Place Morphing & Narrow Overflow Tests', () {
    testWidgets(
      'keeps constant 1-row capsule height across Idle, Voice Hold/Locked/Preview, and Video Hold/Locked/Preview without overflow at 360px x 1.3 textScale',
      (WidgetTester tester) async {
        final voice = _MockVoiceRecorder();
        final video = _MockVideoRecorder();
        final textCtrl = TextEditingController();
        final controller = ChatMediaRecordingController(
          voiceRecorder: voice,
          videoRecorder: video,
          onSendVoice: (_) async {},
          onSendVideo: (_) async {},
        );
        addTearDown(() async {
          textCtrl.dispose();
          controller.dispose();
          voice.dispose();
          video.dispose();
        });

        await tester.pumpWidget(
          _wrapTestApp(
            width: 360,
            textScale: 1.3,
            child: ChatInputBar(
              controller: textCtrl,
              recordingController: controller,
              onAttach: () {},
              onEmoji: () {},
              onSend: () {},
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final idleHeight = tester.getSize(find.byType(ChatInputBar)).height;

        // 1. Voice Hold: 3D ring active, Lock pill visible, exact same bar height
        voice.startMock(elapsed: const Duration(seconds: 2));
        controller.beginVoiceHolding();
        await tester.pump(const Duration(milliseconds: 220));
        expect(tester.takeException(), isNull);
        expect(find.byType(VoiceMonoRingView), findsOneWidget);
        expect(find.byType(iconoir.Lock), findsOneWidget);
        expect(
          tester.getSize(find.byType(ChatInputBar)).height,
          closeTo(idleHeight, 1.5),
        );

        // 2. Voice Locked: 3D ring active (compact), Trash/Pause/Preview/Send visible, 1 row
        controller.lock();
        await tester.pump(const Duration(milliseconds: 220));
        expect(tester.takeException(), isNull);
        expect(find.byType(VoiceMonoRingView), findsOneWidget);
        expect(find.byType(iconoir.Trash), findsOneWidget);
        expect(find.byType(iconoir.SendSolid), findsOneWidget);
        expect(
          tester.getSize(find.byType(ChatInputBar)).height,
          closeTo(idleHeight, 1.5),
        );

        // 3. Voice Paused -> VoiceMonoRingView inactive & ticker stops
        await controller.togglePause();
        await tester.pump(const Duration(milliseconds: 260));
        final ringAfterPause = tester.widget<VoiceMonoRingView>(
          find.byType(VoiceMonoRingView),
        );
        expect(ringAfterPause.active, isFalse);

        // 4. Voice Preview -> 1 row, interactive scrubber + timer
        voice.debugSetPreviewForTest(
          result: VoiceRecordResult(
            file: File('${Directory.systemTemp.path}/theaver_dummy_prev.wav'),
            duration: const Duration(seconds: 6),
            waveform: List<int>.filled(36, 15),
          ),
        );
        controller.debugEnterMode(
          mode: ChatRecordingMode.voice,
          phase: ChatRecordingPhase.preview,
        );
        await tester.pump(const Duration(milliseconds: 220));
        expect(tester.takeException(), isNull);
        expect(
          tester.getSize(find.byType(ChatInputBar)).height,
          closeTo(idleHeight, 1.5),
        );
        expect(find.text('0:06'), findsOneWidget);

        // 5. Video Hold -> NO VoiceMonoRingView, same 1-row height
        video.startMock(elapsed: const Duration(seconds: 3));
        controller.beginVideoHolding();
        await tester.pump(const Duration(milliseconds: 220));
        expect(tester.takeException(), isNull);
        expect(find.byType(VoiceMonoRingView), findsNothing);
        expect(
          tester.getSize(find.byType(ChatInputBar)).height,
          closeTo(idleHeight, 1.5),
        );

        // 6. Video Locked -> Trash, Flip, Pause, Preview, Send in 1 row
        controller.lock();
        await tester.pump(const Duration(milliseconds: 220));
        expect(tester.takeException(), isNull);
        expect(find.byType(VoiceMonoRingView), findsNothing);
        expect(find.byType(iconoir.Trash), findsOneWidget);
        expect(find.byType(iconoir.Refresh), findsOneWidget);
        expect(find.byType(iconoir.SendSolid), findsOneWidget);
        expect(
          tester.getSize(find.byType(ChatInputBar)).height,
          closeTo(idleHeight, 1.5),
        );

        // 7. Video Preview -> Trash + Telegram-style VoiceTrimWaveformBar + Send in 1 row
        await video.stopForPreview();
        controller.debugEnterMode(
          mode: ChatRecordingMode.video,
          phase: ChatRecordingPhase.preview,
        );
        await tester.pump(const Duration(milliseconds: 220));
        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const ValueKey<String>('video_trim_waveform_bar')),
          findsOneWidget,
        );
        expect(
          tester.getSize(find.byType(ChatInputBar)).height,
          closeTo(idleHeight, 1.5),
        );
      },
    );

    testWidgets(
      'keeps GestureDetector continuous from Idle -> Hold -> Swipe Up (Lock) and Idle -> Hold -> Swipe Left (Cancel)',
      (WidgetTester tester) async {
        final voice = _MockVoiceRecorder();
        final video = _MockVideoRecorder();
        final textCtrl = TextEditingController();
        late ChatMediaRecordingController controller;
        controller = ChatMediaRecordingController(
          voiceRecorder: voice,
          videoRecorder: video,
          onSendVoice: (_) async {},
        );
        addTearDown(() async {
          textCtrl.dispose();
          controller.dispose();
          voice.dispose();
          video.dispose();
        });

        await tester.pumpWidget(
          _wrapTestApp(
            child: ChatInputBar(
              controller: textCtrl,
              recordingController: controller,
              onAttach: () {},
              onEmoji: () {},
              onStartVoiceRecord: () {
                voice.startMock(elapsed: const Duration(seconds: 2));
                controller.beginVoiceHolding();
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        final btnFinder = find.byKey(
          const ValueKey<String>('input_unified_action_button'),
        );
        final center = tester.getCenter(btnFinder);

        // 1. Long-press + drag UP past lock threshold -> stays locked even after pointer up
        final TestGesture lockGesture = await tester.startGesture(center);
        await tester.pump(const Duration(milliseconds: 600));
        expect(controller.isHolding, isTrue);
        await lockGesture.moveBy(const Offset(0, -85));
        await tester.pump(const Duration(milliseconds: 100));
        expect(controller.isLocked, isTrue);
        await lockGesture.up();
        await tester.pump(const Duration(milliseconds: 100));
        expect(controller.isLocked, isTrue);

        // Reset via cancel
        await controller.cancel();
        await tester.pump(const Duration(milliseconds: 100));
        expect(controller.isActive, isFalse);

        // 2. Long-press + drag LEFT past cancel threshold -> cancels smoothly
        final TestGesture cancelGesture = await tester.startGesture(center);
        await tester.pump(const Duration(milliseconds: 600));
        expect(controller.isHolding, isTrue);
        await cancelGesture.moveBy(const Offset(-100, 0));
        await tester.pump(const Duration(milliseconds: 100));
        await cancelGesture.up();
        await tester.pump(const Duration(milliseconds: 100));
        expect(controller.isActive, isFalse);
        expect(voice.cancelCalled, isTrue);
      },
    );

    testWidgets(
      'renders VoiceLiveTranscriptCard and ReplyPreviewBar inside ChatInputBar without duplication, and sends as text',
      (WidgetTester tester) async {
        final voice = _MockVoiceRecorder();
        final video = _MockVideoRecorder();
        final textCtrl = TextEditingController();
        String? sentTranscript;
        final controller = ChatMediaRecordingController(
          voiceRecorder: voice,
          videoRecorder: video,
          onSendVoiceAsText: (txt) async => sentTranscript = txt,
        );
        addTearDown(() async {
          textCtrl.dispose();
          controller.dispose();
          voice.dispose();
          video.dispose();
        });

        voice.debugSetPreviewForTest(
          result: VoiceRecordResult(
            file: File('${Directory.systemTemp.path}/theaver_stt_prev.wav'),
            duration: const Duration(seconds: 5),
            waveform: List<int>.filled(36, 12),
            liveTranscript: 'Привет, как дела?',
          ),
        );
        controller.debugEnterMode(
          mode: ChatRecordingMode.voice,
          phase: ChatRecordingPhase.preview,
        );

        final replyMsg = Message(
          id: 'r1',
          chatId: 'chat_reply_1',
          senderId: 'u2',
          senderName: 'Алиса',
          content: 'Отправь голосовое',
          messageType: 'text',
          isEdited: false,
          createdAt: DateTime(2026, 1, 1).toIso8601String(),
        );

        await tester.pumpWidget(
          _wrapTestApp(
            width: 360,
            child: ChatInputBar(
              controller: textCtrl,
              recordingController: controller,
              replyToMessage: replyMsg,
              onCancelReply: () {},
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 220));

        // Single ReplyPreviewBar preserved & VoiceLiveTranscriptCard shown
        expect(find.text('Алиса'), findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('voice_live_transcript_card')),
          findsOneWidget,
        );
        expect(find.textContaining('Привет, как дела?'), findsOneWidget);

        await tester.tap(
          find.byKey(const ValueKey<String>('voice_live_stt_send_text_btn')),
        );
        await tester.pumpAndSettle();
        expect(sentTranscript, equals('Привет, как дела?'));
        expect(controller.isActive, isFalse);
      },
    );
  });

  group('RoundVideoRecordingStage z-order and timer placement tests', () {
    testWidgets(
      'keeps ChatInputBar clickable above dimmed RoundVideoRecordingStage and moves timer badge above circle in Locked',
      (WidgetTester tester) async {
        final voice = _MockVoiceRecorder();
        final video = _MockVideoRecorder();
        final textCtrl = TextEditingController();
        final controller = ChatMediaRecordingController(
          voiceRecorder: voice,
          videoRecorder: video,
          onSendVideo: (_) async {},
        );
        addTearDown(() async {
          textCtrl.dispose();
          controller.dispose();
          voice.dispose();
          video.dispose();
        });

        video.startMock(elapsed: const Duration(seconds: 7));
        controller.beginVideoHolding();

        await tester.pumpWidget(
          _wrapTestApp(
            child: SizedBox(
              height: 680,
              child: ListenableBuilder(
                listenable: controller,
                builder: (context, _) => Stack(
                  children: [
                    if (controller.isVideoActive)
                      Positioned.fill(
                        child: RoundVideoRecordingStage(controller: controller),
                      ),
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: ChatInputBar(
                        controller: textCtrl,
                        recordingController: controller,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 240));

        // Hold: top stage timer is NOT shown above circle (lives in bottom bar)
        expect(
          find.byKey(const ValueKey<String>('video_stage_top_timer')),
          findsNothing,
        );
        expect(
          find.descendant(
            of: find.byType(ChatInputBar),
            matching: find.text('0:07'),
          ),
          findsOneWidget,
        );

        // Lock: top stage timer IS shown above circle; bottom bar shows controls + flip works above backdrop
        controller.lock();
        await tester.pump(const Duration(milliseconds: 240));
        expect(
          find.byKey(const ValueKey<String>('video_stage_top_timer')),
          findsOneWidget,
        );
        expect(find.byType(iconoir.Refresh), findsOneWidget);

        // Tapping Flip inside ChatInputBar reaches handler above RoundVideoRecordingStage
        await tester.tap(find.byType(iconoir.Refresh));
        await tester.pump();
        expect(video.flipCalled, isTrue);

        // Cycling zoom badge works cleanly with smooth 220ms interpolation
        expect(find.text('1.0x'), findsOneWidget);
        await tester.tap(find.text('1.0x'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 240));
        expect(find.text('2.0x'), findsOneWidget);
      },
    );

    testWidgets(
      'keeps circular viewfinder vertically stationary on drag up, Lock, and Preview',
      (WidgetTester tester) async {
        final voice = _MockVoiceRecorder();
        final video = _MockVideoRecorder();
        final controller = ChatMediaRecordingController(
          voiceRecorder: voice,
          videoRecorder: video,
          onSendVideo: (_) async {},
        );
        addTearDown(() async {
          controller.dispose();
          voice.dispose();
          video.dispose();
        });

        video.startMock(elapsed: const Duration(seconds: 4));
        controller.beginVideoHolding();

        await tester.pumpWidget(
          _wrapTestApp(
            child: SizedBox(
              height: 680,
              child: RoundVideoRecordingStage(controller: controller),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 240));

        final circleFinder = find.byKey(
          const ValueKey<String>('video_stage_circle'),
        );
        final rectHoldZero = tester.getRect(circleFinder);

        // Dragging vertically up before lock must NOT shift the circle upwards
        controller.updateDragOffset(const Offset(0, -65));
        await tester.pump(const Duration(milliseconds: 100));
        final rectHoldDrag = tester.getRect(circleFinder);
        expect(rectHoldDrag.top, closeTo(rectHoldZero.top, 0.1));
        expect(rectHoldDrag.bottom, closeTo(rectHoldZero.bottom, 0.1));

        // Locking must NOT shift the circle upwards
        controller.lock();
        await tester.pump(const Duration(milliseconds: 240));
        final rectLocked = tester.getRect(circleFinder);
        expect(rectLocked.top, closeTo(rectHoldZero.top, 0.1));
        expect(rectLocked.bottom, closeTo(rectHoldZero.bottom, 0.1));

        // Entering Preview keeps the exact same circle vertical position
        await video.stopForPreview();
        controller.debugEnterMode(
          mode: ChatRecordingMode.video,
          phase: ChatRecordingPhase.preview,
        );
        await tester.pump(const Duration(milliseconds: 240));
        final rectPreview = tester.getRect(circleFinder);
        expect(rectPreview.top, closeTo(rectHoldZero.top, 0.1));
        expect(rectPreview.bottom, closeTo(rectHoldZero.bottom, 0.1));
      },
    );

    testWidgets(
      'avoids double zoom by keeping digital Transform.scale at 1.0 when hardware zoom is active and 2.0 when digital-only',
      (WidgetTester tester) async {
        final voice = _MockVoiceRecorder();
        final video = _MockVideoRecorder()..hardwareZoomActive = true;
        final controller = ChatMediaRecordingController(
          voiceRecorder: voice,
          videoRecorder: video,
          onSendVideo: (_) async {},
        );
        addTearDown(() async {
          controller.dispose();
          voice.dispose();
          video.dispose();
        });

        video.startMock(elapsed: const Duration(seconds: 4));
        controller.beginVideoHolding();
        controller.lock();
        controller.setVideoZoom(2.0);

        await tester.pumpWidget(
          _wrapTestApp(
            child: SizedBox(
              height: 680,
              child: RoundVideoRecordingStage(controller: controller),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 240));

        Transform hwTransform = tester.widget<Transform>(
          find.byKey(const ValueKey<String>('video_stage_digital_zoom')),
        );
        expect(hwTransform.transform.getMaxScaleOnAxis(), closeTo(1.0, 0.001));

        // Desktop / Web digital-only mode still applies single zoom scale
        video.hardwareZoomActive = false;
        video.notifyListeners();
        await tester.pump(const Duration(milliseconds: 60));

        hwTransform = tester.widget<Transform>(
          find.byKey(const ValueKey<String>('video_stage_digital_zoom')),
        );
        expect(hwTransform.transform.getMaxScaleOnAxis(), closeTo(2.0, 0.001));
      },
    );

    testWidgets(
      'ChatScaffold places falling chat effects & background snow caps below modalBackdropOverlay and bottom input above it',
      (WidgetTester tester) async {
        final voice = _MockVoiceRecorder();
        final video = _MockVideoRecorder();
        final textCtrl = TextEditingController();
        final controller = ChatMediaRecordingController(
          voiceRecorder: voice,
          videoRecorder: video,
          onSendVideo: (_) async {},
        );
        addTearDown(() async {
          textCtrl.dispose();
          controller.dispose();
          voice.dispose();
          video.dispose();
        });

        video.startMock(elapsed: const Duration(seconds: 4));
        controller.beginVideoHolding();

        await tester.pumpWidget(
          _wrapTestApp(
            child: SizedBox(
              height: 700,
              child: ChatScaffold(
                effectChatType: 'private',
                enableChatEffects: true,
                body: const SizedBox.expand(),
                modalBackdropOverlay: RoundVideoRecordingStage(
                  controller: controller,
                ),
                floatingBottomOverlay: Align(
                  alignment: Alignment.bottomCenter,
                  child: ChatInputBar(
                    controller: textCtrl,
                    recordingController: controller,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 220));

        final stack = tester.widget<Stack>(
          find.ancestor(
            of: find.byType(RoundVideoRecordingStage),
            matching: find.byType(Stack),
          ).first,
        );

        int aboveEffectsIdx = -1;
        int lowerSnowOverlayIdx = -1;
        int stageIdx = -1;
        int floatingBottomIdx = -1;
        int upperSnowOverlayIdx = -1;
        int foregroundOverlayIdx = -1;

        for (int i = 0; i < stack.children.length; i++) {
          final child = stack.children[i];
          if (child is! Positioned) continue;
          final inner = child.child;
          if (inner is ChatEffectLayer && inner.layer == 'above_messages') {
            aboveEffectsIdx = i;
          } else if (inner is ChatSnowShelfOverlay) {
            if (inner.minZIndex == 10) {
              upperSnowOverlayIdx = i;
            } else {
              lowerSnowOverlayIdx = i;
            }
          } else if (inner is RoundVideoRecordingStage) {
            stageIdx = i;
          } else if (inner is Align) {
            floatingBottomIdx = i;
          } else if (inner is ChatForegroundOverlayLayer) {
            foregroundOverlayIdx = i;
          }
        }

        expect(aboveEffectsIdx, greaterThan(-1));
        expect(lowerSnowOverlayIdx, greaterThan(aboveEffectsIdx));
        expect(stageIdx, greaterThan(lowerSnowOverlayIdx));
        expect(floatingBottomIdx, greaterThan(stageIdx));
        expect(upperSnowOverlayIdx, greaterThan(floatingBottomIdx));
        expect(foregroundOverlayIdx, greaterThan(upperSnowOverlayIdx));
      },
    );

    testWidgets(
      'smoothly interpolates zoom on badge tap & rapid double-tap, avoids double scaling with hardware zoom, and snaps cleanly under reduced motion',
      (WidgetTester tester) async {
        final voice = _MockVoiceRecorder();
        final video = _MockVideoRecorder()..hardwareZoomActive = false;
        final controller = ChatMediaRecordingController(
          voiceRecorder: voice,
          videoRecorder: video,
          onSendVideo: (_) async {},
        );
        addTearDown(() async {
          controller.dispose();
          voice.dispose();
          video.dispose();
        });

        video.startMock(elapsed: const Duration(seconds: 4));
        controller.beginVideoHolding();
        controller.lock();

        await tester.pumpWidget(
          _wrapTestApp(
            child: SizedBox(
              height: 680,
              child: RoundVideoRecordingStage(controller: controller),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 240));

        // Tap 1.0x -> smoothly interpolates through intermediate values toward 2.0x
        await tester.tap(find.text('1.0x'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        expect(controller.videoZoom, greaterThan(1.05));
        expect(controller.videoZoom, lessThan(1.95));

        // Double-tap mid-transition advances target to 3.0x smoothly
        controller.cycleVideoZoom();
        expect(controller.targetVideoZoom, closeTo(3.0, 0.001));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
        expect(controller.videoZoom, closeTo(3.0, 0.01));
        expect(find.text('3.0x'), findsOneWidget);

        // Hardware zoom active: digital Transform.scale stays 1.0 while recorder receives smooth steps
        video.setZoomCalls.clear();
        video.hardwareZoomActive = true;
        await tester.tap(find.text('3.0x')); // cycles back to 1.0x
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 80));
        await tester.pump(const Duration(milliseconds: 200));
        expect(controller.videoZoom, closeTo(1.0, 0.01));
        expect(video.setZoomCalls.length, greaterThanOrEqualTo(2));
        expect(video.setZoomCalls.last, closeTo(1.0, 0.01));
        final hwTransform = tester.widget<Transform>(
          find.byKey(const ValueKey<String>('video_stage_digital_zoom')),
        );
        expect(hwTransform.transform.getMaxScaleOnAxis(), closeTo(1.0, 0.001));

        // Continuous pinch-tracking updates across frames advance smoothly without stalling
        video.hardwareZoomActive = false;
        controller.animateVideoZoomTo(1.4, gestureTracking: true);
        await tester.pump();
        controller.animateVideoZoomTo(1.9, gestureTracking: true);
        await tester.pump(const Duration(milliseconds: 16));
        final pinchStep1 = controller.videoZoom;
        controller.animateVideoZoomTo(2.4, gestureTracking: true);
        await tester.pump(const Duration(milliseconds: 16));
        expect(pinchStep1, greaterThan(1.05));
        expect(controller.videoZoom, greaterThan(pinchStep1));
        for (int i = 0; i < 16; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(controller.videoZoom, closeTo(2.4, 0.01));
        controller.setVideoZoom(1.0);
        await tester.pump();

        // Reduced motion: immediate snap without ticker frames
        await tester.pumpWidget(
          _wrapTestApp(
            disableAnimations: true,
            child: SizedBox(
              height: 680,
              child: RoundVideoRecordingStage(controller: controller),
            ),
          ),
        );
        await tester.pump();
        controller.cycleVideoZoom();
        await tester.pump();
        expect(controller.videoZoom, closeTo(2.0, 0.01));
      },
    );

    testWidgets(
      'transitions camera flip through Gaussian blur without 3D spin or spinner flash, holds while pending, and skips under reduced motion',
      (WidgetTester tester) async {
        final voice = _MockVoiceRecorder();
        final video = _MockVideoRecorder();
        final controller = ChatMediaRecordingController(
          voiceRecorder: voice,
          videoRecorder: video,
          onSendVideo: (_) async {},
        );
        addTearDown(() async {
          controller.dispose();
          voice.dispose();
          video.dispose();
        });

        video.startMock(elapsed: const Duration(seconds: 4));
        controller.beginVideoHolding();
        controller.lock();

        await tester.pumpWidget(
          _wrapTestApp(
            child: SizedBox(
              height: 680,
              child: RoundVideoRecordingStage(controller: controller),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 240));

        // Start async flip and pause mid-flip
        video.pendingFlipCompleter = Completer<void>();
        unawaited(controller.flipCamera());
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 90));

        expect(
          find.byKey(const ValueKey<String>('video_stage_flip_blur')),
          findsOneWidget,
        );
        // Must not show loading spinner flash inside circle during camera flip
        expect(
          find.descendant(
            of: find.byKey(const ValueKey<String>('video_stage_circle')),
            matching: find.byType(CircularProgressIndicator),
          ),
          findsNothing,
        );
        // Must not apply perspective 3D rotateY spin
        final transformsInCircle = tester.widgetList<Transform>(
          find.descendant(
            of: find.byKey(const ValueKey<String>('video_stage_circle')),
            matching: find.byType(Transform),
          ),
        );
        for (final t in transformsInCircle) {
          expect(t.transform.entry(3, 2), closeTo(0.0, 1e-6));
        }

        // Advance past peak blur while flip is still pending -> blur remains active
        await tester.pump(const Duration(milliseconds: 120));
        expect(
          find.byKey(const ValueKey<String>('video_stage_flip_blur')),
          findsOneWidget,
        );

        // Complete flip -> waits brief stabilize delay + smoothly clears blur
        video.pendingFlipCompleter!.complete();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 70));
        await tester.pump(const Duration(milliseconds: 260));
        await tester.pump();
        expect(
          find.byKey(const ValueKey<String>('video_stage_flip_blur')),
          findsNothing,
        );

        // Mid-flip switch to reduced motion immediately clears active blur
        video.pendingFlipCompleter = Completer<void>();
        unawaited(controller.flipCamera());
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 90));
        expect(
          find.byKey(const ValueKey<String>('video_stage_flip_blur')),
          findsOneWidget,
        );
        await tester.pumpWidget(
          _wrapTestApp(
            disableAnimations: true,
            child: SizedBox(
              height: 680,
              child: RoundVideoRecordingStage(controller: controller),
            ),
          ),
        );
        await tester.pump();
        expect(
          find.byKey(const ValueKey<String>('video_stage_flip_blur')),
          findsNothing,
        );
        video.pendingFlipCompleter!.complete();
        await tester.pump();
        video.pendingFlipCompleter = null;

        // Reduced motion: blur overlay stays unmounted on flip
        await controller.flipCamera();
        await tester.pump();
        expect(
          find.byKey(const ValueKey<String>('video_stage_flip_blur')),
          findsNothing,
        );
      },
    );

    testWidgets(
      'renders enlarging 80px voice action button, larger VoiceMonoRingView, and lock pill inside ChatForegroundOverlayLayer above snow caps with continuous gestures',
      (WidgetTester tester) async {
        final voice = _MockVoiceRecorder();
        final video = _MockVideoRecorder();
        final textCtrl = TextEditingController();
        bool voiceSent = false;
        final controller = ChatMediaRecordingController(
          voiceRecorder: voice,
          videoRecorder: video,
          onSendVoice: (_) async {
            voiceSent = true;
          },
        );
        addTearDown(() async {
          textCtrl.dispose();
          controller.dispose();
          voice.dispose();
          video.dispose();
        });

        await tester.pumpWidget(
          _wrapTestApp(
            child: SizedBox(
              height: 700,
              child: ChatScaffold(
                effectChatType: 'private',
                enableChatEffects: true,
                body: const SizedBox.expand(),
                floatingBottomOverlay: Align(
                  alignment: Alignment.bottomCenter,
                  child: ChatInputBar(
                    controller: textCtrl,
                    recordingController: controller,
                    onStartVoiceRecord: () {
                      voice.startMock(elapsed: const Duration(seconds: 3));
                      controller.beginVoiceHolding();
                    },
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final layerFinder = find.byType(ChatForegroundOverlayLayer);
        expect(layerFinder, findsOneWidget);

        // Idle button sits inside ChatForegroundOverlayLayer and starts at 38x38
        final btnFinder = find.descendant(
          of: layerFinder,
          matching: find.byKey(const ValueKey<String>('input_unified_action_button')),
        );
        expect(btnFinder, findsOneWidget);
        expect(
          find.byKey(const ValueKey<String>('input_unified_action_button')),
          findsOneWidget,
        );
        expect(tester.getSize(btnFinder).width, closeTo(38.0, 0.5));

        final center = tester.getCenter(btnFinder);
        final TestGesture gesture = await tester.startGesture(center);
        await tester.pump(const Duration(milliseconds: 600));
        expect(controller.isHolding, isTrue);

        // Wait for 220ms easeOutBack enlarge animation
        await tester.pump(const Duration(milliseconds: 250));
        expect(tester.getSize(btnFinder).width, closeTo(80.0, 0.5));
        expect(tester.getSize(btnFinder).height, closeTo(80.0, 0.5));

        // 3D ring and lock pill render inside ChatForegroundOverlayLayer (above snow) without duplicates
        final ringFinder = find.descendant(
          of: layerFinder,
          matching: find.byType(VoiceMonoRingView),
        );
        expect(ringFinder, findsOneWidget);
        expect(find.byType(VoiceMonoRingView), findsOneWidget);
        final ringWidget = tester.widget<VoiceMonoRingView>(ringFinder);
        expect(ringWidget.size, equals(192.0));
        expect(ringWidget.baseRadius, equals(46.0));
        expect(ringWidget.maxRadius, equals(72.0));
        expect(
          find.descendant(
            of: layerFinder,
            matching: find.byKey(const ValueKey<String>('input_lock_pill_slot')),
          ),
          findsOneWidget,
        );

        // Continuous swipe UP to Lock -> release -> tap to send
        await gesture.moveBy(const Offset(0, -85));
        await tester.pump(const Duration(milliseconds: 100));
        expect(controller.isLocked, isTrue);
        await gesture.up();
        await tester.pump(const Duration(milliseconds: 220));
        expect(tester.getSize(btnFinder).width, closeTo(40.0, 0.5));

        await tester.tap(btnFinder);
        await tester.pumpAndSettle();
        expect(voiceSent, isTrue);
        expect(controller.isActive, isFalse);
      },
    );

    testWidgets(
      'preserves continuous long-press swipe-to-lock for round video when ChatScaffold mounts modalBackdropOverlay mid-gesture',
      (WidgetTester tester) async {
        SharedPreferences.setMockInitialValues(<String, Object>{
          'chat_input_media_mode': 'video',
        });
        final voice = _MockVoiceRecorder();
        final video = _MockVideoRecorder();
        final textCtrl = TextEditingController();
        bool videoSent = false;
        final controller = ChatMediaRecordingController(
          voiceRecorder: voice,
          videoRecorder: video,
          onSendVideo: (_) async {
            videoSent = true;
          },
        );
        addTearDown(() async {
          textCtrl.dispose();
          controller.dispose();
          voice.dispose();
          video.dispose();
        });

        await tester.pumpWidget(
          _wrapTestApp(
            child: ListenableBuilder(
              listenable: controller,
              builder: (context, _) {
                final bool isVideoRec = controller.isVideoActive;
                return SizedBox(
                  height: 700,
                  child: ChatScaffold(
                    effectChatType: 'private',
                    enableChatEffects: true,
                    modalBackdropOverlay: isVideoRec
                        ? RoundVideoRecordingStage(controller: controller)
                        : null,
                    body: const SizedBox.expand(),
                    floatingBottomOverlay: Align(
                      alignment: Alignment.bottomCenter,
                      child: ChatInputBar(
                        controller: textCtrl,
                        recordingController: controller,
                        onStartVideoRecord: () {
                          video.startMock(
                            elapsed: const Duration(seconds: 3),
                          );
                          controller.beginVideoHolding();
                        },
                        onVideoRecordMove: controller.updateDragOffset,
                        onVideoRecordEnd: controller.handlePointerUp,
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        final layerFinder = find.byType(ChatForegroundOverlayLayer);
        final btnFinder = find.descendant(
          of: layerFinder,
          matching:
              find.byKey(const ValueKey<String>('input_unified_action_button')),
        );
        expect(btnFinder, findsOneWidget);

        // Start long-press on the video record button.
        final TestGesture gesture =
            await tester.startGesture(tester.getCenter(btnFinder));
        await tester.pump(const Duration(milliseconds: 600));

        // RoundVideoRecordingStage just mounted into ChatScaffold Layer 8 mid-press!
        expect(controller.isVideoActive, isTrue);
        expect(controller.isHolding, isTrue);
        expect(find.byType(RoundVideoRecordingStage), findsOneWidget);

        // Continue swiping UP using the exact same pointer -> must lock hands-free.
        await gesture.moveBy(const Offset(0, -85));
        await tester.pump(const Duration(milliseconds: 100));
        expect(controller.isLocked, isTrue);

        // Release pointer -> stays locked in hands-free mode, then tap Send.
        await gesture.up();
        await tester.pump(const Duration(milliseconds: 220));
        expect(controller.isLocked, isTrue);

        await tester.tap(btnFinder);
        await tester.pumpAndSettle();
        expect(videoSent, isTrue);
        expect(controller.isActive, isFalse);
      },
    );

    testWidgets(
      'preserves continuous long-press swipe-left-to-cancel for round video when ChatScaffold mounts modalBackdropOverlay mid-gesture',
      (WidgetTester tester) async {
        SharedPreferences.setMockInitialValues(<String, Object>{
          'chat_input_media_mode': 'video',
        });
        final voice = _MockVoiceRecorder();
        final video = _MockVideoRecorder();
        final textCtrl = TextEditingController();
        bool cancelled = false;
        final controller = ChatMediaRecordingController(
          voiceRecorder: voice,
          videoRecorder: video,
          onCancelled: () {
            cancelled = true;
          },
        );
        addTearDown(() async {
          textCtrl.dispose();
          controller.dispose();
          voice.dispose();
          video.dispose();
        });

        await tester.pumpWidget(
          _wrapTestApp(
            child: ListenableBuilder(
              listenable: controller,
              builder: (context, _) {
                final bool isVideoRec = controller.isVideoActive;
                return SizedBox(
                  height: 700,
                  child: ChatScaffold(
                    effectChatType: 'private',
                    enableChatEffects: true,
                    modalBackdropOverlay: isVideoRec
                        ? RoundVideoRecordingStage(controller: controller)
                        : null,
                    body: const SizedBox.expand(),
                    floatingBottomOverlay: Align(
                      alignment: Alignment.bottomCenter,
                      child: ChatInputBar(
                        controller: textCtrl,
                        recordingController: controller,
                        onStartVideoRecord: () {
                          video.startMock(
                            elapsed: const Duration(seconds: 3),
                          );
                          controller.beginVideoHolding();
                        },
                        onVideoRecordMove: controller.updateDragOffset,
                        onVideoRecordEnd: controller.handlePointerUp,
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        final btnFinder = find.descendant(
          of: find.byType(ChatForegroundOverlayLayer),
          matching:
              find.byKey(const ValueKey<String>('input_unified_action_button')),
        );
        final TestGesture gesture =
            await tester.startGesture(tester.getCenter(btnFinder));
        await tester.pump(const Duration(milliseconds: 600));
        expect(controller.isHolding, isTrue);
        expect(find.byType(RoundVideoRecordingStage), findsOneWidget);

        await gesture.moveBy(const Offset(-130, 0));
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pumpAndSettle();

        expect(cancelled, isTrue);
        expect(controller.phase, ChatRecordingPhase.idle);
        expect(controller.isActive, isFalse);
        expect(video.cancelCalled, isTrue);
        await gesture.up();
      },
    );

    test(
      'resolveAndroidCameraPreviewQuarterTurns and resolveCameraPreviewDimensions map orientations cleanly',
      () {
        expect(
          resolveAndroidCameraPreviewQuarterTurns(DeviceOrientation.portraitUp),
          0,
        );
        expect(
          resolveAndroidCameraPreviewQuarterTurns(
            DeviceOrientation.landscapeRight,
          ),
          1,
        );
        expect(
          resolveAndroidCameraPreviewQuarterTurns(
            DeviceOrientation.portraitDown,
          ),
          2,
        );
        expect(
          resolveAndroidCameraPreviewQuarterTurns(
            DeviceOrientation.landscapeLeft,
          ),
          3,
        );

        expect(
          resolveCameraPreviewDimensions(
            previewSize: const Size(1280, 720),
            fallbackDiameter: 240,
            isMobile: true,
            isLandscapePreview: false,
          ),
          const Size(720, 1280),
        );
        expect(
          resolveCameraPreviewDimensions(
            previewSize: const Size(1280, 720),
            fallbackDiameter: 240,
            isMobile: true,
            isLandscapePreview: true,
          ),
          const Size(1280, 720),
        );
        expect(
          resolveCameraPreviewDimensions(
            previewSize: const Size(720, 1280),
            fallbackDiameter: 240,
            isMobile: true,
            isLandscapePreview: true,
          ),
          const Size(1280, 720),
        );
        expect(
          resolveCameraPreviewDimensions(
            previewSize: const Size(1280, 720),
            fallbackDiameter: 240,
            isMobile: false,
            isLandscapePreview: false,
          ),
          const Size(1280, 720),
        );
      },
    );

    testWidgets(
      'RoundVideoRecordingStage compensates Android camera deviceOrientation dynamically with RotatedBox and portrait/landscape aspect dimensions',
      (WidgetTester tester) async {
        const CameraDescription desc = CameraDescription(
          name: 'front',
          lensDirection: CameraLensDirection.front,
          sensorOrientation: 270,
        );
        final fakeCam = _FakeCameraController(
          const CameraValue(
            isInitialized: true,
            previewSize: Size(1280, 720),
            isRecordingVideo: true,
            isTakingPicture: false,
            isStreamingImages: false,
            isRecordingPaused: false,
            flashMode: FlashMode.off,
            exposureMode: ExposureMode.auto,
            focusMode: FocusMode.auto,
            exposurePointSupported: true,
            focusPointSupported: true,
            deviceOrientation: DeviceOrientation.portraitUp,
            lockedCaptureOrientation: DeviceOrientation.portraitUp,
            description: desc,
          ),
        );
        final voice = _MockVoiceRecorder();
        final video = _MockVideoRecorder()..mockCameraController = fakeCam;
        final controller = ChatMediaRecordingController(
          voiceRecorder: voice,
          videoRecorder: video,
        );
        addTearDown(() async {
          controller.dispose();
          voice.dispose();
          video.dispose();
          await fakeCam.dispose();
        });

        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        try {
          video.startMock(elapsed: const Duration(seconds: 2));
          controller.beginVideoHolding();

          await tester.pumpWidget(
            _wrapTestApp(
              child: SizedBox(
                height: 680,
                child: RoundVideoRecordingStage(controller: controller),
              ),
            ),
          );
          await tester.pump(const Duration(milliseconds: 50));

          final rotFinder = find.byKey(
            const ValueKey<String>('video_stage_android_rotation'),
          );
          expect(rotFinder, findsOneWidget);
          expect(tester.widget<RotatedBox>(rotFinder).quarterTurns, 0);

          final Element initialPreviewElement = tester.element(
            find.byKey(const ValueKey<String>('fake_camera_preview_texture')),
          );
          final SizedBox portraitBox = tester.widget<SizedBox>(
            find
                .ancestor(
                  of: rotFinder,
                  matching: find.byType(SizedBox),
                )
                .first,
          );
          expect(portraitBox.width, 720);
          expect(portraitBox.height, 1280);

          // Device reports landscapeRight while UI/capture remain portrait -> quarterTurns == 1
          // to cancel CameraX subtraction while dims MUST stay 720x1280 (no 3.16x stretch).
          fakeCam.value = fakeCam.value.copyWith(
            deviceOrientation: DeviceOrientation.landscapeRight,
          );
          await tester.pump();
          expect(tester.widget<RotatedBox>(rotFinder).quarterTurns, 1);
          final SizedBox tiltedPortraitBox = tester.widget<SizedBox>(
            find
                .ancestor(
                  of: rotFinder,
                  matching: find.byType(SizedBox),
                )
                .first,
          );
          expect(tiltedPortraitBox.width, 720);
          expect(tiltedPortraitBox.height, 1280);
          // Same inner preview Element preserved (zero remount across orientation changes).
          expect(
            tester.element(
              find.byKey(const ValueKey<String>('fake_camera_preview_texture')),
            ),
            same(initialPreviewElement),
          );

          fakeCam.value = fakeCam.value.copyWith(
            deviceOrientation: DeviceOrientation.landscapeLeft,
          );
          await tester.pump();
          expect(tester.widget<RotatedBox>(rotFinder).quarterTurns, 3);

          fakeCam.value = fakeCam.value.copyWith(
            deviceOrientation: DeviceOrientation.portraitDown,
          );
          await tester.pump();
          expect(tester.widget<RotatedBox>(rotFinder).quarterTurns, 2);

          // When the UI itself is laid out in landscape (e.g. tablet/split-screen), dims swap to 1280x720.
          await tester.pumpWidget(
            _wrapTestApp(
              child: MediaQuery(
                data: const MediaQueryData(size: Size(800, 480)),
                child: SizedBox(
                  height: 480,
                  child: RoundVideoRecordingStage(controller: controller),
                ),
              ),
            ),
          );
          await tester.pump();
          final SizedBox uiLandscapeBox = tester.widget<SizedBox>(
            find
                .ancestor(
                  of: rotFinder,
                  matching: find.byType(SizedBox),
                )
                .first,
          );
          expect(uiLandscapeBox.width, 1280);
          expect(uiLandscapeBox.height, 720);
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      },
    );
  });

  group('Telegram-style voice live transcript, trim bar & language chip', () {
    testWidgets(
      'Hold hides live stack; Locked shows 2-tier stack (no AI button); Pause morphs to editable TextField + trim bar without overflow at 320px @ 1.3x',
      (WidgetTester tester) async {
        final voice = _MockVoiceRecorder()
          ..mockLiveActive = true
          ..mockLiveFinal = 'Привет!'
          ..mockLiveLang = 'ru';
        final video = _MockVideoRecorder();
        final textCtrl = TextEditingController();
        String? sentAsText;
        final controller = ChatMediaRecordingController(
          voiceRecorder: voice,
          videoRecorder: video,
          onSendVoice: (_) async {},
          onSendVoiceAsText: (t) async => sentAsText = t,
          onSendVideo: (_) async {},
        );
        tester.view.physicalSize = const Size(320, 740);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
          controller.dispose();
          voice.dispose();
          video.dispose();
          textCtrl.dispose();
        });

        for (final glassMode in <GlassMode>[GlassMode.lite, GlassMode.disabled]) {
          final lgProvider = LiquidGlassProvider();
          await lgProvider.setMode(glassMode);

          // 1. HOLD state: live transcript stack MUST stay hidden, tenths timer visible.
          voice.startMock(elapsed: const Duration(milliseconds: 4900));
          controller.beginVoiceHolding();

          await tester.pumpWidget(
            MultiProvider(
              providers: [
                ChangeNotifierProvider<LiquidGlassProvider>.value(value: lgProvider),
                ChangeNotifierProvider<ProfileThemeProvider>(
                  create: (_) => ProfileThemeProvider(),
                ),
              ],
              child: MaterialApp(
                locale: const Locale('ru'),
                theme: ThemeData.dark(),
                localizationsDelegates: const [_TestAppLocalizationsDelegate()],
                home: MediaQuery(
                  data: const MediaQueryData(
                    size: Size(320, 740),
                    textScaler: TextScaler.linear(1.3),
                  ),
                  child: Scaffold(
                    body: Align(
                      alignment: Alignment.bottomCenter,
                      child: SizedBox(
                        width: 320,
                        child: ChatInputBar(
                          controller: textCtrl,
                          recordingController: controller,
                          onAttach: () {},
                          onEmoji: () {},
                          onSend: () {},
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pump(const Duration(milliseconds: 60));

          expect(find.byType(VoiceLiveTranscriptStack), findsNothing);
          expect(find.text('0:04,9'), findsOneWidget);
          final Rect holdCapsuleRect =
              tester.getRect(find.byKey(const ValueKey<String>('input_capsule_slot')));
          expect(tester.takeException(), isNull);

          // 2. LOCKED state: 2-tier stack appears cleanly WITHOUT ClipRect guillotine,
          //    exact flush 8px horizontal alignment, uniform 38px top pills, 0px bottom capsule shift.
          controller.lock();
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));

          expect(find.byType(VoiceLiveTranscriptStack), findsOneWidget);
          expect(find.byKey(const ValueKey<String>('voice_live_settings_pill')), findsOneWidget);
          expect(find.byKey(const ValueKey<String>('voice_live_lang_pill')), findsOneWidget);
          expect(find.byKey(const ValueKey<String>('voice_live_stt_send_text_btn')), findsOneWidget);
          expect(find.byKey(const ValueKey<String>('voice_live_pause_resume_pill')), findsOneWidget);
          expect(find.byKey(const ValueKey<String>('pill_pause_icon')), findsOneWidget);
          expect(find.textContaining('Улучшить'), findsNothing);
          expect(find.textContaining('Improve'), findsNothing);

          // Zero bottom capsule shift when live stack appears above it.
          final Rect lockedCapsuleRect =
              tester.getRect(find.byKey(const ValueKey<String>('input_capsule_slot')));
          expect(lockedCapsuleRect.top, closeTo(holdCapsuleRect.top, 0.5));
          expect(lockedCapsuleRect.bottom, closeTo(holdCapsuleRect.bottom, 0.5));
          expect(lockedCapsuleRect.left, closeTo(holdCapsuleRect.left, 0.5));
          expect(lockedCapsuleRect.right, closeTo(holdCapsuleRect.right, 0.5));

          // Uniform 38px top-row pill heights & exact pause/send vertical center alignment.
          final Rect settingsRect = tester.getRect(
            find.byKey(const ValueKey<String>('voice_live_settings_pill')),
          );
          final Rect langRect = tester.getRect(
            find.byKey(const ValueKey<String>('voice_live_lang_pill')),
          );
          final Rect pauseRect = tester.getRect(
            find.byKey(const ValueKey<String>('voice_live_pause_resume_pill')),
          );
          final Rect sendSlotRect = tester.getRect(
            find.byKey(const ValueKey<String>('input_unified_action_slot')),
          );
          expect(settingsRect.height, closeTo(38.0, 0.5));
          expect(langRect.height, closeTo(38.0, 0.5));
          expect(pauseRect.height, closeTo(38.0, 0.5));
          expect(pauseRect.center.dx, closeTo(sendSlotRect.center.dx, 0.5));

          final Rect lockedCardRect = tester.getRect(
            find.byKey(const ValueKey<String>('voice_live_transcript_card')),
          );
          expect(lockedCardRect.left, closeTo(lockedCapsuleRect.left, 0.5));
          expect(lockedCardRect.right, closeTo(lockedCapsuleRect.right, 0.5));

          // Tap language pill -> opens compact morphing glass/spring language list
          // (no search field, no header) anchored to pill while keeping neighboring
          // pills at their exact coordinates (zero shift).
          await tester.tap(find.byKey(const ValueKey<String>('voice_live_lang_pill')));
          for (int i = 0; i < 14; i++) {
            await tester.pump(const Duration(milliseconds: 50));
          }
          final langListFinder =
              find.byKey(const ValueKey<String>('stt_lang_popover_list'));
          expect(langListFinder, findsOneWidget);
          expect(
            tester.getRect(langListFinder).width,
            lessThanOrEqualTo(220.0),
          );
          expect(
            find.descendant(
              of: langListFinder,
              matching: find.byType(TextField),
            ),
            findsNothing,
          );
          expect(find.text('Язык расшифровки'), findsNothing);
          expect(
            tester.getRect(find.byKey(const ValueKey<String>('voice_live_settings_pill'))),
            equals(settingsRect),
          );
          expect(
            tester.getRect(find.byKey(const ValueKey<String>('voice_live_pause_resume_pill'))),
            equals(pauseRect),
          );
          await tester.tap(find.byKey(const ValueKey<String>('stt_lang_row_en')));
          for (int i = 0; i < 10; i++) {
            await tester.pump(const Duration(milliseconds: 50));
          }
          expect(langListFinder, findsNothing);
          expect(tester.takeException(), isNull);

          // 3. PAUSE -> PREVIEW + TRIM: transparent editable TextField (filled == false),
          //    exact same transcript pill height (zero jump!), and trim bar.
          await tester.tap(find.byKey(const ValueKey<String>('voice_live_pause_resume_pill')));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));

          expect(controller.phase, ChatRecordingPhase.preview);
          expect(find.byKey(const ValueKey<String>('pill_resume_mic')), findsOneWidget);
          final editFieldFinder =
              find.byKey(const ValueKey<String>('voice_live_transcript_field'));
          expect(editFieldFinder, findsOneWidget);
          final TextField editField = tester.widget<TextField>(editFieldFinder);
          expect(editField.decoration?.filled, isFalse);
          expect(editField.decoration?.fillColor, equals(Colors.transparent));

          final Rect previewCardRect = tester.getRect(
            find.byKey(const ValueKey<String>('voice_live_transcript_card')),
          );
          expect(previewCardRect.height, closeTo(lockedCardRect.height, 0.5));
          expect(find.byType(VoiceTrimWaveformBar), findsOneWidget);
          expect(find.textContaining('Улучшить'), findsNothing);
          expect(tester.takeException(), isNull);

          // 4. Tap resume mic -> returns seamlessly to locked recording with 0px jump.
          await tester.tap(find.byKey(const ValueKey<String>('voice_live_pause_resume_pill')));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
          expect(controller.phase, ChatRecordingPhase.locked);
          expect(find.byKey(const ValueKey<String>('pill_pause_icon')), findsOneWidget);

          // 5. Interruptible Lock -> Cancel exit animation cleanly dismisses stack.
          await controller.cancel();
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 250));
          expect(find.byType(VoiceLiveTranscriptStack), findsNothing);
          expect(sentAsText, isNull);
        }
      },
    );

    testWidgets(
      'VoiceTrimWaveformBar enforces 1s min span, emits/decays spoiler dust, and respects disableAnimations',
      (WidgetTester tester) async {
        double startFrac = 0.0;
        double endFrac = 1.0;

        Widget buildBar({required bool disableAnimations}) {
          return _wrapTestApp(
            width: 260,
            disableAnimations: disableAnimations,
            child: StatefulBuilder(
              builder: (context, setState) {
                return VoiceTrimWaveformBar(
                  waveform: List<int>.generate(32, (i) => 6 + (i % 20)),
                  totalDuration: const Duration(seconds: 10),
                  playbackPosition: Duration.zero,
                  isPlaying: false,
                  trimStartFrac: startFrac,
                  trimEndFrac: endFrac,
                  accentColor: const Color(0xFFD6C260),
                  textColor: Colors.white,
                  onTogglePlayPause: () {},
                  onSeek: (_) {},
                  onTrimChanged: (s, e) {
                    setState(() {
                      startFrac = s;
                      endFrac = e;
                    });
                  },
                );
              },
            ),
          );
        }

        // Normal animations: dragging left handle updates startFrac, spawns dust, then decays & stops ticker.
        await tester.pumpWidget(buildBar(disableAnimations: false));
        await tester.pump();

        final area = find.byKey(const ValueKey<String>('voice_trim_gesture_area'));
        final rect = tester.getRect(area);
        final gesture = await tester.startGesture(
          Offset(rect.left + 8, rect.center.dy),
        );
        await tester.pump(const Duration(milliseconds: 16));
        await gesture.moveBy(const Offset(24, 0));
        await tester.pump(const Duration(milliseconds: 16));
        await gesture.moveBy(const Offset(40, 0));
        await tester.pump(const Duration(milliseconds: 32));
        await gesture.up();
        await tester.pump(const Duration(milliseconds: 16));

        expect(startFrac, greaterThan(0.15));
        expect(endFrac - startFrac, greaterThanOrEqualTo(0.099));

        final dynamic state = tester.state(find.byType(VoiceTrimWaveformBar));
        expect(state.aliveParticleCount as int, greaterThan(0));
        expect(state.isParticleTickerActive as bool, isTrue);

        // Advance time until all dust particles decay (~0.7s) -> ticker MUST stop cleanly.
        for (int i = 0; i < 20; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }
        expect(state.aliveParticleCount as int, equals(0));
        expect(state.isParticleTickerActive as bool, isFalse);

        // Reduced motion (disableAnimations: true): dragging spawns 0 particles & never starts ticker.
        startFrac = 0.0;
        endFrac = 1.0;
        await tester.pumpWidget(buildBar(disableAnimations: true));
        await tester.pump();

        final reducedGesture = await tester.startGesture(
          Offset(rect.left + 8, rect.center.dy),
        );
        await tester.pump(const Duration(milliseconds: 16));
        await reducedGesture.moveBy(const Offset(24, 0));
        await tester.pump(const Duration(milliseconds: 16));
        await reducedGesture.moveBy(const Offset(36, 0));
        await tester.pump(const Duration(milliseconds: 32));
        await reducedGesture.up();
        await tester.pump(const Duration(milliseconds: 16));

        expect(startFrac, greaterThan(0.1));
        final dynamic reducedState =
            tester.state(find.byType(VoiceTrimWaveformBar));
        expect(reducedState.aliveParticleCount as int, equals(0));
        expect(reducedState.isParticleTickerActive as bool, isFalse);
      },
    );

    testWidgets(
      'VoiceMessageWidget language chip opens picker and invokes onRetranscribeLanguage',
      (WidgetTester tester) async {
        String? chosenLang;
        await tester.pumpWidget(
          _wrapTestApp(
            width: 340,
            child: VoiceMessageWidget(
              messageId: 'voice-msg-1',
              audioUrl: 'https://example.com/voice.m4a',
              duration: const Duration(seconds: 7),
              waveform: List<int>.filled(28, 14),
              isMe: true,
              isRead: true,
              transcriptText: 'Привет мир!',
              transcriptLanguage: 'ru',
              onTranscribeTap: () {},
              onRetranscribeLanguage: (lang) async {
                chosenLang = lang;
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        final chip = find.byKey(const ValueKey<String>('voice_transcript_lang_chip'));
        expect(chip, findsOneWidget);
        expect(find.text('RU'), findsOneWidget);

        await tester.tap(chip);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        // Inline bubble language popover uses symmetric smooth CurvedMotion
        // and disables LiquidGlassLens touch stretch.
        final motionFinder =
            find.byKey(const ValueKey<String>('inline_chip_morph_motion'));
        expect(motionFinder, findsOneWidget);
        final Motion? openMotion =
            tester.widget<SingleMotionBuilder>(motionFinder).motion;
        expect(
          openMotion,
          equals(
            const Motion.curved(
              Duration(milliseconds: 240),
              Curves.easeOutCubic,
            ),
          ),
        );
        for (final lens in tester.widgetList<LiquidGlassLens>(
          find.byType(LiquidGlassLens),
        )) {
          expect(lens.touch, isNull);
        }

        for (int i = 0; i < 11; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }

        // Single-entity morph: inline chip seamlessly morphs into the compact
        // language list (no orphaned duplicate chip visible, no search field).
        final Visibility chipVis = tester.widget<Visibility>(
          find.ancestor(of: chip, matching: find.byType(Visibility)).first,
        );
        expect(chipVis.visible, isFalse);

        final langListFinder =
            find.byKey(const ValueKey<String>('stt_lang_popover_list'));
        expect(langListFinder, findsOneWidget);
        expect(tester.getRect(langListFinder).width, lessThanOrEqualTo(220.0));
        expect(
          find.descendant(
            of: langListFinder,
            matching: find.byType(TextField),
          ),
          findsNothing,
        );
        final enRow = find.byKey(const ValueKey<String>('stt_lang_row_en'));
        expect(enRow, findsOneWidget);
        await tester.tap(enRow);
        await tester.pump();
        // Selection takes effect immediately on tap frame (0ms close-delay),
        // and close motion matches open motion identically.
        expect(chosenLang, equals('en'));
        expect(motionFinder, findsOneWidget);
        final Motion? closeMotion =
            tester.widget<SingleMotionBuilder>(motionFinder).motion;
        expect(closeMotion, equals(openMotion));
        for (int i = 0; i < 8; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }

        expect(langListFinder, findsNothing);
        // Inline chip seamlessly restored after morph closes.
        final Visibility chipVisAfter = tester.widget<Visibility>(
          find.ancestor(of: chip, matching: find.byType(Visibility)).first,
        );
        expect(chipVisAfter.visible, isTrue);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'VoiceMessageWidget maintains exact bubble dimensions when upload completes and ->A smoothly appears',
      (WidgetTester tester) async {
        const bubbleKey = ValueKey<String>('voice_upload_transition_bubble');
        Widget buildBubble({required int sendStatus}) => _wrapTestApp(
              width: 340,
              child: Align(
                alignment: Alignment.centerRight,
                child: VoiceMessageWidget(
                  key: bubbleKey,
                  messageId: 'voice-upload-1',
                  localId: 'voice-local-1',
                  audioUrl: 'https://example.com/voice.m4a',
                  duration: const Duration(seconds: 7),
                  waveform: List<int>.filled(28, 14),
                  isMe: true,
                  isRead: false,
                  sendStatus: sendStatus,
                  timeText: '22:15',
                  onTranscribeTap: sendStatus == 1 ? () {} : null,
                ),
              ),
            );

        // 1. Uploading state (sendStatus == 0): no ->A button yet.
        await tester.pumpWidget(buildBubble(sendStatus: 0));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 60));
        final Rect uploadingRect = tester.getRect(find.byKey(bubbleKey));
        expect(
          find.byKey(const ValueKey<String>('voice_transcribe_toggle')),
          findsNothing,
        );

        // 2. Upload completes (sendStatus == 1): ->A fades/scales in with ZERO size jump.
        await tester.pumpWidget(buildBubble(sendStatus: 1));
        await tester.pump();
        final Rect midRect = tester.getRect(find.byKey(bubbleKey));
        await tester.pump(const Duration(milliseconds: 300));
        final Rect settledRect = tester.getRect(find.byKey(bubbleKey));

        expect(midRect.width, closeTo(uploadingRect.width, 0.1));
        expect(midRect.height, closeTo(uploadingRect.height, 0.1));
        expect(settledRect.width, closeTo(uploadingRect.width, 0.1));
        expect(settledRect.height, closeTo(uploadingRect.height, 0.1));
        expect(
          find.byKey(const ValueKey<String>('voice_transcribe_toggle')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );

    test(
      'computeAdaptiveTrimWaveformBarCount scales density proportionally from narrow to wide screens',
      () {
        final int narrow = computeAdaptiveTrimWaveformBarCount(160);
        final int medium = computeAdaptiveTrimWaveformBarCount(320);
        final int wide = computeAdaptiveTrimWaveformBarCount(640);
        expect(narrow, greaterThanOrEqualTo(10));
        expect(medium, greaterThan(narrow));
        expect(wide, greaterThan(medium));
        expect(computeAdaptiveTrimWaveformBarCount(0), equals(10));
        expect(computeAdaptiveTrimWaveformBarCount(5000), equals(220));
      },
    );

    testWidgets(
      'VoiceLiveTranscriptStack exposes ChatSnowShelf widgets for all pills and loose LiquidGlassLens flexes without expanding layout',
      (WidgetTester tester) async {
        // 1. Verify loose-constraint LiquidGlassLens(touch: flexing) preserves natural child size
        //    and emits live LiquidGlassFlexDeform to LiquidGlassDeformObserver on press/drag.
        LiquidGlassFlexDeform? observedDeform;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    clipBehavior: Clip.none,
                    child: LiquidGlassDeformObserver(
                      onDeform: (d, _) => observedDeform = d,
                      child: const LiquidGlassLens(
                        key: ValueKey<String>('loose_flex_lens'),
                        style: LiquidGlassStyle(
                          liteGlass: true,
                          shape: LiquidGlassShape(cornerRadius: 19),
                        ),
                        touch: LiquidGlassTouch.flexing(
                          LiquidGlassFlex(
                            stretch: 5,
                            squeeze: 0.70,
                            lean: 0.25,
                            grip: 0.45,
                          ),
                        ),
                        child: SizedBox(width: 96, height: 38),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pump();
        final Rect restRect =
            tester.getRect(find.byKey(const ValueKey<String>('loose_flex_lens')));
        expect(restRect.width, closeTo(96.0, 0.5));
        expect(restRect.height, closeTo(38.0, 0.5));

        final TestGesture gesture = await tester.startGesture(restRect.center);
        await tester.pump(const Duration(milliseconds: 40));
        await gesture.moveBy(const Offset(18, -8));
        await tester.pump(const Duration(milliseconds: 50));
        expect(observedDeform, isNotNull);
        expect(observedDeform!.isRest, isFalse);
        await gesture.up();
        await tester.pumpAndSettle();

        // 2. Verify all 5 VoiceLiveTranscriptStack pills wrap with ChatSnowShelf (zIndex 10).
        final fakeVoice = _MockVoiceRecorder()
          ..mockLiveActive = true
          ..mockLiveFinal = 'Привет!'
          ..mockLiveLang = 'ru';
        final fakeVideo = _MockVideoRecorder();
        final controller = ChatMediaRecordingController(
          voiceRecorder: fakeVoice,
          videoRecorder: fakeVideo,
          onSendVoice: (_) async {},
          onSendVoiceAsText: (_) async {},
          onSendVideo: (_) async {},
        );
        addTearDown(() {
          controller.dispose();
          fakeVoice.dispose();
          fakeVideo.dispose();
        });
        fakeVoice.startMock(elapsed: const Duration(milliseconds: 3000));
        controller.beginVoiceHolding();
        controller.lock();

        await tester.pumpWidget(
          _wrapTestApp(
            width: 390,
            child: ChatSnowShelfScope(
              surface: 'chat',
              enabled: true,
              child: VoiceLiveTranscriptStack(
                controller: controller,
                accentColor: Colors.blue,
                glassEnabled: false,
                isLite: false,
                onOpenSettings: () {},
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 260));

        final shelfIds = tester
            .widgetList<ChatSnowShelf>(find.byType(ChatSnowShelf))
            .map((s) => s.shelfId)
            .toSet();
        expect(
          shelfIds,
          containsAll(<String>[
            'voice_live_settings_pill',
            'voice_live_lang_pill',
            'voice_live_send_text_pill',
            'voice_live_pause_resume_pill',
            'voice_live_transcript_pill',
          ]),
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'VoiceTrimWaveformBar spring entrance, FloatingRecordLockPillAnimator, and video flip rotation animate smoothly and respect reduced motion',
      (WidgetTester tester) async {
        // 1. VoiceTrimWaveformBar spring entrance progresses 0 -> 1 cleanly
        double trimStart = 0.0;
        double trimEnd = 1.0;
        bool toggledPlay = false;
        await tester.pumpWidget(
          _wrapTestApp(
            width: 340,
            child: VoiceTrimWaveformBar(
              waveform: const <int>[8, 16, 28, 22, 12, 24, 18, 10],
              totalDuration: const Duration(seconds: 8),
              playbackPosition: Duration.zero,
              isPlaying: false,
              trimStartFrac: trimStart,
              trimEndFrac: trimEnd,
              accentColor: Colors.amber,
              textColor: Colors.white,
              onTogglePlayPause: () => toggledPlay = true,
              onSeek: (_) {},
              onTrimChanged: (s, e) {
                trimStart = s;
                trimEnd = e;
              },
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 120));
        expect(find.byKey(const ValueKey<String>('voice_trim_play_pill')),
            findsOneWidget);
        await tester.pump(const Duration(milliseconds: 240));

        // Tap play pill (press acknowledgment + commit)
        await tester.tap(
          find.byKey(const ValueKey<String>('voice_trim_play_pill')),
        );
        await tester.pump(const Duration(milliseconds: 120));
        expect(toggledPlay, isTrue);

        // 2. Reduced motion skips entrance immediately with zero exceptions
        await tester.pumpWidget(
          _wrapTestApp(
            width: 340,
            disableAnimations: true,
            child: VoiceTrimWaveformBar(
              waveform: const <int>[10, 20, 15, 25],
              totalDuration: const Duration(seconds: 6),
              playbackPosition: Duration.zero,
              isPlaying: false,
              trimStartFrac: 0.0,
              trimEndFrac: 1.0,
              accentColor: Colors.amber,
              textColor: Colors.white,
              onTogglePlayPause: () {},
              onSeek: (_) {},
              onTrimChanged: (_, __) {},
            ),
          ),
        );
        await tester.pump();
        expect(find.byKey(const ValueKey<String>('voice_trim_play_pill')),
            findsOneWidget);

        // 3. FloatingRecordLockPillAnimator enters with spring and keeps child mounted mid-exit
        bool lockVisible = false;
        late StateSetter setLockState;
        await tester.pumpWidget(
          _wrapTestApp(
            width: 340,
            child: StatefulBuilder(
              builder: (context, setState) {
                setLockState = setState;
                return FloatingRecordLockPillAnimator(
                  visible: lockVisible,
                  isLockedExit: true,
                  dismissFactor: 1.0,
                  swipeProgress: 0.0,
                  glassEnabled: false,
                  isLite: false,
                );
              },
            ),
          ),
        );
        await tester.pump();
        expect(find.byType(FloatingRecordLockPill), findsNothing);

        setLockState(() => lockVisible = true);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.byType(FloatingRecordLockPill), findsOneWidget);
        await tester.pump(const Duration(milliseconds: 200));

        // Collapse on lock -> remains mounted mid-reverse, then unmounts cleanly
        setLockState(() => lockVisible = false);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 60));
        expect(find.byType(FloatingRecordLockPill), findsOneWidget);
        await tester.pump(const Duration(milliseconds: 140));
        expect(find.byType(FloatingRecordLockPill), findsNothing);

        // 4. RoundVideoRecordingStage circle entrance blooms 0.84 -> 1.0 & flip button rotates 180°
        final fakeVoice = _MockVoiceRecorder();
        final fakeVideo = _MockVideoRecorder();
        final rec = ChatMediaRecordingController(
          voiceRecorder: fakeVoice,
          videoRecorder: fakeVideo,
          onSendVideo: (_) async {},
        );
        addTearDown(() {
          rec.dispose();
          fakeVoice.dispose();
          fakeVideo.dispose();
        });
        fakeVideo.startMock(elapsed: const Duration(seconds: 3));
        rec.beginVideoHolding();
        rec.lock();

        await tester.pumpWidget(
          _wrapTestApp(
            width: 390,
            child: Stack(
              children: [
                SizedBox(
                  height: 680,
                  child: RoundVideoRecordingStage(controller: rec),
                ),
                Align(
                  alignment: Alignment.bottomCenter,
                  child: ChatRecordingBarContent(
                    controller: rec,
                    accentColor: Colors.blue,
                    iconColor: Colors.white70,
                    textColor: Colors.white,
                  ),
                ),
              ],
            ),
          ),
        );
        await tester.pump();
        final startMatrix = tester
            .widget<Transform>(
              find.byKey(
                const ValueKey<String>('video_stage_circle_enter_scale'),
              ),
            )
            .transform;
        expect(startMatrix.entry(0, 0), closeTo(0.84, 0.05));
        expect(startMatrix.entry(3, 2), closeTo(0.0, 1e-6));

        await tester.pump(const Duration(milliseconds: 260));
        final endMatrix = tester
            .widget<Transform>(
              find.byKey(
                const ValueKey<String>('video_stage_circle_enter_scale'),
              ),
            )
            .transform;
        expect(endMatrix.entry(0, 0), closeTo(1.0, 0.01));

        // Flip camera rotates Refresh icon by 0.5 turns (180°)
        final flipRotFinder =
            find.byKey(const ValueKey<String>('video_locked_flip_rotation'));
        expect(tester.widget<AnimatedRotation>(flipRotFinder).turns, equals(0.0));
        await rec.flipCamera();
        await tester.pump();
        expect(tester.widget<AnimatedRotation>(flipRotFinder).turns, equals(0.5));
        await tester.pump(const Duration(milliseconds: 300));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Send button anchor lives inside LiquidGlassLens and text input/editing fields disable stretch effect',
      (WidgetTester tester) async {
        final voice = _MockVoiceRecorder();
        final video = _MockVideoRecorder();
        final textCtrl = TextEditingController(text: 'Привет');
        final rec = ChatMediaRecordingController(
          voiceRecorder: voice,
          videoRecorder: video,
        );
        final glassProvider = LiquidGlassProvider();
        await glassProvider.setMode(GlassMode.lite);
        final deformEvents = <LiquidGlassFlexDeform>[];
        addTearDown(() {
          rec.dispose();
          voice.dispose();
          video.dispose();
          textCtrl.dispose();
          glassProvider.dispose();
        });

        await tester.pumpWidget(
          _wrapTestApp(
            width: 390,
            child: ChangeNotifierProvider<LiquidGlassProvider>.value(
              value: glassProvider,
              child: SizedBox(
                height: 600,
                child: ChatScaffold(
                  enableChatEffects: false,
                  body: const SizedBox.expand(),
                  floatingBottomOverlay: Align(
                    alignment: Alignment.bottomCenter,
                    child: LiquidGlassDeformObserver(
                      onDeform: (deform, _) {
                        if (!deform.isRest) deformEvents.add(deform);
                      },
                      child: ChatInputBar(
                        controller: textCtrl,
                        recordingController: rec,
                        onSend: () {},
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        // Anchor must be a true descendant of LiquidGlassLens (not an outer sibling)
        final inputLensFinder = find.byType(LiquidGlassLens);
        expect(
          find.descendant(
            of: inputLensFinder,
            matching: find.byKey(
              const ValueKey<String>('input_unified_action_slot'),
            ),
          ),
          findsOneWidget,
        );

        // Text input capsule must NOT have touch stretch enabled
        final inputLens = tester.widget<LiquidGlassLens>(inputLensFinder);
        expect(inputLens.touch, isNull);
        expect(inputLens.flexController, isNull);

        final capsuleRect = tester.getRect(inputLensFinder);
        final sendBtnFinder = find.byKey(
          const ValueKey<String>('input_unified_action_button'),
        );
        final sendCenter = tester.getCenter(sendBtnFinder);
        expect(sendCenter.dx, closeTo(capsuleRect.right - 25.0, 1.5));
        expect(sendCenter.dy, closeTo(capsuleRect.bottom - 25.0, 1.5));

        // Dragging on the text input capsule or Send button produces zero stretch deform
        final inputGesture = await tester.startGesture(capsuleRect.center);
        await tester.pump(const Duration(milliseconds: 32));
        await inputGesture.moveBy(const Offset(18, 0));
        await tester.pump(const Duration(milliseconds: 48));
        await inputGesture.up();
        await tester.pump(const Duration(milliseconds: 120));

        final sendGesture = await tester.startGesture(sendCenter);
        await tester.pump(const Duration(milliseconds: 32));
        await sendGesture.moveBy(const Offset(18, 0));
        await tester.pump(const Duration(milliseconds: 48));
        await sendGesture.up();
        await tester.pump(const Duration(milliseconds: 120));
        expect(deformEvents, isEmpty);

        // Editable voice transcript card must also disable stretch (touch == null)
        voice.mockLiveActive = true;
        voice.mockLiveFinal = 'Текст для редактирования';
        voice.startMock(elapsed: const Duration(seconds: 4));
        rec.debugEnterMode(
          mode: ChatRecordingMode.voice,
          phase: ChatRecordingPhase.preview,
        );
        await tester.pump(const Duration(milliseconds: 320));

        expect(
          find.byKey(const ValueKey<String>('voice_live_transcript_field')),
          findsOneWidget,
        );
        final transcriptCardLensFinder = find.descendant(
          of: find.byKey(const ValueKey<String>('voice_live_transcript_card')),
          matching: find.byType(LiquidGlassLens),
        );
        expect(transcriptCardLensFinder, findsOneWidget);
        final transcriptLens =
            tester.widget<LiquidGlassLens>(transcriptCardLensFinder);
        expect(transcriptLens.touch, isNull);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'RoundVideoRecordingStage preview fills full circular diameter without rectangular slicing and supports pause-to-edit trimming',
      (WidgetTester tester) async {
        final prevPlatform = VideoPlayerPlatform.instance;
        final fakeVideoPlatform = _FakePreviewVideoPlayerPlatform(
          size: const Size(720, 1280),
          duration: const Duration(seconds: 8),
        );
        VideoPlayerPlatform.instance = fakeVideoPlatform;
        final muxCalls = <MethodCall>[];
        const muxChannel = MethodChannel('com.example.app/media_muxer');
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(muxChannel, (call) async {
          muxCalls.add(call);
          return false; // Simulate Hot Restart / unavailable native trim -> server fallback
        });
        addTearDown(() {
          VideoPlayerPlatform.instance = prevPlatform;
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(muxChannel, null);
        });

        final voice = _MockVoiceRecorder();
        final video = _MockVideoRecorder();
        File? sentVideo;
        final rec = ChatMediaRecordingController(
          voiceRecorder: voice,
          videoRecorder: video,
          onSendVideo: (f) async {
            sentVideo = f;
          },
        );
        addTearDown(() {
          rec.dispose();
          voice.dispose();
          video.dispose();
        });

        video.startMock(elapsed: const Duration(seconds: 8));
        rec.beginVideoHolding();
        rec.lock();

        await tester.pumpWidget(
          _wrapTestApp(
            width: 390,
            child: SizedBox(
              height: 700,
              child: Stack(
                children: [
                  RoundVideoRecordingStage(controller: rec),
                  Align(
                    alignment: Alignment.bottomCenter,
                    child: ChatRecordingBarContent(
                      controller: rec,
                      accentColor: Colors.amber,
                      iconColor: Colors.white70,
                      textColor: Colors.white,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 260));

        // Tap Pause in Video Locked -> immediately enters Preview/Trim mode
        await tester.tap(find.byIcon(Icons.pause_rounded));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 260));

        expect(rec.isPreview, isTrue);
        expect(rec.isVideoPreviewPlaying, isFalse);
        expect(
          find.byKey(const ValueKey<String>('video_trim_waveform_bar')),
          findsOneWidget,
        );
        expect(find.text('0:08'), findsOneWidget);
        expect(find.text('0:00 / 0:08'), findsOneWidget);

        // Portrait 9:16 (720x1280) preview FittedBox MUST fill the full 240x240 square
        // inside ClipOval (never shrinking to a 135x240 rectangle!)
        final circleSize = tester.getSize(
          find.byKey(const ValueKey<String>('video_stage_circle')),
        );
        final coverBoxSize = tester.getSize(
          find.byKey(const ValueKey<String>('video_preview_cover_box')),
        );
        expect(coverBoxSize.width, closeTo(circleSize.width, 0.5));
        expect(coverBoxSize.height, closeTo(circleSize.height, 0.5));
        expect(coverBoxSize.width, closeTo(coverBoxSize.height, 0.5));

        // Trimming to [25%, 75%] updates duration to 0:04 and scrubs video to 2.0s
        rec.updateTrimRange(0.25, 0.75);
        rec.flushPendingVideoTrimSeek();
        await tester.pump();
        expect(rec.isTrimmed, isTrue);
        expect(find.text('0:04'), findsOneWidget);
        expect(find.text('0:00 / 0:04'), findsOneWidget);
        expect(fakeVideoPlatform.lastSeekPosition, const Duration(seconds: 2));

        // Sending trimmed video calls native trimVideo with [2000ms, 6000ms]
        // and falls back to pending server trim range when native channel returns false
        bool sendDone = false;
        unawaited(rec.send().whenComplete(() => sendDone = true));
        for (int i = 0; i < 6 && !sendDone; i++) {
          await tester.pump();
          await tester.runAsync(() => Future<void>.delayed(Duration.zero));
        }
        await tester.pump();
        expect(sendDone, isTrue);
        expect(sentVideo, isNotNull);
        expect(muxCalls.length, equals(1));
        expect(muxCalls.single.method, equals('trimVideo'));
        expect(
          (muxCalls.single.arguments as Map)['startMs'],
          equals(2000),
        );
        expect(
          (muxCalls.single.arguments as Map)['endMs'],
          equals(6000),
        );
        final pendingTrim = VideoNoteRecorderService.takePendingTrimRange(
          sentVideo!.path,
        );
        expect(pendingTrim, isNotNull);
        expect(pendingTrim!.startMs, equals(2000));
        expect(pendingTrim.endMs, equals(6000));
        expect(tester.takeException(), isNull);
      },
    );
  });
}

class _FakePreviewVideoPlayerPlatform extends VideoPlayerPlatform
    with MockPlatformInterfaceMixin {
  _FakePreviewVideoPlayerPlatform({
    required this.size,
    required this.duration,
  });

  final Size size;
  final Duration duration;
  int _nextId = 1;
  Duration lastSeekPosition = Duration.zero;

  @override
  Future<void> init() async {}

  @override
  Future<int?> create(DataSource dataSource) async => _nextId++;

  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async =>
      _nextId++;

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) => Stream<VideoEvent>.value(
        VideoEvent(
          eventType: VideoEventType.initialized,
          size: size,
          duration: duration,
          rotationCorrection: 0,
        ),
      );

  @override
  Future<void> setLooping(int playerId, bool looping) async {}

  @override
  Future<void> setVolume(int playerId, double volume) async {}

  @override
  Future<void> play(int playerId) async {}

  @override
  Future<void> pause(int playerId) async {}

  @override
  Future<void> seekTo(int playerId, Duration position) async {
    lastSeekPosition = position;
  }

  @override
  Future<Duration> getPosition(int playerId) async => lastSeekPosition;

  @override
  Future<void> dispose(int playerId) async {}

  @override
  Widget buildView(int playerId) => const SizedBox.expand();

  @override
  Widget buildViewWithOptions(VideoViewOptions options) =>
      const SizedBox.expand();
}
