import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/chat_effect_models.dart';
import 'account_manager.dart';
import 'chat_effects_service.dart';
import 'power_saving_provider.dart';
import 'websocket_service.dart';

/// App-wide provider managing server-driven seasonal & event chat animations:
/// - Syncs active effects via REST (`GET /api/chat-effects/active`) and WS (`chat_effects_updated`)
/// - Isolates cache, user toggle, and burst cooldown state per account
/// - Evaluates `chat_open` and `scheduled_moment` (`user_local` & `utc` + catchup + live timers)
///   without ever reading message text.
class ChatEffectsProvider extends ChangeNotifier {
  static ChatEffectsProvider? activeInstance;

  /// Hard cap on simultaneous ambient render layers to guarantee 60fps.
  static const int maxConcurrentAmbientLayers = 2;

  List<ChatEffectModel> _activeEffects = const [];
  Duration _serverClockOffset = Duration.zero;
  bool _userEnabled = true;

  String? _currentUserId;
  bool _isRefreshing = false;
  DateTime? _lastRefreshAt;

  /// Map of `"<slug>:r<revision>" -> lastFiredAtUtc` for the active user.
  final Map<String, DateTime> _firedTimestamps = <String, DateTime>{};

  /// Tracks currently mounted surfaces so live `scheduled_moment` timers know where to fire.
  final Map<String, ({String surface, String? chatType})> _mountedSurfaces =
      <String, ({String surface, String? chatType})>{};

  /// Active timers scheduled for upcoming `scheduled_moment` effects.
  final List<Timer> _momentTimers = <Timer>[];
  int _burstSeq = 0;

  final StreamController<ChatEffectBurstEvent> _burstController =
      StreamController<ChatEffectBurstEvent>.broadcast();

  StreamSubscription<WebSocketEvent>? _wsSub;

  ChatEffectsProvider() {
    activeInstance = this;
  }

  /// Active server-delivered effects eligible for this user.
  List<ChatEffectModel> get activeEffects => List.unmodifiable(_activeEffects);

  /// User's personal toggle in Appearance settings (default `true`).
  bool get userEnabled => _userEnabled;

  /// Stream of burst activations consumed by matching mounted [ChatEffectLayer]s.
  Stream<ChatEffectBurstEvent> get burstStream => _burstController.stream;

  /// Whether animations are permitted by both the user's toggle and power saving mode.
  /// Callers should also check `!MediaQuery.disableAnimationsOf(context)`.
  bool get isGloballyEnabled =>
      _userEnabled && PowerSavingProvider.instance.allowAnimations;

  String _cacheKey(String userId) => 'chat_effects_active_cache_v1_$userId';
  String _enabledKey(String userId) => 'chat_effects_user_enabled_v1_$userId';
  String _firedPrefix(String userId) => 'chat_effects_fired_v1_${userId}_';
  String _firedStateKey(String slug, int revision) => '$slug:r$revision';

  Future<void> init() async {
    _bindWebSocket();
    final uid = AccountManager().currentAccount?.userId;
    await switchUser(uid);
  }

  void _bindWebSocket() {
    _wsSub?.cancel();
    _wsSub = WebSocketService().eventStream.listen((event) {
      if (event.type == WebSocketEventType.chatEffectsUpdated) {
        unawaited(refreshActive(force: true));
      }
    });
  }

  /// Switches isolated state on login, account switch, or logout (`userId == null`).
  Future<void> switchUser(String? userId) async {
    final normalized = (userId ?? '').trim();
    if (normalized == _currentUserId && normalized.isNotEmpty) {
      return;
    }
    _cancelMomentTimers();
    _currentUserId = normalized.isEmpty ? null : normalized;
    _activeEffects = const [];
    _serverClockOffset = Duration.zero;
    _firedTimestamps.clear();
    _lastRefreshAt = null;
    _userEnabled = true;

    if (_currentUserId != null) {
      await _loadLocalState(_currentUserId!);
      _rescheduleMomentTimers();
      notifyListeners();
      unawaited(refreshActive(force: true));
    } else {
      notifyListeners();
    }
  }

