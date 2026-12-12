import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../services/account_manager.dart';
import '../../../services/chat_service.dart';
import '../../../services/database/app_database.dart' show MessageSendStatus;

typedef OutboxRetryExecutor = Future<bool> Function(Message message);
typedef OutboxDelayFn = Future<void> Function(Duration duration);

/// Controller managing failed/offline DM outbox messages, serialized retries,
/// and exponential-backoff auto-retry on WebSocket reconnect.
class PrivateChatOutboxController extends ChangeNotifier {
  static const List<Duration> autoRetryBackoff = <Duration>[
    Duration(seconds: 1),
    Duration(seconds: 3),
    Duration(seconds: 8),
  ];

  final OutboxDelayFn? _delayFn;

  PrivateChatOutboxController({OutboxDelayFn? delayFn}) : _delayFn = delayFn;

  String _ownerUserId = '';
  String? _accountUidAtSwitch;
  int _accountEpoch = 0;
  String _chatId = '';
  List<Message> _queuedMessages = const [];
  bool _isRetrying = false;
  bool _isWaitingForNetwork = false;
  bool _disposed = false;

  int _sessionGeneration = 0;
  final Set<String> _cancelledKeys = <String>{};
  String? _activeRetryKey;
  Message? _activeRetryMessage;
  OutboxRetryExecutor? _executor;
  Timer? _retryTimer;
  Completer<bool>? _backoffCompleter;

  String get ownerUserId => _ownerUserId;
  int get accountEpoch => _accountEpoch;
  String get chatId => _chatId;
  List<Message> get queuedMessages => List.unmodifiable(_queuedMessages);
  int get queuedCount => _queuedMessages.length;
  bool get hasQueuedMessages => _queuedMessages.isNotEmpty;
  bool get isRetrying => _isRetrying;
  bool get isWaitingForNetwork => _isWaitingForNetwork;

  bool _isActiveSession(
    int epoch,
    String uid,
    String chatId, [
    int? generation,
  ]) {
    if (_disposed ||
        epoch != _accountEpoch ||
        uid != _ownerUserId ||
        chatId != _chatId ||
        chatId.isEmpty) {
      return false;
    }
    if (generation != null && generation != _sessionGeneration) {
      return false;
    }
    final currentAccUid = AccountManager().currentAccount?.userId;
    if (uid.isNotEmpty &&
        currentAccUid != uid &&
        currentAccUid != _accountUidAtSwitch) {
      return false;
    }
    if (uid.isEmpty &&
        currentAccUid != null &&
        currentAccUid.isNotEmpty &&
        currentAccUid != _accountUidAtSwitch) {
      return false;
    }
    return true;
  }

  static String _messageKey(Message m) {
    final lid = m.localId?.trim() ?? '';
    return lid.isNotEmpty ? lid : m.id;
  }

  bool _isCancelledMessage(Message m) {
    final lid = m.localId?.trim() ?? '';
    if (lid.isNotEmpty && _cancelledKeys.contains(lid)) return true;
    if (m.id.isNotEmpty && _cancelledKeys.contains(m.id)) return true;
    return false;
  }

  /// Binds the async send/retry executor supplied by the active chat screen.
  void bindExecutor(OutboxRetryExecutor executor) {
    if (_disposed) return;
    _executor = executor;
  }

  /// Resets the outbox controller for a new chat/account session, aborting any
  /// pending retry timers or in-flight backoff loops from the previous session.
  void resetForSession({
    required String chatId,
    required int accountEpoch,
    required String? ownerUserId,
  }) {
    if (_disposed) return;
    _cancelPendingBackoff();
    _sessionGeneration++;
    _chatId = chatId;
    _accountEpoch = accountEpoch;
    _ownerUserId = ownerUserId ?? '';
    _accountUidAtSwitch = AccountManager().currentAccount?.userId;
    _queuedMessages = const [];
    _cancelledKeys.clear();
    _activeRetryKey = null;
    _activeRetryMessage = null;
    _isRetrying = false;
    _isWaitingForNetwork = false;
    notifyListeners();
  }

