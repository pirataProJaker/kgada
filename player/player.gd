extends CharacterBody3D
## Controlador de personaje normalizado (escala humana Battlefield / PSX):
##   - Posturas: caminar (4.2 m/s), esprintar Shift (6.8 m/s), agacharse Ctrl/C (2.3 m/s)
##   - Penalización por peso de arma, ADS (0.58x) y cojera por disparo en pierna (0.70x)
##   - Daño por caída real (calculado en Rust vía BallisticsManager)
##   - Hitboxes anatómicas (cabeza, pecho, abdomen, brazos, piernas) vía PlayerHitboxes
##   - Retroceso aditivo + *aim punch* (flinch) sin pelear con el ratón
##   - Ciclo completo de muerte (bloqueo, caída de cámara) y reaparición con spawn protection

signal player_died(attacker_id: int, weapon_id: String, zone: int)
signal player_respawned(spawn_pos: Vector3)

const WALK_SPEED := 4.2
const SPRINT_SPEED := 6.8
const CROUCH_SPEED := 2.3
const MOVE_SPEED := WALK_SPEED # alias de compatibilidad
const ADS_SPEED_MULT := 0.58
const LEG_SLOW_MULT := 0.70

const GRAVITY := 19.6
const JUMP_VELOCITY := 6.8
const JUMP_STAMINA_COST := 14.0
const SPRINT_STAMINA_DRAIN := 21.0

const STAND_CAPSULE_HEIGHT := 1.80
const CROUCH_CAPSULE_HEIGHT := 1.18
const STAND_EYE_Y := 1.60
const CROUCH_EYE_Y := 1.02
const DEATH_EYE_Y := 0.34
const CROUCH_LERP_SPEED := 12.0

const LOOK_PITCH_LIMIT := 1.42 # ~81 grados
const FALL_RECOVERY_Y := -35.0 # debajo del lecho del río (-6.8 m en mapas SectorForge)
const SYNC_HZ := 15.0
const STEP_HEIGHT := 0.45
const STEP_DOWN_DISTANCE := 0.65
const NOISE_DECAY_PER_SECOND := 1.8
const FLINCH_RECOVERY_SPEED := 13.0
const LADDER_CLIMB_SPEED := 3.0
const LADDER_MANTLE_SPEED := 4.6
const LADDER_MANTLE_REACH := 0.55

const PlayerHitboxesScript = preload("res://player/player_hitboxes.gd")
const ThirdPersonScript = preload("res://player/player_third_person.gd")
const ConsumableCtrlScript = preload("res://player/consumable_controller.gd")
const MobileAimAssistScript = preload("res://player/mobile_aim_assist.gd")

enum Posture {
	STAND = 0,
	CROUCH = 1,
	SPRINT = 2,
	AIR = 3,
}

@export var auto_respawn: bool = true
@export var show_third_person_body: bool = false # en remotos se activa automáticamente
@export var use_legacy_peer_sync: bool = true # desactivado en `sector_match` (snapshots autoritativos Rust)

@onready var head: Node3D = $Head
@onready var camera: Camera3D = $Head/Camera3D
@onready var stats: PlayerStats = $PlayerStats
@onready var body_collider: CollisionShape3D = $CollisionShape3D
@onready var weapon_controller: Node = get_node_or_null("WeaponController")

var hitboxes: PlayerHitboxesScript = null
var third_person: ThirdPersonScript = null
var consumable_controller: ConsumableCtrlScript = null
var mobile_aim_assist: MobileAimAssistScript = null

var _spawn_position: Vector3
var _was_jump_key_pressed := false
var _sync_accumulator := 0.0
var _noise_strength := 0.0
var _default_fov := 75.0

var _is_sprinting := false
var _is_crouching := false
var _manual_crouch_override := false
var _manual_sprint_override := false
var _peak_fall_speed := 0.0
var _ladder_zones := 0
var _ladder_top_y := 0.0
var _ladder_mantle_timer := 0.0

var _recoil_offset_deg := Vector2.ZERO
var _flinch_offset_deg := Vector2.ZERO
var _death_roll_deg := 0.0
var _respawn_timer := 0.0
var _fire_anim_timer := 0.0

