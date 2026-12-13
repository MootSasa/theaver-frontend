import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:record/record.dart';
import 'audio_input_config_service.dart';
import 'live_stt_service.dart';
import 'on_device_stt_models.dart';
import 'settings_service.dart';
import 'voice_transcription_coordinator.dart';

/// Pure top-level WAV trimmer executed safely inside [Isolate.run] (captures
/// only plain primitives so there is zero risk of unsendable closure captures).
({String path, int durationMs, List<int> waveform}) _trimWavIsolateSync(
  String srcPath,
  String dstPath,
  double startFrac,
  double endFrac,
  int targetBars,
) {
  final raw = File(srcPath).readAsBytesSync();
  if (raw.length < 44 ||
      raw[0] != 0x52 ||
      raw[1] != 0x49 ||
      raw[2] != 0x46 ||
      raw[3] != 0x46) {
    throw const FormatException('Not a valid RIFF/WAVE file');
  }

  final bd = ByteData.sublistView(raw);
  int sampleRate = 48000;
  int channels = 1;
  int bitsPerSample = 16;
  int dataOffset = 44;
  int dataSize = math.max(0, raw.length - 44);

  int pos = 12;
  while (pos + 8 <= raw.length) {
    final chunkId = String.fromCharCodes(raw.sublist(pos, pos + 4));
    final chunkSize = bd.getUint32(pos + 4, Endian.little);
    final chunkDataStart = pos + 8;
    if (chunkId == 'fmt ' && chunkSize >= 16 && chunkDataStart + 16 <= raw.length) {
      channels = bd.getUint16(chunkDataStart + 2, Endian.little).clamp(1, 8);
      sampleRate = bd.getUint32(chunkDataStart + 4, Endian.little).clamp(8000, 192000);
      bitsPerSample = bd.getUint16(chunkDataStart + 14, Endian.little).clamp(8, 32);
    } else if (chunkId == 'data') {
      dataOffset = chunkDataStart;
      dataSize = math.min(chunkSize, math.max(0, raw.length - chunkDataStart));
      break;
    }
    pos = chunkDataStart + chunkSize + (chunkSize.isOdd ? 1 : 0);
  }

  final int blockAlign = math.max(1, channels * (bitsPerSample ~/ 8));
  final int totalFrames = dataSize ~/ blockAlign;
  final double clampedStart = startFrac.clamp(0.0, 0.99);
  final double clampedEnd = endFrac.clamp(clampedStart, 1.0);
  final int startFrame = (totalFrames * clampedStart).floor().clamp(0, totalFrames);
  final int endFrame = (totalFrames * clampedEnd).ceil().clamp(startFrame, totalFrames);
  final int startByte = dataOffset + startFrame * blockAlign;
  final int slicedLen = math.max(0, (endFrame - startFrame) * blockAlign);
  final slicedPcm = Uint8List.sublistView(
    raw,
    startByte,
    math.min(raw.length, startByte + slicedLen),
  );

  final header = VoiceNoteRecorderService.buildWavHeader(
    slicedPcm.length,
    sampleRate: sampleRate,
    channels: channels,
    bitsPerSample: bitsPerSample,
  );
  final outFile = File(dstPath);
  final raf = outFile.openSync(mode: FileMode.write);
  try {
    raf.writeFromSync(header);
    raf.writeFromSync(slicedPcm);
    raf.flushSync();
  } finally {
    raf.closeSync();
  }

  final int durationMs = sampleRate > 0
      ? ((slicedPcm.length / (sampleRate * blockAlign)) * 1000.0).round()
      : 0;

  // Recompute clean waveform bars (2..31) directly from trimmed PCM16.
  final waveform = <int>[];
  final int barCount = targetBars.clamp(12, 64);
  if (bitsPerSample == 16 && slicedPcm.length >= blockAlign) {
    final pcmBd = ByteData.sublistView(slicedPcm);
    final int slicedFrames = slicedPcm.length ~/ blockAlign;
    final double framesPerBar = math.max(1.0, slicedFrames / barCount);
    for (int i = 0; i < barCount; i++) {
      final int f0 = (i * framesPerBar).floor().clamp(0, slicedFrames - 1);
      final int f1 = math.min(slicedFrames, ((i + 1) * framesPerBar).ceil());
      final int step = math.max(1, (f1 - f0) ~/ 64);
      double sumSq = 0.0;
      int cnt = 0;
      for (int f = f0; f < f1; f += step) {
        final s = pcmBd.getInt16(f * blockAlign, Endian.little) / 32768.0;
        sumSq += s * s;
        cnt++;
      }
      final rms = cnt > 0 ? math.sqrt(sumSq / cnt) : 0.0;
      final norm = rms <= 1e-6
          ? 0.06
          : (((20.0 * math.log(rms) / math.ln10).clamp(-55.0, 0.0) + 55.0) /
                  55.0)
              .clamp(0.06, 1.0);
      waveform.add((norm * 31).round().clamp(2, 31));
    }
  } else {
    waveform.addAll(List<int>.filled(barCount, 8));
  }

  return (path: dstPath, durationMs: durationMs, waveform: waveform);
}

/// Top-level helper that trims a PCM WAV file in a background isolate.
Future<({File file, Duration duration, List<int> waveform})> trimWavFile({
  required File src,
  required double startFrac,
  required double endFrac,
  int targetBars = 40,
}) async {
  final srcPath = src.path;
  final ts = DateTime.now().microsecondsSinceEpoch;
  final dstPath = srcPath.endsWith('.wav')
      ? '${srcPath.substring(0, srcPath.length - 4)}_trim_$ts.wav'
      : '${srcPath}_trim_$ts.wav';
  final res = await Isolate.run(
    () => _trimWavIsolateSync(srcPath, dstPath, startFrac, endFrac, targetBars),
  );
  return (
    file: File(res.path),
    duration: Duration(milliseconds: res.durationMs),
    waveform: res.waveform,
  );
}

