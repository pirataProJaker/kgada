extends Node3D
class_name FirstPersonArms
## Brazos en primera persona (assets/first-person/arms_rig.fbx) para manos vacias / melee
## y viewmodel limpio de solo arma (sin manos) cuando el jugador equipa un WeaponConfig.
## Vive bajo Head/Camera3D en player.tscn, siempre a transform identidad.

const ARMS_SCENE := preload("res://assets/first-person/arms_rig.fbx")
const IDLE_ANIM := "ArmsRig|relax"
const EXTRA_OFFSET := Vector3(0.0, -0.5, -0.22)
const MODEL_SCALE := Vector3(1.6, 1.3, 1.3)

# Encuadre clasico FPS en esquina inferior derecha mirando ligeramente hacia el crosshair
const PISTOL_BASE_POS := Vector3(0.22, -0.19, -0.44)
const PISTOL_BASE_ROT_DEG := Vector3(1.5, 4.5, -1.0)
const PISTOL_ADS_POS := Vector3(0.0, -0.145, -0.38)
const RIFLE_BASE_POS := Vector3(0.24, -0.22, -0.34)
const RIFLE_BASE_ROT_DEG := Vector3(1.0, 3.5, -0.8)
const RIFLE_ADS_POS := Vector3(0.0, -0.165, -0.30)
const ADS_BLEND_SPEED := 13.0

var _arms_model: Node3D = null
var _anim_player: AnimationPlayer = null
var _weapon_pivot: Node3D = null
var _weapon_anim_node: Node3D = null
var _current_weapon_model: Node3D = null
var _current_muzzle: Node3D = null
var _weapon_base_pos: Vector3 = PISTOL_BASE_POS
var _weapon_base_rot_deg: Vector3 = PISTOL_BASE_ROT_DEG
var _weapon_ads_pos: Vector3 = PISTOL_ADS_POS
var _is_aiming: bool = false
var _ads_alpha: float = 0.0
var _weapon_tween: Tween = null
var _sway_time: float = 0.0


func _ready() -> void:
	if owner != null and not owner.is_multiplayer_authority():
		visible = false
		set_process(false)
		return

	_arms_model = ARMS_SCENE.instantiate() as Node3D
	add_child(_arms_model)
	_align_to_camera_bone(_arms_model)
	_anim_player = _arms_model.find_child("AnimationPlayer", true, false) as AnimationPlayer

	_weapon_pivot = Node3D.new()
	_weapon_pivot.name = "WeaponViewmodelPivot"
	_weapon_pivot.position = PISTOL_BASE_POS
	_weapon_pivot.rotation_degrees = PISTOL_BASE_ROT_DEG
	add_child(_weapon_pivot)

	_weapon_anim_node = Node3D.new()
	_weapon_anim_node.name = "WeaponAnimOffset"
	_weapon_pivot.add_child(_weapon_anim_node)

	if _anim_player != null:
		play_animation(IDLE_ANIM)


func _process(delta: float) -> void:
	if _current_weapon_model == null or _weapon_pivot == null:
		return
	var target_ads := 1.0 if _is_aiming else 0.0
	_ads_alpha = lerpf(_ads_alpha, target_ads, clampf(1.0 - exp(-ADS_BLEND_SPEED * delta), 0.0, 1.0))
	_sway_time += delta
	var sway_scale := lerpf(1.0, 0.22, _ads_alpha)
	var bob_x := sin(_sway_time * 1.45) * 0.0025 * sway_scale
	var bob_y := sin(_sway_time * 2.9) * 0.0020 * sway_scale
	var anchor := _weapon_base_pos.lerp(_weapon_ads_pos, _ads_alpha)
	_weapon_pivot.position = anchor + Vector3(bob_x, bob_y, 0.0)
	_weapon_pivot.rotation_degrees = _weapon_base_rot_deg.lerp(Vector3.ZERO, _ads_alpha)


func _align_to_camera_bone(model: Node3D) -> void:
	var skeleton: Skeleton3D = model.find_child("Skeleton3D", true, false)
	if skeleton == null:
		return
	var camera_bone_idx := skeleton.find_bone("camera")
	if camera_bone_idx == -1:
		return
	var armature: Node3D = skeleton.get_parent() as Node3D
	var to_model_space := armature.transform * skeleton.transform
	var camera_bone_pos: Vector3 = to_model_space * skeleton.get_bone_global_rest(camera_bone_idx).origin
	model.position = -camera_bone_pos + EXTRA_OFFSET
	model.rotate_y(PI)
	model.scale = MODEL_SCALE


