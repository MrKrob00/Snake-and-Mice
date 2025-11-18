extends Node2D

@export var bot: bool = false
@export var snake_head_pos: Vector2 = Vector2.ZERO
@export var snake_body_pos := [Vector2(10,10)]

var CELL_SIZE := 48
var GRID_W := 40
var GRID_H := 15

var mouse_pos := Vector2(10, 4)
var mouse_speed := 6.0
var mouse_dir := Vector2.ZERO
var is_ghost := false
# Параметры ИИ
var panic_distance := 1.0  # Дистанция паники
var safe_distance := 12.0  # Безопасная дистанция
var prediction_steps := 8 # Шаги предсказания движения змеи
var escape_planning_depth := 15  # Глубина планирования побега
var last_safe_positions := []  # История безопасных позиций
var stuck_counter := 0  # Счётчик застревания
var corner_escape_timer := 0.0  # Таймер для побега из угла
var time_in_corner := 0.0  # Время проведённое в углу
var all_mice_ref := []  # Ссылки на других мышей

func _ready():
	mouse_pos = Vector2(randf() * GRID_W * 0.8 + GRID_W * 0.1, 
						randf() * GRID_H * 0.8 + GRID_H * 0.1)
	randomize()
	set_process(true)
	queue_redraw()

func _process(delta):
	# Призраки не двигаются (ни игроки, ни боты)
	if is_ghost:
		mouse_dir = Vector2.ZERO
	elif bot:
		# Бот активен только если bot_active = true
		_ai_control()
	elif not bot:
		# Управление игроком
		_handle_mouse_input()

	_move_mouse(delta)
	queue_redraw()

func _handle_mouse_input():
	var input_vec = Vector2.ZERO
	input_vec = Input.get_vector("left","right","up","down")
	if input_vec.length() > 0:
		mouse_dir = input_vec.normalized()
	else:
		mouse_dir = Vector2.ZERO

# --- УЛУЧШЕННЫЙ ИИ ---
func _ai_control():
	# Обновляем историю безопасных позиций
	_update_safe_positions()
	
	var directions = [
		Vector2(1, 0), Vector2(-1, 0), Vector2(0, 1), Vector2(0, -1),
		Vector2(1, 1), Vector2(1, -1), Vector2(-1, 1), Vector2(-1, -1)
	]
	
	var dist_to_snake = mouse_pos.distance_to(snake_head_pos)
	var best_score = -INF
	var best_dir = Vector2.ZERO
	
	# Определяем направление движения змеи
	var snake_velocity = _predict_snake_direction()
	
	# Проверяем, не застряли ли мы
	var is_trapped = _check_if_trapped()
	
	for dir in directions:
		# Проверяем несколько точек по пути движения
		var test_distance = mouse_speed * get_process_delta_time()
		var next_pos = mouse_pos + dir.normalized() * test_distance
		
		# КРИТИЧНО: Проверяем весь путь до следующей позиции
		var path_blocked = false
		var check_steps = 5
		for i in range(1, check_steps + 1):
			var check_pos = mouse_pos.lerp(next_pos, float(i) / float(check_steps))
			if not _is_valid_pos(check_pos) or _is_snake_body(check_pos):
				path_blocked = true
				break
		
		if path_blocked:
			continue
		
		var score = _evaluate_position(next_pos, dir, snake_velocity, dist_to_snake, is_trapped)
		
		if score > best_score:
			best_score = score
			best_dir = dir.normalized()
	
	# Если НЕТ безопасных направлений - стоим на месте
	if best_dir == Vector2.ZERO:
		mouse_dir = Vector2.ZERO
		stuck_counter += 1
		return
	
	stuck_counter = 0
	mouse_dir = best_dir

# Предсказываем направление движения змеи
func _predict_snake_direction() -> Vector2:
	if snake_body_pos.size() < 2:
		return (mouse_pos - snake_head_pos).normalized()
	
	# Направление от хвоста к голове
	var movement = snake_head_pos - snake_body_pos[0]
	return movement.normalized()

