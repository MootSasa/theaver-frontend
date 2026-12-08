import 'dart:convert';

/// Action button inside a server-driven campaign slide or modal.
class CampaignAction {
  final String type; // open_campaign | open_mini_app | open_deep_link | open_url | claim_reward | share_card | dismiss
  final String label;
  final String style; // primary | secondary | quiet
  final String target;
  final String botId;
  final String slug;

  const CampaignAction({
    required this.type,
    required this.label,
    this.style = 'primary',
    this.target = '',
    this.botId = '',
    this.slug = '',
  });

  factory CampaignAction.fromJson(Map<String, dynamic> json) {
    return CampaignAction(
      type: (json['type'] ?? '').toString(),
      label: (json['label'] ?? '').toString(),
      style: (json['style'] ?? 'primary').toString(),
      target: (json['target'] ?? '').toString(),
      botId: (json['bot_id'] ?? '').toString(),
      slug: (json['slug'] ?? '').toString(),
    );
  }
}

/// Interactive choice option in a `quiz_reveal` slide.
class CampaignQuizOption {
  final String id;
  final String label;
  final String subtitle;
  final String avatarUrl;
  final bool isCorrect;
  final String statLabel;

  const CampaignQuizOption({
    required this.id,
    required this.label,
    this.subtitle = '',
    this.avatarUrl = '',
    this.isCorrect = false,
    this.statLabel = '',
  });

  factory CampaignQuizOption.fromJson(Map<String, dynamic> json) {
    return CampaignQuizOption(
      id: (json['id'] ?? '').toString(),
      label: (json['label'] ?? '').toString(),
      subtitle: (json['subtitle'] ?? '').toString(),
      avatarUrl: (json['avatar_url'] ?? '').toString(),
      isCorrect: json['is_correct'] == true,
      statLabel: (json['stat_label'] ?? '').toString(),
    );
  }
}

/// Single key-value row used for dotted receipt lines and compact sub-metrics.
class CampaignReceiptRow {
  final String label;
  final String value;
  final String note;

  const CampaignReceiptRow({
    required this.label,
    required this.value,
    this.note = '',
  });

  factory CampaignReceiptRow.fromJson(Map<String, dynamic> json) {
    return CampaignReceiptRow(
      label: (json['label'] ?? '').toString(),
      value: (json['value'] ?? '').toString(),
      note: (json['note'] ?? '').toString(),
    );
  }
}

/// Single ranked row inside a `top_list` slide.
class CampaignTopItem {
  final int rank;
  final String label;
  final String value;
  final double share;
  final String avatarUrl;

  const CampaignTopItem({
    required this.rank,
    required this.label,
    required this.value,
    this.share = 0.0,
    this.avatarUrl = '',
  });

  factory CampaignTopItem.fromJson(Map<String, dynamic> json) {
    final rawShare = json['share'];
    return CampaignTopItem(
      rank: (json['rank'] is num) ? (json['rank'] as num).toInt() : 1,
      label: (json['label'] ?? '').toString(),
      value: (json['value'] ?? '').toString(),
      share: rawShare is num ? rawShare.toDouble().clamp(0.0, 1.0) : 0.0,
      avatarUrl: (json['avatar_url'] ?? '').toString(),
    );
  }
}

/// Structured data for rendering the print-style PNG share card.
class CampaignShareData {
  final int year;
  final String displayName;
  final String username;
  final String avatarUrl;
  final String archetypeTitle;
  final String archetypeDesc;
  final String topPeerLabel;
  final String topPeerName;
  final List<CampaignReceiptRow> stats;
  final String footerTag;

  const CampaignShareData({
    required this.year,
    required this.displayName,
    this.username = '',
    this.avatarUrl = '',
    required this.archetypeTitle,
    required this.archetypeDesc,
    this.topPeerLabel = '',
    this.topPeerName = '',
    this.stats = const [],
    this.footerTag = '',
  });

  factory CampaignShareData.fromJson(Map<String, dynamic> json) {
    final rawStats = json['stats'];
    return CampaignShareData(
      year: (json['year'] is num) ? (json['year'] as num).toInt() : DateTime.now().year,
      displayName: (json['display_name'] ?? '').toString(),
      username: (json['username'] ?? '').toString(),
      avatarUrl: (json['avatar_url'] ?? '').toString(),
      archetypeTitle: (json['archetype_title'] ?? '').toString(),
      archetypeDesc: (json['archetype_desc'] ?? '').toString(),
      topPeerLabel: (json['top_peer_label'] ?? '').toString(),
      topPeerName: (json['top_peer_name'] ?? '').toString(),
      stats: rawStats is List
          ? rawStats
              .whereType<Map>()
              .map((e) => CampaignReceiptRow.fromJson(Map<String, dynamic>.from(e)))
              .toList()
          : const [],
      footerTag: (json['footer_tag'] ?? '').toString(),
    );
  }
}

