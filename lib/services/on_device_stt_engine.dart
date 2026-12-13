import 'dart:async';

import 'package:flutter/foundation.dart';

import 'on_device_stt_engine_stub.dart'
    if (dart.library.ffi) 'on_device_stt_engine_native.dart'
    if (dart.library.js_interop) 'on_device_stt_engine_web.dart' as impl;
import 'on_device_stt_models.dart';

/// Represents an installed asset reported by Web CacheStorage (used on Web where
/// there is no `dart:io` filesystem).
class WebCachedAssetInfo {
  final String filename;
  final int sizeBytes;

  const WebCachedAssetInfo({
    required this.filename,
    required this.sizeBytes,
  });
}

/// Abstract cross-platform on-device speech recognition runtime (`tinyasr` + `tinylid`).
///
/// Implemented by:
/// - `on_device_stt_engine_native.dart` (Android, iOS, macOS, Windows, Linux via `dart:ffi` + background `Isolate`)
/// - `on_device_stt_engine_web.dart` (Web via `/theaver_asr_worker.js` WASM SIMD128 Worker + `CacheStorage`)
abstract class OnDeviceSttEngine {
  static OnDeviceSttEngine? _instance;
  static OnDeviceSttEngine? _testOverride;

  static OnDeviceSttEngine get instance {
    if (_testOverride != null) return _testOverride!;
    return _instance ??= impl.createPlatformOnDeviceSttEngine();
  }

  @visibleForTesting
  static void setOverrideForTest(OnDeviceSttEngine? override) {
    _testOverride = override;
  }

  /// Whether the native shared library (`libtheaver_asr`) or browser WebAssembly
  /// worker is available on the current platform.
  bool get isAvailable;

  /// Human-readable reason if [isAvailable] is `false`.
  String? get unavailableReason;

  /// Detects the spoken language of a local audio/video file (native) or
  /// remote media URL (web).
  Future<OnDeviceSttLidResult> detectLanguage({
    required String mediaPathOrUrl,
    required String lidModelPath,
    Map<String, String>? httpHeaders,
    List<String>? allowedLanguages,
    bool exact = false,
  });

  /// Detects spoken language directly from raw 16 kHz mono signed 16-bit PCM bytes
  /// (used for 2-second live recording auto-switch across installed packs).
  Future<OnDeviceSttLidResult> detectLanguageFromPcm16({
    required Uint8List pcm16Bytes,
    required String lidModelPath,
    List<String>? allowedLanguages,
    bool exact = false,
  }) async =>
      const OnDeviceSttLidResult(ok: false, error: 'PCM LID not supported');

  /// Runs a full-context offline transcription pass (`tinyasr` beam search).
  Future<OnDeviceSttTranscript> transcribe({
    required String mediaPathOrUrl,
    required String packId,
    required String asrModelPath,
    required String vadModelPath,
    String? paraModelPath,
    Map<String, String>? httpHeaders,
    List<String>? languages,
    int beam = 4,
  });

  /// Starts a live streaming session consuming 16 kHz mono signed 16-bit PCM.
  Future<bool> startLiveSession({
    required String packId,
    required String asrModelPath,
    required String vadModelPath,
    String? paraModelPath,
    List<String>? languages,
    String? startLang,
    int beam = 1,
    bool lowCpu = false,
  });

  /// Pushes a chunk of 16 kHz mono PCM16 bytes into the active live session.
  Future<List<OnDeviceSttLiveEvent>> pushLivePcm16(Uint8List pcmBytes);

  /// Flushes the active live session and releases session resources.
  Future<List<OnDeviceSttLiveEvent>> finishLiveSession();

  /// Cancels and frees the active live session without final flush.
  Future<void> cancelLiveSession();

  /// Releases loaded models from RAM (e.g., when user deletes a language pack).
  Future<void> unloadModels();

  // ---- Web CacheStorage delegation hooks (no-ops on native) ----

  bool get usesWebAssetStorage => false;

  Future<List<WebCachedAssetInfo>> webListInstalledAssets() async =>
      const <WebCachedAssetInfo>[];

  Future<int> webDownloadAsset({
    required String filename,
    required String url,
    required int expectedBytes,
    void Function(double progress)? onProgress,
  }) async =>
      throw UnsupportedError('webDownloadAsset is only used on Web');

  Future<void> webCancelDownload(String filename) async {}

  Future<void> webDeleteAsset(String filename) async {}
}
