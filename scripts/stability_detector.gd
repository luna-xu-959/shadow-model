extends Node3D

enum StabilityState { STABLE, WARNING, UNSTABLE }

signal stability_state_changed(new_state: int, old_state: int)

@export var enabled: bool = true

@export_group("检测参数")
@export var warning_margin_ratio: float = 0.3
@export var min_warning_threshold: float = 0.02

@export_group("状态显示")
@export var show_hud: bool = true
@export var show_debug_console: bool = false
@export var hud_position: Vector2 = Vector2(20, 20)
@export var stable_color: Color = Color(0.2, 0.8, 0.3)
@export var warning_color: Color = Color(0.95, 0.7, 0.1)
@export var unstable_color: Color = Color(0.9, 0.2, 0.2)

var center_of_mass_node: Node3D = null
var support_polygon_node: Node3D = null
var skeleton: Skeleton3D = null

var current_state: StabilityState = StabilityState.STABLE
var previous_state: StabilityState = StabilityState.STABLE

var distance_to_edge: float = 0.0
var support_size: float = 0.0
var support_area: float = 0.0
var safe_margin: float = 0.0
var com_in_polygon: bool = true
var support_point_count: int = 0
var left_contact: bool = false
var right_contact: bool = false

var left_foot_pos: Vector3 = Vector3.ZERO
var right_foot_pos: Vector3 = Vector3.ZERO
var com_world_pos: Vector3 = Vector3.ZERO

var hud_layer: CanvasLayer = null

func _ready():
	process_priority = 290

	var parent_node = get_parent()
	if parent_node != null:
		center_of_mass_node = parent_node.find_child("CenterOfMass", true, false) as Node3D
		support_polygon_node = parent_node.find_child("SupportPolygon", true, false) as Node3D
		skeleton = parent_node.find_child("Skeleton3D", true, false) as Skeleton3D

	if center_of_mass_node == null:
		push_warning("StabilityDetector: CenterOfMass 节点未找到")
	if support_polygon_node == null:
		push_warning("StabilityDetector: SupportPolygon 节点未找到")

	if show_hud:
		_create_hud()

func _process(_delta: float):
	_update_debug_info()
	_update_hud()

func _update_debug_info():
	if not enabled:
		return

	if center_of_mass_node == null or support_polygon_node == null:
		_set_state(StabilityState.UNSTABLE)
		return

	# 获取脚部位置
	_update_foot_positions()

	# 获取COM位置
	com_world_pos = center_of_mass_node.com_world_position

	# 获取支撑多边形数据
	var support_points = support_polygon_node.support_polygon_points
	support_point_count = support_points.size()
	left_contact = support_polygon_node.left_foot_contact
	right_contact = support_polygon_node.right_foot_contact

	if support_points.size() < 3:
		_set_state(StabilityState.UNSTABLE)
		support_size = 0.0
		support_area = 0.0
		safe_margin = 0.0
		distance_to_edge = 0.0
		com_in_polygon = false
		return

	var com_xz = Vector2(com_world_pos.x, com_world_pos.z)

	com_in_polygon = support_polygon_node.is_in_support_polygon(com_xz)
	support_size = _estimate_support_size(support_points)
	support_area = _calculate_polygon_area(support_points)
	safe_margin = _calculate_safe_margin(support_points)
	var warning_threshold = max(safe_margin * warning_margin_ratio, min_warning_threshold)
	distance_to_edge = _distance_to_polygon_edge(com_xz, support_points)

	var new_state: StabilityState
	var state_reason: String = ""
	if com_in_polygon:
		if distance_to_edge > warning_threshold:
			new_state = StabilityState.STABLE
			state_reason = "distance_to_edge (%.4f) > warning_threshold (%.4f)" % [distance_to_edge, warning_threshold]
		else:
			new_state = StabilityState.WARNING
			state_reason = "distance_to_edge (%.4f) <= warning_threshold (%.4f)" % [distance_to_edge, warning_threshold]
	else:
		new_state = StabilityState.UNSTABLE
		state_reason = "com_outside_polygon"

	_set_state(new_state)

	if show_debug_console:
		_print_debug_info(com_xz, support_points, warning_threshold, state_reason)

