---
type: fixed
summary_ru: Надёжная доставка push-уведомлений (GMS, HMS, iOS), сохранение истории без перезаписи и исправление мультиаккаунта
summary_en: Reliable push notification delivery across GMS, HMS, and iOS with proper grouping and multi-account support
---

### ru
- **Надёжность push-уведомлений:** исправлена доставка сообщений через Google (FCM) и Huawei (HMS), выбор push-сервиса на устройствах Honor, а также работа уведомлений при использовании нескольких аккаунтов на одном устройстве.
- **Уведомления больше не заменяют друг друга:** разделены уведомления для разных топиков форума, веток комментариев и реакций, устранены гонки при быстром потоке сообщений, добавлена очередь всплывающих баннеров внутри приложения и сохранение нескольких последних сообщений на десктопе, вебе и iOS.
- **Синхронизация и фон:** добавлен резервный показ уведомлений при активном фоновом соединении, убраны дублирующиеся повторные напоминания, шторм уведомлений для альбомов и лишние запросы настроек при пробуждении приложения.

### en
- **Reliable push delivery:** fixed real message delivery over Google (FCM) and Huawei (HMS), push service detection on Honor devices, and push token preservation across multiple accounts on the same device.
- **No more overwritten notifications:** separated notification slots for forum topics, comment threads, and reactions, eliminated race conditions during message bursts, added a queue for in-app banners, and preserved recent message history on Desktop, Web, and iOS.
- **Background sync and stability:** added a fallback notification trigger when background WebSocket is active, eliminated duplicate repeat reminders, album notification bursts, and redundant settings requests on resume.
