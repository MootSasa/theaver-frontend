import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../services/account_manager.dart';
import '../../../services/chat_service.dart';
import '../../../services/search_service.dart';
import '../../../utils/date_time_utils.dart';

/// Sender filter for in-chat message search.
enum ChatSearchSenderFilter { all, mine, peer }

typedef ChatLocalSearcher = Future<UnifiedSearchResult> Function({
  required String query,
  required String chatId,
  int limit,
});

typedef ChatRemoteSearcher = Future<UnifiedSearchResult> Function({
  required String query,
  required String chatId,
  String? fromUserId,
  String? minDate,
  String? maxDate,
  int limit,
});

/// Controller managing in-chat search state, instant filtering over loaded
/// messages, debounced SQLite + backend search, and epoch-guarded updates.
///
/// [matches] are ordered newest-to-oldest (descending by message timestamp,
/// then descending ID) so index `0` represents the most recent match in a
/// bottom-anchored chat feed; [nextMatch] steps forward through the list toward
/// older messages and [previousMatch] steps backward toward newer messages.
class PrivateChatSearchController extends ChangeNotifier {
  static const Duration _kDebounceDuration = Duration(milliseconds: 220);
  static const int _kSearchLimit = 50;

  final ChatLocalSearcher _localSearcher;
  final ChatRemoteSearcher _remoteSearcher;

  PrivateChatSearchController({
    ChatLocalSearcher? localSearcher,
    ChatRemoteSearcher? remoteSearcher,
  })  : _localSearcher = localSearcher ?? _defaultLocalSearcher,
        _remoteSearcher = remoteSearcher ?? _defaultRemoteSearcher;

  static Future<UnifiedSearchResult> _defaultLocalSearcher({
    required String query,
    required String chatId,
    int limit = _kSearchLimit,
  }) {
    return SearchService.searchLocal(
      query: query,
      type: 'messages',
      chatId: chatId,
      limit: limit,
    );
  }

  static Future<UnifiedSearchResult> _defaultRemoteSearcher({
    required String query,
    required String chatId,
    String? fromUserId,
    String? minDate,
    String? maxDate,
    int limit = _kSearchLimit,
  }) {
    return SearchService.search(
      query: query,
      type: 'messages',
      chatId: chatId,
      fromUserId: fromUserId,
      minDate: minDate,
      maxDate: maxDate,
      limit: limit,
    );
  }

  bool _isActive = false;
  String _query = '';
  ChatSearchSenderFilter _senderFilter = ChatSearchSenderFilter.all;
  DateTime? _filterDate;
  List<Message> _matches = const [];
  int _currentMatchIndex = -1;
  bool _isLoading = false;

  String _chatId = '';
  int _accountEpoch = 0;
  String? _currentUserId;
  String? _accountUidAtSwitch;
  int _searchSeq = 0;
  List<Message> _loadedMessages = const [];
  List<Message> _asyncResults = const [];
  Timer? _debounceTimer;
  bool _disposed = false;

  bool get isActive => _isActive;
  String get query => _query;
  ChatSearchSenderFilter get senderFilter => _senderFilter;
  DateTime? get filterDate => _filterDate;

  /// Matching messages ordered newest-to-oldest.
  List<Message> get matches => List.unmodifiable(_matches);

  /// Active match cursor (`0 .. matches.length - 1`), or `-1` when empty.
  int get currentMatchIndex => _currentMatchIndex;
  bool get isLoading => _isLoading;

  String? get currentMatchId =>
      (_currentMatchIndex >= 0 && _currentMatchIndex < _matches.length)
          ? _matches[_currentMatchIndex].id
          : null;

  Message? get currentMatch =>
      (_currentMatchIndex >= 0 && _currentMatchIndex < _matches.length)
          ? _matches[_currentMatchIndex]
          : null;

  bool get hasActiveFilters =>
      _query.trim().isNotEmpty ||
      _senderFilter != ChatSearchSenderFilter.all ||
      _filterDate != null;

