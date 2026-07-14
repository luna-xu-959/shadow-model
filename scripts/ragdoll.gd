extends Node3D
# ragdoll.gd - 布娃娃物理系统
#
# 功能：
# 1. 自动为主要骨骼创建物理刚体和碰撞体
# 2. 使用关节连接各骨骼，形成完整的物理驱动身体
# 3. 进入Fall时启用物理模拟，身体完全交给物理系统
# 4. 受到重力、碰撞、摩擦、惯性、坡度、障碍物等共同影响
# 5. 倒地后保持躺地状态，不播放任何预制动画

signal ragdoll_started()
signal ragdoll_stopped()
signal ragdoll_settled()

@export var enabled: bool = false  # 当前阶段禁用 Ragdoll，后续需要时手动开启

@export_group("物理参数")
@export var gravity_scale: float = 1.0
@export var body_mass_total: float = 70.0
@export var linear_damping: float = 0.15
@export var angular_damping: float = 0.8
@export var bounce: float = 0.02
@export var friction: float = 1.2

@export_group("碰撞层")
@export var collision_layer: int = 2
@export var collision_mask: int = 1
@export var self_collision: bool = false

@export_group("静止检测")
@export var settle_speed_threshold: float = 0.08
@export var settle_duration: float = 1.5

@export_group("状态显示")
@export var show_hud: bool = true
@export var hud_position: Vector2 = Vector2(20, 830)

var skeleton: Skeleton3D = null
var is_active: bool = false
var is_settled: bool = false

var bone_data: Dictionary = {}
var joints: Array = []
var bone_order: Array = []

var settle_timer: float = 0.0
var hud_layer: CanvasLayer = null

var fall_detector_node: Node3D = null
var character_node: Node3D = null

const BONE_DEFS = [
	{"name": "Hips", "parent": "", "shape": "capsule", "mass_ratio": 0.15, "radius_mult": 1.0, "joint_type": "none"},
	{"name": "Spine", "parent": "Hips", "shape": "capsule", "mass_ratio": 0.10, "radius_mult": 0.9, "joint_type": "cone", "swing_deg": 45, "twist_deg": 20},
	{"name": "Chest", "parent": "Spine", "shape": "capsule", "mass_ratio": 0.20, "radius_mult": 1.0, "joint_type": "cone", "swing_deg": 40, "twist_deg": 25},
	{"name": "Neck", "parent": "Chest", "shape": "capsule", "mass_ratio": 0.03, "radius_mult": 0.4, "joint_type": "cone", "swing_deg": 60, "twist_deg": 40},
	{"name": "Head", "parent": "Neck", "shape": "sphere", "mass_ratio": 0.07, "radius_mult": 1.0, "joint_type": "cone", "swing_deg": 50, "twist_deg": 40},
	{"name": "LeftUpLeg", "parent": "Hips", "shape": "capsule", "mass_ratio": 0.11, "radius_mult": 0.55, "joint_type": "cone", "swing_deg": 90, "twist_deg": 30},
	{"name": "LeftLeg", "parent": "LeftUpLeg", "shape": "capsule", "mass_ratio": 0.075, "radius_mult": 0.45, "joint_type": "hinge", "lower_deg": 0, "upper_deg": 150},
	{"name": "LeftFoot", "parent": "LeftLeg", "shape": "box", "mass_ratio": 0.025, "radius_mult": 0.5, "joint_type": "cone", "swing_deg": 40, "twist_deg": 15},
	{"name": "RightUpLeg", "parent": "Hips", "shape": "capsule", "mass_ratio": 0.11, "radius_mult": 0.55, "joint_type": "cone", "swing_deg": 90, "twist_deg": 30},
	{"name": "RightLeg", "parent": "RightUpLeg", "shape": "capsule", "mass_ratio": 0.075, "radius_mult": 0.45, "joint_type": "hinge", "lower_deg": 0, "upper_deg": 150},
	{"name": "RightFoot", "parent": "RightLeg", "shape": "box", "mass_ratio": 0.025, "radius_mult": 0.5, "joint_type": "cone", "swing_deg": 40, "twist_deg": 15},
	{"name": "LeftArm", "parent": "Chest", "shape": "capsule", "mass_ratio": 0.04, "radius_mult": 0.35, "joint_type": "cone", "swing_deg": 100, "twist_deg": 50},
	{"name": "LeftForeArm", "parent": "LeftArm", "shape": "capsule", "mass_ratio": 0.03, "radius_mult": 0.3, "joint_type": "hinge", "lower_deg": 0, "upper_deg": 145},
	{"name": "LeftHand", "parent": "LeftForeArm", "shape": "sphere", "mass_ratio": 0.01, "radius_mult": 0.4, "joint_type": "cone", "swing_deg": 45, "twist_deg": 35},
	{"name": "RightArm", "parent": "Chest", "shape": "capsule", "mass_ratio": 0.04, "radius_mult": 0.35, "joint_type": "cone", "swing_deg": 100, "twist_deg": 50},
	{"name": "RightForeArm", "parent": "RightArm", "shape": "capsule", "mass_ratio": 0.03, "radius_mult": 0.3, "joint_type": "hinge", "lower_deg": 0, "upper_deg": 145},
	{"name": "RightHand", "parent": "RightForeArm", "shape": "sphere", "mass_ratio": 0.01, "radius_mult": 0.4, "joint_type": "cone", "swing_deg": 45, "twist_deg": 35},
]

