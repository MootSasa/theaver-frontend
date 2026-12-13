import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data' show ByteData, BytesBuilder, Endian;

import 'package:flutter/foundation.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../config/app_config.dart';
import 'auth_service.dart';
import 'on_device_stt_engine.dart';
import 'on_device_stt_model_manager.dart';
import 'on_device_stt_models.dart';
import 'settings_service.dart';

typedef LiveSttChannelFactory = WebSocketChannel Function(Uri uri);
typedef LiveSttTokenProvider = Future<String?> Function();

/// Streams raw 16kHz 16-bit signed little-endian mono PCM audio chunks either to
/// the local on-device `tinyasr` live session (when On-Device STT is enabled in
/// settings) or to `GET /api/ws/stt/live` on the server, exposing live
/// incremental transcription text and word-level timestamps.
class LiveSttService with ChangeNotifier {
  LiveSttService({
    LiveSttChannelFactory? channelFactory,
    LiveSttTokenProvider? tokenProvider,
    String Function()? wsBaseUrlProvider,
    OnDeviceSttEngine? onDeviceEngine,
    OnDeviceSttModelManager? modelManager,
    bool Function()? isOnDeviceModeProvider,
    bool Function()? allowServerFallbackProvider,
    String Function()? uiLocaleProvider,
    List<String> Function()? preferredLangsProvider,
  })  : _channelFactory = channelFactory ?? WebSocketChannel.connect,
        _tokenProvider = tokenProvider ?? AuthService.getToken,
        _wsBaseUrlProvider = wsBaseUrlProvider ?? (() => AppConfig.wsUrl),
        _onDeviceEngineOverride = onDeviceEngine,
        _modelManagerOverride = modelManager,
        _isOnDeviceModeProvider =
            isOnDeviceModeProvider ?? (() => SettingsService().isOnDeviceSttEnabled),
        _allowServerFallbackProvider = allowServerFallbackProvider ??
            (() => SettingsService().sttOnDeviceServerFallback),
        _uiLocaleProvider = uiLocaleProvider ??
            (() => PlatformDispatcher.instance.locale.languageCode),
        _preferredLangsProvider = preferredLangsProvider;

  static const int _frameBytes = 5120; // ~160ms @ 16kHz mono s16le
  static const int _maxPreConnectBufferBytes = 64000; // ~2s of audio
  static const int _maxReplayBufferBytes = 32000 * 120; // ~120s of 16kHz PCM16
  static const int _onDeviceLidMinVoicedBytes = 32000 * 2; // ~2.0s voiced audio
  static const double _onDeviceLidSwitchConfidence = 0.75;
  static const Duration _connectTimeout = Duration(seconds: 4);
  static const Duration _keepaliveInterval = Duration(seconds: 12);

  final LiveSttChannelFactory _channelFactory;
  final LiveSttTokenProvider _tokenProvider;
  final String Function() _wsBaseUrlProvider;
  final OnDeviceSttEngine? _onDeviceEngineOverride;
  final OnDeviceSttModelManager? _modelManagerOverride;
  final bool Function() _isOnDeviceModeProvider;
  final bool Function()? _allowServerFallbackProvider;
  final String Function() _uiLocaleProvider;
  final List<String> Function()? _preferredLangsProvider;

  OnDeviceSttEngine get _onDeviceEngine =>
      _onDeviceEngineOverride ?? OnDeviceSttEngine.instance;
  OnDeviceSttModelManager get _modelManager =>
      _modelManagerOverride ?? OnDeviceSttModelManager.instance;

  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _sub;
  Timer? _keepaliveTimer;
  Completer<String>? _eofCompleter;

  bool _usingOnDevice = false;
  String? _activeOnDevicePackId;
  bool _explicitLanguageLocked = false;
  bool _onDeviceLidChecked = false;
  bool _onDeviceLidInFlight = false;
  Future<void> _onDevicePushChain = Future<void>.value();

  int _sessionGen = 0;
  bool _disposed = false;
  bool _isConnecting = false;
  bool _isConnected = false;
  String _finalText = '';
  String _partialText = '';
  String _language = 'auto';
  final List<SttTimedWord> _committedWords = <SttTimedWord>[];
  final List<SttTimedWord> _partialWords = <SttTimedWord>[];
  final BytesBuilder _pcmBuffer = BytesBuilder(copy: false);
  final BytesBuilder _sessionPcm16 = BytesBuilder(copy: false);
  final BytesBuilder _voicedLidPcm16 = BytesBuilder(copy: false);