/// Result data of a completed voice recording.
class VoiceRecordResult {
  final File file;
  final Duration duration;
  final List<int> waveform;
  final String? liveTranscript;
  final String? liveLanguage;
  final List<SttTimedWord> timedWords;

  VoiceRecordResult({
    required this.file,
    required this.duration,
    required this.waveform,
    this.liveTranscript,
    this.liveLanguage,
    this.timedWords = const <SttTimedWord>[],
  });
}

/// Service managing audio recording, live amplitude streaming, real-time STT,
/// and hands-free locking.
class VoiceNoteRecorderService with ChangeNotifier {
  VoiceNoteRecorderService({LiveSttService? liveStt})
      : _liveStt = liveStt ?? LiveSttService() {
    _liveStt.addListener(_onLiveSttChanged);
  }

  static const int _streamHighQualitySampleRate =
      AudioInputConfigService.highQualitySampleRate;
  static const int _streamSttSampleRate =
      AudioInputConfigService.sttTargetSampleRate;
  static const int _streamChannels = 1;
  static const int _streamBitsPerSample = 16;

  final AudioRecorder _recorder = AudioRecorder();
  final LiveSttService _liveStt;
  final Stopwatch _stopwatch = Stopwatch();
  Timer? _timer;
  StreamSubscription<Amplitude>? _amplitudeSubscription;
  StreamSubscription<Uint8List>? _pcmSubscription;
  RandomAccessFile? _wavRaf;
  int _pcmBytesWritten = 0;
  int _activeStreamSampleRate = _streamHighQualitySampleRate;
  Uint8List _downsampleCarry = Uint8List(0);
  bool _isStreamingMode = false;
  DateTime _lastPcmAmpAt = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _lastRingAmpAt = DateTime.fromMillisecondsSinceEpoch(0);
  int _fileAmpSampleCount = 0;
  bool _disposed = false;
  int _startGen = 0;
  final ValueNotifier<double> _currentAmplitudeNotifier = ValueNotifier<double>(0.0);

  bool _isRecording = false;
  bool _isPaused = false;
  bool _isLocked = false;
  bool _isPreview = false;
  VoiceRecordResult? _previewResult;
  Duration _elapsed = Duration.zero;
  String? _currentFilePath;
  final List<double> _liveAmplitudes = [];
  final List<double> _allAmplitudes = [];
  String? _errorMessage;

  bool get isRecording => _isRecording;
  bool get isPaused => _isPaused;
  bool get isLocked => _isLocked;
  bool get isPreview => _isPreview;
  VoiceRecordResult? get previewResult => _previewResult;
  Duration get elapsed => _isRecording ? _stopwatch.elapsed : _elapsed;
  String? get currentFilePath => _currentFilePath;
  List<double> get liveAmplitudes => List.unmodifiable(_liveAmplitudes);
  ValueListenable<double> get currentAmplitudeListenable =>
      _currentAmplitudeNotifier;
  String? get errorMessage => _errorMessage;

  LiveSttService get liveSttService => _liveStt;
  String get liveTranscriptFinal => _liveStt.finalText;
  String get liveTranscriptPartial => _liveStt.partialText;
  String get liveTranscriptText => _liveStt.combinedText;
  String get liveTranscriptLanguage => _liveStt.detectedLanguage;
  List<SttTimedWord> get liveTimedWords => _liveStt.timedWords;
  bool get isLiveTranscriptConnecting => _liveStt.isConnecting;
  bool get isLiveTranscriptConnected => _liveStt.isConnected;
  bool get isLiveTranscriptActive => _liveStt.isActive;
  bool get canResumeFromPreview =>
      _isStreamingMode && _isRecording && _isPaused && _isPreview && _currentFilePath != null;

  @visibleForTesting
  void debugSetPreviewForTest({
    required VoiceRecordResult result,
    bool locked = true,
  }) {
    _previewResult = result;
    _isPreview = true;
    _isLocked = locked;
    _isRecording = false;
    _setRingAmplitude(0.0);
    _elapsed = result.duration;
    _safeNotify();
  }

  @visibleForTesting
  void debugSetAmplitudeForTest(double value) {
    _setRingAmplitude(value.clamp(0.0, 1.0));
  }

  void _setRingAmplitude(double value) {
    if (!_disposed) {
      _currentAmplitudeNotifier.value = value;
    }
  }

  void _safeNotify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  void _onLiveSttChanged() {
    _safeNotify();
  }

  /// Builds a standard 44-byte RIFF/WAVE PCM header.
  static Uint8List buildWavHeader(
    int dataLength, {
    int sampleRate = _streamHighQualitySampleRate,
    int channels = _streamChannels,
    int bitsPerSample = _streamBitsPerSample,
  }) {
    final byteRate = sampleRate * channels * (bitsPerSample ~/ 8);
    final blockAlign = channels * (bitsPerSample ~/ 8);
    final chunkSize = 36 + dataLength;
    final header = ByteData(44);

    // "RIFF"
    header.setUint8(0, 0x52);
    header.setUint8(1, 0x49);
    header.setUint8(2, 0x46);
    header.setUint8(3, 0x46);
    header.setUint32(4, chunkSize, Endian.little);
    // "WAVE"
    header.setUint8(8, 0x57);
    header.setUint8(9, 0x41);
    header.setUint8(10, 0x56);
    header.setUint8(11, 0x45);
    // "fmt "
    header.setUint8(12, 0x66);
    header.setUint8(13, 0x6D);
    header.setUint8(14, 0x74);
    header.setUint8(15, 0x20);
    header.setUint32(16, 16, Endian.little); // Subchunk1Size (PCM)
    header.setUint16(20, 1, Endian.little); // AudioFormat (1 = PCM)
    header.setUint16(22, channels, Endian.little);
    header.setUint32(24, sampleRate, Endian.little);
    header.setUint32(28, byteRate, Endian.little);
    header.setUint16(32, blockAlign, Endian.little);
    header.setUint16(34, bitsPerSample, Endian.little);
    // "data"
    header.setUint8(36, 0x64);
    header.setUint8(37, 0x61);
    header.setUint8(38, 0x74);
    header.setUint8(39, 0x61);
    header.setUint32(40, dataLength, Endian.little);

    return header.buffer.asUint8List();
  }

