extends Node3D
# fall_detector.gd - 摔倒判定系统
#
# 基于 StabilityDetector 的 COM 位置和支撑区域数据，判定是否进入 Fall（摔倒）状态。
#
# 摔倒条件（当前阶段默认关闭，待跌倒动画/Ragdoll 完成后再启用）：
# 1. COM 持续离开支撑区域超过 com_outside_duration_threshold 秒
# 2. 且 COM 距支撑边界超过 min_com_outside_distance 米
# 3. 或 COM 距支撑边界超过 max_com_distance 米（瞬时严重失衡）
#
# 进入 Fall 后：
# - body_tilt.gd 用脊柱/骨盆倾斜模拟倒下（无需 AnimationPlayer 跌倒动画）
# - Ragdoll 默认关闭，不依赖物理布娃娃
# - FALLEN 后锁定操作，按 R 重置
#
# 设计为纯观察者：不修改任何骨骼、COM、SupportPolygon、StabilityDetector 逻辑。
# 仅读取数据并控制 character_pose.gd 的处理开关。

enum FallState { STANDING, FALLING, FALLEN }
enum FallDirection { FORWARD, BACKWARD, LEFT, RIGHT }

signal fall_entered(fall_info: Dictionary)
signal falling_started(fall_info: Dictionary)

@export var enabled: bool = true  # 重心严重偏离支撑区时触发摔倒

@export_group("摔倒判定参数")
@export var com_outside_duration_threshold: float = 0.6
@export var min_com_outside_distance: float = 0.05
@export var max_com_distance: float = 0.22
@export var unstable_fall_duration_threshold: float = 0.35
@export var require_unstable_state: bool = false
@export var falling_duration: float = 1.0
@export var ignore_fall_while_controlling: bool = true
@export var lock_controls_on_fall: bool = false
@export var recovery_immunity_duration: float = 1.2

@export_group("状态显示")
@export var show_hud: bool = true
@export var hud_position: Vector2 = Vector2(20, 560)
@export var standing_color: Color = Color(0.2, 0.8, 0.3)
@export var fallen_color: Color = Color(0.9, 0.2, 0.2)

# StabilityDetector.StabilityState 数值常量（跨脚本枚举用数值比较，避免加载顺序问题）
const _STATE_STABLE: int = 0
const _STATE_WARNING: int = 1
const _STATE_UNSTABLE: int = 2

var stability_detector_node: Node3D = null
var support_polygon_node: Node3D = null
var center_of_mass_node: Node3D = null
var character_pose_node: Node3D = null
var skeleton: Skeleton3D = null

var fall_state: FallState = FallState.STANDING

# COM 离开支撑区域的累计时间
var com_outside_timer: float = 0.0
var unstable_timer: float = 0.0
var recovery_immunity_timer: float = 0.0

# FALLING 状态计时器
var falling_timer: float = 0.0

# 上一帧 COM 位置（用于计算 COM 速度）
var prev_com_pos: Vector3 = Vector3.ZERO
var prev_com_valid: bool = false

# 骨盆骨骼索引
var hips_idx: int = -1
# 上一帧骨盆位置（用于计算骨盆速度）
var prev_hips_pos: Vector3 = Vector3.ZERO
var prev_hips_valid: bool = false
# 上一帧骨盆旋转四元数（用于计算角速度）
var prev_hips_quat: Quaternion = Quaternion.IDENTITY
var prev_hips_rot_valid: bool = false

# 倒地方向
var fall_direction: FallDirection = FallDirection.FORWARD

# 进入 Fall 时记录的数据快照
var fall_snapshot: Dictionary = {}

# 实时速度数据（每帧更新，供外部读取）
var com_velocity: Vector3 = Vector3.ZERO
var hips_velocity: Vector3 = Vector3.ZERO
var body_angular_velocity: Vector3 = Vector3.ZERO
var com_direction: Vector3 = Vector3.ZERO  # COM 相对支撑区域中心的方向（水平）

# 当前 COM 距离支撑区域（COM 在外部时为到边界的距离，在内部时为 0）
var com_distance_from_support: float = 0.0

var hud_layer: CanvasLayer = null

