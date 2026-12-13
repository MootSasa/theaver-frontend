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
        _serverTranscribeOverride = serverTranscribe,
        _resolveMediaTarget = resolveMediaTarget ?? _defaultResolveMediaTarget,
        _uiLocaleProvider = uiLocaleProvider ??
            (() => PlatformDispatcher.instance.locale.languageCode);

  static final VoiceTranscriptionCoordinator instance =
      VoiceTranscriptionCoordinator();

  final OnDeviceSttEngine? _engineOverride;
  final OnDeviceSttModelManager? _modelManagerOverride;
  final SettingsService _settings;
  final TranscriptCacheService _transcriptCache;
  final ServerTranscribeFn? _serverTranscribeOverride;
  final ResolveMediaTargetFn _resolveMediaTarget;
  final String Function() _uiLocaleProvider;

  OnDeviceSttEngine get _engine => _engineOverride ?? OnDeviceSttEngine.instance;
  OnDeviceSttModelManager get _modelManager =>
      _modelManagerOverride ?? OnDeviceSttModelManager.instance;

  List<String> _collectPreferredLangs(String uiLocale) {
    final out = <String>[];
    void addCode(String raw) {
      final norm = normalizeSttLangCode(raw);
      if (norm.isNotEmpty && !out.contains(norm)) {
        out.add(norm);
      }
    }

    addCode(uiLocale);
    for (final lang in _settings.effectiveDoNotTranslateLanguages(uiLocale)) {
      addCode(lang);
    }
    return out;
  }

  /// Directly transcribes a local audio file on-device (used when switching language
  /// on a paused voice recording preview).
  Future<OnDeviceSttTranscript> transcribeLocalFileOnDevice({
    required String filePath,
    String? forceLanguage,
    List<String> preferredLangs = const <String>[],
  }) async {
    if (!_engine.isAvailable) {
      return OnDeviceSttTranscript(
        ok: false,
        error: _engine.unavailableReason ?? 'On-device STT unavailable',
      );
    }
    await _modelManager.init();
    final catalog = _modelManager.catalog;
    final installedIds = _modelManager.installedPackIds;
    final vadPath = await _modelManager.pathForCore('silero_vad');
    final paraPath = await _modelManager.pathForCore('tinypar');
    if (vadPath == null || installedIds.isEmpty) {
      return const OnDeviceSttTranscript(
        ok: false,
        error: 'On-device STT pack not installed',
      );
    }
    final uiLocale = _uiLocaleProvider();
    final prefs = preferredLangs.isNotEmpty
        ? preferredLangs
        : _collectPreferredLangs(uiLocale);
    final cleanForce = normalizeSttLangCode(forceLanguage ?? '');
    OnDeviceSttAsset? pack;
    List<String> langs;
    if (cleanForce.isNotEmpty) {
      final resolved = resolveSisterLanguageFallback(
        cleanForce,
        preferredLangs: prefs,
      );
      pack = catalog.findInstalledPackForLanguage(resolved, installedIds);
      if (pack == null) {
        return OnDeviceSttTranscript(
          ok: false,
          error: 'Language pack for $resolved is not installed',
        );
      }
      langs = <String>[resolved];
    } else {
      pack = catalog.resolveLivePack(
        uiLocaleCode: uiLocale,
        installedPackIds: installedIds,
      );
      if (pack == null) {
        return const OnDeviceSttTranscript(
          ok: false,
          error: 'No installed language packs',
        );
      }
      langs = pack.languages;
    }
    final asrPath = await _modelManager.pathForPack(pack.id);
    if (asrPath == null) {
      return OnDeviceSttTranscript(
        ok: false,
        error: 'Pack file missing for ${pack.id}',
      );
    }
    return _engine.transcribe(
      mediaPathOrUrl: filePath,
      packId: pack.id,
      asrModelPath: asrPath,
      vadModelPath: vadPath,
      paraModelPath: paraPath,
      languages: langs,
      beam: 4,
    );
  }

  Future<VoiceTranscriptionOutcome> transcribe({
    required String chatId,
    required Message message,
    String? userId,
    bool force = false,
    String? forceLanguage,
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
    final String cleanForceLang = normalizeSttLangCode(forceLanguage ?? '');
    final bool effectiveForce = force || cleanForceLang.isNotEmpty;

    if (cacheable && !effectiveForce) {
      final cachedSync = _transcriptCache.getEntrySync(
        messageId: msgId,
        mediaUrl: mediaUrl,
      );
      if (cachedSync != null && cachedSync.text.isNotEmpty) {
        return VoiceTranscriptionOutcome(
          status: VoiceTranscriptionStatus.success,
          text: cachedSync.text,
          language: cachedSync.language ?? '',
          provider: 'cache',
          fromCache: true,
        );
      }
      if (!_transcriptCache.isReadyFor(userId)) {
        final cachedDisk = await _transcriptCache.getEntry(
          messageId: msgId,
          mediaUrl: mediaUrl,
          userId: userId,
        );
        if (cachedDisk != null && cachedDisk.text.isNotEmpty) {
          return VoiceTranscriptionOutcome(
            status: VoiceTranscriptionStatus.success,
            text: cachedDisk.text,
            language: cachedDisk.language ?? '',
            provider: 'cache',
            fromCache: true,
          );
        }
      }
    }

    final String uiLocale = _uiLocaleProvider();
    final List<String> preferredLangs = _collectPreferredLangs(uiLocale);

    if (!_settings.isOnDeviceSttEnabled) {
      return _runServerTranscription(
        chatId: chatId,
        message: message,
        userId: userId,
        cacheable: cacheable,
        force: effectiveForce,
        language: cleanForceLang.isNotEmpty ? cleanForceLang : null,
        preferredLangs: preferredLangs,
      );
    }

    final bool allowFallback = _settings.sttOnDeviceServerFallback;

    if (!_engine.isAvailable) {
      if (allowFallback) {
        return _runServerTranscription(
          chatId: chatId,
          message: message,
          userId: userId,
          cacheable: cacheable,
          force: effectiveForce,
          language: cleanForceLang.isNotEmpty ? cleanForceLang : null,
          preferredLangs: preferredLangs,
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
          force: effectiveForce,
          language: cleanForceLang.isNotEmpty ? cleanForceLang : null,
          preferredLangs: preferredLangs,
        );
      }
      final targetHint = cleanForceLang.isNotEmpty ? cleanForceLang : uiLocale;
      final suggested = catalog.findRecommendedPackForLanguage(targetHint) ??
          catalog.findPackById('en-ru-uk') ??
          (catalog.languagePacks.isNotEmpty ? catalog.languagePacks.first : null);
      return VoiceTranscriptionOutcome(
        status: VoiceTranscriptionStatus.missingPack,
        detectedLanguageCode: cleanForceLang.isNotEmpty ? cleanForceLang : null,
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
          force: effectiveForce,
          language: cleanForceLang.isNotEmpty ? cleanForceLang : null,
          preferredLangs: preferredLangs,
        );
      }
      final targetHint = cleanForceLang.isNotEmpty ? cleanForceLang : uiLocale;
      final suggested = catalog.findRecommendedPackForLanguage(targetHint) ??
          catalog.findPackById('en-ru-uk');
      return VoiceTranscriptionOutcome(
        status: VoiceTranscriptionStatus.missingPack,
        detectedLanguageCode: cleanForceLang.isNotEmpty ? cleanForceLang : null,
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
          force: effectiveForce,
          language: cleanForceLang.isNotEmpty ? cleanForceLang : null,
          preferredLangs: preferredLangs,
        );
      }
      return const VoiceTranscriptionOutcome(
        status: VoiceTranscriptionStatus.error,
        errorMessage: 'Не удалось загрузить аудиофайл для локальной расшифровки',
      );
    }

    try {
      // Explicit language override (e.g. user picked a language from the chat bubble chip).
      if (cleanForceLang.isNotEmpty) {
        final resolvedLang = resolveSisterLanguageFallback(
          cleanForceLang,
          preferredLangs: preferredLangs,
        );
        final pack =
            catalog.findInstalledPackForLanguage(resolvedLang, installedIds);
        if (pack == null) {
          final recommended =
              catalog.findRecommendedPackForLanguage(resolvedLang);
          if (allowFallback) {
            return _runServerTranscription(
              chatId: chatId,
              message: message,
              userId: userId,
              cacheable: cacheable,
              force: true,
              language: resolvedLang,
              preferredLangs: preferredLangs,
            );
          }
          if (recommended != null) {
            return VoiceTranscriptionOutcome(
              status: VoiceTranscriptionStatus.missingPack,
              detectedLanguageCode: resolvedLang,
              suggestedPack: recommended,
            );
          }
          return VoiceTranscriptionOutcome(
            status: VoiceTranscriptionStatus.error,
            detectedLanguageCode: resolvedLang,
            errorMessage:
                'Язык «$resolvedLang» пока не поддерживается локальными моделями',
          );
        }
        final asrPath = await _modelManager.pathForPack(pack.id);
        if (asrPath == null) {
          return VoiceTranscriptionOutcome(
            status: VoiceTranscriptionStatus.missingPack,
            detectedLanguageCode: resolvedLang,
            suggestedPack: pack,
          );
        }
        final asrRes = await _engine.transcribe(
          mediaPathOrUrl: target.mediaPathOrUrl,
          packId: pack.id,
          asrModelPath: asrPath,
          vadModelPath: vadPath,
          paraModelPath: paraPath,
          httpHeaders: target.headers,
          languages: <String>[resolvedLang],
          beam: 4,
        );
        if (!asrRes.ok) {
          if (allowFallback) {
            return _runServerTranscription(
              chatId: chatId,
              message: message,
              userId: userId,
              cacheable: cacheable,
              force: true,
              language: resolvedLang,
              preferredLangs: preferredLangs,
            );
          }
          return VoiceTranscriptionOutcome(
            status: VoiceTranscriptionStatus.error,
            errorMessage: asrRes.error ?? 'Локальная расшифровка не удалась',
          );
        }
        final cleanText = asrRes.text.trim();
        final finalLang =
            asrRes.language.isNotEmpty ? asrRes.language : resolvedLang;
        if (cleanText.isNotEmpty && cacheable) {
          _transcriptCache.put(
            messageId: msgId,
            mediaUrl: mediaUrl,
            text: cleanText,
            language: finalLang,
            userId: userId,
          );
        }
        return VoiceTranscriptionOutcome(
          status: VoiceTranscriptionStatus.success,
          text: cleanText,
          language: finalLang,
          provider: 'on_device',
        );
      }

      // Stage 1: Detect spoken language locally with tinylid (58 languages,
      // silence-trimmed + automatic Mode::Exact on short clips < 4 s).
      final lidRes = await _engine.detectLanguage(
        mediaPathOrUrl: target.mediaPathOrUrl,
        lidModelPath: lidPath,
        httpHeaders: target.headers,
      );

      final List<({String lang, double prob})> rawTop = lidRes.top.isNotEmpty
          ? lidRes.top
          : (lidRes.ok && normalizeSttLangCode(lidRes.language).isNotEmpty
              ? <({String lang, double prob})>[
                  (
                    lang: normalizeSttLangCode(lidRes.language),
                    prob: lidRes.probability,
                  ),
                ]
              : const <({String lang, double prob})>[]);

      // Resolve sister languages on top predictions.
      final resolvedTop = <({String lang, double prob, OnDeviceSttAsset? pack})>[];
      for (final item in rawTop) {
        final sister = resolveSisterLanguageFallback(
          item.lang,
          preferredLangs: preferredLangs,
        );
        if (sister.isEmpty || resolvedTop.any((e) => e.lang == sister)) {
          continue;
        }
        resolvedTop.add((
          lang: sister,
          prob: item.prob,
          pack: catalog.findRecommendedPackForLanguage(sister),
        ));
      }

      final top1 = resolvedTop.isNotEmpty ? resolvedTop.first : null;
      final detectedLang = top1?.lang ?? '';
      final double top1Prob = top1?.prob ?? 0.0;

      // High confidence (>= 0.70): trust tinylid's pack choice.
      if (top1 != null && top1Prob >= 0.70) {
        final installedPack =
            catalog.findInstalledPackForLanguage(top1.lang, installedIds);
        if (installedPack == null) {
          final recommended = top1.pack;
          if (recommended != null) {
            if (allowFallback) {
              return _runServerTranscription(
                chatId: chatId,
                message: message,
                userId: userId,
                cacheable: cacheable,
                force: effectiveForce,
                preferredLangs: preferredLangs,
              );
            }
            return VoiceTranscriptionOutcome(
              status: VoiceTranscriptionStatus.missingPack,
              detectedLanguageCode: top1.lang,
              suggestedPack: recommended,
            );
          }
          if (allowFallback) {
            return _runServerTranscription(
              chatId: chatId,
              message: message,
              userId: userId,
              cacheable: cacheable,
              force: effectiveForce,
              preferredLangs: preferredLangs,
            );
          }
          return VoiceTranscriptionOutcome(
            status: VoiceTranscriptionStatus.error,
            detectedLanguageCode: top1.lang,
            errorMessage:
                'Язык «${top1.lang}» пока не поддерживается локальными моделями',
          );
        }

        final allowedLangs = <String>[top1.lang];
        if (resolvedTop.length > 1) {
          final top2 = resolvedTop[1];
          if (top2.prob >= 0.15 &&
              installedPack.supportsLanguage(top2.lang) &&
              !allowedLangs.contains(top2.lang)) {
            allowedLangs.add(top2.lang);
          }
        }
        final asrPath = await _modelManager.pathForPack(installedPack.id);
        if (asrPath == null) {
          return VoiceTranscriptionOutcome(
            status: VoiceTranscriptionStatus.missingPack,
            detectedLanguageCode: top1.lang,
            suggestedPack: installedPack,
          );
        }
        final asrRes = await _engine.transcribe(
          mediaPathOrUrl: target.mediaPathOrUrl,
          packId: installedPack.id,
          asrModelPath: asrPath,
          vadModelPath: vadPath,
          paraModelPath: paraPath,
          httpHeaders: target.headers,
          languages: allowedLangs,
          beam: 4,
        );
        if (!asrRes.ok) {
          if (allowFallback) {
            return _runServerTranscription(
              chatId: chatId,
              message: message,
              userId: userId,
              cacheable: cacheable,
              force: effectiveForce,
              preferredLangs: preferredLangs,
            );
          }
          return VoiceTranscriptionOutcome(
            status: VoiceTranscriptionStatus.error,
            errorMessage: asrRes.error ?? 'Локальная расшифровка не удалась',
          );
        }
        final cleanText = asrRes.text.trim();
        final finalLang =
            asrRes.language.isNotEmpty ? asrRes.language : top1.lang;
        if (cleanText.isNotEmpty && cacheable) {
          _transcriptCache.put(
            messageId: msgId,
            mediaUrl: mediaUrl,
            text: cleanText,
            language: finalLang,
            userId: userId,
          );
        }
        return VoiceTranscriptionOutcome(
          status: VoiceTranscriptionStatus.success,
          text: cleanText,
          language: finalLang,
          provider: 'on_device',
        );
      }

      // Stage 2 (Low confidence < 0.70): evaluate installed candidate packs
      // (top-2 LID hits + user's preferred/native languages) by `mean token logp`
      // without falsely prompting to download a foreign pack on short native speech!
      final candidates = <({OnDeviceSttAsset pack, List<String> langs})>[];
      void addInstalledCandidate(OnDeviceSttAsset pack, String lang) {
        final idx = candidates.indexWhere((c) => c.pack.id == pack.id);
        if (idx >= 0) {
          if (!candidates[idx].langs.contains(lang)) {
            candidates[idx].langs.add(lang);
          }
          return;
        }
        if (candidates.length < 3) {
          candidates.add((pack: pack, langs: <String>[lang]));
        }
      }

      for (final item in resolvedTop.take(2)) {
        final installed =
            catalog.findInstalledPackForLanguage(item.lang, installedIds);
        if (installed != null) {
          addInstalledCandidate(installed, item.lang);
        }
      }
      for (final pref in preferredLangs) {
        final sister = resolveSisterLanguageFallback(
          pref,
          preferredLangs: preferredLangs,
        );
        final installed =
            catalog.findInstalledPackForLanguage(sister, installedIds);
        if (installed != null) {
          addInstalledCandidate(installed, sister);
        }
      }
      if (candidates.isEmpty) {
        final fallbackPack = catalog.resolveLivePack(
          uiLocaleCode: uiLocale,
          installedPackIds: installedIds,
        );
        if (fallbackPack != null) {
          candidates.add((
            pack: fallbackPack,
            langs: List<String>.from(fallbackPack.languages),
          ));
        }
      }

      // If no usable pack is installed at all (or mid-confidence foreign language
      // >= 0.45 when user has zero matching installed packs), prompt download.
      if (candidates.isEmpty) {
        if (allowFallback) {
          return _runServerTranscription(
            chatId: chatId,
            message: message,
            userId: userId,
            cacheable: cacheable,
            force: effectiveForce,
            preferredLangs: preferredLangs,
          );
        }
        final suggested = (top1 != null && top1Prob >= 0.25 ? top1.pack : null) ??
            catalog.findRecommendedPackForLanguage(uiLocale) ??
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

      // Evaluate candidates via `tinyasr` full-context scoring (`mean_logp` + native tie-breaker).
      OnDeviceSttTranscript? bestRes;
      double bestRank = -1e12;
      String? lastError;

      for (final cand in candidates) {
        final asrPath = await _modelManager.pathForPack(cand.pack.id);
        if (asrPath == null) continue;
        final res = await _engine.transcribe(
          mediaPathOrUrl: target.mediaPathOrUrl,
          packId: cand.pack.id,
          asrModelPath: asrPath,
          vadModelPath: vadPath,
          paraModelPath: paraPath,
          httpHeaders: target.headers,
          languages: cand.langs.isNotEmpty ? cand.langs : cand.pack.languages,
          beam: 4,
        );
        if (!res.ok) {
          lastError = res.error;
          continue;
        }
        final hasText = res.text.trim().isNotEmpty;
        final double baseScore = hasText ? (res.score ?? -5.0) : -1e9;
        final double bonus =
            preferredLangs.contains(normalizeSttLangCode(res.language))
                ? 0.08
                : 0.0;
        final double rank = baseScore + bonus;
        if (bestRes == null || rank > bestRank) {
          bestRes = res;
          bestRank = rank;
        }
      }

      if (bestRes == null) {
        if (allowFallback) {
          return _runServerTranscription(
            chatId: chatId,
            message: message,
            userId: userId,
            cacheable: cacheable,
            force: effectiveForce,
            preferredLangs: preferredLangs,
          );
        }
        return VoiceTranscriptionOutcome(
          status: VoiceTranscriptionStatus.error,
          errorMessage: lastError ?? 'Локальная расшифровка не удалась',
        );
      }

      final cleanText = bestRes.text.trim();
      final finalLang =
          bestRes.language.isNotEmpty ? bestRes.language : detectedLang;
      if (cleanText.isNotEmpty && cacheable) {
        _transcriptCache.put(
          messageId: msgId,
          mediaUrl: mediaUrl,
          text: cleanText,
          language: finalLang,
          userId: userId,
        );
      }

      return VoiceTranscriptionOutcome(
        status: VoiceTranscriptionStatus.success,
        text: cleanText,
        language: finalLang,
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
    String? language,
    List<String> preferredLangs = const <String>[],
  }) async {
    final msgId = message.id.trim();
    final res = _serverTranscribeOverride != null
        ? await _serverTranscribeOverride!(
            chatId: chatId,
            messageId: msgId,
            force: force,
            language: language,
          )
        : await DmParityService.transcribeMessage(
            chatId: chatId,
            messageId: msgId,
            force: force,
            language: language,
            preferredLangs: preferredLangs,
          );
    final cleanText = res.text.trim();
    if (res.success) {
      if (cleanText.isNotEmpty && cacheable) {
        _transcriptCache.put(
          messageId: msgId,
          mediaUrl: message.fileUrl,
          text: cleanText,
          language: res.language,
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
