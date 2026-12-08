import 'dart:convert';
import 'package:flutter/material.dart';

/// Trigger evaluation result for a `scheduled_moment` burst effect.
class ScheduledMomentEvaluation {
  /// True if we are currently inside `[moment, moment + catchupWindow]`.
  final bool shouldFireNow;

  /// Non-null if the moment is still in the future (used to schedule a local timer).
  final DateTime? fireAtLocal;

  const ScheduledMomentEvaluation({
    required this.shouldFireNow,
    this.fireAtLocal,
  });
}

/// Defines when and how often a server-driven chat effect activates.
class ChatEffectTriggerConfig {
  final String type; // always | chat_open | scheduled_moment
  final String frequency; // once_ever | once_per_day | cooldown_minutes
  final int cooldownMinutes;
  final String timezoneMode; // user_local | utc
  final String moment; // YYYY-MM-DDTHH:MM[:SS] (user_local) or RFC3339 (utc)
  final int catchupWindowMinutes;
  final List<String> chatTypes; // empty = all chat types

  const ChatEffectTriggerConfig({
    this.type = 'always',
    this.frequency = 'once_ever',
    this.cooldownMinutes = 60,
    this.timezoneMode = 'user_local',
    this.moment = '',
    this.catchupWindowMinutes = 30,
    this.chatTypes = const [],
  });

  factory ChatEffectTriggerConfig.fromJson(Map<String, dynamic> json) {
    final rawTypes = json['chat_types'];
    final types = rawTypes is List
        ? rawTypes.map((e) => e.toString().trim().toLowerCase()).where((e) => e.isNotEmpty).toList()
        : const <String>[];
    return ChatEffectTriggerConfig(
      type: (json['type'] ?? 'always').toString().trim().toLowerCase(),
      frequency: (json['frequency'] ?? 'once_ever').toString().trim().toLowerCase(),
      cooldownMinutes: (json['cooldown_minutes'] as num?)?.toInt() ?? 60,
      timezoneMode: (json['timezone_mode'] ?? 'user_local').toString().trim().toLowerCase(),
      moment: (json['moment'] ?? '').toString().trim(),
      catchupWindowMinutes: (json['catchup_window_minutes'] as num?)?.toInt() ?? 30,
      chatTypes: types,
    );
  }

  Map<String, dynamic> toJson() => {
        'type': type,
        'frequency': frequency,
        'cooldown_minutes': cooldownMinutes,
        'timezone_mode': timezoneMode,
        'moment': moment,
        'catchup_window_minutes': catchupWindowMinutes,
        'chat_types': chatTypes,
      };

  /// Parses [moment] into a local [DateTime] and checks whether it should fire now
  /// (within `[moment, moment + catchupWindowMinutes]`) or in the future.
  ScheduledMomentEvaluation evaluateScheduledMoment(
    DateTime nowLocal, {
    Duration serverClockOffset = Duration.zero,
  }) {
    if (type != 'scheduled_moment' || moment.isEmpty) {
      return const ScheduledMomentEvaluation(shouldFireNow: false);
    }

    DateTime? targetLocal;
    DateTime effectiveNow = nowLocal;

    if (timezoneMode == 'utc') {
      final parsedUtc = DateTime.tryParse(moment)?.toUtc();
      if (parsedUtc == null) {
        return const ScheduledMomentEvaluation(shouldFireNow: false);
      }
      // Adjust local clock by server offset for synchronous UTC moments
      effectiveNow = nowLocal.add(serverClockOffset);
      targetLocal = parsedUtc.toLocal();
    } else {
      // Parse naive local wall-clock time "YYYY-MM-DDTHH:MM[:SS]" without shifting timezone
      final match = RegExp(
        r'^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2})(?::(\d{2}))?',
      ).firstMatch(moment);
      if (match == null) {
        return const ScheduledMomentEvaluation(shouldFireNow: false);
      }
      targetLocal = DateTime(
        int.parse(match.group(1)!),
        int.parse(match.group(2)!),
        int.parse(match.group(3)!),
        int.parse(match.group(4)!),
        int.parse(match.group(5)!),
        int.parse(match.group(6) ?? '0'),
      );
    }

    final diff = effectiveNow.difference(targetLocal);
    if (diff.isNegative) {
      return ScheduledMomentEvaluation(
        shouldFireNow: false,
        fireAtLocal: targetLocal,
      );
    }

    // Small 2-minute tolerance even when catchupWindowMinutes == 0 for timer jitter
    final window = Duration(
      minutes: catchupWindowMinutes > 0 ? catchupWindowMinutes : 2,
    );
    if (diff <= window) {
      return const ScheduledMomentEvaluation(shouldFireNow: true);
    }
    return const ScheduledMomentEvaluation(shouldFireNow: false);
  }
}