func _print_debug_info(com_xz: Vector2, support_points: PackedVector2Array, warning_threshold: float, state_reason: String):
	var n = support_points.size()
	print("========== Stability Debug ==========")

	# 1. COM 信息
	print("--- COM ---")
	print("  COM World Position: (%.4f, %.4f, %.4f)" % [com_world_pos.x, com_world_pos.y, com_world_pos.z])
	print("  COM XZ: (%.4f, %.4f)" % [com_xz.x, com_xz.y])
	print("  COM In Polygon: ", com_in_polygon)

	# 2. Support Polygon 信息
	print("--- Support Polygon ---")
	print("  Vertex Count: ", n)
	print("  Convex Hull Vertices (in order):")
	for i in range(n):
		var p = support_points[i]
		print("    [%d] (%.4f, %.4f)" % [i, p.x, p.y])
	print("  Support Area: %.6f" % support_area)

	# 顶点平均中心
	var vertex_center = Vector2.ZERO
	if n > 0:
		for p in support_points:
			vertex_center += p
		vertex_center /= float(n)
	print("  Polygon Center (Vertex Avg): (%.4f, %.4f)" % [vertex_center.x, vertex_center.y])

	# 面积质心（额外计算，仅用于对比）
	var area_centroid = _calculate_area_centroid(support_points)
	print("  Polygon Centroid (Area): (%.4f, %.4f)" % [area_centroid.x, area_centroid.y])

	# 3. Distance To Edge 调试（每条边）
	print("--- Distance To Edge (per edge) ---")
	var min_dist = INF
	var closest_edge_idx = -1
	var closest_point = Vector2.ZERO
	for i in range(n):
		var p1 = support_points[i]
		var p2 = support_points[(i + 1) % n]
		var cp = _closest_point_on_segment(com_xz, p1, p2)
		var dist = com_xz.distance_to(cp)
		print("  Edge %d:" % i)
		print("    P1=(%.4f, %.4f)" % [p1.x, p1.y])
		print("    P2=(%.4f, %.4f)" % [p2.x, p2.y])
		print("    Closest Point=(%.4f, %.4f)" % [cp.x, cp.y])
		print("    Distance=%.6f" % dist)
		if dist < min_dist:
			min_dist = dist
			closest_edge_idx = i
			closest_point = cp

	print("  Min Distance = %.6f" % min_dist)
	print("  Closest Edge Index = %d" % closest_edge_idx)
	print("  Closest Point on Edge = (%.4f, %.4f)" % [closest_point.x, closest_point.y])

	# 4. StabilityDetector 判定过程
	print("--- Stability Detector ---")
	print("  Support Size: %.4f" % support_size)
	print("  Safe Margin: %.6f" % safe_margin)
	print("  Warning Threshold: %.6f" % warning_threshold)
	print("  Distance To Edge: %.6f" % distance_to_edge)
	print("  COM In Polygon: ", com_in_polygon)
	print("  Current State: ", get_state_string())
	print("  Reason: ", state_reason)

	print("=====================================")
	print("")

func _calculate_area_centroid(polygon: PackedVector2Array) -> Vector2:
	var n = polygon.size()
	if n < 3:
		return Vector2.ZERO
	var cx: float = 0.0
	var cy: float = 0.0
	var area: float = 0.0
	for i in range(n):
		var j = (i + 1) % n
		var cross = polygon[i].x * polygon[j].y - polygon[j].x * polygon[i].y
		area += cross
		cx += (polygon[i].x + polygon[j].x) * cross
		cy += (polygon[i].y + polygon[j].y) * cross
	area *= 0.5
	if abs(area) < 0.000001:
		return Vector2.ZERO
	cx /= 6.0 * area
	cy /= 6.0 * area
	return Vector2(cx, cy)

