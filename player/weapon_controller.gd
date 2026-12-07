extends Node
class_name WeaponController
## Controlador de armas equipables para el jugador en primera persona.
## Conectado a `BallisticsManager` (`rust_core::BallisticsEngine`):
##   - Munición real: cargador + reserva compartida por calibre (`9x19`, `5.56x45`, `7.62x51`, etc.)
##   - Recarga táctica (con bala en cargador) vs recarga en seco (`reload_empty_duration`)
##   - Disparo en seco (`dry_fire`) al quedarse en `0 / 0`
##   - Selector de modo de tiro (`B`) en armas con `select_fire` (`AUTO` / `SEMI`)
##   - Apuntado ADS (clic derecho), bono de precisión/retroceso al agacharse
##   - Interrupción de sprint y cancelación de protección de spawn al disparar
##   - Bloqueo limpio al morir y recarga completa al reaparecer

signal ammo_changed(in_clip: int, reserve: int, caliber: String)
signal fire_mode_changed(is_auto: bool)
signal dry_fire(weapon_id: String)
signal reload_started(duration: float, is_empty: bool)
signal reload_finished(in_clip: int, reserve: int)

const MUZZLE_FLASH_DURATION := 0.055
const DRY_FIRE_COOLDOWN := 0.25
const MAX_RECOIL_PITCH_DEG := 18.0
const MAX_RECOIL_YAW_DEG := 8.0
const CROUCH_SPREAD_MULT := 0.68
const CROUCH_RECOIL_MULT := 0.75

var _player: Node3D = null
var _inventory: Inventory = null
var _arms: FirstPersonArms = null

var _equipped_weapon: WeaponConfig = null
var _cooldown := 0.0
var _is_reloading := false
var _reload_timer := 0.0
var _reload_total := 1.0
var _is_aiming := false
var _manual_aim_override := false

var _ammo_by_id: Dictionary = {}        # weapon_id (String) -> int (balas en cargador)
var _reserve_by_caliber: Dictionary = {} # ammo_caliber (String) -> int (reserva compartida)
var _max_reserve_by_caliber: Dictionary = {} # ammo_caliber -> int
var _fire_mode_auto_by_id: Dictionary = {}   # weapon_id -> bool

var _recoil_deg := Vector2.ZERO
var _bloom_deg := 0.0

var _flash_light: OmniLight3D = null
var _flash_timer := 0.0


func _ready() -> void:
	_player = get_parent()
	if not _player.is_multiplayer_authority():
		set_process(false)
		set_process_unhandled_input(false)
		return
	add_to_group("local_weapon_controller")
	_inventory = _player.get_node("Inventory")
	_arms = _player.get_node_or_null("Head/Camera3D/FirstPersonArms") as FirstPersonArms

	var bm := _get_ballistics()
	if bm != null and _player is CollisionObject3D:
		bm.register_shooter_rid(_player.get_multiplayer_authority(), (_player as CollisionObject3D).get_rid())

	_flash_light = OmniLight3D.new()
	_flash_light.light_color = Color(1.0, 0.78, 0.42)
	_flash_light.light_energy = 2.8
	_flash_light.omni_range = 4.5
	_flash_light.visible = false
	var cam: Camera3D = _player.get_node_or_null("Head/Camera3D") as Camera3D
	if cam != null:
		cam.add_child(_flash_light)
		_flash_light.position = Vector3(0.32, -0.14, -0.85)