/// Parametric 2D particle physics and visual configuration sent from server JSON.
class ChatEffectParticleConfig {
  final String emitter; // fall | rise | drift | fountain | firework
  final String shape; // circle | snowflake | star | petal | ribbon | spark | diamond | line | emoji | sprite
  final String emoji;
  final List<String> emojis;
  final List<String> spriteUrls;
  final int count;
  final double speedMin;
  final double speedMax;
  final double sizeMin;
  final double sizeMax;
  final double opacityMin;
  final double opacityMax;
  final double gravity;
  final double wind;
  final double swayAmplitude;
  final double swayFrequency;
  final double rotationSpeed;
  final List<String> colorsLight;
  final List<String> colorsDark;
  final int durationMs;
  final int burstWaves;
  final bool surfaceAccumulation;
  final double accumulationMaxHeight;
  final bool accumulationShake;

  const ChatEffectParticleConfig({
    this.emitter = 'fall',
    this.shape = 'circle',
    this.emoji = '',
    this.emojis = const [],
    this.spriteUrls = const [],
    this.count = 36,
    this.speedMin = 24.0,
    this.speedMax = 64.0,
    this.sizeMin = 2.5,
    this.sizeMax = 6.5,
    this.opacityMin = 0.28,
    this.opacityMax = 0.78,
    this.gravity = 0.0,
    this.wind = 0.0,
    this.swayAmplitude = 14.0,
    this.swayFrequency = 0.55,
    this.rotationSpeed = 0.5,
    this.colorsLight = const [],
    this.colorsDark = const [],
    this.durationMs = 3400,
    this.burstWaves = 1,
    this.surfaceAccumulation = false,
    this.accumulationMaxHeight = 3.2,
    this.accumulationShake = true,
  });

  factory ChatEffectParticleConfig.fromJson(Map<String, dynamic> json) {
    List<String> strList(dynamic raw) {
      if (raw is! List) return const [];
      return raw.map((e) => e.toString().trim()).where((e) => e.isNotEmpty).toList();
    }

    double numOr(dynamic raw, double fallback) =>
        raw is num ? raw.toDouble() : fallback;

    return ChatEffectParticleConfig(
      emitter: (json['emitter'] ?? 'fall').toString().trim().toLowerCase(),
      shape: (json['shape'] ?? 'circle').toString().trim().toLowerCase(),
      emoji: (json['emoji'] ?? '').toString().trim(),
      emojis: strList(json['emojis']),
      spriteUrls: strList(json['sprite_urls']),
      count: ((json['count'] as num?)?.toInt() ?? 36).clamp(1, 140),
      speedMin: numOr(json['speed_min'], 24.0).clamp(1.0, 900.0),
      speedMax: numOr(json['speed_max'], 64.0).clamp(1.0, 1200.0),
      sizeMin: numOr(json['size_min'], 2.5).clamp(1.0, 64.0),
      sizeMax: numOr(json['size_max'], 6.5).clamp(1.0, 96.0),
      opacityMin: numOr(json['opacity_min'], 0.28).clamp(0.02, 1.0),
      opacityMax: numOr(json['opacity_max'], 0.78).clamp(0.05, 1.0),
      gravity: numOr(json['gravity'], 0.0).clamp(-600.0, 1200.0),
      wind: numOr(json['wind'], 0.0).clamp(-400.0, 400.0),
      swayAmplitude: numOr(json['sway_amplitude'], 14.0).clamp(0.0, 120.0),
      swayFrequency: numOr(json['sway_frequency'], 0.55).clamp(0.0, 6.0),
      rotationSpeed: numOr(json['rotation_speed'], 0.5).clamp(-12.0, 12.0),
      colorsLight: strList(json['colors_light']),
      colorsDark: strList(json['colors_dark']),
      durationMs: ((json['duration_ms'] as num?)?.toInt() ?? 3400).clamp(400, 20000),
      burstWaves: ((json['burst_waves'] as num?)?.toInt() ?? 1).clamp(1, 6),
      surfaceAccumulation: json['surface_accumulation'] == true,
      accumulationMaxHeight: numOr(json['accumulation_max_height'], 3.2).clamp(1.2, 6.5),
      accumulationShake: json['accumulation_shake'] != false,
    );
  }

