extends Node3D

var animation_player: AnimationPlayer = null
var skeleton: Skeleton3D = null

const TEXTURE_PATHS := {
	"body": "res://character_3d卡通外星人模型_basecolor.jpg",
	"bottom": "res://character_3d+模型内裤_basecolor.jpg",
	"hat": "res://character_紫色棒球帽3d模型_basecolor.jpg",
	"top": "res://character_紫色羽绒背心3d模型_basecolor.jpg",
}

@export var auto_calibrate: bool = true
@export var model_scale: float = 183.6
@export var size_multiplier: float = 0.003
@export var model_rotation_y_deg: float = -90.0
@export var model_position_offset: Vector3 = Vector3.ZERO
@export var auto_spawn_on_map_center: bool = true
@export var spawn_height_offset: float = 0.02

@export var left_leg_raise_speed: float = 8.0
@export var left_thigh_raise_angle_deg: float = 90.0
@export var left_calf_bend_angle_deg: float = 90.0

@export var step_length: float = 0.2
@export var step_phase_a_duration: float = 0.12
@export var step_phase_b_duration: float = 0.22
@export var step_forward_thigh_angle_deg: float = 30.0
@export var step_foot_lift_height: float = 0.05

@export var max_mouse_distance: float = 150.0
@export var max_raise_angle_deg: float = 120.0
@export var min_raise_angle_deg: float = 0.0
@export var leg_horizontal_angle_deg: float = 90.0
@export var mouse_control_smooth: float = 15.0
@export var mouse_drag_threshold: float = 8.0
@export var leg_carry_decay_speed: float = 2.0

enum StepState { NONE, PHASE_A, PHASE_B }
var step_state: StepState = StepState.NONE
var step_time: float = 0.0
var step_start_pos: Vector3 = Vector3.ZERO
var step_end_pos: Vector3 = Vector3.ZERO
var step_forward_dir: Vector3 = Vector3.FORWARD
var step_start_left_leg_weight: float = 0.0
var step_start_gamma: float = -1.0
var step_start_theta: float = 0.0
var step_is_right_leg: bool = false

var is_mouse_controlling: bool = false
var is_right_mouse_controlling: bool = false
var input_enabled: bool = true
var mouse_start_pos: Vector2 = Vector2.ZERO
var mouse_current_pos: Vector2 = Vector2.ZERO
var current_gamma: float = 0.0
var target_gamma: float = 0.0
var current_theta: float = 0.0
var target_theta: float = 0.0

var right_mouse_start_pos: Vector2 = Vector2.ZERO
var right_mouse_current_pos: Vector2 = Vector2.ZERO
var right_current_gamma: float = 0.0
var right_target_gamma: float = 0.0
var right_current_theta: float = 0.0
var right_target_theta: float = 0.0

# 松手后保留的抬腿姿态（切换控制肢体时重心不会瞬间回正）
var left_leg_carry_gamma: float = 0.0
var left_leg_carry_theta: float = 0.0
var right_leg_carry_gamma: float = 0.0
var right_leg_carry_theta: float = 0.0

var control_hud: CanvasLayer = null
var hud_visible: bool = false

var left_thigh_bone_idx: int = -1
var left_calf_bone_idx: int = -1
var is_left_leg_raised: bool = false
var left_leg_raise_weight: float = 0.0

var left_thigh_rest_pose: Transform3D = Transform3D.IDENTITY
var left_calf_rest_pose: Transform3D = Transform3D.IDENTITY

var right_thigh_bone_idx: int = -1
var right_calf_bone_idx: int = -1
var is_right_leg_raised: bool = false
var right_leg_raise_weight: float = 0.0

var right_thigh_rest_pose: Transform3D = Transform3D.IDENTITY
var right_calf_rest_pose: Transform3D = Transform3D.IDENTITY

enum ControlMode { LEGS, ARMS }
var control_mode: ControlMode = ControlMode.LEGS
var step_is_arm: bool = false

var left_arm_returning: bool = false
var right_arm_returning: bool = false
@export var arm_return_speed: float = 8.0

var left_upper_arm_bone_idx: int = -1
var left_forearm_bone_idx: int = -1
var left_hand_bone_idx: int = -1
var left_upper_arm_rest_pose: Transform3D = Transform3D.IDENTITY
var left_forearm_rest_pose: Transform3D = Transform3D.IDENTITY
var left_arm_base_upper: Transform3D = Transform3D.IDENTITY
var left_arm_base_forearm: Transform3D = Transform3D.IDENTITY
var left_arm_base_global_upper: Transform3D = Transform3D.IDENTITY
var left_arm_base_global_forearm: Transform3D = Transform3D.IDENTITY
var left_arm_bone_local_down: Vector3 = Vector3(0, -1, 0)
var left_arm_bend_axis_local: Vector3 = Vector3.ZERO
var left_forearm_bone_local_down: Vector3 = Vector3(0, -1, 0)

var right_upper_arm_bone_idx: int = -1
var right_forearm_bone_idx: int = -1
var right_hand_bone_idx: int = -1
var right_upper_arm_rest_pose: Transform3D = Transform3D.IDENTITY
var right_forearm_rest_pose: Transform3D = Transform3D.IDENTITY
var right_arm_base_upper: Transform3D = Transform3D.IDENTITY
var right_arm_base_forearm: Transform3D = Transform3D.IDENTITY
var right_arm_base_global_upper: Transform3D = Transform3D.IDENTITY
var right_arm_base_global_forearm: Transform3D = Transform3D.IDENTITY
var right_arm_bone_local_down: Vector3 = Vector3(0, -1, 0)
var right_arm_bend_axis_local: Vector3 = Vector3.ZERO
var right_forearm_bone_local_down: Vector3 = Vector3(0, -1, 0)

func _ready():
	process_priority = 100
	
	skeleton = get_node_or_null("Skeleton3D")
	if skeleton == null:
		skeleton = get_node_or_null("Armature/Skeleton3D")
	
	animation_player = get_node_or_null("AnimationPlayer")
	if animation_player == null:
		animation_player = get_node_or_null("Armature/AnimationPlayer")
	
	var children := get_children()
	for child in children:
		var ap := child.find_child("AnimationPlayer", true, false)
		if ap != null and ap is AnimationPlayer:
			animation_player = ap
			break
		var sk := child.find_child("Skeleton3D", true, false)
		if sk != null and sk is Skeleton3D:
			skeleton = sk
	
	apply_materials()
	
	if auto_calibrate:
		calibrate_to_original()
	else:
		var final_scale := model_scale * size_multiplier
		scale = Vector3(final_scale, final_scale, final_scale)
		rotation.y = deg_to_rad(model_rotation_y_deg)
		position += model_position_offset
	
	if animation_player != null:
		var anim_names = animation_player.get_animation_list()
		if anim_names.size() > 0:
			animation_player.play(anim_names[0])
	
	_init_left_leg_bones()
	_init_right_leg_bones()
	_init_arm_bones()
	_create_control_hud()
	_init_weight_transfer()

	if auto_spawn_on_map_center:
		call_deferred("_spawn_on_map_center")

func _init_left_leg_bones():
	if skeleton == null:
		return
	
	var thigh_names = ["LeftUpLeg", "mixamorig:LeftUpLeg", "mixamorig_LeftUpLeg", "LeftUpLeg_01", "Thigh_L", "Bip001_L_Thigh"]
	var calf_names = ["LeftLeg", "mixamorig:LeftLeg", "mixamorig_LeftLeg", "LeftLeg_01", "Calf_L", "Bip001_L_Calf"]
	
	for bone_name in thigh_names:
		var idx = skeleton.find_bone(bone_name)
		if idx != -1:
			left_thigh_bone_idx = idx
			break
	
	for bone_name in calf_names:
		var idx = skeleton.find_bone(bone_name)
		if idx != -1:
			left_calf_bone_idx = idx
			break
	
	if left_thigh_bone_idx == -1 or left_calf_bone_idx == -1:
		var bone_count = skeleton.get_bone_count()
		for i in range(bone_count):
			var bone_name = skeleton.get_bone_name(i)
			if left_thigh_bone_idx == -1 and bone_name.to_lower().contains("left") and bone_name.to_lower().contains("upleg"):
				left_thigh_bone_idx = i
			elif left_calf_bone_idx == -1 and bone_name.to_lower().contains("left") and bone_name.to_lower().contains("leg") and not bone_name.to_lower().contains("up") and not bone_name.to_lower().contains("foot"):
				left_calf_bone_idx = i
	
	if left_thigh_bone_idx != -1:
		left_thigh_rest_pose = skeleton.get_bone_pose(left_thigh_bone_idx)
		print("Left thigh bone found: ", skeleton.get_bone_name(left_thigh_bone_idx))
	else:
		print("WARNING: Left thigh bone not found!")
		var bone_count = skeleton.get_bone_count()
		print("Available bones (", bone_count, " total):")
		for i in range(bone_count):
			print("  ", i, ": ", skeleton.get_bone_name(i))
	
	if left_calf_bone_idx != -1:
		left_calf_rest_pose = skeleton.get_bone_pose(left_calf_bone_idx)
		print("Left calf bone found: ", skeleton.get_bone_name(left_calf_bone_idx))
	else:
		print("WARNING: Left calf bone not found!")

