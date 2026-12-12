import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:theaver/services/live_stt_service.dart';
import 'package:theaver/services/voice_note_recorder_service.dart';
import 'package:theaver/widgets/chat/voice_recording_overlay.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

class _FakeWebSocketSink implements WebSocketSink {
  final List<dynamic> sent = <dynamic>[];
  bool closed = false;
  int? closeCode;
  final Completer<void> _done = Completer<void>();

  @override
  void add(dynamic data) {
    if (!closed) {
      sent.add(data);
    }
  }

  @override
  void addError(Object error, [StackTrace? stackTrace]) {}

  @override
  Future<void> addStream(Stream<dynamic> stream) async {
    await for (final item in stream) {
      add(item);
    }
  }

  @override
  Future<void> close([int? closeCode, String? closeReason]) async {
    closed = true;
    this.closeCode = closeCode;
    if (!_done.isCompleted) {
      _done.complete();
    }
  }

  @override
  Future<void> get done => _done.future;
}

class _FakeWebSocketChannel extends Fake implements WebSocketChannel {
  _FakeWebSocketChannel({Completer<void>? readyCompleter})
      : _readyCompleter = readyCompleter ?? (Completer<void>()..complete());

  final Completer<void> _readyCompleter;
  final StreamController<dynamic> incoming = StreamController<dynamic>.broadcast();
  final _FakeWebSocketSink fakeSink = _FakeWebSocketSink();

  @override
  int? get closeCode => fakeSink.closeCode;

  @override
  String? get closeReason => null;

  @override
  String? get protocol => null;

  @override
  Future<void> get ready => _readyCompleter.future;

  @override
  WebSocketSink get sink => fakeSink;

  @override
  Stream<dynamic> get stream => incoming.stream;

  void pushJson(Map<String, dynamic> payload) {
    if (!incoming.isClosed) {
      incoming.add(jsonEncode(payload));
    }
  }

