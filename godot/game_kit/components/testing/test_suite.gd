class_name TestSuite extends Node

class ErrorLog extends Logger:
	# --- State ---

	var _messages: Array[String] = []
	var _mutex: Mutex = Mutex.new()

	# --- Lifecycle ---

	func _log_error(_function: String, file: String, line: int, code: String,
			rationale: String, _editor_notify: bool, _error_type: int,
			_script_backtraces: Array[ScriptBacktrace]) -> void:
		_mutex.lock()
		_messages.append("%s:%d: %s" % [file, line, rationale if not rationale.is_empty() else code])
		_mutex.unlock()

	# --- Public ---

	func take_messages() -> Array[String]:
		_mutex.lock()
		var messages: Array[String] = _messages
		_messages = []
		_mutex.unlock()
		return messages

# --- Exports ---

@export var timeout_seconds: float = 45.0
@export var suite_name: String = ""

# --- State ---

var safe: bool = false
var assertions: int = 0
var failures: int = 0
var tests: int = 0
var failed_tests: int = 0
var before_each: Callable
var after_each: Callable
var before_finish: Callable
var _groups: Array[String] = []
var _filter: String = ""
var _list_only: bool = false
var _listed: int = 0
var _case: String = ""
var _case_assertions: int = 0
var _case_failures: int = 0
var _started: bool = false
var _finishing: bool = false
var _error_log: ErrorLog

# --- Lifecycle ---

func _ready() -> void:
	safe = OS.get_cmdline_user_args().has("--test-profile")
	if not safe:
		printerr("Tests require -- --test-profile; refusing an unsafe launch.")
		get_tree().quit(2)
		return
	_error_log = ErrorLog.new()
	OS.add_logger(_error_log)
	for argument: String in OS.get_cmdline_user_args():
		if argument.begins_with("--test="):
			_filter = argument.trim_prefix("--test=")
		elif argument == "--list-tests":
			_list_only = true


func _exit_tree() -> void:
	if _error_log != null:
		OS.remove_logger(_error_log)

# --- Handlers ---

func _on_timeout() -> void:
	if _finishing:
		return
	check(false, "Suite exceeded its real-time deadline")
	finish()

# --- Public ---

func describe(description: String, body: Callable) -> void:
	assert(_case.is_empty(), "describe() cannot be declared inside an it() body.")
	if not _started:
		_started = true
		if suite_name.is_empty():
			suite_name = str(get_parent().name)
		print("SCENARIO " + suite_name)
		get_tree().create_timer(timeout_seconds, true, false, true).timeout.connect(_on_timeout)
	_groups.append(description)
	print("DESCRIBE " + " > ".join(_groups))
	await body.call()
	_groups.pop_back()


func it(description: String, body: Callable) -> void:
	assert(not _groups.is_empty(), "Call describe() before declaring an it() test.")
	assert(_case.is_empty(), "An it() body cannot declare another test: " + description)
	var full_name: String = " > ".join(_groups) + " > " + description
	if not _filter.is_empty() and _filter != full_name:
		return
	if _list_only:
		_listed += 1
		print("TEST " + full_name)
		return
	_case = full_name
	_case_assertions = assertions
	_case_failures = failures
	print("RUN " + full_name)
	if before_each.is_valid():
		await before_each.call()
	_record_engine_errors()
	var body_assertions: int = assertions
	await body.call()
	if _finishing:
		return
	_record_engine_errors()
	if assertions == body_assertions:
		check(false, "Test body made no assertions")
	if after_each.is_valid():
		await after_each.call()
	_record_engine_errors()
	_report_case()


func check(condition: bool, description: String) -> bool:
	assertions += 1
	if not condition:
		failures += 1
		printerr("FAIL [%s]: %s" % [_case, description])
	return condition


func finish() -> void:
	if _finishing:
		return
	_finishing = true
	_record_engine_errors()
	if _case.is_empty() and ((_list_only and _listed == 0) or (not _list_only and tests == 0)):
		check(false, "No tests matched" + (": " + _filter if not _filter.is_empty() else ""))
	if not _case.is_empty():
		if after_each.is_valid():
			await after_each.call()
		_record_engine_errors()
		_report_case()
	if before_finish.is_valid():
		await before_finish.call()
	_record_engine_errors()
	if _list_only:
		print("LIST %s: %d tests" % [suite_name, _listed])
	else:
		print("%s %s: %d tests, %d failed; %d assertions, %d failures" % [
			"PASS" if failures == 0 else "FAIL", suite_name, tests, failed_tests, assertions, failures])
	get_tree().quit(0 if failures == 0 else 1)

# --- Private ---

func _record_engine_errors() -> void:
	for message: String in _error_log.take_messages():
		check(false, "Engine diagnostic: " + message)


func _report_case() -> void:
	var failed: bool = failures > _case_failures
	tests += 1
	failed_tests += int(failed)
	print("%s %s (%d assertions)" % ["FAIL" if failed else "PASS", _case, assertions - _case_assertions])
	_case = ""