# Estado compacto interpolado para jugadores remotos / dummies (Fase 2 Rust snapshots)
var _has_remote_state := false
var _remote_target_pos := Vector3.ZERO
var _remote_target_yaw := 0.0
var _remote_target_pitch := 0.0
var _remote_state: Dictionary = {}


func _ready() -> void:
	_spawn_position = global_position
	_default_fov = camera.fov
	if is_multiplayer_authority():
		camera.make_current()
	else:
		# Evita disparar clear_current(true) si otro nodo ya es la cámara activa (p. ej. LobbyOverviewCamera)
		camera.current = false
	add_to_group("players")

	# Duplicar cápsula para que agacharse no afecte a otros jugadores instanciados
	if body_collider != null and body_collider.shape is CapsuleShape3D:
		body_collider.shape = body_collider.shape.duplicate()

	# Hitboxes anatómicas en TODOS los jugadores (locales y remotos)
	hitboxes = PlayerHitboxesScript.new()
	hitboxes.name = "Hitboxes"
	add_child(hitboxes)
	hitboxes.setup(self)

	if stats != null:
		stats.died.connect(_on_stats_died)

	var bm := get_node_or_null("/root/BallisticsManager")
	var is_auth_server := _is_real_net_server()
	if bm != null:
		var peer_id := get_multiplayer_authority()
		bm.register_shooter_rid(peer_id, get_rid())
		for hr in hitboxes.get_all_rids():
			bm.register_shooter_rid(peer_id, hr)

	if not is_multiplayer_authority():
		# En servidor dedicado ENet headless omitimos el rig visual 3P para ahorrar RAM/CPU
		var skip_3p_visual := is_auth_server and DisplayServer.get_name() == "headless"
		if not skip_3p_visual:
			third_person = ThirdPersonScript.new()
			third_person.name = "ThirdPersonVisual"
			add_child(third_person)
			third_person.set_team_id(stats.team_id if stats != null else 0)
		return

	if show_third_person_body:
		third_person = ThirdPersonScript.new()
		third_person.name = "ThirdPersonVisual"
		add_child(third_person)
		third_person.set_team_id(stats.team_id if stats != null else 0)

	consumable_controller = ConsumableCtrlScript.new()
	consumable_controller.name = "ConsumableController"
	add_child(consumable_controller)

	mobile_aim_assist = MobileAimAssistScript.new()
	mobile_aim_assist.name = "MobileAimAssist"
	add_child(mobile_aim_assist)

	add_to_group("local_player")
	if InputManager.is_touch_mode:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	else:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	InputManager.look_input.connect(_apply_look)
	if InputManager.has_signal("input_mode_changed"):
		InputManager.input_mode_changed.connect(_on_input_mode_changed)


func _is_real_net_server() -> bool:
	return (
		multiplayer.has_multiplayer_peer()
		and multiplayer.multiplayer_peer != null
		and not (multiplayer.multiplayer_peer is OfflineMultiplayerPeer)
		and multiplayer.is_server()
	)


func _on_input_mode_changed(is_touch: bool) -> void:
	if not is_multiplayer_authority():
		return
	if is_touch:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	elif not get_tree().paused and (Chat == null or not Chat.is_open()):
		var hud := get_node_or_null("/root/Hud")
		var inv_open := hud != null and hud.has_method("is_inventory_open") and bool(hud.call("is_inventory_open"))
		if not inv_open:
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _exit_tree() -> void:
	if is_multiplayer_authority():
		if InputManager.look_input.is_connected(_apply_look):
			InputManager.look_input.disconnect(_apply_look)
		if InputManager.has_signal("input_mode_changed") and InputManager.input_mode_changed.is_connected(_on_input_mode_changed):
			InputManager.input_mode_changed.disconnect(_on_input_mode_changed)
	var bm := get_node_or_null("/root/BallisticsManager")
	if bm != null:
		bm.unregister_shooter(get_multiplayer_authority())