# Оценка позиции
func _evaluate_position(pos: Vector2, move_dir: Vector2, snake_vel: Vector2, current_dist: float, is_trapped: bool) -> float:
	var score = 0.0
	
	# КРИТИЧНО: Если это тело змеи - огромный штраф
	if _is_snake_body(pos):
		return -999999
	
	# 1. АНАЛИЗ ОПАСНОСТИ С ПРЕДСКАЗАНИЕМ
	var threats = _get_threat_positions()
	var min_threat_dist = INF
	
	# Предсказываем несколько шагов вперёд
	for step in range(1, prediction_steps + 1):
		var predicted_snake_pos = snake_head_pos + snake_vel * step
		var pred_dist = pos.distance_to(predicted_snake_pos)
		min_threat_dist = min(min_threat_dist, pred_dist)
	
	for threat in threats:
		var dist = pos.distance_to(threat)
		min_threat_dist = min(min_threat_dist, dist)
	
	# 2. УМНОЕ ПЛАНИРОВАНИЕ ПОБЕГА
	var escape_route_quality = _evaluate_escape_route(pos, snake_head_pos, snake_vel)
	score += escape_route_quality
	
	# Режим паники vs спокойствия
	if min_threat_dist < panic_distance or is_trapped:
		# ПАНИКА: ищем пути побега
		score += min_threat_dist * 3000
		
		# Штраф за движение навстречу змее
		var to_snake = (snake_head_pos - pos).normalized()
		var alignment = move_dir.dot(to_snake)
		score -= alignment * 8000
		
		# КРИТИЧНО: анализируем путь отступления
		var retreat_space = _calculate_retreat_space(pos, snake_head_pos)
		score += retreat_space * 500
		
	else:
		# СПОКОЙСТВИЕ: строим стратегию
		var free_space = _calculate_free_space(pos)
		score += free_space * 20
		score += min_threat_dist * 150
		
		# Стремимся к открытым пространствам
		var openness = _calculate_openness(pos)
		score += openness * 300
	
	# 3. АНАЛИЗ СТЕН С УЧЁТОМ НАПРАВЛЕНИЯ ЗМЕИ
	var wall_penalty = _calculate_smart_wall_penalty(pos, snake_head_pos)
	score -= wall_penalty
	
	# 4. ПРОВЕРКА НА УГОЛ/ЛОВУШКУ
	var trap_penalty = _check_trap(pos)
	score -= trap_penalty
	
	# 5. ПРОВЕРКА ПРЕПЯТСТВИЙ ТЕЛА ЗМЕИ
	var body_penalty = _check_body_proximity(pos)
	score -= body_penalty
	
	# 6. ИСПОЛЬЗУЕМ ИСТОРИЮ БЕЗОПАСНЫХ ПОЗИЦИЙ
	if is_trapped:
		for safe_pos in last_safe_positions:
			if pos.distance_to(safe_pos) < 2:
				score += 10000  # Огромный бонус к известным безопасным местам
	
	# 7. БОНУС ЗА ДВИЖЕНИЕ К ЦЕНТРУ (когда безопасно)
	if min_threat_dist > safe_distance:
		var center = Vector2(GRID_W / 2.0, GRID_H / 2.0)
		var dist_to_center = pos.distance_to(center)
		score += (30 - dist_to_center) * 10
	
	# 8. ИЗБЕГАЕМ ЗАЦИКЛИВАНИЯ
	var repetition_penalty = _check_position_repetition(pos)
	score -= repetition_penalty
	
	# 9. ПЛАВНОСТЬ ДВИЖЕНИЯ (но не в панике)
	if mouse_dir != Vector2.ZERO and not is_trapped:
		var continuity = move_dir.dot(mouse_dir)
		score += continuity * 100
	
	return score

# Получаем все угрожающие позиции (с учетом тороидальности)
func _get_threat_positions() -> Array:
	var threats = [snake_head_pos]
	
	# Добавляем виртуальные копии через границы
	threats.append(snake_head_pos + Vector2(GRID_W, 0))
	threats.append(snake_head_pos - Vector2(GRID_W, 0))
	threats.append(snake_head_pos + Vector2(0, GRID_H))
	threats.append(snake_head_pos - Vector2(0, GRID_H))
	
	return threats

# Расчет свободного пространства (оптимизированный flood fill)
func _calculate_free_space(start: Vector2) -> int:
	var max_depth = 20  # Ограничиваем глубину для производительности
	var visited = {}
	var queue = [start]
	visited[_pos_to_key(start)] = true
	var count = 0
	
	var obstacles = {_pos_to_key(snake_head_pos): true}
	for body_part in snake_body_pos:
		obstacles[_pos_to_key(body_part)] = true
	
	var dirs = [Vector2(1,0), Vector2(-1,0), Vector2(0,1), Vector2(0,-1)]
	
	while queue.size() > 0 and count < max_depth:
		var current = queue.pop_front()
		count += 1
		
		for dir in dirs:
			var next = current + dir
			var key = _pos_to_key(next)
			
			if not _is_valid_pos(next) or obstacles.has(key) or visited.has(key):
				continue
			
			visited[key] = true
			queue.append(next)
	
	return count

