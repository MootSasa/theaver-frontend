import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../config/app_config.dart';
import 'auth_service.dart';

typedef LiveSttChannelFactory = WebSocketChannel Function(Uri uri);
typedef LiveSttTokenProvider = Future<String?> Function();

/// Streams raw 16kHz 16-bit signed little-endian mono PCM audio chunks to
/// `GET /api/ws/stt/live` and exposes live incremental transcription text.
class LiveSttService with ChangeNotifier {
  LiveSttService({
    LiveSttChannelFactory? channelFactory,
    LiveSttTokenProvider? tokenProvider,
    String Function()? wsBaseUrlProvider,
  })  : _channelFactory = channelFactory ?? WebSocketChannel.connect,
        _tokenProvider = tokenProvider ?? AuthService.getToken,
        _wsBaseUrlProvider = wsBaseUrlProvider ?? (() => AppConfig.wsUrl);

  static const int _frameBytes = 5120; // ~160ms @ 16kHz mono s16le
  static const int _maxPreConnectBufferBytes = 64000; // ~2s of audio
  static const Duration _connectTimeout = Duration(seconds: 4);
  static const Duration _keepaliveInterval = Duration(seconds: 15);

  final LiveSttChannelFactory _channelFactory;
  final LiveSttTokenProvider _tokenProvider;
  final String Function() _wsBaseUrlProvider;

  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _sub;
  Timer? _keepaliveTimer;
  Completer<String>? _eofCompleter;

  int _sessionGen = 0;
  bool _disposed = false;
  bool _isConnecting = false;
  bool _isConnected = false;
  String _finalText = '';
  String _partialText = '';
  String _language = 'ru';
  final BytesBuilder _pcmBuffer = BytesBuilder(copy: false);

  bool get isConnecting => _isConnecting;
  bool get isConnected => _isConnected;
  bool get isActive => _isConnecting || _isConnected;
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

  static String resolveDefaultLanguage() {
    try {
      final code = PlatformDispatcher.instance.locale.languageCode.toLowerCase();
      if (code == 'en') return 'en';
      return 'ru';
    } catch (_) {
      return 'ru';
    }
  }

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

  /// Opens a fresh live transcription session. Fails silently if offline or unconfigured.
  Future<bool> start({String? lang}) async {
    if (_disposed) return false;
    final gen = ++_sessionGen;
    await _closeSocketOnly();

    _finalText = '';
    _partialText = '';
    _pcmBuffer.clear();
    _language = (lang != null && lang.trim().isNotEmpty)
        ? lang.trim().toLowerCase()
        : resolveDefaultLanguage();
    _isConnecting = true;
    _isConnected = false;
    _safeNotify();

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
        await _closeSocketOnly();
        _safeNotify();
      }
      return false;
    }
  }

  void _startKeepalive(int gen) {
    _keepaliveTimer?.cancel();
    _keepaliveTimer = Timer.periodic(_keepaliveInterval, (_) {
      if (_disposed || gen != _sessionGen || !_isConnected) return;
      try {
        _channel?.sink.add(jsonEncode(const {'type': 'ping'}));
      } catch (_) {}
    });
  }

  /// Appends a raw 16kHz 16-bit mono PCM chunk and sends framed packets over WebSocket.
  void addPcmChunk(Uint8List pcmBytes) {
    if (_disposed || pcmBytes.isEmpty) return;
    if (!_isConnecting && !_isConnected) return;

    if (_isConnecting) {
      final remaining = _maxPreConnectBufferBytes - _pcmBuffer.length;
      if (remaining > 0) {
        final take = pcmBytes.length <= remaining ? pcmBytes.length : remaining;
        _pcmBuffer.add(
          take == pcmBytes.length ? pcmBytes : Uint8List.sublistView(pcmBytes, 0, take),
        );
      }
      return;
    }

    _pcmBuffer.add(pcmBytes);
    _flushBufferedPcm(_sessionGen);
  }

  void _flushBufferedPcm(int gen, {bool flushRemainder = false}) {
    if (_disposed || gen != _sessionGen || !_isConnected || _channel == null) {
      return;
    }
    if (_pcmBuffer.isEmpty) return;

    final all = _pcmBuffer.takeBytes();
    int offset = 0;
    while (all.length - offset >= _frameBytes) {
      final frame = Uint8List.sublistView(all, offset, offset + _frameBytes);
      try {
        _channel!.sink.add(frame);
      } catch (_) {
        return;
      }
      offset += _frameBytes;
    }

    final remainingLen = all.length - offset;
    if (remainingLen > 0) {
      if (flushRemainder) {
        final evenLen = remainingLen - (remainingLen % 2);
        if (evenLen > 0) {
          try {
            _channel!.sink.add(Uint8List.sublistView(all, offset, offset + evenLen));
          } catch (_) {}
        }
      } else {
        _pcmBuffer.add(Uint8List.sublistView(all, offset));
      }
    }
  }

  void _handleServerMessage(int gen, dynamic raw) {
    if (_disposed || gen != _sessionGen) return;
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

  /// Sends EOF, waits briefly for tail flush, closes socket, and preserves transcript text.
  Future<String> finish({
    Duration timeout = const Duration(milliseconds: 700),
  }) async {
    final gen = _sessionGen;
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
      await _closeSocketOnly();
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
    await _closeSocketOnly();
    _safeNotify();
  }

  Future<void> _closeSocketOnly() async {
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
