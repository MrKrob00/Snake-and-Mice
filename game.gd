extends Node2D


var bots := []
func _ready() -> void:
	for child in get_children():
			if child.has_method("_ai_control"):  # Проверяем что это мышь
				bots.append(child)
	
	bots.pick_random().bot = false
