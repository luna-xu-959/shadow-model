extends Node3D
# body_tilt.gd - 身体倾斜系统（二阶段）
#
# 根据四肢动作自动产生平滑、限幅的躯干 / 肩膀倾斜：
#   - 左腿向前抬高 → 躯干略微向右倾（反向平衡）
#   - 右腿向前抬高 → 躯干略微向左倾
#   - 手臂前伸 → 肩膀与躯干同向略微跟随
#
# 不实现重心、不实现摔倒、不修改四肢控制（只读取骨骼姿态）。

@export var enabled: bool = true

@export_group("倾斜幅度")
@export var max_torso_tilt_deg: float = 8.0
@export var max_shoulder_tilt_deg: float = 5.0
@export var leg_counter_strength: float = 70.0
@export var arm_follow_strength: float = 40.0
@export var include_arms: bool = true
@export var motion_threshold: float = 0.02

@export_group("平滑（弹簧-阻尼）")
@export var rotational_mass: float = 1.2
@export var rotational_stiffness: float = 35.0
@export var rotational_damping: float = 7.0
@export var shoulder_follow_ratio: float = 0.65

var skeleton: Skeleton3D = null
var character_node: Node3D = null

var spine_idx: int = -1
var spine_parent_idx: int = -1
var chest_idx: int = -1
var chest_parent_idx: int = -1
var left_shoulder_idx: int = -1
var right_shoulder_idx: int = -1
var left_shoulder_parent_idx: int = -1
var right_shoulder_parent_idx: int = -1

var left_thigh_idx: int = -1
var right_thigh_idx: int = -1
var left_upper_arm_idx: int = -1
var right_upper_arm_idx: int = -1
var left_calf_idx: int = -1
var right_calf_idx: int = -1
var left_forearm_idx: int = -1
var right_forearm_idx: int = -1

var spine_rest_local: Transform3D = Transform3D.IDENTITY
var chest_rest_local: Transform3D = Transform3D.IDENTITY
var left_shoulder_rest_local: Transform3D = Transform3D.IDENTITY
var right_shoulder_rest_local: Transform3D = Transform3D.IDENTITY

var left_thigh_initial_local_basis: Basis = Basis.IDENTITY
var right_thigh_initial_local_basis: Basis = Basis.IDENTITY
var left_upper_arm_initial_local_basis: Basis = Basis.IDENTITY
var right_upper_arm_initial_local_basis: Basis = Basis.IDENTITY
var left_thigh_parent_initial_basis: Basis = Basis.IDENTITY
var right_thigh_parent_initial_basis: Basis = Basis.IDENTITY
var left_upper_arm_parent_initial_basis: Basis = Basis.IDENTITY
var right_upper_arm_parent_initial_basis: Basis = Basis.IDENTITY
var left_thigh_to_calf_offset: Vector3 = Vector3.ZERO
var right_thigh_to_calf_offset: Vector3 = Vector3.ZERO
var left_upper_arm_to_forearm_offset: Vector3 = Vector3.ZERO
var right_upper_arm_to_forearm_offset: Vector3 = Vector3.ZERO

var rest_captured: bool = false
var world_to_skeleton_scale: float = 1.0

var target_torso_roll: float = 0.0
var target_torso_pitch: float = 0.0
var current_torso_roll: float = 0.0
var current_torso_pitch: float = 0.0
var torso_roll_velocity: float = 0.0
var torso_pitch_velocity: float = 0.0

var target_left_shoulder_roll: float = 0.0
var target_left_shoulder_pitch: float = 0.0
var target_right_shoulder_roll: float = 0.0
var target_right_shoulder_pitch: float = 0.0
var current_left_shoulder_roll: float = 0.0
var current_left_shoulder_pitch: float = 0.0
var current_right_shoulder_roll: float = 0.0
var current_right_shoulder_pitch: float = 0.0
var left_shoulder_roll_velocity: float = 0.0
var left_shoulder_pitch_velocity: float = 0.0
var right_shoulder_roll_velocity: float = 0.0
var right_shoulder_pitch_velocity: float = 0.0

# 兼容其他系统重置调用（本阶段不使用）
var fall_blend: float = 0.0
var current_fall_lower: float = 0.0
var fall_base_y: float = 0.0

const SKELETON_FORWARD := Vector3(0, 0, -1)
const SKELETON_RIGHT := Vector3(1, 0, 0)

func _ready():
	# 在 character_pose(100) 之后读取四肢姿态
	process_priority = 200

	character_node = get_parent() as Node3D
	if character_node != null:
		skeleton = character_node.find_child("Skeleton3D", true, false) as Skeleton3D

	if skeleton == null:
		push_warning("BodyTilt: Skeleton3D 未找到，身体倾斜禁用")
		set_process(false)
		return

	if character_node != null:
		var char_scale: float = character_node.scale.x
		if char_scale > 0.0001:
			world_to_skeleton_scale = 1.0 / char_scale

	_init_bones()