/// Optional background track and SFX configuration for a campaign.
class CampaignAudioConfig {
  final String backgroundUrl;
  final double volume;
  final bool loop;
  final bool defaultMuted;
  final String transitionSfxUrl;
  final String revealSfxUrl;

  const CampaignAudioConfig({
    this.backgroundUrl = '',
    this.volume = 0.35,
    this.loop = true,
    this.defaultMuted = false,
    this.transitionSfxUrl = '',
    this.revealSfxUrl = '',
  });

  bool get hasAnyAudio =>
      backgroundUrl.isNotEmpty ||
      transitionSfxUrl.isNotEmpty ||
      revealSfxUrl.isNotEmpty;

  factory CampaignAudioConfig.fromJson(Map<String, dynamic> json) {
    final vol = json['volume'];
    return CampaignAudioConfig(
      backgroundUrl: (json['background_url'] ?? '').toString(),
      volume: vol is num ? vol.toDouble().clamp(0.05, 1.0) : 0.35,
      loop: json['loop'] != false,
      defaultMuted: json['default_muted'] == true,
      transitionSfxUrl: (json['transition_sfx_url'] ?? '').toString(),
      revealSfxUrl: (json['reveal_sfx_url'] ?? '').toString(),
    );
  }
}

/// Resolved localized slide delivered by GET /api/campaigns/:slug/render.
class CampaignSlide {
  final String id;
  final String type;
  final String theme;
  final String accentColorHex;
  final String backgroundImageUrl;
  final double backgroundDim;
  final String folioLabel;
  final String kicker;
  final String title;
  final String subtitle;
  final String footnote;
  final String bodyMarkdown;
  final double metricValue;
  final String metricSuffix;
  final String metricUnit;
  final List<CampaignReceiptRow> subMetrics;
  final String avatarUrl;
  final String mediaUrl;
  final String mediaKind;
  final String emoji;
  final String sfxUrl;
  final List<CampaignQuizOption> quizOptions;
  final String quizRevealMsg;
  final String quizCorrectMsg;
  final String quizWrongMsg;
  final List<int> hourlyCounts;
  final int peakHour;
  final List<double> voiceBars;
  final String voiceDuration;
  final List<CampaignTopItem> topItems;
  final List<CampaignReceiptRow> receiptRows;
  final String receiptFooter;
  final String archetypeCode;
  final CampaignShareData? shareData;
  final List<CampaignAction> actions;

  const CampaignSlide({
    required this.id,
    required this.type,
    this.theme = 'auto',
    this.accentColorHex = '',
    this.backgroundImageUrl = '',
    this.backgroundDim = 0.0,
    this.folioLabel = '',
    this.kicker = '',
    this.title = '',
    this.subtitle = '',
    this.footnote = '',
    this.bodyMarkdown = '',
    this.metricValue = 0,
    this.metricSuffix = '',
    this.metricUnit = '',
    this.subMetrics = const [],
    this.avatarUrl = '',
    this.mediaUrl = '',
    this.mediaKind = '',
    this.emoji = '',
    this.sfxUrl = '',
    this.quizOptions = const [],
    this.quizRevealMsg = '',
    this.quizCorrectMsg = '',
    this.quizWrongMsg = '',
    this.hourlyCounts = const [],
    this.peakHour = 0,
    this.voiceBars = const [],
    this.voiceDuration = '',
    this.topItems = const [],
    this.receiptRows = const [],
    this.receiptFooter = '',
    this.archetypeCode = '',
    this.shareData,
    this.actions = const [],
  });

