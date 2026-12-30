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
		await tests.it("User retries a refused connection without seeing a false connected status", func() -> void:
			story.data.profile()
			if not await story.open(Vector2i(390, 844)):
				return
			var home: HomePage = story.shell.home
			var alert: AppAlert = story.shell.notice_overlay.alert
			await story.click(home.power)
			if not await story.until(func() -> bool: return alert.visible and home.hero_status.text == "249_test_profile", "The isolated service refuses a real tunnel"):
				return
			tests.check(not alert.message_label.text.is_empty() and not alert.code_label.visible and home.power.text == "Подключить" and home.connection_status.text == "Не подключено", "Guidance stays separate from the error identifier")
			await story.capture("connection-error")
			if DisplayServer.has_feature(DisplayServer.FEATURE_CLIPBOARD):
				var saved: String = DisplayServer.clipboard_get()
				await story.click(home.hero_status)
				await story.key(KEY_A, null, true)
				await story.key(KEY_C, null, true)
				tests.check(DisplayServer.clipboard_get() == "249_test_profile", "User can copy the error identifier")
				DisplayServer.clipboard_set(saved)
			await story.click(alert.dismiss)
			tests.check(not alert.visible and home.hero_status.text == "249_test_profile", "Dismiss keeps the reason above Connect")
			await story.click(home.power)
			await story.until(func() -> bool: return alert.visible and home.power.text == "Подключить", "Retry shows the service refusal again")
		)
	)
	await tests.finish()
