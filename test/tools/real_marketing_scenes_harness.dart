import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_easy/liquid_glass_easy.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:theaver/l10n/app_localizations.dart';
import 'package:theaver/models/call_models.dart';
import 'package:theaver/models/chat_folder.dart';
import 'package:theaver/screens/call/group_call_screen.dart';
import 'package:theaver/screens/chat/private_chat_screen.dart';
import 'package:theaver/screens/main/main_screen.dart';
import 'package:theaver/services/account_manager.dart';
import 'package:theaver/services/app_lock_service.dart';
import 'package:theaver/services/banking_cards_provider.dart';
import 'package:theaver/services/bot_service.dart';
import 'package:theaver/services/call_state_provider.dart';
import 'package:theaver/services/chat_folder_service.dart';
import 'package:theaver/services/chat_instant_cache.dart';
import 'package:theaver/services/chat_service.dart';
import 'package:theaver/services/contacts_service.dart';
import 'package:theaver/services/database/app_database.dart';
import 'package:theaver/services/display_cutout_service.dart';
import 'package:theaver/services/emoji_haptic_service.dart';
import 'package:theaver/services/liquid_glass_provider.dart';
import 'package:theaver/services/media_cache_manager.dart';
import 'package:theaver/services/notification_settings_provider.dart';
import 'package:theaver/services/peer_customization_cache.dart';
import 'package:theaver/services/power_saving_provider.dart';
import 'package:theaver/services/privacy_settings_provider.dart';
import 'package:theaver/services/profile_instant_cache.dart';
import 'package:theaver/services/profile_theme_provider.dart';
import 'package:theaver/services/settings_service.dart';
import 'package:theaver/services/tiling_layout_controller.dart';
import 'package:theaver/services/unread_count_provider.dart';
import 'package:theaver/services/wallpaper_provider.dart';
import 'package:theaver/services/wallet_security_provider.dart';
import 'package:theaver/services/websocket_service.dart';
import 'package:theaver/theme/theme_provider.dart';
import 'package:theaver/utils/emoji_utils.dart';
import 'package:theaver/utils/image_utils.dart';
import 'package:theaver/widgets/bot/mini_app_webview_sheet.dart';
import 'package:theaver/widgets/tiling/tile_viewport_scope.dart';
import 'package:theaver/widgets/tiling/tiling_workspace_scaffold.dart';

class JsonAssetLocalizations extends AppLocalizations {
  JsonAssetLocalizations(
    super.locale,
    this._primaryMap,
    this._fallbackMap,
  );

  final Map<String, String> _primaryMap;
  final Map<String, String> _fallbackMap;

  @override
  bool hasKey(String key) =>
      _primaryMap.containsKey(key) || _fallbackMap.containsKey(key);

  @override
  String translate(String key, [Map<String, String>? params]) {
    var str = _primaryMap[key] ?? _fallbackMap[key] ?? key;
    if (params != null && params.isNotEmpty) {
      params.forEach((k, v) {
        str = str.replaceAll('{$k}', v);
      });
    }
    return str;
  }
}

class FixedL10nDelegate extends LocalizationsDelegate<AppLocalizations> {
  const FixedL10nDelegate(this.l10n);

  final AppLocalizations l10n;

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<AppLocalizations> load(Locale locale) async => l10n;

  @override
  bool shouldReload(FixedL10nDelegate old) => old.l10n != l10n;
}

Future<Map<String, String>> readL10nJson(String code) async {
  final file = File('assets/l10n/$code.json');
  final raw = await file.readAsString();
  final decoded = jsonDecode(raw) as Map<String, dynamic>;
  return decoded.map((k, v) => MapEntry(k, v.toString()));
}

Future<void> loadFontFiles(String family, List<String> paths) async {
  final loader = FontLoader(family);
  var loadedAny = false;
  for (final p in paths) {
    final f = File(p);
    if (await f.exists()) {
      final bytes = await f.readAsBytes();
      loader.addFont(Future<ByteData>.value(ByteData.sublistView(bytes)));
      loadedAny = true;
    }
  }
  if (loadedAny) {
    await loader.load();
  }
}

Future<void> registerRealAppFonts() async {
  const emojiFontPaths = <String>[
    '/mnt/c/Windows/Fonts/seguiemj.ttf',
    '/usr/share/fonts/truetype/noto/NotoColorEmoji.ttf',
    'assets/fonts/AppleColorEmoji.ttf',
  ];
  final existingEmojiFonts = <String>[];
  for (final p in emojiFontPaths) {
    if (await File(p).exists()) {
      existingEmojiFonts.add(p);
    }
  }

  final uiCandidates = <String>[
    '/mnt/c/Windows/Fonts/segoeui.ttf',
    '/mnt/c/Windows/Fonts/seguisb.ttf',
    '/mnt/c/Windows/Fonts/segoeuib.ttf',
    '/mnt/c/Windows/Fonts/segoeuii.ttf',
    '/home/mootsasa/.fonts/Roboto-Regular.ttf',
    '/home/mootsasa/.fonts/Roboto-Medium.ttf',
    '/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf',
    '/usr/share/fonts/truetype/noto/NotoSans-Bold.ttf',
    '/usr/share/fonts/truetype/noto/NotoSans-Italic.ttf',
  ];
  final existingUiFonts = <String>[];
  for (final p in uiCandidates) {
    if (await File(p).exists()) {
      existingUiFonts.add(p);
      if (existingUiFonts.length >= 4 &&
          p.contains('/mnt/c/Windows/Fonts/segoeui')) {
        continue;
      }
    }
  }
  final uiPaths = existingUiFonts.take(4).toList();
  for (final family in [
    'Roboto',
    'Noto Sans',
    'FlutterTest',
    'Ahem',
    'sans-serif',
    'Inter',
    '.SF Pro Text',
    '.SF Pro Display',
    'SF Pro Text',
    'SF Pro Display',
  ]) {
    await loadFontFiles(family, uiPaths);
  }

  await loadFontFiles('JetBrains Mono', [
    '/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf',
    '/usr/share/fonts/truetype/dejavu/DejaVuSansMono-Bold.ttf',
  ]);
  await loadFontFiles('monospace', [
    '/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf',
    '/usr/share/fonts/truetype/dejavu/DejaVuSansMono-Bold.ttf',
  ]);

  const seguiEmojiPath = '/mnt/c/Windows/Fonts/seguiemj.ttf';
  const notoEmojiPath = '/usr/share/fonts/truetype/noto/NotoColorEmoji.ttf';
  final primaryEmojiPaths = File(seguiEmojiPath).existsSync()
      ? const [seguiEmojiPath]
      : existingEmojiFonts;
  for (final emojiFamily in [
    'AppleEmoji',
    'Apple Color Emoji',
    'AppleColorEmoji',
    'Segoe UI Emoji',
  ]) {
    await loadFontFiles(emojiFamily, primaryEmojiPaths);
  }
  final notoEmojiPaths = File(notoEmojiPath).existsSync()
      ? const [notoEmojiPath]
      : existingEmojiFonts;
  await loadFontFiles('Noto Color Emoji', notoEmojiPaths);
  EmojiUtils.isFontLoaded.value = true;

  final materialCandidates = <String>[
    '/mnt/wsl/Glinuxhomevhdx/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
  ];
  final envRoot = Platform.environment['FLUTTER_ROOT'];
  if (envRoot != null && envRoot.isNotEmpty) {
    materialCandidates.insert(
      0,
      '$envRoot/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
    );
  }
  await loadFontFiles('MaterialIcons', materialCandidates);
  await loadFontFiles('CupertinoIcons', [
    'build/unit_test_assets/packages/cupertino_icons/assets/CupertinoIcons.ttf',
  ]);
}

class _MarketingHttpOverrides extends HttpOverrides {
  _MarketingHttpOverrides(this.routes);

  Map<String, dynamic> routes;

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    return _MarketingHttpClient(() => routes);
  }
}

class _MarketingHttpClient implements HttpClient {
  _MarketingHttpClient(this._routesProvider);

  final Map<String, dynamic> Function() _routesProvider;

  @override
  bool autoUncompress = true;

  @override
  Duration? connectionTimeout;

  @override
  Duration idleTimeout = const Duration(seconds: 15);

  @override
  int? maxConnectionsPerHost;

  @override
  String? userAgent;

  @override
  set authenticate(
    Future<bool> Function(Uri url, String scheme, String? realm)? f,
  ) {}

  @override
  set authenticateProxy(
    Future<bool> Function(
      String host,
      int port,
      String scheme,
      String? realm,
    )? f,
  ) {}

  @override
  set badCertificateCallback(
    bool Function(X509Certificate cert, String host, int port)? callback,
  ) {}

  @override
  set connectionFactory(
    Future<ConnectionTask<Socket>> Function(
      Uri url,
      String? proxyHost,
      int? proxyPort,
    )? f,
  ) {}

  @override
  set findProxy(String Function(Uri url)? f) {}

  @override
  set keyLog(Function(String line)? callback) {}

  @override
  void addCredentials(
    Uri url,
    String realm,
    HttpClientCredentials credentials,
  ) {}

  @override
  void addProxyCredentials(
    String host,
    int port,
    String realm,
    HttpClientCredentials credentials,
  ) {}

  @override
  void close({bool force = false}) {}

  Future<HttpClientRequest> _openUri(String method, Uri uri) async {
    return _MarketingHttpClientRequest(method, uri, _routesProvider());
  }