func _init_bones():
	spine_idx = _find_bone(["Spine", "mixamorig:Spine", "mixamorig_Spine", "Spine1", "mixamorig:Spine1", "mixamorig_Spine1"])
	chest_idx = _find_bone(["Chest", "mixamorig:Chest", "mixamorig_Chest", "Spine2", "mixamorig:Spine2", "mixamorig_Spine2"])
	left_shoulder_idx = _find_bone(["LeftShoulder", "mixamorig:LeftShoulder", "mixamorig_LeftShoulder"])
	right_shoulder_idx = _find_bone(["RightShoulder", "mixamorig:RightShoulder", "mixamorig_RightShoulder"])
	left_thigh_idx = _find_bone(["LeftUpLeg", "mixamorig:LeftUpLeg", "mixamorig_LeftUpLeg"])
	right_thigh_idx = _find_bone(["RightUpLeg", "mixamorig:RightUpLeg", "mixamorig_RightUpLeg"])
	left_upper_arm_idx = _find_bone(["LeftArm", "mixamorig:LeftArm", "mixamorig_LeftArm"])
	right_upper_arm_idx = _find_bone(["RightArm", "mixamorig:RightArm", "mixamorig_RightArm"])
	left_calf_idx = _find_bone(["LeftLeg", "mixamorig:LeftLeg", "mixamorig_LeftLeg"])
	right_calf_idx = _find_bone(["RightLeg", "mixamorig:RightLeg", "mixamorig_RightLeg"])
	left_forearm_idx = _find_bone(["LeftForeArm", "mixamorig:LeftForeArm", "mixamorig_LeftForeArm"])
	right_forearm_idx = _find_bone(["RightForeArm", "mixamorig:RightForeArm", "mixamorig_RightForeArm"])

	if spine_idx == -1:
		push_warning("BodyTilt: Spine 骨骼未找到，身体倾斜禁用")
		set_process(false)
		return

	spine_parent_idx = skeleton.get_bone_parent(spine_idx)
	spine_rest_local = skeleton.get_bone_pose(spine_idx)
	if chest_idx != -1:
		chest_parent_idx = skeleton.get_bone_parent(chest_idx)
		chest_rest_local = skeleton.get_bone_pose(chest_idx)
	if left_shoulder_idx != -1:
		left_shoulder_parent_idx = skeleton.get_bone_parent(left_shoulder_idx)
		left_shoulder_rest_local = skeleton.get_bone_pose(left_shoulder_idx)
	if right_shoulder_idx != -1:
		right_shoulder_parent_idx = skeleton.get_bone_parent(right_shoulder_idx)
		right_shoulder_rest_local = skeleton.get_bone_pose(right_shoulder_idx)

func _find_bone(names: Array) -> int:
	for n in names:
		var idx = skeleton.find_bone(n)
		if idx != -1:
			return idx
	return -1

func _process(delta: float):
	if not enabled or skeleton == null or spine_idx == -1:
		return

	if not rest_captured:
		_capture_rest()
		rest_captured = true
		return

	_compute_target_tilts()
	_integrate_tilt_spring(delta)
	_apply_tilts()

