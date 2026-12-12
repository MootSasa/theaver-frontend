import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'account_manager.dart';

/// Persists per-account archive presentation preferences (e.g. hiding the
/// archive row above the main chat list so it opens on pull-down or from menu).
class ArchivePreferencesService extends ChangeNotifier {
  ArchivePreferencesService._internal();
  static final ArchivePreferencesService _instance =
      ArchivePreferencesService._internal();
  factory ArchivePreferencesService() => _instance;

  String? _currentUserId;
  String? _accountUidAtSwitch;
  int _accountEpoch = 0;
  bool _hiddenAboveList = false;
  bool _initialized = false;

  /// Currently loaded account ID.
  String? get currentUserId => _currentUserId;

  /// Whether the Archive entry row is hidden above the main chat list.
  bool get isHiddenAboveList => _hiddenAboveList;

  /// Whether preferences have finished initial load for the active account.
  bool get isInitialized => _initialized;

  /// Verifies that a local persistence or in-memory mutation still belongs to
  /// the active owner. Allows isolated unit tests without [AccountManager]
  /// while immediately aborting stale writes during real multi-account switches
  /// (including the pre-notify window after [AccountManager.setCurrentAccount]).
  bool _isCurrentLocalOwner(int expectedEpoch, String? expectedUid) {
    if (expectedEpoch != _accountEpoch || _currentUserId != expectedUid) {
      return false;
    }
    final currentAccUid = AccountManager().currentAccount?.userId;
    if (currentAccUid != expectedUid && currentAccUid != _accountUidAtSwitch) {
      return false;
    }
    return true;
  }

  String _storageKey(String? userId) =>
      userId != null && userId.isNotEmpty
          ? 'user_${userId}_archive_hidden_above_list'
          : 'archive_hidden_above_list_default';

  /// Loads preferences for the current account and subscribes to account changes.
  Future<void> init() async {
    final accountManager = AccountManager();
    accountManager.removeListener(_onAccountChanged);
    accountManager.addListener(_onAccountChanged);

    final uid = accountManager.currentAccount?.userId;
    await switchUser(uid, force: true);
  }

  void _onAccountChanged() {
    final newUid = AccountManager().currentAccount?.userId;
    if (newUid != _currentUserId) {
      unawaited(switchUser(newUid));
    } else if (_accountUidAtSwitch != newUid) {
      _accountUidAtSwitch = newUid;
    }
  }

  /// Switches active archive preferences to [userId].
  Future<void> switchUser(String? userId, {bool force = false}) async {
    if (!force && _currentUserId == userId && _initialized) return;
    await _loadForUser(userId);
  }

  Future<void> _loadForUser(String? userId) async {
    final epoch = ++_accountEpoch;
    _currentUserId = userId;
    _accountUidAtSwitch = AccountManager().currentAccount?.userId;
    final storageKey = _storageKey(userId);
    if (!_isCurrentLocalOwner(epoch, userId)) return;

    final previousValue = _hiddenAboveList;
    final wasInitialized = _initialized;

    final prefs = await SharedPreferences.getInstance();
    if (!_isCurrentLocalOwner(epoch, userId)) return;

    final nextValue = prefs.getBool(storageKey) ?? false;
    final changed = nextValue != previousValue || !wasInitialized;
    _hiddenAboveList = nextValue;
    _initialized = true;
    if (changed) {
      notifyListeners();
    }
  }

  /// Sets whether the Archive row should be hidden above the main chat list.
  Future<void> setHiddenAboveList(bool hidden) async {
    if (!_initialized && _accountEpoch == 0 && _currentUserId == null) {
      final liveAccUid = AccountManager().currentAccount?.userId;
      if (liveAccUid != null && liveAccUid.isNotEmpty) {
        _accountEpoch++;
        _currentUserId = liveAccUid;
        _accountUidAtSwitch = liveAccUid;
      }
    }

    final epoch = _accountEpoch;
    final ownerUid = _currentUserId;
    final storageKey = _storageKey(ownerUid);
    if (!_isCurrentLocalOwner(epoch, ownerUid)) return;

    final prefs = await SharedPreferences.getInstance();
    if (!_isCurrentLocalOwner(epoch, ownerUid)) return;

    await prefs.setBool(storageKey, hidden);
    if (!_isCurrentLocalOwner(epoch, ownerUid)) return;

    final changed = _hiddenAboveList != hidden;
    _hiddenAboveList = hidden;
    _initialized = true;
    if (changed) {
      notifyListeners();
    }
  }

  /// Toggles the hidden-above-list preference.
  Future<void> toggleHiddenAboveList() => setHiddenAboveList(!_hiddenAboveList);

  /// Resets in-memory state (useful in tests with mock SharedPreferences).
  @visibleForTesting
  Future<void> reloadForTest({String? userId}) async {
    _initialized = false;
    await _loadForUser(userId ?? AccountManager().currentAccount?.userId);
  }
}
