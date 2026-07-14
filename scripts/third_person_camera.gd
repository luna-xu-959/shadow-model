extends Node3D

@export var target: Node3D = null
@export var look_at_height: float = 0.8
@export var rotation_speed: float = 0.01
@export var smooth_speed: float = 10.0
@export var character_facing_offset: float = PI

var follow_distance: float = 0.0
var follow_height: float = 0.0
var yaw_offset: float = 0.0
var initial_yaw: float = 0.0
var is_rotating: bool = false
var current_yaw: float = 0.0

var ragdoll_mode: bool = false
var skeleton: Skeleton3D = null
var hips_bone_idx: int = -1

func _ready():
	if target == null:
		target = get_node_or_null("../Character")
	if target == null:
		target = get_parent().get_node_or_null("Character")
	
	if target == null:
		return
	
	var relative_pos := global_position - target.global_position
	follow_distance = Vector2(relative_pos.x, relative_pos.z).length()
	follow_height = relative_pos.y
	
	initial_yaw = atan2(relative_pos.x, relative_pos.z)
	current_yaw = initial_yaw

	skeleton = target.find_child("Skeleton3D", true, false) as Skeleton3D
	if skeleton != null:
		hips_bone_idx = skeleton.find_bone("Hips")
		if hips_bone_idx == -1:
			hips_bone_idx = skeleton.find_bone("mixamorig:Hips")

func set_ragdoll_mode(enabled: bool):
	ragdoll_mode = enabled

func _input(event: InputEvent):
	if target == null:
		return
	
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_MIDDLE:
		is_rotating = event.pressed
		if event.pressed:
			Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)
		else:
			Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	elif event is InputEventMouseMotion and is_rotating:
		yaw_offset -= event.relative.x * rotation_speed

func _physics_process(delta: float):
	if target == null:
		return
	
	var target_yaw := initial_yaw + yaw_offset
	current_yaw = lerp_angle(current_yaw, target_yaw, clamp(smooth_speed * delta, 0.0, 1.0))
	
	var follow_pos: Vector3 = target.global_position
	if ragdoll_mode and skeleton != null and hips_bone_idx != -1:
		var hips_global = skeleton.get_bone_global_pose(hips_bone_idx)
		follow_pos = skeleton.to_global(hips_global.origin)
	
	var back_dir := Vector3(sin(current_yaw), 0, cos(current_yaw))
	var desired_position := follow_pos + Vector3.UP * follow_height + back_dir * follow_distance
	global_position = lerp(global_position, desired_position, clamp(smooth_speed * delta, 0.0, 1.0))
	
	if not ragdoll_mode:
		target.rotation.y = lerp_angle(target.rotation.y, current_yaw + character_facing_offset, clamp(smooth_speed * delta, 0.0, 1.0))
	
	look_at(follow_pos + Vector3.UP * look_at_height, Vector3.UP)