  bool get isConnecting => _isConnecting;
  bool get isConnected => _isConnected;
  bool get isActive => _isConnecting || _isConnected;
  bool get isUsingOnDevice => _usingOnDevice;
  String? get activeOnDevicePackId => _activeOnDevicePackId;
  String get finalText => _finalText;
  String get partialText => _partialText;
  String get language => _language;
  String get detectedLanguage => normalizeSttLangCode(_language);
  List<SttTimedWord> get timedWords =>
      List<SttTimedWord>.unmodifiable(<SttTimedWord>[
        ..._committedWords,
        ..._partialWords,
      ]);

  String get combinedText {
    final f = _finalText.trim();
    final p = _partialText.trim();
    if (f.isNotEmpty && p.isNotEmpty) {
      return f.endsWith('\n') ? '$f$p' : '$f $p';
    }
    return f.isNotEmpty ? f : p;
  }

  bool get hasTranscript => combinedText.isNotEmpty;

  /// Returns the live transcript sliced cleanly to `[startSec, endSec]` using
  /// native `tinyasr` word timestamps (with proportional word fallback when
  /// timestamps are absent).
  String transcriptForTrimRange({
    double? startSec,
    double? endSec,
    double? totalDurationSec,
  }) {
    final full = combinedText;
    if (full.isEmpty) return '';
    final isFullRange = (startSec == null || startSec <= 0.02) &&
        (endSec == null ||
            (totalDurationSec != null && endSec >= totalDurationSec - 0.02));
    if (isFullRange) return full;

    final words = timedWords;
    if (words.isNotEmpty) {
      return joinSttTimedWords(
        words,
        trimStartSec: startSec,
        trimEndSec: endSec,
      );
    }

    // Fallback when word timestamps are unavailable (e.g. unit tests / legacy server).
    if (totalDurationSec == null || totalDurationSec <= 0) return full;
    final tokens = full.split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();
    if (tokens.isEmpty) return full;
    final double sFrac = ((startSec ?? 0.0) / totalDurationSec).clamp(0.0, 1.0);
    final double eFrac =
        ((endSec ?? totalDurationSec) / totalDurationSec).clamp(sFrac, 1.0);
    final int startIdx = (sFrac * tokens.length).floor().clamp(0, tokens.length);
    final int endIdx = (eFrac * tokens.length).ceil().clamp(startIdx, tokens.length);
    return tokens.sublist(startIdx, endIdx).join(' ').trim();
  }

  /// Replaces the displayed transcript/language/words directly (e.g. after
  /// offline re-transcription in paused preview mode).
  void replaceTranscriptOverride({
    required String text,
    String? language,
    List<SttTimedWord>? words,
  }) {
    if (_disposed) return;
    _finalText = text.trim();
    _partialText = '';
    if (language != null && language.trim().isNotEmpty) {
      _language = normalizeSttLangCode(language);
    }
    _committedWords
      ..clear()
      ..addAll(words ?? const <SttTimedWord>[]);
    _partialWords.clear();
    _safeNotify();
  }

  /// Defaults to `'auto'` so tinyasr + tinylid automatically detects all 55+ languages.
  static String resolveDefaultLanguage() => 'auto';

  List<String> _resolvePreferredLangs() {
    if (_preferredLangsProvider != null) {
      return _preferredLangsProvider!()
          .map(normalizeSttLangCode)
          .where((c) => c.isNotEmpty)
          .toSet()
          .toList(growable: false);
    }
    final out = <String>[];
    void add(String raw) {
      final norm = normalizeSttLangCode(raw);
      if (norm.isNotEmpty && !out.contains(norm)) out.add(norm);
    }

    final uiLocale = _uiLocaleProvider();
    add(uiLocale);
    for (final lang in SettingsService().effectiveDoNotTranslateLanguages(uiLocale)) {
      add(lang);
    }
    return out;
  }

