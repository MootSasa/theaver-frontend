import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../config/app_config.dart';
import '../models/chat_folder.dart';
import 'account_manager.dart';
import 'auth_service.dart';

/// Service managing user-configurable chat folders with per-account local persistence
/// and backend cloud synchronization.
class ChatFolderService extends ChangeNotifier {
  ChatFolderService._internal();
  static final ChatFolderService _instance = ChatFolderService._internal();
  factory ChatFolderService() => _instance;

  String? _currentUserId;
  String? _accountUidAtSwitch;
  int _accountEpoch = 0;
  int _accountListenerSuppressionDepth = 0;
  List<ChatFolder> _folders = [];

  List<ChatFolder> get folders => List.unmodifiable(_folders);
  String? get currentUserId => _currentUserId;

  bool _initialized = false;
  bool get isInitialized => _initialized;

  /// Verifies that an async cloud sync/push operation still belongs to the
  /// active folder owner and active [AccountManager] session.
  bool _isCurrentSyncOwner(int expectedEpoch, String? expectedUid) {
    if (expectedEpoch != _accountEpoch || _currentUserId != expectedUid) {
      return false;
    }
    final currentAccUid = AccountManager().currentAccount?.userId;
    if (currentAccUid != null &&
        currentAccUid.isNotEmpty &&
        expectedUid != null &&
        expectedUid.isNotEmpty &&
        currentAccUid != expectedUid) {
      return false;
    }
    if ((expectedUid == null || expectedUid.isEmpty) &&
        currentAccUid != null &&
        currentAccUid.isNotEmpty &&
        currentAccUid != _accountUidAtSwitch) {
      return false;
    }
    if (expectedUid != null &&
        expectedUid.isNotEmpty &&
        _accountUidAtSwitch == expectedUid &&
        (currentAccUid == null || currentAccUid.isEmpty)) {
      return false;
    }
    return true;
  }

  /// Verifies that a local persistence or in-memory mutation still belongs to
  /// the active folder owner. Allows isolated unit tests that call [switchUser]
  /// without setting up [AccountManager] while immediately aborting stale
  /// writes during real multi-account switches (including the pre-notify window
  /// after [AccountManager.setCurrentAccount] mutates `currentAccount`).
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

  String? _captureOwnerTokenSync(String? targetUid) {
    if (targetUid == null || targetUid.isEmpty) return null;
    final currentAcc = AccountManager().currentAccount;
    if (currentAcc != null &&
        currentAcc.userId == targetUid &&
        currentAcc.token.isNotEmpty) {
      return currentAcc.token;
    }
    return null;
  }

  Future<String?> _resolveOwnerToken(int epoch, String? targetUid) async {
    if (!_isCurrentSyncOwner(epoch, targetUid)) return null;
    if (targetUid == null || targetUid.isEmpty) return null;

    final currentAcc = AccountManager().currentAccount;
    if (currentAcc != null) {
      if (currentAcc.userId != targetUid || currentAcc.token.isEmpty) {
        return null;
      }
      return currentAcc.token;
    }

    // Fall back to AuthService ONLY when AccountManager().currentAccount == null.
    final token = await AuthService.getToken();
    if (!_isCurrentSyncOwner(epoch, targetUid)) return null;
    if (token == null || token.isEmpty) return null;

    final authUid = await AuthService.getUserId();
    if (!_isCurrentSyncOwner(epoch, targetUid)) return null;
    if (authUid != targetUid) return null;

    final liveAcc = AccountManager().currentAccount;
    if (liveAcc != null &&
        (liveAcc.userId != targetUid || liveAcc.token.isEmpty)) {
      return null;
    }

    return token;
  }

  /// Initialize the folder service and hook into AccountManager.
  Future<void> init({bool syncCloud = true}) async {
    final accountManager = AccountManager();
    accountManager.removeListener(_onAccountChanged);
    accountManager.addListener(_onAccountChanged);

    final currentUid =
        accountManager.currentAccount?.userId ?? await AuthService.getUserId();
    final resolvedUid = accountManager.currentAccount?.userId ?? currentUid;
    await switchUser(resolvedUid, force: true, syncCloud: syncCloud);
    _initialized = true;
  }

