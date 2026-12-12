import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/account_manager.dart';

/// AppConfig provides centralized 4-tier dynamic configuration for the application:
/// 1. SharedPreferences runtime override (custom_server_url / custom_api_url)
/// 2. Web Uri.base auto-discovery when running on Flutter Web (kIsWeb)
/// 3. Compile-time --dart-define / String.fromEnvironment constants
/// 4. Built-in default fallback URLs
///
/// Usage:
/// ```dart
/// import 'package:theaver/config/app_config.dart';
///
/// final url = '${AppConfig.baseUrl}/api/endpoint';
/// ```
class AppConfig {
  AppConfig._();

  // ============================================
  // SharedPreferences Keys
  // ============================================
  static const String prefCustomApiUrlKey = 'custom_api_url';
  static const String prefCustomServerUrlKey = 'custom_server_url';
  static const String prefCustomWsUrlKey = 'custom_ws_url';
  static const String prefCustomStorageUrlKey = 'custom_storage_url';
  static const String prefCustomWebUrlKey = 'custom_web_url';

  // ============================================
  // Tier 3: Compile-Time Environment Constants
  // ============================================
  static const String envApiUrl = String.fromEnvironment('API_BASE_URL');
  static const String envWsUrl = String.fromEnvironment('WS_BASE_URL');
  static const String envStorageUrl = String.fromEnvironment('STORAGE_BASE_URL');
  static const String envWebUrl = String.fromEnvironment('WEB_BASE_URL');
  static const bool envIsProduction = bool.fromEnvironment('IS_PRODUCTION', defaultValue: true);

  // ============================================
  // Tier 4: Built-in Defaults
  // ============================================
  static const String defaultProdApiBaseUrl = 'https://api.theaver.app';
  static const String defaultProdStorageBaseUrl = 'https://storage.theaver.app';
  static const String defaultProdWsBaseUrl = 'wss://api.theaver.app/api/ws';
  static const String defaultProdWebBaseUrl = 'https://theaver.app';

  static const String defaultDevApiBaseUrl = 'http://localhost:8080';
  static const String defaultDevStorageBaseUrl = 'http://localhost:8333';
  static const String defaultDevWsBaseUrl = 'ws://localhost:8080/api/ws';
  static const String defaultDevWebBaseUrl = 'http://localhost:3000';

  // Backwards compatibility constants
  static const bool isProduction = envIsProduction;
  static const String devApiBaseUrl = defaultDevApiBaseUrl;
  static const String prodApiBaseUrl = defaultProdApiBaseUrl;
  static const String devStorageBaseUrl = defaultDevStorageBaseUrl;
  static const String prodStorageBaseUrl = defaultProdStorageBaseUrl;

  // ============================================
  // Runtime State (Tier 1 & Tier 2)
  // ============================================
  static String? _customApiUrl;
  static String? _customWsUrl;
  static String? _customStorageUrl;
  static String? _customWebUrl;

  static String? _webDiscoveredApiUrl;
  static String? _webDiscoveredWsUrl;
  static String? _webDiscoveredStorageUrl;
  static String? _webDiscoveredWebUrl;

  static bool _initialized = false;

  /// Whether AppConfig.init() has been executed.
  static bool get isInitialized => _initialized;

  /// Initializes AppConfig by loading SharedPreferences overrides and
  /// auto-discovering Web host configuration if running on Flutter Web.
  static Future<void> init() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _customApiUrl = _cleanUrl(prefs.getString(prefCustomApiUrlKey) ?? prefs.getString(prefCustomServerUrlKey));
      _customWsUrl = _cleanUrl(prefs.getString(prefCustomWsUrlKey));
      _customStorageUrl = _cleanUrl(prefs.getString(prefCustomStorageUrlKey));
      _customWebUrl = _cleanUrl(prefs.getString(prefCustomWebUrlKey));

      if (kIsWeb) {
        _discoverWebUrls();
      }

