package app.theaver.messenger.notifications

import android.annotation.SuppressLint
import android.app.ActivityManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.PorterDuff
import android.graphics.PorterDuffXfermode
import android.graphics.Rect
import android.graphics.RectF
import android.media.AudioAttributes
import android.media.ExifInterface
import android.net.Uri
import android.os.Build
import android.os.Looper
import android.os.SystemClock
import android.util.Base64
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.app.Person
import androidx.core.app.RemoteInput
import androidx.core.content.FileProvider
import androidx.core.content.pm.ShortcutInfoCompat
import androidx.core.content.pm.ShortcutManagerCompat
import androidx.core.graphics.drawable.IconCompat
import app.theaver.messenger.MainActivity
import app.theaver.messenger.R
import org.json.JSONObject
import java.io.File
import java.io.FileOutputStream
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicLong
import java.util.zip.CRC32

/**
 * The single renderer of chat-message notifications on Android.
 *
 * Every message notification — from the WebSocket while the app is open, or from an
 * FCM/HMS data push while it is backgrounded/killed — goes through [show], so all of
 * them look the same:
 *  - one conversation notification per chat (tag `chat_<id>`), MessagingStyle with the
 *    recent history (grouped, not only the last message);
 *  - the chat avatar instead of the app icon (conversation shortcut on Android 11+,
 *    large icon / person icons on older versions; initials if there is no avatar);
 *  - "Ответить" (inline reply) and "Прочитано" actions handled natively by
 *    [NotificationActionReceiver], even when Flutter is not running;
 *  - a group summary when several chats have notifications.
 */
object ChatNotificationRenderer {

    private const val TAG = "ChatNotifRenderer"
    const val GROUP_KEY = "app.theaver.messenger.MESSAGES"
    private const val SUMMARY_TAG = "messages_summary"
    private const val SUMMARY_ID = 1
    private const val ACCENT = 0xFFD97E1A.toInt()

    const val ACTION_REPLY = "app.theaver.messenger.notifications.REPLY"
    const val ACTION_MARK_READ = "app.theaver.messenger.notifications.MARK_READ"
    const val EXTRA_CHAT_ID = "chat_id"
    const val KEY_REPLY_TEXT = "reply_text"
    const val EXTRA_TAP_PAYLOAD = "theaver_notification_payload"

    private val executor = Executors.newSingleThreadExecutor()
    private val chatGenerations = ConcurrentHashMap<String, AtomicLong>()
    private val globalGeneration = AtomicLong(0L)

    private fun chatGen(chatId: String): AtomicLong =
        chatGenerations.computeIfAbsent(chatId) { AtomicLong(0L) }

    fun tagFor(chatId: String) = "chat_$chatId"

    // ======================= Entry points =======================

    /**
     * Handles an FCM/HMS data push. Returns true if the message type is owned by the
     * native renderer (it must then not be rendered again by Flutter).
     */
    fun handlePush(context: Context, data: Map<String, String>): Boolean {
        return when (data["type"]) {
            "new_message",
            "reaction",
            "channel_live_started",
            "scheduled_reminder",
            "join_request",
            "security_alert",
            "chat_invite",
            "contact_added" -> {
                if (data["message_type"] == "call") return true
                runBlockingIfPossible { show(context, data, fromPush = true) }
                true
            }
            "read_status_updated" -> {
                val chatId = data["chat_id"].orEmpty()
                val badgeOnly = data["badge_only"].equals("true", ignoreCase = true) ||
                    data["badge_only"] == "1"
                val badgeCount = data["badge_count"]?.trim()?.toIntOrNull()
                runBlockingIfPossible {
                    val store = NotificationStore(context)
                    if (chatId.isNotEmpty() && chatId != "0" && !badgeOnly) {
                        cancelChat(context, chatId)
                    }
                    if (badgeCount != null) {
                        applyBadgeCountLocked(context, store, badgeCount)
                    }
                }
                true
            }
            "app_update" -> {
                runBlockingIfPossible { showAppUpdate(context, data, fromPush = true) }
                true
            }
            "incoming_call" -> {
                runBlockingIfPossible { CallNotificationRenderer.show(context, data, fromPush = true) }
                true
            }
            "call_ended" -> {
                CallNotificationRenderer.cancelCall(
                    context,
                    data["call_id"].orEmpty(),
                    data["chat_id"].orEmpty(),
                )
                true
            }
            "message_deleted" -> {
                val chatId = data["chat_id"].orEmpty()
                if (chatId.isNotEmpty() && data["sync_deleted"] == "true") {
                    runBlockingIfPossible { cancelChat(context, chatId) }
                    return true
                }
                val ids = parseMessageIdList(data["message_ids"], data["message_id"])
                if (chatId.isNotEmpty() && ids.isNotEmpty()) {
                    runBlockingIfPossible { handleMessagesDeleted(context, chatId, ids) }
                }
                true
            }
            "message_edited" -> {
                val chatId = data["chat_id"].orEmpty()
                val msgId = (data["message_id"] ?: data["id"]).orEmpty()
                if (chatId.isNotEmpty() && msgId.isNotEmpty()) {
                    val newText = data["message_text"].orEmpty()
                    val previewHidden = data["preview_hidden"] == "true"
                    runBlockingIfPossible { handleMessageEdited(context, chatId, msgId, newText, previewHidden) }
                }
                true
            }
            else -> false
        }
    }

    /** Called from Flutter for WebSocket messages (decision already made in Dart). */
    fun showFromApp(context: Context, data: Map<String, String>) {
        executor.execute { show(context, data, fromPush = false) }
    }

    /** Called from Flutter when messages are deleted via WebSocket/sync. */
    fun onMessagesDeletedFromApp(context: Context, chatId: String, ids: Set<String>) {
        if (chatId.isEmpty() || ids.isEmpty()) return
        executor.execute { handleMessagesDeleted(context, chatId, ids) }
    }

    /** Called from Flutter when a message is edited via WebSocket/sync. */
    fun onMessageEditedFromApp(
        context: Context,
        chatId: String,
        messageId: String,
        newText: String,
        previewHidden: Boolean,
    ) {
        if (chatId.isEmpty() || messageId.isEmpty()) return
        executor.execute { handleMessageEdited(context, chatId, messageId, newText, previewHidden) }
    }

    /** Called from Flutter so foreground/WS/timer update alerts match background push UI and dedup. */
    fun showAppUpdateFromApp(context: Context, data: Map<String, String>) {
        executor.execute { showAppUpdate(context, data, fromPush = false) }
    }

    /** Called from Flutter when the authoritative unread badge count changes. */
    fun applyBadgeCountFromApp(context: Context, count: Int) {
        executor.execute {
            try {
                val store = NotificationStore(context)
                applyBadgeCountLocked(context, store, count)
            } catch (e: Throwable) {
                Log.w(TAG, "applyBadgeCountFromApp failed: ${e.message}")
            }
        }
    }

    /** Called when user toggles badgeEnabled on/off so OEM badges and active shade channels update immediately. */
    fun onBadgeSettingChanged(context: Context, enabled: Boolean) {
        executor.execute {
            try {
                val store = NotificationStore(context)
                val effectiveCount = if (enabled) store.lastBadgeCount else 0
                AppBadgeUpdater.applyCount(context, effectiveCount)
                val chats = store.activeNotificationChats.toList()
                for (chatId in chats) {
                    val meta = store.readChatMeta(chatId) ?: continue
                    val history = store.readHistory(chatId)
                    if (history.isEmpty()) continue
                    val chatType = meta["chat_type"].orEmpty()
                    val isChannel = chatType == "channel" || meta["is_channel"] == "true"
                    val isGroup = !isChannel && (meta["is_group"] == "true" || chatType == "group" || chatType == "supergroup")
                    val chatName = meta["chat_name"]?.takeIf { it.isNotBlank() } ?: "Theaver"
                    post(
                        context,
                        store,
                        meta,
                        chatId,
                        chatName,
                        isGroup,
                        isChannel,
                        history,
                        silentUpdate = true,
                    )
                }
                updateSummary(context, store, isEnglish(null, store))
            } catch (e: Throwable) {
                Log.w(TAG, "onBadgeSettingChanged failed: ${e.message}")
            }
        }
    }

