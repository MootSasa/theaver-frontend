import 'package:flutter/foundation.dart';
import 'package:record/record.dart';

import 'settings_service.dart';

/// Broad hardware class of a microphone input device.
enum AudioInputDeviceType {
  builtIn,
  wired,
  usb,
  bluetooth,
  other,
}

/// Resolved audio capture target and Bluetooth HFP/SCO routing decision.
class ResolvedAudioInput {
  final InputDevice? device;
  final bool enableBluetoothSco;
  final bool matchedSavedDevice;

  const ResolvedAudioInput({
    this.device,
    this.enableBluetoothSco = false,
    this.matchedSavedDevice = false,
  });

  static const ResolvedAudioInput deviceDefault = ResolvedAudioInput(
    device: null,
    enableBluetoothSco: false,
    matchedSavedDevice: false,
  );
}

/// Central audio input device resolver, Bluetooth SCO/HFP guard, and PCM
/// downsampler shared by VoiceNoteRecorderService, VideoNoteRecorderService,
/// VoiceAudioSettingsScreen (Discord-style mic tester), and CallStateProvider.
class AudioInputConfigService {
  AudioInputConfigService._();

  static const int highQualitySampleRate = 48000;
  static const int sttTargetSampleRate = 16000;

  /// Classifies a microphone label so Bluetooth HFP/SCO headsets are clearly
  /// identified and only activate SCO when explicitly chosen by the user.
  static AudioInputDeviceType classifyLabel(String label) {
    final lower = label.toLowerCase();
    if (lower.contains('bluetooth') ||
        lower.contains(' sco') ||
        lower.contains('(sco') ||
        lower.contains('telephony sco') ||
        lower.contains('ble headset') ||
        lower.contains('hands-free') ||
        lower.contains('handsfree') ||
        lower.contains('hfp') ||
        lower.contains('airpods') ||
        lower.contains('galaxy buds') ||
        lower.contains('freebuds')) {
      return AudioInputDeviceType.bluetooth;
    }
    if (lower.contains('usb')) {
      return AudioInputDeviceType.usb;
    }
    if (lower.contains('wired') ||
        lower.contains('aux') ||
        lower.contains('line analog') ||
        lower.contains('line digital') ||
        lower.contains('headset') ||
        lower.contains('headphones')) {
      return AudioInputDeviceType.wired;
    }
    if (lower.contains('built-in') ||
        lower.contains('builtin') ||
        lower.contains('internal') ||
        lower.contains('iphone') ||
        lower.contains('ipad') ||
        lower.contains('macbook') ||
        lower.contains('bottom') ||
        lower.contains('back mic') ||
        lower.contains('front mic')) {
      return AudioInputDeviceType.builtIn;
    }
    return AudioInputDeviceType.other;
  }

  static AudioInputDeviceType classifyDevice(InputDevice device) =>
      classifyLabel(device.label);

  /// Queries available audio input devices safely without hanging on slow drivers.
  static Future<List<InputDevice>> listInputDevices({
    AudioRecorder? recorder,
  }) async {
    final AudioRecorder rec = recorder ?? AudioRecorder();
    final bool ownRecorder = recorder == null;
    try {
      final devices = await rec
          .listInputDevices()
          .timeout(const Duration(milliseconds: 1500), onTimeout: () => const []);
      // Deduplicate by id while preserving OS ordering.
      final seen = <String>{};
      final result = <InputDevice>[];
      for (final d in devices) {
        final key = '${d.id}|${d.label}';
        if (seen.add(key)) {
          result.add(d);
        }
      }
      return result;
    } catch (e) {
      debugPrint('[AudioInputConfigService] listInputDevices error: $e');
      return const [];
    } finally {
      if (ownRecorder) {
        try {
          await rec.dispose();
        } catch (_) {}
      }
    }
  }

