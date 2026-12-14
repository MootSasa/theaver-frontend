import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:record/record.dart';
import 'audio_input_config_service.dart';

/// Cross-platform service for recording Theaver circular video notes.
/// Uses [camera_windows] on Windows for native direct recording, and [flutter_webrtc] on other platforms.
class VideoNoteRecorderService with ChangeNotifier {
  static final Map<String, List<String>> _multiSegmentsByPrimaryPath = {};
  static final Map<String, ({int startMs, int endMs})> _pendingTrimRangeByPath =
      {};

  /// Retrieves and removes any multi-segment file paths associated with a recorded primary video note file.
  static List<String>? takeRecordedSegments(String primaryPath) {
    return _multiSegmentsByPrimaryPath.remove(primaryPath);
  }

  /// Retrieves and removes any pending server-side trim range attached to [path]
  /// when local client trimming was unavailable (e.g. Web, multi-segment, or Hot Restart).
  static ({int startMs, int endMs})? takePendingTrimRange(String path) {
    return _pendingTrimRangeByPath.remove(path);
  }

  /// Peeks at any pending server-side trim range attached to [path].
  static ({int startMs, int endMs})? peekPendingTrimRange(String path) {
    return _pendingTrimRangeByPath[path];
  }

  /// Transfers a pending server-side trim range when a recorded video file is
  /// staged into an outbox path.
  static bool remapPendingTrimRange(String oldPath, String newPath) {
    final range = _pendingTrimRangeByPath.remove(oldPath);
    if (range == null) return false;
    _pendingTrimRangeByPath[newPath] = range;
    return true;
  }

  /// Deletes a primary recorded video file along with any multi-segment files
  /// registered for it. Safe to call repeatedly or from any lifecycle cleanup.
  static void deleteRecordedFileWithSegments(File? file) {
    if (file == null || kIsWeb) return;
    _pendingTrimRangeByPath.remove(file.path);
    final segments = takeRecordedSegments(file.path);
    if (segments != null) {
      for (final segPath in segments) {
        try {
          final segFile = File(segPath);
          if (segFile.existsSync()) segFile.deleteSync();
        } catch (_) {}
      }
    }
    try {
      if (file.existsSync()) file.deleteSync();
    } catch (_) {}
  }

  /// Peeks at any multi-segment file paths associated with a recorded primary video note file.
  static List<String>? peekRecordedSegments(String primaryPath) {
    return _multiSegmentsByPrimaryPath[primaryPath];
  }

  /// Transfers multi-segment registration when a recorded primary video file is
  /// staged into an outbox path, returning `true` when multiple segments exist.
  static bool remapRecordedSegments(String oldPrimaryPath, String newPrimaryPath) {
    final segments = _multiSegmentsByPrimaryPath.remove(oldPrimaryPath);
    if (segments == null || segments.length <= 1) return false;
    final remapped = <String>[
      newPrimaryPath,
      ...segments.skip(1),
    ];
    _multiSegmentsByPrimaryPath[newPrimaryPath] = remapped;
    return true;
  }

  RTCVideoRenderer? _renderer;
  MediaStream? _stream;
  MediaRecorder? _recorder;
  CameraController? _cameraController;
  List<CameraDescription> _availableCameras = [];
  final List<String> _recordedSegments = [];
  final Stopwatch _stopwatch = Stopwatch();
  Timer? _timer;
  String? _currentFilePath;

  bool _isInitialized = false;
  bool _isRecording = false;
  bool _isPaused = false;
  bool _isPreview = false;
  File? _previewFile;
  bool _isFrontCamera = true;
  Duration _elapsed = Duration.zero;
  String? _errorMessage;
  double _zoomLevel = 1.0;
  double _minHardwareZoom = 1.0;
  double _maxHardwareZoom = 1.0;
  bool _hardwareZoomActive = false;
  double? _pendingHardwareZoom;
  bool _hardwareZoomInFlight = false;
  int _hardwareZoomQueueGen = 0;
  double? _lastAppliedHardwareZoom;
  bool _disposed = false;
  int _startGen = 0;

  @override
  void notifyListeners() {
    if (_disposed) return;
    super.notifyListeners();
  }

  RTCVideoRenderer? get renderer => _renderer;
  CameraController? get cameraController => _cameraController;
  bool get isCameraController => _cameraController != null;
  bool get isInitialized => _isInitialized;
  bool get isRecording => _isRecording;
  bool get isPaused => _isPaused;
  bool get isPreview => _isPreview;
  File? get previewFile => _previewFile;
  bool get isFrontCamera => _isFrontCamera;
  Duration get elapsed => _isRecording ? _stopwatch.elapsed : _elapsed;
  String? get errorMessage => _errorMessage;
  String? get currentFilePath => _currentFilePath;
  double get zoomLevel => _zoomLevel;
  bool get isHardwareZoomActive => _hardwareZoomActive;
  double get maxSupportedZoom =>
      _hardwareZoomActive ? math.min(3.0, _maxHardwareZoom) : 3.0;

  /// Sets the zoom level within supported hardware or digital zoom range.
  Future<void> setZoom(double zoom, {bool notify = true}) async {
    final maxZ = maxSupportedZoom > 1.0 ? maxSupportedZoom : 1.0;
    _zoomLevel = zoom.clamp(1.0, maxZ);
    if (notify) {
      notifyListeners();
    }
    final ctrl = _cameraController;
    if (ctrl != null &&
        ctrl.value.isInitialized &&
        _hardwareZoomActive) {
      _pendingHardwareZoom =
          _zoomLevel.clamp(_minHardwareZoom, _maxHardwareZoom);
      if (!_hardwareZoomInFlight) {
        await _drainHardwareZoomQueue();
      }
    }
  }

