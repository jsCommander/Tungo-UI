class_name FrogAnimation extends RefCounted

# --- Public ---

static func anger_amount(time: float) -> float:
	var phase: float = anger_phase(time)
	var timing: Vector4 = Constants.FROG_ANGER_TIMES
	if phase < timing.x:
		return 0.0
	if phase < timing.y:
		return smoothstep(timing.x, timing.y, phase)
	if phase < timing.z:
		return 1.0
	return 1.0 - smoothstep(timing.z, timing.w, phase)


static func anger_phase(time: float) -> float:
	return fposmod(time, Constants.FROG_ANGER_CYCLE_SECONDS)
