extends Node3D
class_name CityWorldSpawner
## Gestor de Asentamientos y Ciudades Procedurales del Mundo.
##
## 1. Streaming por Chunks (+0 Lag):
##    Cada ciudad se descompone espacialmente por coordenadas de chunk (40x40m).
##    Las casas, props urbanos y árboles se montan y desmontan estrictamente
##    cuando el chunk correspondiente entra o sale del radio de visión del jugador.
##    Cuando el jugador está lejos, la ciudad entera se descarga y libera por completo.
##
## 2. Descubrimiento sin Congelamientos (Lazy + Time-Sliced):
##    Al descubrir una región, solo se registran metadatos matemáticos (<0.1 ms).
##    La construcción 3D únicamente inicia cuando el jugador se acerca al radio
##    del asentamiento, escalonada por presupuesto de tiempo (~4 ms/frame) para
##    mantener FPS estables sin trabar el juego.
##
## 3. Múltiples Asentamientos Distribuidos (Estilo Villas de Minecraft):
##    El mundo se organiza en regiones continuas (REGION_SIZE = 800m). Conforme el
##    jugador explora, se evalúan candidatos determinísticos por semilla en cada región.
##
## 4. Generación Estricta en Biomas Planos (BiomeType.MEADOW):
##    Los asentamientos solo se permiten en llanuras y praderas abiertas (MEADOW),
##    verificando además que el desnivel natural en un diámetro de 160m sea <= 8m.

const CITY_SCENE := preload("res://world/city/city_block.tscn")
const ChunkManagerScript := preload("res://world/chunk_manager.gd")
const CityRoadPatternsScript := preload("res://world/city/city_road_patterns.gd")
const ObjectEngineScript := preload("res://world/object_engine/object_engine.gd")
const ObjectBuilderScript := preload("res://world/object_engine/object_builder.gd")
const ElectricSwitchLeverScript := preload("res://world/electricity/electric_switch_lever.gd")

const FOOTPRINT_MARGIN := 40.0
const BLEND_MARGIN := 70.0
const REGION_SIZE := 800.0
const MAX_SETTLEMENT_HEIGHT_VARIANCE := 8.0

## Margen de pre-calentamiento: empieza a construir progresivamente la ciudad antes de entrar al radio de visión (120m)
const WARMUP_MARGIN := 200.0
## Margen de descarga completa: libera todo el árbol de nodos de una ciudad lejana sin chunks montados
const UNLOAD_MARGIN := 280.0
## Presupuesto máximo por fotograma para construir casas/motores sin congelar el hilo principal (microsegundos)
const FRAME_BUILD_BUDGET_USEC := 4500

enum SettlementState {
	UNLOADED = 0,
	HOUSES_BUILDING = 1,
	DECOR_PENDING = 2,
	COMMITTING_ENGINES = 3,
	READY = 4
}

@export var chunk_manager_path: NodePath

## Centro de la ciudad inicial cerca del spawn (mantenido para retrocompatibilidad)
var city_center: Vector2 = Vector2.ZERO

var _world_seed: int = 0
var _chunk_manager: Node3D = null

## Lista de asentamientos activos en el mundo
var _settlements: Array[Dictionary] = []
var _evaluated_regions: Dictionary = {} # Vector2i -> bool
var _city_tree_requests: Dictionary = {} # Vector2i (chunk) -> Array[Dictionary]
var _active_loaded_chunks: Dictionary = {} # Vector2i -> bool
var _next_settlement_id: int = 1
var _unload_check_timer: float = 0.0


func _exit_tree() -> void:
	_free_all_settlements_resources()


func _get_effective_warmup_margin() -> float:
	var view_m := 120.0
	if _chunk_manager != null and is_instance_valid(_chunk_manager) and _chunk_manager.has_method("_get_view_distance"):
		view_m = float(_chunk_manager._get_view_distance()) * 40.0
	return maxf(WARMUP_MARGIN, view_m + 80.0)


func _get_effective_unload_margin() -> float:
	return _get_effective_warmup_margin() + 80.0


