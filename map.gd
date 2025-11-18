extends Node2D


var CELL_SIZE := 48
var GRID_W := 40
var GRID_H := 15

func _draw():
	draw_rect(Rect2(Vector2.ZERO, Vector2(GRID_W * CELL_SIZE, GRID_H * CELL_SIZE)), Color(0.06, 0.06, 0.06))

	for x in range(GRID_W):
		for y in range(GRID_H):
			var r = Rect2(Vector2(x, y) * CELL_SIZE, Vector2(CELL_SIZE, CELL_SIZE))
			draw_rect(r, Color(0.078, 0.243, 0.627, 1.0), false)