  @override
  Future<HttpClientRequest> open(
    String method,
    String host,
    int port,
    String path,
  ) =>
      _openUri(
        method,
        Uri(scheme: 'https', host: host, port: port, path: path),
      );

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) =>
      _openUri(method, url);

  @override
  Future<HttpClientRequest> get(String host, int port, String path) =>
      open('GET', host, port, path);

  @override
  Future<HttpClientRequest> getUrl(Uri url) => openUrl('GET', url);

  @override
  Future<HttpClientRequest> post(String host, int port, String path) =>
      open('POST', host, port, path);

  @override
  Future<HttpClientRequest> postUrl(Uri url) => openUrl('POST', url);

  @override
  Future<HttpClientRequest> put(String host, int port, String path) =>
      open('PUT', host, port, path);

  @override
  Future<HttpClientRequest> putUrl(Uri url) => openUrl('PUT', url);

  @override
  Future<HttpClientRequest> delete(String host, int port, String path) =>
      open('DELETE', host, port, path);

  @override
  Future<HttpClientRequest> deleteUrl(Uri url) => openUrl('DELETE', url);

  @override
  Future<HttpClientRequest> patch(String host, int port, String path) =>
      open('PATCH', host, port, path);

  @override
  Future<HttpClientRequest> patchUrl(Uri url) => openUrl('PATCH', url);

  @override
  Future<HttpClientRequest> head(String host, int port, String path) =>
      open('HEAD', host, port, path);

  @override
  Future<HttpClientRequest> headUrl(Uri url) => openUrl('HEAD', url);
}

class _MarketingHttpHeaders implements HttpHeaders {
  final Map<String, List<String>> _map = {
    HttpHeaders.contentTypeHeader: ['application/json; charset=utf-8'],
  };

  @override
  bool chunkedTransferEncoding = false;

  @override
  int contentLength = -1;

  @override
  ContentType? contentType = ContentType.json;

  @override
  DateTime? date;

  @override
  DateTime? expires;

  @override
  String? host;

  @override
  DateTime? ifModifiedSince;

  @override
  bool persistentConnection = true;

  @override
  int? port;

  @override
  List<String>? operator [](String name) => _map[name.toLowerCase()];

  @override
  void add(String name, Object value, {bool preserveHeaderCase = false}) {
    final key = name.toLowerCase();
    _map.putIfAbsent(key, () => <String>[]).add(value.toString());
  }

  @override
  void clear() => _map.clear();

  @override
  void forEach(void Function(String name, List<String> values) action) {
    _map.forEach(action);
  }

  @override
  void noFolding(String name) {}

  @override
  void remove(String name, Object value) {
    _map[name.toLowerCase()]?.remove(value.toString());
  }

  @override
  void removeAll(String name) {
    _map.remove(name.toLowerCase());
  }

  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {
    _map[name.toLowerCase()] = <String>[value.toString()];
  }

  @override
  String? value(String name) {
    final list = _map[name.toLowerCase()];
    if (list == null || list.isEmpty) return null;
    return list.first;
  }
}

class _MarketingHttpClientRequest implements HttpClientRequest {
  _MarketingHttpClientRequest(this.method, this.uri, this.routes);

  @override
  final String method;

  @override
  final Uri uri;

  final Map<String, dynamic> routes;

  @override
  bool bufferOutput = true;

  @override
  int contentLength = -1;

  @override
  Encoding encoding = utf8;

  @override
  bool followRedirects = true;

  @override
  int maxRedirects = 5;

  @override
  bool persistentConnection = true;

  @override
  final HttpHeaders headers = _MarketingHttpHeaders();

  final Completer<HttpClientResponse> _done = Completer<HttpClientResponse>();

  @override
  HttpConnectionInfo? get connectionInfo => null;

  @override
  List<Cookie> get cookies => const [];

  @override
  Future<HttpClientResponse> get done => _done.future;

  @override
  void abort([Object? exception, StackTrace? stackTrace]) {}

  @override
  void add(List<int> data) {}

  @override
  void addError(Object error, [StackTrace? stackTrace]) {}

  @override
  Future<void> addStream(Stream<List<int>> stream) async {
    await stream.drain<void>();
  }

  @override
  Future<HttpClientResponse> close() async {
    final payload = routes[uri.path] ?? const <String, dynamic>{'success': true};
    final bytes = Uint8List.fromList(utf8.encode(jsonEncode(payload)));
    final resp = _MarketingHttpClientResponse(200, bytes);
    if (!_done.isCompleted) {
      _done.complete(resp);
    }
    return resp;
  }

  @override
  Future<void> flush() async {}

  @override
  void write(Object? object) {}

  @override
  void writeAll(Iterable<Object?> objects, [String separator = '']) {}

  @override
  void writeCharCode(int charCode) {}

  @override
  void writeln([Object? object = '']) {}
}

class _MarketingHttpClientResponse extends Stream<List<int>>
    implements HttpClientResponse {
  _MarketingHttpClientResponse(this.statusCode, this._bytes);

  final Uint8List _bytes;

  @override
  final int statusCode;

  @override
  final HttpHeaders headers = _MarketingHttpHeaders();

  @override
  X509Certificate? get certificate => null;

  @override
  HttpClientResponseCompressionState get compressionState =>
      HttpClientResponseCompressionState.notCompressed;

  @override
  HttpConnectionInfo? get connectionInfo => null;

  @override
  int get contentLength => _bytes.length;

  @override
  List<Cookie> get cookies => const [];

  @override
  Future<Socket> detachSocket() {
    throw UnsupportedError('detachSocket is not supported in mock client');
  }

  @override
  bool get isRedirect => false;

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    return Stream<List<int>>.fromIterable(<List<int>>[_bytes]).listen(
      onData,
      onError: onError,
      onDone: onDone,
      cancelOnError: cancelOnError,
    );
  }

  @override
  bool get persistentConnection => false;

  @override
  String get reasonPhrase => 'OK';

  @override
  Future<HttpClientResponse> redirect([
    String? method,
    Uri? url,
    bool? followLoops,
  ]) {
    throw UnsupportedError('redirect is not supported in mock client');
  }

  @override
  List<RedirectInfo> get redirects => const [];
}

class _AssetUris {
  _AssetUris({
    required this.kiraAvatar,
    required this.artemAvatar,
    required this.sofaAvatar,
    required this.maksimAvatar,
    required this.lenaAvatar,
    required this.danilAvatar,
    required this.groupWeekendAvatar,
    required this.channelVinylAvatar,
    required this.botPulseAvatar,
    required this.rooftopSunset,
    required this.profileMedia2,
    required this.profileMedia3,
    required this.callStreamStagePath,
    required this.voiceNoteUri,
  });

  final String kiraAvatar;
  final String artemAvatar;
  final String sofaAvatar;
  final String maksimAvatar;
  final String lenaAvatar;
  final String danilAvatar;
  final String groupWeekendAvatar;
  final String channelVinylAvatar;
  final String botPulseAvatar;
  final String rooftopSunset;
  final String profileMedia2;
  final String profileMedia3;
  final String callStreamStagePath;
  final String voiceNoteUri;

  List<String> get imageFilePaths => [
        kiraAvatar,
        artemAvatar,
        sofaAvatar,
        maksimAvatar,
        lenaAvatar,
        danilAvatar,
        groupWeekendAvatar,
        channelVinylAvatar,
        botPulseAvatar,
        rooftopSunset,
        profileMedia2,
        profileMedia3,
        Uri.file(File(callStreamStagePath).absolute.path).toString(),
      ];

  factory _AssetUris.fromDir(String sceneAssetsDir, String dummyVoicePath) {
    String fileUri(String relativePath) {
      final file = File('$sceneAssetsDir/$relativePath');
      if (!file.existsSync()) {
        throw StateError('Missing required scene asset: ${file.path}');
      }
      return Uri.file(file.absolute.path).toString();
    }

    final streamFile = File('$sceneAssetsDir/media/call-stream-stage.png');
    if (!streamFile.existsSync()) {
      throw StateError('Missing required scene asset: ${streamFile.path}');
    }

    return _AssetUris(
      kiraAvatar: fileUri('avatars/kira.png'),
      artemAvatar: fileUri('avatars/artem.png'),
      sofaAvatar: fileUri('avatars/sofa.png'),
      maksimAvatar: fileUri('avatars/maksim.png'),
      lenaAvatar: fileUri('avatars/lena.png'),
      danilAvatar: fileUri('avatars/danil.png'),
      groupWeekendAvatar: fileUri('avatars/group-weekend.png'),
      channelVinylAvatar: fileUri('avatars/channel-vinyl.png'),
      botPulseAvatar: fileUri('avatars/bot-pulse.png'),
      rooftopSunset: fileUri('media/chat-rooftop-sunset.png'),
      profileMedia2: fileUri('media/profile-media-2.png'),
      profileMedia3: fileUri('media/profile-media-3.png'),
      callStreamStagePath: streamFile.absolute.path,
      voiceNoteUri: Uri.file(File(dummyVoicePath).absolute.path).toString(),
    );
  }
}

class _LocaleFixture {
  _LocaleFixture({
    required this.chats,
    required this.kiraChatDetails,
    required this.kiraViewportMessages,
    required this.kiraSharedMediaMessages,
    required this.groupWeekendDetails,
    required this.groupWeekendMessages,
    required this.botMessages,
    required this.httpRoutes,
  });

  final List<Chat> chats;
  final ChatDetails kiraChatDetails;
  final List<Message> kiraViewportMessages;
  final List<Message> kiraSharedMediaMessages;
  final ChatDetails groupWeekendDetails;
  final List<Message> groupWeekendMessages;
  final List<Message> botMessages;
  final Map<String, dynamic> httpRoutes;
}