# Штраф за близость к стенам
func _calculate_wall_penalty(pos: Vector2) -> float:
	var penalty = 0.0
	var margin = 3.0
	
	var dist_left = pos.x
	var dist_right = GRID_W - pos.x - 1
	var dist_top = pos.y
	var dist_bottom = GRID_H - pos.y - 1
	
	var min_dist = min(min(dist_left, dist_right), min(dist_top, dist_bottom))
	
	if min_dist < margin:
		penalty = (margin - min_dist) * 3000
	
	# Штраф за углы
	if (dist_left < margin and dist_top < margin) or \
	   (dist_left < margin and dist_bottom < margin) or \
	   (dist_right < margin and dist_top < margin) or \
	   (dist_right < margin and dist_bottom < margin):
		penalty += 5000
	
	return penalty

# Проверка на ловушку (окружение препятствиями)
func _check_trap(pos: Vector2) -> float:
	var dirs = [Vector2(1,0), Vector2(-1,0), Vector2(0,1), Vector2(0,-1)]
	var blocked = 0
	
	for dir in dirs:
		var check_pos = pos + dir
		if not _is_valid_pos(check_pos) or _is_snake_body(check_pos):
			blocked += 1
	
	return blocked * 2000

# Проверка близости к телу змеи
func _check_body_proximity(pos: Vector2) -> float:
	var penalty = 0.0
	
	for body_part in snake_body_pos:
		var dist = pos.distance_to(body_part)
		if dist < 3:
			penalty += (3 - dist) * 1000
	
	return penalty

# Проверка, является ли позиция частью тела змеи
func _is_snake_body(pos: Vector2) -> bool:
	var collision_radius = 0.8  # Увеличенный радиус коллизии
	
	# Проверка головы с запасом
	if pos.distance_to(snake_head_pos) < collision_radius:
		return true
	
	# Проверка каждого сегмента тела
	for body_part in snake_body_pos:
		if pos.distance_to(body_part) < collision_radius:
			return true
	
	return false

# Проверка валидности позиции
func _is_valid_pos(pos: Vector2) -> bool:
	return pos.x >= 0 and pos.y >= 0 and pos.x < GRID_W and pos.y < GRID_H

# Конвертация позиции в ключ для словаря
func _pos_to_key(pos: Vector2) -> String:
	return "%d,%d" % [int(pos.x), int(pos.y)]

# --- НОВЫЕ УМНЫЕ ФУНКЦИИ ---

# Обновление истории безопасных позиций
func _update_safe_positions():
	var dist = mouse_pos.distance_to(snake_head_pos)
	if dist > safe_distance:
		last_safe_positions.append(mouse_pos)
		if last_safe_positions.size() > 10:
			last_safe_positions.pop_front()

# Проверка застревания
func _check_if_trapped() -> bool:
	if stuck_counter > 5:
		return true
	
	var escape_count = 0
	var dirs = [Vector2(1,0), Vector2(-1,0), Vector2(0,1), Vector2(0,-1)]
	
	for dir in dirs:
		var check_pos = mouse_pos + dir
		if _is_valid_pos(check_pos) and not _is_snake_body(check_pos):
			escape_count += 1
	
	return escape_count <= 1

# Оценка качества пути побега
func _evaluate_escape_route(start: Vector2, snake_pos: Vector2, snake_vel: Vector2) -> float:
	var score = 0.0
	var current = start
	var escape_vector = (start - snake_pos).normalized()
	
	# Симулируем движение на несколько шагов вперёд
	for step in range(escape_planning_depth):
		current += escape_vector
		
		# Если вышли за границы или попали в препятствие
		if not _is_valid_pos(current) or _is_snake_body(current):
			return score
		
		# Предсказываем позицию змеи
		var future_snake_pos = snake_pos + snake_vel * step
		var dist_to_snake = current.distance_to(future_snake_pos)
		
		if dist_to_snake < 3:
			return score - 5000  # Путь побега блокирован
		
		score += dist_to_snake * 100
	
	return score

# Расчёт пространства для отступления
func _calculate_retreat_space(pos: Vector2, snake_pos: Vector2) -> int:
	var retreat_vector = (pos - snake_pos).normalized()
	var space = 0
	var current = pos
	
	for i in range(8):
		current += retreat_vector
		if not _is_valid_pos(current) or _is_snake_body(current):
			break
		space += 1
	
	return space

