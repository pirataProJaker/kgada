class_name FaunaPopulationManager
extends Node3D
## Gestor de población de fauna silvestre y urbana en el mundo (Play Sector X).
## Conecta FaunaEngine (VAT + MultiMesh, 1 draw call por especie) con ChunkManager
## para poblar praderas, bosques y ciudad con vacas, cerdos, gallinas, ratas, osos y jabalíes.

const SPECIES_PATHS := {
	"cow":     "res://assets/fauna/cow/cow_species.res",
	"pig":     "res://assets/fauna/pig/pig_species.res",
	"chicken": "res://assets/fauna/chicken/chicken_species.res",
	"rat":     "res://assets/fauna/rat/rat_species.res",
	"bear":    "res://assets/fauna/bear/bear_species.res",
	"boar":    "res://assets/fauna/boar/boar_species.res",
	"dog":     "res://assets/fauna/dog/dog_species.res",
	"vulture": "res://assets/fauna/vulture/vulture_species.res",
	"crow":    "res://assets/fauna/crow/crow_species.res",
	"pigeon":  "res://assets/fauna/pigeon/pigeon_species.res",
	"owl":     "res://assets/fauna/owl/owl_species.res",
}

const DEFAULT_COUNTS := {
	"cow":     16,
	"pig":     18,
	"chicken": 28,
	"rat":     24,
	"boar":    14,
	"bear":    6,
	"dog":     12,
	"vulture": 10,
	"crow":    14,
	"pigeon":  22,
	"owl":     8,
}

@export var chunk_manager_path: NodePath
@export var enable_fauna: bool = true
@export var active_radius: float = 115.0
@export var relocate_radius: float = 145.0

var fauna_engine: FaunaEngine = null
var _chunk_manager: Node3D = null
var _player: Node3D = null
var _rng := RandomNumberGenerator.new()
var _relocate_timer: float = 0.0
var _spawned: bool = false


func _ready() -> void:
	_chunk_manager = get_node_or_null(chunk_manager_path)
	if not enable_fauna:
		return
	_ensure_engine()


func _ensure_engine() -> void:
	if fauna_engine != null:
		return
	fauna_engine = FaunaEngine.new()
	fauna_engine.name = "FaunaEngine"
	fauna_engine.wander_bounds_radius = active_radius
	fauna_engine.psx_snap_strength = 0.0
	if _chunk_manager != null and _chunk_manager.has_method("sample_terrain_height"):
		fauna_engine.terrain_height_callable = Callable(_chunk_manager, "sample_terrain_height")
	add_child(fauna_engine)

	for sp_id in SPECIES_PATHS.keys():
		var path: String = SPECIES_PATHS[sp_id]
		if ResourceLoader.exists(path):
			var data := load(path) as FaunaSpeciesData
			if data != null:
				var cap: int = maxi(16, int(DEFAULT_COUNTS.get(sp_id, 16)) + 8)
				fauna_engine.register_species(data, cap)
		else:
			push_warning("[FaunaPopulationManager] No se encontró recurso de especie: %s" % path)


