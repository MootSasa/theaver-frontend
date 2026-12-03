import 'dart:async' show unawaited;
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../config/app_config.dart';
import '../utils/image_utils.dart';
import 'account_manager.dart';
import 'auth_service.dart';

/// Metadata for a locally picked avatar that has already been uploaded to the
/// backend, mapping its original local path to the resulting remote URL and ID.
@immutable
class SyncedAvatarRecord {
  final String remoteUrl;
  final int? avatarId;

  const SyncedAvatarRecord({
    required this.remoteUrl,
    this.avatarId,
  });
}

/// Сервис локального сохранения и бесшовной фоновой загрузки аватарок.
///
/// Позволяет немедленно применить несколько выбранных фото профиля локально подряд,
/// сохраняя их во внутреннее хранилище приложения и формируя очередь загрузки.
/// При появлении сети все отложенные фото последовательно загружаются на сервер.
class AvatarSyncService extends ChangeNotifier {
  static final AvatarSyncService _instance = AvatarSyncService._internal();
  factory AvatarSyncService() => _instance;
  AvatarSyncService._internal();

  final AccountManager _accountManager = AccountManager();
  final Set<String> _syncingUsers = <String>{};

  /// Maps canonical local file path -> synced remote URL & server `avatar_id`.
  final Map<String, SyncedAvatarRecord> _syncedByLocalKey =
      <String, SyncedAvatarRecord>{};

  /// Maps canonical remote URL (stripped of `#acrop=` and volatile `?mt=`) ->
  /// server `avatar_id`.
  final Map<String, int> _avatarIdByCanonicalKey = <String, int>{};

  /// Canonical local paths deleted by the user while an HTTP upload was already
  /// in-flight so the completed upload is immediately reverted on the server.
  final Set<String> _cancelledPendingKeys = <String>{};

  static String _pendingKey(String userId) => 'pending_avatars_$userId';
  static String _historyKey(String userId) => 'local_avatar_history_$userId';

  static int? _parseAvatarId(dynamic raw) {
    if (raw is int) return raw > 0 ? raw : null;
    if (raw is num) {
      final v = raw.toInt();
      return v > 0 ? v : null;
    }
    if (raw is String) {
      final v = int.tryParse(raw.trim());
      return (v != null && v > 0) ? v : null;
    }
    return null;
  }

  /// Registers a known server `avatar_id` for [urlOrPath] keyed canonically
  /// (immune to rotating `?mt=` tickets and `#acrop=` fragments).
  void recordAvatarId(String? urlOrPath, int? avatarId) {
    if (avatarId == null || avatarId <= 0) return;
    final key = canonicalAvatarKey(urlOrPath);
    if (key != null && key.isNotEmpty) {
      _avatarIdByCanonicalKey[key] = avatarId;
    }
  }

  /// Returns the synced remote metadata if [localPathOrUrl] has already been
  /// uploaded to the backend during this session.
  SyncedAvatarRecord? resolveSyncedInfo(String? localPathOrUrl) {
    final key = canonicalAvatarKey(localPathOrUrl);
    if (key == null || key.isEmpty) return null;
    return _syncedByLocalKey[key];
  }

  /// Resolves a known server `avatar_id` for [urlOrPath] (works for both remote
  /// URLs with rotating `?mt=` tickets and recently synced local file paths).
  int? resolveAvatarId(String? urlOrPath) {
    final key = canonicalAvatarKey(urlOrPath);
    if (key == null || key.isEmpty) return null;
    final direct = _avatarIdByCanonicalKey[key];
    if (direct != null && direct > 0) return direct;
    final synced = _syncedByLocalKey[key];
    if (synced != null) {
      if (synced.avatarId != null && synced.avatarId! > 0) {
        return synced.avatarId;
      }
      final remoteKey = canonicalAvatarKey(synced.remoteUrl);
      if (remoteKey != null) {
        final byRemote = _avatarIdByCanonicalKey[remoteKey];
        if (byRemote != null && byRemote > 0) return byRemote;
      }
    }
    return null;
  }

