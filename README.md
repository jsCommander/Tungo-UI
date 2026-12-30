# TunGo UI

TunGo UI подключает компьютер или телефон к VPN-серверу [TunGo](https://github.com/NLipatov/TunGo).
Для подключения нужна конфигурация клиента от администратора сервера.

**[Скачать для Windows, macOS, Linux или Android](https://github.com/jsCommander/Tungo-UI/releases/latest)** · [Установка](#как-установить) · [Помощь с подключением](docs/HELP.ru.md)

<a href="docs/screenshots/desktop.png"><img src="docs/screenshots/desktop.png" alt="TunGo на компьютере: активное подключение и статистика" width="720"></a>

## Как подключиться

1. Нажми **«Добавить профиль»**. При желании дай ему имя.
2. Выбери **«Файл»** и открой конфигурацию или нажми **«Буфер обмена»**, если уже скопировал её. Для ручного ввода нажми **«Вручную»**, вставь JSON и нажми **«Импортировать»**.
3. На главной выбери профиль и нажми **«Подключить»**. Если система запросит разрешение на VPN, подтверди его. Дождись статуса **«Подключено»**.

## Что умеет

- TunGo показывает скорость и объём трафика. Если соединение барахлит, можно запустить диагностику и сохранить журнал.
- Можно включить обход VPN для российских IP-адресов. На Android список адресов ограничен, а для встроенного списка приложений обход включается отдельно.
- Есть светлая и тёмная темы, настройка масштаба, русский и английский.

<details>
<summary>Диагностика и главный экран Android</summary>

<img src="docs/screenshots/diagnostics.png" alt="Окно диагностики TunGo с результатами проверок" width="560">

<a href="docs/screenshots/mobile.png"><img src="docs/screenshots/mobile.png" alt="TunGo на Android: статистика подключения" width="300"></a>

На снимках показан тестовый профиль.

</details>

## Как установить

Скачай установщик для своей системы из [последнего релиза на GitHub](https://github.com/jsCommander/Tungo-UI/releases/latest):

- **Linux x86-64 с systemd:** поддерживаются Ubuntu, Debian, Linux Mint, Pop!_OS, Fedora, Arch Linux и Manjaro. Для запроса прав нужен `pkexec`. Скачай `.run` и запусти `sh ./TunGo-Setup-*.run` от обычного пользователя. Профили сохранятся.
- **macOS (Intel и Apple Silicon):** распакуй `TunGo-Setup-…-macos-universal.zip` и запусти `TunGo Setup`. Для сборки без Developer ID macOS может запросить разрешение в «Системных настройках → Конфиденциальность и безопасность».
- **Windows x86-64:** запусти `TunGo-Setup-…exe`.
- **Android 8 и новее, ARM64:** скачай и установи `.apk`. При первом подключении разреши TunGo создать VPN.

На компьютере мастер запросит права администратора и настроит VPN. Если TunGo сообщает, что служба недоступна, повторно запусти установщик для своей системы.

## Стек и детали

UI на Godot 4 и GDScript, бэкенд на Go, VPN работает на [ядре TunGo](https://github.com/NLipatov/TunGo). Если хочется открыть проект в Godot, вот [`godot/project.godot`](godot/project.godot).

[Архитектура](docs/ARCHITECTURE.ru.md) · [Сборка и публикация](docs/ARCHITECTURE.ru.md#сборка-и-публикация)
