// ignore_for_file: depend_on_referenced_packages
import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:camera_platform_interface/camera_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:theaver/models/theav_theme.dart';
import 'package:theaver/services/media_cache_manager.dart';
import 'package:theaver/services/media_playback_coordinator.dart';
import 'package:theaver/services/video_note_recorder_service.dart';
import 'package:theaver/widgets/message/video_message_widget.dart';
import 'package:theaver/widgets/theme/viewport_gradient_box.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';
import 'package:visibility_detector/visibility_detector.dart';

class _RecordingOrientationSpyCameraPlatform extends CameraPlatform
    with MockPlatformInterfaceMixin {
  final List<String> orientationCalls = <String>[];
  final List<String> setDescriptionCalls = <String>[];
  final List<bool> persistentRecordingFlags = <bool>[];
  int disposeCalls = 0;
  bool failSetDescription = false;
  final StreamController<DeviceOrientationChangedEvent> _orientationEvents =
      StreamController<DeviceOrientationChangedEvent>.broadcast();
  final StreamController<CameraInitializedEvent> _initEvents =
      StreamController<CameraInitializedEvent>.broadcast();
  final StreamController<CameraClosingEvent> _closingEvents =
      StreamController<CameraClosingEvent>.broadcast();
  int _nextId = 1;

  void emitOrientation(DeviceOrientation orientation) {
    _orientationEvents.add(DeviceOrientationChangedEvent(orientation));
  }

  @override
  Future<int> createCamera(
    CameraDescription cameraDescription,
    ResolutionPreset? resolutionPreset, {
    bool enableAudio = false,
  }) async =>
      _nextId++;

  @override
  Future<int> createCameraWithSettings(
    CameraDescription cameraDescription,
    MediaSettings? mediaSettings,
  ) async =>
      _nextId++;

  @override
  Future<void> initializeCamera(
    int cameraId, {
    ImageFormatGroup imageFormatGroup = ImageFormatGroup.unknown,
  }) async {
    _initEvents.add(
      CameraInitializedEvent(
        cameraId,
        1280,
        720,
        ExposureMode.auto,
        true,
        FocusMode.auto,
        true,
      ),
    );
  }

  @override
  Stream<CameraInitializedEvent> onCameraInitialized(int cameraId) =>
      _initEvents.stream.where((e) => e.cameraId == cameraId);

  @override
  Stream<CameraClosingEvent> onCameraClosing(int cameraId) =>
      _closingEvents.stream.where((e) => e.cameraId == cameraId);

  @override
  Stream<CameraErrorEvent> onCameraError(int cameraId) =>
      Stream<CameraErrorEvent>.fromFuture(Completer<CameraErrorEvent>().future);

  @override
  Stream<DeviceOrientationChangedEvent> onDeviceOrientationChanged() =>
      _orientationEvents.stream;

  @override
  Future<void> lockCaptureOrientation(
    int cameraId,
    DeviceOrientation orientation,
  ) async {
    orientationCalls.add('lock:${orientation.name}');
  }

  @override
  Future<void> unlockCaptureOrientation(int cameraId) async {
    orientationCalls.add('unlock');
  }

  @override
  Future<void> startVideoCapturing(VideoCaptureOptions options) async {
    persistentRecordingFlags.add(options.enablePersistentRecording);
  }

  @override
  Future<void> setDescriptionWhileRecording(
    CameraDescription description,
  ) async {
    setDescriptionCalls.add(description.name);
    if (failSetDescription) {
      throw PlatformException(
        code: 'setDescriptionWhileRecordingFailed',
        message: 'Simulated OEM persistent switch failure',
      );
    }
  }

  @override
  Future<void> dispose(int cameraId) async {
    disposeCalls++;
  }

  Future<void> closeStreams() async {
    await _orientationEvents.close();
    await _initEvents.close();
    await _closingEvents.close();
  }
}