  /// Resolves the active capture input from [SettingsService].
  ///
  /// By default (`audioInputDeviceId == null`), returns [ResolvedAudioInput.deviceDefault]
  /// with `enableBluetoothSco == false`, preventing Android Bluetooth SCO and
  /// iOS Bluetooth HFP ("protected telephony audio channel") from engaging.
  static Future<ResolvedAudioInput> resolveRecordInput({
    AudioRecorder? recorder,
    List<InputDevice>? availableDevicesOverride,
  }) async {
    final settings = SettingsService();
    final savedId = settings.audioInputDeviceId;
    final savedLabel = settings.audioInputDeviceLabel;
    if (savedId == null || savedId.isEmpty) {
      return ResolvedAudioInput.deviceDefault;
    }

    final devices = availableDevicesOverride ??
        await listInputDevices(recorder: recorder);
    if (devices.isEmpty) {
      return ResolvedAudioInput.deviceDefault;
    }

    InputDevice? matched;
    for (final d in devices) {
      if (d.id == savedId) {
        matched = d;
        break;
      }
    }
    if (matched == null && savedLabel != null && savedLabel.isNotEmpty) {
      final targetLower = savedLabel.toLowerCase();
      for (final d in devices) {
        if (d.label.toLowerCase() == targetLower) {
          matched = d;
          break;
        }
      }
    }

    if (matched == null) {
      // Selected microphone was disconnected — gracefully fall back to device mic without BT SCO.
      return ResolvedAudioInput.deviceDefault;
    }

    final isBluetooth = classifyDevice(matched) == AudioInputDeviceType.bluetooth;
    return ResolvedAudioInput(
      device: matched,
      enableBluetoothSco: isBluetooth,
      matchedSavedDevice: true,
    );
  }

  /// Builds a [RecordConfig] with explicit Android/iOS Bluetooth guards and
  /// user-selected noise suppression / auto-gain settings.
  static RecordConfig buildRecordConfig({
    required AudioEncoder encoder,
    int bitRate = 96000,
    int sampleRate = highQualitySampleRate,
    int numChannels = 1,
    required ResolvedAudioInput input,
    bool? noiseSuppress,
    bool? autoGain,
  }) {
    final settings = SettingsService();
    final bool useNoiseSuppress =
        noiseSuppress ?? settings.audioNoiseSuppression;
    final bool useAutoGain = autoGain ?? settings.audioAutoGain;
    final bool allowBtSco = input.enableBluetoothSco;

    return RecordConfig(
      encoder: encoder,
      bitRate: bitRate,
      sampleRate: sampleRate,
      numChannels: numChannels,
      device: input.device,
      autoGain: useAutoGain,
      echoCancel: false,
      noiseSuppress: useNoiseSuppress,
      androidConfig: AndroidRecordConfig(
        manageBluetooth: allowBtSco,
        audioSource: AndroidAudioSource.mic,
        audioManagerMode: allowBtSco
            ? AudioManagerMode.modeInCommunication
            : AudioManagerMode.modeNormal,
      ),
      iosConfig: IosRecordConfig(
        categoryOptions: allowBtSco
            ? const [
                IosAudioCategoryOption.defaultToSpeaker,
                IosAudioCategoryOption.allowBluetooth,
                IosAudioCategoryOption.allowBluetoothA2DP,
              ]
            : const [
                IosAudioCategoryOption.defaultToSpeaker,
                IosAudioCategoryOption.allowBluetoothA2DP,
              ],
      ),
    );
  }

