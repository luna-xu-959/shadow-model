extends Node3D
# com_body_control.gd - COM控制身体系统
# 根据重心(COM)位置和支撑多边形自动调整身体姿态
# 当COM接近支撑区域边缘时，身体自动调整使COM回到支撑区域内
# 调整部位：骨盆(Hips)位移 + 脊柱(Spine)旋转 + 肩膀(Shoulders)旋转 + 头部(Head)旋转
# 使用平滑插值，不瞬移，不实现摔倒

@export var enabled: bool = true
@export var show_debug_console: bool = false

# === 支撑区域检测参数 ===
@export_group("支撑区域")
@export var ground_y: float = 0.0
@export var edge_margin_ratio: float = 0.25
@export var min_edge_threshold: float = 0.02

# === 骨盆调整参数 ===
@export_group("骨盆调整")
@export var hips_adjust_strength: float = 0.35
@export var max_hips_offset: float = 0.06
@export var hips_smooth_speed: float = 8.0

# === 脊柱调整参数 ===
@export_group("脊柱调整")
@export var spine_adjust_strength: float = 0.6
@export var max_spine_tilt_deg: float = 12.0
@export var spine_smooth_speed: float = 10.0

# === 肩膀调整参数 ===
@export_group("肩膀调整")
@export var shoulder_adjust_strength: float = 0.5
@export var max_shoulder_tilt_deg: float = 8.0
@export var shoulder_smooth_speed: float = 12.0

# === 头部调整参数 ===
@export_group("头部调整")
@export var head_adjust_strength: float = 0.3
@export var max_head_tilt_deg: float = 5.0
@export var head_smooth_speed: float = 15.0

var skeleton: Skeleton3D = null

# 骨骼索引
var hips_idx: int = -1
var spine_idx: int = -1
var chest_idx: int = -1
var neck_idx: int = -1
var head_idx: int = -1
var left_shoulder_idx: int = -1
var right_shoulder_idx: int = -1

# 静止参考姿态
var hips_rest_local: Transform3D = Transform3D.IDENTITY
var spine_rest_local: Transform3D = Transform3D.IDENTITY
var chest_rest_local: Transform3D = Transform3D.IDENTITY
var neck_rest_local: Transform3D = Transform3D.IDENTITY
var head_rest_local: Transform3D = Transform3D.IDENTITY
var left_shoulder_rest_local: Transform3D = Transform3D.IDENTITY
var right_shoulder_rest_local: Transform3D = Transform3D.IDENTITY

# 父骨骼索引
var hips_parent_idx: int = -1
var spine_parent_idx: int = -1
var chest_parent_idx: int = -1
var neck_parent_idx: int = -1
var head_parent_idx: int = -1
var left_shoulder_parent_idx: int = -1
var right_shoulder_parent_idx: int = -1

# 当前调整值
var current_hips_offset: Vector3 = Vector3.ZERO
var target_hips_offset: Vector3 = Vector3.ZERO

var current_spine_tilt_x: float = 0.0
var current_spine_tilt_z: float = 0.0
var target_spine_tilt_x: float = 0.0
var target_spine_tilt_z: float = 0.0

var current_left_shoulder_tilt: float = 0.0
var current_right_shoulder_tilt: float = 0.0
var target_left_shoulder_tilt: float = 0.0
var target_right_shoulder_tilt: float = 0.0

var current_head_tilt_x: float = 0.0
var current_head_tilt_z: float = 0.0
var target_head_tilt_x: float = 0.0
var target_head_tilt_z: float = 0.0

# 外部引用
var center_of_mass_node: Node3D = null
var support_polygon_node: Node3D = null
var stability_detector_node: Node3D = null
var fall_detector_node: Node3D = null
var character_pose_node: Node3D = null

# 反向缩放系数
var world_to_skeleton_scale: float = 1.0

# skeleton空间中角色的前方方向（-Z）
const SKELETON_FORWARD := Vector3(0, 0, -1)
const SKELETON_UP := Vector3(0, 1, 0)
const SKELETON_RIGHT := Vector3(1, 0, 0)

func _get_char_forward() -> Vector3:
	var forward = global_transform.basis.z
	forward.y = 0.0
	if forward.length() > 0.001:
		return forward.normalized()
	return Vector3.FORWARD

func _get_char_right() -> Vector3:
	var right = global_transform.basis.x
	right.y = 0.0
	if right.length() > 0.001:
		return right.normalized()
	return Vector3.RIGHT

