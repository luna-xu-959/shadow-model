extends Node3D
# support_polygon.gd - 支撑多边形(Support Polygon)系统
# 检测哪些脚接触地面，计算支撑区域凸包，并在场景中可视化显示
# 仅用于检测和显示，不实现摔倒或物理
#
# 接触检测重构（第八步）：
# - 不再依赖初始化时固定的 ground_y（因 BodyFollow/COMBodyControl 会移动身体）
# - 优先使用每只脚下方的 RayCast3D 检测真实地面接触
# - 若无 RayCast3D，自动创建并初始化左右脚 RayCast3D
# - 若 RayCast 不可用（无物理碰撞），启用动态地面检测备用方案
# - 对外接口完全不变

@export var enabled: bool = true
@export var show_polygon: bool = true
@export var show_contact_points: bool = true

# === 地面检测参数 ===
@export_group("地面检测")
@export var auto_detect_ground: bool = true
@export var ground_y: float = 0.0
@export var contact_threshold: float = 0.15
@export var leg_raise_contact_cutoff_deg: float = 10.0
@export var use_raycast: bool = true
@export var ray_length: float = 2.0

# === 脚接触面积参数 ===
@export_group("脚接触面积")
@export var foot_length: float = 0.15
@export var foot_width: float = 0.08

# === 可视化参数 ===
@export_group("可视化")
@export var polygon_color: Color = Color(0.2, 0.8, 0.4, 0.3)
@export var border_color: Color = Color(0.2, 0.9, 0.5, 0.9)
@export var border_width: float = 0.02
@export var contact_point_radius: float = 0.04
@export var foot_contact_color: Color = Color(1.0, 0.8, 0.2)

var skeleton: Skeleton3D = null
var character_pose_node: Node3D = null

# 骨骼索引
var left_foot_idx: int = -1
var right_foot_idx: int = -1

# RayCast3D 节点（每只脚一个）
var left_foot_ray: RayCast3D = null
var right_foot_ray: RayCast3D = null

# 备用方案：动态地面 Y（每帧更新为双脚最低 Y，抵消身体整体移动）
var dynamic_ground_y: float = 0.0

# 多边形绘制
var polygon_mesh: MeshInstance3D = null
var immediate_mesh: ImmediateMesh = null

# 接触点状态（供外部读取）
var left_foot_contact: bool = false
var right_foot_contact: bool = false

# 支撑多边形顶点（地面平面，世界坐标，x=world.x, y=world.z）
var support_polygon_points: PackedVector2Array = PackedVector2Array()

# 反向缩放系数（抵消Character缩放）
var inv_scale: float = 1.0

func _ready():
	process_priority = 250

	var parent_node = get_parent()
	if parent_node != null:
		skeleton = parent_node.find_child("Skeleton3D", true, false) as Skeleton3D
		character_pose_node = parent_node as Node3D
	if skeleton == null:
		var char_node = get_node_or_null("../Character")
		if char_node != null:
			skeleton = char_node.find_child("Skeleton3D", true, false) as Skeleton3D

	if skeleton == null:
		push_warning("SupportPolygon: Skeleton3D 未找到，支撑多边形禁用")
		set_process(false)
		return

	_init_bones()
	_create_mesh()

	if parent_node != null and parent_node is Node3D:
		var char_scale: float = (parent_node as Node3D).scale.x
		if char_scale > 0.0001:
			inv_scale = 1.0 / char_scale

	if use_raycast:
		call_deferred("_init_raycast")

	if auto_detect_ground:
		call_deferred("_auto_detect_ground_y")

func _init_bones():
	var left_foot_names = ["LeftFoot", "mixamorig:LeftFoot", "mixamorig_LeftFoot"]
	var right_foot_names = ["RightFoot", "mixamorig:RightFoot", "mixamorig_RightFoot"]

	left_foot_idx = _find_bone(left_foot_names)
	right_foot_idx = _find_bone(right_foot_names)

	print("SupportPolygon bones - LeftFoot: ", left_foot_idx != -1, ", RightFoot: ", right_foot_idx != -1)

func _find_bone(names: Array) -> int:
	for n in names:
		var idx = skeleton.find_bone(n)
		if idx != -1:
			return idx
	return -1

# === RayCast3D 初始化 ===

func _init_raycast():
	left_foot_ray = _find_or_create_raycast("LeftFootRay")
	right_foot_ray = _find_or_create_raycast("RightFootRay")
	print("SupportPolygon: RayCast3D 初始化 - Left: ", is_instance_valid(left_foot_ray), ", Right: ", is_instance_valid(right_foot_ray))