func _unhandled_input(event: InputEvent) -> void:
	if not is_multiplayer_authority():
		return

	if event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		return

	if event is InputEventMouseButton and event.pressed and Input.mouse_mode == Input.MOUSE_MODE_VISIBLE:
		if InputManager.is_touch_mode:
			return
		if Chat != null and Chat.is_open():
			return
		if not get_tree().paused:
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
		return

	if stats != null and stats.is_dead:
		if auto_respawn and event is InputEventKey and event.pressed and not event.echo and (event.keycode == KEY_SPACE or event.keycode == KEY_R):
			if _respawn_timer <= 0.0:
				respawn()
		return

	var mouse_delta := InputManager.get_mouse_look_delta(event)
	if mouse_delta != Vector2.ZERO:
		_apply_look(mouse_delta)


func _physics_process(delta: float) -> void:
	if not is_multiplayer_authority():
		if _is_real_net_server():
			if stats != null and not stats.is_dead:
				stats.tick(delta)
		_tick_remote_visual(delta)
		return

	if _fire_anim_timer > 0.0:
		_fire_anim_timer = maxf(_fire_anim_timer - delta, 0.0)

	# Recuperar flinch (aim punch)
	if _flinch_offset_deg.length_squared() > 0.0:
		_flinch_offset_deg *= exp(-FLINCH_RECOVERY_SPEED * delta)
		if _flinch_offset_deg.length_squared() < 0.0004:
			_flinch_offset_deg = Vector2.ZERO
		_sync_camera_angles()

	if stats.is_dead:
		_tick_dead_state(delta)
		return

	stats.tick(delta)
	if stats.is_dead:
		return

	var move_input := InputManager.get_movement_vector()
	var is_touch := InputManager.is_touch_mode
	var active_input := InputManager.is_gameplay_active()
	var captured := (not is_touch) and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED
	var is_aiming: bool = weapon_controller != null and weapon_controller.has_method("is_aiming") and weapon_controller.is_aiming()

	# Postura agachado (Ctrl/C en PC o botón agacharse en móvil)
	var want_crouch := _manual_crouch_override or (captured and (Input.is_physical_key_pressed(KEY_CTRL) or Input.is_physical_key_pressed(KEY_C))) or (is_touch and active_input and InputManager.touch_crouch_active)
	_update_crouch_state(want_crouch, delta)

	# Sprint (Shift en PC o auto-sprint al empujar joystick en móvil)
	var want_sprint := _manual_sprint_override or (captured and Input.is_physical_key_pressed(KEY_SHIFT)) or (is_touch and active_input and InputManager.touch_sprint_requested)
	var moving_forward := move_input.y < -0.15 or (move_input.length_squared() > 0.05 and _manual_sprint_override)
	if want_sprint and moving_forward and not _is_crouching and not is_aiming and not stats.is_leg_slowed() and stats.can_sprint():
		_is_sprinting = stats.consume_stamina(SPRINT_STAMINA_DRAIN * delta)
	else:
		_is_sprinting = false

	# Velocidad efectiva normalizada
	var target_speed := CROUCH_SPEED if _is_crouching else (SPRINT_SPEED if _is_sprinting else WALK_SPEED)
	if is_aiming:
		target_speed *= ADS_SPEED_MULT
	if stats.is_leg_slowed():
		target_speed *= LEG_SLOW_MULT
	if weapon_controller != null and weapon_controller.has_method("get_equipped_weapon"):
		var eq: WeaponConfig = weapon_controller.get_equipped_weapon()
		if eq != null:
			target_speed *= eq.movement_speed_mult

	# Ruido para IA
	_noise_strength = move_toward(_noise_strength, 0.0, NOISE_DECAY_PER_SECOND * delta)
	if move_input.length_squared() > 0.01:
		var step_noise := 0.20 if _is_crouching else (0.90 if _is_sprinting else 0.50)
		_noise_strength = maxf(_noise_strength, step_noise)

	var move_dir := Vector3.ZERO
	if move_input.length() > 0.0:
		move_dir = (transform.basis * Vector3(move_input.x, 0.0, move_input.y)).normalized()

	velocity.x = move_dir.x * target_speed
	velocity.z = move_dir.z * target_speed

	# Salto con costo de estamina (teclado PC o botón táctil)
	var jump_key_pressed := captured and Input.is_physical_key_pressed(KEY_SPACE)
	var jump_just_pressed := (jump_key_pressed and not _was_jump_key_pressed) or (is_touch and active_input and InputManager.consume_touch_jump_just_pressed())
	_was_jump_key_pressed = jump_key_pressed

	var was_on_floor := is_on_floor()
	if was_on_floor:
		if _peak_fall_speed > 0.0:
			_resolve_landing_fall_damage(_peak_fall_speed)
			_peak_fall_speed = 0.0
			if stats.is_dead:
				return
		velocity.y = 0.0
		if jump_just_pressed and not _is_crouching and stats.stamina >= JUMP_STAMINA_COST * 0.5:
			stats.consume_stamina(JUMP_STAMINA_COST)
			velocity.y = JUMP_VELOCITY
			_noise_strength = maxf(_noise_strength, 0.65)
	else:
		velocity.y -= GRAVITY * delta
		if velocity.y < 0.0:
			_peak_fall_speed = maxf(_peak_fall_speed, -velocity.y)

	# Escaleras de mano (zonas LadderZone): W sube, S baja, remate automático al llegar arriba
	if _ladder_mantle_timer > 0.0:
		_ladder_mantle_timer = maxf(_ladder_mantle_timer - delta, 0.0)
	elif _ladder_zones > 0:
		_apply_ladder_climb(move_input)

	var desired_horizontal_motion := Vector3(velocity.x, 0.0, velocity.z) * delta
	if not _can_enter_position(global_position + desired_horizontal_motion):
		velocity.x = 0.0
		velocity.z = 0.0
		desired_horizontal_motion = Vector3.ZERO
	if was_on_floor and velocity.y <= 0.0 and desired_horizontal_motion.length_squared() > 0.000001:
		_step_and_move(desired_horizontal_motion)
	else:
		move_and_slide()

	if global_position.y < FALL_RECOVERY_Y:
		_recover_from_fall()

	if use_legacy_peer_sync and multiplayer.has_multiplayer_peer():
		_sync_accumulator += delta
		if _sync_accumulator >= 1.0 / SYNC_HZ:
			_sync_accumulator = 0.0
			var st := get_network_state()
			var flags := (1 if bool(st["is_aiming"]) else 0) | (2 if bool(st["is_firing"]) else 0) | (4 if bool(st["is_reloading"]) else 0) | (8 if bool(st["is_dead"]) else 0)
			_sync_compact_state.rpc(
				st["pos"], float(st["yaw"]), float(st["pitch"]),
				st["vel"], int(st["posture"]), str(st["weapon_id"]), flags, int(st["team_id"])
			)