  factory CampaignSlide.fromJson(Map<String, dynamic> json) {
    List<T> parseList<T>(dynamic raw, T Function(Map<String, dynamic>) fn) {
      if (raw is! List) return const [];
      return raw.whereType<Map>().map((e) => fn(Map<String, dynamic>.from(e))).toList();
    }

    return CampaignSlide(
      id: (json['id'] ?? '').toString(),
      type: (json['type'] ?? 'hero').toString(),
      theme: (json['theme'] ?? 'auto').toString(),
      accentColorHex: (json['accent_color'] ?? '').toString(),
      backgroundImageUrl: (json['background_image_url'] ?? '').toString(),
      backgroundDim: (json['background_dim'] is num)
          ? (json['background_dim'] as num).toDouble().clamp(0.0, 0.85)
          : 0.0,
      folioLabel: (json['folio_label'] ?? '').toString(),
      kicker: (json['kicker'] ?? '').toString(),
      title: (json['title'] ?? '').toString(),
      subtitle: (json['subtitle'] ?? '').toString(),
      footnote: (json['footnote'] ?? '').toString(),
      bodyMarkdown: (json['body_markdown'] ?? '').toString(),
      metricValue: (json['metric_value'] is num) ? (json['metric_value'] as num).toDouble() : 0.0,
      metricSuffix: (json['metric_suffix'] ?? '').toString(),
      metricUnit: (json['metric_unit'] ?? '').toString(),
      subMetrics: parseList(json['sub_metrics'], CampaignReceiptRow.fromJson),
      avatarUrl: (json['avatar_url'] ?? '').toString(),
      mediaUrl: (json['media_url'] ?? '').toString(),
      mediaKind: (json['media_kind'] ?? '').toString(),
      emoji: (json['emoji'] ?? '').toString(),
      sfxUrl: (json['sfx_url'] ?? '').toString(),
      quizOptions: parseList(json['quiz_options'], CampaignQuizOption.fromJson),
      quizRevealMsg: (json['quiz_reveal_msg'] ?? '').toString(),
      quizCorrectMsg: (json['quiz_correct_msg'] ?? '').toString(),
      quizWrongMsg: (json['quiz_wrong_msg'] ?? '').toString(),
      hourlyCounts: json['hourly_counts'] is List
          ? (json['hourly_counts'] as List).map((e) => (e is num) ? e.toInt() : 0).toList()
          : const [],
      peakHour: (json['peak_hour'] is num) ? (json['peak_hour'] as num).toInt() : 0,
      voiceBars: json['voice_bars'] is List
          ? (json['voice_bars'] as List).map((e) => (e is num) ? e.toDouble() : 0.3).toList()
          : const [],
      voiceDuration: (json['voice_duration'] ?? '').toString(),
      topItems: parseList(json['top_items'], CampaignTopItem.fromJson),
      receiptRows: parseList(json['receipt_rows'], CampaignReceiptRow.fromJson),
      receiptFooter: (json['receipt_footer'] ?? '').toString(),
      archetypeCode: (json['archetype_code'] ?? '').toString(),
      shareData: json['share_data'] is Map
          ? CampaignShareData.fromJson(Map<String, dynamic>.from(json['share_data'] as Map))
          : null,
      actions: parseList(json['actions'], CampaignAction.fromJson),
    );
  }
}

/// Resolved localized banner metadata shown above the chat list.
class CampaignBannerConfig {
  final String title;
  final String subtitle;
  final String ctaLabel;
  final String theme;
  final String accentColorHex;
  final String iconName;
  final String actionType;
  final String actionTarget;
  final bool dismissible;

  const CampaignBannerConfig({
    required this.title,
    this.subtitle = '',
    this.ctaLabel = '',
    this.theme = 'auto',
    this.accentColorHex = '',
    this.iconName = 'book',
    this.actionType = '',
    this.actionTarget = '',
    this.dismissible = true,
  });

  factory CampaignBannerConfig.fromJson(Map<String, dynamic> json) {
    return CampaignBannerConfig(
      title: (json['title'] ?? '').toString(),
      subtitle: (json['subtitle'] ?? '').toString(),
      ctaLabel: (json['cta_label'] ?? '').toString(),
      theme: (json['theme'] ?? 'auto').toString(),
      accentColorHex: (json['accent_color'] ?? '').toString(),
      iconName: (json['icon_name'] ?? 'book').toString(),
      actionType: (json['action_type'] ?? '').toString(),
      actionTarget: (json['action_target'] ?? '').toString(),
      dismissible: json['dismissible'] != false,
    );
  }

  Map<String, dynamic> toJson() => {
        'title': title,
        'subtitle': subtitle,
        'cta_label': ctaLabel,
        'theme': theme,
        'accent_color': accentColorHex,
        'icon_name': iconName,
        if (actionType.isNotEmpty) 'action_type': actionType,
        if (actionTarget.isNotEmpty) 'action_target': actionTarget,
        'dismissible': dismissible,
      };
}

