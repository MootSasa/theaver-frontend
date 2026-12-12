import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../config/app_config.dart';
import 'auth_service.dart';
import 'avatar_sync_service.dart';
import 'account_manager.dart';
import 'media_cache_manager.dart';
import 'network_usage_service.dart';

/// Event types for WebSocket messages
enum WebSocketEventType {
  connected,
  newMessage,
  newAlbum,
  newChat,
  chatUpdate,
  userStatus,
  typing,
  messageRead,
  userOnline,
  userOffline,
  pong,
  unreadCountUpdated,
  sessionTerminated,
  messageEdited,
  messageDeleted,
  messageReactionUpdated,
  userAvatarUpdated,
  userAppearanceUpdated,
  draftUpdated,
  emojiInteraction,
  appUpdateAvailable,
  messageListened,
  messagePinned,
  messageUnpinned,
  callbackQueryAnswer,
  callEvent,
  chatArchiveUpdated,
  messageViewsUpdated,
  postCommentsUpdated,
  chatSettingsUpdated,
  memberUpdated,
  chatDeleted,
  scheduledMessagesUpdated,
  joinRequestsUpdated,
  chatUnreadMarked,
  messageBurned,
  chatAutoDeleteUpdated,
  chatAppearanceUpdated,
  screenshotTaken,
  forumTopicUpdated,
  unreadBadgesUpdated,
  contactUpdated,
  contactDeleted,
  chatHistoryCleared,
  memberJoined,
  notificationSettingsUpdated,
  campaignUpdated,
  chatEffectsUpdated,
  chatPinned,
  foldersUpdated,
  userProfileUpdated,
  userBlocked,
  userUnblocked,
  rpcResult,
  rpcError,
  unknown,
}

/// Exception thrown when a WebSocket RPC call returns an rpc_error or fails.
class WsRpcException implements Exception {
  final int statusCode;
  final String errorCode;
  final String description;
  final int? retryAfter;

  const WsRpcException({
    required this.statusCode,
    required this.errorCode,
    required this.description,
    this.retryAfter,
  });

  @override
  String toString() =>
      'WsRpcException($statusCode $errorCode: $description${retryAfter != null ? ', retryAfter=${retryAfter}s' : ''})';
}

/// WebSocket event data
class WebSocketEvent {
  final WebSocketEventType type;
  final String rawType;
  final Map<String, dynamic> data;
  final int timestamp;

  WebSocketEvent({
    required this.type,
    this.rawType = '',
    required this.data,
    required this.timestamp,
  });

  factory WebSocketEvent.fromJson(Map<String, dynamic> json) {
    final rawTypeStr = json['type']?.toString() ?? '';
    final parsedType = _parseEventType(rawTypeStr);
    final rawData = json['data'];
    Map<String, dynamic> eventData;
    if (rawData is Map<String, dynamic>) {
      eventData = Map<String, dynamic>.from(rawData);
    } else if (rawData is Map) {
      eventData = Map<String, dynamic>.from(rawData);
    } else if (parsedType == WebSocketEventType.rpcResult ||
        parsedType == WebSocketEventType.rpcError) {
      eventData = Map<String, dynamic>.from(json);
    } else {
      eventData = <String, dynamic>{};
    }
    if (rawTypeStr.isNotEmpty) {
      eventData['__raw_type'] = rawTypeStr;
      eventData.putIfAbsent('type', () => rawTypeStr);
    }
    return WebSocketEvent(
      type: parsedType,
      rawType: rawTypeStr,
      data: eventData,
      timestamp: json['timestamp'] as int? ?? DateTime.now().millisecondsSinceEpoch,
    );
  }