  Future<void> _drainHardwareZoomQueue() async {
    if (_hardwareZoomInFlight) return;
    final int queueGen = _hardwareZoomQueueGen;
    _hardwareZoomInFlight = true;
    try {
      while (!_disposed &&
          queueGen == _hardwareZoomQueueGen &&
          _pendingHardwareZoom != null) {
        final double target = _pendingHardwareZoom!;
        _pendingHardwareZoom = null;
        final ctrl = _cameraController;
        if (ctrl == null || !ctrl.value.isInitialized || !_hardwareZoomActive) {
          break;
        }
        if (_lastAppliedHardwareZoom != null &&
            (target - _lastAppliedHardwareZoom!).abs() < 0.004) {
          continue;
        }
        try {
          await ctrl.setZoomLevel(target);
          if (_disposed ||
              queueGen != _hardwareZoomQueueGen ||
              !identical(ctrl, _cameraController) ||
              !_hardwareZoomActive) {
            break;
          }
          _lastAppliedHardwareZoom = target;
        } catch (_) {
          if (_disposed ||
              queueGen != _hardwareZoomQueueGen ||
              !identical(ctrl, _cameraController)) {
            break;
          }
          // Fallback to single digital zoom if hardware zoom fails mid-session
          _hardwareZoomActive = false;
          _pendingHardwareZoom = null;
          _lastAppliedHardwareZoom = null;
          notifyListeners();
          break;
        }
      }
    } finally {
      if (queueGen == _hardwareZoomQueueGen) {
        _hardwareZoomInFlight = false;
      }
    }
  }

  /// Checks whether both camera and microphone permissions are currently granted.
  Future<bool> hasPermissions() async {
    if (kIsWeb) return true;
    if (defaultTargetPlatform != TargetPlatform.android &&
        defaultTargetPlatform != TargetPlatform.iOS) {
      return true;
    }
    try {
      final cam = await Permission.camera.status;
      final mic = await Permission.microphone.status;
      return (cam.isGranted || cam.isLimited) &&
          (mic.isGranted || mic.isLimited);
    } catch (_) {
      return true;
    }
  }

  /// Checks whether either camera or microphone permission is permanently denied.
  Future<bool> isPermanentlyDenied() async {
    if (kIsWeb) return false;
    if (defaultTargetPlatform != TargetPlatform.android &&
        defaultTargetPlatform != TargetPlatform.iOS) {
      return false;
    }
    try {
      final cam = await Permission.camera.status;
      final mic = await Permission.microphone.status;
      return cam.isPermanentlyDenied || mic.isPermanentlyDenied;
    } catch (_) {
      return false;
    }
  }

  /// Requests camera and microphone permissions together in a single native request dialog batch.
  Future<bool> requestPermissions() async {
    if (kIsWeb) return true;
    if (defaultTargetPlatform != TargetPlatform.android &&
        defaultTargetPlatform != TargetPlatform.iOS) {
      return true;
    }

    try {
      final statuses = await [
        Permission.camera,
        Permission.microphone,
      ].request();

      final cam = statuses[Permission.camera];
      final mic = statuses[Permission.microphone];

      final camOk = cam?.isGranted == true || cam?.isLimited == true;
      final micOk = mic?.isGranted == true || mic?.isLimited == true;

      return camOk && micOk;
    } catch (_) {
      return true;
    }
  }

  /// Request permissions and initialize live camera preview stream
  Future<bool> initialize({int? opGen}) async {
    bool isStale() => _disposed || (opGen != null && opGen != _startGen);
    if (isStale()) return false;
    if (_isInitialized && (_renderer != null || _cameraController != null)) {
      return true;
    }

    RTCVideoRenderer? localRenderer;
    try {
      _errorMessage = null;

      final ok = await requestPermissions();
      if (isStale()) return false;
      if (!ok) {
        _errorMessage = 'permission_denied';
        notifyListeners();
        return false;
      }

      if (!kIsWeb &&
          (defaultTargetPlatform == TargetPlatform.windows ||
           defaultTargetPlatform == TargetPlatform.android ||
           defaultTargetPlatform == TargetPlatform.iOS)) {
        try {
          final cameras = await availableCameras();
          if (isStale()) return false;
          _availableCameras = cameras;
          if (_availableCameras.isNotEmpty) {
            final cam = _availableCameras.firstWhere(
              (c) => _isFrontCamera
                  ? c.lensDirection == CameraLensDirection.front
                  : c.lensDirection == CameraLensDirection.back,
              orElse: () => _availableCameras.first,
            );
            final initialized =
                await _initCameraControllerWithFallback(cam, opGen: opGen);
            if (isStale()) {
              if (_disposed) await _cleanupStream();
              return false;
            }
            if (initialized) {
              _isInitialized = true;
              notifyListeners();
              return true;
            }
          } else if (defaultTargetPlatform == TargetPlatform.windows) {
            _errorMessage = 'No camera available';
            notifyListeners();
            return false;
          }
        } catch (e) {
          if (isStale()) return false;
          debugPrint('VideoNoteRecorderService: CameraController init failed, fallback: $e');
          _cameraController?.dispose();
          _cameraController = null;
          if (defaultTargetPlatform == TargetPlatform.windows) {
            _errorMessage = e.toString();
            notifyListeners();
            return false;
          }
        }
      }

      final renderer = RTCVideoRenderer();
      localRenderer = renderer;
      await renderer.initialize();
      if (isStale()) {
        try {
          await renderer.dispose();
        } catch (_) {}
        return false;
      }

      final stream = await _acquireStream(opGen: opGen);
      if (isStale() || stream == null) {
        if (stream != null) {
          for (final track in stream.getTracks()) {
            try {
              track.stop();
            } catch (_) {}
          }
          try {
            await stream.dispose();
          } catch (_) {}
        }
        try {
          await renderer.dispose();
        } catch (_) {}
        return false;
      }

      localRenderer = null;
      _renderer?.dispose();
      _renderer = renderer;
      _stream = stream;
      renderer.srcObject = stream;

      _isInitialized = true;
      notifyListeners();
      return true;
    } catch (e) {
      if (localRenderer != null) {
        try {
          await localRenderer.dispose();
        } catch (_) {}
      }
      if (isStale()) return false;
      debugPrint('VideoNoteRecorderService: Failed to initialize: $e');
      final errorStr = e.toString().toLowerCase();
      if (errorStr.contains('permission') ||
          errorStr.contains('notallowed') ||
          errorStr.contains('denied')) {
        _errorMessage = 'permission_denied';
      } else {
        _errorMessage = e.toString();
      }
      await _cleanupStream();
      notifyListeners();
      return false;
    }
  }

  /// Brief warm-up wait after switching camera sensors so the new sensor pushes
  /// its first auto-exposed frames into the reused GPU texture before the UI
  /// clears the flip blur overlay.
  static const Duration _kFlipSensorSettleDelay = Duration(milliseconds: 140);

