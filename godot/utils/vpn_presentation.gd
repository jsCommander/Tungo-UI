class_name VpnPresentation

# --- Constants ---

const STATUS: Array[String] = ["Не подключено", "Подключение…", "Подключено", "Восстанавливаем связь…", "Отключение…", "Не удалось подключиться"]
const TRANSPORT_BADGES: Dictionary[Constants.Transport, Texture2D] = {
	Constants.Transport.WSS: preload("res://assets/ui/icons/transport/wss.svg"),
	Constants.Transport.UDP: preload("res://assets/ui/icons/transport/udp.svg"),
	Constants.Transport.TCP: preload("res://assets/ui/icons/transport/tcp.svg"),
}
const ERROR_NAMES: Dictionary[int, String] = {
	Constants.ErrorCode.UI_ACTION_FAILED: "command_failed",
	Constants.ErrorCode.PROFILE_FILE_READ: "profile_file_read",
	Constants.ErrorCode.UI_SETTINGS_WRITE: "ui_settings_write",
	Constants.ErrorCode.UI_SETTINGS_READ: "ui_settings_read",
	Constants.ErrorCode.JOURNAL_EMPTY: "journal_empty",
	Constants.ErrorCode.JOURNAL_PICKER: "journal_picker",
	Constants.ErrorCode.JOURNAL_WRITE: "journal_write",
	Constants.ErrorCode.REQUEST_REJECTED: "request_rejected",
	Constants.ErrorCode.CONTROL_UNAVAILABLE: "control_unavailable",
	Constants.ErrorCode.OUTCOME_UNKNOWN: "outcome_unknown",
	Constants.ErrorCode.CONTROL_START_FAILED: "control_start_failed",
	204: "forbidden",
	205: "json",
	206: "body_size",
	207: "command",
	Constants.ErrorCode.COMMAND_BUSY: "command_busy",
	220: "internal",
	221: "profile_missing",
	222: "invalid_profile",
	223: "routing_conflict",
	224: "duplicate",
	225: "invalid_dns",
	226: "invalid_keys",
	227: "unsupported_transport",
	228: "name",
	229: "import_size",
	230: "storage",
	231: "storage_corrupt",
	232: "routing_invalid",
	233: "routing_inactive",
	234: "routing_migration",
	235: "routing_revision",
	Constants.ErrorCode.ROUTING_STORAGE: "routing_storage",
	237: "routing_unsupported",
	238: "settings_conflict",
	239: "settings_invalid",
	240: "closing",
	241: "journal_event",
	242: "journal_export",
	243: "journal_query",
	Constants.ErrorCode.JOURNAL_STORAGE: "journal_storage",
	245: "session_query",
	246: "history_query",
	247: "availability_request",
	248: "availability_unavailable",
	249: "test_profile",
	250: "busy",
	251: "cleanup_required",
	252: "session_failure",
	Constants.ErrorCode.VPN_PERMISSION: "permission",
	402: "tun_setup",
	404: "authorization",
	405: "authorization_timeout",
	406: "tun_configuration",
	407: "vpn_conflict",
	408: "installation",
	409: "helper_lost",
	410: "ipc",
	411: "cleanup_timeout",
	413: "lock",
	Constants.ErrorCode.ROUTING_APPS: "routing_apps",
	Constants.ErrorCode.PERMISSION_PENDING: "permission_pending",
	416: "helper_busy",
	417: "helper_failure",
	Constants.ErrorCode.CONNECTION_UNKNOWN: "connection_unknown",
	419: "macos_extension_approval",
	420: "macos_extension_reboot",
	421: "macos_extension_location",
	Constants.ErrorCode.MACOS_SERVICE_SETUP: "macos_service_setup",
	Constants.ErrorCode.MACOS_SERVICE_INSTALL: "macos_service_install",
	Constants.ErrorCode.MACOS_SERVICE_CANCELLED: "macos_service_cancelled",
	501: "connection_timeout",
	502: "connection",
	503: "cleanup",
	504: "configuration",
	505: "core_tun_setup",
	506: "core_busy",
	Constants.ErrorCode.UPDATE_CHECK_FAILED: "update_check_failed",
	Constants.ErrorCode.UPDATE_DOWNLOAD_FAILED: "update_download_failed",
	Constants.ErrorCode.UPDATE_VERIFY_FAILED: "update_verify_failed",
	Constants.ErrorCode.UPDATE_VERSION_CHANGED: "update_version_changed",
	Constants.ErrorCode.UPDATE_CONTROL_FAILED: "update_control_failed",
	Constants.ErrorCode.UPDATE_RELEASE_OPEN_FAILED: "update_release_open_failed",
	Constants.ErrorCode.UPDATE_STORE_OPEN_FAILED: "update_store_open_failed",
	Constants.ErrorCode.UPDATE_INSTALL_UNAVAILABLE: "update_install_unavailable",
	Constants.ErrorCode.UPDATE_INSTALL_INVALID_LOCATION: "update_install_invalid_location",
	Constants.ErrorCode.UPDATE_INSTALL_APK_MISSING: "update_install_apk_missing",
	Constants.ErrorCode.UPDATE_INSTALL_APK_UNREADABLE: "update_install_apk_unreadable",
	Constants.ErrorCode.UPDATE_INSTALL_WRONG_PACKAGE: "update_install_wrong_package",
	Constants.ErrorCode.UPDATE_INSTALL_WRONG_VERSION: "update_install_wrong_version",
	Constants.ErrorCode.UPDATE_INSTALL_NOT_NEWER: "update_install_not_newer",
	Constants.ErrorCode.UPDATE_INSTALL_APK_CHECK_FAILED: "update_install_apk_check_failed",
	Constants.ErrorCode.UPDATE_INSTALL_PERMISSION_DENIED: "update_install_permission_denied",
	Constants.ErrorCode.UPDATE_INSTALL_SETTINGS_FAILED: "update_install_settings_failed",
	Constants.ErrorCode.UPDATE_INSTALL_URI_FAILED: "update_install_uri_failed",
	Constants.ErrorCode.UPDATE_INSTALLER_MISSING: "update_install_installer_missing",
	Constants.ErrorCode.UPDATE_INSTALL_ACCESS_DENIED: "update_install_access_denied",
	Constants.ErrorCode.UPDATE_INSTALL_LAUNCH_FAILED: "update_install_launch_failed",
	Constants.ErrorCode.UPDATE_INSTALL_SHUTDOWN_FAILED: "update_install_shutdown_failed",
	Constants.ErrorCode.UPDATE_INSTALL_FILE_MISSING: "update_install_file_missing",
	Constants.ErrorCode.UPDATE_INSTALL_REJECTED: "update_install_rejected",
}

