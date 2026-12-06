import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:theaver/models/call_models.dart';
import 'package:theaver/screens/call/voice_call_screen.dart';
import 'package:theaver/services/call_state_provider.dart';
import 'package:theaver/services/deep_link_service.dart';
import 'package:theaver/services/liquid_glass_provider.dart';
import 'package:theaver/services/notification_service.dart';
import 'package:theaver/widgets/call/active_call_top_banner.dart';
import 'package:theaver/widgets/call/call_banner_style.dart';
import 'package:theaver/widgets/call/call_device_transfer_banner.dart';

CallSession _sampleCall({
  String id = 'call-1',
  String chatId = 'chat-1',
  String title = 'Дизайн-команда • Голосовой чат',
  String callType = 'group',
  String status = 'active',
  bool speaking = false,
  List<CallStream> streams = const [],
}) {
  return CallSession(
    id: id,
    chatId: chatId,
    initiatorId: 'u1',
    callType: callType,
    status: status,
    isVideo: false,
    title: title,
    startedAt: DateTime(2026, 12, 6, 12, 0),
    participants: [
      CallParticipant(
        userId: 'u1',
        displayName: 'Анна',
        username: 'anna',
        role: 'speaker',
        state: 'connected',
        isSpeaking: speaking,
      ),
    ],
    streams: streams,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('ActiveCallTopBanner (Telegram-style redesign)', () {
    testWidgets(
      'shows compact 34px bar with title, timer, wave, mute only (no hangup or quality badge) and restores on tap',
      (tester) async {
        final provider = CallStateProvider();
        addTearDown(provider.dispose);
        provider.seedCallSessionForTesting(
          session: _sampleCall(
            speaking: true,
            streams: const [
              CallStream(
                id: 's1',
                callId: 'call-1',
                streamerId: 'u1',
                streamerName: 'Анна',
                resolutionWidth: 1920,
                resolutionHeight: 1080,
                fps: 60,
              ),
            ],
          ),
          elapsed: const Duration(minutes: 1, seconds: 25),
        );
        provider.setMinimized(true);

        var restoreCount = 0;
        await tester.pumpWidget(
          ChangeNotifierProvider<CallStateProvider>.value(
            value: provider,
            child: MediaQuery(
              data: const MediaQueryData(
                size: Size(320, 640),
                disableAnimations: true,
              ),
              child: MaterialApp(
                theme: ThemeData.light(),
                home: Scaffold(
                  body: ActiveCallTopBanner(
                    onRestoreCall: () => restoreCount++,
                    child: const Center(child: Text('Home')),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 300));

        expect(find.text('Дизайн-команда • Голосовой чат'), findsOneWidget);
        expect(find.text('01:25'), findsOneWidget);
        expect(find.byType(CallVoiceWaveIndicator), findsOneWidget);
        expect(find.byIcon(Icons.mic_rounded), findsOneWidget);
        // No hangup button and no orange quality badge on the minimized strip.
        expect(find.byIcon(Icons.call_end_rounded), findsNothing);
        expect(find.text('1080p60'), findsNothing);

        // Tap title area restores call.
        await tester.tap(find.text('Дизайн-команда • Голосовой чат'));
        await tester.pump();
        expect(restoreCount, 1);

        // Tap mic toggles mute without firing restore.
        await tester.tap(find.byIcon(Icons.mic_rounded));
        await tester.pump();
        expect(restoreCount, 1);
        expect(provider.isMuted, isTrue);
        expect(find.byIcon(Icons.mic_off_rounded), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'switches to screen-share indicator and shows stop screen-share action in dark mode',
      (tester) async {
        final provider = CallStateProvider();
        addTearDown(provider.dispose);
        provider.seedCallSessionForTesting(
          session: _sampleCall(title: 'Анна', callType: 'voice'),
          elapsed: const Duration(seconds: 42),
          isScreenSharing: true,
        );
        provider.setMinimized(true);

        await tester.pumpWidget(
          ChangeNotifierProvider<CallStateProvider>.value(
            value: provider,
            child: MediaQuery(
              data: const MediaQueryData(disableAnimations: true),
              child: MaterialApp(
                theme: ThemeData.dark(),
                home: Scaffold(
                  body: ActiveCallTopBanner(
                    onRestoreCall: () {},
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 300));

        expect(find.byIcon(Icons.present_to_all_rounded), findsOneWidget);
        expect(find.byIcon(Icons.stop_screen_share_rounded), findsOneWidget);
        expect(find.byIcon(Icons.call_end_rounded), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
    testWidgets(
      'mounts cleanly inside MaterialApp.builder above Navigator (no Overlay ancestor) in matte and Liquid Glass modes',
      (tester) async {
        final provider = CallStateProvider();
        addTearDown(provider.dispose);
        provider.seedCallSessionForTesting(
          session: _sampleCall(title: 'Анна', callType: 'voice'),
          elapsed: const Duration(minutes: 2, seconds: 5),
          isScreenSharing: true,
        );
        provider.setMinimized(true);

        final glassProvider = LiquidGlassProvider();
        addTearDown(glassProvider.dispose);

        for (final mode in [GlassMode.disabled, GlassMode.full]) {
          try {
            await glassProvider.setMode(mode);
          } catch (_) {}
          await tester.pumpWidget(
            MultiProvider(
              providers: [
                ChangeNotifierProvider<CallStateProvider>.value(value: provider),
                ChangeNotifierProvider<LiquidGlassProvider>.value(
                  value: glassProvider,
                ),
              ],
              child: MediaQuery(
                data: const MediaQueryData(
                  size: Size(360, 800),
                  padding: EdgeInsets.only(top: 28),
                  disableAnimations: true,
                ),
                child: MaterialApp(
                  theme: ThemeData.dark(),
                  builder: (context, child) => ActiveCallTopBanner(
                    onRestoreCall: () {},
                    child: child ?? const SizedBox.shrink(),
                  ),
                  home: const Scaffold(body: Text('MainHome')),
                ),
              ),
            ),
          );
          await tester.pump(const Duration(milliseconds: 300));

          expect(find.text('Анна'), findsOneWidget);
          expect(find.text('02:05'), findsOneWidget);
          expect(find.byIcon(Icons.mic_rounded), findsOneWidget);
          expect(find.byIcon(Icons.stop_screen_share_rounded), findsOneWidget);
          expect(tester.takeException(), isNull);
        }
      },
    );
  });

  group('CallDeviceTransferBanner', () {
    testWidgets('renders cleanly across light and dark themes when another device has a call',
        (tester) async {
      final provider = CallStateProvider();
      addTearDown(provider.dispose);
      provider.handleWsEvent('call_user_active_call_state', {
        'call_id': 'other-call-1',
        'chat_id': 'chat-99',
        'title': 'Алексей',
        'status': 'active',
      });

      for (final theme in [ThemeData.light(), ThemeData.dark()]) {
        await tester.pumpWidget(
          ChangeNotifierProvider<CallStateProvider>.value(
            value: provider,
            child: MaterialApp(
              theme: theme,
              home: const Scaffold(body: CallDeviceTransferBanner()),
            ),
          ),
        );
        await tester.pump();

        expect(find.text('Алексей'), findsOneWidget);
        expect(find.text('Звонок на другом устройстве'), findsOneWidget);
        expect(find.text('Перевести'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
    });
  });

  group('CallStateProvider.openActiveCallScreen & route tracking', () {
    testWidgets(
      'restores call screen even when isMinimized is false, pops back to buried call route, and skips duplicate when on top',
      (tester) async {
        final provider = CallStateProvider();
        addTearDown(provider.dispose);
        final prevReady = NotificationService().isMainScreenReady;
        NotificationService().isMainScreenReady = true;
        addTearDown(() => NotificationService().isMainScreenReady = prevReady);

        provider.seedCallSessionForTesting(
          session: _sampleCall(
            id: 'call-restore-1',
            chatId: 'chat-restore-1',
            title: 'Анна',
            callType: 'voice',
          ),
        );
        // Intentionally leave isMinimized == false (same state as after
        // IncomingCallScreen accept or embedded voice chat).
        expect(provider.isMinimized, isFalse);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<CallStateProvider>.value(value: provider),
              ChangeNotifierProvider<LiquidGlassProvider>(
                create: (_) => LiquidGlassProvider(),
              ),
            ],
            child: MaterialApp(
              navigatorKey: DeepLinkService().navigatorKey,
              home: const Scaffold(body: Text('RootHome')),
            ),
          ),
        );

        // 1. No call route mounted yet -> openActiveCallScreen must push call screen.
        provider.openActiveCallScreen();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pump();
        expect(find.byType(VoiceCallScreen), findsOneWidget);
        expect(
          ModalRoute.of(tester.element(find.byType(VoiceCallScreen)))?.isCurrent,
          isTrue,
        );

        // Capture the call route and verify there is exactly one pushed route.
        final nav = DeepLinkService().navigatorKey.currentState!;
        var callRouteCount = 0;
        Route<dynamic>? callRoute;
        nav.popUntil((r) {
          if (!r.isFirst) {
            callRouteCount++;
            callRoute ??= r;
          }
          return true;
        });
        expect(callRouteCount, 1);
        expect(callRoute, isNotNull);

        // 2. Call route is already on top -> openActiveCallScreen must NOT push a duplicate.
        provider.openActiveCallScreen();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pump();
        var routesAfterDuplicateTap = 0;
        nav.popUntil((r) {
          if (!r.isFirst) routesAfterDuplicateTap++;
          return true;
        });
        expect(routesAfterDuplicateTap, 1);

        // 3. Push a covering page above the call route, then tap pinned notification.
        nav.push(
          MaterialPageRoute<void>(
            builder: (_) => const Scaffold(body: Text('CoveringChat')),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pump();
        expect(find.text('CoveringChat'), findsOneWidget);
        expect(
          ModalRoute.of(tester.element(find.byType(VoiceCallScreen, skipOffstage: false)))
              ?.isCurrent,
          isFalse,
        );

        provider.openActiveCallScreen();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pump();
        expect(find.text('CoveringChat'), findsNothing);
        expect(find.byType(VoiceCallScreen), findsOneWidget);
        expect(
          ModalRoute.of(tester.element(find.byType(VoiceCallScreen)))?.isCurrent,
          isTrue,
        );

        // 4. Programmatically popUntil(isFirst) (like tapping a chat push during a call):
        // unregisterActiveCallRoute must flip isMinimized to true automatically.
        nav.popUntil((r) => r.isFirst);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        await tester.pump();
        expect(find.byType(VoiceCallScreen, skipOffstage: false), findsNothing);
        expect(find.text('RootHome'), findsOneWidget);
        expect(provider.isMinimized, isTrue);

        // Cleanly dispose call before test teardown so VoiceCallScreen timers clear.
        provider.seedCallSessionForTesting(session: null);
        await tester.pump();
      },
    );
  });
}