  /// Whether the current platform supports in-place camera switching via
  /// [CameraController.setDescription] while a persistent recording is active
  /// (keeping the same GPU surface texture and audio stream alive so no black
  /// flash or audio gap occurs).
  static bool supportsSeamlessRecordingFlip({
    TargetPlatform? platformOverride,
    bool isWebOverride = kIsWeb,
  }) {
    if (isWebOverride) return false;
    final platform = platformOverride ?? defaultTargetPlatform;
    return platform == TargetPlatform.android || platform == TargetPlatform.iOS;
  }

  /// Attempts an in-place camera switch using [CameraController.setDescription]
  /// while a persistent recording is active. Returns `true` when the switch
  /// succeeded without disposing the controller or stopping the recording, or
  /// `false` when the caller should fall back to segment-split reinitialization.
  @visibleForTesting
  static Future<bool> trySeamlessCameraSwitch(
    CameraController ctrl,
    CameraDescription nextCam, {
    TargetPlatform? platformOverride,
    bool isWebOverride = kIsWeb,
  }) async {
    if (!supportsSeamlessRecordingFlip(
      platformOverride: platformOverride,
      isWebOverride: isWebOverride,
    )) {
      return false;
    }
    if (!ctrl.value.isInitialized || !ctrl.value.isRecordingVideo) {
      return false;
    }
    try {
      await ctrl.setDescription(nextCam);
      return true;
    } catch (e) {
      debugPrint(
        'VideoNoteRecorderService: seamless setDescription switch failed, '
        'falling back to segment reinit: $e',
      );
      return false;
    }
  }

  /// Configures capture orientation after [CameraController.initialize] so recorded
  /// video notes follow the live display orientation instead of forcing portrait.
  ///
  /// On Android (`camera_android_camerax`), `VideoCapture` is created without an
  /// explicit `targetRotation` (so CameraX defaults to `Surface.ROTATION_0`), and
  /// `startVideoCapturing()` only applies `deviceOrientationManager.getDefaultDisplayRotation()`
  /// when `!captureOrientationLocked && shouldSetDefaultRotation`. Calling
  /// `lockCaptureOrientation()` (using the controller's current `deviceOrientation`)
  /// immediately followed by `unlockCaptureOrientation()` flips
  /// `shouldSetDefaultRotation` to `true` while leaving capture unlocked, ensuring
  /// `startVideoCapturing()` always syncs `VideoCapture` to the real display rotation
  /// on phones, portrait-natural tablets, and landscape-natural tablets alike.
  ///
  /// On iOS (`camera_avfoundation`), leaving capture orientation unlocked lets
  /// `AVCaptureConnection.videoOrientation` track the live device orientation directly.
  @visibleForTesting
  static Future<void> configureMobileCaptureOrientation(
    CameraController ctrl, {
    TargetPlatform? platformOverride,
    bool isWebOverride = kIsWeb,
  }) async {
    if (isWebOverride) return;
    final platform = platformOverride ?? defaultTargetPlatform;
    if (platform != TargetPlatform.android) {
      return;
    }
    try {
      await ctrl.lockCaptureOrientation();
    } catch (_) {}
    try {
      await ctrl.unlockCaptureOrientation();
    } catch (_) {}
  }

  /// Initializes [CameraController] trying multiple [ResolutionPreset]s (`high` -> `medium` -> `low`)
  /// and synchronizes capture orientation to the live display orientation on mobile so
  /// phones and tablets record upright video notes in both portrait and landscape.
  Future<bool> _initCameraControllerWithFallback(
    CameraDescription cam, {
    List<ResolutionPreset> presets = const [
      ResolutionPreset.high,
      ResolutionPreset.medium,
      ResolutionPreset.low,
    ],
    int? opGen,
  }) async {
    for (final preset in presets) {
      CameraController? ctrl;
      try {
        ctrl = CameraController(
          cam,
          preset,
          enableAudio: true,
        );
        await ctrl.initialize();
        if (_disposed || (opGen != null && opGen != _startGen)) {
          try {
            await ctrl.dispose();
          } catch (_) {}
          return false;
        }
        await configureMobileCaptureOrientation(ctrl);
        if (_disposed || (opGen != null && opGen != _startGen)) {
          try {
            await ctrl.dispose();
          } catch (_) {}
          return false;
        }
        double minZ = 1.0;
        double maxZ = 1.0;
        bool hwZoom = false;
        try {
          minZ = await ctrl.getMinZoomLevel();
          maxZ = await ctrl.getMaxZoomLevel();
          hwZoom = maxZ > 1.05;
        } catch (_) {
          minZ = 1.0;
          maxZ = 1.0;
          hwZoom = false;
        }
        if (_disposed || (opGen != null && opGen != _startGen)) {
          try {
            await ctrl.dispose();
          } catch (_) {}
          return false;
        }
        _minHardwareZoom = minZ;
        _maxHardwareZoom = maxZ;
        _hardwareZoomActive = hwZoom;
        _hardwareZoomQueueGen++;
        _pendingHardwareZoom = null;
        _hardwareZoomInFlight = false;
        _lastAppliedHardwareZoom = null;
        _cameraController = ctrl;
        return true;
      } catch (e) {
        debugPrint(
            'VideoNoteRecorderService: CameraController preset $preset failed: $e');
        try {
          await ctrl?.dispose();
        } catch (_) {}
      }
    }
    _cameraController = null;
    return false;
  }

  /// Ensures any file returned by `CameraController.stopVideoRecording()` (which on Android
  /// often ends with `.temp`, e.g. `REC12345.temp`) is renamed to a clean `video_note_*.mp4` path.
  Future<String> _normalizeRecordedSegmentPath(String rawPath) async {
    try {
      final rawFile = File(rawPath);
      if (!await rawFile.exists()) return rawPath;
      final dir = await getTemporaryDirectory();
      final ts = DateTime.now().millisecondsSinceEpoch;
      final segIdx = _recordedSegments.length;
      final targetPath = '${dir.path}/video_note_${ts}_seg$segIdx.mp4';
      try {
        final moved = await rawFile.rename(targetPath);
        return moved.path;
      } catch (_) {
        final copied = await rawFile.copy(targetPath);
        try {
          await rawFile.delete();
        } catch (_) {}
        return copied.path;
      }
    } catch (_) {
      return rawPath;
    }
  }

