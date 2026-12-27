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
		await tests.it("saves the two presets independently and restores both through IPC", func() -> void:
			_directory = ProjectSettings.globalize_path("res://temp/ui-review/routing-journey-%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()])
			await story.open(Vector2i(390, 844), 0)
			SB.vpn_stopped.connect(func() -> void: _stopped = true)
			_started = true
			VpnControl.start_backend(story.backend_executable(), _directory, true)
			await story.click(story.shell.nav_settings)
			if not await story.until(func() -> bool: return VpnControl.view.synchronized and story.shell.settings_page.section_routing.visible, "The isolated native backend advertises the Android routing contract"):
				return
			await story.click(story.shell.settings_page.section_routing)
			var page: RoutingPage = story.shell.routing_page
			tests.check(page.preset_toggle.button_pressed and not story.shell.notice_overlay.alert.visible, "The real backend supplies an enabled Russian default without a manual apply action")
			tests.check(page.ip_route_toggle.button_pressed, "The real backend enables the IP route preset by default")
			await story.capture("routing-default-dark")
			var center: Vector2 = page.ip_route_toggle.get_global_rect().get_center()
			var left: Vector2 = center - Vector2(14, 0)
			var right: Vector2 = center + Vector2(14, 0)
			story.pointer_button(right, true)
			story.move_pointer(center, true)
			await story.capture("routing-halfway")
			tests.check(page.ip_route_toggle.button_pressed and not page.ip_route_toggle.disabled, "Moving the thumb does not save before release")
			story.move_pointer(right, true)
			story.pointer_button(right, false)
			tests.check(page.ip_route_toggle.button_pressed and not page.ip_route_toggle.disabled, "Returning the thumb cancels the change")
			story.pointer_button(right, true)
			story.move_pointer(left, true)
			story.pointer_button(left, false)
			tests.check(not story.shell.notice_overlay.alert.visible and not page.ip_route_toggle.button_pressed, "Release disables the preset without a saving banner")
			if not await story.until(func() -> bool: return not page.ip_route_toggle.disabled and not page.ip_route_toggle.button_pressed, "Dragging left disables the IP preset"):
				return
			story.pointer_button(left, true)
			story.move_pointer(right, true)
			story.pointer_button(right, false)
			if not await story.until(func() -> bool: return not page.ip_route_toggle.disabled and page.ip_route_toggle.button_pressed, "Dragging right enables the IP preset"):
				return
			await story.click(page.ip_route_toggle)
			if not await story.until(func() -> bool: return not page.ip_route_toggle.button_pressed and not page.ip_route_toggle.disabled, "The backend confirms disabling the IP route preset independently of application routing"):
				return
			tests.check(page.preset_toggle.button_pressed, "Disabling the IP preset leaves the application preset enabled")
			await story.click(page.preset_toggle)
			if not await story.until(func() -> bool: return not page.preset_toggle.button_pressed and not page.preset_toggle.disabled, "The backend confirms disabling the application preset"):
				return
			tests.check(story.connections == 0 and story.disconnections == 0, "Editing disconnected routing does not initiate a VPN connection")
			await story.cleanup()
			await story.open(Vector2i(390, 844), 0, true)
			await story.click(story.shell.nav_settings)
			await story.click(story.shell.settings_page.section_routing)
			page = story.shell.routing_page
			tests.check(not page.preset_toggle.button_pressed, "Reopening preserves the disabled application preset")
			tests.check(not page.ip_route_toggle.button_pressed, "Reopening preserves the independently disabled IP route preset")
			await story.click(page.back)
			await story.click(story.shell.settings_page.section_appearance)
			await story.choose(story.shell.appearance_page.scale_picker, 1)
			await story.click(story.shell.back)
			await story.click(story.shell.settings_page.section_routing)
			page = story.shell.routing_page
			await story.click(page.ip_route_toggle)
			await story.until(func() -> bool: return page.ip_route_toggle.button_pressed and not page.ip_route_toggle.disabled and not page.preset_toggle.button_pressed, "Changing scale preserves independent control of the two presets")
			await story.capture("routing-overview-light")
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
