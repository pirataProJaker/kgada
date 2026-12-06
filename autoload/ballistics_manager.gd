extends Node
## Gestor global de balística física, zonas anatómicas, trazadoras e impactos (Rust `BallisticsEngine`).
##
## Arquitectura (+0 Draw Calls por bala):
##   - Proyectiles en memoria contigua dentro de `rust_core` (`BallisticsEngine`).
##   - 1 `MultiMeshInstance3D` para todas las trazadoras activas (1 DC).
##   - 1 `MultiMeshInstance3D` circular para chispas de impacto (1 DC).
##   - Prioriza hitboxes anatómicas (`HEAD/CHEST/STOMACH/ARM/LEG`, capa 8) sobre la cápsula
##     gruesa de movimiento de `CharacterBody3D` para evitar "headshots invisibles".
##   - Respeta `friendly_fire` por `team_id` y omite visuales en modo `--headless`.

signal shot_fired(owner_peer_id: int, weapon_id: String, origin: Vector3, dir: Vector3)
signal impact_detected(
	hit_pos: Vector3,
	hit_normal: Vector3,
	collider: Object,
	damage: float,
	is_headshot: bool,
	penetrated: bool,
	owner_peer_id: int
)
signal hit_confirmed(
	attacker_peer_id: int,
	zone: int,
	hp_damage: float,
	armor_hit: bool,
	is_lethal: bool,
	hit_pos: Vector3
)

const MAX_PENETRATIONS_PER_TICK := 2
const INITIAL_TRACER_CAPACITY := 128
const MAX_IMPACT_SPARKS := 64
const IMPACT_SPARK_LIFETIME := 0.22
const HITBOX_LAYER_MASK := 1 << 7 # Debe coincidir con PlayerHitboxes.HITBOX_COLLISION_LAYER
const PLAYER_HEADSHOT_MIN_LOCAL_Y := 1.45

@export var friendly_fire: bool = false

var _engine: Node = null # instancia nativa de BallisticsEngine (rust_core)
var _is_headless := false

var _tracer_mmi: MultiMeshInstance3D = null
var _tracer_mm: MultiMesh = null

var _impact_mmi: MultiMeshInstance3D = null
var _impact_mm: MultiMesh = null
var _impact_positions: PackedVector3Array = PackedVector3Array()
var _impact_normals: PackedVector3Array = PackedVector3Array()
var _impact_timers: PackedFloat32Array = PackedFloat32Array()
var _impact_cursor := 0

var _shooter_exclude_rids: Dictionary = {} # peer_id (int) -> Array[RID]
var _shooter_teams: Dictionary = {}        # peer_id (int) -> int
var _proj_weapon_ids: Dictionary = {}      # proj_id (int) -> String
var _pending_query: PhysicsRayQueryParameters3D = null
var _hitbox_query: PhysicsRayQueryParameters3D = null
var _active_world_override: World3D = null

# Estadísticas acumuladas para diagnóstico / pruebas
var total_shots_spawned: int = 0
var total_impacts: int = 0
var total_penetrations: int = 0


func _ready() -> void:
	_is_headless = DisplayServer.get_name() == "headless"
	_init_rust_engine()
	if not _is_headless:
		_init_visual_multimeshes()
	_pending_query = PhysicsRayQueryParameters3D.new()
	_pending_query.collide_with_areas = true
	_pending_query.collide_with_bodies = true

	_hitbox_query = PhysicsRayQueryParameters3D.new()
	_hitbox_query.collide_with_areas = true
	_hitbox_query.collide_with_bodies = false
	_hitbox_query.collision_mask = HITBOX_LAYER_MASK


func _init_rust_engine() -> void:
	if ClassDB.class_exists("BallisticsEngine"):
		_engine = ClassDB.instantiate("BallisticsEngine") as Node
		_engine.name = "RustBallisticsEngine"
		add_child(_engine)
		print("[BallisticsManager] Motor balístico Rust (BallisticsEngine) activo.")
	else:
		push_error("[BallisticsManager] BallisticsEngine no encontrado en GDExtension (rust_core).")


