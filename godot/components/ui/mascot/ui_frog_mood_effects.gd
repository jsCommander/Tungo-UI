class_name FrogMoodEffects extends Node2D

# --- Constants ---

const SHOUTS: Array[String] = ["БЛ***!", "ЁБ**Ь!", "П***ЕЦ!", "Х**НЯ!"]

# --- @onready ---

@onready var first: Label = %First
@onready var second: Label = %Second
@onready var third: Label = %Third
@onready var _glyphs: Array[Label] = [first, second, third]

# --- Public ---

func present(expression: StringName) -> void:
	visible = expression == &"error"
	for glyph: Label in _glyphs:
		glyph.hide()
		glyph.modulate = Color("ff4940")


func animate(time: float) -> void:
	if not visible:
		return
	for index: int in _glyphs.size():
		var glyph: Label = _glyphs[index]
		_shout(glyph, index, time)
		if glyph.visible:
			glyph.pivot_offset = glyph.size * 0.5
			glyph.position -= glyph.pivot_offset

# --- Private ---

func _shout(glyph: Label, index: int, time: float) -> void:
	var interval: float = Constants.FROG_GRUMBLE_BURST_INTERVAL
	var period: float = _glyphs.size() * interval
	var elapsed: float = time - index * interval
	var age: float = fposmod(elapsed, period) if elapsed >= 0.0 else elapsed
	glyph.visible = age >= 0.0 and age < Constants.FROG_GRUMBLE_FLIGHT_SECONDS
	if not glyph.visible:
		return
	var number: int = floori(elapsed / period) * _glyphs.size() + index
	glyph.text = SHOUTS[number % SHOUTS.size()]
	var phase: float = age / Constants.FROG_GRUMBLE_FLIGHT_SECONDS
	var side: float = -1.0 if number % 2 == 1 else 1.0
	var target: Vector2 = Vector2(256 + side * 142, 32 + index * 24)
	glyph.position = Vector2(256 + side * 128, 138).lerp(target, 1.0 - pow(1.0 - phase, 4.0))
	glyph.scale = Vector2.ONE * lerpf(0.57, 0.94, phase)
	glyph.rotation = side * (-0.13 + 0.05 * sin(age * 19.0))
	glyph.modulate.a = smoothstep(0.0, 0.16, phase) * (1.0 - smoothstep(0.72, 1.0, phase))