func _process(delta: float) -> void:
	_cooldown = maxf(_cooldown - delta, 0.0)

	if _flash_timer > 0.0:
		_flash_timer -= delta
		if _flash_timer <= 0.0 and _flash_light != null:
			_flash_light.visible = false

	# Bloquear acciones si el jugador está muerto
	if _is_owner_dead():
		if _is_aiming:
			_is_aiming = false
			if _arms != null:
				_arms.set_aiming(false)
		return

	if _inventory == null:
		return
	var selected := _inventory.get_selected_definition()
	var weapon := selected as WeaponConfig
	if weapon != _equipped_weapon:
		_on_equipped_changed(weapon)

	var im := get_node_or_null("/root/InputManager")
	var is_touch := im != null and bool(im.is_touch_mode)
	var active_touch := is_touch and bool(im.call("is_gameplay_active"))
	var rmb_held := (not is_touch) and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED and Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT)
	var touch_ads := active_touch and (bool(im.touch_ads_active) or bool(im.touch_ads_fire_held))
	_is_aiming = _equipped_weapon != null and not _is_reloading and (rmb_held or touch_ads or _manual_aim_override)
	if _arms != null:
		_arms.set_aiming(_is_aiming)

	if _player != null and _player.has_method("update_camera_fov"):
		var base_fov: float = _player.get_default_fov() if _player.has_method("get_default_fov") else 75.0
		var target_fov: float = _equipped_weapon.ads_fov if (_is_aiming and _equipped_weapon != null) else base_fov
		_player.update_camera_fov(target_fov, delta, 12.0)

	var bm := _get_ballistics()
	var rec_speed := _equipped_weapon.recoil_recovery_speed if _equipped_weapon != null else 10.0
	var bloom_decay := _equipped_weapon.bloom_decay_per_sec if _equipped_weapon != null else 6.0
	if _recoil_deg.length_squared() > 0.0:
		_recoil_deg = bm.step_recoil(_recoil_deg, rec_speed, delta) if bm != null else (_recoil_deg * exp(-rec_speed * delta))
		if _player != null and _player.has_method("apply_recoil_offset"):
			_player.apply_recoil_offset(_recoil_deg)
	if _bloom_deg > 0.0:
		_bloom_deg = bm.step_bloom(_bloom_deg, bloom_decay, delta) if bm != null else maxf(_bloom_deg - bloom_decay * delta, 0.0)

	if active_touch and _equipped_weapon != null:
		if bool(im.call("consume_touch_fire_mode_just_pressed")):
			toggle_fire_mode()
		if bool(im.call("consume_touch_reload_just_pressed")):
			_try_reload()

	if _is_reloading:
		_reload_timer -= delta
		if _reload_timer <= 0.0:
			_finish_reload()
	elif _equipped_weapon != null:
		var pc_auto := (not is_touch) and is_auto_mode() \
			and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED \
			and Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT)
		var touch_tap := active_touch and bool(im.call("consume_touch_fire_just_pressed"))
		var touch_auto := active_touch and is_auto_mode() and bool(im.touch_fire_held)
		if pc_auto or touch_tap or touch_auto:
			_try_fire()
		elif active_touch and get_ammo() <= 0 and get_reserve_ammo() > 0:
			var sm := get_node_or_null("/root/SettingsManager")
			if sm == null or bool(sm.call("get_mobile_setting", "auto_reload", true)):
				_try_reload()


func _unhandled_input(event: InputEvent) -> void:
	if _equipped_weapon == null or _is_owner_dead() or Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
		return

	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		get_viewport().set_input_as_handled()
		_try_fire()
	elif event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_R:
			get_viewport().set_input_as_handled()
			_try_reload()
		elif event.keycode == KEY_B:
			if toggle_fire_mode():
				get_viewport().set_input_as_handled()


func _on_equipped_changed(new_weapon: WeaponConfig) -> void:
	var was_reloading := _is_reloading
	_is_reloading = false
	_reload_timer = 0.0
	if was_reloading and multiplayer.has_multiplayer_peer() and not multiplayer.is_server():
		var match_n := get_tree().get_first_node_in_group("sector_match")
		if match_n != null and match_n.has_method("send_reload_cancel_to_server"):
			match_n.call("send_reload_cancel_to_server")
	_cooldown = 0.0
	_bloom_deg = 0.0
	_is_aiming = false
	_manual_aim_override = false
	_equipped_weapon = new_weapon

	if new_weapon == null:
		if _arms != null:
			_arms.unequip_weapon()
		ammo_changed.emit(0, 0, "")
		return

	_ensure_weapon_ammo_initialized(new_weapon)
	if not _fire_mode_auto_by_id.has(new_weapon.id):
		_fire_mode_auto_by_id[new_weapon.id] = new_weapon.is_automatic

	if _arms != null:
		var loader := get_node_or_null("/root/ContentLoader")
		var model: Node3D = loader.load_model_for_definition(new_weapon) if loader != null else null
		_arms.equip_weapon(new_weapon, model)

	ammo_changed.emit(get_ammo(), get_reserve_ammo(), new_weapon.ammo_caliber)
	fire_mode_changed.emit(is_auto_mode())


