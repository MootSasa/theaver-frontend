import 'dart:async';
import 'dart:js_interop';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:web/web.dart' as web;

import 'on_device_stt_engine.dart';
import 'on_device_stt_models.dart';

class _WebOnDeviceSttEngine extends OnDeviceSttEngine {
  web.Worker? _worker;
  int _nextReqId = 1;
  final Map<int, Completer<Map<String, dynamic>>> _pending =
      <int, Completer<Map<String, dynamic>>>{};
  final Map<int, void Function(double progress)> _progressCallbacks =
      <int, void Function(double progress)>{};

  // Cache most recently decoded media URL -> 16kHz Float32List so detectLanguage
  // followed by transcribe reuses the exact decoded PCM buffer.
  String? _cachedMediaUrl;
  Float32List? _cachedPcm16k;

  String get _wasmBaseUrl {
    final origin = web.window.location.origin;
    return '$origin/wasm';
  }

  @override
  bool get isAvailable {
    try {
      // Accessing `window.caches` throws in insecure contexts (non-HTTPS/non-localhost)
      // or unsupported browsers.
      final _ = web.window.caches;
      return true;
    } catch (_) {
      return false;
    }
  }

  @override
  String? get unavailableReason => isAvailable
      ? null
      : 'Ваш браузер не поддерживает локальные WebAssembly-модели';

  @override
  bool get usesWebAssetStorage => true;

  web.Worker _ensureWorker() {
    if (_worker != null) return _worker!;
    final w = web.Worker('/theaver_asr_worker.js'.toJS);
    w.onmessage = ((web.MessageEvent event) {
      final raw = event.data.dartify();
      if (raw is! Map) return;
      final type = raw['type']?.toString() ?? '';
      final id = raw['id'] is num ? (raw['id'] as num).toInt() : -1;
      if (type == 'downloadProgress') {
        final cb = _progressCallbacks[id];
        if (cb != null) {
          final p = raw['progress'] is num
              ? (raw['progress'] as num).toDouble()
              : 0.0;
          cb(p.clamp(0.0, 1.0));
        }
        return;
      }
      if (type == 'response') {
        _progressCallbacks.remove(id);
        final completer = _pending.remove(id);
        if (completer != null && !completer.isCompleted) {
          final res = raw['result'];
          if (res is Map) {
            completer.complete(Map<String, dynamic>.from(res));
          } else {
            completer.complete(
              const <String, dynamic>{'ok': false, 'error': 'Invalid response'},
            );
          }
        }
      }
    }).toJS;
    w.onerror = ((web.ErrorEvent err) {
      debugPrint('[OnDeviceSttWeb] Worker error: ${err.message}');
      for (final c in _pending.values) {
        if (!c.isCompleted) {
          c.complete(<String, dynamic>{'ok': false, 'error': err.message});
        }
      }
      _pending.clear();
      _progressCallbacks.clear();
    }).toJS;
    _worker = w;
    return w;
  }

  Future<Map<String, dynamic>> _request(
    Map<String, Object?> message, {
    void Function(double progress)? onProgress,
  }) {
    final id = _nextReqId++;
    final completer = Completer<Map<String, dynamic>>();
    _pending[id] = completer;
    if (onProgress != null) {
      _progressCallbacks[id] = onProgress;
    }
    final payload = <String, Object?>{
      'id': id,
      'wasmBaseUrl': _wasmBaseUrl,
      ...message,
    };
    _ensureWorker().postMessage(payload.jsify());
    return completer.future;
  }