  static Uri buildLiveSttUri({
    required String wsBaseUrl,
    required String token,
    required String lang,
    List<String> preferredLangs = const <String>[],
  }) {
    final trimmed = wsBaseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final full = trimmed.endsWith('/stt/live') ? trimmed : '$trimmed/stt/live';
    final parsed = Uri.parse(full);
    final qp = Map<String, String>.from(parsed.queryParameters);
    qp['lang'] = lang;
    if (preferredLangs.isNotEmpty) {
      qp['preferred_langs'] = preferredLangs.join(',');
    }
    qp['token'] = token;
    return parsed.replace(queryParameters: qp);
  }

  static double _computePcm16Rms(Uint8List bytes) {
    final samples = bytes.length ~/ 2;
    if (samples <= 0) return 0.0;
    final bd = ByteData.sublistView(bytes);
    double sumSq = 0.0;
    for (int i = 0; i < samples; i++) {
      final s = bd.getInt16(i * 2, Endian.little) / 32768.0;
      sumSq += s * s;
    }
    return math.sqrt(sumSq / samples);
  }

  void _safeNotify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  static String _appendCommittedSegment(String current, String addition) {
    final cleanAdd = addition.trim();
    if (cleanAdd.isEmpty) return current;
    final cleanCur = current.trimRight();
    if (cleanCur.isEmpty) return cleanAdd;
    final first = cleanAdd[0];
    final noSpaceBefore = first == ',' ||
        first == '.' ||
        first == '!' ||
        first == '?' ||
        first == ';' ||
        first == ':' ||
        cleanCur.endsWith('\n');
    return noSpaceBefore ? '$cleanCur$cleanAdd' : '$cleanCur $cleanAdd';
  }

  void _applyOnDeviceEvents(int gen, List<OnDeviceSttLiveEvent> events) {
    if (_disposed || gen != _sessionGen || events.isEmpty) return;
    bool changed = false;
    for (final ev in events) {
      switch (ev.type) {
        case OnDeviceSttLiveEventType.commit:
          if (ev.words.isNotEmpty) {
            _committedWords.addAll(ev.words);
            _partialWords.clear();
          }
          final nextFinal = _committedWords.isNotEmpty
              ? joinSttTimedWords(_committedWords)
              : _appendCommittedSegment(_finalText, ev.text);
          if (nextFinal != _finalText || _partialText.isNotEmpty) {
            _finalText = nextFinal;
            _partialText = '';
            changed = true;
          }
          break;
        case OnDeviceSttLiveEventType.partial:
          _partialWords
            ..clear()
            ..addAll(ev.words);
          final nextPartial = ev.words.isNotEmpty
              ? joinSttTimedWords(ev.words)
              : ev.text.trim();
          if (nextPartial != _partialText) {
            _partialText = nextPartial;
            changed = true;
          }
          break;
        case OnDeviceSttLiveEventType.replace:
          _committedWords
            ..clear()
            ..addAll(ev.words);
          _partialWords.clear();
          final nextFinal = ev.words.isNotEmpty
              ? joinSttTimedWords(_committedWords)
              : ev.text.trim();
          if (nextFinal != _finalText || _partialText.isNotEmpty) {
            _finalText = nextFinal;
            _partialText = '';
            changed = true;
          }
          break;
        case OnDeviceSttLiveEventType.language:
          final rawCode = ev.language.isNotEmpty ? ev.language : ev.text;
          final nextLang = normalizeSttLangCode(rawCode);
          if (nextLang.isNotEmpty && nextLang != _language) {
            _language = nextLang;
            changed = true;
          }
          break;
      }
    }
    if (changed) {
      _safeNotify();
    }
  }