func _ready():
	# 在 StabilityDetector(290) 和 StabilityRecovery(300) 之后运行
	process_priority = 310

	var parent_node = get_parent()
	if parent_node != null:
		stability_detector_node = parent_node.find_child("StabilityDetector", true, false) as Node3D
		support_polygon_node = parent_node.find_child("SupportPolygon", true, false) as Node3D
		center_of_mass_node = parent_node.find_child("CenterOfMass", true, false) as Node3D
		character_pose_node = parent_node  # Character 节点挂载 character_pose.gd
		skeleton = parent_node.find_child("Skeleton3D", true, false) as Skeleton3D

	if stability_detector_node == null:
		push_warning("FallDetector: StabilityDetector 节点未找到")
	if center_of_mass_node == null:
		push_warning("FallDetector: CenterOfMass 节点未找到")
	if character_pose_node == null:
		push_warning("FallDetector: Character 节点未找到")

	# 查找骨盆骨骼索引
	if skeleton != null:
		var hips_names = ["Hips", "mixamorig:Hips", "mixamorig_Hips"]
		for n in hips_names:
			var idx = skeleton.find_bone(n)
			if idx != -1:
				hips_idx = idx
				break
		if hips_idx == -1:
			push_warning("FallDetector: Hips 骨骼未找到，骨盆速度/角速度将为零")

	if show_hud:
		_create_hud()

	set_process_input(true)

func _input(event: InputEvent):
	if event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_R:
			request_recovery()
			return

func _should_skip_fall_detection() -> bool:
	if recovery_immunity_timer > 0.0:
		return true
	if fall_state != FallState.STANDING:
		return true
	if not ignore_fall_while_controlling:
		return false
	if character_pose_node == null:
		return false

	# 正在迈步：COM 暂时离开支撑区是正常动作
	if character_pose_node.step_state != character_pose_node.StepState.NONE:
		return true

	# 正在拖鼠标控制四肢（松手后 carry 姿态允许判定摔倒）
	if character_pose_node.is_mouse_controlling:
		if character_pose_node.has_method("_has_mouse_drag") and character_pose_node._has_mouse_drag():
			return true
	if character_pose_node.is_right_mouse_controlling:
		if character_pose_node.has_method("_has_mouse_drag") and character_pose_node._has_mouse_drag(true):
			return true

	return false

func request_recovery() -> void:
	if fall_state == FallState.STANDING:
		return
	_reset_fall_state()

func _reset_fall_state():
	fall_state = FallState.STANDING
	falling_timer = 0.0
	com_outside_timer = 0.0
	unstable_timer = 0.0
	recovery_immunity_timer = recovery_immunity_duration
	if character_pose_node != null:
		if character_pose_node.has_method("reset_after_fall"):
			character_pose_node.reset_after_fall()
		elif character_pose_node.has_method("set_input_enabled"):
			character_pose_node.set_input_enabled(true)
		else:
			character_pose_node.set_process(true)
			character_pose_node.set_process_input(true)

func _process(delta: float):
	if not enabled:
		return

	if recovery_immunity_timer > 0.0:
		recovery_immunity_timer = max(recovery_immunity_timer - delta, 0.0)

	# 读取 COM 世界位置
	var com_pos: Vector3 = Vector3.ZERO
	if center_of_mass_node != null:
		com_pos = center_of_mass_node.com_world_position

	# 读取支撑多边形与 COM 是否在内部
	var com_in_polygon: bool = false
	if stability_detector_node != null:
		com_in_polygon = stability_detector_node.com_in_polygon

	var support_points: PackedVector2Array = PackedVector2Array()
	if support_polygon_node != null:
		support_points = support_polygon_node.support_polygon_points

	# 计算 COM 距离支撑区域
	var com_xz = Vector2(com_pos.x, com_pos.z)
	com_distance_from_support = _compute_com_distance_from_support(com_xz, support_points, com_in_polygon)

	# 计算 COM 方向（从支撑区域中心指向 COM 的水平方向）
	com_direction = _compute_com_direction(com_xz, support_points)

	# 计算实时速度（COM 速度、骨盆速度、身体角速度）
	_update_velocities(delta, com_pos)

	# 摔倒判定（仅在 STANDING 状态下检测）
	if fall_state == FallState.STANDING:
		if _should_skip_fall_detection():
			com_outside_timer = 0.0
			unstable_timer = 0.0
		elif not com_in_polygon and com_distance_from_support >= min_com_outside_distance:
			com_outside_timer += delta
		else:
			com_outside_timer = 0.0

		if not _should_skip_fall_detection():
			var is_unstable: bool = true
			if require_unstable_state and stability_detector_node != null:
				is_unstable = stability_detector_node.current_state >= _STATE_WARNING

			if stability_detector_node != null and stability_detector_node.current_state == _STATE_UNSTABLE:
				unstable_timer += delta
			else:
				unstable_timer = 0.0

			var severe_distance: bool = is_unstable and com_distance_from_support >= max_com_distance
			var mild_outside: bool = is_unstable and not com_in_polygon and com_distance_from_support >= min_com_outside_distance
			var duration_exceeded: bool = com_outside_timer >= com_outside_duration_threshold
			var unstable_duration_exceeded: bool = unstable_timer >= unstable_fall_duration_threshold

			if severe_distance or (mild_outside and duration_exceeded) or unstable_duration_exceeded:
				_enter_falling()
	elif fall_state == FallState.FALLING:
		# FALLING 状态：正在跌倒过程中，持续更新速度数据
		com_outside_timer = 0.0
		unstable_timer = 0.0
		falling_timer += delta
		if falling_timer >= falling_duration:
			_enter_fallen()
	else:
		# FALLEN 状态：已倒地，不再判定，仅持续更新速度数据用于监控
		com_outside_timer = 0.0

	# 保存本帧 COM 位置、骨盆位置/旋转供下一帧使用
	prev_com_pos = com_pos
	prev_com_valid = true

	if skeleton != null and hips_idx != -1:
		var hips_global = skeleton.get_bone_global_pose(hips_idx)
		var hips_world_pos = skeleton.to_global(hips_global.origin)
		prev_hips_pos = hips_world_pos
		prev_hips_valid = true
		prev_hips_quat = hips_global.basis.get_rotation_quaternion()
		prev_hips_rot_valid = true

	_update_hud()

