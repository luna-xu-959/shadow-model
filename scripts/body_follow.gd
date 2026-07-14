extends Node3D
# body_follow.gd - 身体跟随系统（带弹簧-阻尼惯性）
# 让骨盆(Hips)随四肢动作幅度产生平滑位移
# Spine/Chest/Neck/Head 通过骨骼层级自动跟随（不显式操作这些骨骼）
# 完全不修改四肢控制逻辑，仅在外部读取骨骼姿态
#
# 工作原理：
# 1. 第一帧捕获四肢骨骼的静止参考状态（局部basis + 子骨骼origin偏移 + 父骨骼初始全局basis）
# 2. 每帧读取大腿/上臂的当前局部basis，计算四肢末端在"父骨骼初始全局参考系"中的位移
#    使用父骨骼初始全局basis作为参考系，避免我修改Hips后产生反馈循环
#    （父骨骼不被character_pose.gd修改，其初始全局basis稳定）
# 3. 死区过滤：四肢合计位移小于阈值时身体保持稳定
# 4. 反向位移：身体向四肢运动的相反方向移动（自然平衡）
# 5. 弹簧-阻尼惯性系统：模拟质量-弹簧-阻尼，具有加速/减速/惯性/阻尼特性
#    - 快速挥动腿时身体有延迟（惯性）
#    - 停止操作后身体缓慢停止（阻尼）
#    - 不会瞬间加速或停止（重量感）
# 6. 仅修改 Hips 骨骼的 origin（保持basis不变），子骨骼自动跟随

@export var enabled: bool = false

# 死区阈值（世界空间，米）：四肢合计位移小于此值时身体保持稳定
@export var motion_threshold: float = 0.015
# 骨盆最大位移量（世界空间，米）
@export var max_hips_offset: float = 0.045
# 反向跟随强度（骨盆位移 / 四肢位移，0=不跟随，1=完全反向跟随）
@export var counterbalance_strength: float = 0.25
# 是否将手臂动作计入身体跟随
@export var include_arms: bool = true
# 是否锁定垂直方向（true=只在水平面内位移）
@export var lock_vertical: bool = false

# === 弹簧-阻尼惯性参数 ===
# 质量：越大惯性越强，加速/减速越慢，重量感越明显
@export var mass: float = 1.5
# 弹簧刚度：越大跟随越快，响应越灵敏；过小会导致严重滞后
@export var stiffness: float = 40.0
# 阻尼系数：越大能量耗散越快，停止后越快静止；过小会振荡
# 临界阻尼附近效果最自然（约 2*sqrt(mass*stiffness)）
@export var damping: float = 8.0

var skeleton: Skeleton3D = null

var hips_idx: int = -1
var left_thigh_idx: int = -1
var right_thigh_idx: int = -1
var left_upper_arm_idx: int = -1
var right_upper_arm_idx: int = -1
var left_calf_idx: int = -1
var right_calf_idx: int = -1
var left_forearm_idx: int = -1
var right_forearm_idx: int = -1
var hips_parent_idx: int = -1

# 静止参考状态
var hips_rest_local: Transform3D = Transform3D.IDENTITY

# 每个肢体骨骼的：
# - 初始局部basis（用于计算delta）
# - 父骨骼初始全局basis（用于将delta从父空间转换到skeleton空间）
# - 子骨骼origin偏移（父骨骼局部空间中，从joint到子骨骼joint的向量）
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
var current_hips_offset: Vector3 = Vector3.ZERO
var target_hips_offset: Vector3 = Vector3.ZERO
var hips_velocity: Vector3 = Vector3.ZERO

# skeleton空间与世界空间的换算系数
var world_to_skeleton_scale: float = 1.0

func _ready():
	# 必须在 character_pose.gd 之后运行（其 process_priority=100）
	# process_priority 值越小越晚运行
	process_priority = 50

	var parent_node = get_parent()
	if parent_node != null:
		skeleton = parent_node.find_child("Skeleton3D", true, false) as Skeleton3D
	if skeleton == null:
		var char_node = get_node_or_null("../Character")
		if char_node != null:
			skeleton = char_node.find_child("Skeleton3D", true, false) as Skeleton3D

	if skeleton == null:
		push_warning("BodyFollow: Skeleton3D 未找到，身体跟随禁用")
		set_process(false)
		return

	# 计算 skeleton空间 与 世界空间 的换算（Character节点scale）
	if parent_node != null and parent_node is Node3D:
		var char_scale: float = (parent_node as Node3D).scale.x
		if char_scale > 0.0001:
			world_to_skeleton_scale = 1.0 / char_scale

	_init_bones()

func _init_bones():
	var hips_names = ["Hips", "mixamorig:Hips", "mixamorig_Hips"]
	var left_thigh_names = ["LeftUpLeg", "mixamorig:LeftUpLeg", "mixamorig_LeftUpLeg"]
	var right_thigh_names = ["RightUpLeg", "mixamorig:RightUpLeg", "mixamorig_RightUpLeg"]
	var left_upper_arm_names = ["LeftArm", "mixamorig:LeftArm", "mixamorig_LeftArm"]
	var right_upper_arm_names = ["RightArm", "mixamorig:RightArm", "mixamorig_RightArm"]
	var left_calf_names = ["LeftLeg", "mixamorig:LeftLeg", "mixamorig_LeftLeg"]
	var right_calf_names = ["RightLeg", "mixamorig:RightLeg", "mixamorig_RightLeg"]
	var left_forearm_names = ["LeftForeArm", "mixamorig:LeftForeArm", "mixamorig_LeftForeArm"]
	var right_forearm_names = ["RightForeArm", "mixamorig:RightForeArm", "mixamorig_RightForeArm"]

	hips_idx = _find_bone(hips_names)
	left_thigh_idx = _find_bone(left_thigh_names)
	right_thigh_idx = _find_bone(right_thigh_names)
	left_upper_arm_idx = _find_bone(left_upper_arm_names)
	right_upper_arm_idx = _find_bone(right_upper_arm_names)
	left_calf_idx = _find_bone(left_calf_names)
	right_calf_idx = _find_bone(right_calf_names)
	left_forearm_idx = _find_bone(left_forearm_names)
	right_forearm_idx = _find_bone(right_forearm_names)

	if hips_idx == -1:
		push_warning("BodyFollow: Hips 骨骼未找到，身体跟随禁用")
		set_process(false)
		return

	hips_parent_idx = skeleton.get_bone_parent(hips_idx)
	hips_rest_local = skeleton.get_bone_pose(hips_idx)

func _find_bone(names: Array) -> int:
	for n in names:
		var idx = skeleton.find_bone(n)
		if idx != -1:
			return idx
	return -1