func _process(delta: float) -> void:
	if _settlements.is_empty():
		return

	var player_pos: Variant = _get_reference_position_2d()
	if player_pos == null:
		return
	var p2 := player_pos as Vector2
	var warmup_m := _get_effective_warmup_margin()
	var unload_m := _get_effective_unload_margin()

	# 1. Activar pre-calentamiento progresivo en asentamientos cercanos y avanzar 1 paso por frame
	for settlement in _settlements:
		var state: int = int(settlement.get("state", SettlementState.UNLOADED))
		var dist := p2.distance_to(settlement["center"])
		if state == SettlementState.UNLOADED:
			if dist <= float(settlement["outer_radius"]) + warmup_m:
				_begin_settlement_instantiation(settlement, p2)
				break # Reservar el resto del presupuesto al siguiente frame
		elif state != SettlementState.READY:
			_step_settlement_instantiation(settlement, p2)
			break # Máximo 1 asentamiento construyéndose por frame

	# 2. Descarga periódica de asentamientos lejanos para mantener memoria/VRAM y nodos acotados
	_unload_check_timer += delta
	if _unload_check_timer >= 1.0:
		_unload_check_timer = 0.0
		for settlement in _settlements:
			var state: int = int(settlement.get("state", SettlementState.UNLOADED))
			if state == SettlementState.UNLOADED:
				continue
			if not (settlement["loaded_chunk_coords"] as Dictionary).is_empty():
				continue
			var dist := p2.distance_to(settlement["center"])
			if dist > float(settlement["outer_radius"]) + unload_m:
				_unload_settlement_instantiation(settlement)


func _get_reference_position_2d() -> Variant:
	if _chunk_manager != null and is_instance_valid(_chunk_manager):
		var player: Variant = _chunk_manager.get("_local_player")
		if player is Node3D and is_instance_valid(player):
			var gp: Vector3 = (player as Node3D).global_position
			return Vector2(gp.x, gp.z)
	if not _active_loaded_chunks.is_empty():
		var sum := Vector2.ZERO
		var count := 0
		for coord: Vector2i in _active_loaded_chunks:
			sum += Vector2(float(coord.x) * 40.0 + 20.0, float(coord.y) * 40.0 + 20.0)
			count += 1
		if count > 0:
			return sum / float(count)
	return null


## Punto de entrada principal llamado desde world_test.gd
func spawn(world_seed: int) -> void:
	_free_all_settlements_resources()
	_world_seed = world_seed
	_chunk_manager = get_node_or_null(chunk_manager_path)
	if _chunk_manager == null:
		push_warning("[CityWorldSpawner] chunk_manager_path no apunta a un nodo valido.")
		return

	_settlements.clear()
	_evaluated_regions.clear()
	_city_tree_requests.clear()
	_active_loaded_chunks.clear()
	_next_settlement_id = 1

	_spawn_starter_settlement()


func _free_all_settlements_resources() -> void:
	for settlement in _settlements:
		_unload_settlement_instantiation(settlement)


## Genera el asentamiento inicial en un valle o pradera plana cerca del spawn
func _spawn_starter_settlement() -> void:
	var best_pos := Vector2.ZERO
	var found_flat_meadow := false

	# Probar anillos a diferentes distancias seguras del spawn (0,0)
	var candidate_radii := [280.0, 350.0, 420.0]
	for radius in candidate_radii:
		for i in range(12):
			var angle := float(i) * (TAU / 12.0)
			var cand: Vector2 = Vector2(cos(angle), sin(angle)) * radius
			if _is_valid_settlement_location(cand):
				best_pos = cand
				found_flat_meadow = true
				break
		if found_flat_meadow:
			break

	# Fallback de seguridad si el spawn es una zona montañosa extrema
	if not found_flat_meadow:
		var min_variance := 999999.0
		for radius in candidate_radii:
			for i in range(12):
				var angle := float(i) * (TAU / 12.0)
				var cand: Vector2 = Vector2(cos(angle), sin(angle)) * radius
				var h_c: float = _chunk_manager.sample_terrain_height(cand.x, cand.y)
				var h_e: float = _chunk_manager.sample_terrain_height(cand.x + 80.0, cand.y)
				var h_n: float = _chunk_manager.sample_terrain_height(cand.x, cand.y + 80.0)
				var diff := absf(h_e - h_c) + absf(h_n - h_c)
				if diff < min_variance:
					min_variance = diff
					best_pos = cand

	var starter_seed := _derive_city_layout_seed(_world_seed)
	var starter := _register_settlement_metadata(best_pos, starter_seed, true)
	if not starter.is_empty():
		city_center = starter["center"]
		print("[CityWorldSpawner] Asentamiento inicial fijado en (%.1f, %.1f), aplanado %.1f-%.1fm, altura=%.2f" % [
			starter["center"].x, starter["center"].y, starter["inner_radius"], starter["outer_radius"], starter["flat_height"]
		])


