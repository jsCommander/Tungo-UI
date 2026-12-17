# Графическое приложение TunGo

Приложение для Windows, macOS, Linux и Android: интерфейс Godot и Go-backend.
VPN-ядро подключается через API `tungo/vpn`. Go автоматически скачивает
закреплённую в `go.mod` ревизию [форка TunGo](https://github.com/jsCommander/TunGo).

## Сборка

Команды запускаются из корня этого репозитория с Go 1.27.3, Python 3 и Godot.
Для сборки установщиков нужны экспортные шаблоны той же версии Godot и
инструменты целевой платформы. Параметры каждого скрипта доступны через `--help`.

- `python3 packaging/build_desktop.py` — Go-бэкенд и процесс туннеля для текущей ОС.
- `python3 packaging/macos/build_macos.py` — приложение и образ macOS.
- `python3 packaging/linux/build_linux.py` — приложение для Linux.
- `python3 packaging/android/build_android.py --go "$(command -v go)" --output releases/android` — тестовый APK для Android.
- `python3 publishing/github_releases/publish.py --help` — сборка Linux `.run`, macOS Universal ZIP и подписанного Android APK с загрузкой в черновик GitHub Releases.

Проект для редактора Godot: `godot/project.godot`.

## Документация

- [Архитектура](docs/ARCHITECTURE.ru.md)
- [Бизнес-термины](docs/BUSINESS_ENTITIES.ru.md)

Документация приложения находится в `docs/`.
