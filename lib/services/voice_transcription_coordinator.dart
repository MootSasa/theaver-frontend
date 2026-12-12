import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../config/app_config.dart';
import 'chat_service.dart';
import 'dm_parity_service.dart';
import 'media_cache_manager.dart';
import 'on_device_stt_engine.dart';
import 'on_device_stt_model_manager.dart';
import 'on_device_stt_models.dart';
import 'settings_service.dart';
import 'transcript_cache_service.dart';

enum VoiceTranscriptionStatus {
  success,
  missingPack,
  unavailable,
  notConfigured,
  error,
}

class VoiceTranscriptionOutcome {
  final VoiceTranscriptionStatus status;
  final String text;
  final String language;
  final String provider;
  final bool fromCache;
  final String? errorMessage;
  final String? detectedLanguageCode;
  final OnDeviceSttAsset? suggestedPack;

  const VoiceTranscriptionOutcome({
    required this.status,
    this.text = '',
    this.language = '',
    this.provider = '',
    this.fromCache = false,
    this.errorMessage,
    this.detectedLanguageCode,
    this.suggestedPack,
  });

  bool get isSuccess => status == VoiceTranscriptionStatus.success;
}

typedef ServerTranscribeFn = Future<MessageTranscriptionResult> Function({
  String? chatId,
  required String messageId,
  bool force,
  String? language,
});

typedef ResolveMediaTargetFn = Future<
    ({
      String mediaPathOrUrl,
      Map<String, String>? headers,
      Future<void> Function()? cleanup,
    })?> Function(Message message, {required bool ephemeral});

/// Unified coordinator for voice & video-note offline transcription (`→A`).
///
/// Honors [SettingsService.isOnDeviceSttEnabled]:
/// - **On-Device mode (private)**: runs `tinylid` + `tinyasr` locally. When a
///   required model or detected language pack is not yet downloaded, it
///   strictly refuses to upload audio to the server by default and returns
///   [VoiceTranscriptionStatus.missingPack] with the recommended pack to
///   download in one tap. Only if the user explicitly enabled
///   [SettingsService.sttOnDeviceServerFallback] does it fall back to server STT.
/// - **Server mode**: calls `DmParityService.transcribeMessage`.
class VoiceTranscriptionCoordinator {
  VoiceTranscriptionCoordinator({
    OnDeviceSttEngine? engine,
    OnDeviceSttModelManager? modelManager,
    SettingsService? settings,
    TranscriptCacheService? transcriptCache,
    ServerTranscribeFn? serverTranscribe,
    ResolveMediaTargetFn? resolveMediaTarget,
    String Function()? uiLocaleProvider,
  })  : _engineOverride = engine,
        _modelManagerOverride = modelManager,
        _settings = settings ?? SettingsService(),
        _transcriptCache = transcriptCache ?? TranscriptCacheService.instance,
        _serverTranscribe = serverTranscribe ?? DmParityService.transcribeMessage,
        _resolveMediaTarget = resolveMediaTarget ?? _defaultResolveMediaTarget,
        _uiLocaleProvider = uiLocaleProvider ??
            (() => PlatformDispatcher.instance.locale.languageCode);

  static final VoiceTranscriptionCoordinator instance =
      VoiceTranscriptionCoordinator();

  final OnDeviceSttEngine? _engineOverride;
  final OnDeviceSttModelManager? _modelManagerOverride;
  final SettingsService _settings;
  final TranscriptCacheService _transcriptCache;
  final ServerTranscribeFn _serverTranscribe;
  final ResolveMediaTargetFn _resolveMediaTarget;
  final String Function() _uiLocaleProvider;

  OnDeviceSttEngine get _engine => _engineOverride ?? OnDeviceSttEngine.instance;
  OnDeviceSttModelManager get _modelManager =>
      _modelManagerOverride ?? OnDeviceSttModelManager.instance;

