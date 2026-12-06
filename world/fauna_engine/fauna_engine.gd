class_name FaunaEngine
extends Node3D
## Motor Central de Fauna Ultra-Optimizado (VAT + MultiMeshInstance3D).
##
## Renderiza cientos o miles de animales animados en 1 solo Draw Call por especie:
## - 0 Skeleton3D, 0 AnimationPlayer, 0 CharacterBody3D por animal.
## - Simulación orientada a datos sobre arreglos planos PackedFloat32Array / PackedInt32Array.
## - Carga masiva a GPU en bloque mediante MultiMesh.buffer (20 floats/instancia).

const FAUNA_VAT_SHADER: Shader = preload("res://world/fauna_engine/fauna_vat.gdshader")
const FLOATS_PER_INSTANCE := 20

## Escala realista por especie respecto al humano de 1.80 m:
## - cow (horneado 1.03m)     -> 1.48x (~1.52 m de alto, ~2.25 m de largo)
## - bear (horneado 1.08m)    -> 1.38x (~1.49 m de alto, ~2.43 m de largo)
## - boar (horneado 0.50m)    -> 1.65x (~0.83 m de alto, ~1.52 m de largo)
## - pig (horneado 0.50m)     -> 1.50x (~0.75 m de alto, ~1.38 m de largo)
## - chicken (horneado 0.41m) -> 0.95x (~0.39 m de alto)
## - rat (horneado 0.14m)     -> 0.90x (~0.12 m de alto)
## - vulture (horneado 0.53m) -> 1.15x (~0.61 m de alto)
## - crow (horneado 0.34m)    -> 1.05x (~0.36 m de alto)
## - pigeon (horneado 0.29m)  -> 1.00x (~0.29 m de alto)
## - owl (horneado 0.38m)     -> 1.08x (~0.41 m de alto)
const SPECIES_BASE_SCALE := {
	"cow": 1.48,
	"bear": 1.38,
	"boar": 1.65,
	"pig": 1.50,
	"chicken": 0.95,
	"rat": 0.90,
	"dog": 1.32,
	"vulture": 1.15,
	"crow": 1.05,
	"pigeon": 1.00,
	"owl": 1.08,
}

enum State {
	IDLE = 0,
	WALK = 1,
	RUN = 2,
	EAT = 3,
	OINK = 4,
	HURT = 5,
	DEAD = 6,
	FLY = 7,
	GLIDE = 8,
}

@export var enable_ai: bool = true
@export var default_ground_y: float = 0.0
@export var wander_bounds_radius: float = 45.0
@export var blend_duration: float = 0.16
@export var psx_snap_strength: float = 0.0

var terrain_height_callable: Callable = Callable()
var wander_center: Vector3 = Vector3.ZERO

var _species_pools: Dictionary = {} # species_id -> SpeciesPool
var _engine_time: float = 0.0
var _rng := RandomNumberGenerator.new()
var _last_tick_cpu_ms: float = 0.0


class SpeciesPool:
	var species_id: String = ""
	var data: FaunaSpeciesData = null
	var can_fly: bool = false
	var mmi: MultiMeshInstance3D = null
	var mm: MultiMesh = null
	var material: ShaderMaterial = null

	var capacity: int = 0
	var count: int = 0
	var gpu_buffer: PackedFloat32Array = PackedFloat32Array()

	# Metadatos por anim_id (0..15) pre-extraídos para empaque O(1) al buffer GPU
	var anim_start_frames: PackedFloat32Array = PackedFloat32Array()
	var anim_signed_counts: PackedFloat32Array = PackedFloat32Array()
	var anim_base_fps: PackedFloat32Array = PackedFloat32Array()

	# Arreglos planos (SoA) para cero overhead de nodos/objetos por instancia
	var pos_x: PackedFloat32Array = PackedFloat32Array()
	var pos_y: PackedFloat32Array = PackedFloat32Array()
	var pos_z: PackedFloat32Array = PackedFloat32Array()
	var flight_alt: PackedFloat32Array = PackedFloat32Array()
	var target_alt: PackedFloat32Array = PackedFloat32Array()
	var yaw: PackedFloat32Array = PackedFloat32Array()
	var target_yaw: PackedFloat32Array = PackedFloat32Array()
	var move_speed: PackedFloat32Array = PackedFloat32Array()
	var state_timer: PackedFloat32Array = PackedFloat32Array()
	var hp: PackedFloat32Array = PackedFloat32Array()
	var hurt_timer: PackedFloat32Array = PackedFloat32Array()
	var anim_time_offset: PackedFloat32Array = PackedFloat32Array()
	var transition_start_time: PackedFloat32Array = PackedFloat32Array()
	var anim_speed_scale: PackedFloat32Array = PackedFloat32Array()
	var tint_r: PackedFloat32Array = PackedFloat32Array()
	var tint_g: PackedFloat32Array = PackedFloat32Array()
	var tint_b: PackedFloat32Array = PackedFloat32Array()
	var inst_scale: PackedFloat32Array = PackedFloat32Array()

	var state: PackedInt32Array = PackedInt32Array()
	var curr_anim_id: PackedInt32Array = PackedInt32Array()
	var prev_anim_id: PackedInt32Array = PackedInt32Array()

	var dirty_buffer: bool = false