  /// Merges [localHistory] with in-memory [existingUrls] during incremental sync
  /// updates (`_onAvatarSyncChanged`) without duplicating already-synced local
  /// files or rotating `?mt=` URLs.
  List<String> mergeWithLocalHistory({
    required List<String> localHistory,
    required List<String> existingUrls,
    String? accountAvatarUrl,
  }) {
    final List<String> merged = <String>[];
    final Set<String> seenKeys = <String>{};

    void addCandidate(String raw) {
      final trimmed = raw.trim();
      if (trimmed.isEmpty) return;
      final key = canonicalAvatarKey(trimmed) ?? trimmed;
      if (seenKeys.contains(key)) {
        // Upgrade existing entry to keep `#acrop=` if the duplicate carries it.
        final idx = merged.indexWhere(
          (e) => (canonicalAvatarKey(e) ?? e) == key,
        );
        if (idx >= 0 && AvatarCropSpec.split(merged[idx]).crop == null) {
          final crop = AvatarCropSpec.split(trimmed).crop;
          if (crop != null) {
            merged[idx] = crop.attachToUrl(merged[idx]);
          }
        }
        return;
      }
      seenKeys.add(key);
      merged.add(trimmed);
    }

    for (final entry in localHistory) {
      final key = canonicalAvatarKey(entry);
      if (key != null && _syncedByLocalKey.containsKey(key)) {
        addCandidate(_syncedByLocalKey[key]!.remoteUrl);
      } else {
        addCandidate(entry);
      }
    }

    for (final old in existingUrls) {
      final trimmed = old.trim();
      if (trimmed.isEmpty) continue;
      final key = canonicalAvatarKey(trimmed);
      if (key != null && _syncedByLocalKey.containsKey(key)) {
        // Replaced in-place by its uploaded remote URL; never re-add stale local copy.
        addCandidate(_syncedByLocalKey[key]!.remoteUrl);
        continue;
      }
      if (isLocalAvatarPath(trimmed)) {
        // Only retain a local path from existing state if it is still present
        // in localHistory (i.e. not deleted and not yet replaced).
        final inLocal = localHistory.any(
          (l) => canonicalAvatarKey(l) == key,
        );
        if (!inLocal) continue;
      }
      addCandidate(trimmed);
    }

    if (accountAvatarUrl != null && accountAvatarUrl.trim().isNotEmpty) {
      final key = canonicalAvatarKey(accountAvatarUrl);
      if (key != null && _syncedByLocalKey.containsKey(key)) {
        addCandidate(_syncedByLocalKey[key]!.remoteUrl);
      } else {
        addCandidate(accountAvatarUrl);
      }
    }

    return merged;
  }

  /// Merges truly unsynced [pendingLocalPaths] with authoritative [serverUrls],
  /// preferring fresh server URLs (with up-to-date `?mt=` tickets) and never
  /// duplicating avatars across relative/absolute URLs or rotating tickets.
  List<String> mergeWithServerAvatars({
    required List<String> pendingLocalPaths,
    required List<String> serverUrls,
  }) {
    final List<String> candidates = <String>[];
    for (final local in pendingLocalPaths) {
      final key = canonicalAvatarKey(local);
      if (key != null && _syncedByLocalKey.containsKey(key)) {
        continue;
      }
      candidates.add(local);
    }
    candidates.addAll(serverUrls);
    return deduplicateAvatarUrls(candidates);
  }

