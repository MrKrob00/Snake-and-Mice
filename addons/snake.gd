extends Node2D

# Управление: стрелки или WASD
# ИИ можно включить через @export var bot

@export var bot: bool = false  # Включить/выключить ИИ

# Настройки
var CELL_SIZE := 48
var GRID_W := 40
var GRID_H := 15
var MOVE_INTERVAL := 0.2 # время между шагами (сек)
var INPUT_COOLDOWN := 0.05 # минимальный интервал между сменами направления до следующего шага

# Состояние змейки — позиции хранятся в координатах сетки (Vector2i)
var snake := [Vector2(10,10)]
var dir := Vector2.RIGHT
var grow := false

# Таймеры и флаги
var move_timer := 0.0
var input_locked := false # блокировка смены направления до следующего шага

# ИИ параметры
var all_mice := []  # Все мыши на сцене
var target_mouse: Node2D = null  # Текущая цель
var ai_path := []
var ai_replan_timer := 0.0
var ai_replan_interval := 0.3
var ai_safety_margin := 3  # Клетки запаса для безопасности

func _ready():
	print(get_viewport_rect().size)
	randomize()
	_reset_game()
	set_process(true)
	queue_redraw()
	
	# Получаем ссылки на всех мышей
	_update_mice_list()

func _reset_game():
	snake.clear()
	snake.append(Vector2(5, 8))
	snake.append(Vector2(4, 8))
	snake.append(Vector2(3, 8))
	dir = Vector2.RIGHT
	grow = false
	move_timer = 0.0
	input_locked = false
	ai_path.clear()
	ai_replan_timer = 0.0

func _process(delta):
	# Обновляем список мышей
	_update_mice_list()
	
	# Проверяем, остались ли живые мыши
	_check_game_state()
	
	if bot:
		_ai_control(delta)
	else:
		_handle_input(delta)

	move_timer += delta
	if move_timer >= MOVE_INTERVAL:
		move_timer -= MOVE_INTERVAL
		_move_snake()
		input_locked = false

	queue_redraw()

func _handle_input(delta):
	if input_locked:
		return

	var new_dir := dir
	if Input.is_action_pressed("ui_left"):
		new_dir = Vector2.LEFT
	elif Input.is_action_pressed("ui_right"):
		new_dir = Vector2.RIGHT
	elif Input.is_action_pressed("ui_up"):
		new_dir = Vector2.UP
	elif Input.is_action_pressed("ui_down"):
		new_dir = Vector2.DOWN

	if new_dir != dir and new_dir != -dir:
		dir = new_dir
		input_locked = true

# --- ИИ ЗМЕИ ---
func _ai_control(delta):
	if input_locked:
		return
	
	# Выбираем цель (живую мышь)
	_select_target_mouse()
	
	if not target_mouse or not is_instance_valid(target_mouse):
		return
	
	ai_replan_timer += delta
	
	# Пересчитываем путь периодически
	if ai_replan_timer >= ai_replan_interval or ai_path.is_empty():
		ai_replan_timer = 0.0
		_ai_plan_path()
	
	# Выбираем лучшее направление
	var best_dir = _ai_choose_direction()
	
	if best_dir != dir and best_dir != -dir:
		dir = best_dir
		input_locked = true

# Планирование пути к мыши
func _ai_plan_path():
	if not target_mouse or not is_instance_valid(target_mouse):
		return
	
	var mouse_pos = Vector2(int(target_mouse.mouse_pos.x), int(target_mouse.mouse_pos.y))
	var head = snake[0]
	
	# A* поиск пути
	ai_path = _astar_pathfind(head, mouse_pos)

# A* алгоритм для поиска пути
func _astar_pathfind(start: Vector2, goal: Vector2) -> Array:
	var open_set = [start]
	var came_from = {}
	var g_score = {_vec_to_key(start): 0}
	var f_score = {_vec_to_key(start): _heuristic(start, goal)}
	
	var iterations = 0
	var max_iterations = 500  # Защита от зависания
	
	while open_set.size() > 0 and iterations < max_iterations:
		iterations += 1
		
		# Находим узел с минимальным f_score
		var current = _get_lowest_f_score(open_set, f_score)
		
		# Если достигли цели
		if current.distance_to(goal) < 1.5:
			return _reconstruct_path(came_from, current)
		
		open_set.erase(current)
		
		# Проверяем всех соседей
		var neighbors = _get_neighbors(current)
		for neighbor in neighbors:
			var tentative_g = g_score.get(_vec_to_key(current), INF) + 1
			var neighbor_key = _vec_to_key(neighbor)
			
			if tentative_g < g_score.get(neighbor_key, INF):
				came_from[neighbor_key] = current
				g_score[neighbor_key] = tentative_g
				f_score[neighbor_key] = tentative_g + _heuristic(neighbor, goal)
				
				if neighbor not in open_set:
					open_set.append(neighbor)
	
	return []  # Путь не найден

