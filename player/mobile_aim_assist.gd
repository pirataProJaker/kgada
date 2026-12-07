extends Node
class_name MobileAimAssist
## Asistente inteligente de combate para Android / modo táctil (`Play Sector X`).
##
## Diseñado para hacer el juego cómodo con pantalla táctil **sin** ser un aimbot injusto:
##   1. **Auto-Disparo con línea de visión real** (`auto_fire_mode`):
##      - `0` = Desactivado (manual)
##      - `1` = Solo al apuntar (ADS)
##      - `2` = Siempre al pasar la mira sobre un enemigo vivo
##      Nunca dispara a través de paredes ni a compañeros de equipo (`friendly_fire == false`).
##      Incluye delay humano configurable (`auto_fire_delay_ms`, 40..350 ms) y gracia de 60 ms.
##   2. **Aim Assist suave** (`aim_assist_enabled` + `aim_assist_strength`):
##      - *Slowdown*: reduce sutilmente la sensibilidad táctil cuando la mira cruza un enemigo.
##      - *Soft sticky pull*: atracción suave hacia el torso **solo** mientras mueves la cámara,
##        apuntas en ADS o disparas (velocidad angular acotada, con línea de visión real).
##   3. **Giroscopio opcional** (`gyro_mode`: Off / Solo ADS / Siempre).

const HITBOX_LAYER_MASK := 1 << 7
const WORLD_AND_BODIES_MASK := 0x7FFFFFFF & ~HITBOX_LAYER_MASK
const ASSIST_CONE_DEG := 6.8
const SLOWDOWN_CONE_DEG := 3.8
const ASSIST_MIN_DIST := 1.8
const ASSIST_MAX_DIST := 95.0
const MAX_PULL_DEG_PER_SEC := 17.5
const RELEASE_GRACE_SEC := 0.065
const ACTIVE_LOOK_WINDOW_SEC := 0.28

var _player: Node3D = null
var _camera: Camera3D = null
var _stats: PlayerStats = null
var _wc: WeaponController = null

var _lock_timer: float = 0.0
var _grace_timer: float = 0.0
var _ray_query: PhysicsRayQueryParameters3D = null
var _hb_query: PhysicsRayQueryParameters3D = null
var _los_query: PhysicsRayQueryParameters3D = null


func _ready() -> void:
	_player = get_parent() as Node3D
	if _player == null or not _player.is_multiplayer_authority():
		set_physics_process(false)
		return
	_camera = _player.get_node_or_null("Head/Camera3D") as Camera3D
	_stats = _player.get_node_or_null("PlayerStats") as PlayerStats
	_wc = _player.get_node_or_null("WeaponController") as WeaponController

	_ray_query = PhysicsRayQueryParameters3D.new()
	_ray_query.collide_with_areas = false
	_ray_query.collide_with_bodies = true

	_hb_query = PhysicsRayQueryParameters3D.new()
	_hb_query.collide_with_areas = true
	_hb_query.collide_with_bodies = false
	_hb_query.collision_mask = HITBOX_LAYER_MASK

	_los_query = PhysicsRayQueryParameters3D.new()
	_los_query.collide_with_areas = false
	_los_query.collide_with_bodies = true
	_los_query.collision_mask = 1


func _exit_tree() -> void:
	_reset_assist_state()


func _reset_assist_state() -> void:
	_lock_timer = 0.0
	_grace_timer = 0.0
	var im := get_node_or_null("/root/InputManager")
	if im != null:
		im.assist_target_locked = false
		im.assist_target_is_head = false
		im.assist_auto_firing = false
		im.assist_slowdown_mult = 1.0


