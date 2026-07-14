extends Node3D
# center_of_mass.gd - 重心(COM)计算与显示系统
# 根据身体所有主要骨骼的实时位置计算加权平均重心
# 仅用于显示，不控制身体，不实现摔倒
# COM每帧实时更新，反映 character_pose.gd / body_follow.gd / body_tilt.gd 修改后的最终骨骼状态
#
# 工作原理：
# 1. 收集身体主要骨骼（骨盆/躯干/头/双手/双腿等）的当前世界位置
# 2. 按质量权重计算加权平均位置 = COM
# 3. 骨盆(Hips)和躯干(Spine/Chest)权重最大，符合人体质量分布
# 4. 在场景中绘制调试球显示COM位置

@export var enabled: bool = true
@export var show_debug_ball: bool = true
@export var debug_ball_radius: float = 0.06
@export var debug_ball_color: Color = Color(1.0, 0.3, 0.2)

# === 各部位质量权重（Inspector可实时调整） ===
@export_group("质量权重")
@export var hips_weight: float = 3.0          # 骨盆（最大）
@export var spine_weight: float = 2.5         # 躯干下部
@export var chest_weight: float = 2.5         # 躯干上部
@export var neck_weight: float = 0.3
@export var head_weight: float = 1.0
@export var left_thigh_weight: float = 1.5
@export var right_thigh_weight: float = 1.5
@export var left_calf_weight: float = 1.0
@export var right_calf_weight: float = 1.0
@export var left_foot_weight: float = 0.5
@export var right_foot_weight: float = 0.5
@export var left_upper_arm_weight: float = 0.8
@export var right_upper_arm_weight: float = 0.8
@export var left_forearm_weight: float = 0.5
@export var right_forearm_weight: float = 0.5
@export var left_hand_weight: float = 0.3
@export var right_hand_weight: float = 0.3

@export_group("负重联动")
@export var use_weight_transfer: bool = true
@export var raised_leg_weight_scale: float = 0.12
@export var support_leg_weight_boost: float = 1.35
@export var limb_shift_mass_factor: float = 0.28
@export var torso_load_shift_strength: float = 0.16

var skeleton: Skeleton3D = null
var weight_transfer_node: Node = null
var character_pose_node: Node3D = null
var debug_ball: MeshInstance3D = null

# 站立参考姿态下的脚位置（用于计算抬腿位移对重心的拉动）
var left_foot_rest_pos: Vector3 = Vector3.ZERO
var right_foot_rest_pos: Vector3 = Vector3.ZERO
var rest_foot_captured: bool = false

# 骨骼索引
var hips_idx: int = -1
var spine_idx: int = -1
var chest_idx: int = -1
var neck_idx: int = -1
var head_idx: int = -1
var left_thigh_idx: int = -1
var right_thigh_idx: int = -1
var left_calf_idx: int = -1
var right_calf_idx: int = -1
var left_foot_idx: int = -1
var right_foot_idx: int = -1
var left_upper_arm_idx: int = -1
var right_upper_arm_idx: int = -1
var left_forearm_idx: int = -1
var right_forearm_idx: int = -1
var left_hand_idx: int = -1
var right_hand_idx: int = -1

# 当前COM世界位置（供外部读取）
var com_world_position: Vector3 = Vector3.ZERO

func _ready():
	# 在所有骨骼修改脚本之后运行，确保读取最终姿态
	# character_pose=100, body_follow=50, body_tilt=200, support_polygon=250
	# process_priority 值越大越晚处理
	# 必须在 COMBodyControl(280) 之前运行
	process_priority = 270

	var parent_node = get_parent()
	if parent_node != null:
		skeleton = parent_node.find_child("Skeleton3D", true, false) as Skeleton3D
	if skeleton == null:
		var char_node = get_node_or_null("../Character")
		if char_node != null:
			skeleton = char_node.find_child("Skeleton3D", true, false) as Skeleton3D

	if skeleton == null:
		push_warning("CenterOfMass: Skeleton3D 未找到，COM计算禁用")
		set_process(false)
		return

	var char_parent = get_parent()
	if char_parent != null:
		character_pose_node = char_parent
		weight_transfer_node = char_parent.find_child("WeightTransfer", true, false)

	_init_bones()
	_create_debug_ball()

