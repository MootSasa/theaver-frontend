---
type: fixed
summary_ru: Исправлено воспроизведение видеокружочков и видео на устройствах Huawei и Kirin
summary_en: Fixed round video notes and video playback on Huawei and Kirin devices
---

### ru
- **Воспроизведение видео на Huawei и Kirin:** исправлена ошибка инициализации видеоплеера на устройствах Huawei с Android 12 и процессорами Kirin, из-за которой видеокружочки и ролики не запускались и сразу сбрасывались.
- **Надёжное проигрывание кружочков:** устранено двойное скачивание при нажатии на незагруженный кружочек, а при сбое воспроизведения плеер больше не перескакивает автоматически на следующее сообщение и не стирает исправный файл из кэша.

### en
- **Huawei & Kirin Video Playback:** fixed video player initialization failures on Huawei Android 12+ and Kirin devices that prevented round video notes and videos from playing.
- **Reliable Round Video Handling:** eliminated duplicate parallel downloads when tapping uncached round videos, stopped playback errors from silently skipping to the next message, and avoided deleting valid cached videos on transient decoder failures.
