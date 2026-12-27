extends Node

# --- @onready ---

@onready var story: UiTestFixture = %Fixture
@onready var tests: TestSuite = story.tests

# --- Lifecycle ---

func _ready() -> void:
	if story.safe:
		_run.call_deferred()

# --- Private ---

func _eyelids_at(mascot: FrogMascot, closure: float) -> bool:
	for lid: Sprite2D in [mascot.upper_lid, mascot.lower_lid, mascot.right_upper_lid, mascot.right_lower_lid]:
		var material: ShaderMaterial = lid.material as ShaderMaterial
		if not lid.is_visible_in_tree() or not is_equal_approx(material.get_shader_parameter(&"closure"), closure):
			return false
	return true


func _run() -> void:
	# Both layouts play the mascot reactions in real time, including the coffee boost.
	tests.timeout_seconds = 65.0
	await tests.describe("Home", func() -> void:
		await tests.it("keeps connection controls reachable when the window grows and shrinks", func() -> void:
			await story.open()
			tests.check(story.shell.nav_home.button_pressed, "Home starts active")
			tests.check(story.shell.home.power.theme_type_variation == &"KitSuccessAction" and story.shell.home.power.get_theme_color("font_color") == Color.WHITE, "Connect uses the success button style with white text")
			tests.check(story.shell.home.check_connection.disabled, "Diagnostics are unavailable before VPN connects")
			tests.check(story.shell.home.scope.mascot.get_tooltip().is_empty() and story.shell.home.power.get_tooltip().is_empty() and story.shell.home.hero_status.get_tooltip().is_empty(), "Hovering over the frog, the labeled button or the normal status does not show redundant text")
			for size: Vector2i in [Vector2i(320, 480), Vector2i(390, 844), Vector2i(600, 700), Vector2i(768, 1024), Vector2i(1280, 800), Vector2i(320, 480)]:
				story.resize(size)
				await story.frames()
				var shell: AppView = story.shell
				tests.check(story.fits(shell.home.power) and story.fits(shell.home.scope.mascot) and story.fits(shell.home.profile), "The frog, profile picker and Connect fit at %s" % size)
				tests.check(story.fits(shell.nav_home), "Home navigation remains reachable after resizing")
				tests.check(story.fits(shell.home.check_connection) and story.fits(shell.home.add_profile), "Both header actions remain reachable at %s" % size)
				if shell.navigation.vertical == false:
					tests.check(shell.page_scroll.get_global_rect().end.y <= shell.navigation.get_global_rect().position.y and story.fits(shell.navigation), "The pinned tabs never cover the scrolling area or scroll offscreen")
				await story.capture("home-%d" % size.x)
			await story.click(story.shell.home.power)
			tests.check(story.connections == 1, "Connect still works after a grow-shrink round trip")
		)

		await tests.it("uses Disconnect to stop a pending connection", func() -> void:
			await story.open()
			# Prepare a pending backend state; this case proves cancellation input,
			# not a real VPN connection or its successful completion.
			story.view.snapshot.state = Constants.ConnectionState.CONNECTING
			story.shell.present(story.view)
			await story.frames()
			var home: HomePage = story.shell.home
			tests.check(home.power.text == "Отключить" and not home.power.disabled and home.power.theme_type_variation == &"KitErrorAction" and home.power.icon == KitHome.DISCONNECT_ICON, "While connecting, the standard red Disconnect action and icon are available")
			var spinner: Rect2 = home.status_spinner.get_global_rect()
			var status: Rect2 = home.hero_status.get_global_rect()
			tests.check(home.hero_status.text == "Подключение" and home.hero_status.get_visible_line_count() == 1 and home.status_spinner.is_visible_in_tree() and spinner.end.x <= status.position.x and absf(spinner.get_center().y - status.get_center().y) <= 1.0 and status.end.y <= home.power.global_position.y, "Connecting shows progress next to the status above the button")
			await story.capture("connecting")
			await story.click(home.power)
			tests.check(story.disconnections == 1 and home.connection_status.text == "Подключение…", "Disconnect requests a stop but does not claim that cleanup has finished")
		)

		await tests.it("reads session traffic and disconnects without hiding a still-active connection", func() -> void:
			await story.open()
			SD.set_theme_mode(Constants.ThemeMode.LIGHT)
			await story.frames()
			var action_y: float = story.shell.home.power.global_position.y
			tests.check(story.shell.home.status_cell.modulate.a == 0.0, "Home hides statistics before the session starts")
			story.view.snapshot.state = Constants.ConnectionState.CONNECTED
			story.view.snapshot.active_profile_id = story.view.profiles[0].id
			story.view.snapshot.stats.elapsed_seconds = 42.0
			story.view.snapshot.stats.interruptions = 0
			story.view.snapshot.stats.rx_bytes_per_second = 4096
			story.view.snapshot.stats.tx_bytes_per_second = 2048
			story.view.snapshot.stats.rx_bytes = 1048576
			story.view.snapshot.stats.tx_bytes = 1024
			var download_report: Dictionary = {
				"request_id": "previous-test",
				"youtube": {"state": "ok", "received_bytes": 65536, "expected_bytes": 65536},
				"discord": {"state": "interrupted", "received_bytes": 16384, "expected_bytes": 65536},
				"list_status": "not_listed",
			}
			story.view.snapshot.availability = VpnAvailability.from_wire(download_report)
			story.shell.present(story.view)
			await story.frames()
			tests.check(story.shell.home.power.text == "Отключить" and story.shell.home.connection_status.text == "Подключено", "A confirmed session offers Disconnect")
			tests.check(is_equal_approx(action_y, story.shell.home.power.global_position.y), "Showing statistics keeps the primary action in place")
			tests.check(not story.shell.home.status_spinner.is_visible_in_tree() and story.shell.home.power.theme_type_variation == &"KitErrorAction" and story.shell.home.power.icon == KitHome.DISCONNECT_ICON, "The spinner stops and the Disconnect action keeps its red style and icon")
			tests.check(story.shell.home.power.get_theme_color("font_color") == Color.WHITE, "Disconnect keeps white text")
			tests.check(story.shell.home.status_cell.modulate.a == 1.0 and story.fits(story.shell.home.status_block) and story.shell.home.rx.text == "4.0 КиБ/с" and story.shell.home.tx.text == "2.0 КиБ/с", "Home shows traffic rates independently of diagnostic results")
			tests.check(story.shell.home.hero_status.text == "Подключено" and story.shell.home.hero_status.get_global_rect().end.y <= story.shell.home.power.get_global_rect().position.y, "The confirmed connection status is prominent above the action")
			tests.check(story.fits(story.shell.home.session_rx) and story.fits(story.shell.home.session_tx) and story.shell.home.session_rx.text == "1.0 МиБ" and story.shell.home.session_tx.text == "1.0 КиБ", "The traffic readout shows received and sent totals from the VPN session")
			var interruptions: Label = story.shell.home.session_interruptions
			tests.check(story.fits(interruptions) and interruptions.text == "0" and interruptions.get_theme_color("font_color") == interruptions.get_theme_color("text", "App"), "Zero interruptions use the normal light theme text color")
			story.view.snapshot.stats.interruptions = 2
			story.shell.present(story.view)
			await story.frames()
			tests.check(interruptions.text == "2" and interruptions.get_theme_color("font_color") == interruptions.get_theme_color("log_warn", "App"), "A nonzero count uses the light theme warning color")
			await story.capture("connected")
			story.resize(Vector2i(320, 480))
			await story.frames()
			tests.check(story.fits(story.shell.home.rx) and story.fits(story.shell.home.tx), "The traffic readout fits on a 320×480 phone without scrolling")
			tests.check(story.fits(story.shell.home.session_tx) and story.shell.home.session_rx.global_position.y >= story.shell.home.tx.get_global_rect().end.y, "On narrow screens the totals are below the rates")
			tests.check(story.fits(story.shell.home.session_time) and story.fits(interruptions) and story.shell.home.session_time.text == "00:00:42" and story.shell.home.session_time.global_position.y >= story.shell.home.session_tx.get_global_rect().end.y, "On a short phone the duration and interruptions fit below the traffic totals")
			await story.capture("connected-small-phone")
			var check_requests: Array[String] = []
			var availability_listeners: Array[Dictionary] = []
			availability_listeners.assign(SB.availability_check_requested.get_connections())
			for listener: Dictionary in availability_listeners:
				SB.availability_check_requested.disconnect(listener["callable"])
			SB.availability_check_requested.connect(func(request_id: String) -> void: check_requests.append(request_id), CONNECT_ONE_SHOT)
			await story.click(story.shell.home.check_connection)
			var dialog: BaseDialog = story.shell.dialog_manager.current_dialog
			var check: Button = dialog.get_node("%Check") as Button
			var youtube: CheckValue = dialog.get_node("%YouTube") as CheckValue
			var discord: CheckValue = dialog.get_node("%Discord") as CheckValue
			var lists: CheckValue = dialog.get_node("%Scanner") as CheckValue
			var external: KitExternalLink = dialog.get_node("%BrowserCheck") as KitExternalLink
			tests.check(check_requests.is_empty() and story.fits(check) and story.fits(youtube.result) and story.fits(discord.result) and story.fits(lists.result), "Opening diagnostics does not start a check and all three results fit on a short phone")
			tests.check(check.text == "Запустить тесты" and youtube.result.text == "Не проверено" and lists.result.text == "Не проверено", "Opening diagnostics hides the previous report")
			tests.check(story.fits(external) and external.url == "https://cheburcheck.ru/check?target=example.invalid", "Cheburcheck opens the active profile host without its port")
			tests.check(external.global_position.y >= check.get_global_rect().end.y and is_equal_approx(check.get_global_rect().get_center().x, external.get_global_rect().get_center().x), "Phone diagnostics stack and center both actions")
			await story.capture("connection-check-empty-phone")
			var pending_colors: Array[Color] = []
			discord.spinner.visibility_changed.connect(func() -> void:
				if discord.spinner.is_visible_in_tree():
					pending_colors.append(discord.caption.get_theme_color("font_color"))
			)
			await story.click(check)
			for listener: Dictionary in availability_listeners:
				SB.availability_check_requested.connect(listener["callable"], listener["flags"])
			tests.check(check_requests.size() == 1, "Pressing Start tests starts diagnostics")
			tests.check(pending_colors.has(discord.caption.get_theme_color("log_warn", "AppDarkJournal")), "A running check turns its row yellow before any answer")
			SB.vpn_state_changed.emit(story.view)
			tests.check(discord.spinner.is_visible_in_tree(), "A report from a different request does not end the check")
			download_report["request_id"] = check_requests.front() if not check_requests.is_empty() else ""
			story.view.snapshot.availability = VpnAvailability.from_wire(download_report)
			SB.vpn_state_changed.emit(story.view)
			await story.frames()
			tests.check(discord.result.text.replace("\u00a0", " ") == "Обрыв · 16 / 64 КиБ" and youtube.result.text.replace("\u00a0", " ") == "Загружено 64 / 64 КиБ", "The verdict and bytes appear together after the check")
			tests.check(discord.result.get_theme_color("font_color") == discord.result.get_theme_color("log_error", "AppDarkJournal") and discord.caption.get_theme_color("font_color") == discord.result.get_theme_color("font_color") and youtube.result.get_theme_color("font_color") == youtube.result.get_theme_color("log_core", "AppDarkJournal"), "The label and result share their outcome color")
			tests.check(lists.result.text == "В списках не найден" and story.fits(external), "The finished results and both actions fit on the phone")
			await story.capture("connection-check-phone")
			story.resize(Vector2i(1040, 700))
			await story.frames()
			tests.check(discord.result.global_position.x >= discord.caption.get_global_rect().end.x and is_equal_approx(discord.result.get_global_rect().get_center().y, discord.caption.get_global_rect().get_center().y), "Desktop keeps the name and completed result on one line")
			tests.check(is_equal_approx(discord.result.global_position.x, youtube.result.global_position.x) and is_equal_approx(discord.result.global_position.x, lists.result.global_position.x), "Desktop aligns all results in one column")
			var action_bounds: Rect2 = check.get_global_rect().merge(external.get_global_rect())
			tests.check(external.global_position.x >= check.get_global_rect().end.x and is_equal_approx(check.global_position.y, external.global_position.y) and absf(action_bounds.get_center().x - get_viewport().get_visible_rect().get_center().x) <= 1.0, "Desktop diagnostics center both actions on one row")
			await story.capture("connection-check-desktop")
			await story.key(KEY_ESCAPE)
			tests.check(not story.shell.dialog_manager.is_open, "Escape closes the connection check")
			await story.click(story.shell.home.check_connection)
			dialog = story.shell.dialog_manager.current_dialog
			youtube = dialog.get_node("%YouTube") as CheckValue
			SB.vpn_state_changed.emit(story.view)
			tests.check(youtube.result.text == "Не проверено", "Reopening diagnostics starts empty even when the backend still reports the previous result")
			await story.capture("connection-check-empty-desktop")
			await story.key(KEY_ESCAPE)
			await story.frames()
			var home: KitHome = story.shell.home
			var profile_edges: Rect2 = home.profile_row.get_global_rect()
			var workspace: Rect2 = story.shell.page_scroll.get_global_rect()
			tests.check(is_equal_approx(profile_edges.position.x, workspace.position.x + 16.0) and is_equal_approx(profile_edges.end.x, workspace.end.x - 16.0), "Desktop Home keeps 16-pixel insets on both sides")
			var frog_area: Rect2 = home.scope.get_global_rect()
			var status_area: Rect2 = home.status_block.get_global_rect()
			tests.check(absf(home.power.get_global_rect().get_center().x - frog_area.get_center().x) <= 1.0, "The connection button stays centered under the frog")
			tests.check(status_area.position.x >= workspace.position.x and status_area.position.y >= home.power.get_global_rect().end.y, "Desktop statistics appear below the connection controls in the workspace")
			tests.check(not home.logs_cell.is_visible_in_tree(), "Desktop Home does not show recent logs")
			tests.check(story.fits(home.rx) and story.fits(home.tx), "Desktop keeps both traffic rates visible")
			tests.check(story.fits(home.session_tx) and is_equal_approx(home.session_rx.global_position.y, home.rx.global_position.y) and home.session_rx.global_position.x > home.rx.global_position.x, "On wide screens rates and totals sit side by side")
			tests.check(story.fits(home.session_time) and home.session_time.text == "00:00:42" and home.session_interruptions.text == "2" and home.session_time.global_position.x > home.session_rx.global_position.x, "Wide screens show elapsed time and reported tunnel interruptions")
			await story.capture("connected-desktop")
			story.view.snapshot.state = Constants.ConnectionState.RECONNECTING
			story.view.snapshot.stats.interruptions = 3
			story.shell.present(story.view)
			await story.frames()
			tests.check(story.fits(home.session_interruptions) and home.session_interruptions.text == "3" and home.rx.text == "—", "The counter remains readable while VPN reconnects")
			tests.check(home.hero_status.text == "Восстанавливаем связь…" and home.status_spinner.is_visible_in_tree() and home.power.icon == KitHome.DISCONNECT_ICON, "Reconnection shows its own status and keeps the Disconnect icon")
			story.view.snapshot.state = Constants.ConnectionState.CONNECTED
			story.shell.present(story.view)
			await story.frames()
			story.resize(Vector2i(390, 844))
			await story.frames()
			await story.click(story.shell.home.power)
			tests.check(story.disconnections == 1 and story.shell.home.connection_status.text == "Подключено", "Disconnect waits for backend confirmation rather than hiding a live session")
			story.view.snapshot.state = Constants.ConnectionState.DISCONNECTING
			story.shell.present(story.view)
			await story.frames()
			tests.check(home.status_cell.modulate.a == 0.0, "Stale statistics are hidden when the tunnel stops carrying traffic")
			await story.click(story.shell.home.power)
			tests.check(story.disconnections == 1 and story.shell.home.connection_status.text == "Отключение…", "Repeated activation cannot interrupt ongoing cleanup")
		)

		await tests.it("keeps the frog at the same size through connection and disconnection", func() -> void:
			await story.open()
			var body: Sprite2D = story.shell.home.scope.mascot.body
			var body_width: float = body.global_scale.x
			var area: Rect2 = story.shell.home.scope.mascot.get_global_rect()
			var anchor: Vector2 = area.position - story.shell.home.visual_cell.global_position
			var action: Rect2 = story.shell.home.power.get_global_rect()
			await story.click(story.shell.home.power)
			story.view.snapshot.state = Constants.ConnectionState.CONNECTING
			story.shell.present(story.view)
			await story.frames()
			tests.check(story.shell.home.scope.mascot.size.is_equal_approx(area.size) and (story.shell.home.scope.mascot.global_position - story.shell.home.visual_cell.global_position).is_equal_approx(anchor), "Waking the frog preserves its size and its place within the connection panel")
			await story.capture("frog-connecting")
			tests.check(is_equal_approx(body.global_scale.x, body_width), "Thinking keeps the sleeping frog's body width")
			story.view.snapshot.state = Constants.ConnectionState.CONNECTED
			story.shell.present(story.view)
			await story.frames()
			tests.check(story.shell.home.scope.mascot.size.is_equal_approx(area.size) and (story.shell.home.scope.mascot.global_position - story.shell.home.visual_cell.global_position).is_equal_approx(anchor), "The happy expression uses exactly the same artwork area")
			await story.capture("frog-connected")
			tests.check(is_equal_approx(body.global_scale.x, body_width), "The monitor fits without shrinking the frog")
			await story.click(story.shell.home.power)
			story.view.snapshot.state = Constants.ConnectionState.DISCONNECTED
			story.shell.present(story.view)
			await story.frames()
			tests.check(story.shell.home.scope.mascot.size.is_equal_approx(area.size) and (story.shell.home.scope.mascot.global_position - story.shell.home.visual_cell.global_position).is_equal_approx(anchor) and story.shell.home.power.size.is_equal_approx(action.size), "Returning to sleep preserves the same character size and panel placement")
			await story.capture("frog-disconnected")
			tests.check(is_equal_approx(body.global_scale.x, body_width), "The frog keeps its width when the monitor disappears")
		)

		await tests.it("returns to an existing session without discarding it when the service link is being restored", func() -> void:
			await story.open()
			story.view.snapshot.state = Constants.ConnectionState.CONNECTED
			story.shell.present(story.view)
			await story.click(story.shell.nav_settings)
			if DisplayServer.get_name() != "headless":
				get_window().mode = Window.MODE_MINIMIZED
				if not await story.until(func() -> bool: return DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_MINIMIZED, "The user can minimize the window"):
					return
			story.view.synchronized = false
			story.view.sync_message = ""
			story.shell.present(story.view)
			if DisplayServer.get_name() != "headless":
				get_window().mode = Window.MODE_WINDOWED
				get_window().grab_focus()
				if not await story.until(func() -> bool: return DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_WINDOWED, "The user can restore the window"):
					return
			await story.frames()
			await story.click(story.shell.nav_home)
			tests.check(story.shell.home.connection_status.text == "Подключено" and story.shell.home.profile.get_item_text(0) == "Тестовый профиль 1" and not story.shell.notice_overlay.alert.visible, "Returning immediately preserves the known session and profile without a status-lost warning")
			await story.click(story.shell.home.power)
			tests.check(story.connections == 0 and story.disconnections == 0, "While checking the service, returning to the app cannot start or stop VPN")
			story.view.synchronized = true
			story.shell.present(story.view)
			await story.frames()
			tests.check(story.shell.home.connection_status.text == "Подключено" and story.shell.home.power.text == "Отключить", "The service confirms the retained session without another connection")
			await story.click(story.shell.home.power)
			tests.check(story.disconnections == 1, "Once the link returns, the existing session can be stopped normally")
			await story.capture("resumed-existing-session")
		)

		await tests.it("shows startup progress without an unconfirmed connection action", func() -> void:
			await story.open(Vector2i(390, 844), 0, true)
			var home: KitHome = story.shell.home
			tests.check(home.hero_status.text == "Инициализация…" and home.hero_status.get_visible_line_count() == 1 and home.status_spinner.is_visible_in_tree() and not story.shell.notice_overlay.alert.visible, "Home shows initialization progress")
			tests.check(story.fits(home.add_profile) and story.fits(home.check_connection) and story.fits(home.profile) and home.add_profile.disabled and home.check_connection.disabled, "Header actions and profile selection stay visible during initialization")
			var header: Rect2 = home.home_header.get_global_rect()
			var picker: Rect2 = home.profile.get_global_rect()
			var add_button: Rect2 = home.add_profile.get_global_rect()
			tests.check(home.status_spinner.get_global_rect().end.x <= home.hero_status.global_position.x and absf(home.status_spinner.get_global_rect().get_center().y - home.hero_status.get_global_rect().get_center().y) <= 1.0, "The spinner sits to the left of the status on the same line")
			tests.check(not home.power.is_visible_in_tree() and home.profile.disabled, "Startup hides the action until the service reports its state")
			var mascot: Rect2 = home.scope.mascot.get_global_rect()
			var status_y: float = home.hero_status.global_position.y
			await story.click(home.scope.mascot)
			tests.check(home.scope.mascot.thought.is_visible_in_tree() and story.pets == 0, "Initialization shows a thought bubble and ignores pet taps")
			tests.check(_eyelids_at(home.scope.mascot, 0.0), "Both eyes are open during initialization")
			await story.capture("waiting-for-service")
			var confirmed: VpnView = VpnView.new()
			confirmed.received = true
			confirmed.synchronized = true
			VpnControl.set_fixture_view(confirmed)
			await story.frames()
			tests.check(story.fits(home.power) and home.power.text == "Добавить профиль" and not home.power.disabled, "An empty store offers profile import")
			tests.check(mascot == home.scope.mascot.get_global_rect() and status_y == home.hero_status.global_position.y, "Showing the action keeps the mascot and status in place")
			tests.check(not home.status_spinner.is_visible_in_tree(), "The startup spinner disappears after the first response")
			tests.check(header == home.home_header.get_global_rect() and picker == home.profile.get_global_rect() and add_button == home.add_profile.get_global_rect(), "An empty response keeps the header and selector in place")
		)

		await tests.it("shows Disconnect directly when the VPN is already active at startup", func() -> void:
			await story.open(Vector2i(1280, 800), 0, true)
			var home: KitHome = story.shell.home
			tests.check(not home.power.is_visible_in_tree(), "No action is offered before the first snapshot")
			var status_y: float = home.hero_status.global_position.y
			var confirmed: VpnView = VpnView.new()
			confirmed.received = true
			confirmed.synchronized = true
			confirmed.snapshot.state = Constants.ConnectionState.CONNECTED
			VpnControl.set_fixture_view(confirmed)
			await story.frames()
			tests.check(story.fits(home.power) and home.power.text == "Отключить" and not home.power.disabled, "An existing session immediately offers Disconnect")
			tests.check(status_y == home.hero_status.global_position.y, "The confirmed status stays in place")
		)

		await tests.it("warns about the service only after a failed state check and clears the warning on recovery", func() -> void:
			await story.open()
			story.view.snapshot.state = Constants.ConnectionState.CONNECTED
			story.view.synchronized = false
			story.view.sync_message = ""
			story.shell.present(story.view)
			await story.frames()
			tests.check(story.shell.home.connection_status.text == "Подключено" and not story.shell.notice_overlay.alert.visible, "An in-progress backend check keeps the last state without an alert")
			await story.capture("resume-checking-quiet")
			story.view.sync_message = "VPN-служба не ответила на запрос состояния. Проверьте, работает ли сервис."
			story.shell.present(story.view)
			await story.frames()
			tests.check(story.shell.notice_overlay.alert.is_visible_in_tree() and story.shell.notice_overlay.alert.message_label.accessibility_name.begins_with("Предупреждение:") and story.shell.notice_overlay.alert.message_label.text == story.view.sync_message, "A failed backend probe produces an actual service warning")
			tests.check(story.shell.home.hero_status.text == "111_control_unavailable" and not story.shell.notice_overlay.alert.code_label.visible, "The local service warning shows its own code near Connect")
			tests.check(story.shell.home.connection_status.text == "Последний статус: Подключено" and story.shell.home.power.disabled, "A confirmed link failure retains the old VPN state rather than inventing a disconnect")
			await story.capture("resume-service-failed")
			story.view.synchronized = true
			story.view.sync_message = ""
			story.shell.present(story.view)
			await story.frames()
			tests.check(story.shell.home.hero_status.text == "Подключено" and not story.shell.notice_overlay.alert.visible and not story.shell.home.power.disabled, "A fresh confirmed snapshot clears the service warning and re-enables actions")
			await story.capture("resume-service-recovered")
		)

		await tests.it("retries a connection after reading its failure reason", func() -> void:
			await story.open()
			story.view.snapshot.state = Constants.ConnectionState.ERROR
			var guidance: String = "Проверьте интернет и адрес сервера в профиле. Затем попробуйте ещё раз."
			story.view.snapshot.last_error = VpnError.from_wire({"code": 501})
			story.shell.present(story.view)
			await story.frames()
			tests.check(story.shell.home.hero_status.text == "501_connection_timeout" and story.shell.home.power.text == "Подключить", "A connection timeout shows its number and name above Connect")
			tests.check(story.shell.notice_overlay.alert.message_label.text == guidance and not story.shell.notice_overlay.alert.code_label.visible, "The toast only shows what to check before retrying")
			tests.check(story.shell.home.connection_status.get_theme_color("font_color") == story.shell.home.get_theme_color("log_error", "App"), "The connection failure status is red")
			await story.until(func() -> bool:
				var toast: Rect2 = story.shell.notice_overlay.alert.get_global_rect()
				return story.fits(story.shell.notice_overlay.alert) and absf(toast.end.y - (story.shell.navigation_panel.global_position.y - 12.0)) <= 1.0,
				"The mobile error stays anchored above navigation")
			await story.capture("connection-error")
			var identifier: KitCopyLabel = story.shell.home.hero_status
			var message: KitCopyLabel = story.shell.notice_overlay.alert.message_label
			if DisplayServer.get_name() == "headless":
				# RichTextLabel samples the physical cursor during a drag on desktop.
				await story.select_text_prefix(identifier, "501")
				tests.check(identifier.get_selected_text() == "501", "Dragging over just the error number selects it")
				tests.check(identifier.is_menu_visible(), "Touch selection offers the context menu")
				await story.key(KEY_ESCAPE, identifier.get_menu())
				await story.select_text_prefix(message, "Проверьте")
				tests.check(message.get_selected_text() == "Проверьте", "Dragging over the first word selects only that word")
				await story.key(KEY_ESCAPE, message.get_menu())
			if DisplayServer.has_feature(DisplayServer.FEATURE_CLIPBOARD):
				var clipboard: String = DisplayServer.clipboard_get()
				await story.double_click(message.global_position + Vector2(20, 10))
				tests.check(message.get_selected_text() == "Проверьте", "Double-clicking selects the first word")
				await story.capture("connection-error-selection")
				await story.key(KEY_C, null, true)
				tests.check(DisplayServer.clipboard_get() == "Проверьте", "The copy shortcut copies selected text")
				await story.click(identifier)
				await story.key(KEY_A, null, true)
				await story.key(KEY_C, null, true)
				tests.check(DisplayServer.clipboard_get() == "501_connection_timeout", "Selecting the status copies the exact error identifier")
				DisplayServer.clipboard_set(clipboard)
			SD.set_language("en")
			await story.frames()
			tests.check(story.shell.notice_overlay.alert.message_label.text == "Check your internet connection and the server address in the profile. Then try again.", "English renders the same backend error using frontend guidance")
			tests.check(story.shell.home.hero_status.text == "501_connection_timeout", "Switching languages keeps the error number and name unchanged")
			await story.capture("connection-error-en")
			SD.set_language("ru")
			story.resize(Vector2i(320, 480))
			await story.frames()
			tests.check(story.fits(story.shell.notice_overlay.alert) and story.shell.notice_overlay.alert.get_global_rect().end.y < story.shell.navigation_panel.global_position.y, "The smallest phone keeps navigation accessible")
			tests.check(story.shell.home.power.get_global_rect().end.y <= story.shell.notice_overlay.alert.global_position.y, "The small phone keeps Connect above the error")
			await story.capture("connection-error-narrow")
			story.resize(Vector2i(1040, 700))
			await story.frames()
			await story.until(func() -> bool:
				var toast: Rect2 = story.shell.notice_overlay.alert.get_global_rect()
				var statistics: Rect2 = story.shell.home.statistics_bounds()
				return story.fits(story.shell.notice_overlay.alert) and absf(toast.get_center().x - statistics.get_center().x) <= 1.0 and absf(toast.end.y - (statistics.position.y - 12.0)) <= 1.0,
				"The error toast settles above desktop statistics")
			tests.check(story.shell.notice_overlay.alert.message_label.accessibility_name.begins_with("Ошибка:"), "The toast identifies the failure as an error")
			await story.capture("connection-error-desktop")
			await story.click(story.shell.notice_overlay.alert.dismiss)
			tests.check(not story.shell.notice_overlay.alert.visible and story.shell.home.hero_status.text == "501_connection_timeout", "Dismissing the toast leaves the error status near Connect")
			await story.click(story.shell.home.power)
			tests.check(story.connections == 1 and story.shell.home.connection_status.text == "501_connection_timeout", "Retry sends a request without claiming success or clearing the last confirmed failure")
		)

		await tests.it("pets the frog without connecting and requests connection by click or Enter without claiming success", func() -> void:
			await story.open()
			await story.click(story.shell.home.scope.mascot)
			tests.check(story.pets == 1 and story.connections == 0 and story.shell.home.connection_status.text == "Не подключено", "Petting gives feedback without starting VPN")
			await story.click(story.shell.home.power)
			tests.check(story.connections == 1 and story.shell.home.power.text == "Подключить" and story.shell.home.connection_status.text == "Не подключено", "A request is not a connected state")
			await story.key(KEY_ENTER)
			tests.check(story.connections == 2 and not story.shell.home.power.button_pressed, "Keyboard activation works without optimistically toggling VPN")
		)

		await tests.it("keeps the keyboard on mobile through blinks, coffee and connection failures", func() -> void:
			await story.open(Vector2i(390, 844))
			var mascot: FrogMascot = story.shell.home.scope.mascot
			story.view.snapshot.state = Constants.ConnectionState.CONNECTED
			story.shell.present(story.view)
			await story.until(func() -> bool: return mascot.monitor.is_visible_in_tree() and mascot.monitor.scale.x > 0.95, "The monitor appears on mobile")
			tests.check(mascot.keyboard.is_visible_in_tree(), "The mobile frog works at the keyboard")
			await story.capture("frog-mobile")
			var upper: ShaderMaterial = mascot.upper_lid.material as ShaderMaterial
			var lower: ShaderMaterial = mascot.lower_lid.material as ShaderMaterial
			await story.until(func() -> bool:
				var top: float = upper.get_shader_parameter(&"closure")
				var bottom: float = lower.get_shader_parameter(&"closure")
				return top > 0.0 and top < 1.0 and bottom > 0.0 and bottom < 1.0
			, "Both eyelids move towards each other before the blink", 2.5)
			var eyes_closed: Callable = func() -> bool: return _eyelids_at(mascot, 1.0)
			await story.until(eyes_closed, "The typing frog closes both eyes", 2.5)
			await get_tree().create_timer(0.25).timeout
			tests.check(eyes_closed.call(), "The blink holds long enough to see the closed eyes")
			tests.check(mascot.upper_lid.z_index > mascot.lower_lid.z_index and mascot.right_upper_lid.z_index > mascot.right_lower_lid.z_index, "The upper eyelids overlap the lower eyelids at full closure")
			tests.check(mascot.left_eye.is_visible_in_tree() and mascot.right_eye.is_visible_in_tree(), "Both pupils stay behind the moving lids during a blink")
			await story.capture("frog-blink")
			await story.until(func() -> bool: return _eyelids_at(mascot, 0.0), "Both eyes reopen while typing", 0.6)
			await story.click(mascot)
			await story.until(func() -> bool: return mascot.coffee.is_visible_in_tree() and mascot.coffee.modulate.a > 0.9, "The frog lifts a coffee at the keyboard")
			tests.check(mascot.monitor.visible and mascot.keyboard.visible, "The desk stays visible during the sip")
			await story.click(mascot)
			tests.check(story.pets == 1 and mascot.coffee.visible and not mascot.glasses.visible, "An extra tap cannot interrupt the sip")
			await story.until(func() -> bool: return not mascot.coffee.visible, "The frog puts down the mug")
			await story.until(func() -> bool: return mascot.player.current_animation == &"typing", "The coffee reaction ends after faster typing", 4.0)
			tests.check(not mascot.glasses.visible, "Taps during coffee are not queued")
			await story.click(mascot)
			await story.until(func() -> bool: return mascot.pill.is_visible_in_tree() and mascot.pill.modulate.a > 0.9, "The next tap lifts a red pill", 1.0)
			await story.click(mascot)
			tests.check(story.pets == 2 and mascot.pill.visible and not mascot.glasses.visible and mascot.keyboard.visible, "A second tap leaves the pill reaction uninterrupted at the desk")
			await story.until(func() -> bool: return mascot.glasses.is_visible_in_tree() and mascot.glasses.modulate.a > 0.9, "Dark glasses appear after the pill")
			await story.click(mascot)
			tests.check(story.pets == 2 and mascot.glasses.visible and not mascot.coffee.visible and story.connections == 0, "Repeated taps leave the glasses and VPN session alone")
			story.view.snapshot.state = Constants.ConnectionState.ERROR
			story.view.snapshot.last_error = VpnError.from_wire({"code": 502})
			story.shell.present(story.view)
			await story.until(func() -> bool: return mascot.monitor_glow.visible and mascot.keyboard.position.y > 795.0, "The angry frog hits the keyboard under the red monitor glow")
			tests.check(not mascot.glasses.visible, "The error interrupts the glasses reaction")
			tests.check(mascot.monitor_fault.is_visible_in_tree(), "The monitor sparks from the first impact")
			await story.capture("frog-mobile-error")
			story.view.snapshot.state = Constants.ConnectionState.DISCONNECTED
			story.view.snapshot.last_error = null
			story.shell.present(story.view)
			await story.frames()
			tests.check(not mascot.monitor.visible and not mascot.keyboard.visible and _eyelids_at(mascot, 1.0), "Disconnecting hides the desk and closes the eyes")
			tests.check(not mascot.monitor_glow.visible and not mascot.mood_effects.visible and mascot.sleep_sign.is_visible_in_tree(), "Sleep clears the error glow and shouts and restores the sleep bubble")
			tests.check(not mascot.monitor_fault.visible, "Disconnecting clears the monitor fault")
		)

		await tests.it("wakes with both eyes open, waves, follows the pointer and goes back to sleep", func() -> void:
			await story.open(Vector2i(1040, 700))
			var mascot: FrogMascot = story.shell.home.scope.mascot
			var bottom: Vector2 = mascot.body.get_rect().end
			var resting_corner: Vector2 = mascot.body.to_global(bottom)
			tests.check(mascot.thought.is_visible_in_tree() and mascot.sleep_sign.is_visible_in_tree() and not mascot.idea.visible, "The sleeping frog dreams of ZZZ")
			tests.check(_eyelids_at(mascot, 1.0), "Both eyes close during sleep")
			await story.frames()
			var height: float = mascot.body.global_scale.y
			await story.until(func() -> bool: return mascot.body.global_scale.y > height * 1.04, "The sleeping frog takes a deep breath", 2.0)
			tests.check(mascot.body.to_global(bottom).distance_to(resting_corner) < 1.0, "The frog stays seated during the inhale")
			await story.until(func() -> bool: return mascot.body.global_scale.y <= height * 1.005, "The sleeping frog slowly exhales", 2.6)
			await story.capture("frog-sleep-animation")
			var paw_y: float = mascot.right_paw.global_position.y
			await story.click(mascot)
			await story.until(func() -> bool: return _eyelids_at(mascot, 0.0), "Petting opens both eyes", 0.5)
			var left_x: float = mascot.left_eye.global_position.x
			var right_x: float = mascot.right_eye.global_position.x
			story.move_pointer(mascot.get_global_rect().end)
			await story.until(func() -> bool: return mascot.right_paw.global_position.y < paw_y - 40.0, "The frog raises a paw to wave", 1.2)
			tests.check(mascot.body.to_global(bottom).distance_to(resting_corner) < 1.0, "Waving keeps the frog seated")
			tests.check(_eyelids_at(mascot, 0.0) and is_equal_approx(mascot.left_eye.global_position.x, left_x) and is_equal_approx(mascot.right_eye.global_position.x, right_x), "The frog looks straight ahead while waving")
			await story.capture("frog-wave")
			await story.click(mascot)
			tests.check(story.pets == 1 and mascot.right_paw.global_position.y < paw_y - 40.0, "Another click cannot restart the wave")
			story.move_pointer(mascot.get_global_rect().end)
			await story.until(func() -> bool: return mascot.left_eye.global_position.x > left_x + 2.0 and mascot.right_eye.global_position.x > right_x + 2.0, "Both eyes follow the cursor after the wave", 2.5)
			tests.check(is_equal_approx(mascot.right_paw.global_position.y, paw_y), "The paw rests while both eyes track the cursor")
			story.move_pointer(mascot.get_global_rect().position)
			await story.until(func() -> bool: return mascot.left_eye.global_position.x < left_x - 2.0 and mascot.right_eye.global_position.x < right_x - 2.0, "Both eyes follow a change in direction", 0.7)
			tests.check(not mascot.thought.visible and not mascot.sleep_sign.visible and story.connections == 0 and story.shell.home.connection_status.text == "Не подключено", "Petting stops the Z symbols and wakes the frog without connecting")
			await story.until(func() -> bool: return mascot.sleep_sign.is_visible_in_tree() and _eyelids_at(mascot, 1.0), "Both eyes close and the sleep bubble returns", 2.7)
		)

		await tests.it("animates work and grumbling without confusing requests with confirmed states", func() -> void:
			await story.open(Vector2i(1040, 700))
			var mascot: FrogMascot = story.shell.home.scope.mascot
			var bottom: Vector2 = mascot.body.get_rect().end
			var resting_corner: Vector2 = mascot.body.to_global(bottom)
			await story.click(mascot)
			story.view.snapshot.state = Constants.ConnectionState.CONNECTING
			story.shell.present(story.view)
			await story.frames()
			tests.check(not mascot.mood_effects.visible and mascot.body.to_global(bottom).distance_to(resting_corner) < 1.0, "The thinking frog stays seated without error symbols")
			tests.check(mascot.idea.is_visible_in_tree() and not mascot.sleep_sign.visible and not mascot.monitor.visible and not mascot.keyboard.visible, "The frog thinks while connecting")
			await story.until(func() -> bool: return mascot.idea.text == "..." and mascot.idea.visible_characters == 3, "Three dots fill the thought bubble", 1.5)
			await story.until(func() -> bool: return mascot.idea.visible_characters == 0, "The dots clear before repeating", 0.7)
			story.view.snapshot.state = Constants.ConnectionState.CONNECTED
			story.shell.present(story.view)
			await story.frames()
			tests.check(not mascot.mood_effects.visible and _eyelids_at(mascot, 0.0), "A confirmed connection uses separately layered open eyes without sleep or error symbols")
			tests.check(mascot.monitor.visible and mascot.keyboard.visible and not mascot.thought.visible, "The connected desktop frog works at a keyboard and monitor")
			tests.check(mascot.body.to_global(bottom).distance_to(resting_corner) < 1.0, "Typing keeps the frog rooted in place")
			var typing_gaze: Vector2 = mascot.right_eye.global_position
			story.move_pointer(mascot.get_global_rect().position)
			await story.frames()
			await story.capture("frog-chill-animation")
			await story.click(mascot)
			await story.until(func() -> bool: return mascot.coffee.is_visible_in_tree() and mascot.coffee.position.y < 700.0, "The frog brings coffee to its mouth")
			tests.check(mascot.body.to_global(bottom).distance_to(resting_corner) < 1.0, "Lifting the mug keeps the frog seated")
			tests.check(mascot.sparks.modulate.a == 0.0, "The keyboard does not spark during the sip")
			tests.check(mascot.left_fire.modulate.a == 0.0 and mascot.right_fire.modulate.a == 0.0, "The eyes stay unlit during the sip")
			await story.until(func() -> bool: return not mascot.coffee.visible and mascot.keyboard.visible, "The frog returns to typing after coffee")
			await story.until(func() -> bool: return mascot.sparks.modulate.a > 0.9 and mascot.left_eye.scale.x < 0.8 and mascot.right_eye.scale.x < 0.8, "Sparks and small pupils show the speed boost", 0.5)
			tests.check(mascot.left_fire.modulate.a > 0.9 and mascot.right_fire.modulate.a > 0.9, "Both eyes burn during fast typing")
			await story.capture("frog-coffee-boost")
			await story.click(mascot)
			tests.check(not mascot.glasses.visible, "Clicking during faster typing does not interrupt the boost")
			await story.until(func() -> bool: return mascot.player.current_animation == &"typing", "The complete coffee clip returns to normal typing", 4.0)
			tests.check(mascot.sparks.modulate.a == 0.0 and mascot.left_eye.scale == Vector2.ONE and mascot.right_eye.scale == Vector2.ONE, "The boost leaves no sparks or pupil changes behind")
			tests.check(mascot.left_fire.modulate.a == 0.0 and mascot.right_fire.modulate.a == 0.0, "Normal typing clears both flames")
			await story.click(mascot)
			var pill: Sprite2D = mascot.pill
			await story.until(func() -> bool: return pill.is_visible_in_tree() and pill.scale.x > 0.95, "The frog shows a red pill before the rain", 1.0)
			tests.check(not mascot.glasses.visible and mascot.body.to_global(bottom).distance_to(resting_corner) < 1.0, "The frog stays seated as the frog lifts the pill without glasses")
			await story.capture("frog-pill")
			await story.until(func() -> bool: return pill.visible and pill.position.x > 480.0 and pill.scale.x < 0.8, "The red pill goes into the mouth", 1.5)
			await story.until(func() -> bool: return not pill.visible, "The frog swallows the pill", 0.6)
			tests.check(not mascot.glasses.visible and mascot.monitor.visible, "The pill disappears before the glasses come down")
			await story.until(func() -> bool: return mascot.glasses.is_visible_in_tree() and mascot.glasses.modulate.a > 0.95, "The frog puts on glasses at the keyboard")
			await story.until(func() -> bool:
				var left: Vector2 = mascot.glasses.to_local(mascot.left_eye.global_position)
				var right: Vector2 = mascot.glasses.to_local(mascot.right_eye.global_position)
				return left.distance_to(Vector2(-131, 0)) < 5.0 and right.distance_to(Vector2(131, 0)) < 5.0
			, "Both pupils settle behind the centres of the lenses", 0.6)
			await story.capture("frog-rain")
			await story.until(func() -> bool: return not mascot.glasses.visible, "The glasses come off after the green rain")
			await story.click(mascot)
			var sign: Sprite2D = mascot.placard
			var holding_sign: Callable = func() -> bool:
				var palm: Vector2 = Vector2(0, 46)
				var upper: Vector2 = sign.to_local(mascot.left_paw.to_global(palm))
				var lower: Vector2 = sign.to_local(mascot.right_paw.to_global(palm))
				return absf(upper.x) < 10.0 and absf(lower.x) < 10.0 and lower.y - upper.y > 80.0
			await story.until(func() -> bool: return sign.is_visible_in_tree() and sign.scale.y > 0.98 and sign.rotation < -0.17, "After the rain the frog raises a protest sign", 1.2)
			tests.check(holding_sign.call(), "Both paws grip the same stick, one above the other")
			var lower_palm: Vector2 = mascot.right_paw.to_global(Vector2(0, 46))
			var face_center: float = (mascot.left_eye.global_position.x + mascot.right_eye.global_position.x) / 2.0
			var eye_spacing: float = mascot.right_eye.global_position.x - mascot.left_eye.global_position.x
			tests.check(absf(lower_palm.x - face_center) < eye_spacing * 0.2, "The lower paw anchors the pole in front of the face")
			var board: Vector2 = Vector2(0, -445)
			var start_x: float = sign.to_global(board).x
			await story.capture("frog-protest")
			await story.click(mascot)
			tests.check(story.pets == 4 and sign.visible and mascot.monitor.visible and mascot.keyboard.visible, "Another click leaves the protest and desk in place")
			await story.until(func() -> bool: return sign.rotation > 0.17, "The frog waves the sign to the other side", 1.4)
			tests.check(holding_sign.call(), "Neither paw slips off as the sign tilts")
			var travel: float = sign.to_global(board).x - start_x
			tests.check(travel > eye_spacing * 0.5 and travel < eye_spacing, "The sign sways within a narrow arc")
			tests.check(mascot.right_paw.to_global(Vector2(0, 46)).distance_to(lower_palm) < eye_spacing * 0.1, "The lower paw stays near the center")
			tests.check(mascot.body.to_global(bottom).distance_to(resting_corner) < 1.0, "Waving the sign keeps the frog seated")
			await story.until(func() -> bool: return not sign.visible, "The frog puts the sign away", 4.0)
			var paw_y: float = mascot.right_paw.global_position.y
			await story.until(func() -> bool: return absf(mascot.right_paw.global_position.y - paw_y) > 1.0, "Typing resumes after the protest", 0.6)
			var whisker_rest: Vector2 = mascot.whiskers.position
			var whisker_width: float = mascot.whiskers.global_transform.x.length()
			await story.click(mascot)
			await story.until(func() -> bool: return mascot.whiskers.global_position.x > face_center + eye_spacing * 0.45, "The moustache first flies right", 1.5)
			await story.until(func() -> bool: return mascot.whiskers.global_position.y < mascot.left_eye.global_position.y - eye_spacing * 0.5, "The moustache flies above the eyes", 1.8)
			await story.click(mascot)
			tests.check(story.pets == 5 and not mascot.coffee.visible, "A second click cannot interrupt the flying moustache")
			await story.until(func() -> bool: return mascot.whiskers.global_position.x < face_center - eye_spacing * 0.4, "The moustache sweeps left before the catch", 1.5)
			tests.check(absf(mascot.whiskers.global_transform.x.length() / whisker_width - 1.0) < 0.01, "The moustache stays full size in flight")
			await story.until(func() -> bool:
				var palm: Vector2 = mascot.left_paw.to_global(Vector2(0, 46))
				var head_top: float = mascot.body.to_global(mascot.body.get_rect().position).y
				return absf(palm.x - face_center) < eye_spacing * 0.2 and palm.y < head_top and palm.distance_to(mascot.whiskers.global_position) < eye_spacing * 0.1
			, "The left paw catches the moustache directly above the head", 2.4)
			tests.check(absf(mascot.whiskers.global_transform.y.length() / whisker_width - 1.0) < 0.01, "Crouching does not squash the moustache")
			await story.until(func() -> bool: return mascot.whiskers.position.is_equal_approx(whisker_rest) and _eyelids_at(mascot, 1.0), "The frog presses the moustache back onto its face", 1.0)
			await story.until(func() -> bool: return mascot.player.current_animation == &"typing", "Typing resumes after the catch", 1.7)
			await story.click(mascot)
			tests.check(mascot.coffee.visible, "The next click starts a new coffee reaction")
			await story.until(func() -> bool: return mascot.coffee.modulate.a > 0.9, "The mug is visible before a connection failure", 1.0)
			story.view.snapshot.state = Constants.ConnectionState.ERROR
			story.view.snapshot.last_error = VpnError.from_wire({"code": 502})
			story.shell.present(story.view)
			await story.frames()
			tests.check(mascot.mood_effects.is_visible_in_tree() and story.shell.home.hero_status.text == "502_connection", "Only a confirmed failure enables the anger animation alongside the actual error")
			tests.check(not mascot.coffee.visible and not sign.visible, "A connection failure clears the interrupted gesture's props")
			await story.until(func() -> bool: return mascot.first_shout.visible and mascot.first_shout.modulate.a > 0.1, "The frog starts shouting", 5.0)
			tests.check(mascot.body.to_global(bottom).distance_to(resting_corner) < 1.0, "The angry frog stays seated")
			tests.check(mascot.monitor_glow.is_visible_in_tree(), "The monitor casts a red glow during a failure")
			tests.check(mascot.right_eye.global_position.y > typing_gaze.y and mascot.right_eye.global_position.x >= typing_gaze.x - 1.0, "The angry frog looks down and right towards the monitor")
			await story.until(func() -> bool: return mascot.keyboard.position.y > 795.0, "The keyboard bounces under the frog's paws", 0.65)
			await story.until(func() -> bool: return mascot.first_shout.modulate.a > 0.95 and mascot.second_shout.visible, "The frog shouts successive bursts of symbols")
			var symbols: RegEx = RegEx.create_from_string("^[#@!%&?']+$")
			tests.check(symbols.search(mascot.first_shout.text) != null and mascot.first_shout.modulate.r > mascot.first_shout.modulate.g, "The red shout contains only punctuation")
			await story.capture("frog-grumble-animation")
			var first_shout: String = mascot.first_shout.text
			await story.until(func() -> bool: return mascot.first_shout.visible and mascot.first_shout.text != first_shout, "The frog keeps shouting while the error persists")
			await story.until(func() -> bool: return mascot.first_shout.scale.x > 0.81 and mascot.first_shout.modulate.a > 0.6, "The new shout expands as it rises", 0.4)
			await story.until(func() -> bool: return mascot.first_shout.scale.x < 0.7 and mascot.first_shout.modulate.a > 0.9, "The shout contracts before fading", 0.4)
			await story.frames(2)
			await get_tree().create_timer(mascot.player.current_animation_length).timeout
			tests.check(mascot.body.to_global(bottom).distance_to(resting_corner) < 1.0 and mascot.monitor_glow.visible, "The frog stays seated across the anger loop boundary")
			await story.until(func() -> bool: return mascot.keyboard.position.y > 795.0, "The frog keeps hitting the keyboard in the next cycle", 0.7)
			tests.check(mascot.monitor_fault.is_visible_in_tree(), "Smoke and sparks continue into the next cycle")
			await story.until(func() -> bool: return mascot.keyboard.position.y < 792.0, "The keyboard rebounds after the hit", 0.3)
			tests.check(mascot.monitor_fault.is_visible_in_tree(), "The monitor keeps sparking between impacts")
			await story.click(story.shell.nav_settings)
			var hidden_pose: Transform2D = mascot.keyboard.transform
			await get_tree().create_timer(0.1).timeout
			tests.check(not mascot.is_visible_in_tree() and mascot.keyboard.transform.is_equal_approx(hidden_pose), "The hidden keyboard stops bouncing behind another page")
		)
	)
	await tests.finish()
