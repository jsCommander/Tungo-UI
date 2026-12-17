extends Control

# --- Exports ---

@export var segmented: bool = false

# --- State ---

var _angle: float = 0.0

# --- Lifecycle ---

func _ready() -> void:
	visibility_changed.connect(_on_visibility_changed)
	_on_visibility_changed()


func _process(delta: float) -> void:
	_angle = fposmod(_angle + delta * TAU, TAU)
	queue_redraw()


func _draw() -> void:
	var center: Vector2 = size * 0.5
	var radius: float = minf(center.x, center.y) - 1.0
	if radius <= 0.0:
		return
	if segmented:
		var amber: Color = get_theme_color("log_warn", "App")
		for tick: int in 8:
			var direction: Vector2 = Vector2.from_angle(_angle - TAU * float(tick) / 8.0)
			var color: Color = Color(amber, lerpf(1.0, 0.20, float(tick) / 7.0))
			draw_line(center + direction * radius * 0.52, center + direction * radius, color, 2.0, true)
		return
	draw_arc(center, radius, 0.0, TAU, 28, Color(1.0, 1.0, 1.0, 0.25), 2.0, true)
	draw_arc(center, radius, _angle, _angle + TAU * 0.65, 20, Color.WHITE, 2.0, true)


# --- Handlers ---

func _on_visibility_changed() -> void:
	set_process(is_visible_in_tree())