func _init_right_leg_bones():
	if skeleton == null:
		return
	
	var thigh_names = ["RightUpLeg", "mixamorig:RightUpLeg", "mixamorig_RightUpLeg", "RightUpLeg_01", "Thigh_R", "Bip001_R_Thigh"]
	var calf_names = ["RightLeg", "mixamorig:RightLeg", "mixamorig_RightLeg", "RightLeg_01", "Calf_R", "Bip001_R_Calf"]
	
	for bone_name in thigh_names:
		var idx = skeleton.find_bone(bone_name)
		if idx != -1:
			right_thigh_bone_idx = idx
			break
	
	for bone_name in calf_names:
		var idx = skeleton.find_bone(bone_name)
		if idx != -1:
			right_calf_bone_idx = idx
			break
	
	if right_thigh_bone_idx == -1 or right_calf_bone_idx == -1:
		var bone_count = skeleton.get_bone_count()
		for i in range(bone_count):
			var bone_name = skeleton.get_bone_name(i)
			if right_thigh_bone_idx == -1 and bone_name.to_lower().contains("right") and bone_name.to_lower().contains("upleg"):
				right_thigh_bone_idx = i
			elif right_calf_bone_idx == -1 and bone_name.to_lower().contains("right") and bone_name.to_lower().contains("leg") and not bone_name.to_lower().contains("up") and not bone_name.to_lower().contains("foot"):
				right_calf_bone_idx = i
	
	if right_thigh_bone_idx != -1:
		right_thigh_rest_pose = skeleton.get_bone_pose(right_thigh_bone_idx)
		print("Right thigh bone found: ", skeleton.get_bone_name(right_thigh_bone_idx))
	else:
		print("WARNING: Right thigh bone not found!")
	
	if right_calf_bone_idx != -1:
		right_calf_rest_pose = skeleton.get_bone_pose(right_calf_bone_idx)
		print("Right calf bone found: ", skeleton.get_bone_name(right_calf_bone_idx))
	else:
		print("WARNING: Right calf bone not found!")

func _init_arm_bones():
	if skeleton == null:
		return
	
	var left_upper_names = ["LeftArm", "mixamorig:LeftArm", "mixamorig_LeftArm", "LeftArm_01", "UpperArm_L"]
	var left_forearm_names = ["LeftForeArm", "mixamorig:LeftForeArm", "mixamorig_LeftForeArm", "LeftForeArm_01", "Forearm_L"]
	var left_hand_names = ["LeftHand", "mixamorig:LeftHand", "mixamorig_LeftHand", "LeftHand_01", "Hand_L"]
	var right_upper_names = ["RightArm", "mixamorig:RightArm", "mixamorig_RightArm", "RightArm_01", "UpperArm_R"]
	var right_forearm_names = ["RightForeArm", "mixamorig:RightForeArm", "mixamorig_RightForeArm", "RightForeArm_01", "Forearm_R"]
	var right_hand_names = ["RightHand", "mixamorig:RightHand", "mixamorig_RightHand", "RightHand_01", "Hand_R"]
	
	for bone_name in left_upper_names:
		var idx = skeleton.find_bone(bone_name)
		if idx != -1:
			left_upper_arm_bone_idx = idx
			break
	for bone_name in left_forearm_names:
		var idx = skeleton.find_bone(bone_name)
		if idx != -1:
			left_forearm_bone_idx = idx
			break
	for bone_name in left_hand_names:
		var idx = skeleton.find_bone(bone_name)
		if idx != -1:
			left_hand_bone_idx = idx
			break
	for bone_name in right_upper_names:
		var idx = skeleton.find_bone(bone_name)
		if idx != -1:
			right_upper_arm_bone_idx = idx
			break
	for bone_name in right_forearm_names:
		var idx = skeleton.find_bone(bone_name)
		if idx != -1:
			right_forearm_bone_idx = idx
			break
	for bone_name in right_hand_names:
		var idx = skeleton.find_bone(bone_name)
		if idx != -1:
			right_hand_bone_idx = idx
			break
	
	if left_upper_arm_bone_idx != -1:
		left_upper_arm_rest_pose = skeleton.get_bone_pose(left_upper_arm_bone_idx)
		print("Left upper arm bone found: ", skeleton.get_bone_name(left_upper_arm_bone_idx))
	else:
		print("WARNING: Left upper arm bone not found!")
	if left_forearm_bone_idx != -1:
		left_forearm_rest_pose = skeleton.get_bone_pose(left_forearm_bone_idx)
		print("Left forearm bone found: ", skeleton.get_bone_name(left_forearm_bone_idx))
	else:
		print("WARNING: Left forearm bone not found!")
	if left_hand_bone_idx != -1:
		print("Left hand bone found: ", skeleton.get_bone_name(left_hand_bone_idx))
	else:
		print("WARNING: Left hand bone not found!")
	if right_upper_arm_bone_idx != -1:
		right_upper_arm_rest_pose = skeleton.get_bone_pose(right_upper_arm_bone_idx)
		print("Right upper arm bone found: ", skeleton.get_bone_name(right_upper_arm_bone_idx))
	else:
		print("WARNING: Right upper arm bone not found!")
	if right_forearm_bone_idx != -1:
		right_forearm_rest_pose = skeleton.get_bone_pose(right_forearm_bone_idx)
		print("Right forearm bone found: ", skeleton.get_bone_name(right_forearm_bone_idx))
	else:
		print("WARNING: Right forearm bone not found!")
	if right_hand_bone_idx != -1:
		print("Right hand bone found: ", skeleton.get_bone_name(right_hand_bone_idx))
	else:
		print("WARNING: Right hand bone not found!")

func apply_materials():
	if skeleton == null:
		return
	
	var mesh_nodes := ["body", "bottom", "hat", "top"]
	
	for mesh_name in mesh_nodes:
		var mesh_node = skeleton.get_node_or_null(mesh_name)
		if mesh_node != null and mesh_node is MeshInstance3D:
			var mi: MeshInstance3D = mesh_node
			var tex_path: String = TEXTURE_PATHS.get(mesh_name, "")
			if tex_path != "" and ResourceLoader.exists(tex_path):
				var tex: Texture2D = load(tex_path)
				if tex != null:
					var mat = StandardMaterial3D.new()
					mat.albedo_texture = tex
					mat.metallic = 0.0
					mat.roughness = 0.8
					mi.set_surface_override_material(0, mat)

func calibrate_to_original():
	if not ResourceLoader.exists("res://character.glb"):
		return
	
	var original_scene: PackedScene = load("res://character.glb")
	if original_scene == null:
		return
	
	var instance = original_scene.instantiate()
	add_child(instance)
	
	var orig_meshes = instance.find_children("*", "MeshInstance3D", true, false)
	var orig_top: float = -9999.0
	var orig_bottom: float = 9999.0
	for m in orig_meshes:
		if m is MeshInstance3D:
			var aabb: AABB = m.get_aabb()
			var t: float = aabb.position.y + aabb.size.y
			var b: float = aabb.position.y
			if t > orig_top:
				orig_top = t
			if b < orig_bottom:
				orig_bottom = b
	
	instance.queue_free()
	
	if skeleton == null:
		return
	
	var idle_meshes = skeleton.find_children("*", "MeshInstance3D", true, false)
	var idle_top: float = -9999.0
	var idle_bottom: float = 9999.0
	for m in idle_meshes:
		if m is MeshInstance3D:
			var aabb: AABB = m.get_aabb()
			var t: float = aabb.position.y + aabb.size.y
			var b: float = aabb.position.y
			if t > idle_top:
				idle_top = t
			if b < idle_bottom:
				idle_bottom = b
	
	var idle_height: float = idle_top - idle_bottom
	var orig_height: float = orig_top - orig_bottom
	
	if idle_height > 0:
		var scale_factor: float = orig_height / idle_height * size_multiplier
		model_scale = scale_factor
		scale = Vector3(scale_factor, scale_factor, scale_factor)
		
		var scaled_idle_bottom: float = idle_bottom * scale_factor
		position.y = -scaled_idle_bottom + model_position_offset.y
		position.x += model_position_offset.x
		position.z += model_position_offset.z
		
		rotation.y = deg_to_rad(model_rotation_y_deg)

