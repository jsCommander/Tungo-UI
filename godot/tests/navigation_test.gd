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
			tests.check(story.shell.home.power.text == "Добавить профиль" and story.shell.home.connection_status.text == "Добавьте профиль", "An empty store offers import, not a fictional server or connection")
			await story.click(story.shell.home.power)
			tests.check(story.shell.dialog_manager.is_open, "The primary action opens profile import")
			await story.capture("import-sources")
			await story.click(story.shell.dialog_manager.current_dialog.get_node("%Cancel") as Button)
			tests.check(not story.shell.dialog_manager.is_open and story.shell.home.power.text == "Добавить профиль" and story.connections == 0, "Cancel returns to the unchanged empty Home page")
		)

		await tests.it("opens every phone section from Settings and returns Home", func() -> void:
			await story.open(Vector2i(390, 844), 3)
			var shell: AppView = story.shell
			var transports: Array[String] = ["wss", "udp", "tcp"]
			var endpoints: Array[String] = ["wss://example.invalid:443/ws", "udp://example.invalid:9090", "tcp://example.invalid:8080"]
			for index: int in transports.size():
				var profile: ProfileInfo = story.view.profiles[index]
				story.view.profiles[index] = ProfileInfo.from_wire({
					"id": profile.id, "name": profile.name, "endpoint": endpoints[index],
					"transport": transports[index],
				})
			shell.present(story.view)
			tests.check(shell.nav_home.icon == preload("res://assets/ui/icons/lucide/house.svg") and shell.nav_settings.icon == preload("res://assets/ui/icons/lucide/settings.svg"), "Both mobile navigation buttons show their section icons")
			await story.capture("home-phone")
			var selector: OptionButton = shell.home.profile
			var popup: PopupMenu = selector.get_popup()
			tests.check(selector.icon == popup.get_item_icon(0) and selector.accessibility_description == "WSS", "Home shows the selected WSS profile badge")
			await story.choose(selector, 1)
			tests.check(selector.icon == popup.get_item_icon(1) and selector.accessibility_description == "UDP", "Changing the selected profile updates the Home badge")
			await story.click(selector)
			tests.check(popup.visible and popup.get_item_icon(0) != null and popup.get_item_icon(1) != null and popup.get_item_icon(2) != null, "The profile menu shows badges for each transport")
			await story.capture("profile-selector-phone")
			popup.hide()
			await story.click(shell.nav_settings)
			tests.check(not shell.home.home_header.is_visible_in_tree(), "The TunGo header only appears on Home")
			tests.check(shell.settings_sections.is_visible_in_tree() and not shell.scale_picker.is_visible_in_tree(), "Settings show section links, not an inline theme form")
			tests.check(shell.section_profiles.global_position.y < shell.section_logs.global_position.y and shell.section_logs.global_position.y < shell.section_appearance.global_position.y and shell.section_routing.global_position.y < shell.section_about.global_position.y, "Phone Settings follow the sidebar order, with About last")
			var links: Array[Button] = [shell.section_appearance, shell.section_profiles, shell.section_logs, shell.section_sound, shell.section_about]
			var contents: Array[Control] = [shell.scale_picker, shell.profiles_import, shell.log_search, shell.sfx_toggle, shell.about_version]
			for index: int in links.size():
				await story.click(links[index])
				if links[index] == shell.section_logs:
					var bar: VScrollBar = shell.log_scroll.get_v_scroll_bar()
					tests.check(shell.log_text.is_visible_in_tree() and shell.log_follow.button_pressed and absf(bar.value - (bar.max_value - bar.page)) <= 1.0 and shell.nav_settings.button_pressed, "The journal opens at the latest records with following enabled while Settings stays active")
				else:
					tests.check(story.fits(contents[index]) and shell.nav_settings.button_pressed, "The chosen section is readable while Settings stays active")
				if links[index] == shell.section_appearance:
					tests.check(shell.theme_field.global_position.y >= shell.scale_field.get_global_rect().end.y, "Phone Appearance shows one selector per row")
				if links[index] == shell.section_sound:
					tests.check(shell.page_title.text == "Звук" and shell.sfx_toggle.button_pressed, "Sound effects start enabled")
					await story.click(shell.sfx_toggle)
					await story.click(shell.back)
					await story.click(shell.section_sound)
					tests.check(not shell.sfx_toggle.button_pressed, "Turning effects off survives leaving and reopening Sound")
					await story.click(shell.sfx_toggle)
					tests.check(shell.sfx_toggle.button_pressed, "Sound effects can be turned back on")
				if links[index] == shell.section_profiles:
					var row: ProfileRow = shell.profile_rows.get_child(0) as ProfileRow
					for profile_index: int in transports.size():
						var profile_row: ProfileRow = shell.profile_rows.get_child(profile_index) as ProfileRow
						tests.check(story.fits(profile_row.transport_badge) and profile_row.transport_badge.accessibility_name == transports[profile_index].to_upper() and profile_row.transport_badge.texture == popup.get_item_icon(profile_index), "Profiles and the selector show the same readable transport badge")
					tests.check(story.fits(shell.back) and story.fits(row.edit_button) and story.fits(row.delete_button) and shell.profiles_import.position.x > shell.page_title.position.x, "Profiles show a reachable back arrow, header add button and row actions")
					tests.check(shell.profiles_import.icon == shell.home.add_profile.icon and shell.profiles_import.icon != null and shell.profiles_import.size == shell.home.add_profile.size, "The Profiles plus has the same appearance and dimensions as on Home")
					await story.capture("profiles-phone")
					story.resize(Vector2i(1040, 700))
					await story.frames()
					tests.check(shell.nav_profiles.icon == preload("res://assets/ui/icons/lucide/files.svg") and shell.nav_logs.icon == preload("res://assets/ui/icons/lucide/scroll-text.svg") and shell.nav_profiles.button_pressed, "The sidebar shows distinct profile and log icons and marks the active section")
					await story.capture("profiles-desktop")
					story.resize(Vector2i(320, 480))
					await story.frames()
					tests.check(story.fits(shell.profiles_import) and story.fits(row.transport_badge) and story.fits(row.edit_button) and story.fits(row.delete_button), "Profile management and the transport badge fit on a 320×480 phone")
					story.resize(Vector2i(390, 844))
					await story.frames()
				if links[index] == shell.section_about:
					tests.check(shell.about_version.text == "Версия " + str(ProjectSettings.get_setting("application/config/version")), "About shows the current application version")
					await story.capture("about")
				if links[index] in [shell.section_appearance, shell.section_profiles, shell.section_logs, shell.section_sound]:
					await story.click(shell.back)
					tests.check(shell.settings_sections.is_visible_in_tree() and not shell.profiles_import.is_visible_in_tree(), "The back arrow returns to Settings and hides the profile action")
				else:
					await story.click(shell.nav_settings)
			await story.capture("settings")
			await story.click(shell.nav_home)
			tests.check(shell.home.home_header.is_visible_in_tree() and shell.home.home_version.text == Constants.VERSION, "Home shows the TunGo header and release version")
			tests.check(shell.home.scope.mascot.is_visible_in_tree() and shell.nav_home.button_pressed and not shell.nav_settings.button_pressed, "Home restores the frog and exactly one active tab")
		)

		await tests.it("changes theme and display scale without reconnecting or losing the selected profile", func() -> void:
			await story.open(Vector2i(1280, 800))
			await story.click(story.shell.nav_settings)
			await story.click(story.shell.section_appearance)
			tests.check(story.shell.theme_field.global_position.y >= story.shell.scale_field.get_global_rect().end.y, "Desktop Appearance shows one selector per row")
			await story.choose(story.shell.scale_picker, 1)
			tests.check(story.shell.scale_picker.get_item_text(story.shell.scale_picker.selected) == "125 %", "The interface supports a larger display scale")
			await story.choose(story.shell.scale_picker, 0)
			var captions: Array[Label] = [story.shell.scale_field.label, story.shell.theme_field.label]
			await story.choose(story.shell.theme_picker, 1)
			var light: Color = story.shell.background.color
			for caption: Label in captions:
				tests.check(story.fits(caption) and caption.get_theme_color("font_color") == story.shell.page_title.get_theme_color("font_color"), "Field labels use the heading color in the light theme")
			await story.choose(story.shell.theme_picker, 2)
			tests.check(story.shell.background.color.get_luminance() < light.get_luminance(), "Choosing a dark theme changes the visible panel")
			for caption: Label in captions:
				tests.check(story.fits(caption) and caption.get_theme_color("font_color") == story.shell.page_title.get_theme_color("font_color"), "Field labels use the heading color in the dark theme")
			await story.click(story.shell.nav_home)
			await story.capture("classic-dark")
			await story.click(story.shell.home.add_profile)
			var name_field: LineEdit = story.shell.dialog_manager.current_dialog.get_node("%ProfileName") as LineEdit
			tests.check(story.fits(name_field), "The import form uses the application theme and remains reachable")
			await story.key(KEY_ESCAPE)
			tests.check(not story.shell.dialog_manager.is_open and story.shell.home.profile.get_item_text(story.shell.home.profile.selected) == "Тестовый профиль 1" and story.connections == 0, "Changing appearance preserves the profile without requesting VPN")
		)
	)
	await tests.finish()