func _physics_process(delta: float) -> void:
	var im := get_node_or_null("/root/InputManager")
	var sm := get_node_or_null("/root/SettingsManager")
	if im == null or sm == null or not im.is_touch_mode or not im.is_gameplay_active():
		_reset_assist_state()
		return
	if _camera == null or _stats == null or _stats.is_dead or _wc == null:
		_reset_assist_state()
		return

	# 1. Giroscopio opcional (si hay hardware con sensor)
	_tick_gyroscope(delta, im, sm)

	var weapon: WeaponConfig = _wc.get_equipped_weapon()
	if weapon == null:
		_reset_assist_state()
		return

	var w3d := _player.get_world_3d()
	if w3d == null:
		return
	var space := w3d.direct_space_state
	if space == null:
		return

	var cam_pos := _camera.global_position
	var cam_fwd := -_camera.global_transform.basis.z.normalized()
	var max_range := minf(weapon.range_meters, 180.0)

	# 2. Detección exacta bajo la retícula para Auto-Disparo (siempre con línea de visión real)
	var center_hit := _check_crosshair_enemy(space, cam_pos, cam_fwd, max_range)
	var on_enemy := bool(center_hit["hit"])
	var on_head := bool(center_hit["is_head"])
	var blocked_wall := bool(center_hit.get("blocked", false))
	im.assist_target_locked = on_enemy
	im.assist_target_is_head = on_head

	var af_mode := int(sm.call("get_mobile_setting", "auto_fire_mode", 2))
	var af_delay := clampf(float(sm.call("get_mobile_setting", "auto_fire_delay_ms", 130)) / 1000.0, 0.02, 0.6)
	var af_allowed := (af_mode == 2) or (af_mode == 1 and _wc.is_aiming())

	var wants_auto_fire := false
	if af_allowed and not _wc.is_reloading() and _wc.get_ammo() > 0:
		if on_enemy:
			_lock_timer += delta
			_grace_timer = RELEASE_GRACE_SEC
			if _lock_timer >= af_delay:
				wants_auto_fire = true
		elif blocked_wall:
			# Cortar inmediatamente al aparecer pared/cobertura para no gastar balas
			_lock_timer = 0.0
			_grace_timer = 0.0
		elif _grace_timer > 0.0 and _lock_timer >= af_delay:
			_grace_timer = maxf(_grace_timer - delta, 0.0)
			wants_auto_fire = true
		else:
			_lock_timer = 0.0
	else:
		_lock_timer = 0.0
		_grace_timer = 0.0

	im.assist_auto_firing = wants_auto_fire
	if wants_auto_fire and _wc.has_method("trigger_external_fire"):
		_wc.call("trigger_external_fire")

	# 3. Aim Assist suave (slowdown + magnetismo sutil con línea de visión)
	var aa_on := bool(sm.call("get_mobile_setting", "aim_assist_enabled", true))
	var aa_str := clampf(float(sm.call("get_mobile_setting", "aim_assist_strength", 0.55)), 0.0, 1.0)
	if not aa_on or aa_str <= 0.01:
		im.assist_slowdown_mult = 1.0
		return

	var best := _find_best_assist_target(space, cam_pos, cam_fwd, minf(weapon.range_meters, ASSIST_MAX_DIST))
	if best.is_empty():
		im.assist_slowdown_mult = 1.0
		return

	var angle_deg := float(best["angle_deg"])
	# Slowdown suave cuando estás cerca del objetivo
	if on_enemy:
		im.assist_slowdown_mult = clampf(1.0 - 0.48 * aa_str, 0.42, 1.0)
	elif angle_deg < SLOWDOWN_CONE_DEG:
		var t_slow := 1.0 - (angle_deg / SLOWDOWN_CONE_DEG)
		im.assist_slowdown_mult = clampf(1.0 - 0.42 * aa_str * t_slow, 0.46, 1.0)
	else:
		im.assist_slowdown_mult = 1.0

	# Sticky pull suave SOLO si el jugador está interactuando (moviendo mira, ADS o disparando)
	var now_sec := Time.get_ticks_msec() / 1000.0
	var recently_aimed := (now_sec - float(im.touch_last_look_time_sec)) <= ACTIVE_LOOK_WINDOW_SEC
	var actively_engaged: bool = recently_aimed or _wc.is_aiming() or bool(im.touch_fire_held) or wants_auto_fire
	if not actively_engaged or angle_deg < 0.35:
		return

	var target_pt: Vector3 = best["aim_point"] as Vector3
	var to_tgt := (target_pt - cam_pos).normalized()
	var desired_yaw := atan2(-to_tgt.x, -to_tgt.z)
	var cur_yaw := _player.rotation.y
	var yaw_err := wrapf(desired_yaw - cur_yaw, -PI, PI)

	var horiz := Vector2(to_tgt.x, to_tgt.z).length()
	var desired_pitch := atan2(to_tgt.y, maxf(horiz, 0.0001))
	var head := _player.get_node_or_null("Head") as Node3D
	var cur_pitch := head.rotation.x if head != null else 0.0
	var pitch_err := desired_pitch - cur_pitch

	var falloff := clampf(1.0 - (angle_deg / ASSIST_CONE_DEG), 0.12, 1.0)
	var max_step := deg_to_rad(MAX_PULL_DEG_PER_SEC) * aa_str * falloff * delta
	if _wc.is_aiming():
		max_step *= 1.18

	var step_yaw := clampf(yaw_err * 4.5 * delta * aa_str, -max_step, max_step)
	var step_pitch := clampf(pitch_err * 3.8 * delta * aa_str, -max_step * 0.85, max_step * 0.85)
	# Nota: `Player._apply_look(delta)` hace `rotate_y(-delta.x)` y `head.rotate_x(-delta.y)`
	im.call("emit_look_radians", Vector2(-step_yaw, -step_pitch))


