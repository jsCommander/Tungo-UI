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
		await tests.it("User finds an earlier VPN session by full ID despite identical short labels", func() -> void:
			story.data.session({"id": "abcdefgh12345678"})
			story.data.log_entry({"session_id": "abcdefgh12345678", "message": "First session"})
			story.data.log_entry({"session_id": "abcdefgh87654321", "message": "Second session"})
			if not await story.open(Vector2i(1280, 800)):
				return
			await story.click(story.shell.nav_logs)
			var screen: JournalScreen = story.shell.journal_screen
			var logs: RichTextLabel = screen.log_text
			await story.click(screen.log_filters_button)
			var dialog: BaseDialog = story.shell.dialog_manager.current_dialog
			var filters: JournalFilterGroup = dialog.get_node("%Filters") as JournalFilterGroup
			var period: KitSelect = filters.period_field.select
			await story.choose(period, period.get_item_index(Constants.JournalExportPeriod.ALL))
			await story.click(dialog.get_node("%Apply") as Button)
			if not await story.until(func() -> bool: return logs.get_parsed_text().count("session abcdefgh") == 2, "Both previous sessions share the visible prefix"):
				return
			await story.type_text(screen.log_search, "abcdefgh12345678")
			await story.until(func() -> bool: return logs.get_parsed_text().contains("First session") and not logs.get_parsed_text().contains("Second session"), "The full ID selects only the matching record")
			await story.click(screen.log_filters_button)
			await story.key(KEY_ESCAPE)
			await story.click(story.shell.nav_home)
			await story.click(story.shell.nav_logs)
			tests.check(screen.log_search.text == "abcdefgh12345678" and logs.get_parsed_text().contains("First session"), "Returning keeps the search and selected period")
		)
	)
	await tests.finish()
