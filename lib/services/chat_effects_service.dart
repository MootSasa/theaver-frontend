import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:just_audio/just_audio.dart';
import 'package:lottie/lottie.dart';

import '../config/app_config.dart';
import '../models/chat_effect_models.dart';
import '../utils/haptic_utils.dart';
import 'account_manager.dart';
import 'auth_service.dart';
import 'campaign_service.dart';
import 'power_saving_provider.dart';
import 'settings_service.dart';
import 'sticker_service.dart';

class ActiveChatEffectsFetchResult {
  final List<ChatEffectModel> effects;
  final Duration serverClockOffset;

  const ActiveChatEffectsFetchResult({
    required this.effects,
    required this.serverClockOffset,
  });
}

/// HTTP, asset caching (sprites + Lottie), and silent-mode-aware burst feedback service
/// for server-driven chat animations.
class ChatEffectsService {
  static final Map<String, ui.Image> _spriteCache = <String, ui.Image>{};
  static final Map<String, Future<ui.Image?>> _inFlightSprites = <String, Future<ui.Image?>>{};
  static const int _maxCachedSprites = 24;

  static AudioPlayer? _sfxPlayer;

  static Future<Map<String, String>?> _authHeaders() async {
    final token = await AuthService.getToken();
    if (token == null || token.isEmpty) return null;
    final deviceInfo = await AccountManager().getCurrentDeviceInfo();
    return {
      'Content-Type': 'application/json',
      'Authorization': 'Bearer $token',
      'X-Device-Type': deviceInfo.deviceType.name,
      'X-OS-Name': deviceInfo.os,
      'X-App-Version': AppConfig.currentVersion,
    };
  }

  /// Resolves a relative backend media URL to an absolute URL.
  static String resolveAssetUrl(String raw) => CampaignService.resolveAssetUrl(raw);

  /// Fetches active targeted chat effects from the backend.
  static Future<ActiveChatEffectsFetchResult?> fetchActiveEffects() async {
    try {
      final headers = await _authHeaders();
      if (headers == null) return null;
      final resp = await http
          .get(
            Uri.parse('${AppConfig.baseUrl}/api/chat-effects/active'),
            headers: headers,
          )
          .timeout(const Duration(seconds: 12));
      if (resp.statusCode != 200) return null;
      final decoded = jsonDecode(resp.body);
      if (decoded is! Map || decoded['success'] != true) return null;

      final rawList = decoded['effects'];
      final effects = rawList is List
          ? rawList
              .whereType<Map>()
              .map((e) => ChatEffectModel.fromJson(Map<String, dynamic>.from(e)))
              .toList()
          : const <ChatEffectModel>[];

      Duration clockOffset = Duration.zero;
      final serverMs = (decoded['server_time_ms'] as num?)?.toInt();
      if (serverMs != null && serverMs > 0) {
        final serverNow = DateTime.fromMillisecondsSinceEpoch(serverMs, isUtc: true);
        clockOffset = serverNow.difference(DateTime.now().toUtc());
      }

      return ActiveChatEffectsFetchResult(
        effects: effects,
        serverClockOffset: clockOffset,
      );
    } catch (e) {
      debugPrint('[ChatEffectsService] fetchActiveEffects error: $e');
      return null;
    }
  }

  /// Synchronous cache lookup for an already-decoded sprite image.
  static ui.Image? getCachedSpriteSync(String rawUrl) {
    final resolved = resolveAssetUrl(rawUrl);
    if (resolved.isEmpty) return null;
    return _spriteCache[resolved];
  }

  /// Downloads and decodes a PNG/WebP sprite into an LRU memory cache (deduplicated).
  static Future<ui.Image?> loadSpriteImage(String rawUrl) {
    final resolved = resolveAssetUrl(rawUrl);
    if (resolved.isEmpty) return Future.value(null);
    final cached = _spriteCache[resolved];
    if (cached != null) return Future.value(cached);
    final pending = _inFlightSprites[resolved];
    if (pending != null) return pending;

    final fut = _fetchAndDecodeSprite(resolved).whenComplete(() {
      _inFlightSprites.remove(resolved);
    });
    _inFlightSprites[resolved] = fut;
    return fut;
  }

  static Future<ui.Image?> _fetchAndDecodeSprite(String resolvedUrl) async {
    try {
      final token = await AuthService.getToken();
      final headers = <String, String>{};
      if (token != null && token.isNotEmpty) {
        final baseHost = Uri.tryParse(AppConfig.baseUrl)?.host;
        final urlHost = Uri.tryParse(resolvedUrl)?.host;
        if (baseHost != null && urlHost == baseHost) {
          headers['Authorization'] = 'Bearer $token';
        }
      }
      final resp = await http
          .get(Uri.parse(resolvedUrl), headers: headers)
          .timeout(const Duration(seconds: 12));
      if (resp.statusCode != 200 || resp.bodyBytes.isEmpty) return null;

      // Cap decoded sprite dimensions to 128px so particle drawing stays ultra-fast
      final codec = await ui.instantiateImageCodec(
        resp.bodyBytes,
        targetWidth: 128,
      );
      final frame = await codec.getNextFrame();
      codec.dispose();

      if (_spriteCache.length >= _maxCachedSprites) {
        final oldestKey = _spriteCache.keys.first;
        _spriteCache.remove(oldestKey)?.dispose();
      }
      _spriteCache[resolvedUrl] = frame.image;
      return frame.image;
    } catch (e) {
      debugPrint('[ChatEffectsService] sprite load failed ($resolvedUrl): $e');
      return null;
    }
  }