func _spawn_on_map_center():
	var map_node = get_parent().get_node_or_null("Map") if get_parent() != null else null
	var spawn_xz := Vector2.ZERO
	var ground_y := 0.0

	if map_node != null:
		var bounds = _compute_node_mesh_bounds(map_node)
		if bounds.has("valid") and bounds.valid:
			spawn_xz = Vector2(bounds.center.x, bounds.center.z)
			ground_y = bounds.top_y

	global_position.x = spawn_xz.x + model_position_offset.x
	global_position.z = spawn_xz.y + model_position_offset.z

	var feet_y = _get_feet_bottom_y()
	global_position.y += ground_y - feet_y + spawn_height_offset + model_position_offset.y

func _compute_node_mesh_bounds(root: Node) -> Dictionary:
	var gmin := Vector3(INF, INF, INF)
	var gmax := Vector3(-INF, -INF, -INF)
	var found := false
	for mesh_node in root.find_children("*", "MeshInstance3D", true, false):
		if mesh_node is MeshInstance3D:
			var aabb: AABB = mesh_node.get_aabb()
			var gt: Transform3D = mesh_node.global_transform
			for corner in _aabb_corners(aabb):
				var wp: Vector3 = gt * corner
				gmin = gmin.min(wp)
				gmax = gmax.max(wp)
				found = true
	if not found:
		return {"valid": false}
	return {
		"valid": true,
		"center": (gmin + gmax) * 0.5,
		"top_y": gmax.y,
	}

func _aabb_corners(aabb: AABB) -> Array:
	var p := aabb.position
	var s := aabb.size
	return [
		p,
		p + Vector3(s.x, 0.0, 0.0),
		p + Vector3(0.0, s.y, 0.0),
		p + Vector3(0.0, 0.0, s.z),
		p + Vector3(s.x, s.y, 0.0),
		p + Vector3(s.x, 0.0, s.z),
		p + Vector3(0.0, s.y, s.z),
		p + s,
	]

func _get_feet_bottom_y() -> float:
	if skeleton == null:
		return global_position.y

	var min_y := INF
	var foot_names = [
		["LeftFoot", "mixamorig:LeftFoot", "mixamorig_LeftFoot"],
		["RightFoot", "mixamorig:RightFoot", "mixamorig_RightFoot"],
	]
	for names in foot_names:
		var foot_idx := -1
		for n in names:
			foot_idx = skeleton.find_bone(n)
			if foot_idx != -1:
				break
		if foot_idx != -1:
			var foot_y = skeleton.to_global(skeleton.get_bone_global_pose(foot_idx).origin).y
			min_y = min(min_y, foot_y)

	if min_y < INF:
		return min_y

	for mesh_node in skeleton.find_children("*", "MeshInstance3D", true, false):
		if mesh_node is MeshInstance3D:
			var aabb: AABB = mesh_node.get_aabb()
			var gt: Transform3D = mesh_node.global_transform
			for corner in _aabb_corners(aabb):
				min_y = min(min_y, (gt * corner).y)

	if min_y < INF:
		return min_y
	return global_position.y

func set_input_enabled(enabled: bool) -> void:
	input_enabled = enabled
	if enabled:
		return
	_cancel_active_mouse_control(false)
	_cancel_active_mouse_control(true)
	left_arm_returning = false
	right_arm_returning = false
	step_state = StepState.NONE

func on_fallen() -> void:
	if control_hud != null:
		var label = control_hud.get_node_or_null("StatusLabel")
		if label != null:
			label.text = "已倒地 - 按 R 起身"

func reset_after_fall() -> void:
	input_enabled = true
	is_mouse_controlling = false
	is_right_mouse_controlling = false
	left_arm_returning = false
	right_arm_returning = false
	step_state = StepState.NONE
	current_gamma = 0.0
	current_theta = 0.0
	right_current_gamma = 0.0
	right_current_theta = 0.0
	left_leg_carry_gamma = 0.0
	left_leg_carry_theta = 0.0
	right_leg_carry_gamma = 0.0
	right_leg_carry_theta = 0.0
	var body_tilt = get_node_or_null("BodyTilt")
	if body_tilt != null:
		body_tilt.current_fall_lower = 0.0
		body_tilt.fall_blend = 0.0
		if body_tilt.fall_base_y > 0.0:
			global_position.y = body_tilt.fall_base_y
	if skeleton != null:
		if left_thigh_bone_idx != -1:
			skeleton.set_bone_pose(left_thigh_bone_idx, left_thigh_rest_pose)
		if left_calf_bone_idx != -1:
			skeleton.set_bone_pose(left_calf_bone_idx, left_calf_rest_pose)
		if right_thigh_bone_idx != -1:
			skeleton.set_bone_pose(right_thigh_bone_idx, right_thigh_rest_pose)
		if right_calf_bone_idx != -1:
			skeleton.set_bone_pose(right_calf_bone_idx, right_calf_rest_pose)
	if control_hud != null:
		var label = control_hud.get_node_or_null("StatusLabel")
		if label != null:
			label.text = "已起身 - 继续控制"

func _is_in_fall_pose_state() -> bool:
	var fall_detector = get_node_or_null("FallDetector")
	if fall_detector == null:
		return false
	var fall_state = fall_detector.get("fall_state")
	if fall_state == null:
		return false
	return int(fall_state) != 0

func _cancel_active_mouse_control(is_right: bool) -> void:
	if is_right:
		if not is_right_mouse_controlling:
			return
		right_leg_carry_gamma = right_current_gamma
		right_leg_carry_theta = right_current_theta
		is_right_mouse_controlling = false
	else:
		if not is_mouse_controlling:
			return
		left_leg_carry_gamma = current_gamma
		left_leg_carry_theta = current_theta
		is_mouse_controlling = false

func _release_mouse_control(is_right: bool, allow_step: bool = true) -> void:
	if is_right:
		if not is_right_mouse_controlling:
			return
		right_leg_carry_gamma = right_current_gamma
		right_leg_carry_theta = right_current_theta
		is_right_mouse_controlling = false
		if control_hud != null and not is_mouse_controlling:
			var label = control_hud.get_node_or_null("StatusLabel")
			if label != null:
				label.text = ""
		if control_mode == ControlMode.ARMS:
			right_arm_returning = true
			right_target_gamma = 0.0
		elif allow_step and input_enabled and step_state == StepState.NONE and _has_mouse_drag(true) and right_current_gamma > 2.0:
			_start_right_step_from_mouse()
	else:
		if not is_mouse_controlling:
			return
		left_leg_carry_gamma = current_gamma
		left_leg_carry_theta = current_theta
		is_mouse_controlling = false
		if control_hud != null and not is_right_mouse_controlling:
			var label = control_hud.get_node_or_null("StatusLabel")
			if label != null:
				label.text = ""
		if control_mode == ControlMode.ARMS:
			left_arm_returning = true
			target_gamma = 0.0
		elif allow_step and input_enabled and step_state == StepState.NONE and _has_mouse_drag() and current_gamma > 2.0:
			_start_step_from_mouse()

func _sync_mouse_button_state() -> void:
	if is_mouse_controlling and not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
		_release_mouse_control(false)
	if is_right_mouse_controlling and not Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT):
		_release_mouse_control(true)