# Расчёт открытости позиции (сколько направлений доступно)
func _calculate_openness(pos: Vector2) -> float:
	var dirs = [
		Vector2(1,0), Vector2(-1,0), Vector2(0,1), Vector2(0,-1),
		Vector2(1,1), Vector2(1,-1), Vector2(-1,1), Vector2(-1,-1)
	]
	
	var open_count = 0
	for dir in dirs:
		var check = pos + dir
		if _is_valid_pos(check) and not _is_snake_body(check):
			open_count += 1
	
	return open_count

# Умный штраф за стены (учитывает направление змеи)
func _calculate_smart_wall_penalty(pos: Vector2, snake_pos: Vector2) -> float:
	var penalty = 0.0
	var margin = 4.0
	
	var dist_left = pos.x
	var dist_right = GRID_W - pos.x - 1
	var dist_top = pos.y
	var dist_bottom = GRID_H - pos.y - 1
	
	var min_dist = min(min(dist_left, dist_right), min(dist_top, dist_bottom))
	
	# Базовый штраф за близость к стене
	if min_dist < margin:
		penalty = (margin - min_dist) * 2500
	
	# КРИТИЧНО: Если змея между нами и центром, стены особенно опасны
	var center = Vector2(GRID_W / 2.0, GRID_H / 2.0)
	var mouse_to_center = (center - pos).normalized()
	var snake_to_mouse = (pos - snake_pos).normalized()
	
	if mouse_to_center.dot(snake_to_mouse) < -0.5:  # Змея загоняет к стене
		penalty *= 3
	
	# Суперштраф за углы
	if (dist_left < margin and dist_top < margin) or \
	   (dist_left < margin and dist_bottom < margin) or \
	   (dist_right < margin and dist_top < margin) or \
	   (dist_right < margin and dist_bottom < margin):
		penalty += 8000
	
	return penalty

# Проверка повторения позиций (избегаем зацикливания)
func _check_position_repetition(pos: Vector2) -> float:
	var penalty = 0.0
	var repeat_count = 0
	
	for safe_pos in last_safe_positions:
		if pos.distance_to(safe_pos) < 1.0:
			repeat_count += 1
	
	if repeat_count > 3:
		penalty = repeat_count * 500
	
	return penalty

func _move_mouse(delta):
	# КРИТИЧНО: Проверяем коллизию ПЕРЕД движением
	var new_pos = mouse_pos + mouse_dir * mouse_speed * delta
	new_pos.x = clamp(new_pos.x, 0, GRID_W - 1.001)
	new_pos.y = clamp(new_pos.y, 0, GRID_H - 1.001)
	
	# Если новая позиция пересекается со змеёй - НЕ ДВИГАЕМСЯ
	if _is_snake_body(new_pos):
		mouse_dir = Vector2.ZERO  # Останавливаемся
		return
	
	# Дополнительная проверка: проверяем промежуточные точки на пути
	var steps = int(ceil((new_pos - mouse_pos).length() / 0.3))
	for i in range(1, steps + 1):
		var check_pos = mouse_pos.lerp(new_pos, float(i) / float(steps))
		if _is_snake_body(check_pos):
			mouse_dir = Vector2.ZERO
			return
	
	mouse_pos = new_pos

func _draw():
	_draw_mouse()

func _draw_mouse():
	var center = mouse_pos * CELL_SIZE + Vector2(CELL_SIZE/2.0, CELL_SIZE/2.0)
	var body_r = CELL_SIZE * 0.25
	
	# Цвет зависит от статуса призрака
	var mouse_color = Color(0.9, 0.9, 0.9)
	if is_ghost:
		mouse_color = Color(0.9, 0.9, 0.9, 0.3)  # Полупрозрачная

	draw_circle(center, body_r, mouse_color)

	var ear_offset = Vector2(body_r * 0.7, -body_r * 0.7
)
	draw_circle(center + ear_offset, body_r * 0.55, mouse_color)
	draw_circle(center + Vector2(-ear_offset.x, ear_offset.y), body_r * 0.55, mouse_color)

	var eye_color = Color(0, 0, 0) if not is_ghost else Color(0, 0, 0, 0.3)
	draw_circle(center + Vector2(-body_r * 0.3, -body_r * 0.1), body_r * 0.15, eye_color)
	draw_circle(center + Vector2( body_r * 0.3, -body_r * 0.1), body_r * 0.15, eye_color)
	draw_circle(center + Vector2(0, body_r * 0.2), body_r * 0.18, eye_color)
