import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../config/app_config.dart';
import 'auth_service.dart';
import 'settings_service.dart';

/// Provider для управления настройками приватности и безопасности.
/// Синхронизируется с сервером через REST API с оптимистичным обновлением и откатом.
class PrivacySettingsProvider extends ChangeNotifier {
  PrivacySettings _privacy = const PrivacySettings();
  final Map<String, List<PrivacyException>> _exceptionsByRule = {};
  final Map<String, int> _exceptionsSeqByRule = {};
  String? _activeExceptionsRuleType;
  TwoFactorAuthSettings _twoFactor = const TwoFactorAuthSettings();
  AppLockSettings _appLock = const AppLockSettings();
  List<BlockedUser> _blockedUsers = [];
  int? _activeSessionsCount;
  int _accountTTLMonths = 6;
  int _accountEpoch = 0;

  bool _isLoading = false;
  bool _hasLoadedPrivacy = false;
  bool _isLoadingBlocked = false;
  bool _hasLoadedBlocked = false;
  bool _isLoadingExceptions = false;
  String? _error;

  PrivacySettings get privacy => _privacy;
  List<PrivacyException> exceptionsFor(String ruleType) =>
      List.unmodifiable(_exceptionsByRule[ruleType] ?? const <PrivacyException>[]);
  List<PrivacyException> get exceptions => _activeExceptionsRuleType == null
      ? const <PrivacyException>[]
      : List.unmodifiable(
          _exceptionsByRule[_activeExceptionsRuleType!] ??
              const <PrivacyException>[],
        );
  TwoFactorAuthSettings get twoFactor => _twoFactor;
  AppLockSettings get appLock => _appLock;
  List<BlockedUser> get blockedUsers => _blockedUsers;
  int? get activeSessionsCount => _activeSessionsCount;
  int get accountTTLMonths => _accountTTLMonths;

  bool get isLoading => _isLoading;
  bool get hasLoadedPrivacy => _hasLoadedPrivacy;
  bool get isLoadingBlocked => _isLoadingBlocked;
  bool get hasLoadedBlocked => _hasLoadedBlocked;
  bool get isLoadingExceptions => _isLoadingExceptions;
  String? get error => _error;

  final Dio _dio = Dio();

  Future<Map<String, String>> _h() async {
    final token = await AuthService.getToken();
    return {'Authorization': 'Bearer ${token ?? ""}'};
  }

  /// Загрузить все настройки приватности с сервера (без перекрытия кэша спиннером).
  Future<void> loadPrivacySettings() async {
    final epoch = _accountEpoch;
    _isLoading = true;
    _error = null;
    notifyListeners();
    try {
      final r = await _dio.get(
        '${AppConfig.baseUrl}/api/settings/privacy',
        options: Options(headers: await _h()),
      );
      if (epoch != _accountEpoch) return;
      _privacy = PrivacySettings.fromJson(
        Map<String, dynamic>.from(r.data as Map),
      );
      _hasLoadedPrivacy = true;
      _error = null;
    } catch (e) {
      if (epoch != _accountEpoch) return;
      _error = 'Failed to load privacy settings: $e';
      debugPrint('PrivacySettingsProvider: $_error');
    } finally {
      if (epoch == _accountEpoch) {
        _isLoading = false;
        notifyListeners();
      }
    }
  }

  /// Оптимистично сохранить настройки приватности с откатом при ошибке сети.
  Future<bool> savePrivacySettings(PrivacySettings settings) async {
    final epoch = _accountEpoch;
    final previous = _privacy;
    _privacy = settings;
    _error = null;
    notifyListeners();
    try {
      await _dio.put(
        '${AppConfig.baseUrl}/api/settings/privacy',
        data: settings.toJson(),
        options: Options(headers: await _h()),
      );
      return true;
    } catch (e) {
      debugPrint('PrivacySettingsProvider: Failed to save privacy settings: $e');
      if (epoch == _accountEpoch) {
        _privacy = previous;
        _error = 'Failed to save privacy settings: $e';
        notifyListeners();
      }
      return false;
    }
  }

