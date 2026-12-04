package app.theaver.messenger.notifications

import android.app.Notification
import android.content.ComponentName
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.util.Log
import java.util.Locale

/**
 * Telegram-style multi-OEM launcher app icon badge updater for Android.
 *
 * Dynamically resolves the currently enabled launcher component (essential because
 * Theaver switches between 20 launcher `<activity-alias>` components for custom app icons)
 * and updates OEM launcher badges (Huawei/Honor, Samsung, Sony, OPPO/Realme/OnePlus,
 * Vivo/iQOO, Xiaomi/MIUI/HyperOS, ASUS, HTC, ZUK, Nova/Apex) safely without ever throwing.
 */
object AppBadgeUpdater {
    private const val TAG = "AppBadgeUpdater"
    private const val DEFAULT_LAUNCHER_CLASS = "app.theaver.messenger.Launcher_bordo_ivory"
    private const val FLAG_RECEIVER_INCLUDE_BACKGROUND = 0x01000000

    /**
     * Resolves the currently active launcher `<activity-alias>` or main launcher activity class name.
     */
    fun resolveLauncherClassName(context: Context): String {
        val pm = context.packageManager
        val pkg = context.packageName
        try {
            val launchIntent = pm.getLaunchIntentForPackage(pkg)
            val cls = launchIntent?.component?.className
            if (!cls.isNullOrBlank()) return cls
        } catch (_: Throwable) {}

        try {
            val intent = Intent(Intent.ACTION_MAIN).apply {
                addCategory(Intent.CATEGORY_LAUNCHER)
                setPackage(pkg)
            }
            val activities = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                pm.queryIntentActivities(intent, PackageManager.ResolveInfoFlags.of(0))
            } else {
                @Suppress("DEPRECATION")
                pm.queryIntentActivities(intent, 0)
            }
            val match = activities.firstOrNull { it.activityInfo?.enabled != false }
                ?: activities.firstOrNull()
            val name = match?.activityInfo?.name
            if (!name.isNullOrBlank()) return name
        } catch (_: Throwable) {}