## Calcula matemáticamente los radios de aplanado sin instanciar la ciudad 3D (< 0.1 ms).
func _estimate_footprint_radii(city_length: float) -> Dictionary:
	var avenue_cfg := CityRoadPatternsScript.get_avenue_config(CityRoadPatternsScript.AvenueType.DIVIDED_BOULEVARD)
	var hood_cfg := CityRoadPatternsScript.get_neighborhood_config(CityRoadPatternsScript.NeighborhoodPattern.STAGGERED_GRID)
	var edge_pad := maxf(avenue_cfg.roadway_width, hood_cfg.primary_collector_width)
	var side := city_length + edge_pad * 2.0
	var inner_r := (Vector2(side, side) * 0.5).length() + FOOTPRINT_MARGIN
	return {
		"inner_radius": inner_r,
		"outer_radius": inner_r + BLEND_MARGIN
	}


## Registra únicamente los metadatos matemáticos de un asentamiento (sin bloquear el hilo principal).
func _register_settlement_metadata(center: Vector2, seed_val: int, is_starter: bool = false) -> Dictionary:
	if _chunk_manager == null:
		_chunk_manager = get_node_or_null(chunk_manager_path)
		if _chunk_manager == null:
			return {}

	var flat_height: float = _chunk_manager.sample_terrain_height(center.x, center.y)
	flat_height = roundf(flat_height * 2.0) * 0.5 # Alinear a incrementos suaves de medio metro

	var city_len := 360.0 if is_starter else 320.0
	var radii := _estimate_footprint_radii(city_len)

	var s_id := _next_settlement_id
	_next_settlement_id += 1

	var settlement := {
		"id": s_id,
		"seed": seed_val,
		"center": center,
		"city_length": city_len,
		"flat_height": flat_height,
		"inner_radius": radii["inner_radius"],
		"outer_radius": radii["outer_radius"],
		"city_origin": center,
		"city_node": null,
		"house_gen": null,
		"chunk_containers": {},
		"chunk_builders": {},
		"pending_engine_commits": [],
		"loaded_chunk_coords": {},
		"tree_chunk_coords": {},
		"is_road_mounted": false,
		"is_starter": is_starter,
		"is_instantiated": false,
		"state": SettlementState.UNLOADED
	}
	_settlements.append(settlement)
	return settlement


