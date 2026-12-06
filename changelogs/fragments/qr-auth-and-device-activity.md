---
type: improved
summary_ru: Новый QR-сканер для входа и подключения устройств, а также точное время активности сессий
summary_en: Built-in QR scanner for sign-in and device linking, plus accurate per-device activity status
---

### ru
- **Сканирование QR-кодов и отдельный экран подключения:** добавлен отдельный экран «Подключить устройство» и полноценный сканер QR-кодов с камеры (с фонариком, переключением камеры и выбором фото из галереи) + распознавание QR из скриншотов на компьютере — работает при входе, в разделе «Настройки → Устройства» и в мини-приложениях.
- **Безопасное подтверждение входа по QR:** перед подтверждением входа с нового устройства или в Developer Console теперь показывается карточка с названием устройства, системой, городом/IP и статусом облачного пароля, а также исправлен сбой завершения входа по QR на экране авторизации.
- **Точная активность и автообновление устройств:** устранена ошибка сброса времени последней активности старых устройств; открытые прямо сейчас другие устройства отображаются со статусом «В сети», список устройств обновляется автоматически без кнопки и жеста pull-to-refresh, а прокрутка приведена к единому стилю с остальными экранами настроек.

### en
- **Built-in QR scanner & dedicated Link Device screen:** moved device linking to a dedicated full screen with real camera QR scanning (flashlight, camera switch, and gallery import) plus screenshot QR decoding on desktop across Sign-In, Settings → Devices, and Mini Apps.
- **Safer QR login confirmation:** approving a login on a new device or Developer Console now displays a preview sheet with the device name, OS, location/IP, and 2FA status before confirming, and fixed the sign-in screen failing to finalize QR authentication.
- **Accurate per-device activity & auto-refresh:** fixed inactive sessions having their last-active time overwritten; other open devices show live “Online” status, the Devices screen refreshes automatically with unified scroll physics matching other settings screens.
