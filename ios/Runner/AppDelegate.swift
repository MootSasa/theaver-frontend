import Flutter
import UIKit
import AudioToolbox
import AVFoundation
import MediaPlayer
import Network
import ObjectiveC
import UserNotifications
import WebKit

private final class WebViewPullToRefreshHandler: NSObject {
  weak var webView: WKWebView?
  let refreshControl = UIRefreshControl()
  private var endTimer: Timer?
  private var loadingObserver: NSKeyValueObservation?

  init(webView: WKWebView) {
    self.webView = webView
    super.init()
    refreshControl.addTarget(self, action: #selector(handleRefresh), for: .valueChanged)
    loadingObserver = webView.observe(\.isLoading, options: [.new]) { [weak self] _, change in
      if change.newValue == false {
        DispatchQueue.main.async {
          self?.stopRefreshing()
        }
      }
    }
  }

  @objc private func handleRefresh() {
    guard let wv = webView else {
      stopRefreshing()
      return
    }
    wv.reload()
    endTimer?.invalidate()
    endTimer = Timer.scheduledTimer(withTimeInterval: 3.0, repeats: false) { [weak self] _ in
      DispatchQueue.main.async {
        self?.stopRefreshing()
      }
    }
  }

  func stopRefreshing() {
    endTimer?.invalidate()
    endTimer = nil
    if refreshControl.isRefreshing {
      refreshControl.endRefreshing()
    }
  }

  deinit {
    endTimer?.invalidate()
    loadingObserver?.invalidate()
  }
}

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate, FlutterStreamHandler {
  private static let pullToRefreshAssocKey = UnsafeRawPointer(
    UnsafeMutablePointer<UInt8>.allocate(capacity: 1)
  )
  private var proximityEventSink: FlutterEventSink?
  private var mediaSessionChannel: FlutterMethodChannel?
  private var screenSecurityChannel: FlutterMethodChannel?
  private var screenSecurityObserversRegistered = false
  private var isScreenProtectionEnabled = false
  private var secureProtectionField: UITextField?
  private var secureLayerAttached = false
  private weak var originalWindowSuperlayer: CALayer?
  private var originalWindowLayerIndex: Int?
  private weak var securedWindow: UIWindow?
  private var privacyCurtainView: UIView?
  private var remoteCommandsConfigured = false
  private var blockAllCookiesRuleList: WKContentRuleList?
  private var blockThirdPartyCookiesRuleList: WKContentRuleList?
  private var cachedNetworkType: String = "wifi"
  private var networkMonitorStarted = false
  private var networkPathMonitor: AnyObject?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // AppDelegate (FlutterAppDelegate) is the notification center delegate: it handles
    // the native "reply"/"mark_read" actions of remote chat pushes and forwards
    // everything else to the plugins (firebase_messaging, flutter_local_notifications).
    UNUserNotificationCenter.current().delegate = self
    registerNotificationCategories()

    let controller = window?.rootViewController as? FlutterViewController
    if let messenger = controller?.binaryMessenger {
      setupMediaMuxer(messenger: messenger)
      setupProximityAndMediaSession(messenger: messenger)
      setupNativeNotifications(messenger: messenger)
      setupBrowserStorageChannel(messenger: messenger)
      setupWebViewSnapshotChannel(messenger: messenger)
      setupDisplayCutoutChannel(messenger: messenger)
      setupAppIconChannel(messenger: messenger)
      setupDeviceSystemChannels(messenger: messenger)
      setupScreenSecurityChannel(messenger: messenger)
    }
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let messenger = engineBridge.applicationRegistrar.messenger()
    setupMediaMuxer(messenger: messenger)
    setupProximityAndMediaSession(messenger: messenger)
    setupNativeNotifications(messenger: messenger)
    setupBrowserStorageChannel(messenger: messenger)
    setupWebViewSnapshotChannel(messenger: messenger)
    setupDisplayCutoutChannel(messenger: messenger)
    setupAppIconChannel(messenger: messenger)
    setupDeviceSystemChannels(messenger: messenger)
    setupScreenSecurityChannel(messenger: messenger)
  }