  static WebSocketEventType _parseEventType(String? type) {
    if (type != null &&
        (type.startsWith('call.') ||
            type.startsWith('call_') ||
            type.startsWith('community.'))) {
      return WebSocketEventType.callEvent;
    }
    switch (type) {
      case 'connected':
        return WebSocketEventType.connected;
      case 'new_message':
        return WebSocketEventType.newMessage;
      case 'new_album':
        return WebSocketEventType.newAlbum;
      case 'new_chat':
        return WebSocketEventType.newChat;
      case 'chat_update':
        return WebSocketEventType.chatUpdate;
      case 'user_status':
        return WebSocketEventType.userStatus;
      case 'typing':
        return WebSocketEventType.typing;
      case 'message_read':
        return WebSocketEventType.messageRead;
      case 'user_online':
        return WebSocketEventType.userOnline;
      case 'user_offline':
        return WebSocketEventType.userOffline;
      case 'pong':
        return WebSocketEventType.pong;
      case 'unread_count_updated':
        return WebSocketEventType.unreadCountUpdated;
      case 'session_terminated':
        return WebSocketEventType.sessionTerminated;
      case 'message_edited':
        return WebSocketEventType.messageEdited;
      case 'message_deleted':
      case 'delete_message':
        return WebSocketEventType.messageDeleted;
      case 'message_reaction_updated':
        return WebSocketEventType.messageReactionUpdated;
      case 'user_avatar_updated':
        return WebSocketEventType.userAvatarUpdated;
      case 'user_appearance_updated':
        return WebSocketEventType.userAppearanceUpdated;
      case 'draft_updated':
        return WebSocketEventType.draftUpdated;
      case 'emoji_interaction':
        return WebSocketEventType.emojiInteraction;
      case 'app_update_available':
        return WebSocketEventType.appUpdateAvailable;
      case 'campaign_updated':
        return WebSocketEventType.campaignUpdated;
      case 'chat_effects_updated':
        return WebSocketEventType.chatEffectsUpdated;
      case 'message_listened':
        return WebSocketEventType.messageListened;
      case 'message_pinned':
        return WebSocketEventType.messagePinned;
      case 'message_unpinned':
        return WebSocketEventType.messageUnpinned;
      case 'callback_query_answer':
        return WebSocketEventType.callbackQueryAnswer;
      case 'chat_archive_updated':
        return WebSocketEventType.chatArchiveUpdated;
      case 'message_views_updated':
        return WebSocketEventType.messageViewsUpdated;
      case 'post_comments_updated':
        return WebSocketEventType.postCommentsUpdated;
      case 'chat_settings_updated':
        return WebSocketEventType.chatSettingsUpdated;
      case 'member_updated':
        return WebSocketEventType.memberUpdated;
      case 'chat_deleted':
        return WebSocketEventType.chatDeleted;
      case 'scheduled_messages_updated':
        return WebSocketEventType.scheduledMessagesUpdated;
      case 'join_requests_updated':
        return WebSocketEventType.joinRequestsUpdated;
      case 'chat_unread_marked':
        return WebSocketEventType.chatUnreadMarked;
      case 'message_burned':
        return WebSocketEventType.messageBurned;
      case 'chat_auto_delete_updated':
        return WebSocketEventType.chatAutoDeleteUpdated;
      case 'chat_appearance_updated':
        return WebSocketEventType.chatAppearanceUpdated;
      case 'screenshot_taken':
        return WebSocketEventType.screenshotTaken;
      case 'forum_topic_updated':
        return WebSocketEventType.forumTopicUpdated;
      case 'unread_badges_updated':
        return WebSocketEventType.unreadBadgesUpdated;
      case 'contact_updated':
        return WebSocketEventType.contactUpdated;
      case 'contact_deleted':
        return WebSocketEventType.contactDeleted;
      case 'history_cleared':
      case 'chat_history_cleared':
        return WebSocketEventType.chatHistoryCleared;
      case 'member_joined':
        return WebSocketEventType.memberJoined;
      case 'notification_settings_updated':
        return WebSocketEventType.notificationSettingsUpdated;
      case 'chat_pinned':
        return WebSocketEventType.chatPinned;
      case 'folders_updated':
        return WebSocketEventType.foldersUpdated;
      case 'user_profile_updated':
        return WebSocketEventType.userProfileUpdated;
      case 'user_blocked':
        return WebSocketEventType.userBlocked;
      case 'user_unblocked':
        return WebSocketEventType.userUnblocked;
      case 'rpc_result':
        return WebSocketEventType.rpcResult;
      case 'rpc_error':
        return WebSocketEventType.rpcError;
      default:
        return WebSocketEventType.unknown;
    }
  }
}

/// Callback types for WebSocket events
typedef WebSocketEventCallback = void Function(WebSocketEvent event);