# === COM 距离支撑区域计算 ===

func _compute_com_distance_from_support(com_xz: Vector2, support_points: PackedVector2Array, com_in_poly: bool) -> float:
	if com_in_poly:
		return 0.0
	# COM 在支撑区域外
	if support_points.size() == 0:
		return INF
	if support_points.size() < 3:
		# 1~2 个点：距离最近点
		var min_d: float = INF
		for p in support_points:
			var d = com_xz.distance_to(p)
			if d < min_d:
				min_d = d
		return min_d
	# 3+ 个点：复用 StabilityDetector 的 distance_to_edge（COM 在外部时即为到支撑区域边界的距离）
	if stability_detector_node != null:
		return stability_detector_node.distance_to_edge
	# fallback: 自行计算
	return _distance_to_polygon_edge(com_xz, support_points)

func _distance_to_polygon_edge(point: Vector2, polygon: PackedVector2Array) -> float:
	var n = polygon.size()
	if n < 3:
		return INF
	var min_dist: float = INF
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
	var ab_len_sq = ab.length_squared()
	if ab_len_sq < 0.000001:
		return a
	var t = clamp((point - a).dot(ab) / ab_len_sq, 0.0, 1.0)
	return a + ab * t

# === COM 方向计算 ===

func _compute_com_direction(com_xz: Vector2, support_points: PackedVector2Array) -> Vector3:
	if support_points.size() == 0:
		return Vector3.ZERO
	var poly_center = Vector2.ZERO
	for p in support_points:
		poly_center += p
	poly_center /= float(support_points.size())
	var offset = com_xz - poly_center
	var dir3 = Vector3(offset.x, 0.0, offset.y)
	if dir3.length() > 0.001:
		return dir3.normalized()
	return Vector3.ZERO

# === 速度计算 ===

func _update_velocities(delta: float, com_pos: Vector3):
	# COM 速度
	if prev_com_valid and delta > 0.0001:
		com_velocity = (com_pos - prev_com_pos) / delta
	else:
		com_velocity = Vector3.ZERO

	# 骨盆速度和身体角速度
	if skeleton != null and hips_idx != -1:
		var hips_global = skeleton.get_bone_global_pose(hips_idx)
		var hips_world_pos = skeleton.to_global(hips_global.origin)
		var hips_quat = hips_global.basis.get_rotation_quaternion()

		if prev_hips_valid and delta > 0.0001:
			hips_velocity = (hips_world_pos - prev_hips_pos) / delta
		else:
			hips_velocity = Vector3.ZERO

		if prev_hips_rot_valid and delta > 0.0001:
			body_angular_velocity = _compute_angular_velocity(prev_hips_quat, hips_quat, delta)
		else:
			body_angular_velocity = Vector3.ZERO
	else:
		hips_velocity = Vector3.ZERO
		body_angular_velocity = Vector3.ZERO