func _init_bones():
	var hips_names = ["Hips", "mixamorig:Hips", "mixamorig_Hips"]
	var spine_names = ["Spine", "mixamorig:Spine", "mixamorig_Spine", "Spine1", "mixamorig:Spine1", "mixamorig_Spine1"]
	var chest_names = ["Chest", "mixamorig:Chest", "mixamorig_Chest", "Spine2", "mixamorig:Spine2", "mixamorig_Spine2"]
	var neck_names = ["Neck", "mixamorig:Neck", "mixamorig_Neck"]
	var head_names = ["Head", "mixamorig:Head", "mixamorig_Head"]
	var left_thigh_names = ["LeftUpLeg", "mixamorig:LeftUpLeg", "mixamorig_LeftUpLeg"]
	var right_thigh_names = ["RightUpLeg", "mixamorig:RightUpLeg", "mixamorig_RightUpLeg"]
	var left_calf_names = ["LeftLeg", "mixamorig:LeftLeg", "mixamorig_LeftLeg"]
	var right_calf_names = ["RightLeg", "mixamorig:RightLeg", "mixamorig_RightLeg"]
	var left_foot_names = ["LeftFoot", "mixamorig:LeftFoot", "mixamorig_LeftFoot"]
	var right_foot_names = ["RightFoot", "mixamorig:RightFoot", "mixamorig_RightFoot"]
	var left_upper_arm_names = ["LeftArm", "mixamorig:LeftArm", "mixamorig_LeftArm"]
	var right_upper_arm_names = ["RightArm", "mixamorig:RightArm", "mixamorig_RightArm"]
	var left_forearm_names = ["LeftForeArm", "mixamorig:LeftForeArm", "mixamorig_LeftForeArm"]
	var right_forearm_names = ["RightForeArm", "mixamorig:RightForeArm", "mixamorig_RightForeArm"]
	var left_hand_names = ["LeftHand", "mixamorig:LeftHand", "mixamorig_LeftHand"]
	var right_hand_names = ["RightHand", "mixamorig:RightHand", "mixamorig_RightHand"]

	hips_idx = _find_bone(hips_names)
	spine_idx = _find_bone(spine_names)
	chest_idx = _find_bone(chest_names)
	neck_idx = _find_bone(neck_names)
	head_idx = _find_bone(head_names)
	left_thigh_idx = _find_bone(left_thigh_names)
	right_thigh_idx = _find_bone(right_thigh_names)
	left_calf_idx = _find_bone(left_calf_names)
	right_calf_idx = _find_bone(right_calf_names)
	left_foot_idx = _find_bone(left_foot_names)
	right_foot_idx = _find_bone(right_foot_names)
	left_upper_arm_idx = _find_bone(left_upper_arm_names)
	right_upper_arm_idx = _find_bone(right_upper_arm_names)
	left_forearm_idx = _find_bone(left_forearm_names)
	right_forearm_idx = _find_bone(right_forearm_names)
	left_hand_idx = _find_bone(left_hand_names)
	right_hand_idx = _find_bone(right_hand_names)

	if hips_idx == -1 and spine_idx == -1 and chest_idx == -1:
		push_warning("CenterOfMass: 核心骨骼(Hips/Spine/Chest)均未找到，COM计算禁用")
		set_process(false)
		return

func _find_bone(names: Array) -> int:
	for n in names:
		var idx = skeleton.find_bone(n)
		if idx != -1:
			return idx
	return -1

func _create_debug_ball():
	if not show_debug_ball:
		return

	debug_ball = MeshInstance3D.new()
	debug_ball.name = "COMDebugBall"

	var sphere = SphereMesh.new()
	sphere.radius = debug_ball_radius
	sphere.height = debug_ball_radius * 2.0

	var mat = StandardMaterial3D.new()
	mat.albedo_color = debug_ball_color
	mat.emission_enabled = true
	mat.emission = debug_ball_color
	mat.emission_energy_multiplier = 0.8
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.no_depth_test = true
	sphere.material = mat

	debug_ball.mesh = sphere
	add_child(debug_ball)

	# 反向缩放以抵消父节点(Character)的缩放影响，保证调试球世界尺寸稳定
	var parent_node = get_parent()
	if parent_node != null and parent_node is Node3D:
		var char_scale: float = (parent_node as Node3D).scale.x
		if char_scale > 0.0001:
			var inv_scale: float = 1.0 / char_scale
			debug_ball.scale = Vector3(inv_scale, inv_scale, inv_scale)

