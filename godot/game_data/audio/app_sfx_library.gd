class_name AppSfxLibrary extends SfxLibrary

# --- Exports ---

@export var sounds: Dictionary[Constants.Sfx, AudioStream]

# --- Public ---

func copy_streams() -> Dictionary[int, AudioStream]:
	var streams: Dictionary[int, AudioStream] = {}
	streams.assign(sounds)
	return streams