func _compute_target_tilts():
	var left_leg_dev := _compute_limb_deviation(
		left_thigh_idx, left_calf_idx,
		left_thigh_initial_local_basis, left_thigh_parent_initial_basis,
		left_thigh_to_calf_offset)
	var right_leg_dev := _compute_limb_deviation(
		right_thigh_idx, right_calf_idx,
		right_thigh_initial_local_basis, right_thigh_parent_initial_basis,
		right_thigh_to_calf_offset)

	var left_leg_fwd: float = left_leg_dev.dot(SKELETON_FORWARD)
	var right_leg_fwd: float = right_leg_dev.dot(SKELETON_FORWARD)
	var left_leg_right: float = left_leg_dev.dot(SKELETON_RIGHT)
	var right_leg_right: float = right_leg_dev.dot(SKELETON_RIGHT)

	# 腿部：对侧平衡。左腿向前/向左活动 → 躯干向右倾；右腿同理反向。
	var leg_roll_signal: float = (left_leg_fwd + left_leg_right * 0.35) - (right_leg_fwd + right_leg_right * 0.35)
	var leg_pitch_signal: float = -(left_leg_fwd + right_leg_fwd) * 0.25

	var torso_roll: float = 0.0
	var torso_pitch: float = 0.0
	if abs(leg_roll_signal) >= motion_threshold:
		torso_roll += leg_roll_signal * (1.0 / world_to_skeleton_scale) * deg_to_rad(leg_counter_strength)
	if abs(leg_pitch_signal) >= motion_threshold:
		torso_pitch += leg_pitch_signal * (1.0 / world_to_skeleton_scale) * deg_to_rad(leg_counter_strength)

	var left_arm_roll: float = 0.0
	var left_arm_pitch: float = 0.0
	var right_arm_roll: float = 0.0
	var right_arm_pitch: float = 0.0

	if include_arms:
		var left_arm_dev := _compute_limb_deviation(
			left_upper_arm_idx, left_forearm_idx,
			left_upper_arm_initial_local_basis, left_upper_arm_parent_initial_basis,
			left_upper_arm_to_forearm_offset)
		var right_arm_dev := _compute_limb_deviation(
			right_upper_arm_idx, right_forearm_idx,
			right_upper_arm_initial_local_basis, right_upper_arm_parent_initial_basis,
			right_upper_arm_to_forearm_offset)

		left_arm_roll = left_arm_dev.dot(SKELETON_RIGHT)
		left_arm_pitch = left_arm_dev.dot(SKELETON_FORWARD)
		right_arm_roll = right_arm_dev.dot(SKELETON_RIGHT)
		right_arm_pitch = right_arm_dev.dot(SKELETON_FORWARD)

		var arm_scale: float = (1.0 / world_to_skeleton_scale) * deg_to_rad(arm_follow_strength)
		if abs(left_arm_roll) >= motion_threshold or abs(left_arm_pitch) >= motion_threshold:
			torso_roll += left_arm_roll * arm_scale * shoulder_follow_ratio
			torso_pitch += left_arm_pitch * arm_scale * shoulder_follow_ratio
		if abs(right_arm_roll) >= motion_threshold or abs(right_arm_pitch) >= motion_threshold:
			torso_roll += right_arm_roll * arm_scale * shoulder_follow_ratio
			torso_pitch += right_arm_pitch * arm_scale * shoulder_follow_ratio

	var max_torso: float = deg_to_rad(max_torso_tilt_deg)
	target_torso_roll = clamp(torso_roll, -max_torso, max_torso)
	target_torso_pitch = clamp(torso_pitch, -max_torso, max_torso)

	var max_shoulder: float = deg_to_rad(max_shoulder_tilt_deg)
	var shoulder_scale: float = (1.0 / world_to_skeleton_scale) * deg_to_rad(arm_follow_strength)
	target_left_shoulder_roll = clamp(left_arm_roll * shoulder_scale, -max_shoulder, max_shoulder)
	target_left_shoulder_pitch = clamp(left_arm_pitch * shoulder_scale, -max_shoulder, max_shoulder)
	target_right_shoulder_roll = clamp(right_arm_roll * shoulder_scale, -max_shoulder, max_shoulder)
	target_right_shoulder_pitch = clamp(right_arm_pitch * shoulder_scale, -max_shoulder, max_shoulder)

func _integrate_tilt_spring(delta: float):
	torso_roll_velocity = _integrate_axis(target_torso_roll, current_torso_roll, torso_roll_velocity, delta)
	current_torso_roll += torso_roll_velocity * delta
	torso_pitch_velocity = _integrate_axis(target_torso_pitch, current_torso_pitch, torso_pitch_velocity, delta)
	current_torso_pitch += torso_pitch_velocity * delta

	left_shoulder_roll_velocity = _integrate_axis(target_left_shoulder_roll, current_left_shoulder_roll, left_shoulder_roll_velocity, delta)
	current_left_shoulder_roll += left_shoulder_roll_velocity * delta
	left_shoulder_pitch_velocity = _integrate_axis(target_left_shoulder_pitch, current_left_shoulder_pitch, left_shoulder_pitch_velocity, delta)
	current_left_shoulder_pitch += left_shoulder_pitch_velocity * delta

	right_shoulder_roll_velocity = _integrate_axis(target_right_shoulder_roll, current_right_shoulder_roll, right_shoulder_roll_velocity, delta)
	current_right_shoulder_roll += right_shoulder_roll_velocity * delta
	right_shoulder_pitch_velocity = _integrate_axis(target_right_shoulder_pitch, current_right_shoulder_pitch, right_shoulder_pitch_velocity, delta)
	current_right_shoulder_pitch += right_shoulder_pitch_velocity * delta

func _integrate_axis(target: float, current: float, velocity: float, delta: float) -> float:
	var spring: float = (target - current) * rotational_stiffness
	var damp: float = -velocity * rotational_damping
	return velocity + (spring + damp) / max(rotational_mass, 0.001) * delta

