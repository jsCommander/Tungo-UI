extends BaseSignalBus

# --- Signals ---

# Подключение: команды интерфейса и трея для VpnControl.
signal connection_requested(profile_id: String)
signal disconnection_requested
signal availability_check_requested(request_id: String)
signal availability_check_rejected(request_id: String, message: String)

# Состояние VPN: VpnControl уведомляет интерфейс.
## Полная начальная загрузка или изменение связи со службой.
signal vpn_state_changed(view: VpnView)
signal connection_changed(view: VpnView)
signal profiles_changed(view: VpnView)
signal traffic_changed(stats: ConnectionStats)
signal routing_changed(view: VpnView)
signal journal_changed(view: VpnView)
signal reports_changed(view: VpnView)
## Действие пользователя ещё выполняется; состояние туннеля остаётся в снимке.
signal vpn_power_intent_changed

# Жизненный цикл службы и интерфейса.
## Завершить службу и сетевой сеанс.
signal vpn_shutdown_requested
signal vpn_exit_requested
## Отсоединить интерфейс от службы без остановки VPN.
signal vpn_detach_requested
## Служба завершилась или уже недоступна при завершении.
signal vpn_stopped
## Завершение службы не подтверждено; интерфейс может закрыться отдельно.
signal vpn_shutdown_failed

# Профили: импорт из файла, импорт из текста и удаление по ID.
signal profile_file_requested(path: String, profile_name: String, request_id: int)
signal profile_import_requested(content: String, profile_name: String, request_id: int)
signal profile_import_finished(request_id: int, message: String)
signal profile_delete_requested(profile_id: String)
signal profile_update_requested(profile_id: String, profile_name: String, content: String)
signal profile_update_finished(profile_id: String, message: String)

# Маршрутизация: сохранить или сбросить настройки.
signal routing_requested(settings: AppRoutingSettings, reset: bool)
signal routing_saving_changed(saving: bool)

# Общий результат операции для интерфейса.
## Пустое сообщение означает успех; непустое содержит описание проблемы.
signal operation_finished(message: String, error_code: int, connection_command: bool)

# Интерфейс приложения.
## Заменить текущий интерфейс сценой Godot по пути к ресурсу.
## Интерфейс просит закрыть окно. App применяет правила платформы.
signal app_close_requested
signal app_quit_requested
signal app_update_install_requested(path: String, version: String)
signal app_update_install_finished(phase: String)
signal app_update_download_changed(state: ReleaseState)
## Сообщение от приложения, например при завершении или восстановлении окна из трея.
signal app_notice_requested(message: String, kind: Constants.AlertKind)

# Журнал: события интерфейса, страницы из SQLite и сохранение в файл.
## Событие для журнала. VpnControl отправляет службе только известные коды событий.
signal journal_ui_event(code: String, component: String, message: String)
## Изменился локальный буфер записей журнала Godot.
signal journal_local_entries_changed
## Очистить журнал в службе и локальный буфер после подтверждения.
signal journal_clear_requested
## Запросить одну страницу; ответ или ошибка относятся к исходному запросу.
signal journal_requested(query: JournalQuery)
signal journal_received(page: JournalPage)
signal journal_query_failed(query: JournalQuery, message: String)
## Получить текст всех записей по фильтру, без ограничения размером страницы.
signal journal_export_requested(period: Constants.JournalExportPeriod)
## Служба вернула текст экспорта или сообщение об ошибке.
signal journal_export_ready(content: String, message: String)
## Сохранить уже полученный текст через системный диалог Android.
signal journal_save_requested(content: String, filename: String)
## Результат сохранения файла через Android.
signal journal_save_finished(message: String, kind: Constants.AlertKind)

# --- Lifecycle ---

func _ready() -> void:
	# Import requests contain secrets. Never enable reflective payload tracing.
	is_debug_mode = false
	super._ready()