func _input(event: InputEvent):
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_R:
		var fall_detector = get_node_or_null("FallDetector")
		if fall_detector != null and fall_detector.has_method("request_recovery"):
			fall_detector.request_recovery()
			return
	if not input_enabled:
		return
	if event is InputEventKey and event.keycode == KEY_SPACE and event.pressed:
		if control_mode == ControlMode.LEGS:
			control_mode = ControlMode.ARMS
		else:
			control_mode = ControlMode.LEGS
		is_mouse_controlling = false
		is_right_mouse_controlling = false
		left_arm_returning = false
		right_arm_returning = false
		if control_mode == ControlMode.ARMS and skeleton != null:
			if left_upper_arm_bone_idx != -1:
				left_arm_base_upper = skeleton.get_bone_pose(left_upper_arm_bone_idx)
				left_arm_base_global_upper = skeleton.get_bone_global_pose(left_upper_arm_bone_idx)
			if left_forearm_bone_idx != -1:
				left_arm_base_forearm = skeleton.get_bone_pose(left_forearm_bone_idx)
				left_arm_base_global_forearm = skeleton.get_bone_global_pose(left_forearm_bone_idx)
			if left_upper_arm_bone_idx != -1 and left_forearm_bone_idx != -1:
				var upper_origin = left_arm_base_global_upper.origin
				var forearm_origin = left_arm_base_global_forearm.origin
				var bone_down_world = forearm_origin - upper_origin
				bone_down_world = bone_down_world.normalized()
				left_arm_bone_local_down = left_arm_base_global_upper.basis.inverse() * bone_down_world
				left_arm_bone_local_down = left_arm_bone_local_down.normalized()
				var upper_down = left_arm_base_global_upper.basis * left_arm_bone_local_down
				var forearm_down = left_arm_base_global_forearm.basis * left_arm_bone_local_down
				var bend_axis_world = upper_down.cross(forearm_down)
				if bend_axis_world.length() < 0.001:
					bend_axis_world = left_arm_base_global_upper.basis * Vector3(1, 0, 0)
				bend_axis_world = bend_axis_world.normalized()
				left_arm_bend_axis_local = left_arm_base_global_upper.basis.inverse() * bend_axis_world
				left_arm_bend_axis_local = left_arm_bend_axis_local.normalized()
			if left_forearm_bone_idx != -1 and left_hand_bone_idx != -1:
				var l_forearm_global = skeleton.get_bone_global_pose(left_forearm_bone_idx)
				var l_hand_global = skeleton.get_bone_global_pose(left_hand_bone_idx)
				var l_forearm_down_world = l_hand_global.origin - l_forearm_global.origin
				l_forearm_down_world = l_forearm_down_world.normalized()
				left_forearm_bone_local_down = l_forearm_global.basis.inverse() * l_forearm_down_world
				left_forearm_bone_local_down = left_forearm_bone_local_down.normalized()
			if right_upper_arm_bone_idx != -1:
				right_arm_base_upper = skeleton.get_bone_pose(right_upper_arm_bone_idx)
				right_arm_base_global_upper = skeleton.get_bone_global_pose(right_upper_arm_bone_idx)
			if right_forearm_bone_idx != -1:
				right_arm_base_forearm = skeleton.get_bone_pose(right_forearm_bone_idx)
				right_arm_base_global_forearm = skeleton.get_bone_global_pose(right_forearm_bone_idx)
			if right_upper_arm_bone_idx != -1 and right_forearm_bone_idx != -1:
				var r_upper_origin = right_arm_base_global_upper.origin
				var r_forearm_origin = right_arm_base_global_forearm.origin
				var r_bone_down_world = r_forearm_origin - r_upper_origin
				r_bone_down_world = r_bone_down_world.normalized()
				right_arm_bone_local_down = right_arm_base_global_upper.basis.inverse() * r_bone_down_world
				right_arm_bone_local_down = right_arm_bone_local_down.normalized()
				var r_upper_down = right_arm_base_global_upper.basis * right_arm_bone_local_down
				var r_forearm_down = right_arm_base_global_forearm.basis * right_arm_bone_local_down
				var r_bend_axis_world = r_upper_down.cross(r_forearm_down)
				if r_bend_axis_world.length() < 0.001:
					r_bend_axis_world = right_arm_base_global_upper.basis * Vector3(-1, 0, 0)
				r_bend_axis_world = r_bend_axis_world.normalized()
				right_arm_bend_axis_local = right_arm_base_global_upper.basis.inverse() * r_bend_axis_world
				right_arm_bend_axis_local = right_arm_bend_axis_local.normalized()
			if right_forearm_bone_idx != -1 and right_hand_bone_idx != -1:
				var r_forearm_global = skeleton.get_bone_global_pose(right_forearm_bone_idx)
				var r_hand_global = skeleton.get_bone_global_pose(right_hand_bone_idx)
				var r_forearm_down_world = r_hand_global.origin - r_forearm_global.origin
				r_forearm_down_world = r_forearm_down_world.normalized()
				right_forearm_bone_local_down = r_forearm_global.basis.inverse() * r_forearm_down_world
				right_forearm_bone_local_down = right_forearm_bone_local_down.normalized()
		elif skeleton != null:
			if left_upper_arm_bone_idx != -1:
				skeleton.set_bone_global_pose_override(left_upper_arm_bone_idx, Transform3D.IDENTITY, 0.0, false)
			if left_forearm_bone_idx != -1:
				skeleton.set_bone_global_pose_override(left_forearm_bone_idx, Transform3D.IDENTITY, 0.0, false)
			if right_upper_arm_bone_idx != -1:
				skeleton.set_bone_global_pose_override(right_upper_arm_bone_idx, Transform3D.IDENTITY, 0.0, false)
			if right_forearm_bone_idx != -1:
				skeleton.set_bone_global_pose_override(right_forearm_bone_idx, Transform3D.IDENTITY, 0.0, false)
		if control_hud != null:
			var label = control_hud.get_node_or_null("StatusLabel")
			if label != null:
				label.text = "切换到" + ("手臂" if control_mode == ControlMode.ARMS else "腿部") + "控制"
		return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		if event.pressed:
			if step_state == StepState.NONE:
				_cancel_active_mouse_control(true)
				is_mouse_controlling = true
				left_arm_returning = false
				mouse_start_pos = event.position
				mouse_current_pos = event.position
				current_gamma = left_leg_carry_gamma
				current_theta = left_leg_carry_theta
				target_gamma = left_leg_carry_gamma
				target_theta = left_leg_carry_theta
				if control_mode == ControlMode.ARMS and skeleton != null:
					if left_upper_arm_bone_idx != -1:
						left_arm_base_upper = skeleton.get_bone_pose(left_upper_arm_bone_idx)
					if left_forearm_bone_idx != -1:
						left_arm_base_forearm = skeleton.get_bone_pose(left_forearm_bone_idx)
		else:
			_release_mouse_control(false)
	if event is InputEventMouseMotion:
		if is_mouse_controlling:
			mouse_current_pos = event.position
			_update_mouse_control_targets()
		if is_right_mouse_controlling:
			right_mouse_current_pos = event.position
			_update_right_mouse_control_targets()
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_RIGHT:
		if event.pressed:
			if step_state == StepState.NONE:
				_cancel_active_mouse_control(false)
				is_right_mouse_controlling = true
				right_arm_returning = false
				right_mouse_start_pos = event.position
				right_mouse_current_pos = event.position
				right_current_gamma = right_leg_carry_gamma
				right_current_theta = right_leg_carry_theta
				right_target_gamma = right_leg_carry_gamma
				right_target_theta = right_leg_carry_theta
				if control_mode == ControlMode.ARMS and skeleton != null:
					if right_upper_arm_bone_idx != -1:
						right_arm_base_upper = skeleton.get_bone_pose(right_upper_arm_bone_idx)
					if right_forearm_bone_idx != -1:
						right_arm_base_forearm = skeleton.get_bone_pose(right_forearm_bone_idx)
		else:
			_release_mouse_control(true)

func _mouse_drag_distance(is_right: bool = false) -> float:
	var delta: Vector2
	if is_right:
		delta = right_mouse_current_pos - right_mouse_start_pos
	else:
		delta = mouse_current_pos - mouse_start_pos
	return delta.length()

func _has_mouse_drag(is_right: bool = false) -> bool:
	return _mouse_drag_distance(is_right) >= mouse_drag_threshold

# 角色面朝方向（basis.z）。
# 相机脚本会给角色 rotation.y 加 PI，使 -basis.z 指向相机；实际前进方向是 basis.z。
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

func _compute_step_direction(theta: float) -> Vector3:
	var forward = _get_char_forward()
	var right = _get_char_right()
	var dir = cos(theta) * forward - sin(theta) * right
	dir.y = 0.0
	if dir.length() > 0.001:
		return dir.normalized()
	return forward

func _update_mouse_control_targets():
	var delta: Vector2 = mouse_current_pos - mouse_start_pos
	var distance: float = delta.length()
	if distance < mouse_drag_threshold:
		target_gamma = 0.0
		target_theta = 0.0
		return
	target_gamma = clamp(distance / max_mouse_distance * max_raise_angle_deg, min_raise_angle_deg, max_raise_angle_deg)
	if distance > 0.1:
		target_theta = atan2(delta.x, -delta.y)