func _ready():
	process_priority = 280

	var parent_node = get_parent()
	if parent_node != null:
		skeleton = parent_node.find_child("Skeleton3D", true, false) as Skeleton3D
	if skeleton == null:
		var char_node = get_node_or_null("../Character")
		if char_node != null:
			skeleton = char_node.find_child("Skeleton3D", true, false) as Skeleton3D

	if skeleton == null:
		push_warning("COMBodyControl: Skeleton3D 未找到，COM控制禁用")
		set_process(false)
		return

	if parent_node != null and parent_node is Node3D:
		var char_scale: float = (parent_node as Node3D).scale.x
		if char_scale > 0.0001:
			world_to_skeleton_scale = 1.0 / char_scale

	_init_bones()
	_capture_rest_poses()
	_find_external_nodes()

func _init_bones():
	var hips_names = ["Hips", "mixamorig:Hips", "mixamorig_Hips"]
	var spine_names = ["Spine", "mixamorig:Spine", "mixamorig_Spine", "Spine1", "mixamorig:Spine1", "mixamorig_Spine1"]
	var chest_names = ["Chest", "mixamorig:Chest", "mixamorig_Chest", "Spine2", "mixamorig:Spine2", "mixamorig_Spine2"]
	var neck_names = ["Neck", "mixamorig:Neck", "mixamorig_Neck"]
	var head_names = ["Head", "mixamorig:Head", "mixamorig_Head"]
	var left_shoulder_names = ["LeftShoulder", "mixamorig:LeftShoulder", "mixamorig_LeftShoulder"]
	var right_shoulder_names = ["RightShoulder", "mixamorig:RightShoulder", "mixamorig_RightShoulder"]

	hips_idx = _find_bone(hips_names)
	spine_idx = _find_bone(spine_names)
	chest_idx = _find_bone(chest_names)
	neck_idx = _find_bone(neck_names)
	head_idx = _find_bone(head_names)
	left_shoulder_idx = _find_bone(left_shoulder_names)
	right_shoulder_idx = _find_bone(right_shoulder_names)

	if hips_idx == -1:
		push_warning("COMBodyControl: Hips 骨骼未找到，COM控制禁用")
		set_process(false)
		return

	hips_parent_idx = skeleton.get_bone_parent(hips_idx)
	spine_parent_idx = skeleton.get_bone_parent(spine_idx)
	chest_parent_idx = skeleton.get_bone_parent(chest_idx)
	neck_parent_idx = skeleton.get_bone_parent(neck_idx)
	head_parent_idx = skeleton.get_bone_parent(head_idx)
	left_shoulder_parent_idx = skeleton.get_bone_parent(left_shoulder_idx)
	right_shoulder_parent_idx = skeleton.get_bone_parent(right_shoulder_idx)

func _find_bone(names: Array) -> int:
	for n in names:
		var idx = skeleton.find_bone(n)
		if idx != -1:
			return idx
	return -1

func _capture_rest_poses():
	if hips_idx != -1:
		hips_rest_local = skeleton.get_bone_pose(hips_idx)
	if spine_idx != -1:
		spine_rest_local = skeleton.get_bone_pose(spine_idx)
	if chest_idx != -1:
		chest_rest_local = skeleton.get_bone_pose(chest_idx)
	if neck_idx != -1:
		neck_rest_local = skeleton.get_bone_pose(neck_idx)
	if head_idx != -1:
		head_rest_local = skeleton.get_bone_pose(head_idx)
	if left_shoulder_idx != -1:
		left_shoulder_rest_local = skeleton.get_bone_pose(left_shoulder_idx)
	if right_shoulder_idx != -1:
		right_shoulder_rest_local = skeleton.get_bone_pose(right_shoulder_idx)

func _find_external_nodes():
	var parent_node = get_parent()
	if parent_node != null:
		center_of_mass_node = parent_node.find_child("CenterOfMass", true, false) as Node3D
		support_polygon_node = parent_node.find_child("SupportPolygon", true, false) as Node3D
		stability_detector_node = parent_node.find_child("StabilityDetector", true, false) as Node3D
		fall_detector_node = parent_node.find_child("FallDetector", true, false) as Node3D
		character_pose_node = parent_node as Node3D

	if center_of_mass_node == null:
		push_warning("COMBodyControl: CenterOfMass 节点未找到")
	if support_polygon_node == null:
		push_warning("COMBodyControl: SupportPolygon 节点未找到")