func _init_visual_multimeshes() -> void:
	var huge_aabb := AABB(Vector3(-4096.0, -512.0, -4096.0), Vector3(8192.0, 1024.0, 8192.0))

	_tracer_mm = MultiMesh.new()
	_tracer_mm.transform_format = MultiMesh.TRANSFORM_3D
	_tracer_mm.instance_count = INITIAL_TRACER_CAPACITY
	_tracer_mm.visible_instance_count = 0

	var tracer_mesh := BoxMesh.new()
	tracer_mesh.size = Vector3(0.042, 0.042, 1.0)
	var tracer_mat := StandardMaterial3D.new()
	tracer_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	tracer_mat.albedo_color = Color(1.0, 0.88, 0.45, 1.0)
	tracer_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	tracer_mesh.material = tracer_mat
	_tracer_mm.mesh = tracer_mesh

	_tracer_mmi = MultiMeshInstance3D.new()
	_tracer_mmi.name = "TracerMultiMesh"
	_tracer_mmi.multimesh = _tracer_mm
	_tracer_mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_tracer_mmi.custom_aabb = huge_aabb
	add_child(_tracer_mmi)

	_impact_mm = MultiMesh.new()
	_impact_mm.transform_format = MultiMesh.TRANSFORM_3D
	_impact_mm.instance_count = MAX_IMPACT_SPARKS
	_impact_mm.visible_instance_count = 0

	var spark_mesh := BoxMesh.new()
	spark_mesh.size = Vector3(0.16, 0.16, 0.16)
	var spark_mat := StandardMaterial3D.new()
	spark_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	spark_mat.albedo_color = Color(1.0, 0.72, 0.28, 1.0)
	spark_mesh.material = spark_mat
	_impact_mm.mesh = spark_mesh

	_impact_mmi = MultiMeshInstance3D.new()
	_impact_mmi.name = "ImpactSparkMultiMesh"
	_impact_mmi.multimesh = _impact_mm
	_impact_mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_impact_mmi.custom_aabb = huge_aabb
	add_child(_impact_mmi)

	_impact_positions.resize(MAX_IMPACT_SPARKS)
	_impact_normals.resize(MAX_IMPACT_SPARKS)
	_impact_timers.resize(MAX_IMPACT_SPARKS)
	_impact_timers.fill(0.0)


func is_rust_ready() -> bool:
	return _engine != null


func set_seed(seed_value: int) -> void:
	if _engine != null:
		_engine.call("set_seed", seed_value)


func set_world_override(world: World3D) -> void:
	_active_world_override = world


func clear_all() -> void:
	if _engine != null:
		_engine.call("clear")
	_proj_weapon_ids.clear()
	if _tracer_mm != null:
		_tracer_mm.visible_instance_count = 0
	if _impact_mm != null:
		_impact_mm.visible_instance_count = 0
		_impact_timers.fill(0.0)
	total_shots_spawned = 0
	total_impacts = 0
	total_penetrations = 0


func register_shooter_rid(peer_id: int, rid: RID) -> void:
	if not rid.is_valid():
		return
	var arr: Array = _shooter_exclude_rids.get(peer_id, [])
	if not arr.has(rid):
		arr.append(rid)
	_shooter_exclude_rids[peer_id] = arr


func register_shooter_team(peer_id: int, team_id: int) -> void:
	_shooter_teams[peer_id] = team_id


func unregister_shooter(peer_id: int) -> void:
	_shooter_exclude_rids.erase(peer_id)
	_shooter_teams.erase(peer_id)