/// Summary item returned by GET /api/campaigns/active and GET /api/campaigns/hub.
class CampaignSummary {
  final int id;
  final String slug;
  final String status;
  final int schemaVersion;
  final String campaignKind; // story | modal | banner_only | mini_app
  final String triggerMode; // banner | auto_open_once | modal_once | hub_only
  final int priority;
  final CampaignBannerConfig? banner;
  final String miniAppUrl;
  final String miniAppBotId;
  final DateTime? startsAt;
  final DateTime? endsAt;
  final bool showBanner;
  final bool shouldAutoOpen;
  final bool isDismissed;
  final bool isOpened;
  final bool isCompleted;
  final bool hasReward;
  final bool rewardClaimed;
  final int lastSlideIndex;

  const CampaignSummary({
    required this.id,
    required this.slug,
    required this.status,
    this.schemaVersion = 1,
    this.campaignKind = 'story',
    this.triggerMode = 'banner',
    this.priority = 100,
    this.banner,
    this.miniAppUrl = '',
    this.miniAppBotId = '',
    this.startsAt,
    this.endsAt,
    this.showBanner = false,
    this.shouldAutoOpen = false,
    this.isDismissed = false,
    this.isOpened = false,
    this.isCompleted = false,
    this.hasReward = false,
    this.rewardClaimed = false,
    this.lastSlideIndex = 0,
  });

  CampaignSummary copyWith({
    bool? showBanner,
    bool? shouldAutoOpen,
    bool? isDismissed,
    bool? isOpened,
    bool? isCompleted,
    bool? rewardClaimed,
  }) {
    return CampaignSummary(
      id: id,
      slug: slug,
      status: status,
      schemaVersion: schemaVersion,
      campaignKind: campaignKind,
      triggerMode: triggerMode,
      priority: priority,
      banner: banner,
      miniAppUrl: miniAppUrl,
      miniAppBotId: miniAppBotId,
      startsAt: startsAt,
      endsAt: endsAt,
      showBanner: showBanner ?? this.showBanner,
      shouldAutoOpen: shouldAutoOpen ?? this.shouldAutoOpen,
      isDismissed: isDismissed ?? this.isDismissed,
      isOpened: isOpened ?? this.isOpened,
      isCompleted: isCompleted ?? this.isCompleted,
      hasReward: hasReward,
      rewardClaimed: rewardClaimed ?? this.rewardClaimed,
      lastSlideIndex: lastSlideIndex,
    );
  }

  factory CampaignSummary.fromJson(Map<String, dynamic> json) {
    DateTime? parseDt(dynamic raw) {
      if (raw == null) return null;
      return DateTime.tryParse(raw.toString());
    }

    return CampaignSummary(
      id: (json['id'] is num) ? (json['id'] as num).toInt() : 0,
      slug: (json['slug'] ?? '').toString(),
      status: (json['status'] ?? 'active').toString(),
      schemaVersion: (json['schema_version'] is num) ? (json['schema_version'] as num).toInt() : 1,
      campaignKind: (json['campaign_kind'] ?? 'story').toString(),
      triggerMode: (json['trigger_mode'] ?? 'banner').toString(),
      priority: (json['priority'] is num) ? (json['priority'] as num).toInt() : 100,
      banner: json['banner'] is Map
          ? CampaignBannerConfig.fromJson(Map<String, dynamic>.from(json['banner'] as Map))
          : null,
      miniAppUrl: (json['mini_app_url'] ?? '').toString(),
      miniAppBotId: (json['mini_app_bot_id'] ?? '').toString(),
      startsAt: parseDt(json['starts_at']),
      endsAt: parseDt(json['ends_at']),
      showBanner: json['show_banner'] == true,
      shouldAutoOpen: json['should_auto_open'] == true,
      isDismissed: json['is_dismissed'] == true,
      isOpened: json['is_opened'] == true,
      isCompleted: json['is_completed'] == true,
      hasReward: json['has_reward'] == true,
      rewardClaimed: json['reward_claimed'] == true,
      lastSlideIndex: (json['last_slide_index'] is num) ? (json['last_slide_index'] as num).toInt() : 0,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'slug': slug,
        'status': status,
        'schema_version': schemaVersion,
        'campaign_kind': campaignKind,
        'trigger_mode': triggerMode,
        'priority': priority,
        if (banner != null) 'banner': banner!.toJson(),
        'mini_app_url': miniAppUrl,
        'mini_app_bot_id': miniAppBotId,
        if (startsAt != null) 'starts_at': startsAt!.toUtc().toIso8601String(),
        if (endsAt != null) 'ends_at': endsAt!.toUtc().toIso8601String(),
        'show_banner': showBanner,
        'should_auto_open': shouldAutoOpen,
        'is_dismissed': isDismissed,
        'is_opened': isOpened,
        'is_completed': isCompleted,
        'has_reward': hasReward,
        'reward_claimed': rewardClaimed,
        'last_slide_index': lastSlideIndex,
      };

  static String encodeList(List<CampaignSummary> items) =>
      jsonEncode(items.map((e) => e.toJson()).toList());

  static List<CampaignSummary> decodeList(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded
            .whereType<Map>()
            .map((e) => CampaignSummary.fromJson(Map<String, dynamic>.from(e)))
            .toList();
      }
    } catch (_) {}
    return const [];
  }
}