  /// Loads a server-hosted `.json` or `.tgs` Lottie composition using StickerService's
  /// unified disk + memory cache (handles gzipped `.tgs` transparently).
  static Future<LottieComposition?> loadLottieComposition(String rawUrl) async {
    final resolved = resolveAssetUrl(rawUrl);
    if (resolved.isEmpty) return null;
    try {
      return await StickerService.instance.getLottieComposition(resolved);
    } catch (e) {
      debugPrint('[ChatEffectsService] lottie load failed ($resolved): $e');
      return null;
    }
  }

  /// Plays optional burst haptics and SFX while strictly respecting power saving,
  /// in-app notification sound / DND preferences, and iOS/Android ambient silent mode.
  static Future<void> playBurstFeedback(ChatEffectFeedbackConfig? feedback) async {
    if (feedback == null) return;
    _triggerHaptic(feedback.haptic);
    if (feedback.sfxUrl.isNotEmpty && feedback.sfxVolume > 0) {
      await _playBurstSfx(feedback.sfxUrl, feedback.sfxVolume);
    }
  }

  static void _triggerHaptic(String haptic) {
    if (!PowerSavingProvider.instance.allowHaptics) return;
    switch (haptic) {
      case 'light':
        HapticUtils.tap();
        break;
      case 'medium':
        HapticUtils.impact();
        break;
      case 'heavy':
        HapticUtils.heavy();
        break;
      case 'celebration':
        HapticUtils.impact();
        Future<void>.delayed(const Duration(milliseconds: 90), () {
          if (PowerSavingProvider.instance.allowHaptics) HapticUtils.tap();
        });
        Future<void>.delayed(const Duration(milliseconds: 210), () {
          if (PowerSavingProvider.instance.allowHaptics) HapticUtils.heavy();
        });
        break;
      case 'none':
      default:
        break;
    }
  }

  /// Checks whether app-level notification sounds & quiet hours (DND) allow SFX.
  static bool _isInAppSoundAllowed() {
    try {
      final ns = SettingsService().notificationSettings;
      if (!ns.notificationsEnabled || !ns.privateChatSound) return false;
      if (ns.dndEnabled) {
        final now = DateTime.now();
        final curMin = now.hour * 60 + now.minute;
        final start = ns.dndStartMinute;
        final end = ns.dndEndMinute;
        final inQuietHours = start <= end
            ? (curMin >= start && curMin < end)
            : (curMin >= start || curMin < end);
        if (inQuietHours) return false;
      }
      return true;
    } catch (_) {
      return true;
    }
  }

  static Future<void> _playBurstSfx(String rawUrl, double volume) async {
    if (!_isInAppSoundAllowed()) return;
    final resolved = resolveAssetUrl(rawUrl);
    if (resolved.isEmpty) return;
    try {
      // Configure ambient audio session so iOS hardware silent switch is strictly obeyed
      // and active background music is mixed rather than interrupted.
      if (!kIsWeb) {
        try {
          final session = await AudioSession.instance;
          await session.configure(
            const AudioSessionConfiguration(
              avAudioSessionCategory: AVAudioSessionCategory.ambient,
              avAudioSessionCategoryOptions: AVAudioSessionCategoryOptions.mixWithOthers,
              androidAudioAttributes: AndroidAudioAttributes(
                contentType: AndroidAudioContentType.sonification,
                usage: AndroidAudioUsage.assistanceSonification,
              ),
              androidAudioFocusGainType: AndroidAudioFocusGainType.gainTransientMayDuck,
            ),
          );
        } catch (_) {}
      }

      final token = await AuthService.getToken();
      final headers = <String, String>{};
      if (token != null && token.isNotEmpty) {
        final baseHost = Uri.tryParse(AppConfig.baseUrl)?.host;
        final urlHost = Uri.tryParse(resolved)?.host;
        if (baseHost != null && urlHost == baseHost) {
          headers['Authorization'] = 'Bearer $token';
        }
      }

      _sfxPlayer ??= AudioPlayer();
      await _sfxPlayer!.stop();
      await _sfxPlayer!.setLoopMode(LoopMode.off);
      await _sfxPlayer!.setVolume(volume.clamp(0.0, 1.0));
      await _sfxPlayer!.setUrl(
        resolved,
        headers: headers.isEmpty ? null : headers,
      );
      await _sfxPlayer!.play();
    } catch (e) {
      // Expected on Web if autoplay is blocked before user gesture; fail silently.
      debugPrint('[ChatEffectsService] burst SFX skipped: $e');
    }
  }

  static Future<void> disposeResources() async {
    for (final img in _spriteCache.values) {
      img.dispose();
    }
    _spriteCache.clear();
    _inFlightSprites.clear();
    final player = _sfxPlayer;
    _sfxPlayer = null;
    if (player != null) {
      try {
        await player.dispose();
      } catch (_) {}
    }
  }
}
