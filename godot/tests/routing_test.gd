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
		await tests.it("opens the enabled Russian default and chooses personal apps from the installed catalogue", func() -> void:
			_prepare_catalog()
			await story.open()
			_present_android()
			await story.click(story.shell.nav_settings)
			await story.click(story.shell.section_routing)
			var page: RoutingPage = story.shell.routing_page
			tests.check(story.fits(page.preset_toggle) and page.preset_toggle.button_pressed and not page.status.visible, "The Russian default is enabled with one reachable toggle and no idle service report")
			await story.capture("routing-overview")
			await story.click(page.choose_apps)
			tests.check(page.rows.get_child_count() == 3, "Personal selection lists installed user apps, not missing preset entries or hidden system components")
			await story.type_text(page.search, "ru.sberbankmobile")
			var row: RoutingAppRow = page.rows.get_child(0) as RoutingAppRow
			tests.check(not row.bypass.button_pressed and row.note.text == "Также в российском наборе", "An inherited Russian exclusion is not misrepresented as a personal checkbox")
			await story.type_text(page.search, "example.player", true)
			row = page.rows.get_child(0) as RoutingAppRow
			tests.check(page.rows.get_child_count() == 1 and row.app_name.text == "Мой плеер", "Installed personal apps can be found by exact package identifier")
			await story.capture("routing-personal-picker")
			await story.menu_item(page.list_actions, 0)
			await story.type_text(page.search, "system", true)
			row = page.rows.get_child(0) as RoutingAppRow
			tests.check(row.app_name.text == "Системный компонент", "The optional system-app menu exposes installed components")
			await story.click(page.back)
			await story.click(page.back)
			tests.check(story.shell.settings_sections.is_visible_in_tree() and story.connections == 0 and story.disconnections == 0, "Browsing the catalogue never starts or stops VPN")
		)

		await tests.it("shows automatic application without asking the user to reconnect", func() -> void:
			_prepare_catalog()
			await story.open()
			_present_android()
			story.view.snapshot.state = Constants.ConnectionState.DISCONNECTING
			story.view.routing.settings.revision = 2
			story.view.routing.applied_revision = 1
			story.view.routing.pending = true
			story.shell.present(story.view)
			await story.click(story.shell.nav_settings)
			await story.click(story.shell.section_routing)
			var page: RoutingPage = story.shell.routing_page
			tests.check(page.status.message_label.text == "Применяем изменения…" and story.fits(page.choose_apps), "An automatic routing restart is shown as pending, not as already applied or a request for manual action")
			tests.check(story.connections == 0 and story.disconnections == 0, "Opening the pending page does not send duplicate connection commands")
			await story.capture("routing-applying")
		)

		await tests.it("keeps an automatic apply failure visible without claiming VPN is connected", func() -> void:
			await story.open()
			_present_android()
			story.view.snapshot.state = Constants.ConnectionState.ERROR
			story.view.snapshot.last_error = VpnError.from_wire({"code": "cleanup", "message": "Не удалось полностью восстановить сеть."})
			story.shell.present(story.view)
			await story.click(story.shell.nav_settings)
			await story.click(story.shell.section_routing)
			tests.check(story.shell.routing_page.status.message_label.text == "VPN не подключён. Не удалось полностью восстановить сеть.", "A failed replacement remains visible on the routing page instead of silently appearing applied")
		)

		await tests.it("keeps remembered routing quiet while the service is being checked", func() -> void:
			_prepare_catalog()
			await story.open()
			_present_android()
			await story.click(story.shell.nav_settings)
			await story.click(story.shell.section_routing)
			var page: RoutingPage = story.shell.routing_page
			story.view.synchronized = false
			story.view.sync_message = ""
			story.shell.present(story.view)
			await story.frames()
			tests.check(not page.status.visible and not story.shell.alert.visible and page.preset_toggle.button_pressed and page.preset_toggle.disabled, "A routine service check retains the selected routes without claiming the service is down")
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
			await story.click(story.shell.section_routing)
			var page: RoutingPage = story.shell.routing_page
			tests.check(story.fits(page.ip_route_toggle) and page.ip_route_toggle.button_pressed, "Desktop exposes the IP route preset and enables it by default")
			tests.check(not page.preset_toggle.is_visible_in_tree() and not page.choose_apps.is_visible_in_tree(), "Desktop does not show Android-only application controls")
			await story.capture("routing-desktop")
			story.view.routing.settings.ip_route_preset = false
			story.shell.present(story.view)
			await story.frames()
			tests.check(not page.ip_route_toggle.button_pressed, "Desktop displays the confirmed off state")
			await story.capture("routing-desktop-off")
			await story.click(page.back)
			tests.check(story.fits(story.shell.section_appearance) and story.shell.section_about.global_position.y > story.shell.section_routing.global_position.y, "About is last in desktop Settings")
		)

		await tests.it("opens personal checkboxes with touch on a narrow phone", func() -> void:
			_prepare_catalog()
			story.touch_mode()
			await story.open(Vector2i(320, 640))
			_present_android()
			await story.tap(story.shell.nav_settings)
			await story.tap(story.shell.section_routing)
			var page: RoutingPage = story.shell.routing_page
			tests.check(story.fits(page.preset_toggle), "The single Russian toggle fits a narrow phone")
			await story.tap(page.choose_apps)
			if not tests.check(page.list_tools.is_visible_in_tree() and page.rows.get_child_count() > 0, "Touch opens the installed-app checklist"):
				return
			var row: RoutingAppRow = page.rows.get_child(0) as RoutingAppRow
			tests.check(story.fits(page.search) and story.fits(row.bypass), "The installed-app search and checkbox are touch-reachable without horizontal scrolling")
			await story.capture("routing-narrow")
		)
	)
	await tests.finish()


func _prepare_catalog() -> void:
	VpnControl.apps = [
		RoutingApp.from_wire({"package_id": "ru.sberbankmobile", "name": "СберБанк Онлайн", "launchable": true}, true),
		RoutingApp.from_wire({"package_id": "com.example.player", "name": "Мой плеер", "launchable": true}, true),
		RoutingApp.from_wire({"package_id": "com.example.browser", "name": "Браузер", "launchable": true}, true),
		RoutingApp.from_wire({"package_id": "com.example.system", "name": "Системный компонент", "launchable": false, "system": true}, true),
	]
	VpnControl.apps_received = true


func _present_android() -> void:
	story.view.routing.supported = true
	story.view.routing.preset = [
		RoutingApp.from_wire({"package_id": "ru.sberbankmobile", "name": "СберБанк Онлайн", "category": "Банки"}),
		RoutingApp.from_wire({"package_id": "ru.rostel", "name": "Госуслуги", "category": "Государственные сервисы"}),
	]
	story.shell.present(story.view)
