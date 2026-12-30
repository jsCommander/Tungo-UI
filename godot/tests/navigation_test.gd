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
		await tests.it("User switches servers and keeps the selected profile after changing appearance and sound", func() -> void:
			story.data.profile({"name": "Дом"})
			story.data.profile({"name": "Работа", "protocol": "udp"})
			story.data.settings({"theme_mode": "light"})
			if not await story.open(Vector2i(320, 480)):
				return
			var shell: AppView = story.shell
			var selector: KitSelect = shell.home.profile
			await story.choose(selector, 1)
			tests.check(selector.text == "Работа" and selector.accessibility_description == "UDP", "Home identifies the selected server")
			story.resize(Vector2i(1280, 800))
			await story.frames()
			await story.click(shell.nav_settings)
			await story.click(shell.settings_page.section_appearance)
			await story.choose(shell.appearance_page.theme_picker, 2)
			await story.choose(shell.appearance_page.scale_picker, 1)
			await story.click(shell.back)
			await story.click(shell.settings_page.section_sound)
			await story.click(shell.sound_page.sfx_toggle)
			await story.click(shell.back)
			await story.click(shell.settings_page.section_sound)
			tests.check(not shell.sound_page.sfx_toggle.button_pressed, "Sound stays muted after leaving the page")
			await story.click(shell.back)
			await story.click(shell.settings_page.section_appearance)
			tests.check(shell.appearance_page.theme_picker.selected == 2 and shell.appearance_page.scale_picker.text == "125 %", "The chosen theme and scale remain selected")
			await story.click(shell.nav_home)
			tests.check(shell.home.profile.text == "Работа" and shell.home.power.text == "Подключить", "The selected server remains available after changing preferences")
			await story.capture("classic-dark")
		)
	)
	await tests.finish()
