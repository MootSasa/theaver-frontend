package app.theaver.messenger

import android.content.Context
import android.content.pm.PackageManager
import android.os.Handler
import android.os.Looper
import app.theaver.messenger.notifications.CallNotificationRenderer
import app.theaver.messenger.notifications.ChatNotificationRenderer
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject

/**
 * MethodChannel handler for push service detection.
 * 
 * Detects availability of:
 * - Google Play Services (GMS) → FCM
 * - HMS Core → Huawei Push Kit
 * 
 * Uses PackageManager instead of SDK classes to avoid
 * compile-time dependencies on GMS/HMS libraries.
 */
class PushDetectorHandler(private val context: Context) {

    companion object {
        private const val TAG = "PushDetector"
        private const val PUSH_DETECTOR_CHANNEL = "app.theaver.messenger/push_detector"

        @Volatile
        private var lastHmsTokenError: String? = null

        fun register(flutterEngine: FlutterEngine, context: Context) {
            PushDetectorHandler(context).setup(flutterEngine)
        }
    }

    fun setup(flutterEngine: FlutterEngine) {
        // Push detector channel
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, PUSH_DETECTOR_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "isGmsAvailable" -> {
                        result.success(isGmsAvailable())
                    }
                    "isHmsAvailable" -> {
                        result.success(isHmsAvailable())
                    }
                    "isHuaweiDevice" -> {
                        result.success(isHuaweiDevice())
                    }
                    "getHmsToken" -> {
                        fetchHmsToken(result)
                    }
                    "getLastHmsTokenError" -> {
                        result.success(lastHmsTokenError)
                    }
                    "cancelChatNotifications" -> {
                        val chatId = call.argument<String>("chat_id") ?: ""
                        val chatTitle = call.argument<String>("chat_title")
                        cancelChatNotifications(chatId, chatTitle)
                        result.success(true)
                    }
                    "cancelCallNotifications" -> {
                        val callId = call.argument<String>("call_id") ?: ""
                        val chatId = call.argument<String>("chat_id") ?: ""
                        cancelCallNotifications(callId, chatId)
                        result.success(true)
                    }
                    "cancelAllNotifications" -> {
                        cancelAllNotifications()
                        result.success(true)
                    }
                    "startKeepAliveService" -> {
                        KeepAliveService.start(context)
                        result.success(true)
                    }
                    "stopKeepAliveService" -> {
                        KeepAliveService.stop(context)
                        result.success(true)
                    }
                    "isKeepAliveServiceRunning" -> {
                        result.success(KeepAliveService.isServiceRunning())
                    }
                    "startCallForegroundService" -> {
                        val isEn = app.theaver.messenger.notifications.NotificationStore(context)
                            .locale.startsWith("en", ignoreCase = true)
                        val title = call.argument<String>("title")?.ifBlank { null }
                            ?: if (isEn) "Active call" else "Активный звонок"
                        val isVideo = call.argument<Boolean>("is_video") ?: false
                        val isScreenShare = call.argument<Boolean>("is_screen_share") ?: false
                        val isMuted = call.argument<Boolean>("is_muted") ?: false
                        val isCommunity = call.argument<Boolean>("is_community") ?: false
                        val isStage = call.argument<Boolean>("is_stage") ?: false
                        val callId = call.argument<String>("call_id").orEmpty()
                        val chatId = call.argument<String>("chat_id").orEmpty()
                        val startedAtMs = call.argument<Number>("started_at_ms")?.toLong() ?: 0L
                        CallForegroundService.startCallService(
                            context = context,
                            title = title,
                            isVideo = isVideo,
                            isScreenShare = isScreenShare,
                            isMuted = isMuted,
                            isCommunity = isCommunity,
                            isStage = isStage,
                            callId = callId,
                            chatId = chatId,
                            startedAtMs = startedAtMs,
                        )
                        result.success(true)
                    }
                    "prepareScreenShare" -> {
                        MainActivity.getCurrentActivity()?.armScreenShareCapture()
                        result.success(true)
                    }
                    "promoteCallToMediaProjection" -> {
                        CallForegroundService.promoteToMediaProjection(context)
                        result.success(true)
                    }
                    "stopCallForegroundService" -> {
                        CallForegroundService.stopCallService(context)
                        MainActivity.getCurrentActivity()?.enableCallLockScreenWakeup(false)
                        result.success(true)
                    }
                    "wakeUpScreenForCall" -> {
                        val enable = call.argument<Boolean>("enable") ?: true
                        wakeUpScreenForCall(enable)
                        result.success(true)
                    }
                    "canUseFullScreenIntent" -> {
                        result.success(canUseFullScreenIntent())
                    }
                    "requestFullScreenIntentPermission" -> {
                        requestFullScreenIntentPermission()
                        result.success(true)
                    }
                    "requestIgnoreBatteryOptimizations" -> {
                        requestIgnoreBatteryOptimizations()
                        result.success(true)
                    }
                    "openAppNotificationSettings" -> {
                        openNotificationSettings(null)
                        result.success(true)
                    }
                    "openChannelSettings" -> {
                        openNotificationSettings(call.argument<String>("channel_id"))
                        result.success(true)
                    }
                    "pickNotificationSound" -> {
                        val activity = MainActivity.getCurrentActivity()
                        if (activity == null) {
                            result.error("no_activity", "MainActivity is not available", null)
                        } else {
                            activity.pickNotificationSound(call.argument<String>("current_uri"), result)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    /**
     * Check if Google Play Services are available on this device.
     * Uses GoogleApiAvailability via reflection, and blocks false positives on Huawei devices.
     */
    private fun isGmsAvailable(): Boolean {
        val manufacturer = android.os.Build.MANUFACTURER.lowercase()
        val brand = android.os.Build.BRAND.lowercase()
        val isStrictHuawei = manufacturer.contains("huawei") || brand.contains("huawei")

        // 1. Check via GoogleApiAvailability (ConnectionResult.SUCCESS = 0)
        try {
            val clazz = Class.forName("com.google.android.gms.common.GoogleApiAvailability")
            val getInstanceMethod = clazz.getMethod("getInstance")
            val instance = getInstanceMethod.invoke(null)
            val isAvailableMethod = clazz.getMethod("isGooglePlayServicesAvailable", Context::class.java)
            val statusCode = isAvailableMethod.invoke(instance, context) as? Int ?: -1
            if (statusCode == 0) {
                // Global Honor devices ship full GMS as primary push (even if Huawei Health / HMS Core is installed).
                // Only prefer HMS over GMS on Huawei-branded devices where HMS Core is present.
                if (isStrictHuawei && isHmsAvailable()) {
                    return false
                }
                return true
            }
            return false
        } catch (_: Throwable) {
            // GoogleApiAvailability class not found or reflection failed
        }

        // 2. Fallback check: only prefer HMS over GMS on Huawei-branded devices when HMS Core is present
        if (isStrictHuawei && isHmsAvailable()) return false
        return try {
            val pm = context.packageManager
            val info = pm.getPackageInfo("com.google.android.gms", 0)
            info.applicationInfo?.enabled == true
        } catch (_: Throwable) {
            false
        }
    }

    /**
     * Check if HMS Core is available on this device.
     * Uses HuaweiApiAvailability via reflection, with fallback to HMS Core APK check.
     */
    private fun isHmsAvailable(): Boolean {
        // 1. Check via HuaweiApiAvailability (ConnectionResult.SUCCESS = 0)
        try {
            val clazz = Class.forName("com.huawei.hms.api.HuaweiApiAvailability")
            val getInstanceMethod = clazz.getMethod("getInstance")
            val instance = getInstanceMethod.invoke(null)
            val isAvailableMethod = clazz.getMethod("isHuaweiMobileServicesAvailable", Context::class.java)
            val statusCode = isAvailableMethod.invoke(instance, context) as? Int ?: -1
            if (statusCode == 0) {
                return true
            }
        } catch (_: Throwable) {
            // HuaweiApiAvailability class not found or reflection failed
        }

        // 2. Fallback: check PackageManager for com.huawei.hwid (never assume from brand alone,
        // because global Honor devices ship GMS without HMS Core).
        try {
            val pm = context.packageManager
            val info = pm.getPackageInfo("com.huawei.hwid", 0)
            if (info.applicationInfo?.enabled == true) {
                return true
            }
        } catch (_: Throwable) {}

        return false
    }

    /**
     * Check if the device is manufactured by Huawei or Honor.
     */
    private fun isHuaweiDevice(): Boolean {
        val manufacturer = android.os.Build.MANUFACTURER.lowercase()
        val brand = android.os.Build.BRAND.lowercase()
        return manufacturer.contains("huawei") || brand.contains("huawei") || brand.contains("honor")
    }

    private fun ensureAgConnectInitialized() {
        try {
            if (com.huawei.agconnect.AGConnectInstance.getInstance() == null) {
                com.huawei.agconnect.AGConnectInstance.initialize(context.applicationContext)
            }
        } catch (_: Throwable) {}
    }

    private fun resolveHmsAppId(): String {
        ensureAgConnectInitialized()
        try {
            val appId = com.huawei.agconnect.config.AGConnectServicesConfig
                .fromContext(context.applicationContext)
                .getString("client/app_id")
                ?.trim()
                ?.removePrefix("appid=")
                .orEmpty()
            if (appId.isNotEmpty() && appId != "000000000") {
                return appId
            }
        } catch (_: Throwable) {}

        try {
            val json = context.assets.open("agconnect-services.json").bufferedReader().use { it.readText() }
            val obj = JSONObject(json)
            val appId = (
                obj.optJSONObject("client")?.optString("app_id")
                    ?: obj.optJSONObject("app_info")?.optString("app_id")
                )
                .orEmpty()
                .trim()
                .removePrefix("appid=")
            if (appId.isNotEmpty() && appId != "000000000") {
                return appId
            }
        } catch (_: Throwable) {}

        return "119098155"
    }

    private fun fetchHmsToken(result: MethodChannel.Result) {
        val mainHandler = Handler(Looper.getMainLooper())
        Thread {
            val appId = resolveHmsAppId()
            val token: String? = try {
                val rawToken = com.huawei.hms.aaid.HmsInstanceId
                    .getInstance(context.applicationContext)
                    .getToken(appId, "HCM")
                    ?.trim()
                if (!rawToken.isNullOrEmpty()) {
                    lastHmsTokenError = null
                    rawToken
                } else {
                    lastHmsTokenError = "empty_token (awaiting onNewToken)"
                    null
                }
            } catch (e: Throwable) {
                val root = if (e is java.lang.reflect.InvocationTargetException && e.cause != null) e.cause!! else e
                lastHmsTokenError = "${root.javaClass.simpleName}: ${root.message ?: "unknown"}"
                android.util.Log.e(TAG, "HMS getToken failed (appId=$appId)", root)
                null
            }
            mainHandler.post {
                try {
                    result.success(token)
                } catch (_: Throwable) {}
            }
        }.start()
    }

    private fun openNotificationSettings(channelId: String?) {
        try {
            val intent = if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.O) {
                if (!channelId.isNullOrEmpty()) {
                    android.content.Intent(android.provider.Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS).apply {
                        putExtra(android.provider.Settings.EXTRA_APP_PACKAGE, context.packageName)
                        putExtra(android.provider.Settings.EXTRA_CHANNEL_ID, channelId)
                    }
                } else {
                    android.content.Intent(android.provider.Settings.ACTION_APP_NOTIFICATION_SETTINGS).apply {
                        putExtra(android.provider.Settings.EXTRA_APP_PACKAGE, context.packageName)
                    }
                }
            } else {
                android.content.Intent(android.provider.Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
                    data = android.net.Uri.parse("package:${context.packageName}")
                }
            }
            intent.addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK)
            context.startActivity(intent)
        } catch (_: Throwable) {}
    }

    /**
     * Cancels notifications of a chat: our own (tag `chat_<id>`, posted by
     * flutter_local_notifications) and FCM-rendered ones (same tag, set by the backend).
     * Only exact tag / chat_id extras matches — no title heuristics, which used to
     * cancel notifications of other chats with similar names.
     */
    private fun cancelChatNotifications(chatId: String, @Suppress("UNUSED_PARAMETER") chatTitle: String? = null) {
        if (chatId.isEmpty()) return
        try {
            val targetChatId = chatId.trim()
            // Sync NotificationStore + summary notification badge count cleanly.
            ChatNotificationRenderer.cancelChat(context, targetChatId)
            val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? android.app.NotificationManager ?: return
            val chatTag = "chat_$targetChatId"

            if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.M) {
                val active = nm.activeNotifications ?: return
                for (sbn in active) {
                    val rawTag = sbn.tag
                    val extras = sbn.notification?.extras
                    val tagMatch = rawTag != null &&
                        (rawTag == chatTag || rawTag.startsWith("${chatTag}_"))
                    val extrasChatId = extras?.getString("chat_id") ?: extras?.getString("chatId")
                    val payload = extras?.getString("payload") ?: ""
                    val extrasMatch = extrasChatId == targetChatId ||
                        payload.contains("\"chat_id\":\"$targetChatId\"")
                    if (tagMatch || extrasMatch) {
                        nm.cancel(rawTag, sbn.id)
                    }
                }
            } else {
                nm.cancel(chatTag, 0)
            }
        } catch (_: Throwable) {}
    }

