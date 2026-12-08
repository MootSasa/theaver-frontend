import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../config/app_config.dart';
import '../l10n/app_localizations.dart';
import '../models/campaign_models.dart';
import 'account_manager.dart';
import 'auth_service.dart';

/// HTTP client for Theaver's Server-Driven Campaigns API.
class CampaignService {
  static Future<Map<String, String>?> _authHeaders({String? localeOverride}) async {
    final token = await AuthService.getToken();
    if (token == null || token.isEmpty) return null;

    final deviceInfo = await AccountManager().getCurrentDeviceInfo();
    final locale = (localeOverride != null && localeOverride.trim().isNotEmpty)
        ? localeOverride.trim()
        : (AppLocalizations.current?.locale.languageCode ?? 'ru');

    return {
      'Content-Type': 'application/json',
      'Authorization': 'Bearer $token',
      'X-Device-Type': deviceInfo.deviceType.name,
      'X-OS-Name': deviceInfo.os,
      'X-App-Version': AppConfig.currentVersion,
      'X-App-Locale': locale.isNotEmpty ? locale : 'ru',
    };
  }

  /// Resolves a relative backend media URL (e.g. `/api/stickers/media/campaigns/...`) to an absolute URL.
  static String resolveAssetUrl(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return trimmed;
    }
    final base = AppConfig.baseUrl.replaceAll(RegExp(r'/+$'), '');
    if (trimmed.startsWith('/')) {
      return '$base$trimmed';
    }
    return '$base/$trimmed';
  }

  static Future<List<CampaignSummary>> fetchActiveCampaigns({
    String? localeOverride,
  }) async {
    try {
      final headers = await _authHeaders(localeOverride: localeOverride);
      if (headers == null) return const [];
      final resp = await http
          .get(
            Uri.parse('${AppConfig.baseUrl}/api/campaigns/active'),
            headers: headers,
          )
          .timeout(const Duration(seconds: 12));
      if (resp.statusCode != 200) return const [];
      final decoded = jsonDecode(resp.body);
      if (decoded is Map && decoded['success'] == true && decoded['campaigns'] is List) {
        return (decoded['campaigns'] as List)
            .whereType<Map>()
            .map((e) => CampaignSummary.fromJson(Map<String, dynamic>.from(e)))
            .toList();
      }
    } catch (e) {
      debugPrint('[CampaignService] fetchActiveCampaigns error: $e');
    }
    return const [];
  }

  static Future<List<CampaignSummary>> fetchCampaignsHub({
    String? localeOverride,
  }) async {
    try {
      final headers = await _authHeaders(localeOverride: localeOverride);
      if (headers == null) return const [];
      final resp = await http
          .get(
            Uri.parse('${AppConfig.baseUrl}/api/campaigns/hub'),
            headers: headers,
          )
          .timeout(const Duration(seconds: 12));
      if (resp.statusCode != 200) return const [];
      final decoded = jsonDecode(resp.body);
      if (decoded is Map && decoded['success'] == true && decoded['campaigns'] is List) {
        return (decoded['campaigns'] as List)
            .whereType<Map>()
            .map((e) => CampaignSummary.fromJson(Map<String, dynamic>.from(e)))
            .toList();
      }
    } catch (e) {
      debugPrint('[CampaignService] fetchCampaignsHub error: $e');
    }
    return const [];
  }

  static Future<CampaignRenderBundle?> fetchRenderBundle(
    String slug, {
    String? localeOverride,
  }) async {
    final cleanSlug = slug.trim().toLowerCase();
    if (cleanSlug.isEmpty) return null;
    try {
      final headers = await _authHeaders(localeOverride: localeOverride);
      if (headers == null) return null;
      final tzOffset = DateTime.now().timeZoneOffset.inMinutes;
      final uri = Uri.parse(
        '${AppConfig.baseUrl}/api/campaigns/${Uri.encodeComponent(cleanSlug)}/render?tz_offset=$tzOffset',
      );
      final resp = await http.get(uri, headers: headers).timeout(const Duration(seconds: 20));
      if (resp.statusCode != 200) return null;
      final decoded = jsonDecode(resp.body);
      if (decoded is Map && decoded['success'] == true && decoded['campaign'] is Map) {
        return CampaignRenderBundle.fromJson(
          Map<String, dynamic>.from(decoded['campaign'] as Map),
        );
      }
    } catch (e) {
      debugPrint('[CampaignService] fetchRenderBundle($cleanSlug) error: $e');
    }
    return null;
  }

  static Future<bool> recordEvent(
    String slug,
    String event, {
    int slideIndex = 0,
  }) async {
    final cleanSlug = slug.trim().toLowerCase();
    if (cleanSlug.isEmpty) return false;
    try {
      final headers = await _authHeaders();
      if (headers == null) return false;
      final resp = await http
          .post(
            Uri.parse('${AppConfig.baseUrl}/api/campaigns/${Uri.encodeComponent(cleanSlug)}/event'),
            headers: headers,
            body: jsonEncode({
              'event': event,
              'slide_index': slideIndex,
            }),
          )
          .timeout(const Duration(seconds: 10));
      return resp.statusCode == 200;
    } catch (e) {
      debugPrint('[CampaignService] recordEvent($cleanSlug, $event) error: $e');
      return false;
    }
  }

  static Future<Map<String, dynamic>?> claimReward(
    String slug, {
    bool equip = false,
  }) async {
    final cleanSlug = slug.trim().toLowerCase();
    if (cleanSlug.isEmpty) return null;
    try {
      final headers = await _authHeaders();
      if (headers == null) return null;
      final resp = await http
          .post(
            Uri.parse('${AppConfig.baseUrl}/api/campaigns/${Uri.encodeComponent(cleanSlug)}/claim-reward'),
            headers: headers,
            body: jsonEncode({'equip': equip}),
          )
          .timeout(const Duration(seconds: 12));
      if (resp.statusCode != 200) return null;
      final decoded = jsonDecode(resp.body);
      if (decoded is Map && decoded['success'] == true) {
        return Map<String, dynamic>.from(decoded);
      }
    } catch (e) {
      debugPrint('[CampaignService] claimReward($cleanSlug) error: $e');
    }
    return null;
  }
}