  private func setupProximityAndMediaSession(messenger: FlutterBinaryMessenger) {
    let proximityChannel = FlutterMethodChannel(name: "app.theaver.messenger/proximity", binaryMessenger: messenger)
    proximityChannel.setMethodCallHandler { [weak self] (call, result) in
      guard let self = self else { return }
      switch call.method {
      case "startMonitoring":
        DispatchQueue.main.async {
          UIDevice.current.isProximityMonitoringEnabled = true
          result(UIDevice.current.isProximityMonitoringEnabled)
        }
      case "stopMonitoring":
        DispatchQueue.main.async {
          UIDevice.current.isProximityMonitoringEnabled = false
          result(true)
        }
      case "setEarpieceMode":
        let args = call.arguments as? [String: Any]
        let enabled = args?["enabled"] as? Bool ?? false
        let session = AVAudioSession.sharedInstance()
        do {
          if enabled {
            try session.setCategory(.playAndRecord, mode: .voiceChat, options: [.allowBluetooth, .allowBluetoothA2DP])
            try session.overrideOutputAudioPort(.none)
          } else {
            try session.setCategory(.playback, mode: .spokenAudio, options: [])
            try session.overrideOutputAudioPort(.none)
          }
          try session.setActive(true)
          result(true)
        } catch {
          result(false)
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    let eventChannel = FlutterEventChannel(name: "app.theaver.messenger/proximity_events", binaryMessenger: messenger)
    eventChannel.setStreamHandler(self)

    let mediaChannel = FlutterMethodChannel(name: "app.theaver.messenger/media_session", binaryMessenger: messenger)
    self.mediaSessionChannel = mediaChannel
    mediaChannel.setMethodCallHandler { [weak self] (call, result) in
      guard let self = self else { return }
      switch call.method {
      case "updateMetadata":
        guard let args = call.arguments as? [String: Any] else {
          result(false)
          return
        }
        self.configureRemoteCommandsIfNeeded()
        let title = args["title"] as? String ?? "Voice Message"
        let artist = args["artist"] as? String ?? "Theaver"
        let durationMs = args["durationMs"] as? Int ?? 0
        let positionMs = args["positionMs"] as? Int ?? 0
        let isPlaying = args["isPlaying"] as? Bool ?? false
        let speed = args["speed"] as? Double ?? 1.0

        var nowPlayingInfo = [String: Any]()
        nowPlayingInfo[MPMediaItemPropertyTitle] = title
        nowPlayingInfo[MPMediaItemPropertyArtist] = artist
        nowPlayingInfo[MPMediaItemPropertyPlaybackDuration] = Double(durationMs) / 1000.0
        nowPlayingInfo[MPNowPlayingInfoPropertyElapsedPlaybackTime] = Double(positionMs) / 1000.0
        nowPlayingInfo[MPNowPlayingInfoPropertyPlaybackRate] = isPlaying ? speed : 0.0
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nowPlayingInfo
        result(true)
      case "clearSession":
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        result(true)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func configureRemoteCommandsIfNeeded() {
    guard !remoteCommandsConfigured else { return }
    remoteCommandsConfigured = true
    let commandCenter = MPRemoteCommandCenter.shared()

    commandCenter.playCommand.isEnabled = true
    commandCenter.playCommand.addTarget { [weak self] _ in
      self?.mediaSessionChannel?.invokeMethod("onPlay", arguments: nil)
      return .success
    }

    commandCenter.pauseCommand.isEnabled = true
    commandCenter.pauseCommand.addTarget { [weak self] _ in
      self?.mediaSessionChannel?.invokeMethod("onPause", arguments: nil)
      return .success
    }

    commandCenter.togglePlayPauseCommand.isEnabled = true
    commandCenter.togglePlayPauseCommand.addTarget { [weak self] _ in
      self?.mediaSessionChannel?.invokeMethod("onTogglePlayPause", arguments: nil)
      return .success
    }

    commandCenter.nextTrackCommand.isEnabled = true
    commandCenter.nextTrackCommand.addTarget { [weak self] _ in
      self?.mediaSessionChannel?.invokeMethod("onNext", arguments: nil)
      return .success
    }

    commandCenter.changePlaybackPositionCommand.isEnabled = true
    commandCenter.changePlaybackPositionCommand.addTarget { [weak self] event in
      guard let posEvent = event as? MPChangePlaybackPositionCommandEvent else {
        return .commandFailed
      }
      let posMs = Int(posEvent.positionTime * 1000.0)
      self?.mediaSessionChannel?.invokeMethod("onSeek", arguments: ["positionMs": posMs])
      return .success
    }
  }

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    self.proximityEventSink = events
    NotificationCenter.default.addObserver(
      self,
      selector: #selector(proximityStateDidChange),
      name: UIDevice.proximityStateDidChangeNotification,
      object: nil
    )
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    NotificationCenter.default.removeObserver(
      self,
      name: UIDevice.proximityStateDidChangeNotification,
      object: nil
    )
    self.proximityEventSink = nil
    return nil
  }

  @objc private func proximityStateDidChange() {
    let isNear = UIDevice.current.proximityState
    proximityEventSink?(isNear)
  }

  // MARK: - Native notifications (chat pushes)

  /// Shared with the NotificationService extension (keep in sync with NotificationService.swift).
  private enum NativeNotifications {
    static let channelName = "app.theaver.messenger/native_notifications"
    static let appGroupId = "group.app.theaver.messenger"
    static let baseUrlKey = "notif_base_url"
    static let storageUrlKey = "notif_storage_url"
    static let authTokenKey = "notif_auth_token"
    static let accountTokensKey = "notif_account_tokens"
    static let userIdKey = "notif_user_id"
    static let deviceIdKey = "notif_device_id"
    static let localeKey = "notif_locale"

    static let messageCategory = "message"
    static let channelMessageCategory = "channel_message"
    static let callCategory = "incoming_call"
    static let replyAction = "reply"
    static let markReadAction = "mark_read"
    static let acceptCallAction = "accept_call"
    static let declineCallAction = "decline_call"

    static var defaults: UserDefaults? {
      return UserDefaults(suiteName: appGroupId)
    }

    static func isEnglishLocale() -> Bool {
      if let configured = defaults?.string(forKey: localeKey)?.trimmingCharacters(in: .whitespacesAndNewlines),
         !configured.isEmpty {
        return configured.lowercased().hasPrefix("en")
      }
      return Locale.preferredLanguages.first?.lowercased().hasPrefix("en") ?? false
    }

    /// Non-empty string from a push / channel value (String or NSNumber).
    static func string(_ raw: Any?) -> String? {
      var value: String?
      if let s = raw as? String {
        value = s
      } else if let n = raw as? NSNumber {
        value = n.stringValue
      }
      guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
            !trimmed.isEmpty,
            trimmed != "null" else {
        return nil
      }
      return trimmed
    }

    /// API base URL without a trailing "/" or "/api".
    static func apiBase() -> String? {
      guard var base = defaults?.string(forKey: baseUrlKey)?.trimmingCharacters(in: .whitespacesAndNewlines),
            !base.isEmpty else {
        return nil
      }
      while base.hasSuffix("/") {
        base.removeLast()
      }
      if base.lowercased().hasSuffix("/api") {
        base.removeLast(4)
      }
      return base.isEmpty ? nil : base
    }

    static func authToken() -> String? {
      guard let token = defaults?.string(forKey: authTokenKey), !token.isEmpty else {
        return nil
      }
      return token
    }

    static func authToken(for targetUserId: String?) -> String? {
      if let uid = targetUserId?.trimmingCharacters(in: .whitespacesAndNewlines),
         !uid.isEmpty,
         let map = defaults?.dictionary(forKey: accountTokensKey) as? [String: String],
         let scoped = map[uid],
         !scoped.isEmpty {
        return scoped
      }
      return authToken()
    }

    static func deviceId() -> String? {
      guard let did = defaults?.string(forKey: deviceIdKey), !did.isEmpty else {
        return nil
      }
      return did
    }
  }

  /// Message (reply / read), channel (read-only), and call (accept / decline) categories.
  /// Merged with the categories already registered.
  private func registerNotificationCategories() {
    let isEn = NativeNotifications.isEnglishLocale()
    let reply = UNTextInputNotificationAction(
      identifier: NativeNotifications.replyAction,
      title: isEn ? "Reply" : "Ответить",
      options: [],
      textInputButtonTitle: isEn ? "Send" : "Отправить",
      textInputPlaceholder: isEn ? "Message" : "Сообщение"
    )
    // No .foreground option: handled in the background, the app is not opened.
    let markRead = UNNotificationAction(
      identifier: NativeNotifications.markReadAction,
      title: isEn ? "Mark as read" : "Прочитано",
      options: []
    )
    let messageCategory = UNNotificationCategory(
      identifier: NativeNotifications.messageCategory,
      actions: [reply, markRead],
      intentIdentifiers: [],
      options: []
    )
    let channelMessageCategory = UNNotificationCategory(
      identifier: NativeNotifications.channelMessageCategory,
      actions: [markRead],
      intentIdentifiers: [],
      options: []
    )

    let accept = UNNotificationAction(
      identifier: NativeNotifications.acceptCallAction,
      title: isEn ? "Accept" : "Принять",
      options: [.foreground]
    )
    let decline = UNNotificationAction(
      identifier: NativeNotifications.declineCallAction,
      title: isEn ? "Decline" : "Отклонить",
      options: [.destructive]
    )
    let callCategory = UNNotificationCategory(
      identifier: NativeNotifications.callCategory,
      actions: [accept, decline],
      intentIdentifiers: [],
      options: []
    )

    let ours: Set<UNNotificationCategory> = [messageCategory, channelMessageCategory, callCategory]
    let ourIds = Set(ours.map { $0.identifier })
    let center = UNUserNotificationCenter.current()
    center.getNotificationCategories { existing in
      let merged = existing.filter { !ourIds.contains($0.identifier) }.union(ours)
      center.setNotificationCategories(merged)
    }
  }

  private func setupNativeNotifications(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: NativeNotifications.channelName, binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] (call, result) in
      let args = call.arguments as? [String: Any]
      switch call.method {
      case "configure":
        var localeChanged = false
        if let defaults = NativeNotifications.defaults, let args = args {
          let clearSession = (args["clear_session"] as? Bool) ?? false
          let prevLocale = defaults.string(forKey: NativeNotifications.localeKey)
          let mapping: [(String, String)] = [
            ("base_url", NativeNotifications.baseUrlKey),
            ("storage_url", NativeNotifications.storageUrlKey),
            ("token", NativeNotifications.authTokenKey),
            ("user_id", NativeNotifications.userIdKey),
            ("device_id", NativeNotifications.deviceIdKey),
            ("locale", NativeNotifications.localeKey),
          ]
          for (argKey, defaultsKey) in mapping {
            guard args.keys.contains(argKey) else { continue }
            if let value = NativeNotifications.string(args[argKey]) {
              defaults.set(value, forKey: defaultsKey)
            } else if clearSession || (argKey != "token" && argKey != "user_id") {
              // Empty / null value: only wipe credentials on explicit logout (clear_session)
              // so transient startup nulls never cause the NSE to redact incoming pushes.
              defaults.removeObject(forKey: defaultsKey)
            }
          }
          if clearSession {
            defaults.removeObject(forKey: NativeNotifications.accountTokensKey)
          } else if let rawTokens = args["account_tokens"] as? [String: Any] {
            var cleanTokens: [String: String] = [:]
            for (k, v) in rawTokens {
              let uid = k.trimmingCharacters(in: .whitespacesAndNewlines)
              if !uid.isEmpty, let tok = NativeNotifications.string(v) {
                cleanTokens[uid] = tok
              }
            }
            defaults.set(cleanTokens, forKey: NativeNotifications.accountTokensKey)
          }
          let newLocale = defaults.string(forKey: NativeNotifications.localeKey)
          localeChanged = newLocale != prevLocale
        }
        if localeChanged {
          self?.registerNotificationCategories()
        }
        result(nil)
      case "setBadgeCount":
        let count = (args?["count"] as? NSNumber)?.intValue ?? 0
        AppDelegate.setAppBadgeCount(max(0, count))
        result(nil)
      case "playInAppSound":
        let soundId = NativeNotifications.string(args?["sound"]) ?? ""
        AppDelegate.playInAppNotificationSound(soundId)
        result(nil)
      case "setState":
        if let repeatMins = (args?["repeat_notifications"] as? NSNumber)?.intValue, repeatMins <= 0 {
          AppDelegate.cancelAllPendingRepeatNotifications()
        }
        result(nil)
      case "onMessageDeleted":
        if let chatId = NativeNotifications.string(args?["chat_id"]) {
          let rawIds = (args?["message_ids"] as? [Any]) ?? []
          let idSet = Set(rawIds.compactMap { NativeNotifications.string($0) })
          if !idSet.isEmpty {
            AppDelegate.removeDeliveredMessageNotifications(chatId: chatId, messageIds: idSet, completion: nil)
          }
        }
        result(nil)
      case "onMessageEdited":
        if let chatId = NativeNotifications.string(args?["chat_id"]),
           let msgId = NativeNotifications.string(args?["message_id"]) {
          let newText = NativeNotifications.string(args?["message_text"]) ?? ""
          let previewHidden = (args?["preview_hidden"] as? Bool) ?? false
          AppDelegate.updateDeliveredMessageNotification(
            chatId: chatId,
            messageId: msgId,
            newText: newText,
            previewHidden: previewHidden,
            completion: nil
          )
        }
        result(nil)
      case "cancelCall":
        let callId = NativeNotifications.string(args?["call_id"]) ?? ""
        let chatId = NativeNotifications.string(args?["chat_id"]) ?? ""
        AppDelegate.removeDeliveredCallNotifications(callId: callId, chatId: chatId, completion: nil)
        result(nil)
      case "cancelChat":
        if let chatId = NativeNotifications.string(args?["chat_id"]) {
          AppDelegate.removeDeliveredChatNotifications(chatId: chatId, completion: nil)
        }
        result(nil)
      case "cancelAll":
        UNUserNotificationCenter.current().removeAllDeliveredNotifications()
        AppDelegate.cancelAllPendingRepeatNotifications()
        AppDelegate.setAppBadgeCount(0)
        result(nil)
      default:
        // setState, showChatNotification, getInitialTap, ...: no-op on iOS
        // (pushes are rendered by the NotificationService extension).
        result(nil)
      }
    }
  }

  private static var cachedSystemSounds: [String: SystemSoundID] = [:]

  /// Plays a bundled notification sound via AudioServicesPlaySystemSound so in-app
  /// banners respect the iPhone hardware Silent/Ringer switch and never interrupt music.
  private static func playInAppNotificationSound(_ rawSound: String) {
    let key = rawSound.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    if key == "none" { return }
    let allowed: Set<String> = ["aurora", "bamboo", "chime", "crystal", "pulse", "ringtone_classic"]
    let resource = allowed.contains(key) ? key : "crystal"
    DispatchQueue.main.async {
      if let existing = cachedSystemSounds[resource] {
        AudioServicesPlaySystemSound(existing)
        return
      }
      if let url = Bundle.main.url(forResource: resource, withExtension: "wav") {
        var soundId: SystemSoundID = 0
        let status = AudioServicesCreateSystemSoundID(url as CFURL, &soundId)
        if status == kAudioServicesNoError, soundId != 0 {
          cachedSystemSounds[resource] = soundId
          AudioServicesPlaySystemSound(soundId)
          return
        }
      }
      AudioServicesPlaySystemSound(1007)
    }
  }

  private static func cancelPendingRepeatNotifications(chatId: String) {
    guard !chatId.isEmpty else { return }
    let prefix = "theaver_repeat_\(chatId)_"
    let center = UNUserNotificationCenter.current()
    center.getPendingNotificationRequests { requests in
      let ids = requests
        .map { $0.identifier }
        .filter { $0.hasPrefix(prefix) }
      if !ids.isEmpty {
        center.removePendingNotificationRequests(withIdentifiers: ids)
      }
    }
  }

  private static func cancelAllPendingRepeatNotifications() {
    let center = UNUserNotificationCenter.current()
    center.getPendingNotificationRequests { requests in
      let repeatIds = requests
        .map { $0.identifier }
        .filter { $0.hasPrefix("theaver_repeat_") }
      if !repeatIds.isEmpty {
        center.removePendingNotificationRequests(withIdentifiers: repeatIds)
      }
    }
  }

  private static func setAppBadgeCount(_ count: Int) {
    let safeCount = max(0, count)
    DispatchQueue.main.async {
      if #available(iOS 16.0, *) {
        UNUserNotificationCenter.current().setBadgeCount(safeCount) { _ in }
      } else {
        UIApplication.shared.applicationIconBadgeNumber = safeCount
      }
    }
  }

  /// Removes delivered call notifications matching [callId] or [chatId] (or all call notifications if both empty).
  private static func removeDeliveredCallNotifications(
    callId: String,
    chatId: String,
    completion: (() -> Void)?
  ) {
    let center = UNUserNotificationCenter.current()
    center.getDeliveredNotifications { notifications in
      let ids = notifications.filter { notification in
        let content = notification.request.content
        let isCall = content.categoryIdentifier == NativeNotifications.callCategory ||
          NativeNotifications.string(content.userInfo["type"]) == "incoming_call"
        guard isCall else { return false }
        if callId.isEmpty && chatId.isEmpty { return true }
        if !callId.isEmpty && NativeNotifications.string(content.userInfo["call_id"]) == callId { return true }
        if !chatId.isEmpty && NativeNotifications.string(content.userInfo["chat_id"]) == chatId { return true }
        return false
      }.map { $0.request.identifier }
      if !ids.isEmpty {
        center.removeDeliveredNotifications(withIdentifiers: ids)
      }
      completion?()
    }
  }

  /// Updates an existing delivered notification's body in-place when a message is edited.
  private static func updateDeliveredMessageNotification(
    chatId: String,
    messageId: String,
    newText: String,
    previewHidden: Bool,
    completion: (() -> Void)?
  ) {
    let threadId = "chat_\(chatId)"
    let center = UNUserNotificationCenter.current()
    center.getDeliveredNotifications { notifications in
      guard let match = notifications.first(where: { n in
        let c = n.request.content
        let sameChat = c.threadIdentifier == threadId ||
          c.threadIdentifier.hasPrefix("\(threadId)_") ||
          NativeNotifications.string(c.userInfo["chat_id"]) == chatId
        let msgId = NativeNotifications.string(c.userInfo["id"]) ?? NativeNotifications.string(c.userInfo["message_id"])
        return sameChat && msgId == messageId
      }), let updated = match.request.content.mutableCopy() as? UNMutableNotificationContent else {
        completion?()
        return
      }
      let isEn = NativeNotifications.isEnglishLocale()
      let hidden = previewHidden || NativeNotifications.string(updated.userInfo["preview_hidden"])?.lowercased() == "true"
      updated.body = (hidden || newText.isEmpty) ? (isEn ? "New message" : "Новое сообщение") : newText
      updated.sound = nil
      let req = UNNotificationRequest(identifier: match.request.identifier, content: updated, trigger: nil)
      center.add(req) { _ in completion?() }
    }
  }

  /// Removes delivered notifications matching [chatId] and any id in [messageIds].
  private static func removeDeliveredMessageNotifications(
    chatId: String,
    messageIds: Set<String>,
    completion: (() -> Void)?
  ) {
    let threadId = "chat_\(chatId)"
    let center = UNUserNotificationCenter.current()
    center.getDeliveredNotifications { notifications in
      let ids = notifications.filter { notification in
        let content = notification.request.content
        let matchesChat = content.threadIdentifier == threadId ||
          content.threadIdentifier.hasPrefix("\(threadId)_") ||
          NativeNotifications.string(content.userInfo["chat_id"]) == chatId
        guard matchesChat else { return false }
        let msgId = NativeNotifications.string(content.userInfo["id"]) ??
          NativeNotifications.string(content.userInfo["message_id"])
        return msgId != nil && messageIds.contains(msgId!)
      }.map { $0.request.identifier }
      if !ids.isEmpty {
        center.removeDeliveredNotifications(withIdentifiers: ids)
      }
      completion?()
    }
  }

  /// Removes delivered and pending repeat notifications of a chat (thread "chat_<id>" or userInfo chat_id).
  private static func removeDeliveredChatNotifications(chatId: String, completion: (() -> Void)?) {
    cancelPendingRepeatNotifications(chatId: chatId)
    let threadId = "chat_\(chatId)"
    let center = UNUserNotificationCenter.current()
    center.getDeliveredNotifications { notifications in
      let ids = notifications.filter { notification in
        let content = notification.request.content
        if content.threadIdentifier == threadId || content.threadIdentifier.hasPrefix("\(threadId)_") {
          return true
        }
        return NativeNotifications.string(content.userInfo["chat_id"]) == chatId
      }.map { $0.request.identifier }
      if !ids.isEmpty {
        center.removeDeliveredNotifications(withIdentifiers: ids)
      }
      completion?()
    }
  }

  override func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    let action = response.actionIdentifier
    let request = response.notification.request
    let userInfo = request.content.userInfo
    if action == NativeNotifications.declineCallAction,
       request.trigger is UNPushNotificationTrigger {
      let callId = NativeNotifications.string(userInfo["call_id"]) ?? ""
      let chatId = NativeNotifications.string(userInfo["chat_id"]) ?? ""
      let targetUserId = NativeNotifications.string(userInfo["target_user_id"])
      handleNativeDeclineCall(
        callId: callId,
        chatId: chatId,
        targetUserId: targetUserId,
        completionHandler: completionHandler
      )
      return
    }
    if action == NativeNotifications.replyAction || action == NativeNotifications.markReadAction,
       request.trigger is UNPushNotificationTrigger,
       let chatId = NativeNotifications.string(userInfo["chat_id"]) {
      let text = (response as? UNTextInputNotificationResponse)?.userText
      let topicId = NativeNotifications.string(userInfo["topic_id"])
      let threadRootId = NativeNotifications.string(userInfo["thread_root_message_id"])
      let targetUserId = NativeNotifications.string(userInfo["target_user_id"])
      handleNativeChatAction(
        action: action,
        chatId: chatId,
        topicId: topicId,
        threadRootId: threadRootId,
        targetUserId: targetUserId,
        text: text,
        completionHandler: completionHandler
      )
      return
    }
    super.userNotificationCenter(center, didReceive: response, withCompletionHandler: completionHandler)
  }

  override func application(
    _ application: UIApplication,
    didReceiveRemoteNotification userInfo: [AnyHashable: Any],
    fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void
  ) {
    let pushType = NativeNotifications.string(userInfo["type"])
    if pushType == "read_status_updated",
       let chatId = NativeNotifications.string(userInfo["chat_id"]) {
      if let badgeStr = NativeNotifications.string(userInfo["badge_count"]),
         let badge = Int(badgeStr), badge >= 0 {
        AppDelegate.setAppBadgeCount(badge)
      }
      let badgeOnlyRaw = NativeNotifications.string(userInfo["badge_only"])?.lowercased()
      let badgeOnly = badgeOnlyRaw == "true" || badgeOnlyRaw == "1"
      if badgeOnly {
        super.application(
          application,
          didReceiveRemoteNotification: userInfo,
          fetchCompletionHandler: completionHandler
        )
        return
      }
      AppDelegate.removeDeliveredChatNotifications(chatId: chatId) {
        super.application(
          application,
          didReceiveRemoteNotification: userInfo,
          fetchCompletionHandler: completionHandler
        )
      }
      return
    }
    if pushType == "call_ended" {
      let callId = NativeNotifications.string(userInfo["call_id"]) ?? ""
      let chatId = NativeNotifications.string(userInfo["chat_id"]) ?? ""
      AppDelegate.removeDeliveredCallNotifications(callId: callId, chatId: chatId) {
        super.application(
          application,
          didReceiveRemoteNotification: userInfo,
          fetchCompletionHandler: completionHandler
        )
      }
      return
    }
    if pushType == "message_edited",
       let chatId = NativeNotifications.string(userInfo["chat_id"]),
       let msgId = NativeNotifications.string(userInfo["message_id"]) ?? NativeNotifications.string(userInfo["id"]) {
      let newText = NativeNotifications.string(userInfo["message_text"]) ?? ""
      let previewHidden = NativeNotifications.string(userInfo["preview_hidden"])?.lowercased() == "true"
      AppDelegate.updateDeliveredMessageNotification(
        chatId: chatId,
        messageId: msgId,
        newText: newText,
        previewHidden: previewHidden
      ) {
        super.application(
          application,
          didReceiveRemoteNotification: userInfo,
          fetchCompletionHandler: completionHandler
        )
      }
      return
    }
    if pushType == "message_deleted",
       let chatId = NativeNotifications.string(userInfo["chat_id"]) {
      var idSet = Set<String>()
      if let csv = NativeNotifications.string(userInfo["message_ids"]) {
        for part in csv.split(separator: ",") {
          let s = part.trimmingCharacters(in: .whitespacesAndNewlines)
          if !s.isEmpty { idSet.insert(s) }
        }
      }
      if let rawArr = userInfo["message_ids"] as? [Any] {
        for item in rawArr {
          if let s = NativeNotifications.string(item) { idSet.insert(s) }
        }
      }
      if let single = NativeNotifications.string(userInfo["message_id"]) ?? NativeNotifications.string(userInfo["id"]) {
        idSet.insert(single)
      }
      if !idSet.isEmpty {
        AppDelegate.removeDeliveredMessageNotifications(chatId: chatId, messageIds: idSet) {
          super.application(
            application,
            didReceiveRemoteNotification: userInfo,
            fetchCompletionHandler: completionHandler
          )
        }
        return
      }
    }
    super.application(
      application,
      didReceiveRemoteNotification: userInfo,
      fetchCompletionHandler: completionHandler
    )
  }

  private func handleNativeDeclineCall(
    callId: String,
    chatId: String,
    targetUserId: String?,
    completionHandler: @escaping () -> Void
  ) {
    let lock = NSLock()
    var finished = false
    var backgroundTask: UIBackgroundTaskIdentifier = .invalid

    func finish() {
      lock.lock()
      if finished {
        lock.unlock()
        return
      }
      finished = true
      lock.unlock()
      DispatchQueue.main.async {
        completionHandler()
        if backgroundTask != .invalid {
          UIApplication.shared.endBackgroundTask(backgroundTask)
          backgroundTask = .invalid
        }
      }
    }

    backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "theaver.decline_call") {
      finish()
    }

    AppDelegate.removeDeliveredCallNotifications(callId: callId, chatId: chatId) {
      guard !callId.isEmpty,
            let base = NativeNotifications.apiBase(),
            let token = NativeNotifications.authToken(for: targetUserId),
            let encodedCallId = callId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
            let declineUrl = URL(string: "\(base)/api/calls/\(encodedCallId)/decline") else {
        finish()
        return
      }
      AppDelegate.postJSON(url: declineUrl, token: token, body: ["reason": "declined"]) { _ in
        finish()
      }
    }
  }