  /// Computes a normalized waveform amplitude (0.06..1.0) from s16le PCM bytes.
  static double computePcmAmplitude(Uint8List pcmBytes) {
    final sampleCount = pcmBytes.length ~/ 2;
    if (sampleCount <= 0) return 0.06;
    final bd = ByteData.sublistView(pcmBytes);
    double sumSquares = 0.0;
    for (int i = 0; i < sampleCount; i++) {
      final sample = bd.getInt16(i * 2, Endian.little) / 32768.0;
      sumSquares += sample * sample;
    }
    final rms = math.sqrt(sumSquares / sampleCount);
    if (rms <= 1e-6) return 0.06;
    final dbfs = 20.0 * math.log(rms) / math.ln10;
    return ((dbfs.clamp(-55.0, 0.0) + 55.0) / 55.0).clamp(0.06, 1.0);
  }

  /// Checks whether microphone permission is granted.
  Future<bool> hasPermissions() async {
    if (kIsWeb) return true;
    if (defaultTargetPlatform != TargetPlatform.android &&
        defaultTargetPlatform != TargetPlatform.iOS) {
      return true;
    }
    try {
      final mic = await Permission.microphone.status;
      return mic.isGranted || mic.isLimited;
    } catch (_) {
      return true;
    }
  }

  /// Alias for hasPermissions()
  Future<bool> hasPermission() => hasPermissions();

  /// Checks whether microphone permission is permanently denied.
  Future<bool> isPermanentlyDenied() async {
    if (kIsWeb) return false;
    if (defaultTargetPlatform != TargetPlatform.android &&
        defaultTargetPlatform != TargetPlatform.iOS) {
      return false;
    }
    try {
      final mic = await Permission.microphone.status;
      return mic.isPermanentlyDenied;
    } catch (_) {
      return false;
    }
  }

  /// Requests microphone permission natively.
  Future<bool> requestPermissions() async {
    if (kIsWeb) return true;
    if (defaultTargetPlatform != TargetPlatform.android &&
        defaultTargetPlatform != TargetPlatform.iOS) {
      return true;
    }
    try {
      final status = await Permission.microphone.request();
      return status.isGranted || status.isLimited;
    } catch (_) {
      return true;
    }
  }

  /// Starts voice recording with optional real-time server transcription via PCM stream,
  /// automatically falling back to hardware AAC/WAV file encoders if needed.
  Future<bool> startRecording({
    bool? enableLiveTranscript,
    String? liveTranscriptLang,
  }) async {
    if (_disposed) return false;
    if (_disposed) return false;
    if (_isRecording) return true;
    final int opGen = ++_startGen;

    try {
      _errorMessage = null;
      _isPreview = false;
      _previewResult = null;
      _isStreamingMode = false;
      await _liveStt.cancel();
      if (_disposed || opGen != _startGen) return false;

      final ok = await hasPermissions();
      if (_disposed || opGen != _startGen) return false;
      if (!ok) {
        final granted = await requestPermissions();
        if (_disposed || opGen != _startGen) return false;
        if (!granted) {
          _errorMessage = 'Microphone permission denied';
          _safeNotify();
          return false;
        }
      }

      final dir = await getTemporaryDirectory();
      if (_disposed || opGen != _startGen) return false;
      final timestamp = DateTime.now().millisecondsSinceEpoch;
      final resolvedInput = await AudioInputConfigService.resolveRecordInput(
        recorder: _recorder,
      );
      if (_disposed || opGen != _startGen) return false;

      final wantLive = !kIsWeb &&
          (enableLiveTranscript ?? SettingsService().liveVoiceTranscription);

      bool started = false;
      if (wantLive) {
        started = await _tryStartStreamingRecording(
          dirPath: dir.path,
          timestamp: timestamp,
          lang: liveTranscriptLang,
          resolvedInput: resolvedInput,
          opGen: opGen,
        );
        if (_disposed || opGen != _startGen) {
          if (started) {
            await _cleanupStreamingResources(deleteFile: true);
            try {
              await _recorder.stop();
            } catch (_) {}
            _deleteTempFilesSync();
          }
          return false;
        }
      }

      if (!started) {
        // Multi-stage fallback chain for picky Android hardware MediaCodec encoders,
        // respecting user's selected microphone & Bluetooth HFP/SCO guard.
        final candidates = <({RecordConfig config, String ext})>[
          (
            config: AudioInputConfigService.buildRecordConfig(
              encoder: AudioEncoder.aacLc,
              bitRate: 96000,
              sampleRate: _streamHighQualitySampleRate,
              numChannels: 1,
              input: resolvedInput,
            ),
            ext: 'm4a',
          ),
          (
            config: AudioInputConfigService.buildRecordConfig(
              encoder: AudioEncoder.aacLc,
              bitRate: 96000,
              sampleRate: 44100,
              numChannels: 1,
              input: resolvedInput,
            ),
            ext: 'm4a',
          ),
          (
            config: AudioInputConfigService.buildRecordConfig(
              encoder: AudioEncoder.aacLc,
              bitRate: 64000,
              sampleRate: 44100,
              numChannels: 1,
              input: resolvedInput,
            ),
            ext: 'm4a',
          ),
          (
            config: AudioInputConfigService.buildRecordConfig(
              encoder: AudioEncoder.aacLc,
              bitRate: 64000,
              sampleRate: 16000,
              numChannels: 1,
              input: resolvedInput,
            ),
            ext: 'm4a',
          ),
          (
            config: AudioInputConfigService.buildRecordConfig(
              encoder: AudioEncoder.wav,
              sampleRate: _streamHighQualitySampleRate,
              numChannels: 1,
              input: resolvedInput,
            ),
            ext: 'wav',
          ),
          (
            config: AudioInputConfigService.buildRecordConfig(
              encoder: AudioEncoder.wav,
              sampleRate: _streamSttSampleRate,
              numChannels: 1,
              input: resolvedInput,
            ),
            ext: 'wav',
          ),
        ];

        Object? lastErr;
        for (final candidate in candidates) {
          if (_disposed || opGen != _startGen) return false;
          final candidatePath =
              '${dir.path}/voice_note_$timestamp.${candidate.ext}';
          try {
            if (kIsWeb) {
              _currentFilePath = '${dir.path}/voice_note_$timestamp.m4a';
              await _recorder.start(candidate.config, path: _currentFilePath!);
              if (_disposed || opGen != _startGen) {
                try {
                  await _recorder.stop();
                } catch (_) {}
                _deleteTempFilesSync();
                return false;
              }
              started = true;
              break;
            }
            final supported =
                await _recorder.isEncoderSupported(candidate.config.encoder);
            if (_disposed || opGen != _startGen) return false;
            if (!supported && candidate != candidates.last) continue;
            _currentFilePath = candidatePath;
            await _recorder.start(candidate.config, path: _currentFilePath!);
            if (_disposed || opGen != _startGen) {
              try {
                await _recorder.stop();
              } catch (_) {}
              _deleteTempFilesSync();
              return false;
            }
            started = true;
            break;
          } catch (err) {
            lastErr = err;
            debugPrint(
              '[VoiceNoteRecorderService] candidate ${candidate.config.encoder} (${candidate.config.bitRate}) failed: $err',
            );
            try {
              final f = File(candidatePath);
              if (f.existsSync()) f.deleteSync();
            } catch (_) {}
          }
        }

        if (_disposed || opGen != _startGen) {
          _deleteTempFilesSync();
          return false;
        }
        if (!started) {
          throw lastErr ??
              StateError('All audio recording configurations failed');
        }
      }

      if (_disposed || opGen != _startGen) {
        await _cleanupStreamingResources(deleteFile: true);
        _deleteTempFilesSync();
        return false;
      }

      _isRecording = true;
      _isPaused = false;
      _isLocked = false;
      _elapsed = Duration.zero;
      _stopwatch
        ..reset()
        ..start();
      _liveAmplitudes.clear();
      _allAmplitudes.clear();

      _startTimer();
      if (!_isStreamingMode) {
        _startAmplitudeSampling();
      }
      _safeNotify();
      return true;
    } catch (e) {
      if (_disposed || opGen != _startGen) return false;
      debugPrint('[VoiceNoteRecorderService] startRecording error: $e');
      _errorMessage = e.toString();
      _isRecording = false;
      _isStreamingMode = false;
      _stopwatch.stop();
      await _cleanupStreamingResources(deleteFile: true);
      if (_currentFilePath != null) {
        try {
          final file = File(_currentFilePath!);
          if (file.existsSync()) {
            file.deleteSync();
          }
        } catch (_) {}
        _currentFilePath = null;
      }
      _safeNotify();
      return false;
    }
  }

