// ignore_for_file: depend_on_referenced_packages
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:theaver/services/media_cache_manager.dart';
import 'package:theaver/services/media_playback_coordinator.dart';
import 'package:theaver/widgets/message/video_message_widget.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';
import 'package:visibility_detector/visibility_detector.dart';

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
}