  Future<void> _loadLocalState(String userId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _userEnabled = prefs.getBool(_enabledKey(userId)) ?? true;
      final cachedRaw = prefs.getString(_cacheKey(userId));
      if (cachedRaw != null && cachedRaw.isNotEmpty) {
        _activeEffects = ChatEffectModel.decodeList(cachedRaw);
      }
      final prefix = _firedPrefix(userId);
      for (final key in prefs.getKeys()) {
        if (key.startsWith(prefix)) {
          final ms = prefs.getInt(key);
          if (ms != null && ms > 0) {
            final suffix = key.substring(prefix.length);
            _firedTimestamps[suffix] = DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);
          }
        }
      }
    } catch (e) {
      debugPrint('[ChatEffectsProvider] _loadLocalState error: $e');
    }
  }

  Future<void> _saveLocalCache(String userId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_cacheKey(userId), ChatEffectModel.encodeList(_activeEffects));
    } catch (_) {}
  }

  Future<void> _persistFiredTimestamp(String userId, String stateKey, DateTime utcTime) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt('${_firedPrefix(userId)}$stateKey', utcTime.millisecondsSinceEpoch);
    } catch (_) {}
  }

  /// Toggles the user's "Seasonal effects in chats" preference in Appearance settings.
  Future<void> setUserEnabled(bool enabled) async {
    if (_userEnabled == enabled) return;
    _userEnabled = enabled;
    notifyListeners();
    final uid = _currentUserId ?? AccountManager().currentAccount?.userId;
    if (uid != null && uid.isNotEmpty) {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setBool(_enabledKey(uid), enabled);
      } catch (_) {}
    }
    if (enabled) {
      _rescheduleMomentTimers();
    } else {
      _cancelMomentTimers();
    }
  }

  /// Fetches fresh active effects from backend (throttled unless `force == true`).
  Future<void> refreshActive({bool force = false}) async {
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
      final result = await ChatEffectsService.fetchActiveEffects();
      if (result == null || _currentUserId != uid) return;
      _activeEffects = result.effects;
      _serverClockOffset = result.serverClockOffset;
      _lastRefreshAt = DateTime.now();
      unawaited(_saveLocalCache(uid));
      _rescheduleMomentTimers();
      notifyListeners();

      // Re-evaluate already-mounted surfaces (e.g. admin just activated a burst via WS)
      for (final entry in _mountedSurfaces.values.toList()) {
        evaluateSurfaceTriggers(entry.surface, chatType: entry.chatType);
      }
    } finally {
      _isRefreshing = false;
    }
  }

  /// Returns ambient effects that should actively render on `(surface, layer, chatType)`.
  List<ChatEffectModel> ambientEffectsFor({
    required String surface,
    required String layer,
    String? chatType,
    DateTime? nowUtcOverride,
  }) {
    if (!isGloballyEnabled || _activeEffects.isEmpty) return const [];
    final nowUtc = nowUtcOverride ?? DateTime.now().toUtc().add(_serverClockOffset);
    final matches = <ChatEffectModel>[];
    for (final effect in _activeEffects) {
      if (!effect.isAmbient || !effect.isKnownRenderer) continue;
      if (!effect.supportsSurface(surface)) continue;
      if (!effect.matchesLayer(layer, surface: surface)) continue;
      if (!effect.matchesChatType(chatType)) continue;
      if (!effect.isWithinSchedule(nowUtc)) continue;
      matches.add(effect);
      if (matches.length >= maxConcurrentAmbientLayers) break;
    }
    return matches;
  }

  /// Registers a mounted surface host so `scheduled_moment` timers can deliver live bursts,
  /// and immediately evaluates `chat_open` + catchup `scheduled_moment` triggers.
  void registerSurfaceHost(
    String hostId, {
    required String surface,
    String? chatType,
  }) {
    _mountedSurfaces[hostId] = (surface: surface, chatType: chatType);
    evaluateSurfaceTriggers(surface, chatType: chatType);
  }

  void unregisterSurfaceHost(String hostId) {
    _mountedSurfaces.remove(hostId);
  }

  /// Evaluates eligible `chat_open` and catchup `scheduled_moment` bursts for [surface].
  void evaluateSurfaceTriggers(
    String surface, {
    String? chatType,
    DateTime? nowLocalOverride,
  }) {
    if (!isGloballyEnabled || _activeEffects.isEmpty) return;
    final nowLocal = nowLocalOverride ?? DateTime.now();
    final nowUtc = nowLocal.toUtc().add(_serverClockOffset);

    for (final effect in _activeEffects) {
      if (!effect.isBurst || !effect.isKnownRenderer) continue;
      if (!effect.supportsSurface(surface)) continue;
      if (!effect.matchesChatType(chatType)) continue;
      if (!effect.isWithinSchedule(nowUtc)) continue;
      if (!_isFrequencyEligible(effect, nowLocal)) continue;

      final tr = effect.trigger;
      bool shouldFire = false;
      if (tr.type == 'chat_open') {
        shouldFire = true;
      } else if (tr.type == 'scheduled_moment') {
        final eval = tr.evaluateScheduledMoment(
          nowLocal,
          serverClockOffset: _serverClockOffset,
        );
        shouldFire = eval.shouldFireNow;
      }

      if (shouldFire) {
        _dispatchBurst(effect, surface: surface, chatType: chatType, nowUtc: nowUtc);
      }
    }
  }

  /// Checks whether [effect] is allowed to fire under its frequency / cooldown rule.
  @visibleForTesting
  bool isFrequencyEligibleForTest(ChatEffectModel effect, DateTime nowLocal) =>
      _isFrequencyEligible(effect, nowLocal);

  bool _isFrequencyEligible(ChatEffectModel effect, DateTime nowLocal) {
    final key = _firedStateKey(effect.slug, effect.revision);
    final lastUtc = _firedTimestamps[key];
    if (lastUtc == null) return true;

    final freq = effect.trigger.frequency;
    if (freq == 'once_ever') {
      return false;
    }
    if (freq == 'once_per_day') {
      final lastLocal = lastUtc.toLocal();
      return lastLocal.year != nowLocal.year ||
          lastLocal.month != nowLocal.month ||
          lastLocal.day != nowLocal.day;
    }
    if (freq == 'cooldown_minutes') {
      final cooldown = Duration(
        minutes: effect.trigger.cooldownMinutes > 0 ? effect.trigger.cooldownMinutes : 60,
      );
      return nowLocal.toUtc().difference(lastUtc) >= cooldown;
    }
    return false;
  }

  void _dispatchBurst(
    ChatEffectModel effect, {
    required String surface,
    String? chatType,
    required DateTime nowUtc,
  }) {
    final key = _firedStateKey(effect.slug, effect.revision);
    _firedTimestamps[key] = nowUtc;
    final uid = _currentUserId;
    if (uid != null && uid.isNotEmpty) {
      unawaited(_persistFiredTimestamp(uid, key, nowUtc));
    }

    _burstSeq++;
    final event = ChatEffectBurstEvent(
      runId: '${effect.slug}_r${effect.revision}_$_burstSeq',
      effect: effect,
      surface: surface,
      chatType: chatType,
      firedAt: nowUtc,
    );
    _burstController.add(event);
    unawaited(ChatEffectsService.playBurstFeedback(effect.config.feedback));
  }

  void _cancelMomentTimers() {
    for (final t in _momentTimers) {
      t.cancel();
    }
    _momentTimers.clear();
  }

  /// Schedules exact local timers for any upcoming `scheduled_moment` burst effects
  /// within the next 24 hours so an already-open chat fires right on time (e.g. 00:00).
  void _rescheduleMomentTimers() {
    _cancelMomentTimers();
    if (!_userEnabled || _activeEffects.isEmpty) return;

    final nowLocal = DateTime.now();
    for (final effect in _activeEffects) {
      if (!effect.isBurst || !effect.isKnownRenderer) continue;
      if (effect.trigger.type != 'scheduled_moment') continue;
      if (!_isFrequencyEligible(effect, nowLocal)) continue;

      final eval = effect.trigger.evaluateScheduledMoment(
        nowLocal,
        serverClockOffset: _serverClockOffset,
      );
      final target = eval.fireAtLocal;
      if (target == null) continue;

      final delay = target.difference(nowLocal);
      if (delay.isNegative || delay > const Duration(hours: 24)) continue;

      final timer = Timer(delay, () {
        if (!isGloballyEnabled) return;
        for (final host in _mountedSurfaces.values.toList()) {
          if (effect.supportsSurface(host.surface) &&
              effect.matchesChatType(host.chatType) &&
              _isFrequencyEligible(effect, DateTime.now())) {
            _dispatchBurst(
              effect,
              surface: host.surface,
              chatType: host.chatType,
              nowUtc: DateTime.now().toUtc().add(_serverClockOffset),
            );
            break;
          }
        }
      });
      _momentTimers.add(timer);
    }
  }

  /// Replaces active effects directly in unit/widget tests without network I/O.
  @visibleForTesting
  void debugSetEffects(
    List<ChatEffectModel> effects, {
    Duration serverClockOffset = Duration.zero,
    bool userEnabled = true,
  }) {
    _activeEffects = List<ChatEffectModel>.from(effects);
    _serverClockOffset = serverClockOffset;
    _userEnabled = userEnabled;
    _rescheduleMomentTimers();
    notifyListeners();
  }

  @visibleForTesting
  void debugResetFiredState() {
    _firedTimestamps.clear();
  }

  @override
  void dispose() {
    _cancelMomentTimers();
    _wsSub?.cancel();
    _burstController.close();
    if (identical(activeInstance, this)) {
      activeInstance = null;
    }
    super.dispose();
  }
}
