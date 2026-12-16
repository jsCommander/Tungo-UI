class_name VpnPresentation

# --- Constants ---

const STATUS: Array[String] = ["Не подключено", "Подключение…", "Подключено", "Восстанавливаем связь…", "Отключение…", "Не удалось подключиться"]

# --- Public ---

static func journal_color_name(entry: JournalEntry) -> StringName:
	if entry.level in ["WARN", "ERROR"]:
		return StringName("log_" + entry.level.to_lower())
	return StringName("log_" + Constants.JOURNAL_SOURCES[entry.source].to_lower())


static func status(view: VpnView) -> String:
	if not view.received:
		return "Связь с VPN-службой…" if view.sync_message.is_empty() else "Нет связи с VPN-службой"
	var current: String = STATUS[view.snapshot.state] if not view.profiles.is_empty() else "Добавьте профиль"
	if not view.synchronized and not view.sync_message.is_empty():
		return "Последний статус: " + current
	return current


static func action_text(snapshot: ConnectionSnapshot, has_profiles: bool) -> String:
	if not has_profiles:
		return "Добавить профиль"
	if snapshot.state == Constants.ConnectionState.CONNECTED:
		return "Отключить"
	return "Отменить" if snapshot.is_active() else "Подключить"


static func download_result(probe: VpnAvailability.Download) -> String:
	if probe.state == "ok":
		return "Загружено %s" % _transfer_volume(probe)
	var verdict: String = _transfer_status(probe)
	if probe.received_bytes > 0 or probe.expected_bytes > 0:
		return "%s · %s" % [verdict, _transfer_volume(probe)]
	return verdict


static func profile_signature(view: VpnView, selected_id: String) -> String:
	var fields: PackedStringArray = [selected_id, str(view.snapshot.state), view.snapshot.active_profile_id, str(view.synchronized)]
	for profile: ProfileInfo in view.profiles:
		fields.append_array([profile.id, profile.name, profile.endpoint])
	return JSON.stringify(fields)

# --- Private ---

static func _transfer_volume(probe: VpnAvailability.Download) -> String:
	if probe.expected_bytes <= 0:
		return VpnFormat.bytes(probe.received_bytes).replace(" ", "\u00a0")
	if probe.expected_bytes < 1024:
		return "%d\u00a0/\u00a0%d\u00a0Б" % [probe.received_bytes, probe.expected_bytes]
	return "%s\u00a0/\u00a0%s\u00a0КиБ" % [_kib(probe.received_bytes), _kib(probe.expected_bytes)]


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