# Эвристика для A* (Манхэттенское расстояние с учётом тороидальности)
func _heuristic(a: Vector2, b: Vector2) -> float:
	var dx = abs(a.x - b.x)
	var dy = abs(a.y - b.y)
	
	# Учитываем оборачивание
	dx = min(dx, GRID_W - dx)
	dy = min(dy, GRID_H - dy)
	
	return dx + dy

# Получить соседние клетки
func _get_neighbors(pos: Vector2) -> Array:
	var dirs = [Vector2.UP, Vector2.DOWN, Vector2.LEFT, Vector2.RIGHT]
	var neighbors = []
	
	for d in dirs:
		var new_pos = pos + d
		new_pos.x = int(new_pos.x + GRID_W) % GRID_W
		new_pos.y = int(new_pos.y + GRID_H) % GRID_H
		
		# Проверяем, что клетка безопасна
		if _is_safe_cell(new_pos):
			neighbors.append(new_pos)
	
	return neighbors

# Проверка безопасности клетки
func _is_safe_cell(pos: Vector2) -> bool:
	# Нельзя в тело змеи (кроме хвоста, который скоро освободится)
	for i in range(snake.size() - 1):  # Исключаем последний сегмент (хвост)
		if snake[i] == pos:
			return false
	
	return true

# Найти узел с минимальным f_score
func _get_lowest_f_score(open_set: Array, f_score: Dictionary) -> Vector2:
	var lowest = open_set[0]
	var lowest_score = f_score.get(_vec_to_key(lowest), INF)
	
	for node in open_set:
		var score = f_score.get(_vec_to_key(node), INF)
		if score < lowest_score:
			lowest = node
			lowest_score = score
	
	return lowest

# Восстановить путь из came_from
func _reconstruct_path(came_from: Dictionary, current: Vector2) -> Array:
	var path = [current]
	var current_key = _vec_to_key(current)
	
	while came_from.has(current_key):
		current = came_from[current_key]
		current_key = _vec_to_key(current)
		path.insert(0, current)
	
	return path

# Выбор направления движения на основе ИИ
func _ai_choose_direction() -> Vector2:
	var head = snake[0]
	var directions = [Vector2.UP, Vector2.DOWN, Vector2.LEFT, Vector2.RIGHT]
	
	# Если есть путь, следуем по нему
	if ai_path.size() > 1:
		var next_step = ai_path[1]
		var to_next = next_step - head
		
		# Нормализуем с учётом оборачивания
		if abs(to_next.x) > GRID_W / 2:
			to_next.x = -sign(to_next.x) * (GRID_W - abs(to_next.x))
		if abs(to_next.y) > GRID_H / 2:
			to_next.y = -sign(to_next.y) * (GRID_H - abs(to_next.y))
		
		to_next = to_next.normalized()
		
		# Округляем до одной из 4 направлений
		for d in directions:
			if to_next.dot(d) > 0.5:
				var test_pos = head + d
				test_pos.x = int(test_pos.x + GRID_W) % GRID_W
				test_pos.y = int(test_pos.y + GRID_H) % GRID_H
				
				if _is_safe_cell(test_pos):
					return d
	
	# Если путь недоступен, используем жадную стратегию с оценкой безопасности
	return _ai_greedy_safe_direction()