func _compute_angular_velocity(prev_q: Quaternion, curr_q: Quaternion, delta: float) -> Vector3:
	# delta_q = curr * prev^(-1)  表示从 prev 到 curr 的旋转
	var delta_q = curr_q * prev_q.inverse()
	# 处理四元数双重覆盖：确保取最短路径
	if delta_q.w < 0.0:
		delta_q.x = -delta_q.x
		delta_q.y = -delta_q.y
		delta_q.z = -delta_q.z
		delta_q.w = -delta_q.w
	var angle: float = 2.0 * acos(clamp(delta_q.w, -1.0, 1.0))
	if angle < 0.0001:
		return Vector3.ZERO
	var axis = Vector3(delta_q.x, delta_q.y, delta_q.z)
	if axis.length() < 0.0001:
		return Vector3.ZERO
	axis = axis.normalized()
	return axis * (angle / delta)

# === 摔倒进入 ===

func _enter_falling():
	fall_state = FallState.FALLING
	falling_timer = 0.0

	# 倾倒过程中仍允许 body_tilt 驱动；完全倒地(FALLEN)后再锁定操作
	# 判断倒地方向
	fall_direction = _compute_fall_direction()

	# 记录摔倒瞬间的数据快照
	fall_snapshot = {
		"com_direction": com_direction,
		"com_velocity": com_velocity,
		"hips_velocity": hips_velocity,
		"body_angular_velocity": body_angular_velocity,
		"com_distance_from_support": com_distance_from_support,
		"com_outside_duration": com_outside_timer,
		"fall_direction": fall_direction,
		"timestamp": Time.get_ticks_msec() / 1000.0,
	}
	emit_signal("falling_started", fall_snapshot)
	emit_signal("fall_entered", fall_snapshot)

	print("===== FallDetector: 进入 Falling 状态 =====")
	print("  倒地方向: %s" % get_fall_direction_string())
	print("  COM 方向: (%.4f, %.4f, %.4f)" % [com_direction.x, com_direction.y, com_direction.z])
	print("  COM 速度: (%.4f, %.4f, %.4f)" % [com_velocity.x, com_velocity.y, com_velocity.z])
	print("  骨盆速度: (%.4f, %.4f, %.4f)" % [hips_velocity.x, hips_velocity.y, hips_velocity.z])
	print("  身体角速度: (%.4f, %.4f, %.4f)" % [body_angular_velocity.x, body_angular_velocity.y, body_angular_velocity.z])
	print("  COM 距支撑区域: %.4f" % com_distance_from_support)
	print("  COM 离开持续: %.3fs" % com_outside_timer)
	print("=======================================")
	print("FallDetector: 无跌倒动画，由 BodyTilt 倾斜表现倒下，方向: %s" % get_fall_direction_string())

# === 进入 FALLEN 状态 ===

func _enter_fallen():
	fall_state = FallState.FALLEN
	if character_pose_node != null and character_pose_node.has_method("on_fallen"):
		character_pose_node.on_fallen()
	elif lock_controls_on_fall and character_pose_node != null and character_pose_node.has_method("set_input_enabled"):
		character_pose_node.set_input_enabled(false)
	print("===== FallDetector: 进入 Fallen 状态 =====")
	print("  倒地方向: %s" % get_fall_direction_string())
	print("  FALLING 持续: %.3fs" % falling_timer)
	print("=======================================")

# === 倒地方向判断 ===

func _compute_fall_direction() -> FallDirection:
	# 获取角色前向和右向（水平方向）
	var char_forward: Vector3 = Vector3.FORWARD
	var char_right: Vector3 = Vector3.RIGHT
	if character_pose_node != null:
		char_forward = character_pose_node.global_transform.basis.z
		char_forward.y = 0.0
		if char_forward.length() > 0.001:
			char_forward = char_forward.normalized()
		char_right = character_pose_node.global_transform.basis.x
		char_right.y = 0.0
		if char_right.length() > 0.001:
			char_right = char_right.normalized()

	# COM 速度水平分量
	var com_vel_xz = com_velocity
	com_vel_xz.y = 0.0

	# 如果 COM 速度太小，使用 COM 方向（相对支撑区域中心的偏移方向）作为 fallback
	var fall_vec: Vector3
	if com_vel_xz.length() > 0.01:
		fall_vec = com_vel_xz.normalized()
	else:
		fall_vec = com_direction
		if fall_vec.length() < 0.001:
			fall_vec = char_forward

	# 将跌倒方向投影到角色的前后轴和左右轴
	var forward_component: float = fall_vec.dot(char_forward)
	var right_component: float = fall_vec.dot(char_right)

	# 比较绝对值，取更大的分量作为主要跌倒方向
	if abs(forward_component) >= abs(right_component):
		# 前后方向为主
		if forward_component >= 0:
			return FallDirection.FORWARD
		else:
			return FallDirection.BACKWARD
	else:
		# 左右方向为主
		if right_component >= 0:
			return FallDirection.RIGHT
		else:
			return FallDirection.LEFT