## Pobla el mundo alrededor de `center_pos` respetando ciudad vs naturaleza.
func spawn_around(center_pos: Vector3, world_seed: int, player_node: Node3D = null) -> void:
	if not enable_fauna:
		return
	_ensure_engine()
	if _spawned:
		return

	_player = player_node
	_rng.seed = world_seed * 48271 + 9137
	fauna_engine.wander_center = Vector3(center_pos.x, 0.0, center_pos.z)

	# 1) Ratas (ciudad / callejones / cercanía urbana)
	_spawn_herds_for_species("rat", int(DEFAULT_COUNTS["rat"]), 4, center_pos, 14.0, 95.0, true, false)
	# 2) Gallinas (praderas y bordes de ciudad)
	_spawn_herds_for_species("chicken", int(DEFAULT_COUNTS["chicken"]), 5, center_pos, 18.0, 105.0, false, false)
	# 3) Cerdos (praderas y claros)
	_spawn_herds_for_species("pig", int(DEFAULT_COUNTS["pig"]), 3, center_pos, 22.0, 108.0, false, true)
	# 4) Vacas (praderas abiertas fuera de ciudad)
	_spawn_herds_for_species("cow", int(DEFAULT_COUNTS["cow"]), 4, center_pos, 26.0, 112.0, false, true)
	# 5) Jabalíes (bosque y terreno silvestre fuera de ciudad)
	_spawn_herds_for_species("boar", int(DEFAULT_COUNTS["boar"]), 3, center_pos, 34.0, 112.0, false, true)
	# 6) Osos (solitarios o en pareja lejos del centro urbano)
	_spawn_herds_for_species("bear", int(DEFAULT_COUNTS["bear"]), 1, center_pos, 52.0, 115.0, false, true)
	# 7) Perros pastores (cerca de caminos, bordes urbanos y claros)
	_spawn_herds_for_species("dog", int(DEFAULT_COUNTS["dog"]), 2, center_pos, 18.0, 98.0, false, false)
	# 8) Zopilotes (mitad carroñeros en tierra, mitad planeando/volando en el cielo)
	if fauna_engine._species_pools.has("vulture"):
		var v_total := int(DEFAULT_COUNTS["vulture"])
		var v_ground := v_total / 2
		_spawn_herds_for_species("vulture", v_ground, 2, center_pos, 20.0, 108.0, false, false)
		for _vi in range(v_total - v_ground):
			var air_spot := _pick_ecological_spot(center_pos, 18.0, 105.0, false, false)
			var air_state := FaunaEngine.State.GLIDE if _rng.randf() < 0.7 else FaunaEngine.State.FLY
			fauna_engine.spawn_instance("vulture", air_spot, _rng.randf_range(0.0, TAU), air_state)
	# 9) Cuervos (mitad en tierra/ciudad/campos, mitad volando/planeando)
	if fauna_engine._species_pools.has("crow"):
		var c_total := int(DEFAULT_COUNTS["crow"])
		var c_ground := c_total / 2
		_spawn_herds_for_species("crow", c_ground, 3, center_pos, 14.0, 102.0, false, false)
		for _ci in range(c_total - c_ground):
			var c_air_spot := _pick_ecological_spot(center_pos, 14.0, 100.0, false, false)
			var c_air_state := FaunaEngine.State.FLY if _rng.randf() < 0.55 else FaunaEngine.State.GLIDE
			fauna_engine.spawn_instance("crow", c_air_spot, _rng.randf_range(0.0, TAU), c_air_state)
	# 10) Palomas (ciudad / plazas en parvadas + algunas volando/planeando)
	if fauna_engine._species_pools.has("pigeon"):
		var p_total := int(DEFAULT_COUNTS["pigeon"])
		var p_ground := int(p_total * 0.65)
		_spawn_herds_for_species("pigeon", p_ground, 4, center_pos, 12.0, 95.0, true, false)
		for _pi in range(p_total - p_ground):
			var p_air_spot := _pick_ecological_spot(center_pos, 12.0, 95.0, true, false)
			var p_air_state := FaunaEngine.State.FLY if _rng.randf() < 0.60 else FaunaEngine.State.GLIDE
			fauna_engine.spawn_instance("pigeon", p_air_spot, _rng.randf_range(0.0, TAU), p_air_state)
	# 11) Búhos / Lechuzas (bosque y campo abierto: posados + patrullando en vuelo/planeo)
	if fauna_engine._species_pools.has("owl"):
		var o_total := int(DEFAULT_COUNTS["owl"])
		var o_ground := o_total / 2
		_spawn_herds_for_species("owl", o_ground, 1, center_pos, 24.0, 110.0, false, true)
		for _oi in range(o_total - o_ground):
			var o_air_spot := _pick_ecological_spot(center_pos, 22.0, 108.0, false, true)
			var o_air_state := FaunaEngine.State.GLIDE if _rng.randf() < 0.60 else FaunaEngine.State.FLY
			fauna_engine.spawn_instance("owl", o_air_spot, _rng.randf_range(0.0, TAU), o_air_state)

	fauna_engine.flush_buffers()
	_spawned = true
	print("[FaunaPopulationManager] Fauna desplegada: %d animales totales en %d especies." % [
		get_total_animal_count(),
		SPECIES_PATHS.size(),
	])