func fire_weapon(
	weapon: WeaponConfig,
	origin: Vector3,
	dir: Vector3,
	spread_deg: float,
	owner_peer_id: int = 1,
	tracer_origin: Vector3 = Vector3.INF,
	exclude_rid: RID = RID(),
	team_id: int = -1
) -> int:
	if _engine == null or weapon == null:
		return 0
	if exclude_rid.is_valid():
		register_shooter_rid(owner_peer_id, exclude_rid)
	if team_id >= 0:
		_shooter_teams[owner_peer_id] = team_id

	var t_origin := origin if not tracer_origin.is_finite() else tracer_origin
	var n_pellets := maxi(weapon.pellets, 1)
	var per_pellet_dmg := weapon.damage / float(n_pellets)
	var ballistics := Vector4(weapon.muzzle_velocity, weapon.drag_coeff, weapon.gravity_scale, spread_deg)
	var damage_cfg := Vector3(per_pellet_dmg, weapon.headshot_multiplier, weapon.penetration_power)
	var dropoff := Vector4(weapon.dropoff_start_m, weapon.dropoff_end_m, weapon.min_damage_ratio, weapon.range_meters)

	var norm_dir := dir.normalized() if dir.length_squared() > 0.000001 else Vector3.FORWARD
	for _i in range(n_pellets):
		var slot := int(_engine.call(
			"spawn_projectile",
			owner_peer_id,
			origin,
			norm_dir,
			t_origin,
			ballistics,
			damage_cfg,
			dropoff
		))
		if slot >= 0:
			var pid := int(_engine.call("get_projectile_id", slot))
			_proj_weapon_ids[pid] = weapon.id
		total_shots_spawned += 1

	shot_fired.emit(owner_peer_id, weapon.id, origin, norm_dir)
	return n_pellets


## Variante autoritativa para lag compensation: crea el disparo y avanza únicamente sus propios
## proyectiles `initial_dt` segundos (sin acelerar las demás balas activas del mundo).
func fire_weapon_lag_comp(
	weapon: WeaponConfig,
	origin: Vector3,
	dir: Vector3,
	spread_deg: float,
	owner_peer_id: int,
	tracer_origin: Vector3 = Vector3.INF,
	exclude_rid: RID = RID(),
	team_id: int = -1,
	initial_dt: float = 0.016
) -> int:
	if _engine == null or weapon == null:
		return 0
	if exclude_rid.is_valid():
		register_shooter_rid(owner_peer_id, exclude_rid)
	if team_id >= 0:
		_shooter_teams[owner_peer_id] = team_id

	var t_origin := origin if not tracer_origin.is_finite() else tracer_origin
	var n_pellets := maxi(weapon.pellets, 1)
	var per_pellet_dmg := weapon.damage / float(n_pellets)
	var ballistics := Vector4(weapon.muzzle_velocity, weapon.drag_coeff, weapon.gravity_scale, spread_deg)
	var damage_cfg := Vector3(per_pellet_dmg, weapon.headshot_multiplier, weapon.penetration_power)
	var dropoff := Vector4(weapon.dropoff_start_m, weapon.dropoff_end_m, weapon.min_damage_ratio, weapon.range_meters)
	var norm_dir := dir.normalized() if dir.length_squared() > 0.000001 else Vector3.FORWARD

	var spawned_slots: Array[int] = []
	for _i in range(n_pellets):
		var slot := int(_engine.call(
			"spawn_projectile",
			owner_peer_id,
			origin,
			norm_dir,
			t_origin,
			ballistics,
			damage_cfg,
			dropoff
		))
		if slot >= 0:
			var pid := int(_engine.call("get_projectile_id", slot))
			_proj_weapon_ids[pid] = weapon.id
			spawned_slots.append(slot)
		total_shots_spawned += 1

	shot_fired.emit(owner_peer_id, weapon.id, origin, norm_dir)

	if initial_dt > 0.0 and not spawned_slots.is_empty():
		var world := _resolve_world_3d()
		var space: PhysicsDirectSpaceState3D = world.direct_space_state if world != null else null
		for slot in spawned_slots:
			var seg: PackedVector3Array = _engine.call("step_single_projectile", slot, initial_dt)
			if space != null and seg.size() == 2 and seg[0].distance_squared_to(seg[1]) >= 1e-8:
				_trace_projectile_segment(space, slot, seg[0], seg[1])

	return n_pellets


func get_active_projectile_count() -> int:
	return int(_engine.call("get_alive_count")) if _engine != null else 0


func get_tracer_draw_call_count() -> int:
	if _tracer_mm == null or _tracer_mm.visible_instance_count <= 0:
		return 0
	return 1


func get_visible_tracer_count() -> int:
	return _tracer_mm.visible_instance_count if _tracer_mm != null else 0


# --- Puentes de matemática de combate en Rust ---

