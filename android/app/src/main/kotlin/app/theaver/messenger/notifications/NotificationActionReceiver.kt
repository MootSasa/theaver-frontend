package app.theaver.messenger.notifications

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import android.widget.Toast
import androidx.core.app.RemoteInput
import app.theaver.messenger.CallForegroundService
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.util.UUID

/**
 * Handles "Ответить" / "Прочитано" / dismiss of chat notifications natively, so the
 * actions work for every notification (foreground or push) even when Flutter is not
 * running. Uses the API base URL and auth token provided by Flutter via
 * [NativeNotificationsChannel] ("configure").
 */
class NotificationActionReceiver : BroadcastReceiver() {

    override fun onReceive(context: Context, intent: Intent) {
        val appContext = context.applicationContext
        if (intent.action == CallForegroundService.ACTION_TOGGLE_MUTE) {
            CallForegroundService.handleToggleMuteAction()
            return
        }
        if (intent.action == CallForegroundService.ACTION_HANG_UP) {
            CallForegroundService.handleHangUpAction(appContext)
            return
        }
        if (intent.action == CallNotificationRenderer.ACTION_DECLINE_CALL) {
            val callId = intent.getStringExtra(CallNotificationRenderer.EXTRA_CALL_ID).orEmpty()
            val chatId = intent.getStringExtra(ChatNotificationRenderer.EXTRA_CHAT_ID).orEmpty()
            val tapPayload = intent.getStringExtra(ChatNotificationRenderer.EXTRA_TAP_PAYLOAD).orEmpty()
            CallNotificationRenderer.cancelCall(appContext, callId, chatId)
            val pending = goAsync()
            val declineNativelyAndFinish: () -> Unit = {
                if (callId.isEmpty()) {
                    pending.finish()
                } else {
                    Thread {
                        try {
                            val store = NotificationStore(appContext)
                            val base = store.baseUrl.trimEnd('/')
                            val targetUserId = try {
                                if (tapPayload.isNotEmpty()) JSONObject(tapPayload).optString("target_user_id") else ""
                            } catch (_: Throwable) {
                                ""
                            }
                            val token = store.tokenForUser(targetUserId)
                            if (base.isEmpty() || token.isEmpty()) {
                                Log.w(TAG, "decline failed: not configured (no base URL / token)")
                                return@Thread
                            }
                            val body = JSONObject().put("reason", "declined").toString()
                            post("$base/api/calls/$callId/decline", token, store.deviceId, body)
                        } catch (e: Throwable) {
                            Log.e(TAG, "call decline failed", e)
                        } finally {
                            pending.finish()
                        }
                    }.start()
                }
            }
            if (tapPayload.isEmpty()) {
                declineNativelyAndFinish()
            } else {
                NativeNotificationsChannel.dispatchTapWithFallback(
                    payload = tapPayload,
                    onHandled = { pending.finish() },
                    onUnhandled = declineNativelyAndFinish,
                )
            }
            return
        }

        val chatId = intent.getStringExtra(ChatNotificationRenderer.EXTRA_CHAT_ID).orEmpty()
        val slotKey = intent.getStringExtra(ChatNotificationRenderer.EXTRA_SLOT_KEY).orEmpty().ifEmpty { chatId }
        if (chatId.isEmpty() && slotKey.isEmpty()) return
        val effectiveChatId = chatId.ifEmpty { ChatNotificationRenderer.extractChatId(slotKey) }
        when (intent.action) {
            NotificationRepeatScheduler.ACTION_REPEAT -> {
                val attempt = intent.getIntExtra(NotificationRepeatScheduler.EXTRA_ATTEMPT, 1)
                val pendingRepeat = goAsync()
                Thread {
                    try {
                        ChatNotificationRenderer.onRepeatReminderFired(appContext, slotKey, attempt)
                    } catch (e: Throwable) {
                        Log.w(TAG, "repeat reminder failed for slot $slotKey: ${e.message}")
                    } finally {
                        pendingRepeat.finish()
                    }
                }.start()
                return
            }
            ACTION_DISMISSED -> {
                // User swiped the conversation away: clear slot history, refresh summary,
                // and inform Dart so any scheduled repeat reminder for this chat is cancelled.
                ChatNotificationRenderer.onSlotDismissed(appContext, slotKey)
                NativeNotificationsChannel.notifyChatDismissed(effectiveChatId)
                return
            }
            ChatNotificationRenderer.ACTION_REPLY, ChatNotificationRenderer.ACTION_MARK_READ -> Unit
            else -> return
        }

        val replyText = RemoteInput.getResultsFromIntent(intent)
            ?.getCharSequence(ChatNotificationRenderer.KEY_REPLY_TEXT)
            ?.toString()
            ?.trim()
            .orEmpty()
        val action = intent.action
        val pending = goAsync()
        Thread {
            var settledUi = false
            try {
                val store = NotificationStore(appContext)
                val base = store.baseUrl.trimEnd('/')
                val meta = store.readChatMeta(slotKey)
                val targetUserId = meta?.get("target_user_id").orEmpty()
                    .ifEmpty { ChatNotificationRenderer.extractTargetUserId(slotKey) }
                val token = store.tokenForUser(targetUserId)
                val deviceId = store.deviceId
                val isEn = store.locale.startsWith("en", ignoreCase = true)
                val failMsg = if (isEn) {
                    "Failed to send message"
                } else {
                    "Не удалось отправить сообщение"
                }
                if (base.isEmpty() || token.isEmpty()) {
                    Log.w(TAG, "not configured (no base URL / token for user=$targetUserId)")
                    ChatNotificationRenderer.appendOwnReply(appContext, slotKey, "")
                    settledUi = true
                    if (action == ChatNotificationRenderer.ACTION_REPLY && replyText.isNotEmpty()) {
                        showToast(appContext, failMsg)
                    }
                    return@Thread
                }
                val deadlineMs = SystemClock.elapsedRealtime() + 7_500L
                val topicId = meta?.get("topic_id")?.trim()?.toLongOrNull()?.takeIf { it > 0L }
                val threadRootId = meta?.get("thread_root_message_id")?.trim()?.toLongOrNull()?.takeIf { it > 0L }
                val readUrl = buildString {
                    append("$base/api/chats/$effectiveChatId/messages/read")
                    val params = mutableListOf<String>()
                    if (topicId != null) params.add("topic_id=$topicId")
                    if (threadRootId != null) params.add("thread_root_message_id=$threadRootId")
                    if (params.isNotEmpty()) {
                        append("?")
                        append(params.joinToString("&"))
                    }
                }

                if (action == ChatNotificationRenderer.ACTION_REPLY) {
                    if (replyText.isEmpty()) {
                        ChatNotificationRenderer.appendOwnReply(appContext, slotKey, "")
                        settledUi = true
                        return@Thread
                    }
                    val body = JSONObject().apply {
                        put("content", replyText)
                        put("message_type", "text")
                        put("local_id", UUID.randomUUID().toString())
                        if (topicId != null) put("topic_id", topicId)
                        if (threadRootId != null) {
                            put("thread_root_message_id", threadRootId)
                            put("reply_to_message_id", threadRootId.toString())
                        }
                    }
                    val sent = post("$base/api/chats/$effectiveChatId/messages", token, deviceId, body.toString(), deadlineMs).ok
                    if (sent) {
                        var readMarked = false
                        var remainingUnread = 0
                        if (deadlineMs - SystemClock.elapsedRealtime() >= 800L) {
                            val readResp = post(readUrl, token, deviceId, null, deadlineMs)
                            if (readResp.ok) {
                                readMarked = true
                                remainingUnread = readResp.unreadCount ?: 0
                            }
                        }
                        if (readMarked && (targetUserId.isEmpty() || targetUserId == store.userId)) {
                            NativeNotificationsChannel.notifyChatDismissed(
                                chatId = effectiveChatId,
                                markedRead = true,
                                remainingUnread = remainingUnread,
                            )
                        }
                        ChatNotificationRenderer.appendOwnReply(appContext, slotKey, replyText)
                    } else {
                        ChatNotificationRenderer.appendOwnReply(appContext, slotKey, "")
                        showToast(appContext, failMsg)
                    }
                    settledUi = true
                } else {
                    val readResp = post(readUrl, token, deviceId, null, deadlineMs)
                    if (readResp.ok) {
                        val remainingUnread = readResp.unreadCount ?: 0
                        if (targetUserId.isEmpty() || targetUserId == store.userId) {
                            NativeNotificationsChannel.notifyChatDismissed(
                                chatId = effectiveChatId,
                                markedRead = true,
                                remainingUnread = remainingUnread,
                            )
                        }
                        // Each topic/thread/alert now has its own notification slot, so marking
                        // this slot read cleanly cancels it without touching other topics/threads.
                        ChatNotificationRenderer.cancelSlot(appContext, slotKey)
                    } else {
                        // Keep unread notifications visible if network/auth failed.
                        ChatNotificationRenderer.appendOwnReply(appContext, slotKey, "")
                    }
                    settledUi = true
                }
            } catch (e: Throwable) {
                Log.e(TAG, "action failed", e)
                if (!settledUi) {
                    try {
                        ChatNotificationRenderer.appendOwnReply(appContext, slotKey, "")
                    } catch (_: Throwable) {}
                }
            } finally {
                pending.finish()
            }
        }.start()
    }