func equip_weapon(weapon: WeaponConfig, model: Node3D) -> void:
	_clear_weapon_model()
	if weapon == null:
		unequip_weapon()
		return

	if _arms_model != null:
		_arms_model.visible = false

	if _weapon_pivot != null:
		var is_rifle := weapon.weapon_type == "rifle"
		_weapon_base_pos = RIFLE_BASE_POS if is_rifle else PISTOL_BASE_POS
		_weapon_base_rot_deg = RIFLE_BASE_ROT_DEG if is_rifle else PISTOL_BASE_ROT_DEG
		_weapon_ads_pos = (RIFLE_ADS_POS if is_rifle else PISTOL_ADS_POS) + weapon.ads_offset
		_ads_alpha = 0.0
		_is_aiming = false
		_weapon_pivot.position = _weapon_base_pos
		_weapon_pivot.rotation_degrees = _weapon_base_rot_deg

	if model != null and _weapon_anim_node != null:
		model.position = weapon.grip_offset
		model.rotation_degrees = weapon.grip_rotation_deg
		_ensure_psx_nearest_materials(model)
		_weapon_anim_node.add_child(model)
		_current_weapon_model = model
		_current_muzzle = model.find_child("Muzzle", true, false) as Node3D
		_play_weapon_draw()


func unequip_weapon() -> void:
	_clear_weapon_model()
	if _arms_model != null:
		_arms_model.visible = true
	play_animation(IDLE_ANIM, true)


func has_weapon_equipped() -> bool:
	return _current_weapon_model != null


func set_aiming(enabled: bool) -> void:
	_is_aiming = enabled and _current_weapon_model != null


func get_ads_alpha() -> float:
	return _ads_alpha


func get_muzzle_global_position() -> Vector3:
	if _current_muzzle != null and is_instance_valid(_current_muzzle) and _current_muzzle.is_inside_tree():
		return _current_muzzle.global_position
	if _weapon_pivot != null and _weapon_pivot.is_inside_tree():
		return _weapon_pivot.global_position - _weapon_pivot.global_transform.basis.z * 0.35
	return global_position


func _play_weapon_draw() -> void:
	if _weapon_anim_node == null:
		return
	_kill_weapon_tween()
	_weapon_anim_node.position = Vector3(0.0, -0.22, 0.08)
	_weapon_anim_node.rotation_degrees = Vector3(-28.0, 0.0, -10.0)
	_weapon_tween = create_tween().set_parallel(true)
	_weapon_tween.tween_property(_weapon_anim_node, "position", Vector3.ZERO, 0.22) \
		.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_weapon_tween.tween_property(_weapon_anim_node, "rotation_degrees", Vector3.ZERO, 0.22) \
		.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)


func play_weapon_fire(weapon_type: String = "pistol") -> void:
	if _weapon_anim_node == null:
		return
	_kill_weapon_tween()
	_weapon_tween = create_tween()
	if weapon_type == "rifle":
		_weapon_tween.set_parallel(true)
		_weapon_tween.tween_property(_weapon_anim_node, "position", Vector3(0.0, 0.010, 0.045), 0.032) \
			.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		_weapon_tween.tween_property(_weapon_anim_node, "rotation_degrees", Vector3(6.5, 0.0, -1.5), 0.032) \
			.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		_weapon_tween.chain().set_parallel(true)
		_weapon_tween.tween_property(_weapon_anim_node, "position", Vector3.ZERO, 0.12) \
			.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		_weapon_tween.tween_property(_weapon_anim_node, "rotation_degrees", Vector3.ZERO, 0.12) \
			.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	else:
		_weapon_tween.set_parallel(true)
		_weapon_tween.tween_property(_weapon_anim_node, "position", Vector3(0.0, 0.026, 0.068), 0.045) \
			.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		_weapon_tween.tween_property(_weapon_anim_node, "rotation_degrees", Vector3(24.0, 0.0, -3.5), 0.045) \
			.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		_weapon_tween.chain().set_parallel(true)
		_weapon_tween.tween_property(_weapon_anim_node, "position", Vector3.ZERO, 0.24) \
			.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		_weapon_tween.tween_property(_weapon_anim_node, "rotation_degrees", Vector3.ZERO, 0.24) \
			.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)