  /// Temporarily suppresses automatic [AccountManager] listener reactions while
  /// an explicit coordinator activates an account and then invokes [switchUser].
  Future<T> runWithoutAccountListener<T>(Future<T> Function() action) async {
    final beforeAccUid = AccountManager().currentAccount?.userId;
    _accountListenerSuppressionDepth++;
    try {
      return await action();
    } finally {
      _accountListenerSuppressionDepth--;
      final afterAccUid = AccountManager().currentAccount?.userId;
      if (afterAccUid != beforeAccUid && afterAccUid != _currentUserId) {
        _accountEpoch++;
      }
    }
  }

  void _onAccountChanged() {
    final newUid = AccountManager().currentAccount?.userId;
    if (_accountListenerSuppressionDepth > 0) {
      if (newUid != _currentUserId) {
        _accountEpoch++;
      }
      return;
    }
    if (newUid != _currentUserId) {
      unawaited(switchUser(newUid));
    } else if (_accountUidAtSwitch != newUid) {
      _accountUidAtSwitch = newUid;
    }
  }

  String _storageKey(String? userId) =>
      userId != null && userId.isNotEmpty
          ? 'user_${userId}_chat_folders'
          : 'chat_folders_default';

  String _communitiesMigratedKey(String? userId) =>
      userId != null && userId.isNotEmpty
          ? 'user_${userId}_folders_communities_seeded_v1'
          : 'folders_communities_seeded_v1';

  /// Switch folder state and local persistence to a specific user account.
  Future<void> switchUser(
    String? userId, {
    bool force = false,
    bool syncCloud = true,
  }) async {
    if (!force && _currentUserId == userId) return;
    final epoch = ++_accountEpoch;
    _currentUserId = userId;
    _accountUidAtSwitch = AccountManager().currentAccount?.userId;
    _folders = [];
    await _loadFromLocal(expectedEpoch: epoch, expectedUserId: userId);
    if (!_isCurrentLocalOwner(epoch, userId)) return;
    notifyListeners();
    // Background cloud sync for the active authenticated account
    if (syncCloud &&
        userId != null &&
        userId.isNotEmpty &&
        _isCurrentSyncOwner(epoch, userId)) {
      unawaited(syncFromCloud());
    }
  }

  /// Ensures the mandatory system `'all'` folder is always present and runs a
  /// one-time migration to seed `'communities'` for pre-communities accounts
  /// without ever re-adding it after a user explicitly deletes it.
  ({List<ChatFolder> folders, bool shouldMarkCommunitiesSeeded})
      _normalizeFolders(
    List<ChatFolder> input, {
    required bool allowOneTimeCommunitiesSeed,
    required bool alreadyCommunitiesSeeded,
  }) {
    final normalized = List<ChatFolder>.from(input);
    final hasAll = normalized.any((f) => f.id == 'all');
    if (!hasAll) {
      normalized.insert(0, ChatFolder.defaults.first);
    } else {
      for (int i = 0; i < normalized.length; i++) {
        if (normalized[i].id == 'all' &&
            !normalized[i].includedTypes.contains(ChatFolder.typeCommunity)) {
          normalized[i] = normalized[i].copyWith(
            includedTypes: [
              ...normalized[i].includedTypes,
              ChatFolder.typeCommunity,
            ],
          );
        }
      }
    }

    var shouldMarkSeeded = false;
    if (allowOneTimeCommunitiesSeed && !alreadyCommunitiesSeeded) {
      if (!normalized.any((f) => f.id == 'communities')) {
        normalized.add(
          ChatFolder(
            id: 'communities',
            name: 'Сообщества',
            iconName: 'community',
            includedTypes: const [ChatFolder.typeCommunity],
            order: normalized.length,
            isDefault: false,
          ),
        );
      }
      shouldMarkSeeded = true;
    }

    return (
      folders: normalized,
      shouldMarkCommunitiesSeeded: shouldMarkSeeded,
    );
  }