  /// Обновить одно поле приватности.
  Future<bool> updatePrivacyField(String field, dynamic value) async {
    final updated = _copyWithField(field, value);
    return savePrivacySettings(updated);
  }

  PrivacySettings _copyWithField(String field, dynamic value) {
    switch (field) {
      case 'last_seen_visibility':
        return _privacy.copyWith(
            lastSeenVisibility: value as PrivacyVisibility);
      case 'profile_photo_visibility':
        return _privacy.copyWith(
            profilePhotoVisibility: value as PrivacyVisibility);
      case 'phone_number_visibility':
        return _privacy.copyWith(
            phoneNumberVisibility: value as PrivacyVisibility);
      case 'phone_discovery':
        return _privacy.copyWith(phoneDiscovery: value as PrivacyVisibility);
      case 'phone_call_privacy':
      case 'call_privacy':
        final v = value as PrivacyVisibility;
        return _privacy.copyWith(callPrivacy: v, phoneCallPrivacy: v);
      case 'groups_channels_privacy':
        return _privacy.copyWith(
            groupsChannelsPrivacy: value as PrivacyVisibility);
      case 'bio_visibility':
        return _privacy.copyWith(bioVisibility: value as PrivacyVisibility);
      case 'birthday_visibility':
        return _privacy.copyWith(
            birthdayVisibility: value as PrivacyVisibility);
      case 'forwarded_messages':
        return _privacy.copyWith(
            forwardedMessages: value as PrivacyVisibility);
      case 'voice_messages_privacy':
        return _privacy.copyWith(
            voiceMessagesPrivacy: value as PrivacyVisibility);
      case 'messages_privacy':
        return _privacy.copyWith(messagesPrivacy: value as PrivacyVisibility);
      case 'default_message_auto_delete_time':
        return _privacy.copyWith(defaultMessageAutoDeleteTime: value as int);
      case 'show_online_status':
        return _privacy.copyWith(showOnlineStatus: value as bool);
      case 'show_read_receipts':
        return _privacy.copyWith(showReadReceipts: value as bool);
      default:
        return _privacy;
    }
  }

