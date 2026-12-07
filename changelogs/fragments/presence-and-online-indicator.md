---
type: fixed
summary_ru: Переработан статус «в сети», время последнего визита, приватность присутствия и прозрачные маски бэйджей на аватарах
summary_en: Overhauled online presence, last-seen timestamps, presence privacy, and transparent avatar badge cutouts
---

### ru
- **Прозрачные вычитающие маски на аватарах:** вокруг индикатора «в сети», значка активного звонка и галочки выделения больше не рисуется непрозрачная обводка — вырез стал по-настоящему прозрачным на любых темах, обоях и стеклянных поверхностях, а расположение значка по дуге 45° теперь аккуратно масштабируется для всех размеров аватаров.
- **Точный статус «в сети» и защита от ложного онлайна:** статус «в сети» показывается только при активном окне приложения с 10-секундной задержкой перед переходом в офлайн, на десктопе и в веб-версии добавлен автоматический переход в офлайн после 5 минут бездействия, а при потере соединения на вашем устройстве зелёные точки не вводят в заблуждение.
- **Честная шкала времени и синхронизация везде:** исправлено двойное смещение часового пояса в «был(а) в сети», убрана подмена скрытого статуса текущим временем, добавлена полная локализованная шкала («только что», минуты, сегодня/вчера, дата, «недавно», «на этой неделе», «в этом месяце», «давно» и статус «бот») с мгновенным обновлением в списке чатов, личных и групповых чатах, профилях, контактах, поиске и списках участников сообществ.
- **Единые и надёжные настройки приватности:** убран дублирующий переключатель «Показывать статус онлайн» — теперь правило «Был(а) в сети» с работающими исключениями («Всегда» / «Никогда») одновременно управляет и статусом «в сети», и точным временем визита, а изменения применяются у собеседников мгновенно без утечек через сортировку или функцию «Отправить, когда будет в сети».

### en
- **True transparent avatar cutouts:** replaced opaque rings around online dots, active call badges, and selection checkmarks with genuine transparent subtractive masks across all themes, wallpapers, and glass surfaces, with consistent 45° rim alignment at every avatar size.
- **Accurate online presence & idle detection:** users appear online only while actively using the app with a 10-second offline grace period, Desktop and Web automatically mark idle sessions offline after 5 minutes of inactivity, and stale green online dots are hidden whenever your own connection drops.
- **Full localized last-seen scale everywhere:** fixed double timezone shifts and fabricated timestamps for hidden users, added full localized presence labels (just now, minutes, today/yesterday, date, recently, within a week/month, long time ago, and bot) synced live across chat lists, private and group chats, profiles, contacts, community member panels, and global search.
- **Unified privacy controls:** removed the redundant online-status toggle so the single "Last seen & online" rule with working Always/Never exceptions controls both online visibility and exact timestamps, applying changes to peers immediately with no leaks via member sorting or "Send when online".