  /// Synchronizes [_queuedMessages] from the current message list, keeping only
  /// failed (`sendStatus == 2`), non-view-once, non-burned, non-cancelled items
  /// (plus any currently in-flight retry item until its retry finishes or
  /// transitions to `sent`).
  void syncFailedMessages(List<Message> messages) {
    if (_disposed) return;
    final seen = <String>{};
    final failed = <Message>[];
    final sentKeys = <String>{};
    for (final m in messages) {
      if (m.sendStatus == MessageSendStatus.sent.index) {
        final lid = m.localId?.trim() ?? '';
        if (lid.isNotEmpty) sentKeys.add(lid);
        if (m.id.isNotEmpty) sentKeys.add(m.id);
        continue;
      }
      if (m.sendStatus != MessageSendStatus.failed.index) continue;
      if (m.isViewOnce || m.isBurned) continue;
      if (_isCancelledMessage(m)) continue;
      final key = _messageKey(m);
      if (key.isEmpty || !seen.add(key)) continue;
      failed.add(m);
    }

    if (_isRetrying &&
        _activeRetryKey != null &&
        _activeRetryMessage != null &&
        !_isCancelledMessage(_activeRetryMessage!) &&
        !seen.contains(_activeRetryKey!) &&
        !sentKeys.contains(_activeRetryKey!) &&
        !sentKeys.contains(_activeRetryMessage!.id)) {
      seen.add(_activeRetryKey!);
      failed.add(_activeRetryMessage!);
    }

    failed.sort((a, b) {
      final tsCmp = a.createdAtEpochMs.compareTo(b.createdAtEpochMs);
      if (tsCmp != 0) return tsCmp;
      return _messageKey(a).compareTo(_messageKey(b));
    });

    if (_listEqualsByKey(_queuedMessages, failed)) {
      return;
    }
    _queuedMessages = failed;
    if (_queuedMessages.isEmpty) {
      _cancelPendingBackoff();
      _isWaitingForNetwork = false;
    }
    notifyListeners();
  }

  /// Triggers serialized exponential-backoff auto-retry when the WebSocket
  /// reconnects and failed messages are queued.
  Future<void> onWebSocketConnected() async {
    final int epoch = _accountEpoch;
    final String uid = _ownerUserId;
    final String chatId = _chatId;
    if (!_isActiveSession(epoch, uid, chatId) ||
        _queuedMessages.isEmpty ||
        _isRetrying) {
      return;
    }

    _cancelPendingBackoff();
    final int generation = ++_sessionGeneration;
    _isWaitingForNetwork = true;
    notifyListeners();

    for (int attempt = 0; attempt < autoRetryBackoff.length; attempt++) {
      final bool stillActive = await _waitBackoff(
        autoRetryBackoff[attempt],
        epoch,
        uid,
        chatId,
        generation,
      );
      if (!stillActive || !_isActiveSession(epoch, uid, chatId, generation)) {
        return;
      }
      if (_queuedMessages.isEmpty) {
        _isWaitingForNetwork = false;
        _isRetrying = false;
        notifyListeners();
        return;
      }
      if (_executor == null) {
        _isWaitingForNetwork = true;
        _isRetrying = false;
        notifyListeners();
        return;
      }

      await _runSerializedPass(
        epoch: epoch,
        uid: uid,
        chatId: chatId,
        generation: generation,
      );

      if (!_isActiveSession(epoch, uid, chatId, generation)) {
        return;
      }
      if (_queuedMessages.isEmpty) {
        _isWaitingForNetwork = false;
        _isRetrying = false;
        notifyListeners();
        return;
      }

      if (attempt < autoRetryBackoff.length - 1) {
        _isWaitingForNetwork = true;
        notifyListeners();
      }
    }

    if (_isActiveSession(epoch, uid, chatId, generation)) {
      _isRetrying = false;
      _isWaitingForNetwork = _queuedMessages.isNotEmpty;
      notifyListeners();
    }
  }

  /// Manually retries all queued failed messages sequentially.
  Future<void> retryAll() async {
    final int epoch = _accountEpoch;
    final String uid = _ownerUserId;
    final String chatId = _chatId;
    if (!_isActiveSession(epoch, uid, chatId) ||
        _queuedMessages.isEmpty ||
        _executor == null ||
        _isRetrying) {
      return;
    }

    _cancelPendingBackoff();
    final int generation = ++_sessionGeneration;
    await _runSerializedPass(
      epoch: epoch,
      uid: uid,
      chatId: chatId,
      generation: generation,
    );

    if (_isActiveSession(epoch, uid, chatId, generation)) {
      _isRetrying = false;
      _isWaitingForNetwork = _queuedMessages.isNotEmpty;
      notifyListeners();
    }
  }

