package app.theaver.messenger

import android.app.Activity
import android.app.KeyguardManager
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.hardware.display.DisplayManager
import android.media.RingtoneManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.provider.Settings
import android.view.Display
import android.view.MotionEvent
import android.view.Surface
import android.view.SurfaceHolder
import android.view.SurfaceView
import android.view.View
import android.view.ViewGroup
import android.view.WindowManager
import android.webkit.WebView
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugins.webviewflutter.WebViewFlutterAndroidExternalApi
import app.theaver.messenger.notifications.CallNotificationRenderer
import app.theaver.messenger.notifications.ChatNotificationRenderer
import app.theaver.messenger.notifications.NativeNotificationsChannel
import app.theaver.messenger.notifications.NotificationStore
import java.io.ByteArrayOutputStream
import java.lang.ref.WeakReference
import java.util.Collections
import java.util.WeakHashMap
import java.util.concurrent.Executors
import kotlin.math.abs

class MainActivity : FlutterFragmentActivity() {

    companion object {
        private var currentActivityRef: WeakReference<MainActivity>? = null
        private const val REQUEST_PICK_SOUND = 47021

        fun getCurrentActivity(): MainActivity? = currentActivityRef?.get()
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private val snapshotExecutor = Executors.newSingleThreadExecutor()
    private val hookedSurfaceHolders: MutableSet<SurfaceHolder> =
        Collections.newSetFromMap(WeakHashMap())
    private val lockedWebViews: MutableSet<WebView> =
        Collections.newSetFromMap(WeakHashMap())
    private var cachedFlutterSurfaceViewRef: WeakReference<SurfaceView>? = null
    private var screenSecurityChannel: MethodChannel? = null
    private var screenCaptureCallback: Any? = null
    private var targetRefreshRateHz: Float = 0f
    private var targetDisplayModeId: Int = 0
    @Volatile
    private var pendingScreenShareCaptureArmedAtMs: Long = 0L

    fun armScreenShareCapture() {
        pendingScreenShareCaptureArmedAtMs = android.os.SystemClock.elapsedRealtime()
    }

    private val displayListener = object : DisplayManager.DisplayListener {
        override fun onDisplayAdded(displayId: Int) {}
        override fun onDisplayRemoved(displayId: Int) {}
        override fun onDisplayChanged(displayId: Int) {
            applyHighRefreshRate()
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        currentActivityRef = WeakReference(this)
        AppIconChannel.applyCurrentTaskDescription(this)
        applyLockScreenFlagsIfNeeded(intent)
        NativeNotificationsChannel.handleIntent(intent, applicationContext)
        applyHighRefreshRate()
        window?.decorView?.post { applyHighRefreshRate() }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        applyLockScreenFlagsIfNeeded(intent)
        NativeNotificationsChannel.handleIntent(intent, applicationContext)
    }

    override fun onStart() {
        super.onStart()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE && screenCaptureCallback == null) {
            try {
                val callback = Activity.ScreenCaptureCallback {
                    runOnUiThread {
                        try {
                            screenSecurityChannel?.invokeMethod("onScreenshotTaken", null)
                        } catch (_: Throwable) {}
                    }
                }
                registerScreenCaptureCallback(mainExecutor, callback)
                screenCaptureCallback = callback
            } catch (_: SecurityException) {
            } catch (_: Throwable) {}
        }
    }

    override fun onResume() {
        super.onResume()
        currentActivityRef = WeakReference(this)
        ApkInstallerHandler.onActivityResume(applicationContext)
        val dm = getSystemService(Context.DISPLAY_SERVICE) as? DisplayManager
        dm?.registerDisplayListener(displayListener, mainHandler)
        applyHighRefreshRate()
        window?.decorView?.post { applyHighRefreshRate() }
    }

    override fun onPause() {
        try {
            android.webkit.CookieManager.getInstance().flush()
        } catch (_: Throwable) {}
        val dm = getSystemService(Context.DISPLAY_SERVICE) as? DisplayManager
        dm?.unregisterDisplayListener(displayListener)
        super.onPause()
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) {
            applyHighRefreshRate()
        }
    }

