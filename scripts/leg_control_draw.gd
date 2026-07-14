extends Control

var character: Node3D = null

func _ready():
	find_character()
	size = get_viewport_rect().size
	set_process(true)

func find_character():
	var main = get_tree().root.get_node_or_null("Main")
	if main != null:
		character = main.get_node_or_null("Character")

func _draw():
	if character == null:
		return
	var is_left_controlling = character.get("is_mouse_controlling")
	var is_right_controlling = character.get("is_right_mouse_controlling")
	if not is_left_controlling and not is_right_controlling:
		return

	var is_right = is_right_controlling
	var is_arm_mode = character.get("control_mode") == 1
	var center: Vector2 = character.right_mouse_start_pos if is_right else character.mouse_start_pos
	var radius: float = character.max_mouse_distance
	var mouse_current = character.right_mouse_current_pos if is_right else character.mouse_current_pos
	var mouse_delta: Vector2 = mouse_current - center
	var gamma: float = character.right_current_gamma if is_right else character.current_gamma
	var horizontal_deg: float = character.leg_horizontal_angle_deg
	var max_deg: float = character.max_raise_angle_deg
	var horizontal_radius: float = radius * horizontal_deg / max_deg

	var bg_color = Color(0.15, 0.15, 0.2, 0.4)
	var outer_ring_color = Color(0.5, 0.55, 0.65, 0.5)
	var inner_ring_color = Color(0.95, 0.65, 0.3, 0.5)
	var text_color = Color(0.95, 0.95, 0.95, 0.7)
	var text_bg_color = Color(0.1, 0.1, 0.15, 0.4)
	var indicator_color = Color(0.4, 0.85, 0.4, 0.8) if is_right else Color(1.0, 0.85, 0.2, 0.8)
	var indicator_trail_color = Color(0.3, 0.7, 0.3, 0.3) if is_right else Color(1.0, 0.7, 0.2, 0.3)

	_draw_ring(center, radius + 12, bg_color, bg_color, 1.0)
	_draw_ring(center, radius, Color(0.3, 0.35, 0.45, 0.15), outer_ring_color, 2.0)
	_draw_ring(center, horizontal_radius, Color(0.95, 0.6, 0.2, 0.06), inner_ring_color, 2.0)

	# 方向标记用简单圆点，避免每帧大量 draw_string
	for d in [Vector2(0, -1), Vector2(1, 0), Vector2(0, 1), Vector2(-1, 0)]:
		var p = center + d * (radius * 0.88)
		draw_circle(p, 8, Color(0.3, 0.6, 1.0, 0.7))
		draw_circle(p, 4, Color(0.5, 0.8, 1.0, 1.0))

	var current_dist: float = mouse_delta.length()
	var clamped_dist: float = min(current_dist, radius)
	var current_point: Vector2
	if current_dist > 0.1:
		current_point = center + mouse_delta.normalized() * clamped_dist
	else:
		current_point = center

	draw_line(center, current_point, indicator_trail_color, 3.0)

	draw_circle(current_point, 12, Color(1.0, 0.8, 0.1, 0.25))
	draw_circle(current_point, 9, Color(1.0, 0.85, 0.2, 0.8))
	draw_circle(current_point, 5, Color(1.0, 0.95, 0.5, 1.0))

	# 仅绘制角度数字，减少拖动时的文本渲染开销
	var font = ThemeDB.fallback_font
	var font_size = 16
	var angle_text = str(int(gamma)) + "°"
	draw_string(font, current_point + Vector2(14, -18), angle_text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, indicator_color)

func _draw_ring(center: Vector2, radius: float, fill_color: Color, outline_color: Color, outline_width: float):
	var points = []
	for i in range(64):
		var angle = TAU * i / 64
		points.append(center + Vector2(cos(angle), sin(angle)) * radius)
	draw_colored_polygon(points, fill_color)
	draw_polyline(points + [points[0]], outline_color, outline_width)

func _draw_label(pos: Vector2, text: String, text_color: Color, bg_color: Color):
	var font = ThemeDB.fallback_font
	var font_size = 14
	var padding = Vector2(8, 4)
	var text_size = font.get_string_size(text, HORIZONTAL_ALIGNMENT_CENTER, -1, font_size)
	var bg_size = text_size + padding * 2
	var bg_pos = pos - bg_size * 0.5

	draw_rect(Rect2(bg_pos, bg_size), bg_color, true)
	draw_rect(Rect2(bg_pos, bg_size), Color(0.4, 0.45, 0.55, 0.5), false, 1.0, 4.0)
	draw_string(font, bg_pos + Vector2(padding.x, padding.y + font.get_ascent(font_size)), text, HORIZONTAL_ALIGNMENT_CENTER, text_size.x, font_size, text_color)

func _draw_info_box(pos: Vector2, lines: Array, text_color: Color, bg_color: Color):
	var font = ThemeDB.fallback_font
	var font_size = 13
	var padding = Vector2(12, 8)
	var line_height = font.get_height(font_size) + 4
	var max_width = 0.0
	for line in lines:
		var line_size = font.get_string_size(line, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size)
		max_width = max(max_width, line_size.x)
	var bg_size = Vector2(max_width + padding.x * 2, line_height * lines.size() + padding.y * 2)
	var bg_pos = pos - Vector2(bg_size.x * 0.5, 0)

	draw_rect(Rect2(bg_pos, bg_size), bg_color, true)
	draw_rect(Rect2(bg_pos, bg_size), Color(0.4, 0.45, 0.55, 0.4), false, 1.0, 6.0)
	for i in range(lines.size()):
		var line_y = bg_pos.y + padding.y + font.get_ascent(font_size) + i * line_height
		draw_string(font, Vector2(bg_pos.x + padding.x, line_y), lines[i], HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, text_color)

var _last_mode_text: String = ""
var _last_draw_signature: String = ""

func _process(_delta: float):
	if character == null:
		find_character()
		return

	var is_controlling = character.get("is_mouse_controlling") or character.get("is_right_mouse_controlling")
	if is_controlling:
		var is_right = character.get("is_right_mouse_controlling")
		var mouse_current = character.right_mouse_current_pos if is_right else character.mouse_current_pos
		var gamma = character.right_current_gamma if is_right else character.current_gamma
		var signature = "%s|%s|%d" % [str(mouse_current), str(is_right), int(gamma)]
		if signature != _last_draw_signature:
			_last_draw_signature = signature
			queue_redraw()
		return

	_last_draw_signature = ""
	var mode_label = character.get("control_mode")
	var mode_text = "手臂控制模式（按空格切换）" if mode_label == 1 else "腿部控制模式（按空格切换）"
	if character.control_hud != null:
		var label = character.control_hud.get_node_or_null("StatusLabel")
		if label != null and label.text == "":
			label.text = mode_text
	if mode_text != _last_mode_text:
		_last_mode_text = mode_text
		queue_redraw()