## Paso 0: Instancia únicamente la red vial, camellones y parcelas de la ciudad (sin casas ni árboles 3D).
func _begin_settlement_instantiation(settlement: Dictionary, priority_world_pos: Vector2) -> void:
	if int(settlement.get("state", SettlementState.UNLOADED)) != SettlementState.UNLOADED:
		return

	var center: Vector2 = settlement["center"]
	var seed_val: int = settlement["seed"]
	var flat_height: float = settlement["flat_height"]
	var city_len: float = float(settlement.get("city_length", 320.0))

	var city := CITY_SCENE.instantiate() as CityLayoutGenerator
	if city == null:
		push_warning("[CityWorldSpawner] No se pudo instanciar CityLayoutGenerator.")
		return

	var s_id: int = settlement["id"]
	city.name = "Settlement_%d" % s_id
	city.auto_generate = false
	city.randomize_seed_on_run = false
	city.rng_seed = seed_val
	city.city_length = city_len
	city.neighborhood_blocks_per_side = 2
	city.defer_interior_commit = true
	city.defer_tree_instantiation = true
	city.show_parcel_outlines = false
	city.generate_houses = false
	city.scatter_decorations = false
	add_child(city)
	city.generate_city()

	var city_bounds := city.get_generated_footprint_aabb()
	if city_bounds.size.x <= 0.0 or city_bounds.size.z <= 0.0:
		push_warning("[CityWorldSpawner] No se pudo medir la ciudad generada - cancelando.")
		city.queue_free()
		return

	var local_bounds_center := Vector2(
		city_bounds.position.x + city_bounds.size.x * 0.5,
		city_bounds.position.z + city_bounds.size.z * 0.5
	)
	var city_origin := center - local_bounds_center
	city.position = Vector3(city_origin.x, flat_height, city_origin.y)
	city.visible = false

	# Registrar árboles de camellones sin haber instanciado nodos ProceduralTree
	_register_deferred_trees(settlement, city.deferred_tree_requests, Vector3(city_origin.x, flat_height, city_origin.y))
	city.deferred_tree_requests.clear()

	# Preparar generación progresiva de casas priorizando las más cercanas al jugador
	var house_gen := city.create_house_generator_node()
	settlement["city_origin"] = city_origin
	settlement["city_node"] = city
	settlement["house_gen"] = house_gen
	settlement["chunk_containers"] = {}
	settlement["chunk_builders"] = {}
	settlement["pending_engine_commits"] = []
	settlement["is_instantiated"] = true

	if house_gen != null:
		house_gen.begin_progressive_generation(priority_world_pos - city_origin)
		settlement["state"] = SettlementState.HOUSES_BUILDING
	else:
		settlement["state"] = SettlementState.READY