  Future<bool> _tryStartOnDevice(int gen, {String? requestedLang}) async {
    final engine = _onDeviceEngine;
    if (!engine.isAvailable) return false;
    try {
      await _modelManager.init();
      if (_disposed || gen != _sessionGen) return false;

      final catalog = _modelManager.catalog;
      final installed = _modelManager.installedPackIds;
      if (installed.isEmpty) return false;

      final prefs = _resolvePreferredLangs();
      final uiLocale = prefs.isNotEmpty
          ? prefs.first
          : normalizeSttLangCode(_uiLocaleProvider());
      final cleanReq = (requestedLang != null &&
              requestedLang.trim().isNotEmpty &&
              requestedLang.trim().toLowerCase() != 'auto')
          ? resolveSisterLanguageFallback(
              requestedLang,
              preferredLangs: prefs,
            )
          : '';

      final pack = (cleanReq.isNotEmpty
              ? catalog.findInstalledPackForLanguage(cleanReq, installed)
              : null) ??
          catalog.resolveLivePack(
            uiLocaleCode: uiLocale,
            installedPackIds: installed,
          );
      if (pack == null) return false;

      final vadPath = await _modelManager.pathForCore('silero_vad');
      final asrPath = await _modelManager.pathForPack(pack.id);
      final paraPath = await _modelManager.pathForCore('tinypar');
      if (_disposed || gen != _sessionGen) return false;
      if (vadPath == null || asrPath == null) return false;

      final bool explicit = cleanReq.isNotEmpty && pack.supportsLanguage(cleanReq);
      final List<String> allowedLangs =
          explicit ? <String>[cleanReq] : pack.languages;
      String? startLang;
      if (explicit) {
        startLang = cleanReq;
      } else if (uiLocale.isNotEmpty && pack.supportsLanguage(uiLocale)) {
        startLang = uiLocale;
      } else if (pack.languages.isNotEmpty) {
        startLang = pack.languages.first;
      }

      final started = await engine.startLiveSession(
        packId: pack.id,
        asrModelPath: asrPath,
        vadModelPath: vadPath,
        paraModelPath: paraPath,
        languages: allowedLangs,
        startLang: startLang,
        beam: 1,
        lowCpu: false,
      );
      if (_disposed || gen != _sessionGen) {
        if (started) {
          unawaited(engine.cancelLiveSession());
        }
        return false;
      }
      if (!started) return false;

      _usingOnDevice = true;
      _activeOnDevicePackId = pack.id;
      _explicitLanguageLocked = explicit;
      _onDeviceLidChecked = false;
      _onDeviceLidInFlight = false;
      _onDevicePushChain = Future<void>.value();
      _language = startLang ?? pack.id;
      _isConnected = true;
      _isConnecting = false;
      _flushBufferedPcm(gen);
      _safeNotify();
      return true;
    } catch (e) {
      debugPrint('[LiveSttService] on-device live start failed: $e');
      return false;
    }
  }

