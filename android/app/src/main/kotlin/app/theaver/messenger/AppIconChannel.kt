package app.theaver.messenger

import android.app.Activity
import android.app.ActivityManager
import android.content.ComponentName
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.util.Log
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * Manages runtime launcher `<activity-alias>` switching for the 20 Theaver app icons.
 *
 * Switching is deferred until `MainActivity.onStop()` so AOSP launchers do not
 * minimize or restart the app abruptly while the user is still inside settings.
 */
object AppIconChannel {
    private const val TAG = "AppIconChannel"
    private const val CHANNEL_NAME = "app.theaver.messenger/app_icon"
    private const val PREFS_NAME = "theaver_app_icon_prefs"
    private const val KEY_PENDING_ICON = "pending_app_icon_id"
    private const val KEY_APPLIED_ICON = "applied_app_icon_id"
    const val DEFAULT_ICON_ID = "bordo_ivory"

    val ALL_ICON_IDS = listOf(
        "bordo_ivory",
        "graphite_copper",
        "royal_crown",
        "latte_crema",
        "honey_comb",
        "gta6_vice",
        "gta6_ocean_drive",
        "prism_glitch",
        "halftone_pop",
        "origami_layers",
        "stained_glass",
        "holo_pearl",
        "pixel_crt",
        "constellation",
        "sunrise_peaks",
        "spring_sakura",
        "summer_meadow",
        "autumn_leaves",
        "winter_scarf",
        "northern_aurora",
    )

    fun register(flutterEngine: FlutterEngine, context: Context) {
        val appContext = context.applicationContext
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            CHANNEL_NAME
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "scheduleAppIcon" -> {
                    val iconId = call.argument<String>("iconId")?.trim().orEmpty()
                    if (!ALL_ICON_IDS.contains(iconId)) {
                        result.error("INVALID_ICON", "Unknown app icon id: $iconId", null)
                        return@setMethodCallHandler
                    }
                    try {
                        val prefs = appContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                        val activeNow = resolveEnabledIconId(appContext)
                        if (activeNow == iconId) {
                            prefs.edit()
                                .remove(KEY_PENDING_ICON)
                                .putString(KEY_APPLIED_ICON, iconId)
                                .apply()
                        } else {
                            prefs.edit()
                                .putString(KEY_PENDING_ICON, iconId)
                                .apply()
                        }
                        MainActivity.getCurrentActivity()?.let { activity ->
                            activity.runOnUiThread { applyTaskDescription(activity, iconId) }
                        }
                        result.success(true)
                    } catch (e: Exception) {
                        Log.w(TAG, "Failed to schedule app icon", e)
                        result.error("SCHEDULE_ERROR", e.message, null)
                    }
                }

                "getCurrentAppIcon" -> {
                    try {
                        val prefs = appContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                        val pending = prefs.getString(KEY_PENDING_ICON, null)
                        if (pending != null && ALL_ICON_IDS.contains(pending)) {
                            result.success(pending)
                        } else {
                            result.success(resolveEnabledIconId(appContext))
                        }
                    } catch (e: Exception) {
                        result.success(DEFAULT_ICON_ID)
                    }
                }

                else -> result.notImplemented()
            }
        }
    }

    fun applyPendingIfNeeded(context: Context) {
        val appContext = context.applicationContext
        val prefs = appContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val pendingId = prefs.getString(KEY_PENDING_ICON, null) ?: return
        if (!ALL_ICON_IDS.contains(pendingId)) {
            prefs.edit().remove(KEY_PENDING_ICON).apply()
            return
        }

        val pm = appContext.packageManager
        val pkg = appContext.packageName
        val targetComponent = ComponentName(pkg, "$pkg.Launcher_$pendingId")

        try {
            if (pm.getComponentEnabledSetting(targetComponent) != PackageManager.COMPONENT_ENABLED_STATE_ENABLED) {
                pm.setComponentEnabledSetting(
                    targetComponent,
                    PackageManager.COMPONENT_ENABLED_STATE_ENABLED,
                    PackageManager.DONT_KILL_APP
                )
            }

            for (otherId in ALL_ICON_IDS) {
                if (otherId == pendingId) continue
                val otherComp = ComponentName(pkg, "$pkg.Launcher_$otherId")
                val state = pm.getComponentEnabledSetting(otherComp)
                val isCurrentlyEnabled = state == PackageManager.COMPONENT_ENABLED_STATE_ENABLED ||
                    (otherId == DEFAULT_ICON_ID && state == PackageManager.COMPONENT_ENABLED_STATE_DEFAULT)
                if (isCurrentlyEnabled) {
                    pm.setComponentEnabledSetting(
                        otherComp,
                        PackageManager.COMPONENT_ENABLED_STATE_DISABLED,
                        PackageManager.DONT_KILL_APP
                    )
                }
            }

            prefs.edit()
                .remove(KEY_PENDING_ICON)
                .putString(KEY_APPLIED_ICON, pendingId)
                .apply()

            // Re-apply launcher badge onto the newly enabled activity-alias.
            val notifStore = app.theaver.messenger.notifications.NotificationStore(appContext)
            val badgeCount = if (notifStore.badgeEnabled) notifStore.lastBadgeCount else 0
            app.theaver.messenger.notifications.AppBadgeUpdater.applyCount(appContext, badgeCount)
        } catch (e: Exception) {
            Log.w(TAG, "Failed to apply pending app icon $pendingId", e)
        }
    }

    private fun resolveEnabledIconId(context: Context): String {
        val pm = context.packageManager
        val pkg = context.packageName
        for (iconId in ALL_ICON_IDS) {
            val state = pm.getComponentEnabledSetting(ComponentName(pkg, "$pkg.Launcher_$iconId"))
            if (state == PackageManager.COMPONENT_ENABLED_STATE_ENABLED) {
                return iconId
            }
        }
        val defaultState = pm.getComponentEnabledSetting(ComponentName(pkg, "$pkg.Launcher_$DEFAULT_ICON_ID"))
        if (defaultState == PackageManager.COMPONENT_ENABLED_STATE_DEFAULT) {
            return DEFAULT_ICON_ID
        }
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        return prefs.getString(KEY_APPLIED_ICON, DEFAULT_ICON_ID) ?: DEFAULT_ICON_ID
    }

    fun applyCurrentTaskDescription(activity: Activity) {
        try {
            val prefs = activity.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            val activeId = prefs.getString(KEY_PENDING_ICON, null)
                ?.takeIf { ALL_ICON_IDS.contains(it) }
                ?: resolveEnabledIconId(activity.applicationContext)
            applyTaskDescription(activity, activeId)
        } catch (e: Exception) {
            Log.w(TAG, "Failed to apply initial task description icon", e)
        }
    }

    @Suppress("DEPRECATION")
    fun applyTaskDescription(activity: Activity, iconId: String) {
        try {
            val resName = if (iconId == DEFAULT_ICON_ID) {
                "ic_launcher"
            } else {
                "ic_launcher_$iconId"
            }
            val resId = activity.resources.getIdentifier(resName, "mipmap", activity.packageName)
            if (resId == 0) return
            val td = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                ActivityManager.TaskDescription.Builder()
                    .setLabel("Theaver")
                    .setIcon(resId)
                    .build()
            } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                ActivityManager.TaskDescription("Theaver", resId)
            } else {
                return
            }
            activity.setTaskDescription(td)
        } catch (e: Exception) {
            Log.w(TAG, "Failed to update task description icon for $iconId", e)
        }
    }
}