## Avanza la construcción progresiva de una ciudad respetando el presupuesto de milisegundos por frame.
func _step_settlement_instantiation(settlement: Dictionary, priority_world_pos: Vector2) -> void:
	var state: int = int(settlement.get("state", SettlementState.UNLOADED))
	var city: CityLayoutGenerator = settlement.get("city_node") as CityLayoutGenerator
	if city == null or not is_instance_valid(city):
		settlement["state"] = SettlementState.UNLOADED
		settlement["is_instantiated"] = false
		return

	var city_origin: Vector2 = settlement["city_origin"]
	var flat_height: float = float(settlement["flat_height"])
	var city_base_pos := Vector3(city_origin.x, flat_height, city_origin.y)
	var containers: Dictionary = settlement["chunk_containers"]
	var chunk_builders: Dictionary = settlement["chunk_builders"]

	match state:
		SettlementState.HOUSES_BUILDING:
			var house_gen: HouseGenerator = settlement.get("house_gen") as HouseGenerator
			if house_gen == null or not is_instance_valid(house_gen):
				settlement["state"] = SettlementState.DECOR_PENDING
				return

			var step_res := house_gen.step_progressive_generation(FRAME_BUILD_BUDGET_USEC)
			var built: Array = step_res.get("built", [])
			for item in built:
				var house_node: Node3D = item["house_node"]
				var anchor_pos: Vector3 = item["anchor_pos"]
				var wpos := city_base_pos + anchor_pos
				var chunk_coord := Vector2i(floori(wpos.x / 40.0), floori(wpos.z / 40.0))
				var container := _get_or_create_container(containers, chunk_coord)
				var xf := house_node.transform
				house_gen.remove_child(house_node)
				container.add_child(house_node)
				house_node.transform = xf

				var interior_entry: Dictionary = item.get("interior_entry", {})
				if not interior_entry.is_empty():
					if not chunk_builders.has(chunk_coord):
						chunk_builders[chunk_coord] = ObjectBuilderScript.new()
					(chunk_builders[chunk_coord] as ObjectBuilder).merge_from(interior_entry["builder"])

				if _active_loaded_chunks.has(chunk_coord):
					_mount_chunk_content(settlement, chunk_coord)

			if bool(step_res.get("done", false)):
				house_gen.generated_interior_entries.clear()
				for e_idx in range(house_gen.generated_electrical_entries.size()):
					var entry: Dictionary = house_gen.generated_electrical_entries[e_idx]
					var wpos: Vector3 = city_base_pos + (entry["anchor_pos"] as Vector3)
					var chunk_coord := Vector2i(floori(wpos.x / 40.0), floori(wpos.z / 40.0))
					var container := _get_or_create_container(containers, chunk_coord)
					if not chunk_builders.has(chunk_coord):
						chunk_builders[chunk_coord] = ObjectBuilderScript.new()
					(chunk_builders[chunk_coord] as ObjectBuilder).merge_from(entry["builder"])

					for spec in entry.get("levers", []):
						var lever := ElectricSwitchLeverScript.new()
						lever.name = "SwitchLever_%d_%s" % [e_idx, str(spec.get("slot", "0"))]
						lever.meter_id = str(spec.get("meter_id", "CFE-0000"))
						lever.assigned_house_id = str(spec.get("house_id", ""))
						lever.transform = spec.get("transform", Transform3D.IDENTITY)
						container.add_child(lever)
				house_gen.generated_electrical_entries.clear()
				settlement["state"] = SettlementState.DECOR_PENDING

		SettlementState.DECOR_PENDING:
			city.run_decoration_pass_now()
			var decor_gen: Node = city.get_node_or_null("CityDecoration")
			if decor_gen != null:
				var root_prop_node: Node = decor_gen.get_node_or_null("GeneratedDecorations")
				if root_prop_node != null:
					var props_to_move: Array[Node3D] = []
					for child in root_prop_node.get_children():
						if child is Node3D:
							props_to_move.append(child)
					for prop in props_to_move:
						var ppos := city_base_pos + prop.position
						var chunk_coord := Vector2i(floori(ppos.x / 40.0), floori(ppos.z / 40.0))
						var container := _get_or_create_container(containers, chunk_coord)
						var xf := prop.transform
						root_prop_node.remove_child(prop)
						container.add_child(prop)
						prop.transform = xf

			_register_deferred_trees(settlement, city.deferred_tree_requests, city_base_pos)
			city.deferred_tree_requests.clear()

			var pending_commits: Array[Vector2i] = []
			for coord in chunk_builders.keys():
				pending_commits.append(coord)
			pending_commits.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
				var pa := Vector2(float(a.x) * 40.0 + 20.0, float(a.y) * 40.0 + 20.0)
				var pb := Vector2(float(b.x) * 40.0 + 20.0, float(b.y) * 40.0 + 20.0)
				return pa.distance_squared_to(priority_world_pos) < pb.distance_squared_to(priority_world_pos)
			)
			settlement["pending_engine_commits"] = pending_commits
			settlement["state"] = SettlementState.COMMITTING_ENGINES if not pending_commits.is_empty() else SettlementState.READY
			if settlement["state"] == SettlementState.READY:
				_mount_any_active_chunks(settlement)

		SettlementState.COMMITTING_ENGINES:
			var pending_commits: Array = settlement["pending_engine_commits"]
			var t0 := Time.get_ticks_usec()
			while not pending_commits.is_empty():
				var coord: Vector2i = pending_commits.pop_front()
				var cb: ObjectBuilder = chunk_builders.get(coord, null) as ObjectBuilder
				chunk_builders.erase(coord)
				if cb != null and cb.get_total_instances() > 0:
					var container := _get_or_create_container(containers, coord)
					var chunk_engine := ObjectEngineScript.new()
					chunk_engine.name = "ChunkObjectEngine"
					chunk_engine.visibility_range_end = 0.0
					container.add_child(chunk_engine)
					chunk_engine.commit(cb)
				if _active_loaded_chunks.has(coord):
					_mount_chunk_content(settlement, coord)
				if (Time.get_ticks_usec() - t0) >= FRAME_BUILD_BUDGET_USEC:
					break

			if pending_commits.is_empty():
				chunk_builders.clear()
				settlement["state"] = SettlementState.READY
				_mount_any_active_chunks(settlement)


func _mount_any_active_chunks(settlement: Dictionary) -> void:
	var containers: Dictionary = settlement["chunk_containers"]
	for coord in _active_loaded_chunks.keys():
		if containers.has(coord):
			_mount_chunk_content(settlement, coord)