func _update_right_mouse_control_targets():
	var delta: Vector2 = right_mouse_current_pos - right_mouse_start_pos
	var distance: float = delta.length()
	if distance < mouse_drag_threshold:
		right_target_gamma = 0.0
		right_target_theta = 0.0
		return
	right_target_gamma = clamp(distance / max_mouse_distance * max_raise_angle_deg, min_raise_angle_deg, max_raise_angle_deg)
	if distance > 0.1:
		right_target_theta = atan2(delta.x, -delta.y)

func _process(delta: float):
	_sync_mouse_button_state()

	if _is_in_fall_pose_state():
		return

	if step_state != StepState.NONE:
		_update_step(delta)
	elif control_mode == ControlMode.ARMS:
		if is_mouse_controlling:
			if _has_mouse_drag():
				_update_left_mouse_controlled_arm(delta)
				if control_hud != null:
					var label = control_hud.get_node_or_null("StatusLabel")
					if label != null:
						label.text = "左手控制 | 抬起角度: " + str(int(current_gamma)) + "°"
			else:
				if left_upper_arm_bone_idx != -1:
					skeleton.set_bone_pose(left_upper_arm_bone_idx, left_arm_base_upper)
				if left_forearm_bone_idx != -1:
					skeleton.set_bone_pose(left_forearm_bone_idx, left_arm_base_forearm)
		elif is_right_mouse_controlling:
			if _has_mouse_drag(true):
				_update_right_mouse_controlled_arm(delta)
				if control_hud != null:
					var label = control_hud.get_node_or_null("StatusLabel")
					if label != null:
						label.text = "右手控制 | 抬起角度: " + str(int(right_current_gamma)) + "°"
			else:
				if right_upper_arm_bone_idx != -1:
					skeleton.set_bone_pose(right_upper_arm_bone_idx, right_arm_base_upper)
				if right_forearm_bone_idx != -1:
					skeleton.set_bone_pose(right_forearm_bone_idx, right_arm_base_forearm)
		else:
			if left_arm_returning:
				_update_left_arm_return(delta)
			elif right_arm_returning:
				_update_right_arm_return(delta)
			else:
				if left_upper_arm_bone_idx != -1:
					skeleton.set_bone_pose(left_upper_arm_bone_idx, left_arm_base_upper)
				if left_forearm_bone_idx != -1:
					skeleton.set_bone_pose(left_forearm_bone_idx, left_arm_base_forearm)
				if right_upper_arm_bone_idx != -1:
					skeleton.set_bone_global_pose_override(right_upper_arm_bone_idx, Transform3D.IDENTITY, 0.0, false)
					skeleton.set_bone_pose(right_upper_arm_bone_idx, right_arm_base_upper)
				if right_forearm_bone_idx != -1:
					skeleton.set_bone_global_pose_override(right_forearm_bone_idx, Transform3D.IDENTITY, 0.0, false)
					skeleton.set_bone_pose(right_forearm_bone_idx, right_arm_base_forearm)
	elif is_mouse_controlling:
		if _has_mouse_drag():
			_update_active_leg_control(false, delta)
			if control_hud != null:
				var label = control_hud.get_node_or_null("StatusLabel")
				if label != null:
					label.text = "左腿控制 | 抬起角度: " + str(int(_get_effective_leg_gamma(false))) + "°"
		_apply_carried_leg_poses(false, true)
	elif is_right_mouse_controlling:
		if _has_mouse_drag(true):
			_update_active_leg_control(true, delta)
			if control_hud != null:
				var label = control_hud.get_node_or_null("StatusLabel")
				if label != null:
					label.text = "右腿控制 | 抬起角度: " + str(int(_get_effective_leg_gamma(true))) + "°"
		_apply_carried_leg_poses(true, false)
	else:
		_update_leg_carry_decay(delta)
		_apply_carried_leg_poses(false, false)

func get_left_leg_carry_gamma() -> float:
	return _get_effective_leg_gamma(false)

func get_right_leg_carry_gamma() -> float:
	return _get_effective_leg_gamma(true)

func get_left_leg_carry_theta() -> float:
	return _get_effective_leg_theta(false)

func get_right_leg_carry_theta() -> float:
	return _get_effective_leg_theta(true)

func _get_effective_leg_gamma(is_right: bool) -> float:
	if is_right:
		if is_right_mouse_controlling and _has_mouse_drag(true):
			return right_current_gamma
		return right_leg_carry_gamma
	if is_mouse_controlling and _has_mouse_drag():
		return current_gamma
	return left_leg_carry_gamma

func _get_effective_leg_theta(is_right: bool) -> float:
	if is_right:
		if is_right_mouse_controlling and _has_mouse_drag(true):
			return right_current_theta
		return right_leg_carry_theta
	if is_mouse_controlling and _has_mouse_drag():
		return current_theta
	return left_leg_carry_theta

func _update_leg_carry_decay(delta: float):
	var decay: float = clamp(leg_carry_decay_speed * delta, 0.0, 1.0)
	if not is_mouse_controlling:
		left_leg_carry_gamma = lerpf(left_leg_carry_gamma, 0.0, decay)
		if left_leg_carry_gamma < 0.5:
			left_leg_carry_theta = lerpf(left_leg_carry_theta, 0.0, decay)
	if not is_right_mouse_controlling:
		right_leg_carry_gamma = lerpf(right_leg_carry_gamma, 0.0, decay)
		if right_leg_carry_gamma < 0.5:
			right_leg_carry_theta = lerpf(right_leg_carry_theta, 0.0, decay)

func _update_active_leg_control(is_right: bool, delta: float):
	if is_right:
		right_current_gamma = lerp(right_current_gamma, right_target_gamma, clamp(mouse_control_smooth * delta, 0.0, 1.0))
		right_current_theta = lerp_angle(right_current_theta, right_target_theta, clamp(mouse_control_smooth * delta, 0.0, 1.0))
		right_leg_carry_gamma = right_current_gamma
		right_leg_carry_theta = right_current_theta
	else:
		current_gamma = lerp(current_gamma, target_gamma, clamp(mouse_control_smooth * delta, 0.0, 1.0))
		current_theta = lerp_angle(current_theta, target_theta, clamp(mouse_control_smooth * delta, 0.0, 1.0))
		left_leg_carry_gamma = current_gamma
		left_leg_carry_theta = current_theta

func _apply_carried_leg_poses(skip_left: bool, skip_right: bool):
	if not skip_left:
		_apply_leg_pose_from_gamma_theta(false, _get_effective_leg_gamma(false), _get_effective_leg_theta(false))
	if not skip_right:
		_apply_leg_pose_from_gamma_theta(true, _get_effective_leg_gamma(true), _get_effective_leg_theta(true))

func _apply_leg_pose_from_gamma_theta(is_right: bool, gamma_deg: float, theta: float):
	if skeleton == null:
		return
	var thigh_idx: int = right_thigh_bone_idx if is_right else left_thigh_bone_idx
	var calf_idx: int = right_calf_bone_idx if is_right else left_calf_bone_idx
	var thigh_rest: Transform3D = right_thigh_rest_pose if is_right else left_thigh_rest_pose
	var calf_rest: Transform3D = right_calf_rest_pose if is_right else left_calf_rest_pose
	if thigh_idx == -1 or calf_idx == -1:
		return
	if gamma_deg < 0.5:
		skeleton.set_bone_pose(thigh_idx, thigh_rest)
		skeleton.set_bone_pose(calf_idx, calf_rest)
		return

	var gamma_rad: float = deg_to_rad(gamma_deg)
	var alpha_rad: float
	var beta_rad: float
	var horizontal_rad: float = deg_to_rad(leg_horizontal_angle_deg)
	if gamma_deg <= leg_horizontal_angle_deg:
		alpha_rad = horizontal_rad
		beta_rad = horizontal_rad - gamma_rad
	else:
		alpha_rad = 2.0 * horizontal_rad - gamma_rad
		beta_rad = 0.0

	var thigh_rot: Quaternion
	var calf_axis: Vector3
	if is_right:
		thigh_rot = _calc_right_thigh_rotation(theta, alpha_rad)
		calf_axis = _calc_right_calf_bend_axis(theta, thigh_rot)
	else:
		thigh_rot = _calc_thigh_rotation(theta, alpha_rad)
		calf_axis = _calc_calf_bend_axis(theta, thigh_rot)

	var thigh_pose: Transform3D = thigh_rest
	thigh_pose.basis = Basis(thigh_rot) * thigh_pose.basis
	skeleton.set_bone_pose(thigh_idx, thigh_pose)

	var calf_rot: Quaternion = Quaternion(calf_axis, beta_rad)
	var calf_pose: Transform3D = calf_rest
	calf_pose.basis = Basis(calf_rot) * calf_pose.basis
	skeleton.set_bone_pose(calf_idx, calf_pose)