  Future<MediaStream?> _acquireStream({int? opGen}) async {
    MediaStream stream;
    try {
      final mediaConstraints = <String, dynamic>{
        'audio': false,
        'video': {
          'mandatory': {
            'minWidth': '640',
            'minHeight': '480',
            'minFrameRate': '30',
          },
          'facingMode': _isFrontCamera ? 'user' : 'environment',
          'optional': [],
        },
      };
      stream = await navigator.mediaDevices.getUserMedia(mediaConstraints);
    } catch (e) {
      if (_disposed || (opGen != null && opGen != _startGen)) return null;
      debugPrint(
          'VideoNoteRecorderService: Failed with mandatory constraints, retrying basic: $e');
      final fallbackConstraints = <String, dynamic>{
        'audio': false,
        'video': {
          'facingMode': _isFrontCamera ? 'user' : 'environment',
        },
      };
      stream = await navigator.mediaDevices.getUserMedia(fallbackConstraints);
    }
    if (_disposed || (opGen != null && opGen != _startGen)) {
      for (final track in stream.getTracks()) {
        try {
          track.stop();
        } catch (_) {}
      }
      try {
        await stream.dispose();
      } catch (_) {}
      return null;
    }
    return stream;
  }

  AudioRecorder? _audioRecorder;
  String? _audioFilePath;

  /// Start recording video note to a local file (no 60s limit)
  Future<bool> startRecording() async {
    if (_disposed) return false;
    final int opGen = ++_startGen;
    if (!_isInitialized || (_stream == null && _cameraController == null)) {
      final ok = await initialize(opGen: opGen);
      if (_disposed) {
        if (ok) await _cleanupStream();
        return false;
      }
      if (!ok || opGen != _startGen) {
        return false;
      }
    }

    try {
      _isPaused = false;
      _isPreview = false;
      _previewFile = null;
      _recordedSegments.clear();
      final tempDir = await getTemporaryDirectory();
      if (_disposed || opGen != _startGen) return false;
      const extension = kIsWeb ? 'webm' : 'mp4';
      _currentFilePath =
          '${tempDir.path}/video_note_${DateTime.now().millisecondsSinceEpoch}.$extension';

      // 1. CameraController path (hardware encoded MP4 with synchronized audio)
      if (_cameraController != null && _cameraController!.value.isInitialized) {
        try {
          await _cameraController!.startVideoRecording(
            enablePersistentRecording: true,
          );
        } catch (startErr) {
          if (_disposed || opGen != _startGen) return false;
          debugPrint(
              'VideoNoteRecorderService: startVideoRecording failed on current preset, retrying lower preset: $startErr');
          final cam = _cameraController!.description;
          try {
            await _cameraController!.dispose();
          } catch (_) {}
          _cameraController = null;
          final reinit = await _initCameraControllerWithFallback(
            cam,
            presets: const [ResolutionPreset.medium, ResolutionPreset.low],
            opGen: opGen,
          );
          if (_disposed) {
            await _cleanupStream();
            return false;
          }
          if (opGen != _startGen) return false;
          if (reinit && _cameraController != null) {
            await _cameraController!.startVideoRecording(
              enablePersistentRecording: true,
            );
          } else {
            rethrow;
          }
        }
        if (_disposed || opGen != _startGen) {
          try {
            if (_cameraController != null &&
                _cameraController!.value.isRecordingVideo) {
              final xf = await _cameraController!.stopVideoRecording();
              final f = File(xf.path);
              if (f.existsSync()) f.deleteSync();
            }
          } catch (_) {}
          return false;
        }
        _isRecording = true;
        _elapsed = Duration.zero;
        _stopwatch
          ..reset()
          ..start();

        _timer?.cancel();
        _timer = Timer.periodic(const Duration(milliseconds: 100), (t) {
          _elapsed = _stopwatch.elapsed;
          notifyListeners();
        });

        notifyListeners();
        return true;
      }

      // 2. WebRTC path (Android, iOS, macOS, Web)
      // Start parallel audio recording with package:record for clean 48 kHz AAC microphone recording,
      // respecting user's microphone choice and Bluetooth HFP/SCO guard.
      try {
        final audioRec = AudioRecorder();
        _audioRecorder = audioRec;
        final resolvedInput = await AudioInputConfigService.resolveRecordInput(
          recorder: audioRec,
        );
        if (_disposed || opGen != _startGen) {
          audioRec.dispose();
          if (identical(_audioRecorder, audioRec)) _audioRecorder = null;
          return false;
        }
        _audioFilePath =
            '${tempDir.path}/audio_note_${DateTime.now().millisecondsSinceEpoch}.m4a';
        final configs = <RecordConfig>[
          AudioInputConfigService.buildRecordConfig(
            encoder: AudioEncoder.aacLc,
            bitRate: 96000,
            sampleRate: AudioInputConfigService.highQualitySampleRate,
            numChannels: 1,
            input: resolvedInput,
          ),
          AudioInputConfigService.buildRecordConfig(
            encoder: AudioEncoder.aacLc,
            bitRate: 96000,
            sampleRate: 44100,
            numChannels: 1,
            input: resolvedInput,
          ),
          AudioInputConfigService.buildRecordConfig(
            encoder: AudioEncoder.aacLc,
            bitRate: 64000,
            sampleRate: 44100,
            numChannels: 1,
            input: resolvedInput,
          ),
          AudioInputConfigService.buildRecordConfig(
            encoder: AudioEncoder.aacLc,
            bitRate: 64000,
            sampleRate: 16000,
            numChannels: 1,
            input: resolvedInput,
          ),
        ];
        for (final cfg in configs) {
          if (_disposed || opGen != _startGen) break;
          try {
            await audioRec.start(cfg, path: _audioFilePath!);
            break;
          } catch (_) {}
        }
        if (_disposed || opGen != _startGen) {
          try {
            await audioRec.stop();
            audioRec.dispose();
          } catch (_) {}
          if (identical(_audioRecorder, audioRec)) _audioRecorder = null;
          _deleteTempArtifactsSync();
          return false;
        }
      } catch (audioErr) {
        debugPrint('VideoNoteRecorderService: Audio recording start note: $audioErr');
      }

      if (_disposed || opGen != _startGen || _stream == null) {
        _deleteTempArtifactsSync();
        return false;
      }

      // Start video recording with flutter_webrtc
      _recorder = MediaRecorder();
      final videoTracks = _stream!.getVideoTracks();
      final videoTrack = videoTracks.isNotEmpty ? videoTracks.first : null;

      if (!kIsWeb) {
        await _recorder!.start(
          _currentFilePath!,
          videoTrack: videoTrack,
        );
      } else {
        _recorder!.startWeb(
          _stream!,
          mimeType: 'video/webm',
        );
      }

      if (_disposed || opGen != _startGen) {
        try {
          await _recorder?.stop();
        } catch (_) {}
        _recorder = null;
        try {
          await _audioRecorder?.stop();
          _audioRecorder?.dispose();
        } catch (_) {}
        _audioRecorder = null;
        _deleteTempArtifactsSync();
        return false;
      }

      _isRecording = true;
      _elapsed = Duration.zero;
      _stopwatch
        ..reset()
        ..start();

      _timer?.cancel();
      _timer = Timer.periodic(const Duration(milliseconds: 100), (t) {
        _elapsed = _stopwatch.elapsed;
        notifyListeners();
      });

      notifyListeners();
      return true;
    } catch (e) {
      if (_disposed || opGen != _startGen) return false;
      debugPrint('VideoNoteRecorderService: Failed to start recording: $e');
      _isRecording = false;
      _stopwatch.stop();
      _timer?.cancel();
      _timer = null;
      if (_audioRecorder != null) {
        try {
          await _audioRecorder!.stop();
          _audioRecorder!.dispose();
        } catch (_) {}
        _audioRecorder = null;
      }
      if (_audioFilePath != null) {
        try {
          final audioFile = File(_audioFilePath!);
          if (await audioFile.exists()) await audioFile.delete();
        } catch (_) {}
        _audioFilePath = null;
      }
      if (_currentFilePath != null) {
        try {
          final file = File(_currentFilePath!);
          if (await file.exists()) await file.delete();
        } catch (_) {}
        _currentFilePath = null;
      }
      final errorStr = e.toString().toLowerCase();
      if (errorStr.contains('permission') ||
          errorStr.contains('notallowed') ||
          errorStr.contains('denied')) {
        _errorMessage = 'permission_denied';
      } else {
        _errorMessage = e.toString();
      }
      notifyListeners();
      return false;
    }
  }