func _apply_tilts():
	_apply_bone_tilt(spine_idx, spine_parent_idx, spine_rest_local, current_torso_roll, current_torso_pitch)
	if chest_idx != -1:
		_apply_bone_tilt(
			chest_idx, chest_parent_idx, chest_rest_local,
			current_torso_roll * 0.55, current_torso_pitch * 0.55)
	if left_shoulder_idx != -1:
		var shoulder_roll: float = current_torso_roll * shoulder_follow_ratio + current_left_shoulder_roll
		var shoulder_pitch: float = current_torso_pitch * shoulder_follow_ratio + current_left_shoulder_pitch
		_apply_bone_tilt(left_shoulder_idx, left_shoulder_parent_idx, left_shoulder_rest_local, shoulder_roll, shoulder_pitch)
	if right_shoulder_idx != -1:
		var shoulder_roll: float = current_torso_roll * shoulder_follow_ratio + current_right_shoulder_roll
		var shoulder_pitch: float = current_torso_pitch * shoulder_follow_ratio + current_right_shoulder_pitch
		_apply_bone_tilt(right_shoulder_idx, right_shoulder_parent_idx, right_shoulder_rest_local, shoulder_roll, shoulder_pitch)

func _apply_bone_tilt(bone_idx: int, parent_idx: int, rest_local: Transform3D, roll: float, pitch: float):
	if bone_idx == -1:
		return
	var roll_quat: Quaternion = Quaternion(SKELETON_FORWARD, roll)
	var pitch_quat: Quaternion = Quaternion(SKELETON_RIGHT, pitch)
	var combined: Quaternion = pitch_quat * roll_quat

	var parent_global_basis: Basis = Basis.IDENTITY
	if parent_idx >= 0:
		parent_global_basis = skeleton.get_bone_global_pose(parent_idx).basis
	var tilt_in_parent_space: Basis = parent_global_basis.inverse() * Basis(combined) * parent_global_basis

	var bone_pose: Transform3D = rest_local
	bone_pose.basis = tilt_in_parent_space * rest_local.basis
	skeleton.set_bone_pose(bone_idx, bone_pose)

func _compute_limb_deviation(upper_idx: int, lower_idx: int,
		initial_local_basis: Basis, parent_initial_basis: Basis,
		offset: Vector3) -> Vector3:
	if upper_idx == -1 or lower_idx == -1:
		return Vector3.ZERO
	var cur_basis: Basis = skeleton.get_bone_pose(upper_idx).basis
	var tip_at_rest: Vector3 = initial_local_basis * offset
	var tip_current: Vector3 = cur_basis * offset
	return parent_initial_basis * (tip_current - tip_at_rest)

func _capture_rest():
	if left_thigh_idx != -1:
		left_thigh_initial_local_basis = skeleton.get_bone_pose(left_thigh_idx).basis
		var lt_init_global: Basis = skeleton.get_bone_global_pose(left_thigh_idx).basis
		left_thigh_parent_initial_basis = lt_init_global * left_thigh_initial_local_basis.inverse()
	if right_thigh_idx != -1:
		right_thigh_initial_local_basis = skeleton.get_bone_pose(right_thigh_idx).basis
		var rt_init_global: Basis = skeleton.get_bone_global_pose(right_thigh_idx).basis
		right_thigh_parent_initial_basis = rt_init_global * right_thigh_initial_local_basis.inverse()
	if left_upper_arm_idx != -1:
		left_upper_arm_initial_local_basis = skeleton.get_bone_pose(left_upper_arm_idx).basis
		var lua_init_global: Basis = skeleton.get_bone_global_pose(left_upper_arm_idx).basis
		left_upper_arm_parent_initial_basis = lua_init_global * left_upper_arm_initial_local_basis.inverse()
	if right_upper_arm_idx != -1:
		right_upper_arm_initial_local_basis = skeleton.get_bone_pose(right_upper_arm_idx).basis
		var rua_init_global: Basis = skeleton.get_bone_global_pose(right_upper_arm_idx).basis
		right_upper_arm_parent_initial_basis = rua_init_global * right_upper_arm_initial_local_basis.inverse()

	if left_calf_idx != -1:
		left_thigh_to_calf_offset = skeleton.get_bone_pose(left_calf_idx).origin
	if right_calf_idx != -1:
		right_thigh_to_calf_offset = skeleton.get_bone_pose(right_calf_idx).origin
	if left_forearm_idx != -1:
		left_upper_arm_to_forearm_offset = skeleton.get_bone_pose(left_forearm_idx).origin
	if right_forearm_idx != -1:
		right_upper_arm_to_forearm_offset = skeleton.get_bone_pose(right_forearm_idx).origin