func _limb_horizontal_forward(theta: float) -> Vector3:
	# 水平摆动方向（与迈步用的世界坐标公式分离，修正左右镜像）
	return Vector3(cos(theta), 0.0, sin(theta))

func _calc_thigh_rotation(theta: float, alpha: float) -> Quaternion:
	var forward = _limb_horizontal_forward(theta)
	var down = Vector3(0, -1, 0)
	var target = -cos(alpha) * down + sin(alpha) * forward
	return Quaternion(down, target)

func _calc_calf_bend_axis(theta: float, thigh_rot: Quaternion) -> Vector3:
	var forward = _limb_horizontal_forward(theta)
	var down = Vector3(0, -1, 0)
	var world_bend_axis = forward.cross(down)
	var local_axis = thigh_rot.inverse() * world_bend_axis
	return local_axis.normalized()

func _calc_right_thigh_rotation(theta: float, alpha: float) -> Quaternion:
	var forward = _limb_horizontal_forward(theta)
	var down = Vector3(0, -1, 0)
	var target = -cos(alpha) * down + sin(alpha) * forward
	return Quaternion(down, target)

func _calc_right_calf_bend_axis(theta: float, thigh_rot: Quaternion) -> Vector3:
	var forward = _limb_horizontal_forward(theta)
	var down = Vector3(0, -1, 0)
	var world_bend_axis = forward.cross(down)
	var local_axis = thigh_rot.inverse() * world_bend_axis
	return local_axis.normalized()

func _apply_limb_pose(upper_idx: int, lower_idx: int, upper_rest: Transform3D, lower_rest: Transform3D, theta: float, alpha_rad: float, beta_rad: float, is_right: bool):
	var thigh_rot = _calc_thigh_rotation(theta, alpha_rad) if not is_right else _calc_right_thigh_rotation(theta, alpha_rad)
	var upper_pose = upper_rest
	upper_pose.basis = Basis(thigh_rot) * upper_pose.basis
	skeleton.set_bone_pose(upper_idx, upper_pose)
	var calf_axis = _calc_calf_bend_axis(theta, thigh_rot) if not is_right else _calc_right_calf_bend_axis(theta, thigh_rot)
	var lower_rot = Quaternion(calf_axis, beta_rad)
	var lower_pose = lower_rest
	lower_pose.basis = Basis(lower_rot) * lower_pose.basis
	skeleton.set_bone_pose(lower_idx, lower_pose)

func _apply_arm_pose(upper_idx: int, lower_idx: int, base_upper: Transform3D, base_forearm: Transform3D, theta: float, gamma_deg: float, is_right: bool):
	var gamma_rad: float = deg_to_rad(gamma_deg)
	var alpha_rad: float
	var beta_rad: float
	var horizontal_rad: float = deg_to_rad(leg_horizontal_angle_deg)
	if gamma_deg <= leg_horizontal_angle_deg:
		alpha_rad = horizontal_rad
		beta_rad = horizontal_rad - gamma_rad
	else:
		alpha_rad = 2.0 * horizontal_rad - gamma_rad
		beta_rad = 0.0

	var bone_local_down = left_arm_bone_local_down if not is_right else right_arm_bone_local_down
	var bend_axis_local = left_arm_bend_axis_local if not is_right else right_arm_bend_axis_local

	var twist_rot = Quaternion(bone_local_down, theta)
	var rotated_bend_axis = twist_rot * bend_axis_local
	var swing_rot = Quaternion(rotated_bend_axis, alpha_rad)
	var upper_rot = swing_rot * twist_rot

	var upper_pose = base_upper
	upper_pose.basis = Basis(upper_rot) * upper_pose.basis
	skeleton.set_bone_pose(upper_idx, upper_pose)

	var lower_rot = Quaternion(rotated_bend_axis, beta_rad)
	var lower_pose = base_forearm
	lower_pose.basis = Basis(lower_rot) * lower_pose.basis
	skeleton.set_bone_pose(lower_idx, lower_pose)

# 左手臂使用与左大腿/左小腿完全一致的运动逻辑
# 通过读取当前父骨骼全局姿态，计算手臂局部姿态使手臂世界朝向与腿部目标世界朝向完全一致
func _apply_left_arm_pose_like_leg(upper_idx: int, lower_idx: int, base_upper: Transform3D, base_forearm: Transform3D, theta: float, gamma_deg: float):
	if skeleton == null or left_thigh_bone_idx == -1 or left_calf_bone_idx == -1:
		return

	var gamma_rad: float = deg_to_rad(gamma_deg)
	var alpha_rad: float
	var beta_rad: float
	var horizontal_rad: float = deg_to_rad(leg_horizontal_angle_deg)
	if gamma_deg <= leg_horizontal_angle_deg:
		alpha_rad = horizontal_rad
		beta_rad = horizontal_rad - gamma_rad
	else:
		alpha_rad = 2.0 * horizontal_rad - gamma_rad
		beta_rad = 0.0

	var thigh_rot = _calc_thigh_rotation(theta, alpha_rad)

	var arm_parent_idx = skeleton.get_bone_parent(upper_idx)
	var arm_parent_global_basis = Basis.IDENTITY
	if arm_parent_idx >= 0:
		arm_parent_global_basis = skeleton.get_bone_global_pose(arm_parent_idx).basis

	var leg_parent_idx = skeleton.get_bone_parent(left_thigh_bone_idx)
	var leg_parent_global_basis = Basis.IDENTITY
	if leg_parent_idx >= 0:
		leg_parent_global_basis = skeleton.get_bone_global_pose(leg_parent_idx).basis

	var thigh_target_world_basis = leg_parent_global_basis * Basis(thigh_rot) * left_thigh_rest_pose.basis
	var upper_local_basis = arm_parent_global_basis.inverse() * thigh_target_world_basis

	var upper_pose = base_upper
	upper_pose.basis = upper_local_basis
	skeleton.set_bone_pose(upper_idx, upper_pose)

	# 前臂：使用世界空间水平弯曲轴，确保始终在竖直平面内向下弯
	var upper_world_basis = arm_parent_global_basis * upper_local_basis
	var upper_bone_dir_world = upper_world_basis * left_arm_bone_local_down
	upper_bone_dir_world = upper_bone_dir_world.normalized()

	var forward_h = upper_bone_dir_world
	forward_h.y = 0.0
	if forward_h.length() < 0.001:
		forward_h = -global_transform.basis.z
		forward_h.y = 0.0
	forward_h = forward_h.normalized()

	var world_bend_axis = forward_h.cross(Vector3.DOWN)
	world_bend_axis = world_bend_axis.normalized()

	var forearm_target_dir = Quaternion(world_bend_axis, beta_rad) * upper_bone_dir_world
	forearm_target_dir = forearm_target_dir.normalized()

	var forearm_base_world_basis = upper_world_basis * base_forearm.basis
	var forearm_base_dir_world = forearm_base_world_basis * left_forearm_bone_local_down
	forearm_base_dir_world = forearm_base_dir_world.normalized()

	var align_quat = Quaternion(forearm_base_dir_world, forearm_target_dir)
	var forearm_target_world_basis = Basis(align_quat) * forearm_base_world_basis
	var forearm_local_basis = upper_world_basis.inverse() * forearm_target_world_basis

	var lower_pose = base_forearm
	lower_pose.basis = forearm_local_basis
	skeleton.set_bone_pose(lower_idx, lower_pose)

func _update_left_mouse_controlled_arm(delta: float):
	if skeleton == null or left_upper_arm_bone_idx == -1 or left_forearm_bone_idx == -1:
		return
	current_gamma = lerp(current_gamma, target_gamma, clamp(mouse_control_smooth * delta, 0.0, 1.0))
	current_theta = lerp_angle(current_theta, target_theta, clamp(mouse_control_smooth * delta, 0.0, 1.0))
	# 始终应用与左腿相同的旋转逻辑（左腿在gamma=0时也应用alpha=90°、beta=90°的抬起姿态）
	_apply_left_arm_pose_like_leg(left_upper_arm_bone_idx, left_forearm_bone_idx, left_arm_base_upper, left_arm_base_forearm, current_theta, current_gamma)

