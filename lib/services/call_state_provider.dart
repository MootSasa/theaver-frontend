import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show ImageProvider, MaterialPageRoute, Route, WidgetsBinding;
import 'package:flutter/scheduler.dart' show SchedulerPhase;
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:just_audio/just_audio.dart';
import 'package:permission_handler/permission_handler.dart';
import '../models/call_models.dart';
import '../screens/call/group_call_screen.dart';
import '../screens/call/video_call_screen.dart';
import '../screens/call/voice_call_screen.dart';
import 'account_manager.dart';
import 'audio_input_config_service.dart';
import 'auth_service.dart';
import 'call_service.dart';
import 'chat_instant_cache.dart';
import 'community_service.dart';
import 'contacts_service.dart';
import 'deep_link_service.dart';
import 'glass_toast_service.dart';
import 'media_cache_manager.dart';
import 'network_usage_service.dart';
import 'notification_service.dart';
import 'settings_service.dart';
import 'websocket_service.dart';

class FloatingCallReaction {
  final String id;
  final String userId;
  final String emoji;
  final DateTime createdAt;

  FloatingCallReaction({
    required this.id,
    required this.userId,
    required this.emoji,
    required this.createdAt,
  });
}

/// Global ChangeNotifier managing active 1-on-1, Group, or Community Voice/Stage calls,
/// real multi-peer WebRTC (`RTCPeerConnection`) audio/video/screen-share tracks,
/// High-FPS screen sharing (up to 144 FPS), Top Banner (active + incoming), and Draggable PiP.
class CallStateProvider extends ChangeNotifier {
  static CallStateProvider? activeInstance;

  Map<String, dynamic> _rtcConfiguration = {
    'iceServers': [
      {
        'urls': [
          'turn:turn.theaver.app:443?transport=udp',
          'turn:turn.theaver.app:3478?transport=udp',
          'turns:turn.theaver.app:443?transport=tcp',
          'turn:turn.theaver.app:3478?transport=tcp',
          'stun:turn.theaver.app:3478',
        ],
      },
    ],
    'iceCandidatePoolSize': 2,
    'sdpSemantics': 'unified-plan',
    'ContinualGatheringPolicy': 'gather_continually',
  };

  /// Prioritizes ICE candidates for high-throughput & DPI-resilient media transport:
  /// 1) UDP TURN relay (`2140000000`) — highest priority: bypasses inter-ISP P2P DPI/CGNAT
  ///    while keeping pure UDP transport (zero TCP head-of-line blocking for 60-144 FPS video).
  /// 2) Private LAN host (`~2130706431` native) — direct same-Wi-Fi/LAN communication.
  /// 3) TCP/TLS TURN relay (`2120000000`) — automatic fallback when all UDP is blocked by firewall/DPI,
  ///    still prioritized above slow public STUN (`srflx` ~`1694498815`).
  static String _prioritizeRelayCandidate(String candidateStr) {
    if (!candidateStr.contains('typ relay')) return candidateStr;
    final parts = candidateStr.split(' ');
    if (parts.length >= 8 && parts[6] == 'typ' && parts[7] == 'relay') {
      final proto = parts[2].toLowerCase();
      if (proto == 'udp') {
        parts[3] = '2140000000';
      } else {
        parts[3] = '2120000000';
      }
      return parts.join(' ');
    }
    return candidateStr;
  }

  static String _prioritizeRelayInSdp(String sdp) {
    if (!sdp.contains('typ relay')) return sdp;
    final lines = sdp.split('\r\n');
    final mapped = lines.map((line) {
      if (line.startsWith('a=candidate:') && line.contains('typ relay')) {
        return _prioritizeRelayCandidate(line);
      }
      return line;
    });
    return mapped.join('\r\n');
  }

  void updateIceServers(List<Map<String, dynamic>>? servers) {
    if (servers == null || servers.isEmpty) return;
    _rtcConfiguration = {
      'iceServers': servers,
      'iceCandidatePoolSize': 2,
      'sdpSemantics': 'unified-plan',
      'ContinualGatheringPolicy': 'gather_continually',
    };
  }

  // Multi-device active call banner state (for banner in ChatsScreen)
  String? _otherDeviceActiveCallId;
  String? get otherDeviceActiveCallId => _otherDeviceActiveCallId;
  String? _otherDeviceActiveChatTitle;
  String? get otherDeviceActiveChatTitle {
    final raw = _otherDeviceActiveChatTitle;
    if (raw == null) return null;
    final chatId = _otherDeviceActiveChatId;
    if (chatId != null && chatId.isNotEmpty) {
      final cachedChat = ChatInstantCache.instance.getSync(chatId)?.chat;
      if (cachedChat != null &&
          cachedChat.chatType == 'private' &&
          !cachedChat.isBot &&
          ContactsService.shouldResolveUserIdentity(cachedChat.otherUserId)) {
        return ContactsService.resolvePeerName(
          cachedChat.otherUserId,
          raw,
          isBot: cachedChat.isBot,
        );
      }
    }
    return raw;
  }
  String? _otherDeviceActiveChatId;
  String? get otherDeviceActiveChatId => _otherDeviceActiveChatId;

  // High-Fidelity Audio Mode (48kHz stereo music mode vs voice DSP mode)
  bool _highFidelityAudio = false;
  bool _hiFiAudioSwitchInFlight = false;
  bool _hiFiAudioSwitchPending = false;

  // Interactive Collaborative Whiteboard state inside active call
  bool _isWhiteboardOpen = false;
  bool get isWhiteboardOpen => _isWhiteboardOpen;

  void setWhiteboardOpen(bool open, {bool broadcast = true}) {
    if (_isWhiteboardOpen == open) return;
    _isWhiteboardOpen = open;
    notifyListeners();
    final call = _activeCall;
    if (broadcast && call != null) {
      _broadcastWebRtcCallRelay(
        call.chatId,
        'call_whiteboard_toggled',
        {
          'call_id': call.id,
          'chat_id': call.chatId,
          'open': open,
          'user_id': _currentUserId ?? 'local',
        },
      );
    }
  }

  void toggleWhiteboard() {
    setWhiteboardOpen(!_isWhiteboardOpen, broadcast: true);
  }
  bool get highFidelityAudio => _highFidelityAudio;
  Future<void> toggleHighFidelityAudio() async {
    _highFidelityAudio = !_highFidelityAudio;
    notifyListeners();
    if (_activeCall == null || _localUserStream == null) return;
    if (_hiFiAudioSwitchInFlight) {
      _hiFiAudioSwitchPending = true;
      return;
    }

    _hiFiAudioSwitchInFlight = true;
    try {
      while (true) {
        final call = _activeCall;
        if (call == null || _localUserStream == null) return;
        _hiFiAudioSwitchPending = false;
        final targetHiFi = _highFidelityAudio;
        final epoch = _accountEpoch;
        final opSeq = _callOpSeq;
        final expectedCallId = call.id;
        final preAwaitUserStream = _localUserStream;
        final previousMicAudioIds = preAwaitUserStream
                ?.getAudioTracks()
                .map((t) => t.id)
                .whereType<String>()
                .toSet() ??
            const <String>{};
        bool isStale() =>
            epoch != _accountEpoch ||
            opSeq != _callOpSeq ||
            _activeCall?.id != expectedCallId;

        MediaStream? newAudioStream;
        var shouldRetryForNewCall = false;
        try {
          final audioConstraints = await _resolveCallAudioConstraints(
            hiFiMusicMode: targetHiFi,
          );
          newAudioStream = await navigator.mediaDevices.getUserMedia({
            'audio': audioConstraints,
            'video': false,
          });
          if (isStale()) {
            await _disposeMediaStreamSafely(newAudioStream);
            if (_hiFiAudioSwitchPending &&
                _activeCall != null &&
                _localUserStream != null) {
              continue;
            }
            return;
          }
          if (_highFidelityAudio != targetHiFi) {
            await _disposeMediaStreamSafely(newAudioStream);
            continue;
          }
          final newTracks = newAudioStream.getAudioTracks();
          if (newTracks.isEmpty) {
            await _disposeMediaStreamSafely(newAudioStream);
            if (_highFidelityAudio == targetHiFi) break;
            continue;
          }
          final newTrack = newTracks.first;
          newTrack.enabled = !_isMuted && !_isStageListenerNow();

          // Swap _localUserStream before replacing tracks on existing peers so
          // any peer joining mid-loop attaches the new stream instead of the
          // previous stream that is about to be disposed.
          final previousUserStream = _localUserStream;
          final effectivePreviousMicAudioIds = <String>{
            ...previousMicAudioIds,
            ...?previousUserStream
                ?.getAudioTracks()
                .map((t) => t.id)
                .whereType<String>(),
          };
          final swappedStream = newAudioStream;
          _localUserStream = swappedStream;
          newAudioStream = null;

          var abortedPeerLoop = false;
          try {
            for (final entry in _peerConnections.entries.toList()) {
              if (isStale()) {
                abortedPeerLoop = true;
                break;
              }
              final peerId = entry.key;
              final pc = entry.value;
              if (_peerConnections[peerId] != pc) continue;
              try {
                final senders = await pc.getSenders();
                if (isStale()) {
                  abortedPeerLoop = true;
                  break;
                }
                if (_peerConnections[peerId] != pc) continue;
                final displayAudioIds = _localDisplayStream
                        ?.getAudioTracks()
                        .map((t) => t.id)
                        .whereType<String>()
                        .toSet() ??
                    const <String>{};
                for (final s in senders) {
                  if (isStale()) {
                    abortedPeerLoop = true;
                    break;
                  }
                  if (_peerConnections[peerId] != pc) break;
                  final trackId = s.track?.id;
                  final isMicSender = effectivePreviousMicAudioIds.isNotEmpty
                      ? (trackId != null &&
                          effectivePreviousMicAudioIds.contains(trackId))
                      : (trackId == null || !displayAudioIds.contains(trackId));
                  if (s.track?.kind == 'audio' && isMicSender) {
                    newTrack.enabled = !_isMuted && !_isStageListenerNow();
                    await s.replaceTrack(newTrack);
                    if (isStale()) {
                      abortedPeerLoop = true;
                      break;
                    }
                    if (_peerConnections[peerId] != pc) break;
                  }
                }
                if (abortedPeerLoop) break;
              } catch (_) {}
            }
          } finally {
            if (previousUserStream != null &&
                !identical(previousUserStream, swappedStream) &&
                !identical(previousUserStream, _localUserStream)) {
              await _disposeMediaStreamSafely(previousUserStream);
            }
          }
          if (abortedPeerLoop || isStale()) {
            if (_hiFiAudioSwitchPending &&
                _activeCall != null &&
                _localUserStream != null) {
              continue;
            }
            return;
          }
          newTrack.enabled = !_isMuted && !_isStageListenerNow();
        } catch (e) {
          debugPrint(
            '[CallStateProvider] toggleHighFidelityAudio replaceTrack error: $e',
          );
          if (newAudioStream != null &&
              !identical(_localUserStream, newAudioStream)) {
            await _disposeMediaStreamSafely(newAudioStream);
          }
          if (isStale()) {
            if (_hiFiAudioSwitchPending &&
                _activeCall != null &&
                _localUserStream != null) {
              shouldRetryForNewCall = true;
            } else {
              return;
            }
          }
        }
        if (shouldRetryForNewCall) continue;
        if (_highFidelityAudio == targetHiFi) break;
      }
    } finally {
      _hiFiAudioSwitchInFlight = false;
    }
  }

  // Soundboard audio player
  AudioPlayer? _soundboardPlayer;
  Future<void> playLocalSoundboardClip({
    String? soundId,
    String? soundUrl,
    double volume = 1.0,
  }) =>
      _playSoundboardClip(
        soundUrl ?? '',
        soundId: soundId,
        volume: volume,
      );

  Future<void> _playSoundboardClip(
    String soundUrl, {
    String? soundId,
    double volume = 1.0,
  }) async {
    final call = _activeCall;
    if (_disposed || call == null) return;
    final epoch = _accountEpoch;
    final opSeq = _callOpSeq;
    final expectedCallId = call.id;
    bool isStale() =>
        _disposed ||
        epoch != _accountEpoch ||
        opSeq != _callOpSeq ||
        _activeCall?.id != expectedCallId;

    try {
      final player = _soundboardPlayer ??= AudioPlayer();
      await player.setVolume(volume.clamp(0.0, 1.0));
      if (isStale() || _soundboardPlayer != player) return;
      if (soundUrl.isNotEmpty) {
        await player.setUrl(soundUrl);
      } else {
        final wavBytes =
            _synthesizeDefaultSoundboardWav(soundId ?? 'default_bell');
        await player.setAudioSource(
          AudioSource.uri(Uri.dataFromBytes(wavBytes, mimeType: 'audio/wav')),
        );
      }
      if (isStale() || _soundboardPlayer != player) return;
      await player.play();
    } catch (e) {
      debugPrint('[CallStateProvider] soundboard play error: $e');
    }
  }

  Uint8List _synthesizeDefaultSoundboardWav(String soundId) {
    const sampleRate = 22050;
    List<double> freqs;
    int durationMs;
    switch (soundId) {
      case 'default_airhorn':
        freqs = [480.0, 600.0, 720.0];
        durationMs = 650;
        break;
      case 'default_rimshot':
        freqs = [190.0, 330.0, 520.0];
        durationMs = 450;
        break;
      case 'default_applause':
        freqs = [440.0, 554.37, 659.25];
        durationMs = 600;
        break;
      case 'default_crickets':
        freqs = [1800.0, 2200.0];
        durationMs = 500;
        break;
      case 'default_tada':
        freqs = [523.25, 659.25, 783.99, 1046.50];
        durationMs = 700;
        break;
      case 'default_sad_trombone':
        freqs = [392.0, 369.99, 349.23, 329.63];
        durationMs = 800;
        break;
      case 'default_drumroll':
        freqs = [140.0, 210.0];
        durationMs = 550;
        break;
      default:
        freqs = [880.0, 1318.5];
        durationMs = 400;
        break;
    }
    final numSamples = (sampleRate * durationMs) ~/ 1000;
    final dataSize = numSamples * 2;
    final buffer = ByteData(44 + dataSize);
    // RIFF header
    const header = [
      0x52, 0x49, 0x46, 0x46, // "RIFF"
      0x00, 0x00, 0x00, 0x00, // chunk size
      0x57, 0x41, 0x56, 0x45, // "WAVE"
      0x66, 0x6d, 0x74, 0x20, // "fmt "
      16, 0, 0, 0, // PCM chunk size
      1, 0, // AudioFormat = 1 (PCM)
      1, 0, // NumChannels = 1
    ];
    for (var i = 0; i < header.length; i++) {
      buffer.setUint8(i, header[i]);
    }
    buffer.setUint32(4, 36 + dataSize, Endian.little);
    buffer.setUint32(24, sampleRate, Endian.little);
    buffer.setUint32(28, sampleRate * 2, Endian.little);
    buffer.setUint16(32, 2, Endian.little);
    buffer.setUint16(34, 16, Endian.little);
    buffer.setUint8(36, 0x64); // 'd'
    buffer.setUint8(37, 0x61); // 'a'
    buffer.setUint8(38, 0x74); // 't'
    buffer.setUint8(39, 0x61); // 'a'
    buffer.setUint32(40, dataSize, Endian.little);

    for (var i = 0; i < numSamples; i++) {
      final t = i / sampleRate;
      final progress = i / numSamples;
      final env = progress < 0.08
          ? (progress / 0.08)
          : (1.0 - ((progress - 0.08) / 0.92)).clamp(0.0, 1.0);
      final segmentIdx = (progress * freqs.length).floor().clamp(0, freqs.length - 1);
      final f = freqs[segmentIdx];
      final sampleVal = (math.sin(2 * math.pi * f * t) * 0.65 +
              math.sin(4 * math.pi * f * t) * 0.25) *
          env;
      final pcm = (sampleVal * 24000).round().clamp(-32768, 32767);
      buffer.setInt16(44 + i * 2, pcm, Endian.little);
    }
    return buffer.buffer.asUint8List();
  }

  /// Transfers the active call on other device to this device via global banner.
  Future<bool> transferActiveCallFromBanner() async {
    final callId = _otherDeviceActiveCallId;
    if (callId == null || callId.isEmpty) return false;
    final chatId = _otherDeviceActiveChatId;
    final chatTitle = _otherDeviceActiveChatTitle;
    final success = await transferCallToThisDevice(
      callId,
      chatId: chatId,
      chatTitle: chatTitle,
    );
    if (success) {
      _otherDeviceActiveCallId = null;
      _otherDeviceActiveChatId = null;
      _otherDeviceActiveChatTitle = null;
      notifyListeners();
    }
    return success;
  }

  CallSession? _activeCall;
  CallSession? _incomingCall;
  bool _showIncomingCallScreen = false;
  CallSession? _pendingOpenCallScreenSession;
  final List<Route<dynamic>> _mountedCallRoutes = <Route<dynamic>>[];
  bool _openingCallScreen = false;
  String? _currentUserId;
  int _accountEpoch = 0;
  int _callOpSeq = 0;
  int _screenShareOpSeq = 0;
  int _activeScreenShareStartSeq = 0;
  int _screenShareQualitySeq = 0;
  final Map<String, Set<String>> _deferredOrphanStreamIds = {};
  final Set<String> _remotelyStoppedStreamIds = <String>{};
  String? _inFlightLocalStreamId;
  bool get _screenShareStartInFlight =>
      _activeScreenShareStartSeq != 0 &&
      _activeScreenShareStartSeq == _screenShareOpSeq;
  bool _isStartingOrTransferringCall = false;
  String? _pendingCallId;
  String? _pendingChatId;
  static const int _maxBufferedPreJoinSignals = 64;
  final List<({String fromUserId, Map<String, dynamic> payload})>
      _bufferedPreJoinSignals = [];
  StreamSubscription<WebSocketEvent>? _wsSubscription;

  bool _isMinimized = false;
  bool _isMuted = false;
  bool _isDeafened = false;
  bool _isSpeakerOn = true;
  bool _isVideoOn = false;
  bool _isScreenSharing = false;
  bool _previewOwnScreenShare = false;
  bool _isHandRaised = false;
  bool _isRecording = false;

  Duration _elapsed = Duration.zero;
  Timer? _timer;
  Timer? _ringingTimeoutTimer;

  StreamConfig _streamConfig = const StreamConfig();
  CallStream? _activeLocalStreamInfo;
  CallStream? _focusedStream;
  ViewerSubscriptionQuality _viewerQuality = ViewerSubscriptionQuality.auto;
  ImageProvider? _screenSharePreviewOverride;
  ImageProvider? get screenSharePreviewOverride => _screenSharePreviewOverride;

  /// Seeds a deterministic call & screen-share preview state for tests and
  /// offline marketing scene exports without spawning WebRTC or periodic timers.
  @visibleForTesting
  void seedCallSessionForTesting({
    CallSession? session,
    String currentUserId = 'me',
    Duration elapsed = Duration.zero,
    bool isMuted = false,
    bool isDeafened = false,
    bool isScreenSharing = false,
    bool previewOwnScreenShare = false,
    bool highFidelityAudio = false,
    bool isRecording = false,
    CallStream? activeLocalStreamInfo,
    CallStream? focusedStream,
    List<FloatingCallReaction> reactions = const [],
    ImageProvider? screenSharePreviewOverride,
  }) {
    _timer?.cancel();
    _timer = null;
    _ringingTimeoutTimer?.cancel();
    _ringingTimeoutTimer = null;
    _activeCall = session;
    _incomingCall = null;
    _showIncomingCallScreen = false;
    _mountedCallRoutes.clear();
    _openingCallScreen = false;
    _currentUserId = currentUserId;
    _elapsed = elapsed;
    _isMuted = isMuted;
    _isDeafened = isDeafened;
    _isScreenSharing = isScreenSharing;
    _previewOwnScreenShare = previewOwnScreenShare;
    _highFidelityAudio = highFidelityAudio;
    _isRecording = isRecording;
    _activeLocalStreamInfo = activeLocalStreamInfo;
    _focusedStream = focusedStream;
    _screenSharePreviewOverride = screenSharePreviewOverride;
    _reactions
      ..clear()
      ..addAll(reactions);
    notifyListeners();
  }

  @visibleForTesting
  void seedInFlightScreenShareForTesting({String? inFlightStreamId}) {
    final shareSeq = ++_screenShareOpSeq;
    _activeScreenShareStartSeq = shareSeq;
    _inFlightLocalStreamId = inFlightStreamId;
  }

  @visibleForTesting
  bool get isScreenShareStartInFlightForTesting => _screenShareStartInFlight;

  @visibleForTesting
  bool isRemotelyStoppedStreamForTesting(String streamId) =>
      _remotelyStoppedStreamIds.contains(streamId);

  @visibleForTesting
  Future<void> handleNotificationCallActionForTesting(
    String action,
    Map<String, dynamic> data,
  ) =>
      _handleNotificationCallAction(action, data);

  @visibleForTesting
  void flushPendingCallScreenForTesting() => _flushPendingCallScreen();

  @visibleForTesting
  Future<RTCPeerConnection?> getOrCreatePeerConnectionForTesting(
    String peerId,
  ) =>
      _getOrCreatePeerConnection(peerId);

  @visibleForTesting
  bool hasPeerConnectionForTesting(String peerId) =>
      _peerConnections.containsKey(peerId);

  @visibleForTesting
  bool hasParticipantRendererForTesting(String peerId) =>
      _participantRenderers.containsKey(peerId);

  @visibleForTesting
  bool hasStreamRendererForTesting(String streamerId) =>
      _streamRenderers.containsKey(streamerId);

  @visibleForTesting
  bool hasInFlightStreamRendererForTesting(String streamerId) =>
      _streamRendererFutures.containsKey(streamerId);

  @visibleForTesting
  bool hasRemoteDisplayStreamForTesting(String streamerId) =>
      _remoteDisplayStreams.containsKey(streamerId);

  @visibleForTesting
  void seedRemoteDisplayStreamForTesting(
    String streamerId,
    MediaStream stream,
  ) {
    _remoteDisplayStreams[streamerId] = stream;
  }

  MediaStream? _localUserStream;
  MediaStream? _localCameraStream;
  MediaStream? _localDisplayStream;
  bool _isTogglingVideo = false;
  final RTCVideoRenderer localRenderer = RTCVideoRenderer();
  final RTCVideoRenderer remoteRenderer = RTCVideoRenderer();
  final RTCVideoRenderer screenShareRenderer = RTCVideoRenderer();
  bool _renderersInitialized = false;
  bool _localRendererInitialized = false;
  bool _remoteRendererInitialized = false;
  bool _screenShareRendererInitialized = false;
  Future<void>? _rendererInitFuture;

  /// Active WebRTC peer connections keyed by remote userId.
  final Map<String, RTCPeerConnection> _peerConnections = {};
  final Map<String, int> _peerGen = {};
  final Map<String, Future<RTCPeerConnection?>> _peerConnectionFutures = {};
  final Map<String, Future<void>> _peerSignalingQueues = {};
  final Map<String, Timer> _iceRestartTimers = {};
  final Map<String, DateTime> _recentSignalSignatures = {};
  final Map<String, RTCVideoRenderer> _participantRenderers = {};
  final Map<String, List<RTCIceCandidate>> _pendingCandidates = {};
  final Set<String> _makingOfferForPeer = {};
  final Map<String, DateTime> _lastOfferSentAt = {};
  final Map<String, DateTime> _lastLocalOfferResendAt = {};
  final Map<String, MediaStream> _remotePrimaryStreams = {};
  final Map<String, MediaStream> _remoteDisplayStreams = {};
  final Map<String, int> _participantRotations = {};
  final Map<String, RTCVideoRenderer> _streamRenderers = {};
  final Map<String, Future<RTCVideoRenderer?>> _streamRendererFutures = {};
  final Set<Future<RTCVideoRenderer?>> _notifyingStreamRendererFutures = {};

  bool _isFrontCamera = true;
  bool get isFrontCamera => _isFrontCamera;