func _ready():
	process_priority = 400

	character_node = get_parent()
	if character_node != null:
		skeleton = character_node.find_child("Skeleton3D", true, false) as Skeleton3D
		fall_detector_node = character_node.find_child("FallDetector", true, false) as Node3D

	if skeleton == null:
		push_warning("Ragdoll: Skeleton3D 未找到")
		return

	if not enabled:
		return

	_build_ragdoll()
	_connect_fall_signals()

	if show_hud:
		_create_hud()

func _connect_fall_signals():
	if fall_detector_node != null and fall_detector_node.has_signal("falling_started"):
		fall_detector_node.falling_started.connect(_on_falling_started)

func _resolve_bone_name(name: String) -> int:
	for candidate in [name, "mixamorig:" + name, "mixamorig_" + name]:
		var idx = skeleton.find_bone(candidate)
		if idx != -1:
			return idx
	return -1

func _build_ragdoll():
	bone_data.clear()
	joints.clear()
	bone_order.clear()

	var char_scale = 1.0
	if character_node != null and character_node is Node3D:
		char_scale = (character_node as Node3D).scale.x

	var hips_radius = 0.12 * char_scale

	for bone_def in BONE_DEFS:
		var bone_name: String = bone_def["name"]
		var bone_idx = _resolve_bone_name(bone_name)
		if bone_idx == -1:
			print("Ragdoll: 骨骼未找到 - ", bone_name)
			continue

		bone_order.append(bone_name)

		var parent_name: String = bone_def["parent"]
		var parent_idx = -1
		if parent_name != "":
			parent_idx = _resolve_bone_name(parent_name)

		var bone_global = skeleton.get_bone_global_pose(bone_idx)
		var bone_world_pos = skeleton.to_global(bone_global.origin)

		var bone_length = 0.0
		var bone_dir = Vector3.DOWN

		if parent_idx != -1:
			var parent_global = skeleton.get_bone_global_pose(parent_idx)
			var parent_world_pos = skeleton.to_global(parent_global.origin)
			var to_bone = bone_world_pos - parent_world_pos
			bone_length = to_bone.length()
			if bone_length > 0.001:
				bone_dir = to_bone.normalized()
		else:
			var children = _get_child_bones(bone_idx)
			if children.size() > 0:
				var child_idx = children[0]
				var child_global = skeleton.get_bone_global_pose(child_idx)
				var child_world_pos = skeleton.to_global(child_global.origin)
				var to_child = child_world_pos - bone_world_pos
				bone_length = to_child.length() * 0.5
				if bone_length < 0.05 * char_scale:
					bone_length = 0.15 * char_scale
			else:
				bone_length = 0.15 * char_scale

		var radius = hips_radius * bone_def["radius_mult"]

		var rb = RigidBody3D.new()
		rb.name = "RB_" + bone_name
		rb.collision_layer = collision_layer
		rb.collision_mask = collision_mask
		rb.gravity_scale = gravity_scale
		rb.linear_damp = linear_damping
		rb.angular_damp = angular_damping
		rb.bounce = bounce
		rb.friction = friction
		rb.mass = body_mass_total * bone_def["mass_ratio"]
		rb.freeze_mode = RigidBody3D.FREEZE_MODE_STATIC  # 1

		var cs = CollisionShape3D.new()
		cs.name = "CS_" + bone_name

		var shape_type: String = bone_def["shape"]
		match shape_type:
			"capsule":
				var capsule = CapsuleShape3D.new()
				capsule.radius = radius
				capsule.height = max(bone_length, radius * 2.5)
				cs.shape = capsule
				_align_collision_capsule(cs, bone_global, bone_length, parent_idx)

			"sphere":
				var sphere = SphereShape3D.new()
				sphere.radius = radius
				cs.shape = sphere
				cs.position = Vector3.ZERO

			"box":
				var box = BoxShape3D.new()
				box.size = Vector3(radius * 1.6, radius * 0.6, radius * 2.2)
				cs.shape = box
				cs.position = Vector3.ZERO

		rb.add_child(cs)
		add_child(rb)
		rb.top_level = true

		rb.global_position = bone_world_pos
		rb.global_transform.basis = bone_global.basis

		bone_data[bone_name] = {
			"bone_idx": bone_idx,
			"parent_idx": parent_idx,
			"parent_name": parent_name,
			"rigidbody": rb,
			"collision_shape": cs,
			"bone_length": bone_length,
			"rest_global_basis": bone_global.basis,
			"rest_world_pos": bone_world_pos,
		}

	var hips_idx = _resolve_bone_name("Hips")
	var hip_joint_pos = Vector3.ZERO
	if hips_idx != -1:
		var hips_global = skeleton.get_bone_global_pose(hips_idx)
		hip_joint_pos = skeleton.to_global(hips_global.origin)

	for bone_def in BONE_DEFS:
		var bone_name: String = bone_def["name"]
		var parent_name: String = bone_def["parent"]

		if parent_name == "" or bone_def["joint_type"] == "none":
			continue

		if not bone_data.has(bone_name) or not bone_data.has(parent_name):
			continue

		var child_rb: RigidBody3D = bone_data[bone_name]["rigidbody"]
		var parent_rb: RigidBody3D = bone_data[parent_name]["rigidbody"]
		var child_idx = bone_data[bone_name]["bone_idx"]
		var parent_idx = bone_data[bone_name]["parent_idx"]

		if child_idx == -1 or parent_idx == -1:
			continue

		var child_global = skeleton.get_bone_global_pose(child_idx)
		var child_world_pos = skeleton.to_global(child_global.origin)
		var joint_world_pos = child_world_pos

		var joint_type: String = bone_def["joint_type"]
		var joint: Joint3D = null

		match joint_type:
			"cone":
				var cone_joint = ConeTwistJoint3D.new()
				cone_joint.name = "Joint_" + bone_name
				var swing_rad = deg_to_rad(bone_def.get("swing_deg", 45))
				var twist_rad = deg_to_rad(bone_def.get("twist_deg", 20))
				cone_joint.set_swing_span(swing_rad)
				cone_joint.set_twist_span(twist_rad)
				cone_joint.set_param(ConeTwistJoint3D.PARAM_BIAS, 0.3)
				cone_joint.set_param(ConeTwistJoint3D.PARAM_SOFTNESS, 0.9)
				cone_joint.set_param(ConeTwistJoint3D.PARAM_RELAXATION, 1.0)
				joint = cone_joint

			"hinge":
				var hinge_joint = HingeJoint3D.new()
				hinge_joint.name = "Joint_" + bone_name
				hinge_joint.angular_limit_enabled = true
				var lower_rad = deg_to_rad(bone_def.get("lower_deg", 0))
				var upper_rad = deg_to_rad(bone_def.get("upper_deg", 140))
				hinge_joint.angular_limit_lower = lower_rad
				hinge_joint.angular_limit_upper = upper_rad
				hinge_joint.set_param(HingeJoint3D.PARAM_BIAS, 0.3)
				hinge_joint.set_param(HingeJoint3D.PARAM_LIMIT_SOFTNESS, 0.95)
				hinge_joint.set_param(HingeJoint3D.PARAM_LIMIT_RELAXATION, 1.0)
				joint = hinge_joint

		if joint == null:
			continue

		add_child(joint)
		joint.top_level = true
		joint.global_position = joint_world_pos

		var bone_forward = child_global.basis * Vector3.FORWARD
		var bone_up = child_global.basis * Vector3.UP

		if joint_type == "cone":
			var bone_y_axis = child_global.basis * Vector3.UP
			joint.global_transform.basis = Basis.looking_at(bone_y_axis, bone_forward)
		elif joint_type == "hinge":
			var bone_x_axis = child_global.basis * Vector3.RIGHT
			joint.global_transform.basis = Basis(Vector3.RIGHT, Vector3.UP, Vector3.FORWARD)
			var hinge_axis = child_global.basis * Vector3.RIGHT
			var target_basis = Basis(Vector3.RIGHT, Vector3.UP, Vector3.FORWARD)
			var align = Quaternion(target_basis * Vector3.RIGHT, hinge_axis)
			joint.global_transform.basis = Basis(align) * target_basis

		joint.node_a = parent_rb.get_path()
		joint.node_b = child_rb.get_path()

		joints.append(joint)

	print("Ragdoll: 已创建 ", bone_data.size(), " 个物理骨骼, ", joints.size(), " 个关节")

