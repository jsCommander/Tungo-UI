@tool
class_name IndustrialStyleBox extends StyleBox

# --- Exports ---

@export var face: Color = Color("272e34")
@export var highlight: Color = Color("505a63")
@export var rim: Color = Color("737f89")
@export var shadow: Color = Color("080b0e")
@export var lower_edge: Color = Color.TRANSPARENT
@export var cut: float = 9.0
@export var depth: float = 4.0
@export var borderless: bool = false
@export var recessed: bool = false
@export var bevel_shading: float = 0.4
@export var recess_shading: float = 0.48
@export var icon_glow: Texture2D
@export var grip: bool = false

# --- Lifecycle ---

func _draw(canvas: RID, rect: Rect2) -> void:
	var surface: Rect2 = rect
	var surface_cut: float = cut
	if not borderless:
		# Keep the raised edge inside the control's layout bounds.
		var plate: Rect2 = Rect2(rect.position, Vector2(rect.size.x, maxf(0.0, rect.size.y - depth)))
		_polygon(canvas, _outline(Rect2(plate.position + Vector2(0, depth), plate.size), cut), lower_edge if lower_edge.a > 0.0 else shadow)
		_polygon(canvas, _outline(plate, cut), shadow)
		var bevel: Rect2 = plate.grow(-2.0)
		_gradient(canvas, bevel, maxf(cut - 2.0, 0.0), rim, shadow if recessed else face.darkened(bevel_shading), recessed)
		surface = plate.grow(-4.0)
		surface_cut = maxf(cut - 4.0, 0.0)
	if recessed:
		_gradient(canvas, surface, surface_cut, face.darkened(recess_shading), face)
	else:
		_gradient(canvas, surface, surface_cut, highlight, face)
	if icon_glow != null:
		var glow_size: Vector2 = icon_glow.get_size()
		var icon_center: Vector2 = rect.position + Vector2(content_margin_left + 11.0, rect.size.y * 0.5)
		RenderingServer.canvas_item_add_texture_rect(canvas, Rect2(icon_center - glow_size * 0.5, glow_size), icon_glow.get_rid())
	if grip and rect.size.y >= 30.0:
		for offset: float in [-4.0, 0.0, 4.0]:
			var line: Rect2 = Rect2(rect.position + Vector2(4.0, rect.size.y * 0.5 + offset), Vector2(maxf(rect.size.x - 8.0, 1.0), 1.0))
			RenderingServer.canvas_item_add_rect(canvas, line, shadow)
			RenderingServer.canvas_item_add_rect(canvas, Rect2(line.position + Vector2(0, 1), line.size), rim)

# --- Private ---

func _outline(rect: Rect2, chamfer: float) -> PackedVector2Array:
	var c: float = minf(chamfer, minf(rect.size.x, rect.size.y) / 2.0)
	var p: Vector2 = rect.position
	var e: Vector2 = rect.end
	return PackedVector2Array([Vector2(p.x + c, p.y), Vector2(e.x - c, p.y), Vector2(e.x, p.y + c), Vector2(e.x, e.y - c), Vector2(e.x - c, e.y), Vector2(p.x + c, e.y), Vector2(p.x, e.y - c), Vector2(p.x, p.y + c)])


func _polygon(canvas: RID, points: PackedVector2Array, color: Color) -> void:
	RenderingServer.canvas_item_add_polygon(canvas, points, PackedColorArray([color]))


func _gradient(canvas: RID, rect: Rect2, chamfer: float, highlight_color: Color, base_color: Color, lower_edge: bool = false) -> void:
	if rect.size.x <= 0.0 or rect.size.y <= 0.0:
		return
	var c: float = minf(chamfer, minf(rect.size.x, rect.size.y) / 2.0)
	var stops: Array[float] = [0.0, c, rect.size.y * 0.25, rect.size.y * 0.55, rect.size.y - c, rect.size.y]
	stops.sort()
	for index: int in stops.size() - 1:
		var y0: float = stops[index]
		var y1: float = stops[index + 1]
		if is_equal_approx(y0, y1):
			continue
		var x0: float = maxf(maxf(c - y0, c - (rect.size.y - y0)), 0.0)
		var x1: float = maxf(maxf(c - y1, c - (rect.size.y - y1)), 0.0)
		var p: Vector2 = rect.position
		var points: PackedVector2Array = PackedVector2Array([p + Vector2(x0, y0), p + Vector2(rect.size.x - x0, y0), p + Vector2(rect.size.x - x1, y1), p + Vector2(x1, y1)])
		var distance_a: float = rect.size.y - y0 if lower_edge else y0
		var distance_b: float = rect.size.y - y1 if lower_edge else y1
		var a: Color = highlight_color.lerp(base_color, minf(distance_a / rect.size.y * 2.4, 1.0))
		var b: Color = highlight_color.lerp(base_color, minf(distance_b / rect.size.y * 2.4, 1.0))
		RenderingServer.canvas_item_add_polygon(canvas, points, PackedColorArray([a, a, b, b]))