func _init() -> void:
	_rng.seed = 20261202


func _ready() -> void:
	add_to_group("fauna_engine")


func _process(delta: float) -> void:
	step_simulation(delta)


## Registra una especie (o retorna su pool si ya existe).
func register_species(species_data: FaunaSpeciesData, initial_capacity: int = 64) -> void:
	assert(species_data != null, "FaunaEngine.register_species: species_data no puede ser null")
	assert(not species_data.species_id.is_empty(), "FaunaEngine.register_species: species_id vacío")
	assert(species_data.vat_mesh != null, "FaunaEngine.register_species: vat_mesh no puede ser null")
	assert(species_data.vat_position_texture != null, "FaunaEngine.register_species: vat_position_texture no puede ser null")
	assert(species_data.vat_normal_texture != null, "FaunaEngine.register_species: vat_normal_texture no puede ser null")

	if _species_pools.has(species_data.species_id):
		return

	var pool := SpeciesPool.new()
	pool.species_id = species_data.species_id
	pool.data = species_data
	pool.can_fly = species_data.has_animation("fly")

	var mat := ShaderMaterial.new()
	mat.shader = FAUNA_VAT_SHADER
	mat.set_shader_parameter("albedo_tex", species_data.albedo_texture)
	mat.set_shader_parameter("vat_position_tex", species_data.vat_position_texture)
	mat.set_shader_parameter("vat_normal_tex", species_data.vat_normal_texture)
	mat.set_shader_parameter("vat_bounds_min", species_data.vat_bounds_min)
	mat.set_shader_parameter("vat_bounds_max", species_data.vat_bounds_max)
	mat.set_shader_parameter("engine_time", _engine_time)
	mat.set_shader_parameter("psx_snap_strength", psx_snap_strength)
	pool.material = mat

	var meta_arr := species_data.build_anim_meta_array()
	pool.anim_start_frames.resize(FaunaSpeciesData.MAX_ANIMATIONS)
	pool.anim_signed_counts.resize(FaunaSpeciesData.MAX_ANIMATIONS)
	pool.anim_base_fps.resize(FaunaSpeciesData.MAX_ANIMATIONS)
	for ai in range(FaunaSpeciesData.MAX_ANIMATIONS):
		var v: Vector4 = meta_arr[ai]
		pool.anim_start_frames[ai] = v.x
		pool.anim_signed_counts[ai] = v.y if v.w > 0.5 else -v.y
		pool.anim_base_fps[ai] = v.z

	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.use_custom_data = true
	mm.mesh = species_data.vat_mesh
	pool.mm = mm

	var mmi := MultiMeshInstance3D.new()
	mmi.name = "Fauna_%s_MultiMesh" % species_data.species_id.capitalize()
	mmi.multimesh = mm
	mmi.material_override = mat
	mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	mmi.extra_cull_margin = 2.0
	add_child(mmi)
	pool.mmi = mmi

	_species_pools[species_data.species_id] = pool
	_ensure_capacity(pool, maxi(16, initial_capacity))
	mm.visible_instance_count = 0