func _get_child_bones(parent_idx: int) -> Array:
	var result: Array = []
	if skeleton == null:
		return result
	var count = skeleton.get_bone_count()
	for i in range(count):
		if skeleton.get_bone_parent(i) == parent_idx:
			result.append(i)
	return result

func _align_collision_capsule(cs: CollisionShape3D, bone_global: Transform3D, bone_length: float, parent_idx: int):
	if parent_idx < 0:
		cs.position = Vector3.ZERO
		cs.rotation = Vector3(deg_to_rad(90), 0, 0)
		return

	var parent_global = skeleton.get_bone_global_pose(parent_idx)
	var parent_world_pos = skeleton.to_global(parent_global.origin)
	var bone_world_pos = skeleton.to_global(bone_global.origin)
	var to_bone = bone_world_pos - parent_world_pos
	var dist = to_bone.length()

	if dist < 0.001:
		cs.position = Vector3.ZERO
		cs.rotation = Vector3(deg_to_rad(90), 0, 0)
		return

	var mid_point_local = -to_bone * 0.5
	var local_mid = parent_global.basis.inverse() * mid_point_local

	var capsule_shape = cs.shape
	if capsule_shape is CapsuleShape3D:
		capsule_shape.height = dist + capsule_shape.radius * 0.5

	cs.position = local_mid

	var bone_local_dir = (parent_global.basis.inverse() * to_bone).normalized()
	var default_dir = Vector3.UP
	var q = Quaternion(default_dir, bone_local_dir)
	cs.rotation = q.get_euler()