  bool _isActiveSession(int expectedEpoch, String expectedChatId, int seq) {
    if (_disposed ||
        expectedEpoch != _accountEpoch ||
        expectedChatId != _chatId ||
        expectedChatId.isEmpty ||
        seq != _searchSeq) {
      return false;
    }
    final currentAccUid = AccountManager().currentAccount?.userId;
    if (currentAccUid != _currentUserId &&
        currentAccUid != _accountUidAtSwitch) {
      return false;
    }
    return true;
  }

  /// Opens the in-chat search bar.
  void open() {
    if (_disposed || _isActive) return;
    _isActive = true;
    notifyListeners();
  }

  /// Closes the in-chat search bar and clears active search results/filters.
  void close() {
    if (_disposed) return;
    _debounceTimer?.cancel();
    _debounceTimer = null;
    _searchSeq++;
    _isActive = false;
    _query = '';
    _senderFilter = ChatSearchSenderFilter.all;
    _filterDate = null;
    _matches = const [];
    _asyncResults = const [];
    _currentMatchIndex = -1;
    _isLoading = false;
    notifyListeners();
  }

  /// Resets controller state when switching chats or accounts.
  void resetForChat({
    required String chatId,
    required int accountEpoch,
    String? currentUserId,
  }) {
    if (_disposed) return;
    _debounceTimer?.cancel();
    _debounceTimer = null;
    _searchSeq++;
    _chatId = chatId;
    _accountEpoch = accountEpoch;
    _currentUserId = currentUserId;
    _accountUidAtSwitch = AccountManager().currentAccount?.userId;
    _isActive = false;
    _query = '';
    _senderFilter = ChatSearchSenderFilter.all;
    _filterDate = null;
    _loadedMessages = const [];
    _asyncResults = const [];
    _matches = const [];
    _currentMatchIndex = -1;
    _isLoading = false;
    notifyListeners();
  }

  /// Updates the in-memory message list and immediately recomputes local matches.
  void updateLoadedMessages(List<Message> loadedMessages) {
    if (_disposed) return;
    _loadedMessages = List<Message>.unmodifiable(loadedMessages);
    if (hasActiveFilters) {
      _recomputeMatches(notify: true);
    }
  }

  /// Sets the search query with immediate local filtering and a 220ms debounced
  /// SQLite + server search.
  void setQuery(String q) {
    if (_disposed) return;
    if (_query == q) return;
    _query = q;
    _asyncResults = const [];
    _debounceTimer?.cancel();
    _debounceTimer = null;
    _searchSeq++;

    if (!hasActiveFilters) {
      _matches = const [];
      _currentMatchIndex = -1;
      _isLoading = false;
      notifyListeners();
      return;
    }

    _recomputeMatches(notify: false);
    final int seq = _searchSeq;
    final int epoch = _accountEpoch;
    final String chatId = _chatId;
    if (chatId.isEmpty) {
      _isLoading = false;
      notifyListeners();
      return;
    }

    _isLoading = true;
    notifyListeners();

    _debounceTimer = Timer(_kDebounceDuration, () {
      unawaited(_runAsyncSearch(chatId: chatId, epoch: epoch, seq: seq));
    });
  }

  /// Updates the sender filter (`all` / `mine` / `peer`) and refreshes matches.
  void setSenderFilter(ChatSearchSenderFilter filter) {
    if (_disposed || _senderFilter == filter) return;
    _senderFilter = filter;
    _asyncResults = const [];
    _debounceTimer?.cancel();
    _debounceTimer = null;
    _searchSeq++;

    if (!hasActiveFilters) {
      _matches = const [];
      _currentMatchIndex = -1;
      _isLoading = false;
      notifyListeners();
      return;
    }

    _recomputeMatches(notify: false);
    final int seq = _searchSeq;
    final int epoch = _accountEpoch;
    final String chatId = _chatId;
    if (chatId.isEmpty) {
      _isLoading = false;
      notifyListeners();
      return;
    }

    _isLoading = true;
    notifyListeners();
    unawaited(_runAsyncSearch(chatId: chatId, epoch: epoch, seq: seq));
  }