func _recovery_allowed() -> bool:
	if fall_detector_node != null:
		var fall_state = fall_detector_node.get("fall_state")
		if fall_state != null and int(fall_state) != 0:
			return false

	if stability_detector_node != null:
		if int(stability_detector_node.current_state) >= 1:
			return false

	if support_polygon_node != null:
		var left_contact: bool = support_polygon_node.left_foot_contact
		var right_contact: bool = support_polygon_node.right_foot_contact
		if left_contact != right_contact:
			return false

	if character_pose_node != null:
		if character_pose_node.has_method("get_left_leg_carry_gamma"):
			if character_pose_node.get_left_leg_carry_gamma() > 8.0:
				return false
			if character_pose_node.get_right_leg_carry_gamma() > 8.0:
				return false

	return true

func _process(delta: float):
	if not enabled or skeleton == null or hips_idx == -1:
		return

	if center_of_mass_node == null or support_polygon_node == null:
		return

	if not _recovery_allowed():
		_reset_adjustments()
		_apply_adjustments(delta)
		return

	var com_world_pos: Vector3 = center_of_mass_node.com_world_position
	var support_points = support_polygon_node.support_polygon_points
	var left_contact = support_polygon_node.left_foot_contact
	var right_contact = support_polygon_node.right_foot_contact

	if support_points.size() < 3:
		_reset_adjustments()
		return

	var com_xz = Vector2(com_world_pos.x, com_world_pos.z)
	var in_polygon = support_polygon_node.is_in_support_polygon(com_xz)
	var support_size = _estimate_support_size(support_points)
	var edge_threshold = max(support_size * edge_margin_ratio, min_edge_threshold)

	var distance_to_edge = _distance_to_polygon_edge(com_xz, support_points)
	var inward_dir = _get_inward_direction(com_xz, support_points, in_polygon)

	var debug_factor: float = 0.0
	var debug_inward_dir: Vector2 = Vector2.ZERO

	if in_polygon and distance_to_edge > edge_threshold:
		_reset_adjustments()
	else:
		var factor: float
		if in_polygon:
			var excess = edge_threshold - distance_to_edge
			factor = clamp(excess / edge_threshold, 0.0, 1.0)
		else:
			factor = clamp(distance_to_edge / (support_size * 0.5), 0.0, 1.0)
		_compute_target_adjustments_inward(inward_dir, factor, support_size, left_contact, right_contact)

		debug_factor = factor
		debug_inward_dir = inward_dir

	_apply_adjustments(delta)

	if show_debug_console:
		_print_com_debug(com_world_pos, support_points, debug_inward_dir, debug_factor)

func _print_com_debug(com_world_pos: Vector3, support_points: PackedVector2Array, inward_dir: Vector2, factor: float):
	var n = support_points.size()
	print("====== COMBodyControl Debug ======")

	# 1. COM 位置
	print("  COM Position: (%.4f, %.4f, %.4f)" % [com_world_pos.x, com_world_pos.y, com_world_pos.z])

	# 2. Polygon Center（顶点平均）
	var poly_center = Vector2.ZERO
	if n > 0:
		for p in support_points:
			poly_center += p
		poly_center /= float(n)
	print("  Polygon Center (Vertex Avg): (%.4f, %.4f)" % [poly_center.x, poly_center.y])

	# 3. Inward Direction
	print("  Inward Direction: (%.4f, %.4f)  length=%.4f" % [inward_dir.x, inward_dir.y, inward_dir.length()])

	# 4. Factor
	print("  Factor: %.4f" % factor)

	# 5. Forward / Right Component（角色坐标系下）
	var char_forward = _get_char_forward()
	var char_right = _get_char_right()
	var forward_component = inward_dir.dot(Vector2(char_forward.x, char_forward.z))
	var right_component = inward_dir.dot(Vector2(char_right.x, char_right.z))
	print("  Forward Component: %.4f" % forward_component)
	print("  Right Component: %.4f" % right_component)

	# 6. Target / Current Hips Offset
	print("  Target Hips Offset: (%.4f, %.4f, %.4f)" % [target_hips_offset.x, target_hips_offset.y, target_hips_offset.z])
	print("  Current Hips Offset: (%.4f, %.4f, %.4f)" % [current_hips_offset.x, current_hips_offset.y, current_hips_offset.z])

	# 7. Spine Tilt
	print("  Target Spine Tilt X: %.4f rad (%.2f deg)" % [target_spine_tilt_x, rad_to_deg(target_spine_tilt_x)])
	print("  Target Spine Tilt Z: %.4f rad (%.2f deg)" % [target_spine_tilt_z, rad_to_deg(target_spine_tilt_z)])
	print("  Current Spine Tilt X: %.4f rad (%.2f deg)" % [current_spine_tilt_x, rad_to_deg(current_spine_tilt_x)])
	print("  Current Spine Tilt Z: %.4f rad (%.2f deg)" % [current_spine_tilt_z, rad_to_deg(current_spine_tilt_z)])

	print("==================================")
	print("")