func _tick_gyroscope(delta: float, im: Node, sm: Node) -> void:
	var gmode := int(sm.call("get_mobile_setting", "gyro_mode", 0))
	if gmode == 0:
		return
	if gmode == 1 and not _wc.is_aiming():
		return
	var gyro := Input.get_gyroscope()
	if gyro.length_squared() < 0.0004:
		return
	var gsens := clampf(float(sm.call("get_mobile_setting", "gyro_sensitivity", 1.0)), 0.1, 4.0)
	var invert_y := bool(sm.call("get_mobile_setting", "invert_y", false))
	var ads_mult := float(sm.call("get_mobile_setting", "ads_sensitivity_mult", 0.62)) if _wc.is_aiming() else 1.0
	var scale := gsens * ads_mult * delta * 0.85
	var dx := -gyro.y * scale
	var dy := (-gyro.x if not invert_y else gyro.x) * scale
	im.call("emit_look_radians", Vector2(dx, dy))


func _get_self_exclude_rids() -> Array[RID]:
	var excl: Array[RID] = []
	if _player is CollisionObject3D:
		excl.append((_player as CollisionObject3D).get_rid())
	var hb := _player.get_node_or_null("Hitboxes")
	if hb != null and hb.has_method("get_all_rids"):
		var rids: Array = hb.call("get_all_rids")
		for r in rids:
			if r is RID and (r as RID).is_valid():
				excl.append(r)
	return excl


## Evalúa si el rayo central de la cámara impacta a un enemigo válido sin pared de por medio.
func _check_crosshair_enemy(
	space: PhysicsDirectSpaceState3D,
	origin: Vector3,
	dir: Vector3,
	max_dist: float
) -> Dictionary:
	var end_pt := origin + dir * max_dist
	var excl := _get_self_exclude_rids()

	# 1. Distancia al primer cuerpo sólido (pared, terreno, caja o cápsula de enemigo)
	_ray_query.from = origin
	_ray_query.to = end_pt
	_ray_query.exclude = excl
	var wall_hit := space.intersect_ray(_ray_query)
	var wall_dist := max_dist
	if not wall_hit.is_empty():
		var wcol: Object = wall_hit.get("collider", null)
		var wd := origin.distance_to(wall_hit["position"] as Vector3)
		if _is_valid_enemy_node(wcol):
			# Verificar si tiene hitboxes anatómicas (jugadores) para precisión exacta
			if wcol is Node and (wcol as Node).has_node("Hitboxes"):
				_hb_query.from = origin
				_hb_query.to = origin + dir * minf(wd + 1.2, max_dist)
				_hb_query.exclude = excl
				var hbh := space.intersect_ray(_hb_query)
				if not hbh.is_empty():
					var hcol: Object = hbh.get("collider", null)
					var tgt := _resolve_target(hcol)
					if _is_valid_enemy_node(tgt):
						var is_h := hcol is Node and bool((hcol as Node).get_meta("is_headshot", false))
						return {"hit": true, "target": tgt, "is_head": is_h, "dist": origin.distance_to(hbh["position"] as Vector3)}
				return {"hit": false, "is_head": false, "blocked": not wall_hit.is_empty()}
			return {"hit": true, "target": wcol, "is_head": false, "dist": wd}
		wall_dist = wd

	# 2. Comprobar hitboxes anatómicas (capa 8) más cercanas que la pared
	_hb_query.from = origin
	_hb_query.to = origin + dir * wall_dist
	_hb_query.exclude = excl
	var hb_hit := space.intersect_ray(_hb_query)
	if not hb_hit.is_empty():
		var col: Object = hb_hit.get("collider", null)
		var target := _resolve_target(col)
		if _is_valid_enemy_node(target):
			var hd := origin.distance_to(hb_hit["position"] as Vector3)
			if hd <= wall_dist + 0.05:
				var is_head := col is Node and bool((col as Node).get_meta("is_headshot", false))
				return {"hit": true, "target": target, "is_head": is_head, "dist": hd}

	return {"hit": false, "is_head": false, "blocked": not wall_hit.is_empty()}


