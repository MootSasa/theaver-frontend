import 'dart:async';
import 'dart:io';

import 'package:audio_session/audio_session.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:theaver/services/proximity_audio_service.dart';
import 'package:theaver/services/settings_service.dart';
import 'package:theaver/services/video_note_playback_service.dart';
import 'package:theaver/services/voice_playback_service.dart';
import 'package:video_player/video_player.dart';

class _FakeVideoPlayerController extends Fake
    implements VideoPlayerController {
  _FakeVideoPlayerController({bool isPlaying = false})
      : _value = VideoPlayerValue(
          duration: const Duration(seconds: 15),
          isInitialized: true,
          isPlaying: isPlaying,
        );

  VideoPlayerValue _value;
  final List<VoidCallback> _listeners = <VoidCallback>[];

  int playCalls = 0;
  int pauseCalls = 0;
  double lastVolume = 1.0;
  double lastPlaybackSpeed = 1.0;

  @override
  VideoPlayerValue get value => _value;

  @override
  set value(VideoPlayerValue newValue) {
    _value = newValue;
    for (final listener in List<VoidCallback>.from(_listeners)) {
      listener();
    }
  }

  @override
  void addListener(VoidCallback listener) {
    _listeners.add(listener);
  }

  @override
  void removeListener(VoidCallback listener) {
    _listeners.remove(listener);
  }

  @override
  Future<void> play() async {
    playCalls++;
    value = _value.copyWith(isPlaying: true);
  }

  @override
  Future<void> pause() async {
    pauseCalls++;
    value = _value.copyWith(isPlaying: false);
  }

  @override
  Future<void> seekTo(Duration position) async {
    value = _value.copyWith(position: position);
  }

  @override
  Future<void> setVolume(double volume) async {
    lastVolume = volume;
  }

  @override
  Future<void> setPlaybackSpeed(double speed) async {
    lastPlaybackSpeed = speed;
  }

  @override
  Future<void> dispose() async {
    _listeners.clear();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const MethodChannel proximityMethodChannel =
      MethodChannel('app.theaver.messenger/proximity');
  const EventChannel proximityEventChannel =
      EventChannel('app.theaver.messenger/proximity_events');
  const MethodChannel justAudioChannel =
      MethodChannel('com.ryanheise.just_audio.methods');
  const MethodChannel audioSessionChannel =
      MethodChannel('com.ryanheise.audio_session');
  const MethodChannel pathProviderChannel =
      MethodChannel('plugins.flutter.io/path_provider');
  const MethodChannel mediaSessionChannel =
      MethodChannel('app.theaver.messenger/media_session');

  late List<MethodCall> proximityCalls;
  final List<String> justAudioCalls = <String>[];
  Completer<void>? loadCompleter;
  MockStreamHandlerEventSink? eventSink;
  MockStreamHandlerEventSink? latestPlayerEventSink;
  bool startMonitoringResult = true;
  bool setEarpieceResult = true;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    messenger.setMockMethodCallHandler(
      pathProviderChannel,
      (MethodCall call) async => '/tmp',
    );
    final Set<String> activePlayerIds = <String>{};
    messenger.setMockMethodCallHandler(
      justAudioChannel,
      (MethodCall call) async {
        justAudioCalls.add(call.method);
        if (call.method == 'disposePlayer') {
          final id = (call.arguments as Map?)?['id']?.toString();
          if (id != null) {
            activePlayerIds.remove(id);
          }
          return <String, Object?>{};
        }
        if (call.method == 'init') {
          final id =
              (call.arguments as Map?)?['id']?.toString() ?? 'test_player';
          activePlayerIds.add(id);
          MockStreamHandlerEventSink? playerEventSink;
          messenger.setMockMethodCallHandler(
            MethodChannel('com.ryanheise.just_audio.methods.$id'),
            (MethodCall playerCall) async {
              justAudioCalls.add(playerCall.method);
              if (playerCall.method == 'load') {
                final gate = loadCompleter;
                if (gate != null && !gate.isCompleted) {
                  await gate.future;
                }
                if (activePlayerIds.contains(id)) {
                  try {
                    playerEventSink?.success(<String, Object?>{
                      'processingState': 3, // ProcessingStateMessage.ready
                      'updateTime': DateTime.now().millisecondsSinceEpoch,
                      'updatePosition': 0,
                      'bufferedPosition': 10000000,
                      'duration': 10000000,
                      'icyMetadata': null,
                      'currentIndex': 0,
                      'androidAudioSessionId': null,
                    });
                  } catch (_) {}
                }
                return <String, Object?>{'duration': 10000000};
              }
              return <String, Object?>{};
            },
          );
          messenger.setMockStreamHandler(
            EventChannel('com.ryanheise.just_audio.events.$id'),
            MockStreamHandler.inline(
              onListen: (Object? arguments, MockStreamHandlerEventSink events) {
                playerEventSink = events;
                latestPlayerEventSink = events;
              },
              onCancel: (Object? arguments) {
                activePlayerIds.remove(id);
                if (identical(latestPlayerEventSink, playerEventSink)) {
                  latestPlayerEventSink = null;
                }
                playerEventSink = null;
              },
            ),
          );
          messenger.setMockStreamHandler(
            EventChannel('com.ryanheise.just_audio.data.$id'),
            MockStreamHandler.inline(
              onListen: (Object? arguments, MockStreamHandlerEventSink events) {},
              onCancel: (Object? arguments) {},
            ),
          );
          return <String, Object?>{'id': id};
        }
        if (call.method == 'load') {
          return <String, Object?>{'duration': 10000000};
        }
        return <String, Object?>{};
      },
    );
    messenger.setMockMethodCallHandler(
      audioSessionChannel,
      (MethodCall call) async => null,
    );
    messenger.setMockMethodCallHandler(
      mediaSessionChannel,
      (MethodCall call) async => true,
    );

    await SettingsService().init();
  });

  tearDownAll(() {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(pathProviderChannel, null);
    messenger.setMockMethodCallHandler(justAudioChannel, null);
    messenger.setMockMethodCallHandler(audioSessionChannel, null);
    messenger.setMockMethodCallHandler(mediaSessionChannel, null);
  });

  setUp(() async {
    proximityCalls = <MethodCall>[];
    justAudioCalls.clear();
    loadCompleter = null;
    eventSink = null;
    startMonitoringResult = true;
    setEarpieceResult = true;

    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    messenger.setMockMethodCallHandler(
      proximityMethodChannel,
      (MethodCall call) async {
        proximityCalls.add(call);
        switch (call.method) {
          case 'startMonitoring':
            return startMonitoringResult;
          case 'stopMonitoring':
            return true;
          case 'setEarpieceMode':
            return setEarpieceResult;
          default:
            return null;
        }
      },
    );

    messenger.setMockStreamHandler(
      proximityEventChannel,
      MockStreamHandler.inline(
        onListen: (Object? arguments, MockStreamHandlerEventSink events) {
          eventSink = events;
        },
        onCancel: (Object? arguments) {
          eventSink = null;
        },
      ),
    );

    await SettingsService().setRaiseToListen(true);
    await ProximityAudioService.instance.resetForTesting();
    ProximityAudioService.instance.debugIsSupportedOverride = true;
    ProximityAudioService.instance.registerListeners();
  });

  tearDown(() async {
    VideoNotePlaybackService().stopActivePlayback();
    await VoicePlaybackService().stopVoice();
    await ProximityAudioService.instance.resetForTesting();
    await SettingsService().setRaiseToListen(true);

    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(proximityMethodChannel, null);
    messenger.setMockStreamHandler(proximityEventChannel, null);
    eventSink = null;
  });

  Future<void> emitProximity(bool near) async {
    eventSink?.success(near);
    await pumpEventQueue();
  }

  group('ProximityAudioService channel lifecycle', () {
    test(
      'starts and stops monitoring when open chat is registered and unregistered',
      () async {
        final service = ProximityAudioService.instance;
        expect(service.isMonitoring, isFalse);

        service.registerOpenChat(
          'chat_1',
          onRaiseToListenFirstUnplayed: () async => false,
        );
        await pumpEventQueue();

        expect(service.isMonitoring, isTrue);
        expect(
          proximityCalls.map((c) => c.method).toList(),
          equals(<String>['startMonitoring']),
        );
        expect(eventSink, isNotNull);

        service.unregisterOpenChat('chat_1');
        await pumpEventQueue();

        expect(service.isMonitoring, isFalse);
        expect(service.isNear, isFalse);
        expect(service.isEarpieceActive, isFalse);
        expect(
          proximityCalls.map((c) => c.method).toList(),
          equals(<String>['startMonitoring', 'stopMonitoring']),
        );
        expect(eventSink, isNull);
      },
    );

    test(
      'does not start monitoring when startMonitoring returns false (no sensor)',
      () async {
        startMonitoringResult = false;
        final service = ProximityAudioService.instance;

        service.registerOpenChat(
          'chat_no_sensor',
          onRaiseToListenFirstUnplayed: () async => false,
        );
        await pumpEventQueue();

        expect(service.isMonitoring, isFalse);
        expect(eventSink, isNull);
        expect(
          proximityCalls.map((c) => c.method).toList(),
          equals(<String>['startMonitoring']),
        );
      },
    );

    test(
      'Mode B raise-to-listen switches to earpiece when callback starts playback and restores speaker if nothing unplayed',
      () async {
        final service = ProximityAudioService.instance;
        bool shouldStart = false;
        int callbackCount = 0;

        service.registerOpenChat(
          'chat_mode_b',
          onRaiseToListenFirstUnplayed: () async {
            callbackCount++;
            return shouldStart;
          },
        );
        await pumpEventQueue();

        // Raise to ear with nothing unplayed -> enables earpiece briefly, then restores speaker.
        await emitProximity(true);
        expect(callbackCount, equals(1));
        expect(service.isNear, isTrue);
        expect(service.isEarpieceActive, isFalse);
        expect(
          proximityCalls
              .where((c) => c.method == 'setEarpieceMode')
              .map((c) => (c.arguments as Map)['enabled'])
              .toList(),
          equals(<bool>[true, false]),
        );

        // Move away, then raise again with an unplayed message -> stays on earpiece.
        await emitProximity(false);
        shouldStart = true;
        proximityCalls.clear();

        await emitProximity(true);
        expect(callbackCount, equals(2));
        expect(service.isEarpieceActive, isTrue);
        expect(
          proximityCalls
              .where((c) => c.method == 'setEarpieceMode')
              .map((c) => (c.arguments as Map)['enabled'])
              .toList(),
          equals(<bool>[true]),
        );

        // Unregistering chat while near cleanly resets _isNear and restores speaker before stopMonitoring.
        proximityCalls.clear();
        service.unregisterOpenChat('chat_mode_b');
        await pumpEventQueue();

        expect(service.isMonitoring, isFalse);
        expect(service.isNear, isFalse);
        expect(service.isEarpieceActive, isFalse);
        expect(
          proximityCalls.map((c) => c.method).toList(),
          equals(<String>['setEarpieceMode', 'stopMonitoring']),
        );
        expect(
          (proximityCalls.first.arguments as Map)['enabled'],
          isFalse,
        );
      },
    );

    test(
      'disabling raiseToListen setting stops active monitoring and restores speaker',
      () async {
        final service = ProximityAudioService.instance;
        service.registerOpenChat(
          'chat_setting',
          onRaiseToListenFirstUnplayed: () async => true,
        );
        await pumpEventQueue();
        await emitProximity(true);
        expect(service.isEarpieceActive, isTrue);

        proximityCalls.clear();
        await SettingsService().setRaiseToListen(false);
        await pumpEventQueue();

        expect(service.isMonitoring, isFalse);
        expect(service.isNear, isFalse);
        expect(service.isEarpieceActive, isFalse);
        expect(
          proximityCalls.map((c) => c.method).toList(),
          equals(<String>['setEarpieceMode', 'stopMonitoring']),
        );
        expect((proximityCalls.first.arguments as Map)['enabled'], isFalse);
      },
    );

    test(
      'setEarpieceMode(true) clears _isEarpieceActive if native rejects (e.g. active call)',
      () async {
        setEarpieceResult = false;
        final service = ProximityAudioService.instance;

        await service.setEarpieceMode(true);
        expect(service.isEarpieceActive, isFalse);
      },
    );
  });

  group('ProximityAudioService + VideoNotePlaybackService integration', () {
    test(
      'routes playing video note to earpiece on near, pauses & restores speaker on far, and resumes on near',
      () async {
        final proximity = ProximityAudioService.instance;
        final videoService = VideoNotePlaybackService();
        final controller = _FakeVideoPlayerController(isPlaying: true);

        videoService.setActivePlayback(
          messageId: 'vnote_1',
          videoUrl: 'https://example.com/note.mp4',
          controller: controller,
          chatId: 'chat_v1',
        );
        await pumpEventQueue();

        expect(videoService.hasActiveVideo, isTrue);
        expect(videoService.isPlaying, isTrue);
        expect(proximity.isMonitoring, isTrue);
        expect(
          proximityCalls.map((c) => c.method).toList(),
          equals(<String>['startMonitoring']),
        );

        // 1. Phone raised to ear while video note is playing -> switch to earpiece, keep playing.
        proximityCalls.clear();
        await emitProximity(true);

        expect(proximity.isNear, isTrue);
        expect(proximity.isEarpieceActive, isTrue);
        expect(controller.pauseCalls, equals(0));
        expect(videoService.isPlaying, isTrue);
        expect(
          proximityCalls
              .map((c) => '${c.method}:${(c.arguments as Map?)?['enabled']}')
              .toList(),
          equals(<String>['setEarpieceMode:true']),
        );

        // 2. Phone moved away from ear -> pause video note and restore speaker routing.
        proximityCalls.clear();
        await emitProximity(false);

        expect(proximity.isNear, isFalse);
        expect(proximity.isEarpieceActive, isFalse);
        expect(controller.pauseCalls, equals(1));
        expect(videoService.isPlaying, isFalse);
        expect(
          proximityCalls
              .map((c) => '${c.method}:${(c.arguments as Map?)?['enabled']}')
              .toList(),
          equals(<String>['setEarpieceMode:false']),
        );

        // 3. Phone raised to ear again while video note is paused -> switch to earpiece and resume.
        proximityCalls.clear();
        await emitProximity(true);

        expect(proximity.isNear, isTrue);
        expect(proximity.isEarpieceActive, isTrue);
        expect(controller.playCalls, equals(1));
        expect(videoService.isPlaying, isTrue);
        expect(
          proximityCalls
              .map((c) => '${c.method}:${(c.arguments as Map?)?['enabled']}')
              .toList(),
          equals(<String>['setEarpieceMode:true']),
        );

        // 4. Stopping active video note stops monitoring and restores speaker cleanly.
        proximityCalls.clear();
        videoService.stopActivePlayback();
        await pumpEventQueue();

        expect(videoService.hasActiveVideo, isFalse);
        expect(proximity.isMonitoring, isFalse);
        expect(proximity.isNear, isFalse);
        expect(proximity.isEarpieceActive, isFalse);
        expect(
          proximityCalls.map((c) => c.method).toList(),
          equals(<String>['setEarpieceMode', 'stopMonitoring']),
        );
        expect((proximityCalls.first.arguments as Map)['enabled'], isFalse);
      },
    );

    test(
      'pauses monitoring on app paused while near ear and resumes cleanly on resumed',
      () async {
        final proximity = ProximityAudioService.instance;
        proximity.registerOpenChat(
          'chat_lifecycle',
          onRaiseToListenFirstUnplayed: () async => false,
        );
        await pumpEventQueue();
        expect(proximity.isMonitoring, isTrue);

        // Move phone near ear.
        await emitProximity(true);
        expect(proximity.isNear, isTrue);
        proximityCalls.clear();

        // Simulate Activity onPause -> AppLifecycleState.paused.
        proximity.didChangeAppLifecycleState(AppLifecycleState.paused);
        await pumpEventQueue();

        expect(proximity.isMonitoring, isFalse);
        expect(proximity.isNear, isFalse);
        expect(proximity.isEarpieceActive, isFalse);
        expect(
          proximityCalls.map((c) => c.method).toList(),
          containsAll(<String>['stopMonitoring']),
        );

        // Resume app -> monitoring must automatically restart.
        proximityCalls.clear();
        proximity.didChangeAppLifecycleState(AppLifecycleState.resumed);
        await pumpEventQueue();

        expect(proximity.isMonitoring, isTrue);
        expect(
          proximityCalls.map((c) => c.method).toList(),
          contains('startMonitoring'),
        );

        // Simulate runtime permission dialog or split-screen focus loss (inactive -> resumed).
        proximityCalls.clear();
        proximity.didChangeAppLifecycleState(AppLifecycleState.inactive);
        await pumpEventQueue();
        expect(proximity.isMonitoring, isFalse);
        expect(
          proximityCalls.map((c) => c.method).toList(),
          contains('stopMonitoring'),
        );

        proximityCalls.clear();
        proximity.didChangeAppLifecycleState(AppLifecycleState.resumed);
        await pumpEventQueue();
        expect(proximity.isMonitoring, isTrue);
        expect(
          proximityCalls.map((c) => c.method).toList(),
          contains('startMonitoring'),
        );

        // Simulate rapid back-to-back inactive -> resumed WITHOUT awaiting between them:
        // stale stopMonitoring must NOT run after startMonitoring!
        proximityCalls.clear();
        await emitProximity(true); // so setEarpieceMode(false) also runs inside _stopMonitoring
        proximityCalls.clear();
        proximity.didChangeAppLifecycleState(AppLifecycleState.inactive);
        proximity.didChangeAppLifecycleState(AppLifecycleState.resumed);
        await pumpEventQueue();

        expect(proximity.isMonitoring, isTrue);
        final methods = proximityCalls.map((c) => c.method).toList();
        expect(methods, contains('startMonitoring'));
        expect(methods, isNot(contains('stopMonitoring')));
        expect(eventSink, isNotNull);
      },
    );

    test(
      'aborts Raise-to-Listen playback if phone moves away while callback awaits',
      () async {
        final proximity = ProximityAudioService.instance;
        final controller = _FakeVideoPlayerController(isPlaying: true);
        final videoService = VideoNotePlaybackService();

        final callbackStarted = Completer<void>();
        final completeCallback = Completer<bool>();

        proximity.registerOpenChat(
          'chat_race',
          onRaiseToListenFirstUnplayed: () async {
            callbackStarted.complete();
            final ok = await completeCallback.future;
            if (ok) {
              videoService.setActivePlayback(
                messageId: 'vid_race',
                videoUrl: 'https://cdn.example.com/race.mp4',
                controller: controller,
                chatId: 'chat_race',
              );
            }
            return ok;
          },
        );
        await pumpEventQueue();

        // Phone goes near -> awaits callback.
        eventSink?.success(true);
        await callbackStarted.future;

        // Phone moves away BEFORE callback completes!
        await emitProximity(false);
        expect(proximity.isNear, isFalse);

        // Now async callback finishes and starts playback; race guard must immediately pause & restore routing.
        completeCallback.complete(true);
        await pumpEventQueue();

        expect(controller.pauseCalls, greaterThanOrEqualTo(1));
        expect(proximity.isEarpieceActive, isFalse);
      },
    );

    test(
      'rapid near -> far -> near keeps active earpiece playback when older near callback completes',
      () async {
        final proximity = ProximityAudioService.instance;
        final controller = _FakeVideoPlayerController(isPlaying: true);
        final videoService = VideoNotePlaybackService();

        final firstStarted = Completer<void>();
        final completeFirst = Completer<bool>();
        int invokeCount = 0;

        proximity.registerOpenChat(
          'chat_reraise',
          onRaiseToListenFirstUnplayed: () async {
            invokeCount++;
            if (invokeCount == 1) {
              firstStarted.complete();
              return completeFirst.future;
            }
            videoService.setActivePlayback(
              messageId: 'vid_active',
              videoUrl: 'https://cdn.example.com/active.mp4',
              controller: controller,
              chatId: 'chat_reraise',
            );
            return true;
          },
        );
        await pumpEventQueue();

        // 1. Raise near -> suspends on first callback.
        eventSink?.success(true);
        await firstStarted.future;

        // 2. Lower far, then immediately re-raise near.
        await emitProximity(false);
        await emitProximity(true);
        expect(proximity.isNear, isTrue);
        expect(proximity.isEarpieceActive, isTrue);
        expect(videoService.isPlaying, isTrue);

        // 3. Stale first callback completes after user is already near again -> must NOT pause or disable earpiece!
        final pauseCallsBefore = controller.pauseCalls;
        completeFirst.complete(true);
        await pumpEventQueue();

        expect(controller.pauseCalls, equals(pauseCallsBefore));
        expect(videoService.isPlaying, isTrue);
        expect(proximity.isEarpieceActive, isTrue);
      },
    );

    test(
      'lowering phone while VoicePlaybackService is active sets pauseRequestedWhileLoading and prevents speaker playback',
      () async {
        final proximity = ProximityAudioService.instance;
        final voiceService = VoicePlaybackService();
        final gate = Completer<void>();
        loadCompleter = gate;
        final tempFile = File(
          '${Directory.systemTemp.path}/theaver_prox_load_${DateTime.now().microsecondsSinceEpoch}.ogg',
        )..writeAsBytesSync(const <int>[0x4F, 0x67, 0x67, 0x53]);
        addTearDown(() {
          if (!gate.isCompleted) {
            gate.complete();
          }
          loadCompleter = null;
          if (tempFile.existsSync()) {
            tempFile.deleteSync();
          }
        });

        final playFuture = voiceService.playVoice(
          messageId: 'v_loading_1',
          audioUrl: tempFile.path,
          chatId: 'chat_voice_load',
        );
        await pumpEventQueue();
        expect(eventSink, isNotNull);
        await emitProximity(true);
        expect(voiceService.hasActiveAudio, isTrue);
        expect(proximity.isEarpieceActive, isTrue);

        // Lower phone during load -> pauseVoice flags pauseRequestedWhileLoading & drops earpiece.
        await emitProximity(false);
        expect(voiceService.debugPauseRequestedWhileLoading, isTrue);
        expect(proximity.isEarpieceActive, isFalse);

        // Finish loading -> must NOT invoke 'play' aloud on speaker!
        gate.complete();
        await playFuture;
        await pumpEventQueue();
        expect(justAudioCalls, isNot(contains('play')));
      },
    );

    test(
      're-invoking playVoice for a loading track after switching tracks never replays previous track',
      () async {
        final voiceService = VoicePlaybackService();
        final fileA = File(
          '${Directory.systemTemp.path}/theaver_prox_a_${DateTime.now().microsecondsSinceEpoch}.ogg',
        )..writeAsBytesSync(const <int>[0x4F, 0x67, 0x67, 0x53]);
        final fileB = File(
          '${Directory.systemTemp.path}/theaver_prox_b_${DateTime.now().microsecondsSinceEpoch}.ogg',
        )..writeAsBytesSync(const <int>[0x4F, 0x67, 0x67, 0x53]);
        final gateB = Completer<void>();
        addTearDown(() {
          if (!gateB.isCompleted) {
            gateB.complete();
          }
          loadCompleter = null;
          if (fileA.existsSync()) fileA.deleteSync();
          if (fileB.existsSync()) fileB.deleteSync();
        });

        await voiceService.playVoice(
          messageId: 'track_a',
          audioUrl: fileA.path,
          chatId: 'chat_switch',
        );
        justAudioCalls.clear();

        // Switch to track B and hold load on gateB, then trigger track B again while loading.
        loadCompleter = gateB;
        final firstB = voiceService.playVoice(
          messageId: 'track_b',
          audioUrl: fileB.path,
          chatId: 'chat_switch',
        );
        await pumpEventQueue();
        expect(voiceService.isLoading, isTrue);
        expect(justAudioCalls, contains('pause'));
        expect(justAudioCalls, isNot(contains('play')));

        final secondB = voiceService.playVoice(
          messageId: 'track_b',
          audioUrl: fileB.path,
          chatId: 'chat_switch',
        );
        await pumpEventQueue();
        expect(justAudioCalls, isNot(contains('play')));

        gateB.complete();
        await Future.wait(<Future<void>>[firstB, secondB]);
        await pumpEventQueue();
        expect(voiceService.activeMessageId, equals('track_b'));
        expect(voiceService.activeAudioUrl, equals(fileB.path));
        expect(justAudioCalls.where((m) => m == 'play').length, equals(1));
      },
    );

    test(
      'pauseVoice in the microtask window right after play still calls player.pause()',
      () async {
        final voiceService = VoicePlaybackService();
        final tempFile = File(
          '${Directory.systemTemp.path}/theaver_prox_pause_${DateTime.now().microsecondsSinceEpoch}.ogg',
        )..writeAsBytesSync(const <int>[0x4F, 0x67, 0x67, 0x53]);
        addTearDown(() {
          if (tempFile.existsSync()) tempFile.deleteSync();
        });

        await voiceService.playVoice(
          messageId: 'v_microtask_pause',
          audioUrl: tempFile.path,
          chatId: 'chat_microtask_pause',
        );
        // playerStateStream hasn't delivered state.playing=true yet so service.isPlaying is still false,
        // yet _player.play() synchronously flipped _player.playing=true.
        expect(voiceService.isPlaying, isFalse);

        justAudioCalls.clear();
        await voiceService.pauseVoice();
        await pumpEventQueue();
        expect(voiceService.debugPauseRequestedWhileLoading, isTrue);
        expect(voiceService.isPlaying, isFalse);
        expect(justAudioCalls, contains('pause'));
        expect(justAudioCalls, isNot(contains('play')));
      },
    );

    test(
      'auto-advance on track completion does not cascade or skip the next voice track',
      () async {
        final voiceService = VoicePlaybackService();
        final fileA = File(
          '${Directory.systemTemp.path}/theaver_prox_adv_a_${DateTime.now().microsecondsSinceEpoch}.ogg',
        )..writeAsBytesSync(const <int>[0x4F, 0x67, 0x67, 0x53]);
        final fileB = File(
          '${Directory.systemTemp.path}/theaver_prox_adv_b_${DateTime.now().microsecondsSinceEpoch}.ogg',
        )..writeAsBytesSync(const <int>[0x4F, 0x67, 0x67, 0x53]);
        final prevCallback = voiceService.onPlayNextRequested;
        addTearDown(() {
          voiceService.onPlayNextRequested = prevCallback;
          if (fileA.existsSync()) fileA.deleteSync();
          if (fileB.existsSync()) fileB.deleteSync();
        });

        final advancedFrom = <String>[];
        voiceService.onPlayNextRequested = (String finishedId) {
          advancedFrom.add(finishedId);
          if (finishedId == 'adv_a') {
            unawaited(
              voiceService.playVoice(
                messageId: 'adv_b',
                audioUrl: fileB.path,
                chatId: 'chat_adv',
              ),
            );
          }
        };

        await voiceService.playVoice(
          messageId: 'adv_a',
          audioUrl: fileA.path,
          chatId: 'chat_adv',
        );
        await pumpEventQueue();
        expect(latestPlayerEventSink, isNotNull);

        justAudioCalls.clear();
        latestPlayerEventSink!.success(<String, Object?>{
          'processingState': 4, // ProcessingStateMessage.completed
          'updateTime': DateTime.now().millisecondsSinceEpoch,
          'updatePosition': 10000000,
          'bufferedPosition': 10000000,
          'duration': 10000000,
          'icyMetadata': null,
          'currentIndex': 0,
          'androidAudioSessionId': null,
        });
        await pumpEventQueue();

        expect(advancedFrom, equals(<String>['adv_a']));
        expect(voiceService.activeMessageId, equals('adv_b'));
        expect(justAudioCalls, contains('play'));
      },
    );

    test(
      'transient audio interruption preserves auto-resume while manual pause clears it',
      () async {
        final voiceService = VoicePlaybackService();
        final tempFile = File(
          '${Directory.systemTemp.path}/theaver_prox_int_${DateTime.now().microsecondsSinceEpoch}.ogg',
        )..writeAsBytesSync(const <int>[0x4F, 0x67, 0x67, 0x53]);
        addTearDown(() {
          if (tempFile.existsSync()) tempFile.deleteSync();
        });

        await voiceService.playVoice(
          messageId: 'v_interrupt',
          audioUrl: tempFile.path,
          chatId: 'chat_interrupt',
        );
        await pumpEventQueue();

        justAudioCalls.clear();
        voiceService.handleAudioInterruption(
          AudioInterruptionEvent(true, AudioInterruptionType.pause),
        );
        await pumpEventQueue();

        expect(voiceService.debugWasInterruptedWhilePlaying, isTrue);
        expect(justAudioCalls, contains('pause'));

        justAudioCalls.clear();
        voiceService.handleAudioInterruption(
          AudioInterruptionEvent(false, AudioInterruptionType.pause),
        );
        await pumpEventQueue();

        expect(voiceService.debugWasInterruptedWhilePlaying, isFalse);
        expect(justAudioCalls, contains('play'));

        // User manually pauses -> clears interruption resume flag.
        voiceService.handleAudioInterruption(
          AudioInterruptionEvent(true, AudioInterruptionType.duck),
        );
        await pumpEventQueue();
        expect(voiceService.debugWasInterruptedWhilePlaying, isTrue);

        await voiceService.pauseVoice();
        expect(voiceService.debugWasInterruptedWhilePlaying, isFalse);

        justAudioCalls.clear();
        voiceService.handleAudioInterruption(
          AudioInterruptionEvent(false, AudioInterruptionType.duck),
        );
        await pumpEventQueue();
        expect(justAudioCalls, isNot(contains('play')));
      },
    );
  });
}
