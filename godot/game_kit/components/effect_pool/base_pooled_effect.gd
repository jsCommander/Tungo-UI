@abstract
class_name BasePooledEffect extends Node2D

# --- Signals ---

signal finished

# --- Public ---

@abstract func play(data: EffectData) -> void


@abstract func cancel() -> void