const ERROR_MESSAGES: Dictionary[int, String] = {
	Constants.ErrorCode.PROFILE_FILE_READ: "Не удалось прочитать конфигурацию (максимум 1 МиБ).",
	Constants.ErrorCode.UI_SETTINGS_WRITE: "Не удалось сохранить настройки интерфейса.",
	Constants.ErrorCode.UI_SETTINGS_READ: "Не удалось прочитать настройки интерфейса. Используются стандартные.",
	Constants.ErrorCode.JOURNAL_EMPTY: "Нет записей для сохранения.",
	Constants.ErrorCode.JOURNAL_PICKER: "Не удалось открыть сохранение логов.",
	Constants.ErrorCode.JOURNAL_WRITE: "Не удалось записать логи полностью. Повторите сохранение.",
	Constants.ErrorCode.CONTROL_UNAVAILABLE: "Подождите, пока TunGo снова получит состояние VPN, затем повторите действие.",
	Constants.ErrorCode.OUTCOME_UNKNOWN: "Связь прервалась. Дождитесь обновления состояния VPN, прежде чем повторять действие.",
	Constants.ErrorCode.CONTROL_START_FAILED: "Не удалось запустить VPN. Откройте TunGo снова. Если код повторится, переустановите приложение.",
	204: "TunGo не получил доступ к своей VPN-службе. Перезапустите приложение и попробуйте снова.",
	205: "Служба не смогла прочитать запрос. Перезапустите TunGo и попробуйте снова.",
	206: "Данные слишком велики. Выберите файл меньшего размера и попробуйте ещё раз.",
	207: "Текущая служба не поддерживает это действие. Обновите TunGo или переустановите приложение.",
	Constants.ErrorCode.COMMAND_BUSY: "Клиент управления VPN занят.",
	220: "Не удалось выполнить действие. Попробуйте снова. Если ошибка повторится, сохраните журнал.",
	221: "Профиль больше не найден. Выберите другой профиль или импортируйте его заново.",
	222: "Не удалось прочитать профиль TunGo. Выберите исходный файл конфигурации или попросите выдать новый.",
	223: "Правила уже изменились. Обновите экран маршрутизации и повторите выбор.",
	224: "Такой профиль уже есть. Выберите его в списке или измените данные нового профиля.",
	225: "Проверьте DNS в профиле: укажите IP-адрес DNS-сервера без имени интерфейса.",
	226: "Ключи профиля не образуют пару. Импортируйте исходный профиль или попросите администратора выдать новый.",
	227: "Выберите профиль TunGo с транспортом WSS, UDP или TCP.",
	228: "Введите название профиля до 80 символов без переносов строки и управляющих знаков.",
	229: "Файл профиля больше 1 МиБ. Выберите исходный файл конфигурации TunGo.",
	230: "Не удалось прочитать или сохранить данные TunGo. Проверьте свободное место и перезапустите приложение.",
	231: "Не удалось прочитать сохранённые данные. Не удаляйте профили; сохраните журнал и обратитесь за помощью.",
	232: "Проверьте список приложений и повторите сохранение правил.",
	233: "Подключите VPN заново, чтобы применить правила.",
	234: "Не удалось перенести правила маршрутизации. Сбросьте правила на этом экране. Профили сохранятся.",
	235: "Не удалось сохранить новые правила. Перезапустите TunGo. Если ошибка повторится, сохраните журнал.",
	Constants.ErrorCode.ROUTING_STORAGE: "Не удалось прочитать правила маршрутизации. Если перезапуск не помог, сбросьте правила на этом экране.",
	237: "Выбор приложений для обхода VPN доступен только на Android.",
	238: "Настройки уже изменились. Обновите экран и повторите выбор.",
	239: "Не удалось применить настройки. Откройте экран настроек заново и повторите выбор.",
	240: "TunGo завершает работу. Откройте приложение снова, чтобы повторить действие.",
	241: "Не удалось записать событие в журнал. Перезапустите TunGo, если ошибка повторяется.",
	242: "Не удалось выгрузить журнал. Попробуйте выбрать другой период и сохранить ещё раз.",
	243: "Не удалось прочитать журнал с этими фильтрами. Сбросьте фильтры и повторите попытку.",
	Constants.ErrorCode.JOURNAL_STORAGE: "Часть событий не сохранилась. Проверьте свободное место и перезапустите TunGo.",
	245: "Не удалось открыть историю подключений. Обновите экран и попробуйте ещё раз.",
	246: "Не удалось открыть историю. Обновите экран и попробуйте ещё раз.",
	247: "Не удалось запустить эту проверку. Откройте диагностику заново и повторите попытку.",
	248: "Подключите VPN, затем запустите диагностику.",
	249: "Реальный VPN отключён в тестовом профиле.",
	250: "Дождитесь завершения текущего действия с VPN, затем повторите попытку.",
	251: "Проверьте, работает ли интернет без VPN. Не подключайтесь снова, пока сеть не восстановится.",
	252: "Не удалось выполнить действие. Попробуйте снова. Если ошибка повторится, сохраните журнал.",
	Constants.ErrorCode.VPN_PERMISSION: "Нажмите «Подключить» ещё раз и разрешите VPN в окне Android. Если запроса нет, проверьте, не включён ли другой VPN.",
	402: "VPN не запустился. Если включён другой VPN, отключите его и попробуйте снова.",
	404: "Если появится системный запрос, разрешите TunGo управлять VPN. Если запроса нет, перезапустите приложение и попробуйте снова.",
	405: "Нажмите «Подключить» и подтвердите системный запрос, пока он открыт.",
	406: "Android не принял настройки сети в профиле. Проверьте их или импортируйте профиль заново.",
	407: "Сначала отключите другой VPN или сеанс TunGo в терминале, затем повторите подключение.",
	408: "Установите TunGo заново из полного дистрибутива для вашей системы.",
	409: "Дождитесь восстановления интернета без VPN, затем откройте TunGo заново.",
	410: "Не удалось связаться с VPN-процессом. Перезапустите TunGo и попробуйте ещё раз.",
	411: "Отключение ещё не подтверждено. Дождитесь восстановления сети и только потом подключайтесь снова.",
	413: "Не удалось получить доступ к VPN. Закройте другие окна TunGo и попробуйте снова.",
	Constants.ErrorCode.ROUTING_APPS: "Не удалось прочитать список приложений Android.",
	Constants.ErrorCode.PERMISSION_PENDING: "Подтвердите разрешение VPN в уже открытом системном окне.",
	416: "Дождитесь завершения текущего действия с VPN, затем повторите попытку.",
	417: "Не удалось связаться с VPN-процессом. Перезапустите TunGo и попробуйте ещё раз.",
	419: "Разрешите сетевое расширение TunGo в «Системных настройках» macOS и нажмите «Подключить» ещё раз.",
	420: "Перезагрузите Mac, чтобы завершить установку сетевого расширения TunGo.",
	421: "Переместите TunGo в папку «Программы» и откройте его оттуда.",
	Constants.ErrorCode.MACOS_SERVICE_SETUP: "Служба VPN macOS требует настройки. Нажмите «Подключить» и подтвердите запрос.",
	Constants.ErrorCode.MACOS_SERVICE_INSTALL: "Не удалось настроить службу VPN. Попробуйте снова и подтвердите запрос macOS.",
	Constants.ErrorCode.MACOS_SERVICE_CANCELLED: "Настройка службы VPN отменена.",
	501: "Проверьте интернет и адрес сервера в профиле. Затем попробуйте ещё раз.",
	502: "Проверьте интернет и попробуйте подключиться снова. Если не получится, сохраните журнал.",
	503: "Проверьте, работает ли интернет без VPN. Не подключайтесь снова, пока сеть не восстановится.",
	504: "Проверьте настройки профиля или импортируйте его заново.",
	505: "VPN не запустился. Если включён другой VPN, отключите его и попробуйте снова.",
	506: "Дождитесь завершения текущего действия с VPN, затем повторите попытку.",
	Constants.ErrorCode.UPDATE_CHECK_FAILED: "Не удалось проверить обновления. Проверьте интернет и нажмите «Проверить».",
	Constants.ErrorCode.UPDATE_DOWNLOAD_FAILED: "Не удалось скачать обновление. Проверьте интернет и свободное место, затем нажмите «Установить».",
	Constants.ErrorCode.UPDATE_VERIFY_FAILED: "Файл обновления не прошёл проверку. Нажмите «Установить», чтобы скачать его заново.",
	Constants.ErrorCode.UPDATE_VERSION_CHANGED: "Версия обновления изменилась. Нажмите «Проверить».",
	Constants.ErrorCode.UPDATE_CONTROL_FAILED: "Служба TunGo не ответила. Подождите и нажмите «Проверить» снова.",
	Constants.ErrorCode.UPDATE_RELEASE_OPEN_FAILED: "Не удалось открыть GitHub. Откройте страницу релизов TunGo в браузере.",
	Constants.ErrorCode.UPDATE_STORE_OPEN_FAILED: "Не удалось открыть магазин. Откройте его вручную и найдите TunGo.",
	Constants.ErrorCode.UPDATE_INSTALL_UNAVAILABLE: "Встроенная установка недоступна. Скачайте обновление через «Открыть GitHub».",
	Constants.ErrorCode.UPDATE_INSTALL_INVALID_LOCATION: "Не удалось открыть загруженный APK. Скачайте TunGo с GitHub.",
	Constants.ErrorCode.UPDATE_INSTALL_APK_MISSING: "Не удалось открыть загруженный APK. Проверьте обновления и скачайте его заново.",
	Constants.ErrorCode.UPDATE_INSTALL_APK_UNREADABLE: "Android не смог прочитать APK. Скачайте TunGo с GitHub.",
	Constants.ErrorCode.UPDATE_INSTALL_WRONG_PACKAGE: "APK предназначен для другого приложения. Скачайте TunGo с GitHub.",
	Constants.ErrorCode.UPDATE_INSTALL_WRONG_VERSION: "Версия в APK не совпадает с выбранной. Скачайте TunGo с GitHub.",
	Constants.ErrorCode.UPDATE_INSTALL_NOT_NEWER: "Скачанная версия не новее установленной. Нажмите «Проверить» ещё раз.",
	Constants.ErrorCode.UPDATE_INSTALL_APK_CHECK_FAILED: "Android не смог проверить APK. Скачайте TunGo с GitHub.",
	Constants.ErrorCode.UPDATE_INSTALL_PERMISSION_DENIED: "Android не разрешил установку. Нажмите «Установить» и выдайте разрешение в настройках.",
	Constants.ErrorCode.UPDATE_INSTALL_SETTINGS_FAILED: "Разрешите TunGo установку неизвестных приложений в настройках Android и повторите попытку.",
	Constants.ErrorCode.UPDATE_INSTALL_URI_FAILED: "Не удалось передать APK установщику. Скачайте TunGo с GitHub.",
	Constants.ErrorCode.UPDATE_INSTALLER_MISSING: "Android не нашёл установщик. Скачайте APK через «Открыть GitHub» и откройте его из «Загрузок».",
	Constants.ErrorCode.UPDATE_INSTALL_ACCESS_DENIED: "Android запретил запуск установки. Проверьте разрешение на установку неизвестных приложений.",
	Constants.ErrorCode.UPDATE_INSTALL_LAUNCH_FAILED: "Не удалось запустить установщик. Скачайте обновление через «Открыть GitHub».",
	Constants.ErrorCode.UPDATE_INSTALL_SHUTDOWN_FAILED: "Не удалось остановить VPN перед установкой. Отключите VPN и повторите попытку.",
	Constants.ErrorCode.UPDATE_INSTALL_FILE_MISSING: "Файл обновления не найден. Проверьте обновления и скачайте его заново.",
	Constants.ErrorCode.UPDATE_INSTALL_REJECTED: "Android отклонил установку. Причина записана в разделе «Логи».",
}