  /// Switches the active live session to [langCode] (e.g. `'de'`, `'en'`, `'ru'`, `'auto'`)
  /// and replays buffered PCM so the transcript updates seamlessly in place.
  ///
  /// Returns `false` in on-device mode if the language pack for [langCode] is not installed.
  Future<bool> switchLanguage(String langCode) async {
    if (_disposed || !_isConnected) return false;
    final gen = _sessionGen;
    final prefs = _resolvePreferredLangs();
    final rawClean = langCode.trim().toLowerCase();
    final bool isAuto = rawClean.isEmpty || rawClean == 'auto';
    final String resolvedLang = isAuto
        ? 'auto'
        : resolveSisterLanguageFallback(rawClean, preferredLangs: prefs);

    if (!_usingOnDevice) {
      final ch = _channel;
      if (ch == null) return false;
      try {
        _language = isAuto ? 'auto' : resolvedLang;
        ch.sink.add(jsonEncode(<String, String>{
          'type': 'set_lang',
          'lang': isAuto ? 'auto' : resolvedLang,
        }));
        _safeNotify();
        return true;
      } catch (e) {
        debugPrint('[LiveSttService] WS set_lang failed: $e');
        return false;
      }
    }

    // On-device mode: locate installed pack, restart live session, and replay PCM.
    await _modelManager.init();
    if (_disposed || gen != _sessionGen) return false;

    final catalog = _modelManager.catalog;
    final installed = _modelManager.installedPackIds;
    final OnDeviceSttAsset? pack = isAuto
        ? catalog.resolveLivePack(
            uiLocaleCode: _uiLocaleProvider(),
            installedPackIds: installed,
          )
        : catalog.findInstalledPackForLanguage(resolvedLang, installed);
    if (pack == null) {
      return false;
    }

    final vadPath = await _modelManager.pathForCore('silero_vad');
    final asrPath = await _modelManager.pathForPack(pack.id);
    final paraPath = await _modelManager.pathForCore('tinypar');
    if (_disposed || gen != _sessionGen || vadPath == null || asrPath == null) {
      return false;
    }

    final replayBytes = Uint8List.fromList(_sessionPcm16.toBytes());
    final allowedLangs = isAuto ? pack.languages : <String>[resolvedLang];
    final startLang = isAuto
        ? (pack.languages.isNotEmpty ? pack.languages.first : '')
        : resolvedLang;

    final Completer<bool> done = Completer<bool>();
    _onDevicePushChain = _onDevicePushChain.then((_) async {
      if (_disposed || gen != _sessionGen || !_usingOnDevice) {
        if (!done.isCompleted) done.complete(false);
        return;
      }
      try {
        await _onDeviceEngine.cancelLiveSession();
        final ok = await _onDeviceEngine.startLiveSession(
          packId: pack.id,
          asrModelPath: asrPath,
          vadModelPath: vadPath,
          paraModelPath: paraPath,
          languages: allowedLangs,
          startLang: startLang,
          beam: 1,
          lowCpu: false,
        );
        if (!ok || _disposed || gen != _sessionGen) {
          if (!done.isCompleted) done.complete(false);
          return;
        }
        _activeOnDevicePackId = pack.id;
        _explicitLanguageLocked = !isAuto;
        _onDeviceLidChecked = !isAuto;
        _language = startLang.isNotEmpty ? startLang : pack.id;
        _finalText = '';
        _partialText = '';
        _committedWords.clear();
        _partialWords.clear();

        // Replay accumulated PCM16 in 160 ms chunks.
        for (int off = 0; off < replayBytes.length; off += _frameBytes) {
          if (_disposed || gen != _sessionGen) break;
          final end = math.min(off + _frameBytes, replayBytes.length);
          final evenEnd = off + ((end - off) - ((end - off) % 2));
          if (evenEnd <= off) break;
          final chunk = Uint8List.fromList(
            Uint8List.sublistView(replayBytes, off, evenEnd),
          );
          final evs = await _onDeviceEngine.pushLivePcm16(chunk);
          _applyOnDeviceEvents(gen, evs);
        }
        _safeNotify();
        if (!done.isCompleted) done.complete(true);
      } catch (e) {
        debugPrint('[LiveSttService] on-device switchLanguage failed: $e');
        if (!done.isCompleted) done.complete(false);
      }
    });
    return done.future;
  }

  Future<void> _maybeRunOnDevice2sLidCheck(int gen) async {
    if (_disposed ||
        gen != _sessionGen ||
        !_usingOnDevice ||
        _explicitLanguageLocked ||
        _onDeviceLidChecked ||
        _onDeviceLidInFlight) {
      return;
    }
    if (_voicedLidPcm16.length < _onDeviceLidMinVoicedBytes) return;
    if (_modelManager.installedPackIds.length < 2) {
      _onDeviceLidChecked = true;
      return;
    }
    _onDeviceLidInFlight = true;
    _onDeviceLidChecked = true;
    try {
      final lidPath = await _modelManager.pathForCore('tinylid');
      if (_disposed || gen != _sessionGen || lidPath == null) return;
      final voicedCopy = Uint8List.fromList(_voicedLidPcm16.toBytes());
      final lidRes = await _onDeviceEngine.detectLanguageFromPcm16(
        pcm16Bytes: voicedCopy,
        lidModelPath: lidPath,
        exact: false,
      );
      if (_disposed || gen != _sessionGen || !_usingOnDevice || !lidRes.ok) {
        return;
      }
      if (lidRes.probability < _onDeviceLidSwitchConfidence) return;
      final prefs = _resolvePreferredLangs();
      final detected = resolveSisterLanguageFallback(
        lidRes.language,
        preferredLangs: prefs,
      );
      if (detected.isEmpty) return;
      final targetPack = _modelManager.catalog.findInstalledPackForLanguage(
        detected,
        _modelManager.installedPackIds,
      );
      if (targetPack != null && targetPack.id != _activeOnDevicePackId) {
        debugPrint(
          '[LiveSttService] On-device 2s LID auto-switch '
          '$_activeOnDevicePackId -> ${targetPack.id} ($detected, '
          'p=${lidRes.probability.toStringAsFixed(2)})',
        );
        await switchLanguage(detected);
        // Keep auto-mode unlocked unless user explicitly picked a language.
        _explicitLanguageLocked = false;
      }
    } catch (e) {
      debugPrint('[LiveSttService] 2s on-device LID check skipped: $e');
    } finally {
      _onDeviceLidInFlight = false;
    }
  }