func _update_foot_positions():
	if support_polygon_node == null or support_polygon_node.skeleton == null:
		return

	var skel = support_polygon_node.skeleton
	var left_idx = support_polygon_node.left_foot_idx
	var right_idx = support_polygon_node.right_foot_idx

	if left_idx != -1:
		left_foot_pos = skel.to_global(skel.get_bone_global_pose(left_idx).origin)
	if right_idx != -1:
		right_foot_pos = skel.to_global(skel.get_bone_global_pose(right_idx).origin)

func _set_state(new_state: StabilityState):
	if new_state != current_state:
		previous_state = current_state
		current_state = new_state
		emit_signal("stability_state_changed", current_state, previous_state)

func get_state_string() -> String:
	match current_state:
		StabilityState.STABLE:
			return "Stable"
		StabilityState.WARNING:
			return "Warning"
		StabilityState.UNSTABLE:
			return "Unstable"
		_:
			return "Unknown"

func get_state_color() -> Color:
	match current_state:
		StabilityState.STABLE:
			return stable_color
		StabilityState.WARNING:
			return warning_color
		StabilityState.UNSTABLE:
			return unstable_color
		_:
			return Color.WHITE

func _estimate_support_size(polygon: PackedVector2Array) -> float:
	var n = polygon.size()
	if n < 2:
		return 0.0
	var max_dist = 0.0
	for i in range(n):
		for j in range(i + 1, n):
			var dist = polygon[i].distance_to(polygon[j])
			if dist > max_dist:
				max_dist = dist
	return max_dist

func _calculate_polygon_area(polygon: PackedVector2Array) -> float:
	var n = polygon.size()
	if n < 3:
		return 0.0
	var area = 0.0
	for i in range(n):
		var j = (i + 1) % n
		area += polygon[i].x * polygon[j].y
		area -= polygon[j].x * polygon[i].y
	return abs(area) / 2.0

func _calculate_safe_margin(polygon: PackedVector2Array) -> float:
	var n = polygon.size()
	if n < 3:
		return 0.0
	var centroid = _calculate_area_centroid(polygon)
	return _distance_to_polygon_edge(centroid, polygon)

func _distance_to_polygon_edge(point: Vector2, polygon: PackedVector2Array) -> float:
	var n = polygon.size()
	if n < 3:
		return INF
	var min_dist = INF
	for i in range(n):
		var p1 = polygon[i]
		var p2 = polygon[(i + 1) % n]
		var closest = _closest_point_on_segment(point, p1, p2)
		var dist = point.distance_to(closest)
		if dist < min_dist:
			min_dist = dist
	return min_dist

func _closest_point_on_segment(point: Vector2, a: Vector2, b: Vector2) -> Vector2:
	var ab = b - a
	var t = max(0.0, min(1.0, (point - a).dot(ab) / ab.length_squared()))
	return a + ab * t