## Genera una instancia individual y retorna su índice dentro del pool de la especie.
func spawn_instance(species_id: String, pos: Vector3, initial_yaw: float = 0.0, initial_state: int = State.IDLE) -> int:
	assert(_species_pools.has(species_id), "FaunaEngine: especie no registrada '%s'" % species_id)
	var pool: SpeciesPool = _species_pools[species_id]
	var idx := pool.count
	if idx >= pool.capacity:
		_ensure_capacity(pool, maxi(pool.capacity * 2, idx + 32))

	pool.count = idx + 1
	pool.mm.visible_instance_count = pool.count

	var ground_y := _sample_ground_y(pos.x, pos.z, pos.y)
	pool.pos_x[idx] = pos.x
	pool.pos_y[idx] = ground_y
	pool.pos_z[idx] = pos.z
	pool.flight_alt[idx] = 0.0
	pool.target_alt[idx] = 0.0
	pool.yaw[idx] = initial_yaw
	pool.target_yaw[idx] = initial_yaw
	pool.hp[idx] = 100.0
	pool.hurt_timer[idx] = 0.0

	var tint_var := _rng.randf_range(0.88, 1.04)
	pool.tint_r[idx] = clampf(tint_var, 0.85, 1.0)
	pool.tint_g[idx] = clampf(tint_var * _rng.randf_range(0.96, 1.02), 0.82, 1.0)
	pool.tint_b[idx] = clampf(tint_var * _rng.randf_range(0.95, 1.02), 0.82, 1.0)

	var default_anim_id := pool.data.get_anim_id("idle")
	pool.curr_anim_id[idx] = default_anim_id
	pool.prev_anim_id[idx] = default_anim_id
	pool.transition_start_time[idx] = -20.0
	pool.anim_speed_scale[idx] = _rng.randf_range(0.90, 1.12)
	var base_sc: float = float(SPECIES_BASE_SCALE.get(species_id, 1.0))
	pool.inst_scale[idx] = base_sc * _rng.randf_range(0.94, 1.06)

	_apply_state_to_instance(pool, idx, initial_state, false)
	if initial_state == State.FLY or initial_state == State.GLIDE:
		pool.flight_alt[idx] = pool.target_alt[idx]
		pool.pos_y[idx] = ground_y + pool.flight_alt[idx]
	# Desfase inicial aleatorio para animaciones cíclicas (evita sincronización artificial)
	if pool.data.is_anim_looping(pool.curr_anim_id[idx]):
		pool.anim_time_offset[idx] = -_rng.randf_range(0.0, 8.0)

	_write_instance_to_buffer(pool, idx)
	pool.dirty_buffer = true
	return idx


## Genera una manada completa de `herd_count` animales alrededor de `center`.
func spawn_herd(species_id: String, center: Vector3, herd_count: int, radius: float = 20.0, seed_val: int = 12345) -> PackedInt32Array:
	assert(_species_pools.has(species_id), "FaunaEngine: especie no registrada '%s'" % species_id)
	var pool: SpeciesPool = _species_pools[species_id]
	var needed := pool.count + herd_count
	if needed > pool.capacity:
		_ensure_capacity(pool, needed)

	var local_rng := RandomNumberGenerator.new()
	local_rng.seed = seed_val

	var indices := PackedInt32Array()
	indices.resize(herd_count)

	for i in range(herd_count):
		var angle := local_rng.randf_range(0.0, TAU)
		var dist := sqrt(local_rng.randf()) * radius
		var x := center.x + cos(angle) * dist
		var z := center.z + sin(angle) * dist
		var facing := local_rng.randf_range(0.0, TAU)

		var roll := local_rng.randf()
		var init_state := State.IDLE
		if roll < 0.45:
			init_state = State.WALK
		elif roll < 0.72:
			init_state = State.EAT
		elif roll < 0.80:
			init_state = State.RUN

		indices[i] = spawn_instance(species_id, Vector3(x, center.y, z), facing, init_state)

	flush_buffers()
	return indices


## Fuerza una animación concreta (útil para showcases deterministas o control externo).
func set_instance_animation(species_id: String, idx: int, anim_name: String, force_restart: bool = false, fixed_phase_offset: float = 0.0) -> void:
	if not _species_pools.has(species_id):
		return
	var pool: SpeciesPool = _species_pools[species_id]
	if idx < 0 or idx >= pool.count:
		return

	var target_id := pool.data.get_anim_id(anim_name)
	var prev_id := pool.curr_anim_id[idx]
	if prev_id != target_id or force_restart:
		pool.prev_anim_id[idx] = prev_id
		pool.curr_anim_id[idx] = target_id
		pool.transition_start_time[idx] = -20.0 if force_restart else _engine_time
		if pool.data.is_anim_looping(target_id):
			pool.anim_time_offset[idx] = fixed_phase_offset
		else:
			pool.anim_time_offset[idx] = _engine_time - fixed_phase_offset
		pool.anim_speed_scale[idx] = 1.0
		_write_instance_to_buffer(pool, idx)
		pool.dirty_buffer = true