func _get_inward_direction(point: Vector2, polygon: PackedVector2Array, in_polygon: bool) -> Vector2:
	var n = polygon.size()
	if n < 3:
		return Vector2.ZERO
	
	var center = Vector2.ZERO
	for p in polygon:
		center += p
	center /= float(n)
	
	if in_polygon:
		var dir = center - point
		if dir.length() > 0.001:
			return dir.normalized()
		return Vector2.ZERO
	else:
		var closest = _closest_point_on_polygon(point, polygon)
		var dir = closest - point
		if dir.length() > 0.001:
			return dir.normalized()
		return (center - point).normalized()

func _closest_point_on_polygon(point: Vector2, polygon: PackedVector2Array) -> Vector2:
	var n = polygon.size()
	if n < 3:
		return point
	var min_dist_sq = INF
	var closest = Vector2.ZERO
	for i in range(n):
		var p1 = polygon[i]
		var p2 = polygon[(i + 1) % n]
		var cp = _closest_point_on_segment(point, p1, p2)
		var dist_sq = point.distance_squared_to(cp)
		if dist_sq < min_dist_sq:
			min_dist_sq = dist_sq
			closest = cp
	return closest

func _calculate_penetration(point: Vector2, polygon: PackedVector2Array) -> Vector2:
	var n = polygon.size()
	if n < 3:
		return Vector2.ZERO

	var min_dist_sq = INF
	var closest_point = Vector2.ZERO

	for i in range(n):
		var p1 = polygon[i]
		var p2 = polygon[(i + 1) % n]

		var closest = _closest_point_on_segment(point, p1, p2)
		var dist_sq = (point - closest).length_squared()
		if dist_sq < min_dist_sq:
			min_dist_sq = dist_sq
			closest_point = closest

	var penetration = closest_point - point
	return penetration

func _closest_point_on_segment(point: Vector2, a: Vector2, b: Vector2) -> Vector2:
	var ab = b - a
	var t = max(0.0, min(1.0, (point - a).dot(ab) / ab.length_squared()))
	return a + ab * t

func _estimate_support_size(polygon: PackedVector2Array) -> float:
	var n = polygon.size()
	if n < 2:
		return 0.1
	var max_dist = 0.0
	for i in range(n):
		for j in range(i + 1, n):
			var dist = polygon[i].distance_to(polygon[j])
			if dist > max_dist:
				max_dist = dist
	return max_dist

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

func _compute_target_adjustments_inward(inward_dir: Vector2, factor: float, support_size: float, left_contact: bool, right_contact: bool):
	var char_forward = _get_char_forward()
	var char_right = _get_char_right()

	var forward_component = inward_dir.dot(Vector2(char_forward.x, char_forward.z))
	var right_component = inward_dir.dot(Vector2(char_right.x, char_right.z))

	target_hips_offset = (char_forward * forward_component + char_right * right_component) * factor * hips_adjust_strength * max_hips_offset

	target_spine_tilt_x = -right_component * factor * spine_adjust_strength * deg_to_rad(max_spine_tilt_deg)
	target_spine_tilt_z = forward_component * factor * spine_adjust_strength * deg_to_rad(max_spine_tilt_deg)

	target_left_shoulder_tilt = right_component * factor * shoulder_adjust_strength * deg_to_rad(max_shoulder_tilt_deg)
	target_right_shoulder_tilt = -right_component * factor * shoulder_adjust_strength * deg_to_rad(max_shoulder_tilt_deg)

	target_head_tilt_x = -right_component * factor * head_adjust_strength * deg_to_rad(max_head_tilt_deg)
	target_head_tilt_z = forward_component * factor * head_adjust_strength * deg_to_rad(max_head_tilt_deg)

func _reset_adjustments():
	target_hips_offset = Vector3.ZERO
	target_spine_tilt_x = 0.0
	target_spine_tilt_z = 0.0
	target_left_shoulder_tilt = 0.0
	target_right_shoulder_tilt = 0.0
	target_head_tilt_x = 0.0
	target_head_tilt_z = 0.0

