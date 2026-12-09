import 'package:flutter_test/flutter_test.dart';
import 'package:theaver/services/deep_link_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('DeepLinkService URI Parsing', () {
    test('parses public @handle URLs and percent-encoded %40', () {
      final alice = DeepLinkService.parseUri(
        Uri.parse('https://theaver.app/@alice'),
      );
      expect(alice, isNotNull);
      expect(alice!.type, equals(DeepLinkType.handle));
      expect(alice.identifier, equals('alice'));
      expect(alice.messageId, isNull);

      final encoded = DeepLinkService.parseUri(
        Uri.parse('https://theaver.app/%40theaver_news'),
      );
      expect(encoded, isNotNull);
      expect(encoded!.type, equals(DeepLinkType.handle));
      expect(encoded.identifier, equals('theaver_news'));
    });

    test('parses public post/message permalinks /@handle/<msgId>', () {
      final post = DeepLinkService.parseUri(
        Uri.parse('https://theaver.app/@theaver_news/142'),
      );
      expect(post, isNotNull);
      expect(post!.type, equals(DeepLinkType.handle));
      expect(post.identifier, equals('theaver_news'));
      expect(post.messageId, equals('142'));
    });

    test('parses bot start and Mini App URLs under /@bot', () {
      final startBot = DeepLinkService.parseUri(
        Uri.parse('https://theaver.app/@shop_bot?start=ref_42'),
      );
      expect(startBot, isNotNull);
      expect(startBot!.type, equals(DeepLinkType.handle));
      expect(startBot.identifier, equals('shop_bot'));
      expect(startBot.startChatParam, equals('ref_42'));

      final mainMiniApp = DeepLinkService.parseUri(
        Uri.parse('https://theaver.app/@walt?startapp=pay_1'),
      );
      expect(mainMiniApp, isNotNull);
      expect(mainMiniApp!.type, equals(DeepLinkType.miniApp));
      expect(mainMiniApp.botUsername, equals('walt'));
      expect(mainMiniApp.startParam, equals('pay_1'));

      final namedMiniApp = DeepLinkService.parseUri(
        Uri.parse('https://theaver.app/@shop_bot/orders?startapp=9'),
      );
      expect(namedMiniApp, isNotNull);
      expect(namedMiniApp!.type, equals(DeepLinkType.miniApp));
      expect(namedMiniApp.botUsername, equals('shop_bot'));
      expect(namedMiniApp.appShortName, equals('orders'));
      expect(namedMiniApp.startParam, equals('9'));
    });

    test('parses compact private invite URLs /+code', () {
      final invite = DeepLinkService.parseUri(
        Uri.parse('https://theaver.app/+invCode123'),
      );
      expect(invite, isNotNull);
      expect(invite!.type, equals(DeepLinkType.invite));
      expect(invite.identifier, equals('invCode123'));

      final lanInvite = DeepLinkService.parseUri(
        Uri.parse('http://192.168.1.50:3000/+lan_invite_88'),
      );
      expect(lanInvite, isNotNull);
      expect(lanInvite!.type, equals(DeepLinkType.invite));
      expect(lanInvite.identifier, equals('lan_invite_88'));

      final emptyPlus = DeepLinkService.parseUri(
        Uri.parse('https://theaver.app/+'),
      );
      expect(emptyPlus, isNull);
    });

    test('parses web hash routing fragments on trusted hosts', () {
      final hashHandle = DeepLinkService.parseUri(
        Uri.parse('http://localhost:3000/#/@hash_user'),
      );
      expect(hashHandle, isNotNull);
      expect(hashHandle!.type, equals(DeepLinkType.handle));
      expect(hashHandle.identifier, equals('hash_user'));

      final hashInvite = DeepLinkService.parseUri(
        Uri.parse('http://localhost:3000/#/+hash_invite'),
      );
      expect(hashInvite, isNotNull);
      expect(hashInvite!.type, equals(DeepLinkType.invite));
      expect(hashInvite.identifier, equals('hash_invite'));

      final hashTheme = DeepLinkService.parseUri(
        Uri.parse('http://localhost:3000/#/addtheme/hashTheme456'),
      );
      expect(hashTheme, isNotNull);
      expect(hashTheme!.type, equals(DeepLinkType.addTheme));
      expect(hashTheme.identifier, equals('hashTheme456'));
    });

    test('parses theme, sticker/emoji pack, invoice, campaign, and qr-login URLs', () {
      final theme = DeepLinkService.parseUri(
        Uri.parse('https://theaver.app/addtheme/cKQjOAcSGnlLUJMb'),
      );
      expect(theme?.type, equals(DeepLinkType.addTheme));
      expect(theme?.identifier, equals('cKQjOAcSGnlLUJMb'));

      final stickers = DeepLinkService.parseUri(
        Uri.parse('https://theaver.app/addstickers/cute_cats'),
      );
      expect(stickers?.type, equals(DeepLinkType.addStickers));
      expect(stickers?.identifier, equals('cute_cats'));

      final emoji = DeepLinkService.parseUri(
        Uri.parse('https://theaver.app/addemoji/react_pack'),
      );
      expect(emoji?.type, equals(DeepLinkType.addEmoji));
      expect(emoji?.identifier, equals('react_pack'));

      final invoice = DeepLinkService.parseUri(
        Uri.parse('https://theaver.app/invoice/inv_slug_1'),
      );
      expect(invoice?.type, equals(DeepLinkType.invoice));
      expect(invoice?.invoiceSlug, equals('inv_slug_1'));

      final campaign = DeepLinkService.parseUri(
        Uri.parse('https://theaver.app/campaign/Spring_Promo'),
      );
      expect(campaign?.type, equals(DeepLinkType.campaign));
      expect(campaign?.identifier, equals('spring_promo'));

      final qr = DeepLinkService.parseUri(
        Uri.parse('https://theaver.app/qr-login?token=tok_abc'),
      );
      expect(qr?.type, equals(DeepLinkType.qrLogin));
      expect(qr?.identifier, equals('tok_abc'));
    });

    test('parses custom scheme theaver:// URLs', () {
      final resolvePost = DeepLinkService.parseUri(
        Uri.parse('theaver://resolve?domain=alice&post=12'),
      );
      expect(resolvePost?.type, equals(DeepLinkType.handle));
      expect(resolvePost?.identifier, equals('alice'));
      expect(resolvePost?.messageId, equals('12'));

      final joinQuery = DeepLinkService.parseUri(
        Uri.parse('theaver://join?invite=abc123'),
      );
      expect(joinQuery?.type, equals(DeepLinkType.invite));
      expect(joinQuery?.identifier, equals('abc123'));

      final joinPath = DeepLinkService.parseUri(
        Uri.parse('theaver://join/+abc123'),
      );
      expect(joinPath?.type, equals(DeepLinkType.invite));
      expect(joinPath?.identifier, equals('abc123'));

      final theme = DeepLinkService.parseUri(
        Uri.parse('theaver://addtheme/customTheme123'),
      );
      expect(theme?.type, equals(DeepLinkType.addTheme));
      expect(theme?.identifier, equals('customTheme123'));

      final stickers = DeepLinkService.parseUri(
        Uri.parse('theaver://addstickers/pack_slug'),
      );
      expect(stickers?.type, equals(DeepLinkType.addStickers));
      expect(stickers?.identifier, equals('pack_slug'));

      final emoji = DeepLinkService.parseUri(
        Uri.parse('theaver://addemoji/emoji_slug'),
      );
      expect(emoji?.type, equals(DeepLinkType.addEmoji));
      expect(emoji?.identifier, equals('emoji_slug'));
    });

    test('rejects legacy /u/, /c/, /join/, bare paths, and untrusted external hosts', () {
      // Legacy paths rejected
      expect(DeepLinkService.parseUri(Uri.parse('https://theaver.app/u/123')), isNull);
      expect(DeepLinkService.parseUri(Uri.parse('https://theaver.app/c/news')), isNull);
      expect(DeepLinkService.parseUri(Uri.parse('https://theaver.app/join/abc')), isNull);
      expect(DeepLinkService.parseUri(Uri.parse('theaver://u/123')), isNull);
      expect(DeepLinkService.parseUri(Uri.parse('theaver://c/news')), isNull);

      // Bare marketing or unprefixed paths rejected
      expect(DeepLinkService.parseUri(Uri.parse('https://theaver.app/pricing')), isNull);
      expect(DeepLinkService.parseUri(Uri.parse('https://theaver.app/walt?startapp=x')), isNull);

      // Untrusted third-party domains strictly rejected
      expect(DeepLinkService.parseUri(Uri.parse('https://reddit.com/@alice')), isNull);
      expect(DeepLinkService.parseUri(Uri.parse('https://youtube.com/@mkbhd')), isNull);
      expect(DeepLinkService.parseUri(Uri.parse('https://example.com/+code')), isNull);
      expect(DeepLinkService.parseUri(Uri.parse('https://example.com/#/@alice')), isNull);
      expect(DeepLinkService.parseUri(Uri.parse('https://evil.com/addtheme/abc')), isNull);
    });
  });
}