## Pone en huida (`RUN`) a todos los animales vivos dentro de `panic_radius`.
func flee_from_point(world_pos: Vector3, panic_radius: float = 18.0) -> int:
	var affected := 0
	var r_sq := panic_radius * panic_radius
	for pool_var in _species_pools.values():
		var pool: SpeciesPool = pool_var
		for i in range(pool.count):
			if pool.state[i] == State.DEAD:
				continue
			var dx := pool.pos_x[i] - world_pos.x
			var dz := pool.pos_z[i] - world_pos.z
			var d_sq := dx * dx + dz * dz
			if d_sq <= r_sq:
				var away_yaw := atan2(-dx, -dz) + _rng.randf_range(-0.35, 0.35)
				pool.target_yaw[i] = away_yaw
				var panic_state := State.FLY if pool.can_fly else State.RUN
				_apply_state_to_instance(pool, i, panic_state, true)
				pool.state_timer[i] = _rng.randf_range(2.5, 5.0)
				affected += 1
		if affected > 0:
			pool.dirty_buffer = true
	return affected


## Detección de impacto rápida por rayo-esfera sobre los arreglos planos (sin PhysicsBody3D).
func raycast_hit(ray_origin: Vector3, ray_dir: Vector3, max_dist: float = 60.0, hit_radius: float = 0.42) -> Dictionary:
	var dir := ray_dir.normalized()
	var best_t := max_dist
	var best_species := ""
	var best_idx := -1
	var best_pos := Vector3.ZERO
	var r_sq := hit_radius * hit_radius

	for pool_var in _species_pools.values():
		var pool: SpeciesPool = pool_var
		for i in range(pool.count):
			if pool.state[i] == State.DEAD:
				continue
			var center := Vector3(pool.pos_x[i], pool.pos_y[i] + 0.28, pool.pos_z[i])
			var oc := center - ray_origin
			var proj := oc.dot(dir)
			if proj < 0.0 or proj > best_t:
				continue
			var perp_sq := oc.length_squared() - proj * proj
			if perp_sq <= r_sq:
				var hit_t := proj - sqrt(maxf(0.0, r_sq - perp_sq))
				if hit_t >= 0.0 and hit_t < best_t:
					best_t = hit_t
					best_species = pool.species_id
					best_idx = i
					best_pos = center

	return {
		"hit": best_idx >= 0,
		"species_id": best_species,
		"index": best_idx,
		"position": best_pos,
		"distance": best_t if best_idx >= 0 else -1.0,
	}


## Aplica daño a una instancia; dispara HURT + flash rojo o DEAD si HP <= 0.
func apply_damage(species_id: String, idx: int, amount: float, attacker_pos: Vector3 = Vector3.ZERO) -> bool:
	if not _species_pools.has(species_id):
		return false
	var pool: SpeciesPool = _species_pools[species_id]
	if idx < 0 or idx >= pool.count or pool.state[idx] == State.DEAD:
		return false

	pool.hp[idx] = maxf(0.0, pool.hp[idx] - amount)
	pool.hurt_timer[idx] = 0.22

	if pool.hp[idx] <= 0.0:
		_apply_state_to_instance(pool, idx, State.DEAD, true)
	else:
		var dx := pool.pos_x[idx] - attacker_pos.x
		var dz := pool.pos_z[idx] - attacker_pos.z
		if dx * dx + dz * dz > 0.001:
			pool.target_yaw[idx] = atan2(-dx, -dz)
		_apply_state_to_instance(pool, idx, State.HURT, true)

	_write_instance_to_buffer(pool, idx)
	pool.dirty_buffer = true
	return true