  /// Updates the local calendar day filter and refreshes matches.
  void setFilterDate(DateTime? date) {
    if (_disposed) return;
    final normalized = date == null ? null : DateTimeUtils.startOfDay(date);
    if (_filterDate == normalized) return;
    _filterDate = normalized;
    _asyncResults = const [];
    _debounceTimer?.cancel();
    _debounceTimer = null;
    _searchSeq++;

    if (!hasActiveFilters) {
      _matches = const [];
      _currentMatchIndex = -1;
      _isLoading = false;
      notifyListeners();
      return;
    }

    _recomputeMatches(notify: false);
    final int seq = _searchSeq;
    final int epoch = _accountEpoch;
    final String chatId = _chatId;
    if (chatId.isEmpty) {
      _isLoading = false;
      notifyListeners();
      return;
    }

    _isLoading = true;
    notifyListeners();
    unawaited(_runAsyncSearch(chatId: chatId, epoch: epoch, seq: seq));
  }

  /// Moves to the next (older) match, wrapping around to index `0`.
  void nextMatch() {
    if (_disposed || _matches.isEmpty) return;
    _currentMatchIndex = (_currentMatchIndex + 1) % _matches.length;
    notifyListeners();
  }

  /// Moves to the previous (newer) match, wrapping around to the last match.
  void previousMatch() {
    if (_disposed || _matches.isEmpty) return;
    _currentMatchIndex =
        (_currentMatchIndex - 1 + _matches.length) % _matches.length;
    notifyListeners();
  }

  Future<void> _runAsyncSearch({
    required String chatId,
    required int epoch,
    required int seq,
  }) async {
    if (!_isActiveSession(epoch, chatId, seq)) return;

    final trimmedQuery = _query.trim();
    final filterDateSnapshot = _filterDate;
    final String? minDate = filterDateSnapshot == null
        ? null
        : DateTime(
            filterDateSnapshot.year,
            filterDateSnapshot.month,
            filterDateSnapshot.day,
          ).toUtc().toIso8601String();
    final String? maxDate = filterDateSnapshot == null
        ? null
        : DateTime(
            filterDateSnapshot.year,
            filterDateSnapshot.month,
            filterDateSnapshot.day,
            23,
            59,
            59,
            999,
          ).toUtc().toIso8601String();
    final String? fromUserId = (_senderFilter == ChatSearchSenderFilter.mine &&
            _currentUserId != null &&
            _currentUserId!.isNotEmpty)
        ? _currentUserId
        : null;

    final loadedById = <String, Message>{
      for (final m in _loadedMessages)
        if (m.id.isNotEmpty) m.id: m,
    };

    try {
      if (trimmedQuery.isNotEmpty) {
        final localResult = await _localSearcher(
          query: trimmedQuery,
          chatId: chatId,
          limit: _kSearchLimit,
        );
        if (!_isActiveSession(epoch, chatId, seq)) return;

        final localMessages = _mapAndFilterSearchResults(
          localResult.messages,
          loadedById: loadedById,
        );
        if (localMessages.isNotEmpty) {
          _asyncResults = localMessages;
          _recomputeMatches(notify: true);
        }
      }

      if (!_isActiveSession(epoch, chatId, seq)) return;

      final remoteResult = await _remoteSearcher(
        query: trimmedQuery,
        chatId: chatId,
        fromUserId: fromUserId,
        minDate: minDate,
        maxDate: maxDate,
        limit: _kSearchLimit,
      );
      if (!_isActiveSession(epoch, chatId, seq)) return;

      final remoteMessages = _mapAndFilterSearchResults(
        remoteResult.messages,
        loadedById: loadedById,
      );
      _asyncResults = _mergeUniqueById(_asyncResults, remoteMessages);
      _isLoading = false;
      _recomputeMatches(notify: true);
    } catch (_) {
      if (!_isActiveSession(epoch, chatId, seq)) return;
      _isLoading = false;
      notifyListeners();
    }
  }