  bool _disposed = false;
  String? _conflictCallId;
  String? get conflictCallId => _conflictCallId;
  void clearConflictCall({bool notify = true}) {
    if (_conflictCallId == null) return;
    _conflictCallId = null;
    if (!notify || _disposed) return;
    SchedulerPhase? phase;
    try {
      phase = WidgetsBinding.instance.schedulerPhase;
    } catch (_) {}
    if (phase == SchedulerPhase.persistentCallbacks ||
        phase == SchedulerPhase.midFrameMicrotasks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_disposed) {
          notifyListeners();
        }
      });
    } else {
      notifyListeners();
    }
  }

  String? _lastCallError;
  String? get lastCallError => _lastCallError;
  void clearLastCallError() {
    if (_lastCallError == null) return;
    _lastCallError = null;
    notifyListeners();
  }

  String? consumeLastCallError() {
    final err = _lastCallError?.trim();
    _lastCallError = null;
    return (err != null && err.isNotEmpty) ? err : null;
  }

  final Set<String> _autoDeclinedBusyCallIds = <String>{};

  MediaStream? _expectedStreamForStreamer(String streamerId) {
    final isMine = streamerId == _currentUserId || streamerId == 'local';
    if (isMine) return _localDisplayStream;
    final display = _remoteDisplayStreams[streamerId];
    if (display != null) return display;
    final primary = _remotePrimaryStreams[streamerId];
    if (primary != null && primary.getVideoTracks().isNotEmpty) {
      return primary;
    }
    return null;
  }

  Future<void> _disposeRendererSafely(RTCVideoRenderer renderer) async {
    try {
      if (renderer.srcObject != null) {
        renderer.srcObject = null;
      }
    } catch (_) {}
    try {
      await renderer.dispose();
    } catch (_) {}
  }

  void _notifyListenersSafe() {
    if (_disposed) return;
    SchedulerPhase? phase;
    try {
      phase = WidgetsBinding.instance.schedulerPhase;
    } catch (_) {}
    if (phase == SchedulerPhase.persistentCallbacks ||
        phase == SchedulerPhase.midFrameMicrotasks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_disposed) {
          notifyListeners();
        }
      });
    } else {
      notifyListeners();
    }
  }

  void _clearStreamRendererForStreamer(String streamerId) {
    if (streamerId.isEmpty) return;
    _streamRendererFutures.remove(streamerId);
    final removed = _streamRenderers.remove(streamerId);
    if (removed != null) {
      unawaited(_disposeRendererSafely(removed));
    }
  }

  Future<RTCVideoRenderer?> ensureStreamRenderer(String streamerId) {
    if (_disposed || _activeCall == null || streamerId.isEmpty) {
      return Future<RTCVideoRenderer?>.value(null);
    }
    final existing = _streamRenderers[streamerId];
    if (existing != null) {
      final expectedStream = _expectedStreamForStreamer(streamerId);
      if (existing.srcObject != expectedStream) {
        existing.srcObject = expectedStream;
      }
      return Future<RTCVideoRenderer?>.value(existing);
    }
    final inflight = _streamRendererFutures[streamerId];
    if (inflight != null) {
      return inflight;
    }

    final epoch = _accountEpoch;
    final opSeq = _callOpSeq;
    final expectedCallId = _activeCall!.id;
    final peerGen = _peerGen[streamerId] ?? 0;

    final completer = Completer<RTCVideoRenderer?>();
    final thisFuture = completer.future;
    _streamRendererFutures[streamerId] = thisFuture;

    unawaited(() async {
      final created = RTCVideoRenderer();
      RTCVideoRenderer? result;
      try {
        try {
          await created.initialize();
        } catch (e) {
          debugPrint('[CallStateProvider] stream renderer init error: $e');
          if (identical(_streamRendererFutures[streamerId], thisFuture)) {
            _streamRendererFutures.remove(streamerId);
          }
          await _disposeRendererSafely(created);
          return;
        }

        final isStale = _disposed ||
            epoch != _accountEpoch ||
            opSeq != _callOpSeq ||
            _activeCall?.id != expectedCallId ||
            (_peerGen[streamerId] ?? 0) != peerGen ||
            !identical(_streamRendererFutures[streamerId], thisFuture);
        if (isStale) {
          if (identical(_streamRendererFutures[streamerId], thisFuture)) {
            _streamRendererFutures.remove(streamerId);
          }
          await _disposeRendererSafely(created);
          return;
        }

        final concurrentExisting = _streamRenderers[streamerId];
        if (concurrentExisting != null) {
          if (identical(_streamRendererFutures[streamerId], thisFuture)) {
            _streamRendererFutures.remove(streamerId);
          }
          await _disposeRendererSafely(created);
          if (_disposed ||
              epoch != _accountEpoch ||
              opSeq != _callOpSeq ||
              _activeCall?.id != expectedCallId ||
              (_peerGen[streamerId] ?? 0) != peerGen ||
              !identical(_streamRenderers[streamerId], concurrentExisting)) {
            return;
          }
          final expectedStream = _expectedStreamForStreamer(streamerId);
          if (concurrentExisting.srcObject != expectedStream) {
            concurrentExisting.srcObject = expectedStream;
          }
          result = concurrentExisting;
          return;
        }

        final expectedStream = _expectedStreamForStreamer(streamerId);
        if (expectedStream != null) {
          created.srcObject = expectedStream;
        }
        _streamRenderers[streamerId] = created;
        result = created;
      } catch (e) {
        debugPrint('[CallStateProvider] stream renderer setup error: $e');
        if (identical(_streamRendererFutures[streamerId], thisFuture)) {
          _streamRendererFutures.remove(streamerId);
        }
        await _disposeRendererSafely(created);
      } finally {
        if (identical(_streamRendererFutures[streamerId], thisFuture)) {
          _streamRendererFutures.remove(streamerId);
        }
        if (!completer.isCompleted) {
          completer.complete(result);
        }
      }
    }());

    return thisFuture;
  }

  RTCVideoRenderer? rendererForStream(String streamerId) {
    if (_disposed || _activeCall == null || streamerId.isEmpty) return null;
    final existing = _streamRenderers[streamerId];
    if (existing != null) {
      final expectedStream = _expectedStreamForStreamer(streamerId);
      if (expectedStream != null && existing.srcObject != expectedStream) {
        existing.srcObject = expectedStream;
      }
      return existing;
    }
    final future = ensureStreamRenderer(streamerId);
    if (_notifyingStreamRendererFutures.add(future)) {
      unawaited(
        future.then((r) {
          if (r != null &&
              !_disposed &&
              identical(_streamRenderers[streamerId], r)) {
            _notifyListenersSafe();
          }
        }).whenComplete(() {
          _notifyingStreamRendererFutures.remove(future);
        }),
      );
    }
    return null;
  }

  final List<FloatingCallReaction> _reactions = [];

  CallStateProvider() {
    activeInstance = this;
    _initProvider();
  }

  static void _dispatchNotificationCallAction(
    String action,
    Map<String, dynamic> data,
  ) {
    final instance = activeInstance;
    if (instance == null || instance._disposed) return;
    unawaited(instance._handleNotificationCallAction(action, data));
  }

  static void _dispatchMainScreenReady() {
    final instance = activeInstance;
    if (instance == null || instance._disposed) return;
    instance._flushPendingCallScreen();
  }

  Future<void> _initProvider() async {
    unawaited(ensureRenderersInitialized());
    ContactsService.revisionNotifier.addListener(_onContactsRevisionChanged);
    final epoch = _accountEpoch;
    final uid = await AuthService.getUserId();
    if (_disposed) return;
    if (epoch == _accountEpoch && _currentUserId == null) {
      _currentUserId = uid;
    }
    if (identical(activeInstance, this)) {
      NotificationService().registerCallActionHandler(
        _dispatchNotificationCallAction,
      );
      NotificationService().registerMainScreenReadyCallback(
        _dispatchMainScreenReady,
      );
    }
    _wsSubscription = WebSocketService().eventStream.listen((event) {
      if (_disposed) return;
      if (event.type == WebSocketEventType.emojiInteraction &&
          event.data['action']?.toString() == '__webrtc_call__') {
        final senderId = event.data['user_id']?.toString() ?? '';
        if (senderId.isNotEmpty && senderId == _currentUserId) return;
        final rawEmoji = event.data['emoji']?.toString() ?? '';
        if (rawEmoji.isEmpty) return;
        try {
          final decodedJson = utf8.decode(base64Decode(rawEmoji));
          final envelope = jsonDecode(decodedJson);
          if (envelope is Map<String, dynamic>) {
            final evType = (envelope['event'] ?? '').toString();
            final payload = envelope['payload'] is Map
                ? Map<String, dynamic>.from(envelope['payload'] as Map)
                : <String, dynamic>{};
            if (senderId.isNotEmpty) {
              payload.putIfAbsent('from_user_id', () => senderId);
              payload.putIfAbsent('user_id', () => senderId);
            }
            if (evType.isNotEmpty) {
              handleWsEvent(evType, payload);
            }
          }
        } catch (e) {
          debugPrint('[CallStateProvider] relay decode error: $e');
        }
        return;
      }

      final rawType = event.rawType.isNotEmpty
          ? event.rawType
          : (event.data['__raw_type'] ?? event.data['type'] ?? '').toString();
      if (rawType.startsWith('call.') || rawType.startsWith('call_')) {
        handleWsEvent(rawType, event.data);
      }
    });
  }

  void _handleNotificationActionFailure({
    required String chatId,
    required String callerId,
    required String callerName,
    String? callerAvatar,
    required bool isCaller,
    required bool isVideo,
    required bool isGroup,
    bool isStage = false,
    String? communityId,
  }) {
    if (_disposed) return;
    final conflictId = _conflictCallId;
    if (conflictId != null) {
      final nav = DeepLinkService().navigatorKey.currentState;
      if (nav != null && nav.mounted) {
        final peerUserId = !isGroup && callerId.isNotEmpty ? callerId : null;
        final resolvedName =
            ContactsService.shouldResolveUserIdentity(peerUserId)
                ? ContactsService.resolvePeerName(peerUserId, callerName)
                : callerName;
        final cachedChat = chatId.isNotEmpty
            ? ChatInstantCache.instance.getSync(chatId)?.chat
            : null;
        final rawAvatar = callerAvatar ?? cachedChat?.avatarUrl;
        final resolvedAvatar =
            ContactsService.shouldResolveUserIdentity(peerUserId)
                ? ContactsService.resolvePeerAvatarUrl(peerUserId, rawAvatar)
                : rawAvatar;
        nav.push(
          MaterialPageRoute(
            builder: (_) {
              if (isGroup || isStage) {
                return GroupCallScreen(
                  callId: conflictId,
                  chatId: chatId.isNotEmpty ? chatId : null,
                  communityId:
                      (communityId != null && communityId.isNotEmpty)
                          ? communityId
                          : null,
                  userId: _currentUserId ?? 'local',
                  title: resolvedName,
                  isStage: isStage,
                );
              }
              if (isVideo) {
                return VideoCallScreen(
                  callId: conflictId,
                  chatId: chatId.isNotEmpty ? chatId : null,
                  isCaller: isCaller,
                  peerUserId: peerUserId,
                  peerName: resolvedName,
                  peerAvatarUrl: resolvedAvatar,
                  autoEnableVideo: true,
                );
              }
              return VoiceCallScreen(
                callId: conflictId,
                chatId: chatId.isNotEmpty ? chatId : null,
                isCaller: isCaller,
                peerUserId: peerUserId,
                peerName: resolvedName,
                peerAvatarUrl: resolvedAvatar,
              );
            },
          ),
        );
      } else {
        final err = consumeLastCallError();
        clearConflictCall();
        final navCtx = DeepLinkService().navigatorKey.currentContext;
        if (err != null && navCtx != null && navCtx.mounted) {
          GlassToastService().showError(navCtx, err);
        }
      }
      return;
    }

    if (_lastCallError != null) {
      final err = consumeLastCallError();
      final navCtx = DeepLinkService().navigatorKey.currentContext;
      if (err != null && navCtx != null && navCtx.mounted) {
        GlassToastService().showError(navCtx, err);
      }
    }
  }

  Future<void> _handleNotificationCallAction(
    String action,
    Map<String, dynamic> data,
  ) async {
    if (_disposed) return;
    final callId = (data['call_id'] ?? '').toString();
    final chatId = (data['chat_id'] ?? '').toString();
    final callerId = (data['caller_id'] ?? '').toString();
    final callerName = (data['caller_name'] ?? data['chat_title'] ?? 'Звонок').toString();
    final callerAvatar = data['caller_avatar']?.toString();
    final isVideo =
        data['is_video'] == true || data['is_video'] == 'true' || data['call_type'] == 'video';
    final isStage = data['call_type'] == 'stage';
    final isGroup =
        data['is_group'] == true ||
        data['is_group'] == 'true' ||
        data['chat_type'] == 'group' ||
        data['call_type'] == 'group' ||
        isStage;
    final communityId = data['community_id']?.toString();

    if (action == 'open_active_call') {
      openActiveCallScreen();
      return;
    }

    if (action == 'toggle_mute_call') {
      if (_activeCall != null) {
        await toggleMute();
      }
      return;
    }

    if (action == 'hang_up_call') {
      if (_activeCall != null) {
        await leaveCall();
      }
      return;
    }

    if (action == 'callback_missed_call') {
      if (chatId.isNotEmpty) {
        final session = await startOrJoinCall(
          chatId: chatId,
          chatTitle: callerName,
          callType: isStage
              ? 'stage'
              : (isGroup ? 'group' : (isVideo ? 'video' : 'voice')),
          communityId: communityId,
          isVideo: isVideo,
        );
        if (_disposed) return;
        if (session != null) {
          _openCallScreenForSession(session);
        } else {
          _handleNotificationActionFailure(
            chatId: chatId,
            callerId: callerId,
            callerName: callerName,
            callerAvatar: callerAvatar,
            isCaller: true,
            isVideo: isVideo,
            isGroup: isGroup,
            isStage: isStage,
            communityId: communityId,
          );
        }
      }
      return;
    }

    if (_incomingCall == null && _activeCall == null && (callId.isNotEmpty || chatId.isNotEmpty)) {
      _incomingCall = CallSession(
        id: callId.isNotEmpty ? callId : 'local_${DateTime.now().millisecondsSinceEpoch}',
        chatId: chatId,
        initiatorId: callerId,
        callType: isStage
            ? 'stage'
            : (isGroup ? 'group' : (isVideo ? 'video' : 'voice')),
        communityId: communityId,
        status: 'ringing',
        isVideo: isVideo,
        title: callerName,
        startedAt: DateTime.now(),
        participants: [
          if (callerId.isNotEmpty)
            CallParticipant(
              userId: callerId,
              displayName: callerName,
              username: callerName,
              avatarUrl: callerAvatar,
              role: 'host',
              state: 'connected',
              isVideoOn: isVideo,
            ),
        ],
      );
      notifyListeners();
    }

    if (action == 'decline_call') {
      if (_incomingCall != null) {
        await declineIncomingCall();
      } else if (callId.isNotEmpty && !callId.startsWith('local_')) {
        await CallService.declineCall(callId);
      }
      return;
    }

    if (action == 'accept_call') {
      final pendingIncoming = _incomingCall;
      final session = await acceptIncomingCall(isVideo: isVideo);
      if (_disposed) return;
      if (session != null) {
        _openCallScreenForSession(session);
      } else {
        final effectiveChatId =
            (pendingIncoming != null && pendingIncoming.chatId.isNotEmpty)
                ? pendingIncoming.chatId
                : chatId;
        final effectiveIsStage =
            pendingIncoming?.callType == 'stage' || isStage;
        final effectiveIsGroup =
            (pendingIncoming?.isGroupOrCommunity ?? false) ||
                isGroup ||
                effectiveIsStage;
        final effectiveCommunityId =
            pendingIncoming?.communityId ?? communityId;
        final effectiveCallerName =
            (pendingIncoming != null && pendingIncoming.title.isNotEmpty)
                ? pendingIncoming.title
                : callerName;
        final effectiveCallerId =
            (pendingIncoming != null && pendingIncoming.initiatorId.isNotEmpty)
                ? pendingIncoming.initiatorId
                : callerId;
        final effectiveCallerAvatar = callerAvatar ??
            (pendingIncoming != null
                ? _findRemotePeer(pendingIncoming)?.avatarUrl
                : null);
        _handleNotificationActionFailure(
          chatId: effectiveChatId,
          callerId: effectiveCallerId,
          callerName: effectiveCallerName,
          callerAvatar: effectiveCallerAvatar,
          isCaller: false,
          isVideo: isVideo,
          isGroup: effectiveIsGroup,
          isStage: effectiveIsStage,
          communityId: effectiveCommunityId,
        );
      }
      return;
    }

    if (action == 'open_call') {
      // Only tapping the OS call notification body or waking a locked screen
      // via full-screen intent opens the full-screen IncomingCallScreen.
      if (_incomingCall != null && _activeCall == null) {
        _showIncomingCallScreen = true;
      }
    }
    if (_disposed) return;
    notifyListeners();
  }

  void _onContactsRevisionChanged() {
    if (_disposed) return;
    if (_activeCall != null ||
        _incomingCall != null ||
        _otherDeviceActiveCallId != null) {
      notifyListeners();
    }
  }

  CallParticipant? _findRemotePeer(CallSession session) {
    final myId = _currentUserId;
    for (final p in session.participants) {
      if (p.userId.isNotEmpty && p.userId != 'local' && p.userId != myId) {
        return p;
      }
    }
    return null;
  }

  String? _resolveOneOnOnePeerId(CallSession session) {
    if (session.isGroupOrCommunity) return null;
    final remotePeer = _findRemotePeer(session);
    if (remotePeer != null &&
        ContactsService.shouldResolveUserIdentity(remotePeer.userId)) {
      return remotePeer.userId;
    }
    if (ContactsService.shouldResolveUserIdentity(session.initiatorId)) {
      return session.initiatorId;
    }
    if (session.chatId.isNotEmpty) {
      final cachedChat = ChatInstantCache.instance.getSync(session.chatId)?.chat;
      if (cachedChat != null &&
          cachedChat.chatType == 'private' &&
          !cachedChat.isBot &&
          ContactsService.shouldResolveUserIdentity(cachedChat.otherUserId)) {
        return cachedChat.otherUserId;
      }
    }
    return null;
  }

  CallParticipant _resolveParticipant(CallParticipant p) {
    if (!ContactsService.shouldResolveUserIdentity(p.userId)) return p;
    final nextName = ContactsService.resolvePeerName(p.userId, p.displayName);
    final nextAvatar =
        ContactsService.resolvePeerAvatarUrl(p.userId, p.avatarUrl);
    if (nextName == p.displayName && nextAvatar == p.avatarUrl) return p;
    return p.copyWith(displayName: nextName, avatarUrl: nextAvatar);
  }

  CallStream _resolveStream(CallStream s) {
    if (!ContactsService.shouldResolveUserIdentity(s.streamerId)) return s;
    final nextName =
        ContactsService.resolvePeerName(s.streamerId, s.streamerName);
    if (nextName == s.streamerName) return s;
    return s.copyWith(streamerName: nextName);
  }

  CallSession _resolveCallSession(CallSession session) {
    final resolvedParticipants =
        session.participants.map(_resolveParticipant).toList();
    final resolvedStreams = session.streams.map(_resolveStream).toList();
    String resolvedTitle = session.title;
    if (!session.isGroupOrCommunity) {
      final peerId = _resolveOneOnOnePeerId(session);
      if (peerId != null) {
        resolvedTitle = ContactsService.resolvePeerName(peerId, session.title);
      }
    }
    return session.copyWith(
      title: resolvedTitle,
      participants: resolvedParticipants,
      streams: resolvedStreams,
    );
  }

  void _flushPendingCallScreen() {
    if (_disposed) return;
    final pending = _pendingOpenCallScreenSession;
    if (pending == null) return;
    _pendingOpenCallScreenSession = null;
    if (_activeCall?.id == pending.id) {
      _openCallScreenForSession(pending);
    }
  }

  /// Registers a mounted full-screen call route (`VoiceCallScreen`,
  /// `VideoCallScreen`, or non-embedded `GroupCallScreen`) so tapping the
  /// pinned ongoing-call notification knows whether a call route is already
  /// visible or buried under another screen.
  void registerActiveCallRoute(Route<dynamic>? route) {
    if (route == null) return;
    _mountedCallRoutes.remove(route);
    _mountedCallRoutes.add(route);
    _openingCallScreen = false;
  }

  /// Unregisters a call route when its screen disposes. If the call is still
  /// active and no other full-screen call route remains mounted (e.g. a chat
  /// notification called `popUntil(isFirst)`), automatically flips into
  /// minimized mode so the in-app bar appears and tapping notifications restores it.
  void unregisterActiveCallRoute(Route<dynamic>? route) {
    if (route != null) {
      _mountedCallRoutes.remove(route);
    }
    _mountedCallRoutes.removeWhere((r) => !r.isActive);
    if (_mountedCallRoutes.isEmpty && _activeCall != null && !_isMinimized) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_disposed) return;
        _mountedCallRoutes.removeWhere((r) => !r.isActive);
        if (_mountedCallRoutes.isEmpty && _activeCall != null && !_isMinimized) {
          _isMinimized = true;
          notifyListeners();
        }
      });
    }
  }

  /// Opens or brings to front the full call screen for the currently active call
  /// (used by pinned call notification tap, ActiveCallTopBanner, CallPipOverlay,
  /// IncomingCallScreen accept, and community voice dock).
  void openActiveCallScreen() {
    if (_disposed) return;
    final call = _activeCall;
    if (call == null) return;

    _mountedCallRoutes.removeWhere((r) => !r.isActive);
    if (_mountedCallRoutes.isNotEmpty) {
      final topCallRoute = _mountedCallRoutes.last;
      if (topCallRoute.isCurrent) {
        if (_isMinimized) {
          _isMinimized = false;
          notifyListeners();
        }
        return;
      }
      final nav =
          topCallRoute.navigator ?? DeepLinkService().navigatorKey.currentState;
      if (nav != null) {
        if (_isMinimized) {
          _isMinimized = false;
          notifyListeners();
        }
        try {
          nav.popUntil((route) => route == topCallRoute);
          return;
        } catch (_) {}
      }
    }

    if (_openingCallScreen) return;
    _openCallScreenForSession(call);
  }

  /// Syncs the Android pinned ongoing-call notification (CallStyle.forOngoingCall)
  /// with the current call title, mute/video/screen-share flags, community/stage
  /// context, and stable start timestamp.
  Future<void> _syncOngoingCallNotification({
    bool? overrideIsVideo,
    bool? overrideIsScreenShare,
  }) async {
    final call = _activeCall;
    if (call == null) return;
    final resolved = _resolveCallSession(call);
    final isCommunity =
        (resolved.communityId != null && resolved.communityId!.isNotEmpty) ||
            CommunityService.isCommunityChannelId(resolved.chatId);
    final isStage = resolved.callType == 'stage';
    await NotificationService().startCallForegroundService(
      title: resolved.title.isNotEmpty ? resolved.title : 'Активный звонок',
      isVideo: overrideIsVideo ?? (_isVideoOn || resolved.isVideo),
      isScreenShare: overrideIsScreenShare ?? _isScreenSharing,
      isMuted: _isMuted,
      isCommunity: isCommunity,
      isStage: isStage,
      callId: resolved.id,
      chatId: resolved.chatId,
      startedAtMs: resolved.startedAt.millisecondsSinceEpoch,
    );
  }

  void _openCallScreenForSession(CallSession call) {
    if (_disposed) return;
    if (!NotificationService().isMainScreenReady) {
      _pendingOpenCallScreenSession = call;
      return;
    }
    final nav = DeepLinkService().navigatorKey.currentState;
    if (nav == null) {
      _pendingOpenCallScreenSession = call;
      return;
    }
    final resolvedCall = _resolveCallSession(call);
    _openingCallScreen = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_disposed) return;
      _openingCallScreen = false;
    });
    _isMinimized = false;
    notifyListeners();
    if (resolvedCall.callType == 'group' || resolvedCall.callType == 'stage') {
      nav.push(
        MaterialPageRoute(
          builder: (_) => GroupCallScreen(
            callId: resolvedCall.id,
            chatId: resolvedCall.chatId,
            communityId: resolvedCall.communityId,
            userId: _currentUserId ?? 'local',
            title: resolvedCall.title,
            isStage: resolvedCall.callType == 'stage',
          ),
        ),
      );
      return;
    }

    final remotePeer = _findRemotePeer(resolvedCall);
    final peerUserId = _resolveOneOnOnePeerId(resolvedCall);
    final cachedChat = resolvedCall.chatId.isNotEmpty
        ? ChatInstantCache.instance.getSync(resolvedCall.chatId)?.chat
        : null;
    final rawAvatar = remotePeer?.avatarUrl ?? cachedChat?.avatarUrl;
    final peerAvatarUrl = ContactsService.shouldResolveUserIdentity(peerUserId)
        ? ContactsService.resolvePeerAvatarUrl(peerUserId, rawAvatar)
        : rawAvatar;
    final amCaller = _currentUserId != null &&
        _currentUserId!.isNotEmpty &&
        resolvedCall.initiatorId == _currentUserId;

    if (resolvedCall.isVideo || _isVideoOn) {
      nav.push(
        MaterialPageRoute(
          builder: (_) => VideoCallScreen(
            callId: resolvedCall.id,
            chatId: resolvedCall.chatId,
            isCaller: amCaller,
            peerUserId: peerUserId,
            peerName: resolvedCall.title,
            peerAvatarUrl: peerAvatarUrl,
            autoEnableVideo: _isVideoOn,
          ),
        ),
      );
    } else {
      nav.push(
        MaterialPageRoute(
          builder: (_) => VoiceCallScreen(
            callId: resolvedCall.id,
            chatId: resolvedCall.chatId,
            isCaller: amCaller,
            peerUserId: peerUserId,
            peerName: resolvedCall.title,
            peerAvatarUrl: peerAvatarUrl,
          ),
        ),
      );
    }
  }

  void _broadcastWebRtcCallRelay(
    String chatId,
    String eventType,
    Map<String, dynamic> payload,
  ) {
    if (chatId.isEmpty) return;
    try {
      final envelope = <String, dynamic>{
        'event': eventType,
        'chat_id': chatId,
        'sender_id': _currentUserId ?? 'local',
        'payload': payload,
      };
      final encoded = base64Encode(utf8.encode(jsonEncode(envelope)));
      WebSocketService().sendEmojiInteraction(
        chatId,
        messageId: eventType,
        emoji: encoded,
        action: '__webrtc_call__',
      );
    } catch (e) {
      debugPrint('[CallStateProvider] _broadcastWebRtcCallRelay error: $e');
    }
  }

  Future<void> _sendCallSignal(
    CallSession call,
    Map<String, dynamic> signalPayload,
  ) async {
    final epoch = _accountEpoch;
    final opSeq = _callOpSeq;
    bool isStale() =>
        epoch != _accountEpoch ||
        opSeq != _callOpSeq ||
        _activeCall?.id != call.id;
    if (isStale()) return;
    if (!call.id.startsWith('local_')) {
      final sent = await CallService.sendSignal(call.id, signalPayload);
      if (sent || isStale()) return;
    }
    if (isStale()) return;
    _broadcastWebRtcCallRelay(call.chatId, 'call_signal', {
      'call_id': call.id,
      'chat_id': call.chatId,
      ...signalPayload,
    });
  }

  void _startRingingTimeout() {
    _ringingTimeoutTimer?.cancel();
    _ringingTimeoutTimer = Timer(const Duration(seconds: 45), () {
      if (_activeCall?.status == 'ringing') {
        leaveCall();
      }
    });
  }

  CallSession? get activeCall =>
      _activeCall != null ? _resolveCallSession(_activeCall!) : null;
  CallSession? get incomingCall =>
      _incomingCall != null ? _resolveCallSession(_incomingCall!) : null;
  String? get currentUserId => _currentUserId;
  bool get hasActiveCall => _activeCall != null;
  bool get hasIncomingCall => _incomingCall != null && _activeCall == null;
  bool get showIncomingCallScreen => _showIncomingCallScreen && hasIncomingCall;

  /// Closes the full-screen incoming call view while keeping the OS call
  /// notification ringing until the user accepts or declines.
  void dismissIncomingCallScreen() {
    if (!_showIncomingCallScreen) return;
    _showIncomingCallScreen = false;
    notifyListeners();
  }
  bool get isMinimized => _isMinimized;
  bool get isMuted => _isMuted;
  bool get isDeafened => _isDeafened;
  bool get isSpeakerOn => _isSpeakerOn;
  bool get isVideoOn => _isVideoOn;
  bool get isTogglingVideo => _isTogglingVideo;
  bool get isScreenSharing => _isScreenSharing;
  bool get previewOwnScreenShare => _previewOwnScreenShare;

  /// True when the active/focused screen share belongs to the current user.
  bool get isSelfScreenShare {
    if (!_isScreenSharing) return false;
    final s = focusedStream;
    if (s == null) return true;
    return s.streamerId == _currentUserId || s.streamerId == 'local';
  }

  void setPreviewOwnScreenShare(bool value) {
    if (_previewOwnScreenShare == value) return;
    _previewOwnScreenShare = value;
    if (isSelfScreenShare && _renderersInitialized) {
      screenShareRenderer.srcObject = value ? _localDisplayStream : null;
    }
    notifyListeners();
  }

  bool get isHandRaised => _isHandRaised;
  bool get isRecording => _isRecording;
  Duration get elapsed => _elapsed;
  StreamConfig get streamConfig => _streamConfig;
  CallStream? get activeLocalStreamInfo => _activeLocalStreamInfo != null
      ? _resolveStream(_activeLocalStreamInfo!)
      : null;
  CallStream? get focusedStream {
    final raw = _focusedStream ??
        (_activeCall != null && _activeCall!.streams.isNotEmpty
            ? _activeCall!.streams.first
            : _activeLocalStreamInfo);
    return raw != null ? _resolveStream(raw) : null;
  }
  ViewerSubscriptionQuality get viewerQuality => _viewerQuality;
  List<FloatingCallReaction> get reactions => List.unmodifiable(_reactions);

  bool get renderersInitialized => _renderersInitialized;
  bool get hasLocalVideoStream =>
      _renderersInitialized &&
      _isVideoOn &&
      localRenderer.srcObject != null &&
      localRenderer.srcObject!.getVideoTracks().isNotEmpty;
  bool get hasRemoteVideoStream =>
      _renderersInitialized &&
      remoteRenderer.srcObject != null &&
      remoteRenderer.srcObject!.getVideoTracks().isNotEmpty;
  int getParticipantRotation(String userId) =>
      _participantRotations[userId] ?? 0;

  void rotateParticipant(String userId) {
    final current = getParticipantRotation(userId);
    _participantRotations[userId] = (current + 90) % 360;
    notifyListeners();
  }

  void setParticipantRotation(String userId, int degrees) {
    _participantRotations[userId] = degrees % 360;
    notifyListeners();
  }

  bool get hasScreenShareStream {
    if (!_renderersInitialized) return false;
    final stream = focusedStream;
    if (stream == null) {
      if (isSelfScreenShare) {
        return _previewOwnScreenShare &&
            _localDisplayStream != null &&
            _localDisplayStream!.getVideoTracks().isNotEmpty;
      }
      return _remoteDisplayStreams.values
          .any((s) => s.getVideoTracks().isNotEmpty);
    }
    final isMine =
        stream.streamerId == _currentUserId || stream.streamerId == 'local';
    if (isMine) {
      return _previewOwnScreenShare &&
          _localDisplayStream != null &&
          _localDisplayStream!.getVideoTracks().isNotEmpty;
    }
    final target = _remoteDisplayStreams[stream.streamerId] ??
        (_remotePrimaryStreams[stream.streamerId]
                    ?.getVideoTracks()
                    .isNotEmpty ==
                true
            ? _remotePrimaryStreams[stream.streamerId]
            : _participantRenderers[stream.streamerId]?.srcObject);
    return target != null && target.getVideoTracks().isNotEmpty;
  }

  bool get shouldShowPip =>
      _activeCall != null &&
      _isMinimized &&
      (_isVideoOn ||
          _isScreenSharing ||
          _activeCall!.isVideo ||
          _activeCall!.streams.isNotEmpty ||
          hasRemoteVideoStream ||
          hasScreenShareStream);

  String get formattedDuration {
    if (_activeCall?.status == 'ringing') {
      return 'Вызов...';
    }
    final hours = _elapsed.inHours;
    final minutes = _elapsed.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = _elapsed.inSeconds.remainder(60).toString().padLeft(2, '0');
    if (hours > 0) {
      return '$hours:$minutes:$seconds';
    }
    return '$minutes:$seconds';
  }

  /// Returns the [RTCVideoRenderer] for a given participant [userId] (or [localRenderer] for self).
  RTCVideoRenderer? rendererForParticipant(String userId) {
    if (userId.isEmpty || !_renderersInitialized) return null;
    if (userId == _currentUserId || userId == 'local') {
      return hasLocalVideoStream ? localRenderer : null;
    }
    final r = _participantRenderers[userId];
    if (r != null) {
      try {
        final src = r.srcObject;
        if (src != null && src.getVideoTracks().isNotEmpty) return r;
      } catch (_) {}
    }
    return null;
  }

  static final AndroidAudioConfiguration _mediaAudioConfig =
      AndroidAudioConfiguration(
        manageAudioFocus: true,
        androidAudioMode: AndroidAudioMode.normal,
        androidAudioFocusMode: AndroidAudioFocusMode.gainTransientMayDuck,
        androidAudioStreamType: AndroidAudioStreamType.music,
        androidAudioAttributesUsageType: AndroidAudioAttributesUsageType.media,
        androidAudioAttributesContentType:
            AndroidAudioAttributesContentType.movie,
      );

  Future<Map<String, dynamic>> _resolveCallAudioConstraints({
    required bool hiFiMusicMode,
  }) async {
    String? preferredWebRtcDeviceId;
    final savedId = SettingsService().audioInputDeviceId;
    if (savedId != null && savedId.isNotEmpty) {
      try {
        final rawDevices = await navigator.mediaDevices
            .enumerateDevices()
            .timeout(const Duration(milliseconds: 1200));
        preferredWebRtcDeviceId = AudioInputConfigService.matchWebRtcDeviceId(
          rawDevices.map(
            (d) => (
              kind: d.kind ?? '',
              deviceId: d.deviceId,
              label: d.label,
            ),
          ),
        );
      } catch (e) {
        debugPrint('[CallStateProvider] enumerateDevices skipped: $e');
      }
    }
    return AudioInputConfigService.buildWebRtcAudioConstraints(
      hiFiMusicMode: hiFiMusicMode,
      preferredWebRtcDeviceId: preferredWebRtcDeviceId,
    );
  }

  Future<void> _configureCallAudioSession() async {
    if (kIsWeb) return;
    if (Platform.isAndroid) {
      try {
        await Helper.setAndroidAudioConfiguration(_mediaAudioConfig);
      } catch (_) {}
      try {
        if (_isSpeakerOn) {
          await Helper.setSpeakerphoneOnButPreferBluetooth();
        } else {
          await Helper.setSpeakerphoneOn(false);
        }
      } catch (_) {}
    } else if (Platform.isIOS) {
      try {
        await Helper.setSpeakerphoneOn(_isSpeakerOn);
      } catch (_) {}
    }
  }

  void _disposeCoreRenderers() {
    _renderersInitialized = false;
    if (_localRendererInitialized) {
      _localRendererInitialized = false;
      try {
        if (localRenderer.srcObject != null) {
          localRenderer.srcObject = null;
        }
      } catch (_) {}
      unawaited(localRenderer.dispose().catchError((_) {}));
    }
    if (_remoteRendererInitialized) {
      _remoteRendererInitialized = false;
      try {
        if (remoteRenderer.srcObject != null) {
          remoteRenderer.srcObject = null;
        }
      } catch (_) {}
      unawaited(remoteRenderer.dispose().catchError((_) {}));
    }
    if (_screenShareRendererInitialized) {
      _screenShareRendererInitialized = false;
      try {
        if (screenShareRenderer.srcObject != null) {
          screenShareRenderer.srcObject = null;
        }
      } catch (_) {}
      unawaited(screenShareRenderer.dispose().catchError((_) {}));
    }
  }

  Future<void> ensureRenderersInitialized() async {
    if (_disposed) return;
    if (_renderersInitialized) return;
    final inflight = _rendererInitFuture;
    if (inflight != null) {
      await inflight;
      return;
    }
    final completer = Completer<void>();
    _rendererInitFuture = completer.future;
    try {
      if (!kIsWeb && Platform.isAndroid) {
        try {
          await WebRTC.initialize(
            options: {
              'androidAudioConfiguration': _mediaAudioConfig.toMap(),
            },
          );
          if (_disposed) return;
          await Helper.setAndroidAudioConfiguration(_mediaAudioConfig);
        } catch (_) {}
        if (_disposed) return;
      }
      if (!_localRendererInitialized) {
        await localRenderer.initialize();
        _localRendererInitialized = true;
        if (_disposed) return;
      }
      if (!_remoteRendererInitialized) {
        await remoteRenderer.initialize();
        _remoteRendererInitialized = true;
        if (_disposed) return;
      }
      if (!_screenShareRendererInitialized) {
        await screenShareRenderer.initialize();
        _screenShareRendererInitialized = true;
        if (_disposed) return;
      }
      _renderersInitialized = true;
    } catch (e) {
      debugPrint('[CallStateProvider] renderer init error: $e');
    } finally {
      if (_disposed) {
        _disposeCoreRenderers();
      }
      _rendererInitFuture = null;
      if (!completer.isCompleted) {
        completer.complete();
      }
    }
  }

  Future<RTCVideoRenderer?> _ensureParticipantRenderer(String userId) async {
    if (_disposed) return null;
    final epoch = _accountEpoch;
    final opSeq = _callOpSeq;
    final expectedCallId = _activeCall?.id;
    final peerGen = _peerGen[userId] ?? 0;
    final existing = _participantRenderers[userId];
    if (existing != null) return existing;
    final renderer = RTCVideoRenderer();
    try {
      await renderer.initialize();
    } catch (e) {
      debugPrint('[CallStateProvider] participant renderer init error: $e');
      await _disposeRendererSafely(renderer);
      return null;
    }
    if (_disposed ||
        epoch != _accountEpoch ||
        opSeq != _callOpSeq ||
        (expectedCallId != null && _activeCall?.id != expectedCallId) ||
        (_peerGen[userId] ?? 0) != peerGen) {
      await _disposeRendererSafely(renderer);
      return null;
    }
    final concurrentExisting = _participantRenderers[userId];
    if (concurrentExisting != null) {
      await _disposeRendererSafely(renderer);
      return concurrentExisting;
    }
    _participantRenderers[userId] = renderer;
    return renderer;
  }

  /// Requests OS permissions for microphone, camera (if video), bluetooth, and notifications
  /// BEFORE calling flutter_webrtc's getUserMedia so Android never triggers the deprecated
  /// RequestPermissionsFragment crash.
  Future<void> _ensureCallPermissions({required bool video}) async {
    if (kIsWeb) return;
    if (!Platform.isAndroid && !Platform.isIOS) return;
    try {
      final permissionsToRequest = <Permission>[
        Permission.microphone,
        if (video) Permission.camera,
        if (Platform.isAndroid) Permission.bluetoothConnect,
        if (Platform.isAndroid) Permission.notification,
      ];
      await permissionsToRequest.request();
    } catch (e) {
      debugPrint('[CallStateProvider] permission request warning: $e');
    }
  }

  String _mapStartCallError({
    String? code,
    String? message,
    int? statusCode,
  }) {
    final normalizedCode = (code ?? '').trim().toUpperCase();
    final normalizedMsg = (message ?? '').trim();
    final lowerMsg = normalizedMsg.toLowerCase();

    switch (normalizedCode) {
      case 'USER_BUSY':
        return 'Собеседник сейчас занят в другом звонке';
      case 'CALL_BUSY':
        return 'Вы уже находитесь в другом звонке';
      case 'USER_BLOCKED':
      case 'USER_IS_BLOCKED':
        return 'Невозможно позвонить этому пользователю';
      case 'CALL_PRIVACY_RESTRICTED':
      case 'PRIVACY_RESTRICTED':
      case 'USER_PRIVACY_RESTRICTED':
        if (lowerMsg.contains('blocked')) {
          return 'Невозможно позвонить этому пользователю';
        }
        return 'Пользователь ограничил входящие звонки';
      case 'ACTIVE_ON_OTHER_DEVICE':
        return 'Звонок уже активен на другом устройстве';
      case 'NETWORK_ERROR':
        return 'Нет подключения к серверу';
    }

    if (lowerMsg.contains('user_busy') ||
        lowerMsg.contains('recipient is busy') ||
        lowerMsg.contains('peer is busy') ||
        lowerMsg.contains('busy on another call')) {
      return 'Собеседник сейчас занят в другом звонке';
    }
    if (lowerMsg.contains('call_busy') ||
        lowerMsg.contains('already in another call') ||
        lowerMsg.contains('already in a call') ||
        lowerMsg.contains('already in call')) {
      return 'Вы уже находитесь в другом звонке';
    }
    if (lowerMsg.contains('blocked')) {
      return 'Невозможно позвонить этому пользователю';
    }
    if (lowerMsg.contains('privacy') ||
        lowerMsg.contains('does not accept incoming calls') ||
        lowerMsg.contains('only accepts calls from contacts')) {
      return 'Пользователь ограничил входящие звонки';
    }
    if (statusCode == 409) {
      return 'Собеседник сейчас занят в другом звонке';
    }
    if (statusCode == 403) {
      return 'Невозможно позвонить этому пользователю';
    }
    if (normalizedMsg.isNotEmpty) {
      return normalizedMsg;
    }
    return 'Не удалось начать звонок';
  }

  bool _isStaleCallOp(int expectedEpoch, int expectedOpSeq) =>
      expectedEpoch != _accountEpoch ||
      expectedOpSeq != _callOpSeq ||
      _activeCall != null;

  bool _isAbortedMediaOp(
    int? expectedEpoch,
    int? expectedOpSeq, {
    String? expectedCallId,
  }) {
    if (expectedEpoch != null && expectedEpoch != _accountEpoch) return true;
    if (expectedOpSeq != null && expectedOpSeq != _callOpSeq) return true;
    if (expectedCallId != null) {
      return _activeCall?.id != expectedCallId;
    }
    if ((expectedEpoch != null || expectedOpSeq != null) &&
        _activeCall != null) {
      return true;
    }
    return false;
  }

  bool _matchesCallTarget(
    String? targetCallId,
    String? targetChatId,
    String eventCallId,
    String eventChatId,
  ) {
    final tId = targetCallId?.trim() ?? '';
    final eId = eventCallId.trim();
    final tIsRealServerId = tId.isNotEmpty && !tId.startsWith('local_');
    if (eId.isNotEmpty && tIsRealServerId) {
      return tId == eId;
    }
    if (eId.isNotEmpty && tId.isNotEmpty && tId == eId) {
      return true;
    }
    final tChat = targetChatId?.trim() ?? '';
    final eChat = eventChatId.trim();
    return eChat.isNotEmpty && tChat == eChat;
  }

  Future<void> _disposeMediaStreamSafely(MediaStream? stream) async {
    if (stream == null) return;
    try {
      for (final t in stream.getTracks()) {
        t.stop();
      }
      await stream.dispose();
    } catch (_) {}
  }

  Future<void> _cleanupAbortedOpStreams({
    MediaStream? acquiredUserStream,
    MediaStream? acquiredCameraStream,
    required int expectedEpoch,
    required int expectedOpSeq,
  }) async {
    final cam = acquiredCameraStream;
    final user = acquiredUserStream;
    final isSameCurrentOp =
        expectedEpoch == _accountEpoch && expectedOpSeq == _callOpSeq;

    if (cam != null) {
      final ownedByActiveCall =
          _activeCall != null && identical(_localCameraStream, cam);
      if (!ownedByActiveCall) {
        if (identical(_localCameraStream, cam)) {
          _localCameraStream = null;
          _isVideoOn = false;
          if (_renderersInitialized && identical(localRenderer.srcObject, cam)) {
            localRenderer.srcObject = null;
          }
        }
        await _disposeMediaStreamSafely(cam);
      }
    }

    if (user != null) {
      final ownedByActiveCall =
          _activeCall != null && identical(_localUserStream, user);
      if (!ownedByActiveCall) {
        if (identical(_localUserStream, user)) {
          _localUserStream = null;
        }
        await _disposeMediaStreamSafely(user);
      }
    }

    if (isSameCurrentOp && _activeCall == null) {
      await _cleanupAbortedStartMedia();
    } else if (_activeCall == null && !_isStartingOrTransferringCall) {
      unawaited(NotificationService().stopCallForegroundService());
    }
  }

  Future<void> _cleanupAbortedStartMedia() async {
    if (_activeCall != null) return;
    final camStream = _localCameraStream;
    final userStream = _localUserStream;
    _localCameraStream = null;
    _localUserStream = null;
    _isVideoOn = false;
    _isScreenSharing = false;
    if (_renderersInitialized) {
      localRenderer.srcObject = null;
    }
    unawaited(NotificationService().stopCallForegroundService());
    await _disposeMediaStreamSafely(camStream);
    await _disposeMediaStreamSafely(userStream);
  }

  /// Starts or joins a call in [chatId].
  Future<CallSession?> startOrJoinCall({
    required String chatId,
    required String chatTitle,
    String callType = 'voice',
    String? communityId,
    bool isVideo = false,
  }) async {
    // If we already have an active call in the same chat/callId, do not restart it.
    if (_activeCall != null &&
        (_activeCall!.chatId == chatId || _activeCall!.id == chatId)) {
      _lastCallError = null;
      _conflictCallId = null;
      _isMinimized = false;
      if (isVideo && !_isVideoOn) {
        await toggleVideo();
      }
      notifyListeners();
      return _activeCall;
    }

    if (_activeCall != null || _isStartingOrTransferringCall) {
      _lastCallError = _mapStartCallError(code: 'CALL_BUSY');
      notifyListeners();
      return null;
    }

    // If there is an incoming call matching this chat or callId, accept it.
    if (_incomingCall != null &&
        (_incomingCall!.chatId == chatId || _incomingCall!.id == chatId)) {
      return acceptIncomingCall(isVideo: isVideo);
    }

    // Check if chatId is actually a UUID callId (e.g. joining an existing call directly)
    final isUuidCallId = chatId.contains('-') && int.tryParse(chatId) == null;
    final opSeq = ++_callOpSeq;
    final epoch = _accountEpoch;
    _isStartingOrTransferringCall = true;
    _pendingCallId = isUuidCallId ? chatId : null;
    _pendingChatId = (!isUuidCallId && chatId.isNotEmpty) ? chatId : null;
    _bufferedPreJoinSignals.clear();
    _lastCallError = null;
    _conflictCallId = null;
    MediaStream? acquiredUserStream;
    MediaStream? acquiredCameraStream;
    try {
      await ensureRenderersInitialized();
      if (_isStaleCallOp(epoch, opSeq)) {
        await _cleanupAbortedOpStreams(
          acquiredUserStream: acquiredUserStream,
          acquiredCameraStream: acquiredCameraStream,
          expectedEpoch: epoch,
          expectedOpSeq: opSeq,
        );
        return null;
      }

      final fetchedUserId = await AuthService.getUserId();
      if (_isStaleCallOp(epoch, opSeq)) {
        await _cleanupAbortedOpStreams(
          acquiredUserStream: acquiredUserStream,
          acquiredCameraStream: acquiredCameraStream,
          expectedEpoch: epoch,
          expectedOpSeq: opSeq,
        );
        return null;
      }
      _currentUserId = fetchedUserId ?? _currentUserId ?? 'local';

      _isMuted = false;
      _isDeafened = false;
      _isHandRaised = false;
      _isVideoOn = isVideo;
      _isScreenSharing = false;
      _isMinimized = false;

      final isOneOnOne = callType == 'voice' || callType == 'video';
      final cachedPrivatePeerId = isOneOnOne && chatId.isNotEmpty
          ? ChatInstantCache.instance.getSync(chatId)?.chat?.otherUserId
          : null;
      final foregroundTitle = (isOneOnOne &&
              ContactsService.shouldResolveUserIdentity(cachedPrivatePeerId))
          ? ContactsService.resolvePeerName(cachedPrivatePeerId, chatTitle)
          : chatTitle;
      await _ensureCallPermissions(video: isVideo);
      if (_isStaleCallOp(epoch, opSeq)) {
        await _cleanupAbortedOpStreams(
          acquiredUserStream: acquiredUserStream,
          acquiredCameraStream: acquiredCameraStream,
          expectedEpoch: epoch,
          expectedOpSeq: opSeq,
        );
        return null;
      }

      await _configureCallAudioSession();
      if (_isStaleCallOp(epoch, opSeq)) {
        await _cleanupAbortedOpStreams(
          acquiredUserStream: acquiredUserStream,
          acquiredCameraStream: acquiredCameraStream,
          expectedEpoch: epoch,
          expectedOpSeq: opSeq,
        );
        return null;
      }

      final isCommunityInitial =
          (communityId != null && communityId.isNotEmpty) ||
              CommunityService.isCommunityChannelId(chatId);
      await NotificationService().startCallForegroundService(
        title: foregroundTitle.isNotEmpty ? foregroundTitle : 'Активный звонок',
        isVideo: isVideo,
        isScreenShare: false,
        isMuted: _isMuted,
        isCommunity: isCommunityInitial,
        isStage: callType == 'stage',
        chatId: chatId,
      );
      if (_isStaleCallOp(epoch, opSeq)) {
        await _cleanupAbortedOpStreams(
          acquiredUserStream: acquiredUserStream,
          acquiredCameraStream: acquiredCameraStream,
          expectedEpoch: epoch,
          expectedOpSeq: opSeq,
        );
        return null;
      }

      await _acquireUserMedia(
        audio: true,
        video: isVideo,
        expectedEpoch: epoch,
        expectedOpSeq: opSeq,
      );
      if (_isStaleCallOp(epoch, opSeq)) {
        await _cleanupAbortedOpStreams(
          acquiredUserStream: acquiredUserStream,
          acquiredCameraStream: acquiredCameraStream,
          expectedEpoch: epoch,
          expectedOpSeq: opSeq,
        );
        return null;
      }
      acquiredUserStream = _localUserStream;
      acquiredCameraStream = _localCameraStream;

      CallSession? session;
      if (isUuidCallId) {
        session = await CallService.acceptCall(chatId, isVideo: isVideo);
      } else {
        session = await CallService.startCall(
          chatId: chatId,
          callType: callType,
          isVideo: isVideo,
          title: chatTitle,
        );
      }
      if (_isStaleCallOp(epoch, opSeq)) {
        await _cleanupAbortedOpStreams(
          acquiredUserStream: acquiredUserStream,
          acquiredCameraStream: acquiredCameraStream,
          expectedEpoch: epoch,
          expectedOpSeq: opSeq,
        );
        return null;
      }

      if (session != null && session.isActiveOnOtherDevice) {
        await _cleanupAbortedStartMedia();
        if (_isStaleCallOp(epoch, opSeq)) return null;
        _conflictCallId = session.id;
        _lastCallError = 'Звонок уже активен на другом устройстве';
        notifyListeners();
        return null;
      }

      if (session == null) {
        await _cleanupAbortedStartMedia();
        if (_isStaleCallOp(epoch, opSeq)) return null;
        _lastCallError = _mapStartCallError(
          code: CallService.lastStartErrorCode,
          message: CallService.lastStartErrorMessage,
          statusCode: CallService.lastStartStatusCode,
        );
        notifyListeners();
        return null;
      }

      final currentUserId = _currentUserId ?? 'local';
      final currentUsername =
          AccountManager().currentAccount?.displayName ??
          AccountManager().currentAccount?.username ??
          'You';
      final currentAvatar = AccountManager().currentAccount?.avatarUrl;

      if (session.participants.isEmpty) {
        session = session.copyWith(
          title: session.title.isNotEmpty ? session.title : chatTitle,
          participants: [
            CallParticipant(
              userId: currentUserId,
              displayName: currentUsername,
              username: currentUsername,
              avatarUrl: currentAvatar,
              role: 'host',
              state: 'connected',
              isMuted: false,
              isVideoOn: isVideo,
            ),
          ],
        );
      } else if (session.title.isEmpty) {
        session = session.copyWith(title: chatTitle);
      }

      // For 1-on-1 calls initiated by us, keep status as 'ringing' until a remote participant is connected
      if (isOneOnOne && !isUuidCallId) {
        final hasRemoteConnected = session.participants.any(
          (p) =>
              p.userId.isNotEmpty &&
              p.userId != currentUserId &&
              p.userId != 'local' &&
              p.state == 'connected',
        );
        if (!hasRemoteConnected && session.status != 'ringing') {
          session = session.copyWith(status: 'ringing');
        }
      }

      if (communityId != null &&
          communityId.isNotEmpty &&
          (session.communityId == null || session.communityId!.isEmpty)) {
        session = session.copyWith(communityId: communityId);
      }

      _activeCall = session;
      final myServerParticipant = session.participants
          .where((p) => p.userId == currentUserId)
          .firstOrNull;
      if (myServerParticipant != null) {
        _isHandRaised = myServerParticipant.isHandRaised;
        final isStageListener = session.callType == 'stage' &&
            myServerParticipant.role == 'listener';
        if (myServerParticipant.serverMuted ||
            myServerParticipant.isMuted ||
            isStageListener) {
          _isMuted = true;
          for (final t in _localUserStream?.getAudioTracks() ?? const []) {
            t.enabled = false;
          }
        }
        if (isStageListener) {
          _forceDisableLocalVideo(disposeStream: true);
        }
        if (myServerParticipant.serverDeafened) {
          _isDeafened = true;
          _applyDeafenedStateToRemoteAudio();
        }
      }
      unawaited(_syncOngoingCallNotification());
      if (session.iceServers != null) {
        updateIceServers(session.iceServers);
      }
      if (session.status == 'ringing') {
        _timer?.cancel();
        _timer = null;
        _elapsed = Duration.zero;
        _startRingingTimeout();
      } else {
        _ringingTimeoutTimer?.cancel();
        _startTimer(session.startedAt);
      }

      if (session.streams.isNotEmpty) {
        _focusedStream = session.streams.first;
        for (final s in session.streams) {
          unawaited(ensureStreamRenderer(s.streamerId));
        }
      }
      notifyListeners();

      // Relay incoming call notification over WebSocket only in offline/local fallback mode
      // (for server-backed calls, POST /calls already broadcasts call.incoming + FCM push).
      if (session.id.startsWith('local_')) {
        _broadcastWebRtcCallRelay(session.chatId, 'call_incoming', {
          'call': session.copyWith(title: currentUsername).toJson(),
          'caller_id': currentUserId,
          'caller_name': currentUsername,
          'video_enabled': isVideo,
        });
      }

      final shouldInitiateOffers = isOneOnOne && !isUuidCallId;
      await _syncPeerConnections(initiateOffers: shouldInitiateOffers);
      if (_disposed ||
          epoch != _accountEpoch ||
          opSeq != _callOpSeq ||
          _activeCall?.id != session.id) {
        return null;
      }
      _replayBufferedPreJoinSignals(
        epoch: epoch,
        opSeq: opSeq,
        expectedCallId: session.id,
      );

      // Fallback: if remote peers haven't sent an offer within 1200ms, initiate offer from our side
      final activeSessionId = session.id;
      Future.delayed(const Duration(milliseconds: 1200), () async {
        if (_disposed ||
            epoch != _accountEpoch ||
            opSeq != _callOpSeq ||
            _activeCall?.id != activeSessionId) {
          return;
        }
        for (final entry in _peerConnections.entries.toList()) {
          if (_disposed ||
              epoch != _accountEpoch ||
              opSeq != _callOpSeq ||
              _activeCall?.id != activeSessionId) {
            return;
          }
          final peerId = entry.key;
          final pc = entry.value;
          if (_peerConnections[peerId] != pc) continue;
          try {
            final remoteDesc = await pc.getRemoteDescription();
            if (_disposed ||
                epoch != _accountEpoch ||
                opSeq != _callOpSeq ||
                _activeCall?.id != activeSessionId) {
              return;
            }
            if (_peerConnections[peerId] != pc) continue;
            if (remoteDesc == null &&
                pc.signalingState ==
                    RTCSignalingState.RTCSignalingStateStable) {
              await _createAndSendOffer(peerId, pc);
            }
          } catch (_) {}
        }
      });

      return _resolveCallSession(_activeCall ?? session);
    } finally {
      if (_callOpSeq == opSeq) {
        _isStartingOrTransferringCall = false;
        _pendingCallId = null;
        _pendingChatId = null;
        _bufferedPreJoinSignals.clear();
      }
    }
  }

  /// Transfers an ongoing call from another device to this device.
  Future<bool> transferCallToThisDevice(
    String callId, {
    String? chatId,
    String? chatTitle,
    bool isVideo = false,
  }) async {
    if (_activeCall != null) {
      if (_activeCall!.id == callId) {
        setMinimized(false);
        return true;
      }
      _lastCallError = _mapStartCallError(code: 'CALL_BUSY');
      notifyListeners();
      return false;
    }
    if (_isStartingOrTransferringCall) {
      _lastCallError = _mapStartCallError(code: 'CALL_BUSY');
      notifyListeners();
      return false;
    }

    final resolvedChatId = (chatId != null && chatId.isNotEmpty)
        ? chatId
        : (_otherDeviceActiveCallId == callId ? _otherDeviceActiveChatId : null);
    final opSeq = ++_callOpSeq;
    final epoch = _accountEpoch;
    _isStartingOrTransferringCall = true;
    _pendingCallId = callId.isNotEmpty ? callId : null;
    _pendingChatId =
        (resolvedChatId != null && resolvedChatId.isNotEmpty)
            ? resolvedChatId
            : null;
    _bufferedPreJoinSignals.clear();
    _lastCallError = null;
    var acceptCalled = false;
    MediaStream? acquiredUserStream;
    MediaStream? acquiredCameraStream;
    try {
      _conflictCallId = null;
      await ensureRenderersInitialized();
      if (_isStaleCallOp(epoch, opSeq)) {
        await _cleanupAbortedOpStreams(
          acquiredUserStream: acquiredUserStream,
          acquiredCameraStream: acquiredCameraStream,
          expectedEpoch: epoch,
          expectedOpSeq: opSeq,
        );
        return false;
      }
      final fetchedUserId = await AuthService.getUserId();
      if (_isStaleCallOp(epoch, opSeq)) {
        await _cleanupAbortedOpStreams(
          acquiredUserStream: acquiredUserStream,
          acquiredCameraStream: acquiredCameraStream,
          expectedEpoch: epoch,
          expectedOpSeq: opSeq,
        );
        return false;
      }
      _currentUserId = fetchedUserId ?? _currentUserId ?? 'local';
      _isMuted = false;
      _isDeafened = false;
      _isHandRaised = false;
      _isVideoOn = isVideo;
      _isScreenSharing = false;
      _isMinimized = false;
      await _ensureCallPermissions(video: isVideo);
      if (_isStaleCallOp(epoch, opSeq)) {
        await _cleanupAbortedOpStreams(
          acquiredUserStream: acquiredUserStream,
          acquiredCameraStream: acquiredCameraStream,
          expectedEpoch: epoch,
          expectedOpSeq: opSeq,
        );
        return false;
      }
      await _configureCallAudioSession();
      if (_isStaleCallOp(epoch, opSeq)) {
        await _cleanupAbortedOpStreams(
          acquiredUserStream: acquiredUserStream,
          acquiredCameraStream: acquiredCameraStream,
          expectedEpoch: epoch,
          expectedOpSeq: opSeq,
        );
        return false;
      }
      await NotificationService().startCallForegroundService(
        title: chatTitle != null && chatTitle.isNotEmpty
            ? chatTitle
            : 'Активный звонок',
        isVideo: isVideo,
        isScreenShare: false,
        isMuted: _isMuted,
      );
      if (_isStaleCallOp(epoch, opSeq)) {
        await _cleanupAbortedOpStreams(
          acquiredUserStream: acquiredUserStream,
          acquiredCameraStream: acquiredCameraStream,
          expectedEpoch: epoch,
          expectedOpSeq: opSeq,
        );
        return false;
      }
      await _acquireUserMedia(
        audio: true,
        video: isVideo,
        expectedEpoch: epoch,
        expectedOpSeq: opSeq,
      );
      if (_isStaleCallOp(epoch, opSeq)) {
        await _cleanupAbortedOpStreams(
          acquiredUserStream: acquiredUserStream,
          acquiredCameraStream: acquiredCameraStream,
          expectedEpoch: epoch,
          expectedOpSeq: opSeq,
        );
        return false;
      }
      acquiredUserStream = _localUserStream;
      acquiredCameraStream = _localCameraStream;

      acceptCalled = true;
      var session = await CallService.acceptCall(
        callId,
        isVideo: isVideo,
        forceTransfer: true,
      );
      if (_isStaleCallOp(epoch, opSeq)) {
        await _cleanupAbortedOpStreams(
          acquiredUserStream: acquiredUserStream,
          acquiredCameraStream: acquiredCameraStream,
          expectedEpoch: epoch,
          expectedOpSeq: opSeq,
        );
        return false;
      }
      if (session != null && !session.isActiveOnOtherDevice) {
        if (session.title.isEmpty &&
            chatTitle != null &&
            chatTitle.isNotEmpty) {
          session = session.copyWith(title: chatTitle);
        }
        _activeCall = session;
        final currentUserId = _currentUserId ?? 'local';
        final myServerParticipant = session.participants
            .where((p) => p.userId == currentUserId)
            .firstOrNull;
        if (myServerParticipant != null) {
          _isHandRaised = myServerParticipant.isHandRaised;
          final isStageListener = session.callType == 'stage' &&
              myServerParticipant.role == 'listener';
          if (myServerParticipant.serverMuted ||
              myServerParticipant.isMuted ||
              isStageListener) {
            _isMuted = true;
            for (final t in _localUserStream?.getAudioTracks() ?? const []) {
              t.enabled = false;
            }
          }
          if (isStageListener) {
            _forceDisableLocalVideo(disposeStream: true);
          }
          if (myServerParticipant.serverDeafened) {
            _isDeafened = true;
            _applyDeafenedStateToRemoteAudio();
          }
        }
        if (session.iceServers != null) {
          updateIceServers(session.iceServers);
        }
        _ringingTimeoutTimer?.cancel();
        _startTimer(session.startedAt);
        unawaited(_syncOngoingCallNotification());
        if (session.streams.isNotEmpty) {
          _focusedStream = session.streams.first;
          for (final s in session.streams) {
            unawaited(ensureStreamRenderer(s.streamerId));
          }
        }
        await _syncPeerConnections(initiateOffers: false);
        if (_disposed ||
            epoch != _accountEpoch ||
            opSeq != _callOpSeq ||
            _activeCall?.id != session.id) {
          return false;
        }
        _replayBufferedPreJoinSignals(
          epoch: epoch,
          opSeq: opSeq,
          expectedCallId: session.id,
        );
        // Fallback: if remote peers haven't sent an offer within 850ms after transfer,
        // initiate offer from our side so neither peer stalls in polite/passive deadlock.
        final activeSessionId = session.id;
        Future.delayed(const Duration(milliseconds: 850), () async {
          if (_disposed ||
              epoch != _accountEpoch ||
              opSeq != _callOpSeq ||
              _activeCall?.id != activeSessionId) {
            return;
          }
          for (final entry in _peerConnections.entries.toList()) {
            if (_disposed ||
                epoch != _accountEpoch ||
                opSeq != _callOpSeq ||
                _activeCall?.id != activeSessionId) {
              return;
            }
            final peerId = entry.key;
            final pc = entry.value;
            if (_peerConnections[peerId] != pc) continue;
            try {
              final remoteDesc = await pc.getRemoteDescription();
              if (_disposed ||
                  epoch != _accountEpoch ||
                  opSeq != _callOpSeq ||
                  _activeCall?.id != activeSessionId) {
                return;
              }
              if (_peerConnections[peerId] != pc) continue;
              if (remoteDesc == null &&
                  pc.signalingState ==
                      RTCSignalingState.RTCSignalingStateStable) {
                await _createAndSendOffer(peerId, pc);
              }
            } catch (_) {}
          }
        });
        notifyListeners();
        return true;
      }
      await _cleanupAbortedStartMedia();
      if (_isStaleCallOp(epoch, opSeq)) return false;
      _lastCallError = _mapStartCallError(
        code: CallService.lastStartErrorCode,
        message: CallService.lastStartErrorMessage ??
            (CallService.lastStartErrorCode == null &&
                    CallService.lastStartStatusCode == null
                ? 'Не удалось перенести звонок'
                : null),
        statusCode: CallService.lastStartStatusCode,
      );
    } catch (e) {
      debugPrint('[CallStateProvider] transferCallToThisDevice error: $e');
      if (_isStaleCallOp(epoch, opSeq)) {
        await _cleanupAbortedOpStreams(
          acquiredUserStream: acquiredUserStream,
          acquiredCameraStream: acquiredCameraStream,
          expectedEpoch: epoch,
          expectedOpSeq: opSeq,
        );
        return false;
      }
      await _cleanupAbortedStartMedia();
      if (_isStaleCallOp(epoch, opSeq)) return false;
      _lastCallError = acceptCalled
          ? _mapStartCallError(
              code: CallService.lastStartErrorCode,
              message: CallService.lastStartErrorMessage ??
                  'Не удалось перенести звонок',
              statusCode: CallService.lastStartStatusCode,
            )
          : _mapStartCallError(message: 'Не удалось перенести звонок');
    } finally {
      if (_callOpSeq == opSeq) {
        _isStartingOrTransferringCall = false;
        _pendingCallId = null;
        _pendingChatId = null;
        _bufferedPreJoinSignals.clear();
      }
    }
    if (epoch != _accountEpoch || opSeq != _callOpSeq) {
      return false;
    }
    notifyListeners();
    return false;
  }

  /// Accepts the currently ringing [_incomingCall].
  Future<CallSession?> acceptIncomingCall({bool? isVideo}) async {
    if (_activeCall != null || _isStartingOrTransferringCall) {
      _lastCallError = _mapStartCallError(code: 'CALL_BUSY');
      notifyListeners();
      return null;
    }

    final incoming = _incomingCall;
    if (incoming == null) return null;

    final opSeq = ++_callOpSeq;
    final epoch = _accountEpoch;
    _isStartingOrTransferringCall = true;
    _pendingCallId = incoming.id.isNotEmpty ? incoming.id : null;
    _pendingChatId = incoming.chatId.isNotEmpty ? incoming.chatId : null;
    _bufferedPreJoinSignals.clear();
    _incomingCall = null;
    _showIncomingCallScreen = false;
    _lastCallError = null;
    _conflictCallId = null;
    _ringingTimeoutTimer?.cancel();
    unawaited(
      NotificationService().cancelIncomingCallNotification(
        callId: incoming.id,
        chatId: incoming.chatId,
      ),
    );
    notifyListeners();

    MediaStream? acquiredUserStream;
    MediaStream? acquiredCameraStream;
    try {
      await ensureRenderersInitialized();
      if (_isStaleCallOp(epoch, opSeq)) {
        await _cleanupAbortedOpStreams(
          acquiredUserStream: acquiredUserStream,
          acquiredCameraStream: acquiredCameraStream,
          expectedEpoch: epoch,
          expectedOpSeq: opSeq,
        );
        return null;
      }

      final fetchedUserId = await AuthService.getUserId();
      if (_isStaleCallOp(epoch, opSeq)) {
        await _cleanupAbortedOpStreams(
          acquiredUserStream: acquiredUserStream,
          acquiredCameraStream: acquiredCameraStream,
          expectedEpoch: epoch,
          expectedOpSeq: opSeq,
        );
        return null;
      }
      _currentUserId = fetchedUserId ?? _currentUserId ?? 'local';

      final useVideo = isVideo ?? incoming.isVideo;
      _isMuted = false;
      _isDeafened = false;
      _isHandRaised = false;
      _isVideoOn = useVideo;
      _isScreenSharing = false;
      _isMinimized = false;

      final resolvedIncoming = _resolveCallSession(incoming);
      await _ensureCallPermissions(video: useVideo);
      if (_isStaleCallOp(epoch, opSeq)) {
        await _cleanupAbortedOpStreams(
          acquiredUserStream: acquiredUserStream,
          acquiredCameraStream: acquiredCameraStream,
          expectedEpoch: epoch,
          expectedOpSeq: opSeq,
        );
        return null;
      }

      await _configureCallAudioSession();
      if (_isStaleCallOp(epoch, opSeq)) {
        await _cleanupAbortedOpStreams(
          acquiredUserStream: acquiredUserStream,
          acquiredCameraStream: acquiredCameraStream,
          expectedEpoch: epoch,
          expectedOpSeq: opSeq,
        );
        return null;
      }

      final isCommunityIncoming =
          (resolvedIncoming.communityId != null &&
                  resolvedIncoming.communityId!.isNotEmpty) ||
              CommunityService.isCommunityChannelId(resolvedIncoming.chatId);
      await NotificationService().startCallForegroundService(
        title: resolvedIncoming.title.isNotEmpty
            ? resolvedIncoming.title
            : 'Активный звонок',
        isVideo: useVideo,
        isScreenShare: false,
        isMuted: _isMuted,
        isCommunity: isCommunityIncoming,
        isStage: resolvedIncoming.callType == 'stage',
        callId: resolvedIncoming.id,
        chatId: resolvedIncoming.chatId,
        startedAtMs: resolvedIncoming.startedAt.millisecondsSinceEpoch,
      );
      if (_isStaleCallOp(epoch, opSeq)) {
        await _cleanupAbortedOpStreams(
          acquiredUserStream: acquiredUserStream,
          acquiredCameraStream: acquiredCameraStream,
          expectedEpoch: epoch,
          expectedOpSeq: opSeq,
        );
        return null;
      }

      await _acquireUserMedia(
        audio: true,
        video: useVideo,
        expectedEpoch: epoch,
        expectedOpSeq: opSeq,
      );
      if (_isStaleCallOp(epoch, opSeq)) {
        await _cleanupAbortedOpStreams(
          acquiredUserStream: acquiredUserStream,
          acquiredCameraStream: acquiredCameraStream,
          expectedEpoch: epoch,
          expectedOpSeq: opSeq,
        );
        return null;
      }
      acquiredUserStream = _localUserStream;
      acquiredCameraStream = _localCameraStream;

      final currentUserId = _currentUserId ?? 'local';
      final currentUsername =
          AccountManager().currentAccount?.displayName ??
          AccountManager().currentAccount?.username ??
          'You';
      final currentAvatar = AccountManager().currentAccount?.avatarUrl;
      final myParticipant = CallParticipant(
        userId: currentUserId,
        displayName: currentUsername,
        username: currentUsername,
        avatarUrl: currentAvatar,
        role: 'speaker',
        state: 'connected',
        isMuted: false,
        isVideoOn: _isVideoOn,
      );

      final initialParticipants = <CallParticipant>[
        ...incoming.participants
            .where((p) => p.userId != currentUserId)
            .map(
              (p) => p.state == 'ringing' ? p.copyWith(state: 'connected') : p,
            ),
        myParticipant,
      ];

      final now = DateTime.now();
      var session = incoming.copyWith(
        status: 'active',
        isVideo: useVideo,
        startedAt: now,
        participants: initialParticipants,
        title: incoming.title,
      );

      // Set _activeCall and initialize RTCPeerConnections with local audio/video tracks
      // BEFORE calling CallService.acceptCall so we are ready the instant caller's SDP offer arrives.
      _activeCall = session;
      _startTimer(now);
      unawaited(_syncOngoingCallNotification());
      notifyListeners();
      await _syncPeerConnections(initiateOffers: false);
      if (_disposed ||
          epoch != _accountEpoch ||
          opSeq != _callOpSeq ||
          _activeCall?.id != incoming.id) {
        return null;
      }
      _replayBufferedPreJoinSignals(
        epoch: epoch,
        opSeq: opSeq,
        expectedCallId: session.id,
      );

      if (!incoming.id.startsWith('local_')) {
        final accepted = await CallService.acceptCall(
          incoming.id,
          isVideo: _isVideoOn,
        );
        if (epoch != _accountEpoch ||
            opSeq != _callOpSeq ||
            _activeCall?.id != incoming.id) {
          return null;
        }
        if (accepted == null) {
          final errMsg = _mapStartCallError(
            code: CallService.lastStartErrorCode,
            message: CallService.lastStartErrorMessage,
            statusCode: CallService.lastStartStatusCode,
          );
          await _leaveCallInternal(
            notifyServer: false,
            awaitTeardown: true,
            setLastCallError: errMsg,
          );
          return null;
        }
        if (accepted.isActiveOnOtherDevice) {
          const conflictMsg = 'Звонок уже активен на другом устройстве';
          await _leaveCallInternal(
            notifyServer: false,
            awaitTeardown: true,
            setConflictCallId: accepted.id,
            setLastCallError: conflictMsg,
          );
          return null;
        }

        final myAcceptedParticipant = accepted.participants
            .where((p) => p.userId == currentUserId)
            .firstOrNull;
        final isAcceptedStageListener = myAcceptedParticipant != null &&
            accepted.callType == 'stage' &&
            myAcceptedParticipant.role == 'listener';
        if (myAcceptedParticipant != null) {
          _isHandRaised = myAcceptedParticipant.isHandRaised;
          if (myAcceptedParticipant.serverMuted ||
              myAcceptedParticipant.isMuted ||
              isAcceptedStageListener) {
            _isMuted = true;
            for (final t in _localUserStream?.getAudioTracks() ?? const []) {
              t.enabled = false;
            }
          }
          if (isAcceptedStageListener) {
            _forceDisableLocalVideo(disposeStream: true);
          }
          if (myAcceptedParticipant.serverDeafened) {
            _isDeafened = true;
            _applyDeafenedStateToRemoteAudio();
          }
        }

        final mergedSelfParticipant = myAcceptedParticipant != null
            ? myAcceptedParticipant.copyWith(
                state: 'connected',
                isVideoOn: _isVideoOn,
                isMuted: myAcceptedParticipant.serverMuted ||
                    isAcceptedStageListener ||
                    _isMuted,
                isDeafened:
                    myAcceptedParticipant.serverDeafened || _isDeafened,
                isHandRaised: _isHandRaised,
              )
            : myParticipant.copyWith(
                isMuted: _isMuted,
                isDeafened: _isDeafened,
                isHandRaised: _isHandRaised,
              );

        final mergedParticipants = <CallParticipant>[
          ...accepted.participants
              .where((p) => p.userId != currentUserId)
              .map(
                (p) =>
                    p.state == 'ringing' ? p.copyWith(state: 'connected') : p,
              ),
          mergedSelfParticipant,
        ];
        session = accepted.copyWith(
          status: 'active',
          isVideo: isAcceptedStageListener ? accepted.isVideo : useVideo,
          startedAt: now,
          participants: mergedParticipants,
          title: accepted.title.isNotEmpty ? accepted.title : incoming.title,
        );
        _activeCall = session;
        if (session.streams.isNotEmpty) {
          _focusedStream = session.streams.first;
          for (final s in session.streams) {
            unawaited(ensureStreamRenderer(s.streamerId));
          }
        }
        unawaited(_syncOngoingCallNotification());
        notifyListeners();
        await _syncPeerConnections(initiateOffers: false);
        if (epoch != _accountEpoch ||
            opSeq != _callOpSeq ||
            _activeCall?.id != session.id) {
          return null;
        }
      } else {
        _broadcastWebRtcCallRelay(session.chatId, 'call_accepted', {
          'call_id': session.id,
          'chat_id': session.chatId,
          'user_id': currentUserId,
          'accepted_by': currentUserId,
          'participant': myParticipant.toJson(),
          'call': session.toJson(),
        });
      }

      // Fallback: if caller hasn't sent an offer within 850ms, initiate offer from our side
      final activeSessionId = session.id;
      Future.delayed(const Duration(milliseconds: 850), () async {
        if (epoch != _accountEpoch ||
            opSeq != _callOpSeq ||
            _activeCall?.id != activeSessionId) {
          return;
        }
        for (final entry in _peerConnections.entries.toList()) {
          if (epoch != _accountEpoch ||
              opSeq != _callOpSeq ||
              _activeCall?.id != activeSessionId) {
            return;
          }
          final peerId = entry.key;
          final pc = entry.value;
          if (_peerConnections[peerId] != pc) continue;
          try {
            final remoteDesc = await pc.getRemoteDescription();
            if (epoch != _accountEpoch ||
                opSeq != _callOpSeq ||
                _activeCall?.id != activeSessionId) {
              return;
            }
            if (_peerConnections[peerId] != pc) continue;
            if (remoteDesc == null &&
                pc.signalingState == RTCSignalingState.RTCSignalingStateStable) {
              await _createAndSendOffer(peerId, pc);
            }
          } catch (_) {}
        }
      });

      return _resolveCallSession(session);
    } catch (e) {
      debugPrint('[CallStateProvider] acceptIncomingCall error: $e');
      if (epoch != _accountEpoch || opSeq != _callOpSeq) {
        await _cleanupAbortedOpStreams(
          acquiredUserStream: acquiredUserStream,
          acquiredCameraStream: acquiredCameraStream,
          expectedEpoch: epoch,
          expectedOpSeq: opSeq,
        );
        return null;
      }
      if (_activeCall?.id == incoming.id) {
        await _leaveCallInternal(
          notifyServer: false,
          awaitTeardown: true,
          setLastCallError: _mapStartCallError(
            message: 'Не удалось принять звонок',
          ),
        );
        return null;
      }
      if (_activeCall != null) {
        await _cleanupAbortedOpStreams(
          acquiredUserStream: acquiredUserStream,
          acquiredCameraStream: acquiredCameraStream,
          expectedEpoch: epoch,
          expectedOpSeq: opSeq,
        );
        return null;
      }
      await _cleanupAbortedStartMedia();
      if (_isStaleCallOp(epoch, opSeq)) return null;
      _lastCallError = _mapStartCallError(message: 'Не удалось принять звонок');
      notifyListeners();
      return null;
    } finally {
      if (_callOpSeq == opSeq) {
        _isStartingOrTransferringCall = false;
        _pendingCallId = null;
        _pendingChatId = null;
        _bufferedPreJoinSignals.clear();
      }
    }
  }

  /// Declines the currently ringing [_incomingCall].
  Future<void> declineIncomingCall() async {
    final incoming = _incomingCall;
    if (incoming == null) return;
    _incomingCall = null;
    _showIncomingCallScreen = false;
    notifyListeners();
    unawaited(
      NotificationService().cancelIncomingCallNotification(
        callId: incoming.id,
        chatId: incoming.chatId,
      ),
    );
    _broadcastWebRtcCallRelay(incoming.chatId, 'call_ended', {
      'call_id': incoming.id,
      'chat_id': incoming.chatId,
      'reason': 'declined',
    });
    if (!incoming.id.startsWith('local_')) {
      await CallService.declineCall(incoming.id);
    }
  }

  Future<void> _acquireUserMedia({
    required bool audio,
    required bool video,
    int? expectedEpoch,
    int? expectedOpSeq,
  }) async {
    await ensureRenderersInitialized();
    if (_isAbortedMediaOp(expectedEpoch, expectedOpSeq)) return;
    await _configureCallAudioSession();
    if (_isAbortedMediaOp(expectedEpoch, expectedOpSeq)) return;

    MediaStream? newlyAcquiredAudio;
    MediaStream? newlyAcquiredCamera;
    Future<void> disposeNewlyAcquired() async {
      if (newlyAcquiredCamera != null &&
          !(_activeCall != null &&
              identical(_localCameraStream, newlyAcquiredCamera))) {
        if (identical(_localCameraStream, newlyAcquiredCamera)) {
          _localCameraStream = null;
          _isVideoOn = false;
          if (_renderersInitialized &&
              identical(localRenderer.srcObject, newlyAcquiredCamera)) {
            localRenderer.srcObject = null;
          }
        }
        await _disposeMediaStreamSafely(newlyAcquiredCamera);
      }
      if (newlyAcquiredAudio != null &&
          !(_activeCall != null &&
              identical(_localUserStream, newlyAcquiredAudio))) {
        if (identical(_localUserStream, newlyAcquiredAudio)) {
          _localUserStream = null;
        }
        await _disposeMediaStreamSafely(newlyAcquiredAudio);
      }
    }

    // 1. Acquire microphone audio stream if not already active
    if (audio &&
        (_localUserStream == null ||
            _localUserStream!.getAudioTracks().isEmpty)) {
      try {
        final audioConstraints = await _resolveCallAudioConstraints(
          hiFiMusicMode: _highFidelityAudio,
        );
        final audioStream = await navigator.mediaDevices.getUserMedia({
          'audio': audioConstraints,
          'video': false,
        });
        if (_isAbortedMediaOp(expectedEpoch, expectedOpSeq)) {
          await _disposeMediaStreamSafely(audioStream);
          return;
        }
        newlyAcquiredAudio = audioStream;
        _localUserStream = audioStream;
        for (final t in audioStream.getAudioTracks()) {
          t.enabled = !_isMuted;
        }
      } catch (e) {
        debugPrint('[CallStateProvider] getUserMedia(audio) error: $e');
      }
    }

    // 2. Acquire camera video stream separately if requested
    if (video) {
      final cameraBefore = _localCameraStream;
      final cameraAcquired = await _acquireCameraVideoStream(
        expectedEpoch: expectedEpoch,
        expectedOpSeq: expectedOpSeq,
      );
      if (cameraAcquired && !identical(_localCameraStream, cameraBefore)) {
        newlyAcquiredCamera = _localCameraStream;
      }
      if (_isAbortedMediaOp(expectedEpoch, expectedOpSeq)) {
        await disposeNewlyAcquired();
        return;
      }
    } else {
      if (_isAbortedMediaOp(expectedEpoch, expectedOpSeq)) {
        await disposeNewlyAcquired();
        return;
      }
      _isVideoOn = false;
    }

    await _configureCallAudioSession();
    if (_isAbortedMediaOp(expectedEpoch, expectedOpSeq)) {
      await disposeNewlyAcquired();
      return;
    }
    notifyListeners();
  }

  Future<bool> _acquireCameraVideoStream({
    int? expectedEpoch,
    int? expectedOpSeq,
    String? expectedCallId,
  }) async {
    await ensureRenderersInitialized();
    if (_isAbortedMediaOp(
      expectedEpoch,
      expectedOpSeq,
      expectedCallId: expectedCallId,
    )) {
      return false;
    }
    try {
      final existingVideoTracks =
          _localCameraStream?.getVideoTracks() ?? const [];
      if (existingVideoTracks.isNotEmpty) {
        for (final t in existingVideoTracks) {
          t.enabled = true;
        }
        if (_renderersInitialized) {
          localRenderer.srcObject = _localCameraStream;
        }
        _isVideoOn = true;
        return true;
      }

      final videoStream = await navigator.mediaDevices.getUserMedia({
        'audio': false,
        'video': {
          'facingMode': 'user',
        },
      });
      if (_isAbortedMediaOp(
        expectedEpoch,
        expectedOpSeq,
        expectedCallId: expectedCallId,
      )) {
        await _disposeMediaStreamSafely(videoStream);
        return false;
      }
      final tracks = videoStream.getVideoTracks();
      if (tracks.isEmpty) {
        await _disposeMediaStreamSafely(videoStream);
        _isVideoOn = false;
        return false;
      }
      for (final t in tracks) {
        t.enabled = true;
      }
      _localCameraStream = videoStream;
      if (_renderersInitialized) {
        localRenderer.srcObject = videoStream;
      }
      _isVideoOn = true;
      return true;
    } catch (e) {
      debugPrint('[CallStateProvider] _acquireCameraVideoStream error: $e');
      if (!_isAbortedMediaOp(
        expectedEpoch,
        expectedOpSeq,
        expectedCallId: expectedCallId,
      )) {
        _isVideoOn = false;
      }
      return false;
    }
  }

  // ===========================================================================
  // Multi-Peer WebRTC Connection & Signaling Management
  // ===========================================================================

  bool _isPolitePeer(String remotePeerId) {
    final myId = _currentUserId ?? '';
    final myInt = int.tryParse(myId);
    final peerInt = int.tryParse(remotePeerId);
    if (myInt != null && peerInt != null) {
      return myInt < peerInt;
    }
    return myId.compareTo(remotePeerId) < 0;
  }

  Future<void> _syncPeerConnections({
    bool initiateOffers = false,
    String? forceOfferToPeerId,
  }) async {
    final call = _activeCall;
    if (call == null) return;
    final epoch = _accountEpoch;
    final opSeq = _callOpSeq;
    final expectedCallId = call.id;
    bool isStale() =>
        epoch != _accountEpoch ||
        opSeq != _callOpSeq ||
        _activeCall?.id != expectedCallId;

    if (_currentUserId == null) {
      final fetchedUserId = await AuthService.getUserId();
      if (isStale()) return;
      _currentUserId ??= fetchedUserId;
    }
    final myId = _currentUserId;
    if (myId == null || myId.isEmpty) return;

    final liveCall = _activeCall;
    if (liveCall == null || isStale()) return;

    final connectedRemotePeers = liveCall.participants
        .where(
          (p) =>
              p.userId.isNotEmpty &&
              p.userId != myId &&
              p.userId != 'local' &&
              p.state == 'connected',
        )
        .map((p) => p.userId)
        .toSet();

    // Remove peer connections (including in-flight ones) and orphaned stream
    // renderers for remote participants who left
    final stalePeers = <String>{
      ..._peerConnections.keys,
      ..._peerConnectionFutures.keys,
      ..._participantRenderers.keys,
      ..._remoteDisplayStreams.keys,
      ..._streamRenderers.keys,
      ..._streamRendererFutures.keys,
    }
        .where(
          (peerId) =>
              peerId.isNotEmpty &&
              peerId != myId &&
              peerId != 'local' &&
              !connectedRemotePeers.contains(peerId),
        )
        .toList();
    for (final peerId in stalePeers) {
      if (isStale()) return;
      await _closePeerConnection(peerId, clearStreamRenderer: true);
      if (isStale()) return;
    }

    // Create/sync peer connections for connected remote participants
    for (final peerId in connectedRemotePeers) {
      if (isStale()) return;
      final pc = await _getOrCreatePeerConnection(peerId);
      if (isStale()) return;
      if (pc == null || _peerConnections[peerId] != pc) continue;
      await _attachLocalTracksToPeer(pc);
      if (isStale()) return;
      if (_peerConnections[peerId] != pc) continue;

      final currentCall = _activeCall;
      if (currentCall == null || isStale()) return;

      final lastSent = _lastOfferSentAt[peerId];
      final recentlySentOffer =
          lastSent != null &&
          DateTime.now().difference(lastSent).inMilliseconds < 1500;

      final isPeerStreaming =
          currentCall.streams.any((s) => s.streamerId == peerId);
      final shouldOffer =
          (forceOfferToPeerId == peerId && !recentlySentOffer) ||
          (initiateOffers &&
              !_isPolitePeer(peerId) &&
              !recentlySentOffer &&
              (!isPeerStreaming || _isScreenSharing));
      if (shouldOffer) {
        await _createAndSendOffer(peerId, pc);
        if (isStale()) return;
      }
    }
  }

  Future<RTCPeerConnection?> _getOrCreatePeerConnection(String peerId) {
    final existing = _peerConnections[peerId];
    if (existing != null) return Future.value(existing);

    final inflight = _peerConnectionFutures[peerId];
    if (inflight != null) return inflight;

    final future = _createPeerConnectionInternal(peerId);
    _peerConnectionFutures[peerId] = future;
    future.whenComplete(() {
      if (_peerConnectionFutures[peerId] == future) {
        _peerConnectionFutures.remove(peerId);
      }
    });
    return future;
  }

  void _disposePeerConnectionAsync(RTCPeerConnection pc) {
    unawaited(() async {
      try {
        await pc.close();
      } catch (_) {}
      try {
        await pc.dispose();
      } catch (_) {}
    }());
  }

  Future<RTCPeerConnection?> _createPeerConnectionInternal(
    String peerId,
  ) async {
    final call = _activeCall;
    if (call == null) return null;
    final epoch = _accountEpoch;
    final opSeq = _callOpSeq;
    final expectedCallId = call.id;
    final peerGen = _peerGen[peerId] ?? 0;
    bool isStale() =>
        _disposed ||
        epoch != _accountEpoch ||
        opSeq != _callOpSeq ||
        _activeCall?.id != expectedCallId ||
        (_peerGen[peerId] ?? 0) != peerGen;

    await ensureRenderersInitialized();
    if (isStale()) return null;

    final renderer = await _ensureParticipantRenderer(peerId);
    if (isStale()) {
      if (renderer != null &&
          identical(_participantRenderers[peerId], renderer)) {
        _participantRenderers.remove(peerId);
        try {
          if (renderer.srcObject != null) {
            renderer.srcObject = null;
          }
        } catch (_) {}
        unawaited(renderer.dispose().catchError((_) {}));
      }
      return null;
    }

    final existing = _peerConnections[peerId];
    if (existing != null) return existing;

    final pc = await createPeerConnection(_rtcConfiguration);
    if (isStale()) {
      if (renderer != null &&
          identical(_participantRenderers[peerId], renderer)) {
        _participantRenderers.remove(peerId);
        try {
          if (renderer.srcObject != null) {
            renderer.srcObject = null;
          }
        } catch (_) {}
        unawaited(renderer.dispose().catchError((_) {}));
      }
      _disposePeerConnectionAsync(pc);
      return null;
    }

    final existingAfterCreate = _peerConnections[peerId];
    if (existingAfterCreate != null) {
      _disposePeerConnectionAsync(pc);
      return existingAfterCreate;
    }

    _peerConnections[peerId] = pc;

    pc.onIceCandidate = (RTCIceCandidate candidate) {
      if (isStale() || _peerConnections[peerId] != pc) return;
      final active = _activeCall;
      if (active == null || candidate.candidate == null) return;
      final prioritizedCandidateStr =
          _prioritizeRelayCandidate(candidate.candidate!);
      _sendCallSignal(active, {
        'type': 'ice_candidate',
        'target_user_id': peerId,
        'from_user_id': _currentUserId,
        'candidate': prioritizedCandidateStr,
        'sdp_mid': candidate.sdpMid,
        'sdp_m_line_index': candidate.sdpMLineIndex,
      });
    };

    pc.onTrack = (RTCTrackEvent event) {
      if (isStale() || _peerConnections[peerId] != pc) return;
      if (event.streams.isNotEmpty) {
        unawaited(
          _handleRemoteStream(
            peerId,
            event.streams.first,
            event.track,
            epoch: epoch,
            opSeq: opSeq,
            expectedCallId: expectedCallId,
            pc: pc,
          ),
        );
      } else {
        // Construct or reuse stream wrapper if track arrives without stream
        unawaited(
          _handleRemoteTrackOnly(
            peerId,
            event.track,
            epoch: epoch,
            opSeq: opSeq,
            expectedCallId: expectedCallId,
            pc: pc,
          ),
        );
      }
    };

    pc.onAddStream = (MediaStream stream) {
      if (isStale() || _peerConnections[peerId] != pc) return;
      unawaited(
        _handleRemoteStream(
          peerId,
          stream,
          null,
          epoch: epoch,
          opSeq: opSeq,
          expectedCallId: expectedCallId,
          pc: pc,
        ),
      );
    };

    pc.onIceConnectionState = (RTCIceConnectionState state) {
      if (isStale() || _peerConnections[peerId] != pc) return;
      debugPrint('[CallStateProvider] ICE state ($peerId): $state');
      if (state == RTCIceConnectionState.RTCIceConnectionStateConnected ||
          state == RTCIceConnectionState.RTCIceConnectionStateCompleted) {
        _iceRestartTimers.remove(peerId)?.cancel();
        unawaited(_configureCallAudioSession());
        notifyListeners();
      } else if (state ==
          RTCIceConnectionState.RTCIceConnectionStateDisconnected) {
        _scheduleIceRestart(
          peerId,
          pc,
          delay: const Duration(milliseconds: 1800),
        );
      } else if (state == RTCIceConnectionState.RTCIceConnectionStateFailed) {
        _scheduleIceRestart(peerId, pc, delay: Duration.zero);
      }
    };

    await _attachLocalTracksToPeer(pc);
    if (isStale() || _peerConnections[peerId] != pc) {
      if (_peerConnections[peerId] == pc) {
        _peerConnections.remove(peerId);
        _disposePeerConnectionAsync(pc);
      }
      return null;
    }
    return pc;
  }

  void _scheduleIceRestart(
    String peerId,
    RTCPeerConnection pc, {
    required Duration delay,
  }) {
    final call = _activeCall;
    if (call == null) return;
    final epoch = _accountEpoch;
    final opSeq = _callOpSeq;
    final expectedCallId = call.id;
    _iceRestartTimers.remove(peerId)?.cancel();
    _iceRestartTimers[peerId] = Timer(delay, () async {
      _iceRestartTimers.remove(peerId);
      if (epoch != _accountEpoch ||
          opSeq != _callOpSeq ||
          _activeCall?.id != expectedCallId ||
          _peerConnections[peerId] != pc) {
        return;
      }
      final iceState = pc.iceConnectionState;
      if (iceState != RTCIceConnectionState.RTCIceConnectionStateDisconnected &&
          iceState != RTCIceConnectionState.RTCIceConnectionStateFailed) {
        return;
      }
      debugPrint('[CallStateProvider] Triggering ICE restart for $peerId');
      await _createAndSendOffer(
        peerId,
        pc,
        forceRenegotiation: true,
        iceRestart: true,
      );
    });
  }

  Future<void> _attachLocalTracksToPeer(RTCPeerConnection pc) async {
    try {
      final senders = await pc.getSenders();
      final existingTrackIds = senders
          .map((s) => s.track?.id)
          .whereType<String>()
          .toSet();

      final userStream = _localUserStream;
      if (userStream != null) {
        for (final track in userStream.getTracks()) {
          if (!existingTrackIds.contains(track.id)) {
            await pc.addTrack(track, userStream);
          }
        }
      }

      final cameraStream = _localCameraStream;
      if (cameraStream != null && _isVideoOn) {
        for (final track in cameraStream.getVideoTracks()) {
          if (!existingTrackIds.contains(track.id)) {
            RTCRtpSender? reusableVideoSender;
            for (final s in senders) {
              final st = s.track;
              if (st != null &&
                  st.kind == 'video' &&
                  (_localDisplayStream == null ||
                      !_localDisplayStream!
                          .getVideoTracks()
                          .any((dt) => dt.id == st.id))) {
                reusableVideoSender = s;
                break;
              }
            }
            if (reusableVideoSender != null) {
              await reusableVideoSender.replaceTrack(track);
            } else {
              await pc.addTrack(track, cameraStream);
            }
          }
        }
      }

      final displayStream = _localDisplayStream;
      if (displayStream != null && _isScreenSharing) {
        for (final track in displayStream.getTracks()) {
          if (!existingTrackIds.contains(track.id)) {
            final sender = await pc.addTrack(track, displayStream);
            if (track.kind == 'video') {
              await _applySenderEncodingParameters(sender, _streamConfig);
            }
          } else {
            for (final sender in senders) {
              if (sender.track?.id == track.id && track.kind == 'video') {
                await _applySenderEncodingParameters(sender, _streamConfig);
              }
            }
          }
        }
      }
    } catch (e) {
      debugPrint('[CallStateProvider] _attachLocalTracksToPeer error: $e');
    }
  }

  bool _shouldUseLessDataForCall() {
    final mode = SettingsService().storageSettings.callsUseLessData;
    if (mode == 'always') return true;
    if (mode == 'cellular') {
      return MediaCacheManager.instance.currentNetworkType != 'wifi';
    }
    return false;
  }

  final Map<String, ({int sent, int received})> _lastPeerCallBytes = {};

  Future<void> _applySenderEncodingParameters(
    RTCRtpSender sender,
    StreamConfig config,
  ) async {
    try {
      final lowData = _shouldUseLessDataForCall();
      final effectiveBitrateKbps =
          lowData ? math.min(config.bitrateKbps, 450) : config.bitrateKbps;
      final effectiveFps = lowData ? math.min(config.fps, 20) : config.fps;
      final effectiveHeight =
          lowData && config.height > 480 ? 480 : config.height;
      final params = sender.parameters;
      if (params.encodings != null && params.encodings!.isNotEmpty) {
        double actualTrackHeight = 0;
        try {
          final track = sender.track ?? _localDisplayStream?.getVideoTracks().firstOrNull;
          if (track != null) {
            final settings = track.getSettings();
            final h = settings['height'];
            final w = settings['width'];
            if (h is num && h > 0) {
              actualTrackHeight = h.toDouble();
              if (w is num && w > 0 && w < h) {
                actualTrackHeight = w.toDouble();
              }
            }
          }
        } catch (_) {}

        for (final encoding in params.encodings!) {
          encoding.maxBitrate = effectiveBitrateKbps * 1000;
          encoding.maxFramerate = effectiveFps;

          double scale = 1.0;
          if (effectiveHeight > 0 && actualTrackHeight > effectiveHeight) {
            scale = (actualTrackHeight / effectiveHeight).clamp(1.0, 4.0);
          }
          encoding.scaleResolutionDownBy = scale;
        }
        // Use MAINTAIN_RESOLUTION only when user explicitly chose 'detail' (text clarity).
        // For 'motion' (default), use BALANCED so temporary bandwidth dips or TCP jitter
        // never drop framerate down to <1 FPS while preserving full resolution/FPS when link allows.
        params.degradationPreference = config.contentHint == 'detail'
            ? RTCDegradationPreference.MAINTAIN_RESOLUTION
            : RTCDegradationPreference.BALANCED;
        await sender.setParameters(params);
      }
    } catch (e) {
      debugPrint('[CallStateProvider] setParameters error: $e');
    }
  }

  /// Munges SDP to prioritize the chosen video codec (H264, VP8, VP9, AV1)
  /// and injects bitrate limits (b=AS, b=TIAS) plus libwebrtc x-google-* bitrate hints
  /// so GCC starts near the target bitrate instead of starving at 300 kbps.
  String _applySdpCodecAndBitrate(String sdp, StreamConfig config) {
    try {
      final lines = sdp.split('\r\n');
      final newLines = <String>[];
      final targetCodec = config.codec.toUpperCase().trim();

      // Find payload types matching targetCodec and all video codec payload types
      final preferredPayloadTypes = <String>[];
      final allVideoPayloadTypes = <String>{};
      final rtpmapRegex =
          RegExp(r'^a=rtpmap:(\d+)\s+([A-Za-z0-9_-]+)/', caseSensitive: false);

      for (final line in lines) {
        final match = rtpmapRegex.firstMatch(line);
        if (match != null) {
          final pt = match.group(1)!;
          final codecName = match.group(2)!.toUpperCase();
          if (codecName == 'H264' ||
              codecName == 'VP8' ||
              codecName == 'VP9' ||
              codecName == 'AV1' ||
              codecName == 'AV1X') {
            allVideoPayloadTypes.add(pt);
          }
          if (codecName == targetCodec ||
              (targetCodec == 'H264' && codecName == 'H264') ||
              (targetCodec == 'VP8' && codecName == 'VP8') ||
              (targetCodec == 'VP9' && codecName == 'VP9') ||
              (targetCodec == 'AV1' &&
                  (codecName == 'AV1' || codecName == 'AV1X'))) {
            preferredPayloadTypes.add(pt);
          }
        }
      }

      final rawMaxBitrateKbps =
          config.bitrateKbps > 0 ? config.bitrateKbps : 6000;
      final maxBitrateKbps = _shouldUseLessDataForCall()
          ? math.min(rawMaxBitrateKbps, 450)
          : rawMaxBitrateKbps;
      final startBitrateKbps =
          (maxBitrateKbps * 0.75).round().clamp(150, maxBitrateKbps);
      final minBitrateKbps =
          (maxBitrateKbps * 0.25).round().clamp(100, startBitrateKbps);
      final fmtpSeenPts = <String>{};

      bool inVideoSection = false;
      for (int i = 0; i < lines.length; i++) {
        final line = lines[i];
        if (line.startsWith('m=video ')) {
          inVideoSection = true;
          final parts = line.split(' ');
          if (parts.length > 3 && preferredPayloadTypes.isNotEmpty) {
            final header = parts.sublist(0, 3);
            final existingPts = parts.sublist(3);
            final reordered = <String>[];

            for (final pt in preferredPayloadTypes) {
              if (existingPts.contains(pt)) reordered.add(pt);
            }
            for (final pt in existingPts) {
              if (!reordered.contains(pt)) reordered.add(pt);
            }
            newLines.add('${header.join(' ')} ${reordered.join(' ')}');
            if (config.bitrateKbps > 0) {
              newLines.add('b=AS:$maxBitrateKbps');
              newLines.add('b=TIAS:${maxBitrateKbps * 1000}');
            }
            continue;
          } else if (config.bitrateKbps > 0) {
            newLines.add(line);
            newLines.add('b=AS:$maxBitrateKbps');
            newLines.add('b=TIAS:${maxBitrateKbps * 1000}');
            continue;
          }
        } else if (line.startsWith('m=')) {
          inVideoSection = false;
        }

        if (inVideoSection &&
            (line.startsWith('b=AS:') || line.startsWith('b=TIAS:'))) {
          continue;
        }

        if (inVideoSection && line.startsWith('a=fmtp:')) {
          final spaceIdx = line.indexOf(' ');
          if (spaceIdx > 7) {
            final pt = line.substring(7, spaceIdx);
            if (allVideoPayloadTypes.contains(pt)) {
              fmtpSeenPts.add(pt);
              if (!line.contains('x-google-max-bitrate')) {
                newLines.add(
                  '$line;x-google-max-bitrate=$maxBitrateKbps;x-google-start-bitrate=$startBitrateKbps;x-google-min-bitrate=$minBitrateKbps',
                );
                continue;
              }
            }
          }
        }

        newLines.add(line);

        if (inVideoSection && line.startsWith('a=rtpmap:')) {
          final match = rtpmapRegex.firstMatch(line);
          if (match != null) {
            final pt = match.group(1)!;
            if (allVideoPayloadTypes.contains(pt)) {
              // Check if a=fmtp:<pt> already exists later in SDP; if not, inject it right after rtpmap
              final hasFmtp =
                  lines.any((l) => l.startsWith('a=fmtp:$pt '));
              if (!hasFmtp && !fmtpSeenPts.contains(pt)) {
                fmtpSeenPts.add(pt);
                newLines.add(
                  'a=fmtp:$pt x-google-max-bitrate=$maxBitrateKbps;x-google-start-bitrate=$startBitrateKbps;x-google-min-bitrate=$minBitrateKbps',
                );
              }
            }
          }
        }
      }

      return newLines.join('\r\n');
    } catch (e) {
      debugPrint('[CallStateProvider] _applySdpCodecAndBitrate error: $e');
      return sdp;
    }
  }

  Future<void> _handleRemoteStream(
    String peerId,
    MediaStream stream,
    MediaStreamTrack? track, {
    required int epoch,
    required int opSeq,
    required String expectedCallId,
    required RTCPeerConnection pc,
    bool ownsStream = false,
  }) async {
    bool isStale() =>
        _disposed ||
        epoch != _accountEpoch ||
        opSeq != _callOpSeq ||
        _activeCall?.id != expectedCallId ||
        _peerConnections[peerId] != pc;

    Future<void> disposeOwnedOnStale([MediaStream? extra]) async {
      if (extra != null) {
        await _disposeMediaStreamSafely(extra);
      }
      if (ownsStream && !identical(extra, stream)) {
        await _disposeMediaStreamSafely(stream);
      }
    }

    if (isStale()) {
      await disposeOwnedOnStale();
      return;
    }

    await ensureRenderersInitialized();
    if (isStale()) {
      await disposeOwnedOnStale();
      return;
    }

    final peerVol = ((_activeCall?.participants
                    .where((p) => p.userId == peerId)
                    .firstOrNull
                    ?.volume ??
                100) /
            100.0)
        .clamp(0.0, 2.0);
    for (final audioTrack in stream.getAudioTracks()) {
      if (isStale()) {
        await disposeOwnedOnStale();
        return;
      }
      audioTrack.enabled = !_isDeafened && peerVol > 0.0;
      try {
        await Helper.setVolume(_isDeafened ? 0.0 : peerVol, audioTrack);
      } catch (_) {}
      if (isStale()) {
        await disposeOwnedOnStale();
        return;
      }
    }
    if (track != null && track.kind == 'audio') {
      if (isStale()) {
        await disposeOwnedOnStale();
        return;
      }
      track.enabled = !_isDeafened && peerVol > 0.0;
      try {
        await Helper.setVolume(_isDeafened ? 0.0 : peerVol, track);
      } catch (_) {}
      if (isStale()) {
        await disposeOwnedOnStale();
        return;
      }
    }

    if (track != null && !stream.getTracks().any((t) => t.id == track.id)) {
      try {
        await stream.addTrack(track);
      } catch (_) {}
      if (isStale()) {
        await disposeOwnedOnStale();
        return;
      }
    }

    var effectiveStream = stream;
    MediaStream? createdWrapperStream;
    if (track?.kind == 'video' && effectiveStream.getVideoTracks().isEmpty) {
      try {
        final newStream =
            await createLocalMediaStream('remote_${peerId}_${track!.id}');
        if (isStale()) {
          await disposeOwnedOnStale(newStream);
          return;
        }
        await newStream.addTrack(track);
        if (isStale()) {
          await disposeOwnedOnStale(newStream);
          return;
        }
        createdWrapperStream = newStream;
        effectiveStream = newStream;
      } catch (_) {}
      if (isStale()) {
        await disposeOwnedOnStale(createdWrapperStream);
        return;
      }
    }

    if (effectiveStream.getVideoTracks().isNotEmpty || track?.kind == 'video') {
      final participantRenderer = await _ensureParticipantRenderer(peerId);
      if (isStale() || participantRenderer == null) {
        await disposeOwnedOnStale(createdWrapperStream);
        return;
      }
      final peer = _activeCall?.participants
          .where((p) => p.userId == peerId)
          .firstOrNull;
      final primaryStream = _remotePrimaryStreams[peerId];
      final activeStreams = _activeCall?.streams ?? const <CallStream>[];
      final hasActiveStreamRecord =
          activeStreams.any((s) => s.streamerId == peerId);
      final isPeerScreenSharing =
          (peer?.isScreenSharing ?? false) || hasActiveStreamRecord;

      final isSecondaryDisplayStream = primaryStream != null &&
          primaryStream.getVideoTracks().isNotEmpty &&
          primaryStream.id != effectiveStream.id;
      final isScreenShareOnly =
          isPeerScreenSharing && !(peer?.isVideoOn ?? false);
      final isDisplayStream = isPeerScreenSharing &&
          (hasActiveStreamRecord ||
              isSecondaryDisplayStream ||
              isScreenShareOnly ||
              (!(_activeCall?.isVideo ?? false)));

      if (isDisplayStream) {
        final sRenderer = await ensureStreamRenderer(peerId);
        if (isStale() || sRenderer == null) {
          await disposeOwnedOnStale(createdWrapperStream);
          return;
        }
        _remoteDisplayStreams[peerId] = effectiveStream;
        if (identical(_streamRenderers[peerId], sRenderer)) {
          sRenderer.srcObject = effectiveStream;
        }
        if (_renderersInitialized) {
          final focused = focusedStream;
          if (focused == null || focused.streamerId == peerId) {
            screenShareRenderer.srcObject = effectiveStream;
          }
        }
        if (identical(_participantRenderers[peerId], participantRenderer)) {
          participantRenderer.srcObject ??= effectiveStream;
        }
      } else if (_renderersInitialized && isPeerScreenSharing) {
        final sRenderer = await ensureStreamRenderer(peerId);
        if (isStale() || sRenderer == null) {
          await disposeOwnedOnStale(createdWrapperStream);
          return;
        }
        _remotePrimaryStreams[peerId] = effectiveStream;
        if (identical(_participantRenderers[peerId], participantRenderer)) {
          participantRenderer.srcObject = effectiveStream;
        }
        remoteRenderer.srcObject = effectiveStream;
        _remoteDisplayStreams[peerId] = effectiveStream;
        if (identical(_streamRenderers[peerId], sRenderer)) {
          sRenderer.srcObject = effectiveStream;
        }
        final focused = focusedStream;
        if (focused == null || focused.streamerId == peerId) {
          screenShareRenderer.srcObject ??= effectiveStream;
        }
      } else {
        _remotePrimaryStreams[peerId] = effectiveStream;
        if (identical(_participantRenderers[peerId], participantRenderer)) {
          participantRenderer.srcObject = effectiveStream;
        }
        if (_renderersInitialized) {
          remoteRenderer.srcObject = effectiveStream;
        }
      }
    } else {
      // Voice-only stream: store and attach to remoteRenderer if no video stream is active
      // so WebRTC audio playout starts immediately even without video/screen-share!
      _remotePrimaryStreams[peerId] = effectiveStream;
      if (_renderersInitialized &&
          (remoteRenderer.srcObject == null ||
              remoteRenderer.srcObject!.getVideoTracks().isEmpty)) {
        remoteRenderer.srcObject = effectiveStream;
      }
    }
    if (isStale()) return;
    unawaited(_configureCallAudioSession());
    notifyListeners();
  }

  Future<void> _handleRemoteTrackOnly(
    String peerId,
    MediaStreamTrack track, {
    required int epoch,
    required int opSeq,
    required String expectedCallId,
    required RTCPeerConnection pc,
  }) async {
    bool isStale() =>
        _disposed ||
        epoch != _accountEpoch ||
        opSeq != _callOpSeq ||
        _activeCall?.id != expectedCallId ||
        _peerConnections[peerId] != pc;

    if (isStale()) return;

    if (track.kind == 'audio') {
      final peerVol = ((_activeCall?.participants
                      .where((p) => p.userId == peerId)
                      .firstOrNull
                      ?.volume ??
                  100) /
              100.0)
          .clamp(0.0, 2.0);
      track.enabled = !_isDeafened && peerVol > 0.0;
      Helper.setVolume(_isDeafened ? 0.0 : peerVol, track).catchError((_) {});
      unawaited(_configureCallAudioSession());
      notifyListeners();
    } else if (track.kind == 'video') {
      MediaStream? newStream;
      try {
        newStream =
            await createLocalMediaStream('remote_${peerId}_${track.id}');
        if (isStale()) {
          await _disposeMediaStreamSafely(newStream);
          return;
        }
        await newStream.addTrack(track);
        if (isStale()) {
          await _disposeMediaStreamSafely(newStream);
          return;
        }
        final handedOffStream = newStream;
        newStream = null;
        await _handleRemoteStream(
          peerId,
          handedOffStream,
          track,
          epoch: epoch,
          opSeq: opSeq,
          expectedCallId: expectedCallId,
          pc: pc,
          ownsStream: true,
        );
      } catch (e) {
        debugPrint('[CallStateProvider] _handleRemoteTrackOnly video error: $e');
        if (newStream != null) {
          await _disposeMediaStreamSafely(newStream);
        }
      }
    }
  }

  Future<void> _createAndSendOffer(
    String peerId,
    RTCPeerConnection pc, {
    bool forceRenegotiation = false,
    bool iceRestart = false,
  }) async {
    final call = _activeCall;
    if (call == null) return;
    if (_peerConnections[peerId] != pc) return;
    if (_makingOfferForPeer.contains(peerId)) return;
    if (!forceRenegotiation &&
        pc.signalingState != null &&
        pc.signalingState != RTCSignalingState.RTCSignalingStateStable) {
      return;
    }

    _makingOfferForPeer.add(peerId);
    _lastOfferSentAt[peerId] = DateTime.now();
    try {
      final constraints = <String, dynamic>{
        'offerToReceiveAudio': 1,
        'offerToReceiveVideo': 1,
        if (iceRestart) 'iceRestart': true,
      };
      final offer = await pc.createOffer(constraints);
      if (_peerConnections[peerId] != pc || _activeCall?.id != call.id) return;
      var sdp = offer.sdp ?? '';
      if (_isScreenSharing && sdp.isNotEmpty) {
        sdp = _applySdpCodecAndBitrate(sdp, _streamConfig);
      }
      sdp = _prioritizeRelayInSdp(sdp);
      final mungedOffer = RTCSessionDescription(sdp, offer.type);
      RTCSessionDescription offerToSet = mungedOffer;
      try {
        await pc.setLocalDescription(mungedOffer);
      } catch (e) {
        debugPrint(
            '[CallStateProvider] setLocalDescription failed with munged SDP, falling back to original offer: $e');
        offerToSet = offer;
        await pc.setLocalDescription(offer);
      }
      if (_peerConnections[peerId] != pc || _activeCall?.id != call.id) return;
      try {
        final senders = await pc.getSenders();
        for (final s in senders) {
          if (s.track?.kind == 'video') {
            await _applySenderEncodingParameters(s, _streamConfig);
          }
        }
      } catch (_) {}
      if (_peerConnections[peerId] != pc || _activeCall?.id != call.id) return;
      final activeDesc = await pc.getLocalDescription() ?? offerToSet;
      if (_peerConnections[peerId] != pc || _activeCall?.id != call.id) return;
      await _sendCallSignal(call, {
        'type': 'offer',
        'target_user_id': peerId,
        'from_user_id': _currentUserId,
        'sdp': activeDesc.sdp,
        'sdp_type': activeDesc.type,
      });
    } catch (e) {
      debugPrint('[CallStateProvider] _createAndSendOffer ($peerId) error: $e');
    } finally {
      if (_peerConnections[peerId] == null || _peerConnections[peerId] == pc) {
        _makingOfferForPeer.remove(peerId);
      }
    }
  }

  Future<void> _renegotiateAllPeers() async {
    final call = _activeCall;
    if (call == null) return;
    final epoch = _accountEpoch;
    final opSeq = _callOpSeq;
    final activeSessionId = call.id;
    for (final entry in _peerConnections.entries.toList()) {
      if (epoch != _accountEpoch ||
          opSeq != _callOpSeq ||
          _activeCall?.id != activeSessionId) {
        return;
      }
      if (_peerConnections[entry.key] != entry.value) continue;
      await _attachLocalTracksToPeer(entry.value);
      if (epoch != _accountEpoch ||
          opSeq != _callOpSeq ||
          _activeCall?.id != activeSessionId) {
        return;
      }
      if (_peerConnections[entry.key] != entry.value) continue;
      await _createAndSendOffer(
        entry.key,
        entry.value,
        forceRenegotiation: true,
      );
    }
  }

  void _replayBufferedPreJoinSignals({
    required int epoch,
    required int opSeq,
    required String expectedCallId,
  }) {
    if (_bufferedPreJoinSignals.isEmpty) return;
    final buffered =
        List<({String fromUserId, Map<String, dynamic> payload})>.from(
      _bufferedPreJoinSignals,
    );
    _bufferedPreJoinSignals.clear();
    for (final entry in buffered) {
      if (_disposed ||
          epoch != _accountEpoch ||
          opSeq != _callOpSeq ||
          _activeCall?.id != expectedCallId) {
        return;
      }
      unawaited(_handleSignalingPayload(entry.payload));
    }
  }

  Future<void> _handleSignalingPayload(Map<String, dynamic> rawSignal) async {
    if (_disposed) return;

    final signal = rawSignal['signal'] is Map<String, dynamic>
        ? rawSignal['signal'] as Map<String, dynamic>
        : (rawSignal['signal'] is Map
            ? Map<String, dynamic>.from(rawSignal['signal'] as Map)
            : rawSignal);

    final rawSigCallId = (rawSignal['call_id'] ?? '').toString();
    final sigCallId = rawSigCallId.isNotEmpty
        ? rawSigCallId
        : (signal['call_id'] ?? '').toString();
    final rawSigChatId = (rawSignal['chat_id'] ?? '').toString();
    final sigChatId = rawSigChatId.isNotEmpty
        ? rawSigChatId
        : (signal['chat_id'] ?? '').toString();

    final initialCall = _activeCall;
    if (initialCall == null ||
        (_isStartingOrTransferringCall && _bufferedPreJoinSignals.isNotEmpty)) {
      if (!_isStartingOrTransferringCall) return;
      final pendingCallId = (initialCall?.id ?? _pendingCallId ?? '').trim();
      final pendingChatId =
          (initialCall?.chatId ?? _pendingChatId ?? '').trim();
      final matchesPending =
          _matchesCallTarget(
            pendingCallId,
            pendingChatId,
            sigCallId,
            sigChatId,
          ) ||
          (pendingCallId.isEmpty && pendingChatId.isEmpty) ||
          (pendingCallId.isEmpty &&
              sigChatId.trim().isEmpty &&
              sigCallId.trim().isNotEmpty);
      if (!matchesPending) return;

      final earlyFromUserId =
          (signal['from_user_id'] ??
                  rawSignal['from_user_id'] ??
                  rawSignal['user_id'] ??
                  '')
              .toString();
      if (earlyFromUserId.isNotEmpty && earlyFromUserId == _currentUserId) {
        return;
      }
      final earlyTargetUserId =
          (signal['target_user_id'] ?? rawSignal['target_user_id'] ?? '')
              .toString();
      if (earlyTargetUserId.isNotEmpty &&
          _currentUserId != null &&
          earlyTargetUserId != _currentUserId) {
        return;
      }
      if (_bufferedPreJoinSignals.length >= _maxBufferedPreJoinSignals) {
        _bufferedPreJoinSignals.removeAt(0);
      }
      _bufferedPreJoinSignals.add((
        fromUserId: earlyFromUserId,
        payload: Map<String, dynamic>.from(rawSignal),
      ));
      return;
    }

    if (!_matchesCallTarget(
      initialCall.id,
      initialCall.chatId,
      sigCallId,
      sigChatId,
    )) {
      return;
    }

    final initialEpoch = _accountEpoch;
    final initialOpSeq = _callOpSeq;
    if (_currentUserId == null) {
      final fetchedUserId = await AuthService.getUserId();
      if (initialEpoch != _accountEpoch || initialOpSeq != _callOpSeq) return;
      _currentUserId ??= fetchedUserId;
    }
    final call = _activeCall;
    if (call == null ||
        initialEpoch != _accountEpoch ||
        initialOpSeq != _callOpSeq) {
      return;
    }
    if (!_matchesCallTarget(call.id, call.chatId, sigCallId, sigChatId)) {
      return;
    }
    final myId = _currentUserId;

    final fromUserId =
        (signal['from_user_id'] ??
                rawSignal['from_user_id'] ??
                rawSignal['user_id'] ??
                '')
            .toString();
    if (fromUserId.isEmpty || fromUserId == myId) return;

    final targetUserId =
        (signal['target_user_id'] ?? rawSignal['target_user_id'] ?? '')
            .toString();
    if (targetUserId.isNotEmpty && targetUserId != myId) {
      return;
    }

    final signalType =
        (signal['signal_type'] ?? signal['type'] ?? '').toString();
    if (signalType.isEmpty) return;

    // Deduplicate identical signals arriving within 3s (e.g., direct WS + relay fallback)
    final now = DateTime.now();
    _recentSignalSignatures.removeWhere(
      (_, ts) => now.difference(ts).inMilliseconds > 3000,
    );
    final sigPayload = signalType == 'ice_candidate'
        ? (signal['candidate'] ?? '').toString()
        : (signal['sdp'] ?? '').toString();
    final sigKey = '$fromUserId:$signalType:${sigPayload.hashCode}';
    if (_recentSignalSignatures.containsKey(sigKey)) {
      return;
    }
    _recentSignalSignatures[sigKey] = now;

    // Serialize signaling operations per peer so offer/answer/candidates never race
    final epoch = _accountEpoch;
    final opSeq = _callOpSeq;
    final expectedCallId = call.id;
    final prev = _peerSignalingQueues[fromUserId] ?? Future.value();
    final next = prev.catchError((_) {}).then((_) async {
      if (epoch != _accountEpoch ||
          opSeq != _callOpSeq ||
          _activeCall?.id != expectedCallId) {
        return;
      }
      await _processPeerSignal(fromUserId, signalType, signal);
    });
    _peerSignalingQueues[fromUserId] = next;
    await next;
  }

  Future<void> _processPeerSignal(
    String fromUserId,
    String signalType,
    Map<String, dynamic> signal,
  ) async {
    final call = _activeCall;
    if (call == null) return;
    final epoch = _accountEpoch;
    final opSeq = _callOpSeq;
    final expectedCallId = call.id;
    final myId = _currentUserId;
    bool isStaleCall() =>
        _disposed ||
        epoch != _accountEpoch ||
        opSeq != _callOpSeq ||
        _activeCall?.id != expectedCallId;

    var pc = await _getOrCreatePeerConnection(fromUserId);
    if (pc == null || isStaleCall() || _peerConnections[fromUserId] != pc) {
      return;
    }

    bool isStalePc(RTCPeerConnection targetPc) =>
        isStaleCall() || _peerConnections[fromUserId] != targetPc;

    try {
      if (signalType == 'offer') {
        final sdp = (signal['sdp'] ?? '').toString();
        if (sdp.isEmpty) return;

        final isMakingOffer = _makingOfferForPeer.contains(fromUserId);
        final signalingState = pc.signalingState;
        final offerCollision =
            isMakingOffer ||
            (signalingState != null &&
                signalingState != RTCSignalingState.RTCSignalingStateStable);

        if (offerCollision) {
          if (!_isPolitePeer(fromUserId)) {
            // Impolite peer ignores colliding offer, unless our own local offer
            // went unanswered/dropped in flight (remoteDescription == null).
            // Re-sending our existing local offer (throttled) lets the polite
            // peer yield and answer instead of deadlocking in HaveLocalOffer.
            if (!isMakingOffer) {
              final remoteDesc = await pc.getRemoteDescription();
              if (isStalePc(pc)) return;
              if (remoteDesc == null) {
                final now = DateTime.now();
                final lastResend = _lastLocalOfferResendAt[fromUserId];
                if (lastResend == null ||
                    now.difference(lastResend).inMilliseconds >= 500) {
                  final localDesc = await pc.getLocalDescription();
                  if (isStalePc(pc)) return;
                  final liveCall = _activeCall;
                  if (liveCall != null &&
                      localDesc != null &&
                      localDesc.type == 'offer' &&
                      localDesc.sdp != null &&
                      localDesc.sdp!.isNotEmpty) {
                    _lastLocalOfferResendAt[fromUserId] = DateTime.now();
                    await _sendCallSignal(liveCall, {
                      'type': 'offer',
                      'target_user_id': fromUserId,
                      'from_user_id': myId,
                      'sdp': localDesc.sdp,
                      'sdp_type': localDesc.type,
                    });
                  }
                }
              }
            }
            return;
          }
          // Polite peer yields: re-create peer connection cleanly without throwing rollback on Android
          await _closePeerConnection(fromUserId);
          if (isStaleCall()) return;
          final nextPc = await _getOrCreatePeerConnection(fromUserId);
          if (nextPc == null || isStalePc(nextPc)) return;
          pc = nextPc;
        }

        await _attachLocalTracksToPeer(pc);
        if (isStalePc(pc)) return;
        final remoteOfferSdp = _prioritizeRelayInSdp(sdp);
        await pc.setRemoteDescription(
          RTCSessionDescription(remoteOfferSdp, 'offer'),
        );
        if (isStalePc(pc)) return;
        await _flushPendingCandidates(fromUserId, pc);
        if (isStalePc(pc)) return;

        final answer = await pc.createAnswer({
          'offerToReceiveAudio': 1,
          'offerToReceiveVideo': 1,
        });
        if (isStalePc(pc)) return;
        var answerSdp = answer.sdp ?? '';
        if (_isScreenSharing && answerSdp.isNotEmpty) {
          answerSdp = _applySdpCodecAndBitrate(answerSdp, _streamConfig);
        }
        answerSdp = _prioritizeRelayInSdp(answerSdp);
        final localAnswer = RTCSessionDescription(answerSdp, answer.type);
        try {
          await pc.setLocalDescription(localAnswer);
        } catch (_) {
          if (isStalePc(pc)) return;
          await pc.setLocalDescription(answer);
        }
        if (isStalePc(pc)) return;
        try {
          final senders = await pc.getSenders();
          if (isStalePc(pc)) return;
          for (final s in senders) {
            if (isStalePc(pc)) return;
            if (s.track?.kind == 'video') {
              await _applySenderEncodingParameters(s, _streamConfig);
              if (isStalePc(pc)) return;
            }
          }
        } catch (_) {}
        if (isStalePc(pc)) return;
        final activeAnswer = await pc.getLocalDescription() ?? localAnswer;
        if (isStalePc(pc)) return;
        final liveCall = _activeCall;
        if (liveCall == null || isStalePc(pc)) return;
        await _sendCallSignal(liveCall, {
          'type': 'answer',
          'target_user_id': fromUserId,
          'from_user_id': myId,
          'sdp': activeAnswer.sdp,
          'sdp_type': activeAnswer.type,
        });
        if (isStalePc(pc)) return;

        // Only renegotiate as offerer if we have more active local video tracks than
        // active sending video transceivers in the answered SDP (avoids ping-pong renegotiation loops).
        if (_isScreenSharing || _isVideoOn) {
          final localVideoCount =
              (_isVideoOn ? (_localCameraStream?.getVideoTracks().length ?? 0) : 0) +
              (_isScreenSharing ? (_localDisplayStream?.getVideoTracks().length ?? 0) : 0);
          final answerVideoSendLines = RegExp(r'^a=send(recv|only)', multiLine: true)
              .allMatches(activeAnswer.sdp ?? '')
              .length;
          // 1 audio + localVideoCount video tracks expected
          if (answerVideoSendLines < 1 + localVideoCount && !isStalePc(pc)) {
            final renegotiatePc = pc;
            Future.delayed(const Duration(milliseconds: 300), () async {
              if (!isStalePc(renegotiatePc)) {
                if (renegotiatePc.signalingState ==
                    RTCSignalingState.RTCSignalingStateStable) {
                  await _attachLocalTracksToPeer(renegotiatePc);
                  if (!isStalePc(renegotiatePc)) {
                    await _createAndSendOffer(
                      fromUserId,
                      renegotiatePc,
                      forceRenegotiation: true,
                    );
                  }
                }
              }
            });
          }
        }
      } else if (signalType == 'answer') {
        var sdp = (signal['sdp'] ?? '').toString();
        if (sdp.isEmpty) return;
        if (pc.signalingState == RTCSignalingState.RTCSignalingStateStable) {
          await _flushPendingCandidates(fromUserId, pc);
          return;
        }
        sdp = _prioritizeRelayInSdp(sdp);
        await pc.setRemoteDescription(RTCSessionDescription(sdp, 'answer'));
        if (isStalePc(pc)) return;
        await _flushPendingCandidates(fromUserId, pc);
        if (isStalePc(pc)) return;
        try {
          final senders = await pc.getSenders();
          if (isStalePc(pc)) return;
          for (final s in senders) {
            if (isStalePc(pc)) return;
            if (s.track?.kind == 'video') {
              await _applySenderEncodingParameters(s, _streamConfig);
              if (isStalePc(pc)) return;
            }
          }
        } catch (_) {}
      } else if (signalType == 'ice_candidate') {
        final rawCandidateStr = (signal['candidate'] ?? '').toString();
        if (rawCandidateStr.isEmpty) return;
        final candidateStr = _prioritizeRelayCandidate(rawCandidateStr);
        final sdpMid = signal['sdp_mid']?.toString();
        final sdpMLineIndex = signal['sdp_m_line_index'] is int
            ? signal['sdp_m_line_index'] as int
            : int.tryParse((signal['sdp_m_line_index'] ?? '0').toString()) ?? 0;
        final candidate = RTCIceCandidate(candidateStr, sdpMid, sdpMLineIndex);

        final remoteDesc = await pc.getRemoteDescription();
        if (isStalePc(pc)) return;
        if (remoteDesc == null) {
          _pendingCandidates.putIfAbsent(fromUserId, () => []).add(candidate);
        } else {
          await pc.addCandidate(candidate);
          if (isStalePc(pc)) return;
        }
      }
    } catch (e) {
      debugPrint('[CallStateProvider] signaling ($signalType) error: $e');
    }
  }

  Future<void> _flushPendingCandidates(
    String peerId,
    RTCPeerConnection pc,
  ) async {
    final call = _activeCall;
    if (call == null || _peerConnections[peerId] != pc) return;
    final epoch = _accountEpoch;
    final opSeq = _callOpSeq;
    final expectedCallId = call.id;
    final list = _pendingCandidates.remove(peerId);
    if (list == null || list.isEmpty) return;
    for (final c in list) {
      if (epoch != _accountEpoch ||
          opSeq != _callOpSeq ||
          _activeCall?.id != expectedCallId ||
          _peerConnections[peerId] != pc) {
        return;
      }
      try {
        await pc.addCandidate(c);
      } catch (_) {}
    }
  }

  MediaStream? _resolveFocusedStreamMedia(CallStream? stream) {
    if (stream == null) return null;
    if (stream.streamerId == _currentUserId || stream.streamerId == 'local') {
      return _previewOwnScreenShare ? _localDisplayStream : null;
    }
    return _remoteDisplayStreams[stream.streamerId] ??
        (_remotePrimaryStreams[stream.streamerId]
                    ?.getVideoTracks()
                    .isNotEmpty ==
                true
            ? _remotePrimaryStreams[stream.streamerId]
            : _participantRenderers[stream.streamerId]?.srcObject);
  }

  void _syncFocusedStreamAfterRemoval(List<CallStream> remainingStreams) {
    if (_focusedStream != null &&
        !remainingStreams.any((s) => s.id == _focusedStream!.id)) {
      _focusedStream =
          remainingStreams.isNotEmpty ? remainingStreams.first : null;
    }
    if (!_renderersInitialized) return;
    final effectiveFocused = _focusedStream ??
        (remainingStreams.isNotEmpty
            ? remainingStreams.first
            : (_isScreenSharing ? _activeLocalStreamInfo : null));
    final expected = _resolveFocusedStreamMedia(effectiveFocused);
    if (screenShareRenderer.srcObject != expected) {
      screenShareRenderer.srcObject = expected;
    }
  }

  Future<void> _closePeerConnection(
    String peerId, {
    bool clearStreamRenderer = false,
  }) async {
    _peerGen[peerId] = (_peerGen[peerId] ?? 0) + 1;
    _iceRestartTimers.remove(peerId)?.cancel();
    _peerConnectionFutures.remove(peerId);
    _streamRendererFutures.remove(peerId);
    _peerSignalingQueues.remove(peerId);
    _pendingCandidates.remove(peerId);
    _makingOfferForPeer.remove(peerId);
    _lastOfferSentAt.remove(peerId);
    _lastLocalOfferResendAt.remove(peerId);
    _remotePrimaryStreams.remove(peerId);
    _remoteDisplayStreams.remove(peerId);
    _lastPeerCallBytes.remove(peerId);
    final pc = _peerConnections.remove(peerId);
    final renderer = _participantRenderers.remove(peerId);
    if (clearStreamRenderer) {
      _clearStreamRendererForStreamer(peerId);
      if (_focusedStream?.streamerId == peerId) {
        if (_renderersInitialized) {
          screenShareRenderer.srcObject = null;
        }
        final remaining = _activeCall?.streams
                .where((s) => s.streamerId != peerId)
                .toList() ??
            const <CallStream>[];
        _syncFocusedStreamAfterRemoval(remaining);
      }
    }
    if (pc != null) {
      try {
        await pc.close();
        await pc.dispose();
      } catch (_) {}
    }
    if (renderer != null) {
      await _disposeRendererSafely(renderer);
    }
  }

  ({List<RTCPeerConnection> pcs, List<RTCVideoRenderer> renderers})
      _detachAllPeerStateSync() {
    for (final t in _iceRestartTimers.values) {
      t.cancel();
    }
    final pcsToClose = _peerConnections.values.toList();
    final renderersToDispose = _participantRenderers.values.toList();
    _iceRestartTimers.clear();
    _peerGen.clear();
    _peerConnections.clear();
    _participantRenderers.clear();
    _peerConnectionFutures.clear();
    _streamRendererFutures.clear();
    _peerSignalingQueues.clear();
    _recentSignalSignatures.clear();
    _pendingCandidates.clear();
    _makingOfferForPeer.clear();
    _lastOfferSentAt.clear();
    _lastLocalOfferResendAt.clear();
    _remotePrimaryStreams.clear();
    _remoteDisplayStreams.clear();
    return (pcs: pcsToClose, renderers: renderersToDispose);
  }

  Future<void> _disposeDetachedPeerState(
    List<RTCPeerConnection> pcsToClose,
    List<RTCVideoRenderer> renderersToDispose,
  ) async {
    for (final pc in pcsToClose) {
      try {
        await pc.close();
        await pc.dispose();
      } catch (_) {}
    }
    for (final renderer in renderersToDispose) {
      await _disposeRendererSafely(renderer);
    }
  }

  Future<void> _closeAllPeerConnections() async {
    final detached = _detachAllPeerStateSync();
    await _disposeDetachedPeerState(detached.pcs, detached.renderers);
  }

  // ===========================================================================
  // Call Controls (Mute, Deafen, Speaker, Camera, Screen Share, Recording)
  // ===========================================================================

  void setMinimized(bool value) {
    if (_isMinimized == value) return;
    _isMinimized = value;
    notifyListeners();
  }

  Future<void> toggleMute() async {
    final call = _activeCall;
    if (call == null) return;
    if (_isMuted) {
      final myP = call.participants
          .where((p) => p.userId == _currentUserId || p.userId == 'local')
          .firstOrNull;
      if (myP != null &&
          (myP.serverMuted ||
              (call.callType == 'stage' && myP.role == 'listener'))) {
        // Server-muted or stage listener cannot unmute without promotion
        return;
      }
    }
    final epoch = _accountEpoch;
    final opSeq = _callOpSeq;
    final callId = call.id;
    _isMuted = !_isMuted;
    final tracks = _localUserStream?.getAudioTracks() ?? const [];
    for (final t in tracks) {
      t.enabled = !_isMuted;
    }
    _updateLocalParticipant(isMuted: _isMuted);
    unawaited(_syncOngoingCallNotification());
    notifyListeners();
    if (!call.id.startsWith('local_')) {
      await CallService.updateState(call.id, isMuted: _isMuted);
    }
    if (epoch == _accountEpoch &&
        opSeq == _callOpSeq &&
        _activeCall?.id == callId) {
      _broadcastLocalStateToChat(call);
    }
  }

  void _applyDeafenedStateToRemoteAudio() {
    final call = _activeCall;
    final remoteStreamsByPeer = <String, List<MediaStream?>>{};
    for (final entry in _remotePrimaryStreams.entries) {
      (remoteStreamsByPeer[entry.key] ??= []).add(entry.value);
    }
    for (final entry in _remoteDisplayStreams.entries) {
      (remoteStreamsByPeer[entry.key] ??= []).add(entry.value);
    }
    for (final entry in _participantRenderers.entries) {
      (remoteStreamsByPeer[entry.key] ??= []).add(entry.value.srcObject);
    }
    for (final entry in remoteStreamsByPeer.entries) {
      final peerVol = call?.participants
              .where((p) => p.userId == entry.key)
              .firstOrNull
              ?.volume ??
          100;
      final gain = _isDeafened ? 0.0 : (peerVol / 100.0).clamp(0.0, 2.0);
      for (final stream in entry.value) {
        if (stream == null) continue;
        for (final t in stream.getAudioTracks()) {
          t.enabled = !_isDeafened && peerVol > 0;
          Helper.setVolume(gain, t).catchError((_) {});
        }
      }
    }
  }

  Future<void> toggleDeafen() async {
    final call = _activeCall;
    if (call == null) return;
    if (_isDeafened) {
      final myP = call.participants
          .where((p) => p.userId == _currentUserId || p.userId == 'local')
          .firstOrNull;
      if (myP != null && myP.serverDeafened) {
        // Server-deafened participant cannot un-deafen locally
        return;
      }
    }
    final epoch = _accountEpoch;
    final opSeq = _callOpSeq;
    final callId = call.id;
    _isDeafened = !_isDeafened;
    if (_isDeafened && !_isMuted) {
      _isMuted = true;
      for (final t in _localUserStream?.getAudioTracks() ?? const []) {
        t.enabled = false;
      }
    }
    _applyDeafenedStateToRemoteAudio();
    _updateLocalParticipant(isMuted: _isMuted, isDeafened: _isDeafened);
    unawaited(_syncOngoingCallNotification());
    notifyListeners();
    if (!call.id.startsWith('local_')) {
      await CallService.updateState(
        call.id,
        isMuted: _isMuted,
        isDeafened: _isDeafened,
      );
    }
    if (epoch == _accountEpoch &&
        opSeq == _callOpSeq &&
        _activeCall?.id == callId) {
      _broadcastLocalStateToChat(call);
    }
  }

  void toggleSpeaker() {
    _isSpeakerOn = !_isSpeakerOn;
    unawaited(_configureCallAudioSession());
    notifyListeners();
  }

  bool _isStageListenerNow() {
    final current = _activeCall;
    if (current == null || current.callType != 'stage') return false;
    final myP = current.participants
        .where((p) => p.userId == _currentUserId || p.userId == 'local')
        .firstOrNull;
    return myP != null && myP.role == 'listener';
  }

  void _forceDisableLocalVideo({bool disposeStream = false}) {
    _isVideoOn = false;
    final camStream = _localCameraStream;
    for (final t in camStream?.getVideoTracks() ?? const []) {
      try {
        t.enabled = false;
      } catch (_) {}
    }
    if (_renderersInitialized) {
      localRenderer.srcObject = null;
    }
    if (disposeStream && camStream != null) {
      _localCameraStream = null;
      unawaited(_disposeMediaStreamSafely(camStream));
    }
    if (_activeCall != null) {
      _updateLocalParticipant(isVideoOn: false);
    }
    unawaited(_syncOngoingCallNotification());
  }

  Future<void> toggleVideo() async {
    if (_isTogglingVideo) return;
    final active = _activeCall;
    if (active == null) return;
    final epoch = _accountEpoch;
    final opSeq = _callOpSeq;
    final expectedCallId = active.id;

    bool isStale() => _isAbortedMediaOp(
          epoch,
          opSeq,
          expectedCallId: expectedCallId,
        );

    if (!_isVideoOn && _isStageListenerNow()) {
      return;
    }
    _isTogglingVideo = true;
    try {
      final targetVideoState = !_isVideoOn;
      if (targetVideoState) {
        await _ensureCallPermissions(video: true);
        if (isStale() || _isStageListenerNow()) return;

        await _syncOngoingCallNotification(overrideIsVideo: true);
        if (isStale()) return;
        if (_isStageListenerNow()) {
          _forceDisableLocalVideo();
          notifyListeners();
          return;
        }

        final existingTracks =
            _localCameraStream?.getVideoTracks() ?? const [];
        final hadTracks = existingTracks.isNotEmpty;
        final ok = await _acquireCameraVideoStream(
          expectedEpoch: epoch,
          expectedOpSeq: opSeq,
          expectedCallId: expectedCallId,
        );
        if (isStale()) return;
        if (_isStageListenerNow()) {
          _forceDisableLocalVideo();
          notifyListeners();
          return;
        }
        if (ok) {
          _isVideoOn = true;
          if (!hadTracks) {
            await _renegotiateAllPeers();
            if (isStale()) return;
            if (_isStageListenerNow()) {
              _forceDisableLocalVideo();
              notifyListeners();
              return;
            }
          } else {
            for (final pc in _peerConnections.values.toList()) {
              if (isStale()) return;
              await _attachLocalTracksToPeer(pc);
              if (isStale()) return;
              if (_isStageListenerNow()) {
                _forceDisableLocalVideo();
                notifyListeners();
                return;
              }
            }
          }
          if (isStale()) return;
          if (_isStageListenerNow()) {
            _forceDisableLocalVideo();
            notifyListeners();
            return;
          }
        } else {
          _isVideoOn = false;
        }
      } else {
        _isVideoOn = false;
        final videoTracks = _localCameraStream?.getVideoTracks() ?? const [];
        for (final t in videoTracks) {
          t.enabled = false;
        }
        if (_renderersInitialized) {
          localRenderer.srcObject = null;
        }
      }
      if (isStale()) return;
      if (targetVideoState && _isStageListenerNow()) {
        _forceDisableLocalVideo();
        notifyListeners();
        return;
      }
      _updateLocalParticipant(isVideoOn: _isVideoOn);
      unawaited(_syncOngoingCallNotification());
      notifyListeners();
      final call = _activeCall;
      if (call != null && !isStale()) {
        if (!call.id.startsWith('local_')) {
          await CallService.updateState(call.id, isVideoOn: _isVideoOn);
        }
        if (!isStale() &&
            _activeCall?.id == call.id &&
            !(_isVideoOn && _isStageListenerNow())) {
          _broadcastLocalStateToChat(call);
        }
      }
    } finally {
      _isTogglingVideo = false;
      if (epoch == _accountEpoch) {
        notifyListeners();
      }
    }
  }

  Future<void> switchCamera() async {
    if (_isTogglingVideo) return;
    final videoTracks = _localCameraStream?.getVideoTracks() ?? const [];
    if (videoTracks.isNotEmpty) {
      try {
        await Helper.switchCamera(videoTracks.first);
        _isFrontCamera = !_isFrontCamera;
        notifyListeners();
      } catch (e) {
        debugPrint('[CallStateProvider] switchCamera error: $e');
      }
    }
  }

  Future<void> toggleHandRaise() async {
    final call = _activeCall;
    if (call == null || call.callType != 'stage') return;
    final myP = call.participants
        .where((p) => p.userId == _currentUserId || p.userId == 'local')
        .firstOrNull;
    if (myP == null || myP.role != 'listener') {
      // Only stage listeners can raise/lower their hand (speakers/hosts must not self-demote)
      return;
    }
    final epoch = _accountEpoch;
    final opSeq = _callOpSeq;
    final callId = call.id;
    _isHandRaised = !_isHandRaised;
    _updateLocalParticipant(isHandRaised: _isHandRaised);
    notifyListeners();
    if (!call.id.startsWith('local_')) {
      await CallService.updateState(call.id, isHandRaised: _isHandRaised);
    }
    if (epoch == _accountEpoch &&
        opSeq == _callOpSeq &&
        _activeCall?.id == callId) {
      _broadcastLocalStateToChat(call);
    }
  }

  void _broadcastLocalStateToChat(CallSession call) {
    final myId = _currentUserId ?? 'local';
    _broadcastWebRtcCallRelay(
      call.chatId,
      'call_participant_updated',
      {
        'call_id': call.id,
        'chat_id': call.chatId,
        'user_id': myId,
        'is_muted': _isMuted,
        'is_deafened': _isDeafened,
        'is_video_on': _isVideoOn,
        'is_screen_sharing': _isScreenSharing,
        'is_hand_raised': _isHandRaised,
      },
    );
  }

  /// Starts High-FPS Screen Sharing (up to 1440p @ 144 FPS / 4K @ 60 FPS),
  /// publishes the display stream to all WebRTC peers, and notifies `/api/calls/:callId/streams/start`.
  Future<bool> startScreenShare(StreamConfig config) async {
    final call = _activeCall;
    if (call == null || _isStageListenerNow()) return false;
    final epoch = _accountEpoch;
    final opSeq = _callOpSeq;
    final shareSeq = ++_screenShareOpSeq;
    _activeScreenShareStartSeq = shareSeq;
    _inFlightLocalStreamId = null;
    _screenShareQualitySeq++;
    final expectedCallId = call.id;

    bool isAborted() =>
        _isAbortedMediaOp(
          epoch,
          opSeq,
          expectedCallId: expectedCallId,
        ) ||
        shareSeq != _screenShareOpSeq ||
        _isStageListenerNow();

    Future<void> abortCreatedStream(
      CallStream? stream,
      MediaStream? display,
    ) async {
      if (_activeScreenShareStartSeq == shareSeq) {
        _activeScreenShareStartSeq = 0;
        _inFlightLocalStreamId = null;
      }
      await _disposeMediaStreamSafely(display);
      final alreadyStoppedRemotely = stream != null &&
          stream.id.isNotEmpty &&
          _remotelyStoppedStreamIds.contains(stream.id);
      if (alreadyStoppedRemotely) {
        if (_activeCall?.id == expectedCallId && shareSeq == _screenShareOpSeq) {
          unawaited(_syncOngoingCallNotification());
        }
        return;
      }
      if (stream != null &&
          stream.id.isNotEmpty &&
          !expectedCallId.startsWith('local_') &&
          !_isAbortedMediaOp(epoch, opSeq, expectedCallId: expectedCallId)) {
        if (!_isScreenSharing && !_screenShareStartInFlight) {
          unawaited(CallService.stopStream(expectedCallId, stream.id));
        } else if (_screenShareStartInFlight) {
          // Record orphan stream ID so if the superseding startScreenShare
          // cancels before calling startStream, its finally block stops it.
          _deferredOrphanStreamIds
              .putIfAbsent(expectedCallId, () => <String>{})
              .add(stream.id);
        }
      }
      if (_activeCall?.id == expectedCallId && shareSeq == _screenShareOpSeq) {
        unawaited(_syncOngoingCallNotification());
      }
    }

    try {
      if (isAborted()) return false;

      await ensureRenderersInitialized();
      if (isAborted()) return false;

      MediaStream? displayStream;
      try {
        if (!kIsWeb && Platform.isAndroid) {
          // 1. Ensure CallForegroundService is running before requesting screen capture
          await _syncOngoingCallNotification(overrideIsScreenShare: false);
          if (isAborted()) return false;
          // 2. Arm MainActivity MediaProjection flag and request Android capture consent;
          // MainActivity.onActivityResult synchronously promotes CallForegroundService
          // to FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION only for this armed request.
          await NotificationService().prepareScreenShare();
          if (isAborted()) return false;
          final hasPermission = await Helper.requestCapturePermission();
          if (!hasPermission || isAborted()) {
            return false;
          }
          await NotificationService().promoteCallToMediaProjection();
          if (isAborted()) {
            if (_activeCall?.id == expectedCallId &&
                shareSeq == _screenShareOpSeq) {
              unawaited(_syncOngoingCallNotification());
            }
            return false;
          }

          // Align Android MediaProjection capture dimensions to multiples of 16
          // using the user's selected resolution & FPS so hardware MediaCodec never falls back to CPU.
          final targetW = ((config.width > 0 ? config.width : 1920) ~/ 16) * 16;
          final targetH =
              ((config.height > 0 ? config.height : 1080) ~/ 16) * 16;
          final androidConstraints = <String, dynamic>{
            'video': {
              'mandatory': {
                'minWidth': targetW,
                'maxWidth': targetW,
                'minHeight': targetH,
                'maxHeight': targetH,
                'minFrameRate': 15,
                'maxFrameRate': config.fps,
              },
            },
            'audio': false,
          };
          try {
            displayStream =
                await navigator.mediaDevices.getDisplayMedia(androidConstraints);
          } catch (_) {
            if (isAborted()) return false;
            displayStream = await navigator.mediaDevices.getDisplayMedia({
              'video': true,
              'audio': false,
            });
          }
        } else if (!kIsWeb &&
            (Platform.isWindows || Platform.isLinux || Platform.isMacOS)) {
          // Desktop C++ flutter_webrtc requires desktopCapturer.getSources() to populate
          // its internal sources_ list and mandatory.frameRate to be a double!
          DesktopCapturerSource? selectedSource;
          try {
            final sources = await desktopCapturer.getSources(
              types: [SourceType.Screen, SourceType.Window],
            );
            if (isAborted()) return false;
            if (sources.isNotEmpty) {
              if (config.sourceId != null && config.sourceId!.isNotEmpty) {
                selectedSource = sources
                    .where((s) => s.id == config.sourceId)
                    .firstOrNull;
              }
              if (selectedSource == null) {
                if (config.sourceType == 'window') {
                  selectedSource = sources
                          .where((s) => s.type == SourceType.Window)
                          .firstOrNull ??
                      sources.first;
                } else {
                  selectedSource = sources
                          .where((s) => s.type == SourceType.Screen)
                          .firstOrNull ??
                      sources.first;
                }
              }
            }
          } catch (e) {
            debugPrint(
              '[CallStateProvider] desktopCapturer.getSources error: $e',
            );
          }
          if (isAborted()) return false;

          final desktopConstraints = <String, dynamic>{
            'video': {
              if (selectedSource != null)
                'deviceId': {'exact': selectedSource.id},
              'mandatory': {
                'frameRate': config.fps.toDouble(),
              },
            },
            'audio': config.includeAudio,
          };
          try {
            displayStream =
                await navigator.mediaDevices.getDisplayMedia(desktopConstraints);
          } catch (_) {
            if (isAborted()) return false;
            desktopConstraints['audio'] = false;
            displayStream =
                await navigator.mediaDevices.getDisplayMedia(desktopConstraints);
          }
        } else {
          // Web
          final webConstraints = <String, dynamic>{
            'video': {
              'width': {'ideal': config.width, 'max': config.width},
              'height': {'ideal': config.height, 'max': config.height},
              'frameRate': {'ideal': config.fps, 'max': config.fps},
            },
            'audio': config.includeAudio,
          };
          displayStream =
              await navigator.mediaDevices.getDisplayMedia(webConstraints);
        }

        if (isAborted()) {
          await _disposeMediaStreamSafely(displayStream);
          if (_activeCall?.id == expectedCallId &&
              shareSeq == _screenShareOpSeq) {
            unawaited(_syncOngoingCallNotification());
          }
          return false;
        }
      } catch (e) {
        debugPrint('[CallStateProvider] getDisplayMedia error: $e');
        await _disposeMediaStreamSafely(displayStream);
        return false;
      }

      CallStream? createdStream;
      bool isCreatedStreamStoppedRemotely() =>
          createdStream != null &&
          createdStream.id.isNotEmpty &&
          _remotelyStoppedStreamIds.contains(createdStream.id);
      if (!expectedCallId.startsWith('local_')) {
        createdStream = await CallService.startStream(expectedCallId, config);
        if (_activeScreenShareStartSeq == shareSeq &&
            createdStream != null &&
            createdStream.id.isNotEmpty) {
          _inFlightLocalStreamId = createdStream.id;
        }
        if (isCreatedStreamStoppedRemotely()) {
          await abortCreatedStream(createdStream, displayStream);
          return false;
        }
        if (isAborted()) {
          await abortCreatedStream(createdStream, displayStream);
          return false;
        }
        await CallService.updateState(expectedCallId, isScreenSharing: true);
        if (isAborted() || isCreatedStreamStoppedRemotely()) {
          await abortCreatedStream(createdStream, displayStream);
          return false;
        }
        if (config.enableServerRecording && !_isRecording) {
          await toggleRecording(config: config);
          if (isAborted() || isCreatedStreamStoppedRemotely()) {
            await abortCreatedStream(createdStream, displayStream);
            return false;
          }
        }
      }

      final currentUserId =
          _currentUserId ?? await AuthService.getUserId() ?? 'local';
      if (isAborted() || isCreatedStreamStoppedRemotely()) {
        await abortCreatedStream(createdStream, displayStream);
        return false;
      }

      _streamConfig = config;
      final previousDisplayStream = _localDisplayStream;
      _localDisplayStream = displayStream;
      if (previousDisplayStream != null &&
          !identical(previousDisplayStream, displayStream)) {
        unawaited(_disposeMediaStreamSafely(previousDisplayStream));
      }
      _previewOwnScreenShare = false;
      if (_renderersInitialized) {
        screenShareRenderer.srcObject = null;
      }
      final videoTracks = displayStream.getVideoTracks();
      if (videoTracks.isNotEmpty) {
        videoTracks.first.onEnded = () {
          if (identical(_localDisplayStream, displayStream)) {
            stopScreenShare();
          }
        };
      }

      _isScreenSharing = true;
      _deferredOrphanStreamIds.remove(expectedCallId);
      _updateLocalParticipant(isScreenSharing: true);
      unawaited(_syncOngoingCallNotification());

      final liveCall = _activeCall;
      if (liveCall == null || liveCall.id != expectedCallId) {
        return false;
      }
      final currentUsername =
          AccountManager().currentAccount?.displayName ??
          AccountManager().currentAccount?.username ??
          'You';

      createdStream ??= CallStream(
        id: 'stream_${DateTime.now().millisecondsSinceEpoch}',
        callId: liveCall.id,
        streamerId: currentUserId,
        streamerName: currentUsername,
        sourceType: config.sourceType,
        resolutionWidth: config.width,
        resolutionHeight: config.height,
        fps: config.fps,
        bitrateKbps: config.bitrateKbps,
        codec: config.codec,
        contentHint: config.contentHint,
        hasSystemAudio: config.includeAudio,
        viewerCount: liveCall.participants.length,
      );

      _activeLocalStreamInfo = createdStream;
      _focusedStream = createdStream;
      final updatedStreams = [
        ...liveCall.streams.where(
          (s) =>
              s.id != createdStream!.id &&
              s.streamerId != currentUserId &&
              s.streamerId != 'local',
        ),
        createdStream,
      ];
      _activeCall = liveCall.copyWith(streams: updatedStreams);
      notifyListeners();

      _broadcastLocalStateToChat(_activeCall!);
      _broadcastWebRtcCallRelay(
        liveCall.chatId,
        'call_stream_started',
        {
          'call_id': liveCall.id,
          'chat_id': liveCall.chatId,
          'stream': createdStream.toJson(),
        },
      );

      await _renegotiateAllPeers();
      if (isAborted()) {
        if (_isScreenSharing &&
            _isStageListenerNow() &&
            shareSeq == _screenShareOpSeq) {
          unawaited(stopScreenShare());
        }
        return false;
      }
      return true;
    } finally {
      if (_activeScreenShareStartSeq == shareSeq) {
        _activeScreenShareStartSeq = 0;
        _inFlightLocalStreamId = null;
      }
      if (_activeScreenShareStartSeq == 0 &&
          _activeCall?.id == expectedCallId) {
        if (_isScreenSharing) {
          _deferredOrphanStreamIds.remove(expectedCallId);
        } else {
          final orphans = _deferredOrphanStreamIds.remove(expectedCallId);
          if (orphans != null && orphans.isNotEmpty) {
            for (final orphanId in orphans) {
              if (!expectedCallId.startsWith('local_') &&
                  orphanId.isNotEmpty &&
                  !_remotelyStoppedStreamIds.contains(orphanId)) {
                unawaited(CallService.stopStream(expectedCallId, orphanId));
              }
            }
          }
        }
      }
    }
  }

  /// Dynamically updates the active screen share quality (`PATCH /api/calls/:callId/streams/:streamId/quality`).
  Future<void> updateScreenShareQuality(StreamConfig config) async {
    final qualitySeq = ++_screenShareQualitySeq;
    _streamConfig = config;
    final call = _activeCall;
    final localStreamInfo = _activeLocalStreamInfo;
    if (call == null || localStreamInfo == null) {
      notifyListeners();
      return;
    }
    final epoch = _accountEpoch;
    final opSeq = _callOpSeq;
    final expectedCallId = call.id;
    bool isStale() =>
        epoch != _accountEpoch ||
        opSeq != _callOpSeq ||
        qualitySeq != _screenShareQualitySeq ||
        _activeCall?.id != expectedCallId ||
        _activeLocalStreamInfo?.id != localStreamInfo.id;

    // Apply updated encoding parameters to active WebRTC video senders
    for (final entry in _peerConnections.entries.toList()) {
      if (isStale()) return;
      final peerId = entry.key;
      final pc = entry.value;
      if (_peerConnections[peerId] != pc) continue;
      try {
        final senders = await pc.getSenders();
        if (isStale()) return;
        if (_peerConnections[peerId] != pc) continue;
        for (final sender in senders) {
          if (isStale()) return;
          if (_peerConnections[peerId] != pc) break;
          if (sender.track?.kind == 'video') {
            await _applySenderEncodingParameters(sender, config);
            if (isStale()) return;
            if (_peerConnections[peerId] != pc) break;
          }
        }
      } catch (_) {}
    }
    if (isStale()) return;

    if (config.enableServerRecording != _isRecording) {
      await toggleRecording(config: config);
      if (isStale()) return;
    }

    CallStream? serverUpdated;
    if (!expectedCallId.startsWith('local_')) {
      serverUpdated = await CallService.updateStreamQuality(
        expectedCallId,
        localStreamInfo.id,
        config,
      );
      if (isStale()) return;
    }
    final updated = localStreamInfo.copyWith(
      resolutionWidth: serverUpdated?.resolutionWidth ?? config.width,
      resolutionHeight: serverUpdated?.resolutionHeight ?? config.height,
      fps: serverUpdated?.fps ?? config.fps,
      bitrateKbps: serverUpdated?.bitrateKbps ?? config.bitrateKbps,
      codec: (serverUpdated != null && serverUpdated.codec.isNotEmpty)
          ? serverUpdated.codec
          : config.codec,
      contentHint:
          (serverUpdated != null && serverUpdated.contentHint.isNotEmpty)
              ? serverUpdated.contentHint
              : config.contentHint,
      hasSystemAudio: serverUpdated?.hasSystemAudio ?? config.includeAudio,
    );

    final liveCall = _activeCall;
    if (liveCall == null || isStale()) return;

    _activeLocalStreamInfo = updated;
    if (_focusedStream == null || _focusedStream!.id == updated.id) {
      _focusedStream = updated;
    }
    final updatedList = liveCall.streams
        .map((s) => s.id == updated.id ? updated : s)
        .toList();
    _activeCall = liveCall.copyWith(streams: updatedList);

    _broadcastWebRtcCallRelay(
      liveCall.chatId,
      'call_stream_quality_updated',
      {
        'call_id': liveCall.id,
        'chat_id': liveCall.chatId,
        'stream': updated.toJson(),
      },
    );

    notifyListeners();

    // Renegotiate with peers so SDP munging applies new codec, resolution, and bitrate immediately
    await _renegotiateAllPeers();
  }

  /// Stops screen sharing.
  Future<void> stopScreenShare({bool notifyServer = true}) async {
    final shareSeq = ++_screenShareOpSeq;
    _activeScreenShareStartSeq = 0;
    _inFlightLocalStreamId = null;
    _screenShareQualitySeq++;
    final call = _activeCall;
    if (call == null) {
      _deferredOrphanStreamIds.clear();
      final orphanDisplayStream = _localDisplayStream;
      _isScreenSharing = false;
      _previewOwnScreenShare = false;
      _activeLocalStreamInfo = null;
      _localDisplayStream = null;
      _clearStreamRendererForStreamer('local');
      if (_currentUserId != null && _currentUserId!.isNotEmpty) {
        _clearStreamRendererForStreamer(_currentUserId!);
      }
      if (_renderersInitialized) {
        screenShareRenderer.srcObject = null;
      }
      if (orphanDisplayStream != null) {
        await _disposeMediaStreamSafely(orphanDisplayStream);
      }
      return;
    }
    final epoch = _accountEpoch;
    final opSeq = _callOpSeq;
    final expectedCallId = call.id;
    _deferredOrphanStreamIds.remove(expectedCallId);
    bool isStale() =>
        _disposed ||
        epoch != _accountEpoch ||
        opSeq != _callOpSeq ||
        _activeCall?.id != expectedCallId;

    final localStreamInfo = _activeLocalStreamInfo;
    final oldStreamId = localStreamInfo?.id;
    final displayStream = _localDisplayStream;
    _isScreenSharing = false;
    _previewOwnScreenShare = false;
    _activeLocalStreamInfo = null;
    _localDisplayStream = null;
    _clearStreamRendererForStreamer('local');
    if (_currentUserId != null && _currentUserId!.isNotEmpty) {
      _clearStreamRendererForStreamer(_currentUserId!);
    }
    if (_renderersInitialized) {
      final focused = _focusedStream;
      if (focused == null ||
          focused.streamerId == _currentUserId ||
          focused.streamerId == 'local') {
        screenShareRenderer.srcObject = null;
      }
    }

    unawaited(_syncOngoingCallNotification());

    if (displayStream != null) {
      final displayTrackIds = displayStream
          .getTracks()
          .map((t) => t.id)
          .whereType<String>()
          .toSet();
      var abortedDuringPeerRemoval = false;
      for (final entry in _peerConnections.entries.toList()) {
        if (isStale()) {
          abortedDuringPeerRemoval = true;
          break;
        }
        final peerId = entry.key;
        final pc = entry.value;
        if (_peerConnections[peerId] != pc) continue;
        try {
          final senders = await pc.getSenders();
          if (isStale()) {
            abortedDuringPeerRemoval = true;
            break;
          }
          if (_peerConnections[peerId] != pc) continue;
          for (final s in senders) {
            if (isStale()) {
              abortedDuringPeerRemoval = true;
              break;
            }
            if (_peerConnections[peerId] != pc) break;
            if (s.track?.id != null && displayTrackIds.contains(s.track!.id)) {
              await pc.removeTrack(s);
              if (isStale()) {
                abortedDuringPeerRemoval = true;
                break;
              }
              if (_peerConnections[peerId] != pc) break;
            }
          }
          if (abortedDuringPeerRemoval) break;
        } catch (_) {}
      }
      await _disposeMediaStreamSafely(displayStream);
      if (abortedDuringPeerRemoval || isStale()) return;
    }

    if (isStale()) return;

    if (shareSeq != _screenShareOpSeq) {
      return;
    }

    _updateLocalParticipant(isScreenSharing: false);

    final liveCall = _activeCall;
    if (liveCall == null || isStale() || shareSeq != _screenShareOpSeq) return;
    final myId = _currentUserId;
    final remaining = liveCall.streams.where((s) {
      if (localStreamInfo != null && s.id == localStreamInfo.id) return false;
      if (myId != null && myId.isNotEmpty && s.streamerId == myId) return false;
      if (s.streamerId == 'local') return false;
      return true;
    }).toList();
    _activeCall = liveCall.copyWith(streams: remaining);
    _syncFocusedStreamAfterRemoval(remaining);
    notifyListeners();

    if (notifyServer) {
      if (!expectedCallId.startsWith('local_')) {
        await CallService.stopStream(
          expectedCallId,
          oldStreamId ?? 'mine',
        );
        if (isStale() || shareSeq != _screenShareOpSeq) return;
        await CallService.updateState(expectedCallId, isScreenSharing: false);
        if (isStale() || shareSeq != _screenShareOpSeq) return;
      }

      final currentCall = _activeCall;
      if (currentCall == null || isStale() || shareSeq != _screenShareOpSeq) {
        return;
      }
      _broadcastLocalStateToChat(currentCall);
      _broadcastWebRtcCallRelay(currentCall.chatId, 'call_stream_stopped', {
        'call_id': currentCall.id,
        'chat_id': currentCall.chatId,
        'stream_id': oldStreamId ?? 'mine',
        'streamer_id': _currentUserId ?? 'local',
      });
      notifyListeners();
    }
    await _renegotiateAllPeers();
  }

  /// Changes viewer simulcast subscription quality (`Auto` / `High` / `Medium` / `Low` / `Audio Only`).
  Future<void> setViewerQuality(ViewerSubscriptionQuality quality) async {
    _viewerQuality = quality;
    notifyListeners();
    final call = _activeCall;
    final stream = focusedStream;
    if (call != null && stream != null && !call.id.startsWith('local_')) {
      await CallService.setStreamSubscription(call.id, stream.id, quality);
    }
  }

  void setFocusedStream(CallStream? stream) {
    _focusedStream = stream;
    if (_renderersInitialized) {
      if (stream == null) {
        screenShareRenderer.srcObject = null;
      } else if (stream.streamerId == _currentUserId || stream.streamerId == 'local') {
        screenShareRenderer.srcObject = _previewOwnScreenShare ? _localDisplayStream : null;
      } else {
        screenShareRenderer.srcObject = _remoteDisplayStreams[stream.streamerId] ??
            (_remotePrimaryStreams[stream.streamerId]?.getVideoTracks().isNotEmpty == true
                ? _remotePrimaryStreams[stream.streamerId]
                : null);
      }
    }
    notifyListeners();
  }

  Future<void> toggleRecording({StreamConfig? config}) async {
    final call = _activeCall;
    if (call == null) return;
    if (_isRecording) {
      _isRecording = false;
      notifyListeners();
      if (!call.id.startsWith('local_')) {
        await CallService.stopRecording(call.id);
      }
    } else {
      _isRecording = true;
      notifyListeners();
      if (!call.id.startsWith('local_')) {
        await CallService.startRecording(
          call.id,
          config: config ?? _streamConfig,
        );
      }
    }
  }

  Future<void> sendReaction(String emoji) async {
    final call = _activeCall;
    if (call == null) return;
    final userId = _currentUserId ?? await AuthService.getUserId() ?? 'local';
    _addFloatingReaction(userId, emoji);
    if (!call.id.startsWith('local_')) {
      await CallService.sendReaction(call.id, emoji);
    }
  }

  void _addFloatingReaction(String userId, String emoji) {
    if (_disposed) return;
    final item = FloatingCallReaction(
      id: '${DateTime.now().microsecondsSinceEpoch}_$userId',
      userId: userId,
      emoji: emoji,
      createdAt: DateTime.now(),
    );
    _reactions.add(item);
    notifyListeners();
    Future.delayed(const Duration(milliseconds: 2800), () {
      if (_disposed) return;
      final beforeLen = _reactions.length;
      _reactions.removeWhere((r) => r.id == item.id);
      if (_reactions.length != beforeLen) {
        notifyListeners();
      }
    });
  }

  void setParticipantVolume(String userId, int volume) {
    final call = _activeCall;
    if (call == null) return;
    final clampedVol = volume.clamp(0, 200);
    final updated = call.participants
        .map((p) => p.userId == userId ? p.copyWith(volume: clampedVol) : p)
        .toList();
    _activeCall = call.copyWith(participants: updated);

    final gain = _isDeafened ? 0.0 : (clampedVol / 100.0).clamp(0.0, 2.0);
    final streams = <MediaStream?>[
      _remotePrimaryStreams[userId],
      _remoteDisplayStreams[userId],
      _participantRenderers[userId]?.srcObject,
    ];
    for (final s in streams) {
      if (s == null) continue;
      for (final audioTrack in s.getAudioTracks()) {
        audioTrack.enabled = !_isDeafened && clampedVol > 0;
        Helper.setVolume(gain, audioTrack).catchError((_) {});
      }
    }
    notifyListeners();
  }

  Future<void> moderateParticipant(String userId, String action) async {
    final call = _activeCall;
    if (call == null) return;
    final epoch = _accountEpoch;
    final opSeq = _callOpSeq;
    final callId = call.id;
    if (!call.id.startsWith('local_')) {
      final ok = await CallService.moderateParticipant(
        call.id,
        userId,
        action: action,
      );
      if (!ok) return;
    }
    if (epoch != _accountEpoch ||
        opSeq != _callOpSeq ||
        _activeCall?.id != callId) {
      return;
    }
    final liveCall = _activeCall!;
    if (action == 'kick') {
      final remainingStreams =
          liveCall.streams.where((s) => s.streamerId != userId).toList();
      _activeCall = liveCall.copyWith(
        participants:
            liveCall.participants.where((p) => p.userId != userId).toList(),
        streams: remainingStreams,
      );
      await _closePeerConnection(userId, clearStreamRenderer: true);
      if (_disposed ||
          epoch != _accountEpoch ||
          opSeq != _callOpSeq ||
          _activeCall?.id != callId) {
        return;
      }
      _syncFocusedStreamAfterRemoval(_activeCall!.streams);
    } else if (action == 'mute') {
      _activeCall = liveCall.copyWith(
        participants: liveCall.participants
            .map(
              (p) => p.userId == userId
                  ? p.copyWith(isMuted: true, serverMuted: true)
                  : p,
            )
            .toList(),
      );
    } else if (action == 'unmute') {
      _activeCall = liveCall.copyWith(
        participants: liveCall.participants
            .map(
              (p) => p.userId == userId
                  ? p.copyWith(serverMuted: false)
                  : p,
            )
            .toList(),
      );
    } else if (action == 'deafen') {
      _activeCall = liveCall.copyWith(
        participants: liveCall.participants
            .map(
              (p) => p.userId == userId
                  ? p.copyWith(isDeafened: true, serverDeafened: true)
                  : p,
            )
            .toList(),
      );
    } else if (action == 'undeafen') {
      _activeCall = liveCall.copyWith(
        participants: liveCall.participants
            .map(
              (p) => p.userId == userId
                  ? p.copyWith(serverDeafened: false)
                  : p,
            )
            .toList(),
      );
    } else if (action == 'promote_speaker') {
      _activeCall = liveCall.copyWith(
        participants: liveCall.participants
            .map(
              (p) => p.userId == userId
                  ? p.copyWith(role: 'speaker', isHandRaised: false)
                  : p,
            )
            .toList(),
      );
    } else if (action == 'demote_listener') {
      final remainingStreams =
          liveCall.streams.where((s) => s.streamerId != userId).toList();
      _activeCall = liveCall.copyWith(
        participants: liveCall.participants
            .map(
              (p) => p.userId == userId
                  ? p.copyWith(
                      role: 'listener',
                      isMuted: true,
                      isVideoOn: false,
                      isScreenSharing: false,
                    )
                  : p,
            )
            .toList(),
        streams: remainingStreams,
      );
      _remoteDisplayStreams.remove(userId);
      _clearStreamRendererForStreamer(userId);
      _syncFocusedStreamAfterRemoval(remainingStreams);
    }
    notifyListeners();
  }

  /// Leaves and cleans up the active call immediately on the UI thread,
  /// running WebRTC and HTTP teardown asynchronously in the background.
  Future<void> leaveCall({bool notifyServer = true}) async {
    await _leaveCallInternal(notifyServer: notifyServer, awaitTeardown: false);
  }

  /// Resets all call state, cleanly leaves any active call, disposes dynamic
  /// renderers/timers, and binds this provider to [newUserId] on account switch/logout.
  Future<void> resetForAccountSwitch(String? newUserId) async {
    final epoch = ++_accountEpoch;
    _callOpSeq++;
    _screenShareOpSeq++;
    _activeScreenShareStartSeq = 0;
    _inFlightLocalStreamId = null;
    _screenShareQualitySeq++;
    _deferredOrphanStreamIds.clear();
    _remotelyStoppedStreamIds.clear();
    _bufferedPreJoinSignals.clear();
    _hiFiAudioSwitchPending = false;
    _isStartingOrTransferringCall = false;
    _pendingCallId = null;
    _pendingChatId = null;
    final oldIncoming = _incomingCall;
    _incomingCall = null;
    _showIncomingCallScreen = false;
    _conflictCallId = null;
    _lastCallError = null;
    _otherDeviceActiveCallId = null;
    _otherDeviceActiveChatId = null;
    _otherDeviceActiveChatTitle = null;
    _autoDeclinedBusyCallIds.clear();
    _lastPeerCallBytes.clear();

    if (oldIncoming != null) {
      unawaited(
        NotificationService().cancelIncomingCallNotification(
          callId: oldIncoming.id,
          chatId: oldIncoming.chatId,
        ),
      );
    }

    await _leaveCallInternal(
      notifyServer: _activeCall != null,
      awaitTeardown: true,
      serverNotifyTimeout: const Duration(seconds: 2),
    );

    if (_disposed || epoch != _accountEpoch) return;
    _isMuted = false;
    _isDeafened = false;
    _isHandRaised = false;
    _currentUserId = newUserId;
    notifyListeners();
  }

  Future<void> _leaveCallInternal({
    required bool notifyServer,
    required bool awaitTeardown,
    String? setConflictCallId,
    String? setLastCallError,
    Duration serverNotifyTimeout = const Duration(seconds: 5),
  }) async {
    final call = _activeCall;
    final wasScreenSharing = _isScreenSharing;
    final localStreamId = _activeLocalStreamInfo?.id;
    final camStream = _localCameraStream;
    final userStream = _localUserStream;
    final displayStream = _localDisplayStream;
    final streamRenderersToDispose = _streamRenderers.values.toList();
    final oldSoundboardPlayer = _soundboardPlayer;
    final oldUserId = _currentUserId;

    _callOpSeq++;
    _screenShareOpSeq++;
    _activeScreenShareStartSeq = 0;
    _inFlightLocalStreamId = null;
    _screenShareQualitySeq++;
    _deferredOrphanStreamIds.clear();
    _remotelyStoppedStreamIds.clear();
    _bufferedPreJoinSignals.clear();
    _hiFiAudioSwitchPending = false;
    _isStartingOrTransferringCall = false;
    _pendingCallId = null;
    _pendingChatId = null;
    _ringingTimeoutTimer?.cancel();
    _ringingTimeoutTimer = null;
    _timer?.cancel();
    _timer = null;
    _elapsed = Duration.zero;
    _activeCall = null;
    if (_incomingCall != null && call != null && _incomingCall!.id == call.id) {
      _incomingCall = null;
      _showIncomingCallScreen = false;
    }
    if (setConflictCallId != null) {
      _conflictCallId = setConflictCallId;
    }
    if (setLastCallError != null) {
      _lastCallError = setLastCallError;
    }
    _pendingOpenCallScreenSession = null;
    _openingCallScreen = false;
    _mountedCallRoutes.clear();
    _activeLocalStreamInfo = null;
    _focusedStream = null;
    _isMinimized = false;
    _isScreenSharing = false;
    _previewOwnScreenShare = false;
    _isWhiteboardOpen = false;
    _isVideoOn = false;
    _isHandRaised = false;
    _isRecording = false;
    _localCameraStream = null;
    _localUserStream = null;
    _localDisplayStream = null;
    _soundboardPlayer = null;
    _reactions.clear();
    _participantRotations.clear();
    _streamRenderers.clear();
    _streamRendererFutures.clear();
    _notifyingStreamRendererFutures.clear();
    _lastPeerCallBytes.clear();

    // Snapshot and clear all 11 peer maps synchronously before notifyListeners()
    // and async teardown so teardown can never touch a subsequent call's live maps.
    final detachedPeers = _detachAllPeerStateSync();

    if (_renderersInitialized) {
      localRenderer.srcObject = null;
      remoteRenderer.srcObject = null;
      screenShareRenderer.srcObject = null;
    }

    // Notify UI listeners immediately so call screens & whiteboard exit on the first tap
    if (!_disposed) {
      notifyListeners();
    }

    unawaited(NotificationService().stopCallForegroundService());
    if (call != null) {
      unawaited(
        NotificationService().cancelIncomingCallNotification(
          callId: call.id,
          chatId: call.chatId,
        ),
      );
    }

    Future<void> teardown() async {
      await _disposeDetachedPeerState(
        detachedPeers.pcs,
        detachedPeers.renderers,
      );

      if (oldSoundboardPlayer != null) {
        try {
          await oldSoundboardPlayer.stop();
        } catch (_) {}
        try {
          await oldSoundboardPlayer.dispose();
        } catch (_) {}
      }

      try {
        for (final t in camStream?.getTracks() ?? const []) {
          t.stop();
        }
        await camStream?.dispose();
      } catch (_) {}

      try {
        for (final t in userStream?.getTracks() ?? const []) {
          t.stop();
        }
        await userStream?.dispose();
      } catch (_) {}

      try {
        for (final t in displayStream?.getTracks() ?? const []) {
          t.stop();
        }
        await displayStream?.dispose();
      } catch (_) {}

      for (final r in streamRenderersToDispose) {
        await _disposeRendererSafely(r);
      }

      if (notifyServer && call != null) {
        if (!call.id.startsWith('local_')) {
          if (wasScreenSharing) {
            await CallService.stopStream(
              call.id,
              localStreamId ?? 'mine',
              timeout: serverNotifyTimeout,
            );
          }
          await CallService.leaveCall(
            call.id,
            timeout: serverNotifyTimeout,
          );
        }
        final isOneOnOne = !call.isGroupOrCommunity &&
            call.callType != 'group' &&
            call.callType != 'stage';
        _broadcastWebRtcCallRelay(
          call.chatId,
          isOneOnOne ? 'call_ended' : 'call_participant_left',
          {
            'call_id': call.id,
            'chat_id': call.chatId,
            'user_id': oldUserId ?? 'local',
          },
        );
      }
    }

    if (awaitTeardown) {
      await teardown();
    } else {
      unawaited(teardown());
    }
  }

  CallSession _mergeUpdatedCallSession(CallSession current, CallSession incoming) {
    final myId = _currentUserId;
    final preservedCallType = current.isGroupOrCommunity
        ? (current.callType == 'stage' || incoming.callType == 'stage'
            ? 'stage'
            : 'group')
        : (incoming.callType.isNotEmpty ? incoming.callType : current.callType);

    final stageListenerIds = preservedCallType == 'stage'
        ? incoming.participants
            .where((p) => p.role == 'listener')
            .map((p) => p.userId)
            .toSet()
        : const <String>{};
    final isSelfStageListener = preservedCallType == 'stage' &&
        incoming.participants.any(
          (p) =>
              (p.userId == myId || p.userId == 'local') &&
              p.role == 'listener',
        );

    final filteredStreams = _isScreenSharing
        ? incoming.streams
        : incoming.streams
            .where((s) =>
                (myId == null || s.streamerId != myId) &&
                s.streamerId != 'local')
            .toList();

    final List<CallStream> rawMergedStreams;
    if (incoming.streams.isNotEmpty) {
      rawMergedStreams = filteredStreams;
    } else if (current.streams.isNotEmpty) {
      final connectedSharingRemoteIds = incoming.participants
          .where(
            (p) =>
                p.state == 'connected' &&
                p.isScreenSharing &&
                (myId == null || myId.isEmpty || p.userId != myId) &&
                p.userId != 'local',
          )
          .map((p) => p.userId)
          .toSet();
      final isSelfConnected = incoming.participants.any(
        (p) =>
            p.state == 'connected' &&
            ((myId != null && myId.isNotEmpty && p.userId == myId) ||
                p.userId == 'local'),
      );
      rawMergedStreams = current.streams.where((s) {
        final isMine = s.streamerId == 'local' ||
            (myId != null && myId.isNotEmpty && s.streamerId == myId);
        if (isMine) {
          return _isScreenSharing && isSelfConnected;
        }
        return connectedSharingRemoteIds.contains(s.streamerId);
      }).toList();
    } else {
      rawMergedStreams = const [];
    }

    final mergedStreams = preservedCallType == 'stage'
        ? rawMergedStreams
            .where(
              (s) =>
                  !stageListenerIds.contains(s.streamerId) &&
                  !(isSelfStageListener &&
                      (s.streamerId == 'local' ||
                          (myId != null && s.streamerId == myId))),
            )
            .toList()
        : rawMergedStreams;

    final syncedParticipants = incoming.participants.map((p) {
      final isStageListener =
          preservedCallType == 'stage' && p.role == 'listener';
      if (p.userId == myId || p.userId == 'local') {
        return p.copyWith(
          isScreenSharing: isStageListener ? false : _isScreenSharing,
          isVideoOn: isStageListener ? false : _isVideoOn,
          isMuted: p.serverMuted || isStageListener || _isMuted,
          isDeafened: p.serverDeafened || _isDeafened,
          isHandRaised: _isHandRaised,
        );
      }
      if (isStageListener) {
        return p.copyWith(
          isMuted: true,
          isVideoOn: false,
          isScreenSharing: false,
        );
      }
      final hasStream = mergedStreams.any((s) => s.streamerId == p.userId);
      if (hasStream && !p.isScreenSharing) {
        return p.copyWith(isScreenSharing: true);
      }
      return p;
    }).toList();

    return incoming.copyWith(
      callType: preservedCallType,
      communityId: incoming.communityId ?? current.communityId,
      maxParticipants: incoming.maxParticipants > current.maxParticipants
          ? incoming.maxParticipants
          : current.maxParticipants,
      title: incoming.title.isNotEmpty ? incoming.title : current.title,
      participants: syncedParticipants,
      streams: mergedStreams,
    );
  }

  void _cleanupDroppedRemoteStreams(
    Set<String> prevStreamers,
    CallSession mergedCall, {
    Set<String> extraStreamersToClear = const <String>{},
  }) {
    final myId = _currentUserId;
    bool isRemoteUid(String uid) =>
        uid.isNotEmpty && uid != myId && uid != 'local';

    final currentStreamers = mergedCall.streams
        .map((s) => s.streamerId)
        .where((id) => id.isNotEmpty)
        .toSet();
    final connectedParticipantIds = mergedCall.participants
        .where((p) => p.userId.isNotEmpty && p.state == 'connected')
        .map((p) => p.userId)
        .toSet();

    final streamersToClear = <String>{};

    for (final uid in prevStreamers) {
      if (isRemoteUid(uid) && !currentStreamers.contains(uid)) {
        streamersToClear.add(uid);
      }
    }

    for (final p in mergedCall.participants) {
      if (!isRemoteUid(p.userId)) continue;
      if (((mergedCall.callType == 'stage' && p.role == 'listener') ||
              !p.isScreenSharing) &&
          !currentStreamers.contains(p.userId) &&
          (_remoteDisplayStreams.containsKey(p.userId) ||
              _streamRenderers.containsKey(p.userId) ||
              _streamRendererFutures.containsKey(p.userId))) {
        streamersToClear.add(p.userId);
      }
    }

    final trackedRemoteStreamers = <String>{
      ..._remoteDisplayStreams.keys,
      ..._streamRenderers.keys,
      ..._streamRendererFutures.keys,
    };
    for (final uid in trackedRemoteStreamers) {
      if (isRemoteUid(uid) && !connectedParticipantIds.contains(uid)) {
        streamersToClear.add(uid);
      }
    }

    for (final uid in extraStreamersToClear) {
      if (isRemoteUid(uid)) {
        streamersToClear.add(uid);
      }
    }

    for (final uid in streamersToClear) {
      _remoteDisplayStreams.remove(uid);
      _clearStreamRendererForStreamer(uid);
    }
  }

  Future<void> _notifyDeviceIfBackgroundOrUnfocused(
    CallSession session, {
    required String callerId,
    required String callerName,
    String? callerAvatar,
  }) async {
    final displayCaller = callerName.isNotEmpty
        ? callerName
        : (session.title.isNotEmpty ? session.title : 'Входящий звонок');
    final avatar = callerAvatar ??
        session.participants
            .where((p) => p.userId == callerId)
            .firstOrNull
            ?.avatarUrl;
    // Incoming calls are always announced with the system call notification
    // (full-screen intent / heads-up with Accept/Decline) — there is no custom
    // in-app incoming call banner anymore, in foreground or background.
    await NotificationService().showCallNotification(
      callId: session.id,
      chatId: session.chatId,
      callerId: callerId,
      callerName: displayCaller,
      callerAvatar: avatar,
      isVideo: session.isVideo,
      isGroup: session.callType == 'group' || session.callType == 'stage',
      chatTitle: session.title,
    );
  }

  void _startTimer(DateTime startedAt) {
    _timer?.cancel();
    _elapsed = DateTime.now().difference(startedAt);
    if (_elapsed.isNegative) _elapsed = Duration.zero;
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_disposed) return;
      _elapsed += const Duration(seconds: 1);
      unawaited(_pollVoiceActivity());
      notifyListeners();
    });
  }

  Future<void> _pollVoiceActivity() async {
    final call = _activeCall;
    if (_disposed || call == null || _peerConnections.isEmpty) return;
    final epoch = _accountEpoch;
    final opSeq = _callOpSeq;
    final expectedCallId = call.id;
    bool isStale() =>
        _disposed ||
        epoch != _accountEpoch ||
        opSeq != _callOpSeq ||
        _activeCall?.id != expectedCallId;

    final speakingUserIds = <String>{};
    final myId = _currentUserId ?? 'local';

    for (final entry in _peerConnections.entries.toList()) {
      if (isStale()) return;
      final peerId = entry.key;
      final pc = entry.value;
      if (_peerConnections[peerId] != pc) continue;
      if (pc.connectionState ==
              RTCPeerConnectionState.RTCPeerConnectionStateClosed ||
          pc.signalingState == RTCSignalingState.RTCSignalingStateClosed) {
        continue;
      }
      try {
        final stats = await pc.getStats();
        if (isStale()) return;
        if (_peerConnections[peerId] != pc) continue;
        int peerSentTotal = 0;
        int peerRecvTotal = 0;
        for (final report in stats) {
          final type = report.type.toLowerCase();
          final vals = report.values;
          if (type.contains('inbound-rtp')) {
            final recv = vals['bytesReceived'];
            if (recv is num && recv > 0) peerRecvTotal += recv.toInt();
          } else if (type.contains('outbound-rtp')) {
            final sent = vals['bytesSent'];
            if (sent is num && sent > 0) peerSentTotal += sent.toInt();
          }
          if (type.contains('inbound-rtp') || type.contains('track')) {
            final kind = (vals['kind'] ?? vals['mediaType'] ?? '').toString();
            if (kind == 'audio') {
              final level = vals['audioLevel'] ?? vals['audio_level'];
              if (level is num && level > 0.015) {
                speakingUserIds.add(peerId);
              }
            }
          } else if (type.contains('media-source') && !_isMuted) {
            final kind = (vals['kind'] ?? '').toString();
            if (kind == 'audio') {
              final level = vals['audioLevel'] ?? vals['audio_level'];
              if (level is num && level > 0.015) {
                speakingUserIds.add(myId);
              }
            }
          }
        }
        if (peerSentTotal > 0 || peerRecvTotal > 0) {
          final prev = _lastPeerCallBytes[peerId];
          final sentDelta =
              prev != null && peerSentTotal >= prev.sent
                  ? peerSentTotal - prev.sent
                  : 0;
          final recvDelta =
              prev != null && peerRecvTotal >= prev.received
                  ? peerRecvTotal - prev.received
                  : 0;
          _lastPeerCallBytes[peerId] = (
            sent: peerSentTotal,
            received: peerRecvTotal,
          );
          if (sentDelta > 0 || recvDelta > 0) {
            NetworkUsageService.instance.recordTransfer(
              transport: NetworkTransport.fromNetworkType(
                MediaCacheManager.instance.currentNetworkType,
              ),
              category: TrafficCategory.calls,
              sentBytes: sentDelta,
              receivedBytes: recvDelta,
            );
          }
        }
      } catch (_) {}
    }

    if (isStale()) return;
    final currentCall = _activeCall;
    if (currentCall == null || currentCall.id != expectedCallId) return;
    bool changed = false;
    final updatedParticipants = currentCall.participants.map((p) {
      final uid = (p.userId == 'local' || p.userId == myId) ? myId : p.userId;
      final shouldSpeak = !p.isMuted && speakingUserIds.contains(uid);
      if (p.isSpeaking != shouldSpeak) {
        changed = true;
        return p.copyWith(isSpeaking: shouldSpeak);
      }
      return p;
    }).toList();

    if (changed) {
      _activeCall = currentCall.copyWith(participants: updatedParticipants);
      notifyListeners();
    }
  }

  void _updateLocalParticipant({
    bool? isMuted,
    bool? isDeafened,
    bool? isVideoOn,
    bool? isScreenSharing,
    bool? isHandRaised,
  }) {
    final call = _activeCall;
    if (call == null || call.participants.isEmpty) return;
    final myId = _currentUserId;
    final list = call.participants.map((p) {
      if (p.userId == myId || p.userId == 'local') {
        return p.copyWith(
          isMuted: isMuted,
          isDeafened: isDeafened,
          isVideoOn: isVideoOn,
          isScreenSharing: isScreenSharing,
          isHandRaised: isHandRaised,
        );
      }
      return p;
    }).toList();
    _activeCall = call.copyWith(participants: list);
  }

  // ===========================================================================
  // Real-Time WebSocket Call & Signaling Event Dispatcher
  // ===========================================================================

  void handleWsEvent(String type, Map<String, dynamic> payload) {
    if (_disposed) return;
    final normalizedType = type.replaceAll('.', '_');

    switch (normalizedType) {
      case 'call_incoming':
      case 'call_started':
        final callMap = payload['call'] is Map<String, dynamic>
            ? payload['call'] as Map<String, dynamic>
            : (payload['call'] is Map
                ? Map<String, dynamic>.from(payload['call'] as Map)
                : payload);
        var session = CallSession.fromJson(callMap);
        final callerId = (payload['caller_id'] ?? session.initiatorId).toString();
        final callerName = (payload['caller_name'] ?? '').toString();
        if (session.title.isEmpty && callerName.isNotEmpty) {
          session = session.copyWith(title: callerName);
        }
        if (payload['video_enabled'] == true && !session.isVideo) {
          session = session.copyWith(isVideo: true);
        }

        final matchesActiveCall = _activeCall != null &&
            ((session.id.isNotEmpty && _activeCall!.id == session.id) ||
                (session.chatId.isNotEmpty &&
                    _activeCall!.chatId == session.chatId));
        final matchesPendingCall = _isStartingOrTransferringCall &&
            ((session.id.isNotEmpty && session.id == _pendingCallId) ||
                (session.chatId.isNotEmpty && session.chatId == _pendingChatId));

        if (_activeCall != null &&
            ((session.id.isNotEmpty && _activeCall!.id == session.id) ||
                (session.chatId.isNotEmpty &&
                    _activeCall!.chatId == session.chatId &&
                    _activeCall!.id.startsWith('local_')))) {
          final prevStreamers = _activeCall!.streams
              .map((s) => s.streamerId)
              .where((id) => id.isNotEmpty)
              .toSet();
          _activeCall = _mergeUpdatedCallSession(_activeCall!, session);
          _cleanupDroppedRemoteStreams(prevStreamers, _activeCall!);
          _syncFocusedStreamAfterRemoval(_activeCall!.streams);
          notifyListeners();
          _syncPeerConnections();
        } else if (matchesActiveCall || matchesPendingCall) {
          // Duplicate incoming/started event for the active or in-flight call: ignore cleanly.
        } else if ((_activeCall != null || _isStartingOrTransferringCall) &&
            session.id.isNotEmpty &&
            callerId != _currentUserId &&
            (normalizedType == 'call_incoming' ||
                (normalizedType == 'call_started' &&
                    session.status == 'ringing'))) {
          if (_autoDeclinedBusyCallIds.length > 50) {
            _autoDeclinedBusyCallIds.clear();
          }
          if (_autoDeclinedBusyCallIds.add(session.id)) {
            if (!session.id.startsWith('local_')) {
              unawaited(CallService.declineCall(session.id, reason: 'busy'));
            }
            final rawCallerName = callerName.isNotEmpty
                ? callerName
                : (session.title.isNotEmpty ? session.title : 'Собеседник');
            final trimmedCallerId = callerId.trim();
            final resolvedCallerName =
                ContactsService.shouldResolveUserIdentity(trimmedCallerId)
                    ? ContactsService.resolvePeerName(
                        trimmedCallerId,
                        rawCallerName,
                      )
                    : rawCallerName;
            unawaited(
              NotificationService().showMissedCallNotification(
                callId: session.id,
                chatId: session.chatId,
                callerId: trimmedCallerId,
                callerName: resolvedCallerName,
                isVideo: session.isVideo,
                isGroup: session.callType == 'group' ||
                    session.callType == 'stage',
              ),
            );
          }
        } else if (_activeCall == null &&
            !_isStartingOrTransferringCall &&
            callerId != _currentUserId &&
            (normalizedType == 'call_incoming' ||
                (normalizedType == 'call_started' &&
                    session.status == 'ringing'))) {
          final isDuplicateIncoming = _incomingCall != null &&
              (_incomingCall!.id == session.id ||
                  (_incomingCall!.chatId == session.chatId &&
                      session.chatId.isNotEmpty));
          _incomingCall = session;
          notifyListeners();
          if (!isDuplicateIncoming) {
            unawaited(
              _notifyDeviceIfBackgroundOrUnfocused(
                session,
                callerId: callerId,
                callerName: callerName,
                callerAvatar: payload['caller_avatar']?.toString(),
              ),
            );
          }
        }
        break;

      case 'call_accepted':
      case 'call_participant_joined':
        final call = _activeCall;
        if (call == null) {
          break;
        }
        final callMap = payload['call'] is Map ? payload['call'] as Map : null;
        final rawCallId = (payload['call_id'] ?? '').toString();
        final callId = rawCallId.isNotEmpty
            ? rawCallId
            : (callMap?['id'] ?? '').toString();
        final rawChatId = (payload['chat_id'] ?? '').toString();
        final chatId = rawChatId.isNotEmpty
            ? rawChatId
            : (callMap?['chat_id'] ?? '').toString();
        final joinedUserId =
            (payload['user_id'] ?? payload['accepted_by'] ?? '').toString();
        if (!_matchesCallTarget(call.id, call.chatId, callId, chatId)) {
          break;
        }
        final wasRinging = _activeCall!.status == 'ringing';
        _ringingTimeoutTimer?.cancel();
        _ringingTimeoutTimer = null;

        if (payload['call'] is Map) {
          final prevStreamers = _activeCall!.streams
              .map((s) => s.streamerId)
              .where((id) => id.isNotEmpty)
              .toSet();
          final updatedSession = CallSession.fromJson(
            Map<String, dynamic>.from(payload['call'] as Map),
          );
          _activeCall = _mergeUpdatedCallSession(
            _activeCall!,
            updatedSession.copyWith(status: 'active'),
          );
          _cleanupDroppedRemoteStreams(prevStreamers, _activeCall!);
          _syncFocusedStreamAfterRemoval(_activeCall!.streams);
          if (_activeCall!.streams.isNotEmpty) {
            if (_focusedStream == null) {
              _focusedStream = _activeCall!.streams.first;
              if (_renderersInitialized) {
                final expected = _resolveFocusedStreamMedia(_focusedStream);
                if (screenShareRenderer.srcObject != expected) {
                  screenShareRenderer.srcObject = expected;
                }
              }
            }
            for (final s in _activeCall!.streams) {
              unawaited(ensureStreamRenderer(s.streamerId));
            }
          }
        } else if (payload['participant'] is Map) {
          final p = CallParticipant.fromJson(
            Map<String, dynamic>.from(payload['participant'] as Map),
          );
          final list = [
            ..._activeCall!.participants.where((x) => x.userId != p.userId),
            p,
          ];
          _activeCall = _activeCall!.copyWith(
            status: 'active',
            participants: list,
          );
        } else {
          _activeCall = _activeCall!.copyWith(status: 'active');
        }

        if (wasRinging || _timer == null) {
          _startTimer(DateTime.now());
        }
        notifyListeners();
        if (joinedUserId.isNotEmpty && joinedUserId != _currentUserId) {
          _syncPeerConnections(forceOfferToPeerId: joinedUserId);
        } else {
          _syncPeerConnections(initiateOffers: true);
        }
        break;

      case 'call_participant_left':
        final call = _activeCall;
        if (call == null) break;
        final callMap = payload['call'] is Map ? payload['call'] as Map : null;
        final rawCallId = (payload['call_id'] ?? '').toString();
        final callId = rawCallId.isNotEmpty
            ? rawCallId
            : (callMap?['id'] ?? '').toString();
        final rawChatId = (payload['chat_id'] ?? '').toString();
        final chatId = rawChatId.isNotEmpty
            ? rawChatId
            : (callMap?['chat_id'] ?? '').toString();
        if (!_matchesCallTarget(call.id, call.chatId, callId, chatId)) break;
        final userId = (payload['user_id'] ?? payload['from_user_id'] ?? '').toString();
        if (payload['call'] is Map) {
          final prevStreamers = call.streams
              .map((s) => s.streamerId)
              .where((id) => id.isNotEmpty)
              .toSet();
          final updatedSession = CallSession.fromJson(
            Map<String, dynamic>.from(payload['call'] as Map),
          );
          final merged = _mergeUpdatedCallSession(call, updatedSession);
          _activeCall = userId.isNotEmpty
              ? merged.copyWith(
                  streams: merged.streams
                      .where((s) => s.streamerId != userId)
                      .toList(),
                )
              : merged;
          _cleanupDroppedRemoteStreams(
            prevStreamers,
            _activeCall!,
            extraStreamersToClear:
                userId.isNotEmpty ? <String>{userId} : const <String>{},
          );
        } else {
          final remainingStreams =
              call.streams.where((s) => s.streamerId != userId).toList();
          _activeCall = call.copyWith(
            participants:
                call.participants.where((p) => p.userId != userId).toList(),
            streams: remainingStreams,
          );
        }
        if (userId.isNotEmpty) {
          unawaited(_closePeerConnection(userId, clearStreamRenderer: true));
        }
        _syncFocusedStreamAfterRemoval(_activeCall!.streams);
        notifyListeners();
        break;

      case 'call_participant_updated':
      case 'call_state_changed':
      case 'call_participant_moderated':
        final call = _activeCall;
        if (call == null) break;
        final callMap = payload['call'] is Map ? payload['call'] as Map : null;
        final rawCallId = (payload['call_id'] ?? '').toString();
        final callId = rawCallId.isNotEmpty
            ? rawCallId
            : (callMap?['id'] ?? '').toString();
        final rawChatId = (payload['chat_id'] ?? '').toString();
        final chatId = rawChatId.isNotEmpty
            ? rawChatId
            : (callMap?['chat_id'] ?? '').toString();
        if (!_matchesCallTarget(call.id, call.chatId, callId, chatId)) break;

        if (payload['call'] is Map) {
          final updatedSession = CallSession.fromJson(
            Map<String, dynamic>.from(payload['call'] as Map),
          );
          final prevStreamers = call.streams
              .map((s) => s.streamerId)
              .where((id) => id.isNotEmpty)
              .toSet();
          final myId = _currentUserId;
          final effectiveCallType = call.isGroupOrCommunity
              ? (call.callType == 'stage' || updatedSession.callType == 'stage'
                  ? 'stage'
                  : 'group')
              : (updatedSession.callType.isNotEmpty
                  ? updatedSession.callType
                  : call.callType);
          final myServerP = updatedSession.participants
              .where(
                (p) =>
                    (myId != null && myId.isNotEmpty && p.userId == myId) ||
                    p.userId == 'local',
              )
              .firstOrNull;
          final rawTargetUid =
              (payload['target_user_id'] ?? '').toString().trim();
          final targetUid = rawTargetUid.isNotEmpty
              ? rawTargetUid
              : (payload['user_id'] ?? '').toString().trim();
          final targetsMe = targetUid.isNotEmpty &&
              ((myId != null && myId.isNotEmpty && targetUid == myId) ||
                  targetUid == 'local');
          final payloadIsSharing = payload['is_screen_sharing'] as bool?;
          final rawStageRoleField =
              payload['stage_role']?.toString().trim().toLowerCase();
          final rawPayloadStageRole =
              (rawStageRoleField != null && rawStageRoleField.isNotEmpty)
                  ? rawStageRoleField
                  : payload['role']?.toString().trim().toLowerCase();
          final hasPayloadStageRole =
              rawPayloadStageRole != null && rawPayloadStageRole.isNotEmpty;
          final normalizedPayloadStageRole = hasPayloadStageRole
              ? (rawPayloadStageRole == 'hand_raised'
                  ? 'listener'
                  : rawPayloadStageRole)
              : null;
          final topSrvMute = targetsMe
              ? (payload['server_mute'] ?? payload['server_muted']) as bool?
              : null;
          final topSrvDeaf = targetsMe
              ? (payload['server_deaf'] ?? payload['server_deafened']) as bool?
              : null;
          final rawTopStageRole = targetsMe ? rawPayloadStageRole : null;
          final hasTopStageRole = targetsMe && hasPayloadStageRole;
          final normalizedTopRole =
              targetsMe ? normalizedPayloadStageRole : null;
          final topHandRaised = targetsMe
              ? (payload['is_hand_raised'] ?? payload['hand_raised']) as bool?
              : null;

          if (myServerP != null || targetsMe) {
            if (topHandRaised != null) {
              _isHandRaised = topHandRaised;
            } else if (hasTopStageRole) {
              _isHandRaised = rawTopStageRole == 'hand_raised';
            } else if (myServerP != null) {
              _isHandRaised = myServerP.isHandRaised;
            }

            final effectiveSrvMute =
                topSrvMute ?? myServerP?.serverMuted ?? false;
            final effectiveSrvDeaf =
                topSrvDeaf ?? myServerP?.serverDeafened ?? false;
            final effectiveRole = normalizedTopRole ?? myServerP?.role;
            final isStageListener =
                effectiveCallType == 'stage' && effectiveRole == 'listener';
            final hadLocalMediaActive = !_isMuted || _isVideoOn;

            if (effectiveSrvMute || isStageListener) {
              _isMuted = true;
              for (final t in _localUserStream?.getAudioTracks() ?? const []) {
                t.enabled = false;
              }
              unawaited(_syncOngoingCallNotification());
            }
            if (isStageListener) {
              if (_isVideoOn || _localCameraStream != null) {
                _forceDisableLocalVideo();
              }
              if (_isScreenSharing ||
                  _activeScreenShareStartSeq != 0 ||
                  _localDisplayStream != null) {
                unawaited(stopScreenShare());
              } else {
                _clearStreamRendererForStreamer('local');
                if (myId != null && myId.isNotEmpty) {
                  _clearStreamRendererForStreamer(myId);
                }
              }
              if (hadLocalMediaActive && !call.id.startsWith('local_')) {
                unawaited(
                  CallService.updateState(
                    call.id,
                    isMuted: true,
                    isVideoOn: false,
                  ),
                );
              }
            }
            if (effectiveSrvDeaf && !_isDeafened) {
              _isDeafened = true;
              _applyDeafenedStateToRemoteAudio();
              unawaited(_syncOngoingCallNotification());
            }
          }

          var sessionToMerge = updatedSession;
          if (targetsMe &&
              (topSrvMute != null ||
                  topSrvDeaf != null ||
                  normalizedTopRole != null)) {
            sessionToMerge = updatedSession.copyWith(
              participants: updatedSession.participants.map((p) {
                if ((myId == null || p.userId != myId) && p.userId != 'local') {
                  return p;
                }
                return p.copyWith(
                  serverMuted: topSrvMute ?? p.serverMuted,
                  serverDeafened: topSrvDeaf ?? p.serverDeafened,
                  role: normalizedTopRole ?? p.role,
                  isHandRaised: _isHandRaised,
                );
              }).toList(),
            );
          }

          _activeCall = _mergeUpdatedCallSession(call, sessionToMerge);

          final isRemoteDemotedListener = !targetsMe &&
              targetUid.isNotEmpty &&
              effectiveCallType == 'stage' &&
              normalizedPayloadStageRole == 'listener';
          final isRemoteStoppedSharing =
              !targetsMe && targetUid.isNotEmpty && payloadIsSharing == false;

          if (isRemoteDemotedListener || isRemoteStoppedSharing) {
            final mergedCall = _activeCall!;
            final updatedStreams = mergedCall.streams
                .where((s) => s.streamerId != targetUid)
                .toList();
            final updatedParticipants = mergedCall.participants.map((p) {
              if (p.userId != targetUid) return p;
              if (isRemoteDemotedListener) {
                return p.copyWith(
                  role: 'listener',
                  isMuted: true,
                  isVideoOn: false,
                  isScreenSharing: false,
                );
              }
              return p.copyWith(isScreenSharing: false);
            }).toList();
            _activeCall = mergedCall.copyWith(
              participants: updatedParticipants,
              streams: updatedStreams,
            );
          }

          _cleanupDroppedRemoteStreams(
            prevStreamers,
            _activeCall!,
            extraStreamersToClear:
                (isRemoteDemotedListener || isRemoteStoppedSharing)
                    ? <String>{targetUid}
                    : const <String>{},
          );
        } else {
          final myId = _currentUserId;
          final rawTargetUid =
              (payload['target_user_id'] ?? '').toString().trim();
          final userId = rawTargetUid.isNotEmpty
              ? rawTargetUid
              : (payload['user_id'] ?? '').toString().trim();
          final targetsMe = userId.isNotEmpty &&
              ((myId != null && myId.isNotEmpty && userId == myId) ||
                  userId == 'local');
          final isSharing = payload['is_screen_sharing'] as bool?;
          final srvMute =
              (payload['server_mute'] ?? payload['server_muted']) as bool?;
          final srvDeaf =
              (payload['server_deaf'] ?? payload['server_deafened']) as bool?;
          final rawStageRoleField =
              payload['stage_role']?.toString().trim().toLowerCase();
          final rawStageRole =
              (rawStageRoleField != null && rawStageRoleField.isNotEmpty)
                  ? rawStageRoleField
                  : payload['role']?.toString().trim().toLowerCase();
          final hasStageRole = rawStageRole != null && rawStageRole.isNotEmpty;
          final normalizedStageRole = hasStageRole
              ? (rawStageRole == 'hand_raised' ? 'listener' : rawStageRole)
              : null;
          final payloadHandRaised =
              (payload['is_hand_raised'] ?? payload['hand_raised']) as bool?;
          final resolvedHandRaised = payloadHandRaised ??
              (hasStageRole ? rawStageRole == 'hand_raised' : null);
          final isStageListener =
              call.callType == 'stage' && normalizedStageRole == 'listener';

          if (targetsMe) {
            if (resolvedHandRaised != null) {
              _isHandRaised = resolvedHandRaised;
            }
            final hadLocalMediaActive = !_isMuted || _isVideoOn;
            if (srvMute == true || isStageListener) {
              _isMuted = true;
              for (final t in _localUserStream?.getAudioTracks() ?? const []) {
                t.enabled = false;
              }
              unawaited(_syncOngoingCallNotification());
            }
            if (isStageListener) {
              if (_isVideoOn || _localCameraStream != null) {
                _forceDisableLocalVideo();
              }
              if (_isScreenSharing ||
                  _activeScreenShareStartSeq != 0 ||
                  _localDisplayStream != null) {
                unawaited(stopScreenShare());
              } else {
                _clearStreamRendererForStreamer('local');
                if (myId != null && myId.isNotEmpty) {
                  _clearStreamRendererForStreamer(myId);
                }
              }
              if (hadLocalMediaActive && !call.id.startsWith('local_')) {
                unawaited(
                  CallService.updateState(
                    call.id,
                    isMuted: true,
                    isVideoOn: false,
                  ),
                );
              }
            }
            if (srvDeaf == true && !_isDeafened) {
              _isDeafened = true;
              _applyDeafenedStateToRemoteAudio();
              unawaited(_syncOngoingCallNotification());
            }
          }

          final updated = call.participants.map((p) {
            final matchesTarget = targetsMe
                ? ((myId != null && myId.isNotEmpty && p.userId == myId) ||
                    p.userId == 'local')
                : (userId.isNotEmpty && p.userId == userId);
            if (!matchesTarget) return p;
            final selfMute =
                (payload['self_mute'] ?? payload['is_muted']) as bool?;
            final selfDeaf =
                (payload['self_deaf'] ?? payload['is_deafened']) as bool?;
            final effectiveSrvMute = srvMute ?? p.serverMuted;
            final effectiveSrvDeaf = srvDeaf ?? p.serverDeafened;
            final effectiveRole = normalizedStageRole ?? p.role;
            final isDemotedListener =
                call.callType == 'stage' && effectiveRole == 'listener';
            return p.copyWith(
              isMuted: effectiveSrvMute ||
                  isDemotedListener ||
                  (selfMute ?? p.isMuted),
              isDeafened: effectiveSrvDeaf || (selfDeaf ?? p.isDeafened),
              serverMuted: srvMute,
              serverDeafened: srvDeaf,
              isVideoOn:
                  isDemotedListener ? false : payload['is_video_on'] as bool?,
              isScreenSharing: isDemotedListener
                  ? false
                  : (targetsMe ? _isScreenSharing : isSharing),
              isHandRaised: resolvedHandRaised,
              isSpeaking: payload['is_speaking'] as bool?,
              role: normalizedStageRole,
            );
          }).toList();
          final isSelfDemotedListener = targetsMe && isStageListener;
          final clearRemotePeerStream = !targetsMe &&
              userId.isNotEmpty &&
              (isSharing == false || isStageListener);
          final updatedStreams = isSelfDemotedListener
              ? call.streams
                  .where(
                    (s) =>
                        s.streamerId != 'local' &&
                        (myId == null || myId.isEmpty || s.streamerId != myId),
                  )
                  .toList()
              : (clearRemotePeerStream
                  ? call.streams.where((s) => s.streamerId != userId).toList()
                  : call.streams);
          if (clearRemotePeerStream) {
            _remoteDisplayStreams.remove(userId);
            _clearStreamRendererForStreamer(userId);
          }
          _activeCall = call.copyWith(
            participants: updated,
            streams: updatedStreams,
          );
        }
        _syncFocusedStreamAfterRemoval(_activeCall!.streams);
        notifyListeners();
        break;

      case 'call_participant_kicked':
        final call = _activeCall;
        if (call == null) break;
        final callId = (payload['call_id'] ?? '').toString();
        final chatId = (payload['chat_id'] ?? '').toString();
        if (!_matchesCallTarget(call.id, call.chatId, callId, chatId)) break;
        final kickedUserId = (payload['user_id'] ?? '').toString();
        if (kickedUserId == _currentUserId) {
          leaveCall(notifyServer: false);
        } else if (kickedUserId.isNotEmpty) {
          final remainingStreams =
              call.streams.where((s) => s.streamerId != kickedUserId).toList();
          _activeCall = call.copyWith(
            participants: call.participants.where((p) => p.userId != kickedUserId).toList(),
            streams: remainingStreams,
          );
          unawaited(
            _closePeerConnection(kickedUserId, clearStreamRenderer: true),
          );
          _syncFocusedStreamAfterRemoval(remainingStreams);
          notifyListeners();
        }
        break;

      case 'call_participant_moved':
        final call = _activeCall;
        if (call == null) break;
        final callId = (payload['call_id'] ?? '').toString();
        final rawChatId = (payload['chat_id'] ?? '').toString();
        final chatId = rawChatId.isNotEmpty
            ? rawChatId
            : (payload['from_chat_id'] ?? '').toString();
        if (!_matchesCallTarget(call.id, call.chatId, callId, chatId)) break;
        final movedUserId = (payload['user_id'] ?? '').toString();
        final targetChatId = (payload['target_chat_id'] ?? '').toString();
        if (movedUserId == _currentUserId && targetChatId.isNotEmpty) {
          final commId = call.communityId;
          final moveEpoch = _accountEpoch;
          unawaited(() async {
            await _leaveCallInternal(
              notifyServer: false,
              awaitTeardown: true,
            );
            if (_disposed ||
                moveEpoch != _accountEpoch ||
                _activeCall != null ||
                _isStartingOrTransferringCall) {
              return;
            }
            await startOrJoinCall(
              chatId: targetChatId,
              chatTitle: 'Голосовой канал',
              callType: 'group',
              communityId: commId,
            );
          }());
        } else if (movedUserId.isNotEmpty) {
          final remainingStreams =
              call.streams.where((s) => s.streamerId != movedUserId).toList();
          _activeCall = call.copyWith(
            participants: call.participants.where((p) => p.userId != movedUserId).toList(),
            streams: remainingStreams,
          );
          unawaited(
            _closePeerConnection(movedUserId, clearStreamRenderer: true),
          );
          _syncFocusedStreamAfterRemoval(remainingStreams);
          notifyListeners();
        }
        break;

      case 'call_recording_started':
        final call = _activeCall;
        if (call == null) break;
        final callId = (payload['call_id'] ?? '').toString();
        final chatId = (payload['chat_id'] ?? '').toString();
        if (!_matchesCallTarget(call.id, call.chatId, callId, chatId)) break;
        _isRecording = true;
        notifyListeners();
        break;

      case 'call_recording_stopped':
        final call = _activeCall;
        if (call == null) break;
        final callId = (payload['call_id'] ?? '').toString();
        final chatId = (payload['chat_id'] ?? '').toString();
        if (!_matchesCallTarget(call.id, call.chatId, callId, chatId)) break;
        _isRecording = false;
        notifyListeners();
        break;

      case 'call_stream_started':
      case 'call_stream_quality_updated':
      case 'call_stream_quality_changed':
        final call = _activeCall;
        if (call == null) break;
        final sMap = payload['stream'] is Map<String, dynamic>
            ? payload['stream'] as Map<String, dynamic>
            : (payload['stream'] is Map
                ? Map<String, dynamic>.from(payload['stream'] as Map)
                : payload);
        final rawCallId = (payload['call_id'] ?? '').toString();
        final callId = rawCallId.isNotEmpty
            ? rawCallId
            : (sMap['call_id'] ?? '').toString();
        final rawChatId = (payload['chat_id'] ?? '').toString();
        final chatId = rawChatId.isNotEmpty
            ? rawChatId
            : (sMap['chat_id'] ?? '').toString();
        if (!_matchesCallTarget(call.id, call.chatId, callId, chatId)) break;
        final rawParsed = CallStream.fromJson(sMap);
        final resolvedId = rawParsed.id.isNotEmpty
            ? rawParsed.id
            : (payload['stream_id'] ?? payload['id'] ?? '').toString();
        final resolvedStreamerId = rawParsed.streamerId.isNotEmpty
            ? rawParsed.streamerId
            : (payload['streamer_id'] ?? payload['user_id'] ?? '').toString();
        final parsed = rawParsed.copyWith(
          id: resolvedId.isNotEmpty ? resolvedId : null,
          streamerId:
              resolvedStreamerId.isNotEmpty ? resolvedStreamerId : null,
        );

        final isQualityUpdate =
            normalizedType == 'call_stream_quality_updated' ||
            normalizedType == 'call_stream_quality_changed';
        CallStream? existing;
        if (isQualityUpdate) {
          if (parsed.id.isNotEmpty) {
            for (final s in call.streams) {
              if (s.id == parsed.id) {
                existing = s;
                break;
              }
            }
          }
          if (existing == null && parsed.streamerId.isNotEmpty) {
            for (final s in call.streams) {
              if (s.streamerId == parsed.streamerId) {
                existing = s;
                break;
              }
            }
          }
          if (existing == null && _activeLocalStreamInfo != null) {
            final localInfo = _activeLocalStreamInfo!;
            if ((parsed.id.isNotEmpty && localInfo.id == parsed.id) ||
                (parsed.streamerId.isNotEmpty &&
                    localInfo.streamerId == parsed.streamerId)) {
              existing = localInfo;
            }
          }
        }

        final enc = sMap['encoding_config'] is Map
            ? Map<String, dynamic>.from(sMap['encoding_config'] as Map)
            : const <String, dynamic>{};
        CallStream merged;
        if (isQualityUpdate && existing != null) {
          final hasWidth = sMap.containsKey('width') ||
              enc.containsKey('width') ||
              sMap.containsKey('resolution_width');
          final hasHeight = sMap.containsKey('height') ||
              enc.containsKey('height') ||
              sMap.containsKey('resolution_height');
          final hasFps = sMap.containsKey('target_fps') ||
              enc.containsKey('target_fps') ||
              sMap.containsKey('fps');
          final hasBitrate = sMap.containsKey('max_bitrate_kbps') ||
              enc.containsKey('max_bitrate_kbps') ||
              sMap.containsKey('bitrate_kbps');
          final hasCodec = sMap.containsKey('video_codec') ||
              enc.containsKey('video_codec') ||
              sMap.containsKey('codec');
          final hasContentHint = sMap.containsKey('degradation_preference') ||
              enc.containsKey('degradation_preference') ||
              sMap.containsKey('content_hint');
          final hasSystemAudio = sMap.containsKey('has_system_audio') ||
              enc.containsKey('has_system_audio');
          merged = existing.copyWith(
            resolutionWidth: hasWidth ? parsed.resolutionWidth : null,
            resolutionHeight: hasHeight ? parsed.resolutionHeight : null,
            fps: hasFps ? parsed.fps : null,
            bitrateKbps: hasBitrate ? parsed.bitrateKbps : null,
            codec: hasCodec ? parsed.codec : null,
            contentHint: hasContentHint ? parsed.contentHint : null,
            hasSystemAudio: hasSystemAudio
                ? (sMap.containsKey('has_system_audio')
                    ? sMap['has_system_audio'] != false
                    : enc['has_system_audio'] != false)
                : null,
          );
        } else {
          merged = parsed;
          if (!sMap.containsKey('streamer_name') &&
              !sMap.containsKey('display_name') &&
              merged.streamerId.isNotEmpty) {
            final participantName = call.participants
                .where((p) => p.userId == merged.streamerId)
                .firstOrNull
                ?.displayName;
            if (participantName != null && participantName.isNotEmpty) {
              merged = merged.copyWith(streamerName: participantName);
            }
          }
        }
        if (merged.streamerId.isEmpty) break;
        if (_activeLocalStreamInfo != null &&
            _activeLocalStreamInfo!.id == merged.id) {
          _activeLocalStreamInfo = merged;
        }
        final list = [
          ...call.streams.where(
              (s) => s.id != merged.id && s.streamerId != merged.streamerId),
          merged,
        ];
        final updatedParticipants = call.participants
            .map((p) => p.userId == merged.streamerId
                ? p.copyWith(isScreenSharing: true)
                : p)
            .toList();
        _activeCall = call.copyWith(
          streams: list,
          participants: updatedParticipants,
        );
        if (_focusedStream == null || _focusedStream!.id == merged.id) {
          _focusedStream = merged;
        }
        unawaited(ensureStreamRenderer(merged.streamerId));

        // Immediately link renderer to this streamer's video stream if already received
        if (merged.streamerId == _currentUserId) {
          if (_previewOwnScreenShare && _renderersInitialized) {
            screenShareRenderer.srcObject = _localDisplayStream;
          }
        } else {
          final existingStream = _remoteDisplayStreams[merged.streamerId] ??
              (_remotePrimaryStreams[merged.streamerId]
                          ?.getVideoTracks()
                          .isNotEmpty ==
                      true
                  ? _remotePrimaryStreams[merged.streamerId]
                  : _participantRenderers[merged.streamerId]?.srcObject);
          if (existingStream != null) {
            final sRenderer = _streamRenderers[merged.streamerId];
            if (sRenderer != null) sRenderer.srcObject = existingStream;
            if (_renderersInitialized &&
                (_focusedStream == null ||
                    _focusedStream!.streamerId == merged.streamerId)) {
              screenShareRenderer.srcObject = existingStream;
            }
          }
        }
        notifyListeners();
        break;

      case 'call.stream_stopped':
      case 'call_stream_stopped':
      case 'call.stream_ended':
      case 'call_stream_ended':
        final call = _activeCall;
        if (call == null) break;
        final callId = (payload['call_id'] ?? '').toString();
        final chatId = (payload['chat_id'] ?? '').toString();
        if (!_matchesCallTarget(call.id, call.chatId, callId, chatId)) break;
        final streamId =
            (payload['stream_id'] ?? payload['id'] ?? '').toString();
        final streamerId =
            (payload['streamer_id'] ?? payload['from_user_id'] ?? '').toString();
        final hasExactStreamId = streamId.isNotEmpty && streamId != 'mine';
        var effectiveStreamerId = streamerId;
        if (effectiveStreamerId.isEmpty && hasExactStreamId) {
          for (final s in call.streams) {
            if (s.id == streamId && s.streamerId.isNotEmpty) {
              effectiveStreamerId = s.streamerId;
              break;
            }
          }
        }
        if (effectiveStreamerId.isEmpty &&
            hasExactStreamId &&
            _activeLocalStreamInfo?.id == streamId) {
          effectiveStreamerId = _activeLocalStreamInfo!.streamerId.isNotEmpty
              ? _activeLocalStreamInfo!.streamerId
              : (_currentUserId ?? 'local');
        }
        if (effectiveStreamerId.isEmpty &&
            hasExactStreamId &&
            _inFlightLocalStreamId == streamId) {
          effectiveStreamerId = _currentUserId ?? 'local';
        }
        final isSelfStreamStop =
            effectiveStreamerId == _currentUserId ||
            effectiveStreamerId == 'local';
        if (hasExactStreamId &&
            (isSelfStreamStop || effectiveStreamerId.isEmpty)) {
          _remotelyStoppedStreamIds.add(streamId);
        }
        if (isSelfStreamStop &&
            _screenShareStartInFlight &&
            (!hasExactStreamId || _inFlightLocalStreamId == streamId)) {
          _screenShareOpSeq++;
        }
        final updatedStreams = call.streams.where((s) {
          if (hasExactStreamId) {
            return s.id != streamId;
          }
          if (effectiveStreamerId.isNotEmpty &&
              s.streamerId == effectiveStreamerId) {
            return false;
          }
          return true;
        }).toList();
        final isStaleLocalStreamStop = isSelfStreamStop &&
            hasExactStreamId &&
            _activeLocalStreamInfo != null &&
            _activeLocalStreamInfo!.id != streamId;
        final shouldClearStreamer = effectiveStreamerId.isNotEmpty &&
            !isStaleLocalStreamStop &&
            !updatedStreams.any((s) => s.streamerId == effectiveStreamerId);
        final shouldTearDownLocalScreenShare = shouldClearStreamer &&
            (_isScreenSharing || _localDisplayStream != null) &&
            isSelfStreamStop &&
            (!hasExactStreamId ||
                _activeLocalStreamInfo == null ||
                _activeLocalStreamInfo!.id == streamId);
        final updatedParticipants = shouldClearStreamer
            ? call.participants
                .map((p) => p.userId == effectiveStreamerId
                    ? p.copyWith(isScreenSharing: false)
                    : p)
                .toList()
            : call.participants;
        _activeCall = call.copyWith(
          streams: updatedStreams,
          participants: updatedParticipants,
        );
        if (shouldClearStreamer) {
          _remoteDisplayStreams.remove(effectiveStreamerId);
          _clearStreamRendererForStreamer(effectiveStreamerId);
          if (isSelfStreamStop) {
            if (effectiveStreamerId != 'local') {
              _clearStreamRendererForStreamer('local');
            }
            final myId = _currentUserId;
            if (myId != null && myId.isNotEmpty && effectiveStreamerId != myId) {
              _clearStreamRendererForStreamer(myId);
            }
          }
        }
        if (shouldTearDownLocalScreenShare) {
          unawaited(stopScreenShare(notifyServer: false));
        }
        _syncFocusedStreamAfterRemoval(updatedStreams);
        notifyListeners();
        break;

      case 'call_signal':
        _handleSignalingPayload(payload);
        break;

      case 'call_whiteboard_toggled':
        final call = _activeCall;
        if (call == null) break;
        final callId = (payload['call_id'] ?? '').toString();
        final chatId = (payload['chat_id'] ?? '').toString();
        if (!_matchesCallTarget(call.id, call.chatId, callId, chatId)) break;
        final open = payload['open'] == true;
        if (_isWhiteboardOpen != open) {
          _isWhiteboardOpen = open;
          notifyListeners();
        }
        break;

      case 'call_reaction':
        final call = _activeCall;
        final callId = (payload['call_id'] ?? '').toString();
        final chatId = (payload['chat_id'] ?? '').toString();
        final emoji = (payload['emoji'] ?? '👍').toString();
        final userId = (payload['user_id'] ?? '').toString();
        // Check if this is a fallback WebRTC signaling frame
        if (emoji.startsWith('__webrtc_signal__:')) {
          if (call != null &&
              !_matchesCallTarget(call.id, call.chatId, callId, chatId)) {
            break;
          }
          if (call == null && !_isStartingOrTransferringCall) {
            break;
          }
          try {
            final encoded = emoji.substring('__webrtc_signal__:'.length);
            final decodedJson = utf8.decode(base64Decode(encoded));
            final signalMap =
                jsonDecode(decodedJson) as Map<String, dynamic>;
            signalMap.putIfAbsent('from_user_id', () => userId);
            if (callId.isNotEmpty) {
              final existingCallId = (signalMap['call_id'] ?? '').toString();
              if (existingCallId.isEmpty) {
                signalMap['call_id'] = callId;
              }
            }
            if (chatId.isNotEmpty) {
              final existingChatId = (signalMap['chat_id'] ?? '').toString();
              if (existingChatId.isEmpty) {
                signalMap['chat_id'] = chatId;
              }
            }
            _handleSignalingPayload(signalMap);
          } catch (e) {
            debugPrint('[CallStateProvider] decode signal fallback error: $e');
          }
          break;
        }
        if (call == null) break;
        if (!_matchesCallTarget(call.id, call.chatId, callId, chatId)) break;
        if (userId != _currentUserId) {
          _addFloatingReaction(userId, emoji);
        }
        break;

      case 'call_transferred_elsewhere':
        final callId = (payload['call_id'] ?? '').toString();
        final chatId = (payload['chat_id'] ?? '').toString();
        if (_activeCall != null &&
            _matchesCallTarget(
              _activeCall!.id,
              _activeCall!.chatId,
              callId,
              chatId,
            )) {
          debugPrint(
            '[CallStateProvider] Call transferred to another device, terminating locally.',
          );
          unawaited(leaveCall(notifyServer: false));
        } else if (_activeCall == null &&
            _isStartingOrTransferringCall &&
            _matchesCallTarget(
              _pendingCallId,
              _pendingChatId,
              callId,
              chatId,
            )) {
          debugPrint(
            '[CallStateProvider] Pending call transferred to another device, aborting local startup.',
          );
          _callOpSeq++;
          _isStartingOrTransferringCall = false;
          _pendingCallId = null;
          _pendingChatId = null;
          _bufferedPreJoinSignals.clear();
          unawaited(_cleanupAbortedStartMedia());
          notifyListeners();
        }
        break;

      case 'call_user_active_call_state':
        final callId = (payload['call_id'] ?? '').toString();
        final chatId = (payload['chat_id'] ?? '').toString();
        final title = (payload['title'] ?? '').toString();
        final status = (payload['status'] ?? '').toString();
        if (status == 'active' && (_activeCall == null || _activeCall!.id != callId)) {
          _otherDeviceActiveCallId = callId;
          _otherDeviceActiveChatId = chatId;
          _otherDeviceActiveChatTitle = title;
        } else if (status == 'ended' || (_activeCall != null && _activeCall!.id == callId)) {
          _otherDeviceActiveCallId = null;
          _otherDeviceActiveChatId = null;
          _otherDeviceActiveChatTitle = null;
        }
        notifyListeners();
        break;

      case 'call_peer_device_transferred':
        final call = _activeCall;
        if (call == null) break;
        final callId = (payload['call_id'] ?? '').toString();
        final chatId = (payload['chat_id'] ?? '').toString();
        if (!_matchesCallTarget(call.id, call.chatId, callId, chatId)) break;
        final peerUserId = (payload['user_id'] ?? '').toString();
        debugPrint(
          '[CallStateProvider] Peer $peerUserId transferred device, renegotiating WebRTC...',
        );
        if (peerUserId.isNotEmpty) {
          final epoch = _accountEpoch;
          final opSeq = _callOpSeq;
          final expectedCallId = call.id;
          unawaited(() async {
            await _closePeerConnection(peerUserId);
            if (_disposed ||
                epoch != _accountEpoch ||
                opSeq != _callOpSeq ||
                _activeCall?.id != expectedCallId) {
              return;
            }
            await _syncPeerConnections(forceOfferToPeerId: peerUserId);
          }());
        }
        break;

      case 'call_soundboard_played':
        final call = _activeCall;
        if (call == null) break;
        final callId = (payload['call_id'] ?? '').toString();
        final chatId = (payload['chat_id'] ?? '').toString();
        if (!_matchesCallTarget(call.id, call.chatId, callId, chatId)) break;
        final soundUrl = (payload['file_url'] ?? payload['sound_url'] ?? '').toString();
        final soundId = (payload['sound_id'] ?? '').toString();
        final vol = (payload['volume'] is num) ? (payload['volume'] as num).toDouble() : 1.0;
        unawaited(_playSoundboardClip(soundUrl, soundId: soundId, volume: vol));
        break;

      case 'call_answered_elsewhere':
        final callId = (payload['call_id'] ?? '').toString();
        final chatId = (payload['chat_id'] ?? '').toString();
        unawaited(
          NotificationService().cancelIncomingCallNotification(
            callId: callId,
            chatId: chatId,
          ),
        );
        var answeredChanged = false;
        if (_incomingCall != null &&
            _matchesCallTarget(
              _incomingCall!.id,
              _incomingCall!.chatId,
              callId,
              chatId,
            )) {
          _incomingCall = null;
          _showIncomingCallScreen = false;
          answeredChanged = true;
        }
        if (_isStartingOrTransferringCall &&
            _matchesCallTarget(
              _pendingCallId,
              _pendingChatId,
              callId,
              chatId,
            )) {
          if (_activeCall != null &&
              _matchesCallTarget(
                _activeCall!.id,
                _activeCall!.chatId,
                callId,
                chatId,
              )) {
            unawaited(leaveCall(notifyServer: false));
          } else if (_activeCall == null) {
            _callOpSeq++;
            _isStartingOrTransferringCall = false;
            _pendingCallId = null;
            _pendingChatId = null;
            _bufferedPreJoinSignals.clear();
            unawaited(_cleanupAbortedStartMedia());
            answeredChanged = true;
          }
        }
        if (answeredChanged) {
          notifyListeners();
        }
        break;

      case 'call_ended':
        final callId = (payload['call_id'] ?? payload['id'] ?? '').toString();
        final chatId = (payload['chat_id'] ?? '').toString();
        final reason = (payload['reason'] ?? '').toString();
        final fromPeerId =
            (payload['from_user_id'] ?? payload['user_id'] ?? '').toString();
        unawaited(
          NotificationService().cancelIncomingCallNotification(
            callId: callId,
            chatId: chatId,
          ),
        );
        if (_activeCall != null &&
            _matchesCallTarget(
              _activeCall!.id,
              _activeCall!.chatId,
              callId,
              chatId,
            )) {
          // If this is a group or community call and a peer sent a client-side relay
          // (no server end reason), only remove that peer instead of ending the call!
          if (_activeCall!.isGroupOrCommunity &&
              reason.isEmpty &&
              fromPeerId.isNotEmpty) {
            final remainingStreams = _activeCall!.streams
                .where((s) => s.streamerId != fromPeerId)
                .toList();
            _activeCall = _activeCall!.copyWith(
              participants: _activeCall!.participants
                  .where((p) => p.userId != fromPeerId)
                  .toList(),
              streams: remainingStreams,
            );
            unawaited(
              _closePeerConnection(fromPeerId, clearStreamRenderer: true),
            );
            _syncFocusedStreamAfterRemoval(remainingStreams);
            notifyListeners();
            break;
          }
          leaveCall(notifyServer: false);
        } else if (_activeCall == null &&
            _isStartingOrTransferringCall &&
            _matchesCallTarget(
              _pendingCallId,
              _pendingChatId,
              callId,
              chatId,
            )) {
          _callOpSeq++;
          _isStartingOrTransferringCall = false;
          _pendingCallId = null;
          _pendingChatId = null;
          _bufferedPreJoinSignals.clear();
          unawaited(_cleanupAbortedStartMedia());
          notifyListeners();
        }
        if (_incomingCall != null &&
            _matchesCallTarget(
              _incomingCall!.id,
              _incomingCall!.chatId,
              callId,
              chatId,
            )) {
          final missedSession = _incomingCall!;
          _incomingCall = null;
          _showIncomingCallScreen = false;
          notifyListeners();
          if (reason != 'declined' &&
              reason != 'answered_elsewhere' &&
              missedSession.initiatorId != _currentUserId) {
            final callerPeer = missedSession.participants
                .where((p) => p.userId == missedSession.initiatorId)
                .firstOrNull;
            final callerName = callerPeer?.displayName.isNotEmpty == true
                ? callerPeer!.displayName
                : (missedSession.title.isNotEmpty
                    ? missedSession.title
                    : 'Собеседник');
            final missedCallerId = missedSession.initiatorId.trim();
            final resolvedMissedCallerName =
                ContactsService.shouldResolveUserIdentity(missedCallerId)
                    ? ContactsService.resolvePeerName(
                        missedCallerId,
                        callerName,
                      )
                    : callerName;
            unawaited(
              NotificationService().showMissedCallNotification(
                callId: missedSession.id,
                chatId: missedSession.chatId,
                callerId: missedCallerId,
                callerName: resolvedMissedCallerName,
                isVideo: missedSession.isVideo,
                isGroup:
                    missedSession.callType == 'group' ||
                    missedSession.callType == 'stage',
              ),
            );
          }
        }
        break;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _accountEpoch++;
    _callOpSeq++;
    _screenShareOpSeq++;
    _activeScreenShareStartSeq = 0;
    _inFlightLocalStreamId = null;
    _screenShareQualitySeq++;
    _deferredOrphanStreamIds.clear();
    _remotelyStoppedStreamIds.clear();
    _bufferedPreJoinSignals.clear();
    _isStartingOrTransferringCall = false;
    _pendingCallId = null;
    _pendingChatId = null;
    _pendingOpenCallScreenSession = null;
    if (identical(activeInstance, this)) {
      activeInstance = null;
    }
    ContactsService.revisionNotifier.removeListener(_onContactsRevisionChanged);
    _wsSubscription?.cancel();
    _ringingTimeoutTimer?.cancel();
    _timer?.cancel();
    final camStream = _localCameraStream;
    final userStream = _localUserStream;
    final displayStream = _localDisplayStream;
    _localCameraStream = null;
    _localUserStream = null;
    _localDisplayStream = null;
    if (camStream != null) {
      unawaited(_disposeMediaStreamSafely(camStream));
    }
    if (userStream != null) {
      unawaited(_disposeMediaStreamSafely(userStream));
    }
    if (displayStream != null) {
      unawaited(_disposeMediaStreamSafely(displayStream));
    }
    final soundboardPlayer = _soundboardPlayer;
    _soundboardPlayer = null;
    if (soundboardPlayer != null) {
      unawaited(soundboardPlayer.dispose().catchError((_) {}));
    }
    final streamRenderersToDispose = _streamRenderers.values.toList();
    _streamRenderers.clear();
    _streamRendererFutures.clear();
    _notifyingStreamRendererFutures.clear();
    for (final r in streamRenderersToDispose) {
      unawaited(_disposeRendererSafely(r));
    }
    unawaited(_closeAllPeerConnections());
    if (_rendererInitFuture == null) {
      _disposeCoreRenderers();
    } else {
      _renderersInitialized = false;
    }
    super.dispose();
  }
}