func start_ragdoll(initial_velocity: Vector3 = Vector3.ZERO, initial_angular_velocity: Vector3 = Vector3.ZERO):
	if not enabled or skeleton == null or is_active:
		return

	is_active = true
	is_settled = false
	settle_timer = 0.0

	_disable_procedural_controllers()
	_sync_rigidbodies_to_pose()

	for bone_name in bone_order:
		var data = bone_data.get(bone_name, null)
		if data == null:
			continue
		var rb: RigidBody3D = data["rigidbody"]
		rb.freeze_mode = 0  # FREEZE_MODE_DISABLED - 解除冻结，启用物理模拟
		rb.linear_velocity = initial_velocity
		rb.angular_velocity = initial_angular_velocity

	emit_signal("ragdoll_started")
	print("Ragdoll: 物理模拟已启动")
	if show_hud:
		_update_hud()

func stop_ragdoll():
	if not is_active:
		return

	is_active = false
	is_settled = false

	for bone_name in bone_order:
		var data = bone_data.get(bone_name, null)
		if data == null:
			continue
		var rb: RigidBody3D = data["rigidbody"]
		rb.freeze_mode = RigidBody3D.FREEZE_MODE_STATIC

	if skeleton != null:
		for bone_name in bone_order:
			var data = bone_data.get(bone_name, null)
			if data == null:
				continue
			var bone_idx = data["bone_idx"]
			skeleton.set_bone_global_pose_override(bone_idx, Transform3D.IDENTITY, 0.0, false)

	var camera = get_tree().root.find_child("Camera3D", true, false)
	if camera == null:
		camera = get_viewport().find_child("Camera3D", true, false)
	if camera != null and camera.has_method("set_ragdoll_mode"):
		camera.set_ragdoll_mode(false)

	emit_signal("ragdoll_stopped")
	print("Ragdoll: 物理模拟已停止")
	if show_hud:
		_update_hud()

