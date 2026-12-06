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

  SharedPreferences? _prefs;
  String? _currentUserId;
  List<ChatFolder> _folders = [];

  List<ChatFolder> get folders => List.unmodifiable(_folders);

  bool _initialized = false;
  bool get isInitialized => _initialized;

  /// Initialize the folder service and hook into AccountManager.
  Future<void> init() async {
    _prefs = await SharedPreferences.getInstance();
    final accountManager = AccountManager();
    accountManager.removeListener(_onAccountChanged);
    accountManager.addListener(_onAccountChanged);

    final currentUid = accountManager.currentAccount?.userId;
    await _switchUser(currentUid);
    _initialized = true;
  }

  void _onAccountChanged() {
    final newUid = AccountManager().currentAccount?.userId;
    if (newUid != _currentUserId) {
      _switchUser(newUid);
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

  Future<void> _switchUser(String? userId) async {
    _currentUserId = userId;
    await _loadFromLocal();
    notifyListeners();
    // Background cloud sync
    syncFromCloud();
  }

  /// Ensures the mandatory system `'all'` folder is always present and runs a
  /// one-time migration to seed `'communities'` for pre-communities accounts
  /// without ever re-adding it after a user explicitly deletes it.
  void _normalizeLoadedFolders({required bool allowOneTimeCommunitiesSeed}) {
    final hasAll = _folders.any((f) => f.id == 'all');
    if (!hasAll) {
      _folders.insert(0, ChatFolder.defaults.first);
    } else {
      for (int i = 0; i < _folders.length; i++) {
        if (_folders[i].id == 'all' &&
            !_folders[i].includedTypes.contains(ChatFolder.typeCommunity)) {
          _folders[i] = _folders[i].copyWith(
            includedTypes: [
              ..._folders[i].includedTypes,
              ChatFolder.typeCommunity,
            ],
          );
        }
      }
    }

    if (allowOneTimeCommunitiesSeed && _prefs != null) {
      final seedKey = _communitiesMigratedKey(_currentUserId);
      final alreadySeeded = _prefs!.getBool(seedKey) ?? false;
      if (!alreadySeeded) {
        if (!_folders.any((f) => f.id == 'communities')) {
          _folders.add(
            ChatFolder(
              id: 'communities',
              name: 'Сообщества',
              iconName: 'community',
              includedTypes: const [ChatFolder.typeCommunity],
              order: _folders.length,
              isDefault: false,
            ),
          );
        }
        _prefs!.setBool(seedKey, true);
      }
    }
  }

  Future<void> _loadFromLocal() async {
    final prefs = _prefs ?? await SharedPreferences.getInstance();
    _prefs = prefs;
    final key = _storageKey(_currentUserId);
    final jsonStr = prefs.getString(key);
    if (jsonStr != null && jsonStr.isNotEmpty) {
      try {
        final List<dynamic> decoded = jsonDecode(jsonStr);
        _folders = decoded
            .map((item) => ChatFolder.fromJson(item as Map<String, dynamic>))
            .toList();
        _folders.sort((a, b) => a.order.compareTo(b.order));
        if (_folders.isNotEmpty) {
          _normalizeLoadedFolders(allowOneTimeCommunitiesSeed: true);
          return;
        }
      } catch (e) {
        debugPrint('[ChatFolderService] Error parsing local folders: $e');
      }
    }

    // Default baseline if no folders stored
    _folders = List.from(ChatFolder.defaults);
    await prefs.setBool(_communitiesMigratedKey(_currentUserId), true);
    await _saveToLocal();
  }

  Future<void> _saveToLocal() async {
    final prefs = _prefs ?? await SharedPreferences.getInstance();
    _prefs = prefs;
    final key = _storageKey(_currentUserId);
    final jsonStr = jsonEncode(_folders.map((f) => f.toJson()).toList());
    await prefs.setString(key, jsonStr);
  }

  /// Sync folders from cloud API.
  Future<void> syncFromCloud() async {
    try {
      final token = await AuthService.getToken();
      if (token == null || token.isEmpty) return;

      final res = await http.get(
        Uri.parse('${AppConfig.baseUrl}/api/user/folders'),
        headers: {
          'Authorization': 'Bearer $token',
          'Content-Type': 'application/json',
        },
      ).timeout(const Duration(seconds: 5));

      if (res.statusCode == 200) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        if (data['success'] == true && data['folders'] is List) {
          final List<dynamic> cloudList = data['folders'];
          if (cloudList.isNotEmpty) {
            _folders = cloudList
                .map((item) => ChatFolder.fromJson(item as Map<String, dynamic>))
                .toList();
            _folders.sort((a, b) => a.order.compareTo(b.order));
            _normalizeLoadedFolders(allowOneTimeCommunitiesSeed: false);
            await _saveToLocal();
            notifyListeners();
          } else if (_folders.isNotEmpty) {
            // First time cloud sync: push current default/local folders to cloud
            _pushToCloud();
          }
        }
      }
    } catch (e) {
      debugPrint('[ChatFolderService] Cloud sync skipped/failed: $e');
    }
  }

  /// Push current folder configuration to cloud.
  Future<void> _pushToCloud() async {
    try {
      final token = await AuthService.getToken();
      if (token == null || token.isEmpty) return;

      await http.put(
        Uri.parse('${AppConfig.baseUrl}/api/user/folders'),
        headers: {
          'Authorization': 'Bearer $token',
          'Content-Type': 'application/json',
        },
        body: jsonEncode({
          'folders': _folders.map((f) => f.toJson()).toList(),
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
    _folders = List.from(newFolders);
    // Ensure order is normalized
    for (int i = 0; i < _folders.length; i++) {
      _folders[i] = _folders[i].copyWith(order: i);
    }
    await _saveToLocal();
    notifyListeners();
    _pushToCloud();
  }

  /// Reorder folders via drag-and-drop (all folders including `'all'` may be
  /// placed at any index so the user can pick their default opening folder).
  Future<void> reorderFolders(int oldIndex, int newIndex) async {
    if (oldIndex < 0 || oldIndex >= _folders.length) return;
    if (newIndex < 0 || newIndex > _folders.length) return;

    if (oldIndex < newIndex) {
      newIndex -= 1;
    }
    if (oldIndex == newIndex) return;
    final item = _folders.removeAt(oldIndex);
    _folders.insert(newIndex, item);

    await saveFolders(_folders);
  }

  /// Add a new folder.
  Future<void> addFolder(ChatFolder folder) async {
    final updated = List<ChatFolder>.from(_folders);
    updated.add(folder.copyWith(order: updated.length));
    await saveFolders(updated);
  }

  /// Update an existing folder.
  Future<void> updateFolder(ChatFolder folder) async {
    final idx = _folders.indexWhere((f) => f.id == folder.id);
    if (idx != -1) {
      final updated = List<ChatFolder>.from(_folders);
      updated[idx] = folder;
      await saveFolders(updated);
    }
  }

  /// Remove a folder (cannot remove `'all'`).
  Future<void> removeFolder(String folderId) async {
    if (folderId == 'all') return;
    if (folderId == 'communities' && _prefs != null) {
      await _prefs!.setBool(_communitiesMigratedKey(_currentUserId), true);
    }
    final updated = _folders.where((f) => f.id != folderId).toList();
    await saveFolders(updated);
  }
}