  /// Opens a fresh live transcription session. Fails silently if offline or unconfigured.
  Future<bool> start({String? lang}) async {
    if (_disposed) return false;
    final gen = ++_sessionGen;
    await _closeActiveTransport();

    _finalText = '';
    _partialText = '';
    _committedWords.clear();
    _partialWords.clear();
    _pcmBuffer.clear();
    _sessionPcm16.clear();
    _voicedLidPcm16.clear();
    _activeOnDevicePackId = null;
    _explicitLanguageLocked = false;
    _onDeviceLidChecked = false;
    _onDeviceLidInFlight = false;
    _language = (lang != null && lang.trim().isNotEmpty)
        ? lang.trim().toLowerCase()
        : resolveDefaultLanguage();
    _isConnecting = true;
    _isConnected = false;
    _safeNotify();

    // Respect On-Device (private) STT mode first.
    if (_isOnDeviceModeProvider()) {
      final startedLocal = await _tryStartOnDevice(gen, requestedLang: lang);
      if (startedLocal) return true;
      if (_disposed || gen != _sessionGen) return false;
      final allowFallback = _allowServerFallbackProvider?.call() ?? false;
      if (!allowFallback) {
        // Strict local privacy: never connect to server live WS when no pack is installed.
        _isConnecting = false;
        _isConnected = false;
        _pcmBuffer.clear();
        _safeNotify();
        return false;
      }
    }

    try {
      final token = await _tokenProvider();
      if (_disposed || gen != _sessionGen) return false;
      if (token == null || token.isEmpty) {
        _isConnecting = false;
        _safeNotify();
        return false;
      }

      final uri = buildLiveSttUri(
        wsBaseUrl: _wsBaseUrlProvider(),
        token: token,
        lang: _language,
        preferredLangs: _resolvePreferredLangs(),
      );
      final channel = _channelFactory(uri);
      _channel = channel;

      await channel.ready.timeout(_connectTimeout);
      if (_disposed || gen != _sessionGen) {
        try {
          await channel.sink.close(1000);
        } catch (_) {}
        return false;
      }

      _sub = channel.stream.listen(
        (dynamic raw) => _handleServerMessage(gen, raw),
        onError: (Object err) {
          debugPrint('[LiveSttService] stream error: $err');
          _handleDisconnect(gen);
        },
        onDone: () => _handleDisconnect(gen),
        cancelOnError: true,
      );

      _usingOnDevice = false;
      _isConnected = true;
      _isConnecting = false;
      _startKeepalive(gen);
      _flushBufferedPcm(gen);
      _safeNotify();
      return true;
    } catch (e) {
      debugPrint('[LiveSttService] connect skipped/failed: $e');
      if (gen == _sessionGen) {
        _isConnecting = false;
        _isConnected = false;
        _pcmBuffer.clear();
        await _closeActiveTransport();
        _safeNotify();
      }
      return false;
    }
  }

  void _startKeepalive(int gen) {
    _keepaliveTimer?.cancel();
    _keepaliveTimer = Timer.periodic(_keepaliveInterval, (_) {
      if (_disposed || gen != _sessionGen || !_isConnected || _usingOnDevice) {
        return;
      }
      try {
        _channel?.sink.add(jsonEncode(const {'type': 'ping'}));
      } catch (_) {}
    });
  }

