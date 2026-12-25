extends SceneTree
## Play the bone rig independently of the connection screen.

# --- Constants ---

const RIG: PackedScene = preload("res://components/ui/mascot/ui_frog_715.tscn")
const CLIPS: Array[StringName] = [&"sleep_peek", &"peek", &"think", &"typing", &"sip", &"smash", &"texting", &"sip_phone", &"shake", &"chill", &"wave", &"grumble", &"jump"]

# --- Lifecycle ---

func _initialize() -> void:
	_preview.call_deferred()

# --- Private ---

func _preview() -> void:
	var args: PackedStringArray = OS.get_cmdline_user_args()
	if not args.has("--test-profile"):
		push_error("Frog preview requires --test-profile.")
		quit(1)
		return
	var frog: Node2D = RIG.instantiate() as Node2D
	var player: AnimationPlayer = frog.get_node("%AnimationPlayer") as AnimationPlayer
	var background: ColorRect = ColorRect.new()
	background.color = Color("f5f3ed")
	root.add_child(background)
	background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.add_child(frog)
	root.size_changed.connect(_fit.bind(frog))
	_fit(frog)
	var clips: Array[StringName] = CLIPS.duplicate()
	for arg: String in args:
		if arg.begins_with("--clip="):
			var clip: StringName = StringName(arg.trim_prefix("--clip="))
			if not CLIPS.has(clip):
				push_error("Unknown frog clip.")
				quit(1)
				return
			clips.assign([clip])
	for clip: StringName in clips:
		root.title = "TunGo 715 · " + String(clip)
		var elapsed: float = 0.0
		while elapsed < player.get_animation(clip).length:
			(frog as Frog715).pose(clip, elapsed)
			await process_frame
			elapsed += root.get_process_delta_time()
	quit()


func _fit(frog: Node2D) -> void:
	var viewport_size: Vector2 = root.get_visible_rect().size
	var factor: float = minf(viewport_size.x / 1080.0, viewport_size.y / 900.0)
	frog.scale = Vector2.ONE * factor
	frog.position = viewport_size * 0.5 - Vector2(512, 464) * factor