func _tick_dead_state(delta: float) -> void:
	velocity.x = move_toward(velocity.x, 0.0, 12.0 * delta)
	velocity.z = move_toward(velocity.z, 0.0, 12.0 * delta)
	if not is_on_floor():
		velocity.y -= GRAVITY * delta
	move_and_slide()

	var t := clampf(1.0 - exp(-6.5 * delta), 0.0, 1.0)
	head.position.y = lerpf(head.position.y, DEATH_EYE_Y, t)
	_death_roll_deg = lerpf(_death_roll_deg, 56.0, t)
	_sync_camera_angles()

	if _respawn_timer > 0.0:
		_respawn_timer = maxf(_respawn_timer - delta, 0.0)
		if _respawn_timer <= 0.0 and auto_respawn:
			respawn()
	elif auto_respawn and InputManager.is_touch_mode and InputManager.consume_touch_respawn_just_pressed():
		respawn()


func ladder_enter(top_y: float = 0.0) -> void:
	_ladder_zones += 1
	_ladder_top_y = top_y


func ladder_exit() -> void:
	_ladder_zones = maxi(_ladder_zones - 1, 0)


func is_on_ladder() -> bool:
	return _ladder_zones > 0


func _apply_ladder_climb(move_input: Vector2) -> void:
	var wants_up := move_input.y < -0.15
	var wants_down := move_input.y > 0.15
	if wants_up:
		if global_position.y >= _ladder_top_y - LADDER_MANTLE_REACH:
			# Remate: salto corto hacia arriba para pasar el borde de la plataforma/azotea
			velocity.y = LADDER_MANTLE_SPEED
			_ladder_mantle_timer = 0.55
		else:
			velocity.y = LADDER_CLIMB_SPEED
			velocity.x = 0.0
			velocity.z = 0.0
		_noise_strength = maxf(_noise_strength, 0.35)
	elif wants_down and not is_on_floor():
		velocity.y = -LADDER_CLIMB_SPEED
		velocity.x = 0.0
		velocity.z = 0.0
	elif not is_on_floor():
		velocity = Vector3.ZERO
	_peak_fall_speed = 0.0