  List<Message> _mapAndFilterSearchResults(
    List<SearchResultMessage> items, {
    required Map<String, Message> loadedById,
  }) {
    final mapped = <Message>[];
    for (final item in items) {
      if (item.id.isEmpty) continue;
      final existing = loadedById[item.id];
      final candidate = existing ?? _toMessage(item);
      if (_matchesMetadataFilters(candidate)) {
        mapped.add(candidate);
      }
    }
    return mapped;
  }

  Message _toMessage(SearchResultMessage item) {
    final isOwn = _currentUserId != null &&
        _currentUserId!.isNotEmpty &&
        item.senderId == _currentUserId;
    return Message(
      id: item.id,
      chatId: item.chatId,
      senderId: item.senderId,
      content: item.content,
      messageType: item.messageType,
      isEdited: false,
      createdAt: item.createdAt.toUtc().toIso8601String(),
      senderName: item.senderName,
      senderAvatarUrl: item.senderAvatar,
      isOwn: isOwn,
    );
  }

  void _recomputeMatches({required bool notify}) {
    final previousId = currentMatchId;
    final lowerQuery = _query.trim().toLowerCase();

    final localFiltered = _loadedMessages.where((m) {
      if (m.id.isEmpty || m.isBurned || m.messageType == 'system') return false;
      if (!_matchesMetadataFilters(m)) return false;
      if (lowerQuery.isEmpty) return true;
      return _matchesTextQuery(m, lowerQuery);
    }).toList();

    final merged = _mergeUniqueById(localFiltered, _asyncResults);
    merged.sort((a, b) {
      final tsCmp = b.createdAtEpochMs.compareTo(a.createdAtEpochMs);
      if (tsCmp != 0) return tsCmp;
      return b.id.compareTo(a.id);
    });

    _matches = merged;
    if (_matches.isEmpty) {
      _currentMatchIndex = -1;
    } else if (previousId != null) {
      final preservedIndex = _matches.indexWhere((m) => m.id == previousId);
      _currentMatchIndex = preservedIndex >= 0 ? preservedIndex : 0;
    } else {
      _currentMatchIndex = 0;
    }

    if (notify) {
      notifyListeners();
    }
  }

  bool _matchesTextQuery(Message m, String lowerQuery) {
    if (m.content.toLowerCase().contains(lowerQuery)) return true;
    if (m.fileName != null && m.fileName!.toLowerCase().contains(lowerQuery)) {
      return true;
    }
    if (m.quoteText != null &&
        m.quoteText!.toLowerCase().contains(lowerQuery)) {
      return true;
    }
    return false;
  }

  bool _matchesMetadataFilters(Message m) {
    if (m.isBurned || m.messageType == 'system') return false;

    final bool isMine = m.isOwn ||
        (_currentUserId != null &&
            _currentUserId!.isNotEmpty &&
            m.senderId == _currentUserId);
    switch (_senderFilter) {
      case ChatSearchSenderFilter.all:
        break;
      case ChatSearchSenderFilter.mine:
        if (!isMine) return false;
      case ChatSearchSenderFilter.peer:
        if (isMine) return false;
    }

    if (_filterDate != null) {
      final dt = DateTimeUtils.parseUtcDateTime(m.createdAt);
      if (dt == null || !DateTimeUtils.isSameDay(dt, _filterDate!)) {
        return false;
      }
    }

    return true;
  }

  List<Message> _mergeUniqueById(List<Message> primary, List<Message> extra) {
    final byId = <String, Message>{};
    for (final m in primary) {
      if (m.id.isNotEmpty) {
        byId[m.id] = m;
      }
    }
    for (final m in extra) {
      if (m.id.isNotEmpty && !byId.containsKey(m.id)) {
        byId[m.id] = m;
      }
    }
    return byId.values.toList();
  }

  @override
  void dispose() {
    _disposed = true;
    _debounceTimer?.cancel();
    _debounceTimer = null;
    super.dispose();
  }
}