## Avanza la simulación y sube los buffers sucios a GPU.
func step_simulation(delta: float) -> void:
	var t0 := Time.get_ticks_usec()
	_engine_time += delta

	for pool_var in _species_pools.values():
		var pool: SpeciesPool = pool_var
		pool.material.set_shader_parameter("engine_time", _engine_time)

		if pool.count == 0:
			continue

		if enable_ai:
			_update_pool_ai(pool, delta)
			pool.dirty_buffer = true
		elif pool.hurt_timer.size() > 0:
			for i in range(pool.count):
				if pool.hurt_timer[i] > 0.0:
					pool.hurt_timer[i] = maxf(0.0, pool.hurt_timer[i] - delta)
					_write_instance_to_buffer(pool, i)
					pool.dirty_buffer = true

		if pool.dirty_buffer:
			pool.mm.buffer = pool.gpu_buffer
			pool.dirty_buffer = false

	_last_tick_cpu_ms = float(Time.get_ticks_usec() - t0) / 1000.0


## Fuerza la subida inmediata del buffer a la GPU sin avanzar el reloj.
func flush_buffers() -> void:
	for pool_var in _species_pools.values():
		var pool: SpeciesPool = pool_var
		pool.material.set_shader_parameter("engine_time", _engine_time)
		if pool.dirty_buffer and pool.capacity > 0:
			pool.mm.buffer = pool.gpu_buffer
			pool.dirty_buffer = false


func get_instance_position(species_id: String, idx: int) -> Vector3:
	var pool: SpeciesPool = _species_pools[species_id]
	return Vector3(pool.pos_x[idx], pool.pos_y[idx], pool.pos_z[idx])


func get_instance_state(species_id: String, idx: int) -> int:
	var pool: SpeciesPool = _species_pools[species_id]
	return pool.state[idx]


func get_stats() -> Dictionary:
	var total := 0
	var alive := 0
	var draw_calls := 0
	var tris := 0

	for pool_var in _species_pools.values():
		var pool: SpeciesPool = pool_var
		if pool.count > 0:
			draw_calls += 1
			total += pool.count
			for i in range(pool.count):
				if pool.state[i] != State.DEAD:
					alive += 1
			var mesh: ArrayMesh = pool.data.vat_mesh
			if mesh != null and mesh.get_surface_count() > 0:
				var arrays := mesh.surface_get_arrays(0)
				if arrays.size() > Mesh.ARRAY_INDEX and arrays[Mesh.ARRAY_INDEX] != null:
					tris += (arrays[Mesh.ARRAY_INDEX].size() / 3) * pool.count

	return {
		"species_count": _species_pools.size(),
		"total_instances": total,
		"alive_instances": alive,
		"draw_calls": draw_calls,
		"last_tick_cpu_ms": _last_tick_cpu_ms,
		"triangles_rendered": tris,
	}


func clear_all() -> void:
	for pool_var in _species_pools.values():
		var pool: SpeciesPool = pool_var
		pool.count = 0
		pool.mm.visible_instance_count = 0
		pool.dirty_buffer = false


