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
		await tests.it("User corrects an import, avoids a duplicate, edits the profile and confirms deletion", func() -> void:
			var wss: int = story.data.import_file()
			var udp: int = story.data.import_file({"protocol": "udp"})
			if not await story.open(Vector2i(1280, 800)):
				return
			await story.click(story.shell.nav_profiles)
			await story.click(story.shell.profiles_import)
			var dialog: BaseDialog = story.shell.dialog_manager.current_dialog
			await story.type_text(dialog.get_node("%ProfileName") as LineEdit, "Тестовый профиль")
			await story.click(dialog.get_node("%Manual") as Button)
			var content: TextEdit = dialog.get_node("%Content") as TextEdit
			await story.type_text(content, "invalid-profile-do-not-echo")
			await story.click(dialog.get_node("%Import") as Button)
			var error: RichTextLabel = dialog.get_node("%Error") as RichTextLabel
			await story.until(func() -> bool: return error.is_visible_in_tree() and not error.text.is_empty(), "Invalid import shows guidance")
			tests.check(content.is_visible_in_tree() and error.is_visible_in_tree() and not error.text.is_empty() and not error.text.contains("do-not-echo"), "Invalid input stays editable and reports an error without exposing its contents")
			await story.type_text(content, story.import_content(wss), true)
			await story.click(dialog.get_node("%Import") as Button)
			if not await story.until(func() -> bool: return not story.shell.dialog_manager.is_open, "Import closes after the service accepts the profile"):
				return
			await story.click(story.shell.nav_home)
			await story.until(func() -> bool: return story.shell.home.power.text == "Подключить", "Home offers the imported profile")
			tests.check(story.shell.home.profile.get_item_text(0) == "Тестовый профиль" and story.shell.home.power.text == "Подключить", "Home shows the imported profile and offers connection")

			await story.click(story.shell.home.add_profile)
			dialog = story.shell.dialog_manager.current_dialog
			await story.type_text(dialog.get_node("%ProfileName") as LineEdit, "Second name")
			await story.click(dialog.get_node("%Manual") as Button)
			await story.type_text(dialog.get_node("%Content") as TextEdit, story.import_content(wss))
			error = dialog.get_node("%Error") as RichTextLabel
			await story.click(dialog.get_node("%Import") as Button)
			if not await story.until(func() -> bool: return is_instance_valid(error) and error.is_visible_in_tree() and error.text.contains("Такой профиль уже есть"), "Duplicate input shows a useful explanation"):
				return
			await story.click(dialog.get_node("%Cancel") as Button)
			tests.check(story.shell.home.profile.item_count == 1 and story.shell.home.profile.text == "Тестовый профиль", "Cancelling leaves just the original profile")

			await story.click(story.shell.nav_profiles)
			var row: ProfileRow = story.shell.profiles_page.profile_rows.get_child(0) as ProfileRow
			tests.check(row.transport_badge.accessibility_name == "WSS", "The imported profile identifies its WSS transport")
			await story.click(row.edit_button)
			dialog = story.shell.dialog_manager.current_dialog
			await story.capture("profiles-edit-desktop")
			var name_field: LineEdit = dialog.get_node("%ProfileName") as LineEdit
			tests.check(name_field.text == "Тестовый профиль", "The edit dialog opens with the current name")
			await story.type_text(name_field, "Рабочий профиль", true)
			await story.click(dialog.get_node("%Manual") as Button)
			await story.type_text(dialog.get_node("%Content") as TextEdit, story.import_content(udp))
			await story.click(dialog.get_node("%Import") as Button)
			if not await story.until(func() -> bool: return not story.shell.dialog_manager.is_open and (story.shell.profiles_page.profile_rows.get_child(0) as ProfileRow).title_label.text == "Рабочий профиль", "The renamed profile is confirmed by the service and updates Home"):
				return
			row = story.shell.profiles_page.profile_rows.get_child(0) as ProfileRow
			tests.check(row.title_label.text == "Рабочий профиль" and row.endpoint_label.text == "udp://example.invalid:9090" and row.transport_badge.accessibility_name == "UDP", "The list shows the confirmed name, UDP endpoint and transport badge")
			await story.click(story.shell.nav_home)
			tests.check(story.shell.home.profile.text == "Рабочий профиль", "Home shows the renamed profile")

			await story.click(story.shell.nav_profiles)
			row = story.shell.profiles_page.profile_rows.get_child(0) as ProfileRow
			await story.click(row.delete_button)
			var title: Label = story.shell.dialog_manager.current_dialog.get_node("%Title") as Label
			tests.check(title.is_visible_in_tree() and title.text == "Удалить профиль «Рабочий профиль»?", "Confirmation identifies the renamed profile")
			await story.capture("delete-profile")
			tests.check(story.shell.dialog_manager.is_open, "Requesting deletion first shows a confirmation action")
			await story.click(story.shell.dialog_manager.current_dialog.get_node("%Cancel") as Button)
			tests.check(story.can_press_center(row.edit_button) and not story.shell.dialog_manager.is_open, "Cancel preserves the profile on screen")
			await story.click(row.delete_button)
			await story.click(story.shell.dialog_manager.current_dialog.get_node("%Confirm") as Button)
			await story.until(func() -> bool: return story.shell.profiles_page.profiles_empty.is_visible_in_tree(), "Confirmed deletion restores the empty profile list")
			await story.click(story.shell.nav_home)
			tests.check(story.shell.home.power.text == "Добавить профиль" and story.shell.home.profile.disabled and story.shell.home.add_profile.is_visible_in_tree(), "Deleting the last profile keeps the import action and disables selection")
		)
	)
	await tests.finish()