func _disable_procedural_controllers():
	if character_node != null:
		character_node.set_process(false)
		character_node.set_process_input(false)
		character_node.set_physics_process(false)

		var ap = character_node.get("animation_player")
		if ap != null and ap is AnimationPlayer:
			ap.stop()

	if character_node != null:
		var to_disable = [
			"BodyFollow",
			"BodyTilt",
			"COMBodyControl",
			"CenterOfMass",
			"SupportPolygon",
			"StabilityDetector",
			"StabilityRecovery",
			"WeightTransfer",
			"FallDetector",
			"LegControlDraw",
		]
		for name in to_disable:
			var node = character_node.find_child(name, true, false)
			if node != null:
				node.set_process(false)
				node.set_physics_process(false)
				if node.is_in_group("process_input") or node.has_method("_input"):
					node.set_process_input(false)

	var camera = get_tree().root.find_child("Camera3D", true, false)
	if camera == null:
		camera = get_viewport().find_child("Camera3D", true, false)
	if camera != null and camera.has_method("set_ragdoll_mode"):
		camera.set_ragdoll_mode(true)

func _sync_rigidbodies_to_pose():
	for bone_name in bone_order:
		var data = bone_data.get(bone_name, null)
		if data == null:
			continue

		var bone_idx = data["bone_idx"]
		var rb: RigidBody3D = data["rigidbody"]

		var bone_global = skeleton.get_bone_global_pose(bone_idx)
		var world_pos = skeleton.to_global(bone_global.origin)

		rb.global_position = world_pos
		rb.global_transform.basis = bone_global.basis

func _physics_process(delta: float):
	if not is_active or skeleton == null:
		return

	_copy_rigidbodies_to_skeleton()
	_update_settle_check(delta)
	if show_hud:
		_update_hud()

func _copy_rigidbodies_to_skeleton():
	var skeleton_global_inverse = skeleton.global_transform.affine_inverse()

	for bone_name in bone_order:
		var data = bone_data.get(bone_name, null)
		if data == null:
			continue

		var bone_idx = data["bone_idx"]
		var rb: RigidBody3D = data["rigidbody"]

		var rb_global = Transform3D.IDENTITY
		rb_global.origin = rb.global_position
		rb_global.basis = rb.global_transform.basis

		var bone_global_pose = skeleton_global_inverse * rb_global

		skeleton.set_bone_global_pose_override(bone_idx, bone_global_pose, 1.0, true)

func _update_settle_check(delta: float):
	if is_settled:
		return

	var max_speed: float = 0.0
	for bone_name in bone_order:
		var data = bone_data.get(bone_name, null)
		if data == null:
			continue
		var rb: RigidBody3D = data["rigidbody"]
		var speed = rb.linear_velocity.length() + rb.angular_velocity.length() * 0.3
		if speed > max_speed:
			max_speed = speed

	if max_speed < settle_speed_threshold:
		settle_timer += delta
	else:
		settle_timer = 0.0

	if settle_timer >= settle_duration:
		is_settled = true
		emit_signal("ragdoll_settled")
		print("Ragdoll: 身体已静止")

