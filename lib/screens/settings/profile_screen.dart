import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;
import 'package:liquid_glass_easy/liquid_glass_easy.dart';
import 'package:open_file/open_file.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:theav_blur/theav_blur.dart';

import '../../config/app_config.dart';
import '../../l10n/app_localizations.dart';
import '../../models/avatar_editor_models.dart';
import '../../services/account_manager.dart';
import '../../services/auth_service.dart';
import '../../services/avatar_color_extractor.dart';
import '../../services/avatar_sync_service.dart';
import '../../services/bot_service.dart';
import '../../services/chat_actions_helper.dart';
import '../../services/chat_instant_cache.dart';
import '../../services/chat_service.dart';
import '../../services/contacts_service.dart';
import '../../services/database/app_database.dart';
import '../../services/display_cutout_service.dart';
import '../../services/dm_parity_service.dart';
import '../../services/glass_toast_service.dart';
import '../../services/groups_channels_parity_service.dart';
import '../../services/websocket_service.dart';
import '../../widgets/avatar_editor/theav_avatar_picker_sheet.dart';
import '../../widgets/chat/dm_parity_sheets.dart';
import '../../widgets/chat/groups_channels_parity_widgets.dart';
import '../../services/liquid_glass_provider.dart';
import '../../models/profile_customization.dart';
import '../../services/profile_instant_cache.dart';
import '../../services/presence_store.dart';
import '../../services/peer_customization_cache.dart';
import '../../services/profile_theme_provider.dart';
import '../../services/notification_settings_provider.dart';
import '../../services/screen_protection_service.dart';
import '../../services/search_service.dart';
import '../../services/tiling_layout_controller.dart';
import '../../utils/blur_utils.dart';
import '../../utils/date_time_utils.dart';
import '../../utils/haptic_utils.dart';
import '../../utils/image_utils.dart';
import '../../utils/presence_formatter.dart';
import '../../utils/swipe_back_route.dart';
import '../../widgets/bot/mini_app_webview_sheet.dart';
import '../../widgets/common/glass_modal_sheet.dart';
import '../../widgets/common/peer_badges_widget.dart';
import 'chat_notification_settings_screen.dart';
import '../../widgets/design_system/theav_design_system.dart';
import '../../widgets/profile/profile_banner_layer.dart';
import '../../widgets/tiling/tile_viewport_scope.dart';
import '../../widgets/profile/avatar_gallery_viewer.dart';
import '../../widgets/profile/expandable_avatar.dart';
import '../../widgets/profile/liquid_glass_info_panel.dart';
import '../../widgets/profile/liquid_glass_music_status.dart';
import '../../widgets/profile/liquid_glass_profile_buttons.dart';
import '../../widgets/profile/manage_user_badge_sheet.dart';
import '../../widgets/profile/profile_avatar_metaball_layer.dart';
import '../../widgets/profile/profile_material_surface.dart';
import '../../widgets/user/avatar_with_status.dart';
import '../../widgets/user/emoji_status_badge.dart';
import 'change_email_screen.dart';
import '../../widgets/profile/profile_content_tabs.dart';
import '../../widgets/profile/profile_section_pill.dart';
import '../../widgets/profile/qr_code_dialog.dart';
import '../../widgets/settings/settings_floating_header.dart';
import '../chat/channel_screen.dart';
import '../chat/edit_group_channel_screen.dart';
import '../chat/group_chat_screen.dart';
import '../chat/private_chat_screen.dart';
import '../chat/settings/admin_log_screen.dart';
import '../chat/settings/admin_rights_screen.dart';
import '../chat/settings/channel_discussion_settings_screen.dart';
import '../chat/settings/channel_stats_screen.dart';
import '../chat/settings/chat_reactions_settings_screen.dart';
import '../chat/settings/group_permissions_screen.dart';
import '../chat/settings/invite_links_screen.dart';
import '../contacts/contact_edit_screen.dart';
import 'edit_profile_screen.dart';
import 'profile_customization_screen.dart';

/// Тип сущности, чей профиль открыт.
enum ProfileEntityType {
  self,
  user,
  group,
  channel,
  system,
}

/// Универсальный экран профиля в фирменном стиле (свой профиль, собеседник, группа, канал).
///
/// Поддерживает:
/// - **Liquid Glass** (`liquid_glass_easy: ^5.0.0`, режимы `full` и `lite`) и **Material Design**.
/// - 3-состояния аватарки (круглая `110dp`, пружинное раскрытие с порогом `0.38` в полноширинную
///   галерею `1:1` с мягким растворением нижней кромки в фон и наложением имени/статуса, и сворачивание при скролле).
/// - Динамический ряд круглых кнопок быстрых действий (3–5 кнопок, только иконки `iconoir_flutter`).
/// - Компактную капсулу музыкального статуса (`LiquidGlassMusicStatus`).
/// - Чистую информационную карточку без боковых иконок (`LiquidGlassInfoPanel`) с копированием,
///   кликабельными ссылками/`@упоминаниями` и кнопкой QR-кода.
/// - Морфинг-капсулу выбора разделов (`ProfileSectionPill`), которая при скролле вниз закрепляется
///   в центре верхней шапки между кнопками «Назад» и «Ещё (•••)».
class ProfileScreen extends StatefulWidget {
  final ProfileEntityType? entityType;
  final Function()? onUpdate;
  final String? userId;
  final String? initialName;
  final String? initialAvatarUrl;
  final bool? initialIsOnline;
  final DateTime? initialLastSeen;
  final String? initialLastSeenStatus;
  final String? chatId;
  final String? heroTag;
  final VoidCallback? onVoiceCall;
  final VoidCallback? onVideoCall;
  final VoidCallback? onSearchInChat;
  final ValueChanged<String>? onJumpToMessageId;
  final int? initialSectionIndexOverride;

  const ProfileScreen({
    Key? key,
    this.entityType,
    this.onUpdate,
    this.userId,
    this.initialName,
    this.initialAvatarUrl,
    this.initialIsOnline,
    this.initialLastSeen,
    this.initialLastSeenStatus,
    this.chatId,
    this.heroTag,
    this.onVoiceCall,
    this.onVideoCall,
    this.onSearchInChat,
    this.onJumpToMessageId,
    this.initialSectionIndexOverride,
  }) : super(key: key);

  @override
  ProfileScreenState createState() => ProfileScreenState();
}

class ProfileScreenState extends State<ProfileScreen>
    with TickerProviderStateMixin {
  late TextEditingController _nameController;
  late TextEditingController _surnameController;
  late TextEditingController _usernameController;
  late TextEditingController _emailController;
  late TextEditingController _phoneController;

  String? _avatarUrl;
  List<String> _avatarUrls = [];
  List<int> _avatarIds = [];
  final Map<String, int> _avatarIdByUrl = {};
  File? _avatarFile;

  String _originalDisplayName = '';
  String? _originalAvatarUrl;
  List<String> _originalAvatarUrls = [];

  bool _isLoading = false;
  bool _isProcessing = false;
  final AccountManager _accountManager = AccountManager();

  late ProfileEntityType _entityType;

  bool get _isSelf => _entityType == ProfileEntityType.self;
  bool get _isUser => _entityType == ProfileEntityType.user;
  bool get _isGroup => _entityType == ProfileEntityType.group;
  bool get _isChannel => _entityType == ProfileEntityType.channel;
  bool get _isSystem => _entityType == ProfileEntityType.system;

  String get _heroKey =>
      widget.heroTag ??
      widget.userId ??
      widget.chatId ??
      widget.initialName ??
      'self';

  String? _resolvedChatId;
  String? _bio;
  DateTime? _birthday;
  bool _isOnline = false;
  DateTime? _lastSeen;
  String? _lastSeenStatus;
  bool _isMuted = false;
  bool _isBlocked = false;
  bool _isInContacts = false;
  ContactItem? _contactEntry;

  // Поля для групп и каналов
  String _inviteLink = '';
  bool _isPublic = false;
  bool _historyForNew = true;
  int _slowModeInterval = 0;
  bool _signMessages = false;
  bool _showAuthorProfiles = false;
  String? _linkedChatId;
  LinkedChatSummary? _linkedChat;
  GroupDefaultPermissions _defaultPermissions = const GroupDefaultPermissions();
  ReactionSettings _reactionSettings = const ReactionSettings();
  AdminRights? _myAdminPermissions;
  int _memberCount = 0;
  String _myRole = 'member';
  bool _isChatMember = true;
  bool get _isMember => _isChatMember && _myRole != 'guest';
  List<ProfileMemberItem> _members = [];
  List<ChatParticipant> _participants = [];
  bool _isForum = false;
  bool _participantsHidden = false;
  bool _hasProtectedContent = false;
  int _messageAutoDeleteTime = 0;
  bool _hasAggressiveAntiSpam = false;
  late final String _screenProtectionKey =
      'profile_${widget.chatId ?? widget.userId ?? "self"}_${identityHashCode(this)}';

  void _syncScreenProtection() {
    unawaited(
      ScreenProtectionService.instance.sync(
        _screenProtectionKey,
        _hasProtectedContent,
      ),
    );
  }

  // Фильтрация, поиск и пагинация участников
  final TextEditingController _memberSearchController = TextEditingController();
  Timer? _memberSearchDebounce;
  String _memberFilter = 'all';
  List<ChatParticipant> _filteredParticipants = [];
  bool _hasActiveMemberFilter = false;
  bool _membersHasMore = false;
  bool _isLoadingMembersPage = false;
  int _membersOffset = 0;

  // Музыкальный статус
  String? _musicTitle;
  String? _musicAuthor;

  // Оформление профиля собеседника
  ProfileColorPreset? _peerColorPreset;
  bool _peerIsBot = false;
  bool _peerIsVerified = false;
  BotInfo? _botInfo;

  // Общие материалы из локальной БД Drift и сервера + общие группы
  List<DbMessage> _mediaMessages = [];
  List<DbMessage> _gifMessages = [];
  List<DbMessage> _fileMessages = [];
  List<DbMessage> _linkMessages = [];
  List<DbMessage> _voiceMessages = [];
  List<CommonGroupItem> _commonGroups = [];

  /// Выбранная вкладка разделов
  int _selectedSectionIndex = 0;

  /// Ключи и измерения для единственного экземпляра капсулы разделов (`ProfileSectionPill`)
  final GlobalKey _profileStackKey = GlobalKey();
  final GlobalKey<ExpandableAvatarState> _expandableAvatarKey =
      GlobalKey<ExpandableAvatarState>();
  final GlobalKey _avatarDecorationKey =
      GlobalKey(debugLabel: 'profile_avatar_decoration');
  final GlobalKey _sectionPillSlotKey = GlobalKey();
  final GlobalKey<ProfileSectionPillState> _sectionPillKey =
      GlobalKey<ProfileSectionPillState>();
  final GlobalKey<_MorphingHeaderMenuButtonState> _headerMenuKey =
      GlobalKey<_MorphingHeaderMenuButtonState>();
  bool _isSectionMenuOpen = false;
  bool _isHeaderMenuOpen = false;
  bool _ignoreDragForMenuDismiss = false;
  bool get _isAnyMenuOpen => _isSectionMenuOpen || _isHeaderMenuOpen;

  void _closeAllMenus() {
    if (_isSectionMenuOpen) {
      _sectionPillKey.currentState?.closeMenu();
      setState(() {
        _isSectionMenuOpen = false;
      });
    }
    if (_isHeaderMenuOpen) {
      _headerMenuKey.currentState?.closeMenu();
      setState(() {
        _isHeaderMenuOpen = false;
      });
    }
  }

  static final Dio _sharedSecurityDio = Dio();

  double _measuredSlotStackY = 460.0;
  double _measuredAtScrollOffset = 0.0;
  double _measuredAtTopSpacerHeight = 160.0;
  bool _hasSlotMeasurement = false;
  bool _slotMeasurePostFrameScheduled = false;
  final ValueNotifier<int> _slotMeasureNotifier = ValueNotifier<int>(0);

  /// Логическое состояние аватарки (false = свёрнута в круг, true = развёрнута на всю ширину)
  bool _isAvatarExpanded = false;

  /// Непрерывный фактор морфинга аватарки: 0.0 = круглая, 1.0 = полноширинный квадрат 1:1
  double _expandFactor = 0.0;

  /// Эластичное преднатяжение круглой аватарки (110 -> 138dp) при тяге вниз до порога раскрытия
  double _pullPreviewProgress = 0.0;
  double _pullPreviewReturnStart = 0.0;

  /// Демпфированный ход тяги вниз до раскрытия квадрата (`expandProgress >= 0.33` в Theaver ~ 84dp с учётом сопротивления 0.72x -> ~116dp хода пальца)
  double _rawExpandDrag = 0.0;
  double _overscrollGuardDrag = 0.0;
  bool _gestureStartedAtTop = true;
  static const double _expandThreshold = 84.0;
  static const double _expandPullDamping = 0.72;

  /// Сдвиг/подрезка развёрнутого квадратного фото вверх до порога сворачивания (в Theaver фото сначала уходит вверх
  /// при полной ширине `screenWidth` и `borderRadius = 0`, и лишь при `expandProgress < 0.33` сворачивается в круг)
  double _collapseSlideUp = 0.0;
  double _collapseSlideReturnStart = 0.0;
  double _collapseMorphStartSlideUp = 0.0;

  /// Полный ход единого доводчика верхней шапки (`0.0 <-> 248.0dp`):
  /// синхронизирован с `ProfileAvatarMetaballGeometry.defaultCollapseExtent` (`232dp`),
  /// чтобы аватарка плавно вливалась в вырез/край экрана на замедляющемся хвосте кривой,
  /// а ряд кнопок быстрых действий полностью уходил за верх экрана (`collapseProgress == 1.0`),
  /// подводя экран ровно к плашке с информацией о пользователе (`LiquidGlassInfoPanel`).
  static const double _headerCollapseSnapExtent = 248.0;
  double _dragStartScrollOffset = 0.0;
  double _recentDragVelocityY = 0.0;
  int _lastDragUpdateMicros = 0;

  /// Фирменные кривые Theaver (`EASE_OUT_QUINT`, `EASE_BOTH`) и мягкие вязкие кривые доводки шапки без стартового рывка
  static const Curve _kTheavEaseOutQuint = Cubic(0.23, 1.0, 0.32, 1.0);
  static const Curve _kTheavEaseBoth = Cubic(0.45, 0.0, 0.15, 1.0);
  static const Curve _kGentleHeaderSettleRest = Cubic(0.32, 0.08, 0.22, 1.0);
  static const Curve _kGentleHeaderSettleMomentum =
      Cubic(0.22, 0.68, 0.24, 1.0);

  bool _autoExpandedInCurrentGesture = false;
  bool _isPointerDown = false;

  /// Прогресс перетягивания вниз уже раскрытой аватарки (0.0 .. 1.0) для перемещения в полноэкранный просмотр
  double _overExpandProgress = 0.0;
  bool _didTriggerFullscreenOnOverPull = false;
  bool _isAvatarViewerOpen = false;

  /// Яркость верхней части фото аватарки (0.0 = тёмное фото, 1.0 = светлое фото)
  double _topLuminance = 0.5;

  /// Извлечённые цветовые метрики активной аватарки (яркость верха/низа + тёмная/светлая палитры)
  AvatarVisualMetrics? _avatarMetrics;

  late AnimationController _expandController;
  late AnimationController _overExpandController;
  late AnimationController _pullPreviewController;
  late AnimationController _collapseSlideController;
  late AnimationController _ballisticScrollController;
  ClampingScrollSimulation? _activeBallisticSim;
  late ScrollController _scrollController;
  late PageController _avatarPageController;
  int _currentAvatarIndex = 0;

  final FocusNode _keyboardFocusNode = FocusNode();
  Timer? _wheelSnapTimer;
  double _lastWheelDy = 0.0;
  double _panZoomCumDx = 0.0;
  double _panZoomCumDy = 0.0;
  int _panZoomAxisLock = 0; // 0 = undecided, 1 = horizontal, 2 = vertical

  bool get _canManageGroupAdminSettings =>
      (_isGroup || _isChannel) && (_myRole == 'owner' || _myRole == 'admin');

  bool get _canEditGroupOrChannel =>
      _canManageGroupAdminSettings ||
      (_isGroup && (_chatDetails?.canChangeInfoEffective ?? false));

  bool get _canEditGroupOrChannelAvatar {
    if (!(_isGroup || _isChannel)) return false;
    if (_chatDetails != null) {
      return _chatDetails!.canChangeInfoEffective;
    }
    if (_myRole == 'owner') return true;
    if (_myRole == 'admin') return _myAdminPermissions?.canChangeInfo ?? true;
    return _isGroup && _isMember && _defaultPermissions.canChangeInfo;
  }

  bool get _canAddGroupMembers =>
      _isGroup &&
      (_myRole == 'owner' ||
          _myRole == 'admin' ||
          (_isPublic && _defaultPermissions.canInviteUsers));

  bool get _canManageAdminRights =>
      (_isGroup || _isChannel) &&
      (_myRole == 'owner' ||
          (_myRole == 'admin' && (_myAdminPermissions?.canAddAdmins ?? false)));

  bool get _canRestrictOrBanMembers =>
      (_isGroup || _isChannel) &&
      (_myRole == 'owner' ||
          (_myRole == 'admin' && (_myAdminPermissions?.canBanUsers ?? true)));

  @override
  void initState() {
    super.initState();
    _selectedSectionIndex = widget.initialSectionIndexOverride ?? 0;
    _entityType = _resolveEntityType();
    _showAuthorProfiles = !_isChannel;
    _resolvedChatId = widget.chatId;

    _nameController = TextEditingController();
    _surnameController = TextEditingController();
    _usernameController = TextEditingController();
    _emailController = TextEditingController();
    _phoneController = TextEditingController();

    _scrollController = ScrollController();
    _scrollController.addListener(_onScroll);

    _avatarPageController = PageController();

    _expandController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 350),
      lowerBound: 0.0,
      upperBound: 1.0,
    );
    _expandController.value = 0.0;
    _expandController.addListener(() {
      setState(() {
        _expandFactor = _expandController.value;
      });
    });

    _overExpandController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
      lowerBound: 0.0,
      upperBound: 1.0,
    );
    _overExpandController.addListener(() {
      setState(() {
        _overExpandProgress = _overExpandController.value;
      });
    });

    _pullPreviewController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 240),
      lowerBound: 0.0,
      upperBound: 1.0,
    );
    _pullPreviewController.addListener(() {
      final t = _kTheavEaseOutQuint.transform(_pullPreviewController.value);
      setState(() {
        _pullPreviewProgress = _pullPreviewReturnStart * (1.0 - t);
      });
    });

    _collapseSlideController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 260),
      lowerBound: 0.0,
      upperBound: 1.0,
    );
    _collapseSlideController.addListener(() {
      final t = _kTheavEaseOutQuint.transform(_collapseSlideController.value);
      setState(() {
        _collapseSlideUp = _collapseSlideReturnStart * (1.0 - t);
      });
    });

    _ballisticScrollController = AnimationController.unbounded(vsync: this);
    _ballisticScrollController.addListener(_onBallisticScrollTick);

    ContactsService.revisionNotifier.addListener(_onContactsRevisionChanged);
    PresenceStore.instance.addListener(_onPresenceStoreChanged);

    // Мгновенная синхронная гидратация всех данных профиля на Frame 0 (без lazy-загрузки);
    // сетевые и SQL-запросы _initializeProfileData() запускаются в didChangeDependencies
    // строго после окончания анимации перехода маршрута, чтобы не рвать Hero-перелёт.
    _hydrateSynchronouslyFromCache();
  }

  void _onPresenceStoreChanged() {
    if (!mounted) return;
    if (_isSelf) {
      setState(() {});
      return;
    }
    if (_isUser && widget.userId != null && widget.userId!.isNotEmpty) {
      final entry = PresenceStore.instance.get(widget.userId);
      if (entry != null &&
          (_isOnline != entry.isOnline ||
              _lastSeen != entry.lastSeenUtc ||
              _lastSeenStatus != entry.lastSeenStatus)) {
        setState(() {
          _isOnline = entry.isOnline;
          _lastSeen = entry.lastSeenUtc;
          _lastSeenStatus = entry.lastSeenStatus;
        });
      } else {
        // Still rebuild in case WS connection state changed (hides online dot/text).
        setState(() {});
      }
      return;
    }
    if (_isGroup && (_participants.isNotEmpty || _members.isNotEmpty)) {
      bool changed = false;
      final nextParticipants = <ChatParticipant>[];
      for (final p in _participants) {
        final entry = PresenceStore.instance.get(p.id);
        if (entry != null &&
            (p.isOnline != entry.isOnline ||
                p.lastSeen != entry.lastSeenUtc ||
                p.lastSeenStatus != entry.lastSeenStatus)) {
          changed = true;
          nextParticipants.add(
            ChatParticipant(
              id: p.id,
              username: p.username,
              displayName: p.displayName,
              avatarUrl: p.avatarUrl,
              role: p.role,
              isOnline: entry.isOnline,
              lastSeen: entry.lastSeenUtc,
              lastSeenStatus: entry.lastSeenStatus,
              isBot: p.isBot,
              isVerified: p.isVerified,
              adminTitle: p.adminTitle,
              isAnonymous: p.isAnonymous,
              adminPermissions: p.adminPermissions,
              memberRestrictions: p.memberRestrictions,
              restrictedUntil: p.restrictedUntil,
              isBanned: p.isBanned,
              peerCustomization: p.peerCustomization,
              promotedByUserId: p.promotedByUserId,
            ),
          );
        } else {
          nextParticipants.add(p);
        }
      }
      if (changed) {
        setState(() {
          _participants = _sortParticipants(nextParticipants);
          _members = _participants
              .map(
                (p) => ProfileMemberItem(
                  userId: p.id,
                  name: p.displayName.isNotEmpty ? p.displayName : p.username,
                  username: p.username,
                  avatarUrl: p.avatarUrl,
                  role: p.role,
                  isOnline: p.isOnline,
                  isBot: p.isBot,
                  lastSeen: p.lastSeen?.toUtc().toIso8601String(),
                  lastSeenStatus: p.lastSeenStatus,
                ),
              )
              .toList();
        });
      } else {
        setState(() {});
      }
    }
  }

  void _onContactsRevisionChanged() {
    if (!mounted) return;
    if (!_isUser) {
      if (_hasActiveMemberFilter &&
          _memberSearchController.text.trim().isNotEmpty) {
        unawaited(_fetchMembersPage(reset: true));
      } else {
        setState(() {});
      }
      return;
    }
    final uid = widget.userId;
    if (uid == null || uid.isEmpty) return;
    final updated = ContactsService.getCached(uid);
    setState(() {
      _contactEntry = updated;
      _isInContacts = updated?.isContact == true;
      _syncPeerAvatarUrlsFromState();
    });
    _updateTopLuminance();
  }

  void _syncPeerAvatarUrlsFromState() {
    if (!_isUser) return;
    final custom = _contactEntry?.customAvatarUrl?.trim();
    final hasCustom = custom != null && custom.isNotEmpty;
    final baseList = <String>[
      for (final url in _originalAvatarUrls)
        if (url.trim().isNotEmpty && url.trim() != custom) url.trim(),
    ];
    if (baseList.isEmpty &&
        _originalAvatarUrl != null &&
        _originalAvatarUrl!.trim().isNotEmpty &&
        _originalAvatarUrl!.trim() != custom) {
      baseList.add(_originalAvatarUrl!.trim());
    }
    if (hasCustom) {
      _avatarUrls = [custom, ...baseList];
      _avatarUrl = custom;
    } else {
      _avatarUrls = baseList;
      _avatarUrl =
          _originalAvatarUrl != null && _originalAvatarUrl!.trim().isNotEmpty
              ? _originalAvatarUrl!.trim()
              : (baseList.isNotEmpty ? baseList.first : null);
    }
    if (_currentAvatarIndex >= _avatarUrls.length) {
      _currentAvatarIndex = 0;
    }
  }

  /// Мгновенно (синхронно до первого build) заполняет все поля профиля из `ProfileInstantCache` и `AccountManager`.
  void _hydrateSynchronouslyFromCache() {
    _isLoading = false;
    final cache = ProfileInstantCache.instance;

    if (_isSelf) {
      final acc = _accountManager.currentAccount;
      if (acc != null) {
        _nameController.text = acc.name ?? '';
        _surnameController.text = acc.surname ?? '';
        _usernameController.text = acc.username ?? '';
        _emailController.text = acc.email ?? '';
        _phoneController.text = acc.phone ?? '';
        _bio = acc.bio;
        _birthday = acc.birthday;
        if (acc.avatarUrl != null && acc.avatarUrl!.isNotEmpty) {
          _avatarUrl = acc.avatarUrl;
          _avatarUrls = [acc.avatarUrl!];
        }
      }

      final snap = cache.getSelfSnapshotSync();
      if (snap != null) {
        if (snap.name.isNotEmpty) _nameController.text = snap.name;
        if (snap.surname.isNotEmpty) _surnameController.text = snap.surname;
        if (snap.username.isNotEmpty) _usernameController.text = snap.username;
        if (snap.email.isNotEmpty) _emailController.text = snap.email;
        if (snap.phone.isNotEmpty) _phoneController.text = snap.phone;
        if (snap.bio != null) _bio = snap.bio;
        if (snap.birthday != null) _birthday = snap.birthday;
        if (snap.avatarUrls.isNotEmpty) {
          _avatarUrls = deduplicateAvatarUrls(snap.avatarUrls);
        }
        if (snap.avatarUrl != null && snap.avatarUrl!.isNotEmpty) {
          _avatarUrl = preferAvatarUrlWithCrop(
            snap.avatarUrl,
            <String?>[
              acc?.avatarUrl,
              acc?.localAvatarPath,
              ..._avatarUrls,
            ],
          );
        }
        if (snap.avatarIds.isNotEmpty) {
          _avatarIds = List<int>.from(snap.avatarIds);
        }
        for (int i = 0;
            i < snap.avatarUrls.length && i < snap.avatarIds.length;
            i++) {
          final u = snap.avatarUrls[i].trim();
          final id = snap.avatarIds[i];
          if (u.isNotEmpty && id > 0) {
            _recordAvatarId(u, id);
          }
        }
        _musicTitle = snap.musicTitle;
        _musicAuthor = snap.musicAuthor;
        if ((_resolvedChatId == null || _resolvedChatId!.isEmpty) &&
            snap.resolvedChatId != null &&
            snap.resolvedChatId!.isNotEmpty) {
          _resolvedChatId = snap.resolvedChatId;
        }
      }
    } else if (_isUser) {
      _initInitialEntityData();
      final uid = widget.userId ?? '';
      if (uid.isNotEmpty) {
        _peerColorPreset = cache.getUserColorPresetSync(uid);
        final snap = cache.getUserSnapshotSync(uid);
        if (snap != null) {
          if (snap.name.isNotEmpty) _nameController.text = snap.name;
          if (snap.surname.isNotEmpty) _surnameController.text = snap.surname;
          if (snap.username.isNotEmpty) {
            _usernameController.text = snap.username;
          }
          if (snap.phone.isNotEmpty) _phoneController.text = snap.phone;
          if (snap.bio != null) _bio = snap.bio;
          if (snap.birthday != null) _birthday = snap.birthday;
          if (snap.avatarUrl != null && snap.avatarUrl!.isNotEmpty) {
            _avatarUrl = snap.avatarUrl;
          }
          if (snap.avatarUrls.isNotEmpty) {
            _avatarUrls = List<String>.from(snap.avatarUrls);
          }
          if (widget.initialIsOnline == null) _isOnline = snap.isOnline;
          if (widget.initialLastSeen == null && snap.lastSeen != null) {
            _lastSeen = snap.lastSeen;
          }
          if (widget.initialLastSeenStatus == null &&
              snap.lastSeenStatus != null) {
            _lastSeenStatus = snap.lastSeenStatus;
          }
          _isMuted = snap.isMuted;
          _isBlocked = snap.isBlocked;
          if ((_resolvedChatId == null || _resolvedChatId!.isEmpty) &&
              snap.resolvedChatId != null &&
              snap.resolvedChatId!.isNotEmpty) {
            _resolvedChatId = snap.resolvedChatId;
          }
        }
        final livePresence = PresenceStore.instance.get(uid);
        if (livePresence != null) {
          _isOnline = livePresence.isOnline;
          _lastSeen = livePresence.lastSeenUtc;
          _lastSeenStatus = livePresence.lastSeenStatus;
        }
        if (cache.isUserBlockedSync(uid)) {
          _isBlocked = true;
        }
        _contactEntry = ContactsService.getCached(uid);
        _isInContacts = _contactEntry?.isContact == true;
        final cachedOrigName = _contactEntry?.originalDisplayName?.trim();
        if (cachedOrigName != null && cachedOrigName.isNotEmpty) {
          _originalDisplayName = cachedOrigName;
        } else {
          _originalDisplayName =
              '${_nameController.text.trim()} ${_surnameController.text.trim()}'
                  .trim();
        }
        final cachedOrigAvatar = _contactEntry?.originalAvatarUrl?.trim();
        final customAv = _contactEntry?.customAvatarUrl?.trim();
        _originalAvatarUrl = (cachedOrigAvatar != null && cachedOrigAvatar.isNotEmpty)
            ? cachedOrigAvatar
            : (_avatarUrl != null && _avatarUrl != customAv ? _avatarUrl : null);
        _originalAvatarUrls = _avatarUrls
            .where((u) => u.trim().isNotEmpty && u.trim() != customAv)
            .toList();
        _syncPeerAvatarUrlsFromState();
      }
      if (_resolvedChatId != null && _resolvedChatId!.isNotEmpty) {
        if (cache.isChatMutedSync(_resolvedChatId)) {
          _isMuted = true;
        }
      }
    } else if (_isSystem) {
      _initInitialEntityData();
      final cid = _resolvedChatId ?? '';
      if (cid.isNotEmpty) {
        final instantChat = ChatInstantCache.instance.getSync(cid)?.chatDetails;
        if (instantChat != null) {
          _chatDetails = instantChat;
          if (instantChat.name.isNotEmpty) {
            _nameController.text = instantChat.name;
          }
          if (instantChat.description != null) {
            _bio = instantChat.description;
          }
          if (instantChat.avatarUrl != null &&
              instantChat.avatarUrl!.trim().isNotEmpty) {
            _avatarUrl = instantChat.avatarUrl!.trim();
            _avatarUrls = [_avatarUrl!];
          }
        }
        if (cache.isChatMutedSync(cid)) {
          _isMuted = true;
        }
      }
    } else {
      // Group or Channel
      _initInitialEntityData();
      final cid = _resolvedChatId ?? '';
      if (cid.isNotEmpty) {
        final instantChat = ChatInstantCache.instance.getSync(cid)?.chatDetails;
        if (instantChat != null) {
          _chatDetails = instantChat;
          if (instantChat.avatars.isNotEmpty) {
            _avatarUrls = instantChat.avatars
                .map((a) => a.avatarUrl.trim())
                .where((s) => s.isNotEmpty)
                .toList();
            _avatarIds = instantChat.avatars
                .where((a) => a.avatarUrl.trim().isNotEmpty)
                .map((a) => a.id)
                .toList();
            for (final a in instantChat.avatars) {
              if (a.avatarUrl.trim().isNotEmpty && a.id > 0) {
                _recordAvatarId(a.avatarUrl.trim(), a.id);
              }
            }
            _avatarUrl = instantChat.avatarUrl ??
                (_avatarUrls.isNotEmpty ? _avatarUrls.first : null);
          }
        }
        final snap = cache.getGroupSnapshotSync(cid);
        if (snap != null) {
          if (snap.name.isNotEmpty) _nameController.text = snap.name;
          _bio = snap.description;
          _inviteLink = snap.inviteLink;
          _isPublic = snap.isPublic;
          _historyForNew = snap.historyForNew;
          _slowModeInterval = snap.slowModeInterval;
          _memberCount = snap.memberCount;
          _myRole = snap.myRole;
          _isChatMember = snap.myRole != 'guest';
          if (snap.avatarUrl != null && snap.avatarUrl!.isNotEmpty) {
            final hydratedGroupAvatar = preferAvatarUrlWithCrop(
              snap.avatarUrl,
              <String?>[_avatarUrl, ..._avatarUrls],
            );
            _avatarUrl = hydratedGroupAvatar;
            if (hydratedGroupAvatar != null &&
                hydratedGroupAvatar.isNotEmpty &&
                !_avatarUrls.contains(hydratedGroupAvatar)) {
              _avatarUrls = [hydratedGroupAvatar, ..._avatarUrls];
            }
          }
          if (snap.members.isNotEmpty) {
            _members = List<ProfileMemberItem>.from(snap.members);
          }
          _isMuted = snap.isMuted;
        }
        if (cache.isChatMutedSync(cid)) {
          _isMuted = true;
        }
      }
    }

    // Мгновенно подставляем метаданные защиты контента и автоудаления из кэша чата
    if (_resolvedChatId != null && _resolvedChatId!.isNotEmpty) {
      final chatSnap = ChatInstantCache.instance.getSync(_resolvedChatId!);
      if (chatSnap != null) {
        if (chatSnap.hasProtectedContent == true ||
            chatSnap.chatDetails?.hasProtectedContent == true ||
            chatSnap.chat?.hasProtectedContent == true) {
          _hasProtectedContent = true;
        }
        final cachedTtl = chatSnap.messageAutoDeleteTime ??
            chatSnap.chatDetails?.messageAutoDeleteTime ??
            chatSnap.chat?.messageAutoDeleteTime ??
            0;
        if (cachedTtl > 0) {
          _messageAutoDeleteTime = cachedTtl;
        }
      }
    }
    _syncScreenProtection();

    // Мгновенно подставляем кэшированные вкладки (Медиа, Файлы, Ссылки, Голосовые)
    final shared = cache.getSharedContentSync(_resolvedChatId);
    if (shared != null) {
      _mediaMessages = shared.mediaMessages;
      _gifMessages = shared.gifMessages;
      _fileMessages = shared.fileMessages;
      _linkMessages = shared.linkMessages;
      _voiceMessages = shared.voiceMessages;
    }

    // Мгновенно подставляем кэшированные яркость и палитру аватарки
    final primaryAvatar =
        _avatarUrls.isNotEmpty ? _avatarUrls.first : _avatarUrl;
    final cachedMetrics = cache.getAvatarMetricsSync(primaryAvatar);
    if (cachedMetrics != null) {
      _avatarMetrics = cachedMetrics;
      _topLuminance = cachedMetrics.topLuminance;
    } else {
      final cachedLum = cache.getAvatarLuminanceSync(primaryAvatar);
      if (cachedLum != null) {
        _topLuminance = cachedLum;
      }
    }
  }

  ProfileEntityType _resolveEntityType() {
    if (widget.entityType == ProfileEntityType.group ||
        widget.entityType == ProfileEntityType.channel ||
        widget.entityType == ProfileEntityType.self ||
        widget.entityType == ProfileEntityType.system) {
      return widget.entityType!;
    }
    if (widget.userId == null || widget.userId!.isEmpty) {
      return ProfileEntityType.self;
    }
    final currentUserId = _accountManager.currentAccount?.userId;
    if (currentUserId != null && currentUserId == widget.userId) {
      return ProfileEntityType.self;
    }
    return widget.entityType ?? ProfileEntityType.user;
  }

  Future<void> _initializeProfileData() async {
    if (_isSelf) {
      AvatarSyncService().addListener(_onAvatarSyncChanged);
      unawaited(_loadMusicStatusPref());
      unawaited(_loadUserProfile());
      unawaited(_loadSharedContentForSelf());
    } else if (_isUser) {
      unawaited(_loadPeerThemePreset());
      unawaited(_loadMuteAndBlockState());
      unawaited(_loadOtherUserProfile());
      if (_resolvedChatId != null && _resolvedChatId!.isNotEmpty) {
        unawaited(_loadPeerChatMeta(_resolvedChatId!));
      }
      unawaited(_loadSharedContentForPeerUser());
      unawaited(_loadCommonGroups());
    } else if (_isSystem) {
      unawaited(_loadMuteAndBlockState());
      unawaited(_loadSystemChatProfile());
      if (_resolvedChatId != null && _resolvedChatId!.isNotEmpty) {
        unawaited(_loadSharedContentForChat(_resolvedChatId!));
      }
    } else {
      // Group or Channel
      unawaited(_loadMuteAndBlockState());
      unawaited(_loadGroupOrChannelProfile());
      if (_resolvedChatId != null && _resolvedChatId!.isNotEmpty) {
        unawaited(_loadSharedContentForChat(_resolvedChatId!));
      }
    }
  }

  Future<void> _loadPeerChatMeta(String cid) async {
    try {
      final chatRes = await ChatService.getChat(cid);
      if (!mounted ||
          chatRes['success'] != true ||
          chatRes['chat'] is! ChatDetails) {
        return;
      }
      final details = chatRes['chat'] as ChatDetails;
      ChatInstantCache.instance.putChatDetails(details);
      final changed = _hasProtectedContent != details.hasProtectedContent ||
          _messageAutoDeleteTime != details.messageAutoDeleteTime;
      _chatDetails = details;
      if (changed) {
        setState(() {
          _hasProtectedContent = details.hasProtectedContent;
          _messageAutoDeleteTime = details.messageAutoDeleteTime;
        });
      }
      _syncScreenProtection();
    } catch (_) {}
  }

  Future<void> _loadSystemChatProfile() async {
    final cid = _resolvedChatId;
    if (cid == null || cid.isEmpty) return;
    try {
      final chatRes = await ChatService.getChat(cid);
      if (!mounted ||
          chatRes['success'] != true ||
          chatRes['chat'] is! ChatDetails) {
        return;
      }
      final details = chatRes['chat'] as ChatDetails;
      ChatInstantCache.instance.putChatDetails(details);
      setState(() {
        _chatDetails = details;
        _hasProtectedContent = details.hasProtectedContent;
        _messageAutoDeleteTime = details.messageAutoDeleteTime;
        if (details.name.isNotEmpty) {
          _nameController.text = details.name;
        }
        if (details.description != null &&
            details.description!.trim().isNotEmpty) {
          _bio = details.description;
        }
        if (details.avatars.isNotEmpty) {
          _avatarUrls = details.avatars
              .map((a) => a.avatarUrl.trim())
              .where((s) => s.isNotEmpty)
              .toList();
          _avatarUrl = details.avatarUrl ??
              (_avatarUrls.isNotEmpty ? _avatarUrls.first : null);
        } else if (details.avatarUrl != null &&
            details.avatarUrl!.trim().isNotEmpty) {
          _avatarUrl = details.avatarUrl!.trim();
          _avatarUrls = [_avatarUrl!];
        }
      });
      _syncScreenProtection();
    } catch (_) {}
  }

  String? _boundTileId;
  bool _didScheduleProfileDataInit = false;
  bool _didRunProfileDataInit = false;
  Animation<double>? _boundRouteAnimation;
  Timer? _routeInitFallbackTimer;

  void _onRouteInitStatusChanged(AnimationStatus status) {
    if (status == AnimationStatus.completed ||
        status == AnimationStatus.dismissed) {
      _boundRouteAnimation?.removeStatusListener(_onRouteInitStatusChanged);
      _boundRouteAnimation = null;
      _routeInitFallbackTimer?.cancel();
      _routeInitFallbackTimer = null;
      if (mounted && status == AnimationStatus.completed) {
        _runDeferredProfileInit();
      }
    }
  }

  void _runDeferredProfileInit() {
    if (_didRunProfileDataInit || !mounted) return;
    _didRunProfileDataInit = true;
    unawaited(_initializeProfileData());
    unawaited(_updateTopLuminance());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Проактивно прогреваем кэш выреза экрана при смене метрик окна (вне build()).
    DisplayCutoutService.instance.ensureQueried(
      windowSize: MediaQuery.sizeOf(context),
      topViewPadding: MediaQuery.viewPaddingOf(context).top,
    );

    if (!_didScheduleProfileDataInit) {
      _didScheduleProfileDataInit = true;
      final routeAnim = ModalRoute.of(context)?.animation;
      if (routeAnim == null ||
          routeAnim.isCompleted ||
          routeAnim.status == AnimationStatus.completed) {
        _runDeferredProfileInit();
      } else {
        _boundRouteAnimation = routeAnim;
        routeAnim.addStatusListener(_onRouteInitStatusChanged);
        _routeInitFallbackTimer =
            Timer(const Duration(milliseconds: 360), () {
          _boundRouteAnimation?.removeStatusListener(_onRouteInitStatusChanged);
          _boundRouteAnimation = null;
          _routeInitFallbackTimer = null;
          _runDeferredProfileInit();
        });
      }
    }

    final newTileId = TileViewportScope.maybeTileIdOf(context);
    if (newTileId != _boundTileId) {
      if (_boundTileId != null) {
        TilingLayoutController.instance.unregisterTileBackHandler(
          _boundTileId!,
          _handleTileBack,
        );
      }
      _boundTileId = newTileId;
      if (_boundTileId != null) {
        TilingLayoutController.instance.registerTileBackHandler(
          _boundTileId!,
          _handleTileBack,
        );
      }
    }
  }

  bool _handleTileBack() {
    if (!mounted) return false;
    if (ModalRoute.of(context)?.isCurrent == false) return false;
    if (_isAnyMenuOpen) {
      _closeAllMenus();
      return true;
    }
    return false;
  }

  void _onScroll() {
    if (mounted) {
      setState(() {});
    }
  }

  @override
  void dispose() {
    unawaited(ScreenProtectionService.instance.release(_screenProtectionKey));
    _boundRouteAnimation?.removeStatusListener(_onRouteInitStatusChanged);
    _boundRouteAnimation = null;
    _routeInitFallbackTimer?.cancel();
    if (_boundTileId != null) {
      TilingLayoutController.instance.unregisterTileBackHandler(
        _boundTileId!,
        _handleTileBack,
      );
    }
    _slotMeasureNotifier.dispose();
    _wheelSnapTimer?.cancel();
    _memberSearchDebounce?.cancel();
    _memberSearchController.dispose();
    _keyboardFocusNode.dispose();
    if (_isSelf) {
      AvatarSyncService().removeListener(_onAvatarSyncChanged);
    }
    ContactsService.revisionNotifier.removeListener(_onContactsRevisionChanged);
    PresenceStore.instance.removeListener(_onPresenceStoreChanged);
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    _nameController.dispose();
    _surnameController.dispose();
    _usernameController.dispose();
    _emailController.dispose();
    _phoneController.dispose();
    _avatarPageController.dispose();
    _ballisticScrollController.dispose();
    _collapseSlideController.dispose();
    _pullPreviewController.dispose();
    _overExpandController.dispose();
    _expandController.dispose();
    super.dispose();
  }

  // ============================================================
  // Загрузка данных (Self / User / Group / Channel)
  // ============================================================

  Future<void> _loadMusicStatusPref() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final uid = _accountManager.currentAccount?.userId ?? 'default';
      final title = prefs.getString('${uid}_profile_music_title');
      final author = prefs.getString('${uid}_profile_music_author');
      if (mounted && (_musicTitle != title || _musicAuthor != author)) {
        setState(() {
          _musicTitle = title;
          _musicAuthor = author;
        });
      }
    } catch (_) {}
  }

  void _recordAvatarId(String? url, int? id) {
    if (url == null || url.isEmpty || id == null || id <= 0) return;
    _avatarIdByUrl[url] = id;
    final valid = getValidAvatarUrl(url);
    if (valid != null && valid.isNotEmpty) {
      _avatarIdByUrl[valid] = id;
    }
    final canonical = canonicalAvatarKey(url);
    if (canonical != null && canonical.isNotEmpty) {
      _avatarIdByUrl[canonical] = id;
    }
    if (_isSelf) {
      AvatarSyncService().recordAvatarId(url, id);
    }
  }

  int? _lookupAvatarId(String? url) {
    if (url == null || url.isEmpty) return null;
    final canonical = canonicalAvatarKey(url);
    return (canonical != null ? _avatarIdByUrl[canonical] : null) ??
        _avatarIdByUrl[url] ??
        _avatarIdByUrl[getValidAvatarUrl(url) ?? ''] ??
        (_isSelf ? AvatarSyncService().resolveAvatarId(url) : null);
  }

  void _forgetAvatarId(String? url) {
    if (url == null || url.isEmpty) return;
    _avatarIdByUrl.remove(url);
    final valid = getValidAvatarUrl(url);
    if (valid != null) _avatarIdByUrl.remove(valid);
    final canonical = canonicalAvatarKey(url);
    if (canonical != null) _avatarIdByUrl.remove(canonical);
  }

  void _onAvatarSyncChanged() async {
    if (!mounted) return;
    final account = _accountManager.currentAccount;
    if (account != null) {
      final localHistory =
          await AvatarSyncService().getLocalAvatarUrls(account.userId);
      if (!mounted) return;
      setState(() {
        final combined = AvatarSyncService().mergeWithLocalHistory(
          localHistory: localHistory,
          existingUrls: _avatarUrls,
          accountAvatarUrl: account.avatarUrl,
        );
        _avatarUrls = combined;
        for (final u in combined) {
          final id = AvatarSyncService().resolveAvatarId(u);
          if (id != null && id > 0) {
            _recordAvatarId(u, id);
          }
        }
        if (_avatarUrls.isNotEmpty) {
          _avatarUrl = preferAvatarUrlWithCrop(_avatarUrls.first, combined);
          _currentAvatarIndex =
              _currentAvatarIndex.clamp(0, _avatarUrls.length - 1);
        } else {
          _avatarUrl = null;
          _currentAvatarIndex = 0;
        }
      });
      _saveSelfSnapshotToInstantCache();
      unawaited(_updateTopLuminance());
      widget.onUpdate?.call();
    }
  }

  void _saveSelfSnapshotToInstantCache() {
    final acc = _accountManager.currentAccount;
    if (acc == null) return;
    ProfileInstantCache.instance.putUserSnapshot(
      CachedUserProfileSnapshot(
        userId: acc.userId,
        name: _nameController.text,
        surname: _surnameController.text,
        username: _usernameController.text,
        email: _emailController.text,
        phone: _phoneController.text,
        bio: _bio,
        birthday: _birthday,
        avatarUrl: _avatarUrl,
        avatarUrls: List<String>.from(_avatarUrls),
        avatarIds: List<int>.from(_avatarIds),
        isOnline: true,
        musicTitle: _musicTitle,
        musicAuthor: _musicAuthor,
        resolvedChatId: _resolvedChatId,
      ),
    );
  }

  Future<void> _loadUserProfile() async {
    final account = _accountManager.currentAccount;

    if (account != null) {
      final localHistory =
          await AvatarSyncService().getLocalAvatarUrls(account.userId);
      if (localHistory.isNotEmpty && mounted) {
        setState(() {
          final combined = AvatarSyncService().mergeWithLocalHistory(
            localHistory: localHistory,
            existingUrls: _avatarUrls,
            accountAvatarUrl: account.avatarUrl,
          );
          _avatarUrls = combined;
          if (combined.isNotEmpty) {
            _avatarUrl = preferAvatarUrlWithCrop(combined.first, combined);
          }
        });
        unawaited(_updateTopLuminance());
      }

      AvatarSyncService().syncPendingAvatar(account.userId);
    }

    try {
      final result = await AuthService.getCurrentUser();
      if (result['success'] == true && result['user'] != null && mounted) {
        final user = result['user'] as Map<String, dynamic>;
        final serverUrls = <String>[];
        final serverIds = <int>[];
        final serverIdsByUrl = <String, int>{};

        if (user['avatars'] is List) {
          final avatarsList = user['avatars'] as List<dynamic>;
          for (final a in avatarsList) {
            if (a is! Map) continue;
            final url = (a['avatar_url'] ?? '').toString().trim();
            final rawId = a['id'];
            final id = rawId is int
                ? rawId
                : (rawId is num ? rawId.toInt() : int.tryParse('$rawId') ?? 0);
            if (url.isNotEmpty) {
              serverUrls.add(url);
              serverIds.add(id);
              if (id > 0) {
                serverIdsByUrl[url] = id;
                _recordAvatarId(url, id);
              }
            }
          }
        }
        final rawPrimaryServer = (user['avatar_url'] ?? '').toString().trim();
        if (serverUrls.isEmpty && rawPrimaryServer.isNotEmpty) {
          serverUrls.add(rawPrimaryServer);
        }

        final List<String> reconciled = account != null
            ? await AvatarSyncService().reconcileWithServerAvatars(
                account.userId,
                serverUrls,
                serverIdsByUrl: serverIdsByUrl,
              )
            : deduplicateAvatarUrls(serverUrls);

        if (!mounted) return;
        setState(() {
          _nameController.text = user['name'] ?? _nameController.text;
          _surnameController.text = user['surname'] ?? _surnameController.text;
          _usernameController.text =
              user['username'] ?? _usernameController.text;
          _emailController.text = user['email'] ?? _emailController.text;
          _phoneController.text = user['phone'] ?? _phoneController.text;
          if (user['bio'] != null) _bio = user['bio'].toString();
          if (user['birthday'] != null) {
            _birthday = DateTime.tryParse(user['birthday'].toString());
          }

          _avatarIds = serverIds;
          _avatarUrls = reconciled;
          if (_avatarUrls.isNotEmpty) {
            _avatarUrl = preferAvatarUrlWithCrop(_avatarUrls.first, reconciled);
            _currentAvatarIndex =
                _currentAvatarIndex.clamp(0, _avatarUrls.length - 1);
          } else {
            _avatarUrl = null;
            _currentAvatarIndex = 0;
          }
        });
        _saveSelfSnapshotToInstantCache();
      }
    } catch (e) {
      debugPrint('Error loading profile from server: $e');
    }

    if (mounted) {
      _updateTopLuminance();
    }
  }

  void _initInitialEntityData() {
    _isLoading = false;
    if (widget.initialName != null && widget.initialName!.isNotEmpty) {
      if (_isGroup || _isChannel || _isSystem) {
        _nameController.text = widget.initialName!.trim();
      } else {
        final parts = widget.initialName!.trim().split(' ');
        _nameController.text = parts.first;
        if (parts.length > 1) {
          _surnameController.text = parts.sublist(1).join(' ');
        }
      }
    }
    if (widget.initialAvatarUrl != null &&
        widget.initialAvatarUrl!.isNotEmpty) {
      _avatarUrl = widget.initialAvatarUrl;
      _avatarUrls = [widget.initialAvatarUrl!];
    }
    _isOnline = widget.initialIsOnline ?? false;
    _lastSeen = widget.initialLastSeen;
    _lastSeenStatus = widget.initialLastSeenStatus;
    final cachedMetrics =
        ProfileInstantCache.instance.getAvatarMetricsSync(_avatarUrl);
    if (cachedMetrics != null) {
      _avatarMetrics = cachedMetrics;
      _topLuminance = cachedMetrics.topLuminance;
    } else {
      final cachedLum =
          ProfileInstantCache.instance.getAvatarLuminanceSync(_avatarUrl);
      if (cachedLum != null) {
        _topLuminance = cachedLum;
      }
    }
  }

  Future<void> _loadPeerThemePreset() async {
    if (widget.userId == null || widget.userId!.isEmpty) return;
    final themeProvider = context.read<ProfileThemeProvider>();
    final cached = themeProvider.getCachedUserPreset(widget.userId!);
    if (cached != null && mounted && _peerColorPreset?.id != cached.id) {
      setState(() => _peerColorPreset = cached);
    }
    final fetched = await themeProvider.fetchUserPreset(widget.userId!);
    if (fetched != null && mounted && _peerColorPreset?.id != fetched.id) {
      setState(() => _peerColorPreset = fetched);
    }
  }

  Future<void> _loadMuteAndBlockState() async {
    try {
      if (_resolvedChatId != null && _resolvedChatId!.isNotEmpty) {
        final cid = _resolvedChatId!;
        NotificationSettingsProvider? notifProvider;
        if (mounted) {
          try {
            notifProvider = Provider.of<NotificationSettingsProvider?>(
              context,
              listen: false,
            );
          } catch (_) {}
        }
        final muted = (notifProvider ?? NotificationSettingsProvider.instance)
            .isChatMuted(
              cid,
              chatType: _isSystem
                  ? 'system'
                  : (_isChannel
                      ? 'channel'
                      : (_isGroup ? 'group' : 'private')),
            );
        if (mounted && _isMuted != muted) {
          setState(() => _isMuted = muted);
        }
      }
      if (_isUser && widget.userId != null && widget.userId!.isNotEmpty) {
        final targetUid = widget.userId!;
        await ContactsService.getContacts();
        final cachedContact = ContactsService.getCached(targetUid);
        if (mounted) {
          setState(() {
            _contactEntry = cachedContact;
            _isInContacts = cachedContact?.isContact == true;
            _syncPeerAvatarUrlsFromState();
          });
        }

        final token = await AuthService.getToken();
        if (token != null) {
          final resp = await _sharedSecurityDio.get(
            '${AppConfig.baseUrl}/api/security/blocked',
            options: Options(headers: {'Authorization': 'Bearer $token'}),
          );
          if (resp.statusCode == 200) {
            final list = resp.data is List
                ? resp.data as List
                : (resp.data is Map ? resp.data['blocked_users'] as List? : null);
            if (list != null) {
              final blocked = list.any(
                  (u) => (u['id'] ?? u['user_id'])?.toString() == widget.userId);
              if (mounted && _isBlocked != blocked) {
                setState(() => _isBlocked = blocked);
              }
            }
          }
        }
      }
    } catch (_) {}
  }

  Future<void> _loadOtherUserProfile() async {
    if (widget.userId == null || widget.userId!.isEmpty) return;
    try {
      final res = await AuthService.getUserProfile(widget.userId!);
      if (res['success'] == true && res['user'] != null && mounted) {
        final u = res['user'] as Map<String, dynamic>;
        final bool hasContactFields = u.containsKey('is_contact') ||
            u.containsKey('custom_first_name') ||
            u.containsKey('custom_last_name') ||
            u.containsKey('note') ||
            u.containsKey('custom_avatar_url');

        setState(() {
          final rawOrigDisplay = (u['original_display_name'] ??
                  u['display_name'] ??
                  u['name'])
              ?.toString()
              .trim();
          final rawSurname = u['surname']?.toString().trim() ?? '';
          final computedOrigName =
              (rawOrigDisplay != null && rawOrigDisplay.isNotEmpty)
                  ? (u['original_display_name'] == null &&
                          u['display_name'] == null &&
                          rawSurname.isNotEmpty
                      ? '$rawOrigDisplay $rawSurname'.trim()
                      : rawOrigDisplay)
                  : '';
          if (computedOrigName.isNotEmpty) {
            _originalDisplayName = computedOrigName;
            final parts = computedOrigName.split(RegExp(r'\s+'));
            _nameController.text = parts.first;
            _surnameController.text =
                parts.length > 1 ? parts.sublist(1).join(' ') : rawSurname;
          }
          if (u['username'] != null) {
            _usernameController.text = u['username'].toString();
          }
          if (u['phone'] != null) {
            _phoneController.text = u['phone'].toString();
          }
          if (u['bio'] != null) {
            _bio = u['bio'].toString();
          }
          if (u['birthday'] != null) {
            _birthday = DateTime.tryParse(u['birthday'].toString());
          }
          if (u['is_online'] is bool) {
            _isOnline = u['is_online'] as bool;
          }
          final unameLower =
              (u['username']?.toString() ?? _usernameController.text)
                  .trim()
                  .toLowerCase();
          _peerIsBot = (u['is_bot'] == true) ||
              unameLower == 'botmother' ||
              unameLower == 'walt' ||
              unameLower.endsWith('bot');
          if (u['is_verified'] is bool) {
            _peerIsVerified = u['is_verified'] as bool;
          } else if (unameLower == 'botmother' || unameLower == 'walt') {
            _peerIsVerified = true;
          }
          if (u['last_seen'] != null &&
              u['last_seen'].toString().trim().isNotEmpty) {
            _lastSeen = DateTimeUtils.parseUtcDateTime(u['last_seen']);
          } else {
            _lastSeen = null;
          }
          final rawStatus = u['last_seen_status']?.toString().trim();
          _lastSeenStatus =
              (rawStatus != null && rawStatus.isNotEmpty) ? rawStatus : null;

          final rawOrigAvatar = u['original_avatar_url']?.toString().trim();
          final rawServerAvatar = u['avatar_url']?.toString().trim();
          final rawCustomAvatar = u['custom_avatar_url']?.toString().trim();

          if (u['avatars'] is List) {
            final list = u['avatars'] as List<dynamic>;
            final urls = list
                .map((a) =>
                    (a is Map ? a['avatar_url'] : a)?.toString().trim() ?? '')
                .where((s) => s.isNotEmpty)
                .toList();
            _originalAvatarUrls = urls;
          } else if (rawOrigAvatar != null && rawOrigAvatar.isNotEmpty) {
            _originalAvatarUrls = [rawOrigAvatar];
          } else if (rawServerAvatar != null &&
              rawServerAvatar.isNotEmpty &&
              rawServerAvatar != rawCustomAvatar) {
            _originalAvatarUrls = [rawServerAvatar];
          } else if (u.containsKey('original_avatar_url') ||
              u.containsKey('avatar_url')) {
            _originalAvatarUrls = [];
          }

          if (rawOrigAvatar != null && rawOrigAvatar.isNotEmpty) {
            _originalAvatarUrl = rawOrigAvatar;
          } else if (_originalAvatarUrls.isNotEmpty) {
            _originalAvatarUrl = _originalAvatarUrls.first;
          } else if (rawServerAvatar != null &&
              rawServerAvatar.isNotEmpty &&
              rawServerAvatar != rawCustomAvatar) {
            _originalAvatarUrl = rawServerAvatar;
          } else if (u.containsKey('original_avatar_url')) {
            _originalAvatarUrl = null;
          }

          if (hasContactFields) {
            final rawIsContact = u['is_contact'];
            final parsedIsContact = rawIsContact == true ||
                rawIsContact == 1 ||
                rawIsContact?.toString().toLowerCase() == 'true';
            final customFirst = (u['custom_first_name'] ?? '').toString();
            final customLast = (u['custom_last_name'] ?? '').toString();
            final note = (u['note'] ?? '').toString();
            final customAv =
                (rawCustomAvatar != null && rawCustomAvatar.isNotEmpty)
                    ? rawCustomAvatar
                    : null;
            final hasAny = parsedIsContact ||
                customFirst.trim().isNotEmpty ||
                customLast.trim().isNotEmpty ||
                note.trim().isNotEmpty ||
                customAv != null;

            _contactEntry = hasAny
                ? ContactItem(
                    id: _contactEntry?.id ?? widget.userId!,
                    userId: widget.userId!,
                    contactUserId: widget.userId!,
                    username: _usernameController.text,
                    displayName: _originalDisplayName,
                    customFirstName: customFirst,
                    customLastName: customLast,
                    note: note,
                    avatarUrl: _originalAvatarUrl ?? '',
                    customAvatarUrl: customAv,
                    originalAvatarUrl: _originalAvatarUrl,
                    originalDisplayName: _originalDisplayName,
                    isOnline: _isOnline,
                    lastSeen: _lastSeen,
                    isVerified: _peerIsVerified,
                    isBot: _peerIsBot,
                    isContact: parsedIsContact,
                  )
                : null;
            _isInContacts = parsedIsContact;
          } else {
            final cached = ContactsService.getCached(widget.userId!);
            _contactEntry = cached;
            _isInContacts = cached?.isContact == true;
          }
          _syncPeerAvatarUrlsFromState();
        });

        if (hasContactFields) {
          final uid = widget.userId!;
          final cached = ContactsService.getCached(uid);
          final next = _contactEntry;
          if (next != null) {
            final changed = cached == null ||
                cached.isContact != next.isContact ||
                cached.customFirstName != next.customFirstName ||
                cached.customLastName != next.customLastName ||
                cached.note != next.note ||
                cached.customAvatarUrl != next.customAvatarUrl;
            if (changed) {
              unawaited(
                ContactsService.applyRemoteContactEvent(
                  WebSocketEventType.contactUpdated,
                  {
                    'contact_user_id': uid,
                    'user_id': uid,
                    'username': _usernameController.text,
                    'display_name': _originalDisplayName,
                    'original_display_name': _originalDisplayName,
                    'avatar_url': _originalAvatarUrl ?? '',
                    'original_avatar_url': _originalAvatarUrl,
                    'is_contact': next.isContact,
                    'custom_first_name': next.customFirstName,
                    'custom_last_name': next.customLastName,
                    'note': next.note,
                    'custom_avatar_url': next.customAvatarUrl,
                    'is_online': _isOnline,
                    'is_verified': _peerIsVerified,
                    'is_bot': _peerIsBot,
                  },
                ),
              );
            }
          } else if (cached != null) {
            unawaited(
              ContactsService.applyRemoteContactEvent(
                WebSocketEventType.contactDeleted,
                {
                  'contact_user_id': uid,
                  'user_id': uid,
                  'original_display_name': _originalDisplayName,
                  'original_avatar_url': _originalAvatarUrl,
                },
              ),
            );
          }
        }

        if (u['peer_customization'] is Map) {
          PeerCustomizationCache.instance.mergeFromJson(
            widget.userId!,
            Map<String, dynamic>.from(u['peer_customization'] as Map),
          );
        } else {
          PeerCustomizationCache.instance.mergeFromJson(widget.userId!, u);
        }
        PresenceStore.instance.ingest(
          widget.userId!,
          isOnline: _isOnline,
          lastSeen: _lastSeen,
          lastSeenStatus: _lastSeenStatus,
          isBot: _peerIsBot,
        );
        ProfileInstantCache.instance.putUserSnapshot(
          CachedUserProfileSnapshot(
            userId: widget.userId!,
            name: _nameController.text,
            surname: _surnameController.text,
            username: _usernameController.text,
            phone: _phoneController.text,
            bio: _bio,
            birthday: _birthday,
            avatarUrl: _originalAvatarUrl,
            avatarUrls: List<String>.from(_originalAvatarUrls),
            isOnline: _isOnline,
            lastSeen: _lastSeen,
            lastSeenStatus: _lastSeenStatus,
            isMuted: _isMuted,
            isBlocked: _isBlocked,
            resolvedChatId: _resolvedChatId,
            colorPresetId: _peerColorPreset?.id,
          ),
        );
        _updateTopLuminance();
        if (_peerIsBot) {
          unawaited(_loadBotProfileInfo());
        }
      }
    } catch (e) {
      debugPrint('[ProfileScreen] Error loading peer user profile: $e');
    }
  }

  Future<void> _loadBotProfileInfo() async {
    final uid = widget.userId;
    if (uid == null || uid.isEmpty) return;
    final info = await BotService.getBotInfo(
      uid,
      chatId: _resolvedChatId,
      forceRefresh: true,
    );
    if (mounted && info != null) {
      setState(() => _botInfo = info);
    }
  }

  Future<void> _openBotAppFromProfile({
    String? url,
    String? appShortName,
    String mode = 'app',
  }) async {
    final uid = widget.userId;
    if (uid == null || uid.isEmpty) return;
    await openMiniAppSheet(
      context,
      botId: uid,
      botName: _nameController.text,
      botUsername: _usernameController.text,
      url: url,
      appShortName: appShortName,
      chatId: _resolvedChatId,
      mode: mode,
    );
  }

  Future<void> _loadGroupOrChannelProfile() async {
    final cid = _resolvedChatId;
    if (cid == null || cid.isEmpty) return;

    try {
      final metaResults = await Future.wait([
        ChatService.getChat(cid).catchError((_) => const <String, dynamic>{}),
        ChatService.getGroupSettings(cid)
            .catchError((_) => const <String, dynamic>{}),
      ]);

      final chatRes = metaResults[0];
      final settingsData = metaResults[1];

      var effectiveRole = _myRole;
      if (chatRes['success'] == true && chatRes['chat'] is ChatDetails) {
        final role = (chatRes['chat'] as ChatDetails).myRole;
        if (role != null && role.isNotEmpty) {
          effectiveRole = role;
        }
      }
      if (settingsData['success'] == true &&
          settingsData['my_role'] != null &&
          settingsData['my_role'].toString().isNotEmpty) {
        effectiveRole = settingsData['my_role'].toString();
      }
      final shouldLoadMembers =
          !_isChannel || effectiveRole == 'owner' || effectiveRole == 'admin';
      final groupMembers = shouldLoadMembers
          ? await ChatService.getGroupMembers(cid)
              .catchError((_) => <ChatParticipant>[])
          : <ChatParticipant>[];
      final currentUid = _accountManager.currentAccount?.userId;

      if (!mounted) return;
      setState(() {
        if (chatRes['success'] == true && chatRes['chat'] is ChatDetails) {
          final details = chatRes['chat'] as ChatDetails;
          _chatDetails = details;
          if (details.effectiveMemberCount > 0) {
            _memberCount = details.effectiveMemberCount;
          }
          if (details.name.isNotEmpty) {
            _nameController.text = details.name;
          }
          if (details.description != null) {
            _bio = details.description;
          }
          if (details.username != null) {
            _usernameController.text = details.username!;
          }
          _isPublic = details.isPublic;
          _historyForNew = details.historyForNewMembers;
          _slowModeInterval = details.slowModeInterval;
          _signMessages = details.signMessages;
          _showAuthorProfiles = _isChannel
              ? (_signMessages && details.showAuthorProfiles)
              : details.showAuthorProfiles;
          _linkedChatId = details.linkedChatId;
          _linkedChat = details.linkedChat;
          _isForum = details.isForum;
          _participantsHidden = details.participantsHidden;
          _hasProtectedContent = details.hasProtectedContent;
          _messageAutoDeleteTime = details.messageAutoDeleteTime;
          _hasAggressiveAntiSpam = details.hasAggressiveAntiSpamEnabled;
          if (details.defaultPermissions != null) {
            _defaultPermissions = details.defaultPermissions!;
          }
          if (details.reactionSettings != null) {
            _reactionSettings = details.reactionSettings!;
          }
          _myAdminPermissions = details.myAdminPermissions;
          if (details.myRole != null && details.myRole!.isNotEmpty) {
            _myRole = details.myRole!;
          }
          _isChatMember = details.isMember && _myRole != 'guest';
          if (details.avatars.isNotEmpty) {
            _avatarUrls = details.avatars
                .map((a) => a.avatarUrl.trim())
                .where((s) => s.isNotEmpty)
                .toList();
            _avatarIds = details.avatars
                .where((a) => a.avatarUrl.trim().isNotEmpty)
                .map((a) => a.id)
                .toList();
            for (final a in details.avatars) {
              final url = a.avatarUrl.trim();
              if (url.isNotEmpty && a.id > 0) {
                _recordAvatarId(url, a.id);
              }
            }
            final srvAvatar = details.avatarUrl?.trim();
            if (srvAvatar != null && srvAvatar.isNotEmpty) {
              final srvKey = canonicalAvatarKey(srvAvatar);
              final alreadyListed = _avatarUrls.any(
                (u) => canonicalAvatarKey(u) == srvKey,
              );
              _avatarUrl = srvAvatar;
              if (!alreadyListed) {
                _avatarUrls.insert(0, srvAvatar);
                _avatarIds.insert(0, 0);
              }
            } else {
              _avatarUrl = _avatarUrls.isNotEmpty ? _avatarUrls.first : null;
            }
          } else {
            final srvAvatar = details.avatarUrl?.trim();
            if (srvAvatar != null && srvAvatar.isNotEmpty) {
              _avatarUrl = srvAvatar;
              _avatarUrls = [srvAvatar];
              _avatarIds = [];
            } else {
              _avatarUrl = null;
              _avatarUrls = [];
              _avatarIds = [];
            }
          }
          if (details.participants.isNotEmpty) {
            _participants = _sortParticipants(details.participants);
          }
        }

        if (settingsData['success'] == true) {
          if (settingsData['name'] != null &&
              settingsData['name'].toString().isNotEmpty) {
            _nameController.text = settingsData['name'].toString();
          }
          if (settingsData['description'] != null) {
            _bio = settingsData['description'].toString();
          }
          if (settingsData['username'] != null) {
            _usernameController.text = settingsData['username'].toString();
          }
          _inviteLink = (settingsData['invite_link'] ?? '').toString();
          _isPublic = settingsData['is_public'] == true;
          _historyForNew = settingsData['history_for_new'] ?? _historyForNew;
          _slowModeInterval =
              (settingsData['slow_mode_interval'] as num?)?.toInt() ??
                  _slowModeInterval;
          if (settingsData['sign_messages'] is bool) {
            _signMessages = settingsData['sign_messages'] as bool;
          }
          if (settingsData['show_author_profiles'] is bool) {
            _showAuthorProfiles = _isChannel
                ? (_signMessages &&
                    (settingsData['show_author_profiles'] as bool))
                : (settingsData['show_author_profiles'] as bool);
          }
          final rawLinked = settingsData['linked_chat_id']?.toString().trim();
          if (rawLinked != null) {
            _linkedChatId = rawLinked.isNotEmpty ? rawLinked : null;
          }
          final parsedLinked =
              LinkedChatSummary.tryParse(settingsData['linked_chat']);
          if (parsedLinked != null) {
            _linkedChat = parsedLinked;
          }
          final parsedPerms = GroupDefaultPermissions.tryParse(
            settingsData['default_permissions'],
          );
          if (parsedPerms != null) {
            _defaultPermissions = parsedPerms;
          }
          final parsedReactions = ReactionSettings.fromChatJson(settingsData);
          if (parsedReactions != null) {
            _reactionSettings = parsedReactions;
          }
          final parsedAdminPerms = AdminRights.tryParse(
            settingsData['my_admin_permissions'],
          );
          if (parsedAdminPerms != null) {
            _myAdminPermissions = parsedAdminPerms;
          }
          if (settingsData['my_role'] != null &&
              settingsData['my_role'].toString().isNotEmpty) {
            _myRole = settingsData['my_role'].toString();
          }
          if (settingsData['is_member'] is bool) {
            _isChatMember =
                (settingsData['is_member'] as bool) && _myRole != 'guest';
          } else if (_myRole == 'guest') {
            _isChatMember = false;
          }
          final settingsCount =
              (settingsData['subscriber_count'] as num?)?.toInt() ??
                  (settingsData['member_count'] as num?)?.toInt();
          if (settingsCount != null && settingsCount > 0) {
            _memberCount = settingsCount;
          } else if (_chatDetails != null &&
              _chatDetails!.effectiveMemberCount > 0) {
            _memberCount = _chatDetails!.effectiveMemberCount;
          }
          if (settingsData['avatars'] is List && _avatarUrls.isEmpty) {
            final parsedAvatars = (settingsData['avatars'] as List)
                .whereType<Map>()
                .map((m) => ChatAvatarItem.fromJson(Map<String, dynamic>.from(m)))
                .where((a) => a.avatarUrl.trim().isNotEmpty)
                .toList();
            if (parsedAvatars.isNotEmpty) {
              _avatarUrls = parsedAvatars.map((a) => a.avatarUrl.trim()).toList();
              _avatarIds = parsedAvatars.map((a) => a.id).toList();
              for (final a in parsedAvatars) {
                if (a.id > 0) {
                  _recordAvatarId(a.avatarUrl.trim(), a.id);
                }
              }
            }
          }
          final srvAvatar = settingsData['avatar_url']?.toString().trim();
          if (srvAvatar != null && srvAvatar.isNotEmpty) {
            _avatarUrl = srvAvatar;
            final srvKey = canonicalAvatarKey(srvAvatar);
            final alreadyListed = _avatarUrls.any(
              (u) => canonicalAvatarKey(u) == srvKey,
            );
            if (_avatarUrls.isEmpty) {
              _avatarUrls = [srvAvatar];
            } else if (!alreadyListed) {
              _avatarUrls.insert(0, srvAvatar);
              if (_avatarIds.isNotEmpty) _avatarIds.insert(0, 0);
            }
          }
          if (settingsData['is_forum'] is bool) {
            _isForum = settingsData['is_forum'] as bool;
          }
          if (settingsData['participants_hidden'] is bool) {
            _participantsHidden = settingsData['participants_hidden'] as bool;
          }
          if (settingsData['has_protected_content'] is bool) {
            _hasProtectedContent =
                settingsData['has_protected_content'] as bool;
          }
          if (settingsData['has_aggressive_anti_spam_enabled'] is bool) {
            _hasAggressiveAntiSpam =
                settingsData['has_aggressive_anti_spam_enabled'] as bool;
          }
        }

        if (groupMembers.isNotEmpty) {
          final presenceById = {
            for (final p in _participants) p.id: p,
          };
          _participants = _sortParticipants([
            for (final gm in groupMembers)
              gm.copyWith(
                isOnline: presenceById[gm.id]?.isOnline ?? gm.isOnline,
                lastSeen: presenceById[gm.id]?.lastSeen ?? gm.lastSeen,
                lastSeenStatus:
                    presenceById[gm.id]?.lastSeenStatus ?? gm.lastSeenStatus,
              ),
          ]);
        }

        if (_participants.isNotEmpty) {
          _members = _participants
              .map(
                (p) => ProfileMemberItem(
                  userId: p.id,
                  name: p.displayName.isNotEmpty ? p.displayName : p.username,
                  username: p.username,
                  avatarUrl: p.avatarUrl,
                  role: p.role,
                  isOnline: p.isOnline,
                  isBot: p.isBot,
                  lastSeen: p.lastSeen?.toUtc().toIso8601String(),
                  lastSeenStatus: p.lastSeenStatus,
                ),
              )
              .toList();
          if (_memberCount == 0) {
            _memberCount = _members.length;
          }
          if (currentUid != null) {
            final me =
                _participants.where((m) => m.id == currentUid).firstOrNull;
            if (me != null) {
              _myRole = me.role;
              if (me.adminPermissions != null) {
                _myAdminPermissions = me.adminPermissions;
              }
            }
          }
        }
      });
      _syncScreenProtection();
      ProfileInstantCache.instance.putGroupSnapshot(
        CachedGroupProfileSnapshot(
          chatId: cid,
          name: _nameController.text,
          description: _bio ?? '',
          inviteLink: _inviteLink,
          isPublic: _isPublic,
          historyForNew: _historyForNew,
          slowModeInterval: _slowModeInterval,
          memberCount: _memberCount,
          myRole: _myRole,
          avatarUrl: _avatarUrl,
          members: List<ProfileMemberItem>.from(_members),
          isMuted: _isMuted,
        ),
      );
      _updateTopLuminance();
    } catch (e) {
      debugPrint('[ProfileScreen] Error loading group/channel profile: $e');
    }
  }

  List<ChatParticipant> _sortParticipants(List<ChatParticipant> list) {
    int rank(String role) {
      if (role == 'owner') return 0;
      if (role == 'admin') return 1;
      return 2;
    }

    final sorted = List<ChatParticipant>.from(list);
    sorted.sort((a, b) {
      final rCmp = rank(a.role).compareTo(rank(b.role));
      if (rCmp != 0) return rCmp;
      if (a.isOnline != b.isOnline) return a.isOnline ? -1 : 1;
      return a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase());
    });
    return sorted;
  }

  ChatDetails? _chatDetails;

  Future<void> _loadSharedContentForSelf() async {
    try {
      final savedChat = await AppDatabase().getSavedChat();
      if (savedChat != null) {
        _resolvedChatId = savedChat.chatId;
        await _loadSharedContentForChat(savedChat.chatId);
        _saveSelfSnapshotToInstantCache();
      }
    } catch (_) {}
  }

  Future<void> _loadSharedContentForPeerUser() async {
    try {
      if (_resolvedChatId == null || _resolvedChatId!.isEmpty) {
        if (widget.userId != null && widget.userId!.isNotEmpty) {
          final dbChat =
              await AppDatabase().getPrivateChatWithUser(widget.userId!);
          if (dbChat != null) {
            _resolvedChatId = dbChat.chatId;
          }
        }
      }
      if (_resolvedChatId != null && _resolvedChatId!.isNotEmpty) {
        await _loadSharedContentForChat(_resolvedChatId!);
      }
    } catch (_) {}
  }

  Future<void> _loadCommonGroups() async {
    final uid = widget.userId;
    if (uid == null || uid.isEmpty || _isSelf) return;
    final groups = await DmParityService.getCommonGroups(uid);
    if (!mounted) return;
    setState(() => _commonGroups = groups);
  }

  List<DbMessage> _mergeCloudSharedMessages(
    List<DbMessage> local,
    List<Message> cloud,
  ) {
    if (cloud.isEmpty) return local;
    final seen = <String>{
      for (final d in local)
        if ((d.serverId ?? '').isNotEmpty) d.serverId! else d.localId,
    };
    final merged = List<DbMessage>.from(local);
    for (final m in cloud) {
      if (m.id.isEmpty || seen.contains(m.id)) continue;
      seen.add(m.id);
      merged.add(_dbMessageFromMessage(m));
    }
    return merged;
  }

  DbMessage _dbMessageFromMessage(Message m) {
    return DbMessage(
      localId: m.localId ?? m.id,
      serverId: m.id,
      chatId: m.chatId,
      senderId: m.senderId,
      content: m.content,
      messageType: m.messageType,
      fileUrl: m.fileUrl,
      fileName: m.fileName,
      replyToMessageId: m.replyToMessageId,
      isQuote: m.isQuote,
      quoteText: m.quoteText,
      quoteOffset: m.quoteOffset,
      quoteLength: m.quoteLength,
      replyToSenderId: m.replyInfo?.senderId,
      replyToSenderName: m.replyInfo?.senderName,
      replyToContent: m.replyInfo?.content,
      replyToMessageType: m.replyInfo?.messageType ?? 'text',
      isRead: m.isRead,
      isEdited: m.isEdited,
      sendStatus: m.sendStatus,
      senderName: m.senderName,
      senderAvatarUrl: m.senderAvatarUrl,
      createdAt: m.createdAt,
      isForward: m.isForward,
      forwardFromId: m.forwardFromId,
      forwardFromName: m.forwardFromName,
      forwardFromAvatarUrl: m.forwardFromAvatarUrl,
      senderCustomizationJson: m.senderCustomization?.toJsonString(),
      groupedId: m.groupedId,
      entities: m.entities.isNotEmpty
          ? jsonEncode(m.entities.map((e) => e.toJson()).toList())
          : null,
      reactions: null,
      linkPreviewOptions: null,
      invertMedia: m.invertMedia,
      isRound: m.isRound,
      mediaPayload:
          m.mediaPayload != null ? jsonEncode(m.mediaPayload) : null,
      viewsCount: m.viewsCount,
      authorSignature: m.authorSignature,
      postAuthorId: m.postAuthorId,
      senderRole: m.senderRole,
      senderAdminTitle: m.senderAdminTitle,
      isFromAnonymousAdmin: m.isFromAnonymousAdmin,
      isSilent: m.isSilent,
      commentsCount: m.commentsCount,
      recentRepliersJson: null,
      threadRootMessageId: m.threadRootMessageId,
      hasMediaSpoiler: m.hasMediaSpoiler,
      expiresAt: m.expiresAt,
      ttlSeconds: m.ttlSeconds,
      isViewOnce: m.isViewOnce,
      viewedAt: m.viewedAt,
      isBurned: m.isBurned,
      replyToChatId: m.replyToChatId,
      replyToChatName: m.replyToChatName,
      replyToChatType: m.replyToChatType,
      effectId: m.effectId,
      savedTagsJson: m.savedTags.isNotEmpty ? jsonEncode(m.savedTags) : null,
      topicId: m.topicId,
      forwardsCount: m.forwardsCount,
      senderChatId: m.senderChatId,
      senderChatName: m.senderChatName,
      senderChatAvatarUrl: m.senderChatAvatarUrl,
    );
  }

  Future<void> _loadSharedContentForChat(String cid) async {
    if (cid.isEmpty) return;
    try {
      final db = AppDatabase();
      final results = await Future.wait([
        db.getSharedMediaForChat(cid),
        db.getSharedFilesForChat(cid),
        db.getSharedLinksForChat(cid),
        db.getSharedVoiceForChat(cid),
        db.getSharedGifsForChat(cid),
      ]);
      ProfileInstantCache.instance.putSharedContent(
        cid,
        CachedSharedContentSnapshot(
          mediaMessages: results[0],
          gifMessages: results[4],
          fileMessages: results[1],
          linkMessages: results[2],
          voiceMessages: results[3],
        ),
      );
      if (!mounted) return;
      setState(() {
        _mediaMessages = results[0];
        _fileMessages = results[1];
        _linkMessages = results[2];
        _voiceMessages = results[3];
        _gifMessages = results[4];
      });

      final cloudPages = await Future.wait([
        DmParityService.getChatSharedMedia(cid, type: 'media'),
        DmParityService.getChatSharedMedia(cid, type: 'files'),
        DmParityService.getChatSharedMedia(cid, type: 'links'),
        DmParityService.getChatSharedMedia(cid, type: 'voice'),
      ]);
      if (!mounted) return;
      final mergedMedia = _mergeCloudSharedMessages(results[0], cloudPages[0].messages);
      final mergedFiles = _mergeCloudSharedMessages(results[1], cloudPages[1].messages);
      final mergedLinks = _mergeCloudSharedMessages(results[2], cloudPages[2].messages);
      final mergedVoice = _mergeCloudSharedMessages(results[3], cloudPages[3].messages);
      final localGifs = results[4];
      ProfileInstantCache.instance.putSharedContent(
        cid,
        CachedSharedContentSnapshot(
          mediaMessages: mergedMedia,
          gifMessages: localGifs,
          fileMessages: mergedFiles,
          linkMessages: mergedLinks,
          voiceMessages: mergedVoice,
        ),
      );
      setState(() {
        _mediaMessages = mergedMedia;
        _gifMessages = localGifs;
        _fileMessages = mergedFiles;
        _linkMessages = mergedLinks;
        _voiceMessages = mergedVoice;
      });
    } catch (e) {
      debugPrint('[ProfileScreen] Error loading shared content for $cid: $e');
    }
  }

  // ============================================================
  // Расчёт яркости и адаптивной палитры активной аватарки
  // ============================================================

  String? _activeAvatarCacheKey() {
    if (_avatarFile != null) return _avatarFile!.path;
    if (_avatarUrls.isNotEmpty) {
      final index = _currentAvatarIndex.clamp(0, _avatarUrls.length - 1);
      return _avatarUrls[index];
    }
    if (_avatarUrl != null && _avatarUrl!.isNotEmpty) return _avatarUrl;
    return null;
  }

  /// Обновляет `_currentAvatarIndex` и синхронно подтягивает кэшированные
  /// метрики/палитру активной аватарки (вызывается внутри `setState`).
  /// Возвращает `true`, если нужно дополнительно обновить метрики через
  /// `_updateTopLuminance()`.
  bool _applyAvatarIndexInState(int index) {
    final int clamped =
        _avatarUrls.isEmpty ? 0 : index.clamp(0, _avatarUrls.length - 1);
    final bool indexChanged = _currentAvatarIndex != clamped;
    _currentAvatarIndex = clamped;
    final String? activeKey = _activeAvatarCacheKey();
    final AvatarVisualMetrics? cachedNext =
        AvatarColorExtractor.getCachedSync(activeKey);
    final bool metricsChanged = cachedNext != null &&
        (_avatarMetrics != cachedNext ||
            (_topLuminance - cachedNext.topLuminance).abs() > 0.001);
    if (cachedNext != null) {
      _avatarMetrics = cachedNext;
      _topLuminance = cachedNext.topLuminance;
    }
    return indexChanged ||
        metricsChanged ||
        (activeKey != null && cachedNext == null);
  }

  void _setCurrentAvatarIndex(int index) {
    final int clamped =
        _avatarUrls.isEmpty ? 0 : index.clamp(0, _avatarUrls.length - 1);
    final String? nextKey = _avatarFile != null
        ? _avatarFile!.path
        : (_avatarUrls.isNotEmpty
            ? _avatarUrls[clamped]
            : (_avatarUrl != null && _avatarUrl!.isNotEmpty
                ? _avatarUrl
                : null));
    final AvatarVisualMetrics? cachedNext =
        AvatarColorExtractor.getCachedSync(nextKey);
    final bool indexChanged = _currentAvatarIndex != clamped;
    final bool metricsChanged = cachedNext != null &&
        (_avatarMetrics != cachedNext ||
            (_topLuminance - cachedNext.topLuminance).abs() > 0.001);
    if (!indexChanged && !metricsChanged) {
      if (nextKey != null && cachedNext == null) {
        unawaited(_updateTopLuminance());
      }
      return;
    }
    if (mounted) {
      setState(() {
        _applyAvatarIndexInState(clamped);
      });
    } else {
      _applyAvatarIndexInState(clamped);
    }
    unawaited(_updateTopLuminance());
  }

  void _prefetchCarouselAvatarMetrics() {
    if (_avatarUrls.length <= 1) return;
    for (final url in _avatarUrls) {
      if (url.isEmpty || AvatarColorExtractor.getCachedSync(url) != null) {
        continue;
      }
      final provider = avatarImageProvider(url, maxDecodeDimension: 32);
      if (provider != null) {
        unawaited(AvatarColorExtractor.extract(provider, cacheKey: url));
      }
    }
  }

  Future<void> _updateTopLuminance() async {
    String? avatarKey;
    ImageProvider? provider;
    if (_avatarFile != null) {
      avatarKey = _avatarFile!.path;
      provider = FileImage(_avatarFile!);
    } else if (_avatarUrls.isNotEmpty) {
      final index = _currentAvatarIndex.clamp(0, _avatarUrls.length - 1);
      avatarKey = _avatarUrls[index];
      provider = avatarImageProvider(avatarKey, maxDecodeDimension: 32);
    } else if (_avatarUrl != null && _avatarUrl!.isNotEmpty) {
      avatarKey = _avatarUrl;
      provider = avatarImageProvider(avatarKey, maxDecodeDimension: 32);
    }

    if (provider == null) {
      if (mounted && (_topLuminance != 0.5 || _avatarMetrics != null)) {
        setState(() {
          _topLuminance = 0.5;
          _avatarMetrics = null;
        });
      }
      return;
    }

    final cachedMetrics = AvatarColorExtractor.getCachedSync(avatarKey);
    if (cachedMetrics != null) {
      if (mounted &&
          (_avatarMetrics != cachedMetrics ||
              (_topLuminance - cachedMetrics.topLuminance).abs() > 0.001)) {
        setState(() {
          _avatarMetrics = cachedMetrics;
          _topLuminance = cachedMetrics.topLuminance;
        });
      }
      _prefetchCarouselAvatarMetrics();
      return;
    }

    final metrics =
        await AvatarColorExtractor.extract(provider, cacheKey: avatarKey);
    if (!mounted || metrics == null) return;
    if (_activeAvatarCacheKey() != avatarKey) return;

    if (_avatarMetrics != metrics ||
        (_topLuminance - metrics.topLuminance).abs() > 0.005) {
      setState(() {
        _avatarMetrics = metrics;
        _topLuminance = metrics.topLuminance;
      });
    }
    _prefetchCarouselAvatarMetrics();
  }

  // ============================================================
  // Текст статуса и цвет темы профиля
  // ============================================================

  String _tr(AppLocalizations l10n, String key, String fallback) {
    final val = l10n.translate(key);
    return (val.isNotEmpty && val != key) ? val : fallback;
  }

  bool get _isUserEffectivelyOnline =>
      !_peerIsBot &&
      PresenceStore.instance.isEffectivelyOnline(
        widget.userId,
        fallback: _isOnline,
      );

  String _getStatusText(AppLocalizations l10n) {
    if (_isSelf) {
      return WebSocketService().isConnectedNotifier.value
          ? _tr(l10n, 'profile_online', 'в сети')
          : _tr(l10n, 'chat_status_connecting', 'подключение...');
    }
    if (_isSystem) {
      return _tr(l10n, 'system_notifications_subtitle', 'Служебный чат');
    }
    if (_isGroup) {
      final count = _memberCount > 0 ? _memberCount : _members.length;
      final onlineCount = WebSocketService().isConnectedNotifier.value
          ? _members
              .where(
                (m) =>
                    !m.isBot &&
                    PresenceStore.instance.isEffectivelyOnline(
                      m.userId,
                      fallback: m.isOnline,
                    ),
              )
              .length
          : 0;
      final base = '$count ${_tr(l10n, 'group_info_members', 'участников')}';
      if (onlineCount > 0) {
        return '$base, $onlineCount ${_tr(l10n, 'profile_online', 'в сети')}';
      }
      return base;
    }
    if (_isChannel) {
      final count = _memberCount > 0 ? _memberCount : _members.length;
      final tmpl = _tr(l10n, 'chat_status_subscribers_count', '{count} подписчиков');
      return tmpl.replaceAll('{count}', count.toString());
    }
    return PresenceFormatter.format(
      context,
      isOnline: _isUserEffectivelyOnline,
      lastSeen: _lastSeen,
      lastSeenStatus: _lastSeenStatus,
      isBot: _peerIsBot,
    );
  }

  ProfileColorPreset? _getActiveColorPreset(ProfileThemeProvider profileTheme) {
    if (_isSelf && profileTheme.hasCustomColor) {
      return profileTheme.currentPreset;
    }
    if (_isUser && _peerColorPreset != null) {
      return _peerColorPreset;
    }
    return null;
  }

  Color _getStatusColor(
    BuildContext context,
    ProfileColorPreset? activePreset,
    Color fallbackColor,
  ) {
    if (activePreset != null) {
      return activePreset.statusColor;
    }
    final palette = context.theav;
    if (_isUser && _isUserEffectivelyOnline) {
      return palette.onlineIndicator;
    }
    return palette.subtext;
  }

  // ============================================================
  // Динамические круглые кнопки быстрых действий (3–5 кнопок, iconoir)
  // ============================================================

  List<ProfileActionButtonItem> _buildQuickActionButtons(
    BuildContext context,
    AppLocalizations l10n,
  ) {
    if (_isSelf) {
      return [
        ProfileActionButtonItem(
          iconBuilder: (color, size) =>
              iconoir.Camera(color: color, width: size, height: size),
          label: _tr(l10n, 'profile_choose_photo', 'Фото'),
          onTap: _pickImage,
        ),
        ProfileActionButtonItem(
          iconBuilder: (color, size) =>
              iconoir.EditPencil(color: color, width: size, height: size),
          label: _tr(l10n, 'profile_edit_btn', 'Изменить'),
          onTap: _openEditProfile,
        ),
        ProfileActionButtonItem(
          iconBuilder: (color, size) =>
              iconoir.Palette(color: color, width: size, height: size),
          label: _tr(l10n, 'profile_menu_change_color', 'Цвет'),
          onTap: _openColorSettings,
        ),
      ];
    }

    if (_isSystem) {
      return [
        ProfileActionButtonItem(
          iconBuilder: (color, size) =>
              iconoir.ChatBubble(color: color, width: size, height: size),
          label: _tr(l10n, 'chat_title', 'Чат'),
          onTap: () => Navigator.maybePop(context),
        ),
        ProfileActionButtonItem(
          iconBuilder: (color, size) => _isMuted
              ? iconoir.BellOff(color: color, width: size, height: size)
              : iconoir.Bell(color: color, width: size, height: size),
          label: _tr(l10n, _isMuted ? 'chat_unmute' : 'chat_mute', 'Звук'),
          onTap: _toggleMute,
        ),
        ProfileActionButtonItem(
          iconBuilder: (color, size) =>
              iconoir.Search(color: color, width: size, height: size),
          label: _tr(l10n, 'search', 'Поиск'),
          onTap: _handleSearchInChat,
        ),
        if (_resolvedChatId != null && _resolvedChatId!.isNotEmpty)
          ProfileActionButtonItem(
            iconBuilder: (color, size) =>
                iconoir.Palette(color: color, width: size, height: size),
            label: 'Оформление',
            onTap: () => unawaited(
              showChatAppearanceSheet(
                context,
                chatId: _resolvedChatId!,
                canApplyForBoth: false,
              ),
            ),
          ),
      ];
    }

    if (_isUser) {
      if (_peerIsBot) {
        final appUrl = _botInfo?.effectiveWebAppUrl;
        final isMenuWebApp = _botInfo?.menuButton.isWebApp ?? false;
        return [
          ProfileActionButtonItem(
            iconBuilder: (color, size) =>
                iconoir.ChatBubble(color: color, width: size, height: size),
            label: _tr(l10n, 'chat_title', 'Чат'),
            onTap: _openOrReturnToChat,
          ),
          if (appUrl != null && appUrl.isNotEmpty)
            ProfileActionButtonItem(
              iconBuilder: (color, size) =>
                  iconoir.AppWindow(color: color, width: size, height: size),
              label: (isMenuWebApp && _botInfo!.menuButton.text.isNotEmpty)
                  ? _botInfo!.menuButton.text
                  : 'Приложение',
              onTap: () => _openBotAppFromProfile(
                url: appUrl,
                mode: isMenuWebApp ? 'menu' : 'main',
              ),
            ),
          ProfileActionButtonItem(
            iconBuilder: (color, size) => _isMuted
                ? iconoir.BellOff(color: color, width: size, height: size)
                : iconoir.Bell(color: color, width: size, height: size),
            label: _tr(l10n, _isMuted ? 'chat_unmute' : 'chat_mute', 'Звук'),
            onTap: _toggleMute,
          ),
          ProfileActionButtonItem(
            iconBuilder: (color, size) =>
                iconoir.Search(color: color, width: size, height: size),
            label: _tr(l10n, 'search', 'Поиск'),
            onTap: _handleSearchInChat,
          ),
        ];
      }
      return [
        ProfileActionButtonItem(
          iconBuilder: (color, size) =>
              iconoir.ChatBubble(color: color, width: size, height: size),
          label: _tr(l10n, 'chat_title', 'Чат'),
          onTap: _openOrReturnToChat,
        ),
        ProfileActionButtonItem(
          iconBuilder: (color, size) =>
              iconoir.Phone(color: color, width: size, height: size),
          label: _tr(l10n, 'call', 'Звонок'),
          onTap: widget.onVoiceCall ?? () => _startDirectCall(isVideo: false),
        ),
        ProfileActionButtonItem(
          iconBuilder: (color, size) =>
              iconoir.VideoCamera(color: color, width: size, height: size),
          label: _tr(l10n, 'video', 'Видео'),
          onTap: widget.onVideoCall ?? () => _startDirectCall(isVideo: true),
        ),
        ProfileActionButtonItem(
          iconBuilder: (color, size) => _isMuted
              ? iconoir.BellOff(color: color, width: size, height: size)
              : iconoir.Bell(color: color, width: size, height: size),
          label: _tr(l10n, _isMuted ? 'chat_unmute' : 'chat_mute', 'Звук'),
          onTap: _toggleMute,
        ),
      ];
    }

    if (_isGroup) {
      return [
        ProfileActionButtonItem(
          iconBuilder: (color, size) =>
              iconoir.ChatBubble(color: color, width: size, height: size),
          label: _tr(l10n, 'chat_title', 'Чат'),
          onTap: () => Navigator.maybePop(context),
        ),
        ProfileActionButtonItem(
          iconBuilder: (color, size) => _isMuted
              ? iconoir.BellOff(color: color, width: size, height: size)
              : iconoir.Bell(color: color, width: size, height: size),
          label: _tr(l10n, _isMuted ? 'chat_unmute' : 'chat_mute', 'Звук'),
          onTap: _toggleMute,
        ),
        ProfileActionButtonItem(
          iconBuilder: (color, size) =>
              iconoir.Search(color: color, width: size, height: size),
          label: _tr(l10n, 'search', 'Поиск'),
          onTap: _handleSearchInChat,
        ),
        if (_canAddGroupMembers)
          ProfileActionButtonItem(
            iconBuilder: (color, size) =>
                iconoir.UserPlus(color: color, width: size, height: size),
            label: _tr(l10n, 'group_add_members', 'Добавить'),
            onTap: _showAddMemberDialog,
          ),
        if (_canEditGroupOrChannelAvatar)
          ProfileActionButtonItem(
            iconBuilder: (color, size) =>
                iconoir.Camera(color: color, width: size, height: size),
            label: _tr(l10n, 'profile_choose_photo', 'Фото'),
            onTap: _pickGroupOrChannelAvatar,
          ),
        if (_canEditGroupOrChannel)
          ProfileActionButtonItem(
            iconBuilder: (color, size) =>
                iconoir.EditPencil(color: color, width: size, height: size),
            label: _tr(l10n, 'profile_edit_btn', 'Изменить'),
            onTap: _openEditGroupOrChannel,
          ),
      ];
    }

    // Channel (4–5 кнопок)
    return [
      ProfileActionButtonItem(
        iconBuilder: (color, size) =>
            iconoir.ChatBubble(color: color, width: size, height: size),
        label: _tr(l10n, 'channel', 'Канал'),
        onTap: () => Navigator.maybePop(context),
      ),
      ProfileActionButtonItem(
        iconBuilder: (color, size) => _isMuted
            ? iconoir.BellOff(color: color, width: size, height: size)
            : iconoir.Bell(color: color, width: size, height: size),
        label: _tr(l10n, _isMuted ? 'chat_unmute' : 'chat_mute', 'Звук'),
        onTap: _toggleMute,
      ),
      ProfileActionButtonItem(
        iconBuilder: (color, size) =>
            iconoir.Search(color: color, width: size, height: size),
        label: _tr(l10n, 'search', 'Поиск'),
        onTap: _handleSearchInChat,
      ),
      ProfileActionButtonItem(
        iconBuilder: (color, size) =>
            iconoir.ShareIos(color: color, width: size, height: size),
        label: _tr(l10n, 'share', 'Поделиться'),
        onTap: _copyProfileLink,
      ),
      if (_canEditGroupOrChannelAvatar)
        ProfileActionButtonItem(
          iconBuilder: (color, size) =>
              iconoir.Camera(color: color, width: size, height: size),
          label: _tr(l10n, 'profile_choose_photo', 'Фото'),
          onTap: _pickGroupOrChannelAvatar,
        ),
      if (_canEditGroupOrChannel)
        ProfileActionButtonItem(
          iconBuilder: (color, size) =>
              iconoir.EditPencil(color: color, width: size, height: size),
          label: _tr(l10n, 'profile_edit_btn', 'Изменить'),
          onTap: _openEditGroupOrChannel,
        ),
    ];
  }

  // ============================================================
  // Список вкладок (разделов) для текущего типа профиля
  // ============================================================

  List<ProfileSectionItem> _buildSections(AppLocalizations l10n) {
    final mediaItem = ProfileSectionItem(
      type: ProfileSectionType.media,
      label: _tr(l10n, 'profile_tab_media', 'Медиа'),
      count: _mediaMessages.length,
    );
    final gifsItem = _gifMessages.isNotEmpty
        ? ProfileSectionItem(
            type: ProfileSectionType.gifs,
            label: _tr(l10n, 'profile_tab_gifs', 'GIF'),
            count: _gifMessages.length,
          )
        : null;
    final filesItem = ProfileSectionItem(
      type: ProfileSectionType.files,
      label: _tr(l10n, 'profile_tab_files', 'Файлы'),
      count: _fileMessages.length,
    );
    final linksItem = ProfileSectionItem(
      type: ProfileSectionType.links,
      label: _tr(l10n, 'profile_tab_links', 'Ссылки'),
      count: _linkMessages.length,
    );
    final voiceItem = ProfileSectionItem(
      type: ProfileSectionType.voice,
      label: _tr(l10n, 'profile_tab_voice', 'Голосовые'),
      count: _voiceMessages.length,
    );
    final giftsItem = ProfileSectionItem(
      type: ProfileSectionType.gifts,
      label: _tr(l10n, 'profile_tab_gifts', 'Подарки'),
      count: 0,
    );
    final wallItem = ProfileSectionItem(
      type: ProfileSectionType.wall,
      label: _tr(l10n, 'profile_tab_wall', 'Стена'),
      count: 0,
    );

    if (_isGroup) {
      return [
        ProfileSectionItem(
          type: ProfileSectionType.members,
          label: _tr(l10n, 'group_info_members_section', 'Участники'),
          count: _members.isNotEmpty ? _members.length : _memberCount,
        ),
        giftsItem,
        mediaItem,
        if (gifsItem != null) gifsItem,
        filesItem,
        linksItem,
        voiceItem,
      ];
    }

    if (_isChannel) {
      return [
        giftsItem,
        mediaItem,
        if (gifsItem != null) gifsItem,
        filesItem,
        linksItem,
        voiceItem,
      ];
    }

    if (_isSystem) {
      return [
        mediaItem,
        if (gifsItem != null) gifsItem,
        filesItem,
        linksItem,
        voiceItem,
      ];
    }

    // Self & Peer User
    return [
      wallItem,
      giftsItem,
      mediaItem,
      if (gifsItem != null) gifsItem,
      filesItem,
      linksItem,
      voiceItem,
      if (!_isSelf)
        ProfileSectionItem(
          type: ProfileSectionType.commonGroups,
          label: 'Общие группы',
          count: _commonGroups.length,
        ),
    ];
  }

  void _selectSection(int index) {
    if (_selectedSectionIndex == index) return;
    setState(() {
      _selectedSectionIndex = index;
    });
  }

  // ============================================================
  // Действия профиля и меню
  // ============================================================

  void _showToast(String message, {Widget? iconWidget}) {
    if (!mounted) return;
    GlassToastService().show(
      context,
      message,
      iconWidget: iconWidget,
      duration: const Duration(seconds: 2),
    );
  }

  void _pushOrOpenChatInWorkspace({
    required String chatId,
    required String chatType,
    required String title,
    String? avatarUrl,
    String? otherUserId,
    bool? otherUserOnline,
    String? initialMessageId,
    required Widget Function(BuildContext) builder,
  }) {
    final tiling = TilingLayoutController.instance;
    final tileId = TileViewportScope.maybeTileIdOf(context);
    if (tiling.isWorkspaceMounted &&
        (tileId == TilingLayoutController.kLeftTileId || tileId == null)) {
      tiling.openChatInActiveTile(
        chatId: chatId,
        chatType: chatType,
        title: title,
        avatarUrl: avatarUrl,
        otherUserId: otherUserId,
        otherUserOnline: otherUserOnline,
        initialMessageId: initialMessageId,
      );
      return;
    }
    Navigator.push(
      context,
      SwipeBackPageRoute(builder: builder),
    );
  }

  Future<void> _openOrReturnToChat() async {
    HapticUtils.tap();
    if (widget.chatId != null && widget.chatId!.isNotEmpty) {
      Navigator.maybePop(context);
      return;
    }
    if (_resolvedChatId != null && _resolvedChatId!.isNotEmpty) {
      final cid = _resolvedChatId!;
      _pushOrOpenChatInWorkspace(
        chatId: cid,
        chatType: 'private',
        title: _getDisplayName(),
        avatarUrl: _avatarUrl,
        otherUserId: widget.userId,
        otherUserOnline: _isOnline,
        builder: (_) => PrivateChatScreen(
          chatId: cid,
          otherUserId: widget.userId,
          otherUserName: _getDisplayName(),
          otherUserAvatar: _avatarUrl,
          otherUserOnline: _isOnline,
          otherUserLastSeen: _lastSeen,
          otherUserLastSeenStatus: _lastSeenStatus,
        ),
      );
      return;
    }
    if (widget.userId != null && widget.userId!.isNotEmpty) {
      final res = await ChatService.createChat(
        chatType: 'private',
        participantIds: [widget.userId!],
      );
      if (res['success'] == true && res['chat'] is Chat && mounted) {
        final cid = (res['chat'] as Chat).id;
        _resolvedChatId = cid;
        _pushOrOpenChatInWorkspace(
          chatId: cid,
          chatType: 'private',
          title: _getDisplayName(),
          avatarUrl: _avatarUrl,
          otherUserId: widget.userId,
          otherUserOnline: _isOnline,
          builder: (_) => PrivateChatScreen(
            chatId: cid,
            otherUserId: widget.userId,
            otherUserName: _getDisplayName(),
            otherUserAvatar: _avatarUrl,
            otherUserOnline: _isOnline,
            otherUserLastSeen: _lastSeen,
            otherUserLastSeenStatus: _lastSeenStatus,
          ),
        );
      }
    }
  }

  Future<void> _startDirectCall({required bool isVideo}) async {
    HapticUtils.tap();
    String? cid = widget.chatId ?? _resolvedChatId;
    if ((cid == null || cid.isEmpty) &&
        widget.userId != null &&
        widget.userId!.isNotEmpty) {
      final res = await ChatService.createChat(
        chatType: 'private',
        participantIds: [widget.userId!],
      );
      if (res['success'] == true && res['chat'] is Chat) {
        cid = (res['chat'] as Chat).id;
        _resolvedChatId = cid;
      }
    }
    if (!mounted || cid == null || cid.isEmpty) return;
    Navigator.of(context, rootNavigator: true).pushNamed(
      isVideo ? '/video-call' : '/voice-call',
      arguments: {
        'chatId': cid,
        'userId': widget.userId,
        'userName': _getDisplayName(),
        'avatarUrl': _avatarUrl,
        'isVideo': isVideo,
      },
    );
  }

  void _toggleMute() {
    HapticUtils.selection();
    final cid = _resolvedChatId;
    if (cid != null && cid.isNotEmpty) {
      ChatActionsHelper.toggleMute(
        chatId: cid,
        currentMuted: _isMuted,
        onMuteChanged: (val) async {
          if (mounted) {
            setState(() => _isMuted = val);
          }
          widget.onUpdate?.call();
        },
      );
    } else {
      setState(() => _isMuted = !_isMuted);
      widget.onUpdate?.call();
    }
  }

  Future<void> _openChatNotificationSettings() async {
    final cid = _resolvedChatId;
    if (cid == null || cid.isEmpty) return;
    HapticUtils.tap();
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ChatNotificationSettingsScreen(
          chatId: cid,
          chatName: _getDisplayName(),
          isGroup: _isGroup,
          isChannel: _isChannel,
          isSystem: _isSystem,
        ),
      ),
    );
    if (mounted) {
      await _loadMuteAndBlockState();
      widget.onUpdate?.call();
    }
  }

  void _handleSearchInChat() {
    HapticUtils.tap();
    final cid = widget.chatId ?? _resolvedChatId;
    if (cid != null && cid.isNotEmpty) {
      ChatActionsHelper.openSearch(
        context: context,
        chatId: cid,
        chatName: _getDisplayName(),
        onMessageSelected: (msgId) {
          if (mounted && Navigator.of(context).canPop()) {
            Navigator.of(context).pop();
          }
          widget.onJumpToMessageId?.call(msgId);
        },
      );
      return;
    }
    if (widget.onSearchInChat != null) {
      final callback = widget.onSearchInChat!;
      Navigator.of(context).pop();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        callback();
      });
    }
  }

  Future<void> _handleClearHistory() async {
    if (_isChannel &&
        !(_myRole == 'owner' ||
            (_myRole == 'admin' &&
                (_myAdminPermissions?.canDeleteMessages ?? false)))) {
      return;
    }
    final cid = _resolvedChatId;
    if (cid == null || cid.isEmpty) return;
    await ChatActionsHelper.showClearHistoryDialog(
      context: context,
      chatId: cid,
      onHistoryCleared: () {
        if (mounted) {
          setState(() {
            _mediaMessages.clear();
            _gifMessages.clear();
            _fileMessages.clear();
            _linkMessages.clear();
            _voiceMessages.clear();
          });
        }
      },
    );
  }

  Future<void> _handleBlockToggle() async {
    final uid = widget.userId;
    if (uid == null || uid.isEmpty) return;
    HapticUtils.tap();
    final l10n = context.l10n;
    try {
      final token = await AuthService.getToken();
      if (token == null) return;
      if (_isBlocked) {
        await _sharedSecurityDio.delete(
          '${AppConfig.baseUrl}/api/security/blocked/$uid',
          options: Options(headers: {'Authorization': 'Bearer $token'}),
        );
        if (mounted) {
          setState(() => _isBlocked = false);
          _showToast(_tr(l10n, 'profile_user_unblocked', 'Пользователь разблокирован'));
        }
      } else {
        await _sharedSecurityDio.post(
          '${AppConfig.baseUrl}/api/security/blocked',
          data: {'user_id': uid},
          options: Options(headers: {'Authorization': 'Bearer $token'}),
        );
        if (mounted) {
          setState(() => _isBlocked = true);
          _showToast(_tr(l10n, 'profile_user_blocked', 'Пользователь заблокирован'));
        }
      }
    } catch (e) {
      if (mounted) {
        _showToast(_tr(
          l10n,
          'profile_block_status_error',
          'Не удалось изменить статус блокировки',
        ));
      }
    }
  }

  Future<void> _handleDeleteOrLeaveChat() async {
    final cid = _resolvedChatId;
    if (cid == null || cid.isEmpty) return;
    final l10n = context.l10n;

    if (_isGroup || _isChannel) {
      if (_myRole == 'owner') {
        final action = await showTheavModalSheet<String>(
          context: context,
          title: _isChannel ? 'Управление каналом' : 'Управление группой',
          builder: (ctx) {
            final palette = ctx.theav;
            return SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(0, 4, 0, 20),
              child: TheavInsetGroup(
                children: [
                  TheavListRow(
                    leading: iconoir.UserCrown(
                      width: 22,
                      height: 22,
                      color: palette.primary,
                    ),
                    title: 'Передать права владельца и выйти',
                    subtitle: 'Права владельца перейдут выбранному участнику',
                    showChevron: true,
                    onTap: () => Navigator.pop(ctx, 'transfer'),
                  ),
                  TheavListRow(
                    leading: const iconoir.Trash(
                      width: 22,
                      height: 22,
                      color: Colors.redAccent,
                    ),
                    title: _isChannel
                        ? 'Удалить канал для всех'
                        : 'Удалить группу для всех',
                    subtitle: 'История и все участники будут удалены',
                    isDestructive: true,
                    onTap: () => Navigator.pop(ctx, 'delete'),
                  ),
                ],
              ),
            );
          },
        );
        if (!mounted || action == null) return;
        if (action == 'transfer') {
          await _showOwnerTransferPickerAndLeave(cid);
          return;
        }
        if (action == 'delete') {
          final confirmedDelete = await showTheavDialog<bool>(
            context: context,
            title: _isChannel
                ? 'Удалить канал для всех?'
                : 'Удалить группу для всех?',
            message: 'Это действие необратимо. Вся переписка будет удалена.',
            actions: [
              TheavDialogAction<bool>(
                label: _tr(l10n, 'profile_cancel', 'Отмена'),
                result: false,
              ),
              TheavDialogAction<bool>(
                label: _tr(l10n, 'profile_delete_action', 'Удалить'),
                result: true,
                isDestructive: true,
              ),
            ],
          );
          if (confirmedDelete != true || !mounted) return;
          try {
            final res = await ChatService.deleteChat(cid);
            if (res['success'] != true) {
              if (mounted) {
                _showToast(
                  res['message']?.toString() ??
                      _tr(
                        l10n,
                        'profile_delete_chat_error',
                        'Ошибка при удалении чата',
                      ),
                );
              }
              return;
            }
            await AppDatabase().deleteChat(cid);
            await AppDatabase().deleteMessagesForChat(cid);
            if (mounted) {
              Navigator.of(context).popUntil((route) => route.isFirst);
            }
          } catch (_) {
            if (mounted) {
              _showToast(
                _tr(
                  l10n,
                  'profile_delete_chat_error',
                  'Ошибка при удалении чата',
                ),
              );
            }
          }
        }
        return;
      }

      final confirmedLeave = await showTheavDialog<bool>(
        context: context,
        title: _isGroup
            ? _tr(l10n, 'profile_leave_group_title', 'Покинуть группу?')
            : _tr(l10n, 'profile_leave_channel_title', 'Покинуть канал?'),
        message: _tr(
          l10n,
          'profile_leave_confirm_message',
          'Вы уверены, что хотите выйти?',
        ),
        actions: [
          TheavDialogAction<bool>(
            label: _tr(l10n, 'profile_cancel', 'Отмена'),
            result: false,
          ),
          TheavDialogAction<bool>(
            label: _tr(l10n, 'profile_leave_action', 'Покинуть'),
            result: true,
            isDestructive: true,
          ),
        ],
      );
      if (confirmedLeave != true || !mounted) return;
      try {
        final res = await ChatService.leaveChatDetailed(cid);
        if (res['success'] != true) {
          if (mounted) {
            _showToast(
              res['message']?.toString() ?? 'Не удалось покинуть чат',
            );
          }
          return;
        }
        if (mounted) {
          Navigator.of(context).popUntil((route) => route.isFirst);
        }
      } catch (_) {
        if (mounted) {
          _showToast('Не удалось покинуть чат');
        }
      }
      return;
    }

    bool revoke = false;
    final peerName = _getDisplayName();

    final confirmed = await showTheavDialog<bool>(
      context: context,
      title: _tr(l10n, 'profile_delete_chat_title', 'Удалить чат?'),
      message: _tr(
        l10n,
        'profile_delete_chat_confirm_message',
        'Чат и вся переписка будут удалены.',
      ),
      content: _isUser
          ? StatefulBuilder(
              builder: (ctx, setDialogState) {
                final palette = ctx.theav;
                return GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    HapticUtils.selection();
                    setDialogState(() => revoke = !revoke);
                  },
                  child: Row(
                    children: [
                      TheavCheckCircle(
                        selected: revoke,
                        size: 20,
                        onTap: () {
                          HapticUtils.selection();
                          setDialogState(() => revoke = !revoke);
                        },
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          peerName.isNotEmpty
                              ? 'Также удалить для $peerName'
                              : 'Также удалить для собеседника',
                          style: TextStyle(
                            fontSize: 14,
                            color: palette.onSurface,
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            )
          : null,
      actions: [
        TheavDialogAction<bool>(
          label: _tr(l10n, 'profile_cancel', 'Отмена'),
          result: false,
        ),
        TheavDialogAction<bool>(
          label: _tr(l10n, 'profile_delete_action', 'Удалить'),
          result: true,
          isDestructive: true,
        ),
      ],
    );

    if (confirmed != true || !mounted) return;
    try {
      final res = await ChatService.deleteChat(
        cid,
        revoke: _isUser && revoke,
      );
      if (res['success'] != true) {
        if (mounted) {
          _showToast(
            res['message']?.toString() ??
                _tr(
                  l10n,
                  'profile_delete_chat_error',
                  'Ошибка при удалении чата',
                ),
          );
        }
        return;
      }
      await AppDatabase().deleteChat(cid);
      await AppDatabase().deleteMessagesForChat(cid);
      if (mounted) {
        Navigator.of(context).popUntil((route) => route.isFirst);
      }
    } catch (_) {
      if (mounted) {
        _showToast(_tr(l10n, 'profile_delete_chat_error', 'Ошибка при удалении чата'));
      }
    }
  }

  Future<void> _showOwnerTransferPickerAndLeave(String cid) async {
    final currentUid = _accountManager.currentAccount?.userId;
    var candidates = _resolvedParticipantsForList
        .where((p) => p.id != currentUid && !p.isBot && p.role != 'owner')
        .toList();
    if (candidates.isEmpty) {
      final page = await GroupsChannelsParityService.getMembersFiltered(
        cid,
        limit: 100,
      );
      candidates = page.members
          .where((p) => p.id != currentUid && !p.isBot && p.role != 'owner')
          .toList();
    }
    if (!mounted) return;
    if (candidates.isEmpty) {
      _showToast('В чате нет других участников для передачи прав');
      return;
    }

    final picked = await showTheavModalSheet<ChatParticipant>(
      context: context,
      title: 'Новый владелец',
      builder: (ctx) => ValueListenableBuilder<int>(
        valueListenable: ContactsService.revisionNotifier,
        builder: (_, __, ___) => ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(0, 4, 0, 20),
          children: [
            TheavInsetGroup(
              footer:
                  'После передачи прав вы автоматически покинете ${_isChannel ? 'канал' : 'группу'}.',
              children: [
                for (final member in candidates)
                  Builder(
                    builder: (_) {
                      final rawName = member.displayName.isNotEmpty
                          ? member.displayName
                          : '@${member.username}';
                      final resolvedName = ContactsService.resolvePeerName(
                        member.id,
                        rawName,
                        isBot: member.isBot,
                      );
                      final resolvedAvatar =
                          ContactsService.resolvePeerAvatarUrl(
                        member.id,
                        member.avatarUrl,
                        isBot: member.isBot,
                      );
                      return TheavListRow(
                        leading: AvatarWithStatus(
                          userId: member.id,
                          avatarUrl: resolvedAvatar,
                          name: resolvedName,
                          radius: 20,
                          isOnline: member.isOnline,
                          watchPresence: !member.isBot,
                          resolveContactOverride: !member.isBot,
                        ),
                        title: resolvedName,
                        subtitle: member.role == 'admin'
                            ? 'Администратор'
                            : 'Участник',
                        onTap: () => Navigator.pop(ctx, member),
                      );
                    },
                  ),
              ],
            ),
          ],
        ),
      ),
    );
    if (picked == null || !mounted) return;

    final pickedName = ContactsService.resolvePeerName(
      picked.id,
      picked.displayName.isNotEmpty ? picked.displayName : picked.username,
      isBot: picked.isBot,
    );
    final confirmed = await showTheavDialog<bool>(
      context: context,
      title: 'Передать права и выйти?',
      message:
          'Назначить $pickedName новым владельцем и выйти?',
      actions: const [
        TheavDialogAction<bool>(label: 'Отмена', result: false),
        TheavDialogAction<bool>(
          label: 'Передать и выйти',
          result: true,
          isDestructive: true,
        ),
      ],
    );
    if (confirmed != true || !mounted) return;

    final res = await ChatService.leaveChatDetailed(
      cid,
      newOwnerId: picked.id,
    );
    if (!mounted) return;
    if (res['success'] != true) {
      _showToast(res['message']?.toString() ?? 'Не удалось передать права');
      return;
    }
    Navigator.of(context).popUntil((route) => route.isFirst);
  }

  Future<void> _openEditGroupOrChannel() async {
    final cid = _resolvedChatId;
    if (cid == null || cid.isEmpty) return;
    HapticUtils.tap();

    final result = await Navigator.push<Map<String, dynamic>>(
      context,
      SwipeBackPageRoute(
        builder: (_) => EditGroupChannelScreen(
          chatId: cid,
          isChannel: _isChannel,
          initialName: _getDisplayName(),
          initialDescription: _bio ?? '',
          initialAvatarUrl: _avatarUrl,
          initialIsPublic: _isPublic,
          initialUsername: _usernameController.text,
          initialHistoryForNew: _historyForNew,
          initialSlowModeInterval: _slowModeInterval,
          initialSignMessages: _signMessages,
          initialShowAuthorProfiles: _showAuthorProfiles,
          initialLinkedChatId: _linkedChatId,
          initialLinkedChat: _linkedChat,
          initialDefaultPermissions: _defaultPermissions,
          initialReactionSettings: _reactionSettings,
          inviteLink: _inviteLink,
          initialHasProtectedContent: _hasProtectedContent,
          canEditAdminSettings: _canManageGroupAdminSettings,
          initialIsForum: _isForum,
          initialParticipantsHidden: _participantsHidden,
          initialAggressiveAntiSpam: _hasAggressiveAntiSpam,
        ),
      ),
    );

    if (result != null && mounted) {
      setState(() {
        if (result['name'] != null) {
          _nameController.text = result['name'].toString();
        }
        if (result['description'] != null) {
          _bio = result['description'].toString();
        }
        if (result['avatar_url'] != null) {
          final url = result['avatar_url'].toString();
          _avatarUrl = url;
          if (url.isNotEmpty && !_avatarUrls.contains(url)) {
            _avatarUrls.insert(0, url);
          }
        }
        if (result['is_public'] is bool) {
          _isPublic = result['is_public'] as bool;
        }
        if (result['username'] != null) {
          _usernameController.text = result['username'].toString();
        }
        if (result['history_for_new'] is bool) {
          _historyForNew = result['history_for_new'] as bool;
        }
        if (result['slow_mode_interval'] is int) {
          _slowModeInterval = result['slow_mode_interval'] as int;
        }
        if (result['sign_messages'] is bool) {
          _signMessages = result['sign_messages'] as bool;
        }
        if (result['show_author_profiles'] is bool) {
          _showAuthorProfiles = result['show_author_profiles'] as bool;
        }
        if (result.containsKey('linked_chat_id')) {
          final rawLinked = result['linked_chat_id']?.toString().trim() ?? '';
          _linkedChatId = rawLinked.isNotEmpty ? rawLinked : null;
        }
        if (result.containsKey('linked_chat')) {
          _linkedChat = result['linked_chat'] as LinkedChatSummary?;
        }
        if (result['default_permissions'] is GroupDefaultPermissions) {
          _defaultPermissions =
              result['default_permissions'] as GroupDefaultPermissions;
        }
        if (result['reaction_settings'] is ReactionSettings) {
          _reactionSettings = result['reaction_settings'] as ReactionSettings;
        }
        if (result['invite_link'] != null) {
          _inviteLink = result['invite_link'].toString();
        }
        if (result['is_forum'] is bool) {
          _isForum = result['is_forum'] as bool;
        }
        if (result['participants_hidden'] is bool) {
          _participantsHidden = result['participants_hidden'] as bool;
        }
        if (result['has_protected_content'] is bool) {
          _hasProtectedContent = result['has_protected_content'] as bool;
        }
        if (result['has_aggressive_anti_spam_enabled'] is bool) {
          _hasAggressiveAntiSpam =
              result['has_aggressive_anti_spam_enabled'] as bool;
        }
      });
      _syncScreenProtection();
      unawaited(_loadGroupOrChannelProfile());
      widget.onUpdate?.call();
    }
  }

  Future<void> _openDiscussionQuickSettings() async {
    final cid = _resolvedChatId;
    if (cid == null || cid.isEmpty) return;
    HapticUtils.tap();
    final res = await Navigator.push<Map<String, dynamic>>(
      context,
      SwipeBackPageRoute(
        builder: (_) => ChannelDiscussionSettingsScreen(
          channelId: cid,
          channelName: _getDisplayName(),
          currentLinkedChatId: _linkedChatId ?? _chatDetails?.linkedChatId,
          currentLinkedChat: _linkedChat ?? _chatDetails?.linkedChat,
        ),
      ),
    );
    if (res != null && mounted) {
      setState(() {
        final rawId = res['linked_chat_id']?.toString().trim() ?? '';
        _linkedChatId = rawId.isNotEmpty ? rawId : null;
        _linkedChat = res['linked_chat'] as LinkedChatSummary?;
      });
      unawaited(_loadGroupOrChannelProfile());
    }
  }

  Future<void> _openPermissionsQuickSettings() async {
    final cid = _resolvedChatId;
    if (cid == null || cid.isEmpty) return;
    HapticUtils.tap();
    final res = await Navigator.push<Map<String, dynamic>>(
      context,
      SwipeBackPageRoute(
        builder: (_) => GroupPermissionsScreen(
          chatId: cid,
          initialPermissions: _defaultPermissions,
          initialSlowMode: _slowModeInterval,
          isForum: _isForum,
          initialParticipantsHidden: _participantsHidden,
          initialAggressiveAntiSpam: _hasAggressiveAntiSpam,
        ),
      ),
    );
    if (!mounted || res == null) return;
    if (res['saved'] == true) {
      setState(() {
        if (res['default_permissions'] is GroupDefaultPermissions) {
          _defaultPermissions =
              res['default_permissions'] as GroupDefaultPermissions;
        }
        if (res['slow_mode_interval'] is int) {
          _slowModeInterval = res['slow_mode_interval'] as int;
        }
        if (res['participants_hidden'] is bool) {
          _participantsHidden = res['participants_hidden'] as bool;
        }
        if (res['has_aggressive_anti_spam_enabled'] is bool) {
          _hasAggressiveAntiSpam =
              res['has_aggressive_anti_spam_enabled'] as bool;
        }
      });
      unawaited(_loadGroupOrChannelProfile());
      widget.onUpdate?.call();
    } else if (res['members_changed'] == true) {
      unawaited(_loadGroupOrChannelProfile());
    }
  }

  Future<void> _openReactionsQuickSettings() async {
    final cid = _resolvedChatId;
    if (cid == null || cid.isEmpty) return;
    HapticUtils.tap();
    final updated = await Navigator.push<ReactionSettings>(
      context,
      SwipeBackPageRoute(
        builder: (_) => ChatReactionsSettingsScreen(
          chatId: cid,
          initialSettings: _reactionSettings,
        ),
      ),
    );
    if (updated != null && mounted) {
      setState(() => _reactionSettings = updated);
      unawaited(_loadGroupOrChannelProfile());
    }
  }

  Future<void> _openInviteLinksQuickSettings() async {
    final cid = _resolvedChatId;
    if (cid == null || cid.isEmpty) return;
    HapticUtils.tap();
    final updatedPrimary = await Navigator.push<String>(
      context,
      SwipeBackPageRoute(
        builder: (_) => InviteLinksScreen(
          chatId: cid,
          chatType: _isChannel ? 'channel' : 'group',
          primaryInviteLink: _inviteLink,
        ),
      ),
    );
    if (updatedPrimary != null && updatedPrimary != _inviteLink && mounted) {
      setState(() => _inviteLink = updatedPrimary);
      unawaited(_loadGroupOrChannelProfile());
      widget.onUpdate?.call();
    }
  }

  Future<void> _showAddMemberDialog() async {
    final cid = _resolvedChatId;
    if (cid == null || cid.isEmpty) return;
    final controller = TextEditingController();
    final l10n = context.l10n;

    final confirmed = await showTheavDialog<bool>(
      context: context,
      title: _tr(l10n, 'profile_add_member_title', 'Добавить участника'),
      content: TheavInsetGroup(
        children: [
          TheavInlineTextField(
            controller: controller,
            autofocus: true,
            placeholder: _tr(
              l10n,
              'profile_add_member_hint',
              'Введите @username или ID пользователя',
            ),
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => Navigator.of(context, rootNavigator: true).pop(true),
          ),
        ],
      ),
      actions: [
        TheavDialogAction<bool>(
          label: _tr(l10n, 'profile_cancel', 'Отмена'),
          result: false,
        ),
        TheavDialogAction<bool>(
          label: _tr(l10n, 'common_add', 'Добавить'),
          result: true,
          isPrimary: true,
        ),
      ],
    );
    final query = confirmed == true ? controller.text.trim() : '';
    Future.delayed(const Duration(milliseconds: 250), controller.dispose);

    if (query.isEmpty || !mounted) return;
    try {
      String targetUserId = query.replaceFirst('@', '');

      // Если введён username — ищем пользователя через единый поиск
      final foundUsers = await SearchService.searchUsers(query: targetUserId);
      if (foundUsers.isNotEmpty) {
        final exact = foundUsers.where(
          (u) =>
              u.username.toLowerCase() == targetUserId.toLowerCase() ||
              u.id == targetUserId,
        );
        targetUserId = exact.isNotEmpty ? exact.first.id : foundUsers.first.id;
      }

      final addRes = await GroupsChannelsParityService.addMembersDetailed(
        cid,
        [targetUserId],
      );
      if (!mounted) return;

      if (addRes.skippedPrivacyUserIds.isNotEmpty) {
        final copyInvite = await showTheavDialog<bool>(
          context: context,
          title: 'Приглашение по ссылке',
          message:
              'Настройки конфиденциальности этого пользователя не позволяют добавить его в чат напрямую. Вы можете отправить пригласительную ссылку.',
          actions: [
            const TheavDialogAction<bool>(label: 'Закрыть', result: false),
            TheavDialogAction<bool>(
              label: _inviteLink.isNotEmpty
                  ? 'Скопировать ссылку'
                  : 'Открыть ссылки',
              result: true,
              isPrimary: true,
            ),
          ],
        );
        if (copyInvite == true && mounted) {
          if (_inviteLink.isNotEmpty) {
            await Clipboard.setData(ClipboardData(text: _inviteLink));
            _showToast('Пригласительная ссылка скопирована');
          } else {
            await _openInviteLinksQuickSettings();
          }
        }
        if (addRes.addedUserIds.isNotEmpty) {
          await _loadGroupOrChannelProfile();
        }
        return;
      }

      if (!addRes.success) {
        _showToast(
          addRes.message ??
              _tr(
                l10n,
                'profile_member_add_error',
                'Не удалось добавить участника',
              ),
        );
        return;
      }

      await _loadGroupOrChannelProfile();
      if (mounted) {
        _showToast(_tr(l10n, 'profile_member_added', 'Участник добавлен'));
      }
    } catch (_) {
      if (mounted) {
        _showToast(
            _tr(l10n, 'profile_member_add_error', 'Не удалось добавить участника'));
      }
    }
  }

  Future<void> _handleToggleMemberRole(ProfileMemberItem member) async {
    final cid = _resolvedChatId;
    if (cid == null || cid.isEmpty) return;
    final newRole = member.role == 'admin' ? 'member' : 'admin';
    final l10n = context.l10n;
    try {
      final token = await AuthService.getToken();
      final dio = Dio();
      await dio.put(
        '${AppConfig.baseUrl}/api/chats/$cid/members/${member.userId}/role',
        data: {'role': newRole},
        options: Options(headers: {'Authorization': 'Bearer $token'}),
      );
      await _loadGroupOrChannelProfile();
      if (mounted) {
        _showToast(newRole == 'admin'
            ? _tr(l10n, 'profile_member_promoted_admin', 'Назначен администратором')
            : _tr(
                l10n,
                'profile_member_demoted_admin',
                'Права администратора сняты',
              ));
      }
    } catch (_) {
      if (mounted) {
        _showToast(_tr(l10n, 'profile_member_role_error', 'Не удалось изменить роль'));
      }
    }
  }

  Future<void> _handleRemoveMember(ProfileMemberItem member) async {
    final cid = _resolvedChatId;
    if (cid == null || cid.isEmpty) return;
    final l10n = context.l10n;
    try {
      final token = await AuthService.getToken();
      final dio = Dio();
      await dio.delete(
        '${AppConfig.baseUrl}/api/chats/$cid/members/${member.userId}',
        options: Options(headers: {'Authorization': 'Bearer $token'}),
      );
      setState(() {
        _members.removeWhere((m) => m.userId == member.userId);
        _participants.removeWhere((p) => p.id == member.userId);
        if (_memberCount > 0) _memberCount--;
      });
      if (mounted) {
        final tmpl = _tr(
          l10n,
          'profile_member_removed',
          '{name} удалён(а) из чата',
        );
        final resolvedName = ContactsService.resolvePeerName(
          member.userId,
          member.displayName,
          isBot: member.isBot,
        );
        _showToast(tmpl.replaceAll('{name}', resolvedName));
      }
    } catch (_) {
      if (mounted) {
        _showToast(
            _tr(l10n, 'profile_member_remove_error', 'Не удалось удалить участника'));
      }
    }
  }

  Future<void> _openMemberAdminRights(ChatParticipant participant) async {
    final cid = _resolvedChatId;
    if (cid == null || cid.isEmpty) return;
    HapticUtils.tap();
    final currentUid = _accountManager.currentAccount?.userId;
    final callerPerms =
        _myRole == 'owner' ? const AdminRights.all() : _myAdminPermissions;
    final callerCanEdit = AdminRightsScreen.canCallerEditTarget(
      target: participant,
      callerUserId: currentUid,
      callerRole: _myRole,
      callerPermissions: callerPerms,
    );
    final changed = await Navigator.push<bool>(
      context,
      SwipeBackPageRoute(
        builder: (_) => AdminRightsScreen(
          chatId: cid,
          chatType: _isChannel ? 'channel' : 'group',
          participant: participant,
          isOwnerCaller: _myRole == 'owner',
          callerCanEdit: callerCanEdit,
          callerPermissions: callerPerms,
        ),
      ),
    );
    if (changed == true && mounted) {
      await _loadGroupOrChannelProfile();
    }
  }

  Future<void> _confirmBanMember(ChatParticipant participant) async {
    final cid = _resolvedChatId;
    if (cid == null || cid.isEmpty) return;
    final rawTargetName = participant.displayName.isNotEmpty
        ? participant.displayName
        : '@${participant.username}';
    final targetName = ContactsService.resolvePeerName(
      participant.id,
      rawTargetName,
      isBot: participant.isBot,
    );

    final confirmed = await showTheavDialog<bool>(
      context: context,
      title: 'Заблокировать в чате?',
      message: '$targetName будет удалён(а) и не сможет снова вступить в этот чат.',
      actions: const [
        TheavDialogAction<bool>(label: 'Отмена', result: false),
        TheavDialogAction<bool>(
          label: 'Заблокировать',
          result: true,
          isDestructive: true,
        ),
      ],
    );
    if (confirmed != true || !mounted) return;

    HapticUtils.tap();
    final ok = await ChatService.banChatMember(
      chatId: cid,
      userId: participant.id,
    );
    if (!mounted) return;
    if (ok) {
      setState(() {
        _participants.removeWhere((p) => p.id == participant.id);
        _members.removeWhere((m) => m.userId == participant.id);
        if (_memberCount > 0) _memberCount--;
      });
      _showToast('$targetName заблокирован(а)');
    } else {
      _showToast('Не удалось заблокировать пользователя');
    }
  }

  Future<void> _showRestrictMemberSheet(ChatParticipant participant) async {
    final cid = _resolvedChatId;
    if (cid == null || cid.isEmpty) return;
    final palette = context.theav;

    var current = participant.memberRestrictions ??
        MemberRestrictions(
          canSendMessages: _defaultPermissions.canSendMessages,
          canSendMedia: _defaultPermissions.canSendMedia,
          canSendStickersGifs: _defaultPermissions.canSendStickersGifs,
          canSendPolls: _defaultPermissions.canSendPolls,
          canPinMessages: _defaultPermissions.canPinMessages,
          canInviteUsers: _defaultPermissions.canInviteUsers,
          canChangeInfo: _defaultPermissions.canChangeInfo,
        );
    Duration? duration;
    var saving = false;

    final durations = <({String label, Duration? value})>[
      (label: 'Навсегда', value: null),
      (label: '1 час', value: const Duration(hours: 1)),
      (label: '1 день', value: const Duration(days: 1)),
      (label: '1 неделя', value: const Duration(days: 7)),
      (label: '1 месяц', value: const Duration(days: 30)),
    ];

    final resolvedParticipantName = ContactsService.resolvePeerName(
      participant.id,
      participant.displayName.isNotEmpty
          ? participant.displayName
          : '@${participant.username}',
      isBot: participant.isBot,
    );
    final saved = await showTheavModalSheet<bool>(
      context: context,
      title: 'Ограничить: $resolvedParticipantName',
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TheavInsetGroup(
                children: [
                  _buildRestrictionSwitch(
                    'Отправка сообщений',
                    current.canSendMessages,
                    palette.primary,
                    (v) => setSheetState(
                      () => current = current.copyWith(canSendMessages: v),
                    ),
                  ),
                  _buildRestrictionSwitch(
                    'Отправка медиа',
                    current.canSendMedia,
                    palette.primary,
                    (v) => setSheetState(
                      () => current = current.copyWith(canSendMedia: v),
                    ),
                  ),
                  _buildRestrictionSwitch(
                    'Стикеры и GIF',
                    current.canSendStickersGifs,
                    palette.primary,
                    (v) => setSheetState(
                      () => current = current.copyWith(canSendStickersGifs: v),
                    ),
                  ),
                  _buildRestrictionSwitch(
                    'Опросы',
                    current.canSendPolls,
                    palette.primary,
                    (v) => setSheetState(
                      () => current = current.copyWith(canSendPolls: v),
                    ),
                  ),
                  _buildRestrictionSwitch(
                    'Добавление участников',
                    current.canInviteUsers,
                    palette.primary,
                    (v) => setSheetState(
                      () => current = current.copyWith(canInviteUsers: v),
                    ),
                  ),
                  _buildRestrictionSwitch(
                    'Закрепление сообщений',
                    current.canPinMessages,
                    palette.primary,
                    (v) => setSheetState(
                      () => current = current.copyWith(canPinMessages: v),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Text(
                  'СРОК ОГРАНИЧЕНИЯ',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: palette.subtext,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final opt in durations)
                    TheavFloatingPillButton(
                      height: 36,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      label: opt.label,
                      isPrimary: duration == opt.value,
                      onTap: () => setSheetState(() => duration = opt.value),
                    ),
                ],
              ),
              const SizedBox(height: 18),
              TheavFloatingPillButton(
                isPrimary: true,
                enabled: !saving,
                label: saving ? 'Сохранение...' : 'Сохранить ограничения',
                onTap: () async {
                  setSheetState(() => saving = true);
                  final until = duration != null
                      ? DateTime.now().add(duration!)
                      : null;
                  final ok = await ChatService.updateMemberRestrictions(
                    chatId: cid,
                    userId: participant.id,
                    restrictions: current,
                    restrictedUntil: until,
                  );
                  if (ctx.mounted) Navigator.pop(ctx, ok);
                },
              ),
            ],
          ),
        ),
      ),
    );

    if (saved == true && mounted) {
      _showToast('Ограничения обновлены');
      await _loadGroupOrChannelProfile();
    }
  }

  Widget _buildRestrictionSwitch(
    String title,
    bool value,
    Color accentColor,
    ValueChanged<bool> onChanged,
  ) {
    return TheavListRow(
      title: title,
      trailing: TheavSwitch(
        value: value,
        activeColor: accentColor,
        onChanged: onChanged,
      ),
      onTap: () => onChanged(!value),
    );
  }

  Widget _wrapQuickSettingsCardSurface(
    BuildContext context, {
    required Widget child,
    required bool isGlass,
    required bool isLite,
    required bool effectiveDark,
  }) {
    final glassProvider = isGlass ? LiquidGlassProvider.maybeOf(context) : null;
    if (isGlass && glassProvider != null) {
      final glassStyle = glassProvider.createStyle(
        context: context,
        isDarkOverride: effectiveDark,
        isLiteOverride: isLite,
        color: effectiveDark
            ? const Color(0x33202025)
            : const Color(0x66FFFFFF),
        refractionIndex: 1.15,
        refractionWidth: 22.0,
        shape: const LiquidGlassShape.continuousRoundedRectangle(
          cornerRadius: 24,
        ),
      );
      return LiquidGlassLens(
        style: glassStyle,
        child: Container(
          decoration: effectiveDark
              ? null
              : BoxDecoration(
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(
                    color: Colors.black.withValues(alpha: 0.08),
                    width: 0.5,
                  ),
                ),
          child: Material(type: MaterialType.transparency, child: child),
        ),
      );
    }

    final mat = ProfileMaterialStyle.of(context);
    return ClipRRect(
      borderRadius: BorderRadius.circular(22),
      child: mat.wrapBlur(
        sigma: 14.0,
        child: Container(
          decoration: BoxDecoration(
            color: mat.panelFill,
            borderRadius: BorderRadius.circular(22),
            border: Border.all(
              color: mat.borderColor,
              width: 0.5,
            ),
          ),
          child: Material(type: MaterialType.transparency, child: child),
        ),
      ),
    );
  }

  Widget _buildGroupAdminQuickSettingsCard(
    BuildContext context, {
    required bool isGlass,
    required bool isLite,
    required bool isDark,
    required bool hasColoredTheme,
  }) {
    final effectiveDark = isDark || hasColoredTheme;
    final palette = context.theav;
    final glassProvider = isGlass ? LiquidGlassProvider.maybeOf(context) : null;
    final bool useGlass = isGlass && glassProvider != null;
    final ProfileMaterialStyle? mat =
        useGlass ? null : ProfileMaterialStyle.of(context);
    final textColor = mat?.foreground ??
        (effectiveDark ? Colors.white : palette.onSurface);
    final subColor = mat?.subtext ??
        (effectiveDark ? Colors.white.withValues(alpha: 0.65) : palette.subtext);
    final accentColor = mat?.primary ??
        (effectiveDark ? const Color(0xFF64B5F6) : palette.primary);
    final dividerColor = mat?.borderColor ??
        (effectiveDark
            ? Colors.white.withValues(alpha: 0.08)
            : palette.divider);

    final permChecks = <bool>[
      _defaultPermissions.canSendMessages,
      _defaultPermissions.canSendMedia,
      _defaultPermissions.canSendPhotos,
      _defaultPermissions.canSendVideos,
      _defaultPermissions.canSendMusic,
      _defaultPermissions.canSendFiles,
      _defaultPermissions.canSendVoiceNotes,
      _defaultPermissions.canSendVideoNotes,
      _defaultPermissions.canSendStickersGifs,
      _defaultPermissions.canSendPolls,
      _defaultPermissions.canAddWebPagePreviews,
      _defaultPermissions.canInviteUsers,
      _defaultPermissions.canPinMessages,
      _defaultPermissions.canChangeInfo,
      if (_isForum) _defaultPermissions.canManageTopics,
    ];
    final int enabledPermsCount = permChecks.where((e) => e).length;
    final int totalPermsCount = permChecks.length;

    final reactionsLabel = _reactionSettings.isNone
        ? 'Выкл'
        : (_reactionSettings.isSelected
            ? 'Выбрано ${_reactionSettings.allowedReactions.length}'
            : 'Все');

    final rows = <Widget>[
      if (_isChannel)
        _buildQuickSettingRow(
          icon: iconoir.ChatLines(width: 20, height: 20, color: accentColor),
          title: 'Обсуждение',
          trailingText: _linkedChat?.name.isNotEmpty == true
              ? _linkedChat!.name
              : ((_linkedChatId ?? '').isNotEmpty
                  ? 'Группа #$_linkedChatId'
                  : 'Добавить группу'),
          accentColor: accentColor,
          textColor: textColor,
          subColor: subColor,
          onTap: _openDiscussionQuickSettings,
        ),
      if (_isGroup)
        _buildQuickSettingRow(
          icon: iconoir.Lock(width: 20, height: 20, color: accentColor),
          title: 'Разрешения',
          trailingText: '$enabledPermsCount/$totalPermsCount',
          accentColor: accentColor,
          textColor: textColor,
          subColor: subColor,
          onTap: _openPermissionsQuickSettings,
        ),
      _buildQuickSettingRow(
        icon: iconoir.Heart(width: 20, height: 20, color: accentColor),
        title: 'Реакции',
        trailingText: reactionsLabel,
        accentColor: accentColor,
        textColor: textColor,
        subColor: subColor,
        onTap: _openReactionsQuickSettings,
      ),
      _buildQuickSettingRow(
        icon: iconoir.Link(width: 20, height: 20, color: accentColor),
        title: 'Пригласительные ссылки',
        trailingText: _inviteLink.isNotEmpty ? 'Открыть' : '',
        accentColor: accentColor,
        textColor: textColor,
        subColor: subColor,
        onTap: _openInviteLinksQuickSettings,
      ),
      _buildQuickSettingRow(
        icon: iconoir.Clock(width: 20, height: 20, color: accentColor),
        title: 'Недавние действия',
        trailingText: '',
        accentColor: accentColor,
        textColor: textColor,
        subColor: subColor,
        onTap: _openAdminLogScreen,
      ),
      if (_isChannel) ...[
        _buildQuickSettingRow(
          icon: iconoir.StatsUpSquare(width: 20, height: 20, color: accentColor),
          title: 'Статистика',
          trailingText: '',
          accentColor: accentColor,
          textColor: textColor,
          subColor: subColor,
          onTap: _openChannelStatsScreen,
        ),
        _buildQuickSettingRow(
          icon: iconoir.Megaphone(width: 20, height: 20, color: accentColor),
          title: 'Похожие каналы',
          trailingText: '',
          accentColor: accentColor,
          textColor: textColor,
          subColor: subColor,
          onTap: _openSimilarChannelsSheet,
        ),
      ],
    ];

    final inner = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (int i = 0; i < rows.length; i++) ...[
          rows[i],
          if (i < rows.length - 1)
            Divider(height: 1, indent: 54, color: dividerColor),
        ],
      ],
    );

    return _wrapQuickSettingsCardSurface(
      context,
      child: inner,
      isGlass: isGlass,
      isLite: isLite,
      effectiveDark: effectiveDark,
    );
  }

  Future<void> _openAdminLogScreen() async {
    final cid = _resolvedChatId;
    if (cid == null || cid.isEmpty) return;
    HapticUtils.tap();
    await Navigator.push(
      context,
      SwipeBackPageRoute(
        builder: (_) => AdminLogScreen(
          chatId: cid,
          chatName: _getDisplayName(),
          isChannel: _isChannel,
        ),
      ),
    );
  }

  Future<void> _openChannelStatsScreen() async {
    final cid = _resolvedChatId;
    if (cid == null || cid.isEmpty) return;
    HapticUtils.tap();
    await Navigator.push(
      context,
      SwipeBackPageRoute(
        builder: (_) => ChannelStatsScreen(
          chatId: cid,
          channelName: _getDisplayName(),
        ),
      ),
    );
  }

  Future<void> _openSimilarChannelsSheet() async {
    final cid = _resolvedChatId;
    if (cid == null || cid.isEmpty) return;
    HapticUtils.tap();
    await showSimilarChannelsSheet(
      context: context,
      chatId: cid,
      onOpenChannel: (ch) {
        Navigator.push(
          context,
          SwipeBackPageRoute(
            builder: (_) => ChannelScreen(
              channelId: ch.id,
              channelName: ch.name,
              channelAvatar: ch.avatarUrl,
            ),
          ),
        );
      },
    );
  }

  Widget _buildChannelSimilarChannelsCard(
    BuildContext context, {
    required bool isGlass,
    required bool isLite,
    required bool isDark,
    required bool hasColoredTheme,
  }) {
    final effectiveDark = isDark || hasColoredTheme;
    final palette = context.theav;
    final glassProvider = isGlass ? LiquidGlassProvider.maybeOf(context) : null;
    final bool useGlass = isGlass && glassProvider != null;
    final ProfileMaterialStyle? mat =
        useGlass ? null : ProfileMaterialStyle.of(context);
    final textColor = mat?.foreground ??
        (effectiveDark ? Colors.white : palette.onSurface);
    final subColor = mat?.subtext ??
        (effectiveDark ? Colors.white.withValues(alpha: 0.65) : palette.subtext);
    final accentColor = mat?.primary ??
        (effectiveDark ? const Color(0xFF64B5F6) : palette.primary);
    final row = _buildQuickSettingRow(
      icon: iconoir.Megaphone(width: 20, height: 20, color: accentColor),
      title: 'Похожие каналы',
      trailingText: '',
      accentColor: accentColor,
      textColor: textColor,
      subColor: subColor,
      onTap: _openSimilarChannelsSheet,
    );

    return _wrapQuickSettingsCardSurface(
      context,
      child: row,
      isGlass: isGlass,
      isLite: isLite,
      effectiveDark: effectiveDark,
    );
  }

  Widget _buildQuickSettingRow({
    required Widget icon,
    required String title,
    required String trailingText,
    required Color accentColor,
    required Color textColor,
    required Color subColor,
    required VoidCallback onTap,
  }) {
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 48),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16),
        leading: SizedBox(width: 24, child: Center(child: icon)),
        title: Text(
          title,
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w500,
            color: textColor,
          ),
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (trailingText.isNotEmpty)
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 120),
                child: Text(
                  trailingText,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w500,
                    color: accentColor,
                  ),
                ),
              ),
            const SizedBox(width: 4),
            iconoir.NavArrowRight(width: 17, height: 17, color: subColor),
          ],
        ),
        onTap: onTap,
      ),
    );
  }

  List<ChatParticipant> get _resolvedParticipantsForList {
    if (_participants.isNotEmpty) return _participants;
    return _members
        .map(
          (m) => ChatParticipant(
            id: m.userId,
            username: m.username,
            displayName: m.displayName,
            avatarUrl: m.avatarUrl,
            role: m.role,
            isOnline: m.isOnline,
            isBot: m.isBot,
            lastSeenStatus: m.lastSeenStatus,
          ),
        )
        .toList();
  }

  bool _matchesMemberFilter(ChatParticipant m) {
    switch (_memberFilter) {
      case 'admins':
        return m.role == 'owner' || m.role == 'admin';
      case 'bots':
        return m.isBot;
      case 'restricted':
        return m.memberRestrictions != null &&
            (m.restrictedUntil == null ||
                m.restrictedUntil!.isAfter(DateTime.now()));
      default:
        return true;
    }
  }

  List<ChatParticipant> _localMemberSearchMatches(String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return const [];
    return _resolvedParticipantsForList.where((m) {
      if (!_matchesMemberFilter(m)) return false;
      final resolvedName = ContactsService.resolvePeerName(
        m.id,
        m.displayName,
        isBot: m.isBot,
      ).toLowerCase();
      return resolvedName.contains(q) ||
          m.displayName.toLowerCase().contains(q) ||
          m.username.toLowerCase().contains(q);
    }).toList();
  }

  void _onMemberSearchChanged(String _) {
    _memberSearchDebounce?.cancel();
    _memberSearchDebounce = Timer(const Duration(milliseconds: 280), () {
      _fetchMembersPage(reset: true);
    });
  }

  void _onMemberFilterChanged(String filter) {
    if (_memberFilter == filter) return;
    HapticUtils.selection();
    setState(() => _memberFilter = filter);
    _fetchMembersPage(reset: true);
  }

  Future<void> _fetchMembersPage({required bool reset}) async {
    final cid = _resolvedChatId;
    if (cid == null || cid.isEmpty || _isLoadingMembersPage) return;

    final query = _memberSearchController.text.trim();
    if (reset && query.isEmpty && _memberFilter == 'all') {
      setState(() {
        _hasActiveMemberFilter = false;
        _filteredParticipants = [];
        _membersOffset = 0;
        _membersHasMore = false;
      });
      return;
    }

    final int nextOffset = reset
        ? 0
        : (_hasActiveMemberFilter
              ? _membersOffset
              : _resolvedParticipantsForList.length);

    setState(() => _isLoadingMembersPage = true);
    final res = await GroupsChannelsParityService.getMembersFiltered(
      cid,
      query: query.isEmpty ? null : query,
      filter: _memberFilter,
      limit: 50,
      offset: nextOffset,
    );
    if (!mounted) return;

    setState(() {
      _isLoadingMembersPage = false;
      if (reset) {
        final merged = List<ChatParticipant>.from(res.members);
        if (query.isNotEmpty) {
          final seen = {for (final p in merged) p.id};
          for (final localMatch in _localMemberSearchMatches(query)) {
            if (seen.add(localMatch.id)) {
              merged.add(localMatch);
            }
          }
        }
        _filteredParticipants = merged;
      } else {
        final base = _hasActiveMemberFilter
            ? List<ChatParticipant>.from(_filteredParticipants)
            : List<ChatParticipant>.from(_resolvedParticipantsForList);
        final seen = {for (final p in base) p.id};
        for (final m in res.members) {
          if (seen.add(m.id)) base.add(m);
        }
        _filteredParticipants = base;
      }
      _hasActiveMemberFilter = true;
      _membersHasMore = res.hasMore;
      _membersOffset = nextOffset + res.members.length;
    });
  }

  Widget _buildUpgradedMembersSection(
    BuildContext context, {
    required bool isDark,
    bool hasColoredTheme = false,
  }) {
    final l10n = context.l10n;
    final palette = context.theav;
    final mat = ProfileMaterialStyle.of(context);
    final bool useTonal = hasColoredTheme && mat.hasTonalBackdrop;
    final bool themeIsDark = Theme.of(context).brightness == Brightness.dark;
    final accentColor = useTonal
        ? mat.primary
        : (hasColoredTheme ? Colors.white : palette.primary);
    final selectedChipColor = useTonal ? mat.primary : palette.primary;
    final selectedChipTextColor = useTonal ? mat.onPrimary : palette.onPrimary;
    final textColor = hasColoredTheme ? Colors.white : palette.onSurface;
    final subColor = hasColoredTheme
        ? Colors.white.withValues(alpha: 0.70)
        : palette.subtext;
    final dividerColor = hasColoredTheme
        ? Colors.white.withValues(alpha: 0.14)
        : palette.divider;
    final unselectedChipBg = useTonal
        ? mat.buttonFill
        : (hasColoredTheme
            ? Colors.white.withValues(alpha: 0.12)
            : Color.alphaBlend(
                palette.primary.withValues(alpha: themeIsDark ? 0.10 : 0.07),
                palette.surface,
              ));
    final baseList = _resolvedParticipantsForList;
    final list = _hasActiveMemberFilter ? _filteredParticipants : baseList;
    final bool isHiddenForViewer =
        _participantsHidden && !_canManageGroupAdminSettings;
    final bool canLoadMore = _hasActiveMemberFilter
        ? _membersHasMore
        : (baseList.length < _memberCount);

    final filterChips = <({String key, String label})>[
      (key: 'all', label: 'Все'),
      (key: 'admins', label: 'Админы'),
      (key: 'bots', label: 'Боты'),
      (key: 'restricted', label: 'Ограничения'),
    ];

    if (list.isEmpty &&
        !_canAddGroupMembers &&
        !_hasActiveMemberFilter &&
        !isHiddenForViewer) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 36),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                color: accentColor.withValues(alpha: 0.14),
                shape: BoxShape.circle,
              ),
              alignment: Alignment.center,
              child: iconoir.Group(width: 26, height: 26, color: accentColor),
            ),
            const SizedBox(height: 14),
            Text(
              _tr(l10n, 'group_no_members', 'Нет участников'),
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: textColor,
              ),
            ),
          ],
        ),
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (isHiddenForViewer)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
            child: useTonal
                ? Container(
                    decoration: BoxDecoration(
                      color: mat.panelFill,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: mat.borderColor, width: 0.5),
                    ),
                    child: ListTile(
                      leading: iconoir.EyeClosed(
                        width: 20,
                        height: 20,
                        color: subColor,
                      ),
                      title: Text(
                        'Список участников скрыт администраторами',
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w500,
                          color: textColor,
                        ),
                      ),
                      subtitle: _memberCount > 0
                          ? Text(
                              'В чате $_memberCount участников',
                              style: TextStyle(fontSize: 12.5, color: subColor),
                            )
                          : null,
                    ),
                  )
                : TheavInsetGroup(
                    margin: EdgeInsets.zero,
                    children: [
                      TheavListRow(
                        leading: iconoir.EyeClosed(
                          width: 20,
                          height: 20,
                          color: subColor,
                        ),
                        title: 'Список участников скрыт администраторами',
                        subtitle: _memberCount > 0
                            ? 'В чате $_memberCount участников'
                            : null,
                      ),
                    ],
                  ),
          )
        else ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
            child: useTonal
                ? Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    decoration: BoxDecoration(
                      color: mat.panelFill,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: mat.borderColor, width: 0.5),
                    ),
                    child: TextField(
                      controller: _memberSearchController,
                      onChanged: _onMemberSearchChanged,
                      style: TextStyle(fontSize: 15, color: textColor),
                      cursorColor: accentColor,
                      decoration: InputDecoration(
                        border: InputBorder.none,
                        hintText: 'Поиск участников...',
                        hintStyle: TextStyle(fontSize: 15, color: subColor),
                        prefixIcon: Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: iconoir.Search(
                            width: 18,
                            height: 18,
                            color: subColor,
                          ),
                        ),
                        prefixIconConstraints:
                            const BoxConstraints(minWidth: 26, minHeight: 26),
                        suffixIcon: _memberSearchController.text.isNotEmpty
                            ? GestureDetector(
                                onTap: () {
                                  _memberSearchController.clear();
                                  _fetchMembersPage(reset: true);
                                },
                                child: iconoir.Xmark(
                                  width: 16,
                                  height: 16,
                                  color: subColor,
                                ),
                              )
                            : null,
                        suffixIconConstraints:
                            const BoxConstraints(minWidth: 24, minHeight: 24),
                      ),
                    ),
                  )
                : TheavInsetGroup(
                    margin: EdgeInsets.zero,
                    children: [
                      TheavInlineTextField(
                        controller: _memberSearchController,
                        placeholder: 'Поиск участников...',
                        prefix: iconoir.Search(
                          width: 18,
                          height: 18,
                          color: subColor,
                        ),
                        suffix: _memberSearchController.text.isNotEmpty
                            ? GestureDetector(
                                onTap: () {
                                  _memberSearchController.clear();
                                  _fetchMembersPage(reset: true);
                                },
                                child: iconoir.Xmark(
                                  width: 16,
                                  height: 16,
                                  color: subColor,
                                ),
                              )
                            : null,
                        onChanged: _onMemberSearchChanged,
                      ),
                    ],
                  ),
          ),
          SizedBox(
            height: 40,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              itemCount: filterChips.length,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (ctx, idx) {
                final chip = filterChips[idx];
                final selected = _memberFilter == chip.key;
                return GestureDetector(
                  onTap: () => _onMemberFilterChanged(chip.key),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: selected ? selectedChipColor : unselectedChipBg,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      chip.label,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight:
                            selected ? FontWeight.w600 : FontWeight.w500,
                        color: selected ? selectedChipTextColor : textColor,
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
        if (_canAddGroupMembers) ...[
          InkWell(
            onTap: () {
              HapticUtils.tap();
              _showAddMemberDialog();
            },
            borderRadius: BorderRadius.circular(16),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Row(
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: accentColor.withValues(alpha: 0.15),
                      shape: BoxShape.circle,
                    ),
                    alignment: Alignment.center,
                    child: iconoir.UserPlus(
                      width: 20,
                      height: 20,
                      color: accentColor,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      _tr(l10n, 'group_add_members', 'Добавить участников'),
                      style: TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w500,
                        color: accentColor,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (list.isNotEmpty)
            Divider(height: 1, indent: 70, color: dividerColor),
        ],
        if (_isLoadingMembersPage && list.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 20),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (list.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: Text(
              _tr(l10n, 'group_no_members', 'Участники не найдены'),
              style: TextStyle(color: subColor, fontSize: 14),
            ),
          )
        else ...[
          for (int i = 0; i < list.length; i++) ...[
            _buildUpgradedMemberRow(
              context,
              list[i],
              l10n: l10n,
              isDark: isDark,
              accentColor: accentColor,
              textColor: textColor,
              subColor: subColor,
            ),
            if (i < list.length - 1)
              Divider(height: 1, indent: 70, color: dividerColor),
          ],
          if (canLoadMore)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: _isLoadingMembersPage
                  ? const SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : TheavFloatingPillButton(
                      height: 36,
                      padding: const EdgeInsets.symmetric(horizontal: 18),
                      label: 'Показать ещё',
                      onTap: () => _fetchMembersPage(reset: false),
                    ),
            ),
        ],
      ],
    );
  }

  String _formatParticipantPresence(
    BuildContext context,
    ChatParticipant member,
    AppLocalizations l10n,
  ) {
    final live = PresenceStore.instance.get(member.id);
    final isOnline = PresenceStore.instance.isEffectivelyOnline(
      member.id,
      fallback: member.isOnline,
    );
    return PresenceFormatter.format(
      context,
      isOnline: isOnline,
      lastSeen: live?.lastSeenUtc ?? member.lastSeen,
      lastSeenStatus: live?.lastSeenStatus ?? member.lastSeenStatus,
      isBot: member.isBot || (live?.isBot ?? false),
    );
  }

  Widget _buildUpgradedMemberRow(
    BuildContext context,
    ChatParticipant member, {
    required AppLocalizations l10n,
    required bool isDark,
    required Color accentColor,
    required Color textColor,
    required Color subColor,
  }) {
    final currentUid = _accountManager.currentAccount?.userId;
    final isSelf = member.id == currentUid;
    final callerPerms =
        _myRole == 'owner' ? const AdminRights.all() : _myAdminPermissions;
    final canManageAdmins = _canManageAdminRights &&
        AdminRightsScreen.canCallerEditTarget(
          target: member,
          callerUserId: currentUid,
          callerRole: _myRole,
          callerPermissions: callerPerms,
        );
    final canModerate = _canRestrictOrBanMembers &&
        !isSelf &&
        member.role != 'owner' &&
        (member.role != 'admin' || _myRole == 'owner');
    final canShowMenu = canManageAdmins || canModerate;

    final rawMemberName = member.displayName.isNotEmpty
        ? member.displayName
        : (member.username.isNotEmpty
            ? '@${member.username}'
            : _tr(l10n, 'profile_default_user', 'Пользователь'));
    final memberName = ContactsService.resolvePeerName(
      member.id,
      rawMemberName,
      isBot: member.isBot,
    );
    final memberAvatarUrl = ContactsService.resolvePeerAvatarUrl(
      member.id,
      member.avatarUrl,
      isBot: member.isBot,
    );

    final isRestricted = member.memberRestrictions != null &&
        (member.restrictedUntil == null ||
            member.restrictedUntil!.isAfter(DateTime.now()));

    String? roleBadge;
    if (member.adminTitle.isNotEmpty) {
      roleBadge = member.adminTitle;
    } else if (member.role == 'owner') {
      roleBadge = _tr(l10n, 'role_owner', 'владелец');
    } else if (member.role == 'admin') {
      roleBadge = _tr(l10n, 'role_admin', 'админ');
    }

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        HapticUtils.tap();
        Navigator.push(
          context,
          SwipeBackPageRoute(
            builder: (_) => ProfileScreen(
              entityType: ProfileEntityType.user,
              userId: member.id,
              initialName: memberName,
              initialAvatarUrl: memberAvatarUrl,
              initialIsOnline: member.isOnline,
              initialLastSeen: member.lastSeen,
              initialLastSeenStatus: member.lastSeenStatus,
            ),
          ),
        );
      },
      onLongPress: canShowMenu
          ? () {
              HapticUtils.selection();
              _showUpgradedMemberActionsSheet(
                context,
                member,
                canManageAdmins: canManageAdmins,
                canModerate: canModerate,
              );
            }
          : null,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Row(
          children: [
            AvatarWithStatus(
              userId: member.id,
              avatarUrl: memberAvatarUrl,
              name: memberName,
              radius: 22,
              isOnline: member.isOnline,
              watchPresence: !member.isBot,
              resolveContactOverride: !member.isBot,
              backgroundColor: accentColor.withValues(alpha: 0.2),
              decorationOverride: member.peerCustomization?.avatarDecoration,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  LayoutBuilder(
                    builder: (context, innerConstraints) {
                      final showRestrictedBadge =
                          isRestricted && innerConstraints.maxWidth >= 68;
                      final maxRestrictedWidth = showRestrictedBadge
                          ? math.min(
                              84.0,
                              (innerConstraints.maxWidth - 6.0) * 0.48,
                            )
                          : 0.0;
                      return Row(
                        children: [
                          Flexible(
                            child: Text(
                              memberName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 15.5,
                                fontWeight: FontWeight.w600,
                                color: textColor,
                              ),
                            ),
                          ),
                          if (showRestrictedBadge) ...[
                            const SizedBox(width: 6),
                            Flexible(
                              flex: 0,
                              child: ConstrainedBox(
                                constraints: BoxConstraints(
                                  maxWidth: maxRestrictedWidth,
                                ),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 1.5,
                                  ),
                                  decoration: BoxDecoration(
                                    color: Colors.orange.withValues(alpha: 0.16),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: const Text(
                                    'ограничен',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w600,
                                      color: Colors.deepOrange,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ],
                      );
                    },
                  ),
                  const SizedBox(height: 2),
                  Text(
                    _formatParticipantPresence(context, member, l10n),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: PresenceStore.instance.isEffectivelyOnline(
                              member.id,
                              fallback: member.isOnline,
                            )
                          ? accentColor
                          : subColor,
                    ),
                  ),
                ],
              ),
            ),
            if (roleBadge != null) ...[
              const SizedBox(width: 8),
              Flexible(
                flex: 0,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 108),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color:
                          (member.role == 'owner' || member.adminTitle.isNotEmpty
                                  ? accentColor
                                  : subColor)
                              .withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      roleBadge,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: member.role == 'owner' ||
                                member.adminTitle.isNotEmpty
                            ? accentColor
                            : subColor,
                      ),
                    ),
                  ),
                ),
              ),
            ],
            if (canShowMenu)
              IconButton(
                onPressed: () {
                  HapticUtils.tap();
                  _showUpgradedMemberActionsSheet(
                    context,
                    member,
                    canManageAdmins: canManageAdmins,
                    canModerate: canModerate,
                  );
                },
                constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
                icon: iconoir.MoreVert(width: 18, height: 18, color: subColor),
              ),
          ],
        ),
      ),
    );
  }

  void _showUpgradedMemberActionsSheet(
    BuildContext context,
    ChatParticipant member, {
    required bool canManageAdmins,
    required bool canModerate,
  }) {
    final palette = context.theav;
    final textColor = palette.onSurface;
    final accentColor = palette.primary;
    final isAdminOrOwner = member.role == 'admin' || member.role == 'owner';

    showTheavModalSheet<void>(
      context: context,
      enableDrag: false,
      builder: (_) => const SizedBox.shrink(),
      customSheetBuilder: (ctx) => SettingsAttachedSheet(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              minTileHeight: 50,
              leading: iconoir.User(width: 22, height: 22, color: textColor),
              title: Text(
                'Открыть профиль',
                style: TextStyle(color: textColor, fontWeight: FontWeight.w500),
              ),
              onTap: () {
                Navigator.pop(ctx);
                final resolvedName = ContactsService.resolvePeerName(
                  member.id,
                  member.displayName,
                  isBot: member.isBot,
                );
                final resolvedAvatar = ContactsService.resolvePeerAvatarUrl(
                  member.id,
                  member.avatarUrl,
                  isBot: member.isBot,
                );
                Navigator.push(
                  context,
                  SwipeBackPageRoute(
                    builder: (_) => ProfileScreen(
                      entityType: ProfileEntityType.user,
                      userId: member.id,
                      initialName: resolvedName,
                      initialAvatarUrl: resolvedAvatar,
                      initialIsOnline: member.isOnline,
                      initialLastSeen: member.lastSeen,
                      initialLastSeenStatus: member.lastSeenStatus,
                    ),
                  ),
                );
              },
            ),
            if (canManageAdmins)
              ListTile(
                minTileHeight: 50,
                leading: iconoir.ShieldCheck(
                  width: 22,
                  height: 22,
                  color: accentColor,
                ),
                title: Text(
                  isAdminOrOwner
                      ? 'Права администратора'
                      : 'Назначить админом',
                  style: TextStyle(
                    color: textColor,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                onTap: () {
                  Navigator.pop(ctx);
                  _openMemberAdminRights(member);
                },
              ),
            if (canModerate && _isGroup)
              ListTile(
                minTileHeight: 50,
                leading: const iconoir.Lock(
                  width: 22,
                  height: 22,
                  color: Colors.orange,
                ),
                title: Text(
                  'Ограничить права',
                  style: TextStyle(
                    color: textColor,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                onTap: () {
                  Navigator.pop(ctx);
                  _showRestrictMemberSheet(member);
                },
              ),
            if (canModerate) ...[
              ListTile(
                minTileHeight: 50,
                leading: const iconoir.Prohibition(
                  width: 22,
                  height: 22,
                  color: Colors.redAccent,
                ),
                title: const Text(
                  'Заблокировать в чате',
                  style: TextStyle(
                    color: Colors.redAccent,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                onTap: () {
                  Navigator.pop(ctx);
                  _confirmBanMember(member);
                },
              ),
              ListTile(
                minTileHeight: 50,
                leading: const iconoir.UserXmark(
                  width: 22,
                  height: 22,
                  color: Colors.redAccent,
                ),
                title: Text(
                  _isGroup ? 'Удалить из группы' : 'Удалить из канала',
                  style: const TextStyle(
                    color: Colors.redAccent,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                onTap: () {
                  Navigator.pop(ctx);
                  _handleRemoveMember(
                    ProfileMemberItem(
                      userId: member.id,
                      name: member.displayName,
                      username: member.username,
                      avatarUrl: member.avatarUrl,
                      role: member.role,
                      isBot: member.isBot,
                    ),
                  );
                },
              ),
            ],
          ],
        ),
      ),
    );
  }

  void _handleJumpToMessage(DbMessage msg) {
    final targetMsgId = msg.serverId ?? msg.localId;
    if (widget.onJumpToMessageId != null) {
      Navigator.maybePop(context);
      widget.onJumpToMessageId!(targetMsgId);
      return;
    }

    final cid = msg.chatId;
    if (_isGroup) {
      final groupTitle = _getDisplayName();
      _pushOrOpenChatInWorkspace(
        chatId: cid,
        chatType: 'group',
        title: groupTitle,
        avatarUrl: _avatarUrl,
        initialMessageId: targetMsgId,
        builder: (_) => GroupChatScreen(
          chatId: cid,
          groupName: groupTitle,
          initialMessageId: targetMsgId,
        ),
      );
    } else if (_isChannel) {
      final channelTitle = _getDisplayName();
      _pushOrOpenChatInWorkspace(
        chatId: cid,
        chatType: 'channel',
        title: channelTitle,
        avatarUrl: _avatarUrl,
        initialMessageId: targetMsgId,
        builder: (_) => ChannelScreen(
          channelId: cid,
          channelName: channelTitle,
          channelAvatar: _avatarUrl,
          highlightMessageId: targetMsgId,
        ),
      );
    } else if (_isSystem) {
      final systemTitle = _getDisplayName();
      _pushOrOpenChatInWorkspace(
        chatId: cid,
        chatType: 'system',
        title: systemTitle,
        avatarUrl: _avatarUrl,
        initialMessageId: targetMsgId,
        builder: (_) => PrivateChatScreen(
          chatId: cid,
          otherUserName: systemTitle,
          otherUserAvatar: _avatarUrl,
          initialMessageId: targetMsgId,
          initialChatType: 'system',
        ),
      );
    } else {
      final l10n = context.l10n;
      final peerTitle = _isSelf
          ? _tr(l10n, 'profile_saved_messages', 'Избранное')
          : _getDisplayName();
      _pushOrOpenChatInWorkspace(
        chatId: cid,
        chatType: 'private',
        title: peerTitle,
        avatarUrl: _avatarUrl,
        otherUserId: _isSelf ? null : widget.userId,
        otherUserOnline: _isSelf ? true : _isOnline,
        initialMessageId: targetMsgId,
        builder: (_) => PrivateChatScreen(
          chatId: cid,
          otherUserId: _isSelf ? null : widget.userId,
          otherUserName: peerTitle,
          otherUserAvatar: _avatarUrl,
          initialMessageId: targetMsgId,
        ),
      );
    }
  }

  Future<void> _showMusicDialog() async {
    final l10n = context.l10n;
    final titleCtrl = TextEditingController(text: _musicTitle ?? '');
    final authorCtrl = TextEditingController(text: _musicAuthor ?? '');

    final saved = await showTheavDialog<bool>(
      context: context,
      title: _tr(l10n, 'profile_menu_choose_music', 'Музыка в профиле'),
      content: TheavInsetGroup(
        children: [
          TheavInlineTextField(
            controller: titleCtrl,
            label: _tr(l10n, 'profile_music_track_title', 'Название трека'),
            placeholder: 'Название трека',
            autofocus: true,
            textInputAction: TextInputAction.next,
          ),
          TheavInlineTextField(
            controller: authorCtrl,
            label: _tr(l10n, 'profile_music_track_artist', 'Исполнитель'),
            placeholder: 'Исполнитель',
            textInputAction: TextInputAction.done,
            onSubmitted: (_) =>
                Navigator.of(context, rootNavigator: true).pop(true),
          ),
        ],
      ),
      actions: [
        if (_musicTitle != null && _musicTitle!.isNotEmpty)
          TheavDialogAction<bool>(
            label: _tr(l10n, 'profile_delete_action', 'Удалить'),
            isDestructive: true,
            onPressed: () {
              titleCtrl.clear();
              authorCtrl.clear();
              Navigator.of(context, rootNavigator: true).pop(true);
            },
          ),
        TheavDialogAction<bool>(
          label: _tr(l10n, 'profile_cancel', 'Отмена'),
          result: false,
        ),
        TheavDialogAction<bool>(
          label: _tr(l10n, 'profile_save', 'Сохранить'),
          result: true,
          isPrimary: true,
        ),
      ],
    );

    if (saved == true && mounted) {
      final newTitle = titleCtrl.text.trim();
      final newAuthor = authorCtrl.text.trim();
      final prefs = await SharedPreferences.getInstance();
      final uid = _accountManager.currentAccount?.userId ?? 'default';
      if (newTitle.isEmpty) {
        await prefs.remove('${uid}_profile_music_title');
        await prefs.remove('${uid}_profile_music_author');
      } else {
        await prefs.setString('${uid}_profile_music_title', newTitle);
        await prefs.setString('${uid}_profile_music_author', newAuthor);
      }
      setState(() {
        _musicTitle = newTitle.isEmpty ? null : newTitle;
        _musicAuthor = newAuthor.isEmpty ? null : newAuthor;
      });
    }
    Future.delayed(const Duration(milliseconds: 250), () {
      titleCtrl.dispose();
      authorCtrl.dispose();
    });
  }

  // ============================================================
  // Анимация расширения аватарки
  // ============================================================

  double _collapseTriggerDistanceFor(double screenWidth, double topOffset) {
    final expandRange = math.max(150.0, screenWidth - (topOffset + 110.0));
    // В Theaver (`ProfileActivity.java:8736, 8750`) квадрат держится при `expandProgress >= 0.33f`,
    // т.е. пока фото не ушло вверх на ~65% разницы высот между квадратом и кругом (~120..145dp).
    return (expandRange * 0.65).clamp(112.0, 165.0);
  }

  void _animateToExpand(double target, {double velocity = 0.0}) {
    final willExpand = target >= 0.5;
    if (willExpand != _isAvatarExpanded) {
      HapticUtils.selection();
    }
    _isAvatarExpanded = willExpand;
    _rawExpandDrag = 0.0;
    _overscrollGuardDrag = 0.0;
    if (_pullPreviewController.isAnimating) {
      _pullPreviewController.stop();
    }
    if (_collapseSlideController.isAnimating) {
      _collapseSlideController.stop();
    }
    if (willExpand) {
      _collapseSlideUp = 0.0;
      _collapseMorphStartSlideUp = 0.0;
      _ensureKeyboardFocus();
    } else {
      _pullPreviewProgress = 0.0;
    }

    final durationFactor =
        (velocity.abs() / 1100.0).clamp(1.0, 1.75);
    final distance = (target - _expandController.value).abs();
    final durationMs =
        ((260.0 * distance) / durationFactor).clamp(140.0, 290.0).round();

    _expandController
        .animateTo(
      target,
      duration: Duration(milliseconds: durationMs),
      curve: willExpand ? _kTheavEaseBoth : _kTheavEaseOutQuint,
    )
        .then((_) {
      if (mounted && !_expandController.isAnimating) {
        bool refreshPalette = false;
        setState(() {
          _expandFactor = target;
          _expandController.value = target;
          _pullPreviewProgress = 0.0;
          if (target == 1.0) {
            _collapseSlideUp = 0.0;
            _collapseMorphStartSlideUp = 0.0;
          } else if (target == 0.0) {
            _collapseSlideUp = 0.0;
            _collapseMorphStartSlideUp = 0.0;
            refreshPalette = _applyAvatarIndexInState(0);
          }
        });
        if (refreshPalette) {
          unawaited(_updateTopLuminance());
        }
      }
    });
  }

  /// Двухфазное сворачивание Theaver (`ProfileActivity.java:8848-8905`):
  /// после того как полноширинное фото ушло вверх на `_collapseSlideUp` (`expandProgress < 0.33`),
  /// фиксирует текущую высоту подрезанного фото `_collapseMorphStartSlideUp` и плавно сворачивает
  /// прямоугольник в круг `110dp` с немедленным импульсом (`_kTheavEaseOutQuint`) без стартовой
  /// паузы и без скачка координат.
  void _triggerAutoCollapse({double velocity = 0.0}) {
    HapticUtils.selection();
    _isAvatarExpanded = false;
    _collapseMorphStartSlideUp = _collapseSlideUp;
    _collapseSlideUp = 0.0;
    _rawExpandDrag = 0.0;
    _overscrollGuardDrag = 0.0;
    _pullPreviewProgress = 0.0;
    if (_pullPreviewController.isAnimating) {
      _pullPreviewController.stop();
    }
    if (_collapseSlideController.isAnimating) {
      _collapseSlideController.stop();
    }

    final durationFactor =
        (velocity.abs() / 1000.0).clamp(1.0, 1.85);
    final durationMs =
        ((220.0 * _expandController.value) / durationFactor)
            .clamp(135.0, 240.0)
            .round();

    _expandController
        .animateTo(
      0.0,
      duration: Duration(milliseconds: durationMs),
      curve: _kTheavEaseOutQuint,
    )
        .then((_) {
      if (mounted && !_expandController.isAnimating && !_isAvatarExpanded) {
        bool refreshPalette = false;
        setState(() {
          _expandFactor = 0.0;
          _expandController.value = 0.0;
          _pullPreviewProgress = 0.0;
          _collapseMorphStartSlideUp = 0.0;
          refreshPalette = _applyAvatarIndexInState(0);
        });
        if (refreshPalette) {
          unawaited(_updateTopLuminance());
        }
      }
    });
  }

  void _returnExpandedSlideToZero() {
    if (_collapseSlideUp <= 0.5) {
      if (_collapseSlideUp != 0.0) {
        setState(() {
          _collapseSlideUp = 0.0;
        });
      }
      return;
    }
    _collapseSlideReturnStart = _collapseSlideUp;
    _collapseSlideController.forward(from: 0.0);
  }

  void _returnPullPreviewToZero() {
    _rawExpandDrag = 0.0;
    _overscrollGuardDrag = 0.0;
    if (_pullPreviewProgress <= 0.001) {
      if (_pullPreviewProgress != 0.0) {
        setState(() {
          _pullPreviewProgress = 0.0;
        });
      }
      return;
    }
    _pullPreviewReturnStart = _pullPreviewProgress;
    _pullPreviewController.forward(from: 0.0);
  }

  void _stopActiveScrollAnimations() {
    if (_ballisticScrollController.isAnimating) {
      _ballisticScrollController.stop();
    }
    _activeBallisticSim = null;
    if (_scrollController.hasClients) {
      _scrollController.jumpTo(_scrollController.offset);
    }
  }

  void _onBallisticScrollTick() {
    if (!_scrollController.hasClients) {
      _ballisticScrollController.stop();
      _activeBallisticSim = null;
      return;
    }
    final maxScroll = _scrollController.position.maxScrollExtent;
    final rawVal = _ballisticScrollController.value;
    final clamped = rawVal.clamp(0.0, maxScroll);
    if ((clamped - _scrollController.offset).abs() > 0.01) {
      _scrollController.jumpTo(clamped);
    }

    if (rawVal <= 0.0 || rawVal >= maxScroll) {
      _ballisticScrollController.stop();
      _activeBallisticSim = null;
      return;
    }

    // Если инерционный флинг из глубины списка почти остановился внутри зоны шапки,
    // мягко доводим до ближайшей точки покоя без резкого ускорения.
    final sim = _activeBallisticSim;
    final fullHeaderSnap = math.min(_headerCollapseSnapExtent, maxScroll);
    if (sim != null &&
        fullHeaderSnap > 1.0 &&
        clamped > 0.5 &&
        clamped < fullHeaderSnap - 0.5) {
      final elapsed = _ballisticScrollController.lastElapsedDuration;
      final currentVel = elapsed != null
          ? sim.dx(elapsed.inMicroseconds / 1e6)
          : _ballisticScrollController.velocity;
      if (currentVel.abs() < 85.0) {
        _ballisticScrollController.stop();
        _activeBallisticSim = null;
        final target = _resolveHeaderSettleTarget(
          clamped,
          maxScroll: maxScroll,
          scrollVelocity: currentVel,
        );
        if (target != null) {
          _animateHeaderSettleTo(target, velocity: currentVel);
        }
      }
    }
  }

  double? _resolveHeaderSettleTarget(
    double offset, {
    required double maxScroll,
    double scrollVelocity = 0.0,
    bool? startedNearTop,
  }) {
    final fullHeaderSnap = math.min(_headerCollapseSnapExtent, maxScroll);
    if (fullHeaderSnap <= 1.0) return null;

    // Единая зона доводки шапки (0 .. 248dp): никогда не оставляем слитую в одну каплю кнопку
    // быстрых действий посередине — всегда мягко доводим либо к полному профилю (0.0),
    // либо к плашке с информацией о пользователе (fullHeaderSnap = 248dp, кнопки полностью скрыты).
    if (offset > 0.5 && offset < fullHeaderSnap - 0.5) {
      if (scrollVelocity >= 340.0) {
        return fullHeaderSnap;
      }
      if (scrollVelocity <= -300.0) {
        return 0.0;
      }
      final fromTop = startedNearTop ?? (offset < fullHeaderSnap * 0.5);
      final threshold = fromTop ? fullHeaderSnap * 0.38 : fullHeaderSnap * 0.66;
      return offset >= threshold ? fullHeaderSnap : 0.0;
    }

    return null;
  }

  void _animateHeaderSettleTo(double target, {double velocity = 0.0}) {
    if (!_scrollController.hasClients) return;
    final currentOffset = _scrollController.offset;
    final dist = (target - currentOffset).abs();
    if (dist <= 0.5) return;

    final absVel = velocity.abs();
    final bool isFromRest = absVel < 260.0;
    final double durationMs;
    final Curve settleCurve;
    if (isFromRest) {
      durationMs = (420.0 + dist * 1.10).clamp(440.0, 620.0);
      settleCurve = _kGentleHeaderSettleRest;
    } else {
      final momentumTrim = ((absVel - 260.0) / 2800.0).clamp(0.0, 0.16);
      durationMs =
          ((390.0 + dist * 0.92) * (1.0 - momentumTrim)).clamp(380.0, 560.0);
      settleCurve = _kGentleHeaderSettleMomentum;
    }
    _scrollController.animateTo(
      target,
      duration: Duration(milliseconds: durationMs.round()),
      curve: settleCurve,
    );
  }

  // ============================================================
  // Выбор и удаление фото
  // ============================================================

  Future<void> _pickImage() async {
    final l10n = context.l10n;
    final hasAny =
        _avatarUrls.isNotEmpty || (_avatarUrl != null && _avatarUrl!.isNotEmpty);

    final AvatarPickResult? pick = await TheavAvatarPickerSheet.pickAndEdit(
      context: context,
      maskShape: AvatarShapeMask.circle,
      ctaMode: AvatarEditorCtaMode.setPhoto,
      canDeleteCurrent: hasAny,
    );
    if (!mounted || pick == null) return;

    if (pick.deletedCurrent) {
      await _performDeleteAvatarAt(0);
      return;
    }
    if (!pick.hasMedia) return;

    final account = _accountManager.currentAccount;
    if (account == null) return;

    setState(() => _isProcessing = true);
    try {
      if (kIsWeb) {
        final bytes = pick.bytes;
        if (bytes == null || bytes.isEmpty) return;
        final token = await AuthService.getToken();
        if (token == null || token.isEmpty) {
          if (mounted) {
            _showToast('Not authenticated');
          }
          return;
        }
        final request = http.MultipartRequest(
          'POST',
          Uri.parse('${AppConfig.baseUrl}/api/files/upload-avatar'),
        );
        request.headers['Authorization'] = 'Bearer $token';
        final cropParam = pick.miniCrop?.toCompactParam();
        if (cropParam != null && cropParam.isNotEmpty) {
          request.fields['avatar_crop'] = cropParam;
        }
        request.files.add(
          http.MultipartFile.fromBytes(
            'avatar',
            bytes,
            filename: pick.fileName.isNotEmpty ? pick.fileName : 'avatar.jpg',
          ),
        );
        final streamed = await request.send().timeout(const Duration(seconds: 60));
        final response = await http.Response.fromStream(streamed);
        final data = jsonDecode(response.body);
        if (response.statusCode == 200 && data is Map && data['success'] == true) {
          final uploadedUrl = (data['avatar_url'] ?? '').toString().trim();
          final uploadedId = (data['avatar_id'] as num?)?.toInt();
          await _accountManager.updateAccountProfile(
            account.userId,
            avatarUrl: uploadedUrl,
          );
          if (!mounted) return;
          setState(() {
            _avatarFile = null;
            _avatarUrl = uploadedUrl;
            final uploadedKey = canonicalAvatarKey(uploadedUrl);
            _avatarUrls.removeWhere(
              (u) => canonicalAvatarKey(u) == uploadedKey,
            );
            if (uploadedUrl.isNotEmpty) {
              _avatarUrls.insert(0, uploadedUrl);
              if (uploadedId != null && uploadedId > 0) {
                _recordAvatarId(uploadedUrl, uploadedId);
                _avatarIds.remove(uploadedId);
                _avatarIds.insert(0, uploadedId);
              }
            }
            _currentAvatarIndex = 0;
          });
          _saveSelfSnapshotToInstantCache();
          _updateTopLuminance();
          widget.onUpdate?.call();
          _showToast(l10n.translate('profile_photo_updated'));
        } else if (mounted) {
          _showToast(
            l10n.translate('profile_photo_error').replaceAll(
                  '{error}',
                  (data is Map ? data['message'] : '')?.toString() ?? '',
                ),
          );
        }
        return;
      }

      String? sourcePath = pick.file?.path;
      if (sourcePath == null ||
          sourcePath.isEmpty ||
          !await File(sourcePath).exists()) {
        final bytes = pick.bytes;
        if (bytes == null || bytes.isEmpty) return;
        final tempDir = await getTemporaryDirectory();
        final ext = pick.fileName.contains('.')
            ? '.${pick.fileName.split('.').last}'
            : '.jpg';
        final tempFile = File(
          '${tempDir.path}/avatar_profile_${DateTime.now().millisecondsSinceEpoch}$ext',
        );
        await tempFile.writeAsBytes(bytes, flush: true);
        sourcePath = tempFile.path;
      }

      final permanentPath = await AvatarSyncService().setLocalAvatar(
        account.userId,
        sourcePath,
        avatarCrop: pick.miniCrop?.toCompactParam(),
      );
      if (!mounted) return;
      final syncedInfo = AvatarSyncService().resolveSyncedInfo(permanentPath);
      final effectiveEntry = syncedInfo?.remoteUrl ?? permanentPath;
      final effectiveKey = canonicalAvatarKey(effectiveEntry);
      final permanentKey = canonicalAvatarKey(permanentPath);
      setState(() {
        _avatarFile = null;
        _avatarUrl = effectiveEntry;
        _avatarUrls.removeWhere((u) {
          final k = canonicalAvatarKey(u);
          return k == effectiveKey || k == permanentKey;
        });
        _avatarUrls.insert(0, effectiveEntry);
        if (syncedInfo?.avatarId != null && syncedInfo!.avatarId! > 0) {
          _recordAvatarId(effectiveEntry, syncedInfo.avatarId);
          _avatarIds.remove(syncedInfo.avatarId);
          _avatarIds.insert(0, syncedInfo.avatarId!);
        }
        _currentAvatarIndex = 0;
      });
      _saveSelfSnapshotToInstantCache();
      _updateTopLuminance();
      widget.onUpdate?.call();
      _showToast(l10n.translate('profile_photo_updated'));
    } catch (e) {
      if (!mounted) return;
      _showToast(l10n
          .translate('profile_photo_error')
          .replaceAll('{error}', e.toString()));
    } finally {
      if (mounted) {
        setState(() => _isProcessing = false);
      }
    }
  }

  Future<void> _deleteAvatar() async {
    final targetIdx = _avatarUrls.isNotEmpty
        ? _currentAvatarIndex.clamp(0, _avatarUrls.length - 1)
        : 0;
    await _deleteAvatarAt(targetIdx);
  }

  Future<void> _deleteAvatarAt(int index) async {
    final l10n = context.l10n;

    final confirmed = await showTheavDialog<bool>(
      context: context,
      title: l10n.translate('profile_delete_photo_confirm_title'),
      message: l10n.translate('profile_delete_photo_confirm_message'),
      actions: [
        TheavDialogAction<bool>(
          label: l10n.translate('profile_cancel'),
          result: false,
        ),
        TheavDialogAction<bool>(
          label: l10n.translate('profile_delete_photo'),
          result: true,
          isDestructive: true,
        ),
      ],
    );

    if (confirmed != true || !mounted) return;
    await _performDeleteAvatarAt(index);
  }

  Future<void> _performDeleteAvatarAt(int index) async {
    final l10n = context.l10n;
    HapticUtils.heavy();
    setState(() => _isProcessing = true);

    try {
      final account = _accountManager.currentAccount;
      final safeIdx =
          _avatarUrls.isNotEmpty ? index.clamp(0, _avatarUrls.length - 1) : -1;
      final targetAvatar = safeIdx >= 0 ? _avatarUrls[safeIdx] : _avatarUrl;
      final syncedInfo = AvatarSyncService().resolveSyncedInfo(targetAvatar);
      final isPureLocalAvatar =
          syncedInfo == null && isLocalAvatarPath(targetAvatar);

      if (isPureLocalAvatar && account != null && targetAvatar != null) {
        await AvatarSyncService().removeAvatar(
          account.userId,
          targetAvatar,
          notify: false,
        );
        if (!mounted) return;
        final targetKey = canonicalAvatarKey(targetAvatar);
        setState(() {
          _avatarUrls.removeWhere((u) => canonicalAvatarKey(u) == targetKey);
          _avatarUrl = _avatarUrls.isNotEmpty ? _avatarUrls.first : null;
          _avatarFile = null;
          _currentAvatarIndex = _avatarUrls.isEmpty
              ? 0
              : _currentAvatarIndex.clamp(0, _avatarUrls.length - 1);
        });
        await _accountManager.updateAccountProfile(
          account.userId,
          avatarUrl: _avatarUrl ?? '',
        );
        _saveSelfSnapshotToInstantCache();
        _updateTopLuminance();
        widget.onUpdate?.call();
        if (mounted) {
          _showToast(l10n.translate('profile_photo_deleted'));
        }
        return;
      }

      final remoteTarget = syncedInfo?.remoteUrl ?? targetAvatar;
      int? avatarIdToDelete =
          syncedInfo?.avatarId ?? _lookupAvatarId(remoteTarget);

      // If avatar ID wasn't loaded yet (e.g. opened from cache before network
      // profile sync finished), fetch fresh server metadata to avoid deleting
      // the wrong index or hitting the legacy clear-only fallback.
      if (avatarIdToDelete == null &&
          remoteTarget != null &&
          remoteTarget.isNotEmpty) {
        final refreshRes = await AuthService.getCurrentUser();
        if (refreshRes['success'] == true && refreshRes['user'] is Map) {
          final user = Map<String, dynamic>.from(refreshRes['user'] as Map);
          final serverAvatars = user['avatars'];
          if (serverAvatars is List) {
            for (final a in serverAvatars) {
              if (a is! Map) continue;
              final u = (a['avatar_url'] ?? '').toString().trim();
              final rawId = a['id'];
              final id = rawId is int
                  ? rawId
                  : (rawId is num ? rawId.toInt() : int.tryParse('$rawId'));
              _recordAvatarId(u, id);
            }
          }
          avatarIdToDelete = _lookupAvatarId(remoteTarget);
        }
      }
      if (!mounted) return;

      final targetKey = canonicalAvatarKey(targetAvatar);
      final remoteKey = canonicalAvatarKey(remoteTarget);
      final remainingAfter = _avatarUrls.where((u) {
        final k = canonicalAvatarKey(u);
        return k != targetKey && k != remoteKey;
      }).toList();
      final nextPrimary = remainingAfter.isNotEmpty ? remainingAfter.first : '';

      final result = await AuthService.deleteAvatar(
        avatarId: avatarIdToDelete,
        nextAvatarUrl: nextPrimary,
      );
      if (!mounted) return;

      if (result['success'] == true || result['status_code'] == 404) {
        if (account != null) {
          if (targetAvatar != null && targetAvatar.isNotEmpty) {
            await AvatarSyncService().removeAvatar(
              account.userId,
              targetAvatar,
              notify: false,
            );
          }
          if (remoteTarget != null &&
              remoteTarget.isNotEmpty &&
              remoteTarget != targetAvatar) {
            await AvatarSyncService().removeAvatar(
              account.userId,
              remoteTarget,
              notify: false,
            );
          }
        }
        if (!mounted) return;
        setState(() {
          _forgetAvatarId(targetAvatar);
          _forgetAvatarId(remoteTarget);
          if (avatarIdToDelete != null) {
            _avatarIds.remove(avatarIdToDelete);
          }
          _avatarUrls.removeWhere((u) {
            final k = canonicalAvatarKey(u);
            return k == targetKey || k == remoteKey;
          });
          _avatarUrl = _avatarUrls.isNotEmpty ? _avatarUrls.first : null;
          _avatarFile = null;
          _currentAvatarIndex = _avatarUrls.isEmpty
              ? 0
              : _currentAvatarIndex.clamp(0, _avatarUrls.length - 1);
        });

        if (account != null) {
          await _accountManager.updateAccountProfile(
            account.userId,
            avatarUrl: _avatarUrl ?? '',
          );
        }

        _saveSelfSnapshotToInstantCache();
        _updateTopLuminance();
        widget.onUpdate?.call();
        if (mounted) {
          _showToast(l10n.translate('profile_photo_deleted'));
        }
      } else {
        _showToast(l10n
            .translate('profile_photo_error')
            .replaceAll('{error}', result['message'] ?? ''));
      }
    } catch (e) {
      if (mounted) {
        _showToast(l10n
            .translate('profile_photo_error')
            .replaceAll('{error}', e.toString()));
      }
    } finally {
      if (mounted) {
        setState(() => _isProcessing = false);
      }
    }
  }

  void _syncChatInstantCacheAvatar(String cid, String? nextAvatarUrl) {
    final snap = ChatInstantCache.instance.getSync(cid);
    final effectiveAvatar = nextAvatarUrl ?? '';
    if (_chatDetails != null) {
      final nextAvatars = [
        for (int i = 0; i < _avatarUrls.length; i++)
          ChatAvatarItem(
            id: i < _avatarIds.length ? _avatarIds[i] : 0,
            avatarUrl: _avatarUrls[i],
          ),
      ];
      _chatDetails = _chatDetails!.copyWith(
        avatarUrl: effectiveAvatar,
        avatars: nextAvatars,
      );
      ChatInstantCache.instance.putChatDetails(_chatDetails!);
    } else if (snap?.chatDetails != null) {
      ChatInstantCache.instance.putChatDetails(
        snap!.chatDetails!.copyWith(avatarUrl: effectiveAvatar),
      );
    }
    if (snap?.chat != null) {
      ChatInstantCache.instance.putChatSummaries([
        snap!.chat!.copyWith(avatarUrl: effectiveAvatar),
      ]);
    }
  }

  Future<void> _pickGroupOrChannelAvatar() async {
    final cid = _resolvedChatId;
    if (cid == null || cid.isEmpty || !_canEditGroupOrChannelAvatar) return;
    final l10n = context.l10n;
    final hasAny =
        _avatarUrls.isNotEmpty || (_avatarUrl != null && _avatarUrl!.isNotEmpty);

    final AvatarPickResult? pick = await TheavAvatarPickerSheet.pickAndEdit(
      context: context,
      maskShape: AvatarShapeMask.circle,
      ctaMode: AvatarEditorCtaMode.setPhoto,
      subjectName: _getDisplayName(),
      canDeleteCurrent: hasAny,
    );
    if (!mounted || pick == null) return;

    if (pick.deletedCurrent) {
      await _performDeleteGroupOrChannelAvatarAt(0);
      return;
    }
    if (!pick.hasMedia) return;

    setState(() => _isProcessing = true);
    try {
      final res = await ChatService.uploadChatAvatar(
        cid,
        pick.file ?? File(pick.fileName),
        bytes: pick.bytes,
        fileName: pick.fileName,
        avatarCrop: pick.miniCrop?.toCompactParam(),
      );
      if (!mounted) return;

      if (res['success'] == true) {
        final returnedAvatars = res['avatars'] as List<ChatAvatarItem>?;
        final returnedUrl = (res['avatar_url'] ?? '').toString().trim();
        final returnedId = (res['avatar_id'] as num?)?.toInt();

        setState(() {
          if (returnedAvatars != null && returnedAvatars.isNotEmpty) {
            _avatarUrls = returnedAvatars
                .map((a) => a.avatarUrl.trim())
                .where((s) => s.isNotEmpty)
                .toList();
            _avatarIds = returnedAvatars
                .where((a) => a.avatarUrl.trim().isNotEmpty)
                .map((a) => a.id)
                .toList();
            for (final a in returnedAvatars) {
              if (a.avatarUrl.trim().isNotEmpty && a.id > 0) {
                _recordAvatarId(a.avatarUrl.trim(), a.id);
              }
            }
            _avatarUrl = returnedUrl.isNotEmpty
                ? returnedUrl
                : (_avatarUrls.isNotEmpty ? _avatarUrls.first : null);
          } else if (returnedUrl.isNotEmpty) {
            _avatarUrl = returnedUrl;
            final returnedKey = canonicalAvatarKey(returnedUrl);
            _avatarUrls.removeWhere(
              (u) => canonicalAvatarKey(u) == returnedKey,
            );
            _avatarUrls.insert(0, returnedUrl);
            if (returnedId != null && returnedId > 0) {
              _recordAvatarId(returnedUrl, returnedId);
              _avatarIds.remove(returnedId);
              _avatarIds.insert(0, returnedId);
            } else if (_avatarIds.isNotEmpty) {
              _avatarIds.insert(0, 0);
            }
          }
          _currentAvatarIndex = 0;
        });

        await AppDatabase().updateChatAvatar(cid, _avatarUrl);
        _syncChatInstantCacheAvatar(cid, _avatarUrl);
        ProfileInstantCache.instance.putGroupSnapshot(
          CachedGroupProfileSnapshot(
            chatId: cid,
            name: _nameController.text,
            description: _bio ?? '',
            inviteLink: _inviteLink,
            isPublic: _isPublic,
            historyForNew: _historyForNew,
            slowModeInterval: _slowModeInterval,
            memberCount: _memberCount,
            myRole: _myRole,
            avatarUrl: _avatarUrl,
            members: List<ProfileMemberItem>.from(_members),
            isMuted: _isMuted,
          ),
        );
        _updateTopLuminance();
        widget.onUpdate?.call();
        if (mounted) {
          _showToast(_tr(l10n, 'profile_photo_updated', 'Фото обновлено'));
        }
      } else {
        _showToast(
          res['message']?.toString() ?? 'Не удалось обновить фото',
        );
      }
    } catch (e) {
      if (mounted) {
        _showToast(l10n
            .translate('profile_photo_error')
            .replaceAll('{error}', e.toString()));
      }
    } finally {
      if (mounted) {
        setState(() => _isProcessing = false);
      }
    }
  }

  Future<void> _deleteGroupOrChannelAvatarAt(int index) async {
    final cid = _resolvedChatId;
    if (cid == null || cid.isEmpty || !_canEditGroupOrChannelAvatar) return;
    final l10n = context.l10n;

    final confirmed = await showTheavDialog<bool>(
      context: context,
      title: _tr(l10n, 'profile_delete_photo_confirm_title', 'Удалить фото?'),
      message: _tr(
        l10n,
        'avatar_delete_confirm_chat',
        'Удалить текущее фото чата?',
      ),
      actions: [
        TheavDialogAction<bool>(
          label: _tr(l10n, 'profile_cancel', 'Отмена'),
          result: false,
        ),
        TheavDialogAction<bool>(
          label: _tr(l10n, 'avatar_delete_photo', 'Удалить фото'),
          result: true,
          isDestructive: true,
        ),
      ],
    );
    if (confirmed != true || !mounted) return;
    await _performDeleteGroupOrChannelAvatarAt(index);
  }

  Future<void> _performDeleteGroupOrChannelAvatarAt(int index) async {
    final cid = _resolvedChatId;
    if (cid == null || cid.isEmpty) return;
    final l10n = context.l10n;

    HapticUtils.heavy();
    setState(() => _isProcessing = true);
    try {
      final safeIdx =
          _avatarUrls.isNotEmpty ? index.clamp(0, _avatarUrls.length - 1) : -1;
      final targetUrl = safeIdx >= 0 ? _avatarUrls[safeIdx] : _avatarUrl;
      int? avatarId = _lookupAvatarId(targetUrl);
      if (avatarId == null &&
          safeIdx >= 0 &&
          safeIdx < _avatarIds.length &&
          _avatarIds[safeIdx] > 0) {
        avatarId = _avatarIds[safeIdx];
      }

      final res = await ChatService.deleteChatAvatar(cid, avatarId: avatarId);
      if (!mounted) return;

      if (res['success'] == true) {
        final serverNextUrl = res['avatar_url']?.toString().trim();
        final targetKey = canonicalAvatarKey(targetUrl);
        setState(() {
          _forgetAvatarId(targetUrl);
          if (targetKey != null) {
            _avatarUrls.removeWhere(
              (u) => canonicalAvatarKey(u) == targetKey,
            );
          } else if (safeIdx >= 0 && safeIdx < _avatarUrls.length) {
            _avatarUrls.removeAt(safeIdx);
          }
          if (avatarId != null) {
            _avatarIds.remove(avatarId);
          } else if (safeIdx >= 0 && safeIdx < _avatarIds.length) {
            _avatarIds.removeAt(safeIdx);
          }
          if (serverNextUrl != null && serverNextUrl.isNotEmpty) {
            _avatarUrl = serverNextUrl;
            final nextKey = canonicalAvatarKey(serverNextUrl);
            final hasNext = _avatarUrls.any(
              (u) => canonicalAvatarKey(u) == nextKey,
            );
            if (!hasNext) {
              _avatarUrls.insert(0, serverNextUrl);
            }
          } else {
            _avatarUrl = _avatarUrls.isNotEmpty ? _avatarUrls.first : null;
          }
          _currentAvatarIndex = _avatarUrls.isEmpty
              ? 0
              : _currentAvatarIndex.clamp(0, _avatarUrls.length - 1);
        });

        await AppDatabase().updateChatAvatar(cid, _avatarUrl);
        _syncChatInstantCacheAvatar(cid, _avatarUrl);
        ProfileInstantCache.instance.putGroupSnapshot(
          CachedGroupProfileSnapshot(
            chatId: cid,
            name: _nameController.text,
            description: _bio ?? '',
            inviteLink: _inviteLink,
            isPublic: _isPublic,
            historyForNew: _historyForNew,
            slowModeInterval: _slowModeInterval,
            memberCount: _memberCount,
            myRole: _myRole,
            avatarUrl: _avatarUrl,
            members: List<ProfileMemberItem>.from(_members),
            isMuted: _isMuted,
          ),
        );
        _updateTopLuminance();
        widget.onUpdate?.call();
        if (mounted) {
          _showToast(_tr(l10n, 'profile_photo_deleted', 'Фото удалено'));
        }
      } else {
        _showToast(
          res['message']?.toString() ?? 'Не удалось удалить фото',
        );
      }
    } catch (e) {
      if (mounted) {
        _showToast(l10n
            .translate('profile_photo_error')
            .replaceAll('{error}', e.toString()));
      }
    } finally {
      if (mounted) {
        setState(() => _isProcessing = false);
      }
    }
  }

  String get _shortTargetName {
    final full = _getDisplayName().trim();
    if (full.isNotEmpty) return full.split(RegExp(r'\s+')).first;
    if (_usernameController.text.trim().isNotEmpty) {
      return '@${_usernameController.text.trim()}';
    }
    return context.trOr('profile_default_user', 'пользователя');
  }

  Future<void> _pickCustomAvatarForPeer() async {
    final uid = widget.userId;
    if (uid == null || uid.isEmpty || _peerIsBot) return;
    final l10n = context.l10n;
    final hasCustom = _contactEntry?.hasCustomAvatar == true;

    final AvatarPickResult? pick = await TheavAvatarPickerSheet.pickAndEdit(
      context: context,
      maskShape: AvatarShapeMask.circle,
      ctaMode: AvatarEditorCtaMode.setPhoto,
      subjectName: _shortTargetName,
      canDeleteCurrent: hasCustom,
    );
    if (!mounted || pick == null) return;

    if (pick.deletedCurrent) {
      await _confirmResetPeerCustomAvatar(skipConfirm: true);
      return;
    }
    if (!pick.hasMedia) return;

    setState(() => _isProcessing = true);
    try {
      final res = await ContactsService.setCustomAvatar(
        uid,
        pick.file ?? File(pick.fileName),
        bytes: pick.bytes,
        fileName: pick.fileName,
        avatarCrop: pick.miniCrop?.toCompactParam(),
      );
      if (!mounted) return;
      if (res['success'] == true) {
        final updated =
            (res['contact'] as ContactItem?) ?? ContactsService.getCached(uid);
        setState(() {
          _contactEntry = updated;
          _isInContacts = updated?.isContact == true;
          _currentAvatarIndex = 0;
          _syncPeerAvatarUrlsFromState();
        });
        _updateTopLuminance();
        widget.onUpdate?.call();
        _showToast(_tr(
          l10n,
          'contact_custom_photo_set',
          'Индивидуальное фото установлено',
        ));
      } else {
        _showToast(
          res['message']?.toString() ?? 'Не удалось установить фото',
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isProcessing = false);
      }
    }
  }

  Future<void> _suggestPhotoForPeer() async {
    final uid = widget.userId;
    if (uid == null || uid.isEmpty || _peerIsBot) return;
    final l10n = context.l10n;

    final AvatarPickResult? pick = await TheavAvatarPickerSheet.pickAndEdit(
      context: context,
      maskShape: AvatarShapeMask.circle,
      ctaMode: AvatarEditorCtaMode.suggestPhoto,
      subjectName: _shortTargetName,
    );
    if (!mounted || pick == null || !pick.hasMedia) return;

    setState(() => _isProcessing = true);
    try {
      final res = await ContactsService.suggestPhoto(
        uid,
        pick.file ?? File(pick.fileName),
        bytes: pick.bytes,
        fileName: pick.fileName,
        avatarCrop: pick.miniCrop?.toCompactParam(),
      );
      if (!mounted) return;
      if (res['success'] == true) {
        final chatId = (res['chat_id'] ?? res['chatId'] ?? '').toString().trim();
        if (chatId.isNotEmpty && (_resolvedChatId == null || _resolvedChatId!.isEmpty)) {
          _resolvedChatId = chatId;
        }
        _showToast(_tr(
          l10n,
          'contact_suggest_photo_sent',
          'Предложение фото отправлено',
        ));
      } else {
        _showToast(
          res['message']?.toString() ?? 'Не удалось предложить фото',
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isProcessing = false);
      }
    }
  }

  Future<void> _confirmResetPeerCustomAvatar({bool skipConfirm = false}) async {
    final uid = widget.userId;
    if (uid == null || uid.isEmpty) return;
    final l10n = context.l10n;

    if (!skipConfirm) {
      final confirmed = await showTheavDialog<bool>(
        context: context,
        title: _tr(l10n, 'contact_reset_photo_confirm_title', 'Сбросить фото?'),
        message: _tr(
          l10n,
          'contact_reset_photo_confirm_body',
          'Вернуть исходное фото профиля для {name}?',
        ).replaceAll('{name}', _shortTargetName),
        actions: [
          TheavDialogAction<bool>(
            label: _tr(l10n, 'profile_cancel', 'Отмена'),
            result: false,
          ),
          TheavDialogAction<bool>(
            label: _tr(
              l10n,
              'contact_reset_original_photo',
              'Вернуть исходное фото',
            ),
            result: true,
            isDestructive: true,
          ),
        ],
      );
      if (confirmed != true || !mounted) return;
    }

    HapticUtils.heavy();
    setState(() => _isProcessing = true);
    try {
      final res = await ContactsService.resetCustomAvatar(uid);
      if (!mounted) return;
      if (res['success'] == true) {
        final updated =
            (res['contact'] as ContactItem?) ?? ContactsService.getCached(uid);
        setState(() {
          _contactEntry = updated;
          _isInContacts = updated?.isContact == true;
          _currentAvatarIndex = 0;
          _syncPeerAvatarUrlsFromState();
        });
        _updateTopLuminance();
        widget.onUpdate?.call();
        _showToast(_tr(
          l10n,
          'contact_custom_photo_reset',
          'Исходное фото восстановлено',
        ));
      } else {
        _showToast(
          res['message']?.toString() ?? 'Не удалось сбросить фото',
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isProcessing = false);
      }
    }
  }

  void _showQrCode() {
    final l10n = context.l10n;
    final id = _isSelf
        ? (_accountManager.currentAccount?.userId ?? '')
        : (widget.userId ?? _resolvedChatId ?? '');
    final rawUname = _usernameController.text.trim();
    final String? qrLinkUrl = rawUname.isNotEmpty
        ? AppConfig.getHandleUrl(rawUname)
        : (_inviteLink.trim().isNotEmpty ? _inviteLink.trim() : null);
    if (qrLinkUrl == null) {
      _showToast('Установите @username в профиле, чтобы получить ссылку');
      return;
    }
    final uname = rawUname.isNotEmpty ? rawUname : qrLinkUrl;

    String? qrAvatarUrl = (_avatarUrls.isNotEmpty &&
            _currentAvatarIndex >= 0 &&
            _currentAvatarIndex < _avatarUrls.length)
        ? _avatarUrls[_currentAvatarIndex]
        : (_avatarUrls.isNotEmpty ? _avatarUrls.first : _avatarUrl);
    qrAvatarUrl = preferAvatarUrlWithCrop(
      qrAvatarUrl,
      <String?>[
        ..._avatarUrls,
        _avatarUrl,
        if (_isSelf) _accountManager.currentAccount?.avatarUrl,
        if (_isSelf) _accountManager.currentAccount?.localAvatarPath,
        if (_isUser) _contactEntry?.customAvatarUrl,
        if (_isUser) ContactsService.getCached(widget.userId)?.customAvatarUrl,
      ],
    );

    QrCodeDialog.show(
      context,
      userId: id,
      displayName: _getDisplayName(),
      username: uname,
      linkUrl: qrLinkUrl,
      avatarUrl: qrAvatarUrl,
      scanHintLabel: l10n.translate('profile_qr_scan_hint'),
    );
  }

  Future<void> _addBirthdayToCalendar() async {
    final parsed = _birthday;
    if (parsed == null) return;

    final l10n = AppLocalizations.of(context);
    final displayName = _getDisplayName().trim();
    final bdayLabel = l10n != null
        ? _tr(l10n, 'profile_birthday', 'День рождения')
        : 'День рождения';
    final capLabel = bdayLabel.isNotEmpty
        ? '${bdayLabel[0].toUpperCase()}${bdayLabel.substring(1)}'
        : 'День рождения';
    final title = displayName.isNotEmpty ? '$capLabel: $displayName' : capLabel;

    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    var nextBday = DateTime(now.year, parsed.month, parsed.day);
    if (nextBday.isBefore(today)) {
      nextBday = DateTime(now.year + 1, parsed.month, parsed.day);
    }
    final nextDay = nextBday.add(const Duration(days: 1));

    if (!kIsWeb && Platform.isAndroid) {
      try {
        const channel = MethodChannel('app.theaver.messenger/calendar');
        final startUtcMs =
            DateTime.utc(nextBday.year, nextBday.month, nextBday.day)
                .millisecondsSinceEpoch;
        final endUtcMs =
            DateTime.utc(nextDay.year, nextDay.month, nextDay.day)
                .millisecondsSinceEpoch;
        final ok = await channel.invokeMethod<bool>('addBirthdayEvent', {
          'title': title,
          'beginTime': startUtcMs,
          'endTime': endUtcMs,
          'beginTimeMillis': startUtcMs,
          'endTimeMillis': endUtcMs,
          'chooserTitle': capLabel,
        });
        if (ok == true) return;
      } catch (_) {
        // Fallback to .ics intent below if MethodChannel isn't registered yet
      }
    }

    try {
      String fmtDate(DateTime d) =>
          '${d.year.toString().padLeft(4, '0')}'
          '${d.month.toString().padLeft(2, '0')}'
          '${d.day.toString().padLeft(2, '0')}';

      final nowUtc = DateTime.now().toUtc();
      final dtStamp = '${fmtDate(nowUtc)}T'
          '${nowUtc.hour.toString().padLeft(2, '0')}'
          '${nowUtc.minute.toString().padLeft(2, '0')}'
          '${nowUtc.second.toString().padLeft(2, '0')}Z';

      final uid =
          'birthday-${widget.userId ?? 'self'}-${parsed.month}-${parsed.day}@theaver.app';
      final cleanTitle =
          title.replaceAll('\r', ' ').replaceAll('\n', ' ').trim();
      final icsContent = [
        'BEGIN:VCALENDAR',
        'VERSION:2.0',
        'PRODID:-//Theaver//Messenger//RU',
        'CALSCALE:GREGORIAN',
        'METHOD:PUBLISH',
        'BEGIN:VEVENT',
        'UID:$uid',
        'DTSTAMP:$dtStamp',
        'DTSTART:${fmtDate(nextBday)}T090000',
        'DTEND:${fmtDate(nextBday)}T100000',
        'RRULE:FREQ=YEARLY',
        'SUMMARY:$cleanTitle',
        'DESCRIPTION:$cleanTitle',
        'STATUS:CONFIRMED',
        'END:VEVENT',
        'END:VCALENDAR',
      ].join('\r\n');

      final tempDir = await getTemporaryDirectory();
      final icsFile = File('${tempDir.path}/birthday.ics');
      await icsFile.writeAsString(icsContent, flush: true);
      await OpenFile.open(icsFile.path, type: 'text/calendar');
    } catch (_) {}
  }

  Future<void> _openEditProfile() async {
    final result = await Navigator.push<Map<String, dynamic>>(
      context,
      SwipeBackPageRoute(
        builder: (_) => EditProfileScreen(
          initialName: _nameController.text,
          initialSurname: _surnameController.text,
          initialUsername: _usernameController.text,
          initialPhone: _phoneController.text,
          initialBio: _bio,
          initialBirthday: _birthday,
          initialEmail: _emailController.text,
          initialAvatarUrl: _avatarUrl,
        ),
      ),
    );

    if (result != null && mounted) {
      setState(() {
        if (result['name'] != null) _nameController.text = result['name'];
        if (result['surname'] != null) {
          _surnameController.text = result['surname'];
        }
        if (result['username'] != null) {
          _usernameController.text = result['username'];
        }
        if (result['phone'] != null) _phoneController.text = result['phone'];
        if (result.containsKey('bio')) _bio = result['bio'] as String?;
        if (result.containsKey('birthday')) {
          _birthday = result['birthday'] as DateTime?;
        }
        if (result['avatar_changed'] == true) {
          _avatarUrl = result['avatar_url'] as String?;
        }
        final updatedEmail = _accountManager.currentAccount?.email;
        if (updatedEmail != null && updatedEmail.isNotEmpty) {
          _emailController.text = updatedEmail;
        }
      });
      if (result['avatar_changed'] == true) {
        unawaited(_loadUserProfile());
      }
      _saveSelfSnapshotToInstantCache();
      unawaited(_updateTopLuminance());
      widget.onUpdate?.call();

      if (result['synced'] == false) {
        final l10n = context.l10n;
        GlassToastService().show(
          context,
          '${l10n.translate('edit_profile_sync_offline_title')}: ${l10n.translate('edit_profile_sync_offline_msg')}',
          duration: const Duration(seconds: 4),
        );
      }
    }
  }

  void _copyProfileLink() {
    final username = _usernameController.text.trim();
    String link;
    if (username.isNotEmpty) {
      link = AppConfig.getHandleUrl(username);
    } else if (_inviteLink.trim().isNotEmpty) {
      link = _inviteLink.trim();
    } else {
      _showToast('Установите @username в профиле, чтобы получить ссылку');
      return;
    }

    Clipboard.setData(ClipboardData(text: link));
    HapticUtils.selection();
    final isDark = Theme.of(context).brightness == Brightness.dark;
    _showToast(
      context.l10n.translate('profile_link_copied'),
      iconWidget: iconoir.Copy(
        width: 18,
        height: 18,
        color: isDark ? Colors.white : Colors.black87,
      ),
    );
  }

  void _openColorSettings() => _openCustomizationStudio(0);

  void _openCustomizationStudio(int initialTab) {
    Navigator.push(
      context,
      SwipeBackPageRoute(
        builder: (_) => ProfileCustomizationScreen(initialTab: initialTab),
      ),
    );
  }

  Future<void> _openManageBadgeSheet() async {
    final targetId = widget.userId;
    if (targetId == null || targetId.isEmpty) return;
    final current = PeerCustomizationCache.instance.getSync(targetId)?.badge;
    await ManageUserBadgeSheet.show(
      context,
      targetUserId: targetId,
      targetDisplayName: _getDisplayName(),
      currentBadge: current,
    );
    if (mounted) setState(() {});
  }

  // ============================================================
  // Обработка жестов и скролла
  // ============================================================

  void _updateSlotMeasurement({
    required double scrollOffset,
    required double topSpacerHeight,
  }) {
    if (_slotMeasurePostFrameScheduled) return;
    _slotMeasurePostFrameScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _slotMeasurePostFrameScheduled = false;
      if (!mounted) return;
      final stackCtx = _profileStackKey.currentContext;
      final slotCtx = _sectionPillSlotKey.currentContext;
      if (stackCtx == null || slotCtx == null) return;

      final stackBox = stackCtx.findRenderObject() as RenderBox?;
      final slotBox = slotCtx.findRenderObject() as RenderBox?;
      if (stackBox == null ||
          slotBox == null ||
          !stackBox.hasSize ||
          !slotBox.hasSize) {
        return;
      }

      final slotTopLeft =
          slotBox.localToGlobal(Offset.zero, ancestor: stackBox);
      final currentScroll =
          _scrollController.hasClients ? _scrollController.offset : scrollOffset;

      final prevPredicted = _hasSlotMeasurement
          ? (_measuredSlotStackY -
              (currentScroll - _measuredAtScrollOffset) +
              (topSpacerHeight - _measuredAtTopSpacerHeight))
          : -1000.0;

      _measuredSlotStackY = slotTopLeft.dy;
      _measuredAtScrollOffset = currentScroll;
      _measuredAtTopSpacerHeight = topSpacerHeight;

      if (!_hasSlotMeasurement ||
          (slotTopLeft.dy - prevPredicted).abs() > 1.0) {
        _hasSlotMeasurement = true;
        // Обновляем локально только позицию Positioned у ProfileSectionPill через ValueNotifier,
        // без полного setState() всего ProfileScreen на первом кадре перехода!
        _slotMeasureNotifier.value++;
        if (currentScroll > 20.0) {
          setState(() {});
        }
      } else {
        _hasSlotMeasurement = true;
      }
    });
  }

  void _handlePointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    if (_isAnyMenuOpen) {
      _closeAllMenus();
      return;
    }

    final isShiftPressed = HardwareKeyboard.instance.isShiftPressed;
    final dx = isShiftPressed && event.scrollDelta.dx == 0.0
        ? event.scrollDelta.dy
        : event.scrollDelta.dx;
    final dy = isShiftPressed && event.scrollDelta.dx == 0.0
        ? 0.0
        : event.scrollDelta.dy;

    if (dx.abs() > dy.abs() && dx.abs() > 0.5) {
      return;
    }

    if (dy == 0.0) return;
    _scrollByMouseDelta(dy);
  }

  void _ensureKeyboardFocus({bool allowStealFromOtherTile = false}) {
    if (!mounted) return;
    if (ModalRoute.of(context)?.isCurrent != true) return;
    final primary = FocusManager.instance.primaryFocus;
    if (primary?.context?.widget is EditableText) {
      final bool isInsideThisProfile =
          primary != null && primary.ancestors.contains(_keyboardFocusNode);
      if (isInsideThisProfile || !allowStealFromOtherTile) {
        return;
      }
    }
    if (!_keyboardFocusNode.hasFocus) {
      _keyboardFocusNode.requestFocus();
    }
  }

  void _handlePointerPanZoomStart(PointerPanZoomStartEvent event) {
    _panZoomCumDx = 0.0;
    _panZoomCumDy = 0.0;
    _panZoomAxisLock = 0;
  }

  void _handlePointerPanZoomUpdate(PointerPanZoomUpdateEvent event) {
    if (_isAnyMenuOpen) {
      _closeAllMenus();
      return;
    }
    final dx = -event.panDelta.dx;
    final dy = -event.panDelta.dy;

    if (_panZoomAxisLock == 1) {
      // Горизонтальный жест двумя пальцами (перелистывание фото или свайп «Назад»):
      // не перехватываем вертикальный скролл и не сворачиваем аватарку.
      return;
    }

    if (_panZoomAxisLock == 0) {
      _panZoomCumDx += dx;
      _panZoomCumDy += dy;
      if (_panZoomCumDx.abs() > 6.0 &&
          _panZoomCumDx.abs() > _panZoomCumDy.abs()) {
        _panZoomAxisLock = 1;
        return;
      }
      if (_panZoomCumDy.abs() > 6.0 &&
          _panZoomCumDy.abs() >= _panZoomCumDx.abs()) {
        _panZoomAxisLock = 2;
      } else if (dx.abs() > dy.abs() * 1.2 && dx.abs() > 0.5) {
        return;
      }
    }

    if (dy != 0.0) {
      _scrollByMouseDelta(dy);
    }
  }

  void _handlePointerPanZoomEnd(PointerPanZoomEndEvent event) {
    _panZoomCumDx = 0.0;
    _panZoomCumDy = 0.0;
    _panZoomAxisLock = 0;
  }

  void _scheduleWheelSnap() {
    _wheelSnapTimer?.cancel();
    _wheelSnapTimer =
        Timer(const Duration(milliseconds: 200), _snapHeaderAfterWheel);
  }

  void _scrollByMouseDelta(double wheelDy) {
    if (wheelDy == 0.0) return;
    _wheelSnapTimer?.cancel();
    _stopActiveScrollAnimations();
    _lastWheelDy = wheelDy;

    final screenWidth = TileViewportScope.widthOf(context);
    final statusBarHeight = MediaQuery.of(context).padding.top;
    final topOffset = statusBarHeight + 46.0;
    final collapseTrigger = _collapseTriggerDistanceFor(screenWidth, topOffset);
    final currentScroll =
        _scrollController.hasClients ? _scrollController.offset : 0.0;

    // 1. Прокрутка колёсика ВВЕРХ (wheelDy < 0, эквивалент тяги пальцем вниз dy > 0):
    if (wheelDy < 0) {
      double remainingUp = -wheelDy;

      if (!_isAvatarExpanded && currentScroll > 0.0) {
        final nextScroll = math.max(0.0, currentScroll - remainingUp);
        final consumed = currentScroll - nextScroll;
        if (_scrollController.hasClients) {
          _scrollController.jumpTo(nextScroll);
        }
        remainingUp -= consumed;
        // При возврате колёсиком снизу к 0 останавливаемся на шапке без случайного раскрытия фото.
        _scheduleWheelSnap();
        return;
      }

      if (_isAvatarExpanded) {
        if (_collapseSlideController.isAnimating) {
          _collapseSlideController.stop();
        }
        if (_collapseSlideUp > 0.0) {
          setState(() {
            _collapseSlideUp =
                (_collapseSlideUp - remainingUp).clamp(0.0, collapseTrigger);
          });
        }
        _scheduleWheelSnap();
        return;
      }

      if (_expandController.isAnimating) {
        _scheduleWheelSnap();
        return;
      }

      if (_pullPreviewController.isAnimating) {
        _pullPreviewController.stop();
      }
      _rawExpandDrag += remainingUp * _expandPullDamping;
      if (_rawExpandDrag >= _expandThreshold) {
        _autoExpandedInCurrentGesture = true;
        _pullPreviewProgress = 1.0;
        _animateToExpand(1.0, velocity: 700.0);
        _scheduleWheelSnap();
        return;
      }

      setState(() {
        _pullPreviewProgress =
            (_rawExpandDrag / _expandThreshold).clamp(0.0, 1.0);
      });
      _scheduleWheelSnap();
      return;
    }

    // 2. Прокрутка колёсика ВНИЗ (wheelDy > 0, эквивалент свайпа пальцем вверх dy < 0):
    final downDy = wheelDy;

    if (_isAvatarExpanded) {
      if (_collapseSlideController.isAnimating) {
        _collapseSlideController.stop();
      }
      if (_expandController.isAnimating) {
        _expandController.stop();
        _expandFactor = 1.0;
        _expandController.value = 1.0;
      }

      _collapseSlideUp += downDy;
      if (_collapseSlideUp >= collapseTrigger) {
        final overflowDy = _collapseSlideUp - collapseTrigger;
        _collapseSlideUp = collapseTrigger;
        _triggerAutoCollapse(velocity: -900.0);
        if (overflowDy > 0.01 && _scrollController.hasClients) {
          final maxScroll = _scrollController.position.maxScrollExtent;
          _scrollController.jumpTo(overflowDy.clamp(0.0, maxScroll));
        }
        _scheduleWheelSnap();
        return;
      }

      setState(() {});
      _scheduleWheelSnap();
      return;
    }

    if (_rawExpandDrag > 0.0 && !_expandController.isAnimating) {
      _rawExpandDrag = (_rawExpandDrag - downDy).clamp(0.0, _expandThreshold);
      setState(() {
        _pullPreviewProgress =
            (_rawExpandDrag / _expandThreshold).clamp(0.0, 1.0);
      });
      if (_rawExpandDrag > 0.0) {
        _scheduleWheelSnap();
        return;
      }
    }

    if (_scrollController.hasClients) {
      final maxScroll = _scrollController.position.maxScrollExtent;
      final target = (currentScroll + downDy).clamp(0.0, maxScroll);
      if ((target - currentScroll).abs() > 0.01) {
        _scrollController.jumpTo(target);
      }
    }

    _scheduleWheelSnap();
  }

  void _snapHeaderAfterWheel() {
    if (!mounted || _isPointerDown) return;
    _autoExpandedInCurrentGesture = false;

    if (_isAvatarExpanded) {
      if (_collapseSlideUp > 0.5) {
        _returnExpandedSlideToZero();
        return;
      }
      if (_expandFactor < 0.999 && !_expandController.isAnimating) {
        _animateToExpand(1.0);
      }
      return;
    }

    if ((_rawExpandDrag > 0.0 || _pullPreviewProgress > 0.001) &&
        !_expandController.isAnimating) {
      _returnPullPreviewToZero();
      return;
    }

    if (_expandFactor > 0.001 && !_expandController.isAnimating) {
      _animateToExpand(0.0);
      return;
    }

    if (!_scrollController.hasClients) return;
    final currentOffset = _scrollController.offset;
    final maxScroll = _scrollController.position.maxScrollExtent;
    final pseudoVel = _lastWheelDy * 6.0;
    final target = _resolveHeaderSettleTarget(
      currentOffset,
      maxScroll: maxScroll,
      scrollVelocity: pseudoVel,
    );
    if (target != null) {
      _animateHeaderSettleTo(target);
    }
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    if (ModalRoute.of(context)?.isCurrent != true) {
      return KeyEventResult.ignored;
    }
    final primaryFocus = FocusManager.instance.primaryFocus;
    if (primaryFocus?.context?.widget is EditableText) {
      return KeyEventResult.ignored;
    }

    if (event.logicalKey == LogicalKeyboardKey.arrowLeft ||
        event.logicalKey == LogicalKeyboardKey.arrowRight) {
      // Стрелки влево/вправо на экране профиля переключают фото профиля,
      // а не разделы («Стена / Медиа / ...»).
      if (_avatarUrls.length > 1 &&
          (_isAvatarExpanded || _expandFactor >= 0.85)) {
        if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
          _expandableAvatarKey.currentState?.previousPhoto();
        } else {
          _expandableAvatarKey.currentState?.nextPhoto();
        }
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    return KeyEventResult.ignored;
  }

  void _handleVerticalDragStart(DragStartDetails details) {
    _wheelSnapTimer?.cancel();
    _stopActiveScrollAnimations();
    if (_isAnyMenuOpen) {
      _ignoreDragForMenuDismiss = true;
      _closeAllMenus();
      return;
    }
    _ignoreDragForMenuDismiss = false;
    _isPointerDown = true;

    final currentScroll =
        _scrollController.hasClients ? _scrollController.offset : 0.0;
    _dragStartScrollOffset = currentScroll;
    _gestureStartedAtTop = currentScroll <= 2.0 && !_isAvatarExpanded;
    _overscrollGuardDrag = 0.0;
    _recentDragVelocityY = 0.0;
    _lastDragUpdateMicros =
        details.sourceTimeStamp?.inMicroseconds ?? 0;

    if (_pullPreviewController.isAnimating) {
      _pullPreviewController.stop();
      _rawExpandDrag = _pullPreviewProgress * _expandThreshold;
    }
    if (_collapseSlideController.isAnimating) {
      _collapseSlideController.stop();
    }
    if (_overExpandController.isAnimating) {
      _overExpandController.stop();
    }
    if (_expandController.isAnimating && _isAvatarExpanded) {
      if (_expandFactor < 0.45) {
        _expandController.stop();
        _isAvatarExpanded = false;
      } else {
        _expandController.stop();
        _expandFactor = 1.0;
        _expandController.value = 1.0;
      }
    }
    _didTriggerFullscreenOnOverPull = false;
    _autoExpandedInCurrentGesture = false;
  }

  void _handleVerticalDragUpdate(DragUpdateDetails details) {
    if (_ignoreDragForMenuDismiss || _isAnyMenuOpen) return;
    final dy = details.delta.dy;
    if (dy == 0.0) return;

    final int nowMicros = details.sourceTimeStamp?.inMicroseconds ?? 0;
    if (nowMicros > 0 && _lastDragUpdateMicros > 0) {
      final int dtMicros = nowMicros - _lastDragUpdateMicros;
      if (dtMicros >= 1000 && dtMicros <= 200000) {
        final double instVel = (dy / (dtMicros / 1e6)).clamp(-6000.0, 6000.0);
        _recentDragVelocityY = _recentDragVelocityY == 0.0
            ? instVel
            : (_recentDragVelocityY * 0.45 + instVel * 0.55);
      }
    }
    if (nowMicros > 0) {
      _lastDragUpdateMicros = nowMicros;
    }

    final screenWidth = TileViewportScope.widthOf(context);
    final screenHeight = TileViewportScope.heightOf(context);
    final statusBarHeight = MediaQuery.of(context).padding.top;
    final topOffset = statusBarHeight + 46.0;
    final collapseTrigger = _collapseTriggerDistanceFor(screenWidth, topOffset);
    final currentScroll =
        _scrollController.hasClients ? _scrollController.offset : 0.0;

    // 1. Движение пальца ВНИЗ (dy > 0):
    if (dy > 0) {
      double remainingDy = dy;

      if (!_isAvatarExpanded && currentScroll > 0.0) {
        final nextScroll = math.max(0.0, currentScroll - remainingDy);
        final consumed = currentScroll - nextScroll;
        if (_scrollController.hasClients) {
          _scrollController.jumpTo(nextScroll);
        }
        remainingDy -= consumed;
        if (remainingDy <= 0.01) {
          return;
        }
      }

      if (_isAvatarExpanded) {
        // Если развёрнутое фото было сдвинуто вверх (_collapseSlideUp > 0), а палец пошёл обратно вниз —
        // плавно опускаем фото обратно к полному квадрату 1:1 без уменьшения ширины.
        if (_collapseSlideUp > 0.0) {
          setState(() {
            _collapseSlideUp =
                (_collapseSlideUp - remainingDy).clamp(0.0, collapseTrigger);
          });
          return;
        }

        if (_autoExpandedInCurrentGesture || _expandController.isAnimating) {
          return;
        }

        if (_expandFactor >= 0.98) {
          if (_didTriggerFullscreenOnOverPull) return;
          _overExpandController.stop();

          final maxPullDistance =
              math.max(120.0, (screenHeight - screenWidth) / 2.0);
          final overDelta = remainingDy / maxPullDistance;
          final nextOver = (_overExpandProgress + overDelta).clamp(0.0, 1.0);

          setState(() {
            _expandFactor = 1.0;
            _expandController.value = 1.0;
            _overExpandProgress = nextOver;
          });

          if (nextOver >= 0.46 && !_didTriggerFullscreenOnOverPull) {
            _didTriggerFullscreenOnOverPull = true;
            HapticUtils.impact();
            _openFullAvatarViewer(fromOverPull: true);
          }
          return;
        }
      }

      // Если аватарка прямо сейчас сворачивается из квадрата, а палец явно потянул обратно вниз (>= 42dp):
      if (_expandController.isAnimating && !_isAvatarExpanded) {
        _rawExpandDrag += remainingDy;
        if (_rawExpandDrag >= 42.0) {
          _expandController.stop();
          _autoExpandedInCurrentGesture = true;
          _animateToExpand(1.0, velocity: 700.0);
        }
        return;
      }

      if (_expandController.isAnimating) {
        return;
      }

      // Если жест начался из глубины прокрученного списка, гасим инерционный упор в 0,
      // чтобы обычный возврат к верху профиля не раскрывал аватарку случайно.
      if (!_gestureStartedAtTop) {
        const double guardBand = 48.0;
        if (_overscrollGuardDrag < guardBand) {
          final guardConsumed =
              math.min(remainingDy, guardBand - _overscrollGuardDrag);
          _overscrollGuardDrag += guardConsumed;
          remainingDy -= guardConsumed;
          if (remainingDy <= 0.01) {
            return;
          }
        }
      }

      final effectiveDamping =
          _gestureStartedAtTop ? _expandPullDamping : 0.48;
      _rawExpandDrag += remainingDy * effectiveDamping;
      if (_rawExpandDrag >= _expandThreshold) {
        _autoExpandedInCurrentGesture = true;
        _pullPreviewProgress = 1.0;
        _animateToExpand(1.0, velocity: 700.0);
        return;
      }

      setState(() {
        _pullPreviewProgress =
            (_rawExpandDrag / _expandThreshold).clamp(0.0, 1.0);
      });
      return;
    }

    // 2. Движение пальца ВВЕРХ (dy < 0):
    if (_overExpandProgress > 0.0 && !_didTriggerFullscreenOnOverPull) {
      final maxPullDistance =
          math.max(120.0, (screenHeight - screenWidth) / 2.0);
      final overDelta = dy / maxPullDistance;
      final nextOver = (_overExpandProgress + overDelta).clamp(0.0, 1.0);
      setState(() {
        _overExpandProgress = nextOver;
      });
      return;
    }

    if (_isAvatarExpanded) {
      if (_expandController.isAnimating) {
        _expandController.stop();
        _expandFactor = 1.0;
        _expandController.value = 1.0;
      }

      // Фаза 1 (точно как в классическом мессенджере `ProfileActivity.java:8831-8850`):
      // аватарка остаётся полноширинной (`width = screenWidth`, `borderRadius = 0`),
      // плавно уезжая/подрезаясь вверх вместе с контентом на `_collapseSlideUp` (~125dp).
      // Только когда пройдено `collapseTrigger` (`expandProgress < 0.33`), включается Фаза 2 —
      // быстрое обтекаемое сворачивание в круг `110dp` с продолжением скролла списка!
      _collapseSlideUp += (-dy);
      if (_collapseSlideUp >= collapseTrigger) {
        final overflowUp = _collapseSlideUp - collapseTrigger;
        _collapseSlideUp = collapseTrigger;
        _triggerAutoCollapse(
          velocity: math.min(-900.0, _recentDragVelocityY),
        );
        if (overflowUp > 0.01 && _scrollController.hasClients) {
          final maxScroll = _scrollController.position.maxScrollExtent;
          _scrollController.jumpTo(overflowUp.clamp(0.0, maxScroll));
        }
        return;
      }

      setState(() {});
      return;
    }

    // Если пользователь чуть потянул круглую аватарку вниз (не дойдя до порога) и повёл вверх:
    if ((_rawExpandDrag > 0.0 || _pullPreviewProgress > 0.001) &&
        !_expandController.isAnimating) {
      _rawExpandDrag =
          (_rawExpandDrag + dy * _expandPullDamping).clamp(0.0, _expandThreshold);
      setState(() {
        _pullPreviewProgress =
            (_rawExpandDrag / _expandThreshold).clamp(0.0, 1.0);
      });
      if (_rawExpandDrag > 0.0) {
        return;
      }
    }
    _overscrollGuardDrag = 0.0;

    // Сразу прокручиваем основной список профиля (в том числе параллельно с финальной доводкой в круг!)
    if (_scrollController.hasClients) {
      final maxScroll = _scrollController.position.maxScrollExtent;
      final target = (currentScroll - dy).clamp(0.0, maxScroll);
      _scrollController.jumpTo(target);
    }
  }

  void _handleVerticalDragEnd(DragEndDetails details) {
    _isPointerDown = false;
    if (_ignoreDragForMenuDismiss || _isAnyMenuOpen) {
      _ignoreDragForMenuDismiss = false;
      return;
    }

    final velocity = details.primaryVelocity ?? 0.0;

    if (_overExpandProgress > 0.0) {
      if (!_didTriggerFullscreenOnOverPull &&
          (velocity > 650.0 || _overExpandProgress >= 0.38)) {
        _didTriggerFullscreenOnOverPull = true;
        HapticUtils.impact();
        _openFullAvatarViewer(fromOverPull: true);
      } else if (!_didTriggerFullscreenOnOverPull) {
        _overExpandController.value = _overExpandProgress;
        _overExpandController.reverse();
      }
      _didTriggerFullscreenOnOverPull = false;
      _autoExpandedInCurrentGesture = false;
      return;
    }

    _didTriggerFullscreenOnOverPull = false;
    _autoExpandedInCurrentGesture = false;

    if (_isAvatarExpanded) {
      // В Theaver до порога `expandProgress < 0.33` отпускание пальца плавно возвращает фото вниз (`EASE_OUT_QUINT`),
      // а резкий уверенный свайп вверх (`velocity <= -920`) сворачивает аватарку в круг.
      if (velocity <= -920.0 && _collapseSlideUp >= 18.0) {
        _triggerAutoCollapse(velocity: velocity);
        if (velocity < -1850.0 && _scrollController.hasClients) {
          final maxScroll = _scrollController.position.maxScrollExtent;
          final fullHeaderSnap =
              math.min(_headerCollapseSnapExtent, maxScroll);
          if (fullHeaderSnap > 1.0) {
            _animateHeaderSettleTo(fullHeaderSnap, velocity: -velocity);
          }
        }
      } else if (_collapseSlideUp > 0.5) {
        _returnExpandedSlideToZero();
      } else if (_expandFactor < 0.999 && !_expandController.isAnimating) {
        _animateToExpand(1.0, velocity: velocity);
      }
      return;
    }

    // Недотянутый предпросмотр круглой аватарки вниз: раскрываем только при явном сильном флинге вниз,
    // иначе плавно возвращаем круг 138dp -> 110dp.
    if ((_rawExpandDrag > 0.0 || _pullPreviewProgress > 0.001) &&
        !_expandController.isAnimating) {
      if (velocity > 1050.0 && _rawExpandDrag >= 26.0) {
        _pullPreviewProgress = math.max(_pullPreviewProgress, 0.65);
        _animateToExpand(1.0, velocity: velocity);
      } else {
        _returnPullPreviewToZero();
      }
      return;
    }
    _overscrollGuardDrag = 0.0;

    if (_expandFactor > 0.001 && !_expandController.isAnimating) {
      if (velocity > 850.0) {
        _animateToExpand(1.0, velocity: velocity);
      } else {
        _animateToExpand(0.0, velocity: velocity);
      }
      return;
    }

    // Настоящая нативная инерция ClampingScrollSimulation + плавная доводка шапки прямо к инфо-панели
    if (_scrollController.hasClients) {
      final currentOffset = _scrollController.offset;
      final maxScroll = _scrollController.position.maxScrollExtent;
      if (maxScroll <= 0.5) return;

      final fullHeaderSnap = math.min(_headerCollapseSnapExtent, maxScroll);
      final startedNearTop = _dragStartScrollOffset < fullHeaderSnap * 0.5;
      final scrollVelocity = -velocity; // > 0 вниз по списку, < 0 обратно к верху

      if (scrollVelocity.abs() < 90.0) {
        final target = _resolveHeaderSettleTarget(
          currentOffset,
          maxScroll: maxScroll,
          scrollVelocity: scrollVelocity,
          startedNearTop: startedNearTop,
        );
        if (target != null) {
          _animateHeaderSettleTo(target, velocity: scrollVelocity);
        }
        return;
      }

      final sim = ClampingScrollSimulation(
        position: currentOffset,
        velocity: scrollVelocity,
      );
      final naturalEnd = sim.x(double.infinity).clamp(0.0, maxScroll);

      if (fullHeaderSnap > 1.0 &&
          naturalEnd > 0.5 &&
          naturalEnd < fullHeaderSnap - 0.5) {
        final target = _resolveHeaderSettleTarget(
          naturalEnd,
          maxScroll: maxScroll,
          scrollVelocity: scrollVelocity,
          startedNearTop: startedNearTop,
        );
        if (target != null) {
          _animateHeaderSettleTo(target, velocity: scrollVelocity);
          return;
        }
      }

      if (naturalEnd <= 0.5 && currentOffset <= fullHeaderSnap) {
        _animateHeaderSettleTo(0.0, velocity: scrollVelocity);
        return;
      }

      _activeBallisticSim = sim;
      _ballisticScrollController.animateWith(sim);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Consumer<LiquidGlassProvider>(
      builder: (context, glassProvider, _) {
        final glassEnabled = glassProvider.enabled;
        final isLite = glassProvider.isLite;
        return _buildProfileLayout(
          context,
          isGlass: glassEnabled,
          isLite: isLite,
        );
      },
    );
  }

  Widget _textHeroFlightShuttleBuilder(
    BuildContext flightContext,
    Animation<double> animation,
    HeroFlightDirection flightDirection,
    BuildContext fromHeroContext,
    BuildContext toHeroContext,
  ) {
    final targetWidget = flightDirection == HeroFlightDirection.push
        ? toHeroContext.widget
        : fromHeroContext.widget;
    return Material(
      type: MaterialType.transparency,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.center,
        child: targetWidget,
      ),
    );
  }

  void _openFullAvatarViewer({bool fromOverPull = false}) async {
    final effectiveUrls = <String>[];
    if (_avatarUrls.isNotEmpty) {
      effectiveUrls.addAll(_avatarUrls);
    } else if (_avatarUrl != null && _avatarUrl!.isNotEmpty) {
      effectiveUrls.add(_avatarUrl!);
    } else if (_avatarFile != null) {
      effectiveUrls.add(_avatarFile!.path);
    }

    if (effectiveUrls.isEmpty) {
      if (_isSelf) {
        _pickImage();
      } else if (_canEditGroupOrChannelAvatar) {
        _pickGroupOrChannelAvatar();
      } else if (_canEditGroupOrChannel) {
        _openEditGroupOrChannel();
      } else if (_isUser && !_peerIsBot) {
        _pickCustomAvatarForPeer();
      }
      return;
    }

    final currentIndex =
        _currentAvatarIndex.clamp(0, effectiveUrls.length - 1);

    // Если открываем из свёрнутого круга — переключаем тег Hero на внутренний перед пушем маршрута
    if (_expandFactor < 0.85 && !_isAvatarViewerOpen) {
      setState(() {
        _isAvatarViewerOpen = true;
      });
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
    } else {
      _isAvatarViewerOpen = true;
    }

    if (fromOverPull) {
      // После старта Hero-перелёта плавно возвращаем смещение интерфейса на экране профиля к 0,
      // пока сама аватарка летит в центр полноэкранного просмотрщика.
      Future.delayed(const Duration(milliseconds: 60), () {
        if (mounted) {
          _overExpandController.value = _overExpandProgress;
          _overExpandController.reverse();
        }
      });
    }

    final l10n = context.l10n;
    final bool peerHasCustomAvatar =
        _isUser && !_peerIsBot && (_contactEntry?.hasCustomAvatar == true);

    await AvatarGalleryViewer.open(
      context,
      avatarUrls: effectiveUrls,
      initialIndex: currentIndex,
      displayName: _getDisplayName(),
      firstIsCustomAvatar: peerHasCustomAvatar,
      customAvatarBadgeText: _tr(
        l10n,
        'contact_custom_photo_badge',
        'Персональное фото',
      ),
      customDeleteLabel: peerHasCustomAvatar
          ? _tr(
              l10n,
              'contact_reset_original_photo',
              'Вернуть исходное фото',
            )
          : null,
      onChoosePhoto: _isSelf
          ? _pickImage
          : (_canEditGroupOrChannelAvatar
              ? _pickGroupOrChannelAvatar
              : ((_isUser && !_peerIsBot) ? _pickCustomAvatarForPeer : null)),
      canDeleteAt: peerHasCustomAvatar ? (idx) => idx == 0 : null,
      onDelete: _isSelf
          ? (index) => _deleteAvatarAt(index)
          : (_canEditGroupOrChannelAvatar
              ? (index) => _deleteGroupOrChannelAvatarAt(index)
              : (peerHasCustomAvatar
                  ? (index) {
                      if (index == 0) {
                        _confirmResetPeerCustomAvatar();
                      }
                    }
                  : null)),
      onBeforeCloseSyncIndex: (index) {
        if (mounted && _currentAvatarIndex != index) {
          _setCurrentAvatarIndex(index);
        }
      },
    );

    if (mounted) {
      bool refreshPalette = false;
      setState(() {
        _isAvatarViewerOpen = false;
        if (_expandFactor < 0.5) {
          refreshPalette = _applyAvatarIndexInState(0);
        }
      });
      if (refreshPalette) {
        unawaited(_updateTopLuminance());
      }
    }
  }

  // ============================================================
  // Основная раскладка профиля (Liquid Glass & Material)
  // ============================================================

  Widget _buildProfileLayout(
    BuildContext context, {
    required bool isGlass,
    required bool isLite,
  }) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    final profileTheme = context.watch<ProfileThemeProvider>();
    PeerCustomizationCache custCache;
    try {
      custCache = context.watch<PeerCustomizationCache>();
    } on ProviderNotFoundException {
      custCache = PeerCustomizationCache.instance;
    }
    final PeerCustomization? activeCustomization = _isSelf
        ? profileTheme.ownCustomization
        : (_isUser && widget.userId != null && widget.userId!.isNotEmpty
            ? custCache.getSync(widget.userId!)
            : null);
    final bool hasRealPhoto =
        _avatarUrls.isNotEmpty || _avatarFile != null;
    final ProfileColorPreset? rawPreset = _getActiveColorPreset(profileTheme);
    // Для групп, каналов и профилей без явного пресета используем «В цвет фото»
    // по умолчанию, если у профиля есть аватарка.
    final ProfileColorPreset? effectiveRawPreset = rawPreset ??
        (hasRealPhoto ? ProfileColorPresets.autoPhoto : null);
    final palette = context.theav;
    final ProfileColorPreset? activePreset =
        (effectiveRawPreset != null &&
                (!effectiveRawPreset.isPhotoAdaptive || hasRealPhoto))
            ? effectiveRawPreset.resolveForDisplay(
                metrics: _avatarMetrics,
                isDark: isDark,
                fallbackBackground: palette.background,
              )
            : null;

    Color backgroundColor = palette.background;
    if (activePreset != null) {
      if (activePreset.isGradient && activePreset.gradientColors != null) {
        backgroundColor = activePreset.gradientColors!.last;
      } else {
        backgroundColor = activePreset.backgroundColor;
      }
    }

    // Все цветные пресеты (включая «В цвет фото» в светлой и тёмной теме)
    // формируют насыщенную подложку с чётким белым текстом и светлыми иконками.
    final bool hasColoredTheme = activePreset != null;
    final bool effectiveIsDark = isDark || hasColoredTheme;
    final onSurfaceColor =
        hasColoredTheme ? Colors.white : palette.onSurface;

    final List<Color> backdropGradientColors = (activePreset != null &&
            activePreset.isGradient &&
            activePreset.gradientColors != null &&
            activePreset.gradientColors!.length >= 2)
        ? activePreset.gradientColors!
        : <Color>[backgroundColor, backgroundColor];

    final screenWidth = TileViewportScope.widthOf(context);
    final screenHeight = TileViewportScope.heightOf(context);
    final statusBarHeight = MediaQuery.of(context).padding.top;

    // Шапка расположена ниже полосок-индикаторов фотографий (которые находятся на statusBarHeight + 6.0)
    final headerTopY = statusBarHeight + 14.0;
    const headerHeight = 44.0;
    final topOffset = headerTopY + headerHeight - 12.0;

    final scrollOffset = (_scrollController.hasClients
            ? _scrollController.offset
            : 0.0)
        .clamp(0.0, double.infinity);

    final m = _expandFactor.clamp(0.0, 1.0);
    final pullPreviewEased =
        Curves.easeOutQuad.transform(_pullPreviewProgress.clamp(0.0, 1.0));
    final previewDownShift = 16.0 * pullPreviewEased * (1.0 - m);

    final activeCutout = DisplayCutoutService.instance.resolveForContext(
      context,
      viewportKey: _profileStackKey,
    );
    final metaballTargetGeom = ProfileAvatarMetaballGeometry.compute(
      scrollOffset: scrollOffset,
      screenWidth: screenWidth,
      statusBarHeight: statusBarHeight,
      topOffset: topOffset,
      cutout: activeCutout,
    );

    final extraOverPullSize = 36.0 *
        Curves.easeOutCubic.transform(_overExpandProgress.clamp(0.0, 1.0));

    // В развёрнутом режиме (_isAvatarExpanded == true) активный сдвиг вверх равен _collapseSlideUp;
    // в момент пересечения порога сворачивания (_isAvatarExpanded == false) стартовая высота прямоугольника
    // фиксируется через _collapseMorphStartSlideUp, обеспечивая 0.0px скачка между Фазой 1 (уход вверх) и Фазой 2 (сжатие в круг).
    // Само фото остаётся честным квадратом 1:1 (`screenWidth x screenWidth`), а ниже его кромки
    // шейдер theav_blur бесшовно продолжает зеркальную размытую «юбку» под ник, статус и кнопки.
    final double fullExpandedBaseHeight = screenWidth;
    final activeExpandedSlideUp =
        _isAvatarExpanded ? _collapseSlideUp : _collapseMorphStartSlideUp;
    final expandedTargetHeight =
        math.max(110.0, fullExpandedBaseHeight - activeExpandedSlideUp);

    final collapsedAnchorCenter =
        metaballTargetGeom.avatarCenter + Offset(0.0, previewDownShift);

    final baseAvatarWidth = ExpandableAvatar.calculateAvatarSize(
      screenWidth,
      m,
      pullPreviewProgress: _pullPreviewProgress,
      collapsedSizeOverride: metaballTargetGeom.avatarDiameter,
    );
    final baseAvatarHeight = ExpandableAvatar.calculateAvatarSize(
      expandedTargetHeight,
      m,
      pullPreviewProgress: _pullPreviewProgress,
      collapsedSizeOverride: metaballTargetGeom.avatarDiameter,
    );

    final currentWidth = baseAvatarWidth + extraOverPullSize;
    final currentHeight = baseAvatarHeight + extraOverPullSize;

    final double collapseTrigger =
        _collapseTriggerDistanceFor(screenWidth, topOffset);
    final double expandedSlideFactor =
        (1.0 - (activeExpandedSlideUp / math.max(1.0, collapseTrigger)))
            .clamp(0.0, 1.0);
    final double targetMirrorSkirt = hasRealPhoto
        ? ((screenWidth * 0.30).clamp(110.0, 136.0) * expandedSlideFactor)
        : 0.0;
    final double activeMirrorSkirt =
        ExpandableAvatar.calculateActiveMirrorSkirt(
      targetMirrorSkirt,
      m,
      hasRealPhoto: hasRealPhoto,
    );
    final double avatarTotalHeight = currentHeight + activeMirrorSkirt;

    // Линейная интерполяция центра аватарки от целевого центра круга/метабола (`m = 0`)
    // к центру раскрытого/подрезанного фото (`m = 1`): исключает квадратичный уход вверх
    // (`-m*(1-m)*(H-d)/2` до -70dp) и резкий прыжок вниз при быстром сворачивании.
    final double expandedCenterX = screenWidth * 0.5;
    final double expandedCenterY = expandedTargetHeight * 0.5;
    final double avatarCenterX =
        ui.lerpDouble(collapsedAnchorCenter.dx, expandedCenterX, m)!;
    final double avatarCenterY =
        ui.lerpDouble(collapsedAnchorCenter.dy, expandedCenterY, m)!;
    final double avatarLeft = avatarCenterX - currentWidth * 0.5;
    final double avatarTopY = avatarCenterY - baseAvatarHeight * 0.5;

    final blurProgress = ((m - 0.15) / 0.85).clamp(0.0, 1.0);
    final blurFactor = Curves.easeOutCubic.transform(blurProgress);

    const double bottomCollapseOverlap = 0.0;

    final collapsedSpacerHeight = topOffset +
        ExpandableAvatar.calculateCollapsedPreviewSize(
          pullPreviewProgress: _pullPreviewProgress,
          expandFactor: m,
        ) +
        previewDownShift;

    // В раскрытом виде (m = 1.0) ник, статус и ряд круглых кнопок ложатся поверх
    // нижней размытой зеркальной юбки фото, а юбка полностью растворяется
    // прямо над карточкой информации (как в референсе).
    final double maxSafeOverlap = math.min(
      166.0,
      math.max(
        0.0,
        (expandedTargetHeight + targetMirrorSkirt) - (topOffset + 120.0),
      ),
    );
    final double expandedSpacerHeight = math.max(
      topOffset + 80.0,
      expandedTargetHeight +
          extraOverPullSize +
          targetMirrorSkirt -
          (hasRealPhoto ? maxSafeOverlap * expandedSlideFactor : 0.0),
    );
    final topSpacerHeight = math.max(
      0.0,
      ui.lerpDouble(
        collapsedSpacerHeight,
        expandedSpacerHeight,
        m,
      )!,
    );

    final double bottomLum = _avatarMetrics?.bottomLuminance ?? 0.5;
    // Чистое плавное альфа-растворение размытой зеркальной юбки без «молочной»
    // заливки и без тёмной горизонтальной полосы поверх нижней части аватарки;
    // читаемость ника и статуса обеспечивают мягкие адаптивные тени самих букв.
    const Color heroTransitionTintColor = Colors.black;
    const double heroTintOpacity = 0.0;
    const double textReadabilityScrimOpacity = 0.0;
    final double expandedTextShadowAlpha =
        (0.45 + bottomLum * 0.25).clamp(0.45, 0.70);

    final bool useExpandedAvatarLayer =
        m > 0.004 || _pullPreviewProgress > 0.002;

    // Плавный вес скролл-эффектов (`0` при раскрытой аватарке, `1` при свёрнутом круге):
    // исключает резкий однокадровый скачок кнопок, заголовка и шапки в момент `m -> 0`
    // во время быстрого сворачивания с одновременной прокруткой вверх.
    final double collapsedScrollBlend = (1.0 - m).clamp(0.0, 1.0);
    final buttonsCollapseProgress =
        ((scrollOffset / _headerCollapseSnapExtent).clamp(0.0, 1.0)) *
            collapsedScrollBlend;

    if (!_isLoading) {
      _updateSlotMeasurement(
        scrollOffset: scrollOffset,
        topSpacerHeight: topSpacerHeight,
      );
    }

    final currentSlotY = _hasSlotMeasurement
        ? (_measuredSlotStackY -
            (scrollOffset - _measuredAtScrollOffset) +
            (topSpacerHeight - _measuredAtTopSpacerHeight))
        : (topSpacerHeight + 290.0 - scrollOffset);

    // Капсула разделов останавливается ровно на одном уровне с кнопками "<" и "•••"
    final minPillTopY = headerTopY;

    // Прогресс приближения кнопки "Стена / Медиа / ..." к верхнему краю экрана:
    // карточка информации плавно ускоряется вверх и полностью уходит за верхнюю границу экрана (y < 0),
    // а для строки состояния включается ProgressiveEdgeBlur (затемнение + размытие).
    final double distanceToTopBar = currentSlotY - headerTopY;
    final double pillApproachProgress =
        ((1.0 - (distanceToTopBar / 150.0)).clamp(0.0, 1.0)) *
            collapsedScrollBlend;
    final double infoCardExitOffset =
        -Curves.easeInQuad.transform(pillApproachProgress) *
            (statusBarHeight + 115.0);
    final double statusBarDimProgress =
        Curves.easeInOutCubic.transform(pillApproachProgress);
    final double statusBarEdgeProgress = math.max(
      blurFactor,
      statusBarDimProgress,
    ).clamp(0.0, 1.0);

    final isPhotoTopLight = _topLuminance > 0.62;
    final bool isHeaderOverExpandedPhoto = m > 0.38 && hasRealPhoto;
    final bool headerIsDark =
        isHeaderOverExpandedPhoto ? !isPhotoTopLight : effectiveIsDark;
    final resolvedBannerUrl =
        AppConfig.resolveMediaUrl(activeCustomization?.profileBannerUrl);
    final double bannerOpacity = ((1.0 - (_expandFactor * 3.0)) *
            (1.0 -
                (scrollOffset /
                    ProfileAvatarMetaballGeometry.defaultCollapseExtent)))
        .clamp(0.0, 1.0);
    final targetIconBrightness = isHeaderOverExpandedPhoto
        ? (isPhotoTopLight ? Brightness.dark : Brightness.light)
        : (effectiveIsDark ? Brightness.light : Brightness.dark);

    final overlayStyle = SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: targetIconBrightness,
      statusBarBrightness: targetIconBrightness == Brightness.dark
          ? Brightness.light
          : Brightness.dark,
    );

    // Цвет иконок верхней шапки (< и •••): адаптируется к реальной яркости
    // верхней полосы фото при раскрытии, чтобы иконки не сливались на тёмном верху.
    final headerIconColor = headerIsDark
        ? Colors.white.withValues(alpha: 0.94)
        : palette.onSurface;

    final sections = _buildSections(l10n);
    final int safeSectionIdx =
        _selectedSectionIndex.clamp(0, math.max<int>(0, sections.length - 1));

    final double avatarHideProgress =
        ((scrollOffset / ProfileAvatarMetaballGeometry.defaultCollapseExtent)
                .clamp(0.0, 1.0)) *
            collapsedScrollBlend;
    final double expandedFadeRgb =
        ui.lerpDouble(metaballTargetGeom.avatarRgbScale, 1.0, m)!;
    final double expandedFadeAlpha =
        ui.lerpDouble(metaballTargetGeom.avatarAlpha, 1.0, m)!;
    final String? effectiveChatAvatarHeroTag = (_expandFactor >= 0.85 ||
            _isAvatarViewerOpen ||
            avatarHideProgress > 0.55)
        ? null
        : 'profile_avatar_$_heroKey';

    return PopScope(
      canPop: !_isAnyMenuOpen,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        if (_isAnyMenuOpen) {
          _closeAllMenus();
        }
      },
      child: ProfileMaterialBackdropScope(
        backdropColor: activePreset?.sampleColorAt(0.55),
        accentColor: activePreset?.ringColor,
        child: Builder(
          builder: (context) => AnnotatedRegion<SystemUiOverlayStyle>(
        value: overlayStyle,
        child: Scaffold(
          backgroundColor: backgroundColor,
          body: _isLoading
              ? Center(
                  child: CircularProgressIndicator(color: palette.primary))
              : Focus(
                  focusNode: _keyboardFocusNode,
                  autofocus: true,
                  onKeyEvent: _handleKeyEvent,
                  child: Listener(
                    behavior: HitTestBehavior.translucent,
                    onPointerDown: (_) =>
                        _ensureKeyboardFocus(allowStealFromOtherTile: true),
                    onPointerSignal: _handlePointerSignal,
                    onPointerPanZoomStart: _handlePointerPanZoomStart,
                    onPointerPanZoomUpdate: _handlePointerPanZoomUpdate,
                    onPointerPanZoomEnd: _handlePointerPanZoomEnd,
                    child: LiquidGlassBatch(
                      enabled: isGlass &&
                          LiquidGlassBatch.backdropIdOf(context) == null,
                      child: BlurBatch(
                        enabled: !isGlass,
                        child: GestureDetector(
                          behavior: HitTestBehavior.translucent,
                          onVerticalDragStart: _handleVerticalDragStart,
                          onVerticalDragUpdate: _handleVerticalDragUpdate,
                          onVerticalDragEnd: _handleVerticalDragEnd,
                          child: Stack(
                    key: _profileStackKey,
                    children: [
                      // 1–2. Адаптивный фон / градиент экрана с плавным перетеканием при смене фото
                      Positioned.fill(
                        key: const ValueKey<String>('profile_backdrop'),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 360),
                          curve: Curves.easeOutCubic,
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              colors: backdropGradientColors,
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                            ),
                          ),
                        ),
                      ),

                      // 2.5. Баннер профиля поверх градиента с плавным растворением вниз
                      if (resolvedBannerUrl != null &&
                          resolvedBannerUrl.isNotEmpty &&
                          bannerOpacity > 0.01)
                        Positioned(
                          key: const ValueKey<String>('profile_banner'),
                          top: 0,
                          left: 0,
                          right: 0,
                          height: (activeCustomization?.bannerLayout ??
                                  const ProfileBannerLayout())
                              .heightMode
                              .resolveProfileHeight(
                                topSpacerHeight,
                                devicePixelRatio:
                                    MediaQuery.devicePixelRatioOf(context),
                              ),
                          child: IgnorePointer(
                            child: Opacity(
                              opacity: bannerOpacity,
                              child: ProfileBannerLayer(
                                bannerUrl: resolvedBannerUrl,
                                layout: activeCustomization?.bannerLayout ??
                                    const ProfileBannerLayout(),
                                animate: bannerOpacity > 0.1,
                              ),
                            ),
                          ),
                        ),

                      // 3. Раскрывающаяся/сжимающаяся аватарка (расположена ПОД скролл-контентом,
                      // чтобы в раскрытом виде ник, статус и ряд круглых кнопок ложились поверх
                      // размытой зеркальной юбки фото, а кнопки Liquid Glass преломляли её край).
                      if (useExpandedAvatarLayer)
                        Positioned(
                          key: const ValueKey<String>('profile_expanded_avatar'),
                          top: avatarTopY,
                          left: avatarLeft,
                          width: currentWidth,
                          height: avatarTotalHeight,
                          child: RepaintBoundary(
                            child: TweenAnimationBuilder<Color?>(
                              tween: ColorTween(end: heroTransitionTintColor),
                              duration: const Duration(milliseconds: 360),
                              curve: Curves.easeOutCubic,
                              builder: (context, animatedTint, _) {
                                Widget avatarNode = ExpandableAvatar(
                                  key: _expandableAvatarKey,
                                  pageController: _avatarPageController,
                                  initialPage: _currentAvatarIndex,
                                  avatarUrls: _avatarUrls,
                                  avatarFile: _avatarFile,
                                  expandFactor: _expandFactor,
                                  pullPreviewProgress: _pullPreviewProgress,
                                  collapsedDiameterOverride:
                                      metaballTargetGeom.avatarDiameter,
                                  expandedHeightOverride: expandedTargetHeight,
                                  overExpandProgress: _overExpandProgress,
                                  bottomCollapseOverlap: bottomCollapseOverlap,
                                  mirrorSkirtHeight: targetMirrorSkirt,
                                  bottomDissolveTintColor:
                                      animatedTint ?? heroTransitionTintColor,
                                  bottomDissolveTintOpacity: heroTintOpacity,
                                  textReadabilityScrimOpacity:
                                      textReadabilityScrimOpacity,
                                  tintColor: backgroundColor,
                                  backgroundColor: (_isSystem &&
                                          _avatarUrls.isEmpty &&
                                          _avatarFile == null)
                                      ? Theme.of(context).colorScheme.primary
                                      : backgroundColor,
                                  displayName: _getDisplayName(),
                                  fallbackBuilder: _isSystem
                                      ? (ctx, size) => iconoir.ShieldCheck(
                                            color: Colors.white,
                                            width: size * 0.95,
                                            height: size * 0.95,
                                          )
                                      : null,
                                  decoration:
                                      activeCustomization?.avatarDecoration,
                                  decorationKey: _avatarDecorationKey,
                                  decorationPhaseKey: 'profile_dec_$_heroKey',
                                  showDecoration: scrollOffset <= 2.0,
                                  enableBottomEdgeBlur:
                                      BlurUtils.shouldBlurMaterialHud(context),
                                  chatAvatarHeroTag: effectiveChatAvatarHeroTag,
                                  onTap: _openFullAvatarViewer,
                                  onVerticalDragStart: _handleVerticalDragStart,
                                  onVerticalDragUpdate:
                                      _handleVerticalDragUpdate,
                                  onVerticalDragEnd: _handleVerticalDragEnd,
                                  onPageChanged: _setCurrentAvatarIndex,
                                );
                                if (expandedFadeRgb < 0.999 ||
                                    expandedFadeAlpha < 0.999) {
                                  final c = expandedFadeRgb.clamp(0.0, 1.0);
                                  final a = expandedFadeAlpha.clamp(0.0, 1.0);
                                  avatarNode = ColorFiltered(
                                    colorFilter: ColorFilter.matrix(<double>[
                                      c, 0.0, 0.0, 0.0, 0.0,
                                      0.0, c, 0.0, 0.0, 0.0,
                                      0.0, 0.0, c, 0.0, 0.0,
                                      0.0, 0.0, 0.0, a, 0.0,
                                    ]),
                                    child: avatarNode,
                                  );
                                }
                                return avatarNode;
                              },
                            ),
                          ),
                        ),

                      // 4. Контент профиля (управляется единым вертикальным жестом;
                      // deferToChild пропускает тапы и горизонтальные свайпы PageView
                      // через верхний IgnorePointer-спейсер прямо к раскрытой аватарке).
                      // Стабильный ключ обязателен: при переключении условных слоёв выше
                      // (баннер, useExpandedAvatarLayer) SingleChildScrollView не должен
                      // пересоздаваться и сбрасывать текущую позицию/анимацию скролла!
                      // ScrollConfiguration(scrollbars: false) обязателен на ПК/Web:
                      // иначе MaterialScrollBehavior оборачивает SingleChildScrollView в RawScrollbar
                      // с непрозрачным MouseRegion, перехватывающим все клики, драги и свайпы по фото.
                      // Стабильный ключ обязателен именно на прямом ребёнке Stack, чтобы при
                      // скрытии useExpandedAvatarLayer скролл не пересоздавался и не сбрасывался в 0.
                      ScrollConfiguration(
                        key: const ValueKey<String>('profile_scroll_view'),
                        behavior: ScrollConfiguration.of(context)
                            .copyWith(scrollbars: false),
                        child: SingleChildScrollView(
                          controller: _scrollController,
                          physics: const NeverScrollableScrollPhysics(),
                          hitTestBehavior: HitTestBehavior.deferToChild,
                        child: Column(
                          children: [
                            // Верхний спейсер под аватарку
                            IgnorePointer(
                              child: SizedBox(
                                height: topSpacerHeight,
                                width: double.infinity,
                              ),
                            ),

                            // Имя и статус
                            Padding(
                              padding: const EdgeInsets.only(
                                  top: 8, left: 20, right: 20),
                              child: Opacity(
                                opacity: ui.lerpDouble(
                                  (1.0 - ((scrollOffset - 15.0) / 115.0))
                                      .clamp(0.0, 1.0),
                                  1.0,
                                  m,
                                )!,
                                child: Column(
                                  children: [
                                    Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Flexible(
                                          child: Hero(
                                            tag: 'profile_name_$_heroKey',
                                            flightShuttleBuilder:
                                                _textHeroFlightShuttleBuilder,
                                            child: Material(
                                              type: MaterialType.transparency,
                                              child: Text(
                                                _getDisplayName(),
                                                textAlign: TextAlign.center,
                                                style: TextStyle(
                                                  fontSize: 26,
                                                  fontWeight: FontWeight.w700,
                                                  color: onSurfaceColor,
                                                  letterSpacing: -0.4,
                                                  shadows: (m > 0.05 &&
                                                          hasRealPhoto)
                                                      ? <Shadow>[
                                                          Shadow(
                                                            color: Colors.black
                                                                .withValues(
                                                              alpha:
                                                                  expandedTextShadowAlpha *
                                                                      m,
                                                            ),
                                                            blurRadius: 6.0,
                                                            offset:
                                                                const Offset(
                                                              0,
                                                              1,
                                                            ),
                                                          ),
                                                          Shadow(
                                                            color: Colors.black
                                                                .withValues(
                                                              alpha:
                                                                  (expandedTextShadowAlpha *
                                                                          0.80) *
                                                                      m,
                                                            ),
                                                            blurRadius: 18.0,
                                                            offset:
                                                                const Offset(
                                                              0,
                                                              3,
                                                            ),
                                                          ),
                                                        ]
                                                      : null,
                                                ),
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                            ),
                                          ),
                                        ),
                                        if (activeCustomization
                                                ?.activeEmojiStatus !=
                                            null) ...[
                                          const SizedBox(width: 6),
                                          EmojiStatusBadge(
                                            status: activeCustomization!
                                                .activeEmojiStatus,
                                            size: 22,
                                            animate: true,
                                            fallbackColor: onSurfaceColor,
                                          ),
                                        ],
                                        PeerBadgesRow(
                                          isBot: _isUser ? _peerIsBot : false,
                                          isVerified: _isUser
                                              ? _peerIsVerified
                                              : _isSystem,
                                          badge: activeCustomization
                                              ?.visibleBadge,
                                          interactiveBadge: true,
                                          accentColor: activePreset?.ringColor,
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 2),
                                    Hero(
                                      tag: 'profile_status_$_heroKey',
                                      flightShuttleBuilder:
                                          _textHeroFlightShuttleBuilder,
                                      child: Material(
                                        type: MaterialType.transparency,
                                        child: Builder(
                                          builder: (context) {
                                            final statusStyle = TextStyle(
                                              fontSize: 14,
                                              fontWeight: FontWeight.w500,
                                              color: _getStatusColor(
                                                context,
                                                activePreset,
                                                palette.primary
                                                    .withValues(alpha: 0.85),
                                              ).withValues(
                                                alpha: (m > 0.05 && hasRealPhoto)
                                                    ? 0.92
                                                    : 1.0,
                                              ),
                                              shadows:
                                                  (m > 0.05 && hasRealPhoto)
                                                      ? <Shadow>[
                                                          Shadow(
                                                            color: Colors.black
                                                                .withValues(
                                                              alpha:
                                                                  expandedTextShadowAlpha *
                                                                      m,
                                                            ),
                                                            blurRadius: 6.0,
                                                            offset:
                                                                const Offset(
                                                              0,
                                                              1,
                                                            ),
                                                          ),
                                                          Shadow(
                                                            color: Colors.black
                                                                .withValues(
                                                              alpha:
                                                                  (expandedTextShadowAlpha *
                                                                          0.68) *
                                                                      m,
                                                            ),
                                                            blurRadius: 14.0,
                                                            offset:
                                                                const Offset(
                                                              0,
                                                              2,
                                                            ),
                                                          ),
                                                        ]
                                                      : null,
                                            );
                                            return _isUser
                                                ? AutoRefreshingPresenceText(
                                                    isOnline:
                                                        _isUserEffectivelyOnline,
                                                    lastSeen: _lastSeen,
                                                    lastSeenStatus:
                                                        _lastSeenStatus,
                                                    isBot: _peerIsBot,
                                                    textAlign: TextAlign.center,
                                                    style: statusStyle,
                                                  )
                                                : Text(
                                                    _getStatusText(l10n),
                                                    textAlign: TextAlign.center,
                                                    style: statusStyle,
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                  );
                                          },
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),

                            const SizedBox(height: 10),

                            // Контент под шапкой: кнопки действий, музыка, инфо-панель, слот под капсулу и вкладки
                            Padding(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 16),
                              child: Column(
                                children: [
                                  // Динамический ряд круглых кнопок быстрых действий (3–5 кнопок)
                                  LiquidGlassProfileButtons(
                                    enabled: isGlass,
                                    isLite: isLite,
                                    hasColoredTheme: hasColoredTheme,
                                    customButtons: _buildQuickActionButtons(
                                        context, l10n),
                                    collapseProgress: buttonsCollapseProgress,
                                    extraFlyUpDistance: statusBarHeight + 76.0,
                                  ),

                                  // Блок информации о пользователе/группе/канале уходит вверх за край экрана
                                  // при приближении кнопки "Стена / Медиа / ..." к верхней шапке
                                  IgnorePointer(
                                    ignoring: pillApproachProgress > 0.6,
                                    child: Transform.translate(
                                      offset: Offset(0, infoCardExitOffset),
                                      child: Column(
                                        children: [
                                          // Компактная капсула музыкального статуса (если задана)
                                          if (_musicTitle != null &&
                                              _musicTitle!
                                                  .trim()
                                                  .isNotEmpty) ...[
                                            const SizedBox(height: 12),
                                            LiquidGlassMusicStatus(
                                              enabled: isGlass,
                                              isLite: isLite,
                                              hasColoredTheme: hasColoredTheme,
                                              trackTitle: _musicTitle,
                                              trackAuthor: _musicAuthor,
                                              onTap: _isSelf
                                                  ? _showMusicDialog
                                                  : null,
                                            ),
                                          ],

                                          const SizedBox(height: 14),

                                          // Чистая инфо-панель без иконок слева
                                          LiquidGlassInfoPanel(
                                            enabled: isGlass,
                                            isLite: isLite,
                                            hasColoredTheme: hasColoredTheme,
                                            phone: _phoneController
                                                    .text.isNotEmpty
                                                ? _phoneController.text
                                                : null,
                                            email: (_isSelf &&
                                                    _emailController
                                                        .text.isNotEmpty)
                                                ? _emailController.text
                                                : null,
                                            bio: _isSystem &&
                                                    (_bio == null ||
                                                        _bio!.trim().isEmpty)
                                                ? _tr(
                                                    l10n,
                                                    'system_no_notifications_desc',
                                                    'Здесь будут отображаться важные сообщения безопасности о вашем аккаунте.',
                                                  )
                                                : _bio,
                                            username: _usernameController
                                                    .text.isNotEmpty
                                                ? _usernameController.text
                                                : null,
                                            inviteLink: (_isPublic &&
                                                    _usernameController.text
                                                        .trim()
                                                        .isNotEmpty)
                                                ? AppConfig.getHandleUrl(
                                                    _usernameController.text
                                                        .trim(),
                                                  )
                                                : (_inviteLink.isNotEmpty
                                                    ? _inviteLink
                                                    : null),
                                            birthday: _formatBirthday(
                                                _birthday, l10n),
                                            age: _calculateAge(_birthday)
                                                ?.toString(),
                                            note: (_isUser && !_peerIsBot)
                                                ? _contactEntry?.note
                                                : null,
                                            noteLabel: _tr(
                                              l10n,
                                              'contact_note_placeholder',
                                              'заметка',
                                            ),
                                            onNoteTap: (_isUser && !_peerIsBot)
                                                ? () => _openContactEditor(
                                                      autofocusNote: true,
                                                    )
                                                : null,
                                            onEmailTap: _isSelf
                                                ? () async {
                                                    await Navigator.push(
                                                      context,
                                                      MaterialPageRoute(
                                                        builder: (_) =>
                                                            const ChangeEmailScreen(),
                                                      ),
                                                    );
                                                    if (!mounted) return;
                                                    final freshEmail =
                                                        _accountManager
                                                            .currentAccount
                                                            ?.email;
                                                    if (freshEmail != null) {
                                                      setState(() {
                                                        _emailController.text =
                                                            freshEmail;
                                                      });
                                                      _saveSelfSnapshotToInstantCache();
                                                    }
                                                  }
                                                : null,
                                            onBirthdayTap: _birthday != null
                                                ? _addBirthdayToCalendar
                                                : null,
                                            onQrCodeTap: (_usernameController
                                                        .text.isNotEmpty ||
                                                    _inviteLink.isNotEmpty ||
                                                    _isSelf)
                                                ? _showQrCode
                                                : null,
                                            phoneLabel: _tr(l10n,
                                                'profile_phone', 'телефон'),
                                            emailLabel: _tr(l10n,
                                                'auth_email', 'почта'),
                                            bioLabel: (_isGroup ||
                                                    _isChannel ||
                                                    _isSystem)
                                                ? _tr(
                                                    l10n,
                                                    'group_info_description',
                                                    'описание')
                                                : _tr(l10n, 'profile_bio',
                                                    'о себе'),
                                            usernameLabel: _tr(
                                                l10n,
                                                'profile_username',
                                                'имя пользователя'),
                                            inviteLinkLabel: _tr(
                                                l10n,
                                                'group_info_invite_link',
                                                'ссылка-приглашение'),
                                            birthdayLabel: _tr(
                                                l10n,
                                                'profile_birthday',
                                                'дата рождения'),
                                              ageLabel: _tr(l10n,
                                                  'profile_age_years', 'лет'),
                                            ),
                                            if ((_isGroup || _isChannel) &&
                                                _canManageGroupAdminSettings) ...[
                                              const SizedBox(height: 12),
                                              _buildGroupAdminQuickSettingsCard(
                                                context,
                                                isGlass: isGlass,
                                                isLite: isLite,
                                                isDark: effectiveIsDark,
                                                hasColoredTheme:
                                                    hasColoredTheme,
                                              ),
                                            ] else if (_isChannel) ...[
                                              const SizedBox(height: 12),
                                              _buildChannelSimilarChannelsCard(
                                                context,
                                                isGlass: isGlass,
                                                isLite: isLite,
                                                isDark: effectiveIsDark,
                                                hasColoredTheme:
                                                    hasColoredTheme,
                                              ),
                                            ] else if (_isUser &&
                                                _peerIsBot &&
                                                (_botInfo?.hasAnyWebApp ??
                                                    false)) ...[
                                              const SizedBox(height: 12),
                                              Builder(
                                                builder: (context) {
                                                  final info = _botInfo!;
                                                  final primaryUrl =
                                                      info.effectiveWebAppUrl;
                                                  final hasPrimaryDuplicate =
                                                      primaryUrl == null ||
                                                          primaryUrl.isEmpty ||
                                                          info.webApps.any(
                                                            (w) =>
                                                                w.url ==
                                                                primaryUrl,
                                                          );
                                                  final mat = isGlass
                                                      ? null
                                                      : ProfileMaterialStyle.of(
                                                          context,
                                                        );
                                                  if (hasColoredTheme || isGlass) {
                                                    final textColor =
                                                        mat?.foreground ??
                                                            Colors.white;
                                                    final subColor =
                                                        mat?.subtext ??
                                                            Colors.white
                                                                .withValues(
                                                              alpha: 0.68,
                                                            );
                                                    final accentColor =
                                                        mat?.primary ??
                                                            (effectiveIsDark
                                                                ? const Color(
                                                                    0xFF64B5F6,
                                                                  )
                                                                : palette
                                                                    .primary);
                                                    final dividerColor =
                                                        mat?.borderColor ??
                                                            Colors.white
                                                                .withValues(
                                                              alpha: 0.12,
                                                            );
                                                    final rows = <Widget>[
                                                      if (!hasPrimaryDuplicate)
                                                        ListTile(
                                                          contentPadding:
                                                              const EdgeInsets
                                                                  .symmetric(
                                                            horizontal: 16,
                                                          ),
                                                          leading:
                                                              iconoir.AppWindow(
                                                            width: 20,
                                                            height: 20,
                                                            color: accentColor,
                                                          ),
                                                          title: Text(
                                                            info.menuButton
                                                                        .isWebApp &&
                                                                    info
                                                                        .menuButton
                                                                        .text
                                                                        .isNotEmpty
                                                                ? info
                                                                    .menuButton
                                                                    .text
                                                                : 'Открыть приложение',
                                                            style: TextStyle(
                                                              fontSize: 15,
                                                              fontWeight:
                                                                  FontWeight
                                                                      .w500,
                                                              color: textColor,
                                                            ),
                                                          ),
                                                          subtitle: Text(
                                                            primaryUrl,
                                                            maxLines: 1,
                                                            overflow:
                                                                TextOverflow
                                                                    .ellipsis,
                                                            style: TextStyle(
                                                              fontSize: 12.5,
                                                              color: subColor,
                                                            ),
                                                          ),
                                                          trailing: iconoir
                                                              .NavArrowRight(
                                                            width: 18,
                                                            height: 18,
                                                            color: subColor,
                                                          ),
                                                          onTap: () =>
                                                              _openBotAppFromProfile(
                                                            url: primaryUrl,
                                                            mode: info.menuButton
                                                                    .isWebApp
                                                                ? 'menu'
                                                                : 'main',
                                                          ),
                                                        ),
                                                      for (final app
                                                          in info.webApps)
                                                        ListTile(
                                                          contentPadding:
                                                              const EdgeInsets
                                                                  .symmetric(
                                                            horizontal: 16,
                                                          ),
                                                          leading:
                                                              iconoir.AppWindow(
                                                            width: 20,
                                                            height: 20,
                                                            color: accentColor,
                                                          ),
                                                          title: Text(
                                                            app.title.isNotEmpty
                                                                ? app.title
                                                                : app.shortName,
                                                            style: TextStyle(
                                                              fontSize: 15,
                                                              fontWeight:
                                                                  FontWeight
                                                                      .w500,
                                                              color: textColor,
                                                            ),
                                                          ),
                                                          subtitle: Text(
                                                            app.description
                                                                    .isNotEmpty
                                                                ? app
                                                                    .description
                                                                : '@${_usernameController.text}/${app.shortName}',
                                                            maxLines: 1,
                                                            overflow:
                                                                TextOverflow
                                                                    .ellipsis,
                                                            style: TextStyle(
                                                              fontSize: 12.5,
                                                              color: subColor,
                                                            ),
                                                          ),
                                                          trailing: iconoir
                                                              .NavArrowRight(
                                                            width: 18,
                                                            height: 18,
                                                            color: subColor,
                                                          ),
                                                          onTap: () =>
                                                              _openBotAppFromProfile(
                                                            appShortName:
                                                                app.shortName,
                                                            url: app.url,
                                                            mode: 'app',
                                                          ),
                                                        ),
                                                    ];
                                                    return _wrapQuickSettingsCardSurface(
                                                      context,
                                                      isGlass: isGlass,
                                                      isLite: isLite,
                                                      effectiveDark:
                                                          effectiveIsDark,
                                                      child: Column(
                                                        mainAxisSize:
                                                            MainAxisSize.min,
                                                        crossAxisAlignment:
                                                            CrossAxisAlignment
                                                                .start,
                                                        children: [
                                                          Padding(
                                                            padding:
                                                                const EdgeInsets
                                                                    .fromLTRB(
                                                              16,
                                                              12,
                                                              16,
                                                              4,
                                                            ),
                                                            child: Text(
                                                              'Мини-приложения',
                                                              style: TextStyle(
                                                                fontSize: 12.5,
                                                                fontWeight:
                                                                    FontWeight
                                                                        .w600,
                                                                color: subColor,
                                                              ),
                                                            ),
                                                          ),
                                                          for (int i = 0;
                                                              i < rows.length;
                                                              i++) ...[
                                                            rows[i],
                                                            if (i <
                                                                rows.length - 1)
                                                              Divider(
                                                                height: 1,
                                                                indent: 54,
                                                                color:
                                                                    dividerColor,
                                                              ),
                                                          ],
                                                        ],
                                                      ),
                                                    );
                                                  }
                                                  return TheavInsetGroup(
                                                    header: 'Мини-приложения',
                                                    margin: EdgeInsets.zero,
                                                    children: [
                                                      if (!hasPrimaryDuplicate)
                                                        TheavListRow(
                                                          leading:
                                                              iconoir.AppWindow(
                                                            width: 20,
                                                            height: 20,
                                                            color: context
                                                                .theav.primary,
                                                          ),
                                                          title: info.menuButton
                                                                      .isWebApp &&
                                                                  info
                                                                      .menuButton
                                                                      .text
                                                                      .isNotEmpty
                                                              ? info.menuButton
                                                                  .text
                                                              : 'Открыть приложение',
                                                          subtitle: primaryUrl,
                                                          showChevron: true,
                                                          onTap: () =>
                                                              _openBotAppFromProfile(
                                                            url: primaryUrl,
                                                            mode: info.menuButton
                                                                    .isWebApp
                                                                ? 'menu'
                                                                : 'main',
                                                          ),
                                                        ),
                                                      for (final app
                                                          in info.webApps)
                                                        TheavListRow(
                                                          leading:
                                                              iconoir.AppWindow(
                                                            width: 20,
                                                            height: 20,
                                                            color: context
                                                                .theav.primary,
                                                          ),
                                                          title: app.title
                                                                  .isNotEmpty
                                                              ? app.title
                                                              : app.shortName,
                                                          subtitle: app
                                                                  .description
                                                                  .isNotEmpty
                                                              ? app.description
                                                              : '@${_usernameController.text}/${app.shortName}',
                                                          showChevron: true,
                                                          onTap: () =>
                                                              _openBotAppFromProfile(
                                                            appShortName:
                                                                app.shortName,
                                                            url: app.url,
                                                            mode: 'app',
                                                          ),
                                                        ),
                                                    ],
                                                  );
                                                },
                                              ),
                                            ],
                                          ],
                                        ),
                                      ),
                                    ),

                                    const SizedBox(height: 16),

                                    // Слот-ориентир для единой капсулы выбора разделов (`ProfileSectionPill`)
                                    SizedBox(
                                      key: _sectionPillSlotKey,
                                      height: 44.0,
                                      width: double.infinity,
                                    ),

                                    const SizedBox(height: 12),

                                    // Контент выбранной вкладки естественной высоты (без искусственного ограничения SizedBox/PageView)
                                    ConstrainedBox(
                                      constraints: BoxConstraints(
                                        minHeight: math.max(
                                          340.0,
                                          screenHeight - headerTopY - 56.0,
                                        ),
                                      ),
                                      child: Padding(
                                        padding:
                                            const EdgeInsets.only(bottom: 48),
                                        child: RepaintBoundary(
                                          child: AnimatedSwitcher(
                                          duration:
                                              const Duration(milliseconds: 220),
                                          switchInCurve: Curves.easeOutCubic,
                                          switchOutCurve: Curves.easeInCubic,
                                          layoutBuilder:
                                              (currentChild, previousChildren) {
                                            return Stack(
                                              alignment: Alignment.topCenter,
                                              children: <Widget>[
                                                ...previousChildren,
                                                if (currentChild != null)
                                                  currentChild,
                                              ],
                                            );
                                          },
                                          child: KeyedSubtree(
                                            key: ValueKey<ProfileSectionType>(
                                              sections[safeSectionIdx].type,
                                            ),
                                            child: sections[safeSectionIdx]
                                                        .type ==
                                                    ProfileSectionType.members
                                                ? _buildUpgradedMembersSection(
                                                    context,
                                                    isDark: effectiveIsDark,
                                                    hasColoredTheme:
                                                        hasColoredTheme,
                                                  )
                                                : ProfileSectionPageContent(
                                                    sectionType:
                                                        sections[safeSectionIdx]
                                                            .type,
                                                    glassEnabled: isGlass,
                                                    isLite: isLite,
                                                    hasColoredTheme:
                                                        hasColoredTheme,
                                                    hasProtectedContent:
                                                        _hasProtectedContent,
                                                    chatId:
                                                        _resolvedChatId ?? '',
                                                    chatType: _isSystem
                                                        ? 'system'
                                                        : (_isGroup
                                                            ? 'group'
                                                            : (_isChannel
                                                                ? 'channel'
                                                                : 'private')),
                                                    chatTitle:
                                                        _getDisplayName(),
                                                    currentUserId:
                                                        _accountManager
                                                            .currentAccount
                                                            ?.userId,
                                                    members: _members,
                                                    commonGroups: _commonGroups,
                                                    mediaMessages:
                                                        _mediaMessages,
                                                    gifMessages: _gifMessages,
                                                    fileMessages: _fileMessages,
                                                    linkMessages: _linkMessages,
                                                    voiceMessages:
                                                        _voiceMessages,
                                                    canAddMembers:
                                                        _canAddGroupMembers,
                                                    canManageMembers:
                                                        _canManageGroupAdminSettings,
                                                    onAddMemberTap:
                                                        _showAddMemberDialog,
                                                    onCommonGroupTap: (g) {
                                                      Navigator.push(
                                                        context,
                                                        SwipeBackPageRoute(
                                                          builder: (_) =>
                                                              GroupChatScreen(
                                                            chatId: g.id,
                                                            groupName: g.name,
                                                            groupAvatar:
                                                                g.avatarUrl,
                                                          ),
                                                        ),
                                                      );
                                                    },
                                                    onMemberTap: (m) {
                                                      final resolvedName =
                                                          ContactsService
                                                              .resolvePeerName(
                                                        m.userId,
                                                        m.displayName,
                                                        isBot: m.isBot,
                                                      );
                                                      final resolvedAvatar =
                                                          ContactsService
                                                              .resolvePeerAvatarUrl(
                                                        m.userId,
                                                        m.avatarUrl,
                                                        isBot: m.isBot,
                                                      );
                                                      Navigator.push(
                                                        context,
                                                        SwipeBackPageRoute(
                                                          builder: (_) =>
                                                              ProfileScreen(
                                                            entityType:
                                                                ProfileEntityType
                                                                    .user,
                                                            userId: m.userId,
                                                            initialName:
                                                                resolvedName,
                                                            initialAvatarUrl:
                                                                resolvedAvatar,
                                                            initialIsOnline:
                                                                m.isOnline,
                                                          ),
                                                        ),
                                                      );
                                                    },
                                                    onToggleAdminRole:
                                                        _handleToggleMemberRole,
                                                    onRemoveMember:
                                                        _handleRemoveMember,
                                                    onJumpToMessage:
                                                        _handleJumpToMessage,
                                                  ),
                                          ),
                                        ),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        ),
                      ),

                      // 5. Верхний progressive edge blur + затемнение для строки состояния (`theav_blur`):
                      // фиксированная высота ClipRect + анимация через uniform `progress` (без перевыделения текстур),
                      // уважает isGlass и PowerSavingProvider.
                      if (statusBarHeight > 0 && statusBarEdgeProgress > 0.005)
                        Positioned(
                          key: const ValueKey<String>('profile_status_bar_blur'),
                          top: 0,
                          left: 0,
                          right: 0,
                          height: statusBarHeight,
                          child: Builder(
                            builder: (BuildContext context) {
                              final double providerBlur =
                                  context.read<LiquidGlassProvider>().blur;
                              final bool allowBlur = isGlass &&
                                  BlurUtils.shouldBlurMaterialHud(context) &&
                                  providerBlur > 0.0;
                              return BlurBatch.exclude(
                                child: ProgressiveEdgeBlur(
                                  edge: BlurEdge.top,
                                  sigma: allowBlur
                                      ? math.max(providerBlur, 10.0)
                                      : 0.0,
                                  progress: statusBarEdgeProgress,
                                  enabled: allowBlur,
                                  tintColor: Colors.black.withValues(
                                    alpha: effectiveIsDark ? 0.36 : 0.20,
                                  ),
                                ),
                              );
                            },
                          ),
                        ),

                      // 6.2. Круглая аватарка с жидким метаболом втягивания в вырез / Dynamic Island / угловую камеру
                      // (расположена над статус-барным edge-blur и ниже капсул Liquid Glass "<", ProfileSectionPill и "•••")
                      if (!useExpandedAvatarLayer)
                        ProfileAvatarMetaballLayer(
                          key: const ValueKey<String>('profile_metaball_avatar'),
                          avatarKey: _expandableAvatarKey,
                          decorationKey: _avatarDecorationKey,
                          decorationPhaseKey: 'profile_dec_$_heroKey',
                          viewportKey: _profileStackKey,
                          scrollOffset: scrollOffset,
                          screenWidth: screenWidth,
                          statusBarHeight: statusBarHeight,
                          topOffset: topOffset,
                          pageController: _avatarPageController,
                          initialPage: _currentAvatarIndex,
                          avatarUrls: _avatarUrls,
                          avatarFile: _avatarFile,
                          tintColor: backgroundColor,
                          backgroundColor: (_isSystem &&
                                  _avatarUrls.isEmpty &&
                                  _avatarFile == null)
                              ? Theme.of(context).colorScheme.primary
                              : backgroundColor,
                          displayName: _getDisplayName(),
                          fallbackBuilder: _isSystem
                              ? (ctx, size) => iconoir.ShieldCheck(
                                    color: Colors.white,
                                    width: size * 0.95,
                                    height: size * 0.95,
                                  )
                              : null,
                          decoration: activeCustomization?.avatarDecoration,
                          chatAvatarHeroTag: effectiveChatAvatarHeroTag,
                          onTap: _openFullAvatarViewer,
                          onVerticalDragStart: _handleVerticalDragStart,
                          onVerticalDragUpdate: _handleVerticalDragUpdate,
                          onVerticalDragEnd: _handleVerticalDragEnd,
                          onPageChanged: _setCurrentAvatarIndex,
                        ),

                      // 6.5. Полноэкранный барьер закрытия открытого меню ("•••" или "Стена / Медиа / ..."):
                      // перехватывает любые тапы и свайпы вне активного открытого меню, закрывает его
                      // и не позволяет сработать никаким элементам под ним.
                      if (_isAnyMenuOpen)
                        Positioned.fill(
                          key: const ValueKey<String>('profile_menu_barrier'),
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: _closeAllMenus,
                            onVerticalDragStart: (_) => _closeAllMenus(),
                            onHorizontalDragStart: (_) => _closeAllMenus(),
                            child: const SizedBox.expand(),
                          ),
                        ),

                      // 7–8. Общий chrome-батч Liquid Glass / Material blur для верхней шапки
                      // и капсулы разделов: кнопка "<", `ProfileSectionPill` и кнопка "•••"
                      // делят один backdrop readback в покое, а при открытии любого меню
                      // отключают батчинг без пересоздания поддерева LiquidGlassMorph.
                      Positioned.fill(
                        key: const ValueKey<String>('profile_chrome_overlay'),
                        child: LiquidGlassBatch(
                          enabled: isGlass && !_isAnyMenuOpen,
                          child: BlurBatch(
                            enabled: !isGlass && !_isAnyMenuOpen,
                            child: Stack(
                              clipBehavior: Clip.none,
                              children: [
                                // 7. ЕДИНАЯ кнопка выбора разделов ("Стена / Медиа / ..."),
                                // которая едет вместе со скроллом и останавливается на уровне верхнего бара (headerTopY)
                                ValueListenableBuilder<int>(
                                  valueListenable: _slotMeasureNotifier,
                                  builder: (context, _, pillChild) {
                                    final liveSlotY = _hasSlotMeasurement
                                        ? (_measuredSlotStackY -
                                            (scrollOffset -
                                                _measuredAtScrollOffset) +
                                            (topSpacerHeight -
                                                _measuredAtTopSpacerHeight))
                                        : (topSpacerHeight +
                                            290.0 -
                                            scrollOffset);
                                    return Positioned(
                                      top: math.max(minPillTopY, liveSlotY),
                                      left: 68,
                                      right: 68,
                                      child: pillChild!,
                                    );
                                  },
                                  child: IgnorePointer(
                                    ignoring: _isHeaderMenuOpen,
                                    child: Center(
                                      child: ProfileSectionPill(
                                        key: _sectionPillKey,
                                        sections: sections,
                                        selectedIndex: safeSectionIdx,
                                        onSectionSelected: _selectSection,
                                        glassEnabled: isGlass,
                                        isLite: isLite,
                                        hasColoredTheme: hasColoredTheme,
                                        onOpenChanged: (isOpen) {
                                          if (_isSectionMenuOpen != isOpen) {
                                            setState(() {
                                              _isSectionMenuOpen = isOpen;
                                            });
                                          }
                                        },
                                      ),
                                    ),
                                  ),
                                ),

                                // 8. Верхняя шапка профиля (Назад | Морфинг-меню •••) на одном уровне headerTopY
                                Positioned(
                                  top: headerTopY,
                                  left: 0,
                                  right: 0,
                                  child: _buildProfileHeader(
                                    context,
                                    l10n,
                                    headerIsDark,
                                    onSurfaceColor,
                                    iconColor: headerIconColor,
                                    glassEnabled: isGlass,
                                    isLite: isLite,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),

                      // 9. Индикатор загрузки
                      if (_isProcessing)
                        Positioned.fill(
                          key: const ValueKey<String>(
                            'profile_processing_overlay',
                          ),
                          child: Container(
                            color: Colors.black.withValues(alpha: 0.3),
                            child: Center(
                              child: CircularProgressIndicator(
                                  color: palette.primary),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
      ),
        ),
      ),
    );
  }

  // ============================================================
  // Верхняя шапка профиля
  // ============================================================

  Widget _buildProfileHeader(
    BuildContext context,
    AppLocalizations l10n,
    bool isDark,
    Color onSurfaceColor, {
    required Color iconColor,
    required bool glassEnabled,
    required bool isLite,
  }) {
    final menuItems = _buildHeaderMorphMenuItems(context, l10n);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          IgnorePointer(
            ignoring: _isAnyMenuOpen,
            child: _RoundHeaderButton(
              iconBuilder: (color, size) => iconoir.NavArrowLeft(
                color: color,
                width: size,
                height: size,
              ),
              iconColor: iconColor,
              isDark: isDark,
              glassEnabled: glassEnabled,
              isLite: isLite,
              onTap: () {
                HapticUtils.tap();
                Navigator.maybePop(context);
              },
            ),
          ),
          IgnorePointer(
            ignoring: _isSectionMenuOpen,
            child: _MorphingHeaderMenuButton(
              key: _headerMenuKey,
              iconColor: iconColor,
              isDark: isDark,
              glassEnabled: glassEnabled,
              isLite: isLite,
              items: menuItems,
              onItemSelected: _handleHeaderMenuAction,
              onOpenChanged: (isOpen) {
                if (_isHeaderMenuOpen != isOpen) {
                  setState(() {
                    _isHeaderMenuOpen = isOpen;
                  });
                }
              },
            ),
          ),
        ],
      ),
    );
  }

  List<_MorphMenuItemData> _buildHeaderMorphMenuItems(
    BuildContext context,
    AppLocalizations l10n,
  ) {
    if (_isSelf) {
      return [
        _MorphMenuItemData(
          id: 'edit_info',
          label: _tr(l10n, 'profile_menu_edit_info', 'Изменить профиль'),
          iconBuilder: (color, size) =>
              iconoir.EditPencil(color: color, width: size, height: size),
        ),
        _MorphMenuItemData(
          id: 'choose_photo',
          label: _tr(l10n, 'profile_menu_choose_photo', 'Выбрать фото'),
          iconBuilder: (color, size) =>
              iconoir.Camera(color: color, width: size, height: size),
        ),
        _MorphMenuItemData(
          id: 'choose_music',
          label: _tr(l10n, 'profile_menu_choose_music', 'Музыка в профиле'),
          iconBuilder: (color, size) =>
              iconoir.MusicDoubleNote(color: color, width: size, height: size),
        ),
        _MorphMenuItemData(
          id: 'change_color',
          label: translateOrFallback(
            context,
            'customizationTitle',
            'Profile Customization',
          ),
          iconBuilder: (color, size) =>
              iconoir.Palette(color: color, width: size, height: size),
        ),
        _MorphMenuItemData(
          id: 'copy_link',
          label: _tr(l10n, 'profile_menu_copy_link', 'Скопировать ссылку'),
          iconBuilder: (color, size) =>
              iconoir.Link(color: color, width: size, height: size),
        ),
        if (_avatarUrls.isNotEmpty || _avatarUrl != null)
          _MorphMenuItemData(
            id: 'delete_photo',
            label: _tr(l10n, 'profile_delete_photo', 'Удалить фото'),
            isDestructive: true,
            iconBuilder: (color, size) =>
                iconoir.Trash(color: color, width: size, height: size),
          ),
      ];
    }

    if (_isSystem) {
      return [
        _MorphMenuItemData(
          id: 'search_chat',
          label: _tr(l10n, 'chat_menu_search_messages', 'Поиск сообщений'),
          iconBuilder: (color, size) =>
              iconoir.Search(color: color, width: size, height: size),
        ),
        if (_resolvedChatId != null && _resolvedChatId!.isNotEmpty) ...[
          _MorphMenuItemData(
            id: 'chat_notifications',
            label: _tr(l10n, 'notifications_title', 'Уведомления'),
            iconBuilder: (color, size) =>
                iconoir.Bell(color: color, width: size, height: size),
          ),
          _MorphMenuItemData(
            id: 'auto_delete',
            label: 'Автоудаление сообщений',
            iconBuilder: (color, size) =>
                iconoir.Timer(color: color, width: size, height: size),
          ),
          _MorphMenuItemData(
            id: 'chat_appearance',
            label: 'Оформление чата',
            iconBuilder: (color, size) =>
                iconoir.Palette(color: color, width: size, height: size),
          ),
          _MorphMenuItemData(
            id: 'clear_history',
            label: _tr(l10n, 'chat_menu_clear_history', 'Очистить историю'),
            isDestructive: true,
            iconBuilder: (color, size) =>
                iconoir.Erase(color: color, width: size, height: size),
          ),
        ],
      ];
    }

    if (_isUser) {
      final viewerIsCreator =
          context.read<ProfileThemeProvider>().currentOwnBadge?.id == 'creator';
      final targetBadgeId =
          PeerCustomizationCache.instance.getSync(widget.userId ?? '')?.badge?.id;
      final isPeerUser = widget.userId != null &&
          widget.userId!.isNotEmpty &&
          widget.userId != _accountManager.currentAccount?.userId;
      final canManageBadge = viewerIsCreator &&
          isPeerUser &&
          !_peerIsBot &&
          targetBadgeId != 'creator';

      return [
        if (canManageBadge)
          _MorphMenuItemData(
            id: 'manage_badge',
            label: translateOrFallback(
              context,
              'manageBadgeMenu',
              'Manage Badge',
            ),
            iconBuilder: (color, size) =>
                iconoir.BadgeCheck(color: color, width: size, height: size),
          ),
        if (isPeerUser && !_isInContacts)
          _MorphMenuItemData(
            id: 'add_contact',
            label: 'Добавить в контакты',
            iconBuilder: (color, size) =>
                iconoir.UserPlus(color: color, width: size, height: size),
          ),
        if (isPeerUser && _isInContacts) ...[
          _MorphMenuItemData(
            id: 'edit_contact',
            label: _tr(l10n, 'contact_edit_title', 'Изменить контакт'),
            iconBuilder: (color, size) =>
                iconoir.EditPencil(color: color, width: size, height: size),
          ),
          _MorphMenuItemData(
            id: 'remove_contact',
            label: _tr(l10n, 'contact_delete_button', 'Удалить контакт'),
            isDestructive: true,
            iconBuilder: (color, size) =>
                iconoir.UserXmark(color: color, width: size, height: size),
          ),
        ],
        if (isPeerUser && !_peerIsBot) ...[
          _MorphMenuItemData(
            id: 'suggest_photo',
            label: _tr(
              l10n,
              'avatar_editor_suggest_photo_cta',
              'Предложить фото',
            ),
            iconBuilder: (color, size) =>
                iconoir.Camera(color: color, width: size, height: size),
          ),
          _MorphMenuItemData(
            id: 'set_custom_photo',
            label: _tr(
              l10n,
              'avatar_editor_set_photo',
              'Установить фото',
            ),
            iconBuilder: (color, size) =>
                iconoir.MediaImagePlus(color: color, width: size, height: size),
          ),
          if (_contactEntry?.hasCustomAvatar == true)
            _MorphMenuItemData(
              id: 'reset_custom_photo',
              label: _tr(
                l10n,
                'contact_reset_original_photo',
                'Вернуть исходное фото',
              ),
              iconBuilder: (color, size) =>
                  iconoir.Undo(color: color, width: size, height: size),
            ),
        ],
        _MorphMenuItemData(
          id: 'search_chat',
          label: _tr(l10n, 'chat_menu_search_messages', 'Поиск сообщений'),
          iconBuilder: (color, size) =>
              iconoir.Search(color: color, width: size, height: size),
        ),
        _MorphMenuItemData(
          id: 'copy_link',
          label: _tr(l10n, 'profile_menu_copy_link', 'Скопировать ссылку'),
          iconBuilder: (color, size) =>
              iconoir.ShareIos(color: color, width: size, height: size),
        ),
        if (_resolvedChatId != null && _resolvedChatId!.isNotEmpty) ...[
          _MorphMenuItemData(
            id: 'chat_notifications',
            label: _tr(l10n, 'notifications_title', 'Уведомления'),
            iconBuilder: (color, size) =>
                iconoir.Bell(color: color, width: size, height: size),
          ),
          _MorphMenuItemData(
            id: 'auto_delete',
            label: 'Автоудаление сообщений',
            iconBuilder: (color, size) =>
                iconoir.Timer(color: color, width: size, height: size),
          ),
          _MorphMenuItemData(
            id: 'chat_appearance',
            label: 'Оформление чата',
            iconBuilder: (color, size) =>
                iconoir.Palette(color: color, width: size, height: size),
          ),
          _MorphMenuItemData(
            id: 'clear_history',
            label: _tr(l10n, 'chat_menu_clear_history', 'Очистить историю'),
            iconBuilder: (color, size) =>
                iconoir.Erase(color: color, width: size, height: size),
          ),
        ],
        _MorphMenuItemData(
          id: 'report_user',
          label: _tr(l10n, 'chat_menu_report', 'Пожаловаться'),
          isDestructive: true,
          iconBuilder: (color, size) =>
              iconoir.WarningTriangle(color: color, width: size, height: size),
        ),
        _MorphMenuItemData(
          id: 'toggle_block',
          label: _isBlocked
              ? _tr(l10n, 'profile_menu_unblock_user', 'Разблокировать')
              : _tr(l10n, 'profile_menu_block_user', 'Заблокировать'),
          isDestructive: !_isBlocked,
          iconBuilder: (color, size) =>
              iconoir.Prohibition(color: color, width: size, height: size),
        ),
        if (_resolvedChatId != null && _resolvedChatId!.isNotEmpty)
          _MorphMenuItemData(
            id: 'delete_chat',
            label: _tr(l10n, 'chat_menu_delete_chat', 'Удалить чат'),
            isDestructive: true,
            iconBuilder: (color, size) =>
                iconoir.Trash(color: color, width: size, height: size),
          ),
      ];
    }

    // Group or Channel
    final canClearHistory = _isMember &&
        (!_isChannel ||
            _myRole == 'owner' ||
            (_myRole == 'admin' &&
                (_myAdminPermissions?.canDeleteMessages ?? false)));

    return [
      if (_canEditGroupOrChannel)
        _MorphMenuItemData(
          id: 'edit_group_channel',
          label: _isChannel
              ? _tr(l10n, 'profile_menu_edit_channel', 'Изменить канал')
              : _tr(l10n, 'profile_menu_edit_group', 'Изменить группу'),
          iconBuilder: (color, size) =>
              iconoir.EditPencil(color: color, width: size, height: size),
        ),
      if (_canEditGroupOrChannelAvatar)
        _MorphMenuItemData(
          id: 'choose_photo',
          label: _tr(l10n, 'avatar_choose_photo', 'Выбрать фото'),
          iconBuilder: (color, size) =>
              iconoir.Camera(color: color, width: size, height: size),
        ),
      if (_canEditGroupOrChannelAvatar &&
          (_avatarUrls.isNotEmpty ||
              (_avatarUrl != null && _avatarUrl!.isNotEmpty)))
        _MorphMenuItemData(
          id: 'delete_photo',
          label: _tr(l10n, 'avatar_delete_photo', 'Удалить фото'),
          isDestructive: true,
          iconBuilder: (color, size) =>
              iconoir.Trash(color: color, width: size, height: size),
        ),
      _MorphMenuItemData(
        id: 'search_chat',
        label: _tr(l10n, 'chat_menu_search_messages', 'Поиск сообщений'),
        iconBuilder: (color, size) =>
            iconoir.Search(color: color, width: size, height: size),
      ),
      if (_resolvedChatId != null && _resolvedChatId!.isNotEmpty)
        _MorphMenuItemData(
          id: 'chat_notifications',
          label: _tr(l10n, 'notifications_title', 'Уведомления'),
          iconBuilder: (color, size) =>
              iconoir.Bell(color: color, width: size, height: size),
        ),
      _MorphMenuItemData(
        id: 'copy_link',
        label: _tr(l10n, 'profile_menu_copy_link', 'Скопировать ссылку'),
        iconBuilder: (color, size) =>
            iconoir.Link(color: color, width: size, height: size),
      ),
      if (canClearHistory)
        _MorphMenuItemData(
          id: 'clear_history',
          label: _tr(l10n, 'chat_menu_clear_history', 'Очистить историю'),
          iconBuilder: (color, size) =>
              iconoir.Erase(color: color, width: size, height: size),
        ),
      if (_isMember)
        _MorphMenuItemData(
          id: 'leave_chat',
          label: _isChannel
              ? _tr(l10n, 'profile_menu_leave_channel', 'Покинуть канал')
              : _tr(l10n, 'chat_menu_leave', 'Покинуть группу'),
          isDestructive: true,
          iconBuilder: (color, size) =>
              iconoir.LogOut(color: color, width: size, height: size),
        ),
    ];
  }

  void _handleHeaderMenuAction(String id) {
    switch (id) {
      case 'edit_info':
        _openEditProfile();
        break;
      case 'choose_photo':
        if (_isSelf) {
          _pickImage();
        } else if (_canEditGroupOrChannelAvatar) {
          _pickGroupOrChannelAvatar();
        }
        break;
      case 'choose_music':
        _showMusicDialog();
        break;
      case 'change_color':
        _openColorSettings();
        break;
      case 'manage_badge':
        _openManageBadgeSheet();
        break;
      case 'add_contact':
        unawaited(_openContactEditor(isContact: false));
        break;
      case 'edit_contact':
        unawaited(_openContactEditor(isContact: true));
        break;
      case 'remove_contact':
        unawaited(_confirmRemoveContact());
        break;
      case 'suggest_photo':
        unawaited(_suggestPhotoForPeer());
        break;
      case 'set_custom_photo':
        unawaited(_pickCustomAvatarForPeer());
        break;
      case 'reset_custom_photo':
        unawaited(_confirmResetPeerCustomAvatar());
        break;
      case 'copy_link':
        _copyProfileLink();
        break;
      case 'delete_photo':
        if (_isSelf) {
          _deleteAvatar();
        } else if (_canEditGroupOrChannelAvatar) {
          final targetIdx = _avatarUrls.isNotEmpty
              ? _currentAvatarIndex.clamp(0, _avatarUrls.length - 1)
              : 0;
          unawaited(_deleteGroupOrChannelAvatarAt(targetIdx));
        }
        break;
      case 'search_chat':
        _handleSearchInChat();
        break;
      case 'chat_notifications':
        unawaited(_openChatNotificationSettings());
        break;
      case 'auto_delete':
        if (_resolvedChatId != null && _resolvedChatId!.isNotEmpty) {
          final cid = _resolvedChatId!;
          unawaited(() async {
            final currentSeconds = _messageAutoDeleteTime > 0
                ? _messageAutoDeleteTime
                : (_chatDetails?.messageAutoDeleteTime ??
                    ChatInstantCache.instance
                        .getSync(cid)
                        ?.messageAutoDeleteTime ??
                    0);
            final sec = await showAutoDeleteTimerSheet(
              context,
              currentSeconds: currentSeconds,
            );
            if (sec == null || !mounted) return;
            final res = await DmParityService.setChatAutoDelete(cid, sec);
            if (!mounted) return;
            if (res['success'] == true) {
              setState(() => _messageAutoDeleteTime = sec);
              if (_chatDetails != null) {
                _chatDetails = _chatDetails!.copyWith(
                  messageAutoDeleteTime: sec,
                );
                ChatInstantCache.instance.putChatDetails(_chatDetails!);
              }
              unawaited(AppDatabase().updateChatAutoDeleteTime(cid, sec));
              _showToast(
                sec == 0 ? 'Автоудаление отключено' : 'Автоудаление обновлено',
              );
            } else {
              GlassToastService().showError(
                context,
                res['message']?.toString() ??
                    'Не удалось обновить автоудаление',
              );
            }
          }());
        }
        break;
      case 'chat_appearance':
        if (_resolvedChatId != null && _resolvedChatId!.isNotEmpty) {
          final cid = _resolvedChatId!;
          unawaited(() async {
            final currentAppearance =
                ChatInstantCache.instance.getSync(cid)?.appearance ??
                await DmParityService.getChatAppearance(cid);
            if (!mounted) return;
            final res = await showChatAppearanceSheet(
              context,
              chatId: cid,
              current: currentAppearance,
              canApplyForBoth: !_isSystem,
            );
            if (!mounted || res == null || !res.changed) return;
            final nextCfg =
                (res.appearance == null || res.appearance!.isEmpty)
                    ? null
                    : res.appearance;
            if (nextCfg != null) {
              ChatInstantCache.instance.putAppearance(cid, nextCfg);
            } else {
              unawaited(ChatInstantCache.instance.clearAppearance(cid));
            }
          }());
        }
        break;
      case 'report_user':
        unawaited(
          showAbuseReportSheet(
            context,
            targetUserId: widget.userId,
            chatId: _resolvedChatId,
          ),
        );
        break;
      case 'clear_history':
        _handleClearHistory();
        break;
      case 'toggle_block':
        _handleBlockToggle();
        break;
      case 'delete_chat':
      case 'leave_chat':
        _handleDeleteOrLeaveChat();
        break;
      case 'edit_group_channel':
        _openEditGroupOrChannel();
        break;
    }
  }

  Future<void> _openContactEditor({
    bool? isContact,
    bool autofocusNote = false,
  }) async {
    final uid = widget.userId;
    if (uid == null || uid.isEmpty) return;
    HapticUtils.tap();

    final resolvedOrigName = _originalDisplayName.isNotEmpty
        ? _originalDisplayName
        : '${_nameController.text.trim()} ${_surnameController.text.trim()}'
            .trim();
    final effectiveIsContact = isContact ?? _isInContacts;

    final result = await Navigator.of(context).push<ContactEditResult>(
      SwipeBackPageRoute(
        builder: (_) => ContactEditScreen(
          userId: uid,
          isContact: effectiveIsContact,
          initialContact: _contactEntry,
          initialFirstName: _contactEntry?.customFirstName.isNotEmpty == true
              ? _contactEntry!.customFirstName
              : _nameController.text.trim(),
          initialLastName: _contactEntry?.customLastName.isNotEmpty == true
              ? _contactEntry!.customLastName
              : _surnameController.text.trim(),
          initialNote: _contactEntry?.note,
          username: _usernameController.text.trim(),
          originalDisplayName: resolvedOrigName,
          originalAvatarUrl: _originalAvatarUrl,
          customAvatarUrl: _contactEntry?.customAvatarUrl,
          currentChatId: _resolvedChatId,
          isOnline: _isOnline,
          lastSeen: _lastSeen,
          autofocusNote: autofocusNote,
        ),
      ),
    );
    if (!mounted) return;

    final updated = ContactsService.getCached(uid);
    setState(() {
      _contactEntry = updated;
      _isInContacts = updated?.isContact == true;
      _syncPeerAvatarUrlsFromState();
    });
    _updateTopLuminance();
    if (result != null) {
      widget.onUpdate?.call();
      unawaited(_loadOtherUserProfile());
    }
  }

  Future<void> _confirmRemoveContact() async {
    final uid = widget.userId;
    if (uid == null || uid.isEmpty) return;
    HapticUtils.tap();

    final l10n = context.l10n;
    final confirmed = await showTheavDialog<bool>(
      context: context,
      title: _tr(l10n, 'contact_delete_button', 'Удалить контакт'),
      message: _tr(
        l10n,
        'contact_delete_confirm_body',
        'Контакт «{name}» будет удалён из вашего списка контактов.',
      ).replaceAll('{name}', _getDisplayName()),
      actions: [
        TheavDialogAction<bool>(
          label: _tr(l10n, 'profile_cancel', 'Отмена'),
          result: false,
        ),
        TheavDialogAction<bool>(
          label: _tr(l10n, 'profile_delete_action', 'Удалить'),
          result: true,
          isDestructive: true,
        ),
      ],
    );
    if (confirmed != true || !mounted) return;

    final res = await ContactsService.deleteContact(uid);
    if (!mounted) return;

    if (res['success'] == true) {
      final remaining = ContactsService.getCached(uid);
      setState(() {
        _contactEntry = remaining;
        _isInContacts = remaining?.isContact == true;
        _syncPeerAvatarUrlsFromState();
      });
      _showToast('Контакт удалён');
      widget.onUpdate?.call();
      unawaited(_loadOtherUserProfile());
    } else {
      _showToast(
        res['message']?.toString() ?? 'Не удалось удалить контакт',
      );
    }
  }

  String _getDisplayName() {
    if (_isSystem) {
      final raw = _nameController.text.trim().isNotEmpty
          ? _nameController.text.trim()
          : (widget.initialName?.trim() ?? '');
      if (raw.isEmpty ||
          raw == 'Системные уведомления' ||
          raw == 'System Notifications' ||
          raw == 'system_notifications_title') {
        final loc = AppLocalizations.of(context);
        return loc != null
            ? _tr(loc, 'system_notifications_title', 'Системные уведомления')
            : 'Системные уведомления';
      }
      return raw;
    }

    if (_isUser) {
      final custom = _contactEntry?.customName.trim() ?? '';
      if (custom.isNotEmpty) return custom;
    }
    final name = _nameController.text.trim();
    final surname = _surnameController.text.trim();
    if (name.isEmpty && surname.isEmpty) {
      if (_usernameController.text.isNotEmpty) {
        return '@${_usernameController.text}';
      }
      return widget.initialName ?? '';
    }
    return '$name $surname'.trim();
  }

  int? _calculateAge(DateTime? birthday) {
    if (birthday == null) return null;
    final now = DateTime.now();
    int age = now.year - birthday.year;
    if (now.month < birthday.month ||
        (now.month == birthday.month && now.day < birthday.day)) {
      age--;
    }
    return age >= 0 ? age : null;
  }

  String? _formatBirthday(DateTime? date, AppLocalizations l10n) {
    if (date == null) return null;
    const fallbackMonths = [
      'января',
      'февраля',
      'марта',
      'апреля',
      'мая',
      'июня',
      'июля',
      'августа',
      'сентября',
      'октября',
      'ноября',
      'декабря',
    ];
    final monthIdx = date.month.clamp(1, 12);
    final monthName = _tr(
      l10n,
      'profile_month_$monthIdx',
      fallbackMonths[monthIdx - 1],
    );
    return '${date.day} $monthName ${date.year}';
  }
}

/// Круглая кнопка в шапке профиля с иконкой `iconoir_flutter`.
class _RoundHeaderButton extends StatelessWidget {
  final Widget Function(Color color, double size) iconBuilder;
  final Color iconColor;
  final bool isDark;
  final bool glassEnabled;
  final bool isLite;
  final VoidCallback? onTap;

  const _RoundHeaderButton({
    Key? key,
    required this.iconBuilder,
    required this.iconColor,
    required this.isDark,
    this.glassEnabled = false,
    this.isLite = false,
    this.onTap,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    const size = 44.0;

    final glassProvider =
        glassEnabled ? LiquidGlassProvider.maybeOf(context) : null;
    if (glassEnabled && glassProvider != null) {
      final glassStyle = glassProvider.createStyle(
        context: context,
        isDarkOverride: isDark,
        isLiteOverride: isLite,
        color: isDark ? const Color(0x33202025) : const Color(0x66FFFFFF),
        refractionIndex: 1.15,
        refractionWidth: 22.0,
        shape: const LiquidGlassShape.roundedRectangle(
          cornerRadius: size / 2,
        ),
      );

      final buttonChild = SizedBox(
        width: size,
        height: size,
        child: Center(
          child: iconBuilder(iconColor, 22.0),
        ),
      );

      return GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: SizedBox(
          width: size,
          height: size,
          child: LiquidGlassLens(
            style: glassStyle,
            touch: const LiquidGlassTouch.flexing(
              LiquidGlassFlex(
                stretch: 6,
                squeeze: 0.65,
                lean: 0.30,
                grip: 0.50,
              ),
            ),
            child: buttonChild,
          ),
        ),
      );
    }

    final mat = ProfileMaterialStyle.of(context);

    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: mat.isDark ? 0.22 : 0.08),
              blurRadius: 8,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: ClipOval(
          child: mat.wrapBlur(
            sigma: 14.0,
            child: Container(
              width: size,
              height: size,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: mat.buttonFill,
                shape: BoxShape.circle,
                border: Border.all(
                  color: mat.borderColor,
                  width: 0.5,
                ),
              ),
              child: iconBuilder(mat.foreground, 22.0),
            ),
          ),
        ),
      ),
    );
  }
}

class _MorphMenuItemData {
  final String id;
  final String label;
  final bool isDestructive;
  final Widget Function(Color color, double size) iconBuilder;

  const _MorphMenuItemData({
    required this.id,
    required this.label,
    required this.iconBuilder,
    this.isDestructive = false,
  });
}

class _ThreeDotsGlyph extends StatelessWidget {
  final double size;
  final Color? color;
  final VoidCallback onTap;

  const _ThreeDotsGlyph({
    super.key,
    required this.size,
    this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final iconColor = color ?? context.theav.onSurface;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: SizedBox(
        width: size,
        height: size,
        child: Center(
          child: iconoir.MoreVert(
            width: 22.0,
            height: 22.0,
            color: iconColor,
          ),
        ),
      ),
    );
  }
}

class _TopMorphMenu extends StatelessWidget {
  final double width;
  final bool isDark;
  final Color? foregroundColor;
  final Color? destructiveColor;
  final List<_MorphMenuItemData> items;
  final ValueChanged<String> onItemTap;

  const _TopMorphMenu({
    super.key,
    required this.width,
    required this.isDark,
    this.foregroundColor,
    this.destructiveColor,
    required this.items,
    required this.onItemTap,
  });

  @override
  Widget build(BuildContext context) {
    final double totalHeight = items.length * 44.0 + 12.0;
    return SizedBox(
      width: width,
      height: totalHeight,
      child: OverflowBox(
        minWidth: width,
        maxWidth: width,
        minHeight: 0,
        maxHeight: totalHeight,
        alignment: Alignment.topCenter,
        child: Material(
          color: Colors.transparent,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6.0),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (int i = 0; i < items.length; i++)
                  _MorphMenuRow(
                    key: ValueKey(items[i].id),
                    item: items[i],
                    isDark: isDark,
                    foregroundColor: foregroundColor,
                    destructiveColor: destructiveColor,
                    onTap: () => onItemTap(items[i].id),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MorphMenuRow extends StatelessWidget {
  final _MorphMenuItemData item;
  final bool isDark;
  final Color? foregroundColor;
  final Color? destructiveColor;
  final VoidCallback onTap;

  const _MorphMenuRow({
    super.key,
    required this.item,
    required this.isDark,
    this.foregroundColor,
    this.destructiveColor,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final defaultColor = foregroundColor ??
        (isDark ? Colors.white.withValues(alpha: 0.92) : context.theav.onSurface);
    final itemColor = item.isDestructive
        ? (destructiveColor ?? Colors.red.shade400)
        : defaultColor;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: SizedBox(
        height: 44.0,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14.0),
          child: Row(
            children: [
              item.iconBuilder(itemColor, 20.0),
              const SizedBox(width: 10.0),
              Expanded(
                child: Text(
                  item.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15.0,
                    fontWeight: FontWeight.w500,
                    color: itemColor,
                    letterSpacing: -0.2,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MorphingHeaderMenuButton extends StatefulWidget {
  final Color iconColor;
  final bool isDark;
  final bool glassEnabled;
  final bool isLite;
  final List<_MorphMenuItemData> items;
  final ValueChanged<String> onItemSelected;
  final ValueChanged<bool>? onOpenChanged;

  const _MorphingHeaderMenuButton({
    Key? key,
    required this.iconColor,
    required this.isDark,
    this.glassEnabled = false,
    this.isLite = false,
    required this.items,
    required this.onItemSelected,
    this.onOpenChanged,
  }) : super(key: key);

  @override
  State<_MorphingHeaderMenuButton> createState() =>
      _MorphingHeaderMenuButtonState();
}

class _MorphingHeaderMenuButtonState extends State<_MorphingHeaderMenuButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _curve;
  bool _isOpen = false;
  static const double _ctrlSize = 44.0;
  static const double _menuWidth = 224.0;

  bool get isOpen => _isOpen;

  void closeMenu() => _closeMenu();

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 280),
      reverseDuration: const Duration(milliseconds: 220),
    );
    _curve = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeInOutCubic,
      reverseCurve: Curves.easeInOutCubic,
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _toggleMenu() {
    if (_isOpen) {
      _closeMenu();
    } else {
      _openMenu();
    }
  }

  void _openMenu() {
    if (_isOpen) return;
    HapticUtils.tap();
    setState(() {
      _isOpen = true;
    });
    _controller.forward();
    widget.onOpenChanged?.call(true);
  }

  void _closeMenu() {
    if (!_isOpen) return;
    setState(() {
      _isOpen = false;
    });
    _controller.reverse();
    widget.onOpenChanged?.call(false);
  }

  void _handleAction(String id) {
    setState(() {
      _isOpen = false;
    });
    _controller.reverse();
    widget.onOpenChanged?.call(false);
    widget.onItemSelected(id);
  }

  @override
  Widget build(BuildContext context) {
    final openHeight = math.max(_ctrlSize, widget.items.length * 44.0 + 12.0);
    final glassProvider =
        widget.glassEnabled ? LiquidGlassProvider.maybeOf(context) : null;

    if (widget.glassEnabled && glassProvider != null) {
      final glassStyle = glassProvider.createStyle(
        context: context,
        isDarkOverride: widget.isDark,
        isLiteOverride: widget.isLite,
        color: widget.isDark
            ? const Color(0x33202025)
            : const Color(0x66FFFFFF),
        refractionIndex: 1.15,
        refractionWidth: 22.0,
        shape: const LiquidGlassShape.roundedRectangle(
          cornerRadius: _ctrlSize / 2,
        ),
      );
      final Widget morphChild = SizedBox(
        width: _menuWidth,
        height: openHeight,
        child: LiquidGlassMorph(
          key: const ValueKey<String>('profile_header_menu_morph'),
          alignment: Alignment.topRight,
          motion: LiquidGlassMorphMotion.fluid,
          smoothness: 28,
          style: glassStyle,
          touch: !_isOpen
              ? const LiquidGlassTouch.flexing(
                  LiquidGlassFlex(
                    stretch: 5,
                    squeeze: 0.70,
                    lean: 0.25,
                    grip: 0.45,
                  ),
                )
              : null,
          child: _isOpen
              ? _TopMorphMenu(
                  key: const ValueKey<String>('profile_menu'),
                  width: _menuWidth,
                  isDark: widget.isDark,
                  items: widget.items,
                  onItemTap: _handleAction,
                )
              : _ThreeDotsGlyph(
                  key: const ValueKey<String>('profile_glyph'),
                  size: _ctrlSize,
                  color: widget.iconColor,
                  onTap: _toggleMenu,
                ),
        ),
      );

      if (widget.onOpenChanged != null) {
        return morphChild;
      }

      return TapRegion(
        onTapOutside: (_) {
          if (_isOpen) {
            _closeMenu();
          }
        },
        child: morphChild,
      );
    }

    final mat = ProfileMaterialStyle.of(context);
    final Widget animatedChild = AnimatedBuilder(
      animation: _curve,
      builder: (context, _) {
        final t = _curve.value;
        final currentWidth =
            _ctrlSize + (_menuWidth - _ctrlSize) * t;
        final currentHeight =
            _ctrlSize + (openHeight - _ctrlSize) * t;

        final glyphOpacity = (1.0 - t * 2.4).clamp(0.0, 1.0);
        final glyphScale = 1.0 - 0.15 * t;
        final menuOpacity = ((t - 0.25) / 0.75).clamp(0.0, 1.0);
        final menuSlideY = (1.0 - menuOpacity) * -12.0;

        final innerContent = SizedBox(
          width: currentWidth,
          height: currentHeight,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(_ctrlSize / 2),
            child: Stack(
              alignment: Alignment.topRight,
              children: [
                if (glyphOpacity > 0.001)
                  IgnorePointer(
                    ignoring: _isOpen,
                    child: Opacity(
                      opacity: glyphOpacity,
                      child: Transform.scale(
                        scale: glyphScale,
                        child: _ThreeDotsGlyph(
                          key: const ValueKey<String>('profile_glyph'),
                          size: _ctrlSize,
                          color: mat.foreground,
                          onTap: _toggleMenu,
                        ),
                      ),
                    ),
                  ),
                if (menuOpacity > 0.001)
                  IgnorePointer(
                    ignoring: !_isOpen,
                    child: Opacity(
                      opacity: menuOpacity,
                      child: Transform.translate(
                        offset: Offset(0, menuSlideY),
                        child: _TopMorphMenu(
                          key: const ValueKey<String>('profile_menu'),
                          width: _menuWidth,
                          isDark: mat.isDark,
                          foregroundColor: mat.foreground,
                          destructiveColor: mat.destructive,
                          items: widget.items,
                          onItemTap: _handleAction,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );

        return Container(
          width: currentWidth,
          height: currentHeight,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(_ctrlSize / 2),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(
                  alpha: (mat.isDark ? 0.22 : 0.08) + 0.12 * t,
                ),
                blurRadius: 8 + 14 * t,
                offset: Offset(0, 2 + 6 * t),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(_ctrlSize / 2),
            child: mat.wrapBlur(
              sigma: 14.0,
              child: Container(
                width: currentWidth,
                height: currentHeight,
                decoration: BoxDecoration(
                  color: Color.lerp(mat.buttonFill, mat.panelFill, t)!,
                  borderRadius: BorderRadius.circular(_ctrlSize / 2),
                  border: Border.all(
                    color: mat.borderColor,
                    width: 0.5,
                  ),
                ),
                child: innerContent,
              ),
            ),
          ),
        );
      },
    );

    if (widget.onOpenChanged != null) {
      return animatedChild;
    }

    return TapRegion(
      onTapOutside: (_) {
        if (_isOpen) {
          _closeMenu();
        }
      },
      child: animatedChild,
    );
  }
}