  Future<bool> _tryStartStreamingRecording({
    required String dirPath,
    required int timestamp,
    required ResolvedAudioInput resolvedInput,
    required int opGen,
    String? lang,
  }) async {
    final wavPath = '$dirPath/voice_note_$timestamp.wav';
    RandomAccessFile? raf;
    try {
      final supported =
          await _recorder.isEncoderSupported(AudioEncoder.pcm16bits);
      if (_disposed || opGen != _startGen || !supported) return false;

      // Capture at 48 kHz mono for crisp voice notes (backend compresses WAV -> 48kHz M4A),
      // while anti-alias downsampling 48kHz -> 16kHz in memory for Whisper live STT.
      const rateCandidates = <int>[
        _streamHighQualitySampleRate,
        44100,
        _streamSttSampleRate,
      ];

      Stream<Uint8List>? stream;
      int chosenRate = _streamHighQualitySampleRate;
      Object? lastStreamErr;
      for (final rate in rateCandidates) {
        if (_disposed || opGen != _startGen) return false;
        try {
          stream = await _recorder.startStream(
            AudioInputConfigService.buildRecordConfig(
              encoder: AudioEncoder.pcm16bits,
              sampleRate: rate,
              numChannels: _streamChannels,
              input: resolvedInput,
            ),
          );
          chosenRate = rate;
          break;
        } catch (err) {
          lastStreamErr = err;
          debugPrint(
            '[VoiceNoteRecorderService] PCM stream @ ${rate}Hz unavailable: $err',
          );
        }
      }
      if (_disposed || opGen != _startGen) {
        if (stream != null) {
          try {
            await _recorder.stop();
          } catch (_) {}
        }
        return false;
      }
      if (stream == null) {
        throw lastStreamErr ?? StateError('PCM stream unavailable');
      }

      _activeStreamSampleRate = chosenRate;
      _downsampleCarry = Uint8List(0);

      final wavFile = File(wavPath);
      raf = wavFile.openSync(mode: FileMode.write);
      raf.writeFromSync(buildWavHeader(0, sampleRate: _activeStreamSampleRate));

      _wavRaf = raf;
      _pcmBytesWritten = 0;
      _currentFilePath = wavPath;
      _isStreamingMode = true;
      _lastPcmAmpAt = DateTime.fromMillisecondsSinceEpoch(0);

      // Start server live STT session without blocking local audio capture.
      unawaited(_liveStt.start(lang: lang));

      _pcmSubscription = stream.listen(
        (Uint8List chunk) {
          if (!_isRecording || _isPaused || chunk.isEmpty) return;
          final activeRaf = _wavRaf;
          if (activeRaf != null) {
            try {
              activeRaf.writeFromSync(chunk);
              _pcmBytesWritten += chunk.length;
            } catch (e) {
              debugPrint('[VoiceNoteRecorderService] WAV write error: $e');
            }
          }

          // Feed 16 kHz mono PCM to live Whisper STT with phase-aligned carry buffer.
          if (_activeStreamSampleRate == _streamSttSampleRate) {
            _liveStt.addPcmChunk(chunk);
          } else {
            final Uint8List combined = _downsampleCarry.isEmpty
                ? chunk
                : Uint8List.fromList([..._downsampleCarry, ...chunk]);
            final int frameAlign =
                _activeStreamSampleRate == _streamSttSampleRate * 3 ? 6 : 2;
            final int usableBytes =
                (combined.length ~/ frameAlign) * frameAlign;
            if (usableBytes > 0) {
              final slice = Uint8List.sublistView(combined, 0, usableBytes);
              final downsampled = AudioInputConfigService.downsamplePcm16Mono(
                slice,
                fromSampleRate: _activeStreamSampleRate,
                toSampleRate: _streamSttSampleRate,
              );
              if (downsampled.isNotEmpty) {
                _liveStt.addPcmChunk(downsampled);
              }
            }
            _downsampleCarry = usableBytes < combined.length
                ? Uint8List.fromList(combined.sublist(usableBytes))
                : Uint8List(0);
          }

          final now = DateTime.now();
          final shouldUpdateRing =
              now.difference(_lastRingAmpAt).inMilliseconds >= 45;
          final shouldAppendWave =
              now.difference(_lastPcmAmpAt).inMilliseconds >= 90;
          if (shouldUpdateRing || shouldAppendWave) {
            final normalized = computePcmAmplitude(chunk);
            if (shouldUpdateRing) {
              _lastRingAmpAt = now;
              _setRingAmplitude(normalized);
            }
            if (shouldAppendWave) {
              _lastPcmAmpAt = now;
              _liveAmplitudes.add(normalized);
              if (_liveAmplitudes.length > 35) {
                _liveAmplitudes.removeAt(0);
              }
              _allAmplitudes.add(normalized);
              _safeNotify();
            }
          }
        },
        onError: (Object err) {
          debugPrint('[VoiceNoteRecorderService] PCM stream error: $err');
        },
      );
      return true;
    } catch (err) {
      debugPrint(
        '[VoiceNoteRecorderService] PCM startStream unavailable, falling back to file encoder: $err',
      );
      try {
        raf?.closeSync();
      } catch (_) {}
      try {
        final f = File(wavPath);
        if (f.existsSync()) f.deleteSync();
      } catch (_) {}
      if (_disposed || opGen != _startGen) return false;
      _wavRaf = null;
      _downsampleCarry = Uint8List(0);
      _isStreamingMode = false;
      _currentFilePath = null;
      await _liveStt.cancel();
      try {
        await _recorder.stop();
      } catch (_) {}
      return false;
    }
  }

