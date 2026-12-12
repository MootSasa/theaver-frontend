import 'dart:async';
import 'dart:convert';
import 'dart:typed_data' show BytesBuilder;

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
/// incremental transcription text.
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
            (() => PlatformDispatcher.instance.locale.languageCode);

  static const int _frameBytes = 5120; // ~160ms @ 16kHz mono s16le
  static const int _maxPreConnectBufferBytes = 64000; // ~2s of audio
  static const Duration _connectTimeout = Duration(seconds: 4);
  static const Duration _keepaliveInterval = Duration(seconds: 15);

  final LiveSttChannelFactory _channelFactory;
  final LiveSttTokenProvider _tokenProvider;
  final String Function() _wsBaseUrlProvider;
  final OnDeviceSttEngine? _onDeviceEngineOverride;
  final OnDeviceSttModelManager? _modelManagerOverride;
  final bool Function() _isOnDeviceModeProvider;
  final bool Function() _allowServerFallbackProvider;
  final String Function() _uiLocaleProvider;

  OnDeviceSttEngine get _onDeviceEngine =>
      _onDeviceEngineOverride ?? OnDeviceSttEngine.instance;
  OnDeviceSttModelManager get _modelManager =>
      _modelManagerOverride ?? OnDeviceSttModelManager.instance;

  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _sub;
  Timer? _keepaliveTimer;
  Completer<String>? _eofCompleter;

  bool _usingOnDevice = false;
  Future<void> _onDevicePushChain = Future<void>.value();

  int _sessionGen = 0;
  bool _disposed = false;
  bool _isConnecting = false;
  bool _isConnected = false;
  String _finalText = '';
  String _partialText = '';
  String _language = 'auto';
  final BytesBuilder _pcmBuffer = BytesBuilder(copy: false);

  bool get isConnecting => _isConnecting;
  bool get isConnected => _isConnected;
  bool get isActive => _isConnecting || _isConnected;
  bool get isUsingOnDevice => _usingOnDevice;
  String get finalText => _finalText;
  String get partialText => _partialText;
  String get language => _language;

  String get combinedText {
    final f = _finalText.trim();
    final p = _partialText.trim();
    if (f.isNotEmpty && p.isNotEmpty) return '$f $p';
    return f.isNotEmpty ? f : p;
  }

  bool get hasTranscript => combinedText.isNotEmpty;

  /// Defaults to `'auto'` so the unified multilingual Whisper server automatically
  /// detects all 99 languages (including code-switching within a single recording).
  static String resolveDefaultLanguage() => 'auto';

  static Uri buildLiveSttUri({
    required String wsBaseUrl,
    required String token,
    required String lang,
  }) {
    final trimmed = wsBaseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final full = trimmed.endsWith('/stt/live') ? trimmed : '$trimmed/stt/live';
    final parsed = Uri.parse(full);
    final qp = Map<String, String>.from(parsed.queryParameters);
    qp['lang'] = lang;
    qp['token'] = token;
    return parsed.replace(queryParameters: qp);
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
          final nextFinal = _appendCommittedSegment(_finalText, ev.text);
          if (nextFinal != _finalText || _partialText.isNotEmpty) {
            _finalText = nextFinal;
            _partialText = '';
            changed = true;
          }
          break;
        case OnDeviceSttLiveEventType.partial:
          final nextPartial = ev.text.trim();
          if (nextPartial != _partialText) {
            _partialText = nextPartial;
            changed = true;
          }
          break;
        case OnDeviceSttLiveEventType.replace:
          final nextFinal = ev.text.trim();
          if (nextFinal != _finalText || _partialText.isNotEmpty) {
            _finalText = nextFinal;
            _partialText = '';
            changed = true;
          }
          break;
        case OnDeviceSttLiveEventType.language:
          final nextLang = normalizeSttLangCode(ev.text);
          if (nextLang.isNotEmpty && nextLang != _language) {
            _language = nextLang;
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

      final uiLocale = normalizeSttLangCode(_uiLocaleProvider());
      final cleanReq = (requestedLang != null &&
              requestedLang.trim().isNotEmpty &&
              requestedLang.trim().toLowerCase() != 'auto')
          ? normalizeSttLangCode(requestedLang)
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

      String? startLang;
      if (cleanReq.isNotEmpty && pack.supportsLanguage(cleanReq)) {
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
        languages: pack.languages,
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

  /// Opens a fresh live transcription session. Fails silently if offline or unconfigured.
  Future<bool> start({String? lang}) async {
    if (_disposed) return false;
    final gen = ++_sessionGen;
    await _closeActiveTransport();

    _finalText = '';
    _partialText = '';
    _pcmBuffer.clear();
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
      if (!_allowServerFallbackProvider()) {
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
        }
        return;
      }
      if (type == 'transcript') {
        final nextFinal = decoded['final']?.toString() ?? '';
        final nextPartial = decoded['partial']?.toString() ?? '';
        final isFinal = decoded['is_final'] == true;
        final changed = nextFinal != _finalText || nextPartial != _partialText;
        _finalText = nextFinal;
        _partialText = nextPartial;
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
    _pcmBuffer.clear();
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
    super.dispose();
  }
}
