class_name VpnPresentation

# --- Constants ---

const STATUS: Array[String] = ["Не подключено", "Подключение…", "Подключено", "Восстанавливаем связь…", "Отключение…", "Не удалось подключиться"]

# --- Public ---

static func status(view: VpnView) -> String:
	if not view.received:
		return "Связь с VPN-службой…" if view.sync_message.is_empty() else "Нет связи с VPN-службой"
	var current: String = STATUS[view.snapshot.state] if not view.profiles.is_empty() else "Добавьте профиль"
	if not view.synchronized and not view.sync_message.is_empty():
		return "Последний статус: " + current
	return current


static func detail(snapshot: ConnectionSnapshot, has_profiles: bool) -> String:
	if not has_profiles:
		return "Импортируйте конфигурацию, чтобы начать"
	if snapshot.last_error != null:
		return snapshot.last_error.message
	if snapshot.state in [Constants.ConnectionState.CONNECTING, Constants.ConnectionState.RECONNECTING]:
		return "Можно отменить в любой момент"
	return ""


static func action_text(snapshot: ConnectionSnapshot, has_profiles: bool) -> String:
	if not has_profiles:
		return "Добавить профиль"
	if snapshot.state == Constants.ConnectionState.CONNECTED:
		return "Отключить"
	return "Отменить" if snapshot.is_active() else "Подключить"


static func action_tooltip(snapshot: ConnectionSnapshot) -> String:
	return "Отключить VPN" if snapshot.is_active() else "Подключить VPN"


static func rates(stats: ConnectionStats) -> String:
	if stats.elapsed_seconds <= 0.0:
		return "↓ —\n↑ —"
	return "↓ %s/с\n↑ %s/с" % [VpnFormat.bytes(stats.rx_bytes_per_second), VpnFormat.bytes(stats.tx_bytes_per_second)]


static func totals(stats: ConnectionStats) -> String:
	return "Всего\n%s" % VpnFormat.bytes(stats.rx_bytes + stats.tx_bytes) if stats.elapsed_seconds > 0.0 else "Всего\n—"


static func duration(stats: ConnectionStats) -> String:
	return "Время\n%s" % VpnFormat.duration(stats.elapsed_seconds) if stats.elapsed_seconds > 0.0 else "Время\n—"


static func profile_signature(view: VpnView, selected_id: String) -> String:
	var fields: PackedStringArray = [selected_id, str(view.snapshot.state), view.snapshot.active_profile_id, str(view.synchronized)]
	for profile: ProfileInfo in view.profiles:
		fields.append_array([profile.id, profile.name, profile.endpoint])
	return JSON.stringify(fields)