  /// Загрузить исключения для конкретного правила и синхронизировать локальные счётчики.
  Future<List<PrivacyException>> loadExceptions(String ruleType) async {
    final epoch = _accountEpoch;
    _activeExceptionsRuleType = ruleType;
    final reqSeq = (_exceptionsSeqByRule[ruleType] ?? 0) + 1;
    _exceptionsSeqByRule[ruleType] = reqSeq;
    _isLoadingExceptions = true;
    notifyListeners();
    try {
      final r = await _dio.get(
        '${AppConfig.baseUrl}/api/settings/privacy/exceptions/$ruleType',
        options: Options(headers: await _h()),
      );
      if (epoch != _accountEpoch || _exceptionsSeqByRule[ruleType] != reqSeq) {
        return exceptionsFor(ruleType);
      }
      final list = (r.data as List)
          .map((e) => PrivacyException.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
      _exceptionsByRule[ruleType] = list;
      _syncRuleExceptionCount(ruleType, list);
      return list;
    } catch (e) {
      debugPrint('PrivacySettingsProvider: loadExceptions: $e');
      return exceptionsFor(ruleType);
    } finally {
      if (epoch == _accountEpoch &&
          _exceptionsSeqByRule[ruleType] == reqSeq &&
          _activeExceptionsRuleType == ruleType) {
        _isLoadingExceptions = false;
        notifyListeners();
      }
    }
  }

  void _syncRuleExceptionCount(String ruleType, List<PrivacyException> list) {
    final always = list.where((e) => e.exceptionType == 'always').length;
    final never = list.where((e) => e.exceptionType == 'never').length;
    final nextCounts =
        Map<String, PrivacyExceptionCount>.from(_privacy.exceptionCounts);
    if (always == 0 && never == 0) {
      nextCounts.remove(ruleType);
    } else {
      nextCounts[ruleType] =
          PrivacyExceptionCount(always: always, never: never);
    }
    _privacy = _privacy.copyWith(exceptionCounts: nextCounts);
  }

  /// Добавить одно исключение.
  Future<bool> addException(
    String ruleType,
    String targetUserId,
    String exceptionType,
  ) async {
    final epoch = _accountEpoch;
    try {
      await _dio.post(
        '${AppConfig.baseUrl}/api/settings/privacy/exceptions',
        data: {
          'rule_type': ruleType,
          'target_user_id': targetUserId,
          'exception_type': exceptionType,
        },
        options: Options(headers: await _h()),
      );
      if (epoch == _accountEpoch) {
        await loadExceptions(ruleType);
      }
      return true;
    } catch (e) {
      debugPrint('PrivacySettingsProvider: addException: $e');
      return false;
    }
  }

  /// Добавить сразу несколько пользователей в список исключений.
  Future<int> addExceptionsBatch(
    String ruleType,
    List<String> targetUserIds,
    String exceptionType,
  ) async {
    if (targetUserIds.isEmpty) return 0;
    final epoch = _accountEpoch;
    final headers = await _h();
    if (epoch != _accountEpoch) return 0;
    int added = 0;
    for (final uid in targetUserIds) {
      if (epoch != _accountEpoch) break;
      try {
        await _dio.post(
          '${AppConfig.baseUrl}/api/settings/privacy/exceptions',
          data: {
            'rule_type': ruleType,
            'target_user_id': uid,
            'exception_type': exceptionType,
          },
          options: Options(headers: headers),
        );
        added++;
      } catch (e) {
        debugPrint('PrivacySettingsProvider: addExceptionsBatch($uid): $e');
      }
    }
    if (epoch == _accountEpoch) {
      await loadExceptions(ruleType);
    }
    return added;
  }

  /// Удалить исключение (оптимистично, с откатом при ошибке).
  Future<bool> removeException(String exceptionId, String ruleType) async {
    final epoch = _accountEpoch;
    final prevList = List<PrivacyException>.from(
      _exceptionsByRule[ruleType] ?? const <PrivacyException>[],
    );
    final prevPrivacy = _privacy;
    final nextList = prevList.where((e) => e.id != exceptionId).toList();
    _exceptionsByRule[ruleType] = nextList;
    _exceptionsSeqByRule[ruleType] = (_exceptionsSeqByRule[ruleType] ?? 0) + 1;
    _syncRuleExceptionCount(ruleType, nextList);
    notifyListeners();
    try {
      await _dio.delete(
        '${AppConfig.baseUrl}/api/settings/privacy/exceptions/$exceptionId',
        options: Options(headers: await _h()),
      );
      return true;
    } catch (e) {
      if (epoch == _accountEpoch) {
        _exceptionsByRule[ruleType] = prevList;
        _privacy = prevPrivacy;
        notifyListeners();
      }
      debugPrint('PrivacySettingsProvider: removeException: $e');
      return false;
    }
  }

  /// Загрузить настройки 2FA.
  Future<void> load2FA() async {
    final epoch = _accountEpoch;
    try {
      final r = await _dio.get(
        '${AppConfig.baseUrl}/api/security/2fa',
        options: Options(headers: await _h()),
      );
      if (epoch != _accountEpoch) return;
      _twoFactor = TwoFactorAuthSettings.fromJson(
        Map<String, dynamic>.from(r.data as Map),
      );
      notifyListeners();
    } catch (e) {
      debugPrint('PrivacySettingsProvider: load2FA: $e');
    }
  }

  /// Включить или сменить пароль 2FA (с опциональной подсказкой и резервной почтой).
  Future<Map<String, dynamic>> enable2FA(
    String password,
    String recoveryEmail, {
    String? passwordHint,
    String? currentPassword,
    String? current2faPassword,
  }) async {
    final epoch = _accountEpoch;
    try {
      final body = <String, dynamic>{
        'password': password,
        'recovery_email': recoveryEmail,
        if (passwordHint != null) 'password_hint': passwordHint.trim(),
        if (currentPassword != null && currentPassword.isNotEmpty)
          'current_password': currentPassword,
        if (current2faPassword != null && current2faPassword.isNotEmpty)
          'current_2fa_password': current2faPassword,
      };
      final r = await _dio.post(
        '${AppConfig.baseUrl}/api/security/2fa/enable',
        data: body,
        options: Options(headers: await _h()),
      );
      if (epoch == _accountEpoch) {
        await load2FA();
      }
      final data = r.data is Map
          ? Map<String, dynamic>.from(r.data as Map)
          : <String, dynamic>{};
      final codes = (data['recovery_codes'] as List?)
              ?.map((e) => e.toString())
              .toList() ??
          <String>[];
      return {
        'success': true,
        'recovery_codes': codes,
      };
    } on DioException catch (e) {
      final data = e.response?.data;
      final error =
          data is Map ? (data['error']?.toString() ?? 'unknown') : 'network_error';
      debugPrint('PrivacySettingsProvider: enable2FA: $error ($e)');
      return {'success': false, 'error': error, 'recovery_codes': <String>[]};
    } catch (e) {
      debugPrint('PrivacySettingsProvider: enable2FA: $e');
      return {'success': false, 'error': 'unknown', 'recovery_codes': <String>[]};
    }
  }

  /// Безопасно обновить резервную почту 2FA БЕЗ аннулирования резервных кодов.
  Future<Map<String, dynamic>> update2FARecoveryEmail(
    String recoveryEmail, {
    String? currentPassword,
    String? current2faPassword,
  }) async {
    final epoch = _accountEpoch;
    try {
      await _dio.put(
        '${AppConfig.baseUrl}/api/security/2fa/recovery-email',
        data: {
          'recovery_email': recoveryEmail.trim(),
          if (currentPassword != null && currentPassword.isNotEmpty)
            'current_password': currentPassword,
          if (current2faPassword != null && current2faPassword.isNotEmpty)
            'current_2fa_password': current2faPassword,
        },
        options: Options(headers: await _h()),
      );
      if (epoch == _accountEpoch) {
        await load2FA();
      }
      return {'success': true};
    } on DioException catch (e) {
      final data = e.response?.data;
      final error =
          data is Map ? (data['error']?.toString() ?? 'unknown') : 'network_error';
      debugPrint('PrivacySettingsProvider: update2FARecoveryEmail: $error ($e)');
      return {'success': false, 'error': error};
    } catch (e) {
      debugPrint('PrivacySettingsProvider: update2FARecoveryEmail: $e');
      return {'success': false, 'error': 'unknown'};
    }
  }

  /// Безопасно обновить подсказку пароля 2FA БЕЗ аннулирования резервных кодов.
  Future<Map<String, dynamic>> update2FAHint(
    String passwordHint, {
    String? currentPassword,
    String? current2faPassword,
  }) async {
    final epoch = _accountEpoch;
    try {
      await _dio.put(
        '${AppConfig.baseUrl}/api/security/2fa/hint',
        data: {
          'password_hint': passwordHint.trim(),
          if (currentPassword != null && currentPassword.isNotEmpty)
            'current_password': currentPassword,
          if (current2faPassword != null && current2faPassword.isNotEmpty)
            'current_2fa_password': current2faPassword,
        },
        options: Options(headers: await _h()),
      );
      if (epoch == _accountEpoch) {
        await load2FA();
      }
      return {'success': true};
    } on DioException catch (e) {
      final data = e.response?.data;
      final error =
          data is Map ? (data['error']?.toString() ?? 'unknown') : 'network_error';
      debugPrint('PrivacySettingsProvider: update2FAHint: $error ($e)');
      return {'success': false, 'error': error};
    } catch (e) {
      debugPrint('PrivacySettingsProvider: update2FAHint: $e');
      return {'success': false, 'error': 'unknown'};
    }
  }

  /// Отключить 2FA.
  Future<Map<String, dynamic>> disable2FA({String? password}) async {
    final epoch = _accountEpoch;
    try {
      await _dio.post(
        '${AppConfig.baseUrl}/api/security/2fa/disable',
        data: {
          if (password != null && password.isNotEmpty) 'password': password,
        },
        options: Options(headers: await _h()),
      );
      if (epoch == _accountEpoch) {
        await load2FA();
      }
      return {'success': true};
    } on DioException catch (e) {
      final data = e.response?.data;
      final error =
          data is Map ? (data['error']?.toString() ?? 'unknown') : 'network_error';
      debugPrint('PrivacySettingsProvider: disable2FA: $error ($e)');
      return {'success': false, 'error': error};
    } catch (e) {
      debugPrint('PrivacySettingsProvider: disable2FA: $e');
      return {'success': false, 'error': 'unknown'};
    }
  }

  /// Перевыпустить резервные коды 2FA.
  Future<Map<String, dynamic>> regenerateRecoveryCodes(String password) async {
    final epoch = _accountEpoch;
    try {
      final r = await _dio.post(
        '${AppConfig.baseUrl}/api/security/2fa/recovery-codes/regenerate',
        data: {'password': password},
        options: Options(headers: await _h()),
      );
      if (epoch == _accountEpoch) {
        await load2FA();
      }
      final data = r.data is Map
          ? Map<String, dynamic>.from(r.data as Map)
          : <String, dynamic>{};
      final codes = (data['recovery_codes'] as List?)
              ?.map((e) => e.toString())
              .toList() ??
          <String>[];
      return {
        'success': true,
        'recovery_codes': codes,
      };
    } on DioException catch (e) {
      final data = e.response?.data;
      final error =
          data is Map ? (data['error']?.toString() ?? 'unknown') : 'network_error';
      debugPrint('PrivacySettingsProvider: regenerateRecoveryCodes: $error ($e)');
      return {'success': false, 'error': error, 'recovery_codes': <String>[]};
    } catch (e) {
      debugPrint('PrivacySettingsProvider: regenerateRecoveryCodes: $e');
      return {'success': false, 'error': 'unknown', 'recovery_codes': <String>[]};
    }
  }

  /// Загрузить настройки блокировки приложения.
  Future<void> loadAppLock() async {
    final epoch = _accountEpoch;
    try {
      final r = await _dio.get(
        '${AppConfig.baseUrl}/api/security/app-lock',
        options: Options(headers: await _h()),
      );
      if (epoch != _accountEpoch) return;
      _appLock = AppLockSettings.fromJson(
        Map<String, dynamic>.from(r.data as Map),
      );
      notifyListeners();
    } catch (e) {
      debugPrint('PrivacySettingsProvider: loadAppLock: $e');
    }
  }

  /// Сохранить настройки блокировки приложения.
  Future<bool> saveAppLock(AppLockSettings settings) async {
    final epoch = _accountEpoch;
    try {
      await _dio.put(
        '${AppConfig.baseUrl}/api/security/app-lock',
        data: settings.toJson(),
        options: Options(headers: await _h()),
      );
      if (epoch == _accountEpoch) {
        _appLock = settings;
        notifyListeners();
      }
      return true;
    } catch (e) {
      debugPrint('PrivacySettingsProvider: saveAppLock: $e');
      return false;
    }
  }

  /// Загрузить список заблокированных пользователей.
  Future<void> loadBlockedUsers() async {
    final epoch = _accountEpoch;
    _isLoadingBlocked = true;
    notifyListeners();
    try {
      final r = await _dio.get(
        '${AppConfig.baseUrl}/api/security/blocked',
        options: Options(headers: await _h()),
      );
      if (epoch != _accountEpoch) return;
      _blockedUsers = (r.data as List)
          .map((e) => BlockedUser.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
      _hasLoadedBlocked = true;
    } catch (e) {
      debugPrint('PrivacySettingsProvider: loadBlockedUsers: $e');
    } finally {
      if (epoch == _accountEpoch) {
        _isLoadingBlocked = false;
        notifyListeners();
      }
    }
  }

  /// Заблокировать одного пользователя.
  Future<bool> blockUser(String userId) async {
    final epoch = _accountEpoch;
    try {
      await _dio.post(
        '${AppConfig.baseUrl}/api/security/blocked',
        data: {'blocked_user_id': userId},
        options: Options(headers: await _h()),
      );
      if (epoch == _accountEpoch) {
        await loadBlockedUsers();
      }
      return true;
    } catch (e) {
      debugPrint('PrivacySettingsProvider: blockUser: $e');
      return false;
    }
  }

  /// Заблокировать сразу нескольких пользователей.
  Future<int> blockUsersBatch(List<String> userIds) async {
    if (userIds.isEmpty) return 0;
    final epoch = _accountEpoch;
    final headers = await _h();
    if (epoch != _accountEpoch) return 0;
    int blocked = 0;
    for (final uid in userIds) {
      if (epoch != _accountEpoch) break;
      try {
        await _dio.post(
          '${AppConfig.baseUrl}/api/security/blocked',
          data: {'blocked_user_id': uid},
          options: Options(headers: headers),
        );
        blocked++;
      } catch (e) {
        debugPrint('PrivacySettingsProvider: blockUsersBatch($uid): $e');
      }
    }
    if (epoch == _accountEpoch) {
      await loadBlockedUsers();
    }
    return blocked;
  }

  /// Разблокировать пользователя (оптимистично с откатом при ошибке).
  Future<bool> unblockUser(String userId) async {
    final epoch = _accountEpoch;
    final prev = List<BlockedUser>.from(_blockedUsers);
    _blockedUsers = _blockedUsers.where((u) => u.userId != userId).toList();
    notifyListeners();
    try {
      await _dio.delete(
        '${AppConfig.baseUrl}/api/security/blocked/$userId',
        options: Options(headers: await _h()),
      );
      return true;
    } catch (e) {
      debugPrint('PrivacySettingsProvider: unblockUser: $e');
      if (epoch == _accountEpoch) {
        _blockedUsers = prev;
        notifyListeners();
      }
      return false;
    }
  }

  /// Загрузить количество активных сеансов для отображения бейджа.
  Future<void> loadActiveSessionsCount() async {
    final epoch = _accountEpoch;
    try {
      final r = await _dio.get(
        '${AppConfig.baseUrl}/api/auth/sessions',
        options: Options(headers: await _h()),
      );
      if (epoch != _accountEpoch) return;
      if (r.data is Map && r.data['sessions'] is List) {
        _activeSessionsCount = (r.data['sessions'] as List).length;
        notifyListeners();
      }
    } catch (e) {
      debugPrint('PrivacySettingsProvider: loadActiveSessionsCount: $e');
    }
  }

  /// Загрузить настройку авто-удаления аккаунта.
  Future<void> loadAccountTTL() async {
    final epoch = _accountEpoch;
    try {
      final r = await _dio.get(
        '${AppConfig.baseUrl}/api/security/account-ttl',
        options: Options(headers: await _h()),
      );
      if (epoch != _accountEpoch) return;
      if (r.data != null && r.data['ttl_months'] != null) {
        _accountTTLMonths = (r.data['ttl_months'] as num).toInt();
        notifyListeners();
      }
    } catch (e) {
      debugPrint('PrivacySettingsProvider: loadAccountTTL: $e');
    }
  }

  /// Сохранить настройку авто-удаления аккаунта (оптимистично с откатом).
  Future<bool> saveAccountTTL(int months) async {
    final epoch = _accountEpoch;
    final prev = _accountTTLMonths;
    _accountTTLMonths = months;
    notifyListeners();
    try {
      await _dio.put(
        '${AppConfig.baseUrl}/api/security/account-ttl',
        data: {'ttl_months': months},
        options: Options(headers: await _h()),
      );
      return true;
    } catch (e) {
      debugPrint('PrivacySettingsProvider: saveAccountTTL: $e');
      if (epoch == _accountEpoch) {
        _accountTTLMonths = prev;
        notifyListeners();
      }
      return false;
    }
  }

  /// Загрузить все данные разом.
  Future<void> loadAll() async {
    await Future.wait([
      loadPrivacySettings(),
      load2FA(),
      loadAppLock(),
      loadBlockedUsers(),
      loadAccountTTL(),
      loadActiveSessionsCount(),
    ]);
  }

  /// Запросить код подтверждения (или форму пароля при отсутствии email) для удаления аккаунта.
  Future<Map<String, dynamic>> sendDeleteAccountCode({String locale = 'ru'}) async {
    try {
      final r = await _dio.post(
        '${AppConfig.baseUrl}/api/security/account/delete/send-code',
        data: {'locale': locale},
        options: Options(headers: await _h()),
      );
      final data = r.data is Map
          ? Map<String, dynamic>.from(r.data as Map)
          : <String, dynamic>{};
      return {'success': true, ...data};
    } on DioException catch (e) {
      final data = e.response?.data;
      if (data is Map) {
        return {
          'success': false,
          'error': data['error']?.toString() ?? 'unknown',
          'cooldown_seconds': data['retry_after'] ?? data['cooldown_seconds'],
          'message': data['message']?.toString(),
        };
      }
      return {'success': false, 'error': 'network_error'};
    } catch (e) {
      debugPrint('PrivacySettingsProvider: sendDeleteAccountCode: $e');
      return {'success': false, 'error': 'unknown'};
    }
  }

  /// Подтвердить постановку аккаунта в очередь на удаление (7 дней ожидания).
  Future<Map<String, dynamic>> confirmDeleteAccount({
    String? code,
    String? password,
    String? twoFactorPassword,
    String locale = 'ru',
  }) async {
    try {
      final r = await _dio.post(
        '${AppConfig.baseUrl}/api/security/account/delete/confirm',
        data: {
          if (code != null && code.trim().isNotEmpty) 'code': code.trim(),
          if (password != null && password.isNotEmpty) 'password': password,
          if (twoFactorPassword != null && twoFactorPassword.isNotEmpty)
            'two_factor_password': twoFactorPassword,
          'locale': locale,
        },
        options: Options(headers: await _h()),
      );
      final data = r.data is Map
          ? Map<String, dynamic>.from(r.data as Map)
          : <String, dynamic>{};
      return {'success': true, ...data};
    } on DioException catch (e) {
      final data = e.response?.data;
      if (data is Map) {
        return {
          'success': false,
          'error': data['error']?.toString() ?? 'unknown',
          'requires_2fa': data['requires_2fa'] == true,
          'message': data['message']?.toString(),
        };
      }
      return {'success': false, 'error': 'network_error'};
    } catch (e) {
      debugPrint('PrivacySettingsProvider: confirmDeleteAccount: $e');
      return {'success': false, 'error': 'unknown'};
    }
  }

  /// Сбросить кэш в памяти и перезагрузить данные при смене аккаунта.
  Future<void> reloadForUser() async {
    _accountEpoch++;
    _privacy = const PrivacySettings();
    _exceptionsByRule.clear();
    _exceptionsSeqByRule.clear();
    _activeExceptionsRuleType = null;
    _twoFactor = const TwoFactorAuthSettings();
    _appLock = const AppLockSettings();
    _blockedUsers = [];
    _activeSessionsCount = null;
    _accountTTLMonths = 6;
    _isLoading = false;
    _isLoadingBlocked = false;
    _isLoadingExceptions = false;
    _hasLoadedPrivacy = false;
    _hasLoadedBlocked = false;
    _error = null;
    notifyListeners();
    await loadAll();
  }
}
