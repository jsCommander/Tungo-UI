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
			tests.check(story.shell.bottom_navigation.home_caption.get_theme_color("font_color") == story.shell.root.theme.get_color("font_pressed_color", "NavButton"), "The initial Home caption uses the selected theme's readable active color")
			for size: Vector2i in [Vector2i(320, 480), Vector2i(390, 844), Vector2i(768, 1024), Vector2i(1280, 800), Vector2i(320, 480)]:
				get_window().size = size
				await story.frames()
				var shell: AppShell = story.shell
				tests.check(story.fits(shell.power) and story.fits(shell.mascot) and story.fits(shell.picker), "The frog, profile picker and Connect fit at %s" % size)
				tests.check(story.fits(shell.bottom_navigation.home_button) or story.fits(shell.nav_home), "Home navigation remains reachable after resizing")
				if shell.bottom_navigation.is_visible_in_tree():
					tests.check(shell.page_scroll.get_global_rect().end.y <= shell.bottom_navigation.get_global_rect().position.y and story.fits(shell.bottom_navigation), "The pinned tabs never cover the scrolling area or scroll offscreen")
				await story.capture("home-%d" % size.x)
			await story.click(story.shell.power)
			tests.check(story.connections == 1, "Connect still works after a grow-shrink round trip")
		)

		await tests.it("cancels a pending connection without claiming cleanup has finished", func() -> void:
			await story.open()
			# Prepare a pending backend state; this case proves cancellation input,
			# not a real VPN connection or its successful completion.
			story.view.snapshot.state = Constants.ConnectionState.CONNECTING
			story.shell.present(story.view)
			await story.frames()
			tests.check(story.shell.power.text == "Отменить" and story.shell.status_label.text == "Подключение…", "The pending request offers cancellation")
			await story.click(story.shell.power)
			tests.check(story.disconnections == 1 and story.shell.status_label.text == "Подключение…", "Cancel requests a stop but does not claim that cleanup has finished")
		)

		await tests.it("reads session traffic and disconnects without hiding a still-active connection", func() -> void:
			await story.open()
			story.view.snapshot.state = Constants.ConnectionState.CONNECTED
			story.view.snapshot.stats.elapsed_seconds = 42.0
			story.view.snapshot.stats.rx_bytes = 1048576
			story.view.snapshot.stats.tx_bytes = 1024
			story.shell.present(story.view)
			await story.frames()
			tests.check(story.shell.power.text == "Отключить" and story.shell.status_label.text == "Подключено", "A confirmed session offers Disconnect")
			tests.check(story.shell.totals.text == "Всего\n1.0 МиБ" and story.shell.session_time.text == "Время\n00:00:42", "The user can read supplied traffic and duration")
			await story.capture("connected")
			await story.click(story.shell.power)
			tests.check(story.disconnections == 1 and story.shell.status_label.text == "Подключено", "Disconnect waits for backend confirmation rather than hiding a live session")
			story.view.snapshot.state = Constants.ConnectionState.DISCONNECTING
			story.shell.present(story.view)
			await story.frames()
			await story.click(story.shell.power)
			tests.check(story.disconnections == 1 and story.shell.status_label.text == "Отключение…", "Repeated activation cannot interrupt ongoing cleanup")
		)

		await tests.it("keeps the frog at the same size through connection and disconnection", func() -> void:
			await story.open()
			var area: Rect2 = story.shell.mascot.get_global_rect()
			var anchor: Vector2 = area.position - story.shell.actuator.global_position
			var action: Rect2 = story.shell.power.get_global_rect()
			await story.click(story.shell.power)
			story.view.snapshot.state = Constants.ConnectionState.CONNECTING
			story.shell.present(story.view)
			await story.frames()
			tests.check(story.shell.mascot.size.is_equal_approx(area.size) and (story.shell.mascot.global_position - story.shell.actuator.global_position).is_equal_approx(anchor) and story.shell.power.size.is_equal_approx(action.size), "Waking the frog preserves its size and its place within the connection panel")
			await story.capture("frog-connecting")
			story.view.snapshot.state = Constants.ConnectionState.CONNECTED
			story.shell.present(story.view)
			await story.frames()
			tests.check(story.shell.mascot.size.is_equal_approx(area.size) and (story.shell.mascot.global_position - story.shell.actuator.global_position).is_equal_approx(anchor), "The happy expression uses exactly the same artwork area")
			await story.capture("frog-connected")
			await story.click(story.shell.power)
			story.view.snapshot.state = Constants.ConnectionState.DISCONNECTED
			story.shell.present(story.view)
			await story.frames()
			tests.check(story.shell.mascot.size.is_equal_approx(area.size) and (story.shell.mascot.global_position - story.shell.actuator.global_position).is_equal_approx(anchor) and story.shell.power.size.is_equal_approx(action.size), "Returning to sleep preserves the same character size and panel placement")
			await story.capture("frog-disconnected")
		)

		await tests.it("returns to an existing session without discarding it when the service link is being restored", func() -> void:
			await story.open()
			story.view.snapshot.state = Constants.ConnectionState.CONNECTED
			story.shell.present(story.view)
			await story.click(story.shell.bottom_navigation.settings_button)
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
			await story.click(story.shell.bottom_navigation.home_button)
			tests.check(story.shell.status_label.text == "Подключено" and story.shell.picker.get_item_text(0) == "Тестовый профиль 1" and not story.shell.alert.visible and not story.shell.detail.visible, "Returning immediately preserves the known session and profile without a status-lost warning")
			await story.click(story.shell.power)
			tests.check(story.connections == 0 and story.disconnections == 0, "While checking the service, returning to the app cannot start or stop VPN")
			story.view.synchronized = true
			story.shell.present(story.view)
			await story.frames()
			tests.check(story.shell.status_label.text == "Подключено" and story.shell.power.text == "Отключить", "The service confirms the retained session without another connection")
			await story.click(story.shell.power)
			tests.check(story.disconnections == 1, "Once the link returns, the existing session can be stopped normally")
			await story.capture("resumed-existing-session")
		)

		await tests.it("reopens with saved profiles and the known status without a warning before the service replies", func() -> void:
			await story.open()
			story.view.snapshot.state = Constants.ConnectionState.CONNECTED
			var directory: String = ProjectSettings.globalize_path("res://temp/ui-review/cache-reopen-%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()])
			var path: String = directory.path_join("view.cfg")
			var cache: VpnViewCache = VpnViewCache.new(path)
			if not tests.check(cache.write(story.view) == OK, "The last confirmed UI view can be saved in this fixture's directory"):
				return
			await story.cleanup()
			VPN.view = cache.read()
			await story.open(Vector2i(390, 844), 0, true)
			tests.check(story.shell.picker.get_item_text(story.shell.picker.selected) == "Тестовый профиль 1" and story.shell.status_label.text == "Подключено" and not story.shell.alert.visible and not story.shell.detail.visible, "Reopening immediately shows the saved profile and previous state without a warning")
			await story.click(story.shell.power)
			tests.check(story.connections == 0 and story.disconnections == 0 and story.shell.power.disabled, "Quietly checking an old state cannot trigger a duplicate connection or a false disconnect")
			await story.click(story.shell.bottom_navigation.settings_button)
			await story.click(story.shell.bottom_navigation.home_button)
			tests.check(story.shell.status_label.text == "Подключено" and not story.shell.alert.visible, "Navigation preserves the remembered connection without warning about a routine state check")
			await story.capture("restored-before-service")
			DirAccess.remove_absolute(path)
			DirAccess.remove_absolute(directory)
		)

		await tests.it("warns about the service only after a failed state check and clears the warning on recovery", func() -> void:
			await story.open()
			story.view.snapshot.state = Constants.ConnectionState.CONNECTED
			story.view.synchronized = false
			story.view.sync_message = ""
			story.shell.present(story.view)
			await story.frames()
			tests.check(story.shell.status_label.text == "Подключено" and not story.shell.alert.visible and not story.shell.detail.visible, "An in-progress backend check keeps the last state without an alert")
			await story.capture("resume-checking-quiet")
			story.view.sync_message = "VPN-служба не ответила на запрос состояния. Проверьте, работает ли сервис."
			story.shell.present(story.view)
			await story.frames()
			tests.check(story.shell.alert.is_visible_in_tree() and story.shell.alert.indicator.tooltip_text == "Предупреждение" and story.shell.alert.message_label.text == story.view.sync_message, "A failed backend probe produces an actual service warning")
			tests.check(story.shell.status_label.text == "Последний статус: Подключено" and story.shell.power.disabled, "A confirmed link failure retains the old VPN state rather than inventing a disconnect")
			await story.capture("resume-service-failed")
			story.view.synchronized = true
			story.view.sync_message = ""
			story.shell.present(story.view)
			await story.frames()
			tests.check(story.shell.status_label.text == "Подключено" and not story.shell.alert.visible and not story.shell.power.disabled, "A fresh confirmed snapshot clears the service warning and re-enables actions")
			await story.capture("resume-service-recovered")
		)

		await tests.it("retries a connection after reading its failure reason", func() -> void:
			await story.open()
			story.view.snapshot.state = Constants.ConnectionState.ERROR
			story.view.snapshot.last_error = VpnError.from_wire({"code": "fixture", "message": "Сервер недоступен. Попробуйте ещё раз."})
			story.shell.present(story.view)
			await story.frames()
			tests.check(story.shell.power.text == "Подключить" and story.shell.detail.text == "Сервер недоступен. Попробуйте ещё раз.", "A failure explains the reason and permits retry")
			await story.click(story.shell.power)
			tests.check(story.connections == 1 and story.shell.status_label.text == "Не удалось подключиться", "Retry sends a new request without claiming success")
		)

		await tests.it("pets the frog without connecting and requests connection by click or Enter without claiming success", func() -> void:
			await story.open()
			await story.click(story.shell.mascot)
			tests.check(story.pets == 1 and story.connections == 0 and story.shell.status_label.text == "Не подключено", "Petting gives feedback without starting VPN")
			await story.click(story.shell.power)
			tests.check(story.connections == 1 and story.shell.power.text == "Подключить" and story.shell.status_label.text == "Не подключено", "A request is not a connected state")
			await story.key(KEY_ENTER)
			tests.check(story.connections == 2 and not story.shell.power.button_pressed, "Keyboard activation works without optimistically toggling VPN")
		)

		await tests.it("animates sleep, chill and grumbling without confusing requests with confirmed states", func() -> void:
			await story.open()
			var mascot: FrogMascot = story.shell.mascot
			var sleeping_scale: Vector2 = mascot.rig.scale
			tests.check(mascot.mood_effects.is_visible_in_tree() and not mascot.left_eye.visible and not mascot.right_eye.visible, "An inactive VPN shows closed eyes and floating sleep symbols")
			await story.until(func() -> bool: return not mascot.rig.scale.is_equal_approx(sleeping_scale), "The sleeping frog gently breathes")
			await story.capture("frog-sleep-animation")
			await story.click(mascot)
			tests.check(not mascot.mood_effects.visible and story.connections == 0 and story.shell.status_label.text == "Не подключено", "Petting stops the Z symbols and wakes the frog without connecting")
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
			tests.check(mascot.mood_effects.is_visible_in_tree() and story.shell.detail.text == "Сервер недоступен.", "Only a confirmed failure enables the anger animation alongside the actual error")
			tests.check(not mascot.mood_effects.first.visible and not mascot.mood_effects.second.visible, "The frog builds pressure silently, without early swear symbols")
			var normal_scale: float = minf(mascot.size.x / 512.0, mascot.size.y / 416.0)
			await story.until(func() -> bool: return mascot.mood_effects.first.visible and mascot.mood_effects.first.modulate.a > 0.1, "The frog releases swear symbols at maximum pressure", 5.0)
			tests.check(mascot.rig.scale.x > normal_scale * 1.07 and mascot.rig.scale.y > normal_scale * 1.08, "Swearing begins only when the frog is fully inflated")
			await story.capture("frog-grumble-animation")
			await story.until(func() -> bool: return is_equal_approx(mascot.rig.scale.x, normal_scale), "The frog fully deflates after releasing its anger", 3.0)
			tests.check(not mascot.mood_effects.first.visible and not mascot.mood_effects.second.visible, "Deflation finishes without starting another swear burst")
			await story.click(story.shell.bottom_navigation.settings_button)
			var hidden_pose: Transform2D = mascot.rig.transform
			await get_tree().create_timer(0.1).timeout
			tests.check(not mascot.is_visible_in_tree() and mascot.rig.transform.is_equal_approx(hidden_pose), "The hidden frog does not keep animating behind another page")
		)
	)
	await tests.finish()
