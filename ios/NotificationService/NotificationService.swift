import ImageIO
import Intents
import UIKit
import UserNotifications

/// Notification Service Extension for chat pushes.
///
/// Turns `new_message` pushes into Communication Notifications (iOS 15+): the
/// notification shows the sender / chat avatar, is grouped per chat
/// (`thread-id = chat_<id>`) and keeps the `message` category with the
/// "Ответить" / "Прочитано" actions (handled natively in `AppDelegate`).
///
/// Base URLs and the auth token are written by the Flutter app (MethodChannel
/// `app.theaver.messenger/native_notifications`) into the shared App Group
/// `UserDefaults`, so the extension can resolve relative avatar URLs.
class NotificationService: UNNotificationServiceExtension {

  // MARK: - Shared configuration (keep in sync with AppDelegate.swift)

  private enum Shared {
    static let appGroupId = "group.app.theaver.messenger"
    static let baseUrlKey = "notif_base_url"
    static let storageUrlKey = "notif_storage_url"
    static let authTokenKey = "notif_auth_token"
    static let accountTokensKey = "notif_account_tokens"
    static let userIdKey = "notif_user_id"
    static let deviceIdKey = "notif_device_id"
    static let messageCategory = "message"
    static let channelMessageCategory = "channel_message"
  }

  private static let avatarTimeout: TimeInterval = 5
  private static let avatarMaxPixelSize = 256
  private static let maxDownloadBytes: Int64 = 5 * 1024 * 1024

  private var contentHandler: ((UNNotificationContent) -> Void)?
  private var bestAttemptContent: UNMutableNotificationContent?
  private var delivered = false
  private let deliverLock = NSLock()
  private let sessionLock = NSLock()
  private var session: URLSession?

  // MARK: - UNNotificationServiceExtension