    /** Called by [NotificationActionReceiver] when a background repeat alarm fires. */
    fun onRepeatReminderFired(context: Context, chatId: String, attempt: Int) {
        if (chatId.isEmpty() || attempt > NotificationRepeatScheduler.MAX_ATTEMPTS) return
        val store = NotificationStore(context)
        val intervalMinutes = store.repeatIntervalMinutes
        if (intervalMinutes <= 0) {
            NotificationRepeatScheduler.cancel(context, chatId)
            return
        }
        if (store.authToken.isEmpty() || store.userId.isEmpty()) {
            NotificationRepeatScheduler.cancel(context, chatId)
            return
        }
        if (!store.activeNotificationChats.contains(chatId)) {
            NotificationRepeatScheduler.cancel(context, chatId)
            return
        }
        if (store.appInForeground && isProcessForeground()) {
            if (store.activeChatIds.contains(chatId) || !store.foregroundNotificationsEnabled) {
                NotificationRepeatScheduler.cancel(context, chatId)
                return
            }
        }
        val meta = store.readChatMeta(chatId) ?: return
        val history = store.readHistory(chatId)
        if (history.none { !it.isOwn }) {
            NotificationRepeatScheduler.cancel(context, chatId)
            return
        }
        val repeatData = HashMap(meta).apply {
            put("is_repeat", "true")
        }
        val chatType = repeatData["chat_type"].orEmpty()
        val isChannel = chatType == "channel" || repeatData["is_channel"] == "true"
        val isGroup = !isChannel && (repeatData["is_group"] == "true" || chatType == "group" || chatType == "supergroup")
        val chatName = repeatData["chat_name"]?.takeIf { it.isNotBlank() } ?: "Theaver"
        post(
            context,
            store,
            repeatData,
            chatId,
            chatName,
            isGroup,
            isChannel,
            history,
            silentUpdate = false,
        )
        if (attempt < NotificationRepeatScheduler.MAX_ATTEMPTS) {
            NotificationRepeatScheduler.schedule(context, chatId, intervalMinutes, attempt + 1)
        }
    }