  /// Appends a raw 16kHz 16-bit mono PCM chunk and sends framed packets to
  /// either the on-device live session or the server WebSocket.
  void addPcmChunk(Uint8List pcmBytes) {
    if (_disposed || pcmBytes.isEmpty) return;
    if (!_isConnecting && !_isConnected) return;

    // Retain bounded PCM16 history for mid-session language switch & 2s auto-switch replay.
    if (_sessionPcm16.length + pcmBytes.length <= _maxReplayBufferBytes) {
      _sessionPcm16.add(pcmBytes);
    }

    if (_usingOnDevice &&
        !_explicitLanguageLocked &&
        !_onDeviceLidChecked &&
        _voicedLidPcm16.length < _onDeviceLidMinVoicedBytes) {
      if (_computePcm16Rms(pcmBytes) >= 0.008) {
        final remain = _onDeviceLidMinVoicedBytes - _voicedLidPcm16.length;
        final take = pcmBytes.length <= remain ? pcmBytes.length : remain;
        _voicedLidPcm16.add(
          take == pcmBytes.length
              ? pcmBytes
              : Uint8List.sublistView(pcmBytes, 0, take),
        );
        if (_voicedLidPcm16.length >= _onDeviceLidMinVoicedBytes) {
          unawaited(_maybeRunOnDevice2sLidCheck(_sessionGen));
        }
      }
    }

    if (_isConnecting) {
      final remaining = _maxPreConnectBufferBytes - _pcmBuffer.length;
      if (remaining > 0) {
        final take = pcmBytes.length <= remaining ? pcmBytes.length : remaining;
        _pcmBuffer.add(
          take == pcmBytes.length
              ? pcmBytes
              : Uint8List.sublistView(pcmBytes, 0, take),
        );
      }
      return;
    }

    _pcmBuffer.add(pcmBytes);
    _flushBufferedPcm(_sessionGen);
  }

  void _enqueueOnDeviceFrame(int gen, Uint8List frameCopy) {
    _onDevicePushChain = _onDevicePushChain.then((_) async {
      if (_disposed || gen != _sessionGen || !_usingOnDevice) return;
      try {
        final events = await _onDeviceEngine.pushLivePcm16(frameCopy);
        _applyOnDeviceEvents(gen, events);
      } catch (e) {
        debugPrint('[LiveSttService] on-device push error: $e');
      }
    });
  }

  void _flushBufferedPcm(int gen, {bool flushRemainder = false}) {
    if (_disposed || gen != _sessionGen || !_isConnected) {
      return;
    }
    if (!_usingOnDevice && _channel == null) {
      return;
    }
    if (_pcmBuffer.isEmpty) return;

    final all = _pcmBuffer.takeBytes();
    int offset = 0;
    while (all.length - offset >= _frameBytes) {
      if (_usingOnDevice) {
        final frame = Uint8List.fromList(
          Uint8List.sublistView(all, offset, offset + _frameBytes),
        );
        _enqueueOnDeviceFrame(gen, frame);
      } else {
        final frame = Uint8List.sublistView(all, offset, offset + _frameBytes);
        try {
          _channel!.sink.add(frame);
        } catch (_) {
          return;
        }
      }
      offset += _frameBytes;
    }

    final remainingLen = all.length - offset;
    if (remainingLen > 0) {
      if (flushRemainder) {
        final evenLen = remainingLen - (remainingLen % 2);
        if (evenLen > 0) {
          if (_usingOnDevice) {
            final frame = Uint8List.fromList(
              Uint8List.sublistView(all, offset, offset + evenLen),
            );
            _enqueueOnDeviceFrame(gen, frame);
          } else {
            try {
              _channel!.sink
                  .add(Uint8List.sublistView(all, offset, offset + evenLen));
            } catch (_) {}
          }
        }
      } else {
        _pcmBuffer.add(Uint8List.sublistView(all, offset));
      }
    }
  }