func _register_deferred_trees(settlement: Dictionary, requests: Array, city_base_pos: Vector3) -> void:
	if requests.is_empty():
		return
	var s_id: int = int(settlement["id"])
	var touched_chunks: Dictionary = {}
	var tree_chunks: Dictionary = settlement["tree_chunk_coords"]

	for req in requests:
		var gpos: Vector3 = city_base_pos + (req["pos"] as Vector3)
		var chunk_coord := Vector2i(floori(gpos.x / 40.0), floori(gpos.z / 40.0))
		if not _city_tree_requests.has(chunk_coord):
			_city_tree_requests[chunk_coord] = []
		var entry := {
			"pos": gpos,
			"profile_id": str(req.get("profile_id", "classic_oak")),
			"scale": float(req.get("scale", 1.0)),
			"rotation_y": float(req.get("rotation_y", 0.0)),
			"is_city_tree": true,
			"settlement_id": s_id
		}
		_city_tree_requests[chunk_coord].append(entry)
		tree_chunks[chunk_coord] = true
		if not touched_chunks.has(chunk_coord):
			touched_chunks[chunk_coord] = []
		(touched_chunks[chunk_coord] as Array).append(entry)

	if _chunk_manager != null and is_instance_valid(_chunk_manager) and _chunk_manager.has_method("enqueue_city_trees"):
		for coord in touched_chunks:
			if _active_loaded_chunks.has(coord):
				_chunk_manager.enqueue_city_trees(coord, touched_chunks[coord])


func _unload_settlement_instantiation(settlement: Dictionary) -> void:
	var containers: Dictionary = settlement.get("chunk_containers", {})
	var city_node: Node3D = settlement.get("city_node", null) as Node3D

	# Liberar contenedores que están desmontados del SceneTree (evita fugas de nodos huérfanos)
	for coord in containers.keys():
		var container: Node3D = containers[coord] as Node3D
		if container != null and is_instance_valid(container):
			if container.get_parent() == null:
				container.queue_free()
	containers.clear()

	if city_node != null and is_instance_valid(city_node):
		if city_node.get_parent() != null:
			city_node.get_parent().remove_child(city_node)
		city_node.queue_free()

	var s_id: int = int(settlement.get("id", -1))
	var tree_chunks: Dictionary = settlement.get("tree_chunk_coords", {})
	for coord in tree_chunks.keys():
		if _city_tree_requests.has(coord):
			var filtered: Array = []
			for entry in _city_tree_requests[coord]:
				if int(entry.get("settlement_id", -1)) != s_id:
					filtered.append(entry)
			if filtered.is_empty():
				_city_tree_requests.erase(coord)
			else:
				_city_tree_requests[coord] = filtered
	tree_chunks.clear()

	(settlement["chunk_builders"] as Dictionary).clear()
	(settlement["pending_engine_commits"] as Array).clear()
	(settlement["loaded_chunk_coords"] as Dictionary).clear()
	settlement["city_node"] = null
	settlement["house_gen"] = null
	settlement["is_road_mounted"] = false
	settlement["is_instantiated"] = false
	settlement["state"] = SettlementState.UNLOADED


func _get_or_create_container(containers: Dictionary, chunk_coord: Vector2i) -> Node3D:
	if containers.has(chunk_coord):
		return containers[chunk_coord]
	var c := Node3D.new()
	c.name = "ChunkContent_%d_%d" % [chunk_coord.x, chunk_coord.y]
	containers[chunk_coord] = c
	return c


## Valida si una posición es bioma plano apto para una ciudad
func _is_valid_settlement_location(pos: Vector2) -> bool:
	if _chunk_manager == null:
		_chunk_manager = get_node_or_null(chunk_manager_path)
		if _chunk_manager == null:
			return false

	# 1. Separación mínima entre asentamientos (mínimo 850m para evitar solapamiento de zonas de aplanado)
	for existing in _settlements:
		if pos.distance_to(existing["center"]) < 850.0:
			return false

	# 2. Bioma estricto: Todo el perímetro debe ser MEADOW (pradera abierta / llano verde)
	var test_offsets := [
		Vector2.ZERO,
		Vector2(140.0, 0.0), Vector2(-140.0, 0.0),
		Vector2(0.0, 140.0), Vector2(0.0, -140.0),
		Vector2(100.0, 100.0), Vector2(-100.0, -100.0),
		Vector2(100.0, -100.0), Vector2(-100.0, 100.0),
		Vector2(70.0, 0.0), Vector2(-70.0, 0.0),
		Vector2(0.0, 70.0), Vector2(0.0, -70.0)
	]
	for off in test_offsets:
		var biome: int = ChunkManagerScript.get_biome_type(pos.x + off.x, pos.y + off.y)
		if biome != ChunkManagerScript.BiomeType.MEADOW:
			return false

	# 3. Desnivel natural suave: máx 8m de variación en 280m de diámetro
	var h_center: float = _chunk_manager.sample_terrain_height(pos.x, pos.y)
	var min_h := h_center
	var max_h := h_center
	for off in test_offsets:
		var h: float = _chunk_manager.sample_terrain_height(pos.x + off.x, pos.y + off.y)
		min_h = minf(min_h, h)
		max_h = maxf(max_h, h)

	return (max_h - min_h) <= MAX_SETTLEMENT_HEIGHT_VARIANCE