  /// Reconciles persisted `local_avatar_history_<userId>` with authoritative
  /// [serverUrls] so stale/expired `?mt=` URLs and remotely deleted avatars
  /// never resurrect on reload.
  Future<List<String>> reconcileWithServerAvatars(
    String userId,
    List<String> serverUrls, {
    Map<String, int>? serverIdsByUrl,
  }) async {
    if (serverIdsByUrl != null) {
      serverIdsByUrl.forEach((url, id) => recordAvatarId(url, id));
    }
    final pendingLocal = await getPendingAvatarPaths(userId);
    final reconciled = mergeWithServerAvatars(
      pendingLocalPaths: pendingLocal,
      serverUrls: serverUrls,
    );
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_historyKey(userId), reconciled);
    } catch (_) {}
    return reconciled;
  }

  @visibleForTesting
  void recordSyncedMappingForTests(
    String localPath,
    String remoteUrl, {
    int? avatarId,
  }) {
    final localKey = canonicalAvatarKey(localPath);
    if (localKey != null) {
      _syncedByLocalKey[localKey] = SyncedAvatarRecord(
        remoteUrl: remoteUrl,
        avatarId: avatarId,
      );
    }
    recordAvatarId(remoteUrl, avatarId);
  }

  @visibleForTesting
  void resetTransientStateForTests() {
    _syncingUsers.clear();
    _syncedByLocalKey.clear();
    _avatarIdByCanonicalKey.clear();
    _cancelledPendingKeys.clear();
  }

  /// Устанавливает новое фото профиля локально и добавляет его в очередь фоновой загрузки.
  /// Поддерживает добавление нескольких аватарок подряд.
  Future<String> setLocalAvatar(
    String userId,
    String sourcePath, {
    String? avatarCrop,
  }) async {
    debugPrint('[AvatarSyncService] Setting local avatar for userId=$userId from path=$sourcePath');
    final prefs = await SharedPreferences.getInstance();

    final cleanSourcePath = stripAvatarCropFragment(sourcePath) ?? sourcePath;
    final sourceFile = File(cleanSourcePath);
    if (!await sourceFile.exists()) {
      throw Exception('Source avatar file does not exist: $cleanSourcePath');
    }

    // 1. Сохраняем файл в постоянную директорию приложения
    final appDir = await getApplicationDocumentsDirectory();
    final avatarsDir = Directory('${appDir.path}/avatars');
    if (!await avatarsDir.exists()) {
      await avatarsDir.create(recursive: true);
    }

    final localFileName = 'avatar_${userId}_${DateTime.now().millisecondsSinceEpoch}.jpg';
    final permanentFile = File('${avatarsDir.path}/$localFileName');
    await sourceFile.copy(permanentFile.path);

    final permanentPath = permanentFile.path;
    debugPrint('[AvatarSyncService] Saved permanent avatar copy to: $permanentPath');

    // Сохраняем стабильную локальную копию текущего аватара: avatar_${userId}_current.jpg
    final currentLocalFile = File('${avatarsDir.path}/avatar_${userId}_current.jpg');
    try {
      await sourceFile.copy(currentLocalFile.path);
    } catch (_) {}
    invalidateLocalAvatarCache(permanentPath);
    invalidateLocalAvatarCache(currentLocalFile.path);

    final AvatarCropSpec? cropSpec = AvatarCropSpec.tryParseParam(avatarCrop) ??
        AvatarCropSpec.split(sourcePath).crop;
    final String permanentEntry =
        cropSpec != null ? cropSpec.attachToUrl(permanentPath) : permanentPath;
    final String currentEntry = cropSpec != null
        ? cropSpec.attachToUrl(currentLocalFile.path)
        : currentLocalFile.path;

    final String? permanentKey = canonicalAvatarKey(permanentEntry);
    if (permanentKey != null) {
      _cancelledPendingKeys.remove(permanentKey);
      _syncedByLocalKey.remove(permanentKey);
    }

    // 2. Добавляем путь в очередь отложенной загрузки
    final pendingList = prefs.getStringList(_pendingKey(userId)) ?? <String>[];
    final alreadyPending = pendingList.any(
      (p) => canonicalAvatarKey(p) == permanentKey,
    );
    if (!alreadyPending) {
      pendingList.add(permanentEntry);
      await prefs.setStringList(_pendingKey(userId), pendingList);
    }

    // 3. Обновляем локальную историю аватарок (новейшая первая)
    final historyList = prefs.getStringList(_historyKey(userId)) ?? <String>[];
    historyList.removeWhere((p) => canonicalAvatarKey(p) == permanentKey);
    historyList.insert(0, permanentEntry);
    await prefs.setStringList(
      _historyKey(userId),
      deduplicateAvatarUrls(historyList),
    );

    // 4. Мгновенно обновляем текущий аватар в AccountManager
    await _accountManager.updateAccountProfile(
      userId,
      avatarUrl: permanentEntry,
      localAvatarPath: currentEntry,
    );

    notifyListeners();

    // 5. Запускаем фоновую очередированную синхронизацию с сервером
    syncPendingAvatar(userId);

    return permanentEntry;
  }

  /// Возвращает список всех несинхронизированных локальных путей аватарок.
  Future<List<String>> getPendingAvatarPaths(String userId) async {
    if (kIsWeb) return <String>[];
    final prefs = await SharedPreferences.getInstance();
    final list = prefs.getStringList(_pendingKey(userId)) ?? <String>[];
    final existing = <String>[];
    for (final p in list) {
      final clean = stripAvatarCropFragment(p) ?? p;
      if (await File(clean).exists()) {
        existing.add(p);
      }
    }
    return deduplicateAvatarUrls(existing);
  }

  /// Возвращает локальную историю аватарок пользователя.
  Future<List<String>> getLocalAvatarUrls(String userId) async {
    final prefs = await SharedPreferences.getInstance();
    final list = prefs.getStringList(_historyKey(userId)) ?? <String>[];
    final validList = <String>[];
    for (final p in list) {
      final clean = stripAvatarCropFragment(p) ?? p;
      if (clean.startsWith('http://') ||
          clean.startsWith('https://') ||
          clean.startsWith('/api/') ||
          clean.startsWith('/avatars/') ||
          clean.startsWith('data:') ||
          (!kIsWeb && await File(clean).exists())) {
        validList.add(p);
      }
    }
    return deduplicateAvatarUrls(validList);
  }

  /// Удаляет аватар из локальной истории, очереди и с диска (если это локальный файл).
  Future<void> removeAvatar(
    String userId,
    String avatarUrlOrPath, {
    bool notify = true,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final cleanTarget = stripAvatarCropFragment(avatarUrlOrPath) ?? avatarUrlOrPath;
    final targetKey = canonicalAvatarKey(avatarUrlOrPath) ?? cleanTarget;

    final Set<String> keysToRemove = <String>{targetKey, cleanTarget};
    // Match both local -> remote and remote -> local synced aliases.
    final SyncedAvatarRecord? syncedFromLocal = _syncedByLocalKey.remove(targetKey);
    if (syncedFromLocal != null) {
      final rKey = canonicalAvatarKey(syncedFromLocal.remoteUrl);
      if (rKey != null) keysToRemove.add(rKey);
    }
    final List<String> matchingLocalKeys = <String>[];
    _syncedByLocalKey.forEach((localKey, record) {
      final rKey = canonicalAvatarKey(record.remoteUrl);
      if (rKey != null && keysToRemove.contains(rKey)) {
        matchingLocalKeys.add(localKey);
      }
    });
    for (final localKey in matchingLocalKeys) {
      _syncedByLocalKey.remove(localKey);
      keysToRemove.add(localKey);
    }
    for (final k in keysToRemove) {
      _avatarIdByCanonicalKey.remove(k);
    }

    bool matchesRemoval(String item) {
      final itemClean = stripAvatarCropFragment(item) ?? item;
      final itemKey = canonicalAvatarKey(item) ?? itemClean;
      return item == avatarUrlOrPath ||
          keysToRemove.contains(itemClean) ||
          keysToRemove.contains(itemKey);
    }

    final pendingList = prefs.getStringList(_pendingKey(userId)) ?? <String>[];
    final prevPendingLen = pendingList.length;
    for (final item in pendingList) {
      if (matchesRemoval(item)) {
        final k = canonicalAvatarKey(item);
        if (k != null) _cancelledPendingKeys.add(k);
      }
    }
    if (isLocalAvatarPath(cleanTarget)) {
      _cancelledPendingKeys.add(targetKey);
    }
    pendingList.removeWhere(matchesRemoval);
    if (pendingList.length != prevPendingLen) {
      await prefs.setStringList(_pendingKey(userId), pendingList);
    }

    final historyList = prefs.getStringList(_historyKey(userId)) ?? <String>[];
    final prevHistoryLen = historyList.length;
    historyList.removeWhere(matchesRemoval);
    if (historyList.length != prevHistoryLen) {
      await prefs.setStringList(_historyKey(userId), historyList);
    }

    if (isLocalAvatarPath(cleanTarget) && cleanTarget.contains('/avatars/')) {
      try {
        final f = File(cleanTarget);
        if (await f.exists()) {
          await f.delete();
        }
        invalidateLocalAvatarCache(cleanTarget);
      } catch (_) {}
    }
    if (notify) {
      notifyListeners();
    }
  }

  /// Очищает все локальные файлы и ключи аватарок конкретного пользователя (при выходе из аккаунта).
  Future<void> clearUserAvatars(String userId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_pendingKey(userId));
      await prefs.remove(_historyKey(userId));
      if (!kIsWeb) {
        final appDir = await getApplicationDocumentsDirectory();
        final avatarsDir = Directory('${appDir.path}/avatars');
        if (await avatarsDir.exists()) {
          await for (final entity in avatarsDir.list()) {
            if (entity is File && entity.path.contains('avatar_${userId}_')) {
              try {
                await entity.delete();
              } catch (_) {}
            }
          }
        }
      }
    } catch (_) {}
  }

  /// Последовательно синхронизирует все отложенные локальные аватары с сервером.
  Future<void> syncPendingAvatar(String userId) async {
    if (kIsWeb) return;
    if (_syncingUsers.contains(userId)) {
      debugPrint('[AvatarSyncService] Sync already in progress for userId=$userId');
      return;
    }

    final prefs = await SharedPreferences.getInstance();
    List<String> pendingList = prefs.getStringList(_pendingKey(userId)) ?? <String>[];

    if (pendingList.isEmpty) {
      return;
    }

    _syncingUsers.add(userId);
    debugPrint('[AvatarSyncService] Starting background queue upload for userId=$userId (count=${pendingList.length})');

    try {
      while (true) {
        pendingList = prefs.getStringList(_pendingKey(userId)) ?? <String>[];
        if (pendingList.isEmpty) break;

        final pendingEntry = pendingList.first;
        final pendingSplit = AvatarCropSpec.split(pendingEntry);
        final cleanPendingPath = pendingSplit.cleanUrl ?? pendingEntry;
        final pendingKey = canonicalAvatarKey(pendingEntry) ?? cleanPendingPath;
        final pendingFile = File(cleanPendingPath);

        if (!await pendingFile.exists()) {
          debugPrint('[AvatarSyncService] Pending file missing, skipping: $cleanPendingPath');
          pendingList.removeWhere((p) => canonicalAvatarKey(p) == pendingKey);
          await prefs.setStringList(_pendingKey(userId), pendingList);
          continue;
        }

        debugPrint('[AvatarSyncService] Uploading avatar in queue: $pendingEntry');
        final uploadResult = await AuthService.uploadAvatar(
          cleanPendingPath,
          avatarCrop: pendingSplit.crop?.toCompactParam(),
        );
        debugPrint('[AvatarSyncService] uploadAvatar result: $uploadResult');

        if (uploadResult['success'] == true) {
          final remoteAvatarUrl = uploadResult['avatar_url'] as String?;
          final uploadedAvatarId = _parseAvatarId(uploadResult['avatar_id']);
          if (remoteAvatarUrl != null && remoteAvatarUrl.isNotEmpty) {
            // Re-read pendingList after async network I/O and remove only THIS item.
            pendingList = prefs.getStringList(_pendingKey(userId)) ?? <String>[];
            pendingList.removeWhere((p) => canonicalAvatarKey(p) == pendingKey);
            await prefs.setStringList(_pendingKey(userId), pendingList);

            // If user deleted this avatar while upload was in-flight, revert it
            // immediately on the server instead of resurrecting a duplicate.
            if (_cancelledPendingKeys.remove(pendingKey)) {
              debugPrint(
                '[AvatarSyncService] Upload finished for already-deleted avatar ($pendingKey); deleting orphan avatarId=$uploadedAvatarId',
              );
              if (uploadedAvatarId != null) {
                unawaited(AuthService.deleteAvatar(avatarId: uploadedAvatarId));
              }
              continue;
            }

            final normalizedRemoteUrl =
                getValidAvatarUrl(remoteAvatarUrl) ?? remoteAvatarUrl;
            final cleanRemoteUrl =
                stripAvatarCropFragment(normalizedRemoteUrl) ?? normalizedRemoteUrl;
            final cleanRawRemoteUrl =
                stripAvatarCropFragment(remoteAvatarUrl) ?? remoteAvatarUrl;
            final cacheKey = AppConfig.cacheKeyForUrl(cleanRemoteUrl);

            // Кэшируем байты в DefaultCacheManager под тем же cacheKey, что и
            // CachedNetworkImage, чтобы переключение local -> remote было мгновенным.
            try {
              if (await pendingFile.exists()) {
                final bytes = await pendingFile.readAsBytes();
                await DefaultCacheManager().putFile(
                  cleanRemoteUrl,
                  bytes,
                  key: cacheKey,
                  fileExtension: 'jpg',
                );
                if (cleanRemoteUrl != cleanRawRemoteUrl) {
                  await DefaultCacheManager().putFile(
                    cleanRawRemoteUrl,
                    bytes,
                    key: AppConfig.cacheKeyForUrl(cleanRawRemoteUrl),
                    fileExtension: 'jpg',
                  );
                }
              }
            } catch (e) {
              debugPrint('[AvatarSyncService] Cache put error: $e');
            }

            // Record canonical local -> remote and remote -> avatarId mappings
            // so ProfileScreen/EditProfileScreen replace in-place without duplicating
            // and can delete immediately with the exact server avatar_id.
            _syncedByLocalKey[pendingKey] = SyncedAvatarRecord(
              remoteUrl: normalizedRemoteUrl,
              avatarId: uploadedAvatarId,
            );
            recordAvatarId(normalizedRemoteUrl, uploadedAvatarId);
            recordAvatarId(remoteAvatarUrl, uploadedAvatarId);

            // Обновляем историю: заменяем локальный путь на серверный URL без дублей.
            final historyList =
                prefs.getStringList(_historyKey(userId)) ?? <String>[];
            final idx = historyList.indexWhere(
              (item) => canonicalAvatarKey(item) == pendingKey,
            );
            if (idx != -1) {
              historyList[idx] = normalizedRemoteUrl;
            } else {
              historyList.insert(0, normalizedRemoteUrl);
            }
            await prefs.setStringList(
              _historyKey(userId),
              deduplicateAvatarUrls(historyList),
            );

            // Если этот аватар был текущим в AccountManager, обновляем его
            final currentAcc = _accountManager.currentAccount;
            if (currentAcc != null &&
                (canonicalAvatarKey(currentAcc.avatarUrl) == pendingKey ||
                    pendingList.isEmpty)) {
              await _accountManager.updateAccountProfile(
                userId,
                avatarUrl: normalizedRemoteUrl,
                localAvatarPath: pendingEntry,
              );
            }

            debugPrint('[AvatarSyncService] Successfully synced queued avatar for userId=$userId -> $normalizedRemoteUrl (id=$uploadedAvatarId)');
            notifyListeners();
          } else {
            break;
          }
        } else {
          debugPrint('[AvatarSyncService] Queue upload postponed for userId=$userId: ${uploadResult['message']}');
          break; // При ошибке сети останавливаем цикл до следующего восстановительного триггера
        }
      }
    } catch (e) {
      debugPrint('[AvatarSyncService] Background queue upload exception for userId=$userId: $e');
    } finally {
      _syncingUsers.remove(userId);
    }
  }
}