/// Reward info attached to a rendered campaign bundle.
class CampaignRewardInfo {
  final String rewardType;
  final String rewardId;
  final String secondaryType;
  final String secondaryId;
  final String title;
  final String description;
  final String claimLabel;
  final String claimedLabel;
  final bool claimed;

  const CampaignRewardInfo({
    required this.rewardType,
    required this.rewardId,
    this.secondaryType = '',
    this.secondaryId = '',
    this.title = '',
    this.description = '',
    this.claimLabel = '',
    this.claimedLabel = '',
    this.claimed = false,
  });

  CampaignRewardInfo copyWith({bool? claimed}) => CampaignRewardInfo(
        rewardType: rewardType,
        rewardId: rewardId,
        secondaryType: secondaryType,
        secondaryId: secondaryId,
        title: title,
        description: description,
        claimLabel: claimLabel,
        claimedLabel: claimedLabel,
        claimed: claimed ?? this.claimed,
      );

  factory CampaignRewardInfo.fromJson(Map<String, dynamic> json) {
    return CampaignRewardInfo(
      rewardType: (json['reward_type'] ?? '').toString(),
      rewardId: (json['reward_id'] ?? '').toString(),
      secondaryType: (json['secondary_type'] ?? '').toString(),
      secondaryId: (json['secondary_id'] ?? '').toString(),
      title: (json['title'] ?? '').toString(),
      description: (json['description'] ?? '').toString(),
      claimLabel: (json['claim_label'] ?? '').toString(),
      claimedLabel: (json['claimed_label'] ?? '').toString(),
      claimed: json['claimed'] == true,
    );
  }
}

/// Full rendered bundle returned by GET /api/campaigns/:slug/render.
class CampaignRenderBundle {
  final int id;
  final String slug;
  final int schemaVersion;
  final String campaignKind;
  final String locale;
  final String folioTitle;
  final String miniAppUrl;
  final String miniAppBotId;
  final CampaignAudioConfig? audio;
  final List<CampaignSlide> slides;
  final CampaignRewardInfo? reward;
  final bool shareEnabled;

  const CampaignRenderBundle({
    required this.id,
    required this.slug,
    this.schemaVersion = 1,
    this.campaignKind = 'story',
    this.locale = 'ru',
    this.folioTitle = '',
    this.miniAppUrl = '',
    this.miniAppBotId = '',
    this.audio,
    this.slides = const [],
    this.reward,
    this.shareEnabled = false,
  });

  bool get hasSlideAudio =>
      (audio?.hasAnyAudio ?? false) || slides.any((s) => s.sfxUrl.isNotEmpty);

  factory CampaignRenderBundle.fromJson(Map<String, dynamic> json) {
    final rawSlides = json['slides'];
    return CampaignRenderBundle(
      id: (json['id'] is num) ? (json['id'] as num).toInt() : 0,
      slug: (json['slug'] ?? '').toString(),
      schemaVersion: (json['schema_version'] is num) ? (json['schema_version'] as num).toInt() : 1,
      campaignKind: (json['campaign_kind'] ?? 'story').toString(),
      locale: (json['locale'] ?? 'ru').toString(),
      folioTitle: (json['folio_title'] ?? '').toString(),
      miniAppUrl: (json['mini_app_url'] ?? '').toString(),
      miniAppBotId: (json['mini_app_bot_id'] ?? '').toString(),
      audio: json['audio'] is Map
          ? CampaignAudioConfig.fromJson(Map<String, dynamic>.from(json['audio'] as Map))
          : null,
      slides: rawSlides is List
          ? rawSlides
              .whereType<Map>()
              .map((e) => CampaignSlide.fromJson(Map<String, dynamic>.from(e)))
              .toList()
          : const [],
      reward: json['reward'] is Map
          ? CampaignRewardInfo.fromJson(Map<String, dynamic>.from(json['reward'] as Map))
          : null,
      shareEnabled: json['share_enabled'] == true,
    );
  }
}
