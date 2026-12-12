import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../config/app_config.dart';
import 'auth_service.dart';

class RuntimeFeatureFlags {
  final bool registrationEnabled;
  final bool callsEnabled;
  final bool communitiesEnabled;
  final bool botsEnabled;
  final bool campaignsEnabled;
  final bool chatEffectsEnabled;
  final bool stickerUploadsEnabled;

  const RuntimeFeatureFlags({
    this.registrationEnabled = true,
    this.callsEnabled = true,
    this.communitiesEnabled = true,
    this.botsEnabled = true,
    this.campaignsEnabled = true,
    this.chatEffectsEnabled = true,
    this.stickerUploadsEnabled = true,
  });

  factory RuntimeFeatureFlags.fromJson(Map<String, dynamic>? json) {
    if (json == null) return const RuntimeFeatureFlags();
    return RuntimeFeatureFlags(
      registrationEnabled: json['registration_enabled'] != false,
      callsEnabled: json['calls_enabled'] != false,
      communitiesEnabled: json['communities_enabled'] != false,
      botsEnabled: json['bots_enabled'] != false,
      campaignsEnabled: json['campaigns_enabled'] != false,
      chatEffectsEnabled: json['chat_effects_enabled'] != false,
      stickerUploadsEnabled: json['sticker_uploads_enabled'] != false,
    );
  }
}

class RuntimeLimits {
  final int maxUploadMb;
  final int maxAvatarMb;
  final int maxMessageLength;

  const RuntimeLimits({
    this.maxUploadMb = 100,
    this.maxAvatarMb = 10,
    this.maxMessageLength = 4096,
  });

  factory RuntimeLimits.fromJson(Map<String, dynamic>? json) {
    if (json == null) return const RuntimeLimits();
    return RuntimeLimits(
      maxUploadMb: (json['max_upload_mb'] as num?)?.toInt() ?? 100,
      maxAvatarMb: (json['max_avatar_mb'] as num?)?.toInt() ?? 10,
      maxMessageLength: (json['max_message_length'] as num?)?.toInt() ?? 4096,
    );
  }
}

/// Fetches server runtime configuration (`GET /api/config/public`), including
/// Maintenance Mode state, feature flags, and upload/message limits.
class RuntimeConfigProvider extends ChangeNotifier {
  RuntimeConfigProvider._();
  static final RuntimeConfigProvider instance = RuntimeConfigProvider._();

  bool _maintenanceEnabled = false;
  bool _maintenanceBypass = false;
  String _messageRu = '';
  String _messageEn = '';
  String _estimatedEndAt = '';
  RuntimeFeatureFlags _features = const RuntimeFeatureFlags();
  RuntimeLimits _limits = const RuntimeLimits();
  bool _loading = false;
  Timer? _timer;

  bool get maintenanceEnabled => _maintenanceEnabled;
  bool get maintenanceBypass => _maintenanceBypass;
  bool get isMaintenanceBlocking => _maintenanceEnabled && !_maintenanceBypass;
  bool get isMaintenanceTesterBypass => _maintenanceEnabled && _maintenanceBypass;
  String get estimatedEndAt => _estimatedEndAt;
  RuntimeFeatureFlags get features => _features;
  RuntimeLimits get limits => _limits;
  bool get isLoading => _loading;

  String maintenanceMessage(String languageCode) {
    if (languageCode.toLowerCase().startsWith('ru')) {
      return _messageRu.isNotEmpty
          ? _messageRu
          : (_messageEn.isNotEmpty
              ? _messageEn
              : 'Идут плановые технические работы. Мы скоро вернёмся!');
    }
    return _messageEn.isNotEmpty
        ? _messageEn
        : (_messageRu.isNotEmpty
            ? _messageRu
            : "Scheduled maintenance is underway. We'll be back shortly!");
  }

  Future<void> init() async {
    await refresh();
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(minutes: 5), (_) {
      unawaited(refresh());
    });
  }

  Future<void> refresh() async {
    if (_loading) return;
    _loading = true;
    try {
      final headers = <String, String>{};
      final token = await AuthService.getToken();
      if (token != null && token.isNotEmpty) {
        headers['Authorization'] = 'Bearer $token';
      }
      final resp = await http
          .get(
            Uri.parse('${AppConfig.baseUrl}/api/config/public'),
            headers: headers,
          )
          .timeout(const Duration(seconds: 6));
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body) as Map<String, dynamic>;
        final m = data['maintenance'] as Map<String, dynamic>?;
        if (m != null) {
          _maintenanceEnabled = m['enabled'] == true;
          _messageRu = (m['message_ru'] ?? '').toString();
          _messageEn = (m['message_en'] ?? '').toString();
          _estimatedEndAt = (m['estimated_end_at'] ?? '').toString();
        }
        _maintenanceBypass = data['maintenance_bypass'] == true;
        _features = RuntimeFeatureFlags.fromJson(
          data['features'] as Map<String, dynamic>?,
        );
        _limits = RuntimeLimits.fromJson(
          data['limits'] as Map<String, dynamic>?,
        );
        notifyListeners();
      }
    } catch (e) {
      debugPrint('[RuntimeConfig] refresh skipped: $e');
    } finally {
      _loading = false;
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}