func _update_crouch_state(want_crouch: bool, delta: float) -> void:
	var target_crouch := want_crouch
	if not want_crouch and _is_crouching:
		# Verificar si hay techo antes de ponerse de pie
		var delta_h := STAND_CAPSULE_HEIGHT - CROUCH_CAPSULE_HEIGHT
		if test_move(global_transform, Vector3.UP * delta_h):
			target_crouch = true

	if target_crouch != _is_crouching:
		_is_crouching = target_crouch
		if body_collider != null and body_collider.shape is CapsuleShape3D:
			var cap := body_collider.shape as CapsuleShape3D
			var h := CROUCH_CAPSULE_HEIGHT if _is_crouching else STAND_CAPSULE_HEIGHT
			cap.height = h
			body_collider.position.y = h * 0.5
		if hitboxes != null:
			hitboxes.set_crouched(_is_crouching)

	var eye_y := CROUCH_EYE_Y if _is_crouching else STAND_EYE_Y
	head.position.y = lerpf(head.position.y, eye_y, clampf(1.0 - exp(-CROUCH_LERP_SPEED * delta), 0.0, 1.0))


func _resolve_landing_fall_damage(impact_speed: float) -> void:
	var dmg := 0.0
	var bm := get_node_or_null("/root/BallisticsManager")
	if bm != null and bm.has_method("compute_fall_damage"):
		dmg = float(bm.compute_fall_damage(impact_speed))
	elif impact_speed > 12.5:
		var n := (impact_speed - 12.5) / (26.5 - 12.5)
		dmg = minf(pow(n, 1.65) * 100.0, 250.0)
	if dmg >= 1.0:
		# En cliente multijugador el servidor aplica el daño por caída de forma autoritativa
		var is_net_client := multiplayer.has_multiplayer_peer() and not multiplayer.is_server()
		if not is_net_client:
			stats.take_damage(dmg, 0, "fall", PlayerStats.HitZone.LEG)
			if dmg >= 18.0 and not stats.is_dead:
				stats.leg_slow_timer = maxf(stats.leg_slow_timer, 1.4)
		apply_aim_punch(clampf(dmg * 0.08, 0.8, 5.0))
		_noise_strength = maxf(_noise_strength, 0.95)


func _on_stats_died(attacker_id: int, weapon_id: String, zone: int) -> void:
	_is_sprinting = false
	_respawn_timer = stats.respawn_delay
	if hitboxes != null:
		hitboxes.set_enabled(false)
	if weapon_controller != null and weapon_controller.has_method("on_owner_died"):
		weapon_controller.on_owner_died()
	if third_person != null:
		third_person.set_dead(true)
	player_died.emit(attacker_id, weapon_id, zone)


func set_spawn_position(pos: Vector3) -> void:
	_spawn_position = pos


func respawn(target_pos: Vector3 = Vector3.INF) -> void:
	var pos := _spawn_position if not target_pos.is_finite() else target_pos
	global_position = pos
	velocity = Vector3.ZERO
	_peak_fall_speed = 0.0
	_is_sprinting = false
	_is_crouching = false
	_manual_crouch_override = false
	if third_person != null:
		third_person.set_dead(false)
	_manual_sprint_override = false
	_recoil_offset_deg = Vector2.ZERO
	_flinch_offset_deg = Vector2.ZERO
	_death_roll_deg = 0.0
	_respawn_timer = 0.0
	head.position.y = STAND_EYE_Y
	head.rotation.x = 0.0
	if body_collider != null and body_collider.shape is CapsuleShape3D:
		(body_collider.shape as CapsuleShape3D).height = STAND_CAPSULE_HEIGHT
		body_collider.position.y = STAND_CAPSULE_HEIGHT * 0.5
	if hitboxes != null:
		hitboxes.set_crouched(false)
		hitboxes.set_enabled(true)
	if stats != null:
		stats.reset_full(true)
	if weapon_controller != null and weapon_controller.has_method("on_owner_respawned"):
		weapon_controller.on_owner_respawned()
	_sync_camera_angles()
	player_respawned.emit(pos)


func is_dead() -> bool:
	return stats != null and stats.is_dead


func get_respawn_time_left() -> float:
	return _respawn_timer


func is_sprinting() -> bool:
	return _is_sprinting


func is_crouching() -> bool:
	return _is_crouching


func set_crouching_override(enabled: bool) -> void:
	_manual_crouch_override = enabled
	_update_crouch_state(enabled, 1.0)


func set_sprinting_override(enabled: bool) -> void:
	_manual_sprint_override = enabled


func interrupt_sprint() -> void:
	_is_sprinting = false


func get_team_id() -> int:
	return stats.team_id if stats != null else 0


func set_team_id(tid: int) -> void:
	if stats != null:
		stats.team_id = tid


func emit_noise(strength: float) -> void:
	if is_multiplayer_authority():
		_noise_strength = maxf(_noise_strength, clampf(strength, 0.0, 1.0))


func get_noise_strength() -> float:
	return _noise_strength


func _can_enter_position(target_position: Vector3) -> bool:
	var chunk_manager := get_parent().get_node_or_null("ChunkManager") if get_parent() else null
	if chunk_manager == null or not chunk_manager.has_method("is_position_ready"):
		return true
	return chunk_manager.is_position_ready(target_position)


func _recover_from_fall() -> void:
	global_position = _spawn_position
	velocity = Vector3.ZERO
	_peak_fall_speed = 0.0


func _step_and_move(desired_horizontal_motion: Vector3) -> void:
	var ground_transform := global_transform
	if not test_move(ground_transform, desired_horizontal_motion):
		move_and_slide()
		return
	if test_move(ground_transform, Vector3.UP * STEP_HEIGHT):
		move_and_slide()
		return
	var raised_transform := ground_transform.translated(Vector3.UP * STEP_HEIGHT)
	if test_move(raised_transform, desired_horizontal_motion):
		move_and_slide()
		return
	global_transform = raised_transform.translated(desired_horizontal_motion)
	var landing_collision := move_and_collide(Vector3.DOWN * (STEP_HEIGHT + STEP_DOWN_DISTANCE))
	if landing_collision == null or landing_collision.get_normal().dot(Vector3.UP) < 0.5:
		global_transform = ground_transform
		move_and_slide()
		return
	velocity.y = 0.0


func _apply_look(delta: Vector2) -> void:
	if stats != null and stats.is_dead:
		return
	rotate_y(-delta.x)
	head.rotate_x(-delta.y)
	head.rotation.x = clamp(head.rotation.x, -LOOK_PITCH_LIMIT, LOOK_PITCH_LIMIT)


func apply_recoil_offset(recoil_deg: Vector2) -> void:
	_recoil_offset_deg = Vector2(clampf(recoil_deg.x, -6.0, 22.0), clampf(recoil_deg.y, -10.0, 10.0))
	_sync_camera_angles()


func apply_aim_punch(strength_deg: float) -> void:
	if strength_deg <= 0.0:
		return
	var side := -1.0 if (randi() % 2 == 0) else 1.0
	_flinch_offset_deg.x = clampf(_flinch_offset_deg.x + strength_deg, -8.0, 10.0)
	_flinch_offset_deg.y = clampf(_flinch_offset_deg.y + side * strength_deg * 0.45, -8.0, 8.0)
	_sync_camera_angles()