# Жадное направление с оценкой безопасности
func _ai_greedy_safe_direction() -> Vector2:
	if not target_mouse or not is_instance_valid(target_mouse):
		return dir
	
	var head = snake[0]
	var mouse_pos = Vector2(int(target_mouse.mouse_pos.x), int(target_mouse.mouse_pos.y))
	var directions = [Vector2.UP, Vector2.DOWN, Vector2.LEFT, Vector2.RIGHT]
	
	var best_score = -INF
	var best_dir = dir
	
	for d in directions:
		# Нельзя разворачиваться на 180 градусов
		if d == -dir:
			continue
		
		var next_pos = head + d
		next_pos.x = int(next_pos.x + GRID_W) % GRID_W
		next_pos.y = int(next_pos.y + GRID_H) % GRID_H
		
		# Проверяем безопасность
		if not _is_safe_cell(next_pos):
			continue
		
		var score = _evaluate_direction(next_pos, mouse_pos, d)
		
		if score > best_score:
			best_score = score
			best_dir = d
	
	return best_dir

# Оценка направления
func _evaluate_direction(pos: Vector2, target: Vector2, direction: Vector2) -> float:
	var score = 0.0
	
	# 1. Расстояние до мыши (чем ближе, тем лучше)
	var dist = _heuristic(pos, target)
	score -= dist * 100
	
	# 2. Свободное пространство впереди
	var free_space = _count_free_space(pos, direction)
	score += free_space * 50
	
	# 3. Избегаем углов и стен
	var wall_penalty = _calculate_wall_proximity(pos)
	score -= wall_penalty
	
	# 4. Бонус за продолжение текущего направления (плавность)
	if direction == dir:
		score += 20
	
	return score

# Подсчёт свободного пространства
func _count_free_space(start: Vector2, direction: Vector2) -> int:
	var count = 0
	var current = start
	var max_depth = 10
	
	for i in range(max_depth):
		current += direction
		current.x = int(current.x + GRID_W) % GRID_W
		current.y = int(current.y + GRID_H) % GRID_H
		
		if not _is_safe_cell(current):
			break
		
		count += 1
	
	return count

# Штраф за близость к стенам
func _calculate_wall_proximity(pos: Vector2) -> float:
	var penalty = 0.0
	var margin = 2.0
	
	var dist_left = pos.x
	var dist_right = GRID_W - pos.x - 1
	var dist_top = pos.y
	var dist_bottom = GRID_H - pos.y - 1
	
	var min_dist = min(min(dist_left, dist_right), min(dist_top, dist_bottom))
	
	if min_dist < margin:
		penalty = (margin - min_dist) * 200
	
	return penalty

# Конвертация Vector2 в ключ строки
func _vec_to_key(vec: Vector2) -> String:
	return "%d,%d" % [int(vec.x), int(vec.y)]

# --- УПРАВЛЕНИЕ МЫШАМИ ---

# Обновление списка всех мышей
func _update_mice_list():
	all_mice.clear()
	var parent = get_parent()
	if parent:
		for child in parent.get_children():
			if child.has_method("_draw_mouse"):  # Проверяем что это мышь
				all_mice.append(child)

# Выбор цели для атаки (приоритет - живые мыши)
func _select_target_mouse():
	var alive_mice = []
	
	for mouse in all_mice:
		if is_instance_valid(mouse) and not mouse.is_ghost:
			alive_mice.append(mouse)
	
	if alive_mice.is_empty():
		target_mouse = null
		return
	
	# Выбираем ближайшую живую мышь
	var head = snake[0]
	var closest_mouse = null
	var min_dist = INF
	
	for mouse in alive_mice:
		var dist = _heuristic(head, Vector2(int(mouse.mouse_pos.x), int(mouse.mouse_pos.y)))
		if dist < min_dist:
			min_dist = dist
			closest_mouse = mouse
	
	target_mouse = closest_mouse

# Обновление позиций змеи для всех мышей
func _update_all_mice_positions():
	for mouse in all_mice:
		if is_instance_valid(mouse):
			mouse.snake_head_pos = snake[0]
			mouse.snake_body_pos = snake.duplicate()

# Проверка коллизии с мышами
func _check_mouse_collision(head_pos: Vector2):
	for mouse in all_mice:
		if not is_instance_valid(mouse) or mouse.is_ghost:
			continue
		
		var mouse_grid_pos = Vector2(mouse.mouse_pos)
		
		# Проверяем коллизию (с небольшим радиусом)
		if (head_pos).distance_to(mouse_grid_pos) <= 1.0:
			# Мышь поймана!
			_kill_mouse(mouse)