func sample_recoil_kick(weapon: WeaponConfig, is_ads: bool) -> Vector2:
	if _engine == null or weapon == null:
		return Vector2.ZERO
	return _engine.call("sample_recoil_kick", weapon.recoil_pitch_deg, weapon.recoil_yaw_deg, is_ads)


func step_recoil(current_recoil: Vector2, recovery_speed: float, delta: float) -> Vector2:
	if _engine == null:
		return Vector2.ZERO
	return _engine.call("step_recoil", current_recoil, recovery_speed, delta)


func compute_spread_deg(weapon: WeaponConfig, is_ads: bool, move_ratio: float, bloom_deg: float) -> float:
	if _engine == null or weapon == null:
		return 0.0
	return float(_engine.call(
		"compute_spread_deg",
		weapon.hip_spread_deg,
		weapon.ads_spread_deg,
		weapon.move_spread_deg,
		is_ads,
		move_ratio,
		bloom_deg
	))


func step_bloom(current_bloom: float, decay_per_sec: float, delta: float) -> float:
	return float(_engine.call("step_bloom", current_bloom, decay_per_sec, delta)) if _engine != null else 0.0


func resolve_hit_damage(
	raw_damage: float,
	zone: int,
	headshot_mult: float,
	penetration: float,
	vest_armor: float,
	helmet_armor: float
) -> Vector4:
	if _engine == null:
		return Vector4(raw_damage, 0.0, 0.0, 1.0)
	return _engine.call("resolve_hit_damage", raw_damage, zone, headshot_mult, penetration, vest_armor, helmet_armor)


func get_zone_multiplier(zone: int, headshot_mult: float) -> float:
	if _engine == null:
		return headshot_mult if zone == 0 else 1.0
	return float(_engine.call("get_zone_multiplier", zone, headshot_mult))


func compute_fall_damage(impact_speed_mps: float) -> float:
	if _engine == null:
		return 0.0
	return float(_engine.call("compute_fall_damage", impact_speed_mps))


func eval_ballistic_curve(weapon: WeaponConfig, origin: Vector3, dir: Vector3, max_time: float, step_dt: float = 0.02) -> PackedVector3Array:
	if _engine == null or weapon == null:
		return PackedVector3Array()
	return _engine.call("eval_ballistic_curve", origin, dir, weapon.muzzle_velocity, weapon.drag_coeff, weapon.gravity_scale, max_time, step_dt)


func _physics_process(delta: float) -> void:
	step_simulation(delta)


func step_simulation(delta: float) -> void:
	if _engine == null:
		return

	var segments: PackedVector3Array = _engine.call("step_and_pack_segments", delta)
	var count := int(segments.size() / 2)

	if count > 0:
		var world := _resolve_world_3d()
		var space: PhysicsDirectSpaceState3D = world.direct_space_state if world != null else null
		if space != null:
			for slot in range(count):
				var seg_from := segments[slot * 2]
				var seg_to := segments[slot * 2 + 1]
				if seg_from.distance_squared_to(seg_to) < 1e-8:
					continue
				_trace_projectile_segment(space, slot, seg_from, seg_to)

	# Evitar crecimiento de `_proj_weapon_ids` si proyectiles expiran sin impactar
	if _proj_weapon_ids.size() > count + 256:
		var alive_map: Dictionary = {}
		for slot in range(count):
			var pid := int(_engine.call("get_projectile_id", slot))
			if _proj_weapon_ids.has(pid):
				alive_map[pid] = _proj_weapon_ids[pid]
		_proj_weapon_ids = alive_map

	if not _is_headless:
		if _tracer_mm != null:
			_engine.call("sync_tracer_multimesh", _tracer_mm)
		_tick_impact_sparks(delta)