func _create_hud():
	hud_layer = CanvasLayer.new()
	hud_layer.name = "StabilityHUD"
	hud_layer.layer = 12
	get_tree().root.add_child.call_deferred(hud_layer)

	var panel = Panel.new()
	panel.name = "StabilityPanel"
	panel.position = hud_position
	panel.size = Vector2(340, 370)
	panel.modulate = Color(1, 1, 1, 0.9)
	hud_layer.add_child.call_deferred(panel)

	var y := 10
	var h := 22

	var title = Label.new()
	title.name = "TitleLabel"
	title.position = Vector2(10, y)
	title.text = "=== 稳定性检测调试信息 ==="
	title.add_theme_color_override("font_color", Color(0.1, 0.1, 0.4))
	title.add_theme_font_size_override("font_size", 13)
	panel.add_child.call_deferred(title)
	y += h + 6

	var state_label = Label.new()
	state_label.name = "StateLabel"
	state_label.position = Vector2(10, y)
	state_label.text = "状态: Stable"
	state_label.add_theme_font_size_override("font_size", 12)
	panel.add_child.call_deferred(state_label)
	y += h + 4

	var support_count = Label.new()
	support_count.name = "SupportCountLabel"
	support_count.position = Vector2(10, y)
	support_count.text = "Support Points Count: 0"
	support_count.add_theme_color_override("font_color", Color(0.2, 0.2, 0.2))
	support_count.add_theme_font_size_override("font_size", 11)
	panel.add_child.call_deferred(support_count)
	y += h

	var left_contact_label = Label.new()
	left_contact_label.name = "LeftContactLabel"
	left_contact_label.position = Vector2(10, y)
	left_contact_label.text = "Left Foot Contact: false"
	left_contact_label.add_theme_font_size_override("font_size", 11)
	panel.add_child.call_deferred(left_contact_label)
	y += h

	var right_contact_label = Label.new()
	right_contact_label.name = "RightContactLabel"
	right_contact_label.position = Vector2(10, y)
	right_contact_label.text = "Right Foot Contact: false"
	right_contact_label.add_theme_font_size_override("font_size", 11)
	panel.add_child.call_deferred(right_contact_label)
	y += h + 2

	var left_pos_label = Label.new()
	left_pos_label.name = "LeftPosLabel"
	left_pos_label.position = Vector2(10, y)
	left_pos_label.text = "Left Foot Position: (0.00, 0.00, 0.00)"
	left_pos_label.add_theme_color_override("font_color", Color(0.3, 0.3, 0.5))
	left_pos_label.add_theme_font_size_override("font_size", 11)
	panel.add_child.call_deferred(left_pos_label)
	y += h

	var right_pos_label = Label.new()
	right_pos_label.name = "RightPosLabel"
	right_pos_label.position = Vector2(10, y)
	right_pos_label.text = "Right Foot Position: (0.00, 0.00, 0.00)"
	right_pos_label.add_theme_color_override("font_color", Color(0.3, 0.3, 0.5))
	right_pos_label.add_theme_font_size_override("font_size", 11)
	panel.add_child.call_deferred(right_pos_label)
	y += h + 2

	var vertices_label = Label.new()
	vertices_label.name = "VerticesLabel"
	vertices_label.position = Vector2(10, y)
	vertices_label.text = "Vertices(x,z): [--]"
	vertices_label.add_theme_color_override("font_color", Color(0.3, 0.4, 0.3))
	vertices_label.add_theme_font_size_override("font_size", 10)
	panel.add_child.call_deferred(vertices_label)
	y += h

	var area_label = Label.new()
	area_label.name = "AreaLabel"
	area_label.position = Vector2(10, y)
	area_label.text = "Support Polygon Area: 0.0000"
	area_label.add_theme_color_override("font_color", Color(0.2, 0.2, 0.2))
	area_label.add_theme_font_size_override("font_size", 11)
	panel.add_child.call_deferred(area_label)
	y += h

	var safe_margin_label = Label.new()
	safe_margin_label.name = "SafeMarginLabel"
	safe_margin_label.position = Vector2(10, y)
	safe_margin_label.text = "Safe Margin: 0.0000"
	safe_margin_label.add_theme_color_override("font_color", Color(0.2, 0.3, 0.5))
	safe_margin_label.add_theme_font_size_override("font_size", 11)
	panel.add_child.call_deferred(safe_margin_label)
	y += h + 2

	var com_label = Label.new()
	com_label.name = "COMLabel"
	com_label.position = Vector2(10, y)
	com_label.text = "Current COM: (0.00, 0.00, 0.00)"
	com_label.add_theme_color_override("font_color", Color(0.8, 0.3, 0.2))
	com_label.add_theme_font_size_override("font_size", 11)
	panel.add_child.call_deferred(com_label)
	y += h

	var dist_label = Label.new()
	dist_label.name = "DistLabel"
	dist_label.position = Vector2(10, y)
	dist_label.text = "Distance To Support Edge: 0.00"
	dist_label.add_theme_color_override("font_color", Color(0.2, 0.2, 0.2))
	dist_label.add_theme_font_size_override("font_size", 11)
	panel.add_child.call_deferred(dist_label)

