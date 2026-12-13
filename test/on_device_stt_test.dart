import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:record/record.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:theaver/l10n/app_localizations.dart';
import 'package:theaver/screens/settings/voice_audio_settings_screen.dart';
import 'package:theaver/services/chat_service.dart';
import 'package:theaver/services/dm_parity_service.dart';
import 'package:theaver/services/live_stt_service.dart';
import 'package:theaver/services/on_device_stt_engine.dart';
import 'package:theaver/services/on_device_stt_model_manager.dart';
import 'package:theaver/services/on_device_stt_models.dart';
import 'package:theaver/services/on_device_stt_storage.dart';
import 'package:theaver/services/settings_service.dart';
import 'package:theaver/services/transcript_cache_service.dart';
import 'package:theaver/services/voice_transcription_coordinator.dart';

class _RealHttpOverrides extends HttpOverrides {}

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

class _FakeStorage implements OnDeviceSttStorage {
  final Map<String, int> files = <String, int>{};
  final List<String> downloadedIds = <String>[];

  @override
  String storageKeyFor(OnDeviceSttAsset asset) => asset.localFilename;

  @override
  Future<Map<String, int>> listInstalledFiles() async =>
      Map<String, int>.from(files);

  @override
  Future<String?> resolveInstalledPath(OnDeviceSttAsset asset) async {
    return files.containsKey(asset.localFilename)
        ? '/fake/models/${asset.localFilename}'
        : null;
  }

  @override
  Future<int> downloadAndInstall({
    required OnDeviceSttAsset asset,
    required String url,
    required void Function(double progress) onProgress,
  }) async {
    onProgress(0.5);
    downloadedIds.add(asset.id);
    final sz = asset.sizeBytes > 0 ? asset.sizeBytes : 1024;
    files[asset.localFilename] = sz;
    onProgress(1.0);
    return sz;
  }

  @override
  Future<void> cancelDownload(OnDeviceSttAsset asset) async {}

  @override
  Future<void> deleteAsset(OnDeviceSttAsset asset) async {
    files.remove(asset.localFilename);
  }

  @override
  Future<void> deleteAllAssets() async {
    files.clear();
  }
}

class _FakeEngine extends OnDeviceSttEngine {
  bool available = true;
  OnDeviceSttLidResult lidResult =
      const OnDeviceSttLidResult(ok: true, language: 'ru', probability: 0.94);
  OnDeviceSttTranscript transcribeResult = const OnDeviceSttTranscript(
    ok: true,
    text: 'Привет из локальной модели!',
    language: 'ru',
  );
  int lidCalls = 0;
  int transcribeCalls = 0;
  int unloadCalls = 0;
  int liveStarts = 0;
  int livePushes = 0;
  int liveFinishes = 0;
  int liveCancels = 0;
  List<OnDeviceSttLiveEvent> pushEvents = const <OnDeviceSttLiveEvent>[];
  List<OnDeviceSttLiveEvent> finishEvents = const <OnDeviceSttLiveEvent>[];

  @override
  bool get isAvailable => available;

  @override
  String? get unavailableReason =>
      available ? null : 'Fake native engine unavailable';

  @override
  Future<OnDeviceSttLidResult> detectLanguage({
    required String mediaPathOrUrl,
    required String lidModelPath,
    Map<String, String>? httpHeaders,
    List<String>? allowedLanguages,
    bool exact = false,
  }) async {
    lidCalls++;
    return lidResult;
  }

  @override
  Future<OnDeviceSttTranscript> transcribe({
    required String mediaPathOrUrl,
    required String packId,
    required String asrModelPath,
    required String vadModelPath,
    String? paraModelPath,
    Map<String, String>? httpHeaders,
    List<String>? languages,
    int beam = 4,
  }) async {
    transcribeCalls++;
    return transcribeResult;
  }

  @override
  Future<bool> startLiveSession({
    required String packId,
    required String asrModelPath,
    required String vadModelPath,
    String? paraModelPath,
    List<String>? languages,
    String? startLang,
    int beam = 1,
    bool lowCpu = false,
  }) async {
    liveStarts++;
    return available;
  }

  @override
  Future<List<OnDeviceSttLiveEvent>> pushLivePcm16(Uint8List pcmBytes) async {
    livePushes++;
    return pushEvents;
  }