func _sync_camera_angles() -> void:
	if camera == null:
		return
	camera.rotation_degrees = Vector3(
		_recoil_offset_deg.x + _flinch_offset_deg.x,
		_recoil_offset_deg.y + _flinch_offset_deg.y,
		_death_roll_deg
	)


func update_camera_fov(target_fov: float, delta: float, speed: float = 12.0) -> void:
	if camera == null:
		return
	camera.fov = lerpf(camera.fov, target_fov, clampf(1.0 - exp(-speed * delta), 0.0, 1.0))


func get_default_fov() -> float:
	return _default_fov


func get_move_speed_ratio() -> float:
	return Vector2(velocity.x, velocity.z).length() / WALK_SPEED


## Daño directo a salud (mantiene compatibilidad con pruebas y daño ambiental).
func take_damage(amount: float) -> void:
	if stats != null:
		stats.take_damage(amount)


## Entrada completa del sistema balístico (zona anatómica + armadura + aim punch).
func apply_ballistic_hit_zoned(
	raw_damage: float,
	zone: int,
	headshot_mult: float,
	penetration: float,
	hit_pos: Vector3,
	_hit_normal: Vector3,
	attacker_peer_id: int,
	weapon_id: String = ""
) -> Dictionary:
	if stats == null:
		return {"applied": false}
	var res := stats.apply_combat_damage(raw_damage, zone, headshot_mult, penetration, attacker_peer_id, weapon_id, hit_pos)
	if bool(res.get("applied", false)) and not bool(res.get("is_lethal", false)):
		apply_aim_punch(float(res.get("aim_punch_deg", 0.0)))
	return res


## Compatibilidad con llamadas balísticas de 5 parámetros.
func apply_ballistic_hit(amount: float, hit_pos: Vector3, hit_normal: Vector3, attacker_peer_id: int, is_headshot: bool) -> void:
	var zone := PlayerStats.HitZone.HEAD if is_headshot else PlayerStats.HitZone.CHEST
	apply_ballistic_hit_zoned(amount, zone, 1.0, 0.4, hit_pos, hit_normal, attacker_peer_id, "")


func notify_weapon_fired() -> void:
	_fire_anim_timer = 0.18


func get_posture() -> int:
	if not is_on_floor() and velocity.length_squared() > 0.01:
		return Posture.AIR
	if _is_crouching:
		return Posture.CROUCH
	if _is_sprinting:
		return Posture.SPRINT
	return Posture.STAND


## Empaqueta el estado mínimo compacto del jugador listo para snapshots binarios (Fase 2 Rust).
func get_network_state() -> Dictionary:
	var wid := ""
	var aiming := false
	var reloading := false
	if weapon_controller != null:
		var eq = weapon_controller.call("get_equipped_weapon") if weapon_controller.has_method("get_equipped_weapon") else null
		if eq is ObjectDefinition:
			wid = (eq as ObjectDefinition).id
		if weapon_controller.has_method("is_aiming"):
			aiming = bool(weapon_controller.call("is_aiming"))
		if weapon_controller.has_method("is_reloading"):
			reloading = bool(weapon_controller.call("is_reloading"))
	return {
		"peer_id": get_multiplayer_authority(),
		"pos": global_position,
		"yaw": rotation.y,
		"pitch": head.rotation.x if head != null else 0.0,
		"vel": velocity,
		"posture": get_posture(),
		"weapon_id": wid,
		"is_aiming": aiming,
		"is_firing": _fire_anim_timer > 0.0,
		"is_reloading": reloading,
		"is_dead": stats.is_dead if stats != null else false,
		"is_bleeding": stats.is_bleeding() if stats != null else false,
		"is_leg_slowed": stats.is_leg_slowed() if stats != null else false,
		"has_spawn_prot": stats.has_spawn_protection() if stats != null else false,
		"team_id": stats.team_id if stats != null else 0,
		"hp": stats.health if stats != null else 100.0,
		"armor": stats.armor if stats != null else 0.0,
		"helmet": stats.helmet if stats != null else 0.0,
	}


