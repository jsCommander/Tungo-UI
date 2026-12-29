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
	await tests.describe("Home", func() -> void:
		await tests.it("explains interruptions on hold without blocking the phone", func() -> void:
			await story.open(Vector2i(320, 480))
			story.view.snapshot.state = Constants.ConnectionState.CONNECTED
			story.view.snapshot.active_profile_id = story.view.profiles[0].id
			story.view.snapshot.stats.interruptions = 1
			story.shell.present(story.view)
			await story.frames()
			story.touch_mode()
			var home: HomePage = story.shell.home
			await story.tap(home.session_interruptions)
			tests.check(not home.touch_hint.visible and not story.shell.dialog_manager.is_open, "A tap leaves the screen clear")
			await story.swipe(home.session_interruptions.get_global_rect().get_center(), -34.0)
			await story.hold(home.session_interruptions, 0.65)
			tests.check(home.touch_hint.is_visible_in_tree() and not story.shell.dialog_manager.is_open, "Holding shows help without a dialog")
			await story.capture("interruptions-touch")
			await story.until(func() -> bool: return not home.touch_hint.visible, "Help disappears automatically")
			await story.hold(home.rx, 0.65)
			await story.tap(story.shell.nav_settings)
			tests.check(story.shell.settings_page.is_visible_in_tree() and story.disconnections == 0, "The next tap navigates immediately")
		)

		await tests.it("keeps connection controls reachable when the window grows and shrinks", func() -> void:
			SD.set_theme_mode(Constants.ThemeMode.LIGHT)
			await story.open()
			tests.check(story.shell.nav_home.button_pressed, "Home starts active")
			tests.check(story.shell.home.check_connection.disabled, "Diagnostics are unavailable before VPN connects")
			for size: Vector2i in [Vector2i(1280, 800), Vector2i(320, 480)]:
				story.resize(size)
				await story.frames()
				await story.click(story.shell.nav_settings)
				await story.click(story.shell.nav_home)
				var diagnostics: Button = story.shell.home.check_connection
				var expected_label: String = "" if size.x == 320 else "Диагностика"
				tests.check(diagnostics.is_visible_in_tree() and diagnostics.icon != null and diagnostics.text == expected_label, "Diagnostics uses just the icon on mobile and shows its label on desktop")
				tests.check(story.shell.home.power.text == "Подключить" and story.connections == 0, "Switching layouts preserves the idle connection")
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
			tests.check(home.power.text == "Отключить" and not home.power.disabled, "A pending connection can be cancelled")
			tests.check(home.hero_status.text == "Подключение", "Home reports the pending connection")
			await story.capture("connecting")
			await story.click(home.power)
			tests.check(story.disconnections == 1 and home.connection_status.text == "Подключение…", "Disconnect requests a stop but does not claim that cleanup has finished")
		)

		await tests.it("reads session traffic and disconnects without hiding a still-active connection", func() -> void:
			SD.set_theme_mode(Constants.ThemeMode.LIGHT)
			await story.open()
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
			tests.check(story.shell.home.rx.text == "4.0 КиБ/с" and story.shell.home.tx.text == "2.0 КиБ/с", "Home shows both traffic rates")
			tests.check(story.shell.home.hero_status.text == "Подключено", "Home reports the confirmed connection")
			tests.check(story.shell.home.session_rx.is_visible_in_tree() and story.shell.home.session_tx.is_visible_in_tree() and story.shell.home.session_rx.text == "1.0 МиБ" and story.shell.home.session_tx.text == "1.0 КиБ", "The traffic readout shows received and sent totals from the VPN session")
			var interruptions: Label = story.shell.home.session_interruptions
			tests.check(interruptions.text == "0", "A new session reports no interruptions")
			story.view.snapshot.stats.interruptions = 2
			story.shell.present(story.view)
			await story.frames()
			tests.check(interruptions.text == "2", "The interruption count follows the session")
			await story.capture("connected")
			story.resize(Vector2i(320, 480))
			await story.frames()
			tests.check(story.shell.home.session_time.text == "00:00:42" and interruptions.text == "2", "Changing the window preserves elapsed time and interruptions")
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
			tests.check(check_requests.is_empty(), "Opening diagnostics does not start a check")
			tests.check(check.text == "Запустить тесты" and youtube.result.text == "Не проверено" and lists.result.text == "Не проверено", "Opening diagnostics hides the previous report")
			tests.check(external.is_visible_in_tree() and external.url == "https://cheburcheck.ru/check?target=example.invalid", "Cheburcheck opens the active profile host without its port")
			await story.capture("connection-check-empty-phone")
			await story.click(check)
			for listener: Dictionary in availability_listeners:
				SB.availability_check_requested.connect(listener["callable"], listener["flags"])
			tests.check(check_requests.size() == 1, "Pressing Start tests starts diagnostics")
			SB.vpn_state_changed.emit(story.view)
			tests.check(discord.spinner.is_visible_in_tree(), "A report from a different request does not end the check")
			download_report["request_id"] = check_requests.front() if not check_requests.is_empty() else ""
			story.view.snapshot.availability = VpnAvailability.from_wire(download_report)
			SB.vpn_state_changed.emit(story.view)
			await story.frames()
			tests.check(discord.result.text.replace("\u00a0", " ") == "Обрыв · 16 / 64 КиБ" and youtube.result.text.replace("\u00a0", " ") == "Загружено 64 / 64 КиБ", "The verdict and bytes appear together after the check")
			tests.check(lists.result.text == "В списках не найден", "The completed check reports the blocklist result")
			await story.capture("connection-check-phone")
			story.resize(Vector2i(1040, 700))
			await story.frames()
			await story.capture("connection-check-desktop")
			await story.key(KEY_ESCAPE)
			tests.check(not story.shell.dialog_manager.is_open, "Escape closes the connection check")
			story.move_pointer(Vector2.ZERO)
			await story.frames()
			await story.capture("diagnostics-focused")
			await story.key(KEY_ENTER)
			if not tests.check(story.shell.dialog_manager.is_open, "Enter reopens diagnostics from the restored button focus"):
				return
			dialog = story.shell.dialog_manager.current_dialog
			youtube = dialog.get_node("%YouTube") as CheckValue
			SB.vpn_state_changed.emit(story.view)
			tests.check(youtube.result.text == "Не проверено", "Reopening diagnostics starts empty even when the backend still reports the previous result")
			await story.capture("connection-check-empty-desktop")
			await story.key(KEY_ESCAPE)
			await story.frames()
			var home: KitHome = story.shell.home
			await story.capture("connected-desktop")
			story.view.snapshot.state = Constants.ConnectionState.RECONNECTING
			story.view.snapshot.stats.interruptions = 3
			story.shell.present(story.view)
			await story.frames()
			tests.check(home.session_interruptions.text == "3" and home.session_rx.text == "1.0 МиБ" and home.rx.text == "—", "The counters remain readable without live rates while VPN reconnects")
			tests.check(home.hero_status.text == "Восстанавливаем связь…" and home.status_spinner.is_visible_in_tree() and home.power.text == "Отключить", "Recovery shows animated progress and offers Disconnect")
			await story.capture("reconnecting")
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
			await story.click(story.shell.home.power)
			tests.check(story.disconnections == 1 and story.shell.home.connection_status.text == "Отключение…", "Repeated activation cannot interrupt ongoing cleanup")
		)

		await tests.it("shows a tunnel restart with progress and lets the user stop it", func() -> void:
			await story.open(Vector2i(320, 480))
			story.view.snapshot = ConnectionSnapshot.from_wire({
				"state": "restarting", "active_profile_id": story.view.profiles[0].id,
				"session_id": "replacement", "tunnel_addresses": [], "last_error": null,
				"stats": {
					"rx_bytes": 0, "tx_bytes": 0, "rx_bytes_per_second": 0, "tx_bytes_per_second": 0, "elapsed_seconds": 0.0,
				},
			})
			story.shell.present(story.view)
			await story.frames()
			var home: HomePage = story.shell.home
			tests.check(home.hero_status.text == "Перезапускаем туннель…" and home.status_spinner.is_visible_in_tree(), "Reopening Home during a tunnel restart names the operation and shows progress")
			tests.check(home.power.text == "Отключить" and home.profile.disabled and home.check_connection.disabled, "A tunnel restart offers cancellation and blocks actions that require a ready tunnel")
			await story.capture("restarting-small-phone")
			await story.click(home.power)
			tests.check(story.disconnections == 1 and story.connections == 0, "Disconnect cancels the restart without requesting a new tunnel")
		)

		await tests.it("shows why VPN is waiting and lets the user disconnect", func() -> void:
			await story.open(Vector2i(320, 480))
			var home: HomePage = story.shell.home
			var captions: Dictionary[String, String] = {
				"waiting_for_device_wake_up": "Ожидание пробуждения",
				"waiting_for_network": "Ожидание сети",
			}
			for state: String in captions:
				story.view.snapshot = ConnectionSnapshot.from_wire({
					"state": state, "active_profile_id": story.view.profiles[0].id,
					"session_id": "waiting", "tunnel_addresses": [], "last_error": null,
					"stats": {
						"rx_bytes": 1048576, "tx_bytes": 0, "rx_bytes_per_second": 0, "tx_bytes_per_second": 0,
						"elapsed_seconds": 30.0, "interruptions": 1,
					},
				})
				story.shell.present(story.view)
				await story.frames()
				tests.check(home.hero_status.text == captions[state] and not home.status_spinner.is_visible_in_tree(), "Show the reason for waiting without connection progress")
				tests.check(home.power.text == "Отключить" and not home.power.disabled and home.profile.disabled and home.check_connection.disabled, "Only Disconnect is available during the wait")
				tests.check(home.session_rx.text == "1.0 МиБ" and home.rx.text == "—", "Keep session totals without live rates")
				await story.capture(state)
			await story.click(home.power)
			tests.check(story.disconnections == 1 and story.connections == 0, "Disconnect cancels network waiting")
		)

		await tests.it("returns to an existing session without discarding it when the service link is being restored", func() -> void:
			await story.open()
			story.view.snapshot.state = Constants.ConnectionState.CONNECTED
			story.view.snapshot.stats.elapsed_seconds = 42.0
			story.view.snapshot.stats.rx_bytes = 1048576
			story.view.snapshot.stats.rx_bytes_per_second = 4096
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
			var home: HomePage = story.shell.home
			tests.check(home.hero_status.text == "Проверяем статус VPN…" and home.status_spinner.is_visible_in_tree() and not story.shell.notice_overlay.alert.visible, "Returning shows an animated check without a premature warning")
			tests.check(home.status_cell.modulate.a > 0.0 and home.session_time.text == "00:00:42" and home.session_rx.text == "1.0 МиБ" and home.rx.text == "—", "The last session totals stay visible while the live speed is unconfirmed")
			tests.check(home.profile.get_item_text(0) == "Тестовый профиль 1", "Returning preserves the known profile")
			await story.capture("checking-status")
			story.resize(Vector2i(320, 480))
			await story.frames()
			await story.capture("checking-status-small-phone")
			await story.click(story.shell.home.power)
			tests.check(story.connections == 0 and story.disconnections == 0, "While checking the service, returning to the app cannot start or stop VPN")
			story.view.synchronized = true
			story.shell.present(story.view)
			await story.frames()
			tests.check(home.hero_status.text == "Подключено" and not home.status_spinner.is_visible_in_tree() and home.rx.text == "4.0 КиБ/с", "The service confirms the retained session and restores the live rate without reconnecting")
			await story.click(story.shell.home.power)
			tests.check(story.disconnections == 1, "Once the link returns, the existing session can be stopped normally")
			await story.capture("resumed-existing-session")
		)

		await tests.it("shows startup progress without an unconfirmed connection action", func() -> void:
			await story.open(Vector2i(390, 844), 0, true)
			var home: KitHome = story.shell.home
			tests.check(home.hero_status.text == "Инициализация…" and not story.shell.notice_overlay.alert.visible, "Home reports initialization without an error")
			tests.check(not home.power.is_visible_in_tree() and home.profile.disabled, "Startup hides the action until the service reports its state")
			await story.click(home.scope.mascot)
			tests.check(story.pets == 0 and story.connections == 0, "Initialization ignores mascot input")
			await story.capture("waiting-for-service")
			var confirmed: VpnView = VpnView.new()
			confirmed.received = true
			confirmed.synchronized = true
			VpnControl.set_fixture_view(confirmed)
			await story.frames()
			tests.check(home.power.is_visible_in_tree() and home.power.text == "Добавить профиль" and not home.power.disabled, "An empty store offers profile import")
			tests.check(not home.status_spinner.is_visible_in_tree(), "The startup spinner disappears after the first response")
		)

		await tests.it("shows Disconnect directly when the VPN is already active at startup", func() -> void:
			await story.open(Vector2i(1280, 800), 0, true)
			var home: KitHome = story.shell.home
			tests.check(not home.power.is_visible_in_tree(), "No action is offered before the first snapshot")
			var confirmed: VpnView = VpnView.new()
			confirmed.received = true
			confirmed.synchronized = true
			confirmed.snapshot.state = Constants.ConnectionState.CONNECTED
			VpnControl.set_fixture_view(confirmed)
			await story.frames()
			tests.check(home.power.text == "Отключить" and not home.power.disabled, "An existing session immediately offers Disconnect")
			await story.click(home.power)
			tests.check(story.disconnections == 1 and story.connections == 0, "Disconnect stops the existing session without starting another")
		)

		await tests.it("warns about the service only after a failed state check and clears the warning on recovery", func() -> void:
			await story.open()
			story.view.snapshot.state = Constants.ConnectionState.CONNECTED
			story.view.synchronized = false
			story.view.sync_message = ""
			story.shell.present(story.view)
			await story.frames()
			tests.check(story.shell.home.hero_status.text == "Проверяем статус VPN…" and not story.shell.notice_overlay.alert.visible, "An in-progress backend check appears without an alert")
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
			await story.capture("connection-error-narrow")
			tests.check(story.shell.notice_overlay.alert.message_label.accessibility_name.begins_with("Ошибка:"), "The toast identifies the failure as an error")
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

		await tests.it("ignores repeated taps during a frog reaction without disturbing the active VPN", func() -> void:
			await story.open()
			story.view.snapshot.state = Constants.ConnectionState.CONNECTED
			story.shell.present(story.view)
			await story.frames()
			await story.click(story.shell.home.scope.mascot)
			await story.click(story.shell.home.scope.mascot)
			tests.check(story.pets == 1, "Repeated taps start only one reaction")
			tests.check(story.connections == 0 and story.disconnections == 0 and story.shell.home.connection_status.text == "Подключено", "Petting preserves the active session")
			await story.click(story.shell.home.power)
			tests.check(story.disconnections == 1, "Disconnect works during the reaction")
		)
	)
	await tests.finish()