_LocaleFixture _buildLocaleFixture({
  required String localeCode,
  required _AssetUris uris,
}) {
  final ru = localeCode == 'ru';
  final kiraName = ru ? 'Кира Волкова' : 'Kira Volkova';
  final kiraShort = ru ? 'Кира' : 'Kira';
  final artemShort = ru ? 'Артём' : 'Artem';

  final olderMedia3 = Message(
    id: '98',
    chatId: 'chat_kira_media',
    senderId: 'kira',
    content: '',
    messageType: 'image',
    isEdited: false,
    createdAt: '2026-11-26T17:15:00Z',
    senderName: kiraName,
    senderAvatarUrl: uris.kiraAvatar,
    fileUrl: uris.profileMedia3,
    mediaPayload: const {'width': 600, 'height': 600},
    isRead: true,
  );

  final olderMedia2 = Message(
    id: '99',
    chatId: 'chat_kira_media',
    senderId: 'me',
    content: '',
    messageType: 'image',
    isEdited: false,
    createdAt: '2026-11-27T18:20:00Z',
    senderName: artemShort,
    senderAvatarUrl: uris.artemAvatar,
    fileUrl: uris.profileMedia2,
    mediaPayload: const {'width': 600, 'height': 600, 'is_own': true},
    isRead: true,
    isOwn: true,
  );

  final sharedMediaSunset = Message(
    id: '304',
    chatId: 'chat_kira_media',
    senderId: 'kira',
    content: '',
    messageType: 'image',
    isEdited: false,
    createdAt: '2026-11-28T15:38:00Z',
    senderName: kiraName,
    senderAvatarUrl: uris.kiraAvatar,
    fileUrl: uris.rooftopSunset,
    mediaPayload: const {'width': 960, 'height': 640},
    isRead: true,
  );

  final msgQuestion = Message(
    id: '102',
    chatId: 'chat_kira',
    senderId: 'kira',
    content: ru
        ? 'Мы поднялись на террасу — не забудь плёнку для камеры ✨'
        : 'Already on the terrace — don’t forget extra 35mm film ✨',
    messageType: 'text',
    isEdited: false,
    createdAt: '2026-11-28T15:31:00Z',
    senderName: kiraName,
    senderAvatarUrl: uris.kiraAvatar,
    isRead: true,
  );

  final msgReply = Message(
    id: '103',
    chatId: 'chat_kira',
    senderId: 'me',
    content: ru
        ? 'Уже в лифте, захватил две катушки Kodak Gold!'
        : 'On my way up — grabbed two rolls of Kodak Gold!',
    messageType: 'text',
    isEdited: false,
    createdAt: '2026-11-28T15:33:00Z',
    senderName: artemShort,
    senderAvatarUrl: uris.artemAvatar,
    replyToMessageId: '102',
    isQuote: true,
    quoteText: ru ? 'не забудь плёнку для камеры ✨' : 'don’t forget extra 35mm film ✨',
    replyInfo: ReplyInfo(
      messageId: '102',
      senderId: 'kira',
      senderName: kiraShort,
      content: msgQuestion.content,
      messageType: 'text',
    ),
    isRead: true,
    isOwn: true,
    mediaPayload: const {'is_own': true},
  );

  final msgSunsetPhoto = Message(
    id: '104',
    chatId: 'chat_kira',
    senderId: 'kira',
    content: ru
        ? 'Смотри какой свет сейчас над городом!'
        : 'Look at this skyline glow right now!',
    messageType: 'image',
    isEdited: false,
    createdAt: '2026-11-28T15:38:00Z',
    senderName: kiraName,
    senderAvatarUrl: uris.kiraAvatar,
    fileUrl: uris.rooftopSunset,
    mediaPayload: const {'width': 960, 'height': 640},
    reactions: const {'🔥': 2, '❤️': 1},
    myReactions: const {'🔥'},
    isRead: true,
  );

  final msgVoice = Message(
    id: '105',
    chatId: 'chat_kira',
    senderId: 'me',
    content: '',
    messageType: 'voice',
    isEdited: false,
    createdAt: '2026-11-28T15:40:00Z',
    senderName: artemShort,
    senderAvatarUrl: uris.artemAvatar,
    fileUrl: uris.voiceNoteUri,
    duration: 14,
    waveform: const [
      6, 11, 18, 26, 20, 14, 24, 30, 27, 19, 12, 22, 29, 24, 17, 11, 21, 28,
      25, 16, 13, 20, 15, 9,
    ],
    mediaPayload: const {
      'duration': 14,
      'is_listened': true,
      'is_own': true,
    },
    isRead: true,
    isListened: true,
    isOwn: true,
  );

  final msgLatest = Message(
    id: '106',
    chatId: 'chat_kira',
    senderId: 'kira',
    content: ru
        ? 'Круто, заняли столик у края крыши 🙌'
        : 'Awesome, saved us a table by the railing 🙌',
    messageType: 'text',
    isEdited: false,
    createdAt: '2026-11-28T15:42:00Z',
    senderName: kiraName,
    senderAvatarUrl: uris.kiraAvatar,
    isRead: true,
  );

  // PrivateChatScreen expects newest-first ordering
  final kiraViewport = <Message>[
    msgLatest,
    msgVoice,
    msgSunsetPhoto,
    msgReply,
  ];
  final kiraSharedMedia = <Message>[
    sharedMediaSunset,
    olderMedia2,
    olderMedia3,
  ];

  final kiraDetails = ChatDetails(
    id: 'chat_kira',
    chatType: 'private',
    name: kiraName,
    avatarUrl: uris.kiraAvatar,
    createdBy: 'kira',
    createdAt: '2026-10-01T10:00:00Z',
    updatedAt: '2026-11-28T15:42:00Z',
    username: 'kira_wave',
    participants: [
      ChatParticipant(
        id: 'kira',
        username: 'kira_wave',
        displayName: kiraName,
        avatarUrl: uris.kiraAvatar,
        role: 'member',
        isOnline: true,
      ),
      ChatParticipant(
        id: 'me',
        username: 'artem_dev',
        displayName: artemShort,
        avatarUrl: uris.artemAvatar,
        role: 'member',
        isOnline: true,
      ),
    ],
  );

  final botWelcome = Message(
    id: '201',
    chatId: 'chat_bot',
    senderId: 'bot_pulse',
    content: ru
        ? 'Я помогу собрать друзей на выходные: выберите день, место и сразу откройте живое голосование.'
        : 'I help plan weekend hangouts: pick a day, vote on venues, and share live availability.',
    messageType: 'text',
    isEdited: false,
    createdAt: '2026-11-28T15:10:00Z',
    senderName: 'Pulse Events',
    senderAvatarUrl: uris.botPulseAvatar,
    isRead: true,
  );

  final botMeRequest = Message(
    id: '202',
    chatId: 'chat_bot',
    senderId: 'me',
    content: ru
        ? 'Сделай опрос на пятничный вечер 🌇'
        : 'Set up a poll for Friday night 🌇',
    messageType: 'text',
    isEdited: false,
    createdAt: '2026-11-28T15:23:00Z',
    senderName: artemShort,
    senderAvatarUrl: uris.artemAvatar,
    isRead: true,
    isOwn: true,
    mediaPayload: const {'is_own': true},
  );

  final botPollCard = Message(
    id: '203',
    chatId: 'chat_bot',
    senderId: 'bot_pulse',
    content: ru
        ? 'Опрос «Суббота на крыше» обновлён: проголосовали 5 из 6 участников. Лидирует «Синхронный кинопоказ».'
        : 'Poll "Rooftop Saturday" updated: 5 of 6 friends voted. Leading pick: Watch Party.',
    messageType: 'text',
    isEdited: false,
    createdAt: '2026-11-28T15:25:00Z',
    senderName: 'Pulse Events',
    senderAvatarUrl: uris.botPulseAvatar,
    isRead: true,
    mediaPayload: {
      'reply_markup': {
        'inline_keyboard': [
          [
            {
              'text': ru
                  ? '🎉 Открыть голосование (5/6)'
                  : '🎉 Open Poll (5/6)',
              'web_app': {'url': 'https://pulse.theaver.app/poll'},
            },
          ],
        ],
      },
    },
  );

  final botViewport = <Message>[
    botPollCard,
    botMeRequest,
    botWelcome,
  ];

  final sofaName = ru ? 'Софа Ларина' : 'Sofa Larina';
  final maksName = ru ? 'Макс Чернов' : 'Maks Chernov';
  final lenaName = ru ? 'Лена Морозова' : 'Lena Morozova';
  final danilName = ru ? 'Данил Орлов' : 'Danil Orlov';
  final groupName = ru ? 'Крыша и винил' : 'Weekend Rooftop';

  final groupMsg400 = Message(
    id: '400',
    chatId: 'group_weekend',
    senderId: 'lena',
    content: ru
        ? 'Записала! И взяла стаканчики и пару гирлянд на случай, если станет прохладно.'
        : 'Got it! Also packed cups and an extra warm light strand in case it gets breezy.',
    messageType: 'text',
    isEdited: false,
    createdAt: '2026-11-28T15:28:00Z',
    senderName: lenaName,
    senderAvatarUrl: uris.lenaAvatar,
    isRead: true,
  );

  final groupMsg401 = Message(
    id: '401',
    chatId: 'group_weekend',
    senderId: 'sofa',
    content: ru
        ? 'Плейлист на закат собрала — две пластинки фанка и инди-электроника 💿'
        : 'Sunset crate is ready — two funk records and warm synth-pop 💿',
    messageType: 'text',
    isEdited: false,
    createdAt: '2026-11-28T15:31:00Z',
    senderName: sofaName,
    senderAvatarUrl: uris.sofaAvatar,
    isRead: true,
  );

  final groupMsg402 = Message(
    id: '402',
    chatId: 'group_weekend',
    senderId: 'kira',
    content: ru
        ? 'Мы уже наверху, гирлянды зажгли и пледы разложили ✨'
        : 'Already upstairs — string lights are on and blankets are out ✨',
    messageType: 'text',
    isEdited: false,
    createdAt: '2026-11-28T15:35:00Z',
    senderName: kiraName,
    senderAvatarUrl: uris.kiraAvatar,
    reactions: const {'🔥': 3},
    myReactions: const {'🔥'},
    isRead: true,
  );

  final groupMsg403 = Message(
    id: '403',
    chatId: 'group_weekend',
    senderId: 'me',
    content: ru
        ? 'Идеально, поднимаюсь с катушками плёнки!'
        : 'Perfect, heading up with the film rolls!',
    messageType: 'text',
    isEdited: false,
    createdAt: '2026-11-28T15:37:00Z',
    senderName: artemShort,
    senderAvatarUrl: uris.artemAvatar,
    replyToMessageId: '401',
    replyInfo: ReplyInfo(
      messageId: '401',
      senderId: 'sofa',
      senderName: sofaName,
      content: groupMsg401.content,
      messageType: 'text',
    ),
    isRead: true,
    isOwn: true,
    mediaPayload: const {'is_own': true},
  );

  final groupMsg404 = Message(
    id: '404',
    chatId: 'group_weekend',
    senderId: 'maksim',
    content: ru
        ? 'Беру проектор и акустику, через 10 минут у входа 🔊'
        : 'Bringing projector + speakers, ten minutes out 🔊',
    messageType: 'text',
    isEdited: false,
    createdAt: '2026-11-28T15:39:00Z',
    senderName: maksName,
    senderAvatarUrl: uris.maksimAvatar,
    isRead: true,
  );

  final groupWeekendMessages = <Message>[
    groupMsg404,
    groupMsg403,
    groupMsg402,
    groupMsg401,
    groupMsg400,
  ];

  final groupWeekendDetails = ChatDetails(
    id: 'group_weekend',
    chatType: 'group',
    name: groupName,
    avatarUrl: uris.groupWeekendAvatar,
    createdBy: 'kira',
    createdAt: '2026-09-15T12:00:00Z',
    updatedAt: '2026-11-28T15:39:00Z',
    memberCount: 6,
    participants: [
      ChatParticipant(
        id: 'me',
        username: 'artem_dev',
        displayName: artemShort,
        avatarUrl: uris.artemAvatar,
        role: 'member',
        isOnline: true,
      ),
      ChatParticipant(
        id: 'kira',
        username: 'kira_wave',
        displayName: kiraName,
        avatarUrl: uris.kiraAvatar,
        role: 'member',
        isOnline: true,
      ),
      ChatParticipant(
        id: 'sofa',
        username: 'sofa_l',
        displayName: sofaName,
        avatarUrl: uris.sofaAvatar,
        role: 'member',
        isOnline: true,
      ),
      ChatParticipant(
        id: 'maksim',
        username: 'maks_c',
        displayName: maksName,
        avatarUrl: uris.maksimAvatar,
        role: 'member',
        isOnline: true,
      ),
      ChatParticipant(
        id: 'lena',
        username: 'lena_m',
        displayName: lenaName,
        avatarUrl: uris.lenaAvatar,
        role: 'member',
        isOnline: false,
      ),
      ChatParticipant(
        id: 'danil',
        username: 'danil_o',
        displayName: danilName,
        avatarUrl: uris.danilAvatar,
        role: 'member',
        isOnline: false,
      ),
    ],
  );

  final chats = <Chat>[
    Chat(
      id: 'saved_me',
      chatType: 'saved',
      name: ru ? 'Избранное' : 'Saved Messages',
      avatarUrl: uris.artemAvatar,
      lastMessage: ru
          ? 'Билеты на крышу и сет-лист 🎵'
          : 'Rooftop passes & vinyl list 🎵',
      lastMessageTime: '2026-11-28T10:30:00Z',
      lastMessageType: 'text',
      updatedAt: '2026-11-28T10:30:00Z',
      unreadCount: 0,
    ),
    Chat(
      id: 'chat_kira',
      chatType: 'private',
      name: kiraName,
      avatarUrl: uris.kiraAvatar,
      lastMessage: msgLatest.content,
      lastMessageTime: '2026-11-28T15:42:00Z',
      lastMessageType: 'text',
      updatedAt: '2026-11-28T15:42:00Z',
      unreadCount: 0,
      isOnline: true,
      isPinned: true,
      otherUserId: 'kira',
      username: 'kira_wave',
    ),
    Chat(
      id: 'group_weekend',
      chatType: 'group',
      name: ru ? 'Крыша и винил' : 'Weekend Rooftop',
      avatarUrl: uris.groupWeekendAvatar,
      lastMessage: ru ? 'Беру проектор и акустику' : 'Bringing projector + speakers',
      lastMessageTime: '2026-11-28T15:39:00Z',
      lastMessageType: 'text',
      updatedAt: '2026-11-28T15:39:00Z',
      unreadCount: 3,
      isPinned: true,
      lastMessageSenderId: 'maksim',
      lastMessageSenderName: ru ? 'Максим' : 'Maksim',
      hasActiveCall: true,
      activeCallId: 'call_party',
    ),
    Chat(
      id: 'chat_bot',
      chatType: 'private',
      name: 'Pulse Events',
      avatarUrl: uris.botPulseAvatar,
      lastMessage: ru
          ? 'Лидирует «Синхронный кинопоказ»'
          : 'Leading pick: Watch Party',
      lastMessageTime: '2026-11-28T15:25:00Z',
      lastMessageType: 'text',
      updatedAt: '2026-11-28T15:25:00Z',
      unreadCount: 0,
      otherUserId: 'bot_pulse',
      username: 'pulse_events_bot',
      isBot: true,
      isVerified: true,
    ),
    Chat(
      id: 'chat_sofa',
      chatType: 'private',
      name: ru ? 'Софа Ларина' : 'Sofa Larina',
      avatarUrl: uris.sofaAvatar,
      lastMessage: ru ? 'Голосовое сообщение' : 'Voice message',
      lastMessageTime: '2026-11-28T15:18:00Z',
      lastMessageType: 'voice',
      updatedAt: '2026-11-28T15:18:00Z',
      unreadCount: 1,
      isOnline: true,
      otherUserId: 'sofa',
    ),
    Chat(
      id: 'channel_vinyl',
      chatType: 'channel',
      name: ru ? 'Ночной винил' : 'Midnight Vinyl',
      avatarUrl: uris.channelVinylAvatar,
      lastMessage: ru
          ? 'Новый микс на 128 BPM уже в ленте'
          : 'Fresh late-night 128 BPM crate dig',
      lastMessageTime: '2026-11-28T14:50:00Z',
      lastMessageType: 'text',
      updatedAt: '2026-11-28T14:50:00Z',
      unreadCount: 4,
      isPublic: true,
      isVerified: true,
      username: 'midnight_vinyl',
    ),
    Chat(
      id: 'chat_maksim',
      chatType: 'private',
      name: ru ? 'Макс Чернов' : 'Maks Chernov',
      avatarUrl: uris.maksimAvatar,
      lastMessage: ru
          ? 'Подтвердил бронь, буду к восьми'
          : 'Confirmed booking, arriving at 8',
      lastMessageTime: '2026-11-28T14:15:00Z',
      lastMessageType: 'text',
      updatedAt: '2026-11-28T14:15:00Z',
      unreadCount: 0,
      isOnline: true,
      otherUserId: 'maksim',
    ),
    Chat(
      id: 'chat_lena',
      chatType: 'private',
      name: ru ? 'Лена Морозова' : 'Lena Morozova',
      avatarUrl: uris.lenaAvatar,
      lastMessage: ru
          ? 'Скинула исходники в общие фото 📸'
          : 'Sent raw film scans to shared media 📸',
      lastMessageTime: '2026-11-28T12:40:00Z',
      lastMessageType: 'text',
      updatedAt: '2026-11-28T12:40:00Z',
      unreadCount: 0,
      otherUserId: 'lena',
    ),
    Chat(
      id: 'chat_danil',
      chatType: 'private',
      name: ru ? 'Данил Орлов' : 'Danil Orlov',
      avatarUrl: uris.danilAvatar,
      lastMessage: ru ? 'Глянем новый геймплей в 1080p60?' : 'Up for a 1080p60 co-op stream?',
      lastMessageTime: '2026-11-28T11:05:00Z',
      lastMessageType: 'text',
      updatedAt: '2026-11-28T11:05:00Z',
      unreadCount: 0,
      otherUserId: 'danil',
    ),
  ];

  Map<String, dynamic> msgToJson(Message m) => {
        'id': m.id,
        'chat_id': m.chatId,
        'sender_id': m.senderId,
        'content': m.content,
        'message_type': m.messageType,
        'is_edited': m.isEdited,
        'created_at': m.createdAt,
        'sender_name': m.senderName,
        if (m.senderAvatarUrl != null) 'sender_avatar_url': m.senderAvatarUrl,
        if (m.fileUrl != null) 'file_url': m.fileUrl,
        if (m.replyToMessageId != null) 'reply_to_message_id': m.replyToMessageId,
        if (m.isQuote) 'is_quote': true,
        if (m.quoteText != null) 'quote_text': m.quoteText,
        if (m.replyInfo != null) 'reply_info': m.replyInfo!.toJson(),
        if (m.mediaPayload != null) 'media_payload': m.mediaPayload,
        if (m.waveform != null) 'waveform': m.waveform,
        if (m.duration != null) 'duration': m.duration,
        'is_read': m.isRead,
        'is_listened': m.isListened,
        'is_own': m.isOwn,
        if (m.reactions.isNotEmpty)
          'reactions': [
            for (final entry in m.reactions.entries)
              {
                'emoji': entry.key,
                'count': entry.value,
                'is_mine': m.myReactions.contains(entry.key),
              },
          ],
      };

  final routes = <String, dynamic>{
    '/api/chats': {
      'success': true,
      'chats': [
        for (final c in chats)
          {
            'id': c.id,
            'chat_type': c.chatType,
            'name': c.name,
            'avatar_url': c.avatarUrl,
            'last_message': c.lastMessage,
            'last_message_time': c.lastMessageTime,
            'last_message_type': c.lastMessageType,
            'updated_at': c.updatedAt,
            'unread_count': c.unreadCount,
            'is_online': c.isOnline,
            'is_pinned': c.isPinned,
            if (c.otherUserId != null) 'other_user_id': c.otherUserId,
            if (c.username != null) 'username': c.username,
            'is_public': c.isPublic,
            'is_bot': c.isBot,
            'is_verified': c.isVerified,
            if (c.pinnedMessageId != null) 'pinned_message_id': c.pinnedMessageId,
            if (c.pinnedMessage != null) 'pinned_message': msgToJson(c.pinnedMessage!),
            if (c.lastMessageSenderId != null)
              'last_message_sender_id': c.lastMessageSenderId,
            if (c.lastMessageSenderName != null)
              'last_message_sender_name': c.lastMessageSenderName,
            'has_active_call': c.hasActiveCall,
            if (c.activeCallId != null) 'active_call_id': c.activeCallId,
          },
      ],
    },
    '/api/chats/chat_kira': {
      'success': true,
      'chat': {
        'id': 'chat_kira',
        'chat_type': 'private',
        'name': kiraName,
        'avatar_url': uris.kiraAvatar,
        'username': 'kira_wave',
        'participants': [
          {
            'id': 'kira',
            'username': 'kira_wave',
            'display_name': kiraName,
            'avatar_url': uris.kiraAvatar,
            'role': 'member',
            'is_online': true,
          },
          {
            'id': 'me',
            'username': 'artem_dev',
            'display_name': artemShort,
            'avatar_url': uris.artemAvatar,
            'role': 'member',
            'is_online': true,
          },
        ],
      },
    },
    '/api/chats/chat_kira/messages': {
      'success': true,
      'messages': kiraViewport.map(msgToJson).toList(),
      'has_more': false,
      'has_more_newer': false,
    },
    '/api/chats/chat_kira/pinned-messages': {
      'success': true,
      'pinned_messages': <dynamic>[],
    },
    '/api/chats/chat_bot': {
      'success': true,
      'chat': {
        'id': 'chat_bot',
        'chat_type': 'private',
        'name': 'Pulse Events',
        'avatar_url': uris.botPulseAvatar,
        'username': 'pulse_events_bot',
        'is_bot': true,
        'is_verified': true,
        'participants': [
          {
            'id': 'bot_pulse',
            'username': 'pulse_events_bot',
            'display_name': 'Pulse Events',
            'avatar_url': uris.botPulseAvatar,
            'role': 'member',
            'is_bot': true,
            'is_verified': true,
          },
        ],
      },
    },
    '/api/chats/chat_bot/messages': {
      'success': true,
      'messages': botViewport.map(msgToJson).toList(),
      'has_more': false,
      'has_more_newer': false,
    },
    '/api/chats/group_weekend': {
      'success': true,
      'chat': {
        'id': 'group_weekend',
        'chat_type': 'group',
        'name': groupName,
        'avatar_url': uris.groupWeekendAvatar,
        'created_by': 'kira',
        'member_count': 6,
        'participants': [
          {
            'id': 'me',
            'username': 'artem_dev',
            'display_name': artemShort,
            'avatar_url': uris.artemAvatar,
            'role': 'member',
            'is_online': true,
          },
          {
            'id': 'kira',
            'username': 'kira_wave',
            'display_name': kiraName,
            'avatar_url': uris.kiraAvatar,
            'role': 'member',
            'is_online': true,
          },
          {
            'id': 'sofa',
            'username': 'sofa_l',
            'display_name': sofaName,
            'avatar_url': uris.sofaAvatar,
            'role': 'member',
            'is_online': true,
          },
          {
            'id': 'maksim',
            'username': 'maks_c',
            'display_name': maksName,
            'avatar_url': uris.maksimAvatar,
            'role': 'member',
            'is_online': true,
          },
          {
            'id': 'lena',
            'username': 'lena_m',
            'display_name': lenaName,
            'avatar_url': uris.lenaAvatar,
            'role': 'member',
            'is_online': false,
          },
          {
            'id': 'danil',
            'username': 'danil_o',
            'display_name': danilName,
            'avatar_url': uris.danilAvatar,
            'role': 'member',
            'is_online': false,
          },
        ],
      },
    },
    '/api/chats/group_weekend/messages': {
      'success': true,
      'messages': groupWeekendMessages.map(msgToJson).toList(),
      'has_more': true,
      'has_more_newer': false,
    },
    '/api/chats/group_weekend/pinned-messages': {
      'success': true,
      'pinned_messages': <dynamic>[],
    },
    '/api/chats/group_weekend/call': {
      'success': true,
      'active_call': null,
    },
    '/api/users/kira': {
      'success': true,
      'user': {
        'id': 'kira',
        'name': ru ? 'Кира' : 'Kira',
        'surname': ru ? 'Волкова' : 'Volkova',
        'username': 'kira_wave',
        'bio': ru
            ? 'снимаю на плёнку • винил и крыши по пятницам ✨'
            : '35mm film • vinyl nights & friday rooftops ✨',
        'avatar_url': uris.kiraAvatar,
        'avatar_urls': [uris.kiraAvatar],
        'is_online': true,
        'music_title': 'Let It Happen',
        'music_author': 'Tame Impala',
      },
    },
    '/api/contacts': {'success': true, 'contacts': <dynamic>[]},
    '/api/communities': {'success': true, 'communities': <dynamic>[]},
    '/api/chats/saved': {
      'success': true,
      'chat': {
        'id': 'saved_me',
        'chat_type': 'saved',
        'name': ru ? 'Избранное' : 'Saved Messages',
        'avatar_url': uris.artemAvatar,
        'last_message': ru
            ? 'Билеты на крышу и винил 🎵'
            : 'Rooftop passes & vinyl list 🎵',
        'last_message_time': '2026-11-28T10:30:00Z',
        'last_message_type': 'text',
        'updated_at': '2026-11-28T10:30:00Z',
        'unread_count': 0,
      },
    },
  };

  return _LocaleFixture(
    chats: chats,
    kiraChatDetails: kiraDetails,
    kiraViewportMessages: kiraViewport,
    kiraSharedMediaMessages: kiraSharedMedia,
    groupWeekendDetails: groupWeekendDetails,
    groupWeekendMessages: groupWeekendMessages,
    botMessages: botViewport,
    httpRoutes: routes,
  );
}

