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
	await tests.describe("Navigation and appearance", func() -> void:
		await tests.it("offers profile import on first launch and cancels without changing connection state", func() -> void:
			await story.open(Vector2i(390, 844), 0)
			tests.check(story.shell.power.text == "Добавить профиль" and story.shell.status_label.text == "Добавьте профиль", "An empty store offers import, not a fictional server or connection")
			await story.click(story.shell.power)
			tests.check(story.shell.dialog_manager.is_open, "The primary action opens profile import")
			await story.click(story.shell.dialog_manager.current_dialog.get_node("%Cancel") as Button)
			tests.check(not story.shell.dialog_manager.is_open and story.shell.power.text == "Добавить профиль" and story.connections == 0, "Cancel returns to the unchanged empty Home page")
		)

		await tests.it("opens every phone section from Settings and returns Home", func() -> void:
			await story.open()
			var shell: AppView = story.shell
			var navigation: BottomNavigation = shell.bottom_navigation
			await story.click(navigation.settings_button)
			tests.check(shell.settings_sections.is_visible_in_tree() and not shell.theme_picker.is_visible_in_tree(), "Settings show section links, not an inline theme form")
			var links: Array[Button] = [shell.section_appearance, shell.section_profiles, shell.section_logs, shell.section_about]
			var contents: Array[Control] = [shell.theme_picker, shell.profiles_import, shell.log_search, shell.about_version]
			for index: int in links.size():
				await story.click(links[index])
				if links[index] == shell.section_logs:
					var bar: VScrollBar = shell.page_scroll.get_v_scroll_bar()
					tests.check(shell.log_text.is_visible_in_tree() and shell.log_follow.button_pressed and absf(bar.value - (bar.max_value - bar.page)) <= 1.0 and navigation.settings_button.button_pressed, "The journal opens at the latest records with following enabled while Settings stays active")
				else:
					tests.check(story.fits(contents[index]) and navigation.settings_button.button_pressed, "The chosen section is readable while Settings stays active")
				if links[index] == shell.section_about:
					tests.check(shell.about_version.text == "Версия " + str(ProjectSettings.get_setting("application/config/version")), "About shows the current application version")
					await story.capture("about")
				if links[index] == shell.section_appearance:
					await story.click(shell.appearance_back)
					tests.check(shell.settings_sections.is_visible_in_tree(), "Appearance returns to the section list")
				else:
					await story.click(navigation.settings_button)
			await story.capture("settings")
			await story.click(navigation.home_button)
			tests.check(shell.mascot.is_visible_in_tree() and navigation.home_button.button_pressed and not navigation.settings_button.button_pressed, "Home restores the frog and exactly one active tab")
		)

		await tests.it("changes theme from its section without reconnecting or losing the selected profile", func() -> void:
			await story.open(Vector2i(1280, 800))
			await story.click(story.shell.nav_settings)
			await story.click(story.shell.section_appearance)
			await story.choose(story.shell.theme_picker, 1)
			tests.check(story.shell.theme_picker.get_item_text(story.shell.theme_picker.selected) == "Светлая" and story.shell.title_label.get_theme_color("font_color").get_luminance() < 0.3, "Choosing Light immediately gives the application dark text for a light background")
			await story.capture("appearance-light")
			await story.choose(story.shell.theme_picker, 2)
			tests.check(story.shell.theme_picker.get_item_text(story.shell.theme_picker.selected) == "Тёмная" and story.shell.title_label.get_theme_color("font_color").get_luminance() > 0.6, "Choosing Dark restores light readable text")
			await story.capture("appearance-dark")
			await story.click(story.shell.nav_home)
			await story.click(story.shell.add_button)
			var name_field: LineEdit = story.shell.dialog_manager.current_dialog.get_node("%ProfileName") as LineEdit
			tests.check(story.fits(name_field) and name_field.get_theme_color("font_color").get_luminance() > 0.6, "Subsequent dialogs remain readable in the chosen dark theme")
			await story.key(KEY_ESCAPE)
			tests.check(not story.shell.dialog_manager.is_open and story.shell.picker.get_item_text(story.shell.picker.selected) == "Тестовый профиль 1" and story.connections == 0, "Theme changes and dialog navigation preserve the profile without requesting VPN")
		)
	)
	await tests.finish()
