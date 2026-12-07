package app.theaver.messenger.notifications

import com.google.firebase.messaging.RemoteMessage
import io.flutter.plugins.firebase.messaging.FlutterFirebaseMessagingService

/**
 * Replaces the firebase_messaging service (see AndroidManifest `tools:node="remove"` on both
 * the plugin service and FlutterFirebaseMessagingReceiver).
 * All data pushes are handled natively by [ChatNotificationRenderer] / [CallNotificationRenderer],
 * and foreground events needed by Dart are forwarded directly via [NativeNotificationsChannel]
 * without spinning up a redundant background Flutter isolate.
 */
class TheaverFirebaseMessagingService : FlutterFirebaseMessagingService() {
    override fun onMessageReceived(remoteMessage: RemoteMessage) {
        val data = remoteMessage.data
        if (data.isNotEmpty() && ChatNotificationRenderer.handlePush(applicationContext, data)) {
            val type = data["type"]
            val targetUid = data["target_user_id"].orEmpty().trim()
            val activeUid = NotificationStore(applicationContext).userId
            val isForActiveAccount = targetUid.isEmpty() || activeUid.isEmpty() || targetUid == activeUid
            if (isForActiveAccount &&
                ChatNotificationRenderer.isProcessForeground() &&
                (type == "incoming_call" ||
                    type == "call_ended" ||
                    type == "app_update" ||
                    type == "message_deleted" ||
                    type == "message_edited" ||
                    type == "read_status_updated")
            ) {
                NativeNotificationsChannel.forwardPushToDart(data)
            }
            return
        }
        if (data.isNotEmpty() && ChatNotificationRenderer.isProcessForeground()) {
            NativeNotificationsChannel.forwardPushToDart(data)
            return
        }
        // Do not spin up a cold background Dart isolate for unhandled silent FCM pushes;
        // Delta Sync reconciles state automatically on next foreground/WebSocket reconnect.
    }
}