func _update_pool_ai(pool: SpeciesPool, delta: float) -> void:
	var count := pool.count
	var buf := pool.gpu_buffer
	var pos_x := pool.pos_x
	var pos_y := pool.pos_y
	var pos_z := pool.pos_z
	var flight_alts := pool.flight_alt
	var target_alts := pool.target_alt
	var can_fly := pool.can_fly
	var yaws := pool.yaw
	var target_yaws := pool.target_yaw
	var speeds := pool.move_speed
	var timers := pool.state_timer
	var hurts := pool.hurt_timer
	var states := pool.state
	var curr_anims := pool.curr_anim_id
	var prev_anims := pool.prev_anim_id
	var offsets := pool.anim_time_offset
	var trans_starts := pool.transition_start_time
	var anim_speeds := pool.anim_speed_scale
	var tint_r := pool.tint_r
	var tint_g := pool.tint_g
	var tint_b := pool.tint_b
	var scales := pool.inst_scale
	var start_frames := pool.anim_start_frames
	var signed_counts := pool.anim_signed_counts
	var base_fps := pool.anim_base_fps

	var has_terrain_cb := terrain_height_callable.is_valid()
	var max_r_sq := wander_bounds_radius * wander_bounds_radius
	var turn_rate := 5.5 * delta

	for i in range(count):
		var st := states[i]
		if hurts[i] > 0.0:
			hurts[i] = maxf(0.0, hurts[i] - delta)

		if st != State.DEAD:
			timers[i] -= delta
			if timers[i] <= 0.0:
				_pick_next_ai_state(pool, i, st)
				st = states[i]

			if st == State.GLIDE:
				# Giro amplio en térmicas al planear
				target_yaws[i] += 0.38 * delta

			var spd := speeds[i]
			if spd > 0.001:
				var cy := yaws[i]
				var ty := target_yaws[i]
				var diff := fposmod(ty - cy + PI, TAU) - PI
				var turn_lim := (2.2 * delta) if (st == State.FLY or st == State.GLIDE) else turn_rate
				cy += clampf(diff, -turn_lim, turn_lim)
				yaws[i] = cy

				# El modelo mira hacia -Z cuando yaw=0: forward = (-sin(yaw), 0, -cos(yaw))
				var nx := pos_x[i] - sin(cy) * spd * delta
				var nz := pos_z[i] - cos(cy) * spd * delta

				var dx_c := nx - wander_center.x
				var dz_c := nz - wander_center.z
				if dx_c * dx_c + dz_c * dz_c > max_r_sq:
					target_yaws[i] = atan2(dx_c, dz_c)

				pos_x[i] = nx
				pos_z[i] = nz

			if can_fly:
				var desired_alt := target_alts[i]
				var alt := flight_alts[i]
				var climb_spd := 3.2 if desired_alt > alt else 2.6
				alt = move_toward(alt, desired_alt, climb_spd * delta)
				flight_alts[i] = alt
				var gy := float(terrain_height_callable.call(pos_x[i], pos_z[i])) if has_terrain_cb else default_ground_y
				pos_y[i] = gy + alt
			elif spd > 0.001:
				if has_terrain_cb:
					pos_y[i] = float(terrain_height_callable.call(pos_x[i], pos_z[i]))
				else:
					pos_y[i] = default_ground_y
		elif can_fly and flight_alts[i] > 0.0:
			flight_alts[i] = maxf(0.0, flight_alts[i] - 9.5 * delta)
			var gy_d := float(terrain_height_callable.call(pos_x[i], pos_z[i])) if has_terrain_cb else default_ground_y
			pos_y[i] = gy_d + flight_alts[i]

		# Empaque directo en bloque (20 floats) sin asignaciones temporales
		var cyaw := yaws[i]
		var sc := scales[i]
		var c := cos(cyaw) * sc
		var s := sin(cyaw) * sc
		var b := i * FLOATS_PER_INSTANCE

		buf[b + 0] = c
		buf[b + 1] = 0.0
		buf[b + 2] = s
		buf[b + 3] = pos_x[i]

		buf[b + 4] = 0.0
		buf[b + 5] = sc
		buf[b + 6] = 0.0
		buf[b + 7] = pos_y[i]

		buf[b + 8] = -s
		buf[b + 9] = 0.0
		buf[b + 10] = c
		buf[b + 11] = pos_z[i]

		buf[b + 12] = tint_r[i]
		buf[b + 13] = tint_g[i]
		buf[b + 14] = tint_b[i]
		buf[b + 15] = 1.0 if hurts[i] > 0.0 else 0.0

		var aid := clampi(curr_anims[i], 0, FaunaSpeciesData.MAX_ANIMATIONS - 1)
		buf[b + 16] = start_frames[aid]
		buf[b + 17] = signed_counts[aid]
		buf[b + 18] = base_fps[aid] * anim_speeds[i]
		buf[b + 19] = offsets[i]


func _pick_next_ai_state(pool: SpeciesPool, idx: int, current_state: int) -> void:
	if current_state == State.HURT:
		pool.target_yaw[idx] = pool.yaw[idx] + _rng.randf_range(-0.6, 0.6)
		_apply_state_to_instance(pool, idx, State.FLY if pool.can_fly else State.RUN, true)
		pool.state_timer[idx] = _rng.randf_range(2.2, 4.2)
		return

	if pool.can_fly:
		if current_state == State.FLY:
			if _rng.randf() < 0.72 and pool.data.has_animation("glide"):
				_apply_state_to_instance(pool, idx, State.GLIDE, true)
			else:
				pool.target_yaw[idx] = _rng.randf_range(0.0, TAU)
				_apply_state_to_instance(pool, idx, State.FLY, true)
			return
		if current_state == State.GLIDE:
			var air_roll := _rng.randf()
			if air_roll < 0.45:
				_apply_state_to_instance(pool, idx, State.FLY, true)
			elif air_roll < 0.80:
				pool.target_yaw[idx] = pool.yaw[idx] + _rng.randf_range(-1.2, 1.2)
				_apply_state_to_instance(pool, idx, State.GLIDE, true)
			else:
				_apply_state_to_instance(pool, idx, State.IDLE, true)
			return

	if current_state == State.OINK:
		_apply_state_to_instance(pool, idx, State.IDLE, true)
		return

	if current_state == State.RUN:
		_apply_state_to_instance(pool, idx, State.WALK, true)
		return

	var roll := _rng.randf()
	if pool.can_fly and roll < 0.24:
		pool.target_yaw[idx] = _rng.randf_range(0.0, TAU)
		_apply_state_to_instance(pool, idx, State.FLY, true)
	elif roll < 0.42:
		pool.target_yaw[idx] = _rng.randf_range(0.0, TAU)
		_apply_state_to_instance(pool, idx, State.WALK, true)
	elif roll < 0.68:
		_apply_state_to_instance(pool, idx, State.EAT, true)
	elif roll < 0.80:
		_apply_state_to_instance(pool, idx, State.OINK, true)
	else:
		_apply_state_to_instance(pool, idx, State.IDLE, true)


