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
		await tests.it("User scrolls the import form on a small phone and cancels without adding a profile", func() -> void:
			story.touch_mode()
			if not await story.open(Vector2i(320, 480)):
				return
			var home: HomePage = story.shell.home
			tests.check(home.power.text == "Добавить профиль" and home.profile.disabled, "First launch offers import")
			await story.swipe(home.power.get_global_rect().get_center())
			tests.check(not story.shell.dialog_manager.is_open, "Swiping over the action does not open import")
			await story.swipe(story.shell.page_scroll.get_global_rect().get_center(), 180.0)
			await story.tap(home.power)
			var dialog: BaseDialog = story.shell.dialog_manager.current_dialog
			var manual: Button = dialog.get_node("%Manual") as Button
			await story.tap(manual)
			await story.swipe(manual.get_global_rect().get_center(), -96.0, true)
			var cancel: Button = dialog.get_node("%Cancel") as Button
			if not await story.until(func() -> bool: return story.can_press_center(cancel), "The fling brings the import actions into reach"):
				return
			await story.tap(cancel)
			tests.check(not story.shell.dialog_manager.is_open and home.power.text == "Добавить профиль" and home.profile.disabled, "Cancel returns to an empty Home screen")
		)
	)
	await tests.finish()