Future<void> _seedLocaleState({
  required String localeCode,
  required _AssetUris uris,
  required _LocaleFixture fixture,
}) async {
  final ru = localeCode == 'ru';
  final folders = <ChatFolder>[
    ChatFolder(
      id: 'all',
      name: ru ? 'Все' : 'All',
      iconName: 'chat',
      includedTypes: const ['private', 'group', 'channel', 'saved', 'system'],
      order: 0,
      isDefault: true,
    ),
    ChatFolder(
      id: 'friends',
      name: ru ? 'Друзья' : 'Friends',
      iconName: 'user',
      includedTypes: const ['private'],
      includedChatIds: const ['chat_kira', 'chat_sofa', 'chat_maksim', 'chat_lena', 'chat_danil'],
      order: 1,
    ),
    ChatFolder(
      id: 'hangouts',
      name: ru ? 'Тусовки' : 'Hangouts',
      iconName: 'group',
      includedChatIds: const ['group_weekend', 'chat_kira', 'chat_bot'],
      order: 2,
    ),
    ChatFolder(
      id: 'music',
      name: ru ? 'Музыка' : 'Music',
      iconName: 'music',
      includedChatIds: const ['channel_vinyl', 'chat_kira'],
      order: 3,
    ),
  ];

  SharedPreferences.setMockInitialValues(<String, Object>{
    'selected_language': localeCode,
    'has_prompted_notification_permission': true,
    'auto_check_updates': false,
    'user_me_chat_folders': jsonEncode(folders.map((f) => f.toJson()).toList()),
    'u_me_glass_mode': GlassMode.full.index,
    'u_me_liquid_glass_design': true,
    'user_me_theme_mode': ThemeMode.dark.index,
  });

  DisplayCutoutService.instance.resetForTesting();
  PeerCustomizationCache.instance.clearForTesting();
  PowerSavingProvider.instance.setSettingsForTest(PowerSavingSettings.defaults());

  await SettingsService().init();
  await SettingsService().reloadForUser('me');
  await SettingsService().saveGlassMode(GlassMode.full);

  await AccountManager().init();
  if (AccountManager().hasAccount('me')) {
    await AccountManager().removeAccount('me');
  }
  await AccountManager().addAccount(
    Account(
      userId: 'me',
      token: 'mock_jwt_token',
      username: 'artem_dev',
      displayName: ru ? 'Артём' : 'Artem',
      name: ru ? 'Артём' : 'Artem',
      avatarUrl: uris.artemAvatar,
      lastLogin: DateTime.utc(2026, 11, 28, 15, 0),
    ),
  );
  await ChatFolderService().init();
  await ContactsService.clearCache(clearDisk: true, userId: 'me');
  WebSocketService().setConnectedForTesting(true);

  await AppDatabase.closeAll();
  final db = AppDatabase.forTesting(NativeDatabase.memory(), userId: 'me');
  AppDatabase.setTestingInstance('me', db);
  AppDatabase.setActiveUser('me');
  await db.initialize();

  await db.saveChats(fixture.chats.map((c) => c.toCompanion()).toList());
  await db.saveMessages(
    fixture.kiraViewportMessages
        .map((m) => m.toCompanion(fallbackChatId: 'chat_kira'))
        .toList(),
  );
  await db.saveMessages(
    fixture.kiraSharedMediaMessages
        .map((m) => m.toCompanion(fallbackChatId: 'chat_kira_media'))
        .toList(),
  );
  await db.saveMessages(
    fixture.groupWeekendMessages
        .map((m) => m.toCompanion(fallbackChatId: 'group_weekend'))
        .toList(),
  );
  await db.saveMessages(
    fixture.botMessages
        .map((m) => m.toCompanion(fallbackChatId: 'chat_bot'))
        .toList(),
  );

  final kiraMediaRows = await db.getSharedMediaForChat('chat_kira_media');

  ChatInstantCache.instance.putChatSummaries(fixture.chats);
  ChatInstantCache.instance.putMessages('chat_kira', fixture.kiraViewportMessages);
  ChatInstantCache.instance.putChatDetails(fixture.kiraChatDetails);
  ChatInstantCache.instance.putMessages('group_weekend', fixture.groupWeekendMessages);
  ChatInstantCache.instance.putChatDetails(fixture.groupWeekendDetails);
  ChatInstantCache.instance.putMessages('chat_bot', fixture.botMessages);
  ChatInstantCache.instance.putPrivatePeerMeta(
    'chat_bot',
    isBot: true,
    isVerified: true,
    username: 'pulse_events_bot',
    bio: ru
        ? 'Опросы, события и сборы компаний прямо в чате'
        : 'Weekend polls and event planning right inside chat',
  );

  ProfileInstantCache.instance.putUserSnapshot(
    CachedUserProfileSnapshot(
      userId: 'kira',
      name: ru ? 'Кира' : 'Kira',
      surname: ru ? 'Волкова' : 'Volkova',
      username: 'kira_wave',
      bio: ru
          ? 'снимаю на плёнку • винил и крыши по пятницам ✨'
          : '35mm film • vinyl nights & friday rooftops ✨',
      avatarUrl: uris.kiraAvatar,
      avatarUrls: [uris.kiraAvatar],
      isOnline: true,
      musicTitle: 'Let It Happen',
      musicAuthor: 'Tame Impala',
      resolvedChatId: 'chat_kira_media',
    ),
  );
  ProfileInstantCache.instance.putSharedContent(
    'chat_kira_media',
    CachedSharedContentSnapshot(mediaMessages: kiraMediaRows),
  );

  BotService.seedBotInfoCache(
    const BotInfo(
      userId: 'bot_pulse',
      username: 'pulse_events_bot',
      displayName: 'Pulse Events',
      description: 'Weekend event planning bot',
      about: 'Weekend event planning bot',
      menuButton: BotMenuButton(
        type: 'web_app',
        text: 'Poll',
        webAppUrl: 'https://pulse.theaver.app/poll',
      ),
      mainAppUrl: 'https://pulse.theaver.app/poll',
      hasMainWebApp: true,
      isVerified: true,
    ),
    chatId: 'chat_bot',
  );
}

