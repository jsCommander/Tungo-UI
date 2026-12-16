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
		await tests.it("keeps connection controls reachable when the window grows and shrinks", func() -> void:
			await story.open()
			tests.check(story.shell.nav_home.button_pressed, "Home starts active")
			tests.check(story.shell.home.scope.mascot.get_tooltip().is_empty() and story.shell.home.power.get_tooltip().is_empty() and story.shell.home.hero_status.get_tooltip().is_empty(), "Hovering over the frog, the labeled button or the normal status does not show redundant text")
			for size: Vector2i in [Vector2i(320, 480), Vector2i(390, 844), Vector2i(768, 1024), Vector2i(1280, 800), Vector2i(320, 480)]:
				story.resize(size)
				await story.frames()
				var shell: AppView = story.shell
				tests.check(story.fits(shell.home.power) and story.fits(shell.home.scope.mascot) and story.fits(shell.home.profile), "The frog, profile picker and Connect fit at %s" % size)
				tests.check(story.fits(shell.nav_home), "Home navigation remains reachable after resizing")
				if shell.navigation.vertical == false:
					tests.check(shell.page_scroll.get_global_rect().end.y <= shell.navigation.get_global_rect().position.y and story.fits(shell.navigation), "The pinned tabs never cover the scrolling area or scroll offscreen")
				await story.capture("home-%d" % size.x)
			await story.click(story.shell.home.power)
			tests.check(story.connections == 1, "Connect still works after a grow-shrink round trip")
		)

		await tests.it("cancels a pending connection without claiming cleanup has finished", func() -> void:
			await story.open()
			# Prepare a pending backend state; this case proves cancellation input,
			# not a real VPN connection or its successful completion.
			story.view.snapshot.state = Constants.ConnectionState.CONNECTING
			story.shell.present(story.view)
			await story.frames()
			tests.check(story.shell.home.power.text == "Подключение…" and story.shell.home.connection_spinner.is_visible_in_tree() and story.shell.home.power.tooltip_text == "Отменить подключение", "Connecting shows progress and still offers cancellation")
			await story.click(story.shell.home.power)
			tests.check(story.disconnections == 1 and story.shell.home.connection_status.text == "Подключение…", "Cancel requests a stop but does not claim that cleanup has finished")
		)

		await tests.it("reads session traffic and disconnects without hiding a still-active connection", func() -> void:
			await story.open()
			story.view.snapshot.state = Constants.ConnectionState.CONNECTED
			story.view.snapshot.active_profile_id = story.view.profiles[0].id
			story.view.snapshot.stats.elapsed_seconds = 42.0
			story.view.snapshot.stats.rx_bytes = 1048576
			story.view.snapshot.stats.tx_bytes = 1024
			story.view.snapshot.availability = VpnAvailability.from_wire({
				"youtube": {"state": "ok", "latency_ms": 124},
				"discord": {"state": "timeout", "latency_ms": 0},
				"endpoint_attempts": 2,
				"endpoint_timeouts": 1,
			})
			story.shell.present(story.view)
			await story.frames()
			tests.check(story.shell.home.power.text == "Отключить" and story.shell.home.connection_status.text == "Подключено", "A confirmed session offers Disconnect")
			tests.check(not story.shell.home.connection_spinner.is_visible_in_tree() and story.shell.home.power.theme_type_variation == &"KitHeroDisconnect", "The spinner stops and the button turns red after confirmation")
			tests.check(story.shell.home.session_rx.text == "1.0 МиБ" and story.shell.home.session_time.text == "00:00:42", "The user can read supplied traffic and duration")
			tests.check(story.fits(story.shell.home.status_block) and story.shell.home.youtube_result.text == "124 мс" and story.shell.home.discord_result.text == "Нет ответа", "Home displays measured latency and endpoint failure independently")
			var error_color: Color = story.shell.home.get_theme_color("log_error", "AppDarkJournal")
			tests.check(story.shell.home.discord_result.get_theme_color("font_color") == error_color and story.shell.home.youtube_result.get_theme_color("font_color") != error_color, "The failed check is red and the successful check keeps the normal color")
			tests.check(story.shell.home.hero_status.text == "Подключено" and story.shell.home.hero_status.get_global_rect().end.y <= story.shell.home.power.get_global_rect().position.y, "The confirmed connection status is prominent above the action")
			tests.check(story.fits(story.shell.home.rx) and story.fits(story.shell.home.tx) and not story.shell.home.session_time.is_visible_in_tree(), "Mobile statistics show only the essential column")
			tests.check(story.fits(story.shell.home.youtube_result) and story.fits(story.shell.home.discord_result), "Mobile statistics include the YouTube and Discord pings")
			await story.capture("connected")
			story.resize(Vector2i(320, 480))
			await story.frames()
			tests.check(story.fits(story.shell.home.rx) and story.fits(story.shell.home.tx) and story.fits(story.shell.home.youtube_result) and story.fits(story.shell.home.discord_result), "All four readings fit on a short phone without scrolling")
			story.resize(Vector2i(1040, 700))
			await story.frames()
			var home: KitHome = story.shell.home
			var profile_edges: Rect2 = home.profile_row.get_global_rect()
			var workspace: Rect2 = story.shell.page_scroll.get_global_rect()
			tests.check(is_equal_approx(profile_edges.position.x, workspace.position.x + 16.0) and is_equal_approx(profile_edges.end.x, workspace.end.x - 16.0), "Desktop Home keeps 16-pixel insets on both sides")
			var frog_area: Rect2 = home.scope.get_global_rect()
			var status_area: Rect2 = home.status_block.get_global_rect()
			tests.check(is_equal_approx(home.power.size.x, 200.0) and absf(home.power.get_global_rect().get_center().x - frog_area.get_center().x) <= 1.0, "The compact button is centered under the frog")
			tests.check(status_area.position.x >= workspace.position.x and status_area.position.y >= home.power.get_global_rect().end.y, "Desktop statistics appear below the connection controls in the workspace")
			tests.check(not home.logs_cell.is_visible_in_tree(), "Desktop Home does not show recent logs")
			tests.check(story.shell.home.session_timeouts.text == "1 из 2", "Desktop shows real probe timeout counters from the snapshot")
			tests.check(story.fits(home.session_time) and story.fits(home.session_tx) and home.session_plate.get_global_rect().position.x >= home.status_plate.get_global_rect().end.x, "Desktop session details appear in a second permanent column")
			tests.check(story.fits(home.youtube_result) and story.fits(home.discord_result), "Both pings are visible on desktop")
			await story.capture("connected-desktop")
			story.resize(Vector2i(390, 844))
			await story.frames()
			await story.click(story.shell.home.power)
			tests.check(story.disconnections == 1 and story.shell.home.connection_status.text == "Подключено", "Disconnect waits for backend confirmation rather than hiding a live session")
			story.view.snapshot.state = Constants.ConnectionState.DISCONNECTING
			story.shell.present(story.view)
			await story.frames()
			tests.check(story.shell.home.discord_result.text == "—" and story.shell.home.session_tx.text == "—", "Stale measurements are hidden when the tunnel stops carrying traffic")
			await story.click(story.shell.home.power)
			tests.check(story.disconnections == 1 and story.shell.home.connection_status.text == "Отключение…", "Repeated activation cannot interrupt ongoing cleanup")
		)

		await tests.it("keeps the frog at the same size through connection and disconnection", func() -> void:
			await story.open()
			var area: Rect2 = story.shell.home.scope.mascot.get_global_rect()
			var anchor: Vector2 = area.position - story.shell.home.visual_cell.global_position
			var action: Rect2 = story.shell.home.power.get_global_rect()
			await story.click(story.shell.home.power)
			story.view.snapshot.state = Constants.ConnectionState.CONNECTING
			story.shell.present(story.view)
			await story.frames()
			tests.check(story.shell.home.scope.mascot.size.is_equal_approx(area.size) and (story.shell.home.scope.mascot.global_position - story.shell.home.visual_cell.global_position).is_equal_approx(anchor) and story.shell.home.power.size.is_equal_approx(action.size), "Waking the frog preserves its size and its place within the connection panel")
			await story.capture("frog-connecting")
			story.view.snapshot.state = Constants.ConnectionState.CONNECTED
			story.shell.present(story.view)
			await story.frames()
			tests.check(story.shell.home.scope.mascot.size.is_equal_approx(area.size) and (story.shell.home.scope.mascot.global_position - story.shell.home.visual_cell.global_position).is_equal_approx(anchor), "The happy expression uses exactly the same artwork area")
			await story.capture("frog-connected")
			await story.click(story.shell.home.power)
			story.view.snapshot.state = Constants.ConnectionState.DISCONNECTED
			story.shell.present(story.view)
			await story.frames()
			tests.check(story.shell.home.scope.mascot.size.is_equal_approx(area.size) and (story.shell.home.scope.mascot.global_position - story.shell.home.visual_cell.global_position).is_equal_approx(anchor) and story.shell.home.power.size.is_equal_approx(action.size), "Returning to sleep preserves the same character size and panel placement")
			await story.capture("frog-disconnected")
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
			tests.check(story.shell.home.connection_status.text == "Подключено" and story.shell.home.profile.get_item_text(0) == "Тестовый профиль 1" and not story.shell.alert.visible, "Returning immediately preserves the known session and profile without a status-lost warning")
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

		await tests.it("shows loading instead of the connection button before the first service response", func() -> void:
			await story.open(Vector2i(390, 844), 0, true)
			tests.check(story.shell.home.connection_status.text == "Связь с VPN-службой…" and not story.shell.alert.visible, "Home displays loading instead of a previous connection status")
			tests.check(story.shell.home.power.disabled and story.shell.home.profile.disabled and story.shell.home.power.text == "Загрузка…", "The controls stay disabled until a backend response")
			await story.capture("waiting-for-service")
			var confirmed: VpnView = VpnView.new()
			confirmed.received = true
			confirmed.synchronized = true
			VpnControl.set_fixture_view(confirmed)
			await story.frames()
			tests.check(story.shell.home.power.visible and story.shell.home.power.text == "Добавить профиль" and not story.shell.home.power.disabled, "The first confirmed status replaces loading with the profile action")
		)

		await tests.it("warns about the service only after a failed state check and clears the warning on recovery", func() -> void:
			await story.open()
			story.view.snapshot.state = Constants.ConnectionState.CONNECTED
			story.view.synchronized = false
			story.view.sync_message = ""
			story.shell.present(story.view)
			await story.frames()
			tests.check(story.shell.home.connection_status.text == "Подключено" and not story.shell.alert.visible, "An in-progress backend check keeps the last state without an alert")
			await story.capture("resume-checking-quiet")
			story.view.sync_message = "VPN-служба не ответила на запрос состояния. Проверьте, работает ли сервис."
			story.shell.present(story.view)
			await story.frames()
			tests.check(story.shell.alert.is_visible_in_tree() and story.shell.alert.message_label.accessibility_name.begins_with("Предупреждение:") and story.shell.alert.message_label.text == story.view.sync_message, "A failed backend probe produces an actual service warning")
			tests.check(story.shell.home.connection_status.text == "Последний статус: Подключено" and story.shell.home.power.disabled, "A confirmed link failure retains the old VPN state rather than inventing a disconnect")
			await story.capture("resume-service-failed")
			story.view.synchronized = true
			story.view.sync_message = ""
			story.shell.present(story.view)
			await story.frames()
			tests.check(story.shell.home.connection_status.text == "Подключено" and not story.shell.alert.visible and not story.shell.home.power.disabled, "A fresh confirmed snapshot clears the service warning and re-enables actions")
			await story.capture("resume-service-recovered")
		)

		await tests.it("retries a connection after reading its failure reason", func() -> void:
			await story.open()
			story.view.snapshot.state = Constants.ConnectionState.ERROR
			story.view.snapshot.last_error = VpnError.from_wire({"code": "fixture", "message": "Сервер недоступен. Попробуйте ещё раз."})
			story.shell.present(story.view)
			await story.frames()
			tests.check(story.shell.home.power.text == "Подключить" and story.shell.alert.message_label.text == "Сервер недоступен. Попробуйте ещё раз.", "A failure explains the reason and permits retry")
			tests.check(story.shell.home.connection_status.get_theme_color("font_color") == story.shell.home.get_theme_color("log_error", "AppDarkJournal"), "The connection failure status is red")
			await story.until(func() -> bool:
				var toast: Rect2 = story.shell.alert.get_global_rect()
				return story.fits(story.shell.alert) and absf(toast.end.y - (story.shell.home.statistics_bounds().position.y - 12.0)) <= 1.0,
				"The error toast settles above mobile statistics")
			await story.capture("connection-error")
			story.resize(Vector2i(1040, 700))
			await story.frames()
			await story.until(func() -> bool:
				var toast: Rect2 = story.shell.alert.get_global_rect()
				var statistics: Rect2 = story.shell.home.statistics_bounds()
				return story.fits(story.shell.alert) and absf(toast.get_center().x - statistics.get_center().x) <= 1.0 and absf(toast.end.y - (statistics.position.y - 12.0)) <= 1.0,
				"The error toast settles above desktop statistics")
			tests.check(story.shell.alert.message_label.accessibility_name.begins_with("Ошибка:"), "The toast identifies the failure as an error")
			await story.capture("connection-error-desktop")
			await story.click(story.shell.alert.dismiss)
			tests.check(not story.shell.alert.visible, "The close button dismisses the error without changing the connection")
			await story.click(story.shell.home.power)
			tests.check(story.connections == 1 and story.shell.home.connection_status.text == "Ошибка", "Retry sends a new request without claiming success")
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

		await tests.it("animates sleep, chill and grumbling without confusing requests with confirmed states", func() -> void:
			await story.open()
			var mascot: FrogMascot = story.shell.home.scope.mascot
			var sleeping_scale: Vector2 = mascot.rig.scale
			tests.check(mascot.mood_effects.is_visible_in_tree() and not mascot.left_eye.visible and not mascot.right_eye.visible, "An inactive VPN shows closed eyes and floating sleep symbols")
			await story.until(func() -> bool: return not mascot.rig.scale.is_equal_approx(sleeping_scale), "The sleeping frog gently breathes")
			await story.capture("frog-sleep-animation")
			await story.click(mascot)
			tests.check(not mascot.mood_effects.visible and story.connections == 0 and story.shell.home.connection_status.text == "Не подключено", "Petting stops the Z symbols and wakes the frog without connecting")
			await story.until(func() -> bool: return mascot.mood_effects.visible, "After the brief pet reaction the inactive frog returns to sleep", 2.0)
			story.view.snapshot.state = Constants.ConnectionState.CONNECTING
			story.shell.present(story.view)
			await story.frames()
			tests.check(not mascot.mood_effects.visible and is_zero_approx(mascot.rig.rotation), "A pending connection has neither error symbols nor the confirmed-session sway")
			story.view.snapshot.state = Constants.ConnectionState.CONNECTED
			story.shell.present(story.view)
			await story.frames()
			var first_angle: float = mascot.rig.rotation
			tests.check(not mascot.mood_effects.visible and mascot.left_eye.visible and mascot.right_eye.visible, "A confirmed connection uses separately layered open eyes without sleep or error symbols")
			await story.until(func() -> bool: return absf(mascot.rig.rotation - first_angle) > 0.003, "The connected frog gently sways")
			story.move_pointer(mascot.get_global_rect().position)
			await story.frames()
			await story.capture("frog-chill-animation")
			story.view.snapshot.state = Constants.ConnectionState.ERROR
			story.view.snapshot.last_error = VpnError.from_wire({"code": "fixture", "message": "Сервер недоступен."})
			story.shell.present(story.view)
			await story.frames()
			tests.check(mascot.mood_effects.is_visible_in_tree() and story.shell.alert.message_label.text == "Сервер недоступен.", "Only a confirmed failure enables the anger animation alongside the actual error")
			tests.check(not mascot.mood_effects.first.visible and not mascot.mood_effects.second.visible, "The frog builds pressure silently, without early swear symbols")
			var normal_scale: float = minf(mascot.size.x / 512.0, mascot.size.y / 416.0)
			await story.until(func() -> bool: return mascot.mood_effects.first.visible and mascot.mood_effects.first.modulate.a > 0.1, "The frog releases swear symbols at maximum pressure", 5.0)
			tests.check(mascot.rig.scale.x > normal_scale * 1.07 and mascot.rig.scale.y > normal_scale * 1.08, "Swearing begins only when the frog is fully inflated")
			await story.capture("frog-grumble-animation")
			await story.until(func() -> bool: return is_equal_approx(mascot.rig.scale.x, normal_scale), "The frog fully deflates after releasing its anger", 3.0)
			tests.check(not mascot.mood_effects.first.visible and not mascot.mood_effects.second.visible, "Deflation finishes without starting another swear burst")
			await story.click(story.shell.nav_settings)
			var hidden_pose: Transform2D = mascot.rig.transform
			await get_tree().create_timer(0.1).timeout
			tests.check(not mascot.is_visible_in_tree() and mascot.rig.transform.is_equal_approx(hidden_pose), "The hidden frog does not keep animating behind another page")
		)
	)
	await tests.finish()