  /// Toggle between front (selfie) and rear cameras during recording or preview
  Future<void> flipCamera() async {
    if (_disposed) return;
    final int flipGen = _startGen;
    final oldCtrl = _cameraController;
    if (oldCtrl != null) {
      try {
        if (_availableCameras.length > 1) {
          final targetDir = _isFrontCamera
              ? CameraLensDirection.back
              : CameraLensDirection.front;
          final nextCam = _availableCameras.firstWhere(
            (c) => c.lensDirection == targetDir,
            orElse: () => _availableCameras.firstWhere(
              (c) => c.name != oldCtrl.description.name,
              orElse: () => _availableCameras.first,
            ),
          );
          final wasRecording = _isRecording;

          // Seamless in-place switch on Android (CameraX persistent recording)
          // and iOS (AVCaptureSession swap): reuses the same GPU SurfaceTexture
          // and active recording stream so no black screen or audio gap occurs.
          if (wasRecording && oldCtrl.value.isRecordingVideo) {
            _zoomLevel = 1.0;
            _hardwareZoomQueueGen++;
            _pendingHardwareZoom = null;
            _hardwareZoomInFlight = false;
            _lastAppliedHardwareZoom = null;

            final switchedInPlace =
                await trySeamlessCameraSwitch(oldCtrl, nextCam);
            if (_disposed || flipGen != _startGen) return;
            if (switchedInPlace) {
              _isFrontCamera = !_isFrontCamera;
              double minZ = 1.0;
              double maxZ = 1.0;
              bool hwZoom = false;
              try {
                minZ = await oldCtrl.getMinZoomLevel();
                maxZ = await oldCtrl.getMaxZoomLevel();
                hwZoom = maxZ > 1.05;
                if (hwZoom) {
                  final resetZoom = 1.0.clamp(minZ, maxZ).toDouble();
                  await oldCtrl.setZoomLevel(resetZoom);
                  _lastAppliedHardwareZoom = resetZoom;
                }
              } catch (_) {
                minZ = 1.0;
                maxZ = 1.0;
                hwZoom = false;
              }
              if (_disposed || flipGen != _startGen) return;
              _minHardwareZoom = minZ;
              _maxHardwareZoom = maxZ;
              _hardwareZoomActive = hwZoom;

              // Hold flipping state briefly so the newly bound sensor pushes
              // its first lit frames into the reused texture under the blur.
              await Future<void>.delayed(_kFlipSensorSettleDelay);
              if (_disposed || flipGen != _startGen) return;
              notifyListeners();
              return;
            }
          }

          // Fallback path (desktop, non-recording preview, or OEM where
          // persistent setDescription is unsupported): segment-split & reinit.
          if (wasRecording && oldCtrl.value.isRecordingVideo) {
            try {
              final segXFile = await oldCtrl.stopVideoRecording();
              if (_disposed || flipGen != _startGen) {
                final orphan = File(segXFile.path);
                if (orphan.existsSync()) orphan.deleteSync();
                return;
              }
              final segFile = File(segXFile.path);
              if (await segFile.exists() && await segFile.length() > 0) {
                final cleanSegPath =
                    await _normalizeRecordedSegmentPath(segFile.path);
                if (_disposed || flipGen != _startGen) {
                  final orphan = File(cleanSegPath);
                  if (orphan.existsSync()) orphan.deleteSync();
                  return;
                }
                _recordedSegments.add(cleanSegPath);
              }
            } catch (stopErr) {
              debugPrint('VideoNoteRecorderService: Segment stop on flip error: $stopErr');
            }
          }
          if (_disposed || flipGen != _startGen) return;
          if (identical(_cameraController, oldCtrl)) {
            _cameraController = null;
          }
          await oldCtrl.dispose();
          if (_disposed || flipGen != _startGen) return;

          _zoomLevel = 1.0;
          _minHardwareZoom = 1.0;
          _maxHardwareZoom = 1.0;
          _hardwareZoomActive = false;
          _hardwareZoomQueueGen++;
          _pendingHardwareZoom = null;
          _hardwareZoomInFlight = false;
          _lastAppliedHardwareZoom = null;

          final initialized = await _initCameraControllerWithFallback(
            nextCam,
            opGen: flipGen,
          );
          if (_disposed || flipGen != _startGen) {
            if (_disposed) await _cleanupStream();
            return;
          }
          if (initialized && _cameraController != null) {
            _isFrontCamera = !_isFrontCamera;
            if (wasRecording) {
              await _cameraController!.startVideoRecording(
                enablePersistentRecording: true,
              );
              if (_disposed || flipGen != _startGen) {
                try {
                  if (_cameraController != null &&
                      _cameraController!.value.isRecordingVideo) {
                    final xf = await _cameraController!.stopVideoRecording();
                    final f = File(xf.path);
                    if (f.existsSync()) f.deleteSync();
                  }
                } catch (_) {}
                if (_disposed) await _cleanupStream();
                return;
              }
              if (_isPaused) {
                try {
                  await _cameraController!.pauseVideoRecording();
                } catch (_) {}
              }
            }
            // Let the newly initialized sensor emit its first frame under blur.
            await Future<void>.delayed(_kFlipSensorSettleDelay);
            if (_disposed || flipGen != _startGen) return;
          }
          notifyListeners();
        } else {
          await setZoom(1.0, notify: false);
          if (!_disposed && flipGen == _startGen) {
            notifyListeners();
          }
        }
      } catch (e) {
        if (_disposed || flipGen != _startGen) return;
        debugPrint('VideoNoteRecorderService: Camera flip error: $e');
      }
      return;
    }

    if (_stream == null) return;
    final videoTracks = _stream!.getVideoTracks();
    if (videoTracks.isEmpty) return;

    try {
      final track = videoTracks.first;
      if (!kIsWeb) {
        try {
          final isFront = await Helper.switchCamera(track);
          _isFrontCamera = isFront;
        } catch (e) {
          debugPrint('VideoNoteRecorderService: switchCamera error, toggling flag: $e');
          _isFrontCamera = !_isFrontCamera;
        }
      } else {
        final cams = await Helper.cameras;
        if (cams.length > 1) {
          final otherCam = cams.firstWhere(
            (c) => _isFrontCamera
                ? (c.label.toLowerCase().contains('back') ||
                    c.label.toLowerCase().contains('rear') ||
                    c.label.toLowerCase().contains('environment'))
                : (c.label.toLowerCase().contains('front') ||
                    c.label.toLowerCase().contains('user')),
            orElse: () => cams.firstWhere((c) => c.deviceId != track.id,
                orElse: () => cams.first),
          );
          await Helper.switchCamera(track, otherCam.deviceId, _stream);
          _isFrontCamera = !_isFrontCamera;
        }
      }
      if (_disposed || flipGen != _startGen) return;
      _zoomLevel = 1.0;
      _minHardwareZoom = 1.0;
      _maxHardwareZoom = 1.0;
      _hardwareZoomActive = false;
      _hardwareZoomQueueGen++;
      _pendingHardwareZoom = null;
      _hardwareZoomInFlight = false;
      _lastAppliedHardwareZoom = null;
      notifyListeners();
    } catch (e) {
      debugPrint('VideoNoteRecorderService: Failed to flip camera: $e');
    }
  }

