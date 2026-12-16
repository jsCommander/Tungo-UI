extends Node

# --- @onready ---

@onready var story: UiTestFixture = %Fixture
@onready var tests: TestSuite = story.tests

# --- State ---

var _directory: String = ""
var _started: bool = false
var _stopped: bool = false

# --- Lifecycle ---

func _ready() -> void:
	if story.safe:
		tests.after_each = _cleanup
		_run.call_deferred()

# --- Private ---

func _run() -> void:
	await tests.describe("Native application routing", func() -> void:
		await tests.it("adds personal checkboxes independently of the Russian toggle and restores both through IPC", func() -> void:
			_directory = ProjectSettings.globalize_path("res://temp/ui-review/routing-journey-%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()])
			VpnControl.apps = [
				RoutingApp.from_wire({"package_id": "ru.sberbankmobile", "name": "СберБанк Онлайн", "launchable": true}, true),
				RoutingApp.from_wire({"package_id": "com.example.player", "name": "Мой плеер", "launchable": true}, true),
				RoutingApp.from_wire({"package_id": "com.idamob.tinkoff.android", "name": "Т-Банк", "launchable": true}, true),
				RoutingApp.from_wire({"package_id": "ru.alfabank.mobile.android", "name": "Альфа-Банк", "launchable": true}, true),
				RoutingApp.from_wire({"package_id": "ru.vtb24.mobilebanking.android", "name": "ВТБ Онлайн", "launchable": true}, true),
				RoutingApp.from_wire({"package_id": "ru.gazprombank.android.mobilebank.app", "name": "Газпромбанк", "launchable": true}, true),
				RoutingApp.from_wire({"package_id": "logo.com.mbanking", "name": "ПСБ", "launchable": true}, true),
				RoutingApp.from_wire({"package_id": "ru.rostel", "name": "Госуслуги", "launchable": true}, true),
				RoutingApp.from_wire({"package_id": "ru.ozon.app.android", "name": "Ozon", "launchable": true}, true),
				RoutingApp.from_wire({"package_id": "com.wildberries.ru", "name": "Wildberries", "launchable": true}, true),
			]
			VpnControl.apps_received = true
			await story.open(Vector2i(390, 844), 0)
			SB.vpn_stopped.connect(func() -> void: _stopped = true)
			_started = true
			VpnControl.start_backend(story.backend_executable(), _directory, true)
			if not await story.until(func() -> bool: return VpnControl.view.synchronized and story.shell.section_routing.visible, "The isolated native backend advertises the Android routing contract"):
				return
			await story.click(story.shell.nav_settings)
			await story.click(story.shell.section_routing)
			var page: RoutingPage = story.shell.routing_page
			tests.check(page.preset_toggle.button_pressed and not page.status.visible, "The real backend supplies an enabled Russian default without a manual apply action")
			tests.check(page.ip_route_toggle.button_pressed, "The real backend enables the IP route preset by default")
			await story.capture("routing-default-dark")
			await story.click(page.ip_route_toggle)
			if not await story.until(func() -> bool: return not page.ip_route_toggle.button_pressed and not page.ip_route_toggle.disabled, "The backend confirms disabling the IP route preset independently of application routing"):
				return
			await story.click(page.choose_apps)
			var bar: VSlider = story.shell.scroll_lane.slider
			tests.check(story.fits(bar) and bar.size.x == 48.0 and get_viewport().get_visible_rect().end.x - bar.get_global_rect().end.x <= 8.0, "The single page slider has a wide touch target near the right edge")
			await story.capture("routing-personal-list-dark")
			await story.type_text(page.search, "com.example.player")
			var row: RoutingAppRow = page.rows.get_child(0) as RoutingAppRow
			await story.click(row.bypass)
			if not await story.until(func() -> bool: return page.rows.get_child_count() == 1 and not (page.rows.get_child(0) as RoutingAppRow).bypass.disabled and (page.rows.get_child(0) as RoutingAppRow).bypass.button_pressed, "The native backend confirms a personal app outside the preset"):
				return
			await story.click(page.back)
			tests.check(page.preset_toggle.button_pressed and page.rows.get_child_count() == 1, "A personal checkbox supplements rather than replaces the Russian default")
			await story.capture("routing-custom-dark")
			await story.click(page.choose_apps)
			await story.capture("routing-personal-selected-dark")
			await story.click(page.back)
			await story.click(page.preset_toggle)
			if not await story.until(func() -> bool: return not page.preset_toggle.button_pressed and not page.preset_toggle.disabled, "Disabling the preset is confirmed without deleting personal decisions"):
				return
			tests.check(page.rows.get_child_count() == 1 and (page.rows.get_child(0) as RoutingAppRow).bypass.button_pressed and not page.status.visible, "Turning off only the Russian preset preserves the personal checkbox")
			await story.click(page.choose_apps)
			await story.type_text(page.search, "ru.sberbankmobile")
			row = page.rows.get_child(0) as RoutingAppRow
			await story.click(row.bypass)
			if not await story.until(func() -> bool: return not (page.rows.get_child(0) as RoutingAppRow).bypass.disabled and (page.rows.get_child(0) as RoutingAppRow).bypass.button_pressed, "A Russian app can also be explicitly kept in the independent personal list"):
				return
			await story.click(page.back)
			await story.cleanup()
			await story.open(Vector2i(390, 844), 0, true)
			await story.click(story.shell.nav_settings)
			await story.click(story.shell.section_routing)
			page = story.shell.routing_page
			var direct_found: bool = false
			var bank_found: bool = false
			for child: Node in page.rows.get_children():
				row = child as RoutingAppRow
				if row.package_id == "com.example.player":
					direct_found = row.bypass.button_pressed
				elif row.package_id == "ru.sberbankmobile":
					bank_found = row.bypass.button_pressed
			tests.check(not page.preset_toggle.button_pressed and direct_found and bank_found, "Reopening preserves an explicitly disabled Russian preset and both independent personal checkboxes")
			tests.check(not page.ip_route_toggle.button_pressed, "Reopening preserves the independently disabled IP route preset")
			tests.check(story.connections == 0 and story.disconnections == 0, "Editing disconnected routing does not initiate a VPN connection")
			for child: Node in page.rows.get_children():
				row = child as RoutingAppRow
				if row.package_id == "com.example.player":
					await story.click(row.bypass)
					break
			if not await story.until(func() -> bool: return page.rows.get_child_count() == 1 and (page.rows.get_child(0) as RoutingAppRow).package_id == "ru.sberbankmobile", "Unticking a personal checkbox removes only that app after backend confirmation"):
				return
			await story.click(page.back)
			await story.click(story.shell.section_appearance)
			await story.choose(story.shell.scale_picker, 1)
			await story.click(story.shell.back)
			await story.click(story.shell.section_routing)
			await story.capture("routing-overview-light")
			await story.click(page.choose_apps)
			bar = story.shell.scroll_lane.slider
			tests.check(story.fits(bar) and get_viewport().get_visible_rect().end.x - bar.get_global_rect().end.x <= 8.0, "The shared slider remains at the right edge after increasing the display scale")
			await story.capture("routing-list-light")
		)
	)
	await tests.finish()


func _cleanup() -> void:
	if _started and not _stopped:
		SB.vpn_shutdown_requested.emit()
		await story.until(func() -> bool: return _stopped, "The routing fixture backend acknowledges shutdown")
	await story.cleanup()
	if not _directory.is_empty():
		await story.until(func() -> bool: return not FileAccess.file_exists(_directory.path_join("runtime/tungo-instance-lock.json")), "The routing fixture releases its endpoint")
		for path: String in ["data/tungo.db", "data/tungo.db-journal", "runtime/control.lock", "data", "runtime", ""]:
			var target: String = _directory.path_join(path)
			if FileAccess.file_exists(target) or DirAccess.dir_exists_absolute(target):
				tests.check(DirAccess.remove_absolute(target) == OK, "Clean this fixture's path: " + path)