func get_fall_direction_string() -> String:
	match fall_direction:
		FallDirection.FORWARD:
			return "前倒"
		FallDirection.BACKWARD:
			return "后倒"
		FallDirection.LEFT:
			return "左倒"
		FallDirection.RIGHT:
			return "右倒"
		_:
			return "未知"

# === 状态查询 ===

func get_fall_state_string() -> String:
	match fall_state:
		FallState.STANDING:
			return "Standing"
		FallState.FALLING:
			return "Falling"
		FallState.FALLEN:
			return "Fallen"
		_:
			return "Unknown"

# === HUD ===

func _create_hud():
	hud_layer = CanvasLayer.new()
	hud_layer.name = "FallDetectorHUD"
	hud_layer.layer = 12
	get_tree().root.add_child.call_deferred(hud_layer)

	var panel = Panel.new()
	panel.name = "FallPanel"
	panel.position = hud_position
	panel.size = Vector2(340, 220)
	panel.modulate = Color(1, 1, 1, 0.9)
	hud_layer.add_child.call_deferred(panel)

	var y := 10
	var h := 18

	var title = Label.new()
	title.name = "TitleLabel"
	title.position = Vector2(10, y)
	title.text = "=== 摔倒判定系统 ==="
	title.add_theme_color_override("font_color", Color(0.4, 0.1, 0.1))
	title.add_theme_font_size_override("font_size", 13)
	panel.add_child.call_deferred(title)
	y += h + 6

	var state_label = Label.new()
	state_label.name = "FallStateLabel"
	state_label.position = Vector2(10, y)
	state_label.text = "状态: Standing"
	state_label.add_theme_font_size_override("font_size", 12)
	panel.add_child.call_deferred(state_label)
	y += h + 2

	var timer_label = Label.new()
	timer_label.name = "OutsideTimerLabel"
	timer_label.position = Vector2(10, y)
	timer_label.text = "COM 离开持续: 0.00s / 0.50s"
	timer_label.add_theme_color_override("font_color", Color(0.3, 0.3, 0.3))
	timer_label.add_theme_font_size_override("font_size", 11)
	panel.add_child.call_deferred(timer_label)
	y += h

	var dist_label = Label.new()
	dist_label.name = "DistanceLabel"
	dist_label.position = Vector2(10, y)
	dist_label.text = "COM 距支撑区域: 0.000 (max 0.500)"
	dist_label.add_theme_color_override("font_color", Color(0.3, 0.3, 0.3))
	dist_label.add_theme_font_size_override("font_size", 11)
	panel.add_child.call_deferred(dist_label)
	y += h + 2

	var com_vel_label = Label.new()
	com_vel_label.name = "ComVelLabel"
	com_vel_label.position = Vector2(10, y)
	com_vel_label.text = "COM 速度: (0.00, 0.00, 0.00)"
	com_vel_label.add_theme_color_override("font_color", Color(0.3, 0.4, 0.5))
	com_vel_label.add_theme_font_size_override("font_size", 11)
	panel.add_child.call_deferred(com_vel_label)
	y += h

	var hips_vel_label = Label.new()
	hips_vel_label.name = "HipsVelLabel"
	hips_vel_label.position = Vector2(10, y)
	hips_vel_label.text = "骨盆速度: (0.00, 0.00, 0.00)"
	hips_vel_label.add_theme_color_override("font_color", Color(0.3, 0.4, 0.5))
	hips_vel_label.add_theme_font_size_override("font_size", 11)
	panel.add_child.call_deferred(hips_vel_label)
	y += h

	var ang_vel_label = Label.new()
	ang_vel_label.name = "AngVelLabel"
	ang_vel_label.position = Vector2(10, y)
	ang_vel_label.text = "身体角速度: (0.00, 0.00, 0.00)"
	ang_vel_label.add_theme_color_override("font_color", Color(0.3, 0.4, 0.5))
	ang_vel_label.add_theme_font_size_override("font_size", 11)
	panel.add_child.call_deferred(ang_vel_label)
	y += h

	var dir_label = Label.new()
	dir_label.name = "ComDirLabel"
	dir_label.position = Vector2(10, y)
	dir_label.text = "COM 方向: (0.00, 0.00, 0.00)"
	dir_label.add_theme_color_override("font_color", Color(0.5, 0.3, 0.3))
	dir_label.add_theme_font_size_override("font_size", 11)
	panel.add_child.call_deferred(dir_label)
	y += h + 2

	var fall_dir_label = Label.new()
	fall_dir_label.name = "FallDirectionLabel"
	fall_dir_label.position = Vector2(10, y)
	fall_dir_label.text = "倒地方向: --"
	fall_dir_label.add_theme_color_override("font_color", Color(0.8, 0.3, 0.1))
	fall_dir_label.add_theme_font_size_override("font_size", 12)
	panel.add_child.call_deferred(fall_dir_label)