func play_weapon_reload(weapon_type: String = "pistol") -> void:
	if _weapon_anim_node == null:
		return
	_kill_weapon_tween()
	_weapon_tween = create_tween()
	if weapon_type == "rifle":
		# 1) Inclinar rifle para retirar cargador
		_weapon_tween.set_parallel(true)
		_weapon_tween.tween_property(_weapon_anim_node, "position", Vector3(-0.04, -0.08, 0.03), 0.28) \
			.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
		_weapon_tween.tween_property(_weapon_anim_node, "rotation_degrees", Vector3(-14.0, 12.0, -24.0), 0.28) \
			.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
		# 2) Empuje seco insertando nuevo cargador
		_weapon_tween.chain().set_parallel(true)
		_weapon_tween.tween_property(_weapon_anim_node, "position", Vector3(-0.03, -0.05, 0.02), 0.22) \
			.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		_weapon_tween.tween_property(_weapon_anim_node, "rotation_degrees", Vector3(-6.0, 10.0, -18.0), 0.22) \
			.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
		# 3) Tiron ligero de cerrojo y vuelta a punteria
		_weapon_tween.chain().set_parallel(true)
		_weapon_tween.tween_property(_weapon_anim_node, "position", Vector3(0.0, -0.02, 0.05), 0.24) \
			.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
		_weapon_tween.tween_property(_weapon_anim_node, "rotation_degrees", Vector3(6.0, 4.0, -8.0), 0.24) \
			.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
		_weapon_tween.chain().set_parallel(true)
		_weapon_tween.tween_property(_weapon_anim_node, "position", Vector3.ZERO, 0.30) \
			.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		_weapon_tween.tween_property(_weapon_anim_node, "rotation_degrees", Vector3.ZERO, 0.30) \
			.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		return
	# 1) Inclinar tambor hacia la vista
	_weapon_tween.set_parallel(true)
	_weapon_tween.tween_property(_weapon_anim_node, "position", Vector3(-0.045, -0.065, 0.035), 0.20) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	_weapon_tween.tween_property(_weapon_anim_node, "rotation_degrees", Vector3(14.0, 14.0, -40.0), 0.20) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	# 2) Elevar cañon vaciando casquillos
	_weapon_tween.chain().set_parallel(true)
	_weapon_tween.tween_property(_weapon_anim_node, "position", Vector3(-0.035, -0.025, 0.055), 0.24) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	_weapon_tween.tween_property(_weapon_anim_node, "rotation_degrees", Vector3(32.0, 10.0, -32.0), 0.24) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	# 3) Bajar cañon para cargar tambor
	_weapon_tween.chain().set_parallel(true)
	_weapon_tween.tween_property(_weapon_anim_node, "position", Vector3(-0.055, -0.085, 0.025), 0.28) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	_weapon_tween.tween_property(_weapon_anim_node, "rotation_degrees", Vector3(-12.0, 18.0, -46.0), 0.28) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	# 4) Giro seco cerrando tambor y vuelta a punteria
	_weapon_tween.chain().set_parallel(true)
	_weapon_tween.tween_property(_weapon_anim_node, "position", Vector3.ZERO, 0.32) \
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	_weapon_tween.tween_property(_weapon_anim_node, "rotation_degrees", Vector3.ZERO, 0.32) \
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


func _kill_weapon_tween() -> void:
	if _weapon_tween != null and _weapon_tween.is_valid():
		_weapon_tween.kill()
	_weapon_tween = null


func _clear_weapon_model() -> void:
	_kill_weapon_tween()
	_is_aiming = false
	_ads_alpha = 0.0
	_current_muzzle = null
	if _current_weapon_model != null:
		_current_weapon_model.queue_free()
		_current_weapon_model = null
	if _weapon_anim_node != null:
		_weapon_anim_node.position = Vector3.ZERO
		_weapon_anim_node.rotation_degrees = Vector3.ZERO


func _ensure_psx_nearest_materials(node: Node) -> void:
	if node is MeshInstance3D:
		var mi := node as MeshInstance3D
		if mi.mesh != null:
			for s in mi.mesh.get_surface_count():
				var mat := mi.get_active_material(s)
				if mat is BaseMaterial3D:
					var dup := mat.duplicate() as BaseMaterial3D
					dup.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
					mi.set_surface_override_material(s, dup)
	for child in node.get_children():
		_ensure_psx_nearest_materials(child)


## Reproduce una animacion del rig por nombre, en loop si `loop` es true.
func play_animation(anim_name: String, loop: bool = true, restart: bool = false) -> void:
	if _anim_player == null or not _anim_player.has_animation(anim_name):
		return
	var anim := _anim_player.get_animation(anim_name)
	anim.loop_mode = Animation.LOOP_LINEAR if loop else Animation.LOOP_NONE
	if restart:
		_anim_player.stop()
	_anim_player.play(anim_name)


## Reproduce animacion de un solo golpe (p. ej. golpe melee) y regresa a IDLE_ANIM.
func play_action_animation(anim_name: String, restart: bool = false) -> void:
	if _anim_player == null or not _anim_player.has_animation(anim_name):
		return
	if _anim_player.animation_finished.is_connected(_on_action_animation_finished):
		_anim_player.animation_finished.disconnect(_on_action_animation_finished)
	_anim_player.animation_finished.connect(_on_action_animation_finished, CONNECT_ONE_SHOT)
	play_animation(anim_name, false, restart)


func _on_action_animation_finished(_anim_name: String) -> void:
	play_animation(IDLE_ANIM, true)