## Evalúa determinísticamente si una región del mundo contiene un asentamiento (sin instanciarlo aún)
func _evaluate_region(region_coord: Vector2i) -> void:
	if _evaluated_regions.has(region_coord):
		return
	_evaluated_regions[region_coord] = true

	# La región (0, 0) está reservada para el Starter Settlement
	if region_coord == Vector2i.ZERO:
		return

	var rng := RandomNumberGenerator.new()
	rng.seed = hash(region_coord) ^ (_world_seed * 7919 + 54321)

	# 50% de probabilidad de tener un asentamiento en una región
	if rng.randf() > 0.50:
		return

	var margin := 220.0
	var cand_x := region_coord.x * REGION_SIZE + rng.randf_range(margin, REGION_SIZE - margin)
	var cand_z := region_coord.y * REGION_SIZE + rng.randf_range(margin, REGION_SIZE - margin)
	var cand_pos := Vector2(cand_x, cand_z)

	# Validar que caiga en pradera plana
	if not _is_valid_settlement_location(cand_pos):
		return

	var settlement_seed := rng.randi()
	var s := _register_settlement_metadata(cand_pos, settlement_seed, false)
	if not s.is_empty():
		print("[CityWorldSpawner] Asentamiento descubierto en region %s en (%.1f, %.1f), aplanado=%.1f-%.1fm, alt=%.2f" % [
			region_coord, s["center"].x, s["center"].y, s["inner_radius"], s["outer_radius"], s["flat_height"]
		])


# ==============================================================================
# API PÚBLICA PARA CHUNK_MANAGER
# ==============================================================================

## Devuelve los parámetros de aplanado si el punto está dentro de la influencia
## de algún asentamiento (o evalúa regiones cercanas si aún no se han descubierto)
func get_settlement_near(world_x: float, world_z: float) -> Dictionary:
	var rx := floori(world_x / REGION_SIZE)
	var rz := floori(world_z / REGION_SIZE)
	for dz in range(-1, 2):
		for dx in range(-1, 2):
			_evaluate_region(Vector2i(rx + dx, rz + dz))

	var p := Vector2(world_x, world_z)
	var closest_settlement: Dictionary = {}
	var min_dist := INF

	for settlement in _settlements:
		var dist := p.distance_to(settlement["center"])
		var max_range: float = settlement["outer_radius"] + 32.0
		if dist <= max_range and dist < min_dist:
			min_dist = dist
			closest_settlement = settlement

	if not closest_settlement.is_empty():
		return {
			"center": closest_settlement["center"],
			"inner_radius": closest_settlement["inner_radius"],
			"outer_radius": closest_settlement["outer_radius"],
			"flat_height": closest_settlement["flat_height"]
		}

	return { "inner_radius": 0.0 }


