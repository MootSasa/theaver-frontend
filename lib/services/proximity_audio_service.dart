import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'settings_service.dart';
import 'video_note_playback_service.dart';
import 'voice_playback_service.dart';

/// Manages proximity sensor monitoring, earpiece audio routing, and
/// Theaver "Raise to Listen" behavior for voice messages and video notes.
class ProximityAudioService with WidgetsBindingObserver {
  ProximityAudioService._internal() {
    _init();
  }
  static final ProximityAudioService instance = ProximityAudioService._internal();
  factory ProximityAudioService() => instance;

  static const MethodChannel _methodChannel =
      MethodChannel('app.theaver.messenger/proximity');
  static const EventChannel _eventChannel =
      EventChannel('app.theaver.messenger/proximity_events');

  StreamSubscription<dynamic>? _proximitySub;
  bool _isMonitoring = false;
  bool _isNear = false;
  bool _isEarpieceActive = false;
  bool _isAppBackgrounded = false;
  bool _listenersRegistered = false;
  bool _settingsListenerRegistered = false;
  bool _lifecycleObserverRegistered = false;
  int _proximityEventGen = 0;
  int _monitoringOpGen = 0;
  Future<void> _monitoringQueue = Future<void>.value();

  @visibleForTesting
  bool? debugIsSupportedOverride;

  final Map<String, Future<bool> Function()> _openChatCallbacks = {};
  String? _activeOpenChatId;

  bool get isSupported =>
      debugIsSupportedOverride ??
      (!kIsWeb && (Platform.isAndroid || Platform.isIOS));

  bool get isMonitoring => _isMonitoring;
  bool get isNear => _isNear;
  bool get isEarpieceActive => _isEarpieceActive;

  void _ensureSettingsListener() {
    if (_settingsListenerRegistered) return;
    _settingsListenerRegistered = true;
    SettingsService().raiseToListenNotifier.addListener(_evaluateMonitoringState);
  }

  void _ensureLifecycleObserver() {
    if (_lifecycleObserverRegistered) return;
    try {
      WidgetsBinding.instance.addObserver(this);
      _lifecycleObserverRegistered = true;
    } catch (_) {
      // Safe no-op in pure Dart unit tests without an active WidgetsBinding.
    }
  }

  void _init() {
    if (!isSupported) return;
    _ensureSettingsListener();
    Future.microtask(registerListeners);
  }