  /// Downsamples mono s16le PCM audio from [fromSampleRate] (e.g. 48000 Hz) to
  /// [toSampleRate] (16000 Hz) for real-time Whisper STT streaming.
  ///
  /// Uses a 3-tap `[0.25, 0.5, 0.25]` anti-aliasing low-pass kernel for the
  /// exact 3:1 (48 kHz -> 16 kHz) fast path, and linear interpolation for
  /// arbitrary ratios (e.g. 44.1 kHz -> 16 kHz).
  static Uint8List downsamplePcm16Mono(
    Uint8List pcmBytes, {
    required int fromSampleRate,
    int toSampleRate = sttTargetSampleRate,
  }) {
    final int inSamples = pcmBytes.length ~/ 2;
    if (inSamples <= 0) return Uint8List(0);
    if (fromSampleRate <= toSampleRate || toSampleRate <= 0) {
      return pcmBytes;
    }

    final ByteData inData = ByteData.sublistView(pcmBytes);

    // Exact 3:1 fast path (48000 Hz -> 16000 Hz) with 3-tap triangular anti-alias filter.
    if (fromSampleRate == toSampleRate * 3) {
      final int outSamples = inSamples ~/ 3;
      if (outSamples <= 0) return Uint8List(0);
      final Uint8List outBytes = Uint8List(outSamples * 2);
      final ByteData outData = ByteData.sublistView(outBytes);
      for (int i = 0; i < outSamples; i++) {
        final int base = i * 3;
        final int s0 = inData.getInt16(base * 2, Endian.little);
        final int s1 = inData.getInt16((base + 1) * 2, Endian.little);
        final int s2 = inData.getInt16((base + 2) * 2, Endian.little);
        final int filtered = ((s0 + (s1 << 1) + s2) >> 2).clamp(-32768, 32767);
        outData.setInt16(i * 2, filtered, Endian.little);
      }
      return outBytes;
    }

    // General ratio fallback (e.g. 44100 Hz -> 16000 Hz) with 3-tap pre-smoothing + linear interpolation.
    final double ratio = fromSampleRate / toSampleRate;
    final int outSamples = (inSamples / ratio).floor();
    if (outSamples <= 0) return Uint8List(0);
    final Uint8List outBytes = Uint8List(outSamples * 2);
    final ByteData outData = ByteData.sublistView(outBytes);

    for (int i = 0; i < outSamples; i++) {
      final double srcPos = i * ratio;
      final int idx = srcPos.floor();
      final double frac = srcPos - idx;
      final int prevIdx = idx > 0 ? idx - 1 : 0;
      final int nextIdx = (idx + 1) < inSamples ? idx + 1 : inSamples - 1;
      final int next2Idx = (idx + 2) < inSamples ? idx + 2 : inSamples - 1;

      final double a = (inData.getInt16(prevIdx * 2, Endian.little) +
              2 * inData.getInt16(idx * 2, Endian.little) +
              inData.getInt16(nextIdx * 2, Endian.little)) *
          0.25;
      final double b = (inData.getInt16(idx * 2, Endian.little) +
              2 * inData.getInt16(nextIdx * 2, Endian.little) +
              inData.getInt16(next2Idx * 2, Endian.little)) *
          0.25;
      final int sample = (a + (b - a) * frac).round().clamp(-32768, 32767);
      outData.setInt16(i * 2, sample, Endian.little);
    }
    return outBytes;
  }

  /// Builds WebRTC `getUserMedia` audio constraints honoring user's Voice & Audio
  /// preferences (Noise Suppression, Auto Gain Control, and optional chosen deviceId).
  static Map<String, dynamic> buildWebRtcAudioConstraints({
    required bool hiFiMusicMode,
    String? preferredWebRtcDeviceId,
  }) {
    final settings = SettingsService();
    final Map<String, dynamic> constraints = hiFiMusicMode
        ? <String, dynamic>{
            'echoCancellation': false,
            'noiseSuppression': false,
            'autoGainControl': false,
            'sampleRate': highQualitySampleRate,
            'channelCount': 2,
          }
        : <String, dynamic>{
            'echoCancellation': true,
            'noiseSuppression': settings.audioNoiseSuppression,
            'autoGainControl': settings.audioAutoGain,
          };

    if (preferredWebRtcDeviceId != null &&
        preferredWebRtcDeviceId.trim().isNotEmpty) {
      constraints['deviceId'] = <String, dynamic>{
        'ideal': preferredWebRtcDeviceId.trim(),
      };
    }
    return constraints;
  }

  /// Matches the saved microphone preference against a list of WebRTC
  /// `MediaDeviceInfo`-like objects (`kind`, `deviceId`, `label`).
  static String? matchWebRtcDeviceId(
    Iterable<({String kind, String deviceId, String label})> devices,
  ) {
    final settings = SettingsService();
    final savedId = settings.audioInputDeviceId;
    final savedLabel = settings.audioInputDeviceLabel;
    if (savedId == null || savedId.isEmpty) return null;

    final audioInputs = devices.where((d) => d.kind == 'audioinput').toList();
    if (audioInputs.isEmpty) return null;

    for (final d in audioInputs) {
      if (d.deviceId == savedId) return d.deviceId;
    }
    if (savedLabel != null && savedLabel.isNotEmpty) {
      final targetLower = savedLabel.toLowerCase();
      // Exact match first, then substring match (OS names sometimes differ slightly between record & WebRTC).
      for (final d in audioInputs) {
        if (d.label.toLowerCase() == targetLower) return d.deviceId;
      }
      final baseName = targetLower.split('(').first.trim();
      if (baseName.length >= 3) {
        for (final d in audioInputs) {
          if (d.label.toLowerCase().contains(baseName)) return d.deviceId;
        }
      }
    }
    return null;
  }
}