func _trace_projectile_segment(
	space: PhysicsDirectSpaceState3D,
	slot: int,
	seg_from: Vector3,
	seg_to: Vector3
) -> void:
	var owner_id := int(_engine.call("get_projectile_owner", slot))
	var proj_id := int(_engine.call("get_projectile_id", slot))
	var weapon_id := str(_proj_weapon_ids.get(proj_id, ""))

	var exclude: Array[RID] = []
	var owner_rids: Array = _shooter_exclude_rids.get(owner_id, [])
	for r in owner_rids:
		if r is RID and (r as RID).is_valid():
			exclude.append(r)

	var cur_from := seg_from
	var safety_steps := MAX_PENETRATIONS_PER_TICK + 4
	var penetrations_done := 0

	for _pass in range(safety_steps):
		_pending_query.from = cur_from
		_pending_query.to = seg_to
		_pending_query.exclude = exclude
		var hit := space.intersect_ray(_pending_query)
		if hit.is_empty():
			return

		var hit_pos: Vector3 = hit["position"]
		var hit_normal: Vector3 = hit["normal"]
		var collider: Object = hit.get("collider", null)
		var hit_rid: RID = hit.get("rid", RID())

		# Si impactó la cápsula exterior de movimiento de un Player con PlayerHitboxes,
		# refinar contra sus hitboxes anatómicas (cabeza/pecho/abdomen/brazos/piernas).
		if collider is CharacterBody3D and (collider as Node).is_in_group("players") and (collider as Node).has_node("Hitboxes"):
			_hitbox_query.from = cur_from
			_hitbox_query.to = seg_to
			_hitbox_query.exclude = exclude
			var hb_hit := space.intersect_ray(_hitbox_query)
			if hb_hit.is_empty():
				# Rozó el aire dentro de la cápsula exterior sin tocar el cuerpo -> ignorar cápsula y seguir
				if hit_rid.is_valid():
					exclude.append(hit_rid)
				continue
			# Solo sustituir si la hitbox pertenece a un impacto cercano antes de una pared
			collider = hb_hit.get("collider", collider)
			hit_pos = hb_hit["position"]
			hit_normal = hb_hit["normal"]
			hit_rid = hb_hit.get("rid", hit_rid)

		var target := _resolve_damage_target(collider)
		# Fuego amigo: si mismo equipo (>0) y desactivado, ignorar daño y dejar pasar/consumir
		if not friendly_fire and _is_same_team(owner_id, target):
			if hit_rid.is_valid():
				exclude.append(hit_rid)
			continue

		var zone := _detect_hit_zone(collider, hit_pos)
		var is_headshot := (zone == PlayerStats.HitZone.HEAD)
		var raw_eff_dmg := float(_engine.call("get_effective_damage", slot))
		var hs_mult := float(_engine.call("get_projectile_headshot_mult", slot))
		var pen_power := float(_engine.call("get_projectile_penetration", slot))

		var delivered_dmg := raw_eff_dmg
		var is_auth_sim := (not multiplayer.has_multiplayer_peer()) or multiplayer.is_server()
		if is_auth_sim:
			if target != null and target.has_method("apply_ballistic_hit_zoned"):
				var res: Dictionary = target.call(
					"apply_ballistic_hit_zoned",
					raw_eff_dmg,
					zone,
					hs_mult,
					pen_power,
					hit_pos,
					hit_normal,
					owner_id,
					weapon_id
				)
				if bool(res.get("applied", false)):
					delivered_dmg = float(res.get("hp_damage", 0.0))
					hit_confirmed.emit(
						owner_id,
						zone,
						delivered_dmg,
						bool(res.get("armor_hit", false)),
						bool(res.get("is_lethal", false)),
						hit_pos
					)
			else:
				if is_headshot:
					delivered_dmg *= hs_mult
				elif zone == PlayerStats.HitZone.ARM:
					delivered_dmg *= 0.72
				elif zone == PlayerStats.HitZone.LEG:
					delivered_dmg *= 0.68
				_deliver_legacy_damage(target, delivered_dmg, hit_pos, hit_normal, owner_id, is_headshot)
				if target != null and (target.has_method("apply_ballistic_hit") or target.has_method("take_damage")):
					hit_confirmed.emit(owner_id, zone, delivered_dmg, false, false, hit_pos)

		var hardness := _get_material_hardness(collider)
		var penetrated := false
		if penetrations_done < MAX_PENETRATIONS_PER_TICK:
			penetrated = bool(_engine.call("consume_impact", slot, hit_pos, hit_normal, hardness))
		else:
			_engine.call("consume_impact", slot, hit_pos, hit_normal, -1.0)

		total_impacts += 1
		if penetrated:
			total_penetrations += 1
			penetrations_done += 1
		else:
			_proj_weapon_ids.erase(proj_id)

		if not _is_headless:
			_spawn_impact_spark(hit_pos, hit_normal)

		impact_detected.emit(hit_pos, hit_normal, collider, delivered_dmg, is_headshot, penetrated, owner_id)

		if not penetrated:
			return
		if hit_rid.is_valid():
			exclude.append(hit_rid)
		var move_dir := (seg_to - cur_from).normalized()
		cur_from = hit_pos + move_dir * 0.22
		if (seg_to - cur_from).dot(move_dir) <= 0.05:
			return