func _apply_adjustments(delta: float):
	current_hips_offset = current_hips_offset.lerp(target_hips_offset, clamp(hips_smooth_speed * delta, 0.0, 1.0))
	current_spine_tilt_x = lerp_angle(current_spine_tilt_x, target_spine_tilt_x, clamp(spine_smooth_speed * delta, 0.0, 1.0))
	current_spine_tilt_z = lerp_angle(current_spine_tilt_z, target_spine_tilt_z, clamp(spine_smooth_speed * delta, 0.0, 1.0))
	current_left_shoulder_tilt = lerp_angle(current_left_shoulder_tilt, target_left_shoulder_tilt, clamp(shoulder_smooth_speed * delta, 0.0, 1.0))
	current_right_shoulder_tilt = lerp_angle(current_right_shoulder_tilt, target_right_shoulder_tilt, clamp(shoulder_smooth_speed * delta, 0.0, 1.0))
	current_head_tilt_x = lerp_angle(current_head_tilt_x, target_head_tilt_x, clamp(head_smooth_speed * delta, 0.0, 1.0))
	current_head_tilt_z = lerp_angle(current_head_tilt_z, target_head_tilt_z, clamp(head_smooth_speed * delta, 0.0, 1.0))

	_apply_hips_adjustment()
	_apply_spine_adjustment()
	_apply_shoulder_adjustments()
	_apply_head_adjustment()

func _apply_hips_adjustment():
	if hips_idx == -1:
		return

	var local_offset: Vector3
	if hips_parent_idx >= 0:
		var current_parent_global_basis = skeleton.get_bone_global_pose(hips_parent_idx).basis
		local_offset = current_parent_global_basis.inverse() * current_hips_offset
	else:
		local_offset = current_hips_offset

	var hips_pose = hips_rest_local
	hips_pose.origin = hips_rest_local.origin + local_offset
	skeleton.set_bone_pose(hips_idx, hips_pose)

func _apply_spine_adjustment():
	if spine_idx == -1:
		return

	var spine_tilt = Quaternion(SKELETON_RIGHT, current_spine_tilt_x) * Quaternion(SKELETON_FORWARD, current_spine_tilt_z)

	var parent_global_basis: Basis = Basis.IDENTITY
	if spine_parent_idx >= 0:
		parent_global_basis = skeleton.get_bone_global_pose(spine_parent_idx).basis
	var tilt_in_parent_space: Basis = parent_global_basis.inverse() * Basis(spine_tilt) * parent_global_basis

	var spine_pose = spine_rest_local
	spine_pose.basis = tilt_in_parent_space * spine_rest_local.basis
	skeleton.set_bone_pose(spine_idx, spine_pose)

func _apply_shoulder_adjustments():
	if left_shoulder_idx != -1:
		var left_shoulder_tilt = Quaternion(SKELETON_RIGHT, current_left_shoulder_tilt)
		var left_parent_global_basis: Basis = Basis.IDENTITY
		if left_shoulder_parent_idx >= 0:
			left_parent_global_basis = skeleton.get_bone_global_pose(left_shoulder_parent_idx).basis
		var left_tilt_in_parent_space: Basis = left_parent_global_basis.inverse() * Basis(left_shoulder_tilt) * left_parent_global_basis
		var left_shoulder_pose = left_shoulder_rest_local
		left_shoulder_pose.basis = left_tilt_in_parent_space * left_shoulder_rest_local.basis
		skeleton.set_bone_pose(left_shoulder_idx, left_shoulder_pose)

	if right_shoulder_idx != -1:
		var right_shoulder_tilt = Quaternion(SKELETON_RIGHT, current_right_shoulder_tilt)
		var right_parent_global_basis: Basis = Basis.IDENTITY
		if right_shoulder_parent_idx >= 0:
			right_parent_global_basis = skeleton.get_bone_global_pose(right_shoulder_parent_idx).basis
		var right_tilt_in_parent_space: Basis = right_parent_global_basis.inverse() * Basis(right_shoulder_tilt) * right_parent_global_basis
		var right_shoulder_pose = right_shoulder_rest_local
		right_shoulder_pose.basis = right_tilt_in_parent_space * right_shoulder_rest_local.basis
		skeleton.set_bone_pose(right_shoulder_idx, right_shoulder_pose)

func _apply_head_adjustment():
	if head_idx == -1:
		return

	var head_tilt = Quaternion(SKELETON_RIGHT, current_head_tilt_x) * Quaternion(SKELETON_FORWARD, current_head_tilt_z)

	var parent_global_basis: Basis = Basis.IDENTITY
	if head_parent_idx >= 0:
		parent_global_basis = skeleton.get_bone_global_pose(head_parent_idx).basis
	var tilt_in_parent_space: Basis = parent_global_basis.inverse() * Basis(head_tilt) * parent_global_basis

	var head_pose = head_rest_local
	head_pose.basis = tilt_in_parent_space * head_rest_local.basis
	skeleton.set_bone_pose(head_idx, head_pose)