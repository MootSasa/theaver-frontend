import 'dart:async';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:theaver/models/call_models.dart';
import 'package:theaver/services/call_state_provider.dart';
import 'package:theaver/services/notification_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('CallStream R29 serialization and copyWith', () {
    test('toJson -> fromJson round-trip preserves contentHint detail', () {
      const original = CallStream(
        id: 'stream-1',
        callId: 'call-42',
        streamerId: 'user-7',
        streamerName: 'Alice',
        sourceType: 'window',
        resolutionWidth: 2560,
        resolutionHeight: 1440,
        fps: 60,
        bitrateKbps: 10000,
        codec: 'AV1',
        contentHint: 'detail',
        hasSystemAudio: false,
        thumbnailUrl: 'https://cdn.theaver.app/thumb.webp',
        viewerCount: 5,
      );

      final roundTripped = CallStream.fromJson(original.toJson());

      expect(roundTripped.id, 'stream-1');
      expect(roundTripped.callId, 'call-42');
      expect(roundTripped.streamerId, 'user-7');
      expect(roundTripped.streamerName, 'Alice');
      expect(roundTripped.sourceType, 'window');
      expect(roundTripped.resolutionWidth, 2560);
      expect(roundTripped.resolutionHeight, 1440);
      expect(roundTripped.fps, 60);
      expect(roundTripped.bitrateKbps, 10000);
      expect(roundTripped.codec, 'AV1');
      expect(roundTripped.contentHint, 'detail');
      expect(roundTripped.hasSystemAudio, isFalse);
      expect(roundTripped.thumbnailUrl, 'https://cdn.theaver.app/thumb.webp');
      expect(roundTripped.viewerCount, 5);
    });

    test('toJson -> fromJson round-trip preserves contentHint motion', () {
      const original = CallStream(
        id: 'stream-2',
        callId: 'call-42',
        streamerId: 'user-8',
        streamerName: 'Bob',
        sourceType: 'screen',
        resolutionWidth: 1920,
        resolutionHeight: 1080,
        fps: 120,
        bitrateKbps: 14000,
        codec: 'VP9',
        contentHint: 'motion',
        hasSystemAudio: true,
        viewerCount: 2,
      );

      final roundTripped = CallStream.fromJson(original.toJson());

      expect(roundTripped.contentHint, 'motion');
      expect(roundTripped.fps, 120);
      expect(roundTripped.bitrateKbps, 14000);
      expect(roundTripped.codec, 'VP9');
      expect(roundTripped.hasSystemAudio, isTrue);
    });

    test('fromJson maps backend degradation_preference and content_hint variants', () {
      final fromMaintainResolution = CallStream.fromJson({
        'id': 's1',
        'call_id': 'c1',
        'streamer_id': 'u1',
        'encoding_config': {
          'degradation_preference': 'maintain-resolution',
          'width': 1920,
          'height': 1080,
          'target_fps': 30,
          'max_bitrate_kbps': 6000,
          'video_codec': 'vp9',
        },
      });
      expect(fromMaintainResolution.contentHint, 'detail');
      expect(fromMaintainResolution.codec, 'VP9');

      final fromUppercaseResolution = CallStream.fromJson({
        'id': 's2',
        'call_id': 'c1',
        'streamer_id': 'u1',
        'degradation_preference': 'MAINTAIN-RESOLUTION',
      });
      expect(fromUppercaseResolution.contentHint, 'detail');

      final fromContentHintDetail = CallStream.fromJson({
        'id': 's3',
        'call_id': 'c1',
        'streamer_id': 'u1',
        'content_hint': 'DETAIL',
      });
      expect(fromContentHintDetail.contentHint, 'detail');

      final fromMaintainFramerate = CallStream.fromJson({
        'id': 's4',
        'call_id': 'c1',
        'streamer_id': 'u1',
        'encoding_config': {
          'degradation_preference': 'maintain-framerate',
        },
      });
      expect(fromMaintainFramerate.contentHint, 'motion');

      final fromDefaultMissing = CallStream.fromJson({
        'id': 's5',
        'call_id': 'c1',
        'streamer_id': 'u1',
      });
      expect(fromDefaultMissing.contentHint, 'motion');
    });

    test('copyWith preserves metadata while updating quality fields', () {
      const original = CallStream(
        id: 'stream-meta-1',
        callId: 'call-99',
        streamerId: 'user-12',
        streamerName: 'Charlie',
        sourceType: 'window',
        resolutionWidth: 1920,
        resolutionHeight: 1080,
        fps: 60,
        bitrateKbps: 6000,
        codec: 'VP9',
        contentHint: 'motion',
        hasSystemAudio: true,
        thumbnailUrl: 'https://cdn.theaver.app/streams/meta.png',
        viewerCount: 11,
      );

      final updated = original.copyWith(
        resolutionWidth: 2560,
        resolutionHeight: 1440,
        fps: 120,
        bitrateKbps: 15000,
        codec: 'AV1',
        contentHint: 'detail',
        hasSystemAudio: false,
      );

      expect(updated.id, 'stream-meta-1');
      expect(updated.callId, 'call-99');
      expect(updated.streamerId, 'user-12');
      expect(updated.streamerName, 'Charlie');
      expect(updated.sourceType, 'window');
      expect(updated.thumbnailUrl, 'https://cdn.theaver.app/streams/meta.png');
      expect(updated.viewerCount, 11);

      expect(updated.resolutionWidth, 2560);
      expect(updated.resolutionHeight, 1440);
      expect(updated.fps, 120);
      expect(updated.bitrateKbps, 15000);
      expect(updated.codec, 'AV1');
      expect(updated.contentHint, 'detail');
      expect(updated.hasSystemAudio, isFalse);
    });
  });

  group('CallStateProvider R29 peer departure and lifecycle safety', () {
    test('kicked/moved/group-ended peer removes stream and advances focusedStream', () {
      final provider = CallStateProvider();
      addTearDown(provider.dispose);

      const streamA = CallStream(
        id: 's-a',
        callId: 'call-g1',
        streamerId: 'peer-a',
        streamerName: 'Peer A',
        contentHint: 'detail',
      );
      const streamB = CallStream(
        id: 's-b',
        callId: 'call-g1',
        streamerId: 'peer-b',
        streamerName: 'Peer B',
        contentHint: 'motion',
      );
      const streamC = CallStream(
        id: 's-c',
        callId: 'call-g1',
        streamerId: 'peer-c',
        streamerName: 'Peer C',
      );

      provider.seedCallSessionForTesting(
        currentUserId: 'me',
        focusedStream: streamA,
        session: CallSession(
          id: 'call-g1',
          chatId: 'chat-g1',
          callType: 'group',
          status: 'active',
          startedAt: DateTime(2026, 12, 11, 12, 0),
          participants: const [
            CallParticipant(userId: 'me', displayName: 'Me', state: 'connected'),
            CallParticipant(
              userId: 'peer-a',
              displayName: 'Peer A',
              state: 'connected',
              isScreenSharing: true,
            ),
            CallParticipant(
              userId: 'peer-b',
              displayName: 'Peer B',
              state: 'connected',
              isScreenSharing: true,
            ),
            CallParticipant(
              userId: 'peer-c',
              displayName: 'Peer C',
              state: 'connected',
              isScreenSharing: true,
            ),
          ],
          streams: const [streamA, streamB, streamC],
        ),
      );

      // Kicking peer-a should remove streamA and advance focusedStream to streamB.
      provider.handleWsEvent('call_participant_kicked', {
        'call_id': 'call-g1',
        'chat_id': 'chat-g1',
        'user_id': 'peer-a',
      });
      expect(provider.activeCall?.streams.map((s) => s.id).toList(), ['s-b', 's-c']);
      expect(provider.focusedStream?.id, 's-b');

      // Moving peer-b should remove streamB and advance focusedStream to streamC.
      provider.handleWsEvent('call_participant_moved', {
        'call_id': 'call-g1',
        'chat_id': 'chat-g1',
        'user_id': 'peer-b',
        'target_chat_id': 'chat-g2',
      });
      expect(provider.activeCall?.streams.map((s) => s.id).toList(), ['s-c']);
      expect(provider.focusedStream?.id, 's-c');

      // Group call relay call_ended from peer-c should remove peer-c & clear focusedStream.
      provider.handleWsEvent('call_ended', {
        'call_id': 'call-g1',
        'chat_id': 'chat-g1',
        'from_user_id': 'peer-c',
      });
      expect(provider.activeCall?.streams, isEmpty);
      expect(provider.focusedStream, isNull);
    });

    test('immediate dispose guards _initProvider cleanly without throwing', () async {
      final provider = CallStateProvider();
      provider.dispose();
      // Let any microtasks / async _initProvider continuation settle.
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(provider.activeCall, isNull);
    });
  });

  group('CallStateProvider R30 regression fixes', () {
    const webrtcChannel = MethodChannel('FlutterWebRTC.Method');

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(webrtcChannel, null);
    });

    test(
      'R30 #1: delayed call.stream_stopped / duplicate call.stream_ended for old S0 does not abort in-flight S2',
      () {
        final provider = CallStateProvider();
        addTearDown(provider.dispose);

        provider.seedCallSessionForTesting(
          currentUserId: 'me',
          session: CallSession(
            id: 'call-ss-1',
            chatId: 'chat-ss-1',
            callType: 'group',
            status: 'active',
            startedAt: DateTime(2026, 12, 11, 12, 0),
            participants: const [
              CallParticipant(userId: 'me', displayName: 'Me', state: 'connected'),
              CallParticipant(userId: 'peer-1', displayName: 'Peer 1', state: 'connected'),
            ],
          ),
        );

        // User stopped S0 and immediately started S2 (still awaiting picker / startStream).
        provider.seedInFlightScreenShareForTesting(inFlightStreamId: null);
        expect(provider.isScreenShareStartInFlightForTesting, isTrue);

        // Delayed WS events for previous stream S0 must NOT abort S2.
        provider.handleWsEvent('call.stream_stopped', {
          'call_id': 'call-ss-1',
          'chat_id': 'chat-ss-1',
          'stream_id': 'S0',
          'streamer_id': 'me',
        });
        expect(provider.isScreenShareStartInFlightForTesting, isTrue);
        expect(provider.isRemotelyStoppedStreamForTesting('S0'), isTrue);

        provider.handleWsEvent('call.stream_ended', {
          'call_id': 'call-ss-1',
          'chat_id': 'chat-ss-1',
          'stream_id': 'S0',
          'streamer_id': 'me',
        });
        expect(provider.isScreenShareStartInFlightForTesting, isTrue);
        expect(provider.isRemotelyStoppedStreamForTesting('S2'), isFalse);

        // Once startStream returns S2, delayed S0 still does NOT abort S2...
        provider.seedInFlightScreenShareForTesting(inFlightStreamId: 'S2');
        provider.handleWsEvent('call.stream_stopped', {
          'call_id': 'call-ss-1',
          'chat_id': 'chat-ss-1',
          'stream_id': 'S0',
          'streamer_id': 'me',
        });
        expect(provider.isScreenShareStartInFlightForTesting, isTrue);

        // ...whereas an exact stop for S2 DOES abort S2 immediately.
        provider.handleWsEvent('call.stream_ended', {
          'call_id': 'call-ss-1',
          'chat_id': 'chat-ss-1',
          'stream_id': 'S2',
          'streamer_id': 'me',
        });
        expect(provider.isScreenShareStartInFlightForTesting, isFalse);
        expect(provider.isRemotelyStoppedStreamForTesting('S2'), isTrue);

        // Legacy event without an exact stream_id ('mine') still aborts self in-flight start.
        provider.seedInFlightScreenShareForTesting(inFlightStreamId: null);
        provider.handleWsEvent('call_stream_stopped', {
          'call_id': 'call-ss-1',
          'chat_id': 'chat-ss-1',
          'stream_id': 'mine',
          'streamer_id': 'me',
        });
        expect(provider.isScreenShareStartInFlightForTesting, isFalse);
      },
    );

    test(
      'R30 #1: delayed call.stream_stopped for old S0 does not tear down already-active S2',
      () {
        final provider = CallStateProvider();
        addTearDown(provider.dispose);

        const activeS2 = CallStream(
          id: 'S2',
          callId: 'call-ss-2',
          streamerId: 'me',
          streamerName: 'Me',
        );
        provider.seedCallSessionForTesting(
          currentUserId: 'me',
          isScreenSharing: true,
          activeLocalStreamInfo: activeS2,
          focusedStream: activeS2,
          session: CallSession(
            id: 'call-ss-2',
            chatId: 'chat-ss-2',
            callType: 'group',
            status: 'active',
            startedAt: DateTime(2026, 12, 11, 12, 0),
            participants: const [
              CallParticipant(
                userId: 'me',
                displayName: 'Me',
                state: 'connected',
                isScreenSharing: true,
              ),
            ],
            streams: const [activeS2],
          ),
        );

        provider.handleWsEvent('call.stream_stopped', {
          'call_id': 'call-ss-2',
          'chat_id': 'chat-ss-2',
          'stream_id': 'S0',
          'streamer_id': 'me',
        });

        expect(provider.isScreenSharing, isTrue);
        expect(provider.activeLocalStreamInfo?.id, 'S2');
        expect(provider.activeCall?.streams.map((s) => s.id).toList(), ['S2']);
        expect(
          provider.activeCall?.participants
              .firstWhere((p) => p.userId == 'me')
              .isScreenSharing,
          isTrue,
        );
      },
    );

    test(
      'R30 #2: dispose mid-ensureRenderersInitialized disposes initialized renderers and blocks post-dispose callbacks',
      () async {
        var nextTextureId = 1;
        final createdTextureIds = <int>[];
        final disposedTextureIds = <int>[];
        final secondRendererCompleter = Completer<Map<String, dynamic>>();

        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(webrtcChannel, (call) async {
          switch (call.method) {
            case 'initialize':
              return null;
            case 'createVideoRenderer':
              final id = nextTextureId++;
              createdTextureIds.add(id);
              if (id == 2) {
                return secondRendererCompleter.future;
              }
              return <String, dynamic>{'textureId': id};
            case 'videoRendererSetSrcObject':
              return null;
            case 'videoRendererDispose':
              final args = call.arguments as Map;
              disposedTextureIds.add(args['textureId'] as int);
              return null;
          }
          return null;
        });

        final provider = CallStateProvider();
        // Wait until first renderer finished and second renderer is suspended in-flight.
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(createdTextureIds, [1, 2]);
        expect(provider.renderersInitialized, isFalse);

        // Dispose while remoteRenderer.initialize() is still in flight.
        provider.dispose();

        // Complete the in-flight second renderer after dispose().
        secondRendererCompleter.complete(<String, dynamic>{'textureId': 2});
        await Future<void>.delayed(const Duration(milliseconds: 30));

        // Both initialized renderers must be disposed, screenShareRenderer never created.
        expect(createdTextureIds, [1, 2]);
        expect(disposedTextureIds, containsAll(<int>[1, 2]));
        expect(provider.renderersInitialized, isFalse);

        // Subsequent notification / main-screen-ready / WS callbacks must NOT throw FlutterError.
        await provider.handleNotificationCallActionForTesting('open_call', {
          'call_id': 'call-post-dispose',
          'chat_id': 'chat-post-dispose',
          'caller_id': 'caller-1',
          'caller_name': 'Caller',
        });
        await provider.handleNotificationCallActionForTesting(
          'open_active_call',
          const {},
        );
        provider.flushPendingCallScreenForTesting();
        NotificationService().consumePendingNotification();
        provider.handleWsEvent('call_ended', {
          'call_id': 'call-post-dispose',
          'chat_id': 'chat-post-dispose',
        });
        expect(provider.activeCall, isNull);
      },
    );

    test(
      'R30 #3: peer kicked while createPeerConnection() is in flight immediately closes and disposes zombie PC',
      () async {
        var nextTextureId = 100;
        var nextPcId = 1;
        final createdPcs = <String>[];
        final closedPcs = <String>[];
        final disposedPcs = <String>[];
        final disposedTextures = <int>[];
        final pcCompleter = Completer<Map<String, dynamic>>();

        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(webrtcChannel, (call) async {
          switch (call.method) {
            case 'initialize':
              return null;
            case 'createVideoRenderer':
              final id = nextTextureId++;
              return <String, dynamic>{'textureId': id};
            case 'videoRendererSetSrcObject':
              return null;
            case 'videoRendererDispose':
              final args = call.arguments as Map;
              disposedTextures.add(args['textureId'] as int);
              return null;
            case 'createPeerConnection':
              final id = 'pc-${nextPcId++}';
              createdPcs.add(id);
              return pcCompleter.future.then((_) => <String, dynamic>{
                    'peerConnectionId': id,
                  });
            case 'peerConnectionClose':
              final args = call.arguments as Map;
              closedPcs.add(args['peerConnectionId'] as String);
              return null;
            case 'peerConnectionDispose':
              final args = call.arguments as Map;
              disposedPcs.add(args['peerConnectionId'] as String);
              return null;
            case 'getSenders':
              return <dynamic>[];
          }
          return null;
        });

        final provider = CallStateProvider();
        addTearDown(provider.dispose);
        await provider.ensureRenderersInitialized();

        provider.seedCallSessionForTesting(
          currentUserId: 'me',
          session: CallSession(
            id: 'call-r30-3',
            chatId: 'chat-r30-3',
            callType: 'group',
            status: 'active',
            startedAt: DateTime(2026, 12, 11, 12, 0),
            participants: const [
              CallParticipant(userId: 'me', displayName: 'Me', state: 'connected'),
              CallParticipant(
                userId: 'peer-kicked',
                displayName: 'Kicked Peer',
                state: 'connected',
              ),
            ],
          ),
        );

        // Start peer connection creation (suspends inside createPeerConnection).
        final pcFuture =
            provider.getOrCreatePeerConnectionForTesting('peer-kicked');
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(createdPcs, ['pc-1']);

        // Peer is kicked while createPeerConnection is still in flight.
        provider.handleWsEvent('call_participant_kicked', {
          'call_id': 'call-r30-3',
          'chat_id': 'chat-r30-3',
          'user_id': 'peer-kicked',
        });

        // Now createPeerConnection resolves.
        pcCompleter.complete(const <String, dynamic>{});
        final result = await pcFuture;
        await Future<void>.delayed(const Duration(milliseconds: 20));

        expect(result, isNull);
        expect(provider.hasPeerConnectionForTesting('peer-kicked'), isFalse);
        expect(provider.hasParticipantRendererForTesting('peer-kicked'), isFalse);
        expect(closedPcs, ['pc-1']);
        expect(disposedPcs, ['pc-1']);
        expect(disposedTextures, isNotEmpty);
      },
    );

    test(
      'R30 #3: peer moved while _ensureParticipantRenderer is in flight disposes renderer and never creates PC',
      () async {
        var nextTextureId = 200;
        var createPcCount = 0;
        final disposedTextures = <int>[];
        final participantRendererCompleter = Completer<Map<String, dynamic>>();

        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(webrtcChannel, (call) async {
          switch (call.method) {
            case 'initialize':
              return null;
            case 'createVideoRenderer':
              final id = nextTextureId++;
              // 200, 201, 202 are the 3 core renderers; 203 is the participant renderer.
              if (id == 203) {
                return participantRendererCompleter.future;
              }
              return <String, dynamic>{'textureId': id};
            case 'videoRendererSetSrcObject':
              return null;
            case 'videoRendererDispose':
              final args = call.arguments as Map;
              disposedTextures.add(args['textureId'] as int);
              return null;
            case 'createPeerConnection':
              createPcCount++;
              return <String, dynamic>{'peerConnectionId': 'pc-unexpected'};
          }
          return null;
        });

        final provider = CallStateProvider();
        addTearDown(provider.dispose);
        await provider.ensureRenderersInitialized();

        provider.seedCallSessionForTesting(
          currentUserId: 'me',
          session: CallSession(
            id: 'call-r30-3b',
            chatId: 'chat-r30-3b',
            callType: 'group',
            status: 'active',
            startedAt: DateTime(2026, 12, 11, 12, 0),
            participants: const [
              CallParticipant(userId: 'me', displayName: 'Me', state: 'connected'),
              CallParticipant(
                userId: 'peer-moved',
                displayName: 'Moved Peer',
                state: 'connected',
              ),
            ],
          ),
        );

        final pcFuture =
            provider.getOrCreatePeerConnectionForTesting('peer-moved');
        await Future<void>.delayed(const Duration(milliseconds: 20));

        // Peer moves to another channel while its participant renderer is still initializing.
        provider.handleWsEvent('call_participant_moved', {
          'call_id': 'call-r30-3b',
          'chat_id': 'chat-r30-3b',
          'user_id': 'peer-moved',
          'target_chat_id': 'chat-other',
        });

        participantRendererCompleter.complete(<String, dynamic>{'textureId': 203});
        final result = await pcFuture;
        await Future<void>.delayed(const Duration(milliseconds: 20));

        expect(result, isNull);
        expect(createPcCount, 0);
        expect(provider.hasPeerConnectionForTesting('peer-moved'), isFalse);
        expect(provider.hasParticipantRendererForTesting('peer-moved'), isFalse);
        expect(disposedTextures, contains(203));
      },
    );
  });

  group('CallStateProvider R32 Bug #1 stream renderer lifecycle', () {
    const webrtcChannel = MethodChannel('FlutterWebRTC.Method');
    final registeredEventChannels = <MethodChannel>[];

    void mockTextureEventChannel(int textureId, List<int> cancelledChannels) {
      final channel = MethodChannel('FlutterWebRTC/Texture$textureId');
      registeredEventChannels.add(channel);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'cancel') {
          cancelledChannels.add(textureId);
        }
        return null;
      });
    }

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(webrtcChannel, null);
      for (final channel in registeredEventChannels) {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      }
      registeredEventChannels.clear();
    });

    test(
      'rendererForStream returns null while initialize() is in flight with stream already present, deduplicates concurrent calls, and populates + notifies once initialized',
      () async {
        var nextTextureId = 300;
        var streamRendererCreateCalls = 0;
        final setSrcObjectCalls = <(int, String)>[];
        final disposedTextures = <int>[];
        final cancelledEventChannels = <int>[];
        final streamInitCompleter = Completer<Map<String, dynamic>>();

        mockTextureEventChannel(303, cancelledEventChannels);

        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(webrtcChannel, (call) async {
          switch (call.method) {
            case 'initialize':
              return null;
            case 'createLocalMediaStream':
              return <String, dynamic>{'streamId': 'remote-display-303'};
            case 'createVideoRenderer':
              final id = nextTextureId++;
              // 300, 301, 302 are the 3 core renderers; 303 is the stream renderer.
              if (id >= 303) {
                streamRendererCreateCalls++;
                return streamInitCompleter.future;
              }
              return <String, dynamic>{'textureId': id};
            case 'videoRendererSetSrcObject':
              final args = call.arguments as Map;
              setSrcObjectCalls.add(
                (args['textureId'] as int, args['streamId'] as String),
              );
              return null;
            case 'videoRendererDispose':
              final args = call.arguments as Map;
              disposedTextures.add(args['textureId'] as int);
              return null;
          }
          return null;
        });

        final provider = CallStateProvider();
        addTearDown(provider.dispose);
        await provider.ensureRenderersInitialized();

        const stream = CallStream(
          id: 'stream-303',
          callId: 'local_call_r32_1',
          streamerId: 'peer-stream',
          streamerName: 'Streamer',
        );
        provider.seedCallSessionForTesting(
          currentUserId: 'me',
          focusedStream: stream,
          session: CallSession(
            id: 'local_call_r32_1',
            chatId: 'chat-r32-1',
            callType: 'group',
            status: 'active',
            startedAt: DateTime(2026, 12, 11, 12, 0),
            participants: const [
              CallParticipant(userId: 'me', displayName: 'Me', state: 'connected'),
              CallParticipant(
                userId: 'peer-stream',
                displayName: 'Streamer',
                state: 'connected',
                isScreenSharing: true,
              ),
            ],
            streams: const [stream],
          ),
        );

        // Seed display stream BEFORE rendererForStream() is called.
        // Previously this threw synchronously: 'Call initialize before setting the stream'.
        final remoteStream = await createLocalMediaStream('peer-stream');
        provider.seedRemoteDisplayStreamForTesting('peer-stream', remoteStream);

        var notifyCount = 0;
        provider.addListener(() => notifyCount++);

        final first = provider.rendererForStream('peer-stream');
        final second = provider.rendererForStream('peer-stream');
        final ensuredFuture = provider.ensureStreamRenderer('peer-stream');

        expect(first, isNull);
        expect(second, isNull);
        expect(provider.hasStreamRendererForTesting('peer-stream'), isFalse);
        expect(
          provider.hasInFlightStreamRendererForTesting('peer-stream'),
          isTrue,
        );

        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(streamRendererCreateCalls, 1);
        expect(notifyCount, 0);
        expect(setSrcObjectCalls, isEmpty);

        // Complete native createVideoRenderer().
        streamInitCompleter.complete(<String, dynamic>{'textureId': 303});
        final ensured = await ensuredFuture;
        await Future<void>.delayed(const Duration(milliseconds: 20));

        expect(ensured, isNotNull);
        expect(ensured!.textureId, 303);
        expect(ensured.srcObject, same(remoteStream));
        expect(provider.hasStreamRendererForTesting('peer-stream'), isTrue);
        expect(
          provider.hasInFlightStreamRendererForTesting('peer-stream'),
          isFalse,
        );
        expect(notifyCount, 1);
        expect(setSrcObjectCalls, contains((303, 'remote-display-303')));

        final afterInit = provider.rendererForStream('peer-stream');
        expect(afterInit, same(ensured));
        expect(streamRendererCreateCalls, 1);
      },
    );

    test(
      'peer departure (call_participant_kicked) mid-initialize() disposes newly allocated textureId without leak',
      () async {
        var nextTextureId = 400;
        final disposedTextures = <int>[];
        final cancelledEventChannels = <int>[];
        final streamInitCompleter = Completer<Map<String, dynamic>>();

        mockTextureEventChannel(403, cancelledEventChannels);

        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(webrtcChannel, (call) async {
          switch (call.method) {
            case 'initialize':
              return null;
            case 'createVideoRenderer':
              final id = nextTextureId++;
              if (id == 403) {
                return streamInitCompleter.future;
              }
              return <String, dynamic>{'textureId': id};
            case 'videoRendererSetSrcObject':
              return null;
            case 'videoRendererDispose':
              final args = call.arguments as Map;
              disposedTextures.add(args['textureId'] as int);
              return null;
          }
          return null;
        });

        final provider = CallStateProvider();
        addTearDown(provider.dispose);
        await provider.ensureRenderersInitialized();

        const stream = CallStream(
          id: 'stream-403',
          callId: 'call-r32-kick',
          streamerId: 'peer-kicked',
          streamerName: 'Kicked',
        );
        provider.seedCallSessionForTesting(
          currentUserId: 'me',
          focusedStream: stream,
          session: CallSession(
            id: 'call-r32-kick',
            chatId: 'chat-r32-kick',
            callType: 'group',
            status: 'active',
            startedAt: DateTime(2026, 12, 11, 12, 0),
            participants: const [
              CallParticipant(userId: 'me', displayName: 'Me', state: 'connected'),
              CallParticipant(
                userId: 'peer-kicked',
                displayName: 'Kicked',
                state: 'connected',
                isScreenSharing: true,
              ),
            ],
            streams: const [stream],
          ),
        );

        expect(provider.rendererForStream('peer-kicked'), isNull);
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(
          provider.hasInFlightStreamRendererForTesting('peer-kicked'),
          isTrue,
        );

        provider.handleWsEvent('call_participant_kicked', {
          'call_id': 'call-r32-kick',
          'chat_id': 'chat-r32-kick',
          'user_id': 'peer-kicked',
        });
        expect(
          provider.hasInFlightStreamRendererForTesting('peer-kicked'),
          isFalse,
        );

        streamInitCompleter.complete(<String, dynamic>{'textureId': 403});
        await Future<void>.delayed(const Duration(milliseconds: 30));

        expect(provider.hasStreamRendererForTesting('peer-kicked'), isFalse);
        expect(disposedTextures, contains(403));
        expect(cancelledEventChannels, contains(403));
      },
    );

    test(
      'call_stream_stopped mid-initialize() disposes newly allocated textureId without leak',
      () async {
        var nextTextureId = 500;
        final disposedTextures = <int>[];
        final cancelledEventChannels = <int>[];
        final streamInitCompleter = Completer<Map<String, dynamic>>();

        mockTextureEventChannel(503, cancelledEventChannels);

        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(webrtcChannel, (call) async {
          switch (call.method) {
            case 'initialize':
              return null;
            case 'createVideoRenderer':
              final id = nextTextureId++;
              if (id == 503) {
                return streamInitCompleter.future;
              }
              return <String, dynamic>{'textureId': id};
            case 'videoRendererSetSrcObject':
              return null;
            case 'videoRendererDispose':
              final args = call.arguments as Map;
              disposedTextures.add(args['textureId'] as int);
              return null;
          }
          return null;
        });

        final provider = CallStateProvider();
        addTearDown(provider.dispose);
        await provider.ensureRenderersInitialized();

        const stream = CallStream(
          id: 'stream-503',
          callId: 'call-r32-stop',
          streamerId: 'peer-stop',
          streamerName: 'Stopper',
        );
        provider.seedCallSessionForTesting(
          currentUserId: 'me',
          focusedStream: stream,
          session: CallSession(
            id: 'call-r32-stop',
            chatId: 'chat-r32-stop',
            callType: 'group',
            status: 'active',
            startedAt: DateTime(2026, 12, 11, 12, 0),
            participants: const [
              CallParticipant(userId: 'me', displayName: 'Me', state: 'connected'),
              CallParticipant(
                userId: 'peer-stop',
                displayName: 'Stopper',
                state: 'connected',
                isScreenSharing: true,
              ),
            ],
            streams: const [stream],
          ),
        );

        expect(provider.rendererForStream('peer-stop'), isNull);
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(
          provider.hasInFlightStreamRendererForTesting('peer-stop'),
          isTrue,
        );

        provider.handleWsEvent('call_stream_stopped', {
          'call_id': 'call-r32-stop',
          'chat_id': 'chat-r32-stop',
          'stream_id': 'stream-503',
          'streamer_id': 'peer-stop',
        });
        expect(
          provider.hasInFlightStreamRendererForTesting('peer-stop'),
          isFalse,
        );

        streamInitCompleter.complete(<String, dynamic>{'textureId': 503});
        await Future<void>.delayed(const Duration(milliseconds: 30));

        expect(provider.hasStreamRendererForTesting('peer-stop'), isFalse);
        expect(disposedTextures, contains(503));
        expect(cancelledEventChannels, contains(503));
      },
    );

    test(
      'demote_listener mid-initialize() disposes newly allocated textureId without leak',
      () async {
        var nextTextureId = 550;
        final disposedTextures = <int>[];
        final cancelledEventChannels = <int>[];
        final streamInitCompleter = Completer<Map<String, dynamic>>();

        mockTextureEventChannel(553, cancelledEventChannels);

        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(webrtcChannel, (call) async {
          switch (call.method) {
            case 'initialize':
              return null;
            case 'createVideoRenderer':
              final id = nextTextureId++;
              if (id == 553) {
                return streamInitCompleter.future;
              }
              return <String, dynamic>{'textureId': id};
            case 'videoRendererSetSrcObject':
              return null;
            case 'videoRendererDispose':
              final args = call.arguments as Map;
              disposedTextures.add(args['textureId'] as int);
              return null;
          }
          return null;
        });

        final provider = CallStateProvider();
        addTearDown(provider.dispose);
        await provider.ensureRenderersInitialized();

        const stream = CallStream(
          id: 'stream-553',
          callId: 'local_call_r32_demote',
          streamerId: 'peer-speaker',
          streamerName: 'Speaker',
        );
        provider.seedCallSessionForTesting(
          currentUserId: 'me',
          focusedStream: stream,
          session: CallSession(
            id: 'local_call_r32_demote',
            chatId: 'chat-r32-demote',
            callType: 'stage',
            status: 'active',
            startedAt: DateTime(2026, 12, 11, 12, 0),
            participants: const [
              CallParticipant(
                userId: 'me',
                displayName: 'Host',
                role: 'host',
                state: 'connected',
              ),
              CallParticipant(
                userId: 'peer-speaker',
                displayName: 'Speaker',
                role: 'speaker',
                state: 'connected',
                isScreenSharing: true,
              ),
            ],
            streams: const [stream],
          ),
        );

        expect(provider.rendererForStream('peer-speaker'), isNull);
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(
          provider.hasInFlightStreamRendererForTesting('peer-speaker'),
          isTrue,
        );

        await provider.moderateParticipant(
          'peer-speaker',
          'demote_listener',
        );
        expect(
          provider.hasInFlightStreamRendererForTesting('peer-speaker'),
          isFalse,
        );

        streamInitCompleter.complete(<String, dynamic>{'textureId': 553});
        await Future<void>.delayed(const Duration(milliseconds: 30));

        expect(provider.hasStreamRendererForTesting('peer-speaker'), isFalse);
        expect(disposedTextures, contains(553));
        expect(cancelledEventChannels, contains(553));
      },
    );

    test(
      '_leaveCallInternal (leaveCall) mid-initialize() disposes newly allocated textureId without leak',
      () async {
        var nextTextureId = 600;
        final disposedTextures = <int>[];
        final cancelledEventChannels = <int>[];
        final streamInitCompleter = Completer<Map<String, dynamic>>();

        mockTextureEventChannel(603, cancelledEventChannels);

        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(webrtcChannel, (call) async {
          switch (call.method) {
            case 'initialize':
              return null;
            case 'createVideoRenderer':
              final id = nextTextureId++;
              if (id == 603) {
                return streamInitCompleter.future;
              }
              return <String, dynamic>{'textureId': id};
            case 'videoRendererSetSrcObject':
              return null;
            case 'videoRendererDispose':
              final args = call.arguments as Map;
              disposedTextures.add(args['textureId'] as int);
              return null;
          }
          return null;
        });

        final provider = CallStateProvider();
        addTearDown(provider.dispose);
        await provider.ensureRenderersInitialized();

        const stream = CallStream(
          id: 'stream-603',
          callId: 'local_call_r32_leave',
          streamerId: 'peer-leave',
          streamerName: 'Leaver',
        );
        provider.seedCallSessionForTesting(
          currentUserId: 'me',
          focusedStream: stream,
          session: CallSession(
            id: 'local_call_r32_leave',
            chatId: 'chat-r32-leave',
            callType: 'group',
            status: 'active',
            startedAt: DateTime(2026, 12, 11, 12, 0),
            participants: const [
              CallParticipant(userId: 'me', displayName: 'Me', state: 'connected'),
              CallParticipant(
                userId: 'peer-leave',
                displayName: 'Leaver',
                state: 'connected',
                isScreenSharing: true,
              ),
            ],
            streams: const [stream],
          ),
        );

        expect(provider.rendererForStream('peer-leave'), isNull);
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(
          provider.hasInFlightStreamRendererForTesting('peer-leave'),
          isTrue,
        );

        await provider.leaveCall(notifyServer: false);
        expect(
          provider.hasInFlightStreamRendererForTesting('peer-leave'),
          isFalse,
        );

        streamInitCompleter.complete(<String, dynamic>{'textureId': 603});
        await Future<void>.delayed(const Duration(milliseconds: 30));

        expect(provider.hasStreamRendererForTesting('peer-leave'), isFalse);
        expect(disposedTextures, contains(603));
        expect(cancelledEventChannels, contains(603));
      },
    );

    test(
      'dispose() mid-initialize() disposes newly allocated textureId without leak or post-dispose crash',
      () async {
        var nextTextureId = 700;
        final disposedTextures = <int>[];
        final cancelledEventChannels = <int>[];
        final streamInitCompleter = Completer<Map<String, dynamic>>();

        mockTextureEventChannel(703, cancelledEventChannels);

        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(webrtcChannel, (call) async {
          switch (call.method) {
            case 'initialize':
              return null;
            case 'createVideoRenderer':
              final id = nextTextureId++;
              if (id == 703) {
                return streamInitCompleter.future;
              }
              return <String, dynamic>{'textureId': id};
            case 'videoRendererSetSrcObject':
              return null;
            case 'videoRendererDispose':
              final args = call.arguments as Map;
              disposedTextures.add(args['textureId'] as int);
              return null;
          }
          return null;
        });

        final provider = CallStateProvider();
        await provider.ensureRenderersInitialized();

        const stream = CallStream(
          id: 'stream-703',
          callId: 'local_call_r32_dispose',
          streamerId: 'peer-dispose',
          streamerName: 'Disposer',
        );
        provider.seedCallSessionForTesting(
          currentUserId: 'me',
          focusedStream: stream,
          session: CallSession(
            id: 'local_call_r32_dispose',
            chatId: 'chat-r32-dispose',
            callType: 'group',
            status: 'active',
            startedAt: DateTime(2026, 12, 11, 12, 0),
            participants: const [
              CallParticipant(userId: 'me', displayName: 'Me', state: 'connected'),
              CallParticipant(
                userId: 'peer-dispose',
                displayName: 'Disposer',
                state: 'connected',
                isScreenSharing: true,
              ),
            ],
            streams: const [stream],
          ),
        );

        expect(provider.rendererForStream('peer-dispose'), isNull);
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(
          provider.hasInFlightStreamRendererForTesting('peer-dispose'),
          isTrue,
        );

        provider.dispose();
        expect(
          provider.hasInFlightStreamRendererForTesting('peer-dispose'),
          isFalse,
        );

        streamInitCompleter.complete(<String, dynamic>{'textureId': 703});
        await Future<void>.delayed(const Duration(milliseconds: 30));

        expect(provider.hasStreamRendererForTesting('peer-dispose'), isFalse);
        expect(disposedTextures, containsAll(<int>[700, 701, 702, 703]));
        expect(cancelledEventChannels, contains(703));
      },
    );
  });

  group('CallStateProvider R34 Bug #1 payload["call"] stream renderer cleanup', () {
    const webrtcChannel = MethodChannel('FlutterWebRTC.Method');
    final registeredEventChannels = <MethodChannel>[];

    void mockTextureEventChannel(int textureId, List<int> cancelledChannels) {
      final channel = MethodChannel('FlutterWebRTC/Texture$textureId');
      registeredEventChannels.add(channel);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'cancel') {
          cancelledChannels.add(textureId);
        }
        return null;
      });
    }

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(webrtcChannel, null);
      for (final channel in registeredEventChannels) {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      }
      registeredEventChannels.clear();
    });

    test(
      'call_participant_moderated with payload["call"] demoting remote peer-speaker mid-initialize() disposes texture and cancels EventChannel',
      () async {
        var nextTextureId = 800;
        final disposedTextures = <int>[];
        final cancelledEventChannels = <int>[];
        final streamInitCompleter = Completer<Map<String, dynamic>>();

        mockTextureEventChannel(803, cancelledEventChannels);

        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(webrtcChannel, (call) async {
          switch (call.method) {
            case 'initialize':
              return null;
            case 'createVideoRenderer':
              final id = nextTextureId++;
              if (id == 803) {
                return streamInitCompleter.future;
              }
              return <String, dynamic>{'textureId': id};
            case 'videoRendererSetSrcObject':
              return null;
            case 'videoRendererDispose':
              final args = call.arguments as Map;
              disposedTextures.add(args['textureId'] as int);
              return null;
          }
          return null;
        });

        final provider = CallStateProvider();
        addTearDown(provider.dispose);
        await provider.ensureRenderersInitialized();

        const stream = CallStream(
          id: 'stream-803',
          callId: 'call-r34-mod-inflight',
          streamerId: 'peer-speaker',
          streamerName: 'Speaker',
        );
        provider.seedCallSessionForTesting(
          currentUserId: 'me',
          focusedStream: stream,
          session: CallSession(
            id: 'call-r34-mod-inflight',
            chatId: 'chat-r34-mod-inflight',
            callType: 'stage',
            status: 'active',
            startedAt: DateTime(2026, 12, 11, 12, 0),
            participants: const [
              CallParticipant(
                userId: 'me',
                displayName: 'Host',
                role: 'host',
                state: 'connected',
              ),
              CallParticipant(
                userId: 'peer-speaker',
                displayName: 'Speaker',
                role: 'speaker',
                state: 'connected',
                isScreenSharing: true,
              ),
            ],
            streams: const [stream],
          ),
        );

        final ensuredFuture = provider.ensureStreamRenderer('peer-speaker');
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(
          provider.hasInFlightStreamRendererForTesting('peer-speaker'),
          isTrue,
        );

        // Real Go backend payload shape from handleModerateCallParticipant:
        // always includes `call`, and DB may still carry the speaker's stream.
        provider.handleWsEvent('call_participant_moderated', {
          'call_id': 'call-r34-mod-inflight',
          'chat_id': 'chat-r34-mod-inflight',
          'user_id': 'peer-speaker',
          'target_user_id': 'peer-speaker',
          'moderated_by': 'me',
          'server_mute': false,
          'server_deaf': false,
          'stage_role': 'listener',
          'call': {
            'id': 'call-r34-mod-inflight',
            'chat_id': 'chat-r34-mod-inflight',
            'call_type': 'stage',
            'status': 'active',
            'participants': [
              {
                'user_id': 'me',
                'display_name': 'Host',
                'role': 'host',
                'stage_role': 'speaker',
                'state': 'connected',
              },
              {
                'user_id': 'peer-speaker',
                'display_name': 'Speaker',
                'role': 'listener',
                'stage_role': 'listener',
                'state': 'connected',
                'is_screen_sharing': true,
              },
            ],
            'streams': [stream.toJson()],
          },
        });

        expect(
          provider.hasInFlightStreamRendererForTesting('peer-speaker'),
          isFalse,
        );
        expect(provider.activeCall?.streams, isEmpty);
        expect(provider.focusedStream, isNull);
        final demoted = provider.activeCall!.participants
            .firstWhere((p) => p.userId == 'peer-speaker');
        expect(demoted.role, 'listener');
        expect(demoted.isScreenSharing, isFalse);
        expect(demoted.isMuted, isTrue);
        expect(demoted.isVideoOn, isFalse);

        streamInitCompleter.complete(<String, dynamic>{'textureId': 803});
        final ensured = await ensuredFuture;
        await Future<void>.delayed(const Duration(milliseconds: 30));

        expect(ensured, isNull);
        expect(provider.hasStreamRendererForTesting('peer-speaker'), isFalse);
        expect(
          provider.hasInFlightStreamRendererForTesting('peer-speaker'),
          isFalse,
        );
        expect(disposedTextures, contains(803));
        expect(cancelledEventChannels, contains(803));
      },
    );

    test(
      'call_participant_moderated with payload["call"] demoting remote peer-speaker after initialize() disposes texture, cancels EventChannel, and advances/clears focusedStream',
      () async {
        var nextTextureId = 810;
        final disposedTextures = <int>[];
        final cancelledEventChannels = <int>[];

        mockTextureEventChannel(813, cancelledEventChannels);

        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(webrtcChannel, (call) async {
          switch (call.method) {
            case 'initialize':
              return null;
            case 'createLocalMediaStream':
              return <String, dynamic>{'streamId': 'remote-display-813'};
            case 'createVideoRenderer':
              final id = nextTextureId++;
              return <String, dynamic>{'textureId': id};
            case 'videoRendererSetSrcObject':
              return null;
            case 'videoRendererDispose':
              final args = call.arguments as Map;
              disposedTextures.add(args['textureId'] as int);
              return null;
          }
          return null;
        });

        final provider = CallStateProvider();
        addTearDown(provider.dispose);
        await provider.ensureRenderersInitialized();

        const streamSpeaker = CallStream(
          id: 'stream-813',
          callId: 'call-r34-mod-init',
          streamerId: 'peer-speaker',
          streamerName: 'Speaker',
        );
        const streamOther = CallStream(
          id: 'stream-814',
          callId: 'call-r34-mod-init',
          streamerId: 'peer-other',
          streamerName: 'Other Speaker',
        );
        provider.seedCallSessionForTesting(
          currentUserId: 'me',
          focusedStream: streamSpeaker,
          session: CallSession(
            id: 'call-r34-mod-init',
            chatId: 'chat-r34-mod-init',
            callType: 'stage',
            status: 'active',
            startedAt: DateTime(2026, 12, 11, 12, 0),
            participants: const [
              CallParticipant(
                userId: 'me',
                displayName: 'Host',
                role: 'host',
                state: 'connected',
              ),
              CallParticipant(
                userId: 'peer-speaker',
                displayName: 'Speaker',
                role: 'speaker',
                state: 'connected',
                isScreenSharing: true,
              ),
              CallParticipant(
                userId: 'peer-other',
                displayName: 'Other Speaker',
                role: 'speaker',
                state: 'connected',
                isScreenSharing: true,
              ),
            ],
            streams: const [streamSpeaker, streamOther],
          ),
        );

        final remoteStream = await createLocalMediaStream('peer-speaker');
        provider.seedRemoteDisplayStreamForTesting('peer-speaker', remoteStream);

        final renderer = await provider.ensureStreamRenderer('peer-speaker');
        expect(renderer, isNotNull);
        expect(renderer!.textureId, 813);
        expect(provider.hasStreamRendererForTesting('peer-speaker'), isTrue);

        // Demote peer-speaker via real backend payload (including payload["call"]).
        provider.handleWsEvent('call_participant_moderated', {
          'call_id': 'call-r34-mod-init',
          'chat_id': 'chat-r34-mod-init',
          'user_id': 'peer-speaker',
          'target_user_id': 'peer-speaker',
          'moderated_by': 'me',
          'server_mute': false,
          'server_deaf': false,
          'stage_role': 'listener',
          'call': {
            'id': 'call-r34-mod-init',
            'chat_id': 'chat-r34-mod-init',
            'call_type': 'stage',
            'status': 'active',
            'participants': [
              {
                'user_id': 'me',
                'display_name': 'Host',
                'role': 'host',
                'stage_role': 'speaker',
                'state': 'connected',
              },
              {
                'user_id': 'peer-speaker',
                'display_name': 'Speaker',
                'role': 'listener',
                'stage_role': 'listener',
                'state': 'connected',
                'is_screen_sharing': true,
              },
              {
                'user_id': 'peer-other',
                'display_name': 'Other Speaker',
                'role': 'speaker',
                'stage_role': 'speaker',
                'state': 'connected',
                'is_screen_sharing': true,
              },
            ],
            'streams': [streamSpeaker.toJson(), streamOther.toJson()],
          },
        });
        await Future<void>.delayed(const Duration(milliseconds: 20));

        expect(provider.hasStreamRendererForTesting('peer-speaker'), isFalse);
        expect(
          provider.hasInFlightStreamRendererForTesting('peer-speaker'),
          isFalse,
        );
        expect(disposedTextures, contains(813));
        expect(cancelledEventChannels, contains(813));
        expect(
          provider.activeCall?.streams.map((s) => s.streamerId).toList(),
          ['peer-other'],
        );
        expect(provider.focusedStream?.streamerId, 'peer-other');

        // Demoting the last remaining speaker clears focusedStream completely.
        provider.handleWsEvent('call_participant_moderated', {
          'call_id': 'call-r34-mod-init',
          'chat_id': 'chat-r34-mod-init',
          'user_id': 'peer-other',
          'target_user_id': 'peer-other',
          'stage_role': 'listener',
          'call': {
            'id': 'call-r34-mod-init',
            'chat_id': 'chat-r34-mod-init',
            'call_type': 'stage',
            'status': 'active',
            'participants': [
              {
                'user_id': 'me',
                'display_name': 'Host',
                'role': 'host',
                'stage_role': 'speaker',
                'state': 'connected',
              },
              {
                'user_id': 'peer-speaker',
                'display_name': 'Speaker',
                'role': 'listener',
                'stage_role': 'listener',
                'state': 'connected',
              },
              {
                'user_id': 'peer-other',
                'display_name': 'Other Speaker',
                'role': 'listener',
                'stage_role': 'listener',
                'state': 'connected',
              },
            ],
            'streams': const <Map<String, dynamic>>[],
          },
        });
        expect(provider.activeCall?.streams, isEmpty);
        expect(provider.focusedStream, isNull);
      },
    );

    test(
      'call_participant_updated with payload["call"] (empty call.streams snapshot) and is_screen_sharing: false drops stream and disposes in-flight renderer',
      () async {
        var nextTextureId = 820;
        final disposedTextures = <int>[];
        final cancelledEventChannels = <int>[];
        final streamInitCompleter = Completer<Map<String, dynamic>>();

        mockTextureEventChannel(823, cancelledEventChannels);

        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(webrtcChannel, (call) async {
          switch (call.method) {
            case 'initialize':
              return null;
            case 'createVideoRenderer':
              final id = nextTextureId++;
              if (id == 823) {
                return streamInitCompleter.future;
              }
              return <String, dynamic>{'textureId': id};
            case 'videoRendererSetSrcObject':
              return null;
            case 'videoRendererDispose':
              final args = call.arguments as Map;
              disposedTextures.add(args['textureId'] as int);
              return null;
          }
          return null;
        });

        final provider = CallStateProvider();
        addTearDown(provider.dispose);
        await provider.ensureRenderersInitialized();

        const stream = CallStream(
          id: 'stream-823',
          callId: 'call-r34-upd-inflight',
          streamerId: 'peer-speaker',
          streamerName: 'Speaker',
        );
        provider.seedCallSessionForTesting(
          currentUserId: 'me',
          focusedStream: stream,
          session: CallSession(
            id: 'call-r34-upd-inflight',
            chatId: 'chat-r34-upd-inflight',
            callType: 'group',
            status: 'active',
            startedAt: DateTime(2026, 12, 11, 12, 0),
            participants: const [
              CallParticipant(userId: 'me', displayName: 'Me', state: 'connected'),
              CallParticipant(
                userId: 'peer-speaker',
                displayName: 'Speaker',
                state: 'connected',
                isScreenSharing: true,
              ),
            ],
            streams: const [stream],
          ),
        );

        final ensuredFuture = provider.ensureStreamRenderer('peer-speaker');
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(
          provider.hasInFlightStreamRendererForTesting('peer-speaker'),
          isTrue,
        );

        // Real Go backend payload shape from UpdateCallParticipantState:
        // call.streams is empty in snapshot, top-level is_screen_sharing: false.
        provider.handleWsEvent('call_participant_updated', {
          'call_id': 'call-r34-upd-inflight',
          'chat_id': 'chat-r34-upd-inflight',
          'user_id': 'peer-speaker',
          'is_screen_sharing': false,
          'call': {
            'id': 'call-r34-upd-inflight',
            'chat_id': 'chat-r34-upd-inflight',
            'call_type': 'group',
            'status': 'active',
            'participants': [
              {
                'user_id': 'me',
                'display_name': 'Me',
                'state': 'connected',
                'is_screen_sharing': false,
              },
              {
                'user_id': 'peer-speaker',
                'display_name': 'Speaker',
                'state': 'connected',
                'is_screen_sharing': false,
              },
            ],
            'streams': const <Map<String, dynamic>>[],
          },
        });

        expect(provider.activeCall?.streams, isEmpty);
        expect(provider.focusedStream, isNull);
        expect(
          provider.activeCall!.participants
              .firstWhere((p) => p.userId == 'peer-speaker')
              .isScreenSharing,
          isFalse,
        );
        expect(
          provider.hasInFlightStreamRendererForTesting('peer-speaker'),
          isFalse,
        );

        streamInitCompleter.complete(<String, dynamic>{'textureId': 823});
        final ensured = await ensuredFuture;
        await Future<void>.delayed(const Duration(milliseconds: 30));

        expect(ensured, isNull);
        expect(provider.hasStreamRendererForTesting('peer-speaker'), isFalse);
        expect(
          provider.hasInFlightStreamRendererForTesting('peer-speaker'),
          isFalse,
        );
        expect(disposedTextures, contains(823));
        expect(cancelledEventChannels, contains(823));
      },
    );

    test(
      'call_participant_updated with payload["call"] (empty call.streams snapshot) and is_screen_sharing: false drops stream and disposes already-initialized renderer',
      () async {
        var nextTextureId = 830;
        final disposedTextures = <int>[];
        final cancelledEventChannels = <int>[];

        mockTextureEventChannel(833, cancelledEventChannels);

        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(webrtcChannel, (call) async {
          switch (call.method) {
            case 'initialize':
              return null;
            case 'createLocalMediaStream':
              return <String, dynamic>{'streamId': 'remote-display-833'};
            case 'createVideoRenderer':
              final id = nextTextureId++;
              return <String, dynamic>{'textureId': id};
            case 'videoRendererSetSrcObject':
              return null;
            case 'videoRendererDispose':
              final args = call.arguments as Map;
              disposedTextures.add(args['textureId'] as int);
              return null;
          }
          return null;
        });

        final provider = CallStateProvider();
        addTearDown(provider.dispose);
        await provider.ensureRenderersInitialized();

        const stream = CallStream(
          id: 'stream-833',
          callId: 'call-r34-upd-init',
          streamerId: 'peer-speaker',
          streamerName: 'Speaker',
        );
        provider.seedCallSessionForTesting(
          currentUserId: 'me',
          focusedStream: stream,
          session: CallSession(
            id: 'call-r34-upd-init',
            chatId: 'chat-r34-upd-init',
            callType: 'group',
            status: 'active',
            startedAt: DateTime(2026, 12, 11, 12, 0),
            participants: const [
              CallParticipant(userId: 'me', displayName: 'Me', state: 'connected'),
              CallParticipant(
                userId: 'peer-speaker',
                displayName: 'Speaker',
                state: 'connected',
                isScreenSharing: true,
              ),
            ],
            streams: const [stream],
          ),
        );

        final remoteStream = await createLocalMediaStream('peer-speaker');
        provider.seedRemoteDisplayStreamForTesting('peer-speaker', remoteStream);

        final renderer = await provider.ensureStreamRenderer('peer-speaker');
        expect(renderer, isNotNull);
        expect(renderer!.textureId, 833);
        expect(provider.hasStreamRendererForTesting('peer-speaker'), isTrue);

        provider.handleWsEvent('call_participant_updated', {
          'call_id': 'call-r34-upd-init',
          'chat_id': 'chat-r34-upd-init',
          'user_id': 'peer-speaker',
          'is_screen_sharing': false,
          'call': {
            'id': 'call-r34-upd-init',
            'chat_id': 'chat-r34-upd-init',
            'call_type': 'group',
            'status': 'active',
            'participants': [
              {
                'user_id': 'me',
                'display_name': 'Me',
                'state': 'connected',
                'is_screen_sharing': false,
              },
              {
                'user_id': 'peer-speaker',
                'display_name': 'Speaker',
                'state': 'connected',
                'is_screen_sharing': false,
              },
            ],
            'streams': const <Map<String, dynamic>>[],
          },
        });
        await Future<void>.delayed(const Duration(milliseconds: 20));

        expect(provider.activeCall?.streams, isEmpty);
        expect(provider.focusedStream, isNull);
        expect(
          provider.activeCall!.participants
              .firstWhere((p) => p.userId == 'peer-speaker')
              .isScreenSharing,
          isFalse,
        );
        expect(provider.hasStreamRendererForTesting('peer-speaker'), isFalse);
        expect(
          provider.hasInFlightStreamRendererForTesting('peer-speaker'),
          isFalse,
        );
        expect(disposedTextures, contains(833));
        expect(cancelledEventChannels, contains(833));
      },
    );

    test(
      'call_participant_moderated with payload["call"] demoting self to listener stops screen share and disposes self stream renderer',
      () async {
        var nextTextureId = 840;
        final disposedTextures = <int>[];
        final cancelledEventChannels = <int>[];

        mockTextureEventChannel(843, cancelledEventChannels);

        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(webrtcChannel, (call) async {
          switch (call.method) {
            case 'initialize':
              return null;
            case 'createVideoRenderer':
              final id = nextTextureId++;
              return <String, dynamic>{'textureId': id};
            case 'videoRendererSetSrcObject':
              return null;
            case 'videoRendererDispose':
              final args = call.arguments as Map;
              disposedTextures.add(args['textureId'] as int);
              return null;
          }
          return null;
        });

        final provider = CallStateProvider();
        addTearDown(provider.dispose);
        await provider.ensureRenderersInitialized();

        const myStream = CallStream(
          id: 'stream-843',
          callId: 'local_call_r34_self_demote',
          streamerId: 'me',
          streamerName: 'Me',
        );
        provider.seedCallSessionForTesting(
          currentUserId: 'me',
          isScreenSharing: true,
          activeLocalStreamInfo: myStream,
          focusedStream: myStream,
          session: CallSession(
            id: 'local_call_r34_self_demote',
            chatId: 'chat-r34-self-demote',
            callType: 'stage',
            status: 'active',
            startedAt: DateTime(2026, 12, 11, 12, 0),
            participants: const [
              CallParticipant(
                userId: 'host-1',
                displayName: 'Host',
                role: 'host',
                state: 'connected',
              ),
              CallParticipant(
                userId: 'me',
                displayName: 'Me',
                role: 'speaker',
                state: 'connected',
                isScreenSharing: true,
              ),
            ],
            streams: const [myStream],
          ),
        );

        final renderer = await provider.ensureStreamRenderer('me');
        expect(renderer, isNotNull);
        expect(renderer!.textureId, 843);
        expect(provider.hasStreamRendererForTesting('me'), isTrue);

        provider.handleWsEvent('call_participant_moderated', {
          'call_id': 'local_call_r34_self_demote',
          'chat_id': 'chat-r34-self-demote',
          'user_id': 'me',
          'target_user_id': 'me',
          'moderated_by': 'host-1',
          'stage_role': 'listener',
          'call': {
            'id': 'local_call_r34_self_demote',
            'chat_id': 'chat-r34-self-demote',
            'call_type': 'stage',
            'status': 'active',
            'participants': [
              {
                'user_id': 'host-1',
                'display_name': 'Host',
                'role': 'host',
                'stage_role': 'speaker',
                'state': 'connected',
              },
              {
                'user_id': 'me',
                'display_name': 'Me',
                'role': 'listener',
                'stage_role': 'listener',
                'state': 'connected',
                'is_screen_sharing': true,
              },
            ],
            'streams': [myStream.toJson()],
          },
        });
        await Future<void>.delayed(const Duration(milliseconds: 20));

        expect(provider.isScreenSharing, isFalse);
        expect(provider.hasStreamRendererForTesting('me'), isFalse);
        expect(provider.hasInFlightStreamRendererForTesting('me'), isFalse);
        expect(provider.activeCall?.streams, isEmpty);
        expect(provider.focusedStream, isNull);
        expect(disposedTextures, contains(843));
        expect(cancelledEventChannels, contains(843));
      },
    );
  });

  group('CallStateProvider R36 regression fixes', () {
    const webrtcChannel = MethodChannel('FlutterWebRTC.Method');
    final registeredEventChannels = <MethodChannel>[];

    void mockTextureEventChannel(int textureId, List<int> cancelledChannels) {
      final channel = MethodChannel('FlutterWebRTC/Texture$textureId');
      registeredEventChannels.add(channel);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'cancel') {
          cancelledChannels.add(textureId);
        }
        return null;
      });
    }

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(webrtcChannel, null);
      for (final channel in registeredEventChannels) {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      }
      registeredEventChannels.clear();
    });

    test(
      'R36 #1: call_participant_joined with payload["call"] dropping peer-a while peer-b remains disposes peer-a renderer and rebinds screenShareRenderer.srcObject to peer-b',
      () async {
        var nextTextureId = 900;
        var nextPcId = 1;
        var nextStreamCounter = 0;
        final disposedTextures = <int>[];
        final cancelledEventChannels = <int>[];

        mockTextureEventChannel(903, cancelledEventChannels);

        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(webrtcChannel, (call) async {
          switch (call.method) {
            case 'initialize':
              return null;
            case 'createLocalMediaStream':
              nextStreamCounter++;
              return <String, dynamic>{
                'streamId': 'remote-display-r36-1a-$nextStreamCounter',
              };
            case 'createVideoRenderer':
              final id = nextTextureId++;
              return <String, dynamic>{'textureId': id};
            case 'videoRendererSetSrcObject':
              return null;
            case 'videoRendererDispose':
              final args = call.arguments as Map;
              disposedTextures.add(args['textureId'] as int);
              return null;
            case 'createPeerConnection':
              return <String, dynamic>{'peerConnectionId': 'pc-r36-${nextPcId++}'};
            case 'getSenders':
              return <dynamic>[];
          }
          return null;
        });

        final provider = CallStateProvider();
        addTearDown(provider.dispose);
        await provider.ensureRenderersInitialized();

        const streamA = CallStream(
          id: 'stream-a',
          callId: 'local_call_r36_1a',
          streamerId: 'peer-a',
          streamerName: 'Peer A',
        );
        const streamB = CallStream(
          id: 'stream-b',
          callId: 'local_call_r36_1a',
          streamerId: 'peer-b',
          streamerName: 'Peer B',
        );
        provider.seedCallSessionForTesting(
          currentUserId: 'me',
          focusedStream: streamA,
          session: CallSession(
            id: 'local_call_r36_1a',
            chatId: 'chat-r36-1a',
            callType: 'group',
            status: 'active',
            startedAt: DateTime(2026, 12, 11, 12, 0),
            participants: const [
              CallParticipant(userId: 'me', displayName: 'Me', state: 'connected'),
              CallParticipant(
                userId: 'peer-a',
                displayName: 'Peer A',
                state: 'connected',
                isScreenSharing: true,
              ),
              CallParticipant(
                userId: 'peer-b',
                displayName: 'Peer B',
                state: 'connected',
                isScreenSharing: true,
              ),
            ],
            streams: const [streamA, streamB],
          ),
        );

        final remoteStreamA = await createLocalMediaStream('peer-a');
        final remoteStreamB = await createLocalMediaStream('peer-b');
        provider.seedRemoteDisplayStreamForTesting('peer-a', remoteStreamA);
        provider.seedRemoteDisplayStreamForTesting('peer-b', remoteStreamB);
        provider.setFocusedStream(streamA);
        expect(provider.screenShareRenderer.srcObject, same(remoteStreamA));

        final rendererA = await provider.ensureStreamRenderer('peer-a');
        expect(rendererA, isNotNull);
        expect(rendererA!.textureId, 903);
        expect(provider.hasStreamRendererForTesting('peer-a'), isTrue);

        // call_participant_joined snapshot drops peer-a's stream while peer-b remains.
        provider.handleWsEvent('call_participant_joined', {
          'call_id': 'local_call_r36_1a',
          'chat_id': 'chat-r36-1a',
          'user_id': 'peer-c',
          'call': {
            'id': 'local_call_r36_1a',
            'chat_id': 'chat-r36-1a',
            'call_type': 'group',
            'status': 'active',
            'participants': [
              {
                'user_id': 'me',
                'display_name': 'Me',
                'state': 'connected',
              },
              {
                'user_id': 'peer-a',
                'display_name': 'Peer A',
                'state': 'connected',
                'is_screen_sharing': false,
              },
              {
                'user_id': 'peer-b',
                'display_name': 'Peer B',
                'state': 'connected',
                'is_screen_sharing': true,
              },
              {
                'user_id': 'peer-c',
                'display_name': 'Peer C',
                'state': 'connected',
              },
            ],
            'streams': [streamB.toJson()],
          },
        });
        await Future<void>.delayed(const Duration(milliseconds: 20));

        expect(provider.hasStreamRendererForTesting('peer-a'), isFalse);
        expect(provider.hasInFlightStreamRendererForTesting('peer-a'), isFalse);
        expect(provider.hasRemoteDisplayStreamForTesting('peer-a'), isFalse);
        expect(disposedTextures, contains(903));
        expect(cancelledEventChannels, contains(903));
        expect(
          provider.activeCall?.streams.map((s) => s.streamerId).toList(),
          ['peer-b'],
        );
        expect(provider.focusedStream?.id, 'stream-b');
        expect(provider.screenShareRenderer.srcObject, same(remoteStreamB));
      },
    );

    test(
      'R36 #1: call_participant_joined with payload["call"] dropping last stream peer-a mid-initialize() cancels in-flight renderer, clears focusedStream and screenShareRenderer.srcObject',
      () async {
        var nextTextureId = 910;
        var nextPcId = 1;
        final disposedTextures = <int>[];
        final cancelledEventChannels = <int>[];
        final peerACompleter = Completer<Map<String, dynamic>>();

        mockTextureEventChannel(913, cancelledEventChannels);

        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(webrtcChannel, (call) async {
          switch (call.method) {
            case 'initialize':
              return null;
            case 'createLocalMediaStream':
              return <String, dynamic>{'streamId': 'remote-display-r36-1b'};
            case 'createVideoRenderer':
              final id = nextTextureId++;
              if (id == 913) {
                return peerACompleter.future;
              }
              return <String, dynamic>{'textureId': id};
            case 'videoRendererSetSrcObject':
              return null;
            case 'videoRendererDispose':
              final args = call.arguments as Map;
              disposedTextures.add(args['textureId'] as int);
              return null;
            case 'createPeerConnection':
              return <String, dynamic>{'peerConnectionId': 'pc-r36b-${nextPcId++}'};
            case 'getSenders':
              return <dynamic>[];
          }
          return null;
        });

        final provider = CallStateProvider();
        addTearDown(provider.dispose);
        await provider.ensureRenderersInitialized();

        const streamA = CallStream(
          id: 'stream-a-empty',
          callId: 'local_call_r36_1b',
          streamerId: 'peer-a',
          streamerName: 'Peer A',
        );
        provider.seedCallSessionForTesting(
          currentUserId: 'me',
          focusedStream: streamA,
          session: CallSession(
            id: 'local_call_r36_1b',
            chatId: 'chat-r36-1b',
            callType: 'group',
            status: 'active',
            startedAt: DateTime(2026, 12, 11, 12, 0),
            participants: const [
              CallParticipant(userId: 'me', displayName: 'Me', state: 'connected'),
              CallParticipant(
                userId: 'peer-a',
                displayName: 'Peer A',
                state: 'connected',
                isScreenSharing: true,
              ),
            ],
            streams: const [streamA],
          ),
        );

        final remoteStreamA = await createLocalMediaStream('peer-a');
        provider.seedRemoteDisplayStreamForTesting('peer-a', remoteStreamA);
        provider.setFocusedStream(streamA);
        expect(provider.screenShareRenderer.srcObject, same(remoteStreamA));

        final ensuredFuture = provider.ensureStreamRenderer('peer-a');
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(provider.hasInFlightStreamRendererForTesting('peer-a'), isTrue);

        // Snapshot shows peer-a gone and no active streams.
        provider.handleWsEvent('call_participant_joined', {
          'call_id': 'local_call_r36_1b',
          'chat_id': 'chat-r36-1b',
          'user_id': 'peer-c',
          'call': {
            'id': 'local_call_r36_1b',
            'chat_id': 'chat-r36-1b',
            'call_type': 'group',
            'status': 'active',
            'participants': [
              {
                'user_id': 'me',
                'display_name': 'Me',
                'state': 'connected',
              },
              {
                'user_id': 'peer-c',
                'display_name': 'Peer C',
                'state': 'connected',
              },
            ],
            'streams': const <Map<String, dynamic>>[],
          },
        });

        expect(provider.activeCall?.streams, isEmpty);
        expect(provider.focusedStream, isNull);
        expect(provider.screenShareRenderer.srcObject, isNull);
        expect(provider.hasInFlightStreamRendererForTesting('peer-a'), isFalse);
        expect(provider.hasRemoteDisplayStreamForTesting('peer-a'), isFalse);

        // Completing the in-flight renderer must dispose texture 913 without leaking.
        peerACompleter.complete(<String, dynamic>{'textureId': 913});
        final ensured = await ensuredFuture;
        await Future<void>.delayed(const Duration(milliseconds: 30));

        expect(ensured, isNull);
        expect(provider.hasStreamRendererForTesting('peer-a'), isFalse);
        expect(provider.hasInFlightStreamRendererForTesting('peer-a'), isFalse);
        expect(disposedTextures, contains(913));
        expect(cancelledEventChannels, contains(913));
      },
    );

    test(
      'R36 #2: stopScreenShare() while peer-other is streaming binds/keeps screenShareRenderer.srcObject on peer-other',
      () async {
        var nextTextureId = 920;

        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(webrtcChannel, (call) async {
          switch (call.method) {
            case 'initialize':
              return null;
            case 'createLocalMediaStream':
              return <String, dynamic>{'streamId': 'remote-display-r36-2a'};
            case 'createVideoRenderer':
              final id = nextTextureId++;
              return <String, dynamic>{'textureId': id};
            case 'videoRendererSetSrcObject':
            case 'videoRendererDispose':
              return null;
          }
          return null;
        });

        final provider = CallStateProvider();
        addTearDown(provider.dispose);
        await provider.ensureRenderersInitialized();

        const myStream = CallStream(
          id: 'stream-me-2a',
          callId: 'local_call_r36_2a',
          streamerId: 'me',
          streamerName: 'Me',
        );
        const otherStream = CallStream(
          id: 'stream-other-2a',
          callId: 'local_call_r36_2a',
          streamerId: 'peer-other',
          streamerName: 'Peer Other',
        );
        final remoteStreamOther = await createLocalMediaStream('peer-other');

        // Sub-case A: focused on local share, stopScreenShare() switches focus & binds peer-other.
        provider.seedCallSessionForTesting(
          currentUserId: 'me',
          isScreenSharing: true,
          activeLocalStreamInfo: myStream,
          focusedStream: myStream,
          session: CallSession(
            id: 'local_call_r36_2a',
            chatId: 'chat-r36-2a',
            callType: 'group',
            status: 'active',
            startedAt: DateTime(2026, 12, 11, 12, 0),
            participants: const [
              CallParticipant(
                userId: 'me',
                displayName: 'Me',
                state: 'connected',
                isScreenSharing: true,
              ),
              CallParticipant(
                userId: 'peer-other',
                displayName: 'Peer Other',
                state: 'connected',
                isScreenSharing: true,
              ),
            ],
            streams: const [myStream, otherStream],
          ),
        );
        provider.seedRemoteDisplayStreamForTesting(
          'peer-other',
          remoteStreamOther,
        );

        await provider.stopScreenShare(notifyServer: false);

        expect(provider.isScreenSharing, isFalse);
        expect(
          provider.activeCall?.streams.map((s) => s.id).toList(),
          ['stream-other-2a'],
        );
        expect(provider.focusedStream?.id, 'stream-other-2a');
        expect(provider.screenShareRenderer.srcObject, same(remoteStreamOther));

        // Sub-case B: already focused on peer-other, stopScreenShare() keeps peer-other bound.
        provider.seedCallSessionForTesting(
          currentUserId: 'me',
          isScreenSharing: true,
          activeLocalStreamInfo: myStream,
          focusedStream: otherStream,
          session: CallSession(
            id: 'local_call_r36_2a',
            chatId: 'chat-r36-2a',
            callType: 'group',
            status: 'active',
            startedAt: DateTime(2026, 12, 11, 12, 0),
            participants: const [
              CallParticipant(
                userId: 'me',
                displayName: 'Me',
                state: 'connected',
                isScreenSharing: true,
              ),
              CallParticipant(
                userId: 'peer-other',
                displayName: 'Peer Other',
                state: 'connected',
                isScreenSharing: true,
              ),
            ],
            streams: const [myStream, otherStream],
          ),
        );
        provider.seedRemoteDisplayStreamForTesting(
          'peer-other',
          remoteStreamOther,
        );
        provider.setFocusedStream(otherStream);
        expect(provider.screenShareRenderer.srcObject, same(remoteStreamOther));

        await provider.stopScreenShare(notifyServer: false);

        expect(provider.focusedStream?.id, 'stream-other-2a');
        expect(provider.screenShareRenderer.srcObject, same(remoteStreamOther));
      },
    );

    test(
      'R36 #2: call_stream_stopped clears screenShareRenderer.srcObject when switching to a trackless stream or local stream without preview',
      () async {
        var nextTextureId = 930;

        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(webrtcChannel, (call) async {
          switch (call.method) {
            case 'initialize':
              return null;
            case 'createLocalMediaStream':
              return <String, dynamic>{'streamId': 'remote-display-r36-2b'};
            case 'createVideoRenderer':
              final id = nextTextureId++;
              return <String, dynamic>{'textureId': id};
            case 'videoRendererSetSrcObject':
            case 'videoRendererDispose':
              return null;
          }
          return null;
        });

        final provider = CallStateProvider();
        addTearDown(provider.dispose);
        await provider.ensureRenderersInitialized();

        final remoteStreamA = await createLocalMediaStream('peer-a');

        // Sub-case A: peer-a stops while peer-trackless has no received video track yet.
        const streamA = CallStream(
          id: 'stream-a-2b',
          callId: 'local_call_r36_2b',
          streamerId: 'peer-a',
          streamerName: 'Peer A',
        );
        const streamTrackless = CallStream(
          id: 'stream-trackless-2b',
          callId: 'local_call_r36_2b',
          streamerId: 'peer-trackless',
          streamerName: 'Peer Trackless',
        );
        provider.seedCallSessionForTesting(
          currentUserId: 'me',
          focusedStream: streamA,
          session: CallSession(
            id: 'local_call_r36_2b',
            chatId: 'chat-r36-2b',
            callType: 'group',
            status: 'active',
            startedAt: DateTime(2026, 12, 11, 12, 0),
            participants: const [
              CallParticipant(userId: 'me', displayName: 'Me', state: 'connected'),
              CallParticipant(
                userId: 'peer-a',
                displayName: 'Peer A',
                state: 'connected',
                isScreenSharing: true,
              ),
              CallParticipant(
                userId: 'peer-trackless',
                displayName: 'Peer Trackless',
                state: 'connected',
                isScreenSharing: true,
              ),
            ],
            streams: const [streamA, streamTrackless],
          ),
        );
        provider.seedRemoteDisplayStreamForTesting('peer-a', remoteStreamA);
        provider.setFocusedStream(streamA);
        expect(provider.screenShareRenderer.srcObject, same(remoteStreamA));

        provider.handleWsEvent('call_stream_stopped', {
          'call_id': 'local_call_r36_2b',
          'chat_id': 'chat-r36-2b',
          'stream_id': 'stream-a-2b',
          'streamer_id': 'peer-a',
        });

        expect(provider.focusedStream?.id, 'stream-trackless-2b');
        expect(provider.screenShareRenderer.srcObject, isNull);

        // Sub-case B: peer-a stops while local share remains with previewOwnScreenShare == false.
        const myStream = CallStream(
          id: 'stream-me-2b',
          callId: 'local_call_r36_2b',
          streamerId: 'me',
          streamerName: 'Me',
        );
        provider.seedCallSessionForTesting(
          currentUserId: 'me',
          isScreenSharing: true,
          previewOwnScreenShare: false,
          activeLocalStreamInfo: myStream,
          focusedStream: streamA,
          session: CallSession(
            id: 'local_call_r36_2b',
            chatId: 'chat-r36-2b',
            callType: 'group',
            status: 'active',
            startedAt: DateTime(2026, 12, 11, 12, 0),
            participants: const [
              CallParticipant(
                userId: 'me',
                displayName: 'Me',
                state: 'connected',
                isScreenSharing: true,
              ),
              CallParticipant(
                userId: 'peer-a',
                displayName: 'Peer A',
                state: 'connected',
                isScreenSharing: true,
              ),
            ],
            streams: const [streamA, myStream],
          ),
        );
        provider.seedRemoteDisplayStreamForTesting('peer-a', remoteStreamA);
        provider.setFocusedStream(streamA);
        expect(provider.screenShareRenderer.srcObject, same(remoteStreamA));

        provider.handleWsEvent('call_stream_stopped', {
          'call_id': 'local_call_r36_2b',
          'chat_id': 'chat-r36-2b',
          'stream_id': 'stream-a-2b',
          'streamer_id': 'peer-a',
        });

        expect(provider.focusedStream?.id, 'stream-me-2b');
        expect(provider.screenShareRenderer.srcObject, isNull);
      },
    );

    test(
      'R36 #3: call_participant_moderated without payload["call"] using role="listener", user_id="", target_user_id=myId with "local" participant key aborts in-flight share and disposes "local" renderer',
      () async {
        var nextTextureId = 940;
        final disposedTextures = <int>[];
        final cancelledEventChannels = <int>[];

        mockTextureEventChannel(943, cancelledEventChannels);

        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(webrtcChannel, (call) async {
          switch (call.method) {
            case 'initialize':
              return null;
            case 'createVideoRenderer':
              final id = nextTextureId++;
              return <String, dynamic>{'textureId': id};
            case 'videoRendererSetSrcObject':
              return null;
            case 'videoRendererDispose':
              final args = call.arguments as Map;
              disposedTextures.add(args['textureId'] as int);
              return null;
          }
          return null;
        });

        final provider = CallStateProvider();
        addTearDown(provider.dispose);
        await provider.ensureRenderersInitialized();

        const localStream = CallStream(
          id: 'stream-local-3a',
          callId: 'local_call_r36_3a',
          streamerId: 'local',
          streamerName: 'Me',
        );
        provider.seedCallSessionForTesting(
          currentUserId: 'me',
          focusedStream: localStream,
          session: CallSession(
            id: 'local_call_r36_3a',
            chatId: 'chat-r36-3a',
            callType: 'stage',
            status: 'active',
            startedAt: DateTime(2026, 12, 11, 12, 0),
            participants: const [
              CallParticipant(
                userId: 'host-1',
                displayName: 'Host',
                role: 'host',
                state: 'connected',
              ),
              CallParticipant(
                userId: 'local',
                displayName: 'Me',
                role: 'speaker',
                state: 'connected',
                isScreenSharing: true,
              ),
            ],
            streams: const [localStream],
          ),
        );

        provider.seedInFlightScreenShareForTesting(
          inFlightStreamId: 'S-inflight-3a',
        );
        expect(provider.isScreenShareStartInFlightForTesting, isTrue);

        final renderer = await provider.ensureStreamRenderer('local');
        expect(renderer, isNotNull);
        expect(renderer!.textureId, 943);
        expect(provider.hasStreamRendererForTesting('local'), isTrue);

        // No payload['call'], empty user_id, target_user_id = myId, padded/uppercase role.
        provider.handleWsEvent('call_participant_moderated', {
          'call_id': 'local_call_r36_3a',
          'chat_id': 'chat-r36-3a',
          'user_id': '',
          'target_user_id': 'me',
          'role': ' LISTENER ',
        });
        await Future<void>.delayed(const Duration(milliseconds: 20));

        expect(provider.isScreenShareStartInFlightForTesting, isFalse);
        expect(provider.isScreenSharing, isFalse);
        expect(provider.isMuted, isTrue);
        expect(provider.hasStreamRendererForTesting('local'), isFalse);
        expect(provider.hasInFlightStreamRendererForTesting('local'), isFalse);
        expect(disposedTextures, contains(943));
        expect(cancelledEventChannels, contains(943));
        expect(provider.activeCall?.streams, isEmpty);
        expect(provider.focusedStream, isNull);

        final localParticipant = provider.activeCall!.participants
            .firstWhere((p) => p.userId == 'local');
        expect(localParticipant.role, 'listener');
        expect(localParticipant.isScreenSharing, isFalse);
        expect(localParticipant.isMuted, isTrue);
      },
    );

    test(
      'R36 #3: delayed self is_screen_sharing: false without payload["call"] does not strip active local sharing',
      () async {
        var nextTextureId = 950;
        final disposedTextures = <int>[];

        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(webrtcChannel, (call) async {
          switch (call.method) {
            case 'initialize':
              return null;
            case 'createVideoRenderer':
              final id = nextTextureId++;
              return <String, dynamic>{'textureId': id};
            case 'videoRendererSetSrcObject':
              return null;
            case 'videoRendererDispose':
              final args = call.arguments as Map;
              disposedTextures.add(args['textureId'] as int);
              return null;
          }
          return null;
        });

        final provider = CallStateProvider();
        addTearDown(provider.dispose);
        await provider.ensureRenderersInitialized();

        const myStream = CallStream(
          id: 'stream-me-3b',
          callId: 'local_call_r36_3b',
          streamerId: 'me',
          streamerName: 'Me',
        );
        provider.seedCallSessionForTesting(
          currentUserId: 'me',
          isScreenSharing: true,
          activeLocalStreamInfo: myStream,
          focusedStream: myStream,
          session: CallSession(
            id: 'local_call_r36_3b',
            chatId: 'chat-r36-3b',
            callType: 'group',
            status: 'active',
            startedAt: DateTime(2026, 12, 11, 12, 0),
            participants: const [
              CallParticipant(
                userId: 'me',
                displayName: 'Me',
                state: 'connected',
                isScreenSharing: true,
              ),
            ],
            streams: const [myStream],
          ),
        );

        final renderer = await provider.ensureStreamRenderer('me');
        expect(renderer, isNotNull);
        expect(renderer!.textureId, 953);
        expect(provider.hasStreamRendererForTesting('me'), isTrue);

        provider.handleWsEvent('call_participant_updated', {
          'call_id': 'local_call_r36_3b',
          'chat_id': 'chat-r36-3b',
          'user_id': 'me',
          'is_screen_sharing': false,
        });
        await Future<void>.delayed(const Duration(milliseconds: 20));

        expect(provider.isScreenSharing, isTrue);
        expect(provider.activeLocalStreamInfo?.id, 'stream-me-3b');
        expect(
          provider.activeCall?.streams.map((s) => s.id).toList(),
          ['stream-me-3b'],
        );
        expect(provider.focusedStream?.id, 'stream-me-3b');
        expect(
          provider.activeCall!.participants
              .firstWhere((p) => p.userId == 'me')
              .isScreenSharing,
          isTrue,
        );
        expect(provider.hasStreamRendererForTesting('me'), isTrue);
        expect(disposedTextures, isNot(contains(953)));
      },
    );

    test(
      'R38 #1: payload["call"] with empty streams drops stopped connected peer stream and disposes renderer',
      () async {
        final disposedTextures = <int>[];
        final cancelledEventChannels = <int>[];
        var nextTextureId = 960;
        var nextPcId = 1;
        var nextStreamCounter = 0;

        mockTextureEventChannel(963, cancelledEventChannels);

        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(webrtcChannel, (call) async {
          switch (call.method) {
            case 'initialize':
            case 'setAndroidAudioConfiguration':
              return null;
            case 'createLocalMediaStream':
              nextStreamCounter++;
              return <String, dynamic>{
                'streamId': 'remote-display-r38-1-$nextStreamCounter',
              };
            case 'createVideoRenderer':
              final id = nextTextureId++;
              return <String, dynamic>{'textureId': id};
            case 'videoRendererSetSrcObject':
              return null;
            case 'videoRendererDispose':
              final args = call.arguments as Map;
              disposedTextures.add(args['textureId'] as int);
              return null;
            case 'createPeerConnection':
              return <String, dynamic>{'peerConnectionId': 'pc-r38-${nextPcId++}'};
            case 'getSenders':
              return <dynamic>[];
          }
          return null;
        });

        final provider = CallStateProvider();
        addTearDown(provider.dispose);
        await provider.ensureRenderersInitialized();

        const streamA = CallStream(
          id: 'stream-a-r38',
          callId: 'local_call_r38_1',
          streamerId: 'peer-a',
          streamerName: 'Peer A',
        );
        provider.seedCallSessionForTesting(
          currentUserId: 'me',
          focusedStream: streamA,
          session: CallSession(
            id: 'local_call_r38_1',
            chatId: 'chat-r38-1',
            callType: 'group',
            status: 'active',
            startedAt: DateTime(2026, 12, 11, 12, 0),
            participants: const [
              CallParticipant(
                userId: 'me',
                displayName: 'Me',
                state: 'connected',
              ),
              CallParticipant(
                userId: 'peer-a',
                displayName: 'Peer A',
                state: 'connected',
                isScreenSharing: true,
              ),
            ],
            streams: const [streamA],
          ),
        );

        final fakeDisplayA = await createLocalMediaStream('peer-a');
        provider.seedRemoteDisplayStreamForTesting('peer-a', fakeDisplayA);
        provider.setFocusedStream(streamA);
        expect(provider.screenShareRenderer.srcObject, same(fakeDisplayA));
        final rendererA = await provider.ensureStreamRenderer('peer-a');
        expect(rendererA, isNotNull);
        expect(rendererA!.textureId, 963);
        expect(provider.hasStreamRendererForTesting('peer-a'), isTrue);

        // Backend CallDTO omits streams (omitempty) when the last streamer stops sharing.
        provider.handleWsEvent('call_participant_joined', {
          'call_id': 'local_call_r38_1',
          'chat_id': 'chat-r38-1',
          'user_id': 'peer-c',
          'call': {
            'id': 'local_call_r38_1',
            'chat_id': 'chat-r38-1',
            'call_type': 'group',
            'status': 'active',
            'started_at': '2026-12-11T12:00:00Z',
            'participants': [
              {'user_id': 'me', 'display_name': 'Me', 'state': 'connected'},
              {
                'user_id': 'peer-a',
                'display_name': 'Peer A',
                'state': 'connected',
                'is_screen_sharing': false,
              },
              {
                'user_id': 'peer-c',
                'display_name': 'Peer C',
                'state': 'connected',
              },
            ],
          },
        });
        await Future<void>.delayed(const Duration(milliseconds: 20));

        expect(provider.activeCall?.streams, isEmpty);
        expect(
          provider.activeCall!.participants
              .firstWhere((p) => p.userId == 'peer-a')
              .isScreenSharing,
          isFalse,
        );
        expect(provider.hasStreamRendererForTesting('peer-a'), isFalse);
        expect(provider.hasRemoteDisplayStreamForTesting('peer-a'), isFalse);
        expect(provider.focusedStream, isNull);
        expect(provider.screenShareRenderer.srcObject, isNull);
        expect(disposedTextures, contains(963));
        expect(cancelledEventChannels, contains(963));
      },
    );

    test(
      'R38 #2: payload["call"] falls back from empty stage_role to role for remote demote and self hand_raised',
      () async {
        final disposedTextures = <int>[];
        final cancelledEventChannels = <int>[];
        var nextTextureId = 970;

        mockTextureEventChannel(973, cancelledEventChannels);

        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(webrtcChannel, (call) async {
          switch (call.method) {
            case 'initialize':
            case 'setAndroidAudioConfiguration':
              return null;
            case 'createVideoRenderer':
              final id = nextTextureId++;
              return <String, dynamic>{'textureId': id};
            case 'videoRendererSetSrcObject':
              return null;
            case 'videoRendererDispose':
              final args = call.arguments as Map;
              disposedTextures.add(args['textureId'] as int);
              return null;
          }
          return null;
        });

        final provider = CallStateProvider();
        addTearDown(provider.dispose);
        await provider.ensureRenderersInitialized();

        const peerStream = CallStream(
          id: 'stream-peer-r38-2',
          callId: 'local_call_r38_2',
          streamerId: 'peer-speaker',
          streamerName: 'Speaker',
        );
        provider.seedCallSessionForTesting(
          currentUserId: 'me',
          focusedStream: peerStream,
          session: CallSession(
            id: 'local_call_r38_2',
            chatId: 'chat-r38-2',
            callType: 'stage',
            status: 'active',
            startedAt: DateTime(2026, 12, 11, 12, 0),
            participants: const [
              CallParticipant(
                userId: 'me',
                displayName: 'Me',
                state: 'connected',
                role: 'listener',
              ),
              CallParticipant(
                userId: 'peer-speaker',
                displayName: 'Speaker',
                state: 'connected',
                role: 'speaker',
                isScreenSharing: true,
              ),
            ],
            streams: const [peerStream],
          ),
        );

        final renderer = await provider.ensureStreamRenderer('peer-speaker');
        expect(renderer, isNotNull);
        expect(renderer!.textureId, 973);

        // Remote demote with empty stage_role falling back to role: 'listener'.
        provider.handleWsEvent('call_participant_moderated', {
          'call_id': 'local_call_r38_2',
          'chat_id': 'chat-r38-2',
          'target_user_id': 'peer-speaker',
          'stage_role': '   ',
          'role': 'listener',
          'call': {
            'id': 'local_call_r38_2',
            'chat_id': 'chat-r38-2',
            'call_type': 'stage',
            'status': 'active',
            'started_at': '2026-12-11T12:00:00Z',
            'participants': [
              {
                'user_id': 'me',
                'display_name': 'Me',
                'state': 'connected',
                'stage_role': 'listener',
              },
              {
                'user_id': 'peer-speaker',
                'display_name': 'Speaker',
                'state': 'connected',
                'stage_role': 'speaker',
                'is_screen_sharing': true,
              },
            ],
            'streams': [peerStream.toJson()],
          },
        });
        await Future<void>.delayed(const Duration(milliseconds: 20));

        expect(provider.activeCall?.streams, isEmpty);
        expect(provider.hasStreamRendererForTesting('peer-speaker'), isFalse);
        expect(disposedTextures, contains(973));
        expect(cancelledEventChannels, contains(973));

        // Self update with empty stage_role falling back to role: 'hand_raised'.
        provider.handleWsEvent('call_participant_updated', {
          'call_id': 'local_call_r38_2',
          'chat_id': 'chat-r38-2',
          'target_user_id': 'me',
          'stage_role': '',
          'role': 'hand_raised',
          'call': {
            'id': 'local_call_r38_2',
            'chat_id': 'chat-r38-2',
            'call_type': 'stage',
            'status': 'active',
            'started_at': '2026-12-11T12:00:00Z',
            'participants': [
              {
                'user_id': 'me',
                'display_name': 'Me',
                'state': 'connected',
                'stage_role': 'listener',
                'is_hand_raised': false,
              },
            ],
          },
        });
        await Future<void>.delayed(const Duration(milliseconds: 20));

        expect(provider.isHandRaised, isTrue);
      },
    );
  });
}