# --- Public ---

static func transport_name(transport: Constants.Transport) -> String:
	return "" if transport == Constants.Transport.UNKNOWN else str(Constants.Transport.find_key(transport))


static func journal_color_name(entry: JournalEntry) -> StringName:
	if entry.level in ["WARN", "ERROR"]:
		return StringName("log_" + entry.level.to_lower())
	return StringName("log_" + Constants.JOURNAL_SOURCES[entry.source].to_lower())


static func status(view: VpnView) -> String:
	if not view.received:
		return TranslationServer.translate("Читаем настройки…" if view.sync_message.is_empty() else "Статус VPN неизвестен")
	var current: String = "Добавьте профиль"
	if view.snapshot.state == Constants.ConnectionState.ERROR:
		current = error_identifier(_snapshot_error_code(view.snapshot))
	elif not view.profiles.is_empty():
		current = STATUS[view.snapshot.state]
	if not view.synchronized and not view.sync_message.is_empty():
		return TranslationServer.translate("Последний статус: %s") % TranslationServer.translate(current)
	return TranslationServer.translate(current)


static func error_message(code: int) -> String:
	return TranslationServer.translate(ERROR_MESSAGES.get(code, "Попробуйте снова. Если ошибка повторится, сохраните журнал и передайте его вместе с кодом ошибки."))