func _apply_right_arm_pose_like_leg(upper_idx: int, lower_idx: int, base_upper: Transform3D, base_forearm: Transform3D, theta: float, gamma_deg: float):
	if skeleton == null or right_thigh_bone_idx == -1 or right_calf_bone_idx == -1:
		return

	var gamma_rad: float = deg_to_rad(gamma_deg)
	var alpha_rad: float
	var beta_rad: float
	var horizontal_rad: float = deg_to_rad(leg_horizontal_angle_deg)
	if gamma_deg <= leg_horizontal_angle_deg:
		alpha_rad = horizontal_rad
		beta_rad = horizontal_rad - gamma_rad
	else:
		alpha_rad = 2.0 * horizontal_rad - gamma_rad
		beta_rad = 0.0

	var thigh_rot = _calc_right_thigh_rotation(theta, alpha_rad)

	var leg_parent_idx = skeleton.get_bone_parent(right_thigh_bone_idx)
	var leg_parent_global_basis = Basis.IDENTITY
	if leg_parent_idx >= 0:
		leg_parent_global_basis = skeleton.get_bone_global_pose(leg_parent_idx).basis

	var thigh_target_world_basis = leg_parent_global_basis * Basis(thigh_rot) * right_thigh_rest_pose.basis

	var arm_parent_idx = skeleton.get_bone_parent(upper_idx)
	var arm_parent_global_basis = Basis.IDENTITY
	if arm_parent_idx >= 0:
		arm_parent_global_basis = skeleton.get_bone_global_pose(arm_parent_idx).basis

	var arm_base_world_basis = arm_parent_global_basis * base_upper.basis

	var thigh_local_down = right_calf_rest_pose.origin.normalized()
	var thigh_world_down = (thigh_target_world_basis * thigh_local_down).normalized()
	var arm_world_down = (arm_base_world_basis * right_arm_bone_local_down).normalized()

	var align_quat = Quaternion(arm_world_down, thigh_world_down)
	var upper_target_world_basis = Basis(align_quat) * arm_base_world_basis
	var upper_local_basis = arm_parent_global_basis.inverse() * upper_target_world_basis

	skeleton.set_bone_global_pose_override(upper_idx, Transform3D.IDENTITY, 0.0, false)
	var upper_pose = base_upper
	upper_pose.basis = upper_local_basis
	skeleton.set_bone_pose(upper_idx, upper_pose)

	# 前臂：使用世界空间水平弯曲轴，确保始终在竖直平面内向下弯
	var upper_world_basis = upper_target_world_basis
	var upper_bone_dir_world = upper_world_basis * right_arm_bone_local_down
	upper_bone_dir_world = upper_bone_dir_world.normalized()

	var forward_h = upper_bone_dir_world
	forward_h.y = 0.0
	if forward_h.length() < 0.001:
		forward_h = -global_transform.basis.z
		forward_h.y = 0.0
	forward_h = forward_h.normalized()

	var world_bend_axis = forward_h.cross(Vector3.DOWN)
	world_bend_axis = world_bend_axis.normalized()

	var forearm_target_dir = Quaternion(world_bend_axis, beta_rad) * upper_bone_dir_world
	forearm_target_dir = forearm_target_dir.normalized()

	var forearm_base_world_basis = upper_world_basis * base_forearm.basis
	var forearm_base_dir_world = forearm_base_world_basis * right_forearm_bone_local_down
	forearm_base_dir_world = forearm_base_dir_world.normalized()

	var forearm_align_quat = Quaternion(forearm_base_dir_world, forearm_target_dir)
	var forearm_target_world_basis = Basis(forearm_align_quat) * forearm_base_world_basis
	var forearm_local_basis = upper_world_basis.inverse() * forearm_target_world_basis

	skeleton.set_bone_global_pose_override(lower_idx, Transform3D.IDENTITY, 0.0, false)
	var lower_pose = base_forearm
	lower_pose.basis = forearm_local_basis
	skeleton.set_bone_pose(lower_idx, lower_pose)

func _update_right_mouse_controlled_arm(delta: float):
	if skeleton == null or right_upper_arm_bone_idx == -1 or right_forearm_bone_idx == -1:
		return
	right_current_gamma = lerp(right_current_gamma, right_target_gamma, clamp(mouse_control_smooth * delta, 0.0, 1.0))
	right_current_theta = lerp_angle(right_current_theta, right_target_theta, clamp(mouse_control_smooth * delta, 0.0, 1.0))
	_apply_right_arm_pose_like_leg(right_upper_arm_bone_idx, right_forearm_bone_idx, right_arm_base_upper, right_arm_base_forearm, right_current_theta, right_current_gamma)

func _update_left_arm_return(delta: float):
	if skeleton == null or left_upper_arm_bone_idx == -1 or left_forearm_bone_idx == -1:
		left_arm_returning = false
		return
	current_gamma = lerp(current_gamma, 0.0, clamp(arm_return_speed * delta, 0.0, 1.0))
	if current_gamma < 0.5:
		left_arm_returning = false
		current_gamma = 0.0
		current_theta = 0.0
		skeleton.set_bone_pose(left_upper_arm_bone_idx, left_arm_base_upper)
		skeleton.set_bone_pose(left_forearm_bone_idx, left_arm_base_forearm)
	else:
		_apply_left_arm_pose_like_leg(left_upper_arm_bone_idx, left_forearm_bone_idx, left_arm_base_upper, left_arm_base_forearm, current_theta, current_gamma)

func _update_right_arm_return(delta: float):
	if skeleton == null or right_upper_arm_bone_idx == -1 or right_forearm_bone_idx == -1:
		right_arm_returning = false
		return
	right_current_gamma = lerp(right_current_gamma, 0.0, clamp(arm_return_speed * delta, 0.0, 1.0))
	if right_current_gamma < 0.5:
		right_arm_returning = false
		right_current_gamma = 0.0
		right_current_theta = 0.0
		skeleton.set_bone_global_pose_override(right_upper_arm_bone_idx, Transform3D.IDENTITY, 0.0, false)
		skeleton.set_bone_global_pose_override(right_forearm_bone_idx, Transform3D.IDENTITY, 0.0, false)
		skeleton.set_bone_pose(right_upper_arm_bone_idx, right_arm_base_upper)
		skeleton.set_bone_pose(right_forearm_bone_idx, right_arm_base_forearm)
	else:
		_apply_right_arm_pose_like_leg(right_upper_arm_bone_idx, right_forearm_bone_idx, right_arm_base_upper, right_arm_base_forearm, right_current_theta, right_current_gamma)

func _start_step():
	step_state = StepState.PHASE_A
	step_time = 0.0
	step_start_left_leg_weight = left_leg_raise_weight
	step_start_pos = global_position
	step_forward_dir = _get_char_forward()
	step_end_pos = step_start_pos + step_forward_dir * step_length
	step_start_gamma = -1.0

func _start_step_from_mouse():
	step_state = StepState.PHASE_A
	step_time = 0.0
	step_start_pos = global_position
	step_start_gamma = current_gamma
	step_start_theta = current_theta
	step_is_right_leg = false
	step_is_arm = false
	step_forward_dir = _compute_step_direction(step_start_theta)
	step_end_pos = step_start_pos + step_forward_dir * step_length

func _start_right_step_from_mouse():
	step_state = StepState.PHASE_A
	step_time = 0.0
	step_start_pos = global_position
	step_start_gamma = right_current_gamma
	step_start_theta = right_current_theta
	step_is_right_leg = true
	step_is_arm = false
	step_forward_dir = _compute_step_direction(step_start_theta)
	step_end_pos = step_start_pos + step_forward_dir * step_length

func _start_left_arm_step_from_mouse():
	step_state = StepState.PHASE_A
	step_time = 0.0
	step_start_pos = global_position
	step_start_gamma = current_gamma
	step_start_theta = current_theta
	step_is_right_leg = false
	step_is_arm = true
	step_forward_dir = _compute_step_direction(step_start_theta)
	step_end_pos = step_start_pos + step_forward_dir * step_length

func _start_right_arm_step_from_mouse():
	step_state = StepState.PHASE_A
	step_time = 0.0
	step_start_pos = global_position
	step_start_gamma = right_current_gamma
	step_start_theta = right_current_theta
	step_is_right_leg = true
	step_is_arm = true
	step_forward_dir = _compute_step_direction(step_start_theta)
	step_end_pos = step_start_pos + step_forward_dir * step_length