const List<String> _kEmojiFontFallback = <String>[
  'Roboto',
  'Noto Sans',
  'AppleEmoji',
  'Segoe UI Emoji',
  'Noto Color Emoji',
];

TextTheme _textThemeWithFallback(TextTheme textTheme) {
  return TextTheme(
    displayLarge:
        textTheme.displayLarge?.copyWith(fontFamilyFallback: _kEmojiFontFallback),
    displayMedium:
        textTheme.displayMedium?.copyWith(fontFamilyFallback: _kEmojiFontFallback),
    displaySmall:
        textTheme.displaySmall?.copyWith(fontFamilyFallback: _kEmojiFontFallback),
    headlineLarge:
        textTheme.headlineLarge?.copyWith(fontFamilyFallback: _kEmojiFontFallback),
    headlineMedium:
        textTheme.headlineMedium?.copyWith(fontFamilyFallback: _kEmojiFontFallback),
    headlineSmall:
        textTheme.headlineSmall?.copyWith(fontFamilyFallback: _kEmojiFontFallback),
    titleLarge:
        textTheme.titleLarge?.copyWith(fontFamilyFallback: _kEmojiFontFallback),
    titleMedium:
        textTheme.titleMedium?.copyWith(fontFamilyFallback: _kEmojiFontFallback),
    titleSmall:
        textTheme.titleSmall?.copyWith(fontFamilyFallback: _kEmojiFontFallback),
    bodyLarge:
        textTheme.bodyLarge?.copyWith(fontFamilyFallback: _kEmojiFontFallback),
    bodyMedium:
        textTheme.bodyMedium?.copyWith(fontFamilyFallback: _kEmojiFontFallback),
    bodySmall:
        textTheme.bodySmall?.copyWith(fontFamilyFallback: _kEmojiFontFallback),
    labelLarge:
        textTheme.labelLarge?.copyWith(fontFamilyFallback: _kEmojiFontFallback),
    labelMedium:
        textTheme.labelMedium?.copyWith(fontFamilyFallback: _kEmojiFontFallback),
    labelSmall:
        textTheme.labelSmall?.copyWith(fontFamilyFallback: _kEmojiFontFallback),
  );
}

