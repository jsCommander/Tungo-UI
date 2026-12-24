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
			tests.check(story.fits(page.ip_route_toggle) and page.ip_route_toggle.button_pressed and not page.feedback.visible, "The IP preset is enabled and reachable, with no idle service report")
			await story.capture("routing-overview")
			await story.click(page.back)
			tests.check(story.shell.settings_page.settings_sections.is_visible_in_tree() and story.connections == 0 and story.disconnections == 0, "Browsing routing never starts or stops VPN")
		)

		await tests.it("shows automatic application without asking the user to reconnect", func() -> void:
			await story.open()
			_present_android()
			story.view.snapshot.state = Constants.ConnectionState.DISCONNECTING
			story.view.routing.settings.revision = 2
			story.view.routing.applied_revision = 1
			story.view.routing.pending = true
			story.shell.present(story.view)
			await story.click(story.shell.nav_settings)
			await story.click(story.shell.settings_page.section_routing)
			var page: RoutingPage = story.shell.routing_page
			await story.until(func() -> bool: return page.status.visible and page.status.message_label.text == "Применяем изменения…", "A longer automatic restart shows progress")
			tests.check(story.fits(page.ip_route_toggle), "The IP preset stays reachable during automatic restart")
			tests.check(story.connections == 0 and story.disconnections == 0, "Opening the pending page does not send duplicate connection commands")
			await story.capture("routing-applying")
		)

		await tests.it("keeps an automatic apply failure visible without claiming VPN is connected", func() -> void:
			await story.open()
			_present_android()
			story.view.snapshot.state = Constants.ConnectionState.ERROR
			story.view.snapshot.last_error = VpnError.from_wire({"code": 503})
			story.shell.present(story.view)
			await story.click(story.shell.nav_settings)
			await story.click(story.shell.settings_page.section_routing)
			tests.check(story.shell.routing_page.status.message_label.text == "VPN не подключён. Проверьте, работает ли интернет без VPN. Не подключайтесь снова, пока сеть не восстановится.", "A failed replacement remains visible on the routing page instead of silently appearing applied")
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
			tests.check(not page.status.visible and not story.shell.notice_overlay.alert.visible and page.preset_toggle.button_pressed and page.preset_toggle.disabled, "A routine service check retains the selected routes without claiming the service is down")
			story.view.sync_message = "VPN-служба не ответила на запрос состояния."
			story.shell.present(story.view)
			await story.frames()
			tests.check(page.status.visible and page.status.message_label.text == story.view.sync_message and page.status.message_label.accessibility_name.begins_with("Предупреждение:"), "A failed service probe remains visible on the routing page")
			story.view.synchronized = true
			story.view.sync_message = ""
			story.shell.present(story.view)
			await story.frames()
			tests.check(not page.status.visible and not page.preset_toggle.disabled, "Fresh backend confirmation removes the warning and restores routing edits")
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