      // Automatically load dynamic package info from platform (pubspec.yaml)
      try {
        final info = await PackageInfo.fromPlatform();
        if (hasEnvAppVersion && appVersion.isNotEmpty) {
          _currentVersion = appVersion;
        } else if (info.version.isNotEmpty) {
          _currentVersion = info.version;
        }
        if (hasEnvBuildNumber && appBuildNumber > 0) {
          _currentBuildNumber = appBuildNumber;
        } else {
          final b = int.tryParse(info.buildNumber);
          if (b != null && b > 0) {
            _currentBuildNumber =
                (!kIsWeb && defaultTargetPlatform == TargetPlatform.android)
                    ? normalizeAndroidBuildNumber(b, version: info.version)
                    : b;
          }
        }
      } catch (_) {}

      if (kIsWeb) {
        final savedChannel = prefs.getString('update_channel');
        await syncWebVersionFromServer(channel: webDomainChannel ?? savedChannel);
      }

      _initialized = true;
      debugPrint('[AppConfig] Initialized - API: $baseUrl, WS: $wsUrl, Storage: $storageUrl, Web: $webBaseUrl, Version: $_currentVersion (#$_currentBuildNumber)');
    } catch (e) {
      debugPrint('[AppConfig] Initialization error: $e');
    }
  }

  /// Sets or clears a custom server/API override at runtime and saves to SharedPreferences.
  static Future<void> setCustomServerUrl(String? customUrl) async {
    final cleaned = _cleanUrl(customUrl);
    _customApiUrl = cleaned;
    _customWsUrl = cleaned != null ? deriveWsUrl(cleaned) : null;
    _customStorageUrl = cleaned != null ? deriveStorageUrl(cleaned) : null;

    final prefs = await SharedPreferences.getInstance();
    if (cleaned != null && cleaned.isNotEmpty) {
      await prefs.setString(prefCustomApiUrlKey, cleaned);
      await prefs.setString(prefCustomServerUrlKey, cleaned);
      await prefs.setString(prefCustomWsUrlKey, _customWsUrl!);
      await prefs.setString(prefCustomStorageUrlKey, _customStorageUrl!);
    } else {
      await prefs.remove(prefCustomApiUrlKey);
      await prefs.remove(prefCustomServerUrlKey);
      await prefs.remove(prefCustomWsUrlKey);
      await prefs.remove(prefCustomStorageUrlKey);
      await prefs.remove(prefCustomWebUrlKey);
      _customWsUrl = null;
      _customStorageUrl = null;
      _customWebUrl = null;
    }
  }

  /// Resets all custom server overrides back to defaults.
  static Future<void> resetToDefaults() async {
    await setCustomServerUrl(null);
  }

  // ============================================
  // URL Getters (4-Tier Precedence)
  // ============================================

  /// Active API Base URL (e.g. `https://api.theaver.app` or `http://192.168.1.50:8080`)
  static String get baseUrl {
    if (_customApiUrl != null && _customApiUrl!.isNotEmpty) {
      return _customApiUrl!;
    }
    if (kIsWeb) {
      if (_webDiscoveredApiUrl == null) {
        _discoverWebUrls();
      }
      if (_webDiscoveredApiUrl != null && _webDiscoveredApiUrl!.isNotEmpty) {
        return _webDiscoveredApiUrl!;
      }
    }
    if (envApiUrl.isNotEmpty) {
      return _cleanUrl(envApiUrl)!;
    }
    return isProduction ? defaultProdApiBaseUrl : defaultDevApiBaseUrl;
  }

  /// Active WebSocket URL (e.g. `wss://api.theaver.app/api/ws` or `ws://192.168.1.50:8080/api/ws`)
  static String get wsUrl {
    if (_customWsUrl != null && _customWsUrl!.isNotEmpty) {
      return _customWsUrl!;
    }
    if (_customApiUrl != null && _customApiUrl!.isNotEmpty) {
      return deriveWsUrl(_customApiUrl!);
    }
    if (kIsWeb) {
      if (_webDiscoveredWsUrl == null) {
        _discoverWebUrls();
      }
      if (_webDiscoveredWsUrl != null && _webDiscoveredWsUrl!.isNotEmpty) {
        return _webDiscoveredWsUrl!;
      }
    }
    if (envWsUrl.isNotEmpty) {
      return _cleanUrl(envWsUrl)!;
    }
    if (envApiUrl.isNotEmpty) {
      return deriveWsUrl(envApiUrl);
    }
    return isProduction ? defaultProdWsBaseUrl : defaultDevWsBaseUrl;
  }

  /// Active Storage Base URL (e.g. `https://storage.theaver.app` or `http://192.168.1.50:8333`)
  static String get storageUrl {
    if (_customStorageUrl != null && _customStorageUrl!.isNotEmpty) {
      return _customStorageUrl!;
    }
    if (_customApiUrl != null && _customApiUrl!.isNotEmpty) {
      return deriveStorageUrl(_customApiUrl!);
    }
    if (kIsWeb) {
      if (_webDiscoveredStorageUrl == null) {
        _discoverWebUrls();
      }
      if (_webDiscoveredStorageUrl != null && _webDiscoveredStorageUrl!.isNotEmpty) {
        return _webDiscoveredStorageUrl!;
      }
    }
    if (envStorageUrl.isNotEmpty) {
      return _cleanUrl(envStorageUrl)!;
    }
    if (envApiUrl.isNotEmpty) {
      return deriveStorageUrl(envApiUrl);
    }
    return isProduction ? defaultProdStorageBaseUrl : defaultDevStorageBaseUrl;
  }

  /// Active Web Base URL (e.g. `https://theaver.app` or `http://192.168.1.50:3000`)
  static String get webBaseUrl {
    if (_customWebUrl != null && _customWebUrl!.isNotEmpty) {
      return _customWebUrl!;
    }
    if (kIsWeb) {
      if (_webDiscoveredWebUrl == null) {
        _discoverWebUrls();
      }
      if (_webDiscoveredWebUrl != null && _webDiscoveredWebUrl!.isNotEmpty) {
        return _webDiscoveredWebUrl!;
      }
    }
    if (envWebUrl.isNotEmpty) {
      return _cleanUrl(envWebUrl)!;
    }
    return isProduction ? defaultProdWebBaseUrl : defaultDevWebBaseUrl;
  }

  // ============================================
  // Helper Methods
  // ============================================

  /// Derives the WebSocket URL from an API base URL.
  /// Converts `http://` -> `ws://.../api/ws`, `https://` -> `wss://.../api/ws`.
  static String deriveWsUrl(String apiBaseUrl) {
    final trimmed = apiBaseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    if (trimmed.isEmpty) return defaultDevWsBaseUrl;

    String wsScheme;
    String hostAndPath;

    if (trimmed.startsWith('https://')) {
      wsScheme = 'wss://';
      hostAndPath = trimmed.substring('https://'.length);
    } else if (trimmed.startsWith('http://')) {
      wsScheme = 'ws://';
      hostAndPath = trimmed.substring('http://'.length);
    } else if (trimmed.startsWith('wss://') || trimmed.startsWith('ws://')) {
      return trimmed.endsWith('/api/ws') ? trimmed : '$trimmed/api/ws';
    } else {
      wsScheme = 'ws://';
      hostAndPath = trimmed;
    }

    if (hostAndPath.endsWith('/api/ws')) {
      return '$wsScheme$hostAndPath';
    }
    if (hostAndPath.endsWith('/api')) {
      return '$wsScheme$hostAndPath/ws';
    }
    return '$wsScheme$hostAndPath/api/ws';
  }

  /// Derives the Storage URL (SeaweedFS S3) from an API base URL.
  static String deriveStorageUrl(String apiBaseUrl) {
    final trimmed = apiBaseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    if (trimmed.isEmpty) return defaultDevStorageBaseUrl;

    try {
      final uri = Uri.parse(trimmed.contains('://') ? trimmed : 'http://$trimmed');
      
      // Check for production domain pattern: api.theaver.app / theaver.app -> storage.theaver.app
      if (uri.host == 'api.theaver.app' ||
          uri.host == 'theaver.app' ||
          uri.host == 'app.theaver.app' ||
          uri.host == 'beta.theaver.app' ||
          uri.host == 'alpha.theaver.app') {
        return '${uri.scheme}://storage.theaver.app';
      }
      if (uri.host.startsWith('api.')) {
        final domain = uri.host.substring(4);
        return '${uri.scheme}://storage.$domain';
      }

      // Check if port 8080 -> standard SeaweedFS S3 port 8333
      if (uri.hasPort && uri.port == 8080) {
        return '${uri.scheme}://${uri.host}:8333';
      }

      // For standard localhost / LAN IPs without port or with standard ports
      if (uri.host == 'localhost' || uri.host == '127.0.0.1' || RegExp(r'^\d+\.\d+\.\d+\.\d+$').hasMatch(uri.host)) {
        return '${uri.scheme}://${uri.host}:8333';
      }

      return '${uri.scheme}://${uri.host}${uri.hasPort ? ':${uri.port}' : ''}';
    } catch (_) {
      return trimmed;
    }
  }

  /// Generates a full public handle URL (`https://theaver.app/@username`).
  static String getHandleUrl(String username) {
    final clean = username.trim().replaceFirst(RegExp(r'^@+'), '');
    return '$webBaseUrl/@$clean';
  }

  /// Generates a full public post/message permalink (`https://theaver.app/@username/msgId`).
  static String getMessageUrl(String username, String messageId) {
    final clean = username.trim().replaceFirst(RegExp(r'^@+'), '');
    return '$webBaseUrl/@$clean/${messageId.trim()}';
  }

  /// Generates a full private invite URL (`https://theaver.app/+code`).
  static String getPrivateInviteUrl(String inviteCode) {
    final clean = inviteCode.trim().replaceFirst(RegExp(r'^\++'), '');
    return '$webBaseUrl/+$clean';
  }

  /// Generates a full theme link (`https://theaver.app/addtheme/code`).
  static String getThemeUrl(String code) {
    return '$webBaseUrl/addtheme/${code.trim()}';
  }

  /// Generates a full sticker pack link (`https://theaver.app/addstickers/slug`).
  static String getStickerPackUrl(String slug) {
    return '$webBaseUrl/addstickers/${slug.trim()}';
  }

  /// Generates a full emoji pack link (`https://theaver.app/addemoji/slug`).
  static String getEmojiPackUrl(String slug) {
    return '$webBaseUrl/addemoji/${slug.trim()}';
  }

  /// Generates a full Walt invoice link (`https://theaver.app/invoice/slug`).
  static String getInvoiceUrl(String slug) {
    return '$webBaseUrl/invoice/${slug.trim()}';
  }

  /// Generates a full Ads campaign link (`https://theaver.app/campaign/slug`).
  static String getCampaignUrl(String slug) {
    return '$webBaseUrl/campaign/${slug.trim()}';
  }

  /// Returns `true` when [url] refers to a local device file path rather than
  /// an HTTP URL, data/blob URI, or relative server/storage object path.
  static bool isLocalFilePath(String? url) {
    if (url == null) return false;
    final trimmed = url.trim();
    if (trimmed.isEmpty) return false;
    if (trimmed.startsWith('http://') ||
        trimmed.startsWith('https://') ||
        trimmed.startsWith('data:') ||
        trimmed.startsWith('blob:') ||
        trimmed.startsWith('/api/') ||
        trimmed.startsWith('api/') ||
        trimmed.startsWith('/uploads/') ||
        trimmed.startsWith('/media/')) {
      return false;
    }
    if (trimmed.startsWith('file://') ||
        trimmed.startsWith('content://') ||
        trimmed.startsWith('/data/') ||
        trimmed.startsWith('/storage/') ||
        trimmed.startsWith('/sdcard/') ||
        trimmed.startsWith('/mnt/') ||
        trimmed.startsWith('/var/') ||
        trimmed.startsWith('/tmp/') ||
        trimmed.startsWith('/private/') ||
        trimmed.startsWith('/Users/') ||
        trimmed.startsWith('/home/') ||
        trimmed.startsWith('/run/') ||
        trimmed.startsWith('/opt/') ||
        trimmed.startsWith('/app/') ||
        RegExp(r'^[a-zA-Z]:[/\\]').hasMatch(trimmed)) {
      return true;
    }
    if (trimmed.contains('\\')) return true;
    return false;
  }

  static const List<String> _legacyInternalStorageHosts = [
    'localhost',
    '127.0.0.1',
    'seaweedfs',
    'minio',
  ];

  static const List<int> _legacyInternalStoragePorts = [8333, 9000];

  static const Set<String> _volatileCacheQueryParams = {
    'mt',
    'x-amz-algorithm',
    'x-amz-credential',
    'x-amz-date',
    'x-amz-expires',
    'x-amz-signedheaders',
    'x-amz-signature',
    'x-amz-security-token',
    'awsaccesskeyid',
    'signature',
    'expires',
  };

  /// Rewrites internal Docker/dev SeaweedFS (:8333) or legacy MinIO (:9000) URLs
  /// to the active [storageUrl] when matching.
  static String? rewriteInternalStorageUrl(String url) {
    final parsed = Uri.tryParse(url);
    if (parsed == null || (parsed.scheme != 'http' && parsed.scheme != 'https')) {
      return null;
    }
    final host = parsed.host.toLowerCase();
    if (!_legacyInternalStorageHosts.contains(host) ||
        !_legacyInternalStoragePorts.contains(parsed.port)) {
      return null;
    }
    final base = storageUrl.replaceAll(RegExp(r'/+$'), '');
    return '$base${parsed.path}${parsed.hasQuery ? '?${parsed.query}' : ''}';
  }

  static bool _hasPresignQuery(Uri uri) {
    for (final key in uri.queryParameters.keys) {
      if (key.toLowerCase() == 'x-amz-signature') return true;
    }
    return false;
  }

  static bool _isKnownStorageUri(Uri uri) {
    final host = uri.host.toLowerCase();
    if (host.isEmpty) return false;
    if (host == 'storage.theaver.app' ||
        host.endsWith('.storage.theaver.app') ||
        (_legacyInternalStorageHosts.contains(host) &&
            _legacyInternalStoragePorts.contains(uri.port))) {
      return true;
    }
    final configured = Uri.tryParse(storageUrl);
    return configured != null &&
        configured.host.isNotEmpty &&
        host == configured.host.toLowerCase() &&
        uri.port == configured.port;
  }

  /// Resolves relative or absolute media / storage URLs.
  /// Rewrites legacy `/avatars/<obj>` URLs (non-presigned) to the authenticated
  /// `/api/files/avatar/<obj>` backend proxy to respect private S3 bucket ACLs.
  static String? resolveMediaUrl(String? url) {
    if (url == null) return null;
    final trimmed = url.trim();
    if (trimmed.isEmpty) return null;

    // Preserve local file paths without prepending storageUrl.
    if (isLocalFilePath(trimmed)) {
      return trimmed;
    }

    // Check if it's a data or blob URL
    if (trimmed.startsWith('data:') || trimmed.startsWith('blob:')) {
      return trimmed;
    }

    final apiBase = baseUrl.replaceAll(RegExp(r'/+$'), '');

    // Rewrite internal SeaweedFS/MinIO origin to active storageUrl before path checks.
    final rewrittenInternal = rewriteInternalStorageUrl(trimmed);
    final candidate = rewrittenInternal ?? trimmed;

    if (candidate.startsWith('http://') || candidate.startsWith('https://')) {
      final parsed = Uri.tryParse(candidate);
      if (parsed != null &&
          _isKnownStorageUri(parsed) &&
          !_hasPresignQuery(parsed) &&
          parsed.path.startsWith('/avatars/')) {
        final rest = parsed.path.substring('/avatars/'.length);
        if (rest.isNotEmpty) {
          return '$apiBase/api/files/avatar/$rest${parsed.hasQuery ? '?${parsed.query}' : ''}';
        }
      }
      return candidate;
    }

    if (trimmed.startsWith('/api/') || trimmed.startsWith('api/')) {
      final path = trimmed.startsWith('/') ? trimmed : '/$trimmed';
      return '$apiBase$path';
    }

    if (trimmed.startsWith('/avatars/') || trimmed.startsWith('avatars/')) {
      final rest = trimmed.startsWith('/avatars/')
          ? trimmed.substring('/avatars/'.length)
          : trimmed.substring('avatars/'.length);
      if (rest.isNotEmpty) {
        return '$apiBase/api/files/avatar/$rest';
      }
    }

    final base = storageUrl.replaceAll(RegExp(r'/+$'), '');
    final path = trimmed.startsWith('/') ? trimmed : '/$trimmed';
    return '$base$path';
  }

  /// Returns `Authorization: Bearer <token>` headers when [url] targets a
  /// protected `/api/files/` route on [baseUrl] (or a relative `/api/files/`
  /// path), and returns `null` for external origins or presigned S3 URLs.
  static Map<String, String>? authHeadersForUrl(
    String? url, {
    String? tokenOverride,
  }) {
    if (url == null) return null;
    final trimmed = url.trim();
    if (trimmed.isEmpty) return null;

    final token = (tokenOverride ?? AccountManager().currentAccount?.token)?.trim();
    if (token == null || token.isEmpty) return null;

    final uri = Uri.tryParse(trimmed);
    if (uri == null || _hasPresignQuery(uri)) return null;
    if (!uri.path.contains('/api/files/')) return null;

    if (uri.hasAuthority) {
      final apiUri = Uri.tryParse(baseUrl);
      final apiHost = apiUri?.host.toLowerCase() ?? '';
      if (apiHost.isEmpty || uri.host.toLowerCase() != apiHost) {
        return null;
      }
    }

    return {'Authorization': 'Bearer $token'};
  }

  /// Strips rotating `?mt=` avatar tickets and volatile S3 signature query
  /// parameters so image widgets share a stable disk cache key.
  static String? cacheKeyForUrl(String? url) {
    if (url == null) return null;
    final trimmed = url.trim();
    if (trimmed.isEmpty) return null;
    final hashIdx = trimmed.indexOf('#');
    final noFrag = hashIdx != -1 ? trimmed.substring(0, hashIdx) : trimmed;
    final uri = Uri.tryParse(noFrag);
    if (uri == null) return noFrag;
    if (!uri.hasQuery) return noFrag;

    final filtered = <String, List<String>>{};
    uri.queryParametersAll.forEach((k, values) {
      if (!_volatileCacheQueryParams.contains(k.toLowerCase())) {
        filtered[k] = values;
      }
    });
    return Uri(
      scheme: uri.scheme,
      userInfo: uri.userInfo,
      host: uri.host,
      port: uri.hasPort ? uri.port : null,
      path: uri.path,
      queryParameters: filtered.isEmpty ? null : filtered,
    ).toString();
  }

  // ============================================
  // Private Helper Methods
  // ============================================

  static String? _cleanUrl(String? url) {
    if (url == null) return null;
    final trimmed = url.trim();
    if (trimmed.isEmpty) return null;
    return trimmed.replaceAll(RegExp(r'/+$'), '');
  }

  static void _discoverWebUrls() {
    try {
      final baseUri = Uri.base;
      final scheme = baseUri.scheme.isNotEmpty ? baseUri.scheme : 'http';
      final host = baseUri.host.isNotEmpty ? baseUri.host : 'localhost';
      final port = baseUri.hasPort ? baseUri.port : (scheme == 'https' ? 443 : 80);
      final isStandardPort = (scheme == 'https' && port == 443) || (scheme == 'http' && port == 80);
      final wsScheme = scheme == 'https' ? 'wss' : 'ws';
      final origin = '$scheme://$host${isStandardPort ? '' : ':$port'}';

      _webDiscoveredWebUrl = origin;

      if (host == 'theaver.app' ||
          host == 'app.theaver.app' ||
          host == 'beta.theaver.app' ||
          host == 'alpha.theaver.app') {
        // Use same-origin API and WebSocket (proxied by Nginx at /api/ and /api/ws)
        // to eliminate cross-origin CORS preflight failures and subdomain blocking.
        _webDiscoveredApiUrl = origin;
        _webDiscoveredWsUrl = '$wsScheme://$host${isStandardPort ? '' : ':$port'}/api/ws';
        _webDiscoveredStorageUrl = defaultProdStorageBaseUrl;
        _webDiscoveredWebUrl = origin;
      } else if (host == 'api.theaver.app') {
        _webDiscoveredApiUrl = defaultProdApiBaseUrl;
        _webDiscoveredWsUrl = defaultProdWsBaseUrl;
        _webDiscoveredStorageUrl = defaultProdStorageBaseUrl;
        _webDiscoveredWebUrl = defaultProdWebBaseUrl;
      } else {
        // LAN IP or localhost
        _webDiscoveredApiUrl = '$scheme://$host:8080';
        _webDiscoveredWsUrl = '$wsScheme://$host:8080/api/ws';
        _webDiscoveredStorageUrl = '$scheme://$host:8333';
      }
    } catch (e) {
      debugPrint('[AppConfig] Error discovering web URLs: $e');
    }
  }

  // ============================================
  // Feature Flags
  // ============================================

  /// Enable debug logging
  static const bool enableDebugLogging = true;

  /// Enable mock data when backend is unavailable
  static const bool enableMockData = false;

  // ============================================
  // Timeouts
  // ============================================

  /// API request timeout in seconds
  static const int apiTimeoutSeconds = 30;

  /// WebSocket connection timeout in seconds
  static const int wsTimeoutSeconds = 10;

  // ============================================
  // App Information
  // ============================================

  /// Application name
  static const String appName = 'Theaver';

  /// Whether APP_VERSION / APP_BUILD_NUMBER were explicitly passed via --dart-define
  static const bool hasEnvAppVersion = bool.hasEnvironment('APP_VERSION');
  static const bool hasEnvBuildNumber = bool.hasEnvironment('APP_BUILD_NUMBER');

  /// Compile-time / default application version
  static const String appVersion = String.fromEnvironment('APP_VERSION', defaultValue: '1.31.0-alpha.675');

  /// Compile-time / default application build number
  static const int appBuildNumber = int.fromEnvironment('APP_BUILD_NUMBER', defaultValue: 675);

  /// Compile-time / default build date
  static const String _defaultBuildDate = '12.12.2026';
  static const String _envBuildDate = String.fromEnvironment('BUILD_DATE');

  /// Short Git commit hash injected during release builds (`--dart-define=GIT_COMMIT=...`)
  static const String gitCommit = String.fromEnvironment('GIT_COMMIT', defaultValue: '');

  static String get shortGitCommit {
    final trimmed = gitCommit.trim();
    if (trimmed.isEmpty) return 'dev';
    return trimmed.length > 8 ? trimmed.substring(0, 8) : trimmed;
  }

  /// Official links displayed on the "About Theaver" screen
  static const String newsChannelUrl = String.fromEnvironment(
    'NEWS_CHANNEL_URL',
    defaultValue: 'https://theaver.app/@theaver_news',
  );
  static const String betaChannelUrl = String.fromEnvironment(
    'BETA_CHANNEL_URL',
    defaultValue: 'https://theaver.app/@theaver_beta',
  );
  static const String officialChatUrl = String.fromEnvironment(
    'OFFICIAL_CHAT_URL',
    defaultValue: 'https://theaver.app/@theaver_chat',
  );
  static const String floodChatUrl = String.fromEnvironment(
    'FLOOD_CHAT_URL',
    defaultValue: 'https://theaver.app/@theaver_offtop',
  );
  static const String sourceCodeUrl = String.fromEnvironment(
    'SOURCE_CODE_URL',
    defaultValue: 'https://github.com/MootSasa/theaver-frontend',
  );
  static const String privacyPolicyUrl = String.fromEnvironment(
    'PRIVACY_POLICY_URL',
    defaultValue: 'https://theaver.app/privacy',
  );

  /// Extracts a display `@handle` from a `/@<handle>` URL (e.g.
  /// `https://theaver.app/@theaver_news` -> `@theaver_news`), or returns `null`.
  static String? extractPublicHandle(String url) {
    final uri = Uri.tryParse(url.trim());
    if (uri == null) return null;
    final segments =
        uri.pathSegments.where((s) => s.trim().isNotEmpty).toList();
    if (segments.isNotEmpty) {
      final first = Uri.decodeComponent(segments.first).trim();
      if (first.startsWith('@') && first.length > 1) {
        return first;
      }
    }
    return null;
  }

  /// Strips the ABI prefix (`1000`, `2000`, `4000`) added by Flutter `--split-per-abi`
  /// when `--dart-define=APP_BUILD_NUMBER` was not explicitly compiled in.
  static int normalizeAndroidBuildNumber(int rawBuild, {String? version}) {
    if (version != null && version.isNotEmpty) {
      final dashIdx = version.indexOf('-');
      if (dashIdx != -1) {
        final pre = version.substring(dashIdx + 1);
        final match = RegExp(r'(\d+)$').firstMatch(pre);
        final versionBuild = match != null ? int.tryParse(match.group(1)!) : null;
        if (versionBuild != null && versionBuild > 0) {
          if (rawBuild == versionBuild) return rawBuild;
          for (final prefix in [4000, 2000, 1000]) {
            if (rawBuild - prefix == versionBuild) {
              return versionBuild;
            }
          }
        }
      }
    }
    if (rawBuild >= 1000 && rawBuild < 10000) {
      return rawBuild % 1000;
    }
    return rawBuild;
  }

  // Runtime values loaded dynamically from PackageInfo (pubspec.yaml / platform) or backend on Web
  static String _currentVersion = appVersion;
  static int _currentBuildNumber = appBuildNumber;
  static String _currentBuildDate = _envBuildDate.isNotEmpty ? _envBuildDate : _defaultBuildDate;

  /// Build date (from --dart-define=BUILD_DATE, server release date on Web, or default)
  static String get buildDate => _currentBuildDate;

  /// Dynamic application version (from PackageInfo / server if available, otherwise appVersion)
  static String get currentVersion => _currentVersion;

  /// Dynamic application build number (from PackageInfo / server if available, otherwise appBuildNumber)
  static int get currentBuildNumber => _currentBuildNumber;

  /// Returns the Web release channel enforced by the current domain on Flutter Web
  /// (`alpha.theaver.app` -> `'alpha'`, `beta.theaver.app` -> `'beta'`, `app.theaver.app` -> `'stable'`),
  /// or `null` when running on `localhost` / custom dev hosts.
  static String? get webDomainChannel {
    if (!kIsWeb) return null;
    final host = Uri.base.host.toLowerCase();
    if (host.startsWith('alpha.')) return 'alpha';
    if (host.startsWith('beta.')) return 'beta';
    if (host == 'app.theaver.app') return 'stable';
    return null;
  }

  /// Returns the canonical Web subdomain URL for a given release channel.
  static String getWebChannelUrl(String channel) {
    switch (channel.toLowerCase().trim()) {
      case 'alpha':
        return 'https://alpha.theaver.app';
      case 'beta':
        return 'https://beta.theaver.app';
      default:
        return 'https://app.theaver.app';
    }
  }

  /// Synchronizes the current Web version, build number, and build date from the backend server.
  static Future<void> syncWebVersionFromServer({String? channel}) async {
    // If this Web bundle was compiled by CI with an explicit APP_VERSION and is served on a production subdomain,
    // keep its exact compiled version metadata.
    if (hasEnvAppVersion && appVersion.isNotEmpty && webDomainChannel != null) {
      return;
    }
    try {
      final ch = (channel != null && channel.isNotEmpty)
          ? channel
          : (webDomainChannel ?? 'beta');
      final apiBase = baseUrl.replaceAll(RegExp(r'/+$'), '');
      final uri = Uri.parse('$apiBase/api/app/check-update?platform=web&channel=$ch');
      final response = await http.get(uri).timeout(const Duration(seconds: 3));
      if (response.statusCode == 200 && response.body.isNotEmpty) {
        final data = jsonDecode(response.body);
        if (data is Map) {
          final latestVer = (data['latest_version'] as String?)?.trim() ?? '';
          final latestBuild = (data['latest_build'] as num?)?.toInt() ?? 0;
          final updatedAtRaw = (data['updated_at'] as String?)?.trim() ?? '';

          if (latestVer.isNotEmpty && latestVer != '1.0.0') {
            _currentVersion = latestVer;
          }
          if (latestBuild > 0) {
            _currentBuildNumber = latestBuild;
          }
          if (updatedAtRaw.isNotEmpty) {
            final dt = DateTime.tryParse(updatedAtRaw)?.toLocal();
            if (dt != null && dt.year > 2020) {
              final d = dt.day.toString().padLeft(2, '0');
              final m = dt.month.toString().padLeft(2, '0');
              _currentBuildDate = '$d.$m.${dt.year}';
            }
          }
        }
      }
    } catch (e) {
      debugPrint('[AppConfig] Web version sync skipped: $e');
    }
  }
}

