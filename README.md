# TunGo UI

TunGo UI — графический клиент для VPN [TunGo](https://github.com/NLipatov/TunGo) на Windows, macOS, Linux и Android. Добавь конфигурацию клиента с сервера TunGo как профиль и нажми «Подключить».

## Что умеет

- Можно добавить профиль из файла, из буфера или руками. Если профилей несколько, между ними можно переключаться.
- Видно скорость и сколько трафика прошло. Есть диагностика и логи, которые можно сохранить.
- Можно включить обход VPN для российских IP-адресов. На Android список адресов ограничен, а для встроенного списка приложений обход включается отдельно.
- Есть светлая и тёмная темы, настройка масштаба, русский и английский.

## Скриншоты

Нажми на спящую лягуху — она проснётся, помашет лапой и проследит за курсором. Когда VPN подключён, каждое нажатие после окончания анимации запускает следующую реакцию: кофе, «Матрицу» или протест с плакатом.

### На компьютере

<a href="docs/screenshots/desktop.png"><img src="docs/screenshots/desktop.png" alt="TunGo на компьютере: активное подключение и статистика" width="720"></a>

<details>
<summary>Как выглядит диагностика</summary>

<img src="docs/screenshots/diagnostics.png" alt="Окно диагностики TunGo с результатами проверок" width="560">

</details>

### На Android

<a href="docs/screenshots/mobile.png"><img src="docs/screenshots/mobile.png" alt="TunGo на Android: лягуха за клавиатурой и статистика подключения" width="300"></a>

Профиль на скринах тестовый.

## Как скачать

Вот [свежий релиз на GitHub](https://github.com/jsCommander/Tungo-UI/releases/latest). Оттуда качаешь файл под свою систему:

- **Linux x86-64 с systemd:** поддерживаются Ubuntu, Debian, Linux Mint, Pop!_OS, Fedora, Arch Linux и Manjaro. Для запроса прав нужен `pkexec`. Скачай `.run` и запусти `sh ./TunGo-Setup-*.run` от обычного пользователя. Профили сохранятся.
- **macOS (Intel и Apple Silicon):** распакуй `TunGo-Setup-…-macos-universal.zip` и запусти `TunGo Setup`. Для сборки без Developer ID macOS может запросить разрешение в «Системных настройках → Конфиденциальность и безопасность».
- **Windows x86-64:** запусти `TunGo-Setup-…exe`.
- **Android 8 и новее, ARM64:** скачай и установи `.apk`. При первом подключении разреши TunGo создать VPN.

На компьютере мастер запросит права администратора и настроит VPN. Если TunGo сообщает, что служба недоступна, повторно запусти установщик для своей системы.

## Стек и детали

UI на Godot 4 и GDScript, бэкенд на Go, VPN работает на [ядре TunGo](https://github.com/NLipatov/TunGo). Если хочется открыть проект в Godot, вот [`godot/project.godot`](godot/project.godot).

[Архитектура и сборка](docs/ARCHITECTURE.ru.md) · [Словарь терминов](docs/BUSINESS_ENTITIES.ru.md)