ThemeData _withEmojiFallback(ThemeData base) {
  return base.copyWith(
    textTheme: _textThemeWithFallback(base.textTheme),
    primaryTextTheme: _textThemeWithFallback(base.primaryTextTheme),
    appBarTheme: base.appBarTheme.copyWith(
      titleTextStyle: base.appBarTheme.titleTextStyle
          ?.copyWith(fontFamilyFallback: _kEmojiFontFallback),
      toolbarTextStyle: base.appBarTheme.toolbarTextStyle
          ?.copyWith(fontFamilyFallback: _kEmojiFontFallback),
    ),
  );
}

Future<void> _precacheSceneImages(
  WidgetTester tester,
  _AssetUris uris,
  Map<String, Uint8List> miniAppPngs,
) async {
  PaintingBinding.instance.imageCache.maximumSize = 500;
  PaintingBinding.instance.imageCache.maximumSizeBytes = 256 << 20;

  BuildContext? warmUpCtx;
  await tester.pumpWidget(
    Builder(
      builder: (context) {
        warmUpCtx = context;
        return const SizedBox.shrink();
      },
    ),
  );
  final ctx = warmUpCtx!;
  await tester.runAsync(() async {
    for (final uriStr in uris.imageFilePaths) {
      await MediaCacheManager.instance.getCachedFile(uriStr);
      final path = Uri.parse(uriStr).toFilePath();
      final baseFile = FileImage(File(path));
      await precacheImage(baseFile, ctx);
      for (final dim in const [200, 240]) {
        final resizedProvider = avatarImageProvider(uriStr, maxDecodeDimension: dim);
        if (resizedProvider != null) {
          await precacheImage(resizedProvider, ctx);
        }
      }
      final fullProvider = avatarImageProvider(uriStr, fullResolution: true);
      if (fullProvider != null) {
        await precacheImage(fullProvider, ctx);
      }
    }
    for (final mediaUri in [uris.rooftopSunset, uris.profileMedia2, uris.profileMedia3]) {
      final path = Uri.parse(mediaUri).toFilePath();
      final cached = await MediaCacheManager.instance.getCachedFile(mediaUri);
      final providers = <FileImage>[
        FileImage(File(path)),
        if (cached != null && cached.path != path) FileImage(cached),
      ];
      for (final fImg in providers) {
        await precacheImage(fImg, ctx);
        for (final cacheW in const [
          360,
          440,
          480,
          520,
          560,
          600,
          616,
          618,
          619,
          620,
          621,
          622,
          623,
          624,
          632,
          636,
          640,
          660,
          680,
          688,
          700,
          720,
          760,
        ]) {
          await precacheImage(ResizeImage.resizeIfNeeded(cacheW, null, fImg), ctx);
        }
      }
    }
    for (final bytes in miniAppPngs.values) {
      await precacheImage(MemoryImage(bytes), ctx);
    }
  });
}

Future<void> _renderAndSaveScene({
  required WidgetTester tester,
  required String sceneSlug,
  required String localeCode,
  required String themeSlug,
  required Size logicalSize,
  required EdgeInsets viewportPadding,
  required Brightness brightness,
  required GlassMode glassMode,
  required AppLocalizations l10n,
  required _AssetUris uris,
  required String outPath,
  required Widget child,
  CallStateProvider? customCallProvider,
  Uint8List? miniAppPng,
}) async {
  tester.view.devicePixelRatio = 1.0;
  await tester.binding.setSurfaceSize(logicalSize);
  PaintingBinding.instance.imageCache.maximumSize = 500;
  PaintingBinding.instance.imageCache.maximumSizeBytes = 256 << 20;

  final themeMode =
      brightness == Brightness.dark ? ThemeMode.dark : ThemeMode.light;
  final themeProvider = ThemeProvider();
  final localeProvider = LocaleProvider();
  final glassProvider = LiquidGlassProvider()..init();
  final callProvider = customCallProvider ?? CallStateProvider();

  await tester.runAsync(() async {
    await themeProvider.setScheduleEnabled(false);
    await themeProvider.setThemeMode(themeMode);
    await localeProvider.setLocale(Locale(localeCode));
    await glassProvider.setMode(glassMode);
  });

  final boundaryKey = GlobalKey();
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<ThemeProvider>.value(value: themeProvider),
        ChangeNotifierProvider<LocaleProvider>.value(value: localeProvider),
        ChangeNotifierProvider<LiquidGlassProvider>.value(value: glassProvider),
        ChangeNotifierProvider(create: (_) => UnreadCountProvider()..initialize()),
        ChangeNotifierProvider(
          create: (_) => NotificationSettingsProvider()..init(),
          lazy: false,
        ),
        ChangeNotifierProvider(create: (_) => PrivacySettingsProvider()..loadAll()),
        ChangeNotifierProvider(create: (_) => WallpaperProvider()..init()),
        ChangeNotifierProvider.value(
          value: PeerCustomizationCache.instance..init(),
        ),
        ChangeNotifierProvider(
          create: (_) => ProfileThemeProvider()..init(),
          lazy: false,
        ),
        ChangeNotifierProvider(create: (_) => WalletSecurityProvider()),
        ChangeNotifierProvider.value(value: AppLockService.instance),
        ChangeNotifierProvider<PowerSavingProvider>.value(
          value: PowerSavingProvider.instance,
        ),
        ChangeNotifierProvider<CallStateProvider>.value(value: callProvider),
        ChangeNotifierProvider.value(value: EmojiHapticService.instance),
        ChangeNotifierProxyProvider<WalletSecurityProvider, BankingCardsProvider>(
          create: (_) => BankingCardsProvider(),
          update: (_, security, cards) => cards!..update(security),
        ),
      ],
      child: MaterialApp(
        key: ValueKey('app_${localeCode}_${themeSlug}_$sceneSlug'),
        title: 'Theaver',
        debugShowCheckedModeBanner: false,
        theme: _withEmojiFallback(themeProvider.lightThemeData),
        darkTheme: _withEmojiFallback(themeProvider.darkThemeData),
        themeMode: themeMode,
        locale: Locale(localeCode),
        supportedLocales: const [Locale('en'), Locale('ru')],
        localizationsDelegates: [
          FixedL10nDelegate(l10n),
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        builder: (context, innerChild) {
          return MediaQuery(
            data: MediaQuery.of(context).copyWith(
              size: logicalSize,
              devicePixelRatio: 2.0,
              padding: viewportPadding,
              viewPadding: viewportPadding,
            ),
            child: DefaultTextStyle.merge(
              style: const TextStyle(fontFamilyFallback: _kEmojiFontFallback),
              child: innerChild ?? const SizedBox.shrink(),
            ),
          );
        },
        home: ColoredBox(
          color: themeMode == ThemeMode.dark
              ? const Color(0xFF0A0A0C)
              : const Color(0xFFF4F6FA),
          child: RepaintBoundary(
            key: boundaryKey,
            child: SizedBox(
              width: logicalSize.width,
              height: logicalSize.height,
              child: child,
            ),
          ),
        ),
      ),
    ),
  );

  await tester.pump();
  await tester.runAsync(() async {
    final ctx = boundaryKey.currentContext!;
    for (final uriStr in [
      uris.kiraAvatar,
      uris.artemAvatar,
      uris.sofaAvatar,
      uris.maksimAvatar,
      uris.lenaAvatar,
      uris.danilAvatar,
      uris.groupWeekendAvatar,
      uris.channelVinylAvatar,
      uris.botPulseAvatar,
    ]) {
      for (final dim in const [200, 240]) {
        final p = avatarImageProvider(uriStr, maxDecodeDimension: dim);
        if (p != null) {
          await precacheImage(p, ctx);
        }
      }
    }
    if (miniAppPng != null && miniAppPng.isNotEmpty) {
      await precacheImage(MemoryImage(miniAppPng), ctx);
    }
  });

  // Settle Drift streams, image decodes, LiquidGlass captures, and entrance animations
  await tester.pump();
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 180)),
  );
  await tester.pump();
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 120)),
  );
  for (var step = 0; step < 8; step++) {
    await tester.pump(const Duration(milliseconds: 80));
  }
  await tester.runAsync(() async {
    await Future<void>.delayed(const Duration(milliseconds: 80));
    final ctx = boundaryKey.currentContext;
    if (ctx != null && ctx.mounted) {
      for (final uriStr in [
        uris.kiraAvatar,
        uris.artemAvatar,
        uris.sofaAvatar,
        uris.maksimAvatar,
        uris.lenaAvatar,
        uris.danilAvatar,
      ]) {
        for (final dim in const [200, 240]) {
          final p = avatarImageProvider(uriStr, maxDecodeDimension: dim);
          if (p != null) {
            await precacheImage(p, ctx);
          }
        }
      }
    }
  });
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 250));

  final dynamic thrown = tester.takeException();
  if (thrown != null) {
    throw StateError('Exception rendering $localeCode/$sceneSlug-$themeSlug: $thrown');
  }

  final boundary =
      boundaryKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
  expect(boundary, isNotNull, reason: 'Missing boundary for $sceneSlug');

  final ui.Image? image = await tester.runAsync<ui.Image?>(
    () => boundary!.toImage(pixelRatio: 2.0),
  );
  expect(image, isNotNull, reason: 'Null image for $sceneSlug');

  final ByteData? pngBytes = await tester.runAsync<ByteData?>(
    () => image!.toByteData(format: ui.ImageByteFormat.png),
  );
  image!.dispose();
  expect(pngBytes, isNotNull);

  await tester.runAsync(
    () => File(outPath).writeAsBytes(
      pngBytes!.buffer.asUint8List(),
      flush: true,
    ),
  );

  // Tear down this scene cleanly before the next
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 6));
  invalidateLocalAvatarCache();
  if (customCallProvider == null) {
    callProvider.dispose();
  }
  themeProvider.dispose();
}