  @override
  Future<List<OnDeviceSttLiveEvent>> finishLiveSession() async {
    liveFinishes++;
    return finishEvents;
  }

  @override
  Future<void> cancelLiveSession() async {
    liveCancels++;
  }

  @override
  Future<void> unloadModels() async {
    unloadCalls++;
  }
}

Message _voiceMessage({
  String id = 'msg-1',
  String? fileUrl = 'https://api.theaver.app/api/files/download/voice_1.m4a',
  bool isViewOnce = false,
  int ttlSeconds = 0,
}) {
  return Message(
    id: id,
    chatId: 'chat-1',
    senderId: 'user-2',
    senderName: 'User 2',
    content: '',
    createdAt: '2026-12-13T00:00:00Z',
    isEdited: false,
    messageType: 'voice',
    fileUrl: fileUrl,
    isViewOnce: isViewOnce,
    ttlSeconds: ttlSeconds,
  );
}

Widget _wrapScreen(
  Widget child, {
  Size size = const Size(320, 740),
  double textScale = 1.3,
}) {
  return MaterialApp(
    locale: const Locale('ru'),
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
    await SettingsService().setSttEngineMode(SettingsService.sttEngineModeServer);
    await SettingsService().setSttOnDeviceServerFallback(false);
    TranscriptCacheService.instance.resetForTest();
    await TranscriptCacheService.instance.init(userId: 'user-1');
    OnDeviceSttEngine.setOverrideForTest(null);
  });

  tearDown(() {
    OnDeviceSttEngine.setOverrideForTest(null);
  });

  group('OnDeviceSttCatalog & language normalization', () {
    test('normalizes BCP-47 tags and legacy ISO aliases', () {
      expect(normalizeSttLangCode('ru-RU'), 'ru');
      expect(normalizeSttLangCode('en_US'), 'en');
      expect(normalizeSttLangCode('nb-NO'), 'no');
      expect(normalizeSttLangCode('iw'), 'he');
      expect(normalizeSttLangCode('zh-Hans'), 'zh');
      expect(normalizeSttLangCode('in'), 'id');
    });

    test('resolves packs accurately across all 29 embedded packs', () {
      const catalog = OnDeviceSttCatalog.embeddedDefault;
      expect(catalog.core.length, 3);
      expect(catalog.languagePacks.length, 29);

      expect(catalog.findRecommendedPackForLanguage('ru')?.id, 'en-ru-uk');
      expect(catalog.findRecommendedPackForLanguage('en')?.id, 'en-ru-uk');
      expect(catalog.findRecommendedPackForLanguage('de')?.id, 'fr-de');
      expect(catalog.findRecommendedPackForLanguage('nb')?.id, 'nl-sv-no-da-is-af');

      expect(
        catalog.findInstalledPackForLanguage('de', const {'en-ru-uk'}),
        isNull,
      );
      expect(
        catalog.findInstalledPackForLanguage('uk', const {'en-ru-uk'})?.id,
        'en-ru-uk',
      );
      expect(
        catalog
            .resolveLivePack(
              uiLocaleCode: 'ru',
              installedPackIds: const {'fr-de', 'en-ru-uk'},
            )
            ?.id,
        'en-ru-uk',
      );
    });
  });

  group('SettingsService on-device STT preferences', () {
    test('defaults to server mode with strict fallback disabled and persists changes',
        () async {
      expect(SettingsService().sttEngineMode, SettingsService.sttEngineModeServer);
      expect(SettingsService().isOnDeviceSttEnabled, isFalse);
      expect(SettingsService().sttOnDeviceServerFallback, isFalse);

      await SettingsService()
          .setSttEngineMode(SettingsService.sttEngineModeOnDevice);
      await SettingsService().setSttOnDeviceServerFallback(true);

      await SettingsService().init();
      expect(SettingsService().isOnDeviceSttEnabled, isTrue);
      expect(SettingsService().sttOnDeviceServerFallback, isTrue);
    });
  });

  group('OnDeviceSttModelManager', () {
    test('downloading a pack automatically installs missing core models and supports delete',
        () async {
      final storage = _FakeStorage();
      final engine = _FakeEngine();
      OnDeviceSttEngine.setOverrideForTest(engine);

      final manager = OnDeviceSttModelManager.forTest(storage: storage);
      await manager.init();
      expect(manager.hasRequiredCoreAssets, isFalse);
      expect(manager.installedPackIds, isEmpty);

      final ok = await manager.downloadPack('en-ru-uk');
      expect(ok, isTrue);
      expect(
        storage.downloadedIds,
        containsAll(<String>['silero_vad', 'tinylid', 'tinypar', 'en-ru-uk']),
      );
      expect(manager.hasAllCoreAssets, isTrue);
      expect(manager.isPackInstalled('en-ru-uk'), isTrue);
      expect(manager.totalInstalledBytes, greaterThan(0));

      await manager.deletePack('en-ru-uk');
      expect(manager.isPackInstalled('en-ru-uk'), isFalse);
      expect(manager.hasRequiredCoreAssets, isTrue);
      expect(engine.unloadCalls, 1);

      await manager.deleteAllModels();
      expect(manager.hasRequiredCoreAssets, isFalse);
      expect(manager.totalInstalledBytes, 0);
    });

    test(
      'IO storage downloads and gunzips in background Isolate even when onProgress captures unsendable ReceivePort',
      () async {
        final rawPayload = List<int>.generate(4096, (i) => i & 0xff);
        final gzPayload = gzip.encode(rawPayload);
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        server.listen((req) async {
          req.response.headers.contentType = ContentType.binary;
          req.response.headers.contentLength = gzPayload.length;
          req.response.add(gzPayload);
          await req.response.close();
        });
        final tmpDir = await Directory.systemTemp.createTemp('theaver_stt_io_');
        final unsendablePort = ReceivePort();
        try {
          await HttpOverrides.runWithHttpOverrides(() async {
            final storage =
                createPlatformOnDeviceSttStorage(overrideRootPath: tmpDir.path);
            final asset = OnDeviceSttCatalog.embeddedDefault.core.first;
            double lastProgress = 0;

            final installedBytes = await storage.downloadAndInstall(
              asset: asset,
              url: 'http://127.0.0.1:${server.port}/${asset.filename}',
              onProgress: (p) {
                // Deliberately captures an unsendable ReceivePort (mirrors Flutter
                // ChangeNotifier -> State -> Element listener references).
                final _ = unsendablePort;
                lastProgress = p;
              },
            );

            expect(installedBytes, rawPayload.length);
            expect(lastProgress, 1.0);
            final resolved = await storage.resolveInstalledPath(asset);
            expect(resolved, isNotNull);
            expect(await File(resolved!).readAsBytes(), rawPayload);
          }, _RealHttpOverrides());
        } finally {
          unsendablePort.close();
          await server.close(force: true);
          if (await tmpDir.exists()) {
            await tmpDir.delete(recursive: true);
          }
        }
      },
    );
  });

  group('VoiceTranscriptionCoordinator privacy & routing', () {
    test('strict on-device mode NEVER sends audio to server when detected language pack is missing',
        () async {
      final storage = _FakeStorage();
      final engine = _FakeEngine()
        ..lidResult =
            const OnDeviceSttLidResult(ok: true, language: 'de', probability: 0.91);
      final manager = OnDeviceSttModelManager.forTest(storage: storage);
      await manager.downloadPack('en-ru-uk');

      await SettingsService()
          .setSttEngineMode(SettingsService.sttEngineModeOnDevice);
      await SettingsService().setSttOnDeviceServerFallback(false);

      var serverCalls = 0;
      final coordinator = VoiceTranscriptionCoordinator(
        engine: engine,
        modelManager: manager,
        serverTranscribe: ({
          String? chatId,
          required String messageId,
          bool force = false,
          String? language,
        }) async {
          serverCalls++;
          return const MessageTranscriptionResult(
            success: true,
            text: 'server text',
          );
        },
        resolveMediaTarget: (msg, {required bool ephemeral}) async => (
          mediaPathOrUrl: '/tmp/voice.m4a',
          headers: null,
          cleanup: null,
        ),
        uiLocaleProvider: () => 'ru',
      );

      final outcome = await coordinator.transcribe(
        chatId: 'chat-1',
        message: _voiceMessage(id: 'msg-de'),
        userId: 'user-1',
      );

      expect(outcome.status, VoiceTranscriptionStatus.missingPack);
      expect(outcome.detectedLanguageCode, 'de');
      expect(outcome.suggestedPack?.id, 'fr-de');
      expect(serverCalls, 0);
      expect(engine.transcribeCalls, 0);
    });

    test('optional fallback sends to server when user explicitly enabled fallback toggle',
        () async {
      final storage = _FakeStorage();
      final engine = _FakeEngine()
        ..lidResult =
            const OnDeviceSttLidResult(ok: true, language: 'de', probability: 0.91);
      final manager = OnDeviceSttModelManager.forTest(storage: storage);
      await manager.downloadPack('en-ru-uk');

      await SettingsService()
          .setSttEngineMode(SettingsService.sttEngineModeOnDevice);
      await SettingsService().setSttOnDeviceServerFallback(true);

      var serverCalls = 0;
      final coordinator = VoiceTranscriptionCoordinator(
        engine: engine,
        modelManager: manager,
        serverTranscribe: ({
          String? chatId,
          required String messageId,
          bool force = false,
          String? language,
        }) async {
          serverCalls++;
          return const MessageTranscriptionResult(
            success: true,
            text: 'Guten Tag',
            provider: 'cloudflare',
          );
        },
        resolveMediaTarget: (msg, {required bool ephemeral}) async => (
          mediaPathOrUrl: '/tmp/voice.m4a',
          headers: null,
          cleanup: null,
        ),
        uiLocaleProvider: () => 'ru',
      );

      final outcome = await coordinator.transcribe(
        chatId: 'chat-1',
        message: _voiceMessage(id: 'msg-de-fallback'),
        userId: 'user-1',
      );

      expect(outcome.isSuccess, isTrue);
      expect(outcome.text, 'Guten Tag');
      expect(outcome.provider, 'cloudflare');
      expect(serverCalls, 1);
    });

    test('transcribes locally, caches repeat calls, and NEVER caches ephemeral messages',
        () async {
      final storage = _FakeStorage();
      final engine = _FakeEngine();
      final manager = OnDeviceSttModelManager.forTest(storage: storage);
      await manager.downloadPack('en-ru-uk');

      await SettingsService()
          .setSttEngineMode(SettingsService.sttEngineModeOnDevice);
      await SettingsService().setSttOnDeviceServerFallback(false);

      final coordinator = VoiceTranscriptionCoordinator(
        engine: engine,
        modelManager: manager,
        resolveMediaTarget: (msg, {required bool ephemeral}) async => (
          mediaPathOrUrl: '/tmp/voice.m4a',
          headers: null,
          cleanup: null,
        ),
        uiLocaleProvider: () => 'ru',
      );

      final msg = _voiceMessage(id: 'msg-ru-1');
      final first = await coordinator.transcribe(
        chatId: 'chat-1',
        message: msg,
        userId: 'user-1',
      );
      expect(first.isSuccess, isTrue);
      expect(first.provider, 'on_device');
      expect(first.text, 'Привет из локальной модели!');
      expect(engine.transcribeCalls, 1);

      // Second call resolves instantly from local TranscriptCacheService.
      final second = await coordinator.transcribe(
        chatId: 'chat-1',
        message: msg,
        userId: 'user-1',
      );
      expect(second.isSuccess, isTrue);
      expect(second.fromCache, isTrue);
      expect(engine.transcribeCalls, 1);

      // Ephemeral (view-once) message transcribes locally but is NOT cached.
      final ephMsg = _voiceMessage(
        id: 'msg-view-once',
        fileUrl: 'https://api.theaver.app/api/files/download/voice_ephemeral.m4a',
        isViewOnce: true,
      );
      final ephOut = await coordinator.transcribe(
        chatId: 'chat-1',
        message: ephMsg,
        userId: 'user-1',
      );
      expect(ephOut.isSuccess, isTrue);
      expect(
        TranscriptCacheService.instance.getSync(
          messageId: 'msg-view-once',
          mediaUrl: ephMsg.fileUrl,
        ),
        isNull,
      );
    });
  });

  group('LiveSttService on-device streaming', () {
    test('streams PCM16 chunks through local OnDeviceSttEngine without opening WebSocket',
        () async {
      final storage = _FakeStorage();
      final engine = _FakeEngine()
        ..pushEvents = const <OnDeviceSttLiveEvent>[
          OnDeviceSttLiveEvent(
            type: OnDeviceSttLiveEventType.commit,
            text: 'Привет,',
          ),
          OnDeviceSttLiveEvent(
            type: OnDeviceSttLiveEventType.partial,
            text: 'как дела',
          ),
        ]
        ..finishEvents = const <OnDeviceSttLiveEvent>[
          OnDeviceSttLiveEvent(
            type: OnDeviceSttLiveEventType.commit,
            text: 'как дела?',
          ),
        ];
      final manager = OnDeviceSttModelManager.forTest(storage: storage);
      await manager.downloadPack('en-ru-uk');

      var wsCalls = 0;
      final live = LiveSttService(
        channelFactory: (uri) {
          wsCalls++;
          throw StateError('WebSocket must not be opened in on-device mode');
        },
        tokenProvider: () async => 'tok',
        onDeviceEngine: engine,
        modelManager: manager,
        isOnDeviceModeProvider: () => true,
        allowServerFallbackProvider: () => false,
        uiLocaleProvider: () => 'ru',
      );

      final started = await live.start();
      expect(started, isTrue);
      expect(live.isUsingOnDevice, isTrue);
      expect(wsCalls, 0);

      // Push one full 5120-byte frame (~160 ms @ 16 kHz mono s16le).
      live.addPcmChunk(Uint8List(5120));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(live.finalText, 'Привет,');
      expect(live.partialText, 'как дела');
      expect(live.combinedText, 'Привет, как дела');

      final finalCombined = await live.finish();
      expect(finalCombined, 'Привет, как дела?');
      expect(engine.liveStarts, 1);
      expect(engine.livePushes, 1);
      expect(engine.liveFinishes, 1);
      expect(wsCalls, 0);
      live.dispose();
    });

    test('strict privacy refuses WebSocket when no local pack is downloaded',
        () async {
      final storage = _FakeStorage();
      final engine = _FakeEngine();
      final manager = OnDeviceSttModelManager.forTest(storage: storage);
      await manager.init();

      var wsCalls = 0;
      final live = LiveSttService(
        channelFactory: (uri) {
          wsCalls++;
          throw StateError('WebSocket must not be opened in strict mode');
        },
        tokenProvider: () async => 'tok',
        onDeviceEngine: engine,
        modelManager: manager,
        isOnDeviceModeProvider: () => true,
        allowServerFallbackProvider: () => false,
        uiLocaleProvider: () => 'ru',
      );

      final started = await live.start();
      expect(started, isFalse);
      expect(wsCalls, 0);
      live.dispose();
    });
  });

  group('VoiceAudioSettingsScreen on-device STT UI', () {
    testWidgets(
      'toggles on-device mode and opens searchable language packs sheet without overflow at 320px @ 1.3x',
      (tester) async {
        final storage = _FakeStorage();
        final engine = _FakeEngine();
        final manager = OnDeviceSttModelManager.forTest(storage: storage);
        await manager.init();

        tester.view.physicalSize = const Size(320, 740);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          _wrapScreen(
            VoiceAudioSettingsScreen(
              deviceLoaderOverride: () async => const <InputDevice>[],
              modelManagerOverride: manager,
              sttEngineOverride: engine,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final onDeviceRow =
            find.byKey(const ValueKey('voice_audio_stt_mode_on_device'));
        await tester.scrollUntilVisible(
          onDeviceRow,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.ensureVisible(onDeviceRow);
        await tester.pumpAndSettle();
        expect(onDeviceRow, findsOneWidget);

        await tester.tap(onDeviceRow);
        await tester.pumpAndSettle();
        expect(SettingsService().isOnDeviceSttEnabled, isTrue);

        final managePacksRow =
            find.byKey(const ValueKey('voice_audio_stt_manage_packs'));
        await tester.scrollUntilVisible(
          managePacksRow,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.ensureVisible(managePacksRow);
        await tester.pumpAndSettle();
        expect(managePacksRow, findsOneWidget);

        final fallbackRow =
            find.byKey(const ValueKey('voice_audio_stt_fallback_tile'));
        await tester.scrollUntilVisible(
          fallbackRow,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(fallbackRow, findsOneWidget);

        // Open searchable language packs modal sheet and filter by 'de'.
        await tester.scrollUntilVisible(
          managePacksRow,
          -120,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.ensureVisible(managePacksRow);
        await tester.pumpAndSettle();
        await tester.tap(managePacksRow);
        await tester.pumpAndSettle();

        final searchField = find.byKey(const ValueKey('stt_packs_search_field'));
        expect(searchField, findsOneWidget);
        await tester.enterText(searchField, 'de');
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('stt_pack_row_fr-de')), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