  /// Sends the reply and/or marks the chat as read directly via the REST API, so the
  /// actions work even when the app was killed (iOS launches it in the background).
  private func handleNativeChatAction(
    action: String,
    chatId: String,
    topicId: String?,
    threadRootId: String?,
    targetUserId: String?,
    text: String?,
    completionHandler: @escaping () -> Void
  ) {
    let lock = NSLock()
    var finished = false
    var backgroundTask: UIBackgroundTaskIdentifier = .invalid

    func finish() {
      lock.lock()
      if finished {
        lock.unlock()
        return
      }
      finished = true
      lock.unlock()
      DispatchQueue.main.async {
        completionHandler()
        if backgroundTask != .invalid {
          UIApplication.shared.endBackgroundTask(backgroundTask)
          backgroundTask = .invalid
        }
      }
    }

    backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "theaver.notification_action") {
      finish()
    }

    let topicInt = topicId.flatMap { Int64($0) }.flatMap { $0 > 0 ? $0 : nil }
    let threadRootInt = threadRootId.flatMap { Int64($0) }.flatMap { $0 > 0 ? $0 : nil }
    var queryParts: [String] = []
    if let tid = topicInt { queryParts.append("topic_id=\(tid)") }
    if let thid = threadRootInt { queryParts.append("thread_root_message_id=\(thid)") }
    let readQuery = queryParts.isEmpty ? "" : "?" + queryParts.joined(separator: "&")