  Map<String, dynamic> toJson() => {
        'emitter': emitter,
        'shape': shape,
        'emoji': emoji,
        'emojis': emojis,
        'sprite_urls': spriteUrls,
        'count': count,
        'speed_min': speedMin,
        'speed_max': speedMax,
        'size_min': sizeMin,
        'size_max': sizeMax,
        'opacity_min': opacityMin,
        'opacity_max': opacityMax,
        'gravity': gravity,
        'wind': wind,
        'sway_amplitude': swayAmplitude,
        'sway_frequency': swayFrequency,
        'rotation_speed': rotationSpeed,
        'colors_light': colorsLight,
        'colors_dark': colorsDark,
        'duration_ms': durationMs,
        'burst_waves': burstWaves,
        'surface_accumulation': surfaceAccumulation,
        'accumulation_max_height': accumulationMaxHeight,
        'accumulation_shake': accumulationShake,
      };

  List<String> get resolvedEmojis {
    if (emojis.isNotEmpty) return emojis;
    if (emoji.isNotEmpty) return [emoji];
    return const ['✨'];
  }

  List<Color> resolvedColors({required bool isDark}) {
    final raw = isDark ? colorsDark : colorsLight;
    final parsed = raw.map(parseHexColor).whereType<Color>().toList();
    if (parsed.isNotEmpty) return parsed;
    if (shape == 'snowflake') {
      return isDark
          ? const [Color(0xFFFFFFFF), Color(0xFFE2EFFA)]
          : const [Color(0xFF5B7898), Color(0xFF7592B2)];
    }
    return isDark
        ? const [Color(0xFFFFFFFF), Color(0xFFCBD5E1)]
        : const [Color(0xFF64748B), Color(0xFF94A3B8)];
  }

  static Color? parseHexColor(String hex) {
    final cleaned = hex.trim().replaceFirst('#', '');
    if (cleaned.length == 6) {
      final v = int.tryParse('FF$cleaned', radix: 16);
      return v != null ? Color(v) : null;
    }
    if (cleaned.length == 8) {
      final v = int.tryParse(cleaned, radix: 16);
      return v != null ? Color(v) : null;
    }
    return null;
  }
}

/// Server-driven Lottie (`.json` / `.tgs`) configuration.
class ChatEffectLottieConfig {
  final String url;
  final bool loop;
  final double speed;
  final double opacity;
  final String fit; // cover | contain | fill | fitWidth | fitHeight
  final String alignment; // center | topCenter | bottomCenter

  const ChatEffectLottieConfig({
    this.url = '',
    this.loop = false,
    this.speed = 1.0,
    this.opacity = 1.0,
    this.fit = 'cover',
    this.alignment = 'center',
  });

  factory ChatEffectLottieConfig.fromJson(Map<String, dynamic> json) {
    return ChatEffectLottieConfig(
      url: (json['url'] ?? '').toString().trim(),
      loop: json['loop'] == true,
      speed: ((json['speed'] as num?)?.toDouble() ?? 1.0).clamp(0.1, 4.0),
      opacity: ((json['opacity'] as num?)?.toDouble() ?? 1.0).clamp(0.05, 1.0),
      fit: (json['fit'] ?? 'cover').toString().trim(),
      alignment: (json['alignment'] ?? 'center').toString().trim(),
    );
  }

  Map<String, dynamic> toJson() => {
        'url': url,
        'loop': loop,
        'speed': speed,
        'opacity': opacity,
        'fit': fit,
        'alignment': alignment,
      };