func _ensure_weapon_ammo_initialized(w: WeaponConfig) -> void:
	if not _ammo_by_id.has(w.id):
		_ammo_by_id[w.id] = w.clip_size
	var cal := w.ammo_caliber
	var cur_max := int(_max_reserve_by_caliber.get(cal, 0))
	_max_reserve_by_caliber[cal] = maxi(cur_max, w.max_reserve_ammo)
	if not _reserve_by_caliber.has(cal):
		var start_res := mini(w.clip_size * w.starting_reserve_mags, int(_max_reserve_by_caliber[cal]))
		_reserve_by_caliber[cal] = start_res


func get_ammo() -> int:
	if _equipped_weapon == null:
		return 0
	return int(_ammo_by_id.get(_equipped_weapon.id, _equipped_weapon.clip_size))


func get_reserve_ammo() -> int:
	if _equipped_weapon == null:
		return 0
	return int(_reserve_by_caliber.get(_equipped_weapon.ammo_caliber, 0))


func get_caliber_reserve(caliber: String) -> int:
	return int(_reserve_by_caliber.get(caliber, 0))


func get_caliber() -> String:
	return _equipped_weapon.ammo_caliber if _equipped_weapon != null else ""


## Añade munición de un calibre a la reserva respetando el tope máximo. Devuelve balas añadidas.
func add_ammo(caliber: String, amount: int) -> int:
	if amount <= 0 or caliber.is_empty():
		return 0
	var cur := int(_reserve_by_caliber.get(caliber, 0))
	var cap := int(_max_reserve_by_caliber.get(caliber, 240))
	var next := mini(cur + amount, cap)
	var added := next - cur
	_reserve_by_caliber[caliber] = next
	if _equipped_weapon != null and _equipped_weapon.ammo_caliber == caliber:
		ammo_changed.emit(get_ammo(), get_reserve_ammo(), caliber)
	return added


## Fija directamente la reserva de un calibre (útil para pruebas o carga de inventario).
func set_caliber_reserve(caliber: String, amount: int) -> void:
	_reserve_by_caliber[caliber] = maxi(amount, 0)
	if _equipped_weapon != null and _equipped_weapon.ammo_caliber == caliber:
		ammo_changed.emit(get_ammo(), get_reserve_ammo(), caliber)


## Aplica munición/reserva autoritativa recibida desde el servidor dedicado.
func sync_authoritative_ammo(weapon_id: String, in_clip: int, caliber: String, reserve: int) -> void:
	if not weapon_id.is_empty() and in_clip >= 0:
		_ammo_by_id[weapon_id] = in_clip
	if not caliber.is_empty() and reserve >= 0:
		_reserve_by_caliber[caliber] = reserve
	if _equipped_weapon != null and (_equipped_weapon.id == weapon_id or _equipped_weapon.ammo_caliber == caliber):
		ammo_changed.emit(get_ammo(), get_reserve_ammo(), _equipped_weapon.ammo_caliber)


## Restaura cargadores y reservas iniciales (ej. al reaparecer).
func refill_all_ammo() -> void:
	_ammo_by_id.clear()
	_reserve_by_caliber.clear()
	if _equipped_weapon != null:
		_ensure_weapon_ammo_initialized(_equipped_weapon)
		ammo_changed.emit(get_ammo(), get_reserve_ammo(), _equipped_weapon.ammo_caliber)


func is_auto_mode() -> bool:
	if _equipped_weapon == null:
		return false
	return bool(_fire_mode_auto_by_id.get(_equipped_weapon.id, _equipped_weapon.is_automatic))


func toggle_fire_mode() -> bool:
	if _equipped_weapon == null or not _equipped_weapon.select_fire:
		return false
	var next := not is_auto_mode()
	_fire_mode_auto_by_id[_equipped_weapon.id] = next
	fire_mode_changed.emit(next)
	return true


func get_equipped_weapon() -> WeaponConfig:
	return _equipped_weapon


func is_aiming() -> bool:
	return _is_aiming


func is_reloading() -> bool:
	return _is_reloading


