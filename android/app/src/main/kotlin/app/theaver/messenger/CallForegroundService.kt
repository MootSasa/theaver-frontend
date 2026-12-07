package app.theaver.messenger

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.app.Person
import androidx.core.content.ContextCompat
import app.theaver.messenger.notifications.ChatNotificationRenderer
import app.theaver.messenger.notifications.NativeNotificationsChannel
import app.theaver.messenger.notifications.NotificationActionReceiver
import app.theaver.messenger.notifications.NotificationStore
import org.json.JSONObject

/**
 * Foreground service maintaining an active voice/video call, community voice/stage
 * room, or screen sharing session (MediaProjection) with a pinned system ongoing-call
 * notification (`CallStyle.forOngoingCall` on Android 12+ with status-bar call chip,
 * live chronometer, Mute/Unmute, Hang up/Leave, and tap-to-return).
 */
class CallForegroundService : Service() {

    companion object {
        private const val TAG = "CallForegroundService"
        private const val LEGACY_CHANNEL_ID = "theaver_active_call"
        private const val CHANNEL_ID = "theaver_active_call_v2"
        private const val NOTIFICATION_ID = 77702
        private const val ACCENT_GREEN = 0xFF2ECC71.toInt()

        const val ACTION_START_CALL = "app.theaver.messenger.START_CALL_SERVICE"
        const val ACTION_PROMOTE_MEDIA_PROJECTION = "app.theaver.messenger.PROMOTE_MEDIA_PROJECTION"
        const val ACTION_STOP_CALL = "app.theaver.messenger.STOP_CALL_SERVICE"
        const val ACTION_TOGGLE_MUTE = "app.theaver.messenger.CALL_TOGGLE_MUTE"
        const val ACTION_HANG_UP = "app.theaver.messenger.CALL_HANG_UP"

        const val EXTRA_CALL_TITLE = "call_title"
        const val EXTRA_IS_VIDEO = "is_video"
        const val EXTRA_IS_SCREEN_SHARE = "is_screen_share"
        const val EXTRA_IS_MUTED = "is_muted"
        const val EXTRA_IS_COMMUNITY = "is_community"
        const val EXTRA_IS_STAGE = "is_stage"
        const val EXTRA_CALL_ID = "call_id"
        const val EXTRA_CHAT_ID = "chat_id"
        const val EXTRA_STARTED_AT_MS = "started_at_ms"

        @Volatile
        var isRunning: Boolean = false
            private set

        @Volatile
        var isMediaProjectionActive: Boolean = false
            private set

        @Volatile
        private var instance: CallForegroundService? = null

        private var currentTitle: String = ""
        private var currentIsVideo: Boolean = false
        private var currentIsMuted: Boolean = false
        private var currentIsCommunity: Boolean = false
        private var currentIsStage: Boolean = false
        private var currentCallId: String = ""
        private var currentChatId: String = ""
        private var currentStartedAtMs: Long = 0L

        private fun defaultCallTitle(context: Context): String {
            val isEn = NotificationStore(context).locale.startsWith("en", ignoreCase = true)
            return if (isEn) "Active call" else "Активный звонок"
        }

        fun startCallService(
            context: Context,
            title: String = "",
            isVideo: Boolean = false,
            isScreenShare: Boolean = false,
            isMuted: Boolean = false,
            isCommunity: Boolean = false,
            isStage: Boolean = false,
            callId: String = "",
            chatId: String = "",
            startedAtMs: Long = 0L,
        ) {
            currentTitle = title.ifEmpty { defaultCallTitle(context) }
            currentIsVideo = isVideo
            currentIsMuted = isMuted
            currentIsCommunity = isCommunity
            currentIsStage = isStage
            if (callId.isNotEmpty()) currentCallId = callId
            if (chatId.isNotEmpty()) currentChatId = chatId
            if (startedAtMs > 0L) {
                currentStartedAtMs = startedAtMs
            } else if (currentStartedAtMs <= 0L) {
                currentStartedAtMs = System.currentTimeMillis()
            }

            val activeInstance = instance
            if (activeInstance != null && isRunning) {
                activeInstance.updateForegroundImmediate(
                    title = currentTitle,
                    isVideo = isVideo,
                    includeMediaProjection = isScreenShare,
                    isMuted = isMuted,
                    isCommunity = isCommunity,
                    isStage = isStage,
                    callId = currentCallId,
                    chatId = currentChatId,
                    startedAtMs = currentStartedAtMs,
                )
                return
            }
            val intent = Intent(context, CallForegroundService::class.java).apply {
                action = ACTION_START_CALL
                putExtra(EXTRA_CALL_TITLE, currentTitle)
                putExtra(EXTRA_IS_VIDEO, isVideo)
                putExtra(EXTRA_IS_SCREEN_SHARE, isScreenShare)
                putExtra(EXTRA_IS_MUTED, isMuted)
                putExtra(EXTRA_IS_COMMUNITY, isCommunity)
                putExtra(EXTRA_IS_STAGE, isStage)
                putExtra(EXTRA_CALL_ID, currentCallId)
                putExtra(EXTRA_CHAT_ID, currentChatId)
                putExtra(EXTRA_STARTED_AT_MS, currentStartedAtMs)
            }
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    context.startForegroundService(intent)
                } else {
                    context.startService(intent)
                }
            } catch (e: Exception) {
                Log.w(TAG, "Failed to start CallForegroundService: ${e.message}")
            }
        }

        fun promoteToMediaProjection(context: Context) {
            val activeInstance = instance
            if (activeInstance != null && isRunning) {
                activeInstance.updateForegroundImmediate(
                    title = currentTitle,
                    isVideo = currentIsVideo,
                    includeMediaProjection = true,
                    isMuted = currentIsMuted,
                    isCommunity = currentIsCommunity,
                    isStage = currentIsStage,
                    callId = currentCallId,
                    chatId = currentChatId,
                    startedAtMs = currentStartedAtMs,
                )
                return
            }
            val intent = Intent(context, CallForegroundService::class.java).apply {
                action = ACTION_PROMOTE_MEDIA_PROJECTION
                putExtra(EXTRA_CALL_TITLE, currentTitle)
                putExtra(EXTRA_IS_VIDEO, currentIsVideo)
                putExtra(EXTRA_IS_SCREEN_SHARE, true)
                putExtra(EXTRA_IS_MUTED, currentIsMuted)
                putExtra(EXTRA_IS_COMMUNITY, currentIsCommunity)
                putExtra(EXTRA_IS_STAGE, currentIsStage)
                putExtra(EXTRA_CALL_ID, currentCallId)
                putExtra(EXTRA_CHAT_ID, currentChatId)
                putExtra(EXTRA_STARTED_AT_MS, currentStartedAtMs)
            }
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    context.startForegroundService(intent)
                } else {
                    context.startService(intent)
                }
            } catch (e: Exception) {
                Log.w(TAG, "Failed to promote CallForegroundService to mediaProjection: ${e.message}")
            }
        }

        fun stopCallService(context: Context) {
            isMediaProjectionActive = false
            resetStaticState()
            val intent = Intent(context, CallForegroundService::class.java).apply {
                action = ACTION_STOP_CALL
            }
            try {
                context.stopService(intent)
            } catch (e: Exception) {
                Log.w(TAG, "Failed to stop CallForegroundService: ${e.message}")
            }
        }

        fun handleToggleMuteAction() {
            if (!isRunning) return
            NativeNotificationsChannel.forwardPushToDart(
                mapOf(
                    "type" to "active_call_control",
                    "action" to "toggle_mute_call",
                    "call_id" to currentCallId,
                    "chat_id" to currentChatId,
                )
            )
        }

        fun handleHangUpAction(context: Context) {
            val activeInst = instance
            if (activeInst != null) {
                activeInst.triggerHangUp()
                return
            }
            val forwarded = NativeNotificationsChannel.forwardPushToDart(
                mapOf(
                    "type" to "active_call_control",
                    "action" to "hang_up_call",
                    "call_id" to currentCallId,
                    "chat_id" to currentChatId,
                )
            )
            if (!forwarded) {
                stopCallService(context.applicationContext)
            }
        }

        private fun resetStaticState() {
            currentTitle = ""
            currentIsVideo = false
            currentIsMuted = false
            currentIsCommunity = false
            currentIsStage = false
            currentCallId = ""
            currentChatId = ""
            currentStartedAtMs = 0L
        }
    }

    private var wakeLock: PowerManager.WakeLock? = null
    private var wifiLock: WifiManager.WifiLock? = null
    private val mainHandler = Handler(Looper.getMainLooper())
    private var hangUpFallbackRunnable: Runnable? = null

    override fun onCreate() {
        super.onCreate()
        instance = this
        createNotificationChannel()
    }

    fun updateForegroundImmediate(
        title: String,
        isVideo: Boolean,
        includeMediaProjection: Boolean,
        isMuted: Boolean = currentIsMuted,
        isCommunity: Boolean = currentIsCommunity,
        isStage: Boolean = currentIsStage,
        callId: String = currentCallId,
        chatId: String = currentChatId,
        startedAtMs: Long = currentStartedAtMs,
    ) {
        val resolvedTitle = title.ifEmpty { defaultCallTitle(this) }
        currentTitle = resolvedTitle
        currentIsVideo = isVideo
        currentIsMuted = isMuted
        currentIsCommunity = isCommunity
        currentIsStage = isStage
        if (callId.isNotEmpty()) currentCallId = callId
        if (chatId.isNotEmpty()) currentChatId = chatId
        if (startedAtMs > 0L) {
            currentStartedAtMs = startedAtMs
        } else if (currentStartedAtMs <= 0L) {
            currentStartedAtMs = System.currentTimeMillis()
        }

        val notification = buildNotification(
            title = resolvedTitle,
            isVideo = isVideo,
            isScreenShare = includeMediaProjection,
            isMuted = isMuted,
            isCommunity = isCommunity,
            isStage = isStage,
        )
        val (started, mediaProjectionGranted) = startOrUpdateForeground(notification, isVideo, includeMediaProjection)
        if (!started) {
            isRunning = false
            isMediaProjectionActive = false
            stopSelf()
            return
        }
        if (includeMediaProjection && !mediaProjectionGranted) {
            try {
                val nm = getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
                nm?.notify(
                    NOTIFICATION_ID,
                    buildNotification(
                        title = resolvedTitle,
                        isVideo = isVideo,
                        isScreenShare = false,
                        isMuted = isMuted,
                        isCommunity = isCommunity,
                        isStage = isStage,
                    ),
                )
            } catch (_: Throwable) {}
        }
        acquireLocks()
        isRunning = true
        isMediaProjectionActive = mediaProjectionGranted
    }

    private fun triggerHangUp() {
        val forwarded = NativeNotificationsChannel.forwardPushToDart(
            mapOf(
                "type" to "active_call_control",
                "action" to "hang_up_call",
                "call_id" to currentCallId,
                "chat_id" to currentChatId,
            )
        )
        if (!forwarded) {
            stopCallForeground()
        } else {
            hangUpFallbackRunnable?.let { mainHandler.removeCallbacks(it) }
            val fallback = Runnable {
                if (isRunning) stopCallForeground()
            }
            hangUpFallbackRunnable = fallback
            mainHandler.postDelayed(fallback, 1_500L)
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        instance = this
        val action = intent?.action ?: ACTION_START_CALL
        when (action) {
            ACTION_STOP_CALL -> {
                stopCallForeground()
                return START_NOT_STICKY
            }
            ACTION_TOGGLE_MUTE -> {
                handleToggleMuteAction()
                return START_NOT_STICKY
            }
            ACTION_HANG_UP -> {
                triggerHangUp()
                return START_NOT_STICKY
            }
        }

        val title = intent?.getStringExtra(EXTRA_CALL_TITLE)?.ifEmpty { null }
            ?: currentTitle.ifEmpty { defaultCallTitle(this) }
        val isVideo = intent?.getBooleanExtra(EXTRA_IS_VIDEO, currentIsVideo) ?: currentIsVideo
        val includeMediaProjection = action == ACTION_PROMOTE_MEDIA_PROJECTION ||
                (intent?.getBooleanExtra(EXTRA_IS_SCREEN_SHARE, false) == true)
        val isMuted = intent?.getBooleanExtra(EXTRA_IS_MUTED, currentIsMuted) ?: currentIsMuted
        val isCommunity = intent?.getBooleanExtra(EXTRA_IS_COMMUNITY, currentIsCommunity) ?: currentIsCommunity
        val isStage = intent?.getBooleanExtra(EXTRA_IS_STAGE, currentIsStage) ?: currentIsStage
        val callId = intent?.getStringExtra(EXTRA_CALL_ID).orEmpty().ifEmpty { currentCallId }
        val chatId = intent?.getStringExtra(EXTRA_CHAT_ID).orEmpty().ifEmpty { currentChatId }
        val startedAtMs = intent?.getLongExtra(EXTRA_STARTED_AT_MS, currentStartedAtMs) ?: currentStartedAtMs

        updateForegroundImmediate(
            title = title,
            isVideo = isVideo,
            includeMediaProjection = includeMediaProjection,
            isMuted = isMuted,
            isCommunity = isCommunity,
            isStage = isStage,
            callId = callId,
            chatId = chatId,
            startedAtMs = startedAtMs,
        )

        return START_NOT_STICKY
    }

    /** Returns Pair(started, mediaProjectionGranted). */
    private fun startOrUpdateForeground(
        notification: Notification,
        isVideo: Boolean,
        includeMediaProjection: Boolean
    ): Pair<Boolean, Boolean> {
        try {
            var securityFallback = false
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                var fgType = 0
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                    val hasMic = ContextCompat.checkSelfPermission(
                        this,
                        Manifest.permission.RECORD_AUDIO
                    ) == PackageManager.PERMISSION_GRANTED
                    if (hasMic) {
                        fgType = fgType or ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
                    }
                    val hasCamera = ContextCompat.checkSelfPermission(
                        this,
                        Manifest.permission.CAMERA
                    ) == PackageManager.PERMISSION_GRANTED
                    if (isVideo && hasCamera) {
                        fgType = fgType or ServiceInfo.FOREGROUND_SERVICE_TYPE_CAMERA
                    }
                }
                if (includeMediaProjection) {
                    fgType = fgType or ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION
                }
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE && fgType == 0) {
                    fgType = ServiceInfo.FOREGROUND_SERVICE_TYPE_PHONE_CALL
                }

                if (fgType != 0) {
                    try {
                        startForeground(NOTIFICATION_ID, notification, fgType)
                        Log.d(TAG, "CallForegroundService started with fgType=$fgType (mediaProjection=$includeMediaProjection)")
                        return true to includeMediaProjection
                    } catch (se: SecurityException) {
                        securityFallback = true
                        Log.w(TAG, "startForeground with fgType=$fgType threw SecurityException, trying fallback: ${se.message}")
                        if (includeMediaProjection) {
                            try {
                                startForeground(
                                    NOTIFICATION_ID,
                                    notification,
                                    ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION
                                )
                                return true to true
                            } catch (e2: Exception) {
                                Log.w(TAG, "Fallback mediaProjection failed: ${e2.message}")
                            }
                        }
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                            val hasMic = ContextCompat.checkSelfPermission(
                                this,
                                Manifest.permission.RECORD_AUDIO
                            ) == PackageManager.PERMISSION_GRANTED
                            if (hasMic) {
                                try {
                                    startForeground(
                                        NOTIFICATION_ID,
                                        notification,
                                        ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
                                    )
                                    return true to false
                                } catch (_: Exception) {}
                            }
                        }
                    }
                }
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                    Log.e(TAG, "All typed startForeground attempts failed on API 34+, stopping service cleanly")
                    return false to false
                }
            }
            startForeground(NOTIFICATION_ID, notification)
            return true to (!securityFallback && includeMediaProjection)
        } catch (e: Exception) {
            Log.e(TAG, "Error in startOrUpdateForeground: ${e.message}")
            return false to false
        }
    }

    private fun acquireLocks() {
        try {
            if (wakeLock == null) {
                val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
                wakeLock = pm.newWakeLock(
                    PowerManager.PARTIAL_WAKE_LOCK,
                    "Theaver::CallWakeLock"
                ).apply {
                    setReferenceCounted(false)
                }
            }
            if (wakeLock?.isHeld == false) {
                wakeLock?.acquire(4 * 60 * 60 * 1000L)
            }
        } catch (e: Exception) {
            Log.w(TAG, "Failed to acquire WakeLock: ${e.message}")
        }

        try {
            if (wifiLock == null) {
                val wm = applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
                @Suppress("DEPRECATION")
                val lockMode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    WifiManager.WIFI_MODE_FULL_LOW_LATENCY
                } else {
                    WifiManager.WIFI_MODE_FULL_HIGH_PERF
                }
                wifiLock = wm.createWifiLock(lockMode, "Theaver::CallWifiLock").apply {
                    setReferenceCounted(false)
                }
            }
            if (wifiLock?.isHeld == false) {
                wifiLock?.acquire()
            }
        } catch (e: Exception) {
            Log.w(TAG, "Failed to acquire WifiLock: ${e.message}")
        }
    }

    private fun releaseLocks() {
        try {
            if (wakeLock?.isHeld == true) {
                wakeLock?.release()
            }
            wakeLock = null
        } catch (_: Exception) {}

        try {
            if (wifiLock?.isHeld == true) {
                wifiLock?.release()
            }
            wifiLock = null
        } catch (_: Exception) {}
    }

    private fun stopCallForeground() {
        hangUpFallbackRunnable?.let { mainHandler.removeCallbacks(it) }
        hangUpFallbackRunnable = null
        isRunning = false
        isMediaProjectionActive = false
        instance = null
        resetStaticState()
        releaseLocks()
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                stopForeground(STOP_FOREGROUND_REMOVE)
            } else {
                @Suppress("DEPRECATION")
                stopForeground(true)
            }
        } catch (_: Exception) {}
        stopSelf()
    }

    override fun onDestroy() {
        hangUpFallbackRunnable?.let { mainHandler.removeCallbacks(it) }
        hangUpFallbackRunnable = null
        isRunning = false
        isMediaProjectionActive = false
        instance = null
        resetStaticState()
        releaseLocks()
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val manager = getSystemService(NotificationManager::class.java) ?: return
            try {
                manager.deleteNotificationChannel(LEGACY_CHANNEL_ID)
            } catch (_: Throwable) {}
            val isEn = NotificationStore(this).locale.startsWith("en", ignoreCase = true)
            // IMPORTANCE_DEFAULT with sound=null and vibration=false keeps the ongoing call
            // silent while allowing Android 12+ to display the pinned status-bar Call Chip.
            val channel = NotificationChannel(
                CHANNEL_ID,
                if (isEn) "Active call" else "Активный звонок",
                NotificationManager.IMPORTANCE_DEFAULT,
            ).apply {
                description = if (isEn) {
                    "Pinned notification during an active call, voice channel, or screen share"
                } else {
                    "Закреплённое уведомление во время звонка, созвона или трансляции экрана"
                }
                setShowBadge(false)
                enableVibration(false)
                setSound(null, null)
                lockscreenVisibility = Notification.VISIBILITY_PUBLIC
            }
            manager.createNotificationChannel(channel)
        }
    }

    private fun buildNotification(
        title: String,
        isVideo: Boolean,
        isScreenShare: Boolean,
        isMuted: Boolean,
        isCommunity: Boolean,
        isStage: Boolean,
    ): Notification {
        val isEn = NotificationStore(this).locale.startsWith("en", ignoreCase = true)
        val pendingFlags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        } else {
            PendingIntent.FLAG_UPDATE_CURRENT
        }

        val tapPayload = JSONObject().apply {
            put("type", "active_call")
            put("action", "open_active_call")
            if (currentCallId.isNotEmpty()) put("call_id", currentCallId)
            if (currentChatId.isNotEmpty()) put("chat_id", currentChatId)
        }.toString()

        val launchIntent = Intent(this, MainActivity::class.java).apply {
            action = "app.theaver.messenger.OPEN_ACTIVE_CALL"
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                Intent.FLAG_ACTIVITY_SINGLE_TOP or
                Intent.FLAG_ACTIVITY_CLEAR_TOP
            putExtra(ChatNotificationRenderer.EXTRA_TAP_PAYLOAD, tapPayload)
        }
        val contentIntent = PendingIntent.getActivity(this, 77710, launchIntent, pendingFlags)
        val notifExtras = android.os.Bundle().apply {
            if (currentCallId.isNotEmpty()) putString("call_id", currentCallId)
            if (currentChatId.isNotEmpty()) putString("chat_id", currentChatId)
            putString(ChatNotificationRenderer.EXTRA_TAP_PAYLOAD, tapPayload)
        }

        val hangUpIntent = Intent(this, NotificationActionReceiver::class.java).apply {
            action = ACTION_HANG_UP
        }
        val hangUpPendingIntent = PendingIntent.getBroadcast(this, 77711, hangUpIntent, pendingFlags)

        val muteIntent = Intent(this, NotificationActionReceiver::class.java).apply {
            action = ACTION_TOGGLE_MUTE
        }
        val mutePendingIntent = PendingIntent.getBroadcast(this, 77712, muteIntent, pendingFlags)

        val baseSubtitle = if (isEn) {
            when {
                isScreenShare -> "Screen sharing"
                isStage -> if (isCommunity) "Community stage" else "Live stream"
                isCommunity -> "Community voice chat"
                isVideo -> "Video call"
                else -> "Voice call"
            }
        } else {
            when {
                isScreenShare -> "Демонстрация экрана"
                isStage -> if (isCommunity) "Трибуна сообщества" else "Прямой эфир"
                isCommunity -> "Созвон в сообществе"
                isVideo -> "Видеозвонок"
                else -> "Аудиозвонок"
            }
        }
        val subtitle = if (isMuted) {
            if (isEn) "$baseSubtitle · Muted" else "$baseSubtitle · Микрофон выкл."
        } else {
            baseSubtitle
        }
        val muteActionLabel = if (isEn) {
            if (isMuted) "Unmute" else "Mute"
        } else {
            if (isMuted) "Вкл. микр." else "Выкл. микр."
        }
        val hangUpLabel = if (isEn) {
            if (isCommunity || isStage) "Leave" else "Hang up"
        } else {
            if (isCommunity || isStage) "Выйти" else "Завершить"
        }
        val effectiveStartedAt = if (currentStartedAtMs > 0L) currentStartedAtMs else System.currentTimeMillis()

        val callStyleNotif: Notification? = try {
            val person = Person.Builder()
                .setName(title)
                .setImportant(true)
                .build()
            NotificationCompat.Builder(this, CHANNEL_ID)
                .setSmallIcon(R.drawable.ic_notification)
                .setColor(ACCENT_GREEN)
                .setContentTitle(title)
                .setContentText(subtitle)
                .setOngoing(true)
                .setAutoCancel(false)
                .setOnlyAlertOnce(true)
                .setSilent(true)
                .setCategory(NotificationCompat.CATEGORY_CALL)
                .setPriority(NotificationCompat.PRIORITY_DEFAULT)
                .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
                .setContentIntent(contentIntent)
                .addExtras(notifExtras)
                .setShowWhen(true)
                .setWhen(effectiveStartedAt)
                .setUsesChronometer(true)
                .setStyle(
                    NotificationCompat.CallStyle.forOngoingCall(person, hangUpPendingIntent)
                        .setIsVideo(isVideo)
                )
                .addAction(
                    R.drawable.ic_notification,
                    muteActionLabel,
                    mutePendingIntent,
                )
                .build()
        } catch (e: Throwable) {
            Log.w(TAG, "Ongoing CallStyle build failed (${e.message}), falling back to standard notification")
            null
        }

        return callStyleNotif ?: NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_notification)
            .setColor(ACCENT_GREEN)
            .setContentTitle(title)
            .setContentText(subtitle)
            .setOngoing(true)
            .setAutoCancel(false)
            .setOnlyAlertOnce(true)
            .setSilent(true)
            .setCategory(NotificationCompat.CATEGORY_CALL)
            .setPriority(NotificationCompat.PRIORITY_DEFAULT)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setContentIntent(contentIntent)
            .addExtras(notifExtras)
            .setShowWhen(true)
            .setWhen(effectiveStartedAt)
            .setUsesChronometer(true)
            .addAction(R.drawable.ic_notification, muteActionLabel, mutePendingIntent)
            .addAction(R.drawable.ic_notification, hangUpLabel, hangUpPendingIntent)
            .build()
    }
}