/// WebSocketService manages WebSocket connection for real-time updates
class WebSocketService {
  static final WebSocketService _instance = WebSocketService._internal();
  factory WebSocketService() => _instance;
  WebSocketService._internal();

  WebSocketChannel? _channel;
  bool _isConnected = false;
  final ValueNotifier<bool> isConnectedNotifier = ValueNotifier<bool>(false);
  bool _isConnecting = false;
  int _connectionGeneration = 0;
  Timer? _reconnectTimer;
  Timer? _pingTimer;
  Timer? _pongTimeoutTimer;
  Timer? _onlineRefreshTimer;
  int _reconnectAttempts = 0;
  static const int _maxReconnectAttempts = 100; // Практически без лимита
  static const Duration _reconnectDelay = Duration(seconds: 3);
  static const Duration _pingInterval = Duration(seconds: 20);
  static const Duration _pongTimeout = Duration(seconds: 12);
  static const Duration _onlineRefreshInterval = Duration(hours: 12);
  StreamSubscription? _streamSubscription;
  bool _isSessionTerminated = false;
  bool _isKeepAliveEnabled = false;
  bool get isKeepAliveEnabled => _isKeepAliveEnabled;

  /// Initialize KeepAlive background service based on saved settings
  Future<void> initKeepAlive() async {
    if (kIsWeb) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      _isKeepAliveEnabled = prefs.getBool('bg_connection_enabled') ?? false;
      if (_isKeepAliveEnabled && Platform.isAndroid) {
        const channel = MethodChannel('app.theaver.messenger/push_detector');
        await channel.invokeMethod('startKeepAliveService');
      }
    } catch (_) {}
  }

  /// Enable or disable KeepAlive background service (for VPN / background connection)
  Future<void> setKeepAliveEnabled(bool enabled) async {
    _isKeepAliveEnabled = enabled;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('bg_connection_enabled', enabled);
    } catch (_) {}

    if (!kIsWeb && Platform.isAndroid) {
      try {
        const channel = MethodChannel('app.theaver.messenger/push_detector');
        if (enabled) {
          await channel.invokeMethod('startKeepAliveService');
          await channel.invokeMethod('requestIgnoreBatteryOptimizations');
        } else {
          await channel.invokeMethod('stopKeepAliveService');
        }
      } catch (e) {
        debugPrint('WebSocket: error setting KeepAlive service: $e');
      }
    }

    if (enabled) {
      if (!_isConnected && !_isConnecting) {
        tryReconnect();
      }
    }
  }

  void _setConnected(bool connected) {
    _isConnected = connected;
    if (isConnectedNotifier.value != connected) {
      isConnectedNotifier.value = connected;
    }
  }

  final StreamController<WebSocketEvent> _eventController = 
      StreamController<WebSocketEvent>.broadcast();
  Stream<WebSocketEvent> get eventStream => _eventController.stream;

  bool? _forcedConnectedForTesting;

  @visibleForTesting
  void emitForTesting(WebSocketEvent event) => _eventController.add(event);

  @visibleForTesting
  void setConnectedForTesting(bool? connected) {
    _forcedConnectedForTesting = connected;
    if (connected != null) {
      _reconnectTimer?.cancel();
      _reconnectTimer = null;
      _pingTimer?.cancel();
      _pingTimer = null;
      _pongTimeoutTimer?.cancel();
      _pongTimeoutTimer = null;
      _onlineRefreshTimer?.cancel();
      _onlineRefreshTimer = null;
      _isConnecting = false;
      _connectingUserId = null;
      _setConnected(connected);
      if (connected) {
        _eventController.add(
          WebSocketEvent(
            type: WebSocketEventType.connected,
            rawType: 'connected',
            data: const {},
            timestamp: 0,
          ),
        );
      }
    }
  }

  final Map<WebSocketEventType, List<WebSocketEventCallback>> _callbacks = {};

  String? _currentUserId;
  String? _connectingUserId;
  String? _activeChatId;
  List<String> _activeChatIds = const <String>[];
  String _appState = 'foreground';
  bool _pushAvailable = false;
  bool _isIdle = false;

  static String? extractDeviceIdFromJwt(String? jwt) {
    if (jwt == null || jwt.isEmpty) return null;
    try {
      final parts = jwt.split('.');
      if (parts.length != 3) return null;
      final normalized = base64Url.normalize(parts[1]);
      final decoded = utf8.decode(base64Url.decode(normalized));
      final map = jsonDecode(decoded);
      if (map is Map) {
        final devId = map['device_id']?.toString().trim();
        if (devId != null && devId.isNotEmpty) return devId;
      }
    } catch (_) {}
    return null;
  }

  /// Update current user ID (call when switching accounts)
  Future<void> updateUserId(String? userId) async {
    final wasTerminated = _isSessionTerminated;
    _isSessionTerminated = false;
    final normalized = (userId != null && userId.isNotEmpty) ? userId : null;
    if (normalized == null) {
      if (_currentUserId != null ||
          _connectingUserId != null ||
          _isConnected ||
          _isConnecting) {
        debugPrint('WebSocket: Clearing user ID (was $_currentUserId)');
        disconnect();
      }
      return;
    }

    if (!wasTerminated &&
        ((_currentUserId == normalized && _isConnected) ||
            (_connectingUserId == normalized && _isConnecting))) {
      return;
    }

    debugPrint('WebSocket: Updating user ID from $_currentUserId to $normalized');
    disconnect();
    _connectingUserId = normalized;
    await connect();
  }

  /// Connect to WebSocket server
  Future<bool> connect() async {
    if (_forcedConnectedForTesting != null) {
      final forced = _forcedConnectedForTesting!;
      if (forced) {
        _currentUserId = _connectingUserId ?? _currentUserId;
      }
      _connectingUserId = null;
      _setConnected(forced);
      if (forced) {
        _eventController.add(
          WebSocketEvent(
            type: WebSocketEventType.connected,
            rawType: 'connected',
            data: const {},
            timestamp: 0,
          ),
        );
      }
      return forced;
    }

    if (_isSessionTerminated) {
      debugPrint('WebSocket: Session was terminated, connect() skipped');
      return false;
    }

    if (_isConnected || _isConnecting) {
      debugPrint('WebSocket: Already connected or connecting');
      return _isConnected;
    }

    _isConnecting = true;
    final gen = ++_connectionGeneration;
    WebSocketChannel? localChannel;

    try {
      // Get auth token
      final token = await AuthService.getToken();
      if (gen != _connectionGeneration) return false;
      if (token == null || token.isEmpty) {
        debugPrint('WebSocket: No auth token available');
        _isConnecting = false;
        _connectingUserId = null;
        return false;
      }

      // Get current user ID
      final resolvedUserId = await AuthService.getUserId();
      if (gen != _connectionGeneration) return false;
      if (resolvedUserId == null) {
        debugPrint('WebSocket: No user ID available');
        _isConnecting = false;
        _connectingUserId = null;
        return false;
      }
      _connectingUserId = resolvedUserId;

      // Build WebSocket URL with token AND canonical device_id (JWT claim first,
      // matching NotificationService push-token registration).
      final accountManager = AccountManager();
      var deviceId = extractDeviceIdFromJwt(token) ?? accountManager.currentDeviceId;
      if (deviceId == null || deviceId.isEmpty) {
        try {
          final prefs = await SharedPreferences.getInstance();
          if (gen != _connectionGeneration) return false;
          deviceId = prefs.getString('current_device_id') ?? prefs.getString('device_id');
        } catch (_) {}
      }
      var wsUrl = '${AppConfig.wsUrl}?token=$token';
      if (deviceId != null && deviceId.isNotEmpty) {
        wsUrl += '&device_id=${Uri.encodeComponent(deviceId)}';
      }
      debugPrint('WebSocket: Connecting to $wsUrl');

      localChannel = WebSocketChannel.connect(
        Uri.parse(wsUrl),
      );

      // Wait for connection
      await localChannel.ready;
      if (gen != _connectionGeneration) {
        try {
          localChannel.sink.close(1000);
        } catch (_) {}
        return false;
      }

      _currentUserId = resolvedUserId;
      _connectingUserId = null;
      _channel = localChannel;
      _setConnected(true);
      _isConnecting = false;
      _reconnectAttempts = 0;

      debugPrint('WebSocket: Connected successfully');

      // Start listening for messages
      _listenForMessages(gen);

      // Start ping timer
      _startPingTimer();

      // Start online token refresh timer
      _startOnlineRefreshTimer();

      // Re-send app state + open chat so the server knows whether this device
      // renders notifications itself (foreground) or needs a push (background).
      _sendClientStateNow();

      // Trigger pending avatar upload if any
      if (_currentUserId != null) {
        AvatarSyncService().syncPendingAvatar(_currentUserId!);
      }

      // Notify connection established
      _eventController.add(WebSocketEvent(
        type: WebSocketEventType.connected,
        data: {'user_id': _currentUserId},
        timestamp: DateTime.now().millisecondsSinceEpoch,
      ));

      return true;
    } catch (e) {
      try {
        localChannel?.sink.close(1000);
      } catch (_) {}
      if (gen != _connectionGeneration) {
        return false;
      }
      debugPrint('WebSocket: Connection error: $e');
      _setConnected(false);
      _isConnecting = false;
      _connectingUserId = null;

      final isAuthError = e.toString().contains('401') ||
          e.toString().toLowerCase().contains('unauthorized');
      if (isAuthError) {
        debugPrint('WebSocket: Authentication error (401). Attempting token refresh...');
        final refreshed = await AuthService.refreshToken();
        if (gen != _connectionGeneration) return false;
        if (refreshed && !_isSessionTerminated) {
          debugPrint('WebSocket: Token refreshed after 401, reconnecting...');
          return await connect();
        } else {
          debugPrint('WebSocket: Token refresh failed or session expired. Logging out.');
          _isSessionTerminated = true;
          _reconnectTimer?.cancel();
          await AuthService.handleRemoteSessionTerminated(reason: 'session_expired');
          return false;
        }
      }

      if (!_isSessionTerminated) {
        _scheduleReconnect();
      }
      return false;
    }
  }

  final Map<String, Completer<Map<String, dynamic>>> _pendingRpcs = {};
  int _rpcSeq = 0;

  void _failAllPendingRpcs(String reason) {
    if (_pendingRpcs.isEmpty) return;
    final pending = List<Completer<Map<String, dynamic>>>.from(_pendingRpcs.values);
    _pendingRpcs.clear();
    for (final c in pending) {
      if (!c.isCompleted) {
        c.completeError(
          WsRpcException(
            statusCode: 503,
            errorCode: 'WS_DISCONNECTED',
            description: reason,
          ),
        );
      }
    }
  }

  /// Disconnect from WebSocket server
  void disconnect() {
    debugPrint('WebSocket: Disconnecting');
    _connectionGeneration++;
    _failAllPendingRpcs('WebSocket disconnected');
    _pingTimer?.cancel();
    _pingTimer = null;
    _pongTimeoutTimer?.cancel();
    _pongTimeoutTimer = null;
    _onlineRefreshTimer?.cancel();
    _onlineRefreshTimer = null;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;

    // Cancel stream subscription to prevent leaks on reconnect
    _streamSubscription?.cancel();
    _streamSubscription = null;

    // Use 1000 (normal closure) instead of status.goingAway (1001)
    // to avoid "Invalid argument: 1001" error
    try {
      _channel?.sink.close(1000);
    } catch (_) {}
    _channel = null;
    _setConnected(false);
    _isConnecting = false;
    _currentUserId = null;
    _connectingUserId = null;
  }

  /// Reconnect to WebSocket server
  Future<void> reconnect() async {
    disconnect();
    await connect();
  }

  /// Listen for incoming messages
  void _listenForMessages(int generation) {
    // Cancel previous subscription to prevent duplicate listeners on reconnect
    _streamSubscription?.cancel();
    _streamSubscription = null;

    _streamSubscription = _channel?.stream.listen(
      (message) {
        if (generation != _connectionGeneration) return;
        _handleMessage(message);
      },
      onError: (error) {
        if (generation != _connectionGeneration) return;
        debugPrint('WebSocket: Stream error: $error');
        _setConnected(false);
        _failAllPendingRpcs('WebSocket stream error');
        if (!_isSessionTerminated) {
          _scheduleReconnect();
        }
      },
      onDone: () {
        if (generation != _connectionGeneration) return;
        debugPrint('WebSocket: Stream closed. CloseCode: ${_channel?.closeCode}');
        _setConnected(false);
        _failAllPendingRpcs('WebSocket stream closed');
        if (_channel?.closeCode == 4001 || _isSessionTerminated) {
          _isSessionTerminated = true;
          _reconnectTimer?.cancel();
          AuthService.handleRemoteSessionTerminated(reason: 'Session terminated');
        } else {
          _scheduleReconnect();
        }
      },
    );
  }

  /// Handle incoming message
  void _handleMessage(dynamic message) {
    // Any inbound frame confirms the socket is alive; reset the pong watchdog.
    _pongTimeoutTimer?.cancel();
    _pongTimeoutTimer = null;
    try {
      final rawMessage = message as String;
      NetworkUsageService.instance.recordTransfer(
        transport: NetworkTransport.fromNetworkType(
          MediaCacheManager.instance.currentNetworkType,
        ),
        category: TrafficCategory.messages,
        receivedBytes: utf8.encode(rawMessage).length,
      );
      final json = jsonDecode(rawMessage) as Map<String, dynamic>;
      final rawType = json['type'] as String?;

      if (rawType == 'rpc_result' || rawType == 'rpc_error') {
        final reqId = json['req_id']?.toString() ??
            (json['data'] is Map ? json['data']['req_id']?.toString() : null);
        if (reqId != null && _pendingRpcs.containsKey(reqId)) {
          final completer = _pendingRpcs.remove(reqId)!;
          if (!completer.isCompleted) {
            if (rawType == 'rpc_result' && json['ok'] != false) {
              final res = json['result'];
              if (res is Map<String, dynamic>) {
                completer.complete(res);
              } else if (res is Map) {
                completer.complete(Map<String, dynamic>.from(res));
              } else {
                completer.complete({'result': res});
              }
            } else {
              final statusCode = json['error_code'] is int
                  ? json['error_code'] as int
                  : (int.tryParse(json['error_code']?.toString() ?? '') ?? 400);
              final errorCode = json['error']?.toString() ?? 'RPC_ERROR';
              final description = json['description']?.toString() ??
                  json['message']?.toString() ??
                  errorCode;
              int? retryAfter;
              if (json['parameters'] is Map) {
                final ra = json['parameters']['retry_after'];
                if (ra is int) {
                  retryAfter = ra;
                } else if (ra != null) {
                  retryAfter = int.tryParse(ra.toString());
                }
              }
              completer.completeError(
                WsRpcException(
                  statusCode: statusCode,
                  errorCode: errorCode,
                  description: description,
                  retryAfter: retryAfter,
                ),
              );
            }
          }
        }
      }

      final event = WebSocketEvent.fromJson(json);
      
      debugPrint('WebSocket: Received event: ${event.type}');

      if (event.type == WebSocketEventType.sessionTerminated) {
        debugPrint('WebSocket: Remote session termination received. Logging out immediately.');
        _isSessionTerminated = true;
        _reconnectTimer?.cancel();
        disconnect();
        AuthService.handleRemoteSessionTerminated(
          reason: event.data['reason']?.toString(),
        );
        return;
      }
      
      // Add to stream
      _eventController.add(event);
      
      // Call registered callbacks
      _callCallbacks(event);
    } catch (e) {
      debugPrint('WebSocket: Error parsing message: $e');
    }
  }

  /// Call registered callbacks for event type
  void _callCallbacks(WebSocketEvent event) {
    final callbacks = _callbacks[event.type];
    if (callbacks != null) {
      for (final callback in callbacks) {
        try {
          callback(event);
        } catch (e) {
          debugPrint('WebSocket: Callback error: $e');
        }
      }
    }
  }

  /// Schedule reconnection attempt
  void _scheduleReconnect() {
    if (_forcedConnectedForTesting != null) return;
    if (_reconnectAttempts >= _maxReconnectAttempts) {
      debugPrint('WebSocket: Max reconnect attempts reached — will retry on app resume');
      return;
    }

    _reconnectTimer?.cancel();
    _reconnectAttempts++;
    
    // Cap delay at 30 seconds to avoid excessively long waits
    final delaySeconds = (_reconnectDelay.inSeconds * _reconnectAttempts).clamp(1, 30);
    final delay = Duration(seconds: delaySeconds);
    debugPrint('WebSocket: Reconnecting in ${delay.inSeconds} seconds (attempt $_reconnectAttempts)');
    
    _reconnectTimer = Timer(delay, () {
      connect();
    });
  }

  /// Try to reconnect (called when app comes to foreground or needs manual reconnect)
  Future<void> tryReconnect() async {
    if (_forcedConnectedForTesting != null) {
      _setConnected(_forcedConnectedForTesting!);
      return;
    }
    _reconnectAttempts = 0; // Reset attempt counter for fresh try
    if (!_isConnected && !_isConnecting) {
      await connect();
    }
  }

  /// Start ping timer to keep connection alive
  void _startPingTimer() {
    _pingTimer?.cancel();
    final interval = _isKeepAliveEnabled ? const Duration(seconds: 25) : _pingInterval;
    _pingTimer = Timer.periodic(interval, (_) {
      sendPing();
    });
  }

  /// Start periodic token refresh timer while connected online
  void _startOnlineRefreshTimer() {
    _onlineRefreshTimer?.cancel();
    _onlineRefreshTimer = Timer.periodic(_onlineRefreshInterval, (_) {
      if (_isConnected) {
        AuthService.refreshToken();
      }
    });
    // Trigger a refresh check when starting online session
    AuthService.refreshToken();
  }

  /// Send ping message and arm a 15-second pong watchdog to detect half-open TCP sockets.
  void sendPing() {
    if (!_isConnected || _channel == null) return;
    
    try {
      sendMessage('ping', {});
      _pongTimeoutTimer ??= Timer(_pongTimeout, _handlePongTimeout);
    } catch (e) {
      debugPrint('WebSocket: Error sending ping: $e');
    }
  }

  void _handlePongTimeout() {
    _pongTimeoutTimer = null;
    if (!_isConnected || _forcedConnectedForTesting != null) return;
    debugPrint('WebSocket: Pong watchdog timed out after ${_pongTimeout.inSeconds}s — forcing reconnect');
    _pingTimer?.cancel();
    _pingTimer = null;
    _streamSubscription?.cancel();
    _streamSubscription = null;
    try {
      _channel?.sink.close(1000);
    } catch (_) {}
    _channel = null;
    _setConnected(false);
    _failAllPendingRpcs('WebSocket pong timeout');
    if (!_isSessionTerminated) {
      _scheduleReconnect();
    }
  }

  /// Send message to server
  void sendMessage(String type, Map<String, dynamic> data, {String? reqId}) {
    if (!_isConnected || _channel == null) {
      debugPrint('WebSocket: Cannot send message - not connected');
      return;
    }

    final payload = <String, dynamic>{
      'type': type,
      'data': data,
    };
    if (reqId != null && reqId.isNotEmpty) {
      payload['req_id'] = reqId;
    }

    final encoded = jsonEncode(payload);
    NetworkUsageService.instance.recordTransfer(
      transport: NetworkTransport.fromNetworkType(
        MediaCacheManager.instance.currentNetworkType,
      ),
      category: TrafficCategory.messages,
      sentBytes: utf8.encode(encoded).length,
    );
    _channel!.sink.add(encoded);
  }

  /// Send a bidirectional WebSocket RPC call and wait for `rpc_result` / `rpc_error`.
  /// Throws [WsRpcException] on server error, disconnect, or timeout.
  Future<Map<String, dynamic>> sendRpc(
    String type,
    Map<String, dynamic> data, {
    Duration timeout = const Duration(seconds: 6),
  }) async {
    if (!_isConnected || _channel == null) {
      throw const WsRpcException(
        statusCode: 503,
        errorCode: 'WS_NOT_CONNECTED',
        description: 'WebSocket is not connected',
      );
    }

    _rpcSeq++;
    final reqId = 'rpc_${DateTime.now().millisecondsSinceEpoch}_$_rpcSeq';
    final completer = Completer<Map<String, dynamic>>();
    _pendingRpcs[reqId] = completer;

    try {
      sendMessage(type, {...data, 'req_id': reqId}, reqId: reqId);
    } catch (e) {
      _pendingRpcs.remove(reqId);
      throw WsRpcException(
        statusCode: 503,
        errorCode: 'WS_SEND_FAILED',
        description: e.toString(),
      );
    }

    return completer.future.timeout(
      timeout,
      onTimeout: () {
        _pendingRpcs.remove(reqId);
        throw const WsRpcException(
          statusCode: 504,
          errorCode: 'WS_RPC_TIMEOUT',
          description: 'WebSocket RPC timed out',
        );
      },
    );
  }

  /// Send typing or recording indicator ('typing', 'record_voice', 'record_round', 'stop')
  void sendTypingIndicator(
    String chatId, {
    bool isTyping = true,
    String action = 'typing',
  }) {
    sendMessage('typing', {
      'chat_id': chatId,
      'is_typing': isTyping,
      'action': isTyping ? action : 'stop',
    });
  }

  /// Send animated emoji interaction (tap playback or watching acknowledgement) to chat participants
  void sendEmojiInteraction(
    String chatId, {
    required String messageId,
    required String emoji,
    String action = 'tap',
  }) {
    sendMessage('emoji_interaction', {
      'chat_id': chatId,
      'message_id': messageId,
      'emoji': emoji,
      'action': action,
    });
  }

  /// Send message read event
  void sendMessageRead(String chatId, {int markedCount = 0}) {
    sendMessage('message_read', {
      'chat_id': chatId,
      'marked_count': markedCount,
    });
  }
 
  /// Send message read up to event (for progressive read tracking)
  void sendMessageReadUpTo(String chatId, String messageId, {int markedCount = 0}) {
    sendMessage('message_read_up_to', {
      'chat_id': chatId,
      'message_id': messageId,
      'marked_count': markedCount,
    });
  }

  /// Notify server about the currently open chat on this device,
  /// so that the server suppresses push notifications for this specific chat.
  void sendActiveChat(String? chatId) {
    _activeChatId = (chatId != null && chatId.isNotEmpty) ? chatId : null;
    _sendClientStateNow();
  }

  /// Reports push-relevant client state to the server (see backend
  /// api/websocket_client_state.go): foreground devices get no push for new
  /// messages (the app shows a system notification itself), background devices
  /// with a working push service get an OS-rendered push.
  void sendClientState({
    required bool isForeground,
    String? activeChatId,
    List<String>? activeChatIds,
    required bool pushAvailable,
    bool? isIdle,
  }) {
    _appState = isForeground ? 'foreground' : 'background';
    _activeChatId =
        (activeChatId != null && activeChatId.isNotEmpty) ? activeChatId : null;
    if (activeChatIds != null) {
      _activeChatIds = activeChatIds.where((id) => id.isNotEmpty).toList();
    } else if (_activeChatId != null) {
      _activeChatIds = <String>[_activeChatId!];
    } else {
      _activeChatIds = const <String>[];
    }
    _pushAvailable = pushAvailable;
    if (isIdle != null) {
      _isIdle = isIdle;
    } else if (isForeground) {
      _isIdle = false;
    }
    _sendClientStateNow();
  }

  /// Updates desktop/web AFK idle state without disrupting foreground push handling.
  void setIdleState(bool isIdle) {
    if (_isIdle == isIdle) return;
    _isIdle = isIdle;
    if (_isConnected) {
      _sendClientStateNow();
    }
  }

  void _sendClientStateNow() {
    sendMessage('client_state', {
      'app_state': _appState,
      'is_idle': _isIdle,
      'chat_id': _activeChatId ?? '',
      'active_chat_ids': _appState == 'foreground' ? _activeChatIds : const <String>[],
      'push_available': _pushAvailable,
    });
  }

  /// Subscribe to specific event type
  void subscribe(WebSocketEventType type, WebSocketEventCallback callback) {
    final list = _callbacks[type] ??= [];
    if (!list.contains(callback)) {
      list.add(callback);
    }
  }

  /// Unsubscribe from specific event type
  void unsubscribe(WebSocketEventType type, WebSocketEventCallback callback) {
    _callbacks[type]?.remove(callback);
  }

  /// Unsubscribe all callbacks for event type
  void unsubscribeAll(WebSocketEventType type) {
    _callbacks[type]?.clear();
  }

  /// Check if connected
  bool get isConnected => _isConnected;

  /// Get current user ID
  String? get currentUserId => _currentUserId;

  /// Dispose resources
  void dispose() {
    disconnect();
    _eventController.close();
    _callbacks.clear();
  }
}
