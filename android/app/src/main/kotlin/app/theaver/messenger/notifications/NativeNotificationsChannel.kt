package app.theaver.messenger.notifications

import android.content.Context
import android.content.Intent
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Flutter <-> native bridge for chat notifications
 * (channel "app.theaver.messenger/native_notifications").
 *
 * Dart -> native:
 *  - configure {base_url, storage_url, token, user_id}
 *  - setState {foreground, active_chat_ids, foreground_enabled}
 *  - showChatNotification {…push-style payload…}
 *  - cancelChat {chat_id}, cancelAll
 *  - getInitialTap -> JSON payload of the notification that launched the app (or null)
 *  - openAutoStartSettings -> opens Huawei/Honor "App launch" settings
 * Native -> Dart:
 *  - onNotificationTap {payload}
 */
object NativeNotificationsChannel {
    private const val CHANNEL = "app.theaver.messenger/native_notifications"

    private var channel: MethodChannel? = null
    private var appContextRef: Context? = null
    private var pendingTapPayload: String? = null
    private val tapLock = Any()
    private val main = Handler(Looper.getMainLooper())

    fun detach() {
        channel?.setMethodCallHandler(null)
        channel = null
    }

    fun register(engine: FlutterEngine, context: Context) {
        val appContext = context.applicationContext
        appContextRef = appContext
        try {
            CallNotificationRenderer.ensureChannels(appContext)
        } catch (_: Throwable) {}
        val ch = MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)
        channel = ch
        ch.setMethodCallHandler { call, result ->
            val store = NotificationStore(appContext)
            when (call.method) {
                "configure" -> {
                    val rawAcctTokens = call.argument<Map<*, *>>("account_tokens")
                    val parsedAcctTokens = rawAcctTokens?.let { m ->
                        val out = HashMap<String, String>(m.size)
                        m.forEach { (k, v) ->
                            if (k != null && v != null) out[k.toString()] = v.toString()
                        }
                        out
                    }
                    val localeChanged = store.configure(
                        baseUrl = call.argument<String>("base_url"),
                        storageUrl = call.argument<String>("storage_url"),
                        token = call.argument<String>("token") ?: "",
                        userId = call.argument<String>("user_id") ?: "",
                        deviceId = call.argument<String>("device_id"),
                        locale = call.argument<String>("locale"),
                        appBuild = call.argument<Number>("app_build")?.toInt() ?: 0,
                        badgeEnabled = call.argument<Boolean>("badge_enabled"),
                        accountTokens = parsedAcctTokens,
                        clearSession = call.argument<Boolean>("clear_session") ?: false,
                    )
                    if (localeChanged) {
                        try {
                            CallNotificationRenderer.ensureChannels(appContext)
                            ChatNotificationRenderer.refreshLocalizedChannelNames(appContext)
                        } catch (_: Throwable) {}
                    }
                    result.success(null)
                }
                "checkAndMarkDedup" -> {
                    val key = call.argument<String>("key").orEmpty()
                    val skipCheck = call.argument<Boolean>("skip_check") ?: false
                    if (key.isEmpty()) {
                        result.success(false)
                    } else {
                        result.success(store.checkAndMarkShown(key, skipCheck = skipCheck))
                    }
                }
                "isDedupShown" -> {
                    val key = call.argument<String>("key").orEmpty()
                    result.success(if (key.isEmpty()) false else store.isShown(key))
                }
                "showAppUpdateNotification" -> {
                    val args = call.arguments as? Map<*, *>
                    if (args == null) {
                        result.success(false)
                    } else {
                        val data = HashMap<String, String>()
                        args.forEach { (k, v) -> if (k != null && v != null) data[k.toString()] = v.toString() }
                        ChatNotificationRenderer.showAppUpdateFromApp(appContext, data)
                        result.success(true)
                    }
                }
                "setState" -> {
                    val prevBadgeEnabled = store.badgeEnabled
                    val prevRepeatMinutes = store.repeatIntervalMinutes
                    store.appInForeground = call.argument<Boolean>("foreground") ?: false
                    store.foregroundNotificationsEnabled = call.argument<Boolean>("foreground_enabled") ?: true
                    store.activeChatIds = (call.argument<List<String>>("active_chat_ids") ?: emptyList()).toSet()
                    call.argument<Boolean>("badge_enabled")?.let { store.badgeEnabled = it }
                    call.argument<String>("badge_mode")?.let { store.badgeMode = it }
                    call.argument<Number>("repeat_notifications")?.toInt()?.let { store.repeatIntervalMinutes = it }

                    if (prevRepeatMinutes > 0 && store.repeatIntervalMinutes <= 0) {
                        NotificationRepeatScheduler.cancelAll(appContext, store.activeNotificationChats)
                    }
                    if (prevBadgeEnabled != store.badgeEnabled) {
                        ChatNotificationRenderer.onBadgeSettingChanged(appContext, store.badgeEnabled)
                    }
                    result.success(null)
                }
                "setBadgeCount" -> {
                    val count = (call.argument<Number>("count")?.toInt() ?: 0).coerceAtLeast(0)
                    ChatNotificationRenderer.applyBadgeCountFromApp(appContext, count)
                    result.success(null)
                }
                "pruneNotificationChannels" -> {
                    ChatNotificationRenderer.pruneUnusedDynamicChannels(appContext)
                    result.success(null)
                }
                "showChatNotification" -> {
                    val args = call.arguments as? Map<*, *>
                    val enabled = try {
                        androidx.core.app.NotificationManagerCompat.from(appContext).areNotificationsEnabled()
                    } catch (_: Throwable) {
                        true
                    }
                    if (args == null || !enabled) {
                        result.success(false)
                    } else {
                        val data = HashMap<String, String>()
                        args.forEach { (k, v) -> if (k != null && v != null) data[k.toString()] = v.toString() }
                        ChatNotificationRenderer.showFromApp(appContext, data)
                        result.success(true)
                    }
                }
                "showIncomingCall" -> {
                    val args = call.arguments as? Map<*, *>
                    if (args == null) {
                        result.success(false)
                    } else {
                        val data = HashMap<String, String>()
                        args.forEach { (k, v) -> if (k != null && v != null) data[k.toString()] = v.toString() }
                        CallNotificationRenderer.showFromApp(appContext, data)
                        result.success(true)
                    }
                }
                "cancelCall" -> {
                    val callId = call.argument<String>("call_id").orEmpty()
                    val chatId = call.argument<String>("chat_id").orEmpty()
                    CallNotificationRenderer.cancelCall(appContext, callId, chatId)
                    result.success(null)
                }
                "cancelChat" -> {
                    val slotKey = call.argument<String>("slot_key").orEmpty()
                    val chatId = call.argument<String>("chat_id").orEmpty()
                    val topicId = call.argument<String>("topic_id").orEmpty().ifEmpty { null }
                    if (slotKey.isNotEmpty()) {
                        ChatNotificationRenderer.cancelSlot(appContext, slotKey)
                    } else if (chatId.isNotEmpty()) {
                        ChatNotificationRenderer.cancelChat(appContext, chatId, topicId = topicId)
                    }
                    result.success(null)
                }
                "cancelAll" -> {
                    ChatNotificationRenderer.cancelAll(appContext)
                    CallNotificationRenderer.cancelCall(appContext, "", "")
                    result.success(null)
                }
                "onMessageDeleted" -> {
                    val chatId = call.argument<String>("chat_id").orEmpty()
                    val ids = (call.argument<List<*>>("message_ids") ?: emptyList<Any>())
                        .mapNotNull { it?.toString()?.trim()?.takeIf(String::isNotEmpty) }
                        .toSet()
                    if (chatId.isNotEmpty() && ids.isNotEmpty()) {
                        ChatNotificationRenderer.onMessagesDeletedFromApp(appContext, chatId, ids)
                    }
                    result.success(null)
                }
                "onMessageEdited" -> {
                    val chatId = call.argument<String>("chat_id").orEmpty()
                    val messageId = call.argument<String>("message_id").orEmpty()
                    val newText = call.argument<String>("message_text").orEmpty()
                    val previewHidden = call.argument<Boolean>("preview_hidden") ?: false
                    if (chatId.isNotEmpty() && messageId.isNotEmpty()) {
                        ChatNotificationRenderer.onMessageEditedFromApp(appContext, chatId, messageId, newText, previewHidden)
                    }
                    result.success(null)
                }
                "getInitialTap" -> {
                    val consumed = synchronized(tapLock) {
                        val p = pendingTapPayload
                        pendingTapPayload = null
                        p
                    }
                    result.success(consumed)
                }
                "openAutoStartSettings" -> result.success(AutoStartSettings.open(appContext))
                else -> result.notImplemented()
            }
        }
    }

    /** Forwards a high-priority push payload to Dart while the engine is alive in foreground. */
    fun forwardPushToDart(data: Map<String, String>): Boolean {
        val ch = channel ?: return false
        main.post {
            try {
                ch.invokeMethod("onNativePushEvent", HashMap(data))
            } catch (_: Throwable) {}
        }
        return true
    }

    /** Notifies Dart when a chat notification is dismissed or marked read from the shade. */
    fun notifyChatDismissed(
        chatId: String,
        markedRead: Boolean = false,
        remainingUnread: Int? = null,
    ) {
        val ch = channel ?: return
        if (chatId.isEmpty()) return
        val args = HashMap<String, Any>()
        args["chat_id"] = chatId
        if (markedRead) args["marked_read"] = true
        if (remainingUnread != null) args["remaining_unread"] = remainingUnread
        main.post {
            try {
                ch.invokeMethod("onChatDismissed", args)
            } catch (_: Throwable) {}
        }
    }

    /** Called by MainActivity for launch / new intents. */
    fun handleIntent(intent: Intent?, context: Context? = null) {
        if (intent == null) return
        if ((intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY) != 0) return
        val ctx = context?.applicationContext ?: appContextRef
        val payload = intent.getStringExtra(ChatNotificationRenderer.EXTRA_TAP_PAYLOAD)?.also {
            intent.removeExtra(ChatNotificationRenderer.EXTRA_TAP_PAYLOAD)
            if (intent.action == "app.theaver.messenger.OPEN_ACTIVE_CALL") {
                intent.action = null
            }
        } ?: if (intent.action == "app.theaver.messenger.OPEN_ACTIVE_CALL") {
            intent.action = null
            """{"type":"active_call","action":"open_active_call"}"""
        } else {
            null
        } ?: extractHmsTapPayload(intent) ?: extractLegacyFcmTapPayload(intent) ?: return
        if (ctx != null) {
            try {
                val obj = JSONObject(payload)
                val type = obj.optString("type")
                if (type == "incoming_call" && obj.optString("action") == "accept_call") {
                    CallNotificationRenderer.cancelCall(
                        ctx,
                        obj.optString("call_id"),
                        obj.optString("chat_id"),
                        clearLockScreenWakeup = false,
                    )
                } else if (type != "incoming_call" && type != "app_update" && type != "active_call") {
                    // Android setAutoCancel(true) does NOT fire deleteIntent on tap; clear the
                    // tapped slot immediately so stale history never resurrects on the next push.
                    val tappedSlot = obj.optString("slot_key").trim()
                    val tappedChat = obj.optString("chat_id").trim()
                    val tappedTopic = obj.optString("topic_id").trim().ifEmpty { null }
                    val tappedTargetUser = obj.optString("target_user_id").trim().ifEmpty { null }
                    if (tappedSlot.isNotEmpty()) {
                        ChatNotificationRenderer.cancelSlot(ctx, tappedSlot)
                    } else if (tappedChat.isNotEmpty()) {
                        ChatNotificationRenderer.cancelChat(ctx, tappedChat, topicId = tappedTopic, targetUserId = tappedTargetUser)
                    }
                }
            } catch (_: Throwable) {}
        }
        val ch = channel
        synchronized(tapLock) {
            pendingTapPayload = payload
        }
        if (ch == null) {
            return
        }
        main.post {
            // If Dart already consumed the launch tap via getInitialTap, skip duplicate delivery.
            val stillPending = synchronized(tapLock) { pendingTapPayload == payload }
            if (!stillPending) return@post
            ch.invokeMethod("onNotificationTap", mapOf("payload" to payload), object : MethodChannel.Result {
                override fun success(result: Any?) {
                    if (result == true) {
                        synchronized(tapLock) {
                            if (pendingTapPayload == payload) pendingTapPayload = null
                        }
                    }
                }
                override fun error(code: String, msg: String?, details: Any?) {}
                override fun notImplemented() {}
            })
        }
    }

    private fun extractHmsTapPayload(intent: Intent): String? {
        val extras = intent.extras ?: return null
        val candidateRaw: String? = try {
            com.huawei.hms.push.RemoteMessage(extras).data?.trim()?.takeIf { it.isNotEmpty() }
        } catch (_: Throwable) {
            null
        } ?: extras.getString("data")?.trim()?.takeIf { it.isNotEmpty() }
            ?: extras.getString("msg_data")?.trim()?.takeIf { it.isNotEmpty() }

        if (candidateRaw == null || !candidateRaw.startsWith("{")) return null
        return try {
            val obj = JSONObject(candidateRaw)
            val msgType = obj.optString("type")
            val hasChatId = obj.has("chat_id") && !obj.isNull("chat_id") && obj.optString("chat_id").isNotEmpty()
            val isSupportedType = msgType == "new_message" ||
                msgType == "reaction" ||
                msgType == "security_alert" ||
                msgType == "scheduled_reminder" ||
                msgType == "join_request" ||
                msgType == "chat_invite" ||
                msgType == "contact_added" ||
                msgType == "channel_live_started" ||
                msgType == "app_update" ||
                msgType == "incoming_call"
            if (!hasChatId && !isSupportedType) return null
            intent.removeExtra("data")
            intent.removeExtra("msg_data")
            intent.removeExtra("msg_id")
            intent.removeExtra("hms_push_data")
            candidateRaw
        } catch (_: Throwable) {
            null
        }
    }

    /** Fallback for OS-rendered FCM notifications carrying flat string extras (e.g. legacy push_render='os'). */
    private fun extractLegacyFcmTapPayload(intent: Intent): String? {
        val extras = intent.extras ?: return null
        val msgType = extras.getString("type")?.trim().orEmpty()
        val chatId = extras.getString("chat_id")?.trim().orEmpty()
        val hasGoogleMsgId = extras.containsKey("google.message_id") || extras.containsKey("gcm.message_id")
        val isSupportedType = msgType == "new_message" ||
            msgType == "reaction" ||
            msgType == "security_alert" ||
            msgType == "scheduled_reminder" ||
            msgType == "join_request" ||
            msgType == "chat_invite" ||
            msgType == "contact_added" ||
            msgType == "channel_live_started" ||
            msgType == "app_update" ||
            msgType == "incoming_call"
        if (!hasGoogleMsgId || (!isSupportedType && chatId.isEmpty())) return null
        return try {
            val obj = JSONObject()
            val keysToCopy = listOf(
                "type", "chat_id", "chat_name", "chat_type", "is_group", "is_channel",
                "sender_id", "sender_name", "message_id", "id", "call_id", "topic_id",
                "thread_root_message_id", "action", "latest_version", "latest_build",
                "download_url", "is_force",
            )
            for (k in keysToCopy) {
                val v = extras.getString(k)
                if (!v.isNullOrEmpty()) {
                    obj.put(k, v)
                    intent.removeExtra(k)
                }
            }
            intent.removeExtra("google.message_id")
            intent.removeExtra("gcm.message_id")
            if (obj.length() > 0) obj.toString() else null
        } catch (_: Throwable) {
            null
        }
    }

    fun dispatchTapWithFallback(
        payload: String,
        timeoutMs: Long = 1500L,
        onHandled: () -> Unit = {},
        onUnhandled: () -> Unit,
    ) {
        val ch = channel
        if (payload.isEmpty() || ch == null || !ChatNotificationRenderer.isProcessForeground()) {
            onUnhandled()
            return
        }
        val settled = AtomicBoolean(false)
        val timeoutRunnable = Runnable {
            if (settled.compareAndSet(false, true)) {
                onUnhandled()
            }
        }
        main.postDelayed(timeoutRunnable, timeoutMs)
        main.post {
            try {
                ch.invokeMethod("onNotificationTap", mapOf("payload" to payload), object : MethodChannel.Result {
                    override fun success(result: Any?) {
                        main.removeCallbacks(timeoutRunnable)
                        if (settled.compareAndSet(false, true)) {
                            if (result == true) onHandled() else onUnhandled()
                        }
                    }
                    override fun error(code: String, msg: String?, details: Any?) {
                        main.removeCallbacks(timeoutRunnable)
                        if (settled.compareAndSet(false, true)) onUnhandled()
                    }
                    override fun notImplemented() {
                        main.removeCallbacks(timeoutRunnable)
                        if (settled.compareAndSet(false, true)) onUnhandled()
                    }
                })
            } catch (_: Throwable) {
                main.removeCallbacks(timeoutRunnable)
                if (settled.compareAndSet(false, true)) onUnhandled()
            }
        }
    }
}