  /// Pause an active video note recording (e.g. when app goes to background)
  Future<void> pauseRecording() async {
    if (!_isRecording || _isPaused) return;
    _isPaused = true;
    _stopwatch.stop();
    _elapsed = _stopwatch.elapsed;
    try {
      if (_cameraController != null &&
          _cameraController!.value.isRecordingVideo &&
          !_cameraController!.value.isRecordingPaused) {
        await _cameraController!.pauseVideoRecording();
      }
    } catch (e) {
      debugPrint('VideoNoteRecorderService: pauseVideoRecording error: $e');
    }
    try {
      await _audioRecorder?.pause();
    } catch (_) {}
    notifyListeners();
  }

  /// Resume a paused video note recording
  Future<void> resumeRecording() async {
    if (!_isRecording || !_isPaused) return;
    _isPaused = false;
    _stopwatch.start();
    try {
      if (_cameraController != null &&
          _cameraController!.value.isRecordingVideo &&
          _cameraController!.value.isRecordingPaused) {
        await _cameraController!.resumeVideoRecording();
      }
    } catch (e) {
      debugPrint('VideoNoteRecorderService: resumeVideoRecording error: $e');
    }
    try {
      await _audioRecorder?.resume();
    } catch (_) {}
    notifyListeners();
  }

  /// Stop recording and enter preview mode so the user can review before sending
  Future<File?> stopForPreview() async {
    if (_isPreview && _previewFile != null) return _previewFile;
    if (!_isRecording) return null;
    final int previewGen = _startGen + 1;
    final file = await _stopRecordingInternal();
    if (_disposed || previewGen != _startGen) {
      deleteRecordedFileWithSegments(file);
      return null;
    }
    if (file != null) {
      _previewFile = file;
      _isPreview = true;
      notifyListeners();
    }
    return file;
  }

  /// Stop recording and return the finalized video file
  Future<File?> stopRecording() async {
    if (_isPreview && _previewFile != null) {
      final file = _previewFile;
      _previewFile = null;
      _isPreview = false;
      notifyListeners();
      return file;
    }
    return _stopRecordingInternal();
  }