  override func didReceive(
    _ request: UNNotificationRequest,
    withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void
  ) {
    self.contentHandler = contentHandler

    guard let content = request.content.mutableCopy() as? UNMutableNotificationContent else {
      deliver(request.content)
      return
    }
    bestAttemptContent = content

    let userInfo = request.content.userInfo
    let pushType = NotificationService.string(userInfo, "type") ?? ""
    let isTest = NotificationService.string(userInfo, "is_test")?.lowercased() == "true"

    // Redact notification if the user has logged out locally or the target account is unknown.
    let storedToken = sharedDefaults?.string(forKey: Shared.authTokenKey) ?? ""
    let storedUserId = sharedDefaults?.string(forKey: Shared.userIdKey) ?? ""
    let accountTokens = (sharedDefaults?.dictionary(forKey: Shared.accountTokensKey) as? [String: String]) ?? [:]
    let targetUserId = NotificationService.string(userInfo, "target_user_id")
    let effectiveToken: String
    if let tuid = targetUserId, let scoped = accountTokens[tuid], !scoped.isEmpty {
      effectiveToken = scoped
    } else {
      effectiveToken = storedToken
    }
    let isKnownAccount: Bool
    if let tuid = targetUserId {
      isKnownAccount = (tuid == storedUserId && !storedToken.isEmpty) || !(accountTokens[tuid]?.isEmpty ?? true)
    } else {
      isKnownAccount = !storedToken.isEmpty && !storedUserId.isEmpty
    }
    if !isTest && (effectiveToken.isEmpty || !isKnownAccount) {
      content.title = "Theaver"
      content.body = ""
      content.subtitle = ""
      content.sound = nil
      content.attachments = []
      content.categoryIdentifier = ""
      deliver(content)
      return
    }

    let senderId = NotificationService.string(userInfo, "sender_id")
    let selfCheckUserId = targetUserId ?? storedUserId
    if !isTest, let sid = senderId, !selfCheckUserId.isEmpty, sid == selfCheckUserId, pushType != "scheduled_reminder" {
      content.title = "Theaver"
      content.body = ""
      content.sound = nil
      deliver(content)
      return
    }

    let supportedMessageTypes: Set<String> = [
      "new_message",
      "reaction",
      "channel_live_started",
      "scheduled_reminder",
      "join_request",
      "security_alert",
      "chat_invite",
      "contact_added",
    ]
    let resolvedChatId: String? = NotificationService.string(userInfo, "chat_id")
      ?? (pushType == "contact_added"
        ? NotificationService.string(userInfo, "sender_id").map { "contact_\($0)" }
        : nil)
    guard supportedMessageTypes.contains(pushType),
          let chatId = resolvedChatId, !chatId.isEmpty else {
      deliver(content)
      return
    }

    let chatType = (NotificationService.string(userInfo, "chat_type") ?? "private").lowercased()
    let isChannel = chatType == "channel" || NotificationService.string(userInfo, "is_channel")?.lowercased() == "true"
    let isReadOnlyType = isChannel ||
      chatType == "system" ||
      pushType == "reaction" ||
      pushType == "security_alert" ||
      pushType == "join_request" ||
      pushType == "scheduled_reminder" ||
      pushType == "chat_invite" ||
      pushType == "contact_added"

    // Grouping per chat / topic / thread / event / account + reply/read actions + OS badge.
    let topicId = NotificationService.string(userInfo, "topic_id")
    let threadRootId = NotificationService.string(userInfo, "thread_root_message_id")
    let baseScopedThreadId: String
    if pushType == "reaction" {
      baseScopedThreadId = "chat_\(chatId)_react"
    } else if let t = topicId, !t.isEmpty, t != "0" {
      baseScopedThreadId = "chat_\(chatId)_t_\(t)"
    } else if let th = threadRootId, !th.isEmpty, th != "0" {
      baseScopedThreadId = "chat_\(chatId)_th_\(th)"
    } else {
      baseScopedThreadId = "chat_\(chatId)"
    }
    let scopedThreadId: String
    if let tuid = targetUserId, !storedUserId.isEmpty, tuid != storedUserId {
      scopedThreadId = "\(baseScopedThreadId)_u_\(tuid)"
    } else {
      scopedThreadId = baseScopedThreadId
    }
    if content.threadIdentifier.isEmpty || content.threadIdentifier == "chat_\(chatId)" {
      content.threadIdentifier = scopedThreadId
    }
    content.categoryIdentifier = isReadOnlyType ? Shared.channelMessageCategory : Shared.messageCategory
    if let badgeStr = NotificationService.string(userInfo, "badge_count"),
       let badge = Int(badgeStr),
       badge >= 0 {
      content.badge = NSNumber(value: badge)
    }

    guard #available(iOS 15.0, *) else {
      deliver(content)
      return
    }

    let isGroup = !isChannel && (chatType == "group" || chatType == "supergroup" || NotificationService.string(userInfo, "is_group")?.lowercased() == "true")
    let previewHidden = NotificationService.string(userInfo, "preview_hidden")?.lowercased() == "true"
    let chatName = NotificationService.string(userInfo, "chat_name")
    let senderName = NotificationService.string(userInfo, "sender_name")