func get_reload_progress() -> float:
	if not _is_reloading or _reload_total <= 0.0:
		return 0.0
	return clampf(1.0 - (_reload_timer / _reload_total), 0.0, 1.0)


func set_aiming(enabled: bool) -> void:
	_manual_aim_override = enabled
	_is_aiming = enabled and _equipped_weapon != null and not _is_reloading and not _is_owner_dead()
	if _arms != null:
		_arms.set_aiming(_is_aiming)


func get_recoil_deg() -> Vector2:
	return _recoil_deg


func get_bloom_deg() -> float:
	return _bloom_deg


func get_current_spread_deg() -> float:
	if _equipped_weapon == null:
		return 0.0
	var move_ratio: float = _player.get_move_speed_ratio() if (_player != null and _player.has_method("get_move_speed_ratio")) else 0.0
	var bm := _get_ballistics()
	var sp: float = bm.compute_spread_deg(_equipped_weapon, _is_aiming, move_ratio, _bloom_deg) if bm != null else (_equipped_weapon.ads_spread_deg if _is_aiming else _equipped_weapon.hip_spread_deg)
	if _player != null and _player.has_method("is_crouching") and _player.is_crouching():
		sp *= CROUCH_SPREAD_MULT
	return maxf(sp, 0.02)


func on_owner_died() -> void:
	_is_reloading = false
	_reload_timer = 0.0
	_is_aiming = false
	_manual_aim_override = false
	_recoil_deg = Vector2.ZERO
	_bloom_deg = 0.0
	if _flash_light != null:
		_flash_light.visible = false
	if _arms != null:
		_arms.set_aiming(false)


func on_owner_respawned() -> void:
	_cooldown = 0.0
	_is_reloading = false
	_recoil_deg = Vector2.ZERO
	_bloom_deg = 0.0
	refill_all_ammo()


## Disparo externo invocado por `MobileAimAssist` (auto-fire inteligente).
func trigger_external_fire() -> void:
	_try_fire()


func _try_fire() -> void:
	if _equipped_weapon == null or _is_reloading or _cooldown > 0.0 or _is_owner_dead():
		return

	var ammo := get_ammo()
	if ammo <= 0:
		if get_reserve_ammo() > 0:
			_try_reload()
		else:
			_cooldown = DRY_FIRE_COOLDOWN
			dry_fire.emit(_equipped_weapon.id)
		return

	# Disparar interrumpe el sprint y cancela la protección de respawn
	if _player.has_method("interrupt_sprint"):
		_player.interrupt_sprint()
	var st: PlayerStats = _player.get_node_or_null("PlayerStats") as PlayerStats
	if st != null and st.has_spawn_protection():
		st.cancel_spawn_protection()

	_ammo_by_id[_equipped_weapon.id] = ammo - 1
	_cooldown = _equipped_weapon.fire_cooldown
	ammo_changed.emit(ammo - 1, get_reserve_ammo(), _equipped_weapon.ammo_caliber)

	if _player.has_method("emit_noise"):
		_player.emit_noise(_equipped_weapon.noise_level)
	if _player.has_method("notify_weapon_fired"):
		_player.notify_weapon_fired()

	if _arms != null:
		_arms.play_weapon_fire(_equipped_weapon.weapon_type)

	if _flash_light != null:
		_flash_light.light_energy = 0.55 if _equipped_weapon.is_suppressed else 2.8
		_flash_light.omni_range = 1.8 if _equipped_weapon.is_suppressed else 4.5
		_flash_light.visible = true
		_flash_timer = MUZZLE_FLASH_DURATION * (0.6 if _equipped_weapon.is_suppressed else 1.0)

	_spawn_ballistic_shot(_equipped_weapon)
	_apply_shot_recoil_and_bloom(_equipped_weapon)
	var im_h := get_node_or_null("/root/InputManager")
	if im_h != null and bool(im_h.is_touch_mode):
		im_h.call("trigger_haptic", 14, 0.35)