class _TrackingFailingVideoPlayerPlatform extends VideoPlayerPlatform
    with MockPlatformInterfaceMixin {
  int createCalls = 0;
  int disposeCalls = 0;
  int _nextId = 1;

  @override
  Future<void> init() async {}

  @override
  Future<void> dispose(int playerId) async {
    disposeCalls++;
  }

  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async {
    createCalls++;
    final id = _nextId++;
    return id;
  }

  @override
  Stream<VideoEvent> videoEventsFor(int playerId) {
    return Stream<VideoEvent>.error(
      PlatformException(
        code: 'VideoError',
        message:
            'Video player had error androidx.media3.exoplayer.ExoPlaybackException: '
            'MediaCodecVideoRenderer error (OMX.hisi.video.decoder.avc)',
      ),
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    VisibilityDetectorController.instance.updateInterval = Duration.zero;
  });

  group('VideoMessageWidget.hasValidVideoContainerHeader', () {
    test('distinguishes valid MP4/WebM headers from HTML, truncated, and missing files',
        () async {
      final tmpDir = await Directory.systemTemp.createTemp('vnote_hdr_test_');
      try {
        final mp4File = File('${tmpDir.path}/valid.mp4');
        await mp4File.writeAsBytes(<int>[
          0x00, 0x00, 0x00, 0x18,
          0x66, 0x74, 0x79, 0x70, // 'ftyp'
          0x69, 0x73, 0x6F, 0x6D, // 'isom'
        ]);
        expect(
          await VideoMessageWidget.hasValidVideoContainerHeader(mp4File),
          isTrue,
        );

        final webmFile = File('${tmpDir.path}/valid.webm');
        await webmFile.writeAsBytes(<int>[
          0x1A, 0x45, 0xDF, 0xA3,
          0x01, 0x00, 0x00, 0x00,
          0x00, 0x00, 0x00, 0x1F,
        ]);
        expect(
          await VideoMessageWidget.hasValidVideoContainerHeader(webmFile),
          isTrue,
        );

        final htmlFile = File('${tmpDir.path}/error.mp4');
        await htmlFile.writeAsString('<html><body>403 Forbidden</body></html>');
        expect(
          await VideoMessageWidget.hasValidVideoContainerHeader(htmlFile),
          isFalse,
        );

        final shortFile = File('${tmpDir.path}/short.mp4');
        await shortFile.writeAsBytes(<int>[0x00, 0x01, 0x02]);
        expect(
          await VideoMessageWidget.hasValidVideoContainerHeader(shortFile),
          isFalse,
        );

        final missingFile = File('${tmpDir.path}/missing.mp4');
        expect(
          await VideoMessageWidget.hasValidVideoContainerHeader(missingFile),
          isFalse,
        );
      } finally {
        await tmpDir.delete(recursive: true);
      }
    });
  });

  group('MediaPlaybackCoordinator video_note failure resilience', () {
    test(
      'decoder failure clears playback, disposes controller, and does not skip or mark listened',
      () async {
        final prevPlatform = VideoPlayerPlatform.instance;
        final fakePlatform = _TrackingFailingVideoPlayerPlatform();
        VideoPlayerPlatform.instance = fakePlatform;
        addTearDown(() => VideoPlayerPlatform.instance = prevPlatform);

        final coordinator = MediaPlaybackCoordinator.instance;
        await coordinator.stopAll();

        final listenedIds = <String>[];
        final requestedNextFrom = <String>[];
        coordinator.registerChat(
          'chat_vnote_err',
          ChatPlaybackCallbacks(
            onScrollToMessage: (_) {},
            onPlayNext: (id) => requestedNextFrom.add(id),
            onBuildPlaylist: (_) => const <PlaybackTrack>[],
            onMessageListenedLocally: (id, _) => listenedIds.add(id),
          ),
        );
        addTearDown(() => coordinator.unregisterChat('chat_vnote_err'));

        const badVideoNote = PlaybackTrack(
          messageId: 'msg_vnote_bad',
          chatId: 'chat_vnote_err',
          chatType: 'private',
          mediaType: 'video_note',
          mediaUrl: '/tmp/nonexistent_video_note.mp4',
        );
        const nextVoice = PlaybackTrack(
          messageId: 'msg_voice_next',
          chatId: 'chat_vnote_err',
          chatType: 'private',
          mediaType: 'voice',
          mediaUrl: '/tmp/nonexistent_next.m4a',
        );

        await coordinator.startPlayback(
          track: badVideoNote,
          remainingQueue: const <PlaybackTrack>[nextVoice],
        );

        expect(fakePlatform.createCalls, equals(1));
        expect(fakePlatform.disposeCalls, equals(1));
        expect(coordinator.hasActiveMedia, isFalse);
        expect(coordinator.activeTrack, isNull);
        expect(coordinator.queue, isEmpty);
        expect(listenedIds, isEmpty);
        expect(requestedNextFrom, isEmpty);
      },
    );
  });

  group('VideoMessageWidget cache preservation on decoder failure', () {
    late Directory tmpAppCache;

    setUp(() async {
      tmpAppCache = await Directory.systemTemp.createTemp('vnote_cache_test_');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (MethodCall call) async => tmpAppCache.path,
      );
      MediaCacheManager.instance.clearMemoryCache();
    });

    tearDown(() async {
      MediaCacheManager.instance.clearMemoryCache();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        null,
      );
      if (await tmpAppCache.exists()) {
        await tmpAppCache.delete(recursive: true);
      }
    });

    testWidgets(
      'preserves valid cached MP4 and disposes failed controller when decoder throws',
      (WidgetTester tester) async {
        final prevPlatform = VideoPlayerPlatform.instance;
        final fakePlatform = _TrackingFailingVideoPlayerPlatform();
        VideoPlayerPlatform.instance = fakePlatform;
        addTearDown(() => VideoPlayerPlatform.instance = prevPlatform);

        final validMp4 = await tester.runAsync(() async {
          final mediaDir = Directory('${tmpAppCache.path}/theaver_media');
          await mediaDir.create(recursive: true);
          final file = File('${mediaDir.path}/valid_note.mp4');
          await file.writeAsBytes(<int>[
            0x00, 0x00, 0x00, 0x18,
            0x66, 0x74, 0x79, 0x70, // 'ftyp'
            0x69, 0x73, 0x6F, 0x6D, // 'isom'
            0x00, 0x00, 0x02, 0x00,
          ]);
          return file;
        });

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Center(
                child: VideoMessageWidget(
                  videoUrl: validMp4!.path,
                  messageId: 'm_valid_1',
                  chatId: 'c_1',
                  isMe: true,
                  sendStatus: 1,
                ),
              ),
            ),
          ),
        );
        for (var i = 0;
            i < 40 && find.byIcon(Icons.refresh).evaluate().isEmpty;
            i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 15)),
          );
          await tester.pump();
        }

        expect(find.byIcon(Icons.refresh), findsOneWidget);
        expect(fakePlatform.createCalls, equals(1));
        expect(fakePlatform.disposeCalls, equals(1));
        // Valid MP4 must remain intact on disk instead of being wiped
        final stillExists = await tester.runAsync(() => validMp4.exists());
        expect(stillExists, isTrue);
      },
    );

    testWidgets(
      'evicts corrupted non-video cached file when decoder throws',
      (WidgetTester tester) async {
        final prevPlatform = VideoPlayerPlatform.instance;
        final fakePlatform = _TrackingFailingVideoPlayerPlatform();
        VideoPlayerPlatform.instance = fakePlatform;
        addTearDown(() => VideoPlayerPlatform.instance = prevPlatform);

        final corruptMp4 = await tester.runAsync(() async {
          final mediaDir = Directory('${tmpAppCache.path}/theaver_media');
          await mediaDir.create(recursive: true);
          final file = File('${mediaDir.path}/corrupt_note.mp4');
          await file.writeAsString('<html><body>502 Bad Gateway</body></html>');
          return file;
        });

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Center(
                child: VideoMessageWidget(
                  videoUrl: corruptMp4!.path,
                  messageId: 'm_corrupt_1',
                  chatId: 'c_1',
                  isMe: true,
                  sendStatus: 1,
                ),
              ),
            ),
          ),
        );
        for (var i = 0;
            i < 40 && find.byIcon(Icons.refresh).evaluate().isEmpty;
            i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 15)),
          );
          await tester.pump();
        }

        expect(find.byIcon(Icons.refresh), findsOneWidget);
        expect(fakePlatform.createCalls, equals(1));
        expect(fakePlatform.disposeCalls, equals(1));
        // Corrupted non-video file in cache dir must be deleted
        final stillExists = await tester.runAsync(() => corruptMp4.exists());
        expect(stillExists, isFalse);
      },
    );
  });

  group('VideoNoteRecorderService.configureMobileCaptureOrientation', () {
    const fakeFrontCamera = CameraDescription(
      name: '1',
      lensDirection: CameraLensDirection.front,
      sensorOrientation: 270,
    );

    test(
      'Android in landscape primes CameraX default display rotation without forcing portraitUp',
      () async {
        final prevCameraPlatform = CameraPlatform.instance;
        final spyPlatform = _RecordingOrientationSpyCameraPlatform();
        CameraPlatform.instance = spyPlatform;
        addTearDown(() async {
          CameraPlatform.instance = prevCameraPlatform;
          await spyPlatform.closeStreams();
        });

        final ctrl = CameraController(
          fakeFrontCamera,
          ResolutionPreset.high,
          enableAudio: true,
        );
        await ctrl.initialize();
        spyPlatform.emitOrientation(DeviceOrientation.landscapeLeft);
        await Future<void>.delayed(Duration.zero);
        expect(ctrl.value.deviceOrientation, DeviceOrientation.landscapeLeft);

        await VideoNoteRecorderService.configureMobileCaptureOrientation(
          ctrl,
          platformOverride: TargetPlatform.android,
          isWebOverride: false,
        );

        expect(
          spyPlatform.orientationCalls,
          equals(<String>['lock:landscapeLeft', 'unlock']),
        );
        expect(ctrl.value.isCaptureOrientationLocked, isFalse);
        await ctrl.dispose();
      },
    );

    test(
      'Android in portrait primes default rotation and leaves capture unlocked',
      () async {
        final prevCameraPlatform = CameraPlatform.instance;
        final spyPlatform = _RecordingOrientationSpyCameraPlatform();
        CameraPlatform.instance = spyPlatform;
        addTearDown(() async {
          CameraPlatform.instance = prevCameraPlatform;
          await spyPlatform.closeStreams();
        });

        final ctrl = CameraController(
          fakeFrontCamera,
          ResolutionPreset.high,
          enableAudio: true,
        );
        await ctrl.initialize();
        spyPlatform.emitOrientation(DeviceOrientation.portraitUp);
        await Future<void>.delayed(Duration.zero);

        await VideoNoteRecorderService.configureMobileCaptureOrientation(
          ctrl,
          platformOverride: TargetPlatform.android,
          isWebOverride: false,
        );

        expect(
          spyPlatform.orientationCalls,
          equals(<String>['lock:portraitUp', 'unlock']),
        );
        expect(ctrl.value.isCaptureOrientationLocked, isFalse);
        await ctrl.dispose();
      },
    );

    test(
      'iOS, desktop, and web keep capture orientation untouched and unlocked',
      () async {
        final prevCameraPlatform = CameraPlatform.instance;
        final spyPlatform = _RecordingOrientationSpyCameraPlatform();
        CameraPlatform.instance = spyPlatform;
        addTearDown(() async {
          CameraPlatform.instance = prevCameraPlatform;
          await spyPlatform.closeStreams();
        });

        final ctrl = CameraController(
          fakeFrontCamera,
          ResolutionPreset.high,
          enableAudio: true,
        );
        await ctrl.initialize();

        await VideoNoteRecorderService.configureMobileCaptureOrientation(
          ctrl,
          platformOverride: TargetPlatform.iOS,
          isWebOverride: false,
        );
        await VideoNoteRecorderService.configureMobileCaptureOrientation(
          ctrl,
          platformOverride: TargetPlatform.windows,
          isWebOverride: false,
        );
        await VideoNoteRecorderService.configureMobileCaptureOrientation(
          ctrl,
          platformOverride: TargetPlatform.android,
          isWebOverride: true,
        );

        expect(spyPlatform.orientationCalls, isEmpty);
        expect(ctrl.value.isCaptureOrientationLocked, isFalse);
        await ctrl.dispose();
      },
    );
  });

  group('VideoNoteRecorderService seamless camera flip', () {
    const fakeFrontCamera = CameraDescription(
      name: 'front_cam',
      lensDirection: CameraLensDirection.front,
      sensorOrientation: 270,
    );
    const fakeBackCamera = CameraDescription(
      name: 'back_cam',
      lensDirection: CameraLensDirection.back,
      sensorOrientation: 90,
    );

    test('supportsSeamlessRecordingFlip enables only Android and iOS non-web',
        () {
      expect(
        VideoNoteRecorderService.supportsSeamlessRecordingFlip(
          platformOverride: TargetPlatform.android,
          isWebOverride: false,
        ),
        isTrue,
      );
      expect(
        VideoNoteRecorderService.supportsSeamlessRecordingFlip(
          platformOverride: TargetPlatform.iOS,
          isWebOverride: false,
        ),
        isTrue,
      );
      expect(
        VideoNoteRecorderService.supportsSeamlessRecordingFlip(
          platformOverride: TargetPlatform.windows,
          isWebOverride: false,
        ),
        isFalse,
      );
      expect(
        VideoNoteRecorderService.supportsSeamlessRecordingFlip(
          platformOverride: TargetPlatform.macOS,
          isWebOverride: false,
        ),
        isFalse,
      );
      expect(
        VideoNoteRecorderService.supportsSeamlessRecordingFlip(
          platformOverride: TargetPlatform.android,
          isWebOverride: true,
        ),
        isFalse,
      );
    });

    test(
      'Android and iOS switch camera in-place via setDescription without disposing controller',
      () async {
        final prevCameraPlatform = CameraPlatform.instance;
        final spyPlatform = _RecordingOrientationSpyCameraPlatform();
        CameraPlatform.instance = spyPlatform;
        addTearDown(() async {
          CameraPlatform.instance = prevCameraPlatform;
          await spyPlatform.closeStreams();
        });

        final ctrl = CameraController(
          fakeFrontCamera,
          ResolutionPreset.high,
          enableAudio: true,
        );
        await ctrl.initialize();
        await ctrl.startVideoRecording(enablePersistentRecording: true);
        expect(spyPlatform.persistentRecordingFlags, equals(<bool>[true]));

        final androidOk = await VideoNoteRecorderService.trySeamlessCameraSwitch(
          ctrl,
          fakeBackCamera,
          platformOverride: TargetPlatform.android,
          isWebOverride: false,
        );
        expect(androidOk, isTrue);
        expect(ctrl.description, equals(fakeBackCamera));
        expect(ctrl.value.isRecordingVideo, isTrue);
        expect(ctrl.value.isInitialized, isTrue);
        expect(spyPlatform.disposeCalls, equals(0));

        final iosOk = await VideoNoteRecorderService.trySeamlessCameraSwitch(
          ctrl,
          fakeFrontCamera,
          platformOverride: TargetPlatform.iOS,
          isWebOverride: false,
        );
        expect(iosOk, isTrue);
        expect(ctrl.description, equals(fakeFrontCamera));
        expect(
          spyPlatform.setDescriptionCalls,
          equals(<String>['back_cam', 'front_cam']),
        );
        expect(spyPlatform.disposeCalls, equals(0));
        await ctrl.dispose();
      },
    );

    test(
      'returns false to trigger fallback when not recording, on desktop, or when OEM rejects switch',
      () async {
        final prevCameraPlatform = CameraPlatform.instance;
        final spyPlatform = _RecordingOrientationSpyCameraPlatform();
        CameraPlatform.instance = spyPlatform;
        addTearDown(() async {
          CameraPlatform.instance = prevCameraPlatform;
          await spyPlatform.closeStreams();
        });

        final ctrl = CameraController(
          fakeFrontCamera,
          ResolutionPreset.high,
          enableAudio: true,
        );
        await ctrl.initialize();

        // Not recording yet -> false
        expect(
          await VideoNoteRecorderService.trySeamlessCameraSwitch(
            ctrl,
            fakeBackCamera,
            platformOverride: TargetPlatform.android,
            isWebOverride: false,
          ),
          isFalse,
        );
        expect(spyPlatform.setDescriptionCalls, isEmpty);

        await ctrl.startVideoRecording(enablePersistentRecording: true);

        // Desktop -> false
        expect(
          await VideoNoteRecorderService.trySeamlessCameraSwitch(
            ctrl,
            fakeBackCamera,
            platformOverride: TargetPlatform.windows,
            isWebOverride: false,
          ),
          isFalse,
        );
        expect(spyPlatform.setDescriptionCalls, isEmpty);

        // Simulated OEM failure -> catches and returns false cleanly
        spyPlatform.failSetDescription = true;
        expect(
          await VideoNoteRecorderService.trySeamlessCameraSwitch(
            ctrl,
            fakeBackCamera,
            platformOverride: TargetPlatform.android,
            isWebOverride: false,
          ),
          isFalse,
        );
        expect(spyPlatform.setDescriptionCalls, equals(<String>['back_cam']));
        expect(spyPlatform.disposeCalls, equals(0));
        await ctrl.dispose();
      },
    );
  });

  group('VideoMessageWidget transcript bubble theming', () {
    testWidgets(
      'uses ViewportGradientBox with chat bubble color, gradient, radius, and text color',
      (WidgetTester tester) async {
        const outgoingGrad = <Color>[Color(0xFF7B4DFF), Color(0xFF2EA6FF)];
        const incomingGrad = <Color>[Color(0xFF2C313C), Color(0xFF1E222B)];
        const testPalette = TheavPalette(
          primary: Color(0xFF2EA6FF),
          onPrimary: Colors.white,
          background: Color(0xFF101318),
          surface: Color(0xFF1A1E26),
          onSurface: Colors.white,
          appBarBackground: Color(0xFF1A1E26),
          appBarForeground: Colors.white,
          chatBubbleOutgoing: Color(0xFF2EA6FF),
          chatBubbleOutgoingText: Color(0xFFFDFDFF),
          chatBubbleOutgoingSubtext: Colors.white70,
          chatBubbleIncoming: Color(0xFF252A34),
          chatBubbleIncomingText: Color(0xFFE8EDF5),
          chatBubbleIncomingSubtext: Colors.white60,
          chatDateBadge: Colors.grey,
          chatDateBadgeText: Colors.white,
          chatBubbleOutgoingGradient: outgoingGrad,
          chatBubbleIncomingGradient: incomingGrad,
        );
        const testExt = TheavThemeExtension(
          palette: testPalette,
          wallpaper: TheavWallpaper(type: 'color', backgroundColor: Colors.black),
          bubbleRadius: 18.0,
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark().copyWith(extensions: const [testExt]),
            home: Scaffold(
              body: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  VideoMessageWidget(
                    videoUrl: '',
                    messageId: 'v_out',
                    isMe: true,
                    sendStatus: 1,
                    transcriptText: 'Исходящая расшифровка',
                    transcriptLanguage: 'ru',
                    onTranscribeTap: () {},
                  ),
                  VideoMessageWidget(
                    videoUrl: '',
                    messageId: 'v_in',
                    isMe: false,
                    sendStatus: 1,
                    transcriptText: 'Входящая расшифровка',
                    transcriptLanguage: 'ru',
                    onTranscribeTap: () {},
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final surfaces = tester
            .widgetList<ViewportGradientBox>(
              find.byKey(const ValueKey<String>('video_transcript_bubble_surface')),
            )
            .toList();
        expect(surfaces.length, equals(2));

        // Outgoing transcript bubble
        expect(surfaces[0].gradientColors, equals(outgoingGrad));
        expect(surfaces[0].solidColor, equals(testPalette.chatBubbleOutgoing));
        expect(surfaces[0].borderRadius, equals(BorderRadius.circular(18.0)));
        expect(surfaces[0].isMe, isTrue);

        // Incoming transcript bubble
        expect(surfaces[1].gradientColors, equals(incomingGrad));
        expect(surfaces[1].solidColor, equals(testPalette.chatBubbleIncoming));
        expect(surfaces[1].borderRadius, equals(BorderRadius.circular(18.0)));
        expect(surfaces[1].isMe, isFalse);

        // Text colors match chat bubble palette and no stray Divider exists
        final outText = tester.widget<Text>(find.text('Исходящая расшифровка'));
        expect(outText.style?.color, equals(testPalette.chatBubbleOutgoingText));
        final inText = tester.widget<Text>(find.text('Входящая расшифровка'));
        expect(inText.style?.color, equals(testPalette.chatBubbleIncomingText));
        expect(find.byType(Divider), findsNothing);
      },
    );

    testWidgets(
      'video transcript bubble opens and closes smoothly without outer hard-edge clip',
      (WidgetTester tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Center(
                child: VideoMessageWidget(
                  videoUrl: 'https://example.com/note.mp4',
                  messageId: 'v_anim_1',
                  isMe: true,
                  sendStatus: 1,
                  transcriptText: 'Плавная расшифровка кружочка',
                  transcriptLanguage: 'ru',
                  onTranscribeTap: () {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final revealFinder =
            find.byKey(const ValueKey<String>('video_transcript_reveal'));
        final surfaceFinder =
            find.byKey(const ValueKey<String>('video_transcript_bubble_surface'));
        final toggleFinder =
            find.byKey(const ValueKey<String>('video_transcribe_toggle'));

        expect(revealFinder, findsOneWidget);
        expect(surfaceFinder, findsOneWidget);
        // No AnimatedSize clipping OUTSIDE the rounded ViewportGradientBox.
        expect(
          find.ancestor(
            of: surfaceFinder,
            matching: find.byType(AnimatedSize),
          ),
          findsNothing,
        );

        // Collapse via toggle -> stays mounted mid-animation (smooth exit),
        // then unmounts cleanly after 210ms reverseDuration.
        await tester.tap(toggleFinder);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 80));
        expect(surfaceFinder, findsOneWidget);
        await tester.pumpAndSettle();
        expect(surfaceFinder, findsNothing);

        // Re-expand via toggle -> blooms smoothly back to full scale & opacity.
        await tester.tap(toggleFinder);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 90));
        expect(surfaceFinder, findsOneWidget);
        await tester.pumpAndSettle();
        expect(surfaceFinder, findsOneWidget);
      },
    );
  });
}