    guard let base = NativeNotifications.apiBase(),
          let token = NativeNotifications.authToken(for: targetUserId),
          let encodedChatId = chatId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
          let messagesUrl = URL(string: "\(base)/api/chats/\(encodedChatId)/messages"),
          let readUrl = URL(string: "\(base)/api/chats/\(encodedChatId)/messages/read\(readQuery)") else {
      finish()
      return
    }

    let markRead: (@escaping () -> Void) -> Void = { done in
      AppDelegate.postJSON(url: readUrl, token: token, body: [:]) { success in
        if success {
          AppDelegate.removeDeliveredChatNotifications(chatId: chatId) {
            done()
          }
        } else {
          done()
        }
      }
    }

    if action == NativeNotifications.markReadAction {
      markRead { finish() }
      return
    }

    // Reply.
    guard let message = text?.trimmingCharacters(in: .whitespacesAndNewlines), !message.isEmpty else {
      finish()
      return
    }
    var body: [String: Any] = [
      "content": message,
      "message_type": "text",
      "local_id": UUID().uuidString.lowercased(),
    ]
    if let tid = topicInt {
      body["topic_id"] = tid
    }
    if let thid = threadRootInt {
      body["thread_root_message_id"] = thid
    }
    AppDelegate.postJSON(url: messagesUrl, token: token, body: body) { success in
      if success {
        markRead { finish() }
      } else {
        AppDelegate.showReplyFailedNotification(chatId: chatId) { finish() }
      }
    }
  }

  private static func postJSON(
    url: URL,
    token: String,
    body: [String: Any],
    completion: @escaping (Bool) -> Void
  ) {
    var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
    request.httpMethod = "POST"
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
    if let deviceId = NativeNotifications.deviceId() {
      request.setValue(deviceId, forHTTPHeaderField: "X-Device-ID")
    }
    request.httpBody = try? JSONSerialization.data(withJSONObject: body, options: [])
    URLSession.shared.dataTask(with: request) { _, response, error in
      let status = (response as? HTTPURLResponse)?.statusCode ?? 0
      completion(error == nil && (200..<300).contains(status))
    }.resume()
  }

  /// Local notification shown when a background reply could not be sent.
  private static func showReplyFailedNotification(chatId: String, completion: @escaping () -> Void) {
    let isEn = NativeNotifications.isEnglishLocale()
    let content = UNMutableNotificationContent()
    content.title = "Theaver"
    content.body = isEn
      ? "Failed to send message. Open the chat to try again."
      : "Не удалось отправить сообщение. Откройте чат, чтобы повторить."
    content.threadIdentifier = "chat_\(chatId)"
    content.userInfo = ["type": "new_message", "chat_id": chatId]
    let request = UNNotificationRequest(
      identifier: "reply_failed_\(chatId)",
      content: content,
      trigger: nil
    )
    UNUserNotificationCenter.current().add(request) { _ in
      completion()
    }
  }

  private func setupMediaMuxer(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "com.example.app/media_muxer", binaryMessenger: messenger)
    channel.setMethodCallHandler { (call, result) in
      if call.method == "mux" {
        guard let args = call.arguments as? [String: Any],
              let videoPath = args["videoPath"] as? String,
              let audioPath = args["audioPath"] as? String,
              let outputPath = args["outputPath"] as? String else {
          result(FlutterError(code: "INVALID_ARGS", message: "Missing paths", details: nil))
          return
        }
        self.muxVideoAndAudio(videoPath: videoPath, audioPath: audioPath, outputPath: outputPath) { success, error in
          if success {
            result(true)
          } else {
            result(FlutterError(code: "MUX_ERROR", message: error?.localizedDescription ?? "Muxing failed", details: nil))
          }
        }
      } else if call.method == "getVideoThumbnail" {
        guard let args = call.arguments as? [String: Any],
              let videoPath = args["videoPath"] as? String,
              !videoPath.isEmpty else {
          result(nil)
          return
        }
        let maxSize = CGFloat((args["maxSize"] as? Int) ?? 640)
        self.extractVideoThumbnail(videoPath: videoPath, maxSize: maxSize) { payload in
          result(payload)
        }
      } else if call.method == "trimVideo" {
        guard let args = call.arguments as? [String: Any],
              let inputPath = args["inputPath"] as? String,
              let outputPath = args["outputPath"] as? String,
              let startMs = (args["startMs"] as? NSNumber)?.int64Value,
              let endMs = (args["endMs"] as? NSNumber)?.int64Value,
              endMs > startMs else {
          result(false)
          return
        }
        self.trimVideo(inputPath: inputPath, outputPath: outputPath, startMs: startMs, endMs: endMs) { success in
          result(success)
        }
      } else {
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func extractVideoThumbnail(videoPath: String, maxSize: CGFloat, completion: @escaping ([String: Any]?) -> Void) {
    DispatchQueue.global(qos: .userInitiated).async {
      let url = URL(fileURLWithPath: videoPath)
      let asset = AVURLAsset(url: url)
      let durationSec = CMTimeGetSeconds(asset.duration)
      let durationMs = durationSec.isFinite && durationSec > 0 ? Int((durationSec * 1000.0).rounded()) : 0

      var effWidth = 0
      var effHeight = 0
      if let track = asset.tracks(withMediaType: .video).first {
        let natural = track.naturalSize.applying(track.preferredTransform)
        effWidth = Int(abs(natural.width).rounded())
        effHeight = Int(abs(natural.height).rounded())
      }

      let generator = AVAssetImageGenerator(asset: asset)
      generator.appliesPreferredTrackTransform = true
      generator.maximumSize = CGSize(width: maxSize, height: maxSize)

      var response: [String: Any] = [:]
      if let cgImage = (try? generator.copyCGImage(at: .zero, actualTime: nil))
          ?? (try? generator.copyCGImage(at: CMTime(seconds: 0.5, preferredTimescale: 600), actualTime: nil)) {
        let uiImage = UIImage(cgImage: cgImage)
        if let jpeg = uiImage.jpegData(compressionQuality: 0.82) {
          response["thumbnail"] = FlutterStandardTypedData(bytes: jpeg)
        }
        if effWidth <= 0 { effWidth = cgImage.width }
        if effHeight <= 0 { effHeight = cgImage.height }
      }
      if effWidth > 0 { response["width"] = effWidth }
      if effHeight > 0 { response["height"] = effHeight }
      if durationMs > 0 {
        response["duration_ms"] = durationMs
        response["duration"] = max(1, Int((Double(durationMs) / 1000.0).rounded()))
      }

      DispatchQueue.main.async {
        completion(response.isEmpty ? nil : response)
      }
    }
  }

  private func muxVideoAndAudio(videoPath: String, audioPath: String, outputPath: String, completion: @escaping (Bool, Error?) -> Void) {
    let composition = AVMutableComposition()
    let videoURL = URL(fileURLWithPath: videoPath)
    let audioURL = URL(fileURLWithPath: audioPath)
    let videoAsset = AVURLAsset(url: videoURL)
    let audioAsset = AVURLAsset(url: audioURL)

    guard let videoTrack = videoAsset.tracks(withMediaType: .video).first,
          let compositionVideoTrack = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
      completion(false, NSError(domain: "MediaMuxer", code: -1, userInfo: [NSLocalizedDescriptionKey: "Video track not found"]))
      return
    }

    do {
      let videoDuration = videoAsset.duration
      try compositionVideoTrack.insertTimeRange(CMTimeRange(start: .zero, duration: videoDuration), of: videoTrack, at: .zero)
      compositionVideoTrack.preferredTransform = videoTrack.preferredTransform

      if let audioTrack = audioAsset.tracks(withMediaType: .audio).first,
         let compositionAudioTrack = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
        let audioDuration = min(videoDuration, audioAsset.duration)
        try compositionAudioTrack.insertTimeRange(CMTimeRange(start: .zero, duration: audioDuration), of: audioTrack, at: .zero)
      }

      let outputURL = URL(fileURLWithPath: outputPath)
      if FileManager.default.fileExists(atPath: outputPath) {
        try? FileManager.default.removeItem(at: outputURL)
      }

      guard let exportSession = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough) else {
        completion(false, NSError(domain: "MediaMuxer", code: -2, userInfo: [NSLocalizedDescriptionKey: "Failed to create export session"]))
        return
      }

      exportSession.outputURL = outputURL
      exportSession.outputFileType = .mp4
      exportSession.shouldOptimizeForNetworkUse = true
      exportSession.exportAsynchronously {
        DispatchQueue.main.async {
          if exportSession.status == .completed {
            completion(true, nil)
          } else {
            completion(false, exportSession.error)
          }
        }
      }
    } catch {
      completion(false, error)
    }
  }

  private func trimVideo(inputPath: String, outputPath: String, startMs: Int64, endMs: Int64, completion: @escaping (Bool) -> Void) {
    let inputURL = URL(fileURLWithPath: inputPath)
    let outputURL = URL(fileURLWithPath: outputPath)
    let asset = AVURLAsset(url: inputURL)
    if FileManager.default.fileExists(atPath: outputPath) {
      try? FileManager.default.removeItem(at: outputURL)
    }
    guard let exportSession = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) else {
      completion(false)
      return
    }
    let startTime = CMTime(value: max(0, startMs), timescale: 1000)
    let duration = CMTime(value: max(1, endMs - max(0, startMs)), timescale: 1000)
    exportSession.timeRange = CMTimeRange(start: startTime, duration: duration)
    exportSession.outputURL = outputURL
    exportSession.outputFileType = .mp4
    exportSession.shouldOptimizeForNetworkUse = true
    exportSession.exportAsynchronously {
      DispatchQueue.main.async {
        completion(exportSession.status == .completed)
      }
    }
  }

  private func activeKeyWindow() -> UIWindow? {
    if #available(iOS 13.0, *) {
      let scenes = UIApplication.shared.connectedScenes
        .compactMap { $0 as? UIWindowScene }
      let activeScene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
      if let key = activeScene?.windows.first(where: { $0.isKeyWindow }) ?? activeScene?.windows.first {
        return key
      }
    }
    if let appWindow = self.window {
      return appWindow
    }
    return UIApplication.shared.windows.first(where: { $0.isKeyWindow }) ?? UIApplication.shared.windows.first
  }

  private func collectWebViews(in view: UIView?, onlyVisible: Bool, out: inout [WKWebView]) {
    guard let view = view else { return }
    if onlyVisible && (view.isHidden || view.alpha <= 0.01 || view.bounds.width <= 0 || view.bounds.height <= 0) {
      return
    }
    if let webView = view as? WKWebView {
      out.append(webView)
      return
    }
    for subview in view.subviews {
      collectWebViews(in: subview, onlyVisible: onlyVisible, out: &out)
    }
  }

  private func findTargetWebView(targetUrl: String?) -> WKWebView? {
    guard let root = activeKeyWindow() else { return nil }
    var candidates = [WKWebView]()
    collectWebViews(in: root, onlyVisible: true, out: &candidates)
    if candidates.isEmpty { return nil }
    let query = targetUrl?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    if !query.isEmpty {
      if let exact = candidates.last(where: { ($0.url?.absoluteString ?? "") == query }) {
        return exact
      }
      if let queryHost = URL(string: query)?.host?.lowercased(), !queryHost.isEmpty {
        if let hostMatch = candidates.last(where: { $0.url?.host?.lowercased() == queryHost }) {
          return hostMatch
        }
      }
    }
    var best: WKWebView?
    var bestArea: CGFloat = -1
    for wv in candidates {
      let area = wv.bounds.width * wv.bounds.height
      if area >= bestArea {
        best = wv
        bestArea = area
      }
    }
    return best
  }

  private func allMountedWebViews() -> [WKWebView] {
    var result = [WKWebView]()
    if let root = activeKeyWindow() {
      collectWebViews(in: root, onlyVisible: false, out: &result)
    }
    return result
  }

  private func applyPullToRefresh(enabled: Bool, to webView: WKWebView) {
    let existing = objc_getAssociatedObject(
      webView,
      AppDelegate.pullToRefreshAssocKey
    ) as? WebViewPullToRefreshHandler

    if enabled {
      let handler: WebViewPullToRefreshHandler
      if let existing = existing {
        handler = existing
      } else {
        handler = WebViewPullToRefreshHandler(webView: webView)
        objc_setAssociatedObject(
          webView,
          AppDelegate.pullToRefreshAssocKey,
          handler,
          .OBJC_ASSOCIATION_RETAIN_NONATOMIC
        )
      }
      webView.scrollView.bounces = true
      webView.scrollView.alwaysBounceVertical = true
      if webView.scrollView.refreshControl !== handler.refreshControl {
        webView.scrollView.refreshControl = handler.refreshControl
      }
    } else if let existing = existing {
      existing.stopRefreshing()
      if webView.scrollView.refreshControl === existing.refreshControl {
        webView.scrollView.refreshControl = nil
      }
      objc_setAssociatedObject(
        webView,
        AppDelegate.pullToRefreshAssocKey,
        nil,
        .OBJC_ASSOCIATION_ASSIGN
      )
    }
  }

  private func setupWebViewSnapshotChannel(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "app.theaver.messenger/webview_snapshot",
      binaryMessenger: messenger
    )
    channel.setMethodCallHandler { [weak self] (call, result) in
      guard let self = self else {
        result(nil)
        return
      }
      let args = call.arguments as? [String: Any]
      switch call.method {
      case "captureWebView":
        let urlArg = args?["url"] as? String
        let rawMaxWidth = (args?["maxWidth"] as? NSNumber)?.intValue ?? 960
        let maxWidth = min(max(rawMaxWidth, 120), 1080)
        let rawQuality = (args?["quality"] as? NSNumber)?.intValue ?? 86
        let quality = min(max(rawQuality, 20), 95)
        let topCropDp = max((args?["topCropDp"] as? NSNumber)?.doubleValue ?? 0.0, 0.0)
        DispatchQueue.main.async {
          guard let webView = self.findTargetWebView(targetUrl: urlArg),
                webView.bounds.width > 0,
                webView.bounds.height > 0 else {
            result(nil)
            return
          }
          let config = WKSnapshotConfiguration()
          config.afterScreenUpdates = false
          let rawTopCrop = CGFloat(topCropDp)
          let effectiveTopCrop = min(
            max(rawTopCrop - max(webView.scrollView.contentOffset.y, 0), 0),
            webView.bounds.height * 0.35
          )
          if effectiveTopCrop > 0 && webView.bounds.height > 1 {
            config.rect = CGRect(
              x: 0,
              y: effectiveTopCrop,
              width: webView.bounds.width,
              height: max(1, webView.bounds.height - effectiveTopCrop)
            )
          }
          let targetWidth = min(CGFloat(maxWidth), webView.bounds.width)
          if targetWidth > 0 {
            config.snapshotWidth = NSNumber(value: Double(targetWidth))
          }
          webView.takeSnapshot(with: config) { image, _ in
            guard let image = image else {
              result(nil)
              return
            }
            DispatchQueue.global(qos: .userInitiated).async {
              let jpegData = image.jpegData(compressionQuality: CGFloat(quality) / 100.0)
              DispatchQueue.main.async {
                if let data = jpegData, !data.isEmpty {
                  result(FlutterStandardTypedData(bytes: data))
                } else {
                  result(nil)
                }
              }
            }
          }
        }

      case "setWebViewInteractionLocked":
        let urlArg = args?["url"] as? String
        let locked = (args?["locked"] as? Bool) ?? false
        DispatchQueue.main.async {
          if let webView = self.findTargetWebView(targetUrl: urlArg) {
            let scrollView = webView.scrollView
            if locked {
              scrollView.setContentOffset(scrollView.contentOffset, animated: false)
              scrollView.isScrollEnabled = false
            } else {
              scrollView.isScrollEnabled = true
              scrollView.setContentOffset(scrollView.contentOffset, animated: false)
            }
          }
          result(true)
        }

      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func setupBrowserStorageChannel(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "app.theaver.messenger/browser_storage",
      binaryMessenger: messenger
    )
    channel.setMethodCallHandler { [weak self] (call, result) in
      let dataStore = WKWebsiteDataStore.default()
      let cookieStore = dataStore.httpCookieStore

      switch call.method {
      case "flushCookies":
        result(true)

      case "configureWebViewPolicies":
        let args = call.arguments as? [String: Any]
        let urlArg = args?["url"] as? String
        let blockAllCookies = (args?["blockAllCookies"] as? Bool) ?? false
        let acceptThirdPartyCookies = (args?["acceptThirdPartyCookies"] as? Bool) ?? true
        let enablePullToRefresh = (args?["enablePullToRefresh"] as? Bool) ?? false
        DispatchQueue.main.async {
          guard let self = self else {
            result(true)
            return
          }
          let webViews = self.allMountedWebViews()
          let ptrTargets: [WKWebView]
          if let targetWv = self.findTargetWebView(targetUrl: urlArg) {
            ptrTargets = [targetWv]
          } else {
            ptrTargets = webViews
          }
          for wv in ptrTargets {
            self.applyPullToRefresh(enabled: enablePullToRefresh, to: wv)
          }
          let ruleStore: WKContentRuleListStore? = WKContentRuleListStore.default()
          let blockAllId = "theaver_block_cookies"
          let blockThirdPartyId = "theaver_block_third_party_cookies"
          let group = DispatchGroup()

          if blockAllCookies {
            let ruleJson = "[{\"trigger\":{\"url-filter\":\".*\"},\"action\":{\"type\":\"block-cookies\"}}]"
            if let store = ruleStore {
              group.enter()
              store.compileContentRuleList(
                forIdentifier: blockAllId,
                encodedContentRuleList: ruleJson
              ) { ruleList, _ in
                DispatchQueue.main.async {
                  if let prev = self.blockAllCookiesRuleList {
                    for wv in webViews {
                      wv.configuration.userContentController.remove(prev)
                    }
                  }
                  self.blockAllCookiesRuleList = ruleList
                  if let ruleList = ruleList {
                    for wv in webViews {
                      wv.configuration.userContentController.add(ruleList)
                    }
                  }
                  group.leave()
                }
              }
            }
          } else {
            if let prev = self.blockAllCookiesRuleList {
              for wv in webViews {
                wv.configuration.userContentController.remove(prev)
              }
              self.blockAllCookiesRuleList = nil
            }
            if let store = ruleStore {
              group.enter()
              store.lookUpContentRuleList(forIdentifier: blockAllId) { existing, _ in
                DispatchQueue.main.async {
                  if let existing = existing {
                    for wv in webViews {
                      wv.configuration.userContentController.remove(existing)
                    }
                  }
                  store.removeContentRuleList(forIdentifier: blockAllId) { _ in
                    group.leave()
                  }
                }
              }
            }
          }

          if !blockAllCookies && !acceptThirdPartyCookies {
            let thirdPartyJson = "[{\"trigger\":{\"url-filter\":\".*\",\"load-type\":[\"third-party\"]},\"action\":{\"type\":\"block-cookies\"}}]"
            if let store = ruleStore {
              group.enter()
              store.compileContentRuleList(
                forIdentifier: blockThirdPartyId,
                encodedContentRuleList: thirdPartyJson
              ) { ruleList, _ in
                DispatchQueue.main.async {
                  if let prev = self.blockThirdPartyCookiesRuleList {
                    for wv in webViews {
                      wv.configuration.userContentController.remove(prev)
                    }
                  }
                  self.blockThirdPartyCookiesRuleList = ruleList
                  if let ruleList = ruleList {
                    for wv in webViews {
                      wv.configuration.userContentController.add(ruleList)
                    }
                  }
                  group.leave()
                }
              }
            }
          } else {
            if let prev = self.blockThirdPartyCookiesRuleList {
              for wv in webViews {
                wv.configuration.userContentController.remove(prev)
              }
              self.blockThirdPartyCookiesRuleList = nil
            }
            if let store = ruleStore {
              group.enter()
              store.lookUpContentRuleList(forIdentifier: blockThirdPartyId) { existing, _ in
                DispatchQueue.main.async {
                  if let existing = existing {
                    for wv in webViews {
                      wv.configuration.userContentController.remove(existing)
                    }
                  }
                  store.removeContentRuleList(forIdentifier: blockThirdPartyId) { _ in
                    group.leave()
                  }
                }
              }
            }
          }

          group.notify(queue: .main) {
            result(true)
          }
        }

      case "exportAllCookies":
        cookieStore.getAllCookies { cookies in
          let mapped: [[String: Any]] = cookies.map { cookie in
            let expiresMs = cookie.expiresDate != nil
              ? Int64((cookie.expiresDate!.timeIntervalSince1970 * 1000.0).rounded())
              : 0
            let sameSiteVal: Int
            if #available(iOS 13.0, *), let policy = cookie.sameSitePolicy {
              if policy == HTTPCookieStringPolicy.sameSiteLax {
                sameSiteVal = 1
              } else if policy == HTTPCookieStringPolicy.sameSiteStrict {
                sameSiteVal = 2
              } else {
                sameSiteVal = -1
              }
            } else {
              sameSiteVal = -1
            }
            return [
              "hostKey": cookie.domain,
              "name": cookie.name,
              "value": cookie.value,
              "path": cookie.path.isEmpty ? "/" : cookie.path,
              "expiresEpochMs": expiresMs,
              "isSecure": cookie.isSecure,
              "isHttpOnly": cookie.isHTTPOnly,
              "sameSite": sameSiteVal,
            ]
          }
          result(mapped)
        }

      case "importCookies":
        let args = call.arguments as? [String: Any]
        let rawList = args?["cookies"] as? [[String: Any]] ?? []
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000.0)
        let group = DispatchGroup()
        for item in rawList {
          guard let domain = item["hostKey"] as? String,
                !domain.isEmpty,
                let name = item["name"] as? String,
                !name.isEmpty,
                let value = item["value"] as? String else {
            continue
          }
          let expiresMs = (item["expiresEpochMs"] as? NSNumber)?.int64Value ?? 0
          if expiresMs > 0 && expiresMs < nowMs {
            continue
          }
          let path = (item["path"] as? String)?.isEmpty == false ? (item["path"] as! String) : "/"
          let isSecure = (item["isSecure"] as? Bool) ?? false
          let isHttpOnly = (item["isHttpOnly"] as? Bool) ?? false
          var props: [HTTPCookiePropertyKey: Any] = [
            .domain: domain,
            .name: name,
            .value: value,
            .path: path,
          ]
          if isSecure {
            props[.secure] = "TRUE"
          }
          if isHttpOnly {
            props[HTTPCookiePropertyKey("HttpOnly")] = "TRUE"
          }
          if expiresMs > 0 {
            props[.expires] = Date(timeIntervalSince1970: Double(expiresMs) / 1000.0)
          }
          if #available(iOS 13.0, *), let sameSite = (item["sameSite"] as? NSNumber)?.intValue {
            if sameSite == 1 {
              props[.sameSitePolicy] = HTTPCookieStringPolicy.sameSiteLax
            } else if sameSite == 2 {
              props[.sameSitePolicy] = HTTPCookieStringPolicy.sameSiteStrict
            }
          }
          if let cookie = HTTPCookie(properties: props) {
            group.enter()
            cookieStore.setCookie(cookie) {
              group.leave()
            }
          }
        }
        group.notify(queue: .main) {
          result(true)
        }

      case "clearSiteData":
        let args = call.arguments as? [String: Any]
        let originUrl = (args?["originUrl"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: originUrl),
              let cleanHost = url.host?.lowercased() else {
          result(false)
          return
        }
        let hostNoDot = cleanHost.hasPrefix(".") ? String(cleanHost.dropFirst()) : cleanHost
        let group = DispatchGroup()

        group.enter()
        cookieStore.getAllCookies { cookies in
          let innerGroup = DispatchGroup()
          for cookie in cookies {
            let domain = cookie.domain.lowercased()
            let domNoDot = domain.hasPrefix(".") ? String(domain.dropFirst()) : domain
            let matches = domNoDot == hostNoDot ||
              domNoDot.hasSuffix("." + hostNoDot) ||
              (domain.hasPrefix(".") && hostNoDot.hasSuffix(domain))
            if matches {
              innerGroup.enter()
              cookieStore.delete(cookie) {
                innerGroup.leave()
              }
            }
          }
          innerGroup.notify(queue: .main) {
            group.leave()
          }
        }

        group.enter()
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        dataStore.fetchDataRecords(ofTypes: types) { records in
          let matching = records.filter { rec in
            let name = rec.displayName.lowercased()
            return name == hostNoDot || hostNoDot.hasSuffix("." + name) || name.hasSuffix("." + hostNoDot)
          }
          if matching.isEmpty {
            group.leave()
          } else {
            dataStore.removeData(ofTypes: types, for: matching) {
              group.leave()
            }
          }
        }

        group.notify(queue: .main) {
          result(true)
        }

      case "clearAllWebData":
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        dataStore.removeData(ofTypes: types, modifiedSince: .distantPast) {
          let storage = URLCredentialStorage.shared
          for (space, creds) in storage.allCredentials {
            for (_, cred) in creds {
              storage.remove(cred, for: space)
            }
          }
          result(true)
        }

      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private static func currentMachineModelIdentifier() -> String {
    #if targetEnvironment(simulator)
    if let simId = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"], !simId.isEmpty {
      return simId
    }
    #endif
    var systemInfo = utsname()
    guard uname(&systemInfo) == 0 else { return "" }
    return withUnsafePointer(to: &systemInfo.machine) {
      $0.withMemoryRebound(to: CChar.self, capacity: 1) {
        String(validatingUTF8: $0) ?? ""
      }
    }
  }

  private func setupDisplayCutoutChannel(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "app.theaver.messenger/display_cutout",
      binaryMessenger: messenger
    )
    channel.setMethodCallHandler { [weak self] (call, result) in
      guard call.method == "getDisplayCutout" else {
        result(FlutterMethodNotImplemented)
        return
      }
      DispatchQueue.main.async {
        guard UIDevice.current.userInterfaceIdiom == .phone else {
          result(["hasCutout": false])
          return
        }
        let activeWindow: UIWindow? = self?.window ?? UIApplication.shared.connectedScenes
          .compactMap { $0 as? UIWindowScene }
          .flatMap { $0.windows }
          .first { $0.isKeyWindow }
        let bounds = activeWindow?.bounds ?? UIScreen.main.bounds
        let screenW = Double(bounds.width)
        let screenH = Double(bounds.height)
        guard screenW > 0, screenH > 0, screenW <= screenH else {
          result(["hasCutout": false])
          return
        }
        let safeTop = Double(activeWindow?.safeAreaInsets.top ?? 0.0)
        guard safeTop >= 38.0 else {
          result(["hasCutout": false])
          return
        }

        let model = Self.currentMachineModelIdentifier()
        var kind = ""
        var baseWidth = 0.0
        var baseHeight = 0.0
        var baseTop = 0.0
        var standardScreenWidth = screenW

        switch model {
        // Classic Top Notch (iPhone X -> iPhone 14 / 16e)
        case "iPhone10,3", "iPhone10,6", "iPhone11,2", "iPhone12,3":
          kind = "topNotch"; baseWidth = 223.0; baseHeight = 30.0; baseTop = 0.0; standardScreenWidth = 375.0
        case "iPhone11,4", "iPhone11,6", "iPhone12,5":
          kind = "topNotch"; baseWidth = 223.0; baseHeight = 30.0; baseTop = 0.0; standardScreenWidth = 414.0
        case "iPhone11,8", "iPhone12,1":
          kind = "topNotch"; baseWidth = 246.0; baseHeight = 33.0; baseTop = 0.0; standardScreenWidth = 414.0
        case "iPhone13,1":
          kind = "topNotch"; baseWidth = 242.0; baseHeight = 34.0; baseTop = 0.0; standardScreenWidth = 375.0
        case "iPhone13,2", "iPhone13,3":
          kind = "topNotch"; baseWidth = 222.0; baseHeight = 32.0; baseTop = 0.0; standardScreenWidth = 390.0
        case "iPhone13,4":
          kind = "topNotch"; baseWidth = 222.0; baseHeight = 32.0; baseTop = 0.0; standardScreenWidth = 428.0
        case "iPhone14,4":
          kind = "topNotch"; baseWidth = 189.0; baseHeight = 38.0; baseTop = 0.0; standardScreenWidth = 375.0
        case "iPhone14,5", "iPhone14,2", "iPhone14,7", "iPhone17,5":
          kind = "topNotch"; baseWidth = 176.0; baseHeight = 34.0; baseTop = 0.0; standardScreenWidth = 390.0
        case "iPhone14,3", "iPhone14,8":
          kind = "topNotch"; baseWidth = 176.0; baseHeight = 34.0; baseTop = 0.0; standardScreenWidth = 428.0

        // Dynamic Island (iPhone 14 Pro, 15/15 Pro, 16/16 Plus)
        case "iPhone15,2", "iPhone15,4", "iPhone16,1", "iPhone17,3":
          kind = "dynamicIsland"; baseWidth = 126.0; baseHeight = 112.0 / 3.0; baseTop = 11.0; standardScreenWidth = 393.0
        case "iPhone15,3", "iPhone15,5", "iPhone16,2", "iPhone17,4":
          kind = "dynamicIsland"; baseWidth = 126.0; baseHeight = 112.0 / 3.0; baseTop = 11.0; standardScreenWidth = 430.0

        // Dynamic Island (iPhone 16 Pro / Pro Max & newer Pro generations)
        case "iPhone17,1", "iPhone18,1", "iPhone19,1":
          kind = "dynamicIsland"; baseWidth = 126.0; baseHeight = 112.0 / 3.0; baseTop = 41.0 / 3.0; standardScreenWidth = 402.0
        case "iPhone17,2", "iPhone18,2", "iPhone19,2":
          kind = "dynamicIsland"; baseWidth = 126.0; baseHeight = 112.0 / 3.0; baseTop = 41.0 / 3.0; standardScreenWidth = 440.0

        default:
          if safeTop >= 65.0 {
            kind = "dynamicIsland"; baseWidth = 126.0; baseHeight = 112.0 / 3.0; baseTop = 59.0 / 3.0
          } else if safeTop >= 58.0 {
            kind = "dynamicIsland"; baseWidth = 126.0; baseHeight = 112.0 / 3.0; baseTop = 41.0 / 3.0
          } else if safeTop >= 50.0 || (safeTop >= 46.5 && screenW == 375.0) {
            kind = "dynamicIsland"; baseWidth = 126.0; baseHeight = 112.0 / 3.0; baseTop = 11.0
          } else if safeTop >= 43.0 {
            kind = "topNotch"; baseWidth = 176.0; baseHeight = 34.0; baseTop = 0.0
          } else {
            result(["hasCutout": false])
            return
          }
        }

        let zoomFactor = (standardScreenWidth > 0 && screenW < standardScreenWidth - 1.0)
          ? (screenW / standardScreenWidth)
          : 1.0
        let finalWidth = baseWidth * zoomFactor
        let finalHeight = baseHeight * zoomFactor
        let finalTop = baseTop * zoomFactor
        let finalLeft = (screenW - finalWidth) * 0.5
        let radius = kind == "dynamicIsland" ? finalHeight * 0.5 : 16.0 * zoomFactor

        result([
          "hasCutout": true,
          "kind": kind,
          "gravity": "center",
          "left": finalLeft,
          "top": finalTop,
          "width": finalWidth,
          "height": finalHeight,
          "cornerRadius": radius,
          "isOval": kind == "dynamicIsland",
          "referenceWidthDp": screenW
        ])
      }
    }
  }

  private func setupAppIconChannel(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "app.theaver.messenger/app_icon",
      binaryMessenger: messenger
    )
    channel.setMethodCallHandler { (call, result) in
      switch call.method {
      case "setAlternateIcon":
        let args = call.arguments as? [String: Any]
        let iconName = args?["iconName"] as? String
        DispatchQueue.main.async {
          guard UIApplication.shared.supportsAlternateIcons else {
            result(false)
            return
          }
          if UIApplication.shared.alternateIconName == iconName {
            result(true)
            return
          }
          UIApplication.shared.setAlternateIconName(iconName) { error in
            if let error = error {
              NSLog("Theaver setAlternateIconName(%@) failed: %@", iconName ?? "primary", error.localizedDescription)
              result(FlutterError(
                code: "SET_ALTERNATE_ICON_FAILED",
                message: error.localizedDescription,
                details: nil
              ))
            } else {
              result(true)
            }
          }
        }
      case "getCurrentAppIcon":
        DispatchQueue.main.async {
          result(UIApplication.shared.alternateIconName)
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func setupDeviceSystemChannels(messenger: FlutterBinaryMessenger) {
    if !networkMonitorStarted {
      networkMonitorStarted = true
      if #available(iOS 12.0, *) {
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
          let nextType: String
          if path.status != .satisfied {
            nextType = "none"
          } else if path.usesInterfaceType(.wifi) || path.usesInterfaceType(.wiredEthernet) {
            nextType = "wifi"
          } else if path.usesInterfaceType(.cellular) {
            nextType = "cellular"
          } else {
            nextType = "wifi"
          }
          self?.cachedNetworkType = nextType
        }
        monitor.start(queue: DispatchQueue.global(qos: .utility))
        networkPathMonitor = monitor
      }
    }

    let networkChannel = FlutterMethodChannel(
      name: "app.theaver.messenger/network",
      binaryMessenger: messenger
    )
    networkChannel.setMethodCallHandler { [weak self] (call, result) in
      switch call.method {
      case "getNetworkType":
        result(self?.cachedNetworkType ?? "wifi")
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    let storageChannel = FlutterMethodChannel(
      name: "app.theaver.messenger/storage",
      binaryMessenger: messenger
    )
    storageChannel.setMethodCallHandler { (call, result) in
      switch call.method {
      case "getDiskSpace":
        do {
          let homeUrl = URL(fileURLWithPath: NSHomeDirectory())
          let values = try homeUrl.resourceValues(forKeys: [
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeAvailableCapacityKey
          ])
          let totalBytes = Int64(values.volumeTotalCapacity ?? 0)
          let availableBytes = values.volumeAvailableCapacityForImportantUsage
            ?? Int64(values.volumeAvailableCapacity ?? 0)
          let freeBytes = Int64(values.volumeAvailableCapacity ?? 0)
          result([
            "totalBytes": totalBytes,
            "availableBytes": availableBytes,
            "freeBytes": freeBytes
          ])
        } catch {
          result(FlutterError(
            code: "DISK_SPACE_ERROR",
            message: error.localizedDescription,
            details: nil
          ))
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  // MARK: - Screen Security & Screenshot Detection

  private func setupScreenSecurityChannel(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "app.theaver.messenger/screen_security",
      binaryMessenger: messenger
    )
    self.screenSecurityChannel = channel
    channel.setMethodCallHandler { [weak self] (call, result) in
      switch call.method {
      case "setSecureFlag":
        let args = call.arguments as? [String: Any]
        let enabled = args?["enabled"] as? Bool ?? false
        DispatchQueue.main.async {
          self?.applyScreenProtection(enabled: enabled)
          result(true)
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    if !screenSecurityObserversRegistered {
      screenSecurityObserversRegistered = true
      NotificationCenter.default.addObserver(
        self,
        selector: #selector(handleUserDidTakeScreenshot),
        name: UIApplication.userDidTakeScreenshotNotification,
        object: nil
      )
      NotificationCenter.default.addObserver(
        self,
        selector: #selector(handleScreenCapturedDidChange),
        name: UIScreen.capturedDidChangeNotification,
        object: nil
      )
      NotificationCenter.default.addObserver(
        self,
        selector: #selector(handleAppWillResignActive),
        name: UIApplication.willResignActiveNotification,
        object: nil
      )
      NotificationCenter.default.addObserver(
        self,
        selector: #selector(handleAppDidBecomeActive),
        name: UIApplication.didBecomeActiveNotification,
        object: nil
      )
    }
  }

  private func activeFlutterWindow() -> UIWindow? {
    if let w = self.window { return w }
    if #available(iOS 13.0, *) {
      let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
      let windows = scenes.flatMap { $0.windows }
      if let flutterWin = windows.first(where: { $0.rootViewController is FlutterViewController }) {
        return flutterWin
      }
      if let keyWin = windows.first(where: { $0.isKeyWindow }) {
        return keyWin
      }
      return windows.first
    }
    return UIApplication.shared.keyWindow
  }

  private func applyScreenProtection(enabled: Bool) {
    isScreenProtectionEnabled = enabled
    if enabled {
      guard let targetWindow = activeFlutterWindow() else {
        return
      }
      attachSecureLayerIfNeeded(to: targetWindow)
    } else {
      detachSecureLayer()
    }
    updatePrivacyCurtain(forceVisible: false)
  }

  private func attachSecureLayerIfNeeded(to targetWindow: UIWindow) {
    if secureLayerAttached {
      if securedWindow === targetWindow {
        return
      }
      detachSecureLayer()
    }

    guard let origSuperlayer = targetWindow.layer.superlayer else {
      return
    }

    let field = UITextField(frame: targetWindow.bounds)
    field.borderStyle = .none
    field.isSecureTextEntry = true
    field.isUserInteractionEnabled = false
    field.backgroundColor = .clear
    field.contentVerticalAlignment = .top
    field.autoresizingMask = [.flexibleWidth, .flexibleHeight]
    field.clipsToBounds = false
    field.layer.masksToBounds = false

    targetWindow.addSubview(field)
    field.layoutIfNeeded()

    let canvasView = field.subviews.first(where: {
      let name = String(describing: type(of: $0))
      return name.contains("Canvas") || name.contains("TextLayout")
    })
    let canvasSublayer: CALayer?
    if let canvasView = canvasView {
      canvasSublayer = canvasView.layer
    } else if #available(iOS 17.0, *) {
      canvasSublayer = field.layer.sublayers?.last
    } else {
      canvasSublayer = field.layer.sublayers?.first
    }

    guard let secureCanvasLayer = canvasSublayer,
          secureCanvasLayer !== targetWindow.layer,
          secureCanvasLayer !== field.layer,
          origSuperlayer !== secureCanvasLayer else {
      field.removeFromSuperview()
      return
    }

    canvasView?.clipsToBounds = false
    secureCanvasLayer.masksToBounds = false
    secureCanvasLayer.frame = targetWindow.bounds

    originalWindowLayerIndex = origSuperlayer.sublayers?.firstIndex(of: targetWindow.layer)
    originalWindowSuperlayer = origSuperlayer
    securedWindow = targetWindow
    secureProtectionField = field

    if let idx = originalWindowLayerIndex {
      let clamped = min(max(idx, 0), origSuperlayer.sublayers?.count ?? 0)
      origSuperlayer.insertSublayer(field.layer, at: UInt32(clamped))
    } else {
      origSuperlayer.addSublayer(field.layer)
    }
    secureCanvasLayer.addSublayer(targetWindow.layer)
    secureLayerAttached = true
  }

  private func detachSecureLayer() {
    let targetWin = securedWindow ?? activeFlutterWindow()
    let origSuperlayer = originalWindowSuperlayer
    let field = secureProtectionField

    // Restore targetWindow.layer back to its original superlayer BEFORE tearing
    // down the UITextField (never toggle isSecureTextEntry while reparented).
    if secureLayerAttached,
       let targetWin = targetWin,
       let origSuperlayer = origSuperlayer {
      targetWin.layer.removeFromSuperlayer()
      if let idx = originalWindowLayerIndex {
        let clamped = min(max(idx, 0), origSuperlayer.sublayers?.count ?? 0)
        origSuperlayer.insertSublayer(targetWin.layer, at: UInt32(clamped))
      } else {
        origSuperlayer.addSublayer(targetWin.layer)
      }
    }

    field?.removeFromSuperview()
    if field?.layer.superlayer != nil {
      field?.layer.removeFromSuperlayer()
    }

    secureProtectionField = nil
    securedWindow = nil
    originalWindowSuperlayer = nil
    originalWindowLayerIndex = nil
    secureLayerAttached = false
  }

  private func updatePrivacyCurtain(forceVisible: Bool) {
    guard let targetWindow = activeFlutterWindow() else { return }
    let shouldShow = isScreenProtectionEnabled && (forceVisible || UIScreen.main.isCaptured)
    if shouldShow {
      let curtain: UIView
      if let existing = privacyCurtainView {
        curtain = existing
      } else {
        let overlay = UIView(frame: targetWindow.bounds)
        overlay.backgroundColor = .black
        overlay.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        overlay.isUserInteractionEnabled = false
        if #available(iOS 13.0, *) {
          let config = UIImage.SymbolConfiguration(pointSize: 48, weight: .regular)
          let shieldView = UIImageView(
            image: UIImage(systemName: "lock.shield.fill", withConfiguration: config)
          )
          shieldView.tintColor = UIColor.white.withAlphaComponent(0.75)
          shieldView.translatesAutoresizingMaskIntoConstraints = false
          overlay.addSubview(shieldView)
          NSLayoutConstraint.activate([
            shieldView.centerXAnchor.constraint(equalTo: overlay.centerXAnchor),
            shieldView.centerYAnchor.constraint(equalTo: overlay.centerYAnchor)
          ])
        }
        privacyCurtainView = overlay
        curtain = overlay
      }
      curtain.frame = targetWindow.bounds
      if curtain.superview !== targetWindow {
        targetWindow.addSubview(curtain)
      }
      targetWindow.bringSubviewToFront(curtain)
      curtain.isHidden = false
      curtain.layoutIfNeeded()
    } else {
      privacyCurtainView?.isHidden = true
      privacyCurtainView?.removeFromSuperview()
    }
  }

  @objc private func handleUserDidTakeScreenshot() {
    DispatchQueue.main.async { [weak self] in
      self?.screenSecurityChannel?.invokeMethod("onScreenshotTaken", arguments: nil)
    }
  }

  @objc private func handleScreenCapturedDidChange() {
    let apply: () -> Void = { [weak self] in
      self?.updatePrivacyCurtain(forceVisible: false)
    }
    if Thread.isMainThread {
      apply()
    } else {
      DispatchQueue.main.async(execute: apply)
    }
  }

  @objc private func handleAppWillResignActive() {
    let apply: () -> Void = { [weak self] in
      guard let self = self, self.isScreenProtectionEnabled else { return }
      self.updatePrivacyCurtain(forceVisible: true)
    }
    if Thread.isMainThread {
      apply()
    } else {
      DispatchQueue.main.async(execute: apply)
    }
  }

  @objc private func handleAppDidBecomeActive() {
    let apply = { [weak self] in
      guard let self = self else { return }
      if self.isScreenProtectionEnabled && !self.secureLayerAttached {
        self.applyScreenProtection(enabled: true)
      } else {
        self.updatePrivacyCurtain(forceVisible: false)
      }
    }
    if Thread.isMainThread {
      apply()
    } else {
      DispatchQueue.main.async(execute: apply)
    }
  }
}
