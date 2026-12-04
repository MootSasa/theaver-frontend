package app.theaver.messenger

import android.content.Context
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.Build
import android.os.Environment
import android.os.StatFs
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * Exposes lightweight native network-type detection (Wi-Fi / Cellular / Roaming / None)
 * and device disk space metrics (StatFs) for Data & Storage management.
 */
object DeviceSystemChannel {
    private const val NETWORK_CHANNEL = "app.theaver.messenger/network"
    private const val STORAGE_CHANNEL = "app.theaver.messenger/storage"

    fun register(flutterEngine: FlutterEngine, appContext: Context) {
        val messenger = flutterEngine.dartExecutor.binaryMessenger

        MethodChannel(messenger, NETWORK_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "getNetworkType" -> {
                    try {
                        result.success(resolveNetworkType(appContext))
                    } catch (_: Throwable) {
                        result.success("wifi")
                    }
                }
                else -> result.notImplemented()
            }
        }

        MethodChannel(messenger, STORAGE_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "getDiskSpace" -> {
                    try {
                        val stat = StatFs(Environment.getDataDirectory().path)
                        val totalBytes = stat.totalBytes
                        val availableBytes = stat.availableBytes
                        val freeBytes = stat.freeBytes
                        result.success(
                            mapOf(
                                "totalBytes" to totalBytes,
                                "availableBytes" to availableBytes,
                                "freeBytes" to freeBytes
                            )
                        )
                    } catch (e: Throwable) {
                        result.error("disk_space_error", e.message, null)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    @Suppress("DEPRECATION")
    private fun resolveNetworkType(context: Context): String {
        val cm = context.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
            ?: return "none"

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            val activeNetwork = cm.activeNetwork ?: return "none"
            val caps = cm.getNetworkCapabilities(activeNetwork) ?: return "none"
            if (!caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)) {
                return "none"
            }
            if (caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) ||
                caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET)
            ) {
                return "wifi"
            }
            if (caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR)) {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P &&
                    !caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_ROAMING)
                ) {
                    return "roaming"
                }
                return "cellular"
            }
            // VPN or other transport — fall back to active networkInfo roaming hint if cellular
            val info = cm.activeNetworkInfo
            if (info != null && info.isRoaming) return "roaming"
            return "wifi"
        } else {
            val info = cm.activeNetworkInfo ?: return "none"
            if (!info.isConnected) return "none"
            if (info.type == ConnectivityManager.TYPE_WIFI ||
                info.type == ConnectivityManager.TYPE_ETHERNET
            ) {
                return "wifi"
            }
            if (info.isRoaming) return "roaming"
            return "cellular"
        }
    }
}