func _apply_state_to_instance(pool: SpeciesPool, idx: int, new_state: int, with_blend: bool) -> void:
	pool.state[idx] = new_state
	var anim_name := "idle"
	var speed := 0.0
	var timer := 2.0

	match new_state:
		State.IDLE:
			anim_name = "idle"
			speed = 0.0
			timer = _rng.randf_range(1.6, 4.2)
		State.WALK:
			anim_name = "walk"
			speed = 1.15 * pool.anim_speed_scale[idx]
			timer = _rng.randf_range(2.5, 6.0)
		State.RUN:
			anim_name = "run"
			speed = 3.20 * pool.anim_speed_scale[idx]
			timer = _rng.randf_range(1.8, 3.5)
		State.EAT:
			anim_name = "eat"
			speed = 0.0
			timer = _rng.randf_range(2.0, 4.5)
		State.OINK:
			if pool.data.has_animation("oink"):
				anim_name = "oink"
			elif pool.data.has_animation("moo"):
				anim_name = "moo"
			elif pool.data.has_animation("cluck"):
				anim_name = "cluck"
			elif pool.data.has_animation("squeak"):
				anim_name = "squeak"
			elif pool.data.has_animation("roar"):
				anim_name = "roar"
			elif pool.data.has_animation("bark"):
				anim_name = "bark"
			elif pool.data.has_animation("squawk"):
				anim_name = "squawk"
			elif pool.data.has_animation("caw"):
				anim_name = "caw"
			elif pool.data.has_animation("coo"):
				anim_name = "coo"
			elif pool.data.has_animation("hoot"):
				anim_name = "hoot"
			else:
				anim_name = "idle"
			speed = 0.0
			timer = pool.data.get_anim_duration(anim_name) + 0.1
		State.HURT:
			anim_name = "hurt"
			speed = 0.0
			timer = pool.data.get_anim_duration("hurt")
		State.DEAD:
			anim_name = "death"
			speed = 0.0
			timer = 999999.0
		State.FLY:
			anim_name = "fly" if pool.data.has_animation("fly") else "run"
			speed = 5.6 * pool.anim_speed_scale[idx]
			timer = _rng.randf_range(2.4, 4.8)
			pool.target_alt[idx] = maxf(pool.flight_alt[idx], _rng.randf_range(7.0, 14.0))
		State.GLIDE:
			anim_name = "glide" if pool.data.has_animation("glide") else ("fly" if pool.data.has_animation("fly") else "idle")
			speed = 6.2 * pool.anim_speed_scale[idx]
			timer = _rng.randf_range(4.0, 8.5)
			if pool.target_alt[idx] < 5.0:
				pool.target_alt[idx] = _rng.randf_range(8.0, 16.0)

	if new_state in [State.IDLE, State.WALK, State.RUN, State.EAT, State.OINK, State.HURT, State.DEAD]:
		pool.target_alt[idx] = 0.0

	pool.move_speed[idx] = speed
	pool.state_timer[idx] = timer

	var new_anim_id := pool.data.get_anim_id(anim_name)
	var old_anim_id := pool.curr_anim_id[idx]
	if old_anim_id != new_anim_id or new_state in [State.OINK, State.HURT, State.DEAD]:
		pool.prev_anim_id[idx] = old_anim_id
		pool.curr_anim_id[idx] = new_anim_id
		pool.transition_start_time[idx] = _engine_time if with_blend else -20.0
		if pool.data.is_anim_looping(new_anim_id):
			pool.anim_time_offset[idx] = -_rng.randf_range(0.0, 4.0)
		else:
			pool.anim_time_offset[idx] = _engine_time