## Devuelve la información de la ciudad más cercana a una posición del mundo dada.
func get_nearest_settlement(world_x: float, world_z: float) -> Dictionary:
	var rx := floori(world_x / REGION_SIZE)
	var rz := floori(world_z / REGION_SIZE)
	for dz in range(-1, 2):
		for dx in range(-1, 2):
			_evaluate_region(Vector2i(rx + dx, rz + dz))

	var p := Vector2(world_x, world_z)
	var best: Dictionary = {}
	var min_dist := INF

	for s in _settlements:
		var d := p.distance_to(s["center"])
		if d < min_dist:
			min_dist = d
			best = s

	if best.is_empty():
		for dz in range(-2, 3):
			for dx in range(-2, 3):
				_evaluate_region(Vector2i(rx + dx, rz + dz))
		for s in _settlements:
			var d := p.distance_to(s["center"])
			if d < min_dist:
				min_dist = d
				best = s

	if best.is_empty():
		return {}

	return {
		"id": best["id"],
		"center": best["center"],
		"flat_height": best["flat_height"],
		"inner_radius": best["inner_radius"],
		"outer_radius": best["outer_radius"],
		"distance": min_dist
	}


## Comprueba si un punto cae dentro de la zona urbana estricta de cualquier ciudad
func is_inside_city_zone(world_x: float, world_z: float) -> bool:
	var p := Vector2(world_x, world_z)
	for settlement in _settlements:
		if p.distance_to(settlement["center"]) <= settlement["inner_radius"]:
			return true
	return false


## Inicia la preparación progresiva (no bloqueante) si un chunk entra en rango de una ciudad
func _request_settlement_warmup_near_chunk(coord: Vector2i) -> void:
	var chunk_center := Vector2(float(coord.x) * 40.0 + 20.0, float(coord.y) * 40.0 + 20.0)
	var warmup_m := _get_effective_warmup_margin()
	for settlement in _settlements:
		if int(settlement.get("state", SettlementState.UNLOADED)) == SettlementState.UNLOADED:
			var dist := chunk_center.distance_to(settlement["center"])
			if dist <= float(settlement["outer_radius"]) + warmup_m:
				_begin_settlement_instantiation(settlement, chunk_center)


## Indica si la ciudad tiene árboles procedurales registrados para este chunk
func has_city_trees_for_chunk(coord: Vector2i) -> bool:
	return _city_tree_requests.has(coord) and not _city_tree_requests[coord].is_empty()


## Devuelve la lista de árboles procedurales específicos de la ciudad para este chunk
func get_city_trees_for_chunk(coord: Vector2i) -> Array:
	return _city_tree_requests.get(coord, [])


## Notificación de ChunkManager: un chunk ha sido construido y añadido al SceneTree
func on_chunk_loaded(coord: Vector2i, _chunk_node: Node3D) -> void:
	_active_loaded_chunks[coord] = true
	_request_settlement_warmup_near_chunk(coord)
	for settlement in _settlements:
		if settlement.get("is_instantiated", false) and settlement["chunk_containers"].has(coord):
			_mount_chunk_content(settlement, coord)


## Notificación de ChunkManager: un chunk ha sido descargado y eliminado del SceneTree
func on_chunk_unloaded(coord: Vector2i) -> void:
	_active_loaded_chunks.erase(coord)
	for settlement in _settlements:
		if settlement.get("is_instantiated", false) and settlement["chunk_containers"].has(coord):
			_unmount_chunk_content(settlement, coord)


func _mount_chunk_content(settlement: Dictionary, coord: Vector2i) -> void:
	var container: Node3D = settlement["chunk_containers"].get(coord)
	if container == null or not is_instance_valid(container):
		return

	var city_node: Node3D = settlement["city_node"]
	if container.get_parent() == null and is_instance_valid(city_node):
		city_node.add_child(container)

	settlement["loaded_chunk_coords"][coord] = true
	if not settlement["is_road_mounted"] and is_instance_valid(city_node):
		city_node.visible = true
		settlement["is_road_mounted"] = true


func _unmount_chunk_content(settlement: Dictionary, coord: Vector2i) -> void:
	var container: Node3D = settlement["chunk_containers"].get(coord)
	var city_node: Node3D = settlement["city_node"]
	if container != null and is_instance_valid(container) and is_instance_valid(city_node) and container.get_parent() == city_node:
		city_node.remove_child(container)

	settlement["loaded_chunk_coords"].erase(coord)
	if settlement["loaded_chunk_coords"].is_empty() and is_instance_valid(city_node):
		city_node.visible = false
		settlement["is_road_mounted"] = false


func _derive_city_layout_seed(world_seed: int) -> int:
	return world_seed * 486187739 + 1000003