    private fun showToast(context: Context, text: String) {
        Handler(Looper.getMainLooper()).post {
            try {
                Toast.makeText(context, text, Toast.LENGTH_SHORT).show()
            } catch (_: Throwable) {}
        }
    }

    private data class PostResult(val ok: Boolean, val unreadCount: Int? = null)

    private fun post(
        url: String,
        token: String,
        deviceId: String,
        json: String?,
        deadlineMs: Long = SystemClock.elapsedRealtime() + 7_500L,
    ): PostResult {
        val remainingMs = (deadlineMs - SystemClock.elapsedRealtime()).toInt()
        if (remainingMs <= 500) {
            Log.w(TAG, "POST $url skipped: receiver deadline exhausted")
            return PostResult(false)
        }
        val connTimeout = (remainingMs / 2).coerceIn(250, 2_500)
        val rdTimeout = (remainingMs - connTimeout).coerceIn(250, 4_000)
        val conn = (URL(url).openConnection() as HttpURLConnection).apply {
            requestMethod = "POST"
            connectTimeout = connTimeout
            readTimeout = rdTimeout
            setRequestProperty("Authorization", "Bearer $token")
            if (deviceId.isNotEmpty()) {
                setRequestProperty("X-Device-ID", deviceId)
            }
            setRequestProperty("Content-Type", "application/json")
            doOutput = json != null
        }
        return try {
            if (json != null) conn.outputStream.use { it.write(json.toByteArray(Charsets.UTF_8)) }
            val code = conn.responseCode
            if (code !in 200..299) {
                Log.w(TAG, "POST $url -> $code")
                return PostResult(false)
            }
            var parsedUnread: Int? = null
            try {
                val respText = conn.inputStream?.bufferedReader(Charsets.UTF_8)?.use { it.readText() }.orEmpty()
                if (respText.isNotEmpty()) {
                    val obj = JSONObject(respText)
                    if (obj.has("unread_count") && !obj.isNull("unread_count")) {
                        parsedUnread = obj.optInt("unread_count")
                    }
                }
            } catch (_: Throwable) {}
            PostResult(true, parsedUnread)
        } catch (e: Throwable) {
            Log.w(TAG, "POST $url failed: ${e.message}")
            PostResult(false)
        } finally {
            conn.disconnect()
        }
    }

    companion object {
        private const val TAG = "NotifActionReceiver"
        const val ACTION_DISMISSED = "app.theaver.messenger.notifications.DISMISSED"
    }
}
