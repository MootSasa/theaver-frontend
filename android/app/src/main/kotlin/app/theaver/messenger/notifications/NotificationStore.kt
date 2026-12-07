package app.theaver.messenger.notifications

import android.app.NotificationManager
import android.content.Context
import android.content.SharedPreferences
import android.os.Build
import androidx.core.content.pm.ShortcutManagerCompat
import org.json.JSONArray
import org.json.JSONObject
import java.io.File

/**
 * Native notification state shared by the push services, the action receiver and
 * the Flutter MethodChannel. Stored in a private SharedPreferences file so it is
 * available in a cold process started by FCM/HMS.
 */
internal class NotificationStore(context: Context) {

    private val appContext: Context = context.applicationContext
    private val prefs: SharedPreferences =
        appContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)

    // ---------------- configuration (written by Flutter) ----------------

    var baseUrl: String
        get() = prefs.getString(KEY_BASE_URL, "") ?: ""
        set(v) = prefs.edit().putString(KEY_BASE_URL, v).apply()

    var storageUrl: String
        get() = prefs.getString(KEY_STORAGE_URL, "") ?: ""
        set(v) = prefs.edit().putString(KEY_STORAGE_URL, v).apply()

    var authToken: String
        get() = prefs.getString(KEY_TOKEN, "") ?: ""
        set(v) = prefs.edit().putString(KEY_TOKEN, v).apply()

    var userId: String
        get() = prefs.getString(KEY_USER_ID, "") ?: ""
        set(v) = prefs.edit().putString(KEY_USER_ID, v).apply()

    var deviceId: String
        get() = prefs.getString(KEY_DEVICE_ID, "") ?: ""
        set(v) = prefs.edit().putString(KEY_DEVICE_ID, v).apply()

    var locale: String
        get() = prefs.getString(KEY_LOCALE, "ru") ?: "ru"
        set(v) = prefs.edit().putString(KEY_LOCALE, v).apply()

    var appBuild: Int
        get() = prefs.getInt(KEY_APP_BUILD, 0)
        set(v) = prefs.edit().putInt(KEY_APP_BUILD, v).apply()

    var notifiedUpdateBuild: Int
        get() = prefs.getInt(KEY_NOTIFIED_UPDATE_BUILD, 0)
        set(v) {
            prefs.edit().putInt(KEY_NOTIFIED_UPDATE_BUILD, v).commit()
        }

    var badgeEnabled: Boolean
        get() = prefs.getBoolean(KEY_BADGE_ENABLED, true)
        set(v) = prefs.edit().putBoolean(KEY_BADGE_ENABLED, v).apply()

    var badgeMode: String
        get() = prefs.getString(KEY_BADGE_MODE, "messages") ?: "messages"
        set(v) = prefs.edit().putString(KEY_BADGE_MODE, v.ifBlank { "messages" }).apply()

    var lastBadgeCount: Int
        get() = prefs.getInt(KEY_LAST_BADGE_COUNT, 0).coerceAtLeast(0)
        set(v) = prefs.edit().putInt(KEY_LAST_BADGE_COUNT, v.coerceAtLeast(0)).apply()

    var repeatIntervalMinutes: Int
        get() = prefs.getInt(KEY_REPEAT_MINUTES, 0).coerceAtLeast(0)
        set(v) = prefs.edit().putInt(KEY_REPEAT_MINUTES, v.coerceAtLeast(0)).apply()

    /**
     * Atomically updates native notification configuration and purges per-account
     * caches, histories, and Android conversation shortcuts on account switch or logout.
     * Returns true when locale changed so callers can refresh localized channel names.
     */
    fun configure(
        baseUrl: String?,
        storageUrl: String?,
        token: String,
        userId: String,
        deviceId: String?,
        locale: String?,
        appBuild: Int,
        badgeEnabled: Boolean?,
        accountTokens: Map<String, String>? = null,
        clearSession: Boolean = false,
    ): Boolean = synchronized(lock) {
        val prevUser = prefs.getString(KEY_USER_ID, "") ?: ""
        val prevLocale = prefs.getString(KEY_LOCALE, "ru") ?: "ru"
        val accountSwitched = prevUser.isNotEmpty() && userId.isNotEmpty() && prevUser != userId
        val shouldPurge = clearSession || accountSwitched

        val editor = prefs.edit()
        if (shouldPurge) {
            val allKeys = prefs.all.keys.toList()
            for (k in allKeys) {
                if (k.startsWith(KEY_HISTORY_PREFIX) ||
                    k.startsWith(KEY_META_PREFIX) ||
                    k.startsWith(KEY_AVATAR_PREFIX) ||
                    k == KEY_DEDUP ||
                    k == KEY_DEDUP_V2 ||
                    k == KEY_CALL_DEDUP ||
                    k == KEY_ACTIVE_NOTIF_CHATS ||
                    k == KEY_ACTIVE_CHATS ||
                    k == KEY_LAST_ALERT_MAP
                ) {
                    editor.remove(k)
                }
            }
            lastAlertByChat.clear()
        }

        baseUrl?.let { editor.putString(KEY_BASE_URL, it) }
        storageUrl?.let { editor.putString(KEY_STORAGE_URL, it) }
        if (clearSession) {
            editor.putString(KEY_TOKEN, "")
            editor.putString(KEY_USER_ID, "")
            editor.remove(KEY_ACCOUNT_TOKENS)
        } else {
            // Guard against transient startup races passing an empty token/userId before auth loads.
            if (token.isNotEmpty()) editor.putString(KEY_TOKEN, token)
            if (userId.isNotEmpty()) editor.putString(KEY_USER_ID, userId)
            if (accountTokens != null) {
                val obj = JSONObject()
                accountTokens.forEach { (uid, tok) ->
                    if (uid.isNotBlank() && tok.isNotBlank()) obj.put(uid.trim(), tok.trim())
                }
                if (userId.isNotEmpty() && token.isNotEmpty()) {
                    obj.put(userId, token)
                }
                editor.putString(KEY_ACCOUNT_TOKENS, obj.toString())
            }
        }
        deviceId?.let { editor.putString(KEY_DEVICE_ID, it) }
        val nextLocale = locale?.takeIf { it.isNotBlank() }
        if (nextLocale != null) {
            editor.putString(KEY_LOCALE, nextLocale)
        }
        if (appBuild > 0) {
            editor.putInt(KEY_APP_BUILD, appBuild)
        }
        if (badgeEnabled != null) {
            editor.putBoolean(KEY_BADGE_ENABLED, badgeEnabled)
        }
        editor.commit()

        if (shouldPurge) {
            try {
                File(appContext.cacheDir, "notif_avatars").deleteRecursively()
                File(appContext.cacheDir, "notif_media").deleteRecursively()
            } catch (_: Throwable) {}
            try {
                val longLivedIds = ShortcutManagerCompat.getShortcuts(
                    appContext,
                    ShortcutManagerCompat.FLAG_MATCH_DYNAMIC or
                        ShortcutManagerCompat.FLAG_MATCH_CACHED,
                ).map { it.id }
                if (longLivedIds.isNotEmpty()) {
                    ShortcutManagerCompat.removeLongLivedShortcuts(appContext, longLivedIds)
                }
                ShortcutManagerCompat.removeAllDynamicShortcuts(appContext)
            } catch (_: Throwable) {}
            purgeCustomChatChannels()
        }

        return@synchronized nextLocale != null && nextLocale != prevLocale
    }

    fun isKnownUser(targetUserId: String?): Boolean = synchronized(lock) {
        val target = targetUserId?.trim().orEmpty()
        val activeUid = prefs.getString(KEY_USER_ID, "").orEmpty()
        val activeTok = prefs.getString(KEY_TOKEN, "").orEmpty()
        if (target.isEmpty()) return@synchronized activeUid.isNotEmpty() && activeTok.isNotEmpty()
        if (target == activeUid && activeTok.isNotEmpty()) return@synchronized true
        val raw = prefs.getString(KEY_ACCOUNT_TOKENS, null) ?: return@synchronized false
        try {
            JSONObject(raw).optString(target, "").isNotEmpty()
        } catch (_: Throwable) {
            false
        }
    }

    fun tokenForUser(targetUserId: String?): String = synchronized(lock) {
        val target = targetUserId?.trim().orEmpty()
        val activeUid = prefs.getString(KEY_USER_ID, "").orEmpty()
        val activeTok = prefs.getString(KEY_TOKEN, "").orEmpty()
        if (target.isEmpty() || target == activeUid) return@synchronized activeTok
        val raw = prefs.getString(KEY_ACCOUNT_TOKENS, null) ?: return@synchronized ""
        try {
            JSONObject(raw).optString(target, "")
        } catch (_: Throwable) {
            ""
        }
    }

    private fun purgeCustomChatChannels() {
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val nm = appContext.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
                nm?.notificationChannels?.forEach { ch ->
                    if (ch.id.startsWith("chat_") && ch.id.contains("_v")) {
                        try {
                            nm.deleteNotificationChannel(ch.id)
                        } catch (_: Throwable) {}
                    }
                }
            }
            val flutterPrefs = appContext.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            val flutterKeys = flutterPrefs.all.keys.filter {
                it.startsWith("flutter.notif_chat_channel_") ||
                    it.startsWith("flutter.notif_chat_sound_title_")
            }
            if (flutterKeys.isNotEmpty()) {
                val fe = flutterPrefs.edit()
                flutterKeys.forEach { fe.remove(it) }
                fe.commit()
            }
        } catch (_: Throwable) {}
    }

    // ---------------- app state (written by Flutter) ----------------

    var appInForeground: Boolean
        get() = prefs.getBoolean(KEY_FOREGROUND, false)
        set(v) = prefs.edit().putBoolean(KEY_FOREGROUND, v).apply()

    var foregroundNotificationsEnabled: Boolean
        get() = prefs.getBoolean(KEY_FOREGROUND_ENABLED, true)
        set(v) = prefs.edit().putBoolean(KEY_FOREGROUND_ENABLED, v).apply()

    var activeChatIds: Set<String>
        get() = synchronized(lock) {
            HashSet(prefs.getStringSet(KEY_ACTIVE_CHATS, emptySet()) ?: emptySet())
        }
        set(v) = synchronized(lock) {
            prefs.edit().putStringSet(KEY_ACTIVE_CHATS, HashSet(v)).apply()
        }

    // ---------------- known avatars ----------------

    /** Last known avatar URL for "chat:<id>" / "user:<id>". */
    fun knownAvatar(key: String): String = synchronized(lock) {
        prefs.getString(KEY_AVATAR_PREFIX + key, "") ?: ""
    }

    fun rememberAvatar(key: String, url: String) = synchronized(lock) {
        if (url.isEmpty() || url.startsWith("data:")) return@synchronized
        val prefKey = KEY_AVATAR_PREFIX + key
        if (prefs.getString(prefKey, "") == url) return@synchronized
        val editor = prefs.edit().putString(prefKey, url)
        prunePrefPrefixLocked(editor, KEY_AVATAR_PREFIX, MAX_CACHED_KEYS, prefKey)
        editor.commit()
    }

    fun removeAvatar(key: String) = synchronized(lock) {
        val prefKey = KEY_AVATAR_PREFIX + key
        if (prefs.contains(prefKey)) {
            prefs.edit().remove(prefKey).commit()
        }
    }

    // ---------------- de-duplication ----------------

    /** Read-only check whether [key] is currently recorded and unexpired in native dedup store. */
    fun isShown(key: String): Boolean = synchronized(lock) {
        if (key.isEmpty()) return@synchronized false
        val now = System.currentTimeMillis()
        val obj = try {
            JSONObject(prefs.getString(KEY_DEDUP_V2, "{}") ?: "{}")
        } catch (_: Exception) {
            return@synchronized false
        }
        obj.optLong(key, 0L) > now
    }

    /**
     * Returns true if [key] has not yet expired; otherwise records it with expiry
     * `now + ttlMs`. Each key keeps its own expiry so a short-TTL entry (e.g. app update)
     * never wipes longer-TTL message dedup entries.
     */
    fun checkAndMarkShown(
        key: String,
        ttlMs: Long = 10 * 60 * 1000L,
        skipCheck: Boolean = false,
    ): Boolean = synchronized(lock) {
        val now = System.currentTimeMillis()
        val obj = try {
            JSONObject(prefs.getString(KEY_DEDUP_V2, "{}") ?: "{}")
        } catch (_: Exception) {
            JSONObject()
        }
        val fresh = JSONObject()
        val keys = obj.keys()
        while (keys.hasNext()) {
            val k = keys.next()
            val exp = obj.optLong(k, 0L)
            if (exp > now) fresh.put(k, exp)
        }
        val seen = !skipCheck && fresh.has(key)
        if (!seen) {
            fresh.put(key, now + ttlMs)
        }
        // Bound size.
        val out = if (fresh.length() > 300) {
            val sorted = mutableListOf<Pair<String, Long>>()
            val it = fresh.keys()
            while (it.hasNext()) {
                val k = it.next()
                sorted.add(k to fresh.optLong(k))
            }
            sorted.sortBy { it.second }
            JSONObject().apply {
                sorted.takeLast(200).forEach { put(it.first, it.second) }
            }
        } else {
            fresh
        }
        prefs.edit().putString(KEY_DEDUP_V2, out.toString()).commit()
        return seen
    }

    /** Returns true if [callKey] was seen in the last [ttlMs]; otherwise records it. */
    fun checkAndMarkCallShown(callKey: String, ttlMs: Long = 45_000L): Boolean = synchronized(lock) {
        if (callKey.isEmpty()) return@synchronized false
        val now = System.currentTimeMillis()
        val obj = try {
            JSONObject(prefs.getString(KEY_CALL_DEDUP, "{}") ?: "{}")
        } catch (_: Exception) {
            JSONObject()
        }
        val fresh = JSONObject()
        val keys = obj.keys()
        while (keys.hasNext()) {
            val k = keys.next()
            val exp = obj.optLong(k, 0L)
            if (exp > now) fresh.put(k, exp)
        }
        val seen = fresh.has(callKey)
        if (!seen) fresh.put(callKey, now + ttlMs)
        prefs.edit().putString(KEY_CALL_DEDUP, fresh.toString()).commit()
        seen
    }

    fun clearCallShown(callKey: String) = synchronized(lock) {
        if (callKey.isEmpty()) {
            prefs.edit().remove(KEY_CALL_DEDUP).commit()
            return@synchronized
        }
        val obj = try {
            JSONObject(prefs.getString(KEY_CALL_DEDUP, "{}") ?: "{}")
        } catch (_: Exception) {
            return@synchronized
        }
        if (obj.has(callKey)) {
            obj.remove(callKey)
            prefs.edit().putString(KEY_CALL_DEDUP, obj.toString()).commit()
        }
    }

    // ---------------- conversation history ----------------

    data class HistoryEntry(
        val text: String,
        val senderName: String,
        val senderKey: String,
        val avatarUrl: String,
        val timestamp: Long,
        val isOwn: Boolean,
        val messageId: String,
        val mediaUrl: String = "",
    )

    fun readHistory(chatId: String): List<HistoryEntry> = synchronized(lock) {
        val raw = prefs.getString(KEY_HISTORY_PREFIX + chatId, null) ?: return emptyList()
        return try {
            val arr = JSONArray(raw)
            (0 until arr.length()).mapNotNull { i ->
                val o = arr.optJSONObject(i) ?: return@mapNotNull null
                HistoryEntry(
                    text = o.optString("t"),
                    senderName = o.optString("s"),
                    senderKey = o.optString("k"),
                    avatarUrl = o.optString("a"),
                    timestamp = o.optLong("ts"),
                    isOwn = o.optBoolean("o"),
                    messageId = o.optString("id"),
                    mediaUrl = o.optString("m"),
                )
            }
        } catch (_: Exception) {
            emptyList()
        }
    }

    private fun writeHistoryLocked(chatId: String, list: List<HistoryEntry>) {
        val arr = JSONArray()
        list.forEach { e ->
            arr.put(JSONObject().apply {
                put("t", e.text)
                put("s", e.senderName)
                put("k", e.senderKey)
                put("a", e.avatarUrl)
                put("ts", e.timestamp)
                put("o", e.isOwn)
                put("id", e.messageId)
                if (e.mediaUrl.isNotEmpty()) put("m", e.mediaUrl)
            })
        }
        val active = activeNotificationChats.toMutableSet().apply { add(chatId) }
        prefs.edit()
            .putString(KEY_HISTORY_PREFIX + chatId, arr.toString())
            .putStringSet(KEY_ACTIVE_NOTIF_CHATS, active)
            .commit()
    }

    /** Appends an entry (deduplicated by message ID) and returns the updated history. */
    fun appendHistory(chatId: String, entry: HistoryEntry): List<HistoryEntry> = synchronized(lock) {
        val list = readHistory(chatId).toMutableList()
        if (entry.messageId.isNotEmpty() && list.any { it.messageId == entry.messageId }) return list
        list.add(entry)
        while (list.size > MAX_HISTORY) list.removeAt(0)
        writeHistoryLocked(chatId, list)
        return list
    }

    /** Removes any entries matching [messageIds]. Returns null if nothing changed, or emptyList if chat cleared. */
    fun removeMessages(chatId: String, messageIds: Set<String>): List<HistoryEntry>? = synchronized(lock) {
        if (messageIds.isEmpty()) return@synchronized null
        val current = readHistory(chatId)
        val filtered = current.filterNot { it.messageId.isNotEmpty() && it.messageId in messageIds }
        if (filtered.size == current.size) return@synchronized null
        if (filtered.none { !it.isOwn }) {
            clearChat(chatId)
            return@synchronized emptyList()
        }
        writeHistoryLocked(chatId, filtered)
        filtered
    }

    /** Updates the text of an existing message entry in [chatId], returning null if absent. */
    fun editMessage(chatId: String, messageId: String, newText: String): List<HistoryEntry>? = synchronized(lock) {
        if (messageId.isEmpty()) return@synchronized null
        val current = readHistory(chatId)
        var changed = false
        val updated = current.map { e ->
            if (e.messageId == messageId) {
                changed = true
                e.copy(text = newText)
            } else {
                e
            }
        }
        if (!changed) return@synchronized null
        writeHistoryLocked(chatId, updated)
        updated
    }

    /**
     * Returns true if an alert sound/vibration for [chatId] fired within [cooldownMs].
     * Backed by SharedPreferences so cooldown survives cold process restarts.
     */
    fun shouldThrottleAlert(chatId: String, cooldownMs: Long = 3_000L): Boolean = synchronized(lock) {
        if (chatId.isEmpty()) return@synchronized false
        val now = System.currentTimeMillis()
        if (lastAlertByChat.isEmpty()) {
            try {
                val obj = JSONObject(prefs.getString(KEY_LAST_ALERT_MAP, "{}") ?: "{}")
                val it = obj.keys()
                val cutoff24h = now - 24L * 3600_000L
                while (it.hasNext()) {
                    val k = it.next()
                    val ts = obj.optLong(k, 0L)
                    if (ts > cutoff24h) lastAlertByChat[k] = ts
                }
            } catch (_: Throwable) {}
        }
        val prev = lastAlertByChat[chatId] ?: 0L
        if (prev > 0L && now >= prev && now - prev < cooldownMs) {
            return@synchronized true
        }
        lastAlertByChat[chatId] = now
        val cutoff = now - 24L * 3600_000L
        lastAlertByChat.entries.removeAll { it.value < cutoff }
        if (lastAlertByChat.size > 100) {
            val keep = lastAlertByChat.entries.sortedByDescending { it.value }.take(80)
            lastAlertByChat.clear()
            keep.forEach { lastAlertByChat[it.key] = it.value }
        }
        val out = JSONObject()
        lastAlertByChat.forEach { (k, ts) -> out.put(k, ts) }
        prefs.edit().putString(KEY_LAST_ALERT_MAP, out.toString()).commit()
        false
    }

    /** Last rendered chat metadata (used to re-render after an inline reply). */
    fun saveChatMeta(chatId: String, payload: Map<String, String>) = synchronized(lock) {
        val prefKey = KEY_META_PREFIX + chatId
        val editor = prefs.edit().putString(prefKey, JSONObject(payload as Map<*, *>).toString())
        prunePrefPrefixLocked(editor, KEY_META_PREFIX, MAX_CACHED_KEYS, prefKey)
        editor.commit()
    }

    fun readChatMeta(chatId: String): Map<String, String>? = synchronized(lock) {
        val raw = prefs.getString(KEY_META_PREFIX + chatId, null) ?: return null
        return try {
            val o = JSONObject(raw)
            val map = HashMap<String, String>()
            val it = o.keys()
            while (it.hasNext()) {
                val k = it.next()
                map[k] = o.optString(k)
            }
            map
        } catch (_: Exception) {
            null
        }
    }

    val activeNotificationChats: Set<String>
        get() = synchronized(lock) {
            HashSet(prefs.getStringSet(KEY_ACTIVE_NOTIF_CHATS, emptySet()) ?: emptySet())
        }

    fun clearChat(chatId: String) = synchronized(lock) {
        val active = activeNotificationChats.toMutableSet().apply { remove(chatId) }
        prefs.edit()
            .remove(KEY_HISTORY_PREFIX + chatId)
            .putStringSet(KEY_ACTIVE_NOTIF_CHATS, active)
            .commit()
    }

    fun clearAll() = synchronized(lock) {
        val editor = prefs.edit()
        activeNotificationChats.forEach { editor.remove(KEY_HISTORY_PREFIX + it) }
        editor.putStringSet(KEY_ACTIVE_NOTIF_CHATS, emptySet()).commit()
    }

    private fun prunePrefPrefixLocked(
        editor: SharedPreferences.Editor,
        prefix: String,
        maxKeys: Int,
        keepKey: String,
    ) {
        val activeMetaKeys = if (prefix == KEY_META_PREFIX) {
            activeNotificationChats.mapTo(HashSet()) { KEY_META_PREFIX + it }
        } else {
            emptySet()
        }
        val matching = prefs.all.keys.filter { it.startsWith(prefix) && it != keepKey && it !in activeMetaKeys }
        val excess = matching.size + activeMetaKeys.size + 1 - maxKeys
        if (excess > 0) {
            matching.take(excess).forEach { editor.remove(it) }
        }
    }

    companion object {
        private val lock = Any()
        private val lastAlertByChat = HashMap<String, Long>()
        private const val PREFS_NAME = "theaver_native_notifications"
        private const val KEY_BASE_URL = "base_url"
        private const val KEY_STORAGE_URL = "storage_url"
        private const val KEY_TOKEN = "auth_token"
        private const val KEY_ACCOUNT_TOKENS = "account_tokens"
        private const val KEY_USER_ID = "user_id"
        private const val KEY_DEVICE_ID = "device_id"
        private const val KEY_LOCALE = "locale"
        private const val KEY_APP_BUILD = "app_build"
        private const val KEY_NOTIFIED_UPDATE_BUILD = "notified_update_build"
        private const val KEY_BADGE_ENABLED = "badge_enabled"
        private const val KEY_BADGE_MODE = "badge_mode"
        private const val KEY_LAST_BADGE_COUNT = "last_badge_count"
        private const val KEY_REPEAT_MINUTES = "repeat_minutes"
        private const val KEY_FOREGROUND = "app_foreground"
        private const val KEY_FOREGROUND_ENABLED = "foreground_enabled"
        private const val KEY_ACTIVE_CHATS = "active_chats"
        private const val KEY_DEDUP = "dedup"
        private const val KEY_DEDUP_V2 = "dedup_v2"
        private const val KEY_CALL_DEDUP = "call_dedup"
        private const val KEY_HISTORY_PREFIX = "history_"
        private const val KEY_META_PREFIX = "meta_"
        private const val KEY_ACTIVE_NOTIF_CHATS = "notif_chats"
        private const val KEY_AVATAR_PREFIX = "avatar_"
        private const val KEY_LAST_ALERT_MAP = "last_alert_map"
        private const val MAX_CACHED_KEYS = 150
        const val MAX_HISTORY = 8
    }
}