func _process(_delta: float):
	if not enabled or skeleton == null:
		return

	if not rest_foot_captured:
		_capture_rest_foot_positions()
		rest_foot_captured = true

	var left_leg_scale: float = _leg_side_weight_scale(false)
	var right_leg_scale: float = _leg_side_weight_scale(true)

	var total_weight: float = 0.0
	var com_pos: Vector3 = Vector3.ZERO

	if hips_idx != -1:
		com_pos += _bone_world_pos(hips_idx) * hips_weight
		total_weight += hips_weight
	if spine_idx != -1:
		com_pos += _bone_world_pos(spine_idx) * spine_weight
		total_weight += spine_weight
	if chest_idx != -1:
		com_pos += _bone_world_pos(chest_idx) * chest_weight
		total_weight += chest_weight
	if neck_idx != -1:
		com_pos += _bone_world_pos(neck_idx) * neck_weight
		total_weight += neck_weight
	if head_idx != -1:
		com_pos += _bone_world_pos(head_idx) * head_weight
		total_weight += head_weight
	if left_thigh_idx != -1:
		var w: float = left_thigh_weight * left_leg_scale
		com_pos += _bone_world_pos(left_thigh_idx) * w
		total_weight += w
	if right_thigh_idx != -1:
		var w: float = right_thigh_weight * right_leg_scale
		com_pos += _bone_world_pos(right_thigh_idx) * w
		total_weight += w
	if left_calf_idx != -1:
		var w: float = left_calf_weight * left_leg_scale
		com_pos += _bone_world_pos(left_calf_idx) * w
		total_weight += w
	if right_calf_idx != -1:
		var w: float = right_calf_weight * right_leg_scale
		com_pos += _bone_world_pos(right_calf_idx) * w
		total_weight += w
	if left_foot_idx != -1:
		var w: float = left_foot_weight * left_leg_scale
		com_pos += _bone_world_pos(left_foot_idx) * w
		total_weight += w
	if right_foot_idx != -1:
		var w: float = right_foot_weight * right_leg_scale
		com_pos += _bone_world_pos(right_foot_idx) * w
		total_weight += w
	if left_upper_arm_idx != -1:
		com_pos += _bone_world_pos(left_upper_arm_idx) * left_upper_arm_weight
		total_weight += left_upper_arm_weight
	if right_upper_arm_idx != -1:
		com_pos += _bone_world_pos(right_upper_arm_idx) * right_upper_arm_weight
		total_weight += right_upper_arm_weight
	if left_forearm_idx != -1:
		com_pos += _bone_world_pos(left_forearm_idx) * left_forearm_weight
		total_weight += left_forearm_weight
	if right_forearm_idx != -1:
		com_pos += _bone_world_pos(right_forearm_idx) * right_forearm_weight
		total_weight += right_forearm_weight
	if left_hand_idx != -1:
		com_pos += _bone_world_pos(left_hand_idx) * left_hand_weight
		total_weight += left_hand_weight
	if right_hand_idx != -1:
		com_pos += _bone_world_pos(right_hand_idx) * right_hand_weight
		total_weight += right_hand_weight

	if total_weight > 0.0001:
		com_pos /= total_weight
		_update_rest_foot_if_standing()
		com_pos += _compute_pose_driven_shift()
		com_world_position = com_pos
		global_position = com_pos

func _update_rest_foot_if_standing():
	if character_pose_node == null:
		return
	var left_gamma: float = 0.0
	var right_gamma: float = 0.0
	if character_pose_node.has_method("get_left_leg_carry_gamma"):
		left_gamma = character_pose_node.get_left_leg_carry_gamma()
	if character_pose_node.has_method("get_right_leg_carry_gamma"):
		right_gamma = character_pose_node.get_right_leg_carry_gamma()
	if left_gamma < 1.0 and right_gamma < 1.0:
		if left_foot_idx != -1:
			left_foot_rest_pos = _bone_world_pos(left_foot_idx)
		if right_foot_idx != -1:
			right_foot_rest_pos = _bone_world_pos(right_foot_idx)

