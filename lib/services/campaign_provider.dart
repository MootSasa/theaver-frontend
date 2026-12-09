import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/campaign_models.dart';
import 'account_manager.dart';
import 'campaign_service.dart';
import 'peer_customization_cache.dart';
import 'profile_theme_provider.dart';
import 'websocket_service.dart';

/// App-wide provider managing active Server-Driven Campaigns, banner dismissal state,
/// real-time WebSocket refreshes, and multi-account isolation.
class CampaignProvider extends ChangeNotifier {
  static CampaignProvider? activeInstance;

  List<CampaignSummary> _activeCampaigns = const [];
  List<CampaignSummary> _hubCampaigns = const [];
  final Set<String> _locallyDismissedSlugs = <String>{};
  final Set<String> _bannerSeenSentSlugs = <String>{};
  final Set<String> _autoOpenedSlugsThisSession = <String>{};

  String? _currentUserId;
  bool _isRefreshing = false;
  bool _isLoadingHub = false;
  DateTime? _lastRefreshAt;
  StreamSubscription<WebSocketEvent>? _wsSub;

  CampaignProvider() {
    activeInstance = this;
  }

  List<CampaignSummary> get activeCampaigns => List.unmodifiable(_activeCampaigns);
  List<CampaignSummary> get hubCampaigns => List.unmodifiable(_hubCampaigns);
  bool get isLoadingHub => _isLoadingHub;

  /// Highest-priority campaign eligible to show as a quiet banner above the chat list.
  CampaignSummary? get topBannerCampaign {
    for (final c in _activeCampaigns) {
      if (c.showBanner &&
          c.banner != null &&
          c.banner!.title.isNotEmpty &&
          !c.isDismissed &&
          !_locallyDismissedSlugs.contains(c.slug)) {
        return c;
      }
    }
    return null;
  }

  /// Whether there is an active, not-yet-opened campaign (used for a quiet dot in Settings).
  bool get hasUnopenedCampaign =>
      _activeCampaigns.any((c) => !c.isOpened && !c.isCompleted);

  /// Next campaign configured with `auto_open_once` or `modal_once` not yet shown this session.
  CampaignSummary? consumePendingAutoOpen() {
    for (final c in _activeCampaigns) {
      if (c.shouldAutoOpen &&
          !c.isOpened &&
          !c.isDismissed &&
          !_locallyDismissedSlugs.contains(c.slug) &&
          !_autoOpenedSlugsThisSession.contains(c.slug)) {
        _autoOpenedSlugsThisSession.add(c.slug);
        return c;
      }
    }
    return null;
  }

  String _cacheKey(String userId) => 'campaigns_active_cache_v1_$userId';
  String _dismissedKey(String userId) => 'campaigns_dismissed_v1_$userId';

  Future<void> init() async {
    _bindWebSocket();
    final uid = AccountManager().currentAccount?.userId;
    await switchUser(uid);
  }

  void _bindWebSocket() {
    _wsSub?.cancel();
    _wsSub = WebSocketService().eventStream.listen((event) {
      if (event.type == WebSocketEventType.campaignUpdated) {
        unawaited(refreshActive(force: true));
      }
    });
  }

  /// Switches isolated state when switching accounts or logging out.
  Future<void> switchUser(String? userId) async {
    final normalized = (userId ?? '').trim();
    if (normalized == _currentUserId && normalized.isNotEmpty) {
      return;
    }
    _currentUserId = normalized.isEmpty ? null : normalized;
    _activeCampaigns = const [];
    _hubCampaigns = const [];
    _locallyDismissedSlugs.clear();
    _bannerSeenSentSlugs.clear();
    _autoOpenedSlugsThisSession.clear();
    _lastRefreshAt = null;

    if (_currentUserId != null) {
      await _loadLocalCache(_currentUserId!);
      notifyListeners();
      unawaited(refreshActive(force: true));
    } else {
      notifyListeners();
    }
  }