  BoxFit get boxFit => switch (fit) {
        'contain' => BoxFit.contain,
        'fill' => BoxFit.fill,
        'fitWidth' => BoxFit.fitWidth,
        'fitHeight' => BoxFit.fitHeight,
        _ => BoxFit.cover,
      };

  Alignment get resolvedAlignment => switch (alignment) {
        'topCenter' => Alignment.topCenter,
        'bottomCenter' => Alignment.bottomCenter,
        _ => Alignment.center,
      };
}

/// Optional burst haptic & SFX feedback configuration.
class ChatEffectFeedbackConfig {
  final String haptic; // none | light | medium | heavy | celebration
  final String sfxUrl;
  final double sfxVolume;

  const ChatEffectFeedbackConfig({
    this.haptic = 'none',
    this.sfxUrl = '',
    this.sfxVolume = 0.65,
  });

  factory ChatEffectFeedbackConfig.fromJson(Map<String, dynamic> json) {
    return ChatEffectFeedbackConfig(
      haptic: (json['haptic'] ?? 'none').toString().trim().toLowerCase(),
      sfxUrl: (json['sfx_url'] ?? '').toString().trim(),
      sfxVolume: ((json['sfx_volume'] as num?)?.toDouble() ?? 0.65).clamp(0.0, 1.0),
    );
  }

  Map<String, dynamic> toJson() => {
        'haptic': haptic,
        'sfx_url': sfxUrl,
        'sfx_volume': sfxVolume,
      };
}

/// Full renderer + feedback payload for a single chat effect.
class ChatEffectConfig {
  final ChatEffectParticleConfig? particles;
  final ChatEffectLottieConfig? lottie;
  final ChatEffectFeedbackConfig? feedback;
  final bool respectWallpaperContrast;

  const ChatEffectConfig({
    this.particles,
    this.lottie,
    this.feedback,
    this.respectWallpaperContrast = true,
  });

  factory ChatEffectConfig.fromJson(Map<String, dynamic> json) {
    return ChatEffectConfig(
      particles: json['particles'] is Map
          ? ChatEffectParticleConfig.fromJson(Map<String, dynamic>.from(json['particles'] as Map))
          : null,
      lottie: json['lottie'] is Map
          ? ChatEffectLottieConfig.fromJson(Map<String, dynamic>.from(json['lottie'] as Map))
          : null,
      feedback: json['feedback'] is Map
          ? ChatEffectFeedbackConfig.fromJson(Map<String, dynamic>.from(json['feedback'] as Map))
          : null,
      respectWallpaperContrast: json['respect_wallpaper_contrast'] != false,
    );
  }

  Map<String, dynamic> toJson() => {
        if (particles != null) 'particles': particles!.toJson(),
        if (lottie != null) 'lottie': lottie!.toJson(),
        if (feedback != null) 'feedback': feedback!.toJson(),
        'respect_wallpaper_contrast': respectWallpaperContrast,
      };
}

/// Server-driven chat effect definition delivered by `GET /api/chat-effects/active`.
class ChatEffectModel {
  final int id;
  final String slug;
  final String title;
  final int schemaVersion;
  final String mode; // ambient | burst
  final String renderer; // particles | lottie (unknown ignored safely)
  final List<String> surfaces; // chat | chat_list
  final String layer; // behind_messages | above_messages | header | background | foreground
  final int priority;
  final int revision;
  final int? campaignId;
  final ChatEffectTriggerConfig trigger;
  final ChatEffectConfig config;
  final DateTime? startsAt;
  final DateTime? endsAt;

  const ChatEffectModel({
    required this.id,
    required this.slug,
    this.title = '',
    this.schemaVersion = 1,
    this.mode = 'ambient',
    this.renderer = 'particles',
    this.surfaces = const ['chat'],
    this.layer = 'behind_messages',
    this.priority = 100,
    this.revision = 1,
    this.campaignId,
    this.trigger = const ChatEffectTriggerConfig(),
    this.config = const ChatEffectConfig(),
    this.startsAt,
    this.endsAt,
  });

  bool get isAmbient => mode == 'ambient';
  bool get isBurst => mode == 'burst';
  bool get isKnownRenderer => renderer == 'particles' || renderer == 'lottie';

