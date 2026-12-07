import 'dart:io';

import 'package:flutter/foundation.dart' show SynchronousFuture;
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:theaver/l10n/app_localizations.dart';
import 'package:theaver/models/media_album.dart';
import 'package:theaver/models/theav_theme.dart';
import 'package:theaver/services/chat_service.dart';
import 'package:theaver/services/file_service.dart';
import 'package:theaver/services/media_send_coordinator.dart';
import 'package:theaver/services/websocket_service.dart';
import 'package:theaver/utils/local_media_inspector.dart';
import 'package:theaver/widgets/message/audio_message_widget.dart';
import 'package:theaver/widgets/message/document_message_widget.dart';
import 'package:theaver/widgets/message/grouped_audio_bubble.dart';
import 'package:theaver/widgets/message/grouped_documents_bubble.dart';
import 'package:theaver/widgets/message/media_album_layout.dart';
import 'package:theaver/widgets/message/media_album_widget.dart';
import 'package:theaver/widgets/message/message_bubble.dart';

Message _makeMsg({
  required String id,
  required String type,
  String content = '',
  String? fileUrl,
  String? fileName,
  String? groupedId,
  bool isRound = false,
  Map<String, dynamic>? mediaPayload,
}) {
  return Message(
    id: id,
    chatId: 'chat_1',
    senderId: 'user_1',
    content: content,
    messageType: type,
    isEdited: false,
    createdAt: '2026-12-05T10:00:00Z',
    senderName: 'Alice',
    fileUrl: fileUrl,
    fileName: fileName,
    groupedId: groupedId,
    isRound: isRound,
    mediaPayload: mediaPayload,
  );
}

class _SyncL10nDelegate extends LocalizationsDelegate<AppLocalizations> {
  const _SyncL10nDelegate();

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<AppLocalizations> load(Locale locale) =>
      SynchronousFuture<AppLocalizations>(AppLocalizations(locale));

  @override
  bool shouldReload(_SyncL10nDelegate old) => false;
}

