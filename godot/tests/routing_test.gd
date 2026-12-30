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
	await tests.describe("TunGo", func() -> void:
		await tests.it("User disables the IP preset and sees it stay off when reopening routing", func() -> void:
			if not await story.open(Vector2i(390, 844)):
				return
			await story.click(story.shell.nav_settings)
			if not await story.until(func() -> bool: return story.shell.settings_page.section_routing.visible, "The isolated backend exposes desktop routing"):
				return
			await story.click(story.shell.settings_page.section_routing)
			var page: RoutingPage = story.shell.routing_page
			tests.check(not page.preset_toggle.is_visible_in_tree() and not story.shell.notice_overlay.alert.visible, "The desktop backend does not advertise Android app routing")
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
			tests.check(page.ip_route_toggle.disabled, "A second edit is blocked until the service confirms the change")
			if not await story.until(func() -> bool: return not page.ip_route_toggle.disabled and not page.ip_route_toggle.button_pressed, "Dragging left disables the IP preset"):
				return
			await story.click(story.shell.nav_home)
			tests.check(story.shell.home.power.text == "Добавить профиль", "Home remains disconnected")
			await story.click(story.shell.nav_settings)
			await story.click(story.shell.settings_page.section_routing)
			page = story.shell.routing_page
			tests.check(not page.preset_toggle.is_visible_in_tree(), "Reopening retains desktop capabilities")
			tests.check(not page.ip_route_toggle.button_pressed, "Reopening preserves the independently disabled IP route preset")
		)
	)
	await tests.finish()
