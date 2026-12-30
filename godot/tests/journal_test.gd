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
		await tests.it("User filters log sources and searches for the application version", func() -> void:
			if not await story.open(Vector2i(1280, 800)):
				return
			await story.click(story.shell.nav_logs)
			var screen: JournalScreen = story.shell.journal_screen
			var logs: RichTextLabel = screen.log_text
			if not await story.until(func() -> bool: return logs.get_parsed_text().contains("TunGo backend started") and logs.get_parsed_text().contains("Interface opened"), "User sees startup records from both sources"):
				return
			tests.check(logs.get_parsed_text().count("Interface opened") == 1 and logs.get_parsed_text().contains("Interface opened: version=" + Constants.VERSION), "The current launch appears once with its version")
			await story.type_text(screen.log_search, "ui.app")
			await story.until(func() -> bool: return logs.get_parsed_text().contains("source=ui.app") and logs.get_parsed_text().contains("Interface opened") and not logs.get_parsed_text().contains("TunGo backend started"), "Searching by source isolates the application log")
			await story.type_text(screen.log_search, "", true)
			await story.key(KEY_BACKSPACE)
			await story.until(func() -> bool: return logs.get_parsed_text().contains("TunGo backend started"), "Clearing source search restores service logs")
			await story.click(screen.log_filters_button)
			var dialog: BaseDialog = story.shell.dialog_manager.current_dialog
			var filters: JournalFilterGroup = dialog.get_node("%Filters") as JournalFilterGroup
			await story.menu_item(filters.source, 2)
			await story.key(KEY_ESCAPE, filters.source.get_popup())
			await story.click(dialog.get_node("%Apply") as Button)
			await story.until(func() -> bool: return not logs.get_parsed_text().contains("TunGo backend started") and logs.get_parsed_text().contains("Interface opened"), "Excluding SERVICE keeps UI records")
			await story.type_text(screen.log_search, "INTERFACE OPENED")
			await story.until(func() -> bool: return logs.get_parsed_text().contains("Interface opened") and not logs.get_parsed_text().contains("subscription opened"), "Search ignores case")
			await story.click(screen.log_filters_button)
			await story.key(KEY_ESCAPE)
			await story.click(story.shell.nav_home)
			await story.click(story.shell.nav_logs)
			tests.check(screen.log_search.text == "INTERFACE OPENED" and logs.get_parsed_text().contains("Interface opened"), "Cancelling filters and returning keeps the query")
			await story.type_text(screen.log_search, "missing", true)
			await story.until(func() -> bool: return logs.get_parsed_text().is_empty(), "No other entry leaks into the filtered result")
		)
	)
	await tests.finish()