Future<void> exportRealMarketingScenes(
  WidgetTester tester, {
  required String exportDir,
  required String sceneAssetsDir,
  required String miniAppRendersDir,
  GlassMode glassMode = GlassMode.full,
}) async {
  const pathProviderChannel = MethodChannel('plugins.flutter.io/path_provider');
  const secureStorageChannel =
      MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  const localNotificationsChannel =
      MethodChannel('dexterous.com/flutter/local_notifications');
  const webviewSnapshotChannel =
      MethodChannel('app.theaver.messenger/webview_snapshot');
  const webRtcMethodChannel = MethodChannel('FlutterWebRTC.Method');
  const webRtcEventChannel = MethodChannel('FlutterWebRTC.Event');
  const recordMethodChannel = MethodChannel('com.llfbandit.record/messages');
  const recordEventChannel = MethodChannel('com.llfbandit.record/events');
  const deviceInfoChannel = MethodChannel('dev.fluttercommunity.plus/device_info');
  const windowManagerChannel = MethodChannel('window_manager');
  const justAudioChannel = MethodChannel('com.ryanheise.just_audio.methods');

  final Directory tempDir = Directory.systemTemp.createTempSync('theaver_real_scenes_');
  final String dummyVoicePath = '${tempDir.path}/voice_kira_014.ogg';
  File(dummyVoicePath).writeAsBytesSync(const <int>[]);

  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(pathProviderChannel, (call) async {
    return tempDir.path;
  });
  messenger.setMockMethodCallHandler(secureStorageChannel, (call) async {
    if (call.method == 'read') {
      final args = call.arguments as Map?;
      if (args?['key'] == 'jwt_token') return 'mock_jwt_token';
      return null;
    }
    if (call.method == 'readAll') {
      return <String, String>{'jwt_token': 'mock_jwt_token'};
    }
    return null;
  });
  messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'Clipboard.hasStrings') {
      return <String, dynamic>{'value': false};
    }
    if (call.method == 'Clipboard.getData') {
      return <String, dynamic>{'text': ''};
    }
    if (call.method == 'LiveText.isLiveTextInputAvailable') {
      return false;
    }
    return null;
  });
  messenger.setMockMethodCallHandler(
    localNotificationsChannel,
    (call) async => null,
  );
  messenger.setMockMethodCallHandler(
    webviewSnapshotChannel,
    (call) async => null,
  );
  messenger.setMockMethodCallHandler(webRtcMethodChannel, (call) async {
    if (call.method == 'createVideoRenderer' ||
        call.method.contains('Texture') ||
        call.method == 'initialize') {
      return <String, dynamic>{'textureId': 1};
    }
    return null;
  });
  messenger.setMockMethodCallHandler(webRtcEventChannel, (call) async => null);
  for (var i = 0; i < 16; i++) {
    messenger.setMockMethodCallHandler(
      MethodChannel('FlutterWebRTC/Texture$i'),
      (call) async => null,
    );
  }
  messenger.setMockMethodCallHandler(recordMethodChannel, (call) async => null);
  messenger.setMockMethodCallHandler(recordEventChannel, (call) async => null);
  messenger.setMockMethodCallHandler(deviceInfoChannel, (call) async {
    return <String, dynamic>{
      'id': 'theaver_marketing_linux',
      'name': 'Theaver Desktop',
      'version': '6.8.0',
      'prettyName': 'Linux Desktop',
    };
  });
  messenger.setMockMethodCallHandler(windowManagerChannel, (call) async {
    if (call.method.startsWith('is') || call.method.startsWith('has')) {
      return false;
    }
    return null;
  });
  messenger.setMockMethodCallHandler(justAudioChannel, (call) async => null);

  final previousHttpOverrides = HttpOverrides.current;
  final mockHttp = _MarketingHttpOverrides(const {});
  HttpOverrides.global = mockHttp;
  debugDisableShadows = false;

  try {
    await tester.runAsync(registerRealAppFonts);
    await tester.runAsync(() => LiquidGlassShaders.ensureLoaded(false));

    final enMap = await tester.runAsync(() => readL10nJson('en')) ?? const {};
    final ruMap = await tester.runAsync(() => readL10nJson('ru')) ?? const {};
    final uris = _AssetUris.fromDir(sceneAssetsDir, dummyVoicePath);

    final miniAppPngs = <String, Uint8List>{};
    for (final lc in ['en', 'ru']) {
      for (final ts in ['light', 'dark']) {
        final key = '$lc-$ts';
        final f = File('$miniAppRendersDir/$key@2x.png');
        if (f.existsSync()) {
          miniAppPngs[key] =
              await tester.runAsync(() => f.readAsBytes()) ?? Uint8List(0);
        }
      }
    }

    await _precacheSceneImages(tester, uris, miniAppPngs);

    for (final localeCode in ['en', 'ru']) {
      final ru = localeCode == 'ru';
      final locale = Locale(localeCode);
      final l10n = JsonAssetLocalizations(locale, ru ? ruMap : enMap, enMap);
      AppLocalizations.debugCurrent = l10n;

      final fixture = _buildLocaleFixture(localeCode: localeCode, uris: uris);
      mockHttp.routes = fixture.httpRoutes;
      await tester.runAsync(
        () => _seedLocaleState(
          localeCode: localeCode,
          uris: uris,
          fixture: fixture,
        ),
      );

      final outLocaleDir = Directory('$exportDir/$localeCode');
      await tester.runAsync(() => outLocaleDir.create(recursive: true));

      for (final brightness in [Brightness.light, Brightness.dark]) {
        final themeSlug = brightness == Brightness.dark ? 'dark' : 'light';
        final dividerColor = brightness == Brightness.dark
            ? Colors.white.withValues(alpha: 0.08)
            : Colors.black.withValues(alpha: 0.08);
        final kiraName = ru ? 'Кира Волкова' : 'Kira Volkova';
        final tiling = TilingLayoutController.instance;

        // 1. chats-mobile (390x780): real MainScreen mobile layout (rendered BEFORE
        // GroupChatScreen mounts so unreadCount badges stay intact)
        tiling.closeAllChats();
        tiling.closeEmojiSidecar();
        tiling.updateWindowMetrics(const Size(390, 780));
        await _renderAndSaveScene(
          tester: tester,
          sceneSlug: 'chats-mobile',
          localeCode: localeCode,
          themeSlug: themeSlug,
          logicalSize: const Size(390, 780),
          viewportPadding: const EdgeInsets.only(top: 14, bottom: 10),
          brightness: brightness,
          glassMode: glassMode,
          l10n: l10n,
          uris: uris,
          outPath: '${outLocaleDir.path}/chats-mobile-$themeSlug@2x.png',
          child: const HeroControllerScope.none(
            child: TileViewportScope(
              tileId: 'mobile_main',
              isChatTile: false,
              child: MainScreen(),
            ),
          ),
        );

        // 2. hero-desktop (1200x750): real TilingWorkspaceScaffold
        // [320 MainScreen | 440 PrivateChatScreen | 438 GroupChatScreen]
        tiling.closeAllChats();
        tiling.closeEmojiSidecar();
        tiling.updateWindowMetrics(const Size(1200, 750));
        tiling.updateLeftTileWidth(320.0 - tiling.leftTileWidth);
        tiling.openChatInActiveTile(
          chatId: 'chat_kira',
          chatType: 'private',
          chatName: kiraName,
          avatarUrl: uris.kiraAvatar,
          otherUserId: 'kira',
          otherUserOnline: true,
        );
        tiling.openChatInAdjacentTile(
          chatId: 'group_weekend',
          chatType: 'group',
          chatName: ru ? 'Крыша и винил' : 'Weekend Rooftop',
          avatarUrl: uris.groupWeekendAvatar,
          splitAxis: Axis.horizontal,
        );
        tiling.updateChatSplitRatio(440.0 - tiling.chatSplitRatio * 878.0, 878.0);
        tiling.setFocusedTile(tiling.chatTiles.first.tileId);

        await _renderAndSaveScene(
          tester: tester,
          sceneSlug: 'hero-desktop',
          localeCode: localeCode,
          themeSlug: themeSlug,
          logicalSize: const Size(1200, 750),
          viewportPadding: EdgeInsets.zero,
          brightness: brightness,
          glassMode: glassMode,
          l10n: l10n,
          uris: uris,
          outPath: '${outLocaleDir.path}/hero-desktop-$themeSlug@2x.png',
          child: const TilingWorkspaceScaffold(),
        );

        tiling.closeAllChats();
        tiling.closeEmojiSidecar();
        await tester.runAsync(() async {
          await AppDatabase().saveChats(
            fixture.chats.map((c) => c.toCompanion()).toList(),
          );
          ChatInstantCache.instance.putChatSummaries(fixture.chats);
        });

        // 3. calls-stream (880x550): real GroupCallScreen with 1080p60 stream & 4 participants
        final callProvider = CallStateProvider();
        const stream = CallStream(
          id: 'stream_artem_1',
          callId: 'call_party',
          streamerId: 'me',
          streamerName: 'Artem',
          sourceType: 'screen',
          resolutionWidth: 1920,
          resolutionHeight: 1080,
          fps: 60,
          bitrateKbps: 12000,
          codec: 'VP9',
          hasSystemAudio: true,
          viewerCount: 3,
        );
        callProvider.seedCallSessionForTesting(
          session: CallSession(
            id: 'call_party',
            chatId: 'group_weekend',
            initiatorId: 'me',
            callType: 'group',
            status: 'active',
            isVideo: true,
            title: ru ? 'Пятничный киновечер 🍿' : 'Friday Watch Party 🍿',
            maxParticipants: 16,
            startedAt: DateTime.utc(2026, 11, 28, 15, 0),
            participants: [
              CallParticipant(
                userId: 'me',
                displayName: ru ? 'Артём' : 'Artem',
                username: 'artem_dev',
                avatarUrl: uris.artemAvatar,
                role: 'host',
                isScreenSharing: true,
              ),
              CallParticipant(
                userId: 'kira',
                displayName: ru ? 'Кира' : 'Kira',
                username: 'kira_wave',
                avatarUrl: uris.kiraAvatar,
                isSpeaking: true,
              ),
              CallParticipant(
                userId: 'sofa',
                displayName: ru ? 'Софа' : 'Sofa',
                username: 'sofa_l',
                avatarUrl: uris.sofaAvatar,
              ),
              CallParticipant(
                userId: 'maksim',
                displayName: ru ? 'Максим' : 'Maksim',
                username: 'maks_c',
                avatarUrl: uris.maksimAvatar,
                isMuted: true,
              ),
            ],
            streams: const [stream],
          ),
          currentUserId: 'me',
          elapsed: const Duration(minutes: 42, seconds: 18),
          isScreenSharing: true,
          previewOwnScreenShare: true,
          highFidelityAudio: true,
          focusedStream: stream,
          reactions: [
            FloatingCallReaction(
              id: 'r1',
              userId: 'kira',
              emoji: '🔥',
              createdAt: DateTime.utc(2026, 11, 28, 15, 42),
            ),
            FloatingCallReaction(
              id: 'r2',
              userId: 'sofa',
              emoji: '🍿',
              createdAt: DateTime.utc(2026, 11, 28, 15, 42),
            ),
          ],
          screenSharePreviewOverride:
              FileImage(File(uris.callStreamStagePath)),
        );
        await _renderAndSaveScene(
          tester: tester,
          sceneSlug: 'calls-stream',
          localeCode: localeCode,
          themeSlug: themeSlug,
          logicalSize: const Size(880, 550),
          viewportPadding: EdgeInsets.zero,
          brightness: brightness,
          glassMode: glassMode,
          l10n: l10n,
          uris: uris,
          outPath: '${outLocaleDir.path}/calls-stream-$themeSlug@2x.png',
          customCallProvider: callProvider,
          child: Scaffold(
            backgroundColor: const Color(0xFF0B0D13),
            body: GroupCallScreen(
              callId: 'call_party',
              chatId: 'group_weekend',
              userId: 'me',
              title: ru ? 'Пятничный киновечер 🍿' : 'Friday Watch Party 🍿',
              embedded: true,
            ),
          ),
        );
        callProvider.dispose();

        // 4. bots-miniapp (880x550): [380 PrivateChatScreen(@pulse_events_bot) | 499 MiniAppWebViewSheet]
        final miniBytes = miniAppPngs['$localeCode-$themeSlug'];
        final miniSession = MiniAppSession(
          id: 'marketing_miniapp_${localeCode}_$themeSlug',
          launchData: MiniAppLaunchData(
            url: 'https://pulse.theaver.app/poll',
            initData: 'mock_init_data',
            botId: 'bot_pulse',
            botUsername: 'pulse_events_bot',
            botDisplayName: 'Pulse Events',
            botAvatarUrl: uris.botPulseAvatar,
            botIsVerified: true,
          ),
          botName: 'Pulse Events',
          botUsername: 'pulse_events_bot',
          isVerified: true,
          chatId: 'chat_bot',
        );
        miniSession.isWebContentReady = true;
        if (miniBytes != null && miniBytes.isNotEmpty) {
          miniSession.previewImageBytes = miniBytes;
        }
        miniSession.mainButton
          ..text = ru ? 'Подтвердить выбор · 19:30' : 'Confirm Vote · 19:30'
          ..isVisible = true
          ..isActive = true;

        await _renderAndSaveScene(
          tester: tester,
          sceneSlug: 'bots-miniapp',
          localeCode: localeCode,
          themeSlug: themeSlug,
          logicalSize: const Size(880, 550),
          viewportPadding: EdgeInsets.zero,
          brightness: brightness,
          glassMode: glassMode,
          l10n: l10n,
          uris: uris,
          miniAppPng: miniBytes,
          outPath: '${outLocaleDir.path}/bots-miniapp-$themeSlug@2x.png',
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                width: 380,
                child: HeroControllerScope.none(
                  child: TileViewportScope(
                    tileId: 'bot_chat',
                    isChatTile: true,
                    child: PrivateChatScreen(
                      chatId: 'chat_bot',
                      otherUserId: 'bot_pulse',
                      otherUserName: 'Pulse Events',
                      otherUserAvatar: uris.botPulseAvatar,
                      initialChatType: 'private',
                    ),
                  ),
                ),
              ),
              Container(width: 1, color: dividerColor),
              SizedBox(
                width: 499,
                child: MiniAppWebViewSheet(
                  launchData: miniSession.launchData,
                  botName: 'Pulse Events',
                  botUsername: 'pulse_events_bot',
                  isVerified: true,
                  chatId: 'chat_bot',
                  session: miniSession,
                ),
              ),
            ],
          ),
        );

        // 5. theme-glass (880x550) & 6. theme-classic (880x550)
        for (final entry in [
          ('theme-glass', GlassMode.full),
          ('theme-classic', GlassMode.disabled),
        ]) {
          await _renderAndSaveScene(
            tester: tester,
            sceneSlug: entry.$1,
            localeCode: localeCode,
            themeSlug: themeSlug,
            logicalSize: const Size(880, 550),
            viewportPadding: EdgeInsets.zero,
            brightness: brightness,
            glassMode: entry.$2,
            l10n: l10n,
            uris: uris,
            outPath: '${outLocaleDir.path}/${entry.$1}-$themeSlug@2x.png',
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  width: 320,
                  child: HeroControllerScope.none(
                    child: TileViewportScope(
                      tileId: '${entry.$1}_chats',
                      isChatTile: false,
                      child: const MainScreen(),
                    ),
                  ),
                ),
                Container(width: 1, color: dividerColor),
                SizedBox(
                  width: 559,
                  child: HeroControllerScope.none(
                    child: TileViewportScope(
                      tileId: '${entry.$1}_dialog',
                      isChatTile: true,
                      child: PrivateChatScreen(
                        chatId: 'chat_kira',
                        otherUserId: 'kira',
                        otherUserName: kiraName,
                        otherUserAvatar: uris.kiraAvatar,
                        otherUserOnline: true,
                        initialChatType: 'private',
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        }
      }
    }
  } finally {
    TilingLayoutController.instance.closeAllChats();
    TilingLayoutController.instance.closeEmojiSidecar();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 6));
    WebSocketService().setConnectedForTesting(null);
    await AppDatabase.closeAll();
    HttpOverrides.global = previousHttpOverrides;
    tester.view.resetDevicePixelRatio();
    await tester.binding.setSurfaceSize(null);
    debugDisableShadows = true;
    messenger.setMockMethodCallHandler(pathProviderChannel, null);
    messenger.setMockMethodCallHandler(secureStorageChannel, null);
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    messenger.setMockMethodCallHandler(localNotificationsChannel, null);
    messenger.setMockMethodCallHandler(webviewSnapshotChannel, null);
    messenger.setMockMethodCallHandler(webRtcMethodChannel, null);
    messenger.setMockMethodCallHandler(webRtcEventChannel, null);
    for (var i = 0; i < 16; i++) {
      messenger.setMockMethodCallHandler(
        MethodChannel('FlutterWebRTC/Texture$i'),
        null,
      );
    }
    messenger.setMockMethodCallHandler(recordMethodChannel, null);
    messenger.setMockMethodCallHandler(recordEventChannel, null);
    messenger.setMockMethodCallHandler(deviceInfoChannel, null);
    messenger.setMockMethodCallHandler(windowManagerChannel, null);
    messenger.setMockMethodCallHandler(justAudioChannel, null);
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  }
}