static func connection_error_code(view: VpnView) -> int:
	if not view.synchronized and not view.sync_message.is_empty():
		return view.sync_error_code if view.sync_error_code != Constants.ErrorCode.NONE else Constants.ErrorCode.CONTROL_UNAVAILABLE
	if view.snapshot.state != Constants.ConnectionState.ERROR:
		return Constants.ErrorCode.NONE
	return _snapshot_error_code(view.snapshot)


static func error_identifier(code: int) -> String:
	var error_name: String = ERROR_NAMES.get(code, "")
	return "%d_%s" % [code, error_name] if not error_name.is_empty() else str(code)


static func action_text(disconnect: bool, has_profiles: bool) -> String:
	if disconnect:
		return "Отключить"
	return "Подключить" if has_profiles else "Добавить профиль"


static func download_result(probe: VpnAvailability.Download) -> String:
	if probe.state == "ok":
		return TranslationServer.translate("Загружено %s") % _transfer_volume(probe)
	var verdict: String = TranslationServer.translate(_transfer_status(probe))
	if probe.received_bytes > 0 or probe.expected_bytes > 0:
		return "%s · %s" % [verdict, _transfer_volume(probe)]
	return verdict


static func profile_signature(view: VpnView, selected_id: String) -> String:
	var fields: PackedStringArray = [selected_id, str(view.snapshot.state), view.snapshot.active_profile_id, str(view.synchronized)]
	for profile: ProfileInfo in view.profiles:
		fields.append_array([profile.id, profile.name, profile.endpoint, str(profile.transport)])
	return JSON.stringify(fields)

# --- Private ---

static func _snapshot_error_code(snapshot: ConnectionSnapshot) -> int:
	var failure: VpnError = snapshot.last_error
	return failure.code if failure != null and failure.code != Constants.ErrorCode.NONE else Constants.ErrorCode.CONNECTION_UNKNOWN


static func _transfer_volume(probe: VpnAvailability.Download) -> String:
	if probe.expected_bytes <= 0:
		return VpnFormat.bytes(probe.received_bytes).replace(" ", "\u00a0")
	if probe.expected_bytes < 1024:
		return TranslationServer.translate("%d / %d Б") % [probe.received_bytes, probe.expected_bytes]
	return TranslationServer.translate("%s / %s КиБ") % [_kib(probe.received_bytes), _kib(probe.expected_bytes)]


static func _transfer_status(probe: VpnAvailability.Download) -> String:
	match probe.state:
		"interrupted":
			return "Обрыв"
		"timeout", "unreachable":
			return "Нет ответа"
		"unexpected_response":
			return "Неожиданный ответ"
		_:
			return "Недоступно"


static func _kib(bytes: int) -> String:
	return String.num(bytes / 1024.0, 0 if bytes % 1024 == 0 else 1)