    // Group bodies are formatted by the backend as "Sender: text" (for devices without
    // the extension). The Communication Notification already shows the sender name,
    // so strip the prefix to avoid showing it twice.
    if isGroup, let name = senderName {
      let prefix = name + ": "
      if content.body.hasPrefix(prefix) {
        let stripped = String(content.body.dropFirst(prefix.count))
        if !stripped.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
          content.body = stripped
        }
      }
    }

    let text = NotificationService.string(userInfo, "message_text") ?? (content.body.isEmpty ? nil : content.body)

    // Who is shown as the "person" of the notification.
    let personName: String
    let personKey: String
    let personAvatarRaw: String?
    let groupAvatarRaw: String?
    if previewHidden {
      personName = chatName ?? senderName ?? (content.title.isEmpty ? "Theaver" : content.title)
      personKey = "chat_\(chatId)"
      personAvatarRaw = nil
      groupAvatarRaw = nil
    } else if isGroup {
      personName = senderName ?? (content.title.isEmpty ? (chatName ?? "Theaver") : content.title)
      personKey = senderId ?? personName
      personAvatarRaw = NotificationService.string(userInfo, "sender_avatar_url")
      groupAvatarRaw = NotificationService.string(userInfo, "avatar_url")
    } else if isChannel {
      // Channel posts are shown as coming from the channel itself.
      personName = chatName ?? senderName ?? (content.title.isEmpty ? "Theaver" : content.title)
      personKey = "chat_\(chatId)"
      personAvatarRaw = NotificationService.string(userInfo, "avatar_url")
      groupAvatarRaw = nil
    } else {
      personName = senderName ?? chatName ?? (content.title.isEmpty ? "Theaver" : content.title)
      personKey = senderId ?? "chat_\(chatId)"
      personAvatarRaw = NotificationService.string(userInfo, "avatar_url") ?? NotificationService.string(userInfo, "sender_avatar_url")
      groupAvatarRaw = nil
    }

    let group = DispatchGroup()
    var personImageData: Data?
    var groupImageData: Data?
    var mediaImageData: Data?

    if let raw = personAvatarRaw, let url = resolveUrl(raw) {
      let acrop = NotificationService.parseAvatarCrop(raw)
      group.enter()
      downloadImage(url, cropRect: acrop, authToken: effectiveToken) { data in
        personImageData = data
        group.leave()
      }
    }
    if isGroup, let raw = groupAvatarRaw, let url = resolveUrl(raw) {
      let acrop = NotificationService.parseAvatarCrop(raw)
      group.enter()
      downloadImage(url, cropRect: acrop, authToken: effectiveToken) { data in
        groupImageData = data
        group.leave()
      }
    }
    let mediaUrlStr = previewHidden ? nil : NotificationService.string(userInfo, "media_url")
    if let url = resolveUrl(mediaUrlStr) {
      group.enter()
      downloadImage(url, maxPixelSize: 720, asJPEG: true, authToken: effectiveToken) { data in
        mediaImageData = data
        group.leave()
      }
    }

    group.notify(queue: .global(qos: .userInitiated)) { [self] in
      if let mData = mediaImageData {
        let tmpUrl = FileManager.default.temporaryDirectory
          .appendingPathComponent(UUID().uuidString + ".jpg")
        if (try? mData.write(to: tmpUrl)) != nil {
          if let attachment = try? UNNotificationAttachment(identifier: "media", url: tmpUrl, options: nil) {
            content.attachments = [attachment]
          } else {
            try? FileManager.default.removeItem(at: tmpUrl)
          }
        }
      }
      let avatarData = personImageData ?? NotificationService.initialsImageData(name: personName, key: personKey)
      self.applyCommunicationIntent(
        to: content,
        chatId: chatId,
        isGroup: isGroup,
        chatName: chatName,
        personName: personName,
        personKey: personKey,
        personImageData: avatarData,
        groupImageData: groupImageData,
        text: text
      )
    }
  }

  override func serviceExtensionTimeWillExpire() {
    invalidateSession()
    if let content = bestAttemptContent {
      deliver(content)
    } else {
      deliver(UNNotificationContent())
    }
  }

  // MARK: - Communication Notification

  @available(iOS 15.0, *)
  private func applyCommunicationIntent(
    to content: UNMutableNotificationContent,
    chatId: String,
    isGroup: Bool,
    chatName: String?,
    personName: String,
    personKey: String,
    personImageData: Data?,
    groupImageData: Data?,
    text: String?
  ) {
    let senderImage = personImageData.map { INImage(imageData: $0) }
    let sender = INPerson(
      personHandle: INPersonHandle(value: personKey, type: .unknown),
      nameComponents: nil,
      displayName: personName,
      image: senderImage,
      contactIdentifier: nil,
      customIdentifier: personKey,
      isMe: false,
      suggestionType: .none
    )

    var recipients: [INPerson]?
    var speakableGroupName: INSpeakableString?
    if isGroup {
      let userId = UserDefaults(suiteName: Shared.appGroupId)?.string(forKey: Shared.userIdKey) ?? "me"
      let me = INPerson(
        personHandle: INPersonHandle(value: userId, type: .unknown),
        nameComponents: nil,
        displayName: nil,
        image: nil,
        contactIdentifier: nil,
        customIdentifier: userId,
        isMe: true,
        suggestionType: .none
      )
      // More than one recipient + a group name => group conversation.
      recipients = [me, sender]
      speakableGroupName = INSpeakableString(spokenPhrase: chatName ?? "Theaver")
    }

    let intent = INSendMessageIntent(
      recipients: recipients,
      outgoingMessageType: .outgoingMessageText,
      content: text,
      speakableGroupName: speakableGroupName,
      conversationIdentifier: chatId,
      serviceName: nil,
      sender: sender,
      attachments: nil
    )
    if isGroup, let groupData = groupImageData {
      intent.setImage(INImage(imageData: groupData), forParameterNamed: \.speakableGroupName)
    }

    let interaction = INInteraction(intent: intent, response: nil)
    interaction.direction = .incoming
    interaction.donate { [self] _ in
      // The donation result does not matter: updating(from:) is what turns
      // the push into a Communication Notification.
      let finalContent: UNNotificationContent
      do {
        finalContent = try content.updating(from: intent)
      } catch {
        finalContent = content
      }
      self.scheduleRepeatRemindersIfNeeded(from: finalContent, chatId: chatId)
      self.deliver(finalContent)
    }
  }

  /// Schedules up to 5 background repeat local notifications for unread chats when
  /// `repeat_notifications` (minutes) is enabled on the user's account.
  private func scheduleRepeatRemindersIfNeeded(from content: UNNotificationContent, chatId: String) {
    let userInfo = content.userInfo
    let pushType = NotificationService.string(userInfo, "type") ?? ""
    let isTest = NotificationService.string(userInfo, "is_test")?.lowercased() == "true"
    let isSilent = NotificationService.string(userInfo, "silent")?.lowercased() == "true"
    let isReaction = pushType == "reaction" || NotificationService.string(userInfo, "is_reaction")?.lowercased() == "true"
    let isConversationOrReminder = pushType == "new_message" || pushType == "scheduled_reminder"
    if isTest || isSilent || isReaction || !isConversationOrReminder || chatId.isEmpty { return }
    guard let rawMins = NotificationService.string(userInfo, "repeat_notifications"),
          let intervalMins = Int(rawMins),
          intervalMins > 0 else {
      return
    }
    let topicId = NotificationService.string(userInfo, "topic_id")
    let threadRootId = NotificationService.string(userInfo, "thread_root_message_id")
    let repeatScope: String
    if let t = topicId, !t.isEmpty, t != "0" {
      repeatScope = "\(chatId)_t_\(t)"
    } else if let th = threadRootId, !th.isEmpty, th != "0" {
      repeatScope = "\(chatId)_th_\(th)"
    } else {
      repeatScope = chatId
    }
    let center = UNUserNotificationCenter.current()
    let maxAttempts = 5
    let idsToReplace = (1...maxAttempts).map { "theaver_repeat_\(repeatScope)_\($0)" }
    center.removePendingNotificationRequests(withIdentifiers: idsToReplace)

    for attempt in 1...maxAttempts {
      guard let repeatContent = content.mutableCopy() as? UNMutableNotificationContent else { break }
      if repeatContent.threadIdentifier.isEmpty {
        repeatContent.threadIdentifier = "chat_\(chatId)"
      }
      repeatContent.badge = nil
      var info = repeatContent.userInfo
      info["is_repeat"] = "true"
      repeatContent.userInfo = info
      let trigger = UNTimeIntervalNotificationTrigger(
        timeInterval: TimeInterval(intervalMins * 60 * attempt),
        repeats: false
      )
      let req = UNNotificationRequest(
        identifier: "theaver_repeat_\(repeatScope)_\(attempt)",
        content: repeatContent,
        trigger: trigger
      )
      center.add(req, withCompletionHandler: nil)
    }
  }

  // MARK: - Delivery

  /// Calls the content handler exactly once and releases URLSession resources.
  private func deliver(_ content: UNNotificationContent) {
    deliverLock.lock()
    if delivered {
      deliverLock.unlock()
      return
    }
    delivered = true
    let handler = contentHandler
    contentHandler = nil
    deliverLock.unlock()
    invalidateSession()
    handler?(content)
  }

  // MARK: - Avatars

  private func makeSession() -> URLSession {
    sessionLock.lock()
    defer { sessionLock.unlock() }
    if let existing = session {
      return existing
    }
    let config = URLSessionConfiguration.ephemeral
    config.timeoutIntervalForRequest = NotificationService.avatarTimeout
    config.timeoutIntervalForResource = NotificationService.avatarTimeout + 1
    config.requestCachePolicy = .reloadIgnoringLocalCacheData
    let created = URLSession(configuration: config)
    session = created
    return created
  }

  private func invalidateSession() {
    sessionLock.lock()
    let current = session
    session = nil
    sessionLock.unlock()
    current?.invalidateAndCancel()
  }

  private func downloadImage(
    _ url: URL,
    maxPixelSize: Int = NotificationService.avatarMaxPixelSize,
    asJPEG: Bool = false,
    cropRect: CGRect? = nil,
    authToken: String? = nil,
    completion: @escaping (Data?) -> Void
  ) {
    var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: NotificationService.avatarTimeout)
    let isPresigned = url.absoluteString.range(of: "X-Amz-Signature", options: .caseInsensitive) != nil
    let resolvedToken = (authToken?.isEmpty == false) ? authToken : sharedDefaults?.string(forKey: Shared.authTokenKey)
    if !isPresigned,
       let token = resolvedToken, !token.isEmpty,
       isOwnHost(url) {
      request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
      if let deviceId = sharedDefaults?.string(forKey: Shared.deviceIdKey), !deviceId.isEmpty {
        request.setValue(deviceId, forHTTPHeaderField: "X-Device-ID")
      }
    }
    let task = makeSession().downloadTask(with: request) { fileUrl, response, error in
      guard error == nil,
            let fileUrl = fileUrl,
            let http = response as? HTTPURLResponse,
            (200..<300).contains(http.statusCode) else {
        completion(nil)
        return
      }
      if http.expectedContentLength > NotificationService.maxDownloadBytes {
        completion(nil)
        return
      }
      let attrs = try? FileManager.default.attributesOfItem(atPath: fileUrl.path)
      let fileSize = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
      guard fileSize > 0, fileSize <= NotificationService.maxDownloadBytes else {
        completion(nil)
        return
      }
      completion(NotificationService.thumbnailData(fromFileUrl: fileUrl, maxPixelSize: maxPixelSize, asJPEG: asJPEG, cropRect: cropRect))
    }
    task.resume()
  }

  /// Parses `#acrop=nx,ny,nw,nh` normalized crop fragment.
  private static func parseAvatarCrop(_ raw: String) -> CGRect? {
    guard let hashIdx = raw.firstIndex(of: "#") else { return nil }
    let frag = String(raw[raw.index(after: hashIdx)...])
    guard let part = frag.split(separator: "&").first(where: { $0.hasPrefix("acrop=") }) else { return nil }
    let nums = part.dropFirst("acrop=".count).split(separator: ",").compactMap { Double($0) }
    guard nums.count == 4 else { return nil }
    let x = max(0.0, min(1.0, nums[0]))
    let y = max(0.0, min(1.0, nums[1]))
    let w = max(0.01, min(1.0 - x, nums[2]))
    let h = max(0.01, min(1.0 - y, nums[3]))
    return CGRect(x: x, y: y, width: w, height: h)
  }

  /// Decodes (and downsamples) the image directly from disk to stay well within NSE's 24 MB memory cap.
  private static func thumbnailData(
    fromFileUrl fileUrl: URL,
    maxPixelSize: Int = avatarMaxPixelSize,
    asJPEG: Bool = false,
    cropRect: CGRect? = nil
  ) -> Data? {
    let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
    guard let source = CGImageSourceCreateWithURL(fileUrl as CFURL, sourceOptions as CFDictionary) else {
      return nil
    }
    let decodeMax = cropRect != nil ? max(maxPixelSize * 2, 512) : maxPixelSize
    let thumbOptions: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceShouldCacheImmediately: true,
      kCGImageSourceThumbnailMaxPixelSize: decodeMax,
    ]
    guard var cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary) else {
      return nil
    }
    if let norm = cropRect {
      let w = CGFloat(cgImage.width)
      let h = CGFloat(cgImage.height)
      let pixelRect = CGRect(
        x: norm.origin.x * w,
        y: norm.origin.y * h,
        width: norm.size.width * w,
        height: norm.size.height * h
      ).integral.intersection(CGRect(x: 0, y: 0, width: w, height: h))
      if pixelRect.width >= 4, pixelRect.height >= 4, let cropped = cgImage.cropping(to: pixelRect) {
        cgImage = cropped
      }
    }
    let image = UIImage(cgImage: cgImage)
    return asJPEG ? image.jpegData(compressionQuality: 0.85) : image.pngData()
  }

  /// Fallback avatar: coloured square (iOS masks it to a circle) with initials.
  private static func initialsImageData(name: String, key: String) -> Data? {
    let palette: [UIColor] = [
      UIColor(red: 0.36, green: 0.50, blue: 1.00, alpha: 1), // #5B7FFF
      UIColor(red: 0.90, green: 0.36, blue: 0.36, alpha: 1),
      UIColor(red: 0.30, green: 0.69, blue: 0.47, alpha: 1),
      UIColor(red: 0.96, green: 0.62, blue: 0.24, alpha: 1),
      UIColor(red: 0.62, green: 0.40, blue: 0.86, alpha: 1),
      UIColor(red: 0.20, green: 0.66, blue: 0.80, alpha: 1),
      UIColor(red: 0.89, green: 0.40, blue: 0.64, alpha: 1),
    ]
    var hash: UInt32 = 0
    for scalar in key.unicodeScalars {
      hash = hash &* 31 &+ scalar.value
    }
    let color = palette[Int(hash % UInt32(palette.count))]

    let words = name.split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\t" })
    var initials = words.prefix(2).compactMap { $0.first }.map { String($0) }.joined().uppercased()
    if initials.isEmpty {
      initials = "?"
    }

    let side: CGFloat = 192
    let size = CGSize(width: side, height: side)
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    format.opaque = true
    let renderer = UIGraphicsImageRenderer(size: size, format: format)
    let image = renderer.image { _ in
      color.setFill()
      UIRectFill(CGRect(origin: .zero, size: size))
      let attributes: [NSAttributedString.Key: Any] = [
        .font: UIFont.systemFont(ofSize: side * 0.4, weight: .semibold),
        .foregroundColor: UIColor.white,
      ]
      let string = initials as NSString
      let textSize = string.size(withAttributes: attributes)
      let origin = CGPoint(x: (side - textSize.width) / 2, y: (side - textSize.height) / 2)
      string.draw(at: origin, withAttributes: attributes)
    }
    return image.pngData()
  }

  // MARK: - URL helpers

  private var sharedDefaults: UserDefaults? {
    return UserDefaults(suiteName: Shared.appGroupId)
  }

  /// Base URL without a trailing "/" or "/api" suffix.
  private static func normalizedBase(_ raw: String?) -> String? {
    guard var base = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !base.isEmpty else {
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

  /// Resolves absolute / relative avatar URLs, stripping any `#acrop=...` fragment
  /// and rewriting `/avatars/...` (non-presigned) through the API avatar proxy.
  private func resolveUrl(_ raw: String?) -> URL? {
    guard let rawTrimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !rawTrimmed.isEmpty else {
      return nil
    }
    var value = rawTrimmed.components(separatedBy: "#").first ?? rawTrimmed
    if value.isEmpty { return nil }
    let apiBase = NotificationService.normalizedBase(sharedDefaults?.string(forKey: Shared.baseUrlKey))
    let storageBase = NotificationService.normalizedBase(sharedDefaults?.string(forKey: Shared.storageUrlKey))
    let isPresigned = value.range(of: "X-Amz-Signature", options: .caseInsensitive) != nil

    if !isPresigned, let api = apiBase {
      if value.hasPrefix("/avatars/") {
        value = "\(api)/api/files/avatar/\(value.dropFirst("/avatars/".count))"
      } else if let storage = storageBase, value.hasPrefix("\(storage)/avatars/") {
        value = "\(api)/api/files/avatar/\(value.dropFirst("\(storage)/avatars/".count))"
      } else if value.hasPrefix("https://storage.theaver.app/avatars/") {
        value = "\(api)/api/files/avatar/\(value.dropFirst("https://storage.theaver.app/avatars/".count))"
      } else if value.hasPrefix("http://storage.theaver.app/avatars/") {
        value = "\(api)/api/files/avatar/\(value.dropFirst("http://storage.theaver.app/avatars/".count))"
      }
    }

    let lower = value.lowercased()
    if lower.hasPrefix("https://") || lower.hasPrefix("http://") {
      return URL(string: value)
    }
    if value.hasPrefix("//") {
      return URL(string: "https:" + value)
    }
    let path = value.hasPrefix("/") ? value : "/" + value
    let base: String?
    if path.hasPrefix("/avatars/") {
      base = storageBase ?? apiBase
    } else {
      base = apiBase ?? storageBase
    }
    guard let resolvedBase = base else {
      return nil
    }
    if let url = URL(string: resolvedBase + path) {
      return url
    }
    if let encoded = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) {
      return URL(string: resolvedBase + encoded)
    }
    return nil
  }

  /// The auth token is only sent over HTTPS (or loopback) to our own API / storage hosts.
  private func isOwnHost(_ url: URL) -> Bool {
    guard let host = url.host?.lowercased() else {
      return false
    }
    let scheme = url.scheme?.lowercased() ?? ""
    let isLoopback = host == "localhost" || host == "127.0.0.1"
    guard scheme == "https" || isLoopback else {
      return false
    }
    let bases = [Shared.baseUrlKey, Shared.storageUrlKey].compactMap { key -> String? in
      guard let base = NotificationService.normalizedBase(sharedDefaults?.string(forKey: key)) else { return nil }
      return URL(string: base)?.host?.lowercased()
    }
    return bases.contains(host)
  }

  // MARK: - Payload helpers

  /// Non-empty string value of a top-level push key (FCM data values are strings).
  private static func string(_ info: [AnyHashable: Any], _ key: String) -> String? {
    guard let raw = info[key] else {
      return nil
    }
    var value: String?
    if let s = raw as? String {
      value = s
    } else if let n = raw as? NSNumber {
      value = n.stringValue
    }
    guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
          !trimmed.isEmpty,
          trimmed != "null",
          trimmed != "<null>" else {
      return nil
    }
    return trimmed
  }
}