  void registerListeners() {
    if (!isSupported) return;
    _ensureSettingsListener();
    _ensureLifecycleObserver();
    if (_listenersRegistered) return;
    _listenersRegistered = true;
    VoicePlaybackService().addListener(_evaluateMonitoringState);
    VideoNotePlaybackService().addListener(_evaluateMonitoringState);
    _evaluateMonitoringState();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!isSupported) return;
    switch (state) {
      case AppLifecycleState.inactive:
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
      case AppLifecycleState.detached:
        _isAppBackgrounded = true;
        unawaited(_stopMonitoring());
        break;
      case AppLifecycleState.resumed:
        _isAppBackgrounded = false;
        _evaluateMonitoringState();
        break;
    }
  }

  /// Registers an open chat screen so "Raise to Listen" can auto-start
  /// the first unlistened incoming voice message when the phone is raised to the ear.
  void registerOpenChat(
    String chatId, {
    required Future<bool> Function() onRaiseToListenFirstUnplayed,
  }) {
    if (!isSupported) return;
    _openChatCallbacks[chatId] = onRaiseToListenFirstUnplayed;
    _activeOpenChatId = chatId;
    _evaluateMonitoringState();
  }

  /// Unregisters an open chat screen when it is disposed or closed.
  void unregisterOpenChat(String chatId) {
    if (!isSupported) return;
    _openChatCallbacks.remove(chatId);
    if (_activeOpenChatId == chatId) {
      _activeOpenChatId =
          _openChatCallbacks.keys.isNotEmpty ? _openChatCallbacks.keys.last : null;
    }
    _evaluateMonitoringState();
  }

  void _evaluateMonitoringState() {
    if (!isSupported) return;
    final enabled = SettingsService().raiseToListen;
    final hasVoiceActive = VoicePlaybackService().hasActiveAudio;
    final hasVideoActive = VideoNotePlaybackService().hasActiveVideo;
    final hasOpenChat = _openChatCallbacks.isNotEmpty;

    if (!hasVoiceActive && !hasVideoActive && _isEarpieceActive && !_isNear) {
      unawaited(setEarpieceMode(false));
    }

    final shouldMonitor = enabled &&
        !_isAppBackgrounded &&
        (hasVoiceActive || hasVideoActive || hasOpenChat);
    if (shouldMonitor && !_isMonitoring) {
      _startMonitoring();
    } else if (!shouldMonitor && _isMonitoring) {
      _stopMonitoring();
    }
  }

  Future<void> _enqueueMonitoringOp(Future<void> Function() op) {
    final next = _monitoringQueue.then((_) => op(), onError: (_) => op());
    _monitoringQueue = next.catchError((Object e) {
      debugPrint('[ProximityAudioService] monitoring queue error: $e');
    });
    return next;
  }

  Future<void> _startMonitoring() {
    if (_isMonitoring || !isSupported || _isAppBackgrounded) {
      return Future<void>.value();
    }
    _isMonitoring = true;
    final int opGen = ++_monitoringOpGen;
    return _enqueueMonitoringOp(() async {
      if (_monitoringOpGen != opGen || !_isMonitoring || _isAppBackgrounded) {
        return;
      }
      try {
        final started =
            await _methodChannel.invokeMethod<bool>('startMonitoring');
        if (_monitoringOpGen != opGen ||
            !_isMonitoring ||
            _isAppBackgrounded ||
            started == false) {
          if (_monitoringOpGen == opGen && started == false) {
            _isMonitoring = false;
          }
          return;
        }
        final oldSub = _proximitySub;
        _proximitySub = null;
        if (oldSub != null) {
          await oldSub.cancel();
        }
        if (_monitoringOpGen != opGen || !_isMonitoring || _isAppBackgrounded) {
          return;
        }
        _proximitySub = _eventChannel.receiveBroadcastStream().listen(
          (dynamic event) {
            final near = event == true;
            _onProximityChanged(near);
          },
          onError: (e) {
            debugPrint('[ProximityAudioService] event stream error: $e');
          },
        );
      } catch (e) {
        debugPrint('[ProximityAudioService] startMonitoring error: $e');
        if (_monitoringOpGen == opGen) {
          _isMonitoring = false;
        }
      }
    });
  }

  Future<void> _stopMonitoring() {
    _proximityEventGen++;
    if (!_isMonitoring || !isSupported) {
      final wasNear = _isNear;
      _isNear = false;
      if (wasNear || _isEarpieceActive) {
        return setEarpieceMode(false);
      }
      return Future<void>.value();
    }
    _isMonitoring = false;
    final int opGen = ++_monitoringOpGen;
    final oldSub = _proximitySub;
    _proximitySub = null;
    final wasNear = _isNear;
    _isNear = false;

    return _enqueueMonitoringOp(() async {
      if (oldSub != null) {
        await oldSub.cancel();
      }
      if (wasNear || _isEarpieceActive) {
        if (VoicePlaybackService().hasActiveAudio) {
          await VoicePlaybackService().pauseVoice();
        }
        if (VideoNotePlaybackService().isPlaying) {
          await VideoNotePlaybackService().pauseVideo();
        }
        await setEarpieceMode(false);
      }
      if (_monitoringOpGen != opGen || _isMonitoring) {
        // Superseded by a newer startMonitoring transition.
        return;
      }
      try {
        await _methodChannel.invokeMethod<bool>('stopMonitoring');
      } catch (e) {
        debugPrint('[ProximityAudioService] stopMonitoring error: $e');
      }
    });
  }

  Future<void> _onProximityChanged(bool near) async {
    if (_isNear == near) return;
    _isNear = near;
    final int eventGen = ++_proximityEventGen;

    if (!SettingsService().raiseToListen) {
      if (_isEarpieceActive) {
        await setEarpieceMode(false);
      }
      return;
    }

    final voiceService = VoicePlaybackService();
    final videoService = VideoNotePlaybackService();

    if (near) {
      // Phone raised to ear
      if (voiceService.isPlaying) {
        // Mode A: Voice message is already playing -> switch output to earpiece
        await setEarpieceMode(true);
      } else if (voiceService.hasActiveAudio) {
        // Active paused voice message -> switch to earpiece and resume
        await setEarpieceMode(true);
        if (!_isNear || _isAppBackgrounded || eventGen != _proximityEventGen) {
          return;
        }
        await voiceService.resumeVoice();
        if (!_isNear || _isAppBackgrounded) {
          if (voiceService.hasActiveAudio) {
            await voiceService.pauseVoice();
          }
          if (_isEarpieceActive) {
            await setEarpieceMode(false);
          }
          return;
        }
      } else if (videoService.hasActiveVideo &&
          (videoService.activeController?.value.isPlaying ?? false)) {
        // Video note is already playing -> switch output to earpiece
        await setEarpieceMode(true);
      } else if (videoService.hasActiveVideo) {
        // Active paused video note -> switch to earpiece and resume
        await setEarpieceMode(true);
        if (!_isNear || _isAppBackgrounded || eventGen != _proximityEventGen) {
          return;
        }
        await videoService.resumeVideo();
        if (!_isNear || _isAppBackgrounded) {
          if (videoService.isPlaying) {
            await videoService.pauseVideo();
          }
          if (_isEarpieceActive) {
            await setEarpieceMode(false);
          }
          return;
        }
      } else if (_activeOpenChatId != null) {
        // Mode B ("Raise to Listen"): Auto-start first unlistened incoming voice message
        final callback = _openChatCallbacks[_activeOpenChatId!];
        if (callback != null) {
          await setEarpieceMode(true);
          if (!_isNear || _isAppBackgrounded || eventGen != _proximityEventGen) {
            return;
          }
          final started = await callback();
          if (!_isNear || _isAppBackgrounded) {
            if (voiceService.hasActiveAudio) {
              await voiceService.pauseVoice();
            }
            if (videoService.isPlaying) {
              await videoService.pauseVideo();
            }
            if (_isEarpieceActive) {
              await setEarpieceMode(false);
            }
            return;
          }
          if (!started &&
              eventGen == _proximityEventGen &&
              !voiceService.hasActiveAudio &&
              !videoService.isPlaying) {
            // Nothing unlistened to play -> restore normal audio routing
            await setEarpieceMode(false);
          }
        }
      }
    } else {
      // Phone moved away from ear -> pause active playback and restore speaker routing
      if (voiceService.hasActiveAudio) {
        await voiceService.pauseVoice();
      }
      if (videoService.hasActiveVideo &&
          (videoService.activeController?.value.isPlaying ?? false)) {
        await videoService.pauseVideo();
      }
      if (_isEarpieceActive) {
        await setEarpieceMode(false);
      }
    }
  }

  Future<void> setEarpieceMode(bool enabled) async {
    if (!isSupported) return;
    _isEarpieceActive = enabled;
    try {
      final ok = await _methodChannel.invokeMethod<bool>(
        'setEarpieceMode',
        {'enabled': enabled},
      );
      if (enabled && ok == false) {
        _isEarpieceActive = false;
      }
    } catch (e) {
      debugPrint('[ProximityAudioService] setEarpieceMode($enabled) error: $e');
    }
  }

  @visibleForTesting
  Future<void> resetForTesting() async {
    _monitoringOpGen++;
    try {
      await _monitoringQueue;
    } catch (_) {}
    await _proximitySub?.cancel();
    _proximitySub = null;
    _openChatCallbacks.clear();
    _activeOpenChatId = null;
    _isMonitoring = false;
    _isNear = false;
    _isEarpieceActive = false;
    _isAppBackgrounded = false;
    _proximityEventGen = 0;
    _monitoringOpGen = 0;
    _monitoringQueue = Future<void>.value();
    if (_lifecycleObserverRegistered) {
      try {
        WidgetsBinding.instance.removeObserver(this);
      } catch (_) {}
      _lifecycleObserverRegistered = false;
    }
    if (_listenersRegistered) {
      VoicePlaybackService().removeListener(_evaluateMonitoringState);
      VideoNotePlaybackService().removeListener(_evaluateMonitoringState);
      _listenersRegistered = false;
    }
    if (_settingsListenerRegistered) {
      SettingsService()
          .raiseToListenNotifier
          .removeListener(_evaluateMonitoringState);
      _settingsListenerRegistered = false;
    }
    debugIsSupportedOverride = null;
  }
}
