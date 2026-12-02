package app.theaver.messenger

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat

/**
 * Foreground Service that keeps Theaver alive in the background
 * to maintain WebSocket connectivity through VPN and aggressive OS Doze mode,
 * similar to Telegram's background service.
 */
class KeepAliveService : Service() {

    private var wakeLock: PowerManager.WakeLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        createNotificationChannel()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (!startInForegroundSafe()) {
            isRunning = false
            stopSelf(startId)
            return START_NOT_STICKY
        }
        acquireWakeLock()
        isRunning = true
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        isRunning = false
        releaseWakeLock()
        super.onDestroy()
    }

    override fun onTimeout(startId: Int, fgsType: Int) {
        isRunning = false
        releaseWakeLock()
        try {
            ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
        } catch (_: Exception) {}
        stopSelf(startId)
    }

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val isEn = app.theaver.messenger.notifications.NotificationStore(this)
                .locale.startsWith("en", ignoreCase = true)
            val channel = NotificationChannel(
                CHANNEL_ID,
                if (isEn) "Background connection" else "Фоновое подключение",
                NotificationManager.IMPORTANCE_MIN
            ).apply {
                description = if (isEn) {
                    "Maintains background connection for message delivery"
                } else {
                    "Поддержание фонового подключения для доставки сообщений"
                }
                setShowBadge(false)
                enableVibration(false)
                setSound(null, null)
            }
            val manager = getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
            manager?.createNotificationChannel(channel)
        }
    }

    private fun startInForegroundSafe(): Boolean {
        val isEn = app.theaver.messenger.notifications.NotificationStore(this)
            .locale.startsWith("en", ignoreCase = true)
        // Explicit MainActivity intent avoids pointing at a disabled <activity-alias>
        // after switching the app icon via AppIconChannel.
        val launchIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                Intent.FLAG_ACTIVITY_SINGLE_TOP or
                Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val piFlags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        } else {
            PendingIntent.FLAG_UPDATE_CURRENT
        }
        val pendingIntent = PendingIntent.getActivity(this, 0, launchIntent, piFlags)

        val iconRes = try {
            val resId = resources.getIdentifier("ic_notification", "drawable", packageName)
            if (resId != 0) resId else R.mipmap.ic_launcher
        } catch (_: Exception) {
            R.mipmap.ic_launcher
        }

        val notification: Notification = NotificationCompat.Builder(this, CHANNEL_ID)
            .setContentTitle("Theaver")
            .setContentText(if (isEn) "Background connection active" else "Фоновое соединение активно")
            .setSmallIcon(iconRes)
            .setOngoing(true)
            .setPriority(NotificationCompat.PRIORITY_MIN)
            .setCategory(NotificationCompat.CATEGORY_SERVICE)
            .setContentIntent(pendingIntent)
            .build()

        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                startForeground(
                    NOTIFICATION_ID,
                    notification,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_REMOTE_MESSAGING
                )
            } else {
                // On API < 34, AndroidManifest declares remoteMessaging (introduced in API 34);
                // calling 2-arg startForeground avoids mismatched FOREGROUND_SERVICE_TYPE_DATA_SYNC crash.
                startForeground(NOTIFICATION_ID, notification)
            }
            true
        } catch (e: Exception) {
            android.util.Log.w("KeepAliveService", "startForeground failed: ${e.message}")
            false
        }
    }

    private fun acquireWakeLock() {
        try {
            val powerManager = getSystemService(Context.POWER_SERVICE) as? PowerManager
            if (powerManager != null && wakeLock == null) {
                wakeLock = powerManager.newWakeLock(
                    PowerManager.PARTIAL_WAKE_LOCK,
                    "Theaver::KeepAliveWakeLock"
                ).apply {
                    setReferenceCounted(false)
                    // Acquire lock to keep CPU alive during network sync
                    acquire(10 * 60 * 1000L) // 10 minutes timeout, auto-managed
                }
            }
        } catch (_: Exception) {}
    }

    private fun releaseWakeLock() {
        try {
            wakeLock?.let {
                if (it.isHeld) {
                    it.release()
                }
            }
            wakeLock = null
        } catch (_: Exception) {}
    }

    companion object {
        const val CHANNEL_ID = "theaver_keep_alive_channel"
        const val NOTIFICATION_ID = 77701

        @Volatile
        private var isRunning = false

        fun isServiceRunning(): Boolean = isRunning

        fun start(context: Context) {
            if (isRunning) return
            try {
                val intent = Intent(context, KeepAliveService::class.java)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    context.startForegroundService(intent)
                } else {
                    context.startService(intent)
                }
            } catch (e: Exception) {
                e.printStackTrace()
            }
        }

        fun stop(context: Context) {
            try {
                val intent = Intent(context, KeepAliveService::class.java)
                context.stopService(intent)
                isRunning = false
            } catch (e: Exception) {
                e.printStackTrace()
            }
        }
    }
}