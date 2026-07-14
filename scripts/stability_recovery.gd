extends Node3D
# stability_recovery.gd - 稳定性恢复系统
#
# 基于 StabilityDetector 的结果，实现 Unstable 状态下的恢复跟踪机制。
# 这是一个纯观察者：不修改任何骨骼、COM、SupportPolygon、StabilityDetector 逻辑。
#
# 恢复闭环：
#   Unstable → 玩家调整姿态 → 扩大支撑区域 → COM 重新进入支撑区域 → Stable
#
# 工作方式：
# - 监听 StabilityDetector.stability_state_changed 信号
# - 进入 Unstable 时快照初始支撑区域（点数/面积/接触状态）
# - 持续监控支撑区域是否扩大（放下另一条腿 → 接触点增加 / 面积扩大）
# - 当 StabilityDetector 重新判定为 Stable 时，记录恢复成功
# - 不实现摔倒/Ragdoll/死亡/失败状态
# - 玩家在 Unstable 期间仍可正常控制四肢（character_pose.gd 不受影响）

# 恢复状态（仅用于跟踪显示，不影响 StabilityDetector 判定）
enum RecoveryState { IDLE, RECOVERING, RECOVERED }

signal recovery_started(initial_info: Dictionary)
signal recovery_progress_changed(progress: float, info: Dictionary)
signal recovery_completed(info: Dictionary)

@export var enabled: bool = true

@export_group("恢复评估")
@export var area_expansion_threshold: float = 0.0005  # 面积扩大量超过此值视为"有进展"

@export_group("状态显示")
@export var show_hud: bool = false
@export var hud_position: Vector2 = Vector2(20, 400)
@export var idle_color: Color = Color(0.5, 0.5, 0.5)
@export var recovering_color: Color = Color(0.95, 0.7, 0.1)
@export var recovered_color: Color = Color(0.2, 0.8, 0.3)

# StabilityDetector.StabilityState 数值常量（跨脚本枚举用数值比较，避免加载顺序问题）
const _STATE_STABLE: int = 0
const _STATE_WARNING: int = 1
const _STATE_UNSTABLE: int = 2

var stability_detector_node: Node3D = null
var support_polygon_node: Node3D = null
var center_of_mass_node: Node3D = null

var recovery_state: RecoveryState = RecoveryState.IDLE

# 进入 Unstable 时的快照
var unstable_enter_time: float = 0.0
var unstable_duration: float = 0.0
var initial_support_point_count: int = 0
var initial_support_area: float = 0.0
var initial_left_contact: bool = false
var initial_right_contact: bool = false

# 恢复过程当前值
var current_support_point_count: int = 0
var current_support_area: float = 0.0
var current_left_contact: bool = false
var current_right_contact: bool = false
var area_expansion: float = 0.0
var contact_added: bool = false  # 是否新增了接触点（例如放下另一条腿）
var recovery_progress: float = 0.0

# 上次恢复完成的信息（用于 HUD 显示一段时间）
var last_recovery_info: Dictionary = {}
var last_recovery_display_time: float = 0.0

var hud_layer: CanvasLayer = null

func _ready():
	# 在 StabilityDetector(290) 之后运行，确保读取的是本帧最终状态
	process_priority = 300

	var parent_node = get_parent()
	if parent_node != null:
		stability_detector_node = parent_node.find_child("StabilityDetector", true, false) as Node3D
		support_polygon_node = parent_node.find_child("SupportPolygon", true, false) as Node3D
		center_of_mass_node = parent_node.find_child("CenterOfMass", true, false) as Node3D

	if stability_detector_node == null:
		push_warning("StabilityRecovery: StabilityDetector 节点未找到")
	else:
		# 连接状态变化信号（此前无任何消费者）
		if stability_detector_node.has_signal("stability_state_changed"):
			stability_detector_node.stability_state_changed.connect(_on_stability_state_changed)

	if show_hud:
		_create_hud()

func _on_stability_state_changed(new_state: int, old_state: int):
	# 进入 Unstable（从非 Unstable 状态）
	if new_state == _STATE_UNSTABLE and old_state != _STATE_UNSTABLE:
		_enter_recovery()
	# 从 Unstable 恢复到 Stable
	elif new_state == _STATE_STABLE and recovery_state == RecoveryState.RECOVERING:
		_complete_recovery()
	# 从 Unstable 进入 Warning（COM 重新进入多边形但未足够远离边缘）——视为部分恢复，保持 RECOVERING
	# 由 StabilityDetector 继续判定，无需特殊处理

func _enter_recovery():
	recovery_state = RecoveryState.RECOVERING
	unstable_enter_time = Time.get_ticks_msec() / 1000.0
	unstable_duration = 0.0

	# 快照进入 Unstable 时的支撑区域状态
	if stability_detector_node != null:
		initial_support_point_count = stability_detector_node.support_point_count
		initial_support_area = stability_detector_node.support_area
		initial_left_contact = stability_detector_node.left_contact
		initial_right_contact = stability_detector_node.right_contact

	# 重置当前值
	current_support_point_count = initial_support_point_count
	current_support_area = initial_support_area
	current_left_contact = initial_left_contact
	current_right_contact = initial_right_contact
	area_expansion = 0.0
	contact_added = false
	recovery_progress = 0.0

	var initial_info = {
		"support_point_count": initial_support_point_count,
		"support_area": initial_support_area,
		"left_contact": initial_left_contact,
		"right_contact": initial_right_contact,
	}
	emit_signal("recovery_started", initial_info)

func _complete_recovery():
	var info = {
		"duration": unstable_duration,
		"initial_area": initial_support_area,
		"final_area": current_support_area,
		"initial_points": initial_support_point_count,
		"final_points": current_support_point_count,
		"contact_added": contact_added,
		"area_expansion": area_expansion,
	}
	recovery_state = RecoveryState.RECOVERED
	last_recovery_info = info
	last_recovery_display_time = Time.get_ticks_msec() / 1000.0
	emit_signal("recovery_completed", info)

	# 延迟重置回 IDLE，以便 HUD 有时间显示恢复成功
	call_deferred("_reset_to_idle")

func _reset_to_idle():
	recovery_state = RecoveryState.IDLE

func _process(delta: float):
	if not enabled:
		return

	# 边界情况：若 StabilityDetector 当前处于 Unstable 但恢复系统还在 IDLE
	# （例如游戏启动时即为 Unstable，状态未变化导致信号未触发），主动启动恢复跟踪
	if recovery_state == RecoveryState.IDLE and stability_detector_node != null and \
	   stability_detector_node.current_state == _STATE_UNSTABLE:
		_enter_recovery()

	if recovery_state == RecoveryState.RECOVERING:
		unstable_duration = (Time.get_ticks_msec() / 1000.0) - unstable_enter_time
		_update_recovery_progress()

	_update_hud()

func _update_recovery_progress():
	if stability_detector_node == null:
		return

	# 读取 StabilityDetector 本帧已计算的最终值（不重新计算）
	current_support_point_count = stability_detector_node.support_point_count
	current_support_area = stability_detector_node.support_area
	current_left_contact = stability_detector_node.left_contact
	current_right_contact = stability_detector_node.right_contact

	# 支撑面积扩大量（放下另一条腿 / 调整脚位使多边形变大）
	area_expansion = current_support_area - initial_support_area

	# 是否新增了接触点（例如：进入时单脚，现在双脚）
	contact_added = (current_left_contact and not initial_left_contact) or \
					(current_right_contact and not initial_right_contact)

	# 恢复进度评估：
	# - 若 COM 已重新进入多边形（StabilityDetector 会自动判定为 Stable/Warning），进度高
	# - 若支撑面积在扩大，按相对扩大比例评估
	var progress: float = 0.0
	if initial_support_area > 0.0001:
		progress = clamp(area_expansion / initial_support_area, 0.0, 1.0)
	else:
		# 初始面积为 0 时，只要面积变大就视为有进展
		progress = 1.0 if current_support_area > area_expansion_threshold else 0.0

	# COM 重新进入多边形视为关键进展
	if stability_detector_node.com_in_polygon:
		progress = max(progress, 0.8)

	recovery_progress = progress

	var info = {
		"duration": unstable_duration,
		"area_expansion": area_expansion,
		"contact_added": contact_added,
		"current_points": current_support_point_count,
		"current_area": current_support_area,
		"com_in_polygon": stability_detector_node.com_in_polygon,
		"distance_to_edge": stability_detector_node.distance_to_edge,
	}
	emit_signal("recovery_progress_changed", progress, info)

