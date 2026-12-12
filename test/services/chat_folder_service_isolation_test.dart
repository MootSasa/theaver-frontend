import 'dart:async';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:theaver/models/chat_folder.dart';
import 'package:theaver/services/account_manager.dart';
import 'package:theaver/services/chat_folder_service.dart';

class _RecordedRequest {
  final String method;
  final Uri url;
  final String? authHeader;
  final String body;
  final String? serviceUidAtDispatch;

  const _RecordedRequest({
    required this.method,
    required this.url,
    required this.authHeader,
    required this.body,
    required this.serviceUidAtDispatch,
  });
}

Account _makeAccount(String userId, String token) {
  return Account(
    userId: userId,
    token: token,
    username: 'user_$userId',
    displayName: 'User $userId',
    lastLogin: DateTime.utc(2026, 12, 11, 12, 0),
  );
}

String _encodeFolders(List<ChatFolder> folders) =>
    jsonEncode(folders.map((f) => f.toJson()).toList());

http.Response _jsonResponse(Map<String, dynamic> body, [int statusCode = 200]) =>
    http.Response.bytes(
      utf8.encode(jsonEncode(body)),
      statusCode,
      headers: const {'content-type': 'application/json; charset=utf-8'},
    );

List<String> _decodeFolderIds(String? raw) {
  if (raw == null || raw.isEmpty) return const [];
  final list = jsonDecode(raw) as List<dynamic>;
  return list
      .map((item) => ChatFolder.fromJson(item as Map<String, dynamic>).id)
      .toList();
}