func _find_best_assist_target(
	space: PhysicsDirectSpaceState3D,
	origin: Vector3,
	dir: Vector3,
	max_dist: float
) -> Dictionary:
	var best: Dictionary = {}
	var best_angle := ASSIST_CONE_DEG
	var cos_limit := cos(deg_to_rad(ASSIST_CONE_DEG))
	var excl := _get_self_exclude_rids()

	var candidates: Array[Node] = []
	for p in get_tree().get_nodes_in_group("players"):
		candidates.append(p)
	for z in get_tree().get_nodes_in_group("zombies"):
		candidates.append(z)
	for e in get_tree().get_nodes_in_group("enemies"):
		if not candidates.has(e):
			candidates.append(e)

	for node in candidates:
		if not _is_valid_enemy_node(node) or not (node is Node3D):
			continue
		var n3 := node as Node3D
		var is_crouch := n3.has_method("is_crouching") and bool(n3.call("is_crouching"))
		var aim_pt := n3.global_position + Vector3(0.0, 0.74 if is_crouch else 1.24, 0.0)
		var offset := aim_pt - origin
		var dist := offset.length()
		if dist < ASSIST_MIN_DIST or dist > max_dist:
			continue
		var unit := offset / dist
		var dp := dir.dot(unit)
		if dp < cos_limit:
			continue
		var ang_deg := rad_to_deg(acos(clampf(dp, -1.0, 1.0)))
		if ang_deg >= best_angle:
			continue
		# Verificar línea de visión real contra geometría estática
		_los_query.from = origin
		_los_query.to = aim_pt
		var los_excl: Array[RID] = []
		los_excl.assign(excl)
		if n3 is CollisionObject3D:
			los_excl.append((n3 as CollisionObject3D).get_rid())
		_los_query.exclude = los_excl
		var block := space.intersect_ray(_los_query)
		if not block.is_empty():
			var bd := origin.distance_to(block["position"] as Vector3)
			if bd < dist - 0.35:
				continue
		best_angle = ang_deg
		best = {"node": n3, "aim_point": aim_pt, "angle_deg": ang_deg, "dist": dist}

	return best


func _resolve_target(collider: Object) -> Object:
	if collider is Node and (collider as Node).has_meta("damage_target"):
		var mt = (collider as Node).get_meta("damage_target")
		if mt is Object and is_instance_valid(mt):
			return mt
	return collider


func _is_valid_enemy_node(obj: Object) -> bool:
	if obj == null or not is_instance_valid(obj) or obj == _player:
		return false
	if not (obj is Node):
		return false
	var n := obj as Node
	if n.is_in_group("players"):
		if n.has_method("is_dead") and bool(n.call("is_dead")):
			return false
		var bm := get_node_or_null("/root/BallisticsManager")
		var ff := bool(bm.get("friendly_fire")) if bm != null else false
		var my_team := _stats.team_id if _stats != null else 0
		var their_team := int(n.call("get_team_id")) if n.has_method("get_team_id") else 0
		if not ff and my_team > 0 and their_team == my_team:
			return false
		return true
	if n.is_in_group("zombies") or n.is_in_group("enemies"):
		if n.has_method("is_dead") and bool(n.call("is_dead")):
			return false
		if "is_dead" in n and bool(n.get("is_dead")):
			return false
		return true
	return false