func _update_hud():
	if hud_layer == null or not show_hud:
		return

	var panel = hud_layer.get_node_or_null("FallPanel")
	if panel == null:
		return

	var state_label = panel.get_node_or_null("FallStateLabel")
	if state_label != null:
		match fall_state:
			FallState.STANDING:
				state_label.text = "状态: Standing"
				state_label.add_theme_color_override("font_color", standing_color)
			FallState.FALLING:
				state_label.text = "状态: Falling"
				state_label.add_theme_color_override("font_color", Color(0.95, 0.5, 0.1))
			FallState.FALLEN:
				state_label.text = "状态: FALLEN"
				state_label.add_theme_color_override("font_color", fallen_color)
			_:
				state_label.text = "状态: Unknown"
				state_label.add_theme_color_override("font_color", Color(0.5, 0.5, 0.5))

	var timer_label = panel.get_node_or_null("OutsideTimerLabel")
	if timer_label != null:
		if fall_state == FallState.FALLING or fall_state == FallState.FALLEN:
			timer_label.text = "摔倒时 COM 离开持续: %.2fs" % com_outside_timer
		else:
			timer_label.text = "COM 离开持续: %.2fs / %.2fs" % [com_outside_timer, com_outside_duration_threshold]

	var dist_label = panel.get_node_or_null("DistanceLabel")
	if dist_label != null:
		var dist_str = "INF"
		if com_distance_from_support < 1e9:
			dist_str = "%.3f" % com_distance_from_support
		if fall_state == FallState.FALLING or fall_state == FallState.FALLEN:
			dist_label.text = "摔倒时 COM 距支撑区域: %s" % dist_str
		else:
			dist_label.text = "COM 距支撑区域: %s (max %.3f)" % [dist_str, max_com_distance]

	var com_vel_label = panel.get_node_or_null("ComVelLabel")
	if com_vel_label != null:
		com_vel_label.text = "COM 速度: (%.2f, %.2f, %.2f)" % [com_velocity.x, com_velocity.y, com_velocity.z]

	var hips_vel_label = panel.get_node_or_null("HipsVelLabel")
	if hips_vel_label != null:
		hips_vel_label.text = "骨盆速度: (%.2f, %.2f, %.2f)" % [hips_velocity.x, hips_velocity.y, hips_velocity.z]

	var ang_vel_label = panel.get_node_or_null("AngVelLabel")
	if ang_vel_label != null:
		ang_vel_label.text = "身体角速度: (%.2f, %.2f, %.2f)" % [body_angular_velocity.x, body_angular_velocity.y, body_angular_velocity.z]

	var dir_label = panel.get_node_or_null("ComDirLabel")
	if dir_label != null:
		dir_label.text = "COM 方向: (%.2f, %.2f, %.2f)" % [com_direction.x, com_direction.y, com_direction.z]

	var fall_dir_label = panel.get_node_or_null("FallDirectionLabel")
	if fall_dir_label != null:
		if fall_state == FallState.FALLING or fall_state == FallState.FALLEN:
			fall_dir_label.text = "倒地方向: %s" % get_fall_direction_string()
		else:
			fall_dir_label.text = "倒地方向: --"
