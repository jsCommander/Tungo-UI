extends SceneTree
## Sample static poses directly from the mascot skeleton without floating text.
## Run graphically with --path . --script scripts/art/export_frog_icons.gd -- --test-profile.
## Add --tray-icons to regenerate the checked-in status indicator textures.

# --- Constants ---

const MASCOT: PackedScene = preload("res://components/ui/mascot/ui_frog_rig.tscn")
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
	viewport.size = Vector2i(1024, 1024)
	viewport.transparent_bg = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	var mascot: FrogRig = MASCOT.instantiate() as FrogRig
	viewport.add_child(mascot)
	var clips: Array[StringName] = [&"sleep_peek", &"chill", &"grumble"]
	var frames: Array[int] = [16, 0, 7]
	var names: Array[String] = ["sleep", "chill", "grumpy"]
	for index: int in clips.size():
		mascot.pose_for_icon(clips[index], frames[index] / 18.0)
		await process_frame
		await RenderingServer.frame_post_draw
		var image: Image = viewport.get_texture().get_image()
		if tray_icons:
			image = _tray_icon(image, clips[index] == &"grumble")
		if image.save_png(folder.path_join(names[index] + ".png")) != OK:
			push_error("Cannot save mascot icon: " + names[index])
			quit(1)
			return
	viewport.queue_free()
	await process_frame
	quit()


func _tray_icon(rendered: Image, error: bool) -> Image:
	var frog: Image = rendered.get_region(rendered.get_used_rect())
	# At tray size the red vessels alone are too small to distinguish failure.
	if error:
		for y: int in frog.get_height():
			for x: int in frog.get_width():
				var color: Color = frog.get_pixel(x, y)
				if color.g > maxf(color.r, color.b) * 1.35:
					frog.set_pixel(x, y, Color(color.g * 0.95, color.g * 0.22, color.g * 0.18, color.a))
	var factor: float = float(TRAY_SIZE - 4) / maxf(frog.get_width(), frog.get_height())
	frog.resize(roundi(frog.get_width() * factor), roundi(frog.get_height() * factor), Image.INTERPOLATE_LANCZOS)
	var icon: Image = Image.create(TRAY_SIZE, TRAY_SIZE, false, Image.FORMAT_RGBA8)
	var offset: Vector2i = Vector2i((Vector2.ONE * TRAY_SIZE - Vector2(frog.get_size())) * 0.5)
	icon.blit_rect(frog, Rect2i(Vector2i.ZERO, frog.get_size()), offset)
	return icon
