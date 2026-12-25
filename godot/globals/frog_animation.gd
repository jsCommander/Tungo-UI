class_name FrogAnimation extends RefCounted

# --- Public ---

static func anger_phase(time: float) -> float:
	return fposmod(time, Constants.FROG_ANGER_CYCLE_SECONDS)