func _write_instance_to_buffer(pool: SpeciesPool, idx: int) -> void:
	var cyaw := pool.yaw[idx]
	var sc := pool.inst_scale[idx]
	var c := cos(cyaw) * sc
	var s := sin(cyaw) * sc
	var b := idx * FLOATS_PER_INSTANCE
	var buf := pool.gpu_buffer

	buf[b + 0] = c
	buf[b + 1] = 0.0
	buf[b + 2] = s
	buf[b + 3] = pool.pos_x[idx]

	buf[b + 4] = 0.0
	buf[b + 5] = sc
	buf[b + 6] = 0.0
	buf[b + 7] = pool.pos_y[idx]

	buf[b + 8] = -s
	buf[b + 9] = 0.0
	buf[b + 10] = c
	buf[b + 11] = pool.pos_z[idx]

	buf[b + 12] = pool.tint_r[idx]
	buf[b + 13] = pool.tint_g[idx]
	buf[b + 14] = pool.tint_b[idx]
	buf[b + 15] = 1.0 if pool.hurt_timer[idx] > 0.0 else 0.0

	var aid := clampi(pool.curr_anim_id[idx], 0, FaunaSpeciesData.MAX_ANIMATIONS - 1)
	buf[b + 16] = pool.anim_start_frames[aid]
	buf[b + 17] = pool.anim_signed_counts[aid]
	buf[b + 18] = pool.anim_base_fps[aid] * pool.anim_speed_scale[idx]
	buf[b + 19] = pool.anim_time_offset[idx]


func _ensure_capacity(pool: SpeciesPool, new_cap: int) -> void:
	var old_cap := pool.capacity
	if new_cap <= old_cap:
		return

	pool.capacity = new_cap
	pool.pos_x.resize(new_cap)
	pool.pos_y.resize(new_cap)
	pool.pos_z.resize(new_cap)
	pool.flight_alt.resize(new_cap)
	pool.target_alt.resize(new_cap)
	pool.yaw.resize(new_cap)
	pool.target_yaw.resize(new_cap)
	pool.move_speed.resize(new_cap)
	pool.state_timer.resize(new_cap)
	pool.hp.resize(new_cap)
	pool.hurt_timer.resize(new_cap)
	pool.anim_time_offset.resize(new_cap)
	pool.transition_start_time.resize(new_cap)
	pool.anim_speed_scale.resize(new_cap)
	pool.tint_r.resize(new_cap)
	pool.tint_g.resize(new_cap)
	pool.tint_b.resize(new_cap)
	pool.inst_scale.resize(new_cap)
	for i in range(old_cap, new_cap):
		pool.inst_scale[i] = 1.0

	pool.state.resize(new_cap)
	pool.curr_anim_id.resize(new_cap)
	pool.prev_anim_id.resize(new_cap)

	pool.gpu_buffer.resize(new_cap * FLOATS_PER_INSTANCE)
	# Inicializar slots inactivos con matriz identidad válida para evitar NaN
	for i in range(old_cap, new_cap):
		var b := i * FLOATS_PER_INSTANCE
		pool.gpu_buffer[b + 0] = 1.0
		pool.gpu_buffer[b + 5] = 1.0
		pool.gpu_buffer[b + 10] = 1.0
		pool.gpu_buffer[b + 12] = 1.0
		pool.gpu_buffer[b + 13] = 1.0
		pool.gpu_buffer[b + 14] = 1.0
		pool.gpu_buffer[b + 15] = 0.0
		pool.gpu_buffer[b + 16] = 0.0
		pool.gpu_buffer[b + 17] = 1.0
		pool.gpu_buffer[b + 18] = 12.0
		pool.gpu_buffer[b + 19] = 0.0

	pool.mm.instance_count = new_cap
	pool.mm.visible_instance_count = pool.count
	pool.mm.buffer = pool.gpu_buffer


func _sample_ground_y(x: float, z: float, fallback_y: float) -> float:
	if terrain_height_callable.is_valid():
		return float(terrain_height_callable.call(x, z))
	return default_ground_y if is_zero_approx(fallback_y) else fallback_y