  Future<void> dispose() async {
    await incoming.close();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('LiveSttService', () {
    test('buildLiveSttUri appends /stt/live with lang and token', () {
      final prod = LiveSttService.buildLiveSttUri(
        wsBaseUrl: 'wss://api.theaver.app/api/ws/',
        token: 'jwt_123',
        lang: 'ru',
      );
      expect(prod.scheme, equals('wss'));
      expect(prod.host, equals('api.theaver.app'));
      expect(prod.path, equals('/api/ws/stt/live'));
      expect(prod.queryParameters['lang'], equals('ru'));
      expect(prod.queryParameters['token'], equals('jwt_123'));

      final dev = LiveSttService.buildLiveSttUri(
        wsBaseUrl: 'ws://localhost:8080/api/ws/stt/live',
        token: 'tok',
        lang: 'en',
      );
      expect(dev.path, equals('/api/ws/stt/live'));
      expect(dev.queryParameters['lang'], equals('en'));
    });

    test('buffers pre-connect PCM, streams frames, updates partial/final, and finalizes on EOF', () async {
      final readyGate = Completer<void>();
      late _FakeWebSocketChannel fakeChannel;
      Uri? seenUri;

      final service = LiveSttService(
        channelFactory: (uri) {
          seenUri = uri;
          fakeChannel = _FakeWebSocketChannel(readyCompleter: readyGate);
          return fakeChannel;
        },
        tokenProvider: () async => 'secret_jwt',
        wsBaseUrlProvider: () => 'wss://api.theaver.app/api/ws',
      );
      addTearDown(() async {
        service.dispose();
        await fakeChannel.dispose();
      });

      final startFuture = service.start(lang: 'ru');
      await pumpEventQueue();
      expect(service.isConnecting, isTrue);

      // Buffer audio before handshake completes (~6000 bytes > 5120 frame size).
      service.addPcmChunk(Uint8List(6000));
      readyGate.complete();
      final ok = await startFuture;
      expect(ok, isTrue);
      expect(service.isConnected, isTrue);
      expect(seenUri?.path, equals('/api/ws/stt/live'));
      expect(seenUri?.queryParameters['lang'], equals('ru'));

      // 5120 bytes flushed immediately on ready; 880 bytes remain buffered.
      expect(fakeChannel.fakeSink.sent.length, equals(1));
      expect((fakeChannel.fakeSink.sent.first as Uint8List).length, equals(5120));

      fakeChannel.pushJson(<String, dynamic>{
        'type': 'transcript',
        'final': 'Привет',
        'partial': 'как дела',
        'text': 'Привет как дела',
        'is_final': false,
      });
      await pumpEventQueue();
      expect(service.finalText, equals('Привет'));
      expect(service.partialText, equals('как дела'));
      expect(service.combinedText, equals('Привет как дела'));

      // Finish sends remaining PCM + eof, resolves when server pushes is_final=true.
      final finishFuture = service.finish(timeout: const Duration(seconds: 1));
      await pumpEventQueue();
      expect(
        fakeChannel.fakeSink.sent.any((m) => m is String && m.contains('"eof"')),
        isTrue,
      );

      fakeChannel.pushJson(<String, dynamic>{
        'type': 'transcript',
        'final': 'Привет как дела',
        'partial': '',
        'text': 'Привет как дела',
        'is_final': true,
      });
      final finalResult = await finishFuture;
      expect(finalResult, equals('Привет как дела'));
      expect(service.isConnected, isFalse);
      expect(fakeChannel.fakeSink.closed, isTrue);
    });

    test('fails silently without throwing when socket connection errors', () async {
      final service = LiveSttService(
        channelFactory: (_) => throw const SocketException('offline'),
        tokenProvider: () async => 'tok',
        wsBaseUrlProvider: () => 'wss://api.theaver.app/api/ws',
      );
      addTearDown(service.dispose);

      final ok = await service.start(lang: 'ru');
      expect(ok, isFalse);
      expect(service.isConnected, isFalse);
      expect(service.isConnecting, isFalse);
    });
  });

  group('VoiceNoteRecorderService PCM/WAV helpers', () {
    test('buildWavHeader encodes valid RIFF/WAVE PCM16 mono headers (48kHz default and 16kHz)', () {
      final header48 = VoiceNoteRecorderService.buildWavHeader(96000);
      expect(header48.length, equals(44));
      expect(ascii.decode(header48.sublist(0, 4)), equals('RIFF'));
      expect(ascii.decode(header48.sublist(8, 12)), equals('WAVE'));
      expect(ascii.decode(header48.sublist(12, 16)), equals('fmt '));
      expect(ascii.decode(header48.sublist(36, 40)), equals('data'));

      final bd48 = ByteData.sublistView(header48);
      expect(bd48.getUint32(4, Endian.little), equals(96036));
      expect(bd48.getUint16(20, Endian.little), equals(1)); // PCM
      expect(bd48.getUint16(22, Endian.little), equals(1)); // mono
      expect(bd48.getUint32(24, Endian.little), equals(48000)); // sample rate
      expect(bd48.getUint32(28, Endian.little), equals(96000)); // byte rate
      expect(bd48.getUint16(34, Endian.little), equals(16)); // bits
      expect(bd48.getUint32(40, Endian.little), equals(96000)); // data size

      final header16 =
          VoiceNoteRecorderService.buildWavHeader(32000, sampleRate: 16000);
      final bd16 = ByteData.sublistView(header16);
      expect(bd16.getUint32(24, Endian.little), equals(16000));
      expect(bd16.getUint32(28, Endian.little), equals(32000));
    });

    test('computePcmAmplitude maps silence to 0.06 and full-scale signal to 1.0', () {
      final silence = Uint8List(320);
      expect(VoiceNoteRecorderService.computePcmAmplitude(silence), closeTo(0.06, 0.001));

      final loud = Uint8List(320);
      final bd = ByteData.sublistView(loud);
      for (int i = 0; i < 160; i++) {
        bd.setInt16(i * 2, i.isEven ? 32767 : -32767, Endian.little);
      }
      expect(VoiceNoteRecorderService.computePcmAmplitude(loud), closeTo(1.0, 0.01));
    });
  });

  group('VoiceRecordingOverlay live transcript UI', () {
    const MethodChannel recordChannel =
        MethodChannel('com.llfbandit.record/messages');

    setUp(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(recordChannel, (MethodCall call) async {
        switch (call.method) {
          case 'isEncoderSupported':
            return true;
          case 'isRecording':
          case 'isPaused':
            return false;
          default:
            return null;
        }
      });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(recordChannel, null);
    });

    testWidgets(
      'renders confirmed + partial live transcript and send-as-text action without overflow at 320px',
      (WidgetTester tester) async {
        final fakeChannel = _FakeWebSocketChannel();
        final liveStt = LiveSttService(
          channelFactory: (_) => fakeChannel,
          tokenProvider: () async => 'tok',
          wsBaseUrlProvider: () => 'wss://api.theaver.app/api/ws',
        );
        final recorder = VoiceNoteRecorderService(liveStt: liveStt);
        addTearDown(() async {
          recorder.dispose();
          await fakeChannel.dispose();
        });

        await liveStt.start(lang: 'ru');
        fakeChannel.pushJson(<String, dynamic>{
          'type': 'transcript',
          'final': 'Встречаемся сегодня',
          'partial': 'в семь вечера',
          'text': 'Встречаемся сегодня в семь вечера',
          'is_final': false,
        });
        await tester.pump();

        String? sentText;
        final dummyFile = File('${Directory.systemTemp.path}/voice_dummy_preview.wav');
        recorder.debugSetPreviewForTest(
          result: VoiceRecordResult(
            file: dummyFile,
            duration: const Duration(seconds: 4),
            waveform: List<int>.filled(36, 12),
            liveTranscript: 'Встречаемся сегодня в семь вечера',
          ),
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.light(),
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(320, 640),
                textScaler: TextScaler.linear(1.3),
              ),
              child: Scaffold(
                body: SizedBox(
                  width: 320,
                  height: 640,
                  child: VoiceRecordingOverlay(
                    recorderService: recorder,
                    onCancel: () {},
                    onSend: (_) {},
                    onSendAsText: (text) async {
                      sentText = text;
                    },
                    onTooShort: () {},
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 250));

        expect(find.byKey(const ValueKey<String>('voice_live_transcript_card')), findsOneWidget);
        expect(find.textContaining('Встречаемся сегодня'), findsOneWidget);
        expect(find.textContaining('в семь вечера'), findsOneWidget);

        final sendAsTextBtn =
            find.byKey(const ValueKey<String>('voice_live_stt_send_text_btn'));
        expect(sendAsTextBtn, findsOneWidget);
        await tester.tap(sendAsTextBtn);
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();

        expect(sentText, equals('Встречаемся сегодня в семь вечера'));
        expect(tester.takeException(), isNull);
      },
    );
  });
}