func _process(delta: float):
	if not enabled or skeleton == null or hips_idx == -1:
		return

	# 第一帧捕获静止参考状态
	# 此时四肢未被鼠标控制（character_pose.gd 在 _ready 中已捕获rest pose，
	# _process 时若无数入则保持静止），所以可以安全捕获参考
	if not rest_captured:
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

		# 子骨骼的origin即为父骨骼joint到子骨骼joint的偏移（在父骨骼局部空间中）
		if left_calf_idx != -1:
			left_thigh_to_calf_offset = skeleton.get_bone_pose(left_calf_idx).origin
		if right_calf_idx != -1:
			right_thigh_to_calf_offset = skeleton.get_bone_pose(right_calf_idx).origin
		if left_forearm_idx != -1:
			left_upper_arm_to_forearm_offset = skeleton.get_bone_pose(left_forearm_idx).origin
		if right_forearm_idx != -1:
			right_upper_arm_to_forearm_offset = skeleton.get_bone_pose(right_forearm_idx).origin

		rest_captured = true
		return  # 第一帧不应用位移

	# 计算四肢末端在"父骨骼初始全局参考系"中的位移
	# 使用每个肢体的父骨骼初始全局basis作为参考系，避免我修改Hips后产生反馈循环
	# 位移 = parent_initial_basis * (current_local * offset - initial_local * offset)
	var total_deviation: Vector3 = Vector3.ZERO

	if left_thigh_idx != -1 and left_calf_idx != -1:
		var cur_basis: Basis = skeleton.get_bone_pose(left_thigh_idx).basis
		var tip_at_rest: Vector3 = left_thigh_initial_local_basis * left_thigh_to_calf_offset
		var tip_current: Vector3 = cur_basis * left_thigh_to_calf_offset
		total_deviation += left_thigh_parent_initial_basis * (tip_current - tip_at_rest)

	if right_thigh_idx != -1 and right_calf_idx != -1:
		var cur_basis: Basis = skeleton.get_bone_pose(right_thigh_idx).basis
		var tip_at_rest: Vector3 = right_thigh_initial_local_basis * right_thigh_to_calf_offset
		var tip_current: Vector3 = cur_basis * right_thigh_to_calf_offset
		total_deviation += right_thigh_parent_initial_basis * (tip_current - tip_at_rest)

	if include_arms:
		if left_upper_arm_idx != -1 and left_forearm_idx != -1:
			var cur_basis: Basis = skeleton.get_bone_pose(left_upper_arm_idx).basis
			var tip_at_rest: Vector3 = left_upper_arm_initial_local_basis * left_upper_arm_to_forearm_offset
			var tip_current: Vector3 = cur_basis * left_upper_arm_to_forearm_offset
			total_deviation += left_upper_arm_parent_initial_basis * (tip_current - tip_at_rest)

		if right_upper_arm_idx != -1 and right_forearm_idx != -1:
			var cur_basis: Basis = skeleton.get_bone_pose(right_upper_arm_idx).basis
			var tip_at_rest: Vector3 = right_upper_arm_initial_local_basis * right_upper_arm_to_forearm_offset
			var tip_current: Vector3 = cur_basis * right_upper_arm_to_forearm_offset
			total_deviation += right_upper_arm_parent_initial_basis * (tip_current - tip_at_rest)

	# 锁定垂直方向
	if lock_vertical:
		total_deviation.y = 0.0

	# 将skeleton空间位移换算为世界空间量级（用于与阈值比较）
	var motion_magnitude_world: float = total_deviation.length() * (1.0 / world_to_skeleton_scale)

	# 死区：小幅动作身体不动
	if motion_magnitude_world < motion_threshold:
		target_hips_offset = Vector3.ZERO
	else:
		# 反向位移：身体向四肢运动的相反方向移动（自然平衡）
		var excess: float = motion_magnitude_world - motion_threshold
		var scale_amount_world: float = clamp(excess * counterbalance_strength, 0.0, max_hips_offset)
		# 转换回skeleton空间
		var scale_amount_skeleton: float = scale_amount_world * world_to_skeleton_scale
		var direction: Vector3 = -total_deviation.normalized()
		target_hips_offset = direction * scale_amount_skeleton

	# 弹簧-阻尼惯性系统（半隐式欧拉积分）
	# 力 = 弹簧力 + 阻尼力 = k * (目标 - 当前) - c * 速度
	# 加速度 = 力 / 质量
	# 速度 += 加速度 * dt
	# 位置 += 速度 * dt
	var spring_force: Vector3 = (target_hips_offset - current_hips_offset) * stiffness
	var damping_force: Vector3 = -hips_velocity * damping
	var acceleration: Vector3 = (spring_force + damping_force) / max(mass, 0.001)
	hips_velocity += acceleration * delta
	current_hips_offset += hips_velocity * delta

	# 将skeleton空间的offset转换为Hips父空间offset（用于设置local pose）
	# Hips父骨骼不被character_pose.gd修改，其全局basis保持稳定
	var local_offset: Vector3
	if hips_parent_idx >= 0:
		var current_parent_global_basis = skeleton.get_bone_global_pose(hips_parent_idx).basis
		local_offset = current_parent_global_basis.inverse() * current_hips_offset
	else:
		# Hips是根骨骼，skeleton空间即其父空间
		local_offset = current_hips_offset

	# 应用到Hips骨骼（只修改位置origin，保持basis不变）
	# Hips是骨骼层级根节点，修改它的位置会让Spine/Chest/Neck/Head自动跟随
	var hips_pose := hips_rest_local
	hips_pose.origin = hips_rest_local.origin + local_offset
	skeleton.set_bone_pose(hips_idx, hips_pose)