func _find_or_create_raycast(node_name: String) -> RayCast3D:
	# 先在自身子节点中查找
	var existing = get_node_or_null(node_name)
	if existing != null and existing is RayCast3D:
		var ray = existing as RayCast3D
		ray.enabled = true
		ray.target_position = Vector3(0, -ray_length, 0)
		return ray

	# 在父节点(Character)中查找
	var parent_node = get_parent()
	if parent_node != null:
		var found = parent_node.find_child(node_name, true, false)
		if found != null and found is RayCast3D:
			var ray2 = found as RayCast3D
			ray2.enabled = true
			ray2.target_position = Vector3(0, -ray_length, 0)
			return ray2

	# 创建新的 RayCast3D
	var ray = RayCast3D.new()
	ray.name = node_name
	ray.enabled = true
	ray.target_position = Vector3(0, -ray_length, 0)
	# 碰撞掩码：检测所有层（确保能碰到地图地面）
	ray.collision_mask = 0x7FFFFFFF
	add_child(ray)
	print("SupportPolygon: 创建 RayCast3D - ", node_name)
	return ray

func _auto_detect_ground_y():
	if skeleton == null:
		return
	var left_y: float = INF
	var right_y: float = INF
	if left_foot_idx != -1:
		left_y = _bone_world_pos(left_foot_idx).y
	if right_foot_idx != -1:
		right_y = _bone_world_pos(right_foot_idx).y
	var min_y = min(left_y, right_y)
	if min_y < INF:
		ground_y = min_y
		dynamic_ground_y = min_y
		print("SupportPolygon: 自动检测地面高度 ground_y = ", ground_y)

func _create_mesh():
	if not show_polygon and not show_contact_points:
		return

	polygon_mesh = MeshInstance3D.new()
	polygon_mesh.name = "SupportPolygonMesh"

	immediate_mesh = ImmediateMesh.new()
	polygon_mesh.mesh = immediate_mesh

	var mat = StandardMaterial3D.new()
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.render_priority = 10
	mat.cull_mode = BaseMaterial3D.CULL_BACK
	polygon_mesh.material_override = mat

	add_child(polygon_mesh)

func _process(_delta: float):
	if not enabled or skeleton == null:
		return

	_update_contact_state()
	_update_support_polygon()
	_draw_polygon()

# === 接触检测核心（重构） ===

func _update_contact_state():
	left_foot_contact = false
	right_foot_contact = false

	# 获取双脚世界坐标
	var left_pos = Vector3.ZERO
	var right_pos = Vector3.ZERO
	if left_foot_idx != -1:
		left_pos = _bone_world_pos(left_foot_idx)
	if right_foot_idx != -1:
		right_pos = _bone_world_pos(right_foot_idx)

	# 每帧更新动态地面 Y（备用方案的基础）
	# 使用双脚最低 Y 作为动态地面参考，抵消身体整体上下移动
	var min_y = INF
	if left_foot_idx != -1:
		min_y = min(min_y, left_pos.y)
	if right_foot_idx != -1:
		min_y = min(min_y, right_pos.y)
	if min_y < INF:
		dynamic_ground_y = min_y

	# 左脚接触检测
	if left_foot_idx != -1 and not _is_leg_airborne(false):
		left_foot_contact = _detect_foot_contact(left_foot_ray, left_pos)

	# 右脚接触检测
	if right_foot_idx != -1 and not _is_leg_airborne(true):
		right_foot_contact = _detect_foot_contact(right_foot_ray, right_pos)

func _is_leg_airborne(is_right: bool) -> bool:
	if character_pose_node == null:
		return false
	var gamma: float = 0.0
	if is_right and character_pose_node.has_method("get_right_leg_carry_gamma"):
		gamma = character_pose_node.get_right_leg_carry_gamma()
	elif not is_right and character_pose_node.has_method("get_left_leg_carry_gamma"):
		gamma = character_pose_node.get_left_leg_carry_gamma()
	return gamma >= leg_raise_contact_cutoff_deg

func _detect_foot_contact(ray: RayCast3D, foot_pos: Vector3) -> bool:
	# 优先使用 RayCast3D 检测真实地面接触
	if use_raycast and is_instance_valid(ray):
		# 将 RayCast3D 定位到脚部世界坐标，重置旋转使射线朝世界下方
		ray.global_transform = Transform3D(Basis.IDENTITY, foot_pos)
		ray.force_raycast_update()

		if ray.is_colliding():
			var hit_point = ray.get_collision_point()
			# 脚在地面之上（或刚好接触），距离在阈值内 → 接触
			var distance = foot_pos.y - hit_point.y
			if distance >= -0.01 and distance < contact_threshold:
				return true
			return false
		# RayCast 未碰撞（无物理地面），使用备用方案

	# 备用方案：动态地面检测
	# 比较脚 Y 与动态地面 Y（双脚最低 Y），抵消身体整体移动
	return abs(foot_pos.y - dynamic_ground_y) < contact_threshold