## Fuerza la sincronización inmediata de cuerpo + hitboxes anatómicas en PhysicsServer3D.
func force_sync_hitboxes_to_physics() -> void:
	force_update_transform()
	PhysicsServer3D.body_set_state(get_rid(), PhysicsServer3D.BODY_STATE_TRANSFORM, global_transform)
	if hitboxes != null:
		hitboxes.sync_physics_transforms()


## Aplica un snapshot compacto de red (usado por RPCs, snapshots Rust y dummies 3P).
func apply_network_state(state: Dictionary, immediate: bool = false) -> void:
	_remote_state = state.duplicate()
	var pos_v = state.get("pos", global_position)
	_remote_target_pos = pos_v if pos_v is Vector3 else global_position
	_remote_target_yaw = float(state.get("yaw", rotation.y))
	_remote_target_pitch = float(state.get("pitch", 0.0))
	_has_remote_state = true

	var posture := int(state.get("posture", Posture.STAND))
	var dead := bool(state.get("is_dead", false))
	var crouched := (posture == Posture.CROUCH) and not dead
	if crouched != _is_crouching:
		_is_crouching = crouched
		if body_collider != null and body_collider.shape is CapsuleShape3D:
			var cap := body_collider.shape as CapsuleShape3D
			var h := CROUCH_CAPSULE_HEIGHT if _is_crouching else STAND_CAPSULE_HEIGHT
			cap.height = h
			body_collider.position.y = h * 0.5
		if hitboxes != null:
			hitboxes.set_crouched(_is_crouching)
	if hitboxes != null:
		hitboxes.set_enabled(not dead)

	if state.has("team_id") and stats != null:
		var tid := int(state["team_id"])
		if stats.team_id != tid:
			set_team_id(tid)

	if immediate:
		global_position = _remote_target_pos
		rotation.y = _remote_target_yaw
		if head != null:
			head.rotation.x = _remote_target_pitch
	if third_person != null:
		third_person.update_from_state(_remote_state, 0.016)


func _tick_remote_visual(delta: float) -> void:
	if _has_remote_state:
		var k := clampf(1.0 - exp(-14.0 * delta), 0.0, 1.0)
		global_position = global_position.lerp(_remote_target_pos, k)
		rotation.y = lerp_angle(rotation.y, _remote_target_yaw, k)
		if head != null:
			head.rotation.x = lerpf(head.rotation.x, _remote_target_pitch, k)
		if stats != null and stats.is_dead:
			_remote_state["is_dead"] = true
	if third_person != null:
		var st := _remote_state if _has_remote_state else {
			"weapon_id": third_person.equipped_weapon_id,
			"vel": Vector3.ZERO,
			"posture": Posture.CROUCH if _is_crouching else Posture.STAND,
			"is_aiming": false,
			"is_firing": false,
			"is_reloading": false,
			"is_dead": stats.is_dead if stats != null else false,
			"team_id": stats.team_id if stats != null else 0,
			"pitch": head.rotation.x if head != null else 0.0,
		}
		third_person.update_from_state(st, delta)


@rpc("authority", "call_remote", "unreliable_ordered")
func _sync_compact_state(
	pos: Vector3,
	yaw: float,
	pitch: float,
	vel: Vector3,
	posture: int,
	weapon_id: String,
	flags: int,
	team_id: int
) -> void:
	if not use_legacy_peer_sync:
		return
	apply_network_state({
		"pos": pos,
		"yaw": yaw,
		"pitch": pitch,
		"vel": vel,
		"posture": posture,
		"weapon_id": weapon_id,
		"is_aiming": (flags & 1) != 0,
		"is_firing": (flags & 2) != 0,
		"is_reloading": (flags & 4) != 0,
		"is_dead": (flags & 8) != 0,
		"team_id": team_id,
	}, false)


@rpc("authority", "call_remote", "unreliable_ordered")
func _sync_transform(pos: Vector3, y_rotation: float, head_x_rotation: float) -> void:
	if not use_legacy_peer_sync:
		return
	apply_network_state({
		"pos": pos,
		"yaw": y_rotation,
		"pitch": head_x_rotation,
	}, false)