  Future<VoiceTranscriptionOutcome> transcribe({
    required String chatId,
    required Message message,
    String? userId,
    bool force = false,
  }) async {
    final msgId = message.id.trim();
    if (msgId.isEmpty) {
      return const VoiceTranscriptionOutcome(
        status: VoiceTranscriptionStatus.error,
        errorMessage: 'Некорректное сообщение',
      );
    }

    final bool cacheable = TranscriptCacheService.isMessageCacheable(message);
    final String? mediaUrl = message.fileUrl;

    if (cacheable && !force) {
      final cachedSync = _transcriptCache.getSync(
        messageId: msgId,
        mediaUrl: mediaUrl,
      );
      if (cachedSync != null && cachedSync.isNotEmpty) {
        return VoiceTranscriptionOutcome(
          status: VoiceTranscriptionStatus.success,
          text: cachedSync,
          provider: 'cache',
          fromCache: true,
        );
      }
      if (!_transcriptCache.isReadyFor(userId)) {
        final cachedDisk = await _transcriptCache.get(
          messageId: msgId,
          mediaUrl: mediaUrl,
          userId: userId,
        );
        if (cachedDisk != null && cachedDisk.isNotEmpty) {
          return VoiceTranscriptionOutcome(
            status: VoiceTranscriptionStatus.success,
            text: cachedDisk,
            provider: 'cache',
            fromCache: true,
          );
        }
      }
    }

    if (!_settings.isOnDeviceSttEnabled) {
      return _runServerTranscription(
        chatId: chatId,
        message: message,
        userId: userId,
        cacheable: cacheable,
        force: force,
      );
    }

    final bool allowFallback = _settings.sttOnDeviceServerFallback;
    final String uiLocale = _uiLocaleProvider();

    if (!_engine.isAvailable) {
      if (allowFallback) {
        return _runServerTranscription(
          chatId: chatId,
          message: message,
          userId: userId,
          cacheable: cacheable,
          force: force,
        );
      }
      return VoiceTranscriptionOutcome(
        status: VoiceTranscriptionStatus.unavailable,
        errorMessage: _engine.unavailableReason ??
            'Локальный движок расшифровки недоступен на этом устройстве',
      );
    }

    await _modelManager.init();
    final catalog = _modelManager.catalog;
    final installedIds = _modelManager.installedPackIds;

    // If core LID/VAD assets are not installed yet, prompt to download the
    // locale-appropriate pack (which automatically pulls core assets too).
    if (!_modelManager.hasRequiredCoreAssets) {
      if (allowFallback) {
        return _runServerTranscription(
          chatId: chatId,
          message: message,
          userId: userId,
          cacheable: cacheable,
          force: force,
        );
      }
      final suggested = catalog.findRecommendedPackForLanguage(uiLocale) ??
          catalog.findPackById('en-ru-uk') ??
          (catalog.languagePacks.isNotEmpty ? catalog.languagePacks.first : null);
      return VoiceTranscriptionOutcome(
        status: VoiceTranscriptionStatus.missingPack,
        suggestedPack: suggested,
      );
    }

    final lidPath = await _modelManager.pathForCore('tinylid');
    final vadPath = await _modelManager.pathForCore('silero_vad');
    final paraPath = await _modelManager.pathForCore('tinypar');
    if (lidPath == null || vadPath == null) {
      if (allowFallback) {
        return _runServerTranscription(
          chatId: chatId,
          message: message,
          userId: userId,
          cacheable: cacheable,
          force: force,
        );
      }
      final suggested = catalog.findRecommendedPackForLanguage(uiLocale) ??
          catalog.findPackById('en-ru-uk');
      return VoiceTranscriptionOutcome(
        status: VoiceTranscriptionStatus.missingPack,
        suggestedPack: suggested,
      );
    }

    final target = await _resolveMediaTarget(message, ephemeral: !cacheable);
    if (target == null || target.mediaPathOrUrl.isEmpty) {
      if (allowFallback) {
        return _runServerTranscription(
          chatId: chatId,
          message: message,
          userId: userId,
          cacheable: cacheable,
          force: force,
        );
      }
      return const VoiceTranscriptionOutcome(
        status: VoiceTranscriptionStatus.error,
        errorMessage: 'Не удалось загрузить аудиофайл для локальной расшифровки',
      );
    }

    try {
      // Step 1: Detect spoken language locally with tinylid (58 languages).
      final lidRes = await _engine.detectLanguage(
        mediaPathOrUrl: target.mediaPathOrUrl,
        lidModelPath: lidPath,
        httpHeaders: target.headers,
      );

      final detectedLang =
          lidRes.ok ? normalizeSttLangCode(lidRes.language) : '';
      final bool confidentLid =
          detectedLang.isNotEmpty && lidRes.probability >= 0.25;

      OnDeviceSttAsset? chosenPack;
      if (confidentLid) {
        chosenPack =
            catalog.findInstalledPackForLanguage(detectedLang, installedIds);
        if (chosenPack == null) {
          final recommended =
              catalog.findRecommendedPackForLanguage(detectedLang);
          if (recommended != null) {
            if (allowFallback) {
              return _runServerTranscription(
                chatId: chatId,
                message: message,
                userId: userId,
                cacheable: cacheable,
                force: force,
              );
            }
            return VoiceTranscriptionOutcome(
              status: VoiceTranscriptionStatus.missingPack,
              detectedLanguageCode: detectedLang,
              suggestedPack: recommended,
            );
          }
          // Detected language is outside tinyasr's 29 language packs.
          if (allowFallback) {
            return _runServerTranscription(
              chatId: chatId,
              message: message,
              userId: userId,
              cacheable: cacheable,
              force: force,
            );
          }
          return VoiceTranscriptionOutcome(
            status: VoiceTranscriptionStatus.error,
            detectedLanguageCode: detectedLang,
            errorMessage:
                'Язык «$detectedLang» пока не поддерживается локальными моделями',
          );
        }
      } else {
        // Low-confidence LID (e.g., very short utterance or quiet speech):
        // pick the user's locale pack if installed, otherwise prompt for it.
        chosenPack = catalog.resolveLivePack(
          uiLocaleCode: uiLocale,
          installedPackIds: installedIds,
        );
        if (chosenPack == null) {
          if (allowFallback) {
            return _runServerTranscription(
              chatId: chatId,
              message: message,
              userId: userId,
              cacheable: cacheable,
              force: force,
            );
          }
          final suggested = catalog.findRecommendedPackForLanguage(uiLocale) ??
              catalog.findPackById('en-ru-uk') ??
              (catalog.languagePacks.isNotEmpty
                  ? catalog.languagePacks.first
                  : null);
          return VoiceTranscriptionOutcome(
            status: VoiceTranscriptionStatus.missingPack,
            detectedLanguageCode: detectedLang.isNotEmpty ? detectedLang : null,
            suggestedPack: suggested,
          );
        }
      }

      final asrPath = await _modelManager.pathForPack(chosenPack.id);
      if (asrPath == null) {
        if (allowFallback) {
          return _runServerTranscription(
            chatId: chatId,
            message: message,
            userId: userId,
            cacheable: cacheable,
            force: force,
          );
        }
        return VoiceTranscriptionOutcome(
          status: VoiceTranscriptionStatus.missingPack,
          detectedLanguageCode: detectedLang.isNotEmpty ? detectedLang : null,
          suggestedPack: chosenPack,
        );
      }

      // Step 2: Run full-context offline beam-search transcription locally.
      final asrRes = await _engine.transcribe(
        mediaPathOrUrl: target.mediaPathOrUrl,
        packId: chosenPack.id,
        asrModelPath: asrPath,
        vadModelPath: vadPath,
        paraModelPath: paraPath,
        httpHeaders: target.headers,
        languages: chosenPack.languages,
        beam: 4,
      );

      if (!asrRes.ok) {
        if (allowFallback) {
          return _runServerTranscription(
            chatId: chatId,
            message: message,
            userId: userId,
            cacheable: cacheable,
            force: force,
          );
        }
        return VoiceTranscriptionOutcome(
          status: VoiceTranscriptionStatus.error,
          errorMessage: asrRes.error ?? 'Локальная расшифровка не удалась',
        );
      }

      final cleanText = asrRes.text.trim();
      if (cleanText.isNotEmpty && cacheable) {
        _transcriptCache.put(
          messageId: msgId,
          mediaUrl: mediaUrl,
          text: cleanText,
          userId: userId,
        );
      }

      return VoiceTranscriptionOutcome(
        status: VoiceTranscriptionStatus.success,
        text: cleanText,
        language: asrRes.language.isNotEmpty ? asrRes.language : detectedLang,
        provider: 'on_device',
      );
    } finally {
      if (target.cleanup != null) {
        try {
          await target.cleanup!();
        } catch (_) {}
      }
    }
  }

