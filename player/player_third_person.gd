extends Node3D
class_name PlayerThirdPersonVisual
## Controlador visual 3.ª persona para jugadores remotos y maniquíes de prueba.
## Alimentado directamente por el paquete compacto de red (`pos, yaw, pitch, vel,
## posture, weapon_id, is_aiming, is_firing, is_reloading, is_dead, team_id`).
##
## - En cliente gráfico instancia `psx_human.glb` + `BoneAttachment3D("WeaponSocket.R")`
##   y equipa el GLB real de las 12 armas clásicas con sus 14 animaciones nativas.
## - En modo `--headless` no instancia mallas ni materiales, pero calcula exactamente
##   `current_anim_name` y `equipped_weapon_id` para pruebas deterministas.

const HUMAN_GLB_PATH := "res://assets/characters/human/psx_human.glb"
const CROSSFADE_SEC := 0.12

var _model_root: Node3D = null
var _anim_player: AnimationPlayer = null
var _skeleton: Skeleton3D = null
var _weapon_socket: BoneAttachment3D = null
var _weapon_mesh: Node3D = null
var _body_mesh: MeshInstance3D = null

var equipped_weapon_id: String = ""
var equipped_weapon_type: String = "none" # "none" | "rifle" | "pistol"
var current_anim_name: String = "idle"
var current_team_id: int = 0
var _is_dead: bool = false
var _is_crouching: bool = false
var _last_state: Dictionary = {}
var _visual_enabled: bool = false
var _death_tilt_deg: float = 0.0
var _crouch_alpha: float = 0.0
var _head_bone_idx: int = -1
var _head_rest_rot: Quaternion = Quaternion.IDENTITY


func _ready() -> void:
	_visual_enabled = DisplayServer.get_name() != "headless"
	if _visual_enabled:
		_build_human_rig()
		if not equipped_weapon_id.is_empty() and _weapon_mesh == null:
			var pending_wid := equipped_weapon_id
			equipped_weapon_id = ""
			set_equipped_weapon(pending_wid)
	_apply_team_tint(current_team_id)


func _build_human_rig() -> void:
	if _model_root != null:
		return
	if not ResourceLoader.exists(HUMAN_GLB_PATH):
		return
	var scn := load(HUMAN_GLB_PATH) as PackedScene
	if scn == null:
		return
	_model_root = scn.instantiate() as Node3D
	_model_root.name = "HumanRig"
	add_child(_model_root)

	# Dejar un solo peinado visible para silueta limpia
	var hair_med := _model_root.find_child("Hair_Medium", true, false) as Node3D
	if hair_med != null:
		hair_med.visible = false

	_body_mesh = _model_root.find_child("PSX_Human_Body", true, false) as MeshInstance3D
	_ensure_nearest_filter(_model_root)

	_anim_player = _model_root.find_child("AnimationPlayer", true, false) as AnimationPlayer
	_skeleton = _model_root.find_child("Skeleton3D", true, false) as Skeleton3D
	if _skeleton != null:
		if _skeleton.find_bone("WeaponSocket.R") != -1:
			_weapon_socket = BoneAttachment3D.new()
			_weapon_socket.name = "WeaponSocketAttach"
			_weapon_socket.bone_name = "WeaponSocket.R"
			_skeleton.add_child(_weapon_socket)
		_head_bone_idx = _skeleton.find_bone("Head")
		if _head_bone_idx != -1:
			_head_rest_rot = _skeleton.get_bone_rest(_head_bone_idx).basis.get_rotation_quaternion()

	# Configurar loops de animaciones cíclicas
	if _anim_player != null:
		for anim_name in [
			"idle", "walk",
			"rifle_idle", "rifle_aim", "rifle_walk", "rifle_walk_fire",
			"pistol_idle", "pistol_aim", "pistol_walk", "pistol_walk_fire",
		]:
			if _anim_player.has_animation(anim_name):
				var anim := _anim_player.get_animation(anim_name)
				if anim != null:
					anim.loop_mode = Animation.LOOP_LINEAR
		_play_anim("idle", 1.0, true)


func set_team_id(team_id: int) -> void:
	if current_team_id == team_id and _body_mesh == null:
		return
	current_team_id = team_id
	_apply_team_tint(team_id)


func _apply_team_tint(team_id: int) -> void:
	if _body_mesh == null or _body_mesh.mesh == null:
		return
	var tint := Color.WHITE
	if team_id == 1:
		tint = Color(0.80, 0.90, 1.0, 1.0) # Alfa (tinte frío azulado sutil)
	elif team_id == 2:
		tint = Color(1.0, 0.83, 0.78, 1.0) # Bravo (tinte cálido rojizo sutil)
	for s in _body_mesh.mesh.get_surface_count():
		var mat := _body_mesh.get_active_material(s)
		if mat is BaseMaterial3D:
			var dup := mat.duplicate() as BaseMaterial3D
			dup.albedo_color = tint
			dup.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
			_body_mesh.set_surface_override_material(s, dup)