Widget _wrapWithTheme(Widget child) {
  return MaterialApp(
    locale: const Locale('ru'),
    supportedLocales: const [Locale('en'), Locale('ru')],
    localizationsDelegates: const [
      _SyncL10nDelegate(),
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    theme: TheavTheme.fromJson({'isDark': true}).toThemeData(),
    home: Scaffold(body: SingleChildScrollView(child: child)),
  );
}

void main() {
  group('UploadResult metadata & seeding', () {
    test('preserves full metadata fields from JSON and emits them in toMediaPayload', () {
      final res = UploadResult.fromJson({
        'file_id': 42,
        'object_name': 'uploads/u1/track.flac',
        'url': '/media/uploads/u1/track.flac',
        'file_name': '01 - Nightcall.flac',
        'mime_type': 'audio/flac',
        'size': 28450112,
        'duration': 258,
        'sha256': 'abc123def456',
        'as_document': false,
        'artist': 'Kavinsky',
        'title': 'Nightcall',
        'album': 'OutRun',
        'bitrate': 940000,
        'codec': 'flac',
        'thumb_url': '/media/uploads/u1/track_cover.jpg',
        'thumb_base64': 'data:image/jpeg;base64,/9j/4AAQ',
        'waveform': [4, 12, 28, 19],
        'exif_stripped': true,
      });

      expect(res.sha256, 'abc123def456');
      expect(res.artist, 'Kavinsky');
      expect(res.title, 'Nightcall');
      expect(res.album, 'OutRun');
      expect(res.bitrate, 940000);
      expect(res.codec, 'flac');
      expect(res.waveform, [4, 12, 28, 19]);
      expect(res.exifStripped, isTrue);

      final payload = res.toMediaPayload();
      expect(payload['file_id'], 42);
      expect(payload['file_name'], '01 - Nightcall.flac');
      expect(payload['mime_type'], 'audio/flac');
      expect(payload['sha256'], 'abc123def456');
      expect(payload['artist'], 'Kavinsky');
      expect(payload['title'], 'Nightcall');
      expect(payload['album'], 'OutRun');
      expect(payload['bitrate'], 940000);
      expect(payload['codec'], 'flac');
      expect(payload['waveform'], [4, 12, 28, 19]);
      expect(payload['thumb_url'], '/media/uploads/u1/track_cover.jpg');
    });

    test('shouldSeedUploadedFile always seeds untouched asDocument uploads', () {
      final movFile = File('/tmp/clip.mov');
      final docResult = UploadResult(
        fileId: 1,
        objectName: 'clip.mov',
        url: '/media/clip.mov',
        fileName: 'clip.mov',
        mimeType: 'video/quicktime',
        size: 1024,
        asDocument: true,
      );
      expect(FileService.shouldSeedUploadedFile(movFile, docResult), isTrue);

      final transcodedResult = UploadResult(
        fileId: 2,
        objectName: 'clip.mp4',
        url: '/media/clip.mp4',
        fileName: 'clip.mp4',
        mimeType: 'video/mp4',
        size: 900,
        asDocument: false,
      );
      expect(
        FileService.shouldSeedUploadedFile(movFile, transcodedResult),
        isFalse,
      );
    });
  });

  group('LocalMediaInspector classification', () {
    test('classifies audio, document, and image files accurately', () async {
      final tmp = await Directory.systemTemp.createTemp('theaver_lmi_');
      addTearDown(() async {
        if (await tmp.exists()) await tmp.delete(recursive: true);
      });

      final mp3 = File('${tmp.path}/song.mp3')..writeAsBytesSync([1, 2, 3]);
      final flac = File('${tmp.path}/lossless.flac')..writeAsBytesSync([1, 2, 3]);
      final photo = File('${tmp.path}/raw.jpg')..writeAsBytesSync([0xFF, 0xD8, 0xFF]);
      final pdf = File('${tmp.path}/report.pdf')..writeAsBytesSync([0x25, 0x50, 0x44, 0x46]);

      final stagedAudio = await LocalMediaInspector.stageAndInspect(
        mp3,
        localId: 'loc_mp3',
        asDocument: false,
      );
      expect(stagedAudio.messageType, 'audio');
      expect(stagedAudio.mimeType, 'audio/mpeg');
      expect(stagedAudio.asDocument, isFalse);

      final stagedFlac = await LocalMediaInspector.stageAndInspect(
        flac,
        localId: 'loc_flac',
        asDocument: false,
      );
      expect(stagedFlac.messageType, 'audio');
      expect(stagedFlac.mimeType, 'audio/flac');

      final stagedPhotoAsDoc = await LocalMediaInspector.stageAndInspect(
        photo,
        localId: 'loc_doc_photo',
        asDocument: true,
      );
      expect(stagedPhotoAsDoc.messageType, 'file');
      expect(stagedPhotoAsDoc.asDocument, isTrue);

      final stagedPdf = await LocalMediaInspector.stageAndInspect(
        pdf,
        localId: 'loc_pdf',
        asDocument: false,
      );
      expect(stagedPdf.messageType, 'file');
      expect(stagedPdf.mimeType, 'application/pdf');
      expect(stagedPdf.asDocument, isTrue);
    });
  });

  group('Homogeneous grouping & batching', () {
    test('groups visual, document, and audio albums and splits mixed types safely', () {
      final messages = [
        // Reversed (newest first):
        _makeMsg(id: 'a2', type: 'audio', groupedId: 'g_audio', fileUrl: '/a2.mp3'),
        _makeMsg(id: 'a1', type: 'audio', groupedId: 'g_audio', fileUrl: '/a1.mp3', content: 'Playlist'),
        _makeMsg(id: 'd2', type: 'file', groupedId: 'g_doc', fileUrl: '/d2.pdf', fileName: 'b.pdf'),
        _makeMsg(id: 'd1', type: 'file', groupedId: 'g_doc', fileUrl: '/d1.pdf', fileName: 'a.pdf', content: 'Docs'),
        _makeMsg(id: 'm2', type: 'file', groupedId: 'g_mixed', fileUrl: '/x.pdf'),
        _makeMsg(id: 'm1', type: 'image', groupedId: 'g_mixed', fileUrl: '/x.jpg'),
        _makeMsg(id: 'v2', type: 'video', groupedId: 'g_vis', fileUrl: '/v2.mp4'),
        _makeMsg(id: 'v1', type: 'image', groupedId: 'g_vis', fileUrl: '/v1.jpg', content: 'Trip'),
        _makeMsg(id: 'vc2', type: 'voice', groupedId: 'g_voice', fileUrl: '/vc2.m4a'),
        _makeMsg(id: 'vc1', type: 'voice', groupedId: 'g_voice', fileUrl: '/vc1.m4a'),
      ];

      final feed = groupMessagesIntoFeedItems(messages, isReversed: true);
      // Expected:
      // 0: FeedAlbumItem(audio, 2 items, caption='Playlist')
      // 1: FeedAlbumItem(documents, 2 items, caption='Docs')
      // 2: FeedSingleItem(m2 file — split from mixed!)
      // 3: FeedSingleItem(m1 image — split from mixed!)
      // 4: FeedAlbumItem(visual, 2 items, caption='Trip')
      // 5: FeedSingleItem(vc2 voice — never grouped)
      // 6: FeedSingleItem(vc1 voice — never grouped)
      expect(feed.length, 7);

      expect(feed[0], isA<FeedAlbumItem>());
      final audioAlbum = (feed[0] as FeedAlbumItem).album;
      expect(audioAlbum.kind, MediaAlbumKind.audio);
      expect(audioAlbum.items.length, 2);
      expect(audioAlbum.caption, 'Playlist');

      expect(feed[1], isA<FeedAlbumItem>());
      final docAlbum = (feed[1] as FeedAlbumItem).album;
      expect(docAlbum.kind, MediaAlbumKind.documents);
      expect(docAlbum.items.length, 2);
      expect(docAlbum.caption, 'Docs');

      expect(feed[2], isA<FeedSingleItem>());
      expect(feed[3], isA<FeedSingleItem>());

      expect(feed[4], isA<FeedAlbumItem>());
      final visAlbum = (feed[4] as FeedAlbumItem).album;
      expect(visAlbum.kind, MediaAlbumKind.visual);
      expect(visAlbum.items.length, 2);
      expect(visAlbum.caption, 'Trip');

      expect(feed[5], isA<FeedSingleItem>());
      expect(feed[6], isA<FeedSingleItem>());
    });

    test('MediaSendCoordinator.batchHomogeneousItems splits mixed, chunks at 10, and respects groupItems=false', () {
      final mixed = ['image', 'video', 'file', 'file', 'audio', 'audio', 'audio'];
      final grouped = MediaSendCoordinator.batchHomogeneousItems(
        mixed,
        (t) => albumKindForMessageType(t),
        groupItems: true,
      );
      expect(grouped.map((b) => b.length).toList(), [2, 2, 3]);

      final ungrouped = MediaSendCoordinator.batchHomogeneousItems(
        mixed,
        (t) => albumKindForMessageType(t),
        groupItems: false,
      );
      expect(ungrouped.length, mixed.length);
      expect(ungrouped.every((b) => b.length == 1), isTrue);

      final twelvePhotos = List<String>.filled(12, 'image');
      final chunked = MediaSendCoordinator.batchHomogeneousItems(
        twelvePhotos,
        (t) => albumKindForMessageType(t),
        groupItems: true,
      );
      expect(chunked.map((b) => b.length).toList(), [10, 2]);
    });
  });

  group('MediaAlbumLayoutCalculator aspect-ratio-aware mosaic', () {
    List<MediaAlbumItem> buildItems(List<(int, int)> dims) {
      return List.generate(dims.length, (i) {
        final (w, h) = dims[i];
        return MediaAlbumItem(
          message: _makeMsg(
            id: 'm_$i',
            type: 'image',
            fileUrl: '/img_$i.jpg',
            mediaPayload: {'width': w, 'height': h},
          ),
          index: i,
          totalCount: dims.length,
        );
      });
    }

    test('produces valid non-overlapping bounds for 2..10 items', () {
      const maxWidth = 320.0;
      for (int count = 2; count <= 10; count++) {
        final dims = List.generate(
          count,
          (i) => i.isEven ? (1600, 900) : (900, 1400),
        );
        final layout = MediaAlbumLayoutCalculator.computeLayout(
          items: buildItems(dims),
          maxWidth: maxWidth,
          isMe: true,
        );
        expect(layout.positions.length, count, reason: 'count=$count');
        expect(layout.totalHeight, greaterThan(100));

        for (int i = 0; i < layout.positions.length; i++) {
          final a = layout.positions[i];
          expect(a.width, greaterThan(10));
          expect(a.height, greaterThan(10));
          expect(a.left, greaterThanOrEqualTo(-0.01));
          expect(a.top, greaterThanOrEqualTo(-0.01));
          expect(a.left + a.width, lessThanOrEqualTo(maxWidth + 0.5));
          expect(a.top + a.height, lessThanOrEqualTo(layout.totalHeight + 0.5));
          final rectA = Rect.fromLTWH(a.left, a.top, a.width, a.height).deflate(0.5);
          for (int j = i + 1; j < layout.positions.length; j++) {
            final b = layout.positions[j];
            final rectB = Rect.fromLTWH(b.left, b.top, b.width, b.height).deflate(0.5);
            expect(
              rectA.overlaps(rectB),
              isFalse,
              reason: 'Tiles $i and $j overlapped for count=$count',
            );
          }
        }
      }
    });

    test('3-item layout adapts between wide top hero and tall left hero', () {
      final wideLayout = MediaAlbumLayoutCalculator.computeLayout(
        items: buildItems([(1920, 1080), (1000, 1000), (1000, 1000)]),
        maxWidth: 300,
        isMe: false,
      );
      // Wide hero spans full width on top
      expect(wideLayout.positions[0].width, closeTo(300, 1.0));
      expect(wideLayout.positions[1].top, greaterThan(wideLayout.positions[0].height));

      final tallLayout = MediaAlbumLayoutCalculator.computeLayout(
        items: buildItems([(800, 1400), (1000, 1000), (1000, 1000)]),
        maxWidth: 300,
        isMe: false,
      );
      // Tall hero spans full height on left
      expect(tallLayout.positions[0].height, closeTo(tallLayout.totalHeight, 1.0));
      expect(tallLayout.positions[1].left, greaterThan(tallLayout.positions[0].width));
    });
  });

  group('Model parsing & WS events', () {
    test('WebSocketEvent parses new_album', () {
      final ev = WebSocketEvent.fromJson({
        'type': 'new_album',
        'data': {
          'chat_id': 'c1',
          'grouped_id': 'g1',
          'messages': [],
        },
      });
      expect(ev.type, WebSocketEventType.newAlbum);
    });

    test('PostCommentsResult parses root_album', () {
      final res = PostCommentsResult.fromJson({
        'success': true,
        'root_post': {
          'id': '10',
          'chat_id': 'ch1',
          'sender_id': 'u1',
          'content': 'Album post',
          'message_type': 'image',
          'grouped_id': 'grp_10',
        },
        'root_album': [
          {
            'id': '10',
            'chat_id': 'ch1',
            'sender_id': 'u1',
            'content': 'Album post',
            'message_type': 'image',
            'grouped_id': 'grp_10',
          },
          {
            'id': '11',
            'chat_id': 'ch1',
            'sender_id': 'u1',
            'content': '',
            'message_type': 'image',
            'grouped_id': 'grp_10',
          },
        ],
        'comments': [],
      });
      expect(res.rootAlbum.length, 2);
      expect(res.rootAlbum[1].id, '11');
    });

    test('ScheduledMessage.toMessage preserves media dimensions & groupedId', () {
      final sm = ScheduledMessage.fromJson({
        'id': '55',
        'chat_id': 'c1',
        'sender_id': 'u1',
        'content': 'Soon',
        'message_type': 'image',
        'file_url': '/media/pic.jpg',
        'file_name': 'pic.jpg',
        'file_size': 123456,
        'width': 1200,
        'height': 800,
        'grouped_id': 'sched_grp',
      });
      final msg = sm.toMessage();
      expect(msg.groupedId, 'sched_grp');
      expect(msg.mediaFileSize, 123456);
      expect(msg.mediaWidth, 1200);
      expect(msg.mediaHeight, 800);
    });
  });

  group('Widget rendering: Document vs Media, Audio, Grouped Bubbles & Per-item Selection', () {
    testWidgets('MessageBubble renders messageType=file with .jpg URL as DocumentMessageWidget', (tester) async {
      final msg = _makeMsg(
        id: 'doc_img_1',
        type: 'file',
        fileUrl: 'https://example.com/uploads/raw_photo.jpg',
        fileName: 'raw_photo.jpg',
        mediaPayload: {'file_size': 5120000, 'as_document': true},
      );
      await tester.pumpWidget(
        _wrapWithTheme(
          MessageBubble(
            message: msg,
            isMe: true,
            currentUserId: 'user_1',
            formatTime: (_) => '12:00',
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(DocumentMessageWidget), findsOneWidget);
      expect(find.text('raw_photo.jpg'), findsOneWidget);
    });

    testWidgets('MessageBubble renders single audio message with AudioMessageWidget metadata', (tester) async {
      final msg = _makeMsg(
        id: 'aud_1',
        type: 'audio',
        fileUrl: 'https://example.com/uploads/track.flac',
        fileName: 'track.flac',
        mediaPayload: {
          'title': 'Midnight City',
          'artist': 'M83',
          'duration': 243,
          'file_size': 24000000,
          'codec': 'flac',
        },
      );
      await tester.pumpWidget(
        _wrapWithTheme(
          MessageBubble(
            message: msg,
            isMe: false,
            currentUserId: 'user_2',
            formatTime: (_) => '12:05',
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(AudioMessageWidget), findsOneWidget);
      expect(find.text('Midnight City'), findsOneWidget);
      expect(find.textContaining('M83'), findsOneWidget);
    });

    testWidgets('MediaAlbumWidget dispatches documents to GroupedDocumentsBubble with per-row selection', (tester) async {
      final m1 = _makeMsg(
        id: 'd1',
        type: 'file',
        fileUrl: 'https://example.com/a.pdf',
        fileName: 'Contract.pdf',
        groupedId: 'gdoc1',
        content: 'Two files',
        mediaPayload: {'file_size': 204800},
      );
      final m2 = _makeMsg(
        id: 'd2',
        type: 'file',
        fileUrl: 'https://example.com/b.zip',
        fileName: 'Assets.zip',
        groupedId: 'gdoc1',
        mediaPayload: {'file_size': 4096000},
      );
      final album = (groupMessagesIntoFeedItems([m2, m1], isReversed: true).first
              as FeedAlbumItem)
          .album;

      Message? toggled;
      await tester.pumpWidget(
        _wrapWithTheme(
          MediaAlbumWidget(
            album: album,
            isMe: true,
            currentUserId: 'user_1',
            formatTime: (_) => '12:10',
            isSelectionMode: true,
            selectedMessageIds: const {'d1'},
            onToggleItemSelect: (m) => toggled = m,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(GroupedDocumentsBubble), findsOneWidget);
      expect(find.text('Contract.pdf'), findsOneWidget);
      expect(find.text('Assets.zip'), findsOneWidget);
      expect(find.text('Two files'), findsOneWidget);
      expect(find.byType(MessageSelectionCheckbox), findsNWidgets(2));

      await tester.tap(find.text('Assets.zip'));
      await tester.pump();
      expect(toggled?.id, 'd2');
    });

    testWidgets('MediaAlbumWidget dispatches audio to GroupedAudioBubble with per-row selection', (tester) async {
      final m1 = _makeMsg(
        id: 'au1',
        type: 'audio',
        fileUrl: 'https://example.com/1.mp3',
        fileName: 'one.mp3',
        groupedId: 'gaud1',
        content: 'Favorites',
        mediaPayload: {'title': 'Track One', 'artist': 'Artist A', 'duration': 180},
      );
      final m2 = _makeMsg(
        id: 'au2',
        type: 'audio',
        fileUrl: 'https://example.com/2.flac',
        fileName: 'two.flac',
        groupedId: 'gaud1',
        mediaPayload: {'title': 'Track Two', 'artist': 'Artist B', 'duration': 210},
      );
      final album = (groupMessagesIntoFeedItems([m2, m1], isReversed: true).first
              as FeedAlbumItem)
          .album;

      Message? toggled;
      await tester.pumpWidget(
        _wrapWithTheme(
          MediaAlbumWidget(
            album: album,
            isMe: false,
            currentUserId: 'user_2',
            formatTime: (_) => '12:15',
            isSelectionMode: true,
            selectedMessageIds: const {'au2'},
            onToggleItemSelect: (m) => toggled = m,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(GroupedAudioBubble), findsOneWidget);
      expect(find.text('Track One'), findsOneWidget);
      expect(find.text('Track Two'), findsOneWidget);
      expect(find.text('Favorites'), findsOneWidget);
      expect(find.byType(MessageSelectionCheckbox), findsNWidgets(2));

      await tester.tap(find.text('Track One'));
      await tester.pump();
      expect(toggled?.id, 'au1');
    });
  });
}