    override fun dispatchTouchEvent(ev: MotionEvent?): Boolean {
        val handled = super.dispatchTouchEvent(ev)
        val action = ev?.actionMasked
        if (action == MotionEvent.ACTION_UP || action == MotionEvent.ACTION_CANCEL) {
            // Prevent LTPO / OEM Touch-Boost governors from dropping VSYNC to 60Hz/30Hz
            // when the finger is lifted off the screen.
            ensureHighRefreshRateOnTouchEnd()
        }
        return handled
    }

    override fun onStop() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            val callback = screenCaptureCallback as? Activity.ScreenCaptureCallback
            if (callback != null) {
                try {
                    unregisterScreenCaptureCallback(callback)
                } catch (_: Throwable) {}
                screenCaptureCallback = null
            }
        }
        super.onStop()
        if (!CallForegroundService.isRunning && !CallNotificationRenderer.hasActiveRingingCall()) {
            enableCallLockScreenWakeup(false)
        }
        if (!isChangingConfigurations && pendingSoundResult == null) {
            AppIconChannel.applyPendingIfNeeded(applicationContext)
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        screenSecurityChannel = null
        NativeNotificationsChannel.detach()
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onDestroy() {
        if (currentActivityRef?.get() === this) {
            currentActivityRef = null
        }
        BrowserOtpChannel.dispose()
        snapshotExecutor.shutdown()
        super.onDestroy()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        PushDetectorHandler.register(flutterEngine, applicationContext)
        NativeNotificationsChannel.register(flutterEngine, applicationContext)
        ApkInstallerHandler.register(flutterEngine, applicationContext)
        BrowserStorageChannel.register(flutterEngine, applicationContext) { targetUrl, webViewId ->
            resolveTargetWebView(flutterEngine, targetUrl, webViewId)
        }
        BrowserOtpChannel.register(flutterEngine, this)
        DisplayCutoutChannel.register(flutterEngine, this)
        AppIconChannel.register(flutterEngine, applicationContext)
        DeviceSystemChannel.register(flutterEngine, applicationContext)
        MediaMuxerChannel.register(flutterEngine)
        val securityChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "app.theaver.messenger/screen_security"
        )
        screenSecurityChannel = securityChannel
        securityChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "setSecureFlag" -> {
                    val enabled = call.argument<Boolean>("enabled") ?: false
                    runOnUiThread {
                        try {
                            if (enabled) {
                                window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                            } else {
                                window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                            }
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("screen_security_error", e.message, null)
                        }
                    }
                }
                else -> result.notImplemented()
            }
        }
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "app.theaver.messenger/webview_snapshot"
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "captureWebView" -> {
                    val urlArg = call.argument<String>("url")
                    val webViewId = call.argument<Number>("webViewId")?.toLong()
                    val maxWidth = (call.argument<Int>("maxWidth") ?: 960).coerceIn(120, 1080)
                    val quality = (call.argument<Int>("quality") ?: 86).coerceIn(20, 95)
                    val topCropDp = (call.argument<Number>("topCropDp")?.toDouble() ?: 0.0).coerceAtLeast(0.0)
                    runOnUiThread {
                        var bitmap: Bitmap? = null
                        try {
                            val webView = resolveTargetWebView(flutterEngine, urlArg, webViewId)
                            if (webView == null || webView.width <= 0 || webView.height <= 0) {
                                result.success(null)
                                return@runOnUiThread
                            }
                            val scale = (maxWidth.toFloat() / webView.width.toFloat()).coerceIn(0.15f, 1.0f)
                            val rawTopCropPx = (topCropDp * resources.displayMetrics.density).toInt()
                            val effectiveTopCropPx = (rawTopCropPx - webView.scrollY).coerceIn(0, (webView.height * 0.35f).toInt())
                            val visibleHeight = (webView.height - effectiveTopCropPx).coerceAtLeast(1)
                            val outW = (webView.width * scale).toInt().coerceAtLeast(1)
                            val outH = (visibleHeight * scale).toInt().coerceAtLeast(1)
                            val bmp = Bitmap.createBitmap(outW, outH, Bitmap.Config.ARGB_8888)
                            bitmap = bmp
                            val canvas = Canvas(bmp)
                            canvas.scale(scale, scale)
                            canvas.translate(-webView.scrollX.toFloat(), -(webView.scrollY + effectiveTopCropPx).toFloat())
                            webView.draw(canvas)
                            snapshotExecutor.execute {
                                val bytes = try {
                                    val out = ByteArrayOutputStream()
                                    bmp.compress(Bitmap.CompressFormat.JPEG, quality, out)
                                    out.toByteArray()
                                } catch (_: Throwable) {
                                    null
                                } finally {
                                    if (!bmp.isRecycled) {
                                        bmp.recycle()
                                    }
                                }
                                mainHandler.post { result.success(bytes) }
                            }
                        } catch (_: Throwable) {
                            bitmap?.let {
                                if (!it.isRecycled) {
                                    it.recycle()
                                }
                            }
                            result.success(null)
                        }
                    }
                }
                "setWebViewInteractionLocked" -> {
                    val urlArg = call.argument<String>("url")
                    val webViewId = call.argument<Number>("webViewId")?.toLong()
                    val locked = call.argument<Boolean>("locked") ?: false
                    runOnUiThread {
                        try {
                            val targetWv = resolveTargetWebView(flutterEngine, urlArg, webViewId)
                            if (locked) {
                                if (targetWv != null) {
                                    // Halts active kinetic fling scrolling and cancels in-flight touches.
                                    targetWv.flingScroll(0, 0)
                                    targetWv.scrollTo(targetWv.scrollX, targetWv.scrollY)
                                    val now = SystemClock.uptimeMillis()
                                    val cancelEvt = MotionEvent.obtain(
                                        now,
                                        now,
                                        MotionEvent.ACTION_CANCEL,
                                        0f,
                                        0f,
                                        0
                                    )
                                    targetWv.dispatchTouchEvent(cancelEvt)
                                    cancelEvt.recycle()
                                    lockedWebViews.add(targetWv)
                                    targetWv.setOnTouchListener { _, _ -> true }
                                }
                            } else {
                                targetWv?.let { wv ->
                                    wv.setOnTouchListener(null)
                                    lockedWebViews.remove(wv)
                                }
                            }
                            result.success(true)
                        } catch (_: Throwable) {
                            result.success(false)
                        }
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun resolveTargetWebView(
        flutterEngine: FlutterEngine,
        targetUrl: String?,
        webViewId: Long?,
    ): WebView? {
        if (webViewId != null) {
            val byId = try {
                @Suppress("DEPRECATION")
                WebViewFlutterAndroidExternalApi.getWebView(flutterEngine, webViewId)
            } catch (_: Throwable) {
                null
            }
            if (byId != null) return byId
        }
        return findTargetWebView(window?.decorView, targetUrl)
    }

    private fun findTargetWebView(root: View?, targetUrl: String?): WebView? {
        if (root == null) return null
        val candidates = ArrayList<WebView>()
        collectVisibleWebViews(root, candidates)
        if (candidates.isEmpty()) return null
        val query = targetUrl?.trim().orEmpty()
        if (query.isNotEmpty()) {
            val exact = candidates.firstOrNull { (it.url ?: "") == query }
            if (exact != null) return exact
            val queryHost = try {
                Uri.parse(query).host.orEmpty()
            } catch (_: Exception) {
                ""
            }
            if (queryHost.isNotEmpty()) {
                val hostMatch = candidates.firstOrNull {
                    val host = try {
                        Uri.parse(it.url ?: "").host.orEmpty()
                    } catch (_: Exception) {
                        ""
                    }
                    host.equals(queryHost, ignoreCase = true)
                }
                if (hostMatch != null) return hostMatch
            }
        }
        return candidates.maxByOrNull { it.width.toLong() * it.height.toLong() }
    }

    private fun collectVisibleWebViews(view: View, out: MutableList<WebView>) {
        if (!view.isShown || view.width <= 0 || view.height <= 0) return
        if (view is WebView) {
            out.add(view)
            return
        }
        if (view is ViewGroup) {
            for (i in 0 until view.childCount) {
                collectVisibleWebViews(view.getChildAt(i), out)
            }
        }
    }

    /**
     * Locks the highest supported display refresh rate (90Hz / 120Hz / 144Hz) on both
     * the Window (preferredDisplayModeId / preferredRefreshRate) and the FlutterSurfaceView's
     * Surface (Surface.setFrameRate), preventing Android's Touch-Boost / LTPO governor from
     * throttling the app down to 60Hz/30Hz as soon as the user lifts their finger (ACTION_UP).
     */
    private fun applyHighRefreshRate() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return
        try {
            val currentDisplay: Display = (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                try {
                    display
                } catch (_: Exception) {
                    null
                }
            } else {
                null
            }) ?: @Suppress("DEPRECATION") windowManager.defaultDisplay ?: return

            val supportedModes = currentDisplay.supportedModes
            if (supportedModes.isNullOrEmpty()) return

            val activeMode = currentDisplay.mode
            val sameResolutionModes = if (activeMode != null) {
                supportedModes.filter {
                    it.physicalWidth == activeMode.physicalWidth &&
                            it.physicalHeight == activeMode.physicalHeight
                }
            } else {
                emptyList()
            }

            val candidateModes = if (sameResolutionModes.isNotEmpty()) {
                sameResolutionModes
            } else {
                supportedModes.toList()
            }

            val bestMode = candidateModes.maxWithOrNull(
                compareBy<Display.Mode> { it.refreshRate }
                    .thenBy { it.physicalWidth.toLong() * it.physicalHeight.toLong() }
            ) ?: return

            targetRefreshRateHz = bestMode.refreshRate
            targetDisplayModeId = bestMode.modeId

            val win = window ?: return
            val params = win.attributes
            if (params.preferredDisplayModeId != bestMode.modeId ||
                abs(params.preferredRefreshRate - bestMode.refreshRate) > 0.01f
            ) {
                params.preferredDisplayModeId = bestMode.modeId
                params.preferredRefreshRate = bestMode.refreshRate
                win.attributes = params
            }

            val decorView = win.decorView
            bindSurfaceViewsForHighRefreshRate(decorView, bestMode.refreshRate)
        } catch (_: Exception) {}
    }

    private fun ensureHighRefreshRateOnTouchEnd() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return
        try {
            if (targetDisplayModeId == 0 || targetRefreshRateHz <= 60f) {
                applyHighRefreshRate()
                return
            }
            val win = window ?: return
            val params = win.attributes
            if (params.preferredDisplayModeId != targetDisplayModeId ||
                abs(params.preferredRefreshRate - targetRefreshRateHz) > 0.01f
            ) {
                params.preferredDisplayModeId = targetDisplayModeId
                params.preferredRefreshRate = targetRefreshRateHz
                win.attributes = params
            }

            val sv = cachedFlutterSurfaceViewRef?.get()
            if (sv != null && sv.isAttachedToWindow) {
                applySurfaceFrameRate(sv.holder.surface, targetRefreshRateHz)
            } else {
                bindSurfaceViewsForHighRefreshRate(win.decorView, targetRefreshRateHz)
            }
        } catch (_: Exception) {}
    }

    private fun bindSurfaceViewsForHighRefreshRate(root: View?, refreshRate: Float) {
        if (root == null || refreshRate <= 0f) return
        if (root is SurfaceView) {
            cachedFlutterSurfaceViewRef = WeakReference(root)
            val holder = root.holder
            if (holder != null) {
                applySurfaceFrameRate(holder.surface, refreshRate)
                if (hookedSurfaceHolders.add(holder)) {
                    holder.addCallback(object : SurfaceHolder.Callback {
                        override fun surfaceCreated(h: SurfaceHolder) {
                            val hz = if (targetRefreshRateHz > 0f) targetRefreshRateHz else refreshRate
                            applySurfaceFrameRate(h.surface, hz)
                        }

                        override fun surfaceChanged(
                            h: SurfaceHolder,
                            format: Int,
                            width: Int,
                            height: Int
                        ) {
                            val hz = if (targetRefreshRateHz > 0f) targetRefreshRateHz else refreshRate
                            applySurfaceFrameRate(h.surface, hz)
                        }

                        override fun surfaceDestroyed(h: SurfaceHolder) {}
                    })
                }
            }
        } else if (root is ViewGroup) {
            for (i in 0 until root.childCount) {
                bindSurfaceViewsForHighRefreshRate(root.getChildAt(i), refreshRate)
            }
        }
    }

    private fun applySurfaceFrameRate(surface: Surface?, refreshRate: Float) {
        if (surface == null || !surface.isValid || refreshRate <= 0f) return
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                surface.setFrameRate(
                    refreshRate,
                    Surface.FRAME_RATE_COMPATIBILITY_DEFAULT,
                    Surface.CHANGE_FRAME_RATE_ALWAYS
                )
            } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                surface.setFrameRate(
                    refreshRate,
                    Surface.FRAME_RATE_COMPATIBILITY_DEFAULT
                )
            }
        } catch (_: Exception) {}
    }

    /**
     * Перехватываем результат системного диалога записи экрана (MediaProjection) ДО того,
     * как super.onActivityResult передаст его во фрагмент flutter_webrtc.
     * На Android 10–15 вызов getMediaProjection() требует активного ForegroundService
     * с типом FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION.
     */
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == REQUEST_PICK_SOUND) {
            deliverPickedSound(resultCode, data)
            return
        }
        if (BrowserOtpChannel.handleActivityResult(requestCode, resultCode, data)) {
            return
        }
        val armedAt = pendingScreenShareCaptureArmedAtMs
        if (armedAt > 0L) {
            pendingScreenShareCaptureArmedAtMs = 0L
            val withinTtl = (android.os.SystemClock.elapsedRealtime() - armedAt) <= 30_000L
            if (withinTtl && resultCode == Activity.RESULT_OK && data != null && CallForegroundService.isRunning) {
                CallForegroundService.promoteToMediaProjection(applicationContext)
            }
        }
        super.onActivityResult(requestCode, resultCode, data)
    }

    // ===================== System notification sound picker =====================

    private var pendingSoundResult: MethodChannel.Result? = null

    /**
     * Opens the system ringtone picker (TYPE_NOTIFICATION), like Telegram does for
     * per-chat notification sounds. Result map: {cancelled, uri, title} where
     * uri == null means "system default" and uri == "" means "silent".
     */
    fun pickNotificationSound(currentUri: String?, result: MethodChannel.Result) {
        pendingSoundResult?.success(mapOf("cancelled" to true))
        pendingSoundResult = result
        val isEn = NotificationStore(this).locale.startsWith("en", ignoreCase = true)
        try {
            val intent = Intent(RingtoneManager.ACTION_RINGTONE_PICKER).apply {
                putExtra(RingtoneManager.EXTRA_RINGTONE_TYPE, RingtoneManager.TYPE_NOTIFICATION)
                putExtra(RingtoneManager.EXTRA_RINGTONE_SHOW_DEFAULT, true)
                putExtra(RingtoneManager.EXTRA_RINGTONE_SHOW_SILENT, true)
                putExtra(RingtoneManager.EXTRA_RINGTONE_DEFAULT_URI, Settings.System.DEFAULT_NOTIFICATION_URI)
                putExtra(RingtoneManager.EXTRA_RINGTONE_TITLE, if (isEn) "Notification sound" else "Звук уведомлений")
                val existing: Uri? = when {
                    currentUri == null -> Settings.System.DEFAULT_NOTIFICATION_URI
                    currentUri.isEmpty() -> null
                    else -> Uri.parse(currentUri)
                }
                putExtra(RingtoneManager.EXTRA_RINGTONE_EXISTING_URI, existing)
            }
            startActivityForResult(intent, REQUEST_PICK_SOUND)
        } catch (e: Exception) {
            pendingSoundResult = null
            result.error("picker_unavailable", e.message, null)
        }
    }

    private fun deliverPickedSound(resultCode: Int, data: Intent?) {
        val result = pendingSoundResult ?: return
        pendingSoundResult = null
        if (resultCode != Activity.RESULT_OK || data == null) {
            result.success(mapOf("cancelled" to true))
            return
        }
        val isEn = NotificationStore(this).locale.startsWith("en", ignoreCase = true)
        val picked: Uri? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            data.getParcelableExtra(RingtoneManager.EXTRA_RINGTONE_PICKED_URI, Uri::class.java)
        } else {
            @Suppress("DEPRECATION")
            data.getParcelableExtra(RingtoneManager.EXTRA_RINGTONE_PICKED_URI)
        }
        when {
            picked == null -> result.success(mapOf("cancelled" to false, "uri" to "", "title" to if (isEn) "Silent" else "Без звука"))
            picked == Settings.System.DEFAULT_NOTIFICATION_URI ->
                result.success(mapOf("cancelled" to false, "uri" to null, "title" to if (isEn) "Default" else "По умолчанию"))
            else -> {
                val title = try {
                    RingtoneManager.getRingtone(this, picked)?.getTitle(this)
                } catch (_: Exception) {
                    null
                }
                result.success(mapOf("cancelled" to false, "uri" to picked.toString(), "title" to (title ?: if (isEn) "Ringtone" else "Мелодия")))
            }
        }
    }

    fun enableCallLockScreenWakeup(enable: Boolean) {
        runOnUiThread {
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
                    setShowWhenLocked(enable)
                    setTurnScreenOn(enable)
                    if (enable) {
                        val km = getSystemService(Context.KEYGUARD_SERVICE) as? KeyguardManager
                        if (km != null && !km.isKeyguardSecure) {
                            km.requestDismissKeyguard(this, null)
                        }
                    }
                } else {
                    @Suppress("DEPRECATION")
                    if (enable) {
                        window.addFlags(
                            WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or
                                    WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON or
                                    WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON
                        )
                    } else {
                        window.clearFlags(
                            WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or
                                    WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON or
                                    WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON
                        )
                    }
                }
                if (enable) {
                    window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                } else {
                    window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                }
            } catch (_: Exception) {}
        }
    }

    private fun applyLockScreenFlagsIfNeeded(intent: Intent?) {
        val payload = intent?.getStringExtra("payload") ?: ""
        val tapPayload = intent?.getStringExtra(ChatNotificationRenderer.EXTRA_TAP_PAYLOAD) ?: ""
        val isCallIntent = payload.contains("incoming_call") ||
                payload.startsWith("call_") ||
                tapPayload.contains("incoming_call") ||
                tapPayload.contains("active_call") ||
                intent?.action == "app.theaver.messenger.OPEN_ACTIVE_CALL" ||
                intent?.getBooleanExtra("is_incoming_call", false) == true
        if (isCallIntent) {
            enableCallLockScreenWakeup(true)
        }
    }
}