  /// Trims [source] to `[startFrac, endFrac]` of [totalDuration].
  ///
  /// On Android, iOS, and macOS this uses the native lossless `media_muxer`
  /// `trimVideo` channel (<50 ms) so the local optimistic preview is already
  /// trimmed. On Windows/Linux it falls back to `ffmpeg` if available in `PATH`.
  /// When client-side trimming is unavailable (Web, multi-segment recordings,
  /// missing desktop `ffmpeg`, or Hot Restart before native rebuild), it attaches
  /// the exact millisecond range via [_pendingTrimRangeByPath] so the server's
  /// FFmpeg pipeline trims the video cleanly during upload normalization.
  Future<File> applyTrimToFile(
    File source, {
    required Duration totalDuration,
    required double startFrac,
    required double endFrac,
  }) async {
    final bool needsTrim = startFrac > 0.005 || endFrac < 0.995;
    if (!needsTrim) return source;

    final int totalMs = totalDuration.inMilliseconds > 0
        ? totalDuration.inMilliseconds
        : _elapsed.inMilliseconds;
    if (totalMs <= 0) return source;

    final int startMs = (totalMs * startFrac.clamp(0.0, 0.99)).round();
    final int minEnd = math.min(totalMs, startMs + 500);
    final int endMs = (totalMs * endFrac.clamp(0.01, 1.0))
        .round()
        .clamp(minEnd, totalMs);
    if (endMs <= startMs) return source;

    _elapsed = Duration(milliseconds: endMs - startMs);

    final bool isMultiSegment = peekRecordedSegments(source.path) != null;
    if (!kIsWeb && !isMultiSegment && source.existsSync()) {
      try {
        final String parentDir = source.parent.path;
        final trimmedPath =
            '$parentDir/video_note_${DateTime.now().millisecondsSinceEpoch}_trim.mp4';
        bool trimmedLocally = false;

        if (defaultTargetPlatform == TargetPlatform.android ||
            defaultTargetPlatform == TargetPlatform.iOS ||
            defaultTargetPlatform == TargetPlatform.macOS) {
          try {
            const muxChannel = MethodChannel('com.example.app/media_muxer');
            final ok = await muxChannel
                .invokeMethod<bool>('trimVideo', {
                  'inputPath': source.path,
                  'outputPath': trimmedPath,
                  'startMs': startMs,
                  'endMs': endMs,
                })
                .timeout(const Duration(seconds: 30));
            trimmedLocally = ok == true;
          } catch (e) {
            debugPrint(
              'VideoNoteRecorderService: native trimVideo unavailable, falling back to server trim: $e',
            );
          }
        } else if (defaultTargetPlatform == TargetPlatform.windows ||
            defaultTargetPlatform == TargetPlatform.linux) {
          try {
            final startSec = (startMs / 1000.0).toStringAsFixed(3);
            final durSec = ((endMs - startMs) / 1000.0).toStringAsFixed(3);
            final proc = await Process.run('ffmpeg', [
              '-y',
              '-ss',
              startSec,
              '-i',
              source.path,
              '-t',
              durSec,
              '-c',
              'copy',
              '-movflags',
              '+faststart',
              trimmedPath,
            ]).timeout(const Duration(seconds: 30));
            trimmedLocally = proc.exitCode == 0;
          } catch (e) {
            debugPrint(
              'VideoNoteRecorderService: desktop ffmpeg trim unavailable, falling back to server trim: $e',
            );
          }
        }

        if (trimmedLocally) {
          final trimmedFile = File(trimmedPath);
          if (trimmedFile.existsSync() && trimmedFile.lengthSync() > 0) {
            _pendingTrimRangeByPath.remove(source.path);
            try {
              if (source.path != trimmedFile.path && source.existsSync()) {
                source.deleteSync();
              }
            } catch (_) {}
            return trimmedFile;
          }
          try {
            if (trimmedFile.existsSync()) trimmedFile.deleteSync();
          } catch (_) {}
        }
      } catch (e) {
        debugPrint('VideoNoteRecorderService: applyTrimToFile error: $e');
      }
    }

    _pendingTrimRangeByPath[source.path] = (startMs: startMs, endMs: endMs);
    return source;
  }

  Future<File?> _stopRecordingInternal() async {
    if (!_isRecording) return null;

    _startGen++;
    _stopwatch.stop();
    _elapsed = _stopwatch.elapsed;
    _timer?.cancel();
    _timer = null;
    _isRecording = false;
    _isPaused = false;

    // 1. CameraController path
    if (_cameraController != null || _recordedSegments.isNotEmpty) {
      File? resultFile;
      try {
        if (_cameraController != null && _cameraController!.value.isRecordingVideo) {
          try {
            final xfile = await _cameraController!.stopVideoRecording();
            final file = File(xfile.path);
            if (await file.exists() && await file.length() > 0) {
              final cleanSegPath = await _normalizeRecordedSegmentPath(file.path);
              _recordedSegments.add(cleanSegPath);
            }
          } catch (e) {
            debugPrint(
                'VideoNoteRecorderService: CameraController stopVideoRecording error: $e');
          }
        }
        if (_recordedSegments.isNotEmpty) {
          final firstPath = _recordedSegments.first;
          resultFile = File(firstPath);
          if (_recordedSegments.length > 1) {
            _multiSegmentsByPrimaryPath[firstPath] = List<String>.from(_recordedSegments);
          }
          _recordedSegments.clear();
          debugPrint(
              'VideoNoteRecorderService: CameraController video recorded: ${resultFile.path} (${await resultFile.length()} bytes)');
        }
      } catch (e) {
        debugPrint('VideoNoteRecorderService: CameraController stop error: $e');
      } finally {
        _currentFilePath = null;
        await _cleanupStream();
        notifyListeners();
      }
      return resultFile;
    }

    File? resultFile;
    try {
      final path = _currentFilePath;
      _currentFilePath = null;

      // 1. Stop video recording
      await _recorder?.stop();
      _recorder = null;

      // 2. Stop audio recording
      String? recordedAudioPath;
      if (_audioRecorder != null) {
        try {
          recordedAudioPath = await _audioRecorder!.stop();
        } catch (e) {
          debugPrint('VideoNoteRecorderService: Audio stop error: $e');
        }
        try {
          _audioRecorder?.dispose();
        } catch (_) {}
        _audioRecorder = null;
      }

      if (path != null) {
        final file = File(path);
        // MediaMuxer on mobile/macOS flushes asynchronously on background thread.
        // Poll for up to 3 seconds for the file to be flushed and non-empty.
        for (int i = 0; i < 30; i++) {
          if (await file.exists() && await file.length() > 0) {
            debugPrint(
                'VideoNoteRecorderService: Video note recorded: ${file.path} (${await file.length()} bytes)');
            resultFile = file;
            break;
          }
          await Future.delayed(const Duration(milliseconds: 100));
        }
        if (resultFile == null && await file.exists() && await file.length() > 0) {
          resultFile = file;
        }

        // 3. Mux audio into video file on mobile/macOS (Android, iOS, macOS)
        if (!kIsWeb &&
            (defaultTargetPlatform == TargetPlatform.android ||
             defaultTargetPlatform == TargetPlatform.iOS ||
             defaultTargetPlatform == TargetPlatform.macOS) &&
            resultFile != null &&
            recordedAudioPath != null) {
          final audioFile = File(recordedAudioPath);
          if (await audioFile.exists() && await audioFile.length() > 0) {
            final muxedPath = '${path}_muxed.mp4';
            try {
              const muxChannel = MethodChannel('com.example.app/media_muxer');
              final success = await muxChannel.invokeMethod<bool>('mux', {
                'videoPath': path,
                'audioPath': recordedAudioPath,
                'outputPath': muxedPath,
              });
              if (success == true) {
                final muxedFile = File(muxedPath);
                if (await muxedFile.exists() && await muxedFile.length() > 0) {
                  await resultFile.delete();
                  await muxedFile.rename(path);
                  resultFile = File(path);
                  debugPrint(
                      'VideoNoteRecorderService: Successfully muxed audio into video: $path');
                }
              }
            } catch (muxErr) {
              debugPrint('VideoNoteRecorderService: Native muxer note: $muxErr');
            }
            try {
              if (await audioFile.exists()) await audioFile.delete();
            } catch (_) {}
          }
        }

        // Cleanup leftover audio file if not muxed or if recording failed
        if (recordedAudioPath != null) {
          try {
            final audioFile = File(recordedAudioPath);
            if (await audioFile.exists()) {
              await audioFile.delete();
            }
          } catch (_) {}
        }

        if (resultFile == null) {
          debugPrint('VideoNoteRecorderService: File at $path is missing or empty');
        }
      }
    } catch (e) {
      debugPrint('VideoNoteRecorderService: Failed to stop recording: $e');
    } finally {
      await _cleanupStream();
      notifyListeners();
    }

    return resultFile;
  }

