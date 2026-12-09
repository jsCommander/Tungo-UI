extends SceneTree
## Render the approved mascot with its real pupil shaders, without animation.
## Run graphically with --path . --script scripts/art/export_frog_icons.gd -- --test-profile.
## Add --tray-icons to regenerate the checked-in status indicator textures.

# --- Constants ---

const MASCOT: PackedScene = preload("res://components/ui/mascot/ui_frog_mascot.tscn")
const OUTPUT: String = "res://temp/ui-review/frog-icons"
const TRAY_OUTPUT: String = "res://assets/ui/tray"
const TRAY_SIZE: int = 22

# --- Lifecycle ---

func _initialize() -> void:
	_export.call_deferred()

# --- Private ---

func _export() -> void:
	if not OS.get_cmdline_user_args().has("--test-profile"):
		push_error("Icon export requires --test-profile.")
		quit(1)
		return
	var tray_icons: bool = OS.get_cmdline_user_args().has("--tray-icons")
	var folder: String = ProjectSettings.globalize_path(TRAY_OUTPUT if tray_icons else OUTPUT)
	if DirAccess.make_dir_recursive_absolute(folder) != OK:
		push_error("Cannot create icon output directory.")
		quit(1)
		return
	var viewport: SubViewport = SubViewport.new()
	viewport.size = Vector2i(512, 416)
	viewport.transparent_bg = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	var mascot: FrogMascot = MASCOT.instantiate() as FrogMascot
	viewport.add_child(mascot)
	mascot.size = Vector2(512, 416)
	mascot.tracking_enabled = false
	mascot.set_process(false)
	mascot.mood_effects.hide()
	var states: Array[Constants.ConnectionState] = [
		Constants.ConnectionState.DISCONNECTED,
		Constants.ConnectionState.CONNECTED,
		Constants.ConnectionState.ERROR,
	]
	var names: Array[String] = ["sleep", "chill", "grumpy"]
	for index: int in states.size():
		mascot.present(states[index])
		if tray_icons:
			var palette: ShaderMaterial = mascot.body.material as ShaderMaterial
			palette.set_shader_parameter("error_amount", 1.0 if states[index] == Constants.ConnectionState.ERROR else 0.0)
		await process_frame
		await RenderingServer.frame_post_draw
		var image: Image = viewport.get_texture().get_image()
		if tray_icons:
			image = _tray_icon(image)
		if image.save_png(folder.path_join(names[index] + ".png")) != OK:
			push_error("Cannot save mascot icon: " + names[index])
			quit(1)
			return
	viewport.queue_free()
	await process_frame
	quit()


func _tray_icon(rendered: Image) -> Image:
	var frog: Image = rendered.get_region(rendered.get_used_rect())
	var factor: float = float(TRAY_SIZE - 4) / maxf(frog.get_width(), frog.get_height())
	frog.resize(roundi(frog.get_width() * factor), roundi(frog.get_height() * factor), Image.INTERPOLATE_LANCZOS)
	var icon: Image = Image.create(TRAY_SIZE, TRAY_SIZE, false, Image.FORMAT_RGBA8)
	var offset: Vector2i = Vector2i((Vector2.ONE * TRAY_SIZE - Vector2(frog.get_size())) * 0.5)
	icon.blit_rect(frog, Rect2i(Vector2i.ZERO, frog.get_size()), offset)
	return icon
