extends Node

# --- @onready ---

@onready var story: UiTestFixture = %Fixture
@onready var tests: TestSuite = story.tests

# --- Lifecycle ---

func _ready() -> void:
	if story.safe:
		_run.call_deferred()

# --- Private ---

func _run() -> void:
	await tests.describe("Tray", func() -> void:
		await tests.it("disables Connect until the selected profile is usable", func() -> void:
			await story.open()
			var tray: DesktopTray = story.app.get_node("Tray") as DesktopTray
			story.view.profiles[0].invalid = true
			await _present()
			tests.check(tray.popup.is_item_disabled(1), "An invalid saved profile cannot connect from the tray")
			story.view.profiles[0].invalid = false
			await _present()
			tests.check(not tray.popup.is_item_disabled(1), "The repaired profile can connect from the tray")
		)

		await tests.it("shows sleep or chill only from the supplied VPN state, never from a button press", func() -> void:
			await story.open()
			var tray: VpnTray = story.app.get_node("Tray") as VpnTray
			await _present()
			tests.check(tray.icon == VpnTray.SLEEP and tray.tooltip == "TunGo · Не подключено", "An inactive VPN shows the sleeping frog and its readable status")
			await _capture_tray(tray, "sleep")
			await story.click(story.shell.home.power)
			tests.check(story.connections == 1 and tray.icon == VpnTray.SLEEP, "Requesting connection cannot show the connected frog")
			story.view.snapshot.state = Constants.ConnectionState.CONNECTING
			await _present()
			tests.check(tray.icon == VpnTray.SLEEP and tray.tooltip == "TunGo · Подключение…", "A pending connection stays non-connected with the exact phase in its tooltip")
			story.view.snapshot.state = Constants.ConnectionState.CONNECTED
			await _present()
			tests.check(tray.icon == VpnTray.CHILL and tray.tooltip == "TunGo · Подключено", "A supplied connected state shows the chill frog")
			await _capture_tray(tray, "chill")
			await story.click(story.shell.home.power)
			tests.check(story.disconnections == 1 and tray.icon == VpnTray.CHILL, "Requesting disconnect does not hide a still-confirmed connection")
			story.view.snapshot.state = Constants.ConnectionState.DISCONNECTING
			await _present()
			tests.check(tray.icon == VpnTray.SLEEP and tray.tooltip == "TunGo · Отключение…", "Cleanup is not presented as a connected session")
			story.view.snapshot.state = Constants.ConnectionState.DISCONNECTED
			await _present()
			tests.check(tray.icon == VpnTray.SLEEP and tray.tooltip == "TunGo · Не подключено", "A supplied disconnected state returns to sleep")
		)

		await tests.it("shows the red grumpy frog for failure and keeps it until another state arrives", func() -> void:
			await story.open()
			var tray: VpnTray = story.app.get_node("Tray") as VpnTray
			story.view.snapshot.state = Constants.ConnectionState.ERROR
			story.view.snapshot.last_error = VpnError.from_wire({"code": 502})
			await _present()
			tests.check(tray.icon == VpnTray.GRUMPY and tray.tooltip == "TunGo · 502_connection", "A supplied connection error shows the red grumpy frog")
			await _capture_tray(tray, "grumpy")
			await story.click(story.shell.home.power)
			tests.check(story.connections == 1 and tray.icon == VpnTray.GRUMPY, "Retrying does not pretend the failure has been resolved")
			story.view.snapshot.state = Constants.ConnectionState.RECONNECTING
			await _present()
			tests.check(tray.icon == VpnTray.SLEEP and tray.tooltip == "TunGo · Восстанавливаем связь…", "A reconnecting session is not confused with an established connection")
			story.view.snapshot.state = Constants.ConnectionState.RESTARTING
			await _present()
			tests.check(tray.icon == VpnTray.SLEEP and tray.tooltip == "TunGo · Перезапускаем туннель…", "The tray distinguishes a full tunnel restart from recovery")
			story.view.snapshot.state = Constants.ConnectionState.CONNECTED
			story.view.snapshot.last_error = null
			await _present()
			tests.check(tray.icon == VpnTray.CHILL, "A supplied recovery returns the tray to chill")
		)

		await tests.it("warns about a failed service link without inventing a disconnected VPN", func() -> void:
			await story.open()
			var tray: VpnTray = story.app.get_node("Tray") as VpnTray
			story.view.snapshot.state = Constants.ConnectionState.CONNECTED
			await _present()
			story.view.synchronized = false
			await _present()
			tests.check(tray.icon == VpnTray.CHILL and tray.tooltip == "TunGo · Проверяем статус VPN…", "A routine service check names the operation without inventing a failure")
			story.view.sync_message = "VPN-служба не ответила на запрос состояния."
			await _present()
			tests.check(tray.icon == VpnTray.GRUMPY and tray.tooltip.contains("Последний статус: Подключено") and tray.tooltip.contains(story.view.sync_message), "A failed probe shows red and explains that the connection status is only the last known state")
			story.view.synchronized = true
			story.view.sync_message = ""
			await _present()
			tests.check(tray.icon == VpnTray.CHILL and tray.tooltip == "TunGo · Подключено", "A fresh snapshot clears the service-link warning")
		)
	)
	await tests.finish()


func _present() -> void:
	VpnControl.set_fixture_view(story.view)
	await story.frames()


func _capture_tray(tray: VpnTray, label: String) -> void:
	if not OS.get_cmdline_user_args().has("--capture-ui"):
		return
	if not OS.has_feature("macos") or not DisplayServer.has_feature(DisplayServer.FEATURE_STATUS_INDICATOR):
		return
	tray.visible = true
	var screen: int = DisplayServer.get_primary_screen()
	var screen_rect: Rect2 = Rect2(Vector2(DisplayServer.screen_get_position(screen)), Vector2(DisplayServer.screen_get_size(screen)))
	if not await story.until(func() -> bool: return screen_rect.intersects(tray.get_rect()), "macOS places the native tray icon on screen"):
		return
	await get_tree().create_timer(0.3).timeout
	var rect: Rect2 = tray.get_rect()
	var menu_height: int = DisplayServer.screen_get_usable_rect(screen).position.y - roundi(screen_rect.position.y)
	var region: Rect2i = Rect2i(Vector2i(roundi(rect.position.x - rect.size.x), roundi(screen_rect.position.y)), Vector2i(roundi(rect.size.x * 3.0), menu_height))
	var image: Image = DisplayServer.screen_get_image_rect(region)
	if not tests.check(image != null and not image.is_empty(), "The native tray screenshot is available"):
		return
	var folder: String = ProjectSettings.globalize_path("res://temp/ui-review/tray-%d" % OS.get_process_id())
	if not tests.check(DirAccess.make_dir_recursive_absolute(folder) == OK, "The tray screenshot directory is writable"):
		return
	tests.check(image.save_png(folder.path_join(label + ".png")) == OK, "Capture the native menu-bar frog: " + label)