  Future<Float32List> _fetchAndDecodeTo16kMono(
    String mediaUrl,
    Map<String, String>? headers,
  ) async {
    if (_cachedMediaUrl == mediaUrl && _cachedPcm16k != null) {
      return _cachedPcm16k!;
    }
    final resp = await http.get(Uri.parse(mediaUrl), headers: headers);
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw Exception('Failed to fetch media (${resp.statusCode})');
    }
    final bytes = resp.bodyBytes;
    final ctx = web.AudioContext();
    try {
      final decoded = await ctx
          .decodeAudioData(bytes.buffer.toJS)
          .toDart;
      final durationSec = decoded.duration;
      final targetFrames = (durationSec * 16000).ceil().clamp(1, 16000 * 600);
      final offline = web.OfflineAudioContext(
        1.toJS,
        targetFrames,
        16000,
      );
      final source = offline.createBufferSource();
      source.buffer = decoded;
      source.connect(offline.destination);
      source.start(0);
      final rendered = await offline.startRendering().toDart;
      final jsFloat = rendered.getChannelData(0);
      final dartFloat = Float32List.fromList(jsFloat.toDart);
      _cachedMediaUrl = mediaUrl;
      _cachedPcm16k = dartFloat;
      return dartFloat;
    } finally {
      try {
        await ctx.close().toDart;
      } catch (_) {}
    }
  }

  List<OnDeviceSttLiveEvent> _parseLiveEvents(Map<String, dynamic> resp) {
    final raw = resp['events'];
    if (raw is! List) return const <OnDeviceSttLiveEvent>[];
    final out = <OnDeviceSttLiveEvent>[];
    for (final item in raw) {
      if (item is! Map) continue;
      final typeStr = (item['type'] ?? '').toString();
      switch (typeStr) {
        case 'commit':
          out.add(
            OnDeviceSttLiveEvent(
              type: OnDeviceSttLiveEventType.commit,
              text: (item['text'] ?? '').toString(),
              words: SttTimedWord.listFromJson(item['words']),
            ),
          );
          break;
        case 'replace':
          out.add(
            OnDeviceSttLiveEvent(
              type: OnDeviceSttLiveEventType.replace,
              text: (item['text'] ?? '').toString(),
              words: SttTimedWord.listFromJson(item['words']),
            ),
          );
          break;
        case 'partial':
          out.add(
            OnDeviceSttLiveEvent(
              type: OnDeviceSttLiveEventType.partial,
              text: (item['text'] ?? '').toString(),
              words: SttTimedWord.listFromJson(item['words']),
            ),
          );
          break;
        case 'language':
          out.add(
            OnDeviceSttLiveEvent(
              type: OnDeviceSttLiveEventType.language,
              text: (item['lang'] ?? '').toString(),
              language: (item['lang'] ?? '').toString(),
            ),
          );
          break;
      }
    }
    return out;
  }

  @override
  Future<List<WebCachedAssetInfo>> webListInstalledAssets() async {
    if (!isAvailable) return const <WebCachedAssetInfo>[];
    final resp = await _request(<String, Object?>{'type': 'listInstalled'});
    if (resp['ok'] != true || resp['items'] is! List) {
      return const <WebCachedAssetInfo>[];
    }
    final out = <WebCachedAssetInfo>[];
    for (final item in resp['items'] as List) {
      if (item is Map) {
        final fn = (item['filename'] ?? '').toString();
        final sz = item['sizeBytes'] is num
            ? (item['sizeBytes'] as num).toInt()
            : 0;
        if (fn.isNotEmpty) {
          out.add(WebCachedAssetInfo(filename: fn, sizeBytes: sz));
        }
      }
    }
    return out;
  }

  @override
  Future<int> webDownloadAsset({
    required String filename,
    required String url,
    required int expectedBytes,
    void Function(double progress)? onProgress,
  }) async {
    final resp = await _request(
      <String, Object?>{
        'type': 'downloadAsset',
        'filename': filename,
        'url': url,
        'expectedBytes': expectedBytes,
      },
      onProgress: onProgress,
    );
    if (resp['ok'] != true) {
      throw Exception(resp['error']?.toString() ?? 'Download failed');
    }
    return resp['sizeBytes'] is num ? (resp['sizeBytes'] as num).toInt() : 0;
  }

  @override
  Future<void> webCancelDownload(String filename) async {
    if (_worker == null) return;
    await _request(<String, Object?>{
      'type': 'cancelDownload',
      'filename': filename,
    });
  }

  @override
  Future<void> webDeleteAsset(String filename) async {
    if (!isAvailable) return;
    await _request(<String, Object?>{
      'type': 'deleteAsset',
      'filename': filename,
    });
  }

  @override
  Future<OnDeviceSttLidResult> detectLanguage({
    required String mediaPathOrUrl,
    required String lidModelPath,
    Map<String, String>? httpHeaders,
    List<String>? allowedLanguages,
    bool exact = false,
  }) async {
    if (!isAvailable) {
      return OnDeviceSttLidResult(ok: false, error: unavailableReason);
    }
    try {
      final pcm = await _fetchAndDecodeTo16kMono(mediaPathOrUrl, httpHeaders);
      final resp = await _request(<String, Object?>{
        'type': 'detectLanguage',
        'pcm': pcm,
        'sampleRate': 16000,
        'allowedLangs': (allowedLanguages ?? const <String>[]).join(','),
        'exact': exact,
      });
      if (resp['ok'] != true) {
        return OnDeviceSttLidResult(
          ok: false,
          error: resp['error']?.toString() ?? 'Language detection failed',
        );
      }
      return OnDeviceSttLidResult(
        ok: true,
        language: (resp['lang'] ?? '').toString(),
        probability:
            (resp['prob'] is num) ? (resp['prob'] as num).toDouble() : 0,
        top: OnDeviceSttLidResult.parseTop(resp['top']),
      );
    } catch (e) {
      return OnDeviceSttLidResult(ok: false, error: e.toString());
    }
  }

  @override
  Future<OnDeviceSttLidResult> detectLanguageFromPcm16({
    required Uint8List pcm16Bytes,
    required String lidModelPath,
    List<String>? allowedLanguages,
    bool exact = false,
  }) async {
    if (!isAvailable) {
      return OnDeviceSttLidResult(ok: false, error: unavailableReason);
    }
    if (pcm16Bytes.length < 4) return const OnDeviceSttLidResult(ok: true);
    try {
      final aligned = Uint8List.fromList(pcm16Bytes);
      final resp = await _request(<String, Object?>{
        'type': 'detectLanguage',
        'pcmI16': aligned.buffer,
        'sampleRate': 16000,
        'allowedLangs': (allowedLanguages ?? const <String>[]).join(','),
        'exact': exact,
      });
      if (resp['ok'] != true) {
        return OnDeviceSttLidResult(
          ok: false,
          error: resp['error']?.toString() ?? 'Language detection failed',
        );
      }
      return OnDeviceSttLidResult(
        ok: true,
        language: (resp['lang'] ?? '').toString(),
        probability:
            (resp['prob'] is num) ? (resp['prob'] as num).toDouble() : 0,
        top: OnDeviceSttLidResult.parseTop(resp['top']),
      );
    } catch (e) {
      return OnDeviceSttLidResult(ok: false, error: e.toString());
    }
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
    if (!isAvailable) {
      return OnDeviceSttTranscript(ok: false, error: unavailableReason);
    }
    try {
      final pcm = await _fetchAndDecodeTo16kMono(mediaPathOrUrl, httpHeaders);
      final resp = await _request(<String, Object?>{
        'type': 'transcribePcm',
        'packId': packId,
        'pcm': pcm,
        'langsCsv': (languages ?? const <String>[]).join(','),
        'beam': beam,
      });
      if (resp['ok'] != true) {
        return OnDeviceSttTranscript(
          ok: false,
          error: resp['error']?.toString() ?? 'Transcription failed',
        );
      }
      final rawScore = resp['score'];
      return OnDeviceSttTranscript(
        ok: true,
        text: (resp['text'] ?? '').toString(),
        language: (resp['lang'] ?? '').toString(),
        score: rawScore is num ? rawScore.toDouble() : null,
        words: SttTimedWord.listFromJson(resp['words']),
      );
    } catch (e) {
      return OnDeviceSttTranscript(ok: false, error: e.toString());
    }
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
    if (!isAvailable) return false;
    final resp = await _request(<String, Object?>{
      'type': 'liveStart',
      'packId': packId,
      'langsCsv': (languages ?? const <String>[]).join(','),
      'startLang': startLang ?? '',
      'beam': beam,
    });
    return resp['ok'] == true;
  }

  @override
  Future<List<OnDeviceSttLiveEvent>> pushLivePcm16(Uint8List pcmBytes) async {
    if (!isAvailable || pcmBytes.isEmpty) return const <OnDeviceSttLiveEvent>[];
    final aligned = Uint8List.fromList(pcmBytes);
    final resp = await _request(<String, Object?>{
      'type': 'livePush',
      'pcmI16': aligned.buffer,
    });
    return _parseLiveEvents(resp);
  }

  @override
  Future<List<OnDeviceSttLiveEvent>> finishLiveSession() async {
    if (!isAvailable) return const <OnDeviceSttLiveEvent>[];
    final resp = await _request(<String, Object?>{'type': 'liveFinish'});
    return _parseLiveEvents(resp);
  }

  @override
  Future<void> cancelLiveSession() async {
    if (_worker == null) return;
    await _request(<String, Object?>{'type': 'liveCancel'});
  }

  @override
  Future<void> unloadModels() async {
    _cachedMediaUrl = null;
    _cachedPcm16k = null;
  }
}

OnDeviceSttEngine createPlatformOnDeviceSttEngine() => _WebOnDeviceSttEngine();