  Future<void> _loadLocalCache(String userId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final dismissed = prefs.getStringList(_dismissedKey(userId)) ?? const <String>[];
      _locallyDismissedSlugs
        ..clear()
        ..addAll(dismissed);
      final cachedRaw = prefs.getString(_cacheKey(userId));
      if (cachedRaw != null && cachedRaw.isNotEmpty) {
        _activeCampaigns = CampaignSummary.decodeList(cachedRaw);
      }
    } catch (e) {
      debugPrint('[CampaignProvider] _loadLocalCache error: $e');
    }
  }

  Future<void> _saveLocalCache(String userId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_cacheKey(userId), CampaignSummary.encodeList(_activeCampaigns));
      await prefs.setStringList(_dismissedKey(userId), _locallyDismissedSlugs.toList());
    } catch (_) {}
  }

  /// Fetches active targeted campaigns from the server (throttled unless `force` is true).
  Future<void> refreshActive({bool force = false, String? localeOverride}) async {
    final uid = AccountManager().currentAccount?.userId;
    if (uid == null || uid.isEmpty) return;
    if (uid != _currentUserId) {
      await switchUser(uid);
      return;
    }
    if (_isRefreshing) return;
    if (!force &&
        _lastRefreshAt != null &&
        DateTime.now().difference(_lastRefreshAt!) < const Duration(seconds: 30)) {
      return;
    }
    _isRefreshing = true;
    try {
      final fetched = await CampaignService.fetchActiveCampaigns(
        localeOverride: localeOverride,
      );
      if (_currentUserId != uid) return;
      _activeCampaigns = fetched;
      _lastRefreshAt = DateTime.now();
      // Prune stale local dismissals for campaigns no longer active
      final activeSlugs = fetched.map((c) => c.slug).toSet();
      _locallyDismissedSlugs.removeWhere((s) => !activeSlugs.contains(s));
      unawaited(_saveLocalCache(uid));
      notifyListeners();
    } finally {
      _isRefreshing = false;
    }
  }

  /// Loads active + archived campaigns for the Settings -> Events & Recaps hub.
  Future<void> loadHub({String? localeOverride}) async {
    final uid = AccountManager().currentAccount?.userId;
    if (uid == null || uid.isEmpty) return;
    _isLoadingHub = true;
    notifyListeners();
    try {
      final fetched = await CampaignService.fetchCampaignsHub(
        localeOverride: localeOverride,
      );
      if (_currentUserId == uid) {
        _hubCampaigns = fetched;
      }
    } finally {
      _isLoadingHub = false;
      notifyListeners();
    }
  }

  void markBannerSeen(String slug) {
    if (slug.isEmpty || _bannerSeenSentSlugs.contains(slug)) return;
    _bannerSeenSentSlugs.add(slug);
    unawaited(CampaignService.recordEvent(slug, 'banner_seen'));
  }

  Future<void> dismissBanner(String slug) async {
    if (slug.isEmpty) return;
    _locallyDismissedSlugs.add(slug);
    _activeCampaigns = _activeCampaigns
        .map((c) => c.slug == slug ? c.copyWith(showBanner: false, isDismissed: true) : c)
        .toList();
    if (_currentUserId != null) {
      unawaited(_saveLocalCache(_currentUserId!));
    }
    notifyListeners();
    unawaited(CampaignService.recordEvent(slug, 'banner_dismissed'));
  }

  void markOpened(String slug) {
    if (slug.isEmpty) return;
    _activeCampaigns = _activeCampaigns
        .map((c) => c.slug == slug ? c.copyWith(isOpened: true, shouldAutoOpen: false) : c)
        .toList();
    _hubCampaigns = _hubCampaigns
        .map((c) => c.slug == slug ? c.copyWith(isOpened: true) : c)
        .toList();
    notifyListeners();
    unawaited(CampaignService.recordEvent(slug, 'opened'));
  }

  void markSlideViewed(String slug, int index) {
    if (slug.isEmpty) return;
    unawaited(CampaignService.recordEvent(slug, 'slide_viewed', slideIndex: index));
  }

  void markCompleted(String slug, int lastIndex) {
    if (slug.isEmpty) return;
    _activeCampaigns = _activeCampaigns
        .map((c) => c.slug == slug ? c.copyWith(isCompleted: true, isOpened: true) : c)
        .toList();
    _hubCampaigns = _hubCampaigns
        .map((c) => c.slug == slug ? c.copyWith(isCompleted: true, isOpened: true) : c)
        .toList();
    notifyListeners();
    unawaited(CampaignService.recordEvent(slug, 'completed', slideIndex: lastIndex));
  }

  void markShared(String slug) {
    if (slug.isEmpty) return;
    unawaited(CampaignService.recordEvent(slug, 'shared'));
  }

  Future<bool> claimReward(
    String slug, {
    bool equip = false,
    ProfileThemeProvider? profileThemeProvider,
  }) async {
    final res = await CampaignService.claimReward(slug, equip: equip);
    if (res == null || res['success'] != true) return false;
    _activeCampaigns = _activeCampaigns
        .map((c) => c.slug == slug ? c.copyWith(rewardClaimed: true) : c)
        .toList();
    _hubCampaigns = _hubCampaigns
        .map((c) => c.slug == slug ? c.copyWith(rewardClaimed: true) : c)
        .toList();
    notifyListeners();

    // Refresh customization catalogs & active profile appearance so the new reward shows up immediately
    unawaited(PeerCustomizationCache.instance.refreshCatalogs(force: true));
    if (profileThemeProvider != null) {
      if (res['appearance'] is Map) {
        unawaited(
          profileThemeProvider.applyAppearanceUpdateMap(
            Map<String, dynamic>.from(res['appearance'] as Map),
          ),
        );
      } else {
        unawaited(profileThemeProvider.refresh());
      }
    }
    return true;
  }

  @override
  void dispose() {
    _wsSub?.cancel();
    if (activeInstance == this) {
      activeInstance = null;
    }
    super.dispose();
  }
}
