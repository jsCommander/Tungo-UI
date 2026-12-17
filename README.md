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

- **Linux x86-64:** скачиваешь `.run` и запускаешь `sh ./TunGo-Setup-*.run`. Откроется установщик.
- **macOS (Intel и Apple Silicon):** распаковываешь `.zip` и переносишь `TunGo.app` в «Программы».

  **Если Mac не открывает TunGo.** macOS ставит отметку карантина на приложения, скачанные из интернета. При первом открытии Gatekeeper проверяет подпись приложения. У TunGo пока нет подписи Apple Developer ID и нотариализации, поэтому macOS может заблокировать запуск.

  Если скачал TunGo из нашего GitHub-релиза и уже перенёс его в «Программы», открой Терминал и выполни:

  ```bash
  xattr -dr com.apple.quarantine /Applications/TunGo.app
  ```

  Потом открой TunGo как обычно. Команда снимает метку только с TunGo. Если приложение и так открывается, ничего делать не надо.
- **Android ARM64:** скачиваешь и ставишь `.apk`.
- **Windows:** готовой сборки пока нет.

## Стек и детали

UI на Godot 4 и GDScript, бэкенд на Go, VPN работает на [ядре TunGo](https://github.com/NLipatov/TunGo). Если хочется открыть проект в Godot, вот [`godot/project.godot`](godot/project.godot).

Как всё устроено и как это собрать, написано в [документе про архитектуру](docs/ARCHITECTURE.ru.md).