        return DEFAULT_LAUNCHER_CLASS
    }

    /**
     * Applies [rawCount] to the device's OEM launcher badge if supported.
     * Always clamps negative values to 0 and never throws on restricted OEMs.
     */
    fun applyCount(context: Context, rawCount: Int) {
        val appContext = context.applicationContext
        val count = rawCount.coerceAtLeast(0)
        val pkg = appContext.packageName
        val launcherClass = resolveLauncherClassName(appContext)
        val manufacturer = (Build.MANUFACTURER ?: "").lowercase(Locale.ROOT)
        val brand = (Build.BRAND ?: "").lowercase(Locale.ROOT)

        try {
            when {
                manufacturer.contains("huawei") || brand.contains("huawei") ||
                    manufacturer.contains("honor") || brand.contains("honor") -> {
                    applyHuaweiHonor(appContext, pkg, launcherClass, count)
                }
                manufacturer.contains("samsung") || brand.contains("samsung") -> {
                    applySamsung(appContext, pkg, launcherClass, count)
                }
                manufacturer.contains("sony") || brand.contains("sony") -> {
                    applySony(appContext, pkg, launcherClass, count)
                }
                manufacturer.contains("oppo") || brand.contains("oppo") ||
                    manufacturer.contains("realme") || brand.contains("realme") ||
                    manufacturer.contains("oneplus") || brand.contains("oneplus") -> {
                    applyOppoFamily(appContext, pkg, launcherClass, count)
                }
                manufacturer.contains("vivo") || brand.contains("vivo") ||
                    manufacturer.contains("iqoo") || brand.contains("iqoo") -> {
                    applyVivo(appContext, pkg, launcherClass, count)
                }
                manufacturer.contains("htc") || brand.contains("htc") -> {
                    applyHtc(appContext, pkg, launcherClass, count)
                }
                manufacturer.contains("zuk") || manufacturer.contains("lenovo") -> {
                    applyZuk(appContext, count)
                }
                else -> {
                    // Covers ASUS, Nova/Tesla, Apex, and generic launchers supporting BADGE_COUNT_UPDATE.
                    applyGenericBroadcast(appContext, pkg, launcherClass, count)
                }
            }
        } catch (e: Throwable) {
            Log.d(TAG, "OEM badge update skipped: ${e.message}")
        }
    }

    /**
     * Applies exact unread count to MIUI / HyperOS notifications via Xiaomi's ExtraNotification API.
     */
    fun applyToMiuiNotification(notification: Notification, rawCount: Int) {
        val count = rawCount.coerceAtLeast(0)
        try {
            val field = notification.javaClass.getDeclaredField("extraNotification")
            field.isAccessible = true
            val extra = field.get(notification) ?: return
            val method = extra.javaClass.getDeclaredMethod("setMessageCount", Int::class.javaPrimitiveType)
            method.invoke(extra, count)
        } catch (_: Throwable) {
            // Not MIUI / HyperOS or API unavailable — harmless no-op.
        }
    }

    private fun applyHuaweiHonor(context: Context, pkg: String, cls: String, count: Int) {
        val bundle = Bundle().apply {
            putString("package", pkg)
            putString("class", cls)
            putInt("badgenumber", count)
        }
        val uris = listOf(
            "content://com.huawei.android.launcher.settings/badge/",
            "content://com.hihonor.android.launcher.settings/badge/",
        )
        for (rawUri in uris) {
            try {
                context.contentResolver.call(Uri.parse(rawUri), "change_badge", null, bundle)
            } catch (_: Throwable) {}
        }
    }

    private fun applySamsung(context: Context, pkg: String, cls: String, count: Int) {
        try {
            val intent = Intent("android.intent.action.BADGE_COUNT_UPDATE").apply {
                putExtra("badge_count", count)
                putExtra("badge_count_package_name", pkg)
                putExtra("badge_count_class_name", cls)
                addFlags(FLAG_RECEIVER_INCLUDE_BACKGROUND)
            }
            context.sendBroadcast(intent)
        } catch (_: Throwable) {}

        // TouchWiz / older One UI ContentProvider fallback (no-op on newer One UI).
        try {
            val uri = Uri.parse("content://com.sec.badge/apps")
            val cv = ContentValues().apply {
                put("package", pkg)
                put("class", cls)
                put("badgecount", count)
            }
            val updated = context.contentResolver.update(
                uri,
                cv,
                "package=? AND class=?",
                arrayOf(pkg, cls),
            )
            if (updated == 0) {
                context.contentResolver.insert(uri, cv)
            }
        } catch (_: Throwable) {}
    }

    private fun applySony(context: Context, pkg: String, cls: String, count: Int) {
        try {
            val intent = Intent("com.sonyericsson.home.action.UPDATE_BADGE").apply {
                putExtra("com.sonyericsson.home.intent.extra.badge.PACKAGE_NAME", pkg)
                putExtra("com.sonyericsson.home.intent.extra.badge.ACTIVITY_NAME", cls)
                putExtra("com.sonyericsson.home.intent.extra.badge.MESSAGE", if (count > 0) count.toString() else "")
                putExtra("com.sonyericsson.home.intent.extra.badge.SHOW_MESSAGE", count > 0)
                addFlags(FLAG_RECEIVER_INCLUDE_BACKGROUND)
            }
            context.sendBroadcast(intent)
        } catch (_: Throwable) {}

        try {
            val cv = ContentValues().apply {
                put("badge_count", count)
                put("package_name", pkg)
                put("activity_name", cls)
            }
            context.contentResolver.insert(
                Uri.parse("content://com.sonymobile.home.resourceprovider/badge"),
                cv,
            )
        } catch (_: Throwable) {}
    }

    private fun applyOppoFamily(context: Context, pkg: String, cls: String, count: Int) {
        try {
            val extras = Bundle().apply {
                putInt("app_badge_count", count)
            }
            context.contentResolver.call(
                Uri.parse("content://com.android.badge/badge"),
                "setAppBadgeCount",
                null,
                extras,
            )
        } catch (_: Throwable) {}

        try {
            val intent = Intent("com.oppo.unsettledevent").apply {
                putExtra("pakeageName", pkg)
                putExtra("number", count)
                putExtra("upgradeNumber", count)
                addFlags(FLAG_RECEIVER_INCLUDE_BACKGROUND)
            }
            context.sendBroadcast(intent)
        } catch (_: Throwable) {}

        applyGenericBroadcast(context, pkg, cls, count)
    }

    private fun applyVivo(context: Context, pkg: String, cls: String, count: Int) {
        try {
            val intent = Intent("launcher.action.CHANGE_APPLICATION_NOTIFICATION_NUM").apply {
                putExtra("packageName", pkg)
                putExtra("className", cls)
                putExtra("notificationNum", count)
                addFlags(FLAG_RECEIVER_INCLUDE_BACKGROUND)
            }
            context.sendBroadcast(intent)
        } catch (_: Throwable) {}
    }

    private fun applyHtc(context: Context, pkg: String, cls: String, count: Int) {
        try {
            val intent = Intent("com.htc.launcher.action.SET_NOTIFICATION").apply {
                putExtra("com.htc.launcher.extra.COMPONENT", ComponentName(pkg, cls).flattenToShortString())
                putExtra("com.htc.launcher.extra.COUNT", count)
                addFlags(FLAG_RECEIVER_INCLUDE_BACKGROUND)
            }
            context.sendBroadcast(intent)
        } catch (_: Throwable) {}
    }

    private fun applyZuk(context: Context, count: Int) {
        try {
            val extras = Bundle().apply {
                putInt("app_badge_count", count)
            }
            context.contentResolver.call(
                Uri.parse("content://com.android.badge/badge"),
                "setAppBadgeCount",
                null,
                extras,
            )
        } catch (_: Throwable) {}
    }

    private fun applyGenericBroadcast(context: Context, pkg: String, cls: String, count: Int) {
        try {
            val intent = Intent("android.intent.action.BADGE_COUNT_UPDATE").apply {
                putExtra("badge_count", count)
                putExtra("badge_count_package_name", pkg)
                putExtra("badge_count_class_name", cls)
                addFlags(FLAG_RECEIVER_INCLUDE_BACKGROUND)
            }
            context.sendBroadcast(intent)
        } catch (_: Throwable) {}
    }
}