  void _handleServerMessage(int gen, dynamic raw) {
    if (_disposed || gen != _sessionGen || _usingOnDevice) return;
    if (raw is! String) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return;
      final type = decoded['type']?.toString() ?? '';
      if (type == 'ready') {
        final srvLang = decoded['lang']?.toString();
        if (srvLang != null && srvLang.isNotEmpty) {
          _language = srvLang;
          _safeNotify();
        }
        return;
      }
      if (type == 'transcript') {
        final nextFinal = decoded['final']?.toString() ?? '';
        final nextPartial = decoded['partial']?.toString() ?? '';
        final isFinal = decoded['is_final'] == true;
        final srvLang = normalizeSttLangCode(decoded['lang']?.toString() ?? '');
        final wordsList = SttTimedWord.listFromJson(decoded['words']);
        final bool langChanged = srvLang.isNotEmpty && srvLang != _language;
        final changed = nextFinal != _finalText ||
            nextPartial != _partialText ||
            langChanged ||
            wordsList.isNotEmpty;
        _finalText = nextFinal;
        _partialText = nextPartial;
        if (srvLang.isNotEmpty) {
          _language = srvLang;
        }
        if (wordsList.isNotEmpty) {
          _committedWords
            ..clear()
            ..addAll(wordsList);
          _partialWords.clear();
        } else if (nextFinal.isEmpty && nextPartial.isEmpty) {
          _committedWords.clear();
          _partialWords.clear();
        }
        if (changed) {
          _safeNotify();
        }
        if (isFinal) {
          final completer = _eofCompleter;
          _eofCompleter = null;
          if (completer != null && !completer.isCompleted) {
            completer.complete(combinedText);
          }
        }
      }
    } catch (_) {}
  }

  void _handleDisconnect(int gen) {
    if (gen != _sessionGen) return;
    _keepaliveTimer?.cancel();
    _keepaliveTimer = null;
    _isConnected = false;
    _isConnecting = false;
    _pcmBuffer.clear();
    final completer = _eofCompleter;
    _eofCompleter = null;
    if (completer != null && !completer.isCompleted) {
      completer.complete(combinedText);
    }
    _safeNotify();
  }

  /// Flushes tail audio, closes transport, and preserves final transcript text.
  Future<String> finish({
    Duration timeout = const Duration(milliseconds: 2500),
  }) async {
    final gen = _sessionGen;
    if (_isConnected && _usingOnDevice) {
      _flushBufferedPcm(gen, flushRemainder: true);
      try {
        await _onDevicePushChain.timeout(timeout);
      } catch (_) {}
      try {
        final tailEvents =
            await _onDeviceEngine.finishLiveSession().timeout(timeout);
        _applyOnDeviceEvents(gen, tailEvents);
      } catch (e) {
        debugPrint('[LiveSttService] on-device finish error: $e');
      }
      if (gen == _sessionGen) {
        _sessionGen++;
        _usingOnDevice = false;
        _activeOnDevicePackId = null;
        _isConnecting = false;
        _isConnected = false;
        _pcmBuffer.clear();
        _safeNotify();
      }
      return combinedText;
    }

    if (_isConnected && _channel != null) {
      _flushBufferedPcm(gen, flushRemainder: true);
      final completer = Completer<String>();
      _eofCompleter = completer;
      try {
        _channel!.sink.add(jsonEncode(const {'type': 'eof'}));
        await completer.future.timeout(timeout);
      } catch (_) {}
    }

    if (gen == _sessionGen) {
      _sessionGen++;
      _isConnecting = false;
      _isConnected = false;
      _pcmBuffer.clear();
      await _closeActiveTransport();
      _safeNotify();
    }
    return combinedText;
  }

  /// Cancels active session and clears all transcript state.
  Future<void> cancel() async {
    _sessionGen++;
    _isConnecting = false;
    _isConnected = false;
    _finalText = '';
    _partialText = '';
    _committedWords.clear();
    _partialWords.clear();
    _pcmBuffer.clear();
    _sessionPcm16.clear();
    _voicedLidPcm16.clear();
    _activeOnDevicePackId = null;
    final completer = _eofCompleter;
    _eofCompleter = null;
    if (completer != null && !completer.isCompleted) {
      completer.complete('');
    }
    await _closeActiveTransport();
    _safeNotify();
  }

  Future<void> _closeActiveTransport() async {
    if (_usingOnDevice) {
      _usingOnDevice = false;
      _activeOnDevicePackId = null;
      try {
        await _onDeviceEngine.cancelLiveSession();
      } catch (_) {}
    }
    _keepaliveTimer?.cancel();
    _keepaliveTimer = null;
    final sub = _sub;
    _sub = null;
    if (sub != null) {
      try {
        await sub.cancel();
      } catch (_) {}
    }
    final ch = _channel;
    _channel = null;
    if (ch != null) {
      try {
        await ch.sink.close(1000);
      } catch (_) {}
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _sessionGen++;
    if (_usingOnDevice) {
      _usingOnDevice = false;
      _activeOnDevicePackId = null;
      unawaited(_onDeviceEngine.cancelLiveSession());
    }
    _keepaliveTimer?.cancel();
    _keepaliveTimer = null;
    _sub?.cancel();
    _sub = null;
    try {
      _channel?.sink.close(1000);
    } catch (_) {}
    _channel = null;
    _pcmBuffer.clear();
    _sessionPcm16.clear();
    _voicedLidPcm16.clear();
    super.dispose();
  }
}