# === HUD ===

func _create_hud():
	hud_layer = CanvasLayer.new()
	hud_layer.name = "StabilityRecoveryHUD"
	hud_layer.layer = 12
	get_tree().root.add_child.call_deferred(hud_layer)

	var panel = Panel.new()
	panel.name = "RecoveryPanel"
	panel.position = hud_position
	panel.size = Vector2(340, 180)
	panel.modulate = Color(1, 1, 1, 0.9)
	hud_layer.add_child.call_deferred(panel)

	var y := 10
	var h := 20

	var title = Label.new()
	title.name = "TitleLabel"
	title.position = Vector2(10, y)
	title.text = "=== 稳定性恢复系统 ==="
	title.add_theme_color_override("font_color", Color(0.3, 0.2, 0.4))
	title.add_theme_font_size_override("font_size", 13)
	panel.add_child.call_deferred(title)
	y += h + 6

	var state_label = Label.new()
	state_label.name = "RecoveryStateLabel"
	state_label.position = Vector2(10, y)
	state_label.text = "恢复状态: Idle"
	state_label.add_theme_font_size_override("font_size", 12)
	panel.add_child.call_deferred(state_label)
	y += h + 2

	var duration_label = Label.new()
	duration_label.name = "DurationLabel"
	duration_label.position = Vector2(10, y)
	duration_label.text = "Unstable 持续: 0.00s"
	duration_label.add_theme_color_override("font_color", Color(0.3, 0.3, 0.3))
	duration_label.add_theme_font_size_override("font_size", 11)
	panel.add_child.call_deferred(duration_label)
	y += h

	var progress_label = Label.new()
	progress_label.name = "ProgressLabel"
	progress_label.position = Vector2(10, y)
	progress_label.text = "恢复进度: 0%"
	progress_label.add_theme_color_override("font_color", Color(0.2, 0.4, 0.2))
	progress_label.add_theme_font_size_override("font_size", 11)
	panel.add_child.call_deferred(progress_label)
	y += h

	var area_label = Label.new()
	area_label.name = "AreaExpansionLabel"
	area_label.position = Vector2(10, y)
	area_label.text = "支撑面积扩大: +0.0000"
	area_label.add_theme_color_override("font_color", Color(0.3, 0.3, 0.5))
	area_label.add_theme_font_size_override("font_size", 11)
	panel.add_child.call_deferred(area_label)
	y += h

	var contact_label = Label.new()
	contact_label.name = "ContactAddedLabel"
	contact_label.position = Vector2(10, y)
	contact_label.text = "新增接触点: 否"
	contact_label.add_theme_color_override("font_color", Color(0.3, 0.3, 0.3))
	contact_label.add_theme_font_size_override("font_size", 11)
	panel.add_child.call_deferred(contact_label)
	y += h

	var result_label = Label.new()
	result_label.name = "ResultLabel"
	result_label.position = Vector2(10, y)
	result_label.text = "最近恢复: --"
	result_label.add_theme_color_override("font_color", Color(0.4, 0.4, 0.4))
	result_label.add_theme_font_size_override("font_size", 11)
	panel.add_child.call_deferred(result_label)

func _update_hud():
	if hud_layer == null or not show_hud:
		return

	var panel = hud_layer.get_node_or_null("RecoveryPanel")
	if panel == null:
		return

	var state_label = panel.get_node_or_null("RecoveryStateLabel")
	if state_label != null:
		var state_str = ""
		var state_color = idle_color
		match recovery_state:
			RecoveryState.IDLE:
				# 如果 StabilityDetector 当前处于 Unstable 但恢复系统还在 IDLE（信号未触发的边界情况）
				if stability_detector_node != null and \
				   stability_detector_node.current_state == _STATE_UNSTABLE:
					state_str = "Idle (检测到 Unstable)"
					state_color = recovering_color
				else:
					state_str = "Idle (稳定)"
					state_color = idle_color
			RecoveryState.RECOVERING:
				state_str = "恢复中... (Unstable)"
				state_color = recovering_color
			RecoveryState.RECOVERED:
				state_str = "已恢复 Stable"
				state_color = recovered_color
		state_label.text = "恢复状态: " + state_str
		state_label.add_theme_color_override("font_color", state_color)

	var duration_label = panel.get_node_or_null("DurationLabel")
	if duration_label != null:
		if recovery_state == RecoveryState.RECOVERING:
			duration_label.text = "Unstable 持续: %.2fs" % unstable_duration
		elif recovery_state == RecoveryState.RECOVERED:
			duration_label.text = "恢复耗时: %.2fs" % unstable_duration
		else:
			duration_label.text = "Unstable 持续: 0.00s"

	var progress_label = panel.get_node_or_null("ProgressLabel")
	if progress_label != null:
		if recovery_state == RecoveryState.RECOVERING:
			progress_label.text = "恢复进度: %d%%" % int(recovery_progress * 100.0)
		elif recovery_state == RecoveryState.RECOVERED:
			progress_label.text = "恢复进度: 100%"
		else:
			progress_label.text = "恢复进度: --"

	var area_label = panel.get_node_or_null("AreaExpansionLabel")
	if area_label != null:
		if recovery_state == RecoveryState.RECOVERING:
			area_label.text = "支撑面积扩大: %+.4f" % area_expansion
		elif recovery_state == RecoveryState.RECOVERED:
			area_label.text = "支撑面积扩大: %+.4f" % area_expansion
		else:
			area_label.text = "支撑面积扩大: +0.0000"

	var contact_label = panel.get_node_or_null("ContactAddedLabel")
	if contact_label != null:
		if recovery_state == RecoveryState.RECOVERING:
			contact_label.text = "新增接触点: %s (L:%s R:%s)" % [
				"是" if contact_added else "否",
				"true" if current_left_contact else "false",
				"true" if current_right_contact else "false"
			]
			contact_label.add_theme_color_override("font_color",
				Color(0.2, 0.6, 0.2) if contact_added else Color(0.5, 0.4, 0.2))
		else:
			contact_label.text = "新增接触点: --"
			contact_label.add_theme_color_override("font_color", Color(0.3, 0.3, 0.3))

	var result_label = panel.get_node_or_null("ResultLabel")
	if result_label != null:
		if last_recovery_info.is_empty():
			result_label.text = "最近恢复: --"
		else:
			result_label.text = "最近恢复: %.2fs | 面积 %+.4f | 接触 %d→%d" % [
				last_recovery_info.get("duration", 0.0),
				last_recovery_info.get("area_expansion", 0.0),
				last_recovery_info.get("initial_points", 0),
				last_recovery_info.get("final_points", 0),
			]
			result_label.add_theme_color_override("font_color", recovered_color)

func get_recovery_state_string() -> String:
	match recovery_state:
		RecoveryState.IDLE:
			return "Idle"
		RecoveryState.RECOVERING:
			return "Recovering"
		RecoveryState.RECOVERED:
			return "Recovered"
		_:
			return "Unknown"
