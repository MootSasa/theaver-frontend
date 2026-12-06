---
type: improved
summary_ru: Новый QR-сканер для входа и подключения устройств, а также точное время активности сессий
summary_en: Built-in QR scanner for sign-in and device linking, plus accurate per-device activity status
---

### ru
- **Сканирование QR-кодов:** добавлен полноценный сканер QR-кодов с камеры (с фонариком, переключением камеры и выбором фото из галереи) и распознавание QR из скриншотов на компьютере — работает при входе в аккаунт, в разделе «Настройки → Устройства» и в мини-приложениях.
- **Безопасное подтверждение входа по QR:** перед подтверждением входа с нового устройства или в Developer Console теперь показывается карточка с названием устройства, системой, городом/IP и статусом облачного пароля, а также исправлен сбой завершения входа по QR на экране авторизации.
- **Точная активность устройств:** устранена ошибка, из-за которой время последней активности старых устройств сбрасывалось при входе с нового или при переименовании; открытые прямо сейчас другие устройства отображаются со статусом «В сети», а после закрытия показывают точное время последней активности.

### en
- **Built-in QR code scanning:** added real camera QR scanning (with flashlight, camera switch, and gallery photo import) plus QR decoding from screenshots on desktop across Sign-In, Settings → Devices, and Mini Apps.
- **Safer QR login confirmation:** approving a login on a new device or Developer Console now displays a preview sheet with the device name, OS, location/IP, and 2FA status before confirming, and fixed the sign-in screen failing to finalize QR authentication.
- **Accurate per-device activity:** fixed an issue where inactive sessions had their last-active timestamps overwritten when signing in on another device or renaming sessions; other currently open devices now show live “Online” status and switch to the exact last-active time once closed.
