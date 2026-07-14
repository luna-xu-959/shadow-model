extends Node
class_name WeightTransfer

## 重量转移系统
## 根据抬腿角度（含松手后的 carry 姿态）平滑转移左右负重

signal weight_changed(left_weight: float, right_weight: float)

@export var show_debug_hud: bool = false
@export var transfer_speed: float = 8.0
@export var min_weight: float = 0.05
@export var max_raise_angle_for_full_transfer: float = 90.0

var character_pose_node: Node3D = null
var skeleton: Skeleton3D = null

var current_left_weight: float = 0.5
var current_right_weight: float = 0.5
var target_left_weight: float = 0.5
var target_right_weight: float = 0.5

var left_raise_angle: float = 0.0
var right_raise_angle: float = 0.0

var debug_hud: CanvasLayer = null

func _ready():
	process_priority = 40

func _process(delta: float):
	_update_leg_state()
	_calculate_target_weight()
	_apply_weight_transfer(delta)
	_emit_weight_signal()
	_update_debug_hud()

func initialize(pose_node: Node3D, skel: Skeleton3D):
	character_pose_node = pose_node
	skeleton = skel
	_create_debug_hud()

func _read_leg_raise_angle(is_right: bool) -> float:
	if character_pose_node == null:
		return 0.0

	if character_pose_node.step_state != character_pose_node.StepState.NONE and not character_pose_node.step_is_arm:
		if is_right == character_pose_node.step_is_right_leg:
			return max(character_pose_node.step_start_gamma, 0.0)

	if is_right:
		if character_pose_node.has_method("get_right_leg_carry_gamma"):
			return character_pose_node.get_right_leg_carry_gamma()
		return character_pose_node.right_current_gamma

	if character_pose_node.has_method("get_left_leg_carry_gamma"):
		return character_pose_node.get_left_leg_carry_gamma()
	return character_pose_node.current_gamma

func _update_leg_state():
	left_raise_angle = _read_leg_raise_angle(false)
	right_raise_angle = _read_leg_raise_angle(true)

func _calculate_target_weight():
	var left_factor: float = clamp(left_raise_angle / max_raise_angle_for_full_transfer, 0.0, 1.0)
	var right_factor: float = clamp(right_raise_angle / max_raise_angle_for_full_transfer, 0.0, 1.0)

	if left_factor < 0.01 and right_factor < 0.01:
		target_left_weight = 0.5
		target_right_weight = 0.5
		return

	var left_support: float = 1.0 - left_factor
	var right_support: float = 1.0 - right_factor
	var support_sum: float = left_support + right_support

	if support_sum < 0.01:
		target_left_weight = 0.5
		target_right_weight = 0.5
		return

	target_left_weight = left_support / support_sum
	target_right_weight = right_support / support_sum
	target_left_weight = clamp(target_left_weight, min_weight, 1.0 - min_weight)
	target_right_weight = 1.0 - target_left_weight

func _apply_weight_transfer(delta: float):
	current_left_weight = lerp(current_left_weight, target_left_weight, clamp(transfer_speed * delta, 0.0, 1.0))
	current_right_weight = lerp(current_right_weight, target_right_weight, clamp(transfer_speed * delta, 0.0, 1.0))

func _emit_weight_signal():
	emit_signal("weight_changed", current_left_weight, current_right_weight)

func get_left_weight() -> float:
	return current_left_weight

func get_right_weight() -> float:
	return current_right_weight

func _create_debug_hud():
	if not show_debug_hud:
		return
	debug_hud = CanvasLayer.new()
	debug_hud.name = "WeightDebugHUD"
	debug_hud.layer = 15
	get_tree().root.add_child.call_deferred(debug_hud)

	var panel = Panel.new()
	panel.name = "WeightPanel"
	panel.position = Vector2(20, 60)
	panel.size = Vector2(200, 120)
	panel.modulate = Color(1, 1, 1, 0.8)
	debug_hud.add_child.call_deferred(panel)

	var title = Label.new()
	title.name = "TitleLabel"
	title.position = Vector2(10, 5)
	title.text = "重量分布"
	title.add_theme_color_override("font_color", Color(0.2, 0.2, 0.2))
	title.add_theme_font_size_override("font_size", 14)
	panel.add_child.call_deferred(title)

	var left_label = Label.new()
	left_label.name = "LeftWeightLabel"
	left_label.position = Vector2(10, 25)
	left_label.text = "左腿: 50%"
	left_label.add_theme_color_override("font_color", Color(0.8, 0.6, 0.2))
	left_label.add_theme_font_size_override("font_size", 12)
	panel.add_child.call_deferred(left_label)

	var right_label = Label.new()
	right_label.name = "RightWeightLabel"
	right_label.position = Vector2(10, 45)
	right_label.text = "右腿: 50%"
	right_label.add_theme_color_override("font_color", Color(0.2, 0.8, 0.4))
	right_label.add_theme_font_size_override("font_size", 12)
	panel.add_child.call_deferred(right_label)

	var state_label = Label.new()
	state_label.name = "TransferStateLabel"
	state_label.position = Vector2(10, 70)
	state_label.text = "状态: 平衡"
	state_label.add_theme_color_override("font_color", Color(0.3, 0.3, 0.8))
	state_label.add_theme_font_size_override("font_size", 12)
	panel.add_child.call_deferred(state_label)

	var angle_label = Label.new()
	angle_label.name = "AngleLabel"
	angle_label.position = Vector2(10, 95)
	angle_label.text = "角度: 左0° 右0°"
	angle_label.add_theme_color_override("font_color", Color(0.5, 0.5, 0.5))
	angle_label.add_theme_font_size_override("font_size", 11)
	panel.add_child.call_deferred(angle_label)

func _update_debug_hud():
	if not show_debug_hud or debug_hud == null:
		return

	var panel = debug_hud.get_node_or_null("WeightPanel")
	if panel == null:
		return

	var left_label = panel.get_node_or_null("LeftWeightLabel")
	if left_label != null:
		left_label.text = "左腿: " + str(int(current_left_weight * 100)) + "%"

	var right_label = panel.get_node_or_null("RightWeightLabel")
	if right_label != null:
		right_label.text = "右腿: " + str(int(current_right_weight * 100)) + "%"

	var state_label = panel.get_node_or_null("TransferStateLabel")
	if state_label != null:
		if current_left_weight > 0.6:
			state_label.text = "状态: 左侧承重"
		elif current_right_weight > 0.6:
			state_label.text = "状态: 右侧承重"
		else:
			state_label.text = "状态: 平衡"

	var angle_label = panel.get_node_or_null("AngleLabel")
	if angle_label != null:
		angle_label.text = "角度: 左" + str(int(left_raise_angle)) + "° 右" + str(int(right_raise_angle)) + "°"

func get_weight_state_string() -> String:
	if current_left_weight > 0.6:
		return "左侧承重"
	elif current_right_weight > 0.6:
		return "右侧承重"
	return "平衡"