func _update_support_polygon():
	support_polygon_points.clear()

	var points_2d: Array = []

	if left_foot_contact and left_foot_idx != -1:
		var foot_pos = _bone_world_pos(left_foot_idx)
		var foot_forward = _get_foot_forward(left_foot_idx)
		var foot_right = _get_foot_right(left_foot_idx)
		var half_len = foot_length * 0.5 * inv_scale
		var half_wid = foot_width * 0.5 * inv_scale

		var heel = Vector2(foot_pos.x, foot_pos.z) - Vector2(foot_forward.x, foot_forward.z) * half_len
		var toe = Vector2(foot_pos.x, foot_pos.z) + Vector2(foot_forward.x, foot_forward.z) * half_len
		var right_off = Vector2(foot_right.x, foot_right.z) * half_wid

		points_2d.append(heel - right_off)
		points_2d.append(heel + right_off)
		points_2d.append(toe + right_off)
		points_2d.append(toe - right_off)

	if right_foot_contact and right_foot_idx != -1:
		var foot_pos = _bone_world_pos(right_foot_idx)
		var foot_forward = _get_foot_forward(right_foot_idx)
		var foot_right = _get_foot_right(right_foot_idx)
		var half_len = foot_length * 0.5 * inv_scale
		var half_wid = foot_width * 0.5 * inv_scale

		var heel = Vector2(foot_pos.x, foot_pos.z) - Vector2(foot_forward.x, foot_forward.z) * half_len
		var toe = Vector2(foot_pos.x, foot_pos.z) + Vector2(foot_forward.x, foot_forward.z) * half_len
		var right_off = Vector2(foot_right.x, foot_right.z) * half_wid

		points_2d.append(heel - right_off)
		points_2d.append(heel + right_off)
		points_2d.append(toe + right_off)
		points_2d.append(toe - right_off)

	if points_2d.size() < 3:
		for p in points_2d:
			support_polygon_points.append(p)
		return

	var hull = _convex_hull(points_2d)
	for p in hull:
		support_polygon_points.append(p)

func _get_foot_forward(foot_idx: int) -> Vector3:
	if skeleton == null or foot_idx == -1:
		return Vector3.FORWARD
	var foot_global = skeleton.get_bone_global_pose(foot_idx)
	var forward = foot_global.basis * Vector3.FORWARD
	forward.y = 0.0
	if forward.length() < 0.001:
		return -global_transform.basis.z
	return forward.normalized()

func _get_foot_right(foot_idx: int) -> Vector3:
	if skeleton == null or foot_idx == -1:
		return Vector3.RIGHT
	var foot_global = skeleton.get_bone_global_pose(foot_idx)
	var right = foot_global.basis * Vector3.RIGHT
	right.y = 0.0
	if right.length() < 0.001:
		return global_transform.basis.x
	return right.normalized()

func _convex_hull(points: Array) -> Array:
	var n: int = points.size()
	if n <= 1:
		return points

	var sorted = points.duplicate()
	sorted.sort_custom(_sort_points_xy)

	var lower: Array = []
	for i in range(n):
		while lower.size() >= 2:
			var p1 = lower[lower.size() - 2]
			var p2 = lower[lower.size() - 1]
			var p3 = sorted[i]
			var cross = (p2.x - p1.x) * (p3.y - p1.y) - (p2.y - p1.y) * (p3.x - p1.x)
			if cross <= 0:
				lower.pop_back()
			else:
				break
		lower.append(sorted[i])

	var upper: Array = []
	for i in range(n - 1, -1, -1):
		while upper.size() >= 2:
			var p1 = upper[upper.size() - 2]
			var p2 = upper[upper.size() - 1]
			var p3 = sorted[i]
			var cross = (p2.x - p1.x) * (p3.y - p1.y) - (p2.y - p1.y) * (p3.x - p1.x)
			if cross <= 0:
				upper.pop_back()
			else:
				break
		upper.append(sorted[i])

	if lower.size() > 0:
		lower.pop_back()
	if upper.size() > 0:
		upper.pop_back()

	var hull: Array = []
	hull.append_array(lower)
	hull.append_array(upper)

	return hull

func _sort_points_xy(a: Vector2, b: Vector2) -> bool:
	if a.x != b.x:
		return a.x < b.x
	return a.y < b.y