  Future<void> _loadFromLocal({
    int? expectedEpoch,
    String? expectedUserId,
  }) async {
    final epoch = expectedEpoch ?? _accountEpoch;
    final targetUid = expectedUserId ?? _currentUserId;
    if (!_isCurrentLocalOwner(epoch, targetUid)) return;

    // Pre-capture user-scoped SharedPreferences keys synchronously before any await.
    final storageKey = _storageKey(targetUid);
    final seedKey = _communitiesMigratedKey(targetUid);

    final prefs = await SharedPreferences.getInstance();
    if (!_isCurrentLocalOwner(epoch, targetUid)) return;

    final jsonStr = prefs.getString(storageKey);
    if (jsonStr != null && jsonStr.isNotEmpty) {
      try {
        final List<dynamic> decoded = jsonDecode(jsonStr);
        final parsed = decoded
            .map((item) => ChatFolder.fromJson(item as Map<String, dynamic>))
            .toList();
        parsed.sort((a, b) => a.order.compareTo(b.order));
        if (parsed.isNotEmpty) {
          final alreadySeeded = prefs.getBool(seedKey) ?? false;
          final result = _normalizeFolders(
            parsed,
            allowOneTimeCommunitiesSeed: true,
            alreadyCommunitiesSeeded: alreadySeeded,
          );
          if (!_isCurrentLocalOwner(epoch, targetUid)) return;
          _folders = result.folders;
          if (result.shouldMarkCommunitiesSeeded) {
            await prefs.setBool(seedKey, true);
          }
          return;
        }
      } catch (e) {
        debugPrint('[ChatFolderService] Error parsing local folders: $e');
      }
    }

    // Default baseline if no folders stored
    final defaults = List<ChatFolder>.from(ChatFolder.defaults);
    if (!_isCurrentLocalOwner(epoch, targetUid)) return;
    _folders = defaults;
    await prefs.setBool(seedKey, true);
    if (!_isCurrentLocalOwner(epoch, targetUid)) return;
    await _saveToLocal(
      expectedEpoch: epoch,
      expectedUserId: targetUid,
      foldersToSave: defaults,
    );
  }

  Future<void> _saveToLocal({
    int? expectedEpoch,
    String? expectedUserId,
    List<ChatFolder>? foldersToSave,
  }) async {
    final epoch = expectedEpoch ?? _accountEpoch;
    final targetUid = expectedUserId ?? _currentUserId;
    if (!_isCurrentLocalOwner(epoch, targetUid)) return;

    // Pre-capture key and serialized payload synchronously before any await.
    final storageKey = _storageKey(targetUid);
    final snapshot = foldersToSave ?? _folders;
    final jsonStr = jsonEncode(snapshot.map((f) => f.toJson()).toList());

    final prefs = await SharedPreferences.getInstance();
    if (!_isCurrentLocalOwner(epoch, targetUid)) return;
    await prefs.setString(storageKey, jsonStr);
  }

  /// Sync folders from cloud API.
  Future<void> syncFromCloud() async {
    final epoch = _accountEpoch;
    final targetUid = _currentUserId;
    if (!_isCurrentSyncOwner(epoch, targetUid)) return;
    if (targetUid == null || targetUid.isEmpty) return;

    // Pre-capture storage key synchronously before any await.
    final storageKey = _storageKey(targetUid);

    try {
      final token = await _resolveOwnerToken(epoch, targetUid);
      if (token == null || token.isEmpty) return;
      if (!_isCurrentSyncOwner(epoch, targetUid)) return;

      final res = await http.get(
        Uri.parse('${AppConfig.baseUrl}/api/user/folders'),
        headers: {
          'Authorization': 'Bearer $token',
          'Content-Type': 'application/json',
        },
      ).timeout(const Duration(seconds: 5));

      if (!_isCurrentSyncOwner(epoch, targetUid)) return;

      if (res.statusCode == 200) {
        final data =
            jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
        if (data['success'] == true && data['folders'] is List) {
          final List<dynamic> cloudList = data['folders'];
          if (cloudList.isNotEmpty) {
            final parsed = cloudList
                .map((item) => ChatFolder.fromJson(item as Map<String, dynamic>))
                .toList();
            parsed.sort((a, b) => a.order.compareTo(b.order));
            final normalized = _normalizeFolders(
              parsed,
              allowOneTimeCommunitiesSeed: false,
              alreadyCommunitiesSeeded: true,
            ).folders;

            if (!_isCurrentSyncOwner(epoch, targetUid)) return;

            final jsonStr =
                jsonEncode(normalized.map((f) => f.toJson()).toList());
            final prefs = await SharedPreferences.getInstance();
            if (!_isCurrentSyncOwner(epoch, targetUid)) return;

            _folders = normalized;
            await prefs.setString(storageKey, jsonStr);
            if (!_isCurrentSyncOwner(epoch, targetUid)) return;
            notifyListeners();
          } else if (_folders.isNotEmpty) {
            // First time cloud sync: push current default/local folders to cloud
            if (!_isCurrentSyncOwner(epoch, targetUid)) return;
            final payloadFolders = _folders.map((f) => f.toJson()).toList();
            await _pushToCloud(
              expectedEpoch: epoch,
              expectedUserId: targetUid,
              payloadFolders: payloadFolders,
              ownerToken: _captureOwnerTokenSync(targetUid),
            );
          }
        }
      }
    } catch (e) {
      debugPrint('[ChatFolderService] Cloud sync skipped/failed: $e');
    }
  }

  /// Push current folder configuration to cloud.
  Future<void> _pushToCloud({
    int? expectedEpoch,
    String? expectedUserId,
    List<Map<String, dynamic>>? payloadFolders,
    String? ownerToken,
  }) async {
    final epoch = expectedEpoch ?? _accountEpoch;
    final targetUid = expectedUserId ?? _currentUserId;
    if (!_isCurrentSyncOwner(epoch, targetUid)) return;
    if (targetUid == null || targetUid.isEmpty) return;

    final payload = payloadFolders ?? _folders.map((f) => f.toJson()).toList();
    try {
      String? token;
      if (ownerToken != null && ownerToken.isNotEmpty) {
        final currentAcc = AccountManager().currentAccount;
        if (currentAcc == null ||
            currentAcc.userId != targetUid ||
            currentAcc.token.isEmpty) {
          return;
        }
        token = currentAcc.token;
      } else {
        token = await _resolveOwnerToken(epoch, targetUid);
      }
      if (token == null || token.isEmpty) return;
      if (!_isCurrentSyncOwner(epoch, targetUid)) return;

      final liveAcc = AccountManager().currentAccount;
      if (liveAcc != null && liveAcc.userId != targetUid) return;

      await http.put(
        Uri.parse('${AppConfig.baseUrl}/api/user/folders'),
        headers: {
          'Authorization': 'Bearer $token',
          'Content-Type': 'application/json',
        },
        body: jsonEncode({
          'folders': payload,
        }),
      ).timeout(const Duration(seconds: 5));
    } catch (e) {
      debugPrint('[ChatFolderService] Cloud push skipped/failed: $e');
    }
  }

  /// Whether a recommended [preset] is already represented in [folders].
  static bool isPresetPresentIn(
    List<ChatFolder> folders,
    ChatFolder preset,
  ) {
    final presetTypes = preset.canonicalIncludedTypes;
    for (final existing in folders) {
      if (existing.id == preset.id) return true;
      if (existing.id == 'all') continue;
      if (existing.includedChatIds.isEmpty &&
          existing.excludedChatIds.isEmpty &&
          existing.excludeMuted == preset.excludeMuted &&
          existing.excludeRead == preset.excludeRead &&
          existing.excludeArchived == preset.excludeArchived &&
          existing.canonicalIncludedTypes.length == presetTypes.length &&
          existing.canonicalIncludedTypes.containsAll(presetTypes)) {
        return true;
      }
    }
    return false;
  }

  bool isPresetPresent(ChatFolder preset) =>
      isPresetPresentIn(_folders, preset);

  /// Save full list of folders and propagate locally and to cloud.
  Future<void> saveFolders(List<ChatFolder> newFolders) async {
    final epoch = _accountEpoch;
    final ownerUid = _currentUserId;
    await _saveFoldersForOwner(
      newFolders,
      expectedEpoch: epoch,
      expectedUserId: ownerUid,
    );
  }