  Future<VoiceTranscriptionOutcome> _runServerTranscription({
    required String chatId,
    required Message message,
    required String? userId,
    required bool cacheable,
    required bool force,
  }) async {
    final msgId = message.id.trim();
    final res = await _serverTranscribe(
      chatId: chatId,
      messageId: msgId,
      force: force,
    );
    final cleanText = res.text.trim();
    if (res.success) {
      if (cleanText.isNotEmpty && cacheable) {
        _transcriptCache.put(
          messageId: msgId,
          mediaUrl: message.fileUrl,
          text: cleanText,
          userId: userId,
        );
      }
      return VoiceTranscriptionOutcome(
        status: VoiceTranscriptionStatus.success,
        text: cleanText,
        language: res.language,
        provider: res.provider.isNotEmpty ? res.provider : 'server',
        fromCache: res.cached,
      );
    }
    if (res.notConfigured) {
      return VoiceTranscriptionOutcome(
        status: VoiceTranscriptionStatus.notConfigured,
        errorMessage: res.message,
      );
    }
    return VoiceTranscriptionOutcome(
      status: VoiceTranscriptionStatus.error,
      errorMessage: res.message ?? 'Не удалось расшифровать сообщение',
    );
  }

  static Future<
      ({
        String mediaPathOrUrl,
        Map<String, String>? headers,
        Future<void> Function()? cleanup,
      })?> _defaultResolveMediaTarget(
    Message message, {
    required bool ephemeral,
  }) async {
    final rawUrl = message.fileUrl?.trim() ?? '';
    if (rawUrl.isEmpty) return null;

    if (kIsWeb) {
      final resolved = await MediaCacheManager.instance
          .resolveStreamableVideoTarget(rawUrl, ephemeral: ephemeral);
      if (resolved == null) return null;
      return (
        mediaPathOrUrl: resolved.uri.toString(),
        headers: resolved.headers,
        cleanup: null,
      );
    }

    if (AppConfig.isLocalFilePath(rawUrl)) {
      final f = File(rawUrl);
      if (await f.exists()) {
        return (mediaPathOrUrl: f.path, headers: null, cleanup: null);
      }
    }

    // Ephemeral / view-once / TTL media must NEVER be saved into persistent MediaCache.
    if (ephemeral) {
      final target = await MediaCacheManager.instance
          .resolveStreamableVideoTarget(rawUrl, ephemeral: true);
      if (target == null) return null;
      final tmpDir = await getTemporaryDirectory();
      final ext = p.extension(target.uri.path).isNotEmpty
          ? p.extension(target.uri.path)
          : '.bin';
      final tmpPath = p.join(
        tmpDir.path,
        'theaver_eph_stt_${DateTime.now().microsecondsSinceEpoch}$ext',
      );
      final dio = Dio(
        BaseOptions(
          connectTimeout: const Duration(seconds: 15),
          receiveTimeout: const Duration(seconds: 60),
        ),
      );
      try {
        await dio.download(
          target.uri.toString(),
          tmpPath,
          options: Options(headers: target.headers),
          deleteOnError: true,
        );
        return (
          mediaPathOrUrl: tmpPath,
          headers: null,
          cleanup: () async {
            final f = File(tmpPath);
            if (await f.exists()) {
              await f.delete();
            }
          },
        );
      } catch (e) {
        debugPrint('[VoiceTranscriptionCoordinator] Ephemeral download failed: $e');
        try {
          final f = File(tmpPath);
          if (await f.exists()) await f.delete();
        } catch (_) {}
        return null;
      }
    }

    final file = await MediaCacheManager.instance.downloadFile(rawUrl);
    if (file == null || !await file.exists()) return null;
    return (mediaPathOrUrl: file.path, headers: null, cleanup: null);
  }
}
