# TunGo UI

Всем привет! Тут лежит UI для VPN [TunGo](https://github.com/NLipatov/TunGo). Добавляешь свой профиль, жмёшь «Подключить» и всё. Ну и лягушка тут есть.

## Что умеет

- Можно добавить профиль из файла, из буфера или руками. Если профилей несколько, между ними можно переключаться.
- Видно скорость и сколько трафика прошло. Есть диагностика и логи, которые можно сохранить.
- На Android можно пустить российские приложения мимо VPN. Обход для российских IP можно включить отдельно.
- Есть светлая и тёмная темы, настройка масштаба, русский и английский.

## Скриншоты

### Десктопная версия

<a href="docs/screenshots/desktop.png"><img src="docs/screenshots/desktop.png" alt="TunGo на компьютере: активное подключение и статистика" width="720"></a>

<details>
<summary>Как выглядит диагностика</summary>

<img src="docs/screenshots/diagnostics.png" alt="Окно диагностики TunGo с результатами проверок" width="560">

</details>

### Мобильная версия

<a href="docs/screenshots/mobile.png"><img src="docs/screenshots/mobile.png" alt="Главный экран TunGo в мобильной компоновке" width="300"></a>

Профиль на скринах тестовый.

## Как скачать

Вот [свежий релиз на GitHub](https://github.com/jsCommander/Tungo-UI/releases/latest). Оттуда качаешь файл под свою систему:

- **Linux x86-64 с systemd:** поддерживаются Ubuntu, Debian, Linux Mint, Pop!_OS, Fedora, Arch Linux и Manjaro. Для запроса прав нужен `pkexec`. Скачай `.run` и запусти `sh ./TunGo-Setup-*.run` от обычного пользователя. Профили сохранятся.
- **macOS (Intel и Apple Silicon):** распакуй `TunGo-Setup-…-macos-universal.zip` и запусти `TunGo Setup`. Для сборки без Developer ID macOS может запросить разрешение в «Системных настройках → Конфиденциальность и безопасность».
- **Windows x86-64:** запусти `TunGo-Setup-…exe`.
- **Android ARM64:** скачиваешь и ставишь `.apk`.

На компьютере мастер запросит права администратора и настроит VPN. Если TunGo сообщает, что служба недоступна, повторно запусти установщик для своей системы.

## Стек и детали

UI на Godot 4 и GDScript, бэкенд на Go, VPN работает на [ядре TunGo](https://github.com/NLipatov/TunGo). Если хочется открыть проект в Godot, вот [`godot/project.godot`](godot/project.godot).

Как всё устроено и как это собрать, написано в [документе про архитектуру](docs/ARCHITECTURE.ru.md).
