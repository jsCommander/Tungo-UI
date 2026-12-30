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
		await tests.it("User checks for updates and sees where to get the release", func() -> void:
			if not await story.open(Vector2i(390, 844)):
				return
			await story.click(story.shell.nav_settings)
			await story.click(story.shell.settings_page.section_update)
			var page: UpdatePage = story.shell.update_page
			tests.check(page.version_label.text == "Текущая версия " + Constants.VERSION and page.check.is_visible_in_tree(), "User sees the installed version and Check action")
			if not await story.until(func() -> bool: return not page.check.disabled, "Check is available after startup", 22.0):
				return
			await story.click(page.check)
			await story.until(func() -> bool: return not page.check.disabled and page.status.text == "Доступная версия: на GitHub", "Manual check offers the release page when automatic updates are disabled", 22.0)
			tests.check(page.install.is_visible_in_tree() and page.install.text == "Открыть GitHub", "The action describes the external destination")
			await story.capture("updates-phone")
		)
	)
	await tests.finish()