func _update_step(delta: float):
	step_time += delta

	if skeleton != null:
		if step_is_arm:
			if not step_is_right_leg and right_upper_arm_bone_idx != -1:
				skeleton.set_bone_pose(right_upper_arm_bone_idx, right_arm_base_upper)
			if not step_is_right_leg and right_forearm_bone_idx != -1:
				skeleton.set_bone_pose(right_forearm_bone_idx, right_arm_base_forearm)
			if step_is_right_leg and left_upper_arm_bone_idx != -1:
				skeleton.set_bone_pose(left_upper_arm_bone_idx, left_arm_base_upper)
			if step_is_right_leg and left_forearm_bone_idx != -1:
				skeleton.set_bone_pose(left_forearm_bone_idx, left_arm_base_forearm)
		else:
			if not step_is_right_leg:
				_apply_leg_pose_from_gamma_theta(true, _get_effective_leg_gamma(true), _get_effective_leg_theta(true))
			else:
				_apply_leg_pose_from_gamma_theta(false, _get_effective_leg_gamma(false), _get_effective_leg_theta(false))

	if step_state == StepState.PHASE_A:
		var t: float = clamp(step_time / step_phase_a_duration, 0.0, 1.0)
		var eased: float = _ease_in_out_quad(t)

		var gamma: float = lerp(step_start_gamma, 0.0, eased)
		var gamma_rad: float = deg_to_rad(gamma)
		var alpha_rad: float
		var beta_rad: float
		var horizontal_rad: float = deg_to_rad(leg_horizontal_angle_deg)
		if gamma <= leg_horizontal_angle_deg:
			alpha_rad = horizontal_rad
			beta_rad = horizontal_rad - gamma_rad
		else:
			alpha_rad = 2.0 * horizontal_rad - gamma_rad
			beta_rad = 0.0

		if step_is_arm:
			if step_is_right_leg:
				_apply_right_arm_pose_like_leg(right_upper_arm_bone_idx, right_forearm_bone_idx, right_arm_base_upper, right_arm_base_forearm, step_start_theta, gamma)
			else:
				_apply_left_arm_pose_like_leg(left_upper_arm_bone_idx, left_forearm_bone_idx, left_arm_base_upper, left_arm_base_forearm, step_start_theta, gamma)
		else:
			if step_is_right_leg:
				_apply_limb_pose(right_thigh_bone_idx, right_calf_bone_idx, right_thigh_rest_pose, right_calf_rest_pose, step_start_theta, alpha_rad, beta_rad, true)
			else:
				_apply_limb_pose(left_thigh_bone_idx, left_calf_bone_idx, left_thigh_rest_pose, left_calf_rest_pose, step_start_theta, alpha_rad, beta_rad, false)

		global_position = step_start_pos.lerp(step_end_pos, eased)

		if t >= 1.0:
			step_state = StepState.NONE
			if step_is_right_leg:
				right_leg_raise_weight = 0.0
				right_leg_carry_gamma = 0.0
				right_leg_carry_theta = 0.0
				right_current_gamma = 0.0
				right_current_theta = 0.0
			else:
				left_leg_raise_weight = 0.0
				left_leg_carry_gamma = 0.0
				left_leg_carry_theta = 0.0
				current_gamma = 0.0
				current_theta = 0.0
			if skeleton != null:
				if step_is_arm:
					if step_is_right_leg:
						skeleton.set_bone_global_pose_override(right_upper_arm_bone_idx, Transform3D.IDENTITY, 0.0, false)
						skeleton.set_bone_global_pose_override(right_forearm_bone_idx, Transform3D.IDENTITY, 0.0, false)
						skeleton.set_bone_pose(right_upper_arm_bone_idx, right_arm_base_upper)
						skeleton.set_bone_pose(right_forearm_bone_idx, right_arm_base_forearm)
					else:
						skeleton.set_bone_pose(left_upper_arm_bone_idx, left_arm_base_upper)
						skeleton.set_bone_pose(left_forearm_bone_idx, left_arm_base_forearm)
				_apply_carried_leg_poses(false, false)

func _ease_in_out_quad(t: float) -> float:
	if t < 0.5:
		return 2.0 * t * t
	else:
		return 1.0 - pow(-2.0 * t + 2.0, 2.0) / 2.0

func _create_control_hud():
	control_hud = CanvasLayer.new()
	control_hud.name = "LegControlHUD"
	control_hud.layer = 10
	get_tree().root.add_child.call_deferred(control_hud)

	var label = Label.new()
	label.name = "StatusLabel"
	label.position = Vector2(20, 20)
	label.add_theme_color_override("font_color", Color(0.9, 0.9, 0.9))
	label.add_theme_font_size_override("font_size", 16)
	control_hud.add_child.call_deferred(label)

	var draw_script = load("res://scripts/leg_control_draw.gd")
	var draw_control = draw_script.new()
	draw_control.name = "DrawControl"
	control_hud.add_child.call_deferred(draw_control)

func _update_left_leg(delta: float):
	if skeleton == null or left_thigh_bone_idx == -1 or left_calf_bone_idx == -1:
		return
	
	var target_weight: float = 1.0 if is_left_leg_raised else 0.0
	left_leg_raise_weight = lerp(left_leg_raise_weight, target_weight, clamp(left_leg_raise_speed * delta, 0.0, 1.0))
	
	if left_leg_raise_weight < 0.001 and not is_left_leg_raised:
		skeleton.set_bone_pose(left_thigh_bone_idx, left_thigh_rest_pose)
		skeleton.set_bone_pose(left_calf_bone_idx, left_calf_rest_pose)
		return
	
	var thigh_rotate_axis = Vector3.FORWARD
	var thigh_rotate_angle = -deg_to_rad(left_thigh_raise_angle_deg) * left_leg_raise_weight
	var thigh_rot = Quaternion(thigh_rotate_axis, thigh_rotate_angle)
	var thigh_pose = left_thigh_rest_pose
	thigh_pose.basis = Basis(thigh_rot) * thigh_pose.basis
	skeleton.set_bone_pose(left_thigh_bone_idx, thigh_pose)
	
	var calf_rotate_axis = Vector3.FORWARD
	var calf_rotate_angle = deg_to_rad(left_calf_bend_angle_deg) * left_leg_raise_weight
	var calf_rot = Quaternion(calf_rotate_axis, calf_rotate_angle)
	var calf_pose = left_calf_rest_pose
	calf_pose.basis = Basis(calf_rot) * calf_pose.basis
	skeleton.set_bone_pose(left_calf_bone_idx, calf_pose)

func _update_right_leg(delta: float):
	if skeleton == null or right_thigh_bone_idx == -1 or right_calf_bone_idx == -1:
		return
	
	var target_weight: float = 1.0 if is_right_leg_raised else 0.0
	right_leg_raise_weight = lerp(right_leg_raise_weight, target_weight, clamp(left_leg_raise_speed * delta, 0.0, 1.0))
	
	if right_leg_raise_weight < 0.001 and not is_right_leg_raised:
		skeleton.set_bone_pose(right_thigh_bone_idx, right_thigh_rest_pose)
		skeleton.set_bone_pose(right_calf_bone_idx, right_calf_rest_pose)
		return
	
	var thigh_rotate_axis = Vector3.FORWARD
	var thigh_rotate_angle = -deg_to_rad(left_thigh_raise_angle_deg) * right_leg_raise_weight
	var thigh_rot = Quaternion(thigh_rotate_axis, thigh_rotate_angle)
	var thigh_pose = right_thigh_rest_pose
	thigh_pose.basis = Basis(thigh_rot) * thigh_pose.basis
	skeleton.set_bone_pose(right_thigh_bone_idx, thigh_pose)
	
	var calf_rotate_axis = Vector3.FORWARD
	var calf_rotate_angle = deg_to_rad(left_calf_bend_angle_deg) * right_leg_raise_weight
	var calf_rot = Quaternion(calf_rotate_axis, calf_rotate_angle)
	var calf_pose = right_calf_rest_pose
	calf_pose.basis = Basis(calf_rot) * calf_pose.basis
	skeleton.set_bone_pose(right_calf_bone_idx, calf_pose)

func _init_weight_transfer():
	var weight_transfer_node = get_node_or_null("WeightTransfer")
	if weight_transfer_node != null:
		weight_transfer_node.initialize(self, skeleton)