  Future<String?> _finalizeStreamingFile() async {
    await _pcmSubscription?.cancel();
    _pcmSubscription = null;
    try {
      await _recorder.stop();
    } catch (_) {}

    final raf = _wavRaf;
    _wavRaf = null;
    final path = _currentFilePath;
    _currentFilePath = null;
    final int finalSampleRate = _activeStreamSampleRate;
    _downsampleCarry = Uint8List(0);
    _isStreamingMode = false;

    if (raf != null) {
      try {
        raf.setPositionSync(0);
        raf.writeFromSync(
          buildWavHeader(_pcmBytesWritten, sampleRate: finalSampleRate),
        );
        raf.flushSync();
        raf.closeSync();
      } catch (e) {
        debugPrint('[VoiceNoteRecorderService] WAV finalize error: $e');
        try {
          raf.closeSync();
        } catch (_) {}
      }
    }
    if (_pcmBytesWritten <= 0) {
      if (path != null) {
        try {
          final f = File(path);
          if (f.existsSync()) f.deleteSync();
        } catch (_) {}
      }
      return null;
    }
    return path;
  }

  Future<void> _cleanupStreamingResources({bool deleteFile = false}) async {
    await _pcmSubscription?.cancel();
    _pcmSubscription = null;
    final raf = _wavRaf;
    _wavRaf = null;
    if (raf != null) {
      try {
        raf.closeSync();
      } catch (_) {}
    }
    _pcmBytesWritten = 0;
    _isStreamingMode = false;
    if (deleteFile && _currentFilePath != null) {
      try {
        final f = File(_currentFilePath!);
        if (f.existsSync()) f.deleteSync();
      } catch (_) {}
    }
  }

