## Что нового

- При запуске видно, как TunGo обновляет базу данных и загружает настройки. Во время обновления предупреждение о потере связи больше не появляется через пять секунд.
- Счётчики трафика обновляются без повторной загрузки профилей и настроек.
- Если служба отклонила изменение настроек, переключатель отправки отчётов снова показывает сохранённое значение.
- В журнале можно найти запись по полному идентификатору сеанса, даже когда на экране видны только первые восемь символов.
- В журнале и экспорте у каждой записи указан источник. По нему можно искать события, например source=core.client.
- На Android после сна дольше 10 секунд VPN приостанавливается до включения экрана. Без системной блокировки трафик может идти напрямую.

## What's new

- TunGo shows when it updates the database and loads settings at startup. A slow database upgrade no longer triggers a connection warning after five seconds.
- Traffic counters update without reloading profiles and settings.
- If the service rejects a settings change, the error reporting switch returns to its saved value.
- Journal search now finds a full session ID even when only the first eight characters are shown.
- Each log entry shows its source in the app and in exports. Search by source, for example source=core.client.
- On Android, after more than 10 seconds of sleep, the VPN pauses until the screen turns on. Traffic can bypass the VPN unless Android blocks it.
