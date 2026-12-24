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
	await tests.describe("Touch navigation", func() -> void:
		await tests.it("keeps Home on one screen and ignores swipes over controls", func() -> void:
			story.touch_mode()
			await story.open(Vector2i(390, 568))
			var shell: AppView = story.shell
			await story.tap(shell.nav_settings)
			await story.tap(shell.nav_home)
			tests.check(story.fits(shell.home.power), "Returning Home exposes the connection action before scrolling")
			var targets: Array[Control] = [shell.home.visual_cell, shell.home.scope.mascot, shell.home.power]
			var bottom: Vector2 = shell.navigation.global_position
			for target: Control in targets:
				var point: Vector2 = target.get_global_rect().get_center()
				if target == shell.home.visual_cell:
					point = target.global_position + Vector2(6, 40)
				await story.swipe(point)
				tests.check(shell.page_scroll.scroll_vertical == 0 and shell.navigation.global_position == bottom, "A swipe over %s leaves Home and the bottom tabs in place (scroll: %d)" % [target.name, shell.page_scroll.scroll_vertical])
				tests.check(story.pets == 0 and story.connections == 0, "Dragging never pets the frog or requests VPN")
				await story.swipe(shell.page_scroll.get_global_rect().get_center(), 180.0)
			await story.capture("home-after-swipes")
			await story.tap(shell.home.scope.mascot)
			await story.tap(shell.home.power)
			tests.check(story.pets == 1 and story.connections == 1, "Deliberate taps still fire exactly once")
		)

		await tests.it("scrolls the profile list without accidentally opening its editor", func() -> void:
			story.touch_mode()
			await story.open(Vector2i(390, 568), 12)
			await story.tap(story.shell.nav_settings)
			await story.tap(story.shell.settings_page.section_profiles)
			var scroll: ScrollContainer = story.shell.page_scroll
			var row: ProfileRow = story.shell.profiles_page.profile_rows.get_child(1) as ProfileRow
			tests.check(row.global_position.x == 10.0 and row.get_global_rect().end.x == 380.0, "A long profile list keeps equal phone margins while scrollable")
			await story.capture("scrollable-profiles")
			await story.swipe(row.edit_button.get_global_rect().get_center())
			tests.check(scroll.scroll_vertical > 0 and not story.shell.dialog_manager.is_open, "A swipe starting on Edit scrolls without opening the editor")
			for _attempt: int in 6:
				if story.fits(row.edit_button):
					break
				await story.swipe(scroll.get_global_rect().get_center(), -minf(140.0, scroll.size.y * 0.4))
			await story.tap(row.edit_button)
			var dialog: BaseDialog = story.shell.dialog_manager.current_dialog
			tests.check(dialog != null and (dialog.get_node("%ProfileName") as LineEdit).text == row.title_label.text, "A tap opens the intended profile for editing")
		)

		await tests.it("scrolls a long journal with a finger", func() -> void:
			story.touch_mode()
			await story.open(Vector2i(390, 568))
			for index: int in 100:
				story.journal_entries.append(JournalEntry.from_wire({"time": "00:00", "level": "info", "source": "SERVICE", "message": "Synthetic log entry %d" % index}))
			story.present_journal()
			await story.tap(story.shell.nav_settings)
			await story.tap(story.shell.settings_page.section_logs)
			var end_position: int = story.shell.journal_screen.log_scroll.scroll_vertical
			await story.swipe(story.shell.journal_screen.log_scroll.get_global_rect().get_center(), 180.0)
			var reading_position: int = story.shell.journal_screen.log_scroll.scroll_vertical
			tests.check(reading_position < end_position and not story.shell.journal_screen.log_follow.button_pressed, "A finger scroll reaches older records and disables auto-follow (end: %d, reading: %d, follow: %s)" % [end_position, reading_position, story.shell.journal_screen.log_follow.button_pressed])
			story.journal_entries.append(JournalEntry.from_wire({"time": "00:01", "level": "info", "source": "SERVICE", "message": "Later backend entry"}))
			story.present_journal()
			await story.frames()
			tests.check(story.shell.journal_screen.log_scroll.scroll_vertical == reading_position and story.shell.journal_screen.log_text.get_parsed_text().contains("Later backend entry"), "Incoming records stay live without moving a manually scrolled reader (before: %d, after: %d)" % [reading_position, story.shell.journal_screen.log_scroll.scroll_vertical])
			await story.capture("journal-scrolled")
		)

		await tests.it("reaches import actions on a small phone and cancels without importing", func() -> void:
			story.touch_mode()
			await story.open(Vector2i(320, 480))
			await story.tap(story.shell.home.add_profile)
			var dialog: BaseDialog = story.shell.dialog_manager.current_dialog
			var manual: Button = dialog.get_node("%Manual") as Button
			await story.tap(manual)
			var column: VBoxContainer = dialog.get_node("%Column") as VBoxContainer
			var scroll: ScrollContainer = column.get_parent() as ScrollContainer
			await story.swipe(manual.get_global_rect().get_center(), -96.0, true)
			tests.check(scroll.scroll_vertical > 0, "The expanded form scrolls instead of trapping touch input")
			var cancel: Button = dialog.get_node("%Cancel") as Button
			if not await story.until(func() -> bool: return story.fits(cancel), "The fling brings the import actions into reach"):
				return
			await story.tap(cancel)
			tests.check(not story.shell.dialog_manager.is_open and story.shell.home.profile.get_item_text(story.shell.home.profile.selected) == "Тестовый профиль 1" and story.connections == 0, "Cancel closes the form without changing the displayed profile or VPN")
		)
	)
	await tests.finish()