func _try_reload() -> void:
	if _equipped_weapon == null or _is_reloading or _is_owner_dead():
		return
	var ammo := get_ammo()
	if ammo >= _equipped_weapon.clip_size:
		return
	if get_reserve_ammo() <= 0:
		dry_fire.emit(_equipped_weapon.id)
		return

	var is_empty := (ammo == 0)
	_is_reloading = true
	_is_aiming = false
	_reload_total = _equipped_weapon.reload_empty_duration if is_empty else _equipped_weapon.reload_duration
	_reload_timer = _reload_total
	if _arms != null:
		_arms.set_aiming(false)
		_arms.play_weapon_reload(_equipped_weapon.weapon_type)
	reload_started.emit(_reload_total, is_empty)
	if multiplayer.has_multiplayer_peer() and not multiplayer.is_server():
		var match_n := get_tree().get_first_node_in_group("sector_match")
		if match_n != null and match_n.has_method("send_reload_begin_to_server"):
			match_n.call("send_reload_begin_to_server", _equipped_weapon.id)


func _finish_reload() -> void:
	_is_reloading = false
	_reload_timer = 0.0
	if _equipped_weapon == null:
		return
	var cur := get_ammo()
	var needed := maxi(_equipped_weapon.clip_size - cur, 0)
	var cal := _equipped_weapon.ammo_caliber
	var avail := int(_reserve_by_caliber.get(cal, 0))
	var taken := mini(needed, avail)
	_ammo_by_id[_equipped_weapon.id] = cur + taken
	_reserve_by_caliber[cal] = avail - taken
	ammo_changed.emit(cur + taken, avail - taken, cal)
	reload_finished.emit(cur + taken, avail - taken)
	if multiplayer.has_multiplayer_peer() and not multiplayer.is_server():
		var match_n := get_tree().get_first_node_in_group("sector_match")
		if match_n != null and match_n.has_method("send_reload_complete_to_server"):
			match_n.call("send_reload_complete_to_server", _equipped_weapon.id)


func _spawn_ballistic_shot(weapon: WeaponConfig) -> void:
	if not is_instance_valid(_player):
		return
	var camera: Camera3D = _player.camera
	if camera == null:
		return

	var origin := camera.global_position
	var forward := -camera.global_transform.basis.z
	var muzzle_pos := _arms.get_muzzle_global_position() if _arms != null else origin
	var spread := get_current_spread_deg()
	var owner_id := _player.get_multiplayer_authority()
	var team_id: int = _player.get_team_id() if _player.has_method("get_team_id") else 0
	var exclude_rid := (_player as CollisionObject3D).get_rid() if _player is CollisionObject3D else RID()

	var bm := _get_ballistics()
	if bm != null and bm.is_rust_ready():
		bm.fire_weapon(weapon, origin, forward, spread, owner_id, muzzle_pos, exclude_rid, team_id)

	# En multijugador, el cliente solo envía intención al servidor (Never trust the client)
	if multiplayer.has_multiplayer_peer() and not multiplayer.is_server():
		var match_n := get_tree().get_first_node_in_group("sector_match")
		if match_n != null and match_n.has_method("send_fire_intent_to_server"):
			match_n.call("send_fire_intent_to_server", weapon.id, origin, forward, spread)


func _apply_shot_recoil_and_bloom(weapon: WeaponConfig) -> void:
	var bm := _get_ballistics()
	var kick := Vector2(weapon.recoil_pitch_deg, 0.0)
	if bm != null and bm.is_rust_ready():
		kick = bm.sample_recoil_kick(weapon, _is_aiming)
	if _player != null and _player.has_method("is_crouching") and _player.is_crouching():
		kick *= CROUCH_RECOIL_MULT
	_recoil_deg.x = clampf(_recoil_deg.x + kick.x, -4.0, MAX_RECOIL_PITCH_DEG)
	_recoil_deg.y = clampf(_recoil_deg.y + kick.y, -MAX_RECOIL_YAW_DEG, MAX_RECOIL_YAW_DEG)
	if _player != null and _player.has_method("apply_recoil_offset"):
		_player.apply_recoil_offset(_recoil_deg)
	_bloom_deg = minf(_bloom_deg + weapon.bloom_per_shot_deg, weapon.bloom_max_deg)


func _is_owner_dead() -> bool:
	return _player != null and _player.has_method("is_dead") and _player.is_dead()


func _get_ballistics() -> Node:
	if not is_inside_tree():
		return null
	return get_node_or_null("/root/BallisticsManager")