# Убийство мыши
func _kill_mouse(mouse: Node2D):
	if not is_instance_valid(mouse):
		return
	
	# Любая мышь становится призраком
	mouse.is_ghost = true
	mouse.modulate = Color(1, 1, 1, 0.3)  # Полупрозрачная
	
	# Если у мыши был бот - отключаем его
	if mouse.bot:
		mouse_bots.append(mouse)
		mouse.bot = false  # Отключаем ИИ бота
		print("Bot Mouse DEFEAT - became a ghost!")
	else:
		print("Player Mouse DEFEAT - became a ghost!")

# Проверка состояния игры
func _check_game_state():
	var alive_mice = []
	
	for mouse in all_mice:
		if is_instance_valid(mouse) and not mouse.is_ghost:
			alive_mice.append(mouse)
	
	# Если все мыши мертвы - змея победила
	if alive_mice.is_empty() and all_mice.size() > 0:
		print("Snake WIN - all mice defeated!")
		$"../Anim_win".play("Snake_win")
		_reset_game_with_revival()

var mouse_bots = []
# Сброс игры с воскрешением призраков
func _reset_game_with_revival():
	# Воскрешаем всех призраков
	for mouse in all_mice:
		if is_instance_valid(mouse) and mouse.is_ghost:
			mouse.is_ghost = false
			if mouse in mouse_bots: mouse.bot = true
			mouse.modulate = Color(1, 1, 1, 1)  # Непрозрачная
			# Сбрасываем позицию мыши
			mouse.mouse_pos = Vector2(randf() * GRID_W * 0.8 + GRID_W * 0.1, 
									  randf() * GRID_H * 0.8 + GRID_H * 0.1)
	
	# Добавляем ботов если их мало
	_spawn_bot_mice()
	
	# Сбрасываем змею
	_reset_game()

# Создание ботов-мышей
func _spawn_bot_mice():
	var bot_count = 0
	for mouse in all_mice:
		if is_instance_valid(mouse) and mouse.bot:
			bot_count += 1
	
	# Если ботов меньше 2, добавляем
	var target_bots = 2
	var to_spawn = max(0, target_bots - bot_count)
	
	# Здесь можно добавить код создания новых мышей-ботов
	# Но для этого нужна сцена мыши. Пока просто заглушка.
	if to_spawn > 0:
		print("Need to spawn %d bot mice" % to_spawn)

# Объявление победы мышей
func _announce_mice_victory():
	for mouse in all_mice:
		if is_instance_valid(mouse):
			print("Mice VICTORY!")
			$"../Anim_win".play("Mice_win")

func _move_snake():
	var head = snake[0]
	var new_head = head + dir

	# Обработка границ: оборачивание
	new_head.x = int(new_head.x + GRID_W) % GRID_W
	new_head.y = int(new_head.y + GRID_H) % GRID_H

	# Проверка столкновения с собой
	for part in snake:
		if part == new_head:
			print("Snake DEFEAT - crashed into itself!")
			_announce_mice_victory()
			_reset_game()
			_reset_game_with_revival()
			return

	# Вставляем новую голову
	snake.insert(0, new_head)

	if not grow:
		snake.pop_back()
	else:
		grow = false
	
	# Обновляем позицию для всех мышей
	_update_all_mice_positions()
	
	# Проверяем поймали ли мышь
	_check_mouse_collision(new_head)

	# Простейший способ съесть еду
	if randi() % 3 == 0:
		grow = true

func _draw():
	for i in range(snake.size()):
		var pos = snake[i] * CELL_SIZE
		var rect = Rect2(pos, Vector2(CELL_SIZE, CELL_SIZE))
		if i == 0:
			draw_rect(rect, Color(0.2, 0.9, 0.2))
		else:
			draw_rect(rect, Color(0.1, 0.7, 0.1))
	
	# Отладка: рисуем путь ИИ (опционально)
	if bot and ai_path.size() > 1:
		for i in range(ai_path.size() - 1):
			var from = ai_path[i] * CELL_SIZE + Vector2(CELL_SIZE/2, CELL_SIZE/2)
			var to = ai_path[i+1] * CELL_SIZE + Vector2(CELL_SIZE/2, CELL_SIZE/2)
			draw_line(from, to, Color(1, 1, 0, 0.3), 2.0)