func set_equipped_weapon(weapon_id: String) -> void:
	var needs_mesh := _visual_enabled and _weapon_socket != null and _weapon_mesh == null and not weapon_id.is_empty()
	if weapon_id == equipped_weapon_id and not needs_mesh:
		return
	equipped_weapon_id = weapon_id
	equipped_weapon_type = "none"

	if _weapon_mesh != null:
		_weapon_mesh.queue_free()
		_weapon_mesh = null

	if weapon_id.is_empty():
		return

	var obj_reg: Node = get_node_or_null("/root/ObjectRegistry") if is_inside_tree() else null
	if obj_reg == null:
		var ml := Engine.get_main_loop() as SceneTree
		if ml != null and ml.root != null:
			obj_reg = ml.root.get_node_or_null("ObjectRegistry")
	var wdef: ObjectDefinition = null
	if obj_reg != null:
		wdef = obj_reg.get_by_id(weapon_id)
		if wdef == null:
			wdef = obj_reg.find(weapon_id)
	if wdef is WeaponConfig:
		var wc := wdef as WeaponConfig
		equipped_weapon_type = wc.weapon_type if (wc.weapon_type == "rifle" or wc.weapon_type == "pistol") else "rifle"
		if _visual_enabled and _weapon_socket != null and not wc.model_path.is_empty() and ResourceLoader.exists(wc.model_path):
			var g_scn := load(wc.model_path) as PackedScene
			if g_scn != null:
				_weapon_mesh = g_scn.instantiate() as Node3D
				_weapon_mesh.name = "Gun3P"
				_ensure_nearest_filter(_weapon_mesh)
				_weapon_socket.add_child(_weapon_mesh)


func set_dead(dead: bool) -> void:
	_is_dead = dead
	if not dead:
		_death_tilt_deg = 0.0
		if _model_root != null:
			_model_root.rotation_degrees.x = 0.0
			_model_root.position.y = 0.0


## Resuelve el nombre exacto de animación en `psx_human.glb` a partir del estado compacto.
static func choose_animation(
	weapon_type: String,
	horiz_speed: float,
	is_aiming: bool,
	is_firing: bool,
	is_reloading: bool
) -> String:
	var moving := horiz_speed > 0.35
	if weapon_type == "rifle" or weapon_type == "pistol":
		var prefix := weapon_type + "_"
		if is_reloading:
			return prefix + "reload"
		if is_firing:
			return prefix + ("walk_fire" if moving else "fire")
		if moving:
			return prefix + "walk"
		if is_aiming:
			return prefix + "aim"
		return prefix + "idle"
	return "walk" if moving else "idle"


## Aplica un diccionario de estado compacto y actualiza animación + postura + arma.
func update_from_state(state: Dictionary, delta: float) -> void:
	_last_state = state
	var wid := str(state.get("weapon_id", ""))
	if wid != equipped_weapon_id:
		set_equipped_weapon(wid)

	var tid := int(state.get("team_id", current_team_id))
	if tid != current_team_id:
		set_team_id(tid)

	_is_dead = bool(state.get("is_dead", false))
	var posture := int(state.get("posture", 0)) # 0=stand, 1=crouch, 2=sprint, 3=air
	_is_crouching = (posture == 1) and not _is_dead

	var vel_v = state.get("vel", Vector3.ZERO)
	var vel: Vector3 = vel_v if vel_v is Vector3 else Vector3.ZERO
	var speed := Vector2(vel.x, vel.z).length()
	var is_aiming := bool(state.get("is_aiming", false))
	var is_firing := bool(state.get("is_firing", false))
	var is_reloading := bool(state.get("is_reloading", false))

	var target_anim := "idle" if _is_dead else choose_animation(equipped_weapon_type, speed, is_aiming, is_firing, is_reloading)
	var anim_speed := 1.0
	if target_anim.ends_with("walk") or target_anim.ends_with("walk_fire"):
		anim_speed = clampf(speed / 4.0, 0.65, 1.55)
		if posture == 2:
			anim_speed = maxf(anim_speed, 1.38)
	elif target_anim.ends_with("_fire"):
		anim_speed = 1.65

	_play_anim(target_anim, anim_speed, false)
	_step_pose_blends(delta, float(state.get("pitch", 0.0)))


func _play_anim(anim_name: String, speed_scale: float, force: bool) -> void:
	if not force and anim_name == current_anim_name:
		if _anim_player != null:
			_anim_player.speed_scale = speed_scale
		return
	current_anim_name = anim_name
	if _anim_player != null and _anim_player.has_animation(anim_name):
		_anim_player.play(anim_name, CROSSFADE_SEC, speed_scale)


func _step_pose_blends(delta: float, pitch_rad: float) -> void:
	if _model_root == null:
		return
	var k := clampf(1.0 - exp(-10.0 * maxf(delta, 0.001)), 0.0, 1.0)
	var target_tilt := -86.0 if _is_dead else 0.0
	_death_tilt_deg = lerpf(_death_tilt_deg, target_tilt, k * 0.8)
	var target_crouch := 1.0 if _is_crouching else 0.0
	_crouch_alpha = lerpf(_crouch_alpha, target_crouch, k)

	_model_root.rotation_degrees.x = _death_tilt_deg
	_model_root.scale.y = lerpf(1.0, 0.74, _crouch_alpha)
	_model_root.position.y = lerpf(0.0, 0.14, clampf(absf(_death_tilt_deg) / 86.0, 0.0, 1.0))

	if _skeleton != null and _head_bone_idx != -1 and not _is_dead:
		var clamped_p := clampf(pitch_rad, -0.65, 0.65)
		var look_q := Quaternion(Vector3.RIGHT, -clamped_p * 0.55)
		_skeleton.set_bone_pose_rotation(_head_bone_idx, _head_rest_rot * look_q)


static func _ensure_nearest_filter(node: Node) -> void:
	if node is MeshInstance3D:
		var mi := node as MeshInstance3D
		if mi.mesh != null:
			for s in mi.mesh.get_surface_count():
				var mat := mi.get_active_material(s)
				if mat is BaseMaterial3D:
					var dup := mat.duplicate() as BaseMaterial3D
					dup.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
					mi.set_surface_override_material(s, dup)
	for c in node.get_children():
		_ensure_nearest_filter(c)