  /// Cancel recording and discard the recorded file (e.g. slide to cancel)
  Future<void> cancelRecording() async {
    _startGen++;
    _stopwatch.stop();
    _stopwatch.reset();
    _timer?.cancel();
    _timer = null;
    _isRecording = false;
    _isPaused = false;
    _isPreview = false;
    _deleteTempArtifactsSync();
    if (_disposed) return;

    if (_cameraController != null && _cameraController!.value.isRecordingVideo) {
      try {
        final xfile = await _cameraController!.stopVideoRecording();
        final file = File(xfile.path);
        if (await file.exists()) {
          await file.delete();
        }
      } catch (e) {
        debugPrint('VideoNoteRecorderService: Camera cancel error: $e');
      } finally {
        _currentFilePath = null;
        _elapsed = Duration.zero;
        await _cleanupStream();
        notifyListeners();
      }
      return;
    }

    try {
      await _recorder?.stop();
      _recorder = null;

      if (_audioRecorder != null) {
        try {
          await _audioRecorder!.stop();
          _audioRecorder!.dispose();
        } catch (_) {}
        _audioRecorder = null;
      }

      if (_audioFilePath != null) {
        final audioFile = File(_audioFilePath!);
        if (await audioFile.exists()) {
          await audioFile.delete();
        }
      }

      if (_currentFilePath != null) {
        final file = File(_currentFilePath!);
        if (await file.exists()) {
          await file.delete();
        }
      }
    } catch (e) {
      debugPrint('VideoNoteRecorderService: Error during cancel: $e');
    } finally {
      _currentFilePath = null;
      _audioFilePath = null;
      _elapsed = Duration.zero;
      await _cleanupStream();
      notifyListeners();
    }
  }

  Future<void> _cleanupStream() async {
    _timer?.cancel();
    _timer = null;

    if (_cameraController != null) {
      try {
        if (_cameraController!.value.isRecordingVideo) {
          final xfile = await _cameraController!.stopVideoRecording();
          final file = File(xfile.path);
          if (await file.exists()) {
            await file.delete();
          }
        }
      } catch (_) {}
      try {
        await _cameraController!.dispose();
      } catch (e) {
        debugPrint('VideoNoteRecorderService: CameraController dispose error: $e');
      }
      _cameraController = null;
    }

    if (_audioRecorder != null) {
      try {
        await _audioRecorder!.stop();
        _audioRecorder!.dispose();
      } catch (_) {}
      _audioRecorder = null;
    }

    try {
      if (_renderer != null) {
        _renderer!.srcObject = null;
      }
    } catch (e) {
      debugPrint('VideoNoteRecorderService: Error clearing renderer srcObject: $e');
    }

    if (_stream != null) {
      for (final track in _stream!.getTracks()) {
        try {
          track.stop();
        } catch (_) {}
      }
      try {
        await _stream!.dispose();
      } catch (_) {}
      _stream = null;
    }

    if (_recorder != null) {
      try {
        await _recorder!.stop();
      } catch (_) {}
      _recorder = null;
    }

    _isRecording = false;
    _isPaused = false;
    _isInitialized = false;
    _zoomLevel = 1.0;
    _minHardwareZoom = 1.0;
    _maxHardwareZoom = 1.0;
    _hardwareZoomActive = false;
    _hardwareZoomQueueGen++;
    _pendingHardwareZoom = null;
    _hardwareZoomInFlight = false;
    _lastAppliedHardwareZoom = null;
  }

  void _deleteTempArtifactsSync() {
    if (_previewFile != null) {
      final prevPath = _previewFile!.path;
      _pendingTrimRangeByPath.remove(prevPath);
      final extraSegs = _multiSegmentsByPrimaryPath.remove(prevPath);
      if (extraSegs != null) {
        for (final seg in extraSegs) {
          try {
            final f = File(seg);
            if (f.existsSync()) f.deleteSync();
          } catch (_) {}
        }
      }
      try {
        if (_previewFile!.existsSync()) _previewFile!.deleteSync();
      } catch (_) {}
      _previewFile = null;
    }

    for (final segPath in _recordedSegments) {
      try {
        final f = File(segPath);
        if (f.existsSync()) f.deleteSync();
      } catch (_) {}
    }
    _recordedSegments.clear();

    if (_audioFilePath != null) {
      try {
        final audioFile = File(_audioFilePath!);
        if (audioFile.existsSync()) audioFile.deleteSync();
      } catch (_) {}
      _audioFilePath = null;
    }
    if (_currentFilePath != null) {
      try {
        final file = File(_currentFilePath!);
        if (file.existsSync()) file.deleteSync();
      } catch (_) {}
      _currentFilePath = null;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _startGen++;
    _timer?.cancel();
    _timer = null;

    _deleteTempArtifactsSync();

    unawaited(_cleanupStream());
    _renderer?.dispose();
    _renderer = null;
    super.dispose();
  }
}