  void _startTimer() {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(milliseconds: 50), (_) {
      if (_isRecording && !_isPaused) {
        _elapsed = _stopwatch.elapsed;
        _safeNotify();
      }
    });
  }

  void _startAmplitudeSampling() {
    _amplitudeSubscription?.cancel();
    _fileAmpSampleCount = 0;
    _amplitudeSubscription = _recorder
        .onAmplitudeChanged(const Duration(milliseconds: 50))
        .listen((amp) {
      if (!_isRecording || _isPaused) return;

      // Normalize dBFS (-55 dBFS to 0 dBFS) into 0.0 .. 1.0 range
      final raw = amp.current;
      final normalized = ((raw.clamp(-55.0, 0.0) + 55.0) / 55.0).clamp(0.06, 1.0);
      _setRingAmplitude(normalized);

      _fileAmpSampleCount++;
      if (_fileAmpSampleCount % 2 == 1) {
        _liveAmplitudes.add(normalized);
        if (_liveAmplitudes.length > 35) {
          _liveAmplitudes.removeAt(0);
        }

        _allAmplitudes.add(normalized);
        _safeNotify();
      }
    });
  }

  /// Sets whether the recording is locked in hands-free mode.
  void setLocked(bool locked) {
    if (_isLocked != locked) {
      _isLocked = locked;
      _safeNotify();
    }
  }

  /// Pauses the active recording (in locked mode).
  Future<void> pauseRecording() async {
    if (!_isRecording || _isPaused) return;
    try {
      if (!_isStreamingMode) {
        await _recorder.pause();
      }
      _stopwatch.stop();
      _elapsed = _stopwatch.elapsed;
      _isPaused = true;
      _setRingAmplitude(0.0);
      _safeNotify();
    } catch (e) {
      debugPrint('[VoiceNoteRecorderService] pauseRecording error: $e');
    }
  }

  /// Resumes the active recording.
  Future<void> resumeRecording() async {
    if (!_isRecording || !_isPaused) return;
    try {
      if (!_isStreamingMode) {
        await _recorder.resume();
      }
      _stopwatch.start();
      _isPaused = false;
      _safeNotify();
    } catch (e) {
      debugPrint('[VoiceNoteRecorderService] resumeRecording error: $e');
    }
  }

  /// Unified Telegram-style Pause = Preview: pauses capture, flushes a valid
  /// playable WAV snapshot so the user can listen/trim immediately, while keeping
  /// the audio stream & live STT session ready for seamless [resumeFromPausePreview].
  Future<VoiceRecordResult?> pauseToPreview() async {
    if (_isPreview && _previewResult != null) return _previewResult;
    if (!_isRecording) return null;

    if (!_isStreamingMode || _currentFilePath == null) {
      return stopForPreview();
    }

    try {
      _stopwatch.stop();
      _elapsed = _stopwatch.elapsed;
      _isPaused = true;
      _setRingAmplitude(0.0);

      // Flush updated 44-byte RIFF/WAVE header and close handle cleanly so
      // `just_audio` can open and seek the WAV file on Windows/mobile/desktop.
      final raf = _wavRaf;
      _wavRaf = null;
      if (raf != null) {
        try {
          raf.setPositionSync(0);
          raf.writeFromSync(
            buildWavHeader(_pcmBytesWritten, sampleRate: _activeStreamSampleRate),
          );
          raf.flushSync();
          raf.closeSync();
        } catch (e) {
          debugPrint('[VoiceNoteRecorderService] pauseToPreview WAV flush error: $e');
          try {
            raf.closeSync();
          } catch (_) {}
        }
      }

      final file = File(_currentFilePath!);
      if (!kIsWeb && (!file.existsSync() || file.lengthSync() <= 44)) {
        _safeNotify();
        return null;
      }

      final waveform = _generateWaveformSamples(_allAmplitudes, targetCount: 40);
      final transcript = _liveStt.combinedText.trim();
      final lang = _liveStt.detectedLanguage;
      _previewResult = VoiceRecordResult(
        file: file,
        duration: _elapsed,
        waveform: waveform,
        liveTranscript: transcript.isNotEmpty ? transcript : null,
        liveLanguage: lang.isNotEmpty ? lang : null,
        timedWords: _liveStt.timedWords,
      );
      _isPreview = true;
      _safeNotify();
      return _previewResult;
    } catch (e) {
      debugPrint('[VoiceNoteRecorderService] pauseToPreview error: $e');
      return stopForPreview();
    }
  }

  /// Resumes recording seamlessly from [pauseToPreview] into the exact same WAV
  /// file and live STT session without cuts.
  Future<bool> resumeFromPausePreview() async {
    if (!canResumeFromPreview) return false;
    try {
      final file = File(_currentFilePath!);
      final raf = file.openSync(mode: FileMode.append);
      raf.setPositionSync(44 + _pcmBytesWritten);
      _wavRaf = raf;
      _previewResult = null;
      _isPreview = false;
      _isPaused = false;
      _stopwatch.start();
      _safeNotify();
      return true;
    } catch (e) {
      debugPrint('[VoiceNoteRecorderService] resumeFromPausePreview error: $e');
      return false;
    }
  }

  /// Switches the live transcription language during recording or while paused.
  /// Returns `false` if on-device mode needs a language pack download first.
  Future<bool> switchLiveLanguage(String langCode) async {
    if (_liveStt.isConnected) {
      final switched = await _liveStt.switchLanguage(langCode);
      if (switched && _isPreview && _previewResult != null) {
        final txt = _liveStt.combinedText.trim();
        final lang = _liveStt.detectedLanguage;
        _previewResult = VoiceRecordResult(
          file: _previewResult!.file,
          duration: _previewResult!.duration,
          waveform: _previewResult!.waveform,
          liveTranscript: txt.isNotEmpty ? txt : _previewResult!.liveTranscript,
          liveLanguage: lang.isNotEmpty ? lang : _previewResult!.liveLanguage,
          timedWords: _liveStt.timedWords,
        );
        _safeNotify();
      }
      return switched;
    }

    // Fallback when paused preview was already finalized in on-device mode.
    if (_isPreview && _previewResult != null && !kIsWeb) {
      final res = await VoiceTranscriptionCoordinator.instance
          .transcribeLocalFileOnDevice(
        filePath: _previewResult!.file.path,
        forceLanguage: langCode,
      );
      if (res.ok) {
        _liveStt.replaceTranscriptOverride(
          text: res.text,
          language: res.language.isNotEmpty ? res.language : langCode,
          words: res.words,
        );
        _previewResult = VoiceRecordResult(
          file: _previewResult!.file,
          duration: _previewResult!.duration,
          waveform: _previewResult!.waveform,
          liveTranscript: res.text.trim().isNotEmpty ? res.text.trim() : null,
          liveLanguage: res.language.isNotEmpty ? res.language : langCode,
          timedWords: res.words,
        );
        _safeNotify();
        return true;
      }
    }
    return false;
  }

  /// Applies trim range `[startFrac, endFrac]` to a [VoiceRecordResult] (creating
  /// a frame-aligned trimmed WAV in a background isolate and slicing live text).
  Future<VoiceRecordResult> applyTrimToResult(
    VoiceRecordResult source, {
    required double startFrac,
    required double endFrac,
    String? manualTranscriptOverride,
  }) async {
    final bool needsTrim = !kIsWeb &&
        (startFrac > 0.005 || endFrac < 0.995) &&
        source.file.path.toLowerCase().endsWith('.wav');
    final double totalSec = source.duration.inMilliseconds / 1000.0;
    final double trimStartSec = totalSec * startFrac;
    final double trimEndSec = totalSec * endFrac;

    String? finalTranscript = manualTranscriptOverride?.trim();
    if (finalTranscript == null) {
      if (source.timedWords.isNotEmpty && needsTrim) {
        final sliced = joinSttTimedWords(
          source.timedWords,
          trimStartSec: trimStartSec,
          trimEndSec: trimEndSec,
        );
        finalTranscript = sliced.isNotEmpty ? sliced : source.liveTranscript;
      } else {
        finalTranscript = source.liveTranscript;
      }
    }

    if (!needsTrim) {
      return VoiceRecordResult(
        file: source.file,
        duration: source.duration,
        waveform: source.waveform,
        liveTranscript:
            (finalTranscript != null && finalTranscript.isNotEmpty)
                ? finalTranscript
                : null,
        liveLanguage: source.liveLanguage,
        timedWords: source.timedWords,
      );
    }

    final trimmed = await trimWavFile(
      src: source.file,
      startFrac: startFrac,
      endFrac: endFrac,
      targetBars: 40,
    );
    try {
      if (source.file.existsSync() && source.file.path != trimmed.file.path) {
        source.file.deleteSync();
      }
    } catch (_) {}
    return VoiceRecordResult(
      file: trimmed.file,
      duration: trimmed.duration,
      waveform: trimmed.waveform,
      liveTranscript: (finalTranscript != null && finalTranscript.isNotEmpty)
          ? finalTranscript
          : null,
      liveLanguage: source.liveLanguage,
      timedWords: source.timedWords,
    );
  }

  /// Stops recording into preview state (keeping the overlay open in locked mode).
  Future<VoiceRecordResult?> stopForPreview() async {
    if (_isPreview && _previewResult != null) return _previewResult;
    if (!_isRecording) return null;

    final int opGen = ++_startGen;
    _stopwatch.stop();
    _elapsed = _stopwatch.elapsed;
    _timer?.cancel();
    _timer = null;
    await _amplitudeSubscription?.cancel();
    _amplitudeSubscription = null;
    _setRingAmplitude(0.0);
    if (_disposed || opGen != _startGen) return null;

    try {
      final wasStreaming = _isStreamingMode;
      _isRecording = false;
      _isPaused = false;

      String? path;
      if (wasStreaming) {
        path = await _finalizeStreamingFile();
      } else {
        final recordedPath = await _recorder.stop();
        path = recordedPath ?? _currentFilePath;
        _currentFilePath = null;
      }
      if (_disposed || opGen != _startGen) {
        if (path != null && !kIsWeb) {
          try {
            final f = File(path);
            if (f.existsSync()) f.deleteSync();
          } catch (_) {}
        }
        return null;
      }

      final transcript = wasStreaming
          ? await _liveStt.finish(timeout: const Duration(milliseconds: 700))
          : '';
      if (_disposed || opGen != _startGen) {
        if (path != null && !kIsWeb) {
          try {
            final f = File(path);
            if (f.existsSync()) f.deleteSync();
          } catch (_) {}
        }
        return null;
      }

      if (path == null) {
        _safeNotify();
        return null;
      }

      final file = File(path);
      if (!kIsWeb && (!await file.exists() || await file.length() == 0)) {
        _safeNotify();
        return null;
      }
      if (_disposed || opGen != _startGen) {
        if (!kIsWeb) {
          try {
            if (file.existsSync()) file.deleteSync();
          } catch (_) {}
        }
        return null;
      }

      final duration = _elapsed;
      final waveform = _generateWaveformSamples(_allAmplitudes, targetCount: 40);
      final liveLang = _liveStt.detectedLanguage;
      _previewResult = VoiceRecordResult(
        file: file,
        duration: duration,
        waveform: waveform,
        liveTranscript: transcript.isNotEmpty ? transcript : null,
        liveLanguage: liveLang.isNotEmpty ? liveLang : null,
        timedWords: _liveStt.timedWords,
      );
      _isPreview = true;
      _safeNotify();
      return _previewResult;
    } catch (e) {
      debugPrint('[VoiceNoteRecorderService] stopForPreview error: $e');
      if (!_disposed && opGen == _startGen) {
        _isRecording = false;
        _currentFilePath = null;
        await _liveStt.cancel();
        _safeNotify();
      }
      return null;
    }
  }

  /// Stops recording and returns the file, duration, sampled waveform, and optional live transcript.
  Future<VoiceRecordResult?> stopRecording() async {
    // Handle sending from unified paused streaming preview (recorder is still open in background).
    if (_isPreview && _isRecording && _isStreamingMode) {
      final preview = _previewResult;
      _previewResult = null;
      _isPreview = false;
      _isRecording = false;
      _isPaused = false;
      _isLocked = false;
      _timer?.cancel();
      _timer = null;
      _setRingAmplitude(0.0);

      await _pcmSubscription?.cancel();
      _pcmSubscription = null;
      try {
        await _recorder.stop();
      } catch (_) {}
      final path = _currentFilePath ?? preview?.file.path;
      _currentFilePath = null;
      _isStreamingMode = false;
      _downsampleCarry = Uint8List(0);

      final transcript =
          await _liveStt.finish(timeout: const Duration(milliseconds: 500));
      final lang = _liveStt.detectedLanguage;
      final words = _liveStt.timedWords;
      await _liveStt.cancel();
      _safeNotify();

      if (path == null) return null;
      final file = File(path);
      if (!kIsWeb && (!await file.exists() || await file.length() == 0)) {
        return null;
      }
      final effectiveTranscript = transcript.trim().isNotEmpty
          ? transcript.trim()
          : preview?.liveTranscript;
      return VoiceRecordResult(
        file: file,
        duration: preview?.duration ?? _elapsed,
        waveform: preview?.waveform ??
            _generateWaveformSamples(_allAmplitudes, targetCount: 40),
        liveTranscript: effectiveTranscript,
        liveLanguage: lang.isNotEmpty ? lang : preview?.liveLanguage,
        timedWords: words.isNotEmpty ? words : (preview?.timedWords ?? const []),
      );
    }

    if (_isPreview && _previewResult != null) {
      final res = _previewResult;
      _previewResult = null;
      _isPreview = false;
      _isLocked = false;
      await _liveStt.cancel();
      _safeNotify();
      return res;
    }
    if (!_isRecording) return null;

    _stopwatch.stop();
    _elapsed = _stopwatch.elapsed;
    _timer?.cancel();
    _timer = null;
    await _amplitudeSubscription?.cancel();
    _amplitudeSubscription = null;
    _setRingAmplitude(0.0);

    try {
      final wasStreaming = _isStreamingMode;
      _isRecording = false;
      _isPaused = false;
      _isLocked = false;
      _isPreview = false;

      String? path;
      if (wasStreaming) {
        path = await _finalizeStreamingFile();
      } else {
        final recordedPath = await _recorder.stop();
        path = recordedPath ?? _currentFilePath;
        _currentFilePath = null;
      }

      final transcript = wasStreaming
          ? await _liveStt.finish(timeout: const Duration(milliseconds: 450))
          : '';
      final liveLang = wasStreaming ? _liveStt.detectedLanguage : '';
      final words = wasStreaming ? _liveStt.timedWords : const <SttTimedWord>[];
      await _liveStt.cancel();

      if (path == null) {
        _safeNotify();
        return null;
      }

      final file = File(path);
      if (!kIsWeb && (!await file.exists() || await file.length() == 0)) {
        _safeNotify();
        return null;
      }

      final duration = _elapsed;
      final waveform = _generateWaveformSamples(_allAmplitudes, targetCount: 40);

      _safeNotify();
      return VoiceRecordResult(
        file: file,
        duration: duration,
        waveform: waveform,
        liveTranscript: transcript.isNotEmpty ? transcript : null,
        liveLanguage: liveLang.isNotEmpty ? liveLang : null,
        timedWords: words,
      );
    } catch (e) {
      debugPrint('[VoiceNoteRecorderService] stopRecording error: $e');
      _isRecording = false;
      _currentFilePath = null;
      await _liveStt.cancel();
      _safeNotify();
      return null;
    }
  }

  /// Cancels recording and discards temporary file.
  Future<void> cancelRecording() async {
    _startGen++;
    _timer?.cancel();
    _timer = null;
    if (_disposed) {
      _deleteTempFilesSync();
      return;
    }
    await _amplitudeSubscription?.cancel();
    _amplitudeSubscription = null;
    if (_disposed) {
      _deleteTempFilesSync();
      return;
    }
    final wasStreaming = _isStreamingMode;
    await _cleanupStreamingResources(deleteFile: false);
    if (_disposed) {
      _deleteTempFilesSync();
      return;
    }
    try {
      await _liveStt.cancel();
    } catch (_) {}

    if (!_disposed && (_isRecording || wasStreaming)) {
      try {
        await _recorder.stop();
      } catch (_) {}
    }

    _deleteTempFilesSync();

    _isRecording = false;
    _isPaused = false;
    _isLocked = false;
    _elapsed = Duration.zero;
    _liveAmplitudes.clear();
    _allAmplitudes.clear();
    _setRingAmplitude(0.0);
    _safeNotify();
  }

  void _deleteTempFilesSync() {
    if (_previewResult != null && !kIsWeb) {
      try {
        if (_previewResult!.file.existsSync()) {
          _previewResult!.file.deleteSync();
        }
      } catch (_) {}
    }
    _previewResult = null;
    _isPreview = false;

    if (_currentFilePath != null) {
      try {
        final file = File(_currentFilePath!);
        if (file.existsSync()) {
          file.deleteSync();
        }
      } catch (_) {}
      _currentFilePath = null;
    }
  }

  /// Resamples recorded amplitudes into a fixed number of integer values (0..31).
  List<int> _generateWaveformSamples(List<double> raw, {int targetCount = 36}) {
    if (raw.isEmpty) {
      return List.filled(targetCount, 8);
    }

    final result = <int>[];
    if (raw.length <= targetCount) {
      // Upsample / duplicate
      for (int i = 0; i < targetCount; i++) {
        final idx = ((i / targetCount) * raw.length).floor().clamp(0, raw.length - 1);
        result.add((raw[idx] * 31).round().clamp(2, 31));
      }
    } else {
      // Downsample by averaging chunk windows
      final chunkSize = raw.length / targetCount;
      for (int i = 0; i < targetCount; i++) {
        final start = (i * chunkSize).floor();
        final end = math.min(((i + 1) * chunkSize).ceil(), raw.length);
        double sum = 0.0;
        int count = 0;
        for (int j = start; j < end; j++) {
          sum += raw[j];
          count++;
        }
        final avg = count > 0 ? (sum / count) : 0.2;
        result.add((avg * 31).round().clamp(2, 31));
      }
    }
    return result;
  }

  @override
  void dispose() {
    _disposed = true;
    _startGen++;
    _liveStt.removeListener(_onLiveSttChanged);
    _timer?.cancel();
    _timer = null;
    _amplitudeSubscription?.cancel();
    _amplitudeSubscription = null;
    _pcmSubscription?.cancel();
    _pcmSubscription = null;
    final raf = _wavRaf;
    _wavRaf = null;
    if (raf != null) {
      try {
        raf.closeSync();
      } catch (_) {}
    }
    if (_isRecording || _isStreamingMode) {
      _isRecording = false;
      _isStreamingMode = false;
      try {
        _recorder.stop();
      } catch (_) {}
    }
    _deleteTempFilesSync();
    _liveStt.dispose();
    _currentAmplitudeNotifier.dispose();
    try {
      _recorder.dispose();
    } catch (_) {}
    super.dispose();
  }
}