func _spawn_herds_for_species(
	species_id: String,
	total_count: int,
	herd_size: int,
	origin: Vector3,
	min_r: float,
	max_r: float,
	prefer_city: bool,
	avoid_city: bool
) -> void:
	if not fauna_engine._species_pools.has(species_id):
		return
	var remaining := total_count
	var attempts := 0
	while remaining > 0 and attempts < total_count * 6:
		attempts += 1
		var spot := _pick_ecological_spot(origin, min_r, max_r, prefer_city, avoid_city)
		var group_n := mini(remaining, maxi(1, herd_size + _rng.randi_range(-1, 1)))
		var spread := 5.0 if herd_size <= 2 else 11.0
		fauna_engine.spawn_herd(species_id, spot, group_n, spread, _rng.randi())
		remaining -= group_n


func _pick_ecological_spot(
	origin: Vector3,
	min_r: float,
	max_r: float,
	prefer_city: bool,
	avoid_city: bool
) -> Vector3:
	var fallback := origin
	for _i in range(18):
		var ang := _rng.randf_range(0.0, TAU)
		var dist := _rng.randf_range(min_r, max_r)
		var wx := origin.x + cos(ang) * dist
		var wz := origin.z + sin(ang) * dist
		var in_city := _is_in_city(wx, wz)
		if avoid_city and in_city:
			continue
		if prefer_city and not in_city and _i < 12:
			continue
		var wy := _sample_height(wx, wz)
		return Vector3(wx, wy, wz)
	return Vector3(fallback.x + min_r, _sample_height(fallback.x + min_r, fallback.z), fallback.z)


func _is_in_city(wx: float, wz: float) -> bool:
	if _chunk_manager != null and _chunk_manager.has_method("_is_inside_city_zone"):
		return bool(_chunk_manager.call("_is_inside_city_zone", wx, wz))
	return false


func _sample_height(wx: float, wz: float) -> float:
	if _chunk_manager != null and _chunk_manager.has_method("sample_terrain_height"):
		return float(_chunk_manager.call("sample_terrain_height", wx, wz))
	return 0.0


func _process(delta: float) -> void:
	if not _spawned or fauna_engine == null or _player == null or not is_instance_valid(_player):
		return
	_relocate_timer += delta
	if _relocate_timer < 0.75:
		return
	_relocate_timer = 0.0

	var ppos := _player.global_position
	fauna_engine.wander_center = Vector3(ppos.x, 0.0, ppos.z)
	var max_sq := relocate_radius * relocate_radius
	var relocated := false

	for sp_id in fauna_engine._species_pools.keys():
		var pool: FaunaEngine.SpeciesPool = fauna_engine._species_pools[sp_id]
		var avoid_city: bool = (sp_id == "bear" or sp_id == "boar" or sp_id == "cow" or sp_id == "pig" or sp_id == "owl")
		var prefer_city: bool = (sp_id == "rat")
		for i in range(pool.count):
			if pool.state[i] == FaunaEngine.State.DEAD:
				continue
			var dx := pool.pos_x[i] - ppos.x
			var dz := pool.pos_z[i] - ppos.z
			if dx * dx + dz * dz > max_sq:
				var new_pos := _pick_ecological_spot(ppos, active_radius * 0.58, active_radius * 0.94, prefer_city, avoid_city)
				pool.pos_x[i] = new_pos.x
				pool.pos_y[i] = new_pos.y
				pool.pos_z[i] = new_pos.z
				pool.yaw[i] = _rng.randf_range(0.0, TAU)
				pool.target_yaw[i] = pool.yaw[i]
				pool.dirty_buffer = true
				relocated = true

	if relocated:
		fauna_engine.flush_buffers()


func report_noise(world_pos: Vector3, panic_radius: float = 22.0) -> void:
	if fauna_engine != null:
		fauna_engine.flee_from_point(world_pos, panic_radius)


func get_total_animal_count() -> int:
	if fauna_engine == null:
		return 0
	var total := 0
	for pool_var in fauna_engine._species_pools.values():
		var pool: FaunaEngine.SpeciesPool = pool_var
		total += pool.count
	return total