    private fun cancelAllNotifications() {
        try {
            ChatNotificationRenderer.cancelAll(context)
            CallNotificationRenderer.cancelCall(context, "", "")
            val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? android.app.NotificationManager ?: return
            if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.M) {
                for (sbn in nm.activeNotifications) {
                    val id = sbn.id
                    if (id == 77701 || id == 77702 || id == 9402) continue
                    val rawTag = sbn.tag
                    if (rawTag != null) {
                        nm.cancel(rawTag, id)
                    } else {
                        nm.cancel(id)
                    }
                }
            }
        } catch (_: Throwable) {}
    }

    private fun cancelCallNotifications(callId: String, chatId: String) {
        CallNotificationRenderer.cancelCall(context, callId, chatId)
    }

    private fun wakeUpScreenForCall(enable: Boolean) {
        try {
            MainActivity.getCurrentActivity()?.enableCallLockScreenWakeup(enable)
            if (enable) {
                val pm = context.getSystemService(Context.POWER_SERVICE) as? android.os.PowerManager
                if (pm != null && !pm.isInteractive) {
                    @Suppress("DEPRECATION")
                    val wl = pm.newWakeLock(
                        android.os.PowerManager.FULL_WAKE_LOCK or
                                android.os.PowerManager.ACQUIRE_CAUSES_WAKEUP or
                                android.os.PowerManager.ON_AFTER_RELEASE,
                        "Theaver::IncomingCallScreenWakeLock"
                    )
                    wl.acquire(10_000L)
                }
            }
        } catch (_: Throwable) {}
    }

    private fun canUseFullScreenIntent(): Boolean {
        return try {
            if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? android.app.NotificationManager
                nm?.canUseFullScreenIntent() ?: true
            } else {
                true
            }
        } catch (_: Throwable) {
            true
        }
    }

    private fun requestFullScreenIntentPermission() {
        if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            try {
                val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? android.app.NotificationManager
                if (nm != null && !nm.canUseFullScreenIntent()) {
                    val intent = android.content.Intent(
                        android.provider.Settings.ACTION_MANAGE_APP_USE_FULL_SCREEN_INTENT
                    ).apply {
                        data = android.net.Uri.parse("package:${context.packageName}")
                        addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK)
                    }
                    context.startActivity(intent)
                }
            } catch (_: Throwable) {}
        }
    }

    private fun requestIgnoreBatteryOptimizations() {
        if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.M) {
            try {
                val pm = context.getSystemService(Context.POWER_SERVICE) as? android.os.PowerManager
                val pkgName = context.packageName
                if (pm != null && !pm.isIgnoringBatteryOptimizations(pkgName)) {
                    val intent = android.content.Intent(android.provider.Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS).apply {
                        data = android.net.Uri.parse("package:$pkgName")
                        addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK)
                    }
                    context.startActivity(intent)
                }
            } catch (_: Throwable) {}
        }
    }
}