  bool supportsSurface(String surface) => surfaces.contains(surface);

  bool matchesLayer(String targetLayer, {String? surface}) {
    if (layer == targetLayer) return true;
    if (surface == 'chat_list') {
      if (layer == 'behind_messages' && targetLayer == 'background') return true;
      if (layer == 'above_messages' && targetLayer == 'foreground') return true;
    } else if (surface == 'chat') {
      if (layer == 'background' && targetLayer == 'behind_messages') return true;
      if (layer == 'foreground' && targetLayer == 'above_messages') return true;
    }
    return false;
  }

  bool matchesChatType(String? chatType) {
    if (trigger.chatTypes.isEmpty) return true;
    final norm = (chatType ?? '').trim().toLowerCase();
    if (norm.isEmpty) return true;
    return trigger.chatTypes.contains(norm);
  }

  bool isWithinSchedule(DateTime nowUtc) {
    if (startsAt != null && nowUtc.isBefore(startsAt!.toUtc())) return false;
    if (endsAt != null && nowUtc.isAfter(endsAt!.toUtc())) return false;
    return true;
  }

  factory ChatEffectModel.fromJson(Map<String, dynamic> json) {
    final rawSurfaces = json['surfaces'];
    final surfaces = rawSurfaces is List
        ? rawSurfaces.map((e) => e.toString().trim().toLowerCase()).where((e) => e.isNotEmpty).toList()
        : const <String>['chat'];
    return ChatEffectModel(
      id: (json['id'] as num?)?.toInt() ?? 0,
      slug: (json['slug'] ?? '').toString().trim(),
      title: (json['title'] ?? '').toString(),
      schemaVersion: (json['schema_version'] as num?)?.toInt() ?? 1,
      mode: (json['mode'] ?? 'ambient').toString().trim().toLowerCase(),
      renderer: (json['renderer'] ?? 'particles').toString().trim().toLowerCase(),
      surfaces: surfaces.isEmpty ? const ['chat'] : surfaces,
      layer: (json['layer'] ?? 'behind_messages').toString().trim().toLowerCase(),
      priority: (json['priority'] as num?)?.toInt() ?? 100,
      revision: (json['revision'] as num?)?.toInt() ?? 1,
      campaignId: (json['campaign_id'] as num?)?.toInt(),
      trigger: json['trigger'] is Map
          ? ChatEffectTriggerConfig.fromJson(Map<String, dynamic>.from(json['trigger'] as Map))
          : const ChatEffectTriggerConfig(),
      config: json['config'] is Map
          ? ChatEffectConfig.fromJson(Map<String, dynamic>.from(json['config'] as Map))
          : const ChatEffectConfig(),
      startsAt: json['starts_at'] != null ? DateTime.tryParse(json['starts_at'].toString()) : null,
      endsAt: json['ends_at'] != null ? DateTime.tryParse(json['ends_at'].toString()) : null,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'slug': slug,
        'title': title,
        'schema_version': schemaVersion,
        'mode': mode,
        'renderer': renderer,
        'surfaces': surfaces,
        'layer': layer,
        'priority': priority,
        'revision': revision,
        if (campaignId != null) 'campaign_id': campaignId,
        'trigger': trigger.toJson(),
        'config': config.toJson(),
        if (startsAt != null) 'starts_at': startsAt!.toUtc().toIso8601String(),
        if (endsAt != null) 'ends_at': endsAt!.toUtc().toIso8601String(),
      };

  static String encodeList(List<ChatEffectModel> list) =>
      jsonEncode(list.map((e) => e.toJson()).toList());

  static List<ChatEffectModel> decodeList(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map>()
          .map((e) => ChatEffectModel.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    } catch (_) {
      return const [];
    }
  }
}

/// Active burst invocation broadcast to matching [ChatEffectLayer] instances.
class ChatEffectBurstEvent {
  final String runId;
  final ChatEffectModel effect;
  final String surface;
  final String? chatType;
  final DateTime firedAt;

  const ChatEffectBurstEvent({
    required this.runId,
    required this.effect,
    required this.surface,
    this.chatType,
    required this.firedAt,
  });
}
