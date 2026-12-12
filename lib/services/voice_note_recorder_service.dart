import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:record/record.dart';
import 'audio_input_config_service.dart';
import 'live_stt_service.dart';
import 'settings_service.dart';

/// Result data of a completed voice recording.
class VoiceRecordResult {
  final File file;
  final Duration duration;
  final List<int> waveform;
  final String? liveTranscript;

  VoiceRecordResult({
    required this.file,
    required this.duration,
    required this.waveform,
    this.liveTranscript,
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
  bool get isLiveTranscriptConnecting => _liveStt.isConnecting;
  bool get isLiveTranscriptConnected => _liveStt.isConnected;
  bool get isLiveTranscriptActive => _liveStt.isActive;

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
    _timer = Timer.periodic(const Duration(milliseconds: 200), (_) {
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
      final waveform = _generateWaveformSamples(_allAmplitudes, targetCount: 36);
      _previewResult = VoiceRecordResult(
        file: file,
        duration: duration,
        waveform: waveform,
        liveTranscript: transcript.isNotEmpty ? transcript : null,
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
      final waveform = _generateWaveformSamples(_allAmplitudes, targetCount: 36);

      _safeNotify();
      return VoiceRecordResult(
        file: file,
        duration: duration,
        waveform: waveform,
        liveTranscript: transcript.isNotEmpty ? transcript : null,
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
