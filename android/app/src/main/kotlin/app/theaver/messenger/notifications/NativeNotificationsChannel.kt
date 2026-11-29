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
    private val main = Handler(Looper.getMainLooper())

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
                    call.argument<String>("base_url")?.let { store.baseUrl = it }
                    call.argument<String>("storage_url")?.let { store.storageUrl = it }
                    store.authToken = call.argument<String>("token") ?: ""
                    store.userId = call.argument<String>("user_id") ?: ""
                    call.argument<String>("locale")?.takeIf { it.isNotBlank() }?.let { store.locale = it }
                    val build = call.argument<Number>("app_build")?.toInt() ?: 0
                    if (build > 0) store.appBuild = build
                    result.success(null)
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
                    store.appInForeground = call.argument<Boolean>("foreground") ?: false
                    store.foregroundNotificationsEnabled = call.argument<Boolean>("foreground_enabled") ?: true
                    store.activeChatIds = (call.argument<List<String>>("active_chat_ids") ?: emptyList()).toSet()
                    result.success(null)
                }
                "showChatNotification" -> {
                    val args = call.arguments as? Map<*, *>
                    if (args == null) {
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
                    val chatId = call.argument<String>("chat_id").orEmpty()
                    if (chatId.isNotEmpty()) ChatNotificationRenderer.cancelChat(appContext, chatId)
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
                    result.success(pendingTapPayload)
                    pendingTapPayload = null
                }
                "openAutoStartSettings" -> result.success(AutoStartSettings.open(appContext))
                else -> result.notImplemented()
            }
        }
    }

    /** Called by MainActivity for launch / new intents. */
    fun handleIntent(intent: Intent?, context: Context? = null) {
        if (intent == null) return
        if ((intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY) != 0) return
        val ctx = context?.applicationContext ?: appContextRef
        val payload = intent.getStringExtra(ChatNotificationRenderer.EXTRA_TAP_PAYLOAD)?.also {
            intent.removeExtra(ChatNotificationRenderer.EXTRA_TAP_PAYLOAD)
        } ?: extractHmsTapPayload(intent) ?: return
        if (ctx != null) {
            try {
                val obj = JSONObject(payload)
                if (obj.optString("type") == "incoming_call" && obj.optString("action") == "accept_call") {
                    CallNotificationRenderer.cancelCall(ctx, obj.optString("call_id"), obj.optString("chat_id"))
                }
            } catch (_: Throwable) {}
        }
        val ch = channel
        if (ch == null) {
            pendingTapPayload = payload
            return
        }
        // Keep it for getInitialTap too (cold start: Dart may not be listening yet).
        pendingTapPayload = payload
        main.post {
            ch.invokeMethod("onNotificationTap", mapOf("payload" to payload), object : MethodChannel.Result {
                override fun success(result: Any?) {
                    if (result == true) pendingTapPayload = null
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
            val isSupportedType = msgType == "new_message" || msgType == "app_update" || msgType == "incoming_call"
            if (!hasChatId && !isSupportedType) return null
            intent.removeExtra("data")
            intent.removeExtra("msg_data")
            candidateRaw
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
        }
    }
}
