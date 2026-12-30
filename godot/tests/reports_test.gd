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
		await tests.it("User opts in to reports and can revoke consent in Settings", func() -> void:
			if not await story.open(Vector2i(390, 844)):
				return
			await story.click(story.shell.nav_settings)
			await story.click(story.shell.settings_page.section_reports)
			if not tests.check(story.shell.reports_page != null and not story.shell.dialog_manager.is_open and story.shell.page_title.text == "Отчёты об ошибках", "Error reports opens as a settings page"):
				return
			var toggle: KitSwitch = story.shell.reports_page.reports
			var page: ErrorReportsPage = story.shell.reports_page
			tests.check(page.pending.is_visible_in_tree() and page.pending.text == "0" and page.delivered.text == "0", "A fresh store has no reports")
			tests.check(not toggle.button_pressed, "Sending starts disabled")
			await story.capture("reports-phone")
			await story.click(toggle)
			tests.check(toggle.button_pressed, "User can opt in")
			await story.click(story.shell.back)
			await story.click(story.shell.settings_page.section_reports)
			tests.check(story.shell.reports_page.reports.button_pressed, "The saved choice stays on")
			await story.click(story.shell.reports_page.reports)
			tests.check(not toggle.button_pressed, "Turning reports off immediately updates preferences")
			await story.click(story.shell.back)
			await story.click(story.shell.settings_page.section_reports)
			tests.check(not story.shell.reports_page.reports.button_pressed, "The saved choice stays off")
		)
	)
	await tests.finish()