    /** Deletes stale dynamic sound/vibration variant channels not referenced by active notifications. */
    fun pruneUnusedDynamicChannels(context: Context, keepChannelId: String? = null) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        try {
            val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return
            val activeChannelIds = HashSet<String>()
            nm.activeNotifications?.forEach { sbn ->
                sbn.notification?.channelId?.let { activeChannelIds.add(it) }
            }
            if (!keepChannelId.isNullOrEmpty()) activeChannelIds.add(keepChannelId)
            val prefixes = listOf(
                "${CHANNEL_PRIVATE}_s_",
                "${CHANNEL_GROUP}_s_",
                "${CHANNEL_CHANNELS}_s_",
                "${CHANNEL_MENTIONS}_s_",
                "${CHANNEL_REACTIONS}_s_",
            )
            nm.notificationChannels.forEach { ch ->
                val id = ch.id ?: return@forEach
                val isDynamicVariant = prefixes.any { id.startsWith(it) } && id.contains("_v_")
                if (isDynamicVariant && id !in activeChannelIds) {
                    try {
                        nm.deleteNotificationChannel(id)
                    } catch (_: Throwable) {}
                }
            }
        } catch (_: Throwable) {}
    }

    private fun applyBadgeCountLocked(context: Context, store: NotificationStore, rawCount: Int) {
        val safe = rawCount.coerceAtLeast(0)
        store.lastBadgeCount = safe
        val effective = if (store.badgeEnabled) safe else 0
        AppBadgeUpdater.applyCount(context, effective)
        // Refresh active summary notification number so AOSP / One UI / MIUI reflect the authoritative total.
        if (store.activeNotificationChats.size >= 2) {
            updateSummary(context, store, isEnglish(null, store))
        }
    }

    /**
     * Runs [block] on the current thread when it is a worker thread (FCM/HMS services
     * deliver on a background thread and the process may die right after return);
     * on the main thread it hands off to the executor and waits briefly (< ANR limit).
     */
    private fun runBlockingIfPossible(block: () -> Unit) {
        if (Looper.myLooper() != Looper.getMainLooper()) {
            block()
            return
        }
        val latch = CountDownLatch(1)
        executor.execute {
            try {
                block()
            } finally {
                latch.countDown()
            }
        }
        try {
            latch.await(3, TimeUnit.SECONDS)
        } catch (_: InterruptedException) {
        }
    }

    // ======================= Rendering =======================

    private fun isEnglish(data: Map<String, String>?, store: NotificationStore): Boolean {
        val loc = data?.get("locale")?.trim()?.takeIf { it.isNotEmpty() } ?: store.locale
        return loc.startsWith("en", ignoreCase = true)
    }

    private fun parseMessageIdList(csv: String?, single: String?): Set<String> {
        val out = LinkedHashSet<String>()
        csv?.split(',')?.forEach { part ->
            val trimmed = part.trim()
            if (trimmed.isNotEmpty()) out.add(trimmed)
        }
        single?.trim()?.takeIf { it.isNotEmpty() }?.let { out.add(it) }
        return out
    }

    private fun show(context: Context, data: Map<String, String>, fromPush: Boolean) {
        try {
            val store = NotificationStore(context)
            val pushType = data["type"].orEmpty()
            val chatId = data["chat_id"].orEmpty().ifEmpty {
                if (pushType == "contact_added") {
                    val sid = data["sender_id"].orEmpty()
                    if (sid.isNotEmpty()) "contact_$sid" else ""
                } else {
                    ""
                }
            }
            if (chatId.isEmpty()) return

            val isTest = data["is_test"] == "true" || chatId == "0"
            if (fromPush && !isTest && (store.authToken.isEmpty() || store.userId.isEmpty())) {
                return
            }

            val senderId = data["sender_id"].orEmpty()
            if (senderId.isNotEmpty() && senderId == store.userId && pushType != "scheduled_reminder") return

            if (fromPush &&
                !isTest &&
                store.appInForeground &&
                isProcessForeground()
            ) {
                // The app renders foreground notifications from the WebSocket itself.
                if (!store.foregroundNotificationsEnabled || store.activeChatIds.contains(chatId)) return
            }

            val expectedGlobalGen = globalGeneration.get()
            val expectedChatGen = chatGen(chatId).get()

            val isEn = isEnglish(data, store)
            val isLiveStarted = pushType == "channel_live_started"
            val messageId = data["id"] ?: data["message_id"]
                ?: (if (isLiveStarted) data["call_id"] else null) ?: ""
            val text = data["message_text"]?.takeIf { it.isNotBlank() }
                ?: if (isLiveStarted) {
                    if (isEn) "Live stream started" else "Началась прямая трансляция"
                } else {
                    if (isEn) "New message" else "Новое сообщение"
                }
            val isRepeat = data["is_repeat"] == "true"
            if (messageId.isNotEmpty()) {
                if (store.checkAndMarkShown("msg:$chatId:$messageId", skipCheck = isRepeat)) return
            } else if (store.checkAndMarkShown("msg:$chatId:t:${text.hashCode()}", skipCheck = isRepeat)) {
                return
            }

            val chatType = data["chat_type"].orEmpty()
            val isChannel = chatType == "channel" || data["is_channel"] == "true"
            val isGroup = !isChannel && (data["is_group"] == "true" || chatType == "group" || chatType == "supergroup")
            val chatName = data["chat_name"]?.takeIf { it.isNotBlank() } ?: data["sender_name"] ?: "Theaver"
            val senderName = data["sender_name"].orEmpty()
            val previewHidden = data["preview_hidden"] == "true"

            // Avatars may be missing in one of the sources (WebSocket / FCM / HMS):
            // remember the last known ones, EXCEPT when preview is hidden or the payload
            // explicitly sent an empty avatar_url (user removed photo / hidden preview).
            val hasExplicitAvatarKey = data.containsKey("avatar_url")
            val hasExplicitSenderAvatarKey = data.containsKey("sender_avatar_url")
            val senderAvatarFromData = if (previewHidden) "" else data["sender_avatar_url"].orEmpty()
            val chatAvatarUrl = if (previewHidden) {
                ""
            } else {
                val rawChatAv = data["avatar_url"].orEmpty()
                    .ifEmpty { if (isLiveStarted) data["caller_avatar"].orEmpty() else "" }
                    .ifEmpty { if (!isGroup && !isChannel) senderAvatarFromData else "" }
                if (rawChatAv.isNotEmpty()) {
                    rawChatAv
                } else if (!hasExplicitAvatarKey) {
                    store.knownAvatar("chat:$chatId")
                } else {
                    ""
                }
            }
            if (!previewHidden) {
                if (chatAvatarUrl.isNotEmpty()) {
                    store.rememberAvatar("chat:$chatId", chatAvatarUrl)
                } else if (hasExplicitAvatarKey) {
                    store.removeAvatar("chat:$chatId")
                }
            }
            val senderAvatarUrl = if (previewHidden) {
                ""
            } else if (isGroup) {
                if (senderAvatarFromData.isNotEmpty()) {
                    senderAvatarFromData
                } else if (!hasExplicitSenderAvatarKey && senderId.isNotEmpty()) {
                    store.knownAvatar("user:$senderId")
                } else {
                    ""
                }
            } else {
                chatAvatarUrl
            }
            if (!previewHidden && senderId.isNotEmpty()) {
                if (senderAvatarUrl.isNotEmpty()) {
                    store.rememberAvatar("user:$senderId", senderAvatarUrl)
                } else if (hasExplicitSenderAvatarKey) {
                    store.removeAvatar("user:$senderId")
                }
            }
            val resolved = if (chatAvatarUrl == data["avatar_url"]) data else HashMap(data).apply { put("avatar_url", chatAvatarUrl) }
            val mediaUrl = if (previewHidden) "" else data["media_url"].orEmpty()

            store.saveChatMeta(chatId, resolved)
            val history = if (isRepeat) {
                val existing = store.readHistory(chatId)
                if (existing.isNotEmpty()) existing else store.appendHistory(
                    chatId,
                    NotificationStore.HistoryEntry(
                        text = text,
                        senderName = if (isGroup) senderName else chatName,
                        senderKey = senderId.ifEmpty { senderName.ifEmpty { chatName } },
                        avatarUrl = senderAvatarUrl,
                        timestamp = System.currentTimeMillis(),
                        isOwn = false,
                        messageId = messageId,
                        mediaUrl = mediaUrl,
                    )
                )
            } else {
                store.appendHistory(
                    chatId,
                    NotificationStore.HistoryEntry(
                        text = text,
                        senderName = if (isGroup) senderName else chatName,
                        senderKey = senderId.ifEmpty { senderName.ifEmpty { chatName } },
                        avatarUrl = senderAvatarUrl,
                        timestamp = System.currentTimeMillis(),
                        isOwn = false,
                        messageId = messageId,
                        mediaUrl = mediaUrl,
                    )
                )
            }
            // Persist authoritative server badge count before posting so MIUI ExtraNotification
            // and the summary notification immediately reflect the up-to-date total.
            val payloadBadge = resolved["badge_count"]?.trim()?.toIntOrNull()
            if (payloadBadge != null) {
                store.lastBadgeCount = payloadBadge
            }

            post(
                context,
                store,
                resolved,
                chatId,
                chatName,
                isGroup,
                isChannel,
                history,
                silentUpdate = false,
                expectedGlobalGen = expectedGlobalGen,
                expectedChatGen = expectedChatGen,
            )

            // Sync OEM launcher app icon badge (Huawei/Honor, Samsung, Sony, OPPO/Realme/OnePlus, Vivo, etc.).
            val effectiveBadge = if (!store.badgeEnabled) {
                0
            } else if (payloadBadge != null) {
                payloadBadge
            } else {
                val activeChats = store.activeNotificationChats
                val shadeFallback = if (store.badgeMode == "chats") {
                    activeChats.size
                } else {
                    activeChats.sumOf { cid -> store.readHistory(cid).count { !it.isOwn } }
                }
                maxOf(store.lastBadgeCount, shadeFallback)
            }
            AppBadgeUpdater.applyCount(context, effectiveBadge)

            // Schedule native background repeat reminders (survives app eviction on Android).
            val payloadRepeat = resolved["repeat_notifications"]?.trim()?.toIntOrNull()
            if (payloadRepeat != null && payloadRepeat >= 0) {
                store.repeatIntervalMinutes = payloadRepeat
            }
            val repeatMins = payloadRepeat ?: store.repeatIntervalMinutes
            val isReaction = pushType == "reaction" || resolved["is_reaction"] == "true"
            val isSilentPush = resolved["silent"] == "true"
            if (!isRepeat && !isTest && !isSilentPush && !isReaction && repeatMins > 0) {
                NotificationRepeatScheduler.schedule(context, chatId, repeatMins, attempt = 1)
            }
        } catch (e: Throwable) {
            Log.e(TAG, "show failed", e)
        }
    }

    /** Re-renders the chat after an inline reply (adds "Вы: …" / "You: …" without alerting). */
    fun appendOwnReply(context: Context, chatId: String, text: String) {
        try {
            val expectedGlobalGen = globalGeneration.get()
            val expectedChatGen = chatGen(chatId).get()
            val store = NotificationStore(context)
            val meta = store.readChatMeta(chatId) ?: return
            val chatType = meta["chat_type"].orEmpty()
            val isChannel = chatType == "channel" || meta["is_channel"] == "true"
            val isGroup = !isChannel && (meta["is_group"] == "true" || chatType == "group" || chatType == "supergroup")
            val chatName = meta["chat_name"]?.takeIf { it.isNotBlank() } ?: "Theaver"
            val isEn = isEnglish(meta, store)
            val history = if (text.isEmpty()) {
                // Nothing to add (empty reply / failed mark-read): re-render to stop spinner.
                store.readHistory(chatId)
            } else store.appendHistory(
                chatId,
                NotificationStore.HistoryEntry(
                    text = text,
                    senderName = if (isEn) "You" else "Вы",
                    senderKey = "me",
                    avatarUrl = "",
                    timestamp = System.currentTimeMillis(),
                    isOwn = true,
                    messageId = "",
                )
            )
            post(
                context, store, meta, chatId, chatName, isGroup, isChannel, history,
                silentUpdate = true,
                expectedGlobalGen = expectedGlobalGen,
                expectedChatGen = expectedChatGen,
            )
        } catch (e: Throwable) {
            Log.e(TAG, "appendOwnReply failed", e)
        }
    }

    private fun handleMessagesDeleted(context: Context, chatId: String, ids: Set<String>) {
        try {
            val expectedGlobalGen = globalGeneration.get()
            val expectedChatGen = chatGen(chatId).get()
            val store = NotificationStore(context)
            val remaining = store.removeMessages(chatId, ids) ?: return
            val meta = store.readChatMeta(chatId)
            val isEn = isEnglish(meta, store)
            if (remaining.isEmpty()) {
                val nm = NotificationManagerCompat.from(context)
                val tag = tagFor(chatId)
                nm.cancel(tag, 0)
                cancelHmsOsNotification(context, nm, tag)
                updateSummary(context, store, isEn)
                return
            }
            if (meta == null) return
            val chatType = meta["chat_type"].orEmpty()
            val isChannel = chatType == "channel" || meta["is_channel"] == "true"
            val isGroup = !isChannel && (meta["is_group"] == "true" || chatType == "group" || chatType == "supergroup")
            val chatName = meta["chat_name"]?.takeIf { it.isNotBlank() } ?: "Theaver"
            post(
                context, store, meta, chatId, chatName, isGroup, isChannel, remaining,
                silentUpdate = true,
                expectedGlobalGen = expectedGlobalGen,
                expectedChatGen = expectedChatGen,
            )
        } catch (e: Throwable) {
            Log.e(TAG, "handleMessagesDeleted failed", e)
        }
    }

    private fun handleMessageEdited(
        context: Context,
        chatId: String,
        messageId: String,
        newText: String,
        previewHidden: Boolean,
    ) {
        try {
            val expectedGlobalGen = globalGeneration.get()
            val expectedChatGen = chatGen(chatId).get()
            val store = NotificationStore(context)
            val meta = store.readChatMeta(chatId) ?: return
            val isEn = isEnglish(meta, store)
            val effectiveText = if (previewHidden || meta["preview_hidden"] == "true" || newText.isBlank()) {
                if (isEn) "New message" else "Новое сообщение"
            } else {
                newText
            }
            val updated = store.editMessage(chatId, messageId, effectiveText) ?: return
            val chatType = meta["chat_type"].orEmpty()
            val isChannel = chatType == "channel" || meta["is_channel"] == "true"
            val isGroup = !isChannel && (meta["is_group"] == "true" || chatType == "group" || chatType == "supergroup")
            val chatName = meta["chat_name"]?.takeIf { it.isNotBlank() } ?: "Theaver"
            post(
                context, store, meta, chatId, chatName, isGroup, isChannel, updated,
                silentUpdate = true,
                expectedGlobalGen = expectedGlobalGen,
                expectedChatGen = expectedChatGen,
            )
        } catch (e: Throwable) {
            Log.e(TAG, "handleMessageEdited failed", e)
        }
    }

    @SuppressLint("MissingPermission")
    private fun post(
        context: Context,
        store: NotificationStore,
        data: Map<String, String>,
        chatId: String,
        chatName: String,
        isGroup: Boolean,
        isChannel: Boolean,
        history: List<NotificationStore.HistoryEntry>,
        silentUpdate: Boolean,
        expectedGlobalGen: Long? = null,
        expectedChatGen: Long? = null,
    ) {
        val isEn = isEnglish(data, store)
        val nm = NotificationManagerCompat.from(context)
        val channelId = resolveChannel(context, store, data, chatId, isGroup, isChannel)
        val fetchDeadlineMs = SystemClock.elapsedRealtime() + 4_500L

        val chatAvatar = loadAvatar(context, store, data["avatar_url"].orEmpty(), chatName, chatId, fetchDeadlineMs)
        val chatIcon = IconCompat.createWithBitmap(chatAvatar)

        val me = Person.Builder().setName(if (isEn) "You" else "Вы").setKey("me").build()
        val people = HashMap<String, Person>()
        fun personFor(e: NotificationStore.HistoryEntry): Person {
            if (e.isOwn) return me
            val key = e.senderKey.ifEmpty { e.senderName }
            return people.getOrPut(key) {
                val name = e.senderName.ifEmpty { chatName }
                val icon = if (!isGroup && !isChannel) {
                    chatIcon
                } else {
                    IconCompat.createWithBitmap(loadAvatar(context, store, e.avatarUrl, name, key, fetchDeadlineMs))
                }
                Person.Builder().setName(name).setKey(key).setIcon(icon).build()
            }
        }

        val style = NotificationCompat.MessagingStyle(me)
            .setGroupConversation(isGroup || isChannel)
        if (isGroup || isChannel) style.conversationTitle = chatName
        history.forEach { e ->
            val msg = NotificationCompat.MessagingStyle.Message(e.text, e.timestamp, personFor(e))
            if (e.mediaUrl.isNotEmpty()) {
                try {
                    loadMediaFile(context, store, e.mediaUrl, fetchDeadlineMs)?.let { file ->
                        val uri = FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", file)
                        msg.setData("image/jpeg", uri)
                    }
                } catch (_: Throwable) {}
            }
            style.addMessage(msg)
        }

        // Check cancellation generation AFTER network/avatar/media I/O so an in-flight
        // fetch never resurrects a notification for a chat the user already opened/cancelled.
        if (expectedGlobalGen != null && globalGeneration.get() != expectedGlobalGen) return
        if (expectedChatGen != null && chatGen(chatId).get() != expectedChatGen) return

        // Conversation shortcut: on Android 11+ the notification shows the chat avatar
        // in place of the app icon and lands in the "Conversations" section.
        val shortcutId = tagFor(chatId)
        val tapPayload = tapPayload(data, chatId, chatName, isGroup, isChannel)
        try {
            val shortcutIntent = Intent(context, MainActivity::class.java).apply {
                action = Intent.ACTION_VIEW
                putExtra(EXTRA_TAP_PAYLOAD, tapPayload)
            }
            val builder = ShortcutInfoCompat.Builder(context, shortcutId)
                .setShortLabel(chatName.take(25).ifEmpty { if (isEn) "Chat" else "Чат" })
                .setLongLabel(chatName.ifEmpty { if (isEn) "Chat" else "Чат" })
                .setIcon(chatIcon)
                .setIntent(shortcutIntent)
                .setLongLived(true)
                .setIsConversation()
            if (!isGroup && !isChannel) {
                builder.setPerson(Person.Builder().setName(chatName).setKey(chatId).setIcon(chatIcon).build())
            }
            ShortcutManagerCompat.pushDynamicShortcut(context, builder.build())
        } catch (e: Throwable) {
            Log.w(TAG, "shortcut push failed: ${e.message}")
        }

        val isRepeat = data["is_repeat"] == "true"
        val throttled = !silentUpdate &&
            !isRepeat &&
            data["is_mention"] != "true" &&
            data["is_keyword_match"] != "true" &&
            data["is_test"] != "true" &&
            data["type"] != "security_alert" &&
            store.shouldThrottleAlert(chatId)
        val isSilentMessage = silentUpdate || data["silent"] == "true" || throttled
        val unreadInNotif = if (!store.badgeEnabled) {
            0
        } else if (store.badgeMode == "chats") {
            1
        } else {
            history.count { !it.isOwn }.coerceAtLeast(1)
        }
        val builder = NotificationCompat.Builder(context, channelId)
            .setSmallIcon(R.drawable.ic_notification)
            .setColor(ACCENT)
            .setLargeIcon(chatAvatar)
            .setStyle(style)
            .setShortcutId(shortcutId)
            .setCategory(NotificationCompat.CATEGORY_MESSAGE)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setGroup(GROUP_KEY)
            .setAutoCancel(true)
            .setOnlyAlertOnce(isSilentMessage)
            .setSilent(isSilentMessage)
            .setGroupAlertBehavior(
                if (isSilentMessage) NotificationCompat.GROUP_ALERT_SUMMARY else NotificationCompat.GROUP_ALERT_ALL
            )
            .setShowWhen(true)
            .setWhen(history.lastOrNull()?.timestamp ?: System.currentTimeMillis())
            .setNumber(unreadInNotif)
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .setContentIntent(tapIntent(context, chatId, tapPayload))
            .setDeleteIntent(actionIntent(context, NotificationActionReceiver.ACTION_DISMISSED, chatId, mutable = false))

        val pushType = data["type"].orEmpty()
        val isSyntheticContact = chatId.startsWith("contact_")
        val canReply = !isChannel &&
            !isSyntheticContact &&
            chatId != "0" &&
            data["is_test"] != "true" &&
            data["chat_type"] != "system" &&
            pushType != "security_alert" &&
            pushType != "join_request" &&
            pushType != "scheduled_reminder" &&
            pushType != "chat_invite" &&
            pushType != "contact_added"
        if (canReply) {
            val remoteInput = RemoteInput.Builder(KEY_REPLY_TEXT)
                .setLabel(if (isEn) "Message" else "Сообщение")
                .build()
            builder.addAction(
                NotificationCompat.Action.Builder(
                    R.drawable.ic_notification,
                    if (isEn) "Reply" else "Ответить",
                    actionIntent(context, ACTION_REPLY, chatId, mutable = true),
                )
                    .addRemoteInput(remoteInput)
                    .setAllowGeneratedReplies(true)
                    .setSemanticAction(NotificationCompat.Action.SEMANTIC_ACTION_REPLY)
                    .setShowsUserInterface(false)
                    .build()
            )
        }
        if (chatId != "0" && !isSyntheticContact && data["is_test"] != "true") {
            builder.addAction(
                NotificationCompat.Action.Builder(
                    R.drawable.ic_notification,
                    if (isEn) "Mark as read" else "Прочитано",
                    actionIntent(context, ACTION_MARK_READ, chatId, mutable = false),
                )
                    .setSemanticAction(NotificationCompat.Action.SEMANTIC_ACTION_MARK_AS_READ)
                    .setShowsUserInterface(false)
                    .build()
            )
        }

        try {
            val built = builder.build()
            val miuiCount = if (!store.badgeEnabled) {
                0
            } else if (store.lastBadgeCount > 0) {
                store.lastBadgeCount
            } else {
                unreadInNotif
            }
            AppBadgeUpdater.applyToMiuiNotification(built, miuiCount)
            nm.notify(tagFor(chatId), 0, built)
        } catch (e: SecurityException) {
            Log.w(TAG, "POST_NOTIFICATIONS not granted: ${e.message}")
            return
        }
        cancelHmsOsNotification(context, nm, tagFor(chatId))
        updateSummary(context, store, isEn)
    }

    @SuppressLint("MissingPermission")
    private fun updateSummary(context: Context, store: NotificationStore, isEn: Boolean = false) {
        val nm = NotificationManagerCompat.from(context)
        val chats = store.activeNotificationChats
        if (chats.size < 2) {
            nm.cancel(SUMMARY_TAG, SUMMARY_ID)
            return
        }
        val chatHistories = chats.map { chatId ->
            chatId to store.readHistory(chatId)
        }
        val shadeTotal = if (store.badgeMode == "chats") {
            chats.size
        } else {
            chatHistories.sumOf { (_, h) -> h.count { !it.isOwn } }
        }
        val total = if (store.lastBadgeCount > 0) store.lastBadgeCount else shadeTotal
        val sortedRecent = chatHistories.sortedByDescending { (_, h) ->
            h.lastOrNull()?.timestamp ?: 0L
        }
        val inbox = NotificationCompat.InboxStyle()
        sortedRecent.take(6).forEach { (_, h) ->
            h.lastOrNull()?.let { e ->
                inbox.addLine(if (e.senderName.isNotEmpty()) "${e.senderName}: ${e.text}" else e.text)
            }
        }
        val summaryText = if (isEn) {
            "New messages: ${chats.size} chat(s)"
        } else {
            "Новые сообщения: ${chats.size} чата(ов)"
        }
        inbox.setSummaryText(summaryText)
        val summaryChannel = if (store.badgeEnabled) {
            ensureBaseChannel(context, CHANNEL_PRIVATE)
            CHANNEL_PRIVATE
        } else {
            val noBadgeId = "${CHANNEL_PRIVATE}_nobadge"
            ensureBaseChannel(context, noBadgeId, baseId = CHANNEL_PRIVATE, showBadge = false)
            noBadgeId
        }
        val summaryCount = if (store.badgeEnabled) total else 0
        val summary = NotificationCompat.Builder(context, summaryChannel)
            .setSmallIcon(R.drawable.ic_notification)
            .setColor(ACCENT)
            .setContentTitle("Theaver")
            .setContentText(summaryText)
            .setStyle(inbox)
            .setNumber(summaryCount)
            .setGroup(GROUP_KEY)
            .setGroupSummary(true)
            .setGroupAlertBehavior(NotificationCompat.GROUP_ALERT_CHILDREN)
            .setOnlyAlertOnce(true)
            .setSilent(true)
            .setAutoCancel(true)
            .build()
        AppBadgeUpdater.applyToMiuiNotification(summary, summaryCount)
        try {
            nm.notify(SUMMARY_TAG, SUMMARY_ID, summary)
        } catch (_: SecurityException) {
        }
    }

    /**
     * The "foreground" flag is written by Flutter; verify it against the real process
     * state so a stale flag (app killed while visible) never suppresses pushes.
     */
    internal fun isProcessForeground(): Boolean = try {
        val info = ActivityManager.RunningAppProcessInfo()
        ActivityManager.getMyMemoryState(info)
        info.importance <= ActivityManager.RunningAppProcessInfo.IMPORTANCE_FOREGROUND
    } catch (_: Throwable) {
        false
    }

    // ======================= Cancellation =======================

    private fun hmsNotifyIdFor(tag: String): Int {
        if (tag.isEmpty()) return 0
        val crc = CRC32()
        crc.update(tag.toByteArray(Charsets.UTF_8))
        return crc.value.toInt() and 0x7fffffff
    }

    /**
     * Cancels any fallback OS-rendered HMS Core notification (`notify_id = crc32(tag)`)
     * for the same chat so a native Conversation notification cleanly replaces it.
     */
    private fun cancelHmsOsNotification(context: Context, nm: NotificationManagerCompat, tag: String) {
        val hmsId = hmsNotifyIdFor(tag)
        if (hmsId <= 0) return
        nm.cancel(null, hmsId)
        nm.cancel(tag, hmsId)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            try {
                val sysNm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
                sysNm?.activeNotifications?.forEach { sbn ->
                    if (sbn.id == hmsId && sbn.id != 0 && sbn.id != SUMMARY_ID && sbn.id != APP_UPDATE_ID) {
                        nm.cancel(sbn.tag, sbn.id)
                    }
                }
            } catch (_: Throwable) {}
        }
    }

    /** Called when user swipes away a single chat notification. */
    fun onChatDismissed(context: Context, chatId: String) {
        chatGen(chatId).incrementAndGet()
        NotificationRepeatScheduler.cancel(context, chatId)
        val store = NotificationStore(context)
        store.clearChat(chatId)
        updateSummary(context, store, isEnglish(null, store))
    }

    fun cancelChat(context: Context, chatId: String) {
        chatGen(chatId).incrementAndGet()
        NotificationRepeatScheduler.cancel(context, chatId)
        val store = NotificationStore(context)
        store.clearChat(chatId)
        val tag = tagFor(chatId)
        val nm = NotificationManagerCompat.from(context)
        nm.cancel(tag, 0)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            try {
                val sysNm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
                sysNm?.activeNotifications?.forEach { sbn ->
                    if (sbn.tag == tag) {
                        nm.cancel(sbn.tag, sbn.id)
                    }
                }
            } catch (_: Throwable) {}
        }
        cancelHmsOsNotification(context, nm, tag)
        updateSummary(context, store, isEnglish(null, store))
    }

    fun cancelAll(context: Context) {
        globalGeneration.incrementAndGet()
        val store = NotificationStore(context)
        val activeChats = store.activeNotificationChats
        NotificationRepeatScheduler.cancelAll(context, activeChats)
        val nm = NotificationManagerCompat.from(context)
        activeChats.forEach { tag ->
            val chatTag = tagFor(tag)
            nm.cancel(chatTag, 0)
            cancelHmsOsNotification(context, nm, chatTag)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            try {
                val sysNm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
                sysNm?.activeNotifications?.forEach { sbn ->
                    val isMessageChannel = Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                        sbn.notification?.channelId?.let { ch ->
                            ch.startsWith(CHANNEL_PRIVATE) ||
                                ch.startsWith(CHANNEL_GROUP) ||
                                ch.startsWith(CHANNEL_CHANNELS) ||
                                ch.startsWith(CHANNEL_MENTIONS) ||
                                ch.startsWith(CHANNEL_REACTIONS) ||
                                ch.startsWith(CHANNEL_SILENT) ||
                                ch.startsWith("chat_")
                        } == true
                    if (sbn.tag?.startsWith("chat_") == true ||
                        (!sbn.isOngoing && sbn.id != APP_UPDATE_ID && isMessageChannel)
                    ) {
                        nm.cancel(sbn.tag, sbn.id)
                    }
                }
            } catch (_: Throwable) {}
        }
        store.clearAll()
        store.lastBadgeCount = 0
        AppBadgeUpdater.applyCount(context, 0)
        nm.cancel(SUMMARY_TAG, SUMMARY_ID)
    }

    // ======================= Intents =======================

    private fun tapPayload(
        data: Map<String, String>,
        chatId: String,
        chatName: String,
        isGroup: Boolean,
        isChannel: Boolean,
    ): String = JSONObject().apply {
        val rawType = data["type"]?.trim()?.takeIf { it.isNotEmpty() } ?: "new_message"
        val rawChatType = data["chat_type"]?.trim()?.takeIf { it.isNotEmpty() }
            ?: if (isChannel) "channel" else if (isGroup) "group" else "private"
        put("type", rawType)
        put("chat_id", chatId)
        put("chat_name", chatName)
        put("is_group", isGroup)
        put("is_channel", isChannel)
        put("chat_type", rawChatType)
        data["avatar_url"]?.takeIf { it.isNotEmpty() }?.let { put("avatar_url", it) }
        data["sender_id"]?.takeIf { it.isNotEmpty() }?.let { put("sender_id", it) }
        data["topic_id"]?.takeIf { it.isNotEmpty() }?.let { put("topic_id", it) }
        data["thread_root_message_id"]?.takeIf { it.isNotEmpty() }?.let { put("thread_root_message_id", it) }
        (data["id"] ?: data["message_id"])?.takeIf { it.isNotEmpty() }?.let { put("id", it) }
    }.toString()

    private fun tapIntent(context: Context, chatId: String, payload: String): PendingIntent {
        val intent = Intent(context, MainActivity::class.java).apply {
            action = "app.theaver.messenger.OPEN_CHAT.$chatId"
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
            putExtra(EXTRA_TAP_PAYLOAD, payload)
        }
        return PendingIntent.getActivity(
            context,
            requestCode(chatId, 0),
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    private fun actionIntent(context: Context, action: String, chatId: String, mutable: Boolean): PendingIntent {
        val intent = Intent(context, NotificationActionReceiver::class.java).apply {
            this.action = action
            putExtra(EXTRA_CHAT_ID, chatId)
        }
        var flags = PendingIntent.FLAG_UPDATE_CURRENT
        flags = flags or if (mutable && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            PendingIntent.FLAG_MUTABLE
        } else if (!mutable) {
            PendingIntent.FLAG_IMMUTABLE
        } else {
            0
        }
        return PendingIntent.getBroadcast(context, requestCode(chatId, action.hashCode()), intent, flags)
    }

    private fun requestCode(chatId: String, salt: Int): Int = (chatId.hashCode() * 31 + salt) and 0x7fffffff

    // ======================= Channels =======================

    private const val CHANNEL_PRIVATE = "private_chats"
    private const val CHANNEL_GROUP = "group_chats"
    private const val CHANNEL_CHANNELS = "channels"
    private const val CHANNEL_MENTIONS = "mentions"
    private const val CHANNEL_REACTIONS = "reactions"
    private const val CHANNEL_SILENT = "messages_silent"
    private const val CHANNEL_APP_UPDATES = "app_updates"
    private const val APP_UPDATE_TAG = "app_update"
    private const val APP_UPDATE_ID = 9402
    private val BUNDLED_SOUNDS = setOf("crystal", "aurora", "pulse", "bamboo", "chime")

    private fun resolveNativeAppBuild(context: Context, store: NotificationStore): Int {
        // Prefer the installed APK's real versionCode so a cold push right after an app
        // upgrade never uses a stale SharedPreferences appBuild written by the old version.
        val pkgBuild = try {
            val pi = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                context.packageManager.getPackageInfo(
                    context.packageName,
                    PackageManager.PackageInfoFlags.of(0),
                )
            } else {
                @Suppress("DEPRECATION")
                context.packageManager.getPackageInfo(context.packageName, 0)
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                pi.longVersionCode.toInt()
            } else {
                @Suppress("DEPRECATION")
                pi.versionCode
            }
        } catch (_: Throwable) {
            0
        }
        return if (pkgBuild > 0) pkgBuild else store.appBuild
    }

    @SuppressLint("MissingPermission")
    private fun showAppUpdate(context: Context, data: Map<String, String>, fromPush: Boolean) {
        try {
            val latestBuild = data["latest_build"]?.trim()?.toIntOrNull() ?: 0
            val store = NotificationStore(context)

            // Guard against stale pushes or older notifications after the user already updated.
            val rawLocal = resolveNativeAppBuild(context, store)
            val normalizedLocal = if (rawLocal in 1000..9999 && latestBuild in 1..999) {
                rawLocal % 1000
            } else if (rawLocal > latestBuild && latestBuild >= 1000) {
                listOf(4000, 2000, 1000)
                    .map { rawLocal - it }
                    .firstOrNull { it in 1..latestBuild }
                    ?: rawLocal
            } else {
                rawLocal
            }
            if (latestBuild > 0 && normalizedLocal > 0 && normalizedLocal >= latestBuild) {
                return
            }

            if (latestBuild > 0) {
                if (fromPush && store.notifiedUpdateBuild >= latestBuild) {
                    return
                }
                if (store.checkAndMarkShown("app_update_$latestBuild", ttlMs = 2 * 60 * 1000L)) {
                    return
                }
                if (latestBuild > store.notifiedUpdateBuild) {
                    store.notifiedUpdateBuild = latestBuild
                }
            }

            ensureBaseChannel(context, CHANNEL_APP_UPDATES)

            val isEn = isEnglish(data, store)
            val version = data["latest_version"]?.trim().orEmpty()
            val title = if (isEn) {
                if (version.isNotEmpty()) "Version $version available" else "Theaver update available"
            } else {
                if (version.isNotEmpty()) "Доступна версия $version" else "Доступно обновление Theaver"
            }
            val rawNotes = data["release_notes"]?.trim().orEmpty()
                .replace(Regex("(?m)^#{1,6}\\s*"), "")
                .replace("**", "")
                .replace("__", "")
                .replace("`", "")
                .trim()
            val body = if (rawNotes.isNotEmpty()) {
                rawNotes
            } else if (isEn) {
                "Tap to download and install the update"
            } else {
                "Нажмите, чтобы загрузить и установить обновление"
            }

            val payloadObj = JSONObject().apply {
                data.forEach { (k, v) -> put(k, v) }
                put("type", "app_update")
            }
            val tapIntent = Intent(context, MainActivity::class.java).apply {
                action = "app.theaver.messenger.OPEN_APP_UPDATE"
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
                putExtra(EXTRA_TAP_PAYLOAD, payloadObj.toString())
            }
            val pi = PendingIntent.getActivity(
                context,
                requestCode("app_update", latestBuild),
                tapIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )

            val nm = NotificationManagerCompat.from(context)
            val builder = NotificationCompat.Builder(context, CHANNEL_APP_UPDATES)
                .setSmallIcon(R.drawable.ic_notification)
                .setColor(ACCENT)
                .setContentTitle(title)
                .setContentText(body.lineSequence().firstOrNull().orEmpty())
                .setStyle(NotificationCompat.BigTextStyle().bigText(body))
                .setPriority(NotificationCompat.PRIORITY_HIGH)
                .setCategory(NotificationCompat.CATEGORY_RECOMMENDATION)
                .setAutoCancel(true)
                .setOnlyAlertOnce(true)
                .setContentIntent(pi)
                .addAction(0, if (isEn) "Update" else "Обновить", pi)

            try {
                nm.notify(APP_UPDATE_TAG, APP_UPDATE_ID, builder.build())
                if (latestBuild > 0) {
                    cancelHmsOsNotification(context, nm, "app_update_$latestBuild")
                }
                cancelHmsOsNotification(context, nm, APP_UPDATE_TAG)
            } catch (_: SecurityException) {
            }
        } catch (e: Throwable) {
            Log.e(TAG, "showAppUpdate failed", e)
        }
    }

    private fun resolveChannel(
        context: Context,
        store: NotificationStore,
        data: Map<String, String>,
        chatId: String,
        isGroup: Boolean,
        isChannel: Boolean,
    ): String {
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        fun exists(id: String) = Build.VERSION.SDK_INT < Build.VERSION_CODES.O || nm.getNotificationChannel(id) != null

        val showBadge = store.badgeEnabled
        // Sender-silent broadcasts always route to CHANNEL_SILENT, overriding per-chat channels.
        if (data["silent"] == "true") {
            val id = if (showBadge) CHANNEL_SILENT else "${CHANNEL_SILENT}_nobadge"
            ensureBaseChannel(context, id, baseId = CHANNEL_SILENT, showBadge = showBadge)
            return id
        }

        // 1. Server-provided per-device channel, 2. locally created per-chat channel.
        data["channel_id"]?.takeIf { it.startsWith("chat_") && exists(it) }?.let { return it }
        val flutterPrefs = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
        val version = try {
            flutterPrefs.getLong("flutter.notif_chat_channel_v_$chatId", -1L)
        } catch (_: ClassCastException) {
            -1L
        }
        if (version > 0) {
            val custom = "chat_${chatId}_v$version"
            if (exists(custom)) return custom
        }

        val rawSound = data["sound"].orEmpty().trim().lowercase()
        val rawVib = data["vibration"].orEmpty().trim().lowercase()
        val soundOff = rawSound == "none"
        val customSound = rawSound.takeIf { it in BUNDLED_SOUNDS }
        val vibMode = when (rawVib) {
            "none", "false", "disabled", "off" -> "none"
            "short" -> "short"
            "long" -> "long"
            "double_short", "doubleshort" -> "double_short"
            "triple_short", "tripleshort" -> "triple_short"
            else -> "default"
        }

        val base = when {
            soundOff && vibMode == "none" -> CHANNEL_SILENT
            data["type"] == "reaction" || data["is_reaction"] == "true" -> CHANNEL_REACTIONS
            data["is_mention"] == "true" || data["is_keyword_match"] == "true" -> CHANNEL_MENTIONS
            isChannel -> CHANNEL_CHANNELS
            isGroup -> CHANNEL_GROUP
            else -> CHANNEL_PRIVATE
        }

        if (base == CHANNEL_SILENT) {
            val id = if (showBadge) CHANNEL_SILENT else "${CHANNEL_SILENT}_nobadge"
            ensureBaseChannel(context, id, baseId = CHANNEL_SILENT, showBadge = showBadge)
            return id
        }
        val badgeSuffix = if (showBadge) "" else "_nobadge"
        if (customSound != null || soundOff || vibMode != "default") {
            val soundPart = if (soundOff) "none" else (customSound ?: "default")
            val dynamicId = "${base}_s_${soundPart}_v_${vibMode}$badgeSuffix"
            ensureCustomVariantChannel(context, store, dynamicId, base, soundPart, vibMode, showBadge)
            return dynamicId
        }
        val baseWithBadge = "$base$badgeSuffix"
        ensureBaseChannel(context, baseWithBadge, baseId = base, showBadge = showBadge)
        return baseWithBadge
    }

    private fun baseChannelLabelAndImportance(id: String, isEn: Boolean): Pair<String, Int> = when (id) {
        CHANNEL_GROUP -> (if (isEn) "Group chats" else "Групповые чаты") to NotificationManager.IMPORTANCE_HIGH
        CHANNEL_CHANNELS -> (if (isEn) "Channels" else "Каналы") to NotificationManager.IMPORTANCE_DEFAULT
        CHANNEL_MENTIONS -> (if (isEn) "Mentions" else "Упоминания") to NotificationManager.IMPORTANCE_HIGH
        CHANNEL_REACTIONS -> (if (isEn) "Reactions" else "Реакции") to NotificationManager.IMPORTANCE_DEFAULT
        CHANNEL_SILENT -> (if (isEn) "Silent messages" else "Беззвучные сообщения") to NotificationManager.IMPORTANCE_HIGH
        CHANNEL_APP_UPDATES -> (if (isEn) "App updates" else "Обновления приложения") to NotificationManager.IMPORTANCE_HIGH
        else -> (if (isEn) "Private chats" else "Личные чаты") to NotificationManager.IMPORTANCE_HIGH
    }

    /** Refreshes localized display names of existing base channels after a locale change. */
    fun refreshLocalizedChannelNames(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager ?: return
        val isEn = NotificationStore(context).locale.startsWith("en", ignoreCase = true)
        listOf(
            CHANNEL_PRIVATE,
            CHANNEL_GROUP,
            CHANNEL_CHANNELS,
            CHANNEL_MENTIONS,
            CHANNEL_REACTIONS,
            CHANNEL_SILENT,
            CHANNEL_APP_UPDATES,
        ).forEach { id ->
            val (name, _) = baseChannelLabelAndImportance(id, isEn)
            nm.getNotificationChannel(id)?.let { existing ->
                existing.name = name
                nm.createNotificationChannel(existing)
            }
            nm.getNotificationChannel("${id}_nobadge")?.let { existingNoBadge ->
                existingNoBadge.name = name
                nm.createNotificationChannel(existingNoBadge)
            }
        }
    }

    private fun ensureCustomVariantChannel(
        context: Context,
        store: NotificationStore,
        id: String,
        baseId: String,
        soundPart: String,
        vibMode: String,
        showBadge: Boolean = true,
    ) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (nm.getNotificationChannel(id) != null) return
        val isEn = store.locale.startsWith("en", ignoreCase = true)
        val (baseName, importance) = baseChannelLabelAndImportance(baseId, isEn)
        val suffix = buildString {
            if (soundPart == "none") append(if (isEn) "silent" else "без звука")
            else if (soundPart != "default") append(soundPart)
            if (vibMode != "default") {
                if (isNotEmpty()) append(", ")
                append(
                    when (vibMode) {
                        "none" -> if (isEn) "no vib" else "без вибр."
                        "short" -> if (isEn) "short vib" else "корот. вибр."
                        "double_short" -> if (isEn) "double vib" else "двойн. вибр."
                        "triple_short" -> if (isEn) "triple vib" else "тройн. вибр."
                        else -> if (isEn) "long vib" else "длин. вибр."
                    }
                )
            }
        }
        val name = if (suffix.isEmpty()) baseName else "$baseName ($suffix)"
        val channel = NotificationChannel(id, name, importance)
        channel.setShowBadge(showBadge)
        val audioAttrs = AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_NOTIFICATION)
            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
            .build()
        when (soundPart) {
            "none" -> channel.setSound(null, null)
            in BUNDLED_SOUNDS -> channel.setSound(
                Uri.parse("android.resource://${context.packageName}/raw/$soundPart"),
                audioAttrs,
            )
        }
        when (vibMode) {
            "none" -> channel.enableVibration(false)
            "short" -> {
                channel.enableVibration(true)
                channel.vibrationPattern = longArrayOf(0, 120)
            }
            "double_short" -> {
                channel.enableVibration(true)
                channel.vibrationPattern = longArrayOf(0, 120, 100, 120)
            }
            "triple_short" -> {
                channel.enableVibration(true)
                channel.vibrationPattern = longArrayOf(0, 100, 80, 100, 80, 100)
            }
            "long" -> {
                channel.enableVibration(true)
                channel.vibrationPattern = longArrayOf(0, 450, 150, 450)
            }
            else -> channel.enableVibration(true)
        }
        nm.createNotificationChannel(channel)
        pruneUnusedDynamicChannels(context, keepChannelId = id)
    }

    /** Creates a base channel if Flutter has not created it yet (cold start from push). */
    private fun ensureBaseChannel(
        context: Context,
        id: String,
        baseId: String = id,
        showBadge: Boolean = true,
    ) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (nm.getNotificationChannel(id) != null) return
        val isEn = NotificationStore(context).locale.startsWith("en", ignoreCase = true)
        val (name, importance) = baseChannelLabelAndImportance(baseId, isEn)
        val channel = NotificationChannel(id, name, importance)
        channel.setShowBadge(showBadge)
        if (baseId == CHANNEL_SILENT) {
            channel.setSound(null, null)
            channel.enableVibration(false)
        }
        nm.createNotificationChannel(channel)
        pruneUnusedDynamicChannels(context, keepChannelId = id)
    }

    // ======================= Avatars =======================

    private const val AVATAR_SIZE = 192

    private data class AvatarCrop(val x: Float, val y: Float, val w: Float, val h: Float)

    private fun parseAvatarCrop(rawUrl: String): AvatarCrop? {
        val fragIdx = rawUrl.indexOf('#')
        if (fragIdx == -1) return null
        val frag = rawUrl.substring(fragIdx + 1)
        val part = frag.split('&').firstOrNull { it.startsWith("acrop=") } ?: return null
        val nums = part.removePrefix("acrop=").split(',').mapNotNull { it.toFloatOrNull() }
        if (nums.size != 4) return null
        val (x, y, w, h) = nums
        if (w <= 0.01f || h <= 0.01f || x < 0f || y < 0f || x >= 1f || y >= 1f) return null
        return AvatarCrop(
            x = x.coerceIn(0f, 1f),
            y = y.coerceIn(0f, 1f),
            w = w.coerceIn(0.01f, 1f - x.coerceIn(0f, 1f)),
            h = h.coerceIn(0.01f, 1f - y.coerceIn(0f, 1f)),
        )
    }

    /** Loads (or generates) a circular avatar bitmap. Never throws. */
    internal fun loadAvatar(
        context: Context,
        store: NotificationStore,
        rawUrl: String,
        name: String,
        seed: String,
        deadlineMs: Long = Long.MAX_VALUE,
    ): Bitmap {
        val acrop = parseAvatarCrop(rawUrl)
        val url = resolveUrl(store, rawUrl)
        if (url != null) {
            try {
                val bitmap = if (url.startsWith("data:")) {
                    val comma = url.indexOf(',')
                    val bytes = Base64.decode(url.substring(comma + 1), Base64.DEFAULT)
                    BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
                } else {
                    loadCached(context, store, url, deadlineMs)
                }
                if (bitmap != null) return circle(bitmap, acrop)
            } catch (e: Throwable) {
                Log.w(TAG, "avatar load failed: ${e.message}")
            }
        }
        return initials(name, seed)
    }

    private fun resolveUrl(store: NotificationStore, raw: String): String? {
        var url = raw.trim()
        if (url.isEmpty()) return null
        if (url.startsWith("data:")) return url
        val storage = store.storageUrl.trimEnd('/')
        val base = store.baseUrl.trimEnd('/')
        for (local in listOf(
            "http://localhost:8333", "http://127.0.0.1:8333", "http://seaweedfs:8333",
            "https://localhost:8333", "https://127.0.0.1:8333", "https://seaweedfs:8333",
            "http://localhost:9000", "http://127.0.0.1:9000", "http://minio:9000",
            "https://localhost:9000", "https://127.0.0.1:9000", "https://minio:9000"
        )) {
            if (url.startsWith(local) && storage.isNotEmpty()) {
                url = storage + url.removePrefix(local)
                break
            }
        }
        val isPresigned = url.contains("X-Amz-Signature", ignoreCase = true)
        if (!isPresigned && base.isNotEmpty()) {
            if (url.startsWith("/avatars/")) {
                return "$base/api/files/avatar/${url.removePrefix("/avatars/")}"
            }
            if (storage.isNotEmpty() && url.startsWith("$storage/avatars/")) {
                return "$base/api/files/avatar/${url.removePrefix("$storage/avatars/")}"
            }
            if (url.startsWith("https://storage.theaver.app/avatars/")) {
                return "$base/api/files/avatar/${url.removePrefix("https://storage.theaver.app/avatars/")}"
            }
            if (url.startsWith("http://storage.theaver.app/avatars/")) {
                return "$base/api/files/avatar/${url.removePrefix("http://storage.theaver.app/avatars/")}"
            }
        }
        if (url.startsWith("http://") || url.startsWith("https://")) return url
        if (url.startsWith("/")) {
            val prefix = if (url.startsWith("/avatars/")) storage else base
            return if (prefix.isNotEmpty()) prefix + url else null
        }
        return null
    }

    private fun stableCacheKeyUrl(url: String): String {
        val noFrag = url.substringBefore('#')
        val qIdx = noFrag.indexOf('?')
        if (qIdx == -1) return noFrag
        val path = noFrag.substring(0, qIdx)
        val kept = noFrag.substring(qIdx + 1)
            .split('&')
            .filter { part ->
                val name = part.substringBefore('=').lowercase()
                name.isNotEmpty() && name != "mt" && !name.startsWith("x-amz-")
            }
        return if (kept.isEmpty()) path else "$path?${kept.joinToString("&")}"
    }

    private const val MAX_MEDIA_SIDE = 720
    private const val MAX_DOWNLOAD_BYTES = 5 * 1024 * 1024L

    private fun isOwnHost(store: NotificationStore, targetUrl: String): Boolean {
        val parsed = try {
            URL(targetUrl)
        } catch (_: Throwable) {
            return false
        }
        val targetHost = parsed.host.lowercase()
        if (targetHost.isEmpty()) return false
        val isHttps = parsed.protocol.equals("https", ignoreCase = true)
        val isLoopback = targetHost == "localhost" || targetHost == "127.0.0.1" || targetHost == "10.0.2.2"
        if (!isHttps && !isLoopback) return false
        for (rawBase in listOf(store.baseUrl, store.storageUrl)) {
            val trimmed = rawBase.trim()
            if (trimmed.isEmpty()) continue
            val host = try {
                URL(trimmed).host.lowercase()
            } catch (_: Throwable) {
                ""
            }
            if (host.isNotEmpty() && host == targetHost) return true
        }
        return false
    }

    private fun downloadToCacheFile(
        store: NotificationStore,
        url: String,
        targetFile: File,
        pruneDir: File? = null,
        deadlineMs: Long = Long.MAX_VALUE,
    ): Boolean {
        var currentUrl = url.substringBefore('#')
        var finalConn: HttpURLConnection? = null
        try {
            for (hop in 0..2) {
                if (!currentUrl.startsWith("http://") && !currentUrl.startsWith("https://")) {
                    return false
                }
                val remainingMs = if (deadlineMs == Long.MAX_VALUE) {
                    3_000
                } else {
                    (deadlineMs - SystemClock.elapsedRealtime()).toInt()
                }
                if (remainingMs <= 350) {
                    return false
                }
                val connTimeout = (remainingMs / 2).coerceIn(200, 2_000)
                val rdTimeout = (remainingMs - connTimeout).coerceIn(200, 2_500)
                val c = (URL(currentUrl).openConnection() as HttpURLConnection).apply {
                    connectTimeout = connTimeout
                    readTimeout = rdTimeout
                    instanceFollowRedirects = false
                    if (isOwnHost(store, currentUrl) &&
                        !currentUrl.contains("X-Amz-Signature", ignoreCase = true) &&
                        store.authToken.isNotBlank()
                    ) {
                        setRequestProperty("Authorization", "Bearer ${store.authToken}")
                        if (store.deviceId.isNotEmpty()) {
                            setRequestProperty("X-Device-ID", store.deviceId)
                        }
                    }
                }
                val code = try {
                    c.responseCode
                } catch (e: Throwable) {
                    c.disconnect()
                    throw e
                }
                if (code in 300..399) {
                    val loc = c.getHeaderField("Location")?.trim().orEmpty()
                    c.disconnect()
                    if (loc.isEmpty()) return false
                    currentUrl = URL(URL(currentUrl), loc).toString()
                    continue
                }
                finalConn = c
                break
            }
            val conn = finalConn ?: return false
            try {
                if (conn.responseCode !in 200..299) return false
                val tmp = File(targetFile.parentFile, "${targetFile.name}.${UUID.randomUUID()}.part")
                var total = 0L
                val buf = ByteArray(16 * 1024)
                var ok = true
                conn.inputStream.use { input ->
                    FileOutputStream(tmp).use { output ->
                        while (true) {
                            if (deadlineMs > 0L && SystemClock.elapsedRealtime() > deadlineMs) {
                                ok = false
                                break
                            }
                            val n = input.read(buf)
                            if (n < 0) break
                            total += n
                            if (total > MAX_DOWNLOAD_BYTES) {
                                ok = false
                                break
                            }
                            output.write(buf, 0, n)
                        }
                    }
                }
                if (!ok || total <= 0L) {
                    tmp.delete()
                    return false
                }
                if (!tmp.renameTo(targetFile)) {
                    if (targetFile.exists()) targetFile.delete()
                    if (!tmp.renameTo(targetFile)) {
                        tmp.delete()
                        return false
                    }
                }
                pruneCacheDir(pruneDir ?: targetFile.parentFile)
                return true
            } finally {
                conn.disconnect()
            }
        } catch (e: Throwable) {
            Log.w(TAG, "cache download failed: ${e.message}")
            return false
        }
    }

    private fun pruneCacheDir(dir: File?) {
        if (dir == null) return
        try {
            val files = dir.listFiles() ?: return
            val now = System.currentTimeMillis()
            val maxAgeMs = 7 * 24 * 3600_000L
            val survivors = ArrayList<File>(files.size)
            for (f in files) {
                if (!f.isFile) continue
                if (f.name.endsWith(".part") || f.name.endsWith(".tmp")) {
                    if (now - f.lastModified() > 60_000L) f.delete()
                    continue
                }
                if (now - f.lastModified() > maxAgeMs) {
                    f.delete()
                } else {
                    survivors.add(f)
                }
            }
            if (survivors.size > 100) {
                survivors.sortBy { it.lastModified() }
                for (i in 0 until (survivors.size - 100)) {
                    survivors[i].delete()
                }
            }
        } catch (_: Throwable) {}
    }

    private fun loadMediaFile(
        context: Context,
        store: NotificationStore,
        rawUrl: String,
        deadlineMs: Long = Long.MAX_VALUE,
    ): File? {
        val url = resolveUrl(store, rawUrl) ?: return null
        if (!url.startsWith("http://") && !url.startsWith("https://")) return null
        val dir = File(context.cacheDir, "notif_media").apply { mkdirs() }
        val key = sha1(stableCacheKeyUrl(url))
        val jpgFile = File(dir, "$key.jpg")
        if (jpgFile.exists() && jpgFile.length() > 0 && System.currentTimeMillis() - jpgFile.lastModified() < 7 * 24 * 3600_000L) {
            return jpgFile
        }
        val uid = UUID.randomUUID().toString()
        val rawTmp = File(dir, "$key.$uid.raw.tmp")
        if (!downloadToCacheFile(store, url, rawTmp, pruneDir = dir, deadlineMs = deadlineMs)) return null
        val bmp = decodeSampled(rawTmp, MAX_MEDIA_SIDE)
        rawTmp.delete()
        if (bmp == null) return null
        val outTmp = File(dir, "$key.$uid.jpg.tmp")
        return try {
            FileOutputStream(outTmp).use { out ->
                bmp.compress(Bitmap.CompressFormat.JPEG, 85, out)
            }
            bmp.recycle()
            if (outTmp.renameTo(jpgFile)) {
                jpgFile
            } else {
                if (jpgFile.exists()) jpgFile.delete()
                if (outTmp.renameTo(jpgFile)) jpgFile else {
                    outTmp.delete()
                    null
                }
            }
        } catch (_: Throwable) {
            bmp.recycle()
            outTmp.delete()
            null
        }
    }

    private fun loadCached(
        context: Context,
        store: NotificationStore,
        url: String,
        deadlineMs: Long = Long.MAX_VALUE,
    ): Bitmap? {
        val dir = File(context.cacheDir, "notif_avatars").apply { mkdirs() }
        val file = File(dir, sha1(stableCacheKeyUrl(url)) + ".img")
        if (file.exists() && file.length() > 0 && System.currentTimeMillis() - file.lastModified() < 7 * 24 * 3600_000L) {
            decodeSampled(file)?.let { return it }
        }
        if (!downloadToCacheFile(store, url, file, pruneDir = dir, deadlineMs = deadlineMs)) return null
        return decodeSampled(file)
    }

    private fun decodeSampled(file: File, targetSize: Int = AVATAR_SIZE): Bitmap? {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(file.path, bounds)
        if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null
        var sample = 1
        while (
            bounds.outWidth / (sample * 2) > 0 &&
            bounds.outHeight / (sample * 2) > 0 &&
            (bounds.outWidth / (sample * 2) >= targetSize || bounds.outHeight / (sample * 2) >= targetSize)
        ) {
            sample *= 2
        }
        val decoded = BitmapFactory.decodeFile(file.path, BitmapFactory.Options().apply { inSampleSize = sample })
            ?: return null
        return applyExifOrientation(file, decoded)
    }

    private fun applyExifOrientation(file: File, bitmap: Bitmap): Bitmap {
        val orientation = try {
            ExifInterface(file.path).getAttributeInt(
                ExifInterface.TAG_ORIENTATION,
                ExifInterface.ORIENTATION_NORMAL,
            )
        } catch (_: Throwable) {
            return bitmap
        }
        val matrix = Matrix()
        when (orientation) {
            ExifInterface.ORIENTATION_ROTATE_90 -> matrix.postRotate(90f)
            ExifInterface.ORIENTATION_ROTATE_180 -> matrix.postRotate(180f)
            ExifInterface.ORIENTATION_ROTATE_270 -> matrix.postRotate(270f)
            ExifInterface.ORIENTATION_FLIP_HORIZONTAL -> matrix.postScale(-1f, 1f)
            ExifInterface.ORIENTATION_FLIP_VERTICAL -> matrix.postScale(1f, -1f)
            ExifInterface.ORIENTATION_TRANSPOSE -> {
                matrix.postRotate(90f)
                matrix.postScale(-1f, 1f)
            }
            ExifInterface.ORIENTATION_TRANSVERSE -> {
                matrix.postRotate(270f)
                matrix.postScale(-1f, 1f)
            }
            else -> return bitmap
        }
        return try {
            val rotated = Bitmap.createBitmap(bitmap, 0, 0, bitmap.width, bitmap.height, matrix, true)
            if (rotated != bitmap) bitmap.recycle()
            rotated
        } catch (_: Throwable) {
            bitmap
        }
    }

    private fun circle(src: Bitmap, acrop: AvatarCrop? = null): Bitmap {
        val size = AVATAR_SIZE
        val out = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(out)
        val paint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
        canvas.drawOval(RectF(0f, 0f, size.toFloat(), size.toFloat()), paint)
        paint.xfermode = PorterDuffXfermode(PorterDuff.Mode.SRC_IN)
        val srcRect = if (acrop != null) {
            val left = (acrop.x * src.width).toInt().coerceIn(0, (src.width - 1).coerceAtLeast(0))
            val top = (acrop.y * src.height).toInt().coerceIn(0, (src.height - 1).coerceAtLeast(0))
            val right = ((acrop.x + acrop.w) * src.width).toInt().coerceIn(left + 1, src.width)
            val bottom = ((acrop.y + acrop.h) * src.height).toInt().coerceIn(top + 1, src.height)
            Rect(left, top, right, bottom)
        } else {
            val side = minOf(src.width, src.height)
            val left = (src.width - side) / 2
            val top = (src.height - side) / 2
            Rect(left, top, left + side, top + side)
        }
        canvas.drawBitmap(src, srcRect, Rect(0, 0, size, size), paint)
        if (!src.isRecycled) src.recycle()
        return out
    }

    private val palette = intArrayOf(
        0xFFE57373.toInt(), 0xFFF06292.toInt(), 0xFFBA68C8.toInt(), 0xFF7986CB.toInt(),
        0xFF4FC3F7.toInt(), 0xFF4DB6AC.toInt(), 0xFF81C784.toInt(), 0xFFFFB74D.toInt(),
    )

    private fun initials(name: String, seed: String): Bitmap {
        val size = AVATAR_SIZE
        val out = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(out)
        val bg = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = palette[(seed.hashCode() and 0x7fffffff) % palette.size] }
        canvas.drawOval(RectF(0f, 0f, size.toFloat(), size.toFloat()), bg)
        val letters = name.trim().split(Regex("\\s+")).filter { it.isNotEmpty() }
            .take(2).joinToString("") { it.substring(0, 1).uppercase() }.ifEmpty { "T" }
        val textPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.WHITE
            textSize = size * if (letters.length > 1) 0.36f else 0.44f
            textAlign = Paint.Align.CENTER
            isFakeBoldText = true
        }
        val y = size / 2f - (textPaint.descent() + textPaint.ascent()) / 2f
        canvas.drawText(letters, size / 2f, y, textPaint)
        return out
    }

    private fun sha1(s: String): String =
        MessageDigest.getInstance("SHA-1").digest(s.toByteArray()).joinToString("") { "%02x".format(it) }
}