func _resolve_damage_target(collider: Object) -> Object:
	if collider is Node and (collider as Node).has_meta("damage_target"):
		var mt = (collider as Node).get_meta("damage_target")
		if mt is Object and is_instance_valid(mt):
			return mt
	return collider


func _is_same_team(attacker_peer_id: int, target: Object) -> bool:
	if target == null:
		return false
	var a_team := int(_shooter_teams.get(attacker_peer_id, 0))
	if a_team <= 0:
		return false
	if target.has_method("get_team_id"):
		return int(target.call("get_team_id")) == a_team
	return false


func _detect_hit_zone(collider: Object, hit_pos: Vector3) -> int:
	if collider is Node:
		var node := collider as Node
		if node.has_meta("hit_zone"):
			return int(node.get_meta("hit_zone"))
		if node.is_in_group("hitbox_head") or bool(node.get_meta("is_headshot", false)):
			return PlayerStats.HitZone.HEAD
		if node is CharacterBody3D and node.is_in_group("players"):
			var ly := hit_pos.y - (node as Node3D).global_position.y
			if ly >= PLAYER_HEADSHOT_MIN_LOCAL_Y:
				return PlayerStats.HitZone.HEAD
			if ly >= 1.02:
				return PlayerStats.HitZone.CHEST
			if ly >= 0.72:
				return PlayerStats.HitZone.STOMACH
			return PlayerStats.HitZone.LEG
	return PlayerStats.HitZone.CHEST


func _get_material_hardness(collider: Object) -> float:
	if collider is Node:
		var node := collider as Node
		if node.has_meta("ballistic_hardness"):
			return float(node.get_meta("ballistic_hardness"))
		if node.is_in_group("penetrable_soft"):
			return 0.12
		if node.is_in_group("penetrable_wood"):
			return 0.26
		if node.is_in_group("penetrable_metal"):
			return 0.48
	return -1.0


func _deliver_legacy_damage(
	target: Object,
	damage: float,
	hit_pos: Vector3,
	hit_normal: Vector3,
	owner_peer_id: int,
	is_headshot: bool
) -> void:
	if target == null or damage <= 0.0:
		return
	if target.has_method("apply_ballistic_hit"):
		target.call("apply_ballistic_hit", damage, hit_pos, hit_normal, owner_peer_id, is_headshot)
	elif target.has_method("take_damage"):
		target.call("take_damage", damage)


func _spawn_impact_spark(pos: Vector3, normal: Vector3) -> void:
	if _impact_mm == null:
		return
	var idx := _impact_cursor
	_impact_cursor = (_impact_cursor + 1) % MAX_IMPACT_SPARKS
	_impact_positions[idx] = pos + normal * 0.05
	_impact_normals[idx] = normal
	_impact_timers[idx] = IMPACT_SPARK_LIFETIME


func _tick_impact_sparks(delta: float) -> void:
	if _impact_mm == null:
		return
	var vis := 0
	for i in range(MAX_IMPACT_SPARKS):
		var t := _impact_timers[i]
		if t <= 0.0:
			continue
		t -= delta
		_impact_timers[i] = t
		if t <= 0.0:
			continue
		var s := clampf(t / IMPACT_SPARK_LIFETIME, 0.15, 1.0)
		_impact_mm.set_instance_transform(vis, Transform3D(Basis.from_scale(Vector3(s, s, s)), _impact_positions[i]))
		vis += 1
	_impact_mm.visible_instance_count = vis


func _resolve_world_3d() -> World3D:
	if _active_world_override != null:
		return _active_world_override
	var vp := get_viewport()
	if vp != null:
		return vp.find_world_3d()
	return null