func _on_falling_started(fall_info: Dictionary):
	if not enabled:
		return

	var com_vel: Vector3 = fall_info.get("com_velocity", Vector3.ZERO)
	var hips_vel: Vector3 = fall_info.get("hips_velocity", Vector3.ZERO)
	var ang_vel: Vector3 = fall_info.get("body_angular_velocity", Vector3.ZERO)

	var initial_vel = (com_vel + hips_vel) * 0.5
	start_ragdoll(initial_vel, ang_vel)

func _create_hud():
	hud_layer = CanvasLayer.new()
	hud_layer.name = "RagdollHUD"
	hud_layer.layer = 12
	get_tree().root.add_child.call_deferred(hud_layer)

	var panel = Panel.new()
	panel.name = "RagdollPanel"
	panel.position = hud_position
	panel.size = Vector2(300, 100)
	panel.modulate = Color(1, 1, 1, 0.9)
	hud_layer.add_child.call_deferred(panel)

	var y = 10
	var h = 22

	var title = Label.new()
	title.name = "TitleLabel"
	title.position = Vector2(10, y)
	title.text = "=== Ragdoll 系统 ==="
	title.add_theme_color_override("font_color", Color(0.5, 0.1, 0.5))
	title.add_theme_font_size_override("font_size", 13)
	panel.add_child.call_deferred(title)
	y += h + 4

	var state_label = Label.new()
	state_label.name = "StateLabel"
	state_label.position = Vector2(10, y)
	state_label.text = "状态: Standby"
	state_label.add_theme_font_size_override("font_size", 12)
	panel.add_child.call_deferred(state_label)
	y += h

	var bones_label = Label.new()
	bones_label.name = "BonesLabel"
	bones_label.position = Vector2(10, y)
	bones_label.text = "物理骨骼: 0 个, 关节: 0 个"
	bones_label.add_theme_color_override("font_color", Color(0.3, 0.3, 0.3))
	bones_label.add_theme_font_size_override("font_size", 11)
	panel.add_child.call_deferred(bones_label)
	y += h

	var speed_label = Label.new()
	speed_label.name = "SpeedLabel"
	speed_label.position = Vector2(10, y)
	speed_label.text = "最大速度: --"
	speed_label.add_theme_color_override("font_color", Color(0.3, 0.4, 0.5))
	speed_label.add_theme_font_size_override("font_size", 11)
	panel.add_child.call_deferred(speed_label)

func _update_hud():
	if hud_layer == null or not show_hud:
		return

	var panel = hud_layer.get_node_or_null("RagdollPanel")
	if panel == null:
		return

	var state_label = panel.get_node_or_null("StateLabel")
	if state_label != null:
		if not is_active:
			state_label.text = "状态: Standby"
			state_label.add_theme_color_override("font_color", Color(0.5, 0.5, 0.5))
		elif is_settled:
			state_label.text = "状态: Fallen (静止)"
			state_label.add_theme_color_override("font_color", Color(0.9, 0.2, 0.2))
		else:
			state_label.text = "状态: Ragdoll Active"
			state_label.add_theme_color_override("font_color", Color(0.95, 0.5, 0.1))

	var bones_label = panel.get_node_or_null("BonesLabel")
	if bones_label != null:
		bones_label.text = "物理骨骼: %d 个, 关节: %d 个" % [bone_data.size(), joints.size()]

	var speed_label = panel.get_node_or_null("SpeedLabel")
	if speed_label != null:
		if is_active:
			var max_speed: float = 0.0
			for bone_name in bone_order:
				var data = bone_data.get(bone_name, null)
				if data == null:
					continue
				var rb: RigidBody3D = data["rigidbody"]
				var speed = rb.linear_velocity.length()
				if speed > max_speed:
					max_speed = speed
			speed_label.text = "最大速度: %.3f m/s" % max_speed
			speed_label.add_theme_color_override("font_color",
				Color(0.2, 0.6, 0.2) if is_settled else Color(0.9, 0.4, 0.1))
		else:
			speed_label.text = "最大速度: --"
			speed_label.add_theme_color_override("font_color", Color(0.3, 0.3, 0.3))