  /// Cancels retry for a specific queued message by `localId` or `id`.
  void cancelMessage(String localOrId) {
    if (_disposed || localOrId.isEmpty) return;
    _cancelledKeys.add(localOrId);
    if (_activeRetryMessage != null &&
        (_activeRetryMessage!.id == localOrId ||
            _activeRetryMessage!.localId == localOrId)) {
      _activeRetryKey = null;
      _activeRetryMessage = null;
    }
    final beforeLen = _queuedMessages.length;
    _queuedMessages = _queuedMessages
        .where((m) => m.id != localOrId && m.localId != localOrId)
        .toList();
    if (_queuedMessages.isEmpty) {
      _cancelPendingBackoff();
      _isWaitingForNetwork = false;
    }
    if (_queuedMessages.length != beforeLen || !_isWaitingForNetwork) {
      notifyListeners();
    }
  }

  /// Cancels all queued retries and clears the outbox queue for this session.
  void cancelAll() {
    if (_disposed) return;
    for (final m in _queuedMessages) {
      if (m.id.isNotEmpty) _cancelledKeys.add(m.id);
      if (m.localId != null && m.localId!.isNotEmpty) {
        _cancelledKeys.add(m.localId!);
      }
    }
    _cancelPendingBackoff();
    _sessionGeneration++;
    _activeRetryKey = null;
    _activeRetryMessage = null;
    _queuedMessages = const [];
    _isRetrying = false;
    _isWaitingForNetwork = false;
    notifyListeners();
  }

  Future<void> _runSerializedPass({
    required int epoch,
    required String uid,
    required String chatId,
    required int generation,
  }) async {
    if (!_isActiveSession(epoch, uid, chatId, generation) ||
        _executor == null) {
      return;
    }
    _isRetrying = true;
    _isWaitingForNetwork = false;
    notifyListeners();

    final snapshot = List<Message>.from(_queuedMessages);
    final attemptedAlbums = <String>{};

    try {
      for (final msg in snapshot) {
        if (!_isActiveSession(epoch, uid, chatId, generation)) return;
        if (_isCancelledMessage(msg)) continue;
        final String? gid =
            (msg.groupedId != null && msg.groupedId!.trim().isNotEmpty)
                ? msg.groupedId!.trim()
                : null;
        if (gid != null && !attemptedAlbums.add(gid)) {
          continue;
        }
        final executor = _executor;
        if (executor == null) break;

        final retryKey = _messageKey(msg);
        _activeRetryKey = retryKey;
        _activeRetryMessage = msg;

        bool succeeded = false;
        try {
          succeeded = await executor(msg);
        } catch (_) {
          succeeded = false;
        } finally {
          if (_activeRetryKey == retryKey) {
            _activeRetryKey = null;
            _activeRetryMessage = null;
          }
        }

        if (!_isActiveSession(epoch, uid, chatId, generation)) return;

        if (succeeded) {
          _queuedMessages = _queuedMessages.where((m) {
            if (_messageKey(m) == retryKey || m.id == msg.id) return false;
            if (gid != null && m.groupedId?.trim() == gid) return false;
            return true;
          }).toList();
          notifyListeners();
        }
      }
    } finally {
      _activeRetryKey = null;
      _activeRetryMessage = null;
      if (_isActiveSession(epoch, uid, chatId, generation)) {
        _isRetrying = false;
      }
    }
  }

  Future<bool> _waitBackoff(
    Duration duration,
    int epoch,
    String uid,
    String chatId,
    int generation,
  ) async {
    if (_delayFn != null) {
      await _delayFn!(duration);
      return _isActiveSession(epoch, uid, chatId, generation);
    }
    final completer = Completer<bool>();
    _backoffCompleter = completer;
    _retryTimer = Timer(duration, () {
      if (identical(_backoffCompleter, completer)) {
        _backoffCompleter = null;
        _retryTimer = null;
      }
      if (!completer.isCompleted) {
        completer.complete(_isActiveSession(epoch, uid, chatId, generation));
      }
    });
    return completer.future;
  }

  void _cancelPendingBackoff() {
    _retryTimer?.cancel();
    _retryTimer = null;
    final completer = _backoffCompleter;
    _backoffCompleter = null;
    if (completer != null && !completer.isCompleted) {
      completer.complete(false);
    }
  }

  bool _listEqualsByKey(List<Message> a, List<Message> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (int i = 0; i < a.length; i++) {
      if (_messageKey(a[i]) != _messageKey(b[i]) || a[i].id != b[i].id) {
        return false;
      }
    }
    return true;
  }

  @override
  void dispose() {
    _disposed = true;
    _sessionGeneration++;
    _cancelPendingBackoff();
    super.dispose();
  }
}