func _capture_rest_foot_positions():
	if left_foot_idx != -1:
		left_foot_rest_pos = _bone_world_pos(left_foot_idx)
	if right_foot_idx != -1:
		right_foot_rest_pos = _bone_world_pos(right_foot_idx)

func _compute_pose_driven_shift() -> Vector3:
	var shift: Vector3 = Vector3.ZERO
	shift += _compute_limb_displacement_shift(false)
	shift += _compute_limb_displacement_shift(true)
	shift += _compute_torso_load_shift()
	return shift

func _compute_limb_displacement_shift(is_right: bool) -> Vector3:
	if character_pose_node == null:
		return Vector3.ZERO

	var gamma: float = 0.0
	if is_right and character_pose_node.has_method("get_right_leg_carry_gamma"):
		gamma = character_pose_node.get_right_leg_carry_gamma()
	elif not is_right and character_pose_node.has_method("get_left_leg_carry_gamma"):
		gamma = character_pose_node.get_left_leg_carry_gamma()

	if gamma < 1.0:
		return Vector3.ZERO

	var foot_idx: int = right_foot_idx if is_right else left_foot_idx
	var rest_pos: Vector3 = right_foot_rest_pos if is_right else left_foot_rest_pos
	if foot_idx == -1:
		return Vector3.ZERO

	var current_pos: Vector3 = _bone_world_pos(foot_idx)
	var displacement: Vector3 = current_pos - rest_pos
	var gamma_factor: float = clamp(gamma / 90.0, 0.0, 1.0)
	return displacement * limb_shift_mass_factor * gamma_factor

func _compute_torso_load_shift() -> Vector3:
	if not use_weight_transfer or weight_transfer_node == null:
		return Vector3.ZERO
	if not weight_transfer_node.has_method("get_left_weight"):
		return Vector3.ZERO

	var left_w: float = weight_transfer_node.get_left_weight()
	var right_w: float = weight_transfer_node.get_right_weight()
	var bias: float = right_w - left_w
	if abs(bias) < 0.04:
		return Vector3.ZERO

	var char_node: Node3D = get_parent() as Node3D
	if char_node == null or hips_idx == -1:
		return Vector3.ZERO

	var hips_pos: Vector3 = _bone_world_pos(hips_idx)
	var support_pos: Vector3 = hips_pos

	if bias > 0.0 and right_foot_idx != -1:
		support_pos = _bone_world_pos(right_foot_idx)
	elif bias < 0.0 and left_foot_idx != -1:
		support_pos = _bone_world_pos(left_foot_idx)

	var to_support: Vector3 = support_pos - hips_pos
	to_support.y = 0.0
	if to_support.length() < 0.001:
		return Vector3.ZERO

	return to_support.normalized() * abs(bias) * torso_load_shift_strength

func _leg_side_weight_scale(is_right: bool) -> float:
	var unload: float = 0.0
	if character_pose_node != null:
		var gamma: float = 0.0
		if is_right and character_pose_node.has_method("get_right_leg_carry_gamma"):
			gamma = character_pose_node.get_right_leg_carry_gamma()
		elif not is_right and character_pose_node.has_method("get_left_leg_carry_gamma"):
			gamma = character_pose_node.get_left_leg_carry_gamma()
		unload = clamp(gamma / 90.0, 0.0, 1.0)

	var base_scale: float = lerpf(1.0, raised_leg_weight_scale, unload)

	if use_weight_transfer and weight_transfer_node != null and weight_transfer_node.has_method("get_left_weight"):
		var support_weight: float
		if is_right:
			support_weight = weight_transfer_node.get_right_weight()
		else:
			support_weight = weight_transfer_node.get_left_weight()
		base_scale *= lerpf(0.85, support_leg_weight_boost, support_weight)

	return base_scale

func _bone_world_pos(bone_idx: int) -> Vector3:
	# 获取骨骼关节在世界空间中的位置
	return skeleton.to_global(skeleton.get_bone_global_pose(bone_idx).origin)
