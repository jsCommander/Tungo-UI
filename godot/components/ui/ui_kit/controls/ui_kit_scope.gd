class_name KitScope extends Control

# --- Constants ---

const RX_COLOR: Color = Color("8bddff")
const TX_COLOR: Color = Color("f5cf68")
const RX_SAMPLES: Array[float] = [0.30, 0.36, 0.58, 0.44, 0.74, 0.88, 0.56, 0.34, 0.55, 0.27, 0.44, 0.81, 0.49, 0.68, 0.35, 0.62, 0.88, 0.47, 0.65, 0.31]
const TX_SAMPLES: Array[float] = [0.22, 0.37, 0.27, 0.46, 0.32, 0.64, 0.58, 0.41, 0.29, 0.44, 0.54, 0.30, 0.48, 0.35, 0.74, 0.53, 0.30, 0.39, 0.59, 0.33]

# --- Exports ---

@export var glass_display: bool = true

# --- @onready ---

@onready var mascot: FrogMascot = %Mascot

# --- State ---

var _bezel: StyleBoxFlat = StyleBoxFlat.new()
var _glass: StyleBoxFlat = StyleBoxFlat.new()
var _live: bool = false
var _scan: float = 0.0
var _shift: float = 0.0
var _frog_fill: float = 0.66
var animate_demo_trace: bool = false
var _rx: Array[float] = []
var _tx: Array[float] = []
var _last_sample: float = -1.0

# --- Lifecycle ---

func _ready() -> void:
	_bezel.bg_color = Color("3b4141")
	_bezel.border_color = Color("677577")
	_bezel.set_border_width_all(2)
	_bezel.set_corner_radius_all(13)
	_glass.bg_color = Color("0d283d")
	_glass.border_color = Color("171e22")
	_glass.set_border_width_all(2)
	_glass.set_corner_radius_all(10)
	resized.connect(_on_resized)
	_on_resized()


func _process(delta: float) -> void:
	if not _live or not glass_display or not is_visible_in_tree():
		return
	_scan = fposmod(_scan + delta / 4.7, 1.0)
	_shift = fposmod(_shift + delta * 2.4, RX_SAMPLES.size())
	queue_redraw()


func _draw() -> void:
	if not glass_display:
		return
	draw_style_box(_bezel, Rect2(Vector2.ZERO, size))
	draw_style_box(_glass, Rect2(Vector2(6, 6), size - Vector2(12, 12)))
	var area: Rect2 = Rect2(Vector2(13, 13), size - Vector2(26, 26))
	if area.size.x <= 0 or area.size.y <= 0:
		return
	for index: int in range(9):
		var delta: Vector2 = area.size * (float(index) / 8.0)
		var color: Color = Color("2c5269") if index == 4 else Color("204157")
		draw_line(area.position + Vector2(delta.x, 0), Vector2(area.position.x + delta.x, area.end.y), color)
		draw_line(area.position + Vector2(0, delta.y), Vector2(area.end.x, area.position.y + delta.y), color)
	if _live:
		var x: float = lerpf(area.position.x, area.end.x, _scan)
		draw_line(Vector2(x, area.position.y), Vector2(x, area.end.y), Color(0.44, 0.78, 1.0, 0.22), 2)
	_draw_trace(area, RX_SAMPLES if animate_demo_trace else _rx, 0.59, 0.44, RX_COLOR)
	_draw_trace(area, TX_SAMPLES if animate_demo_trace else _tx, 0.81, 0.33, TX_COLOR)


# --- Handlers ---

func _on_resized() -> void:
	var height: float = size.y * _frog_fill
	if not glass_display:
		height = minf(height, minf(Constants.MASCOT_MAX_HEIGHT, size.x * 416.0 / 512.0))
	mascot.size = Vector2(height * 512.0 / 416.0, height)
	mascot.position = Vector2((size.x - mascot.size.x) / 2.0, (size.y - height) * (0.60 if glass_display else 0.5))
	queue_redraw()


# --- Public ---

func set_frog_size(fill: float) -> void:
	_frog_fill = fill
	_on_resized()


func present(state: Constants.ConnectionState, loading: bool = false) -> void:
	_live = state == Constants.ConnectionState.CONNECTED and not loading
	mascot.present(state, loading)
	queue_redraw()


func present_traffic(stats: ConnectionStats) -> void:
	if stats == null:
		_rx.clear()
		_tx.clear()
		_last_sample = -1.0
	elif stats.elapsed_seconds != _last_sample:
		_last_sample = stats.elapsed_seconds
		_rx.append(_scale_rate(stats.rx_bytes_per_second))
		_tx.append(_scale_rate(stats.tx_bytes_per_second))
		if _rx.size() > RX_SAMPLES.size():
			_rx.pop_front()
			_tx.pop_front()
	queue_redraw()


# --- Private ---

func _scale_rate(bytes_per_second: int) -> float:
	return clampf(log(1.0 + bytes_per_second / 1024.0) / log(8193.0), 0.0, 1.0)


func _draw_trace(area: Rect2, samples: Array[float], baseline: float, amplitude: float, color: Color) -> void:
	var points: PackedVector2Array = PackedVector2Array()
	var start: int = floori(_shift)
	var progress: float = _shift - start
	var count: int = RX_SAMPLES.size()
	for index: int in count:
		var rate: float = 0.0
		if _live and animate_demo_trace:
			rate = lerpf(samples[(start + index) % count], samples[(start + index + 1) % count], progress)
		elif _live and index >= count - samples.size():
			rate = samples[index - count + samples.size()]
		var x: float = lerpf(area.position.x, area.end.x, float(index) / (count - 1))
		var y: float = area.position.y + area.size.y * (baseline - rate * amplitude)
		points.append(Vector2(x, y))
	draw_polyline(points, Color(color, 0.88 if _live else 0.32), 1.8, true)