  Future<void> _saveFoldersForOwner(
    List<ChatFolder> newFolders, {
    required int expectedEpoch,
    required String? expectedUserId,
    String? capturedOwnerToken,
  }) async {
    if (!_isCurrentLocalOwner(expectedEpoch, expectedUserId)) return;

    // Normalize order on a local copy and pre-capture key, payload, and token synchronously.
    final normalized = <ChatFolder>[
      for (int i = 0; i < newFolders.length; i++)
        newFolders[i].copyWith(order: i),
    ];
    final storageKey = _storageKey(expectedUserId);
    final payloadFolders = normalized.map((f) => f.toJson()).toList();
    final jsonStr = jsonEncode(payloadFolders);
    final ownerToken =
        capturedOwnerToken ?? _captureOwnerTokenSync(expectedUserId);

    final prefs = await SharedPreferences.getInstance();
    if (!_isCurrentLocalOwner(expectedEpoch, expectedUserId)) return;

    _folders = normalized;
    await prefs.setString(storageKey, jsonStr);
    if (!_isCurrentLocalOwner(expectedEpoch, expectedUserId)) return;

    notifyListeners();

    if (!_isCurrentSyncOwner(expectedEpoch, expectedUserId)) return;
    unawaited(
      _pushToCloud(
        expectedEpoch: expectedEpoch,
        expectedUserId: expectedUserId,
        payloadFolders: payloadFolders,
        ownerToken: ownerToken,
      ),
    );
  }

  /// Reorder folders via drag-and-drop (all folders including `'all'` may be
  /// placed at any index so the user can pick their default opening folder).
  Future<void> reorderFolders(int oldIndex, int newIndex) async {
    final epoch = _accountEpoch;
    final ownerUid = _currentUserId;
    if (!_isCurrentLocalOwner(epoch, ownerUid)) return;

    if (oldIndex < 0 || oldIndex >= _folders.length) return;
    if (newIndex < 0 || newIndex > _folders.length) return;

    var targetIndex = newIndex;
    if (oldIndex < targetIndex) {
      targetIndex -= 1;
    }
    if (oldIndex == targetIndex) return;

    final updated = List<ChatFolder>.from(_folders);
    final item = updated.removeAt(oldIndex);
    updated.insert(targetIndex, item);

    await _saveFoldersForOwner(
      updated,
      expectedEpoch: epoch,
      expectedUserId: ownerUid,
      capturedOwnerToken: _captureOwnerTokenSync(ownerUid),
    );
  }

  /// Add a new folder.
  Future<void> addFolder(ChatFolder folder) async {
    final epoch = _accountEpoch;
    final ownerUid = _currentUserId;
    if (!_isCurrentLocalOwner(epoch, ownerUid)) return;

    final updated = List<ChatFolder>.from(_folders);
    updated.add(folder.copyWith(order: updated.length));
    await _saveFoldersForOwner(
      updated,
      expectedEpoch: epoch,
      expectedUserId: ownerUid,
      capturedOwnerToken: _captureOwnerTokenSync(ownerUid),
    );
  }

  /// Update an existing folder.
  Future<void> updateFolder(ChatFolder folder) async {
    final epoch = _accountEpoch;
    final ownerUid = _currentUserId;
    if (!_isCurrentLocalOwner(epoch, ownerUid)) return;

    final idx = _folders.indexWhere((f) => f.id == folder.id);
    if (idx != -1) {
      final updated = List<ChatFolder>.from(_folders);
      updated[idx] = folder;
      await _saveFoldersForOwner(
        updated,
        expectedEpoch: epoch,
        expectedUserId: ownerUid,
        capturedOwnerToken: _captureOwnerTokenSync(ownerUid),
      );
    }
  }

  /// Remove a folder (cannot remove `'all'`).
  Future<void> removeFolder(String folderId) async {
    if (folderId == 'all') return;
    final epoch = _accountEpoch;
    final ownerUid = _currentUserId;
    if (!_isCurrentLocalOwner(epoch, ownerUid)) return;

    // Pre-capture owner keys, token, and updated folder list synchronously before any await.
    final seedKey = _communitiesMigratedKey(ownerUid);
    final updated = _folders.where((f) => f.id != folderId).toList();
    final ownerToken = _captureOwnerTokenSync(ownerUid);

    if (folderId == 'communities') {
      final prefs = await SharedPreferences.getInstance();
      if (!_isCurrentLocalOwner(epoch, ownerUid)) return;
      await prefs.setBool(seedKey, true);
      if (!_isCurrentLocalOwner(epoch, ownerUid)) return;
    }

    await _saveFoldersForOwner(
      updated,
      expectedEpoch: epoch,
      expectedUserId: ownerUid,
      capturedOwnerToken: ownerToken,
    );
  }
}