func _update_hud():
	if hud_layer == null or not show_hud:
		return

	var panel = hud_layer.get_node_or_null("StabilityPanel")
	if panel == null:
		return

	var state_label = panel.get_node_or_null("StateLabel")
	if state_label != null:
		if center_of_mass_node == null or support_polygon_node == null:
			state_label.text = "状态: 初始化中..."
			state_label.add_theme_color_override("font_color", Color(0.5, 0.5, 0.5))
		else:
			state_label.text = "状态: " + get_state_string()
			state_label.add_theme_color_override("font_color", get_state_color())

	var support_count = panel.get_node_or_null("SupportCountLabel")
	if support_count != null:
		support_count.text = "Support Points Count: %d" % support_point_count

	var left_contact_label = panel.get_node_or_null("LeftContactLabel")
	if left_contact_label != null:
		left_contact_label.text = "Left Foot Contact: %s" % ("true" if left_contact else "false")
		left_contact_label.add_theme_color_override("font_color",
			Color(0.2, 0.6, 0.2) if left_contact else Color(0.5, 0.2, 0.2))

	var right_contact_label = panel.get_node_or_null("RightContactLabel")
	if right_contact_label != null:
		right_contact_label.text = "Right Foot Contact: %s" % ("true" if right_contact else "false")
		right_contact_label.add_theme_color_override("font_color",
			Color(0.2, 0.6, 0.2) if right_contact else Color(0.5, 0.2, 0.2))

	var left_pos_label = panel.get_node_or_null("LeftPosLabel")
	if left_pos_label != null:
		left_pos_label.text = "Left Foot Position: (%.2f, %.2f, %.2f)" % [left_foot_pos.x, left_foot_pos.y, left_foot_pos.z]

	var right_pos_label = panel.get_node_or_null("RightPosLabel")
	if right_pos_label != null:
		right_pos_label.text = "Right Foot Position: (%.2f, %.2f, %.2f)" % [right_foot_pos.x, right_foot_pos.y, right_foot_pos.z]

	var vertices_label = panel.get_node_or_null("VerticesLabel")
	if vertices_label != null:
		if support_point_count < 3:
			vertices_label.text = "Support Polygon Vertices: [--]"
		else:
			var vertices_str = ""
			var points = support_polygon_node.support_polygon_points
			for i in range(min(points.size(), 8)):
				if i > 0:
					vertices_str += ", "
				vertices_str += "(%.2f,%.2f)" % [points[i].x, points[i].y]
			if points.size() > 8:
				vertices_str += "..."
			vertices_label.text = "Vertices(x,z): [%s]" % vertices_str

	var area_label = panel.get_node_or_null("AreaLabel")
	if area_label != null:
		if support_point_count < 3:
			area_label.text = "Support Polygon Area: --"
		else:
			area_label.text = "Support Polygon Area: %.4f" % support_area

	var safe_margin_label = panel.get_node_or_null("SafeMarginLabel")
	if safe_margin_label != null:
		if support_point_count < 3:
			safe_margin_label.text = "Safe Margin: --"
		else:
			safe_margin_label.text = "Safe Margin: %.4f" % safe_margin

	var com_label = panel.get_node_or_null("COMLabel")
	if com_label != null:
		com_label.text = "Current COM: (%.2f, %.2f, %.2f)" % [com_world_pos.x, com_world_pos.y, com_world_pos.z]

	var dist_label = panel.get_node_or_null("DistLabel")
	if dist_label != null:
		if support_point_count < 3:
			dist_label.text = "Distance To Support Edge: --"
		else:
			var status = "inside" if com_in_polygon else "OUTSIDE"
			dist_label.text = "Distance To Support Edge: %.3f (%s)" % [distance_to_edge, status]
			dist_label.add_theme_color_override("font_color",
				Color(0.2, 0.5, 0.2) if com_in_polygon else Color(0.8, 0.3, 0.2))