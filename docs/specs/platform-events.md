# События платформы и восстановление VPN

Один пользовательский сеанс может включать несколько запусков ядра.
Бэкенд передаёт каждому запуску выбранный профиль и контекст отмены.
Ядро создаёт TUN после подключения к серверу и освобождает его при выходе.
Правила восстановления описаны в [архитектуре](../ARCHITECTURE.ru.md).

```mermaid
flowchart LR
  OS[События ОС] --> B[Менеджер VPN]
  U[Команды пользователя] --> B
  B -->|Запуск или отмена| R[Платформенный исполнитель]
  R --> C[Ядро TunGo]
  C -->|Результат и очистка| R
  R --> B
```

На каждой ОС точка входа одна: `Runner.WatchPlatformEvents` в
`platforms/<ОС>/platform_events.go`. На Android системные уведомления
принимает `TunGoVpnService.watchNetwork()` в Kotlin и передаёт их через
`service_jni.c` в `TungoAndroidNetwork` в том же `platform_events.go`.
Общие названия событий и реакция на них определены в
`vpn-backend/services/vpnconnection/platform_events.go`.

`WatchPlatformEvents` сначала сообщает доступность сети:
`NetworkInitiallyAvailable`, `NetworkInitiallyUnavailable` или `NetworkStatusUnknown`.
Затем бэкенд получает события:

- `DeviceGoingToSleep` — остановить туннель и ждать пробуждения.
- `DeviceWokeUp` — снять ожидание пробуждения после обновления данных о сети.
- `NetworkBecameUnavailable` — остановить туннель и ждать сеть.
- `NetworkBecameAvailable` — снять ожидание сети.
- `ActiveNetworkChanged` — пересоздать туннель для новой сети.

Сон и отсутствие сети блокируют запуск независимо друг от друга.
События записываются в журнал `SERVICE / PLATFORM` с профилем и номером
сеанса. Идентификаторы сетей остаются внутри платформенных адаптеров.
При закрытии канала бэкенд продолжает работу по результатам транспорта.

- Android: `ConnectivityManager`, сети с доступом в интернет без VPN.
  Выключение экрана и Doze не считаются сигналами сна.
- Linux: `PrepareForSleep` от logind и основной путь NetworkManager.
- Windows: уведомления питания и изменения маршрутов по умолчанию.
- macOS: бэкенд Go получает уведомления сна и пробуждения от IOKit через
  `purego`, а изменения внешних маршрутов — через `AF_ROUTE`. Монитор
  работает внутри бэкенда и собирается с `CGO_ENABLED=0` для Intel и
  Apple Silicon. Для сборки с `launchd` ему не нужны Network Extension
  и сертификат Developer ID.
