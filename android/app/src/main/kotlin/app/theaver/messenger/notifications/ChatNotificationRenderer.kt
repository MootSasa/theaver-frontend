package app.theaver.messenger.notifications

import android.annotation.SuppressLint
import android.app.ActivityManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.PorterDuff
import android.graphics.PorterDuffXfermode
import android.graphics.Rect
import android.graphics.RectF
import android.os.Build
import android.os.Looper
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
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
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
    private const val ACCENT = 0xFF5B7FFF.toInt()

    const val ACTION_REPLY = "app.theaver.messenger.notifications.REPLY"
    const val ACTION_MARK_READ = "app.theaver.messenger.notifications.MARK_READ"
    const val EXTRA_CHAT_ID = "chat_id"
    const val KEY_REPLY_TEXT = "reply_text"
    const val EXTRA_TAP_PAYLOAD = "theaver_notification_payload"

    private val executor = Executors.newSingleThreadExecutor()

    fun tagFor(chatId: String) = "chat_$chatId"

    // ======================= Entry points =======================

    /**
     * Handles an FCM/HMS data push. Returns true if the message type is owned by the
     * native renderer (it must then not be rendered again by Flutter).
     */
    fun handlePush(context: Context, data: Map<String, String>): Boolean {
        return when (data["type"]) {
            "new_message" -> {
                if (data["message_type"] == "call") return true
                runBlockingIfPossible { show(context, data, fromPush = true) }
                true
            }
            "read_status_updated" -> {
                val chatId = data["chat_id"].orEmpty()
                if (chatId.isNotEmpty()) cancelChat(context, chatId)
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

    /**
     * Runs [block] on the current thread when it is a worker thread (FCM/HMS services
     * deliver on a background thread and the process may die right after return);
     * on the main thread it hands off to the executor and waits briefly.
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
            latch.await(8, TimeUnit.SECONDS)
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
            val chatId = data["chat_id"].orEmpty()
            if (chatId.isEmpty()) return

            val senderId = data["sender_id"].orEmpty()
            if (senderId.isNotEmpty() && senderId == store.userId) return

            if (fromPush &&
                data["is_test"] != "true" &&
                chatId != "0" &&
                store.appInForeground &&
                isProcessForeground()
            ) {
                // The app renders foreground notifications from the WebSocket itself.
                if (!store.foregroundNotificationsEnabled || store.activeChatIds.contains(chatId)) return
            }

            val isEn = isEnglish(data, store)
            val messageId = data["id"] ?: data["message_id"] ?: ""
            val text = data["message_text"]?.takeIf { it.isNotBlank() }
                ?: if (isEn) "New message" else "Новое сообщение"
            if (messageId.isNotEmpty()) {
                if (store.checkAndMarkShown("msg:$chatId:$messageId")) return
            } else if (store.checkAndMarkShown("msg:$chatId:t:${text.hashCode()}")) {
                return
            }

            val chatType = data["chat_type"].orEmpty()
            val isChannel = chatType == "channel" || data["is_channel"] == "true"
            val isGroup = !isChannel && (data["is_group"] == "true" || chatType == "group" || chatType == "supergroup")
            val chatName = data["chat_name"]?.takeIf { it.isNotBlank() } ?: data["sender_name"] ?: "Theaver"
            val senderName = data["sender_name"].orEmpty()

            // Avatars may be missing in one of the sources (WebSocket / FCM / HMS):
            // remember the last known ones so every notification shows an avatar.
            val senderAvatarFromData = data["sender_avatar_url"].orEmpty()
            val chatAvatarUrl = data["avatar_url"].orEmpty()
                .ifEmpty { if (!isGroup && !isChannel) senderAvatarFromData else "" }
                .ifEmpty { store.knownAvatar("chat:$chatId") }
            if (chatAvatarUrl.isNotEmpty()) store.rememberAvatar("chat:$chatId", chatAvatarUrl)
            val senderAvatarUrl = if (isGroup) {
                senderAvatarFromData.ifEmpty { if (senderId.isNotEmpty()) store.knownAvatar("user:$senderId") else "" }
            } else {
                chatAvatarUrl
            }
            if (senderId.isNotEmpty() && senderAvatarUrl.isNotEmpty()) store.rememberAvatar("user:$senderId", senderAvatarUrl)
            val resolved = if (chatAvatarUrl == data["avatar_url"]) data else HashMap(data).apply { put("avatar_url", chatAvatarUrl) }
            val mediaUrl = if (data["preview_hidden"] == "true") "" else data["media_url"].orEmpty()

            store.saveChatMeta(chatId, resolved)
            val history = store.appendHistory(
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
            post(context, store, resolved, chatId, chatName, isGroup, isChannel, history, silentUpdate = false)
        } catch (e: Throwable) {
            Log.e(TAG, "show failed", e)
        }
    }

    /** Re-renders the chat after an inline reply (adds "Вы: …" / "You: …" without alerting). */
    fun appendOwnReply(context: Context, chatId: String, text: String) {
        try {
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
            post(context, store, meta, chatId, chatName, isGroup, isChannel, history, silentUpdate = true)
        } catch (e: Throwable) {
            Log.e(TAG, "appendOwnReply failed", e)
        }
    }

    private fun handleMessagesDeleted(context: Context, chatId: String, ids: Set<String>) {
        try {
            val store = NotificationStore(context)
            val remaining = store.removeMessages(chatId, ids) ?: return
            val meta = store.readChatMeta(chatId)
            val isEn = isEnglish(meta, store)
            if (remaining.isEmpty()) {
                NotificationManagerCompat.from(context).cancel(tagFor(chatId), 0)
                updateSummary(context, store, isEn)
                return
            }
            if (meta == null) return
            val chatType = meta["chat_type"].orEmpty()
            val isChannel = chatType == "channel" || meta["is_channel"] == "true"
            val isGroup = !isChannel && (meta["is_group"] == "true" || chatType == "group" || chatType == "supergroup")
            val chatName = meta["chat_name"]?.takeIf { it.isNotBlank() } ?: "Theaver"
            post(context, store, meta, chatId, chatName, isGroup, isChannel, remaining, silentUpdate = true)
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
            post(context, store, meta, chatId, chatName, isGroup, isChannel, updated, silentUpdate = true)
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
    ) {
        val isEn = isEnglish(data, store)
        val nm = NotificationManagerCompat.from(context)
        val channelId = resolveChannel(context, data, chatId, isGroup, isChannel)

        val chatAvatar = loadAvatar(context, store, data["avatar_url"].orEmpty(), chatName, chatId)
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
                    IconCompat.createWithBitmap(loadAvatar(context, store, e.avatarUrl, name, key))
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
                    loadMediaFile(context, store, e.mediaUrl)?.let { file ->
                        val uri = FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", file)
                        msg.setData("image/jpeg", uri)
                    }
                } catch (_: Throwable) {}
            }
            style.addMessage(msg)
        }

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

        val throttled = !silentUpdate &&
            data["is_mention"] != "true" &&
            data["is_test"] != "true" &&
            store.shouldThrottleAlert(chatId)
        val isSilentMessage = silentUpdate || data["silent"] == "true" || throttled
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
            .setNumber(history.count { !it.isOwn })
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .setContentIntent(tapIntent(context, chatId, tapPayload))
            .setDeleteIntent(actionIntent(context, NotificationActionReceiver.ACTION_DISMISSED, chatId, mutable = false))

        if (!isChannel) {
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

        try {
            nm.notify(tagFor(chatId), 0, builder.build())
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
        val inbox = NotificationCompat.InboxStyle()
        var total = 0
        chats.take(6).forEach { chatId ->
            val h = store.readHistory(chatId)
            total += h.count { !it.isOwn }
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
        ensureBaseChannel(context, CHANNEL_PRIVATE)
        val summary = NotificationCompat.Builder(context, CHANNEL_PRIVATE)
            .setSmallIcon(R.drawable.ic_notification)
            .setColor(ACCENT)
            .setContentTitle("Theaver")
            .setContentText(summaryText)
            .setStyle(inbox)
            .setNumber(total)
            .setGroup(GROUP_KEY)
            .setGroupSummary(true)
            .setGroupAlertBehavior(NotificationCompat.GROUP_ALERT_CHILDREN)
            .setOnlyAlertOnce(true)
            .setSilent(true)
            .setAutoCancel(true)
            .build()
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

    fun cancelChat(context: Context, chatId: String) {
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
        updateSummary(context, store)
    }

    fun cancelAll(context: Context) {
        val store = NotificationStore(context)
        val nm = NotificationManagerCompat.from(context)
        store.activeNotificationChats.forEach { tag ->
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
                            ch == CHANNEL_PRIVATE || ch == CHANNEL_GROUP || ch == CHANNEL_CHANNELS ||
                                ch == CHANNEL_MENTIONS || ch == CHANNEL_SILENT || ch.startsWith("chat_")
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
        put("type", "new_message")
        put("chat_id", chatId)
        put("chat_name", chatName)
        put("is_group", isGroup)
        put("is_channel", isChannel)
        put("chat_type", if (isChannel) "channel" else if (isGroup) "group" else "private")
        data["avatar_url"]?.takeIf { it.isNotEmpty() }?.let { put("avatar_url", it) }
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
    private const val CHANNEL_SILENT = "messages_silent"
    private const val CHANNEL_APP_UPDATES = "app_updates"
    private const val APP_UPDATE_TAG = "app_update"
    private const val APP_UPDATE_ID = 9402

    @SuppressLint("MissingPermission")
    private fun showAppUpdate(context: Context, data: Map<String, String>, fromPush: Boolean) {
        try {
            val latestBuild = data["latest_build"]?.trim()?.toIntOrNull() ?: 0
            val store = NotificationStore(context)

            // Guard against stale pushes or older notifications after the user already updated.
            val rawLocal = store.appBuild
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
            } catch (_: SecurityException) {
            }
        } catch (e: Throwable) {
            Log.e(TAG, "showAppUpdate failed", e)
        }
    }

    private fun resolveChannel(
        context: Context,
        data: Map<String, String>,
        chatId: String,
        isGroup: Boolean,
        isChannel: Boolean,
    ): String {
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        fun exists(id: String) = Build.VERSION.SDK_INT < Build.VERSION_CODES.O || nm.getNotificationChannel(id) != null

        // Sender-silent broadcasts always route to CHANNEL_SILENT, overriding per-chat channels.
        if (data["silent"] == "true") {
            ensureBaseChannel(context, CHANNEL_SILENT)
            return CHANNEL_SILENT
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
        val base = when {
            data["sound"] == "none" -> CHANNEL_SILENT
            data["is_mention"] == "true" -> CHANNEL_MENTIONS
            isChannel -> CHANNEL_CHANNELS
            isGroup -> CHANNEL_GROUP
            else -> CHANNEL_PRIVATE
        }
        ensureBaseChannel(context, base)
        return base
    }

    /** Creates a base channel if Flutter has not created it yet (cold start from push). */
    private fun ensureBaseChannel(context: Context, id: String) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (nm.getNotificationChannel(id) != null) return
        val (name, importance) = when (id) {
            CHANNEL_GROUP -> "Групповые чаты" to NotificationManager.IMPORTANCE_HIGH
            CHANNEL_CHANNELS -> "Каналы" to NotificationManager.IMPORTANCE_DEFAULT
            CHANNEL_MENTIONS -> "Упоминания" to NotificationManager.IMPORTANCE_HIGH
            CHANNEL_SILENT -> "Беззвучные сообщения" to NotificationManager.IMPORTANCE_HIGH
            CHANNEL_APP_UPDATES -> "Обновления приложения" to NotificationManager.IMPORTANCE_HIGH
            else -> "Личные чаты" to NotificationManager.IMPORTANCE_HIGH
        }
        val channel = NotificationChannel(id, name, importance)
        if (id == CHANNEL_SILENT) {
            channel.setSound(null, null)
            channel.enableVibration(false)
        }
        nm.createNotificationChannel(channel)
    }

    // ======================= Avatars =======================

    private const val AVATAR_SIZE = 192

    /** Loads (or generates) a circular avatar bitmap. Never throws. */
    internal fun loadAvatar(context: Context, store: NotificationStore, rawUrl: String, name: String, seed: String): Bitmap {
        val url = resolveUrl(store, rawUrl)
        if (url != null) {
            try {
                val bitmap = if (url.startsWith("data:")) {
                    val comma = url.indexOf(',')
                    val bytes = Base64.decode(url.substring(comma + 1), Base64.DEFAULT)
                    BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
                } else {
                    loadCached(context, store, url)
                }
                if (bitmap != null) return circle(bitmap)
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
        val targetHost = try {
            URL(targetUrl).host.lowercase()
        } catch (_: Throwable) {
            return false
        }
        if (targetHost.isEmpty()) return false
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
    ): Boolean {
        var currentUrl = url
        var finalConn: HttpURLConnection? = null
        try {
            for (hop in 0..2) {
                if (!currentUrl.startsWith("http://") && !currentUrl.startsWith("https://")) {
                    return false
                }
                val c = (URL(currentUrl).openConnection() as HttpURLConnection).apply {
                    connectTimeout = 4000
                    readTimeout = 4000
                    instanceFollowRedirects = false
                    if (isOwnHost(store, currentUrl) &&
                        !currentUrl.contains("X-Amz-Signature", ignoreCase = true) &&
                        store.authToken.isNotBlank()
                    ) {
                        setRequestProperty("Authorization", "Bearer ${store.authToken}")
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
                val tmp = File(targetFile.parentFile, "${targetFile.name}.${Thread.currentThread().id}.part")
                var total = 0L
                val buf = ByteArray(16 * 1024)
                var ok = true
                conn.inputStream.use { input ->
                    FileOutputStream(tmp).use { output ->
                        while (true) {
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
                if (targetFile.exists()) targetFile.delete()
                if (!tmp.renameTo(targetFile)) {
                    tmp.delete()
                    return false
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

    private fun loadMediaFile(context: Context, store: NotificationStore, rawUrl: String): File? {
        val url = resolveUrl(store, rawUrl) ?: return null
        if (!url.startsWith("http://") && !url.startsWith("https://")) return null
        val dir = File(context.cacheDir, "notif_media").apply { mkdirs() }
        val key = sha1(stableCacheKeyUrl(url))
        val jpgFile = File(dir, "$key.jpg")
        if (jpgFile.exists() && jpgFile.length() > 0 && System.currentTimeMillis() - jpgFile.lastModified() < 7 * 24 * 3600_000L) {
            return jpgFile
        }
        val rawTmp = File(dir, "$key.raw.tmp")
        if (!downloadToCacheFile(store, url, rawTmp, pruneDir = dir)) return null
        val bmp = decodeSampled(rawTmp, MAX_MEDIA_SIDE)
        rawTmp.delete()
        if (bmp == null) return null
        val outTmp = File(dir, "$key.jpg.tmp")
        return try {
            FileOutputStream(outTmp).use { out ->
                bmp.compress(Bitmap.CompressFormat.JPEG, 85, out)
            }
            bmp.recycle()
            if (jpgFile.exists()) jpgFile.delete()
            if (outTmp.renameTo(jpgFile)) jpgFile else {
                outTmp.delete()
                null
            }
        } catch (_: Throwable) {
            bmp.recycle()
            outTmp.delete()
            null
        }
    }

    private fun loadCached(context: Context, store: NotificationStore, url: String): Bitmap? {
        val dir = File(context.cacheDir, "notif_avatars").apply { mkdirs() }
        val file = File(dir, sha1(stableCacheKeyUrl(url)) + ".img")
        if (file.exists() && file.length() > 0 && System.currentTimeMillis() - file.lastModified() < 7 * 24 * 3600_000L) {
            decodeSampled(file)?.let { return it }
        }
        if (!downloadToCacheFile(store, url, file, pruneDir = dir)) return null
        return decodeSampled(file)
    }

    private fun decodeSampled(file: File, targetSize: Int = AVATAR_SIZE): Bitmap? {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(file.path, bounds)
        if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null
        var sample = 1
        while (bounds.outWidth / (sample * 2) >= targetSize && bounds.outHeight / (sample * 2) >= targetSize) sample *= 2
        return BitmapFactory.decodeFile(file.path, BitmapFactory.Options().apply { inSampleSize = sample })
    }

    private fun circle(src: Bitmap): Bitmap {
        val size = AVATAR_SIZE
        val out = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(out)
        val paint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
        canvas.drawOval(RectF(0f, 0f, size.toFloat(), size.toFloat()), paint)
        paint.xfermode = PorterDuffXfermode(PorterDuff.Mode.SRC_IN)
        val side = minOf(src.width, src.height)
        val left = (src.width - side) / 2
        val top = (src.height - side) / 2
        canvas.drawBitmap(src, Rect(left, top, left + side, top + side), Rect(0, 0, size, size), paint)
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