Future<void> _settleAsync() async {
  for (int i = 0; i < 6; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final accountManager = AccountManager();
  final folderService = ChatFolderService();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await accountManager.init();
    await accountManager.clearAll();
    await folderService.switchUser(null, force: true, syncCloud: false);
  });

  tearDown(() async {
    await accountManager.clearAll();
    await folderService.switchUser(null, force: true, syncCloud: false);
  });

  group('ChatFolderService cross-account isolation', () {
    test(
      'isolated switchUser without AccountManager isolates SharedPreferences keys and in-memory folders',
      () async {
        expect(accountManager.currentAccount, isNull);

        await folderService.switchUser('user_A', force: true, syncCloud: false);
        expect(folderService.currentUserId, 'user_A');

        const workA = ChatFolder(
          id: 'work_a',
          name: 'Work A',
          includedTypes: [ChatFolder.typeGroup],
        );
        await folderService.addFolder(workA);
        expect(folderService.folders.map((f) => f.id), contains('work_a'));

        await folderService.switchUser('user_B', force: true, syncCloud: false);
        expect(folderService.currentUserId, 'user_B');
        expect(
          folderService.folders.map((f) => f.id),
          isNot(contains('work_a')),
        );

        const gamingB = ChatFolder(
          id: 'gaming_b',
          name: 'Gaming B',
          includedTypes: [ChatFolder.typeChannel],
        );
        await folderService.addFolder(gamingB);
        expect(folderService.folders.map((f) => f.id), contains('gaming_b'));

        final prefs = await SharedPreferences.getInstance();
        expect(
          _decodeFolderIds(prefs.getString('user_user_A_chat_folders')),
          allOf(contains('work_a'), isNot(contains('gaming_b'))),
        );
        expect(
          _decodeFolderIds(prefs.getString('user_user_B_chat_folders')),
          allOf(contains('gaming_b'), isNot(contains('work_a'))),
        );

        // Switching back restores each account's exact folders.
        await folderService.switchUser('user_A', force: true, syncCloud: false);
        expect(
          folderService.folders.map((f) => f.id),
          allOf(contains('work_a'), isNot(contains('gaming_b'))),
        );

        await folderService.switchUser('user_B', force: true, syncCloud: false);
        expect(
          folderService.folders.map((f) => f.id),
          allOf(contains('gaming_b'), isNot(contains('work_a'))),
        );
      },
    );

    test(
      'AccountManager switch isolates local SharedPreferences keys and in-memory folders',
      () async {
        final requests = <_RecordedRequest>[];
        final mockClient = MockClient((req) async {
          requests.add(
            _RecordedRequest(
              method: req.method,
              url: req.url,
              authHeader: req.headers['Authorization'],
              body: req.body,
              serviceUidAtDispatch: folderService.currentUserId,
            ),
          );
          return _jsonResponse({'success': true, 'folders': []});
        });

        await http.runWithClient(() async {
          await accountManager.addAccount(_makeAccount('user_A', 'token_A'));
          await accountManager.addAccount(_makeAccount('user_B', 'token_B'));
          await accountManager.setCurrentAccount('user_A');
          await folderService.init(syncCloud: false);

          const workA = ChatFolder(
            id: 'work_a',
            name: 'Work A',
            includedTypes: [ChatFolder.typeGroup],
          );
          await folderService.addFolder(workA);
          await _settleAsync();

          await accountManager.setCurrentAccount('user_B');
          await _settleAsync();

          expect(folderService.currentUserId, 'user_B');
          expect(
            folderService.folders.map((f) => f.id),
            isNot(contains('work_a')),
          );

          final prefs = await SharedPreferences.getInstance();
          expect(
            _decodeFolderIds(prefs.getString('user_user_A_chat_folders')),
            contains('work_a'),
          );
          expect(
            _decodeFolderIds(prefs.getString('user_user_B_chat_folders')),
            isNot(contains('work_a')),
          );
          // Account A's push used token_A, never token_B.
          final putsWithWorkA = requests.where(
            (r) => r.method == 'PUT' && r.body.contains('work_a'),
          );
          expect(putsWithWorkA, isNotEmpty);
          expect(
            putsWithWorkA.every((r) => r.authHeader == 'Bearer token_A'),
            isTrue,
          );
        }, () => mockClient);
      },
    );

    test(
      'pre-notifyListeners window after setCurrentAccount(B) blocks Account A syncFromCloud, saveFolders, addFolder, updateFolder, reorderFolders, and removeFolder',
      () async {
        final bCloudFolders = [
          ChatFolder.defaults.first,
          const ChatFolder(
            id: 'b_cloud_only',
            name: 'B Cloud Only',
            order: 1,
          ),
        ];
        final bLocalFolders = [
          ChatFolder.defaults.first,
          const ChatFolder(
            id: 'b_local_seed',
            name: 'B Local Seed',
            order: 1,
          ),
          const ChatFolder(
            id: 'communities',
            name: 'Сообщества',
            iconName: 'community',
            includedTypes: [ChatFolder.typeCommunity],
            order: 2,
          ),
        ];
        final aLocalFolders = [
          ChatFolder.defaults.first,
          const ChatFolder(
            id: 'work_a',
            name: 'Work A',
            order: 1,
          ),
          const ChatFolder(
            id: 'communities',
            name: 'Сообщества',
            iconName: 'community',
            includedTypes: [ChatFolder.typeCommunity],
            order: 2,
          ),
        ];

        SharedPreferences.setMockInitialValues({
          'user_user_A_chat_folders': _encodeFolders(aLocalFolders),
          'user_user_A_folders_communities_seeded_v1': true,
          'user_user_B_chat_folders': _encodeFolders(bLocalFolders),
          'user_user_B_folders_communities_seeded_v1': true,
        });
        await accountManager.init();
        await accountManager.addAccount(_makeAccount('user_A', 'token_A'));
        await accountManager.addAccount(_makeAccount('user_B', 'token_B'));
        await accountManager.setCurrentAccount('user_A');
        await folderService.init(syncCloud: false);
        expect(folderService.currentUserId, 'user_A');
        expect(folderService.folders.map((f) => f.id), contains('work_a'));

        final requests = <_RecordedRequest>[];
        final mockClient = MockClient((req) async {
          requests.add(
            _RecordedRequest(
              method: req.method,
              url: req.url,
              authHeader: req.headers['Authorization'],
              body: req.body,
              serviceUidAtDispatch: folderService.currentUserId,
            ),
          );
          if (req.method == 'GET' &&
              req.headers['Authorization'] == 'Bearer token_B') {
            return _jsonResponse({
              'success': true,
              'folders': bCloudFolders.map((f) => f.toJson()).toList(),
            });
          }
          return _jsonResponse({'success': true, 'folders': []});
        });

        await http.runWithClient(() async {
          // Trigger AccountManager.setCurrentAccount('user_B') WITHOUT awaiting it.
          // _currentAccount mutates synchronously to user_B before _saveAccounts()
          // finishes and fires notifyListeners() -> ChatFolderService._onAccountChanged().
          final switchFuture = accountManager.setCurrentAccount('user_B');

          // Confirm we are inside the exact pre-notify race window.
          expect(accountManager.currentAccount?.userId, 'user_B');
          expect(accountManager.currentAccount?.token, 'token_B');
          expect(folderService.currentUserId, 'user_A');

          final staleSync = folderService.syncFromCloud();
          final staleSave = folderService.saveFolders([
            ChatFolder.defaults.first,
            const ChatFolder(id: 'stale_save_a', name: 'Stale Save A'),
          ]);
          final staleAdd = folderService.addFolder(
            const ChatFolder(id: 'stale_add_a', name: 'Stale Add A'),
          );
          final staleUpdate = folderService.updateFolder(
            const ChatFolder(id: 'work_a', name: 'Mutated Work A', order: 1),
          );
          final staleReorder = folderService.reorderFolders(0, 2);
          final staleRemoveCommunities =
              folderService.removeFolder('communities');
          final staleRemoveWork = folderService.removeFolder('work_a');

          await Future.wait([
            switchFuture,
            staleSync,
            staleSave,
            staleAdd,
            staleUpdate,
            staleReorder,
            staleRemoveCommunities,
            staleRemoveWork,
          ]);
          await _settleAsync();

          // No PUT request may ever be sent by stale Account A operations.
          expect(requests.where((r) => r.method == 'PUT'), isEmpty);

          // No HTTP request may have been dispatched while serviceUid was still user_A.
          expect(
            requests.where((r) => r.serviceUidAtDispatch == 'user_A'),
            isEmpty,
          );

          // Account A's local storage must NOT contain Account B's cloud folders or stale writes.
          final prefs = await SharedPreferences.getInstance();
          final aIds = _decodeFolderIds(
            prefs.getString('user_user_A_chat_folders'),
          );
          expect(aIds, equals(['all', 'work_a', 'communities']));

          // Account B's in-memory and local folders must reflect B's cloud folders,
          // never polluted by Account A's stale writes.
          expect(folderService.currentUserId, 'user_B');
          expect(
            folderService.folders.map((f) => f.id).toList(),
            equals(['all', 'b_cloud_only']),
          );
          expect(
            _decodeFolderIds(prefs.getString('user_user_B_chat_folders')),
            equals(['all', 'b_cloud_only']),
          );
        }, () => mockClient);
      },
    );

    test(
      'in-flight syncFromCloud for Account A discards non-empty cloud response when account switches to B',
      () async {
        final bLocalFolders = [
          ChatFolder.defaults.first,
          const ChatFolder(id: 'b_keep', name: 'B Keep', order: 1),
        ];
        final aLocalFolders = [
          ChatFolder.defaults.first,
          const ChatFolder(id: 'a_initial', name: 'A Initial', order: 1),
        ];

        SharedPreferences.setMockInitialValues({
          'user_user_A_chat_folders': _encodeFolders(aLocalFolders),
          'user_user_A_folders_communities_seeded_v1': true,
          'user_user_B_chat_folders': _encodeFolders(bLocalFolders),
          'user_user_B_folders_communities_seeded_v1': true,
        });
        await accountManager.init();
        await accountManager.addAccount(_makeAccount('user_A', 'token_A'));
        await accountManager.addAccount(_makeAccount('user_B', 'token_B'));
        await accountManager.setCurrentAccount('user_A');
        await folderService.init(syncCloud: false);

        final aGetStarted = Completer<void>();
        final aGetResponse = Completer<http.Response>();
        final requests = <_RecordedRequest>[];

        final mockClient = MockClient((req) async {
          requests.add(
            _RecordedRequest(
              method: req.method,
              url: req.url,
              authHeader: req.headers['Authorization'],
              body: req.body,
              serviceUidAtDispatch: folderService.currentUserId,
            ),
          );
          if (req.method == 'GET' &&
              req.headers['Authorization'] == 'Bearer token_A') {
            if (!aGetStarted.isCompleted) aGetStarted.complete();
            return aGetResponse.future;
          }
          // Account B returns its own folders
          return _jsonResponse({
            'success': true,
            'folders': bLocalFolders.map((f) => f.toJson()).toList(),
          });
        });

        await http.runWithClient(() async {
          final aSyncFuture = folderService.syncFromCloud();
          await aGetStarted.future;

          // Switch to Account B while Account A's GET is still in flight.
          await accountManager.setCurrentAccount('user_B');
          await _settleAsync();

          // Now complete Account A's stale GET with A's cloud folders.
          aGetResponse.complete(
            _jsonResponse({
              'success': true,
              'folders': [
                ChatFolder.defaults.first.toJson(),
                const ChatFolder(
                  id: 'cloud_from_a',
                  name: 'Cloud From A',
                  order: 1,
                ).toJson(),
              ],
            }),
          );
          await aSyncFuture;
          await _settleAsync();

          expect(folderService.currentUserId, 'user_B');
          expect(
            folderService.folders.map((f) => f.id).toList(),
            equals(['all', 'b_keep']),
          );

          final prefs = await SharedPreferences.getInstance();
          expect(
            _decodeFolderIds(prefs.getString('user_user_B_chat_folders')),
            equals(['all', 'b_keep']),
          );
          expect(
            _decodeFolderIds(prefs.getString('user_user_A_chat_folders')),
            equals(['all', 'a_initial']),
          );
        }, () => mockClient);
      },
    );

    test(
      'in-flight syncFromCloud empty-cloud push path does NOT push Account A folders with Account B token',
      () async {
        final aLocalFolders = [
          ChatFolder.defaults.first,
          const ChatFolder(id: 'secret_a_folder', name: 'Secret A', order: 1),
        ];
        final bLocalFolders = [
          ChatFolder.defaults.first,
          const ChatFolder(id: 'b_existing', name: 'B Existing', order: 1),
        ];

        SharedPreferences.setMockInitialValues({
          'user_user_A_chat_folders': _encodeFolders(aLocalFolders),
          'user_user_A_folders_communities_seeded_v1': true,
          'user_user_B_chat_folders': _encodeFolders(bLocalFolders),
          'user_user_B_folders_communities_seeded_v1': true,
        });
        await accountManager.init();
        await accountManager.addAccount(_makeAccount('user_A', 'token_A'));
        await accountManager.addAccount(_makeAccount('user_B', 'token_B'));
        await accountManager.setCurrentAccount('user_A');
        await folderService.init(syncCloud: false);

        final aGetStarted = Completer<void>();
        final aGetResponse = Completer<http.Response>();
        final requests = <_RecordedRequest>[];

        final mockClient = MockClient((req) async {
          requests.add(
            _RecordedRequest(
              method: req.method,
              url: req.url,
              authHeader: req.headers['Authorization'],
              body: req.body,
              serviceUidAtDispatch: folderService.currentUserId,
            ),
          );
          if (req.method == 'GET' &&
              req.headers['Authorization'] == 'Bearer token_A') {
            if (!aGetStarted.isCompleted) aGetStarted.complete();
            return aGetResponse.future;
          }
          return _jsonResponse({
            'success': true,
            'folders': bLocalFolders.map((f) => f.toJson()).toList(),
          });
        });

        await http.runWithClient(() async {
          final aSyncFuture = folderService.syncFromCloud();
          await aGetStarted.future;

          // Begin switching to B (pre-notify window!) and immediately resolve A's GET with empty list.
          final switchFuture = accountManager.setCurrentAccount('user_B');
          expect(accountManager.currentAccount?.userId, 'user_B');
          expect(folderService.currentUserId, 'user_A');

          aGetResponse.complete(
            _jsonResponse({'success': true, 'folders': []}),
          );

          await Future.wait([aSyncFuture, switchFuture]);
          await _settleAsync();

          // Account A must NOT push its local folders to cloud with Account B's token (or at all).
          expect(requests.where((r) => r.method == 'PUT'), isEmpty);
          expect(
            requests.where((r) => r.body.contains('secret_a_folder')),
            isEmpty,
          );
        }, () => mockClient);
      },
    );

    test(
      'removeFolder(communities) and saveFolders abort across async await when account switches to B',
      () async {
        final aLocalFolders = [
          ChatFolder.defaults.first,
          const ChatFolder(
            id: 'communities',
            name: 'Сообщества',
            iconName: 'community',
            includedTypes: [ChatFolder.typeCommunity],
            order: 1,
          ),
          const ChatFolder(id: 'only_a', name: 'Only A', order: 2),
        ];
        final bLocalFolders = [
          ChatFolder.defaults.first,
          const ChatFolder(
            id: 'communities',
            name: 'Сообщества',
            iconName: 'community',
            includedTypes: [ChatFolder.typeCommunity],
            order: 1,
          ),
          const ChatFolder(id: 'only_b', name: 'Only B', order: 2),
        ];

        SharedPreferences.setMockInitialValues({
          'user_user_A_chat_folders': _encodeFolders(aLocalFolders),
          'user_user_A_folders_communities_seeded_v1': true,
          'user_user_B_chat_folders': _encodeFolders(bLocalFolders),
          'user_user_B_folders_communities_seeded_v1': true,
        });
        await accountManager.init();
        await accountManager.addAccount(_makeAccount('user_A', 'token_A'));
        await accountManager.addAccount(_makeAccount('user_B', 'token_B'));
        await accountManager.setCurrentAccount('user_A');
        await folderService.init(syncCloud: false);

        final requests = <_RecordedRequest>[];
        final mockClient = MockClient((req) async {
          requests.add(
            _RecordedRequest(
              method: req.method,
              url: req.url,
              authHeader: req.headers['Authorization'],
              body: req.body,
              serviceUidAtDispatch: folderService.currentUserId,
            ),
          );
          return _jsonResponse({
            'success': true,
            'folders': bLocalFolders.map((f) => f.toJson()).toList(),
          });
        });

        await http.runWithClient(() async {
          // 1. Start removeFolder('communities') for Account A and immediately switch to B
          //    while removeFolder is suspended on await SharedPreferences / setBool.
          final removeFuture = folderService.removeFolder('communities');
          final switchFuture = accountManager.setCurrentAccount('user_B');

          await Future.wait([removeFuture, switchFuture]);
          await _settleAsync();

          expect(folderService.currentUserId, 'user_B');
          expect(
            folderService.folders.map((f) => f.id).toList(),
            equals(['all', 'communities', 'only_b']),
          );
          final prefs = await SharedPreferences.getInstance();
          expect(
            _decodeFolderIds(prefs.getString('user_user_B_chat_folders')),
            equals(['all', 'communities', 'only_b']),
          );
          expect(requests.where((r) => r.method == 'PUT'), isEmpty);

          // 2. Now switch back to A, start saveFolders(...) and immediately switch to B.
          await accountManager.setCurrentAccount('user_A');
          await folderService.switchUser('user_A', force: true, syncCloud: false);
          requests.clear();

          final saveFuture = folderService.saveFolders([
            ChatFolder.defaults.first,
            const ChatFolder(id: 'a_race_overwrite', name: 'A Race Overwrite'),
          ]);
          final switchBackToB = accountManager.setCurrentAccount('user_B');

          await Future.wait([saveFuture, switchBackToB]);
          await _settleAsync();

          expect(folderService.currentUserId, 'user_B');
          expect(
            folderService.folders.map((f) => f.id).toList(),
            equals(['all', 'communities', 'only_b']),
          );
          expect(
            _decodeFolderIds(prefs.getString('user_user_B_chat_folders')),
            equals(['all', 'communities', 'only_b']),
          );
          expect(requests.where((r) => r.method == 'PUT'), isEmpty);
        }, () => mockClient);
      },
    );

    test(
      'pre-notifyListeners logout (clearCurrentAccount) blocks stale syncFromCloud and saveFolders',
      () async {
        final aLocalFolders = [
          ChatFolder.defaults.first,
          const ChatFolder(id: 'keep_a', name: 'Keep A', order: 1),
        ];
        SharedPreferences.setMockInitialValues({
          'user_user_A_chat_folders': _encodeFolders(aLocalFolders),
          'user_user_A_folders_communities_seeded_v1': true,
        });
        await accountManager.init();
        await accountManager.addAccount(_makeAccount('user_A', 'token_A'));
        await accountManager.setCurrentAccount('user_A');
        await folderService.init(syncCloud: false);

        final requests = <_RecordedRequest>[];
        final mockClient = MockClient((req) async {
          requests.add(
            _RecordedRequest(
              method: req.method,
              url: req.url,
              authHeader: req.headers['Authorization'],
              body: req.body,
              serviceUidAtDispatch: folderService.currentUserId,
            ),
          );
          return _jsonResponse({'success': true, 'folders': []});
        });

        await http.runWithClient(() async {
          final logoutFuture = accountManager.clearCurrentAccount();
          expect(accountManager.currentAccount, isNull);
          expect(folderService.currentUserId, 'user_A');

          final staleSync = folderService.syncFromCloud();
          final staleSave = folderService.saveFolders([
            ChatFolder.defaults.first,
            const ChatFolder(id: 'after_logout', name: 'After Logout'),
          ]);

          await Future.wait([logoutFuture, staleSync, staleSave]);
          await _settleAsync();

          expect(requests, isEmpty);
          final prefs = await SharedPreferences.getInstance();
          expect(
            _decodeFolderIds(prefs.getString('user_user_A_chat_folders')),
            equals(['all', 'keep_a']),
          );
        }, () => mockClient);
      },
    );

    test(
      'runWithoutAccountListener invalidates in-flight sync from outgoing account',
      () async {
        final aLocalFolders = [
          ChatFolder.defaults.first,
          const ChatFolder(id: 'a_local', name: 'A Local', order: 1),
        ];
        final bLocalFolders = [
          ChatFolder.defaults.first,
          const ChatFolder(id: 'b_local', name: 'B Local', order: 1),
        ];
        SharedPreferences.setMockInitialValues({
          'user_user_A_chat_folders': _encodeFolders(aLocalFolders),
          'user_user_A_folders_communities_seeded_v1': true,
          'user_user_B_chat_folders': _encodeFolders(bLocalFolders),
          'user_user_B_folders_communities_seeded_v1': true,
        });
        await accountManager.init();
        await accountManager.addAccount(_makeAccount('user_A', 'token_A'));
        await accountManager.addAccount(_makeAccount('user_B', 'token_B'));
        await accountManager.setCurrentAccount('user_A');
        await folderService.init(syncCloud: false);

        final aGetStarted = Completer<void>();
        final aGetResponse = Completer<http.Response>();
        final requests = <_RecordedRequest>[];

        final mockClient = MockClient((req) async {
          requests.add(
            _RecordedRequest(
              method: req.method,
              url: req.url,
              authHeader: req.headers['Authorization'],
              body: req.body,
              serviceUidAtDispatch: folderService.currentUserId,
            ),
          );
          if (req.method == 'GET' &&
              req.headers['Authorization'] == 'Bearer token_A') {
            if (!aGetStarted.isCompleted) aGetStarted.complete();
            return aGetResponse.future;
          }
          return _jsonResponse({'success': true, 'folders': []});
        });

        await http.runWithClient(() async {
          final aSyncFuture = folderService.syncFromCloud();
          await aGetStarted.future;

          await folderService.runWithoutAccountListener(() async {
            await accountManager.setCurrentAccount('user_B');
          });

          // Listener was suppressed, so currentUserId is still user_A,
          // yet epoch incremented and currentAccount is user_B.
          expect(folderService.currentUserId, 'user_A');
          expect(accountManager.currentAccount?.userId, 'user_B');

          aGetResponse.complete(
            _jsonResponse({
              'success': true,
              'folders': [
                ChatFolder.defaults.first.toJson(),
                const ChatFolder(
                  id: 'late_cloud_a',
                  name: 'Late Cloud A',
                  order: 1,
                ).toJson(),
              ],
            }),
          );
          await aSyncFuture;

          // Calling syncFromCloud before explicit switchUser must also abort cleanly.
          await folderService.syncFromCloud();
          await _settleAsync();

          expect(requests.length, 1);
          expect(
            folderService.folders.map((f) => f.id),
            isNot(contains('late_cloud_a')),
          );

          // Explicit switchUser loads Account B cleanly.
          await folderService.switchUser('user_B', force: true, syncCloud: false);
          expect(
            folderService.folders.map((f) => f.id).toList(),
            equals(['all', 'b_local']),
          );
        }, () => mockClient);
      },
    );

    test(
      'active owner syncFromCloud, saveFolders, and removeFolder(communities) persist locally and sync with owner token',
      () async {
        await accountManager.addAccount(_makeAccount('user_A', 'token_A'));
        await accountManager.setCurrentAccount('user_A');
        await folderService.init(syncCloud: false);

        final requests = <_RecordedRequest>[];
        final cloudFolders = [
          ChatFolder.defaults.first,
          const ChatFolder(
            id: 'communities',
            name: 'Сообщества',
            iconName: 'community',
            includedTypes: [ChatFolder.typeCommunity],
            order: 1,
          ),
          const ChatFolder(id: 'cloud_work', name: 'Cloud Work', order: 2),
        ];

        final mockClient = MockClient((req) async {
          requests.add(
            _RecordedRequest(
              method: req.method,
              url: req.url,
              authHeader: req.headers['Authorization'],
              body: req.body,
              serviceUidAtDispatch: folderService.currentUserId,
            ),
          );
          if (req.method == 'GET') {
            return _jsonResponse({
              'success': true,
              'folders': cloudFolders.map((f) => f.toJson()).toList(),
            });
          }
          return _jsonResponse({'success': true});
        });

        await http.runWithClient(() async {
          await folderService.syncFromCloud();
          expect(
            folderService.folders.map((f) => f.id).toList(),
            equals(['all', 'communities', 'cloud_work']),
          );
          expect(requests.length, 1);
          expect(requests.first.method, 'GET');
          expect(requests.first.authHeader, 'Bearer token_A');

          await folderService.removeFolder('communities');
          await _settleAsync();

          expect(
            folderService.folders.map((f) => f.id).toList(),
            equals(['all', 'cloud_work']),
          );

          final prefs = await SharedPreferences.getInstance();
          expect(
            prefs.getBool('user_user_A_folders_communities_seeded_v1'),
            isTrue,
          );
          expect(
            _decodeFolderIds(prefs.getString('user_user_A_chat_folders')),
            equals(['all', 'cloud_work']),
          );

          final puts = requests.where((r) => r.method == 'PUT').toList();
          expect(puts.length, 1);
          expect(puts.first.authHeader, 'Bearer token_A');
          final putBody = jsonDecode(puts.first.body) as Map<String, dynamic>;
          final putIds = (putBody['folders'] as List<dynamic>)
              .map((e) => (e as Map<String, dynamic>)['id'])
              .toList();
          expect(putIds, equals(['all', 'cloud_work']));
        }, () => mockClient);
      },
    );
  });
}
