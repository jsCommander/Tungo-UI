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
	await tests.describe("Application routing", func() -> void:
		await tests.it("opens the two enabled Russian presets on Android", func() -> void:
			await story.open()
			_present_android()
			await story.click(story.shell.nav_settings)
			await story.click(story.shell.settings_page.section_routing)
			var page: RoutingPage = story.shell.routing_page
			tests.check(story.fits(page.preset_toggle) and page.preset_toggle.button_pressed, "The application preset is enabled and reachable")
			tests.check(story.fits(page.ip_route_toggle) and page.ip_route_toggle.button_pressed and not story.shell.notice_overlay.alert.visible, "The IP preset is enabled and reachable, with no idle service report")
			await story.capture("routing-overview")
			await story.click(page.back)
			tests.check(story.shell.settings_page.settings_sections.is_visible_in_tree() and story.connections == 0 and story.disconnections == 0, "Browsing routing never starts or stops VPN")
		)

		await tests.it("keeps switches still while routing applies silently", func() -> void:
			await story.open()
			_present_android()
			await story.click(story.shell.nav_settings)
			await story.click(story.shell.settings_page.section_routing)
			var page: RoutingPage = story.shell.routing_page
			var original: Rect2 = page.ip_route_toggle.get_global_rect()
			story.view.snapshot.state = Constants.ConnectionState.DISCONNECTING
			story.view.routing.settings.revision = 2
			story.view.routing.applied_revision = 1
			story.view.routing.pending = true
			story.shell.present(story.view)
			await get_tree().create_timer(0.55).timeout
			tests.check(not story.shell.notice_overlay.alert.visible and page.ip_route_toggle.get_global_rect() == original, "A longer automatic restart does not insert a banner or move the switch")
			tests.check(story.fits(page.ip_route_toggle), "The IP preset stays reachable during automatic restart")
			tests.check(story.connections == 0 and story.disconnections == 0, "Opening the pending page does not send duplicate connection commands")
			await story.capture("routing-applying")
		)

		await tests.it("reports a failed restart once at the bottom", func() -> void:
			await story.open()
			_present_android()
			await story.click(story.shell.nav_settings)
			await story.click(story.shell.settings_page.section_routing)
			var alert: AppAlert = story.shell.notice_overlay.alert
			var original: Rect2 = story.shell.routing_page.ip_route_toggle.get_global_rect()
			story.view.snapshot.state = Constants.ConnectionState.ERROR
			story.view.snapshot.last_error = VpnError.from_wire({"code": 503})
			story.shell.present(story.view)
			await story.until(func() -> bool: return alert.visible and alert.modulate.a == 1.0, "The connection failure appears")
			tests.check(alert.message_label.text == VpnPresentation.error_message(503) and story.shell.routing_page.ip_route_toggle.get_global_rect() == original, "A failed restart explains recovery without shifting controls")
			tests.check(alert.global_position.y > original.end.y and alert.get_global_rect().end.y <= story.shell.navigation.global_position.y, "The alert sits below the switches and above navigation")
			await story.capture("routing-failure")
			await story.click(alert.dismiss)
			story.shell.present(story.view)
			tests.check(not alert.visible, "The same error stays dismissed")
		)

		await tests.it("shows invalid routing settings only on the routing page", func() -> void:
			await story.open()
			_present_android()
			story.view.routing.error = VpnError.from_wire({"code": Constants.ErrorCode.ROUTING_STORAGE})
			story.shell.present(story.view)
			var alert: AppAlert = story.shell.notice_overlay.alert
			tests.check(not alert.visible, "Routing storage guidance stays off Home")
			await story.click(story.shell.nav_settings)
			await story.click(story.shell.settings_page.section_routing)
			var page: RoutingPage = story.shell.routing_page
			tests.check(alert.visible and alert.error_code == Constants.ErrorCode.ROUTING_STORAGE and story.fits(page.reset_button) and page.reset_button.global_position.y > page.ip_route_toggle.global_position.y, "The bottom notice explains the reset action below the rules")
			if DisplayServer.has_feature(DisplayServer.FEATURE_CLIPBOARD):
				var clipboard: String = DisplayServer.clipboard_get()
				await story.click(alert.code_label)
				await story.key(KEY_A, null, true)
				await story.key(KEY_C, null, true)
				tests.check(DisplayServer.clipboard_get() == alert.code_label.text, "The selected code line is copied as shown")
				DisplayServer.clipboard_set(clipboard)
			await story.click(page.back)
			tests.check(not alert.visible, "Leaving routing clears page-specific guidance")
		)

		await tests.it("keeps remembered routing quiet while the service is being checked", func() -> void:
			await story.open()
			_present_android()
			await story.click(story.shell.nav_settings)
			await story.click(story.shell.settings_page.section_routing)
			var page: RoutingPage = story.shell.routing_page
			story.view.synchronized = false
			story.view.sync_message = ""
			story.shell.present(story.view)
			await story.frames()
			var alert: AppAlert = story.shell.notice_overlay.alert
			tests.check(not alert.visible and page.preset_toggle.button_pressed and page.preset_toggle.disabled, "A routine service check retains the selected routes without claiming the service is down")
			story.view.sync_message = "VPN-служба не ответила на запрос состояния."
			story.shell.present(story.view)
			await story.frames()
			tests.check(alert.visible and alert.message_label.text == story.view.sync_message and alert.message_label.accessibility_name.begins_with("Предупреждение:"), "A failed service probe remains visible on the routing page")
			story.view.synchronized = true
			story.view.sync_message = ""
			story.shell.present(story.view)
			await story.frames()
			tests.check(not alert.visible and not page.preset_toggle.disabled, "Fresh backend confirmation removes the warning and restores routing edits")
		)

		await tests.it("opens desktop routing without advertising Android controls", func() -> void:
			await story.open(Vector2i(1280, 800))
			await story.click(story.shell.nav_settings)
			await story.click(story.shell.settings_page.section_routing)
			var page: RoutingPage = story.shell.routing_page
			tests.check(story.fits(page.ip_route_toggle) and page.ip_route_toggle.button_pressed, "Desktop exposes the IP route preset and enables it by default")
			tests.check(not page.preset_toggle.is_visible_in_tree(), "Desktop does not show the Android-only application toggle")
			await story.capture("routing-desktop")
			story.view.routing.settings.ip_route_preset = false
			story.shell.present(story.view)
			await story.frames()
			tests.check(not page.ip_route_toggle.button_pressed, "Desktop displays the confirmed off state")
			await story.capture("routing-desktop-off")
			await story.click(page.back)
			tests.check(story.fits(story.shell.settings_page.section_appearance) and story.shell.settings_page.section_about.global_position.y > story.shell.settings_page.section_routing.global_position.y, "About is last in desktop Settings")
		)

		await tests.it("keeps both toggles reachable on a narrow phone", func() -> void:
			await story.open(Vector2i(320, 640))
			_present_android()
			await story.click(story.shell.nav_settings)
			await story.click(story.shell.settings_page.section_routing)
			var page: RoutingPage = story.shell.routing_page
			tests.check(story.fits(page.preset_toggle) and story.fits(page.ip_route_toggle), "Both routing toggles fit without scrolling")
			await story.capture("routing-narrow")
		)
	)
	await tests.finish()


func _present_android() -> void:
	story.view.routing.supported = true
	story.shell.present(story.view)
