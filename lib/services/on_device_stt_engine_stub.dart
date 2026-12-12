import 'dart:typed_data';

import 'on_device_stt_engine.dart';
import 'on_device_stt_models.dart';

class _StubOnDeviceSttEngine extends OnDeviceSttEngine {
  @override
  bool get isAvailable => false;

  @override
  String? get unavailableReason => 'On-device speech engine is unavailable on this platform';

  @override
  Future<OnDeviceSttLidResult> detectLanguage({
    required String mediaPathOrUrl,
    required String lidModelPath,
    Map<String, String>? httpHeaders,
    List<String>? allowedLanguages,
    bool exact = false,
  }) async {
    return OnDeviceSttLidResult(ok: false, error: unavailableReason);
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
    return OnDeviceSttTranscript(ok: false, error: unavailableReason);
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
  }) async =>
      false;

  @override
  Future<List<OnDeviceSttLiveEvent>> pushLivePcm16(Uint8List pcmBytes) async =>
      const <OnDeviceSttLiveEvent>[];

  @override
  Future<List<OnDeviceSttLiveEvent>> finishLiveSession() async =>
      const <OnDeviceSttLiveEvent>[];

  @override
  Future<void> cancelLiveSession() async {}

  @override
  Future<void> unloadModels() async {}
}

OnDeviceSttEngine createPlatformOnDeviceSttEngine() => _StubOnDeviceSttEngine();