func _draw_polygon():
	if polygon_mesh == null or immediate_mesh == null:
		return
	if not show_polygon and not show_contact_points:
		return

	immediate_mesh.clear_surfaces()

	# 使用动态地面 Y 作为绘制高度（不再依赖固定 ground_y）
	var y_offset = dynamic_ground_y + 0.005

	if show_polygon and support_polygon_points.size() >= 3:
		immediate_mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLES)

		var center = Vector2.ZERO
		for p in support_polygon_points:
			center += p
		center /= float(support_polygon_points.size())

		var center_local = _world_to_mesh_local(Vector3(center.x, y_offset, center.y))

		var n = support_polygon_points.size()
		for i in range(n):
			var p1 = support_polygon_points[i]
			var p2 = support_polygon_points[(i + 1) % n]
			var v1 = _world_to_mesh_local(Vector3(p1.x, y_offset, p1.y))
			var v2 = _world_to_mesh_local(Vector3(p2.x, y_offset, p2.y))
			immediate_mesh.surface_set_color(polygon_color)
			immediate_mesh.surface_add_vertex(center_local)
			immediate_mesh.surface_set_color(polygon_color)
			immediate_mesh.surface_add_vertex(v1)
			immediate_mesh.surface_set_color(polygon_color)
			immediate_mesh.surface_add_vertex(v2)

		immediate_mesh.surface_end()

	if show_polygon and support_polygon_points.size() >= 2:
		immediate_mesh.surface_begin(Mesh.PRIMITIVE_LINE_STRIP)
		immediate_mesh.surface_set_color(border_color)

		for i in range(support_polygon_points.size() + 1):
			var idx = i % support_polygon_points.size()
			var p = support_polygon_points[idx]
			var vertex_local = _world_to_mesh_local(Vector3(p.x, y_offset, p.y))
			immediate_mesh.surface_add_vertex(vertex_local)

		immediate_mesh.surface_end()

	if show_contact_points:
		_draw_contact_point(left_foot_idx, left_foot_contact, foot_contact_color, y_offset)
		_draw_contact_point(right_foot_idx, right_foot_contact, foot_contact_color, y_offset)

func _world_to_mesh_local(world_pos: Vector3) -> Vector3:
	if polygon_mesh != null:
		return polygon_mesh.to_local(world_pos)
	return world_pos

func _draw_contact_point(bone_idx: int, is_contact: bool, color: Color, y_offset: float):
	if bone_idx == -1:
		return

	var world_pos = _bone_world_pos(bone_idx)
	var radius = contact_point_radius * inv_scale

	var draw_color = color if is_contact else color.darkened(0.6)
	draw_color.a = 0.8 if is_contact else 0.3

	var center = _world_to_mesh_local(Vector3(world_pos.x, y_offset, world_pos.z))

	var segments = 16
	immediate_mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLES)
	immediate_mesh.surface_set_color(draw_color)
	for i in range(segments):
		var angle1 = TAU * float(i) / float(segments)
		var angle2 = TAU * float(i + 1) / float(segments)
		var x1 = world_pos.x + cos(angle1) * radius
		var z1 = world_pos.z + sin(angle1) * radius
		var x2 = world_pos.x + cos(angle2) * radius
		var z2 = world_pos.z + sin(angle2) * radius
		var v1 = _world_to_mesh_local(Vector3(x1, y_offset, z1))
		var v2 = _world_to_mesh_local(Vector3(x2, y_offset, z2))
		immediate_mesh.surface_add_vertex(center)
		immediate_mesh.surface_add_vertex(v1)
		immediate_mesh.surface_add_vertex(v2)
	immediate_mesh.surface_end()

	if is_contact:
		immediate_mesh.surface_begin(Mesh.PRIMITIVE_LINE_STRIP)
		immediate_mesh.surface_set_color(color)
		for i in range(segments + 1):
			var angle = TAU * float(i) / float(segments)
			var x = world_pos.x + cos(angle) * radius
			var z = world_pos.z + sin(angle) * radius
			var vertex_local = _world_to_mesh_local(Vector3(x, y_offset, z))
			immediate_mesh.surface_add_vertex(vertex_local)
		immediate_mesh.surface_end()

func _bone_world_pos(bone_idx: int) -> Vector3:
	return skeleton.to_global(skeleton.get_bone_global_pose(bone_idx).origin)

func is_in_support_polygon(point_xz: Vector2) -> bool:
	if support_polygon_points.size() < 3:
		return false

	var n: int = support_polygon_points.size()
	var inside: bool = false
	var j: int = n - 1

	for i in range(n):
		var vi = support_polygon_points[i]
		var vj = support_polygon_points[j]

		if ((vi.y > point_xz.y) != (vj.y > point_xz.y)) and (point_xz.x < (vj.x - vi.x) * (point_xz.y - vi.y) / (vj.y - vi.y) + vi.x):
			inside = !inside
		j = i

	return inside

func get_contact_count() -> int:
	var count: int = 0
	if left_foot_contact:
		count += 1
	if right_foot_contact:
		count += 1
	return count
