class_name FrogMoodEffects extends Node2D

# --- Constants ---

const SLEEP_Z: Texture2D = preload("res://assets/ui/mascot/emotions/sleep_z.png")
const GRUMBLE_A: Texture2D = preload("res://assets/ui/mascot/emotions/grumble_a.png")
const GRUMBLE_B: Texture2D = preload("res://assets/ui/mascot/emotions/grumble_b.png")

# --- @onready ---

@onready var first: Sprite2D = %First
@onready var second: Sprite2D = %Second
@onready var third: Sprite2D = %Third
@onready var fourth: Sprite2D = %Fourth
@onready var fifth: Sprite2D = %Fifth
@onready var sixth: Sprite2D = %Sixth
@onready var seventh: Sprite2D = %Seventh
@onready var eighth: Sprite2D = %Eighth
@onready var ninth: Sprite2D = %Ninth
@onready var tenth: Sprite2D = %Tenth
@onready var eleventh: Sprite2D = %Eleventh
@onready var twelfth: Sprite2D = %Twelfth
@onready var _glyphs: Array[Sprite2D] = [first, second, third, fourth, fifth, sixth, seventh, eighth, ninth, tenth, eleventh, twelfth]

# --- State ---

var _expression: StringName = &""

# --- Public ---

func present(expression: StringName) -> void:
	_expression = expression
	visible = expression == &"sleep" or expression == &"error"
	for index: int in _glyphs.size():
		var glyph: Sprite2D = _glyphs[index]
		glyph.visible = index < 3 if expression == &"sleep" else false
		glyph.texture = SLEEP_Z if expression == &"sleep" else (GRUMBLE_A if index % 2 == 0 else GRUMBLE_B)
		glyph.modulate.a = 0.0


func animate(time: float) -> void:
	if not visible:
		return
	var sleeping: bool = _expression == &"sleep"
	var count: int = 3 if sleeping else _glyphs.size()
	for index: int in count:
		var glyph: Sprite2D = _glyphs[index]
		var phase: float = fposmod(time / 3.6 + float(index) / count, 1.0)
		if not sleeping:
			# Feed the fountain only at maximum pressure; during deflation only the
			# already released symbols finish their flight.
			var age: float = FrogAnimation.anger_phase(time) - Constants.FROG_GRUMBLE_BURST_START - index * Constants.FROG_GRUMBLE_BURST_INTERVAL
			glyph.visible = age >= 0.0 and age < Constants.FROG_GRUMBLE_FLIGHT_SECONDS
			if not glyph.visible:
				continue
			phase = age / Constants.FROG_GRUMBLE_FLIGHT_SECONDS
		if sleeping:
			glyph.position = Vector2(403, 132) + Vector2(64, -90) * phase + Vector2(sin(phase * TAU) * 5.0, 0)
			glyph.scale = Vector2.ONE * lerpf(0.22, 0.34, phase)
			glyph.rotation = lerpf(-0.15, 0.16, phase)
			glyph.modulate.a = smoothstep(0.0, 0.14, phase) * (1.0 - smoothstep(0.72, 1.0, phase))
		else:
			var spread: float = sin(index * 2.39996)
			var target: Vector2 = Vector2(278 + spread * 130, -8 + (index % 3) * 12)
			var flight: float = 1.0 - pow(1.0 - phase, 2.0)
			var jet: Vector2 = Vector2(360, 270).lerp(Vector2(426, 130), flight)
			var crest: Vector2 = Vector2(426, 130).lerp(target, flight)
			glyph.position = jet.lerp(crest, flight)
			glyph.scale = Vector2.ONE * lerpf(0.72, 1.02, phase)
			glyph.rotation = spread * 0.18 + sin(phase * 12.0 + index) * 0.08
			glyph.modulate.a = smoothstep(0.0, 0.04, phase) * (1.0 - smoothstep(0.55, 1.0, phase))
