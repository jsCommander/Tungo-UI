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
		await tests.it("User repairs an invalid profile after an upgrade and can connect again", func() -> void:
			story.data.legacy_profile()
			var replacement: int = story.data.import_file()
			if not await story.open(Vector2i(1280, 800)):
				return
			tests.check(story.shell.home.profile.disabled and story.shell.home.power.text == "Добавить профиль", "An invalid profile cannot connect")
			await story.click(story.shell.nav_profiles)
			var row: ProfileRow = story.shell.profiles_page.profile_rows.get_child(0) as ProfileRow
			tests.check(row.status_badge.is_visible_in_tree() and row.status_badge.text == "Недействителен", "The old profile is marked invalid")
			await story.click(row.edit_button)
			var dialog: BaseDialog = story.shell.dialog_manager.current_dialog
			tests.check((dialog.get_node("%ProfileName") as LineEdit).text == "Old profile", "The old name remains editable")
			await story.click(dialog.get_node("%Manual") as Button)
			await story.type_text(dialog.get_node("%Content") as TextEdit, story.import_content(replacement))
			await story.click(dialog.get_node("%Import") as Button)
			if not await story.until(func() -> bool: return not story.shell.dialog_manager.is_open, "Repair succeeds"):
				return
			await story.click(story.shell.nav_home)
			await story.until(func() -> bool: return story.shell.home.profile.text == "Old profile" and story.shell.home.power.text == "Подключить", "The repaired profile can connect")
		)
	)
	await tests.finish()
