extends Node3D
class_name HouseGenerator
## Generador procedural modular de casas desde cero para Play Sector X.
## Construye residencias con lógica arquitectónica humana y zonificación de colonias:
## - COLONIA_VIEJA: Casas adosadas pared con pared (100% ancho del lote), muros ciegos laterales,
##   alturas y estilos variados, distribución con recámaras al patio trasero sin pasillo en medio.
## - COLONIA_NUEVA: Casas de fraccionamiento / Infonavit serializadas, mismo estilo y tamaño en la manzana,
##   pasillo lateral exterior de servicio (1m), retiro frontal para cochera, sin pasillos en medio.
## - ZONA_X: Residencias de lujo en terrenos enormes, casas aisladas con jardines a los 4 vientos,
##   techos altos, ventanales panorámicos y arquitectura única.
##
## Geometría 100% GPU Instanced (MultiMeshInstance3D con 1 solo Draw Call por casa).
## Vanos de puertas y ventanas cortados limpiamente sin booleanos CSG y con colisión física exacta.

const CityTextureManager = preload("res://world/city/city_texture_manager.gd")
const WindowGrilleSystem = preload("res://world/building/window_grille_system.gd")
const StairModuleScript = preload("res://world/building/stair_module.gd")
const CommercialPropsBuilder = preload("res://world/building/commercial_props_builder.gd")
const ProceduralTree = preload("res://world/procedural_trees/procedural_tree.gd")
const HouseFurniturePlannerScript = preload("res://world/furniture/house_furniture_planner.gd")
const ObjectEngineScript = preload("res://world/object_engine/object_engine.gd")
const ObjectBuilderScript = preload("res://world/object_engine/object_builder.gd")
const StairRecipeScript = preload("res://world/object_engine/recipes/stair_recipe.gd")
const ElectricServicePillarRecipeScript = preload("res://world/object_engine/recipes/electric_service_pillar_recipe.gd")
const ElectricSwitchLeverScript = preload("res://world/electricity/electric_switch_lever.gd")

enum HouseZoneType {
	COLONIA_VIEJA = 0, # Barrio tradicional: pared con pared, estilos y colores variados
	COLONIA_NUEVA = 1, # Fraccionamiento Infonavit: casas serializadas idénticas
	ZONA_X = 2,        # Mansión / Riquillos: terreno enorme, aislada con jardines a 4 vientos
	COMMERCIAL = 3     # Tienda de conveniencia / OTXO comercial
}

# Alias para compatibilidad con código existente
enum HouseTier {
	POOR = 0,
	MIDDLE = 1,
	RICH = 2
}

# Configuración pública consumida por CityLayoutGenerator
@export var auto_generate: bool = true
@export var parcel_source_path: NodePath = NodePath("..")
@export var house_count: int = 0
@export var randomize_seed_on_run: bool = false
@export var rng_seed: int = 1009
@export var show_debug_labels: bool = false
@export var show_roofs: bool = true
@export var show_fences: bool = false # BARDAS ELIMINADAS POR DIRECTIVA
@export_range(0.0, 1.0, 0.05) var fence_probability: float = 0.0
@export_range(0.0, 1.0, 0.05) var vacant_lot_probability: float = 0.12
@export var front_yard_depth: float = 3.5
@export var rear_yard_depth: float = 3.0
@export var generate_interiors: bool = true
@export var generate_stairs: bool = true
@export var generate_window_grilles: bool = true
@export var generate_electrical_infrastructure: bool = true
@export var defer_object_engine_commit: bool = false

# Datos públicos consumidos por CityDecoration y CityWorldSpawner
var generated_houses: Array[Dictionary] = []
var vacant_parcels: Array[Dictionary] = []
var generated_interior_entries: Array[Dictionary] = []
var generated_electrical_entries: Array[Dictionary] = []

# Malla base compartida para GPU Instancing
static var _unit_box_mesh: BoxMesh = null
static var _house_material: StandardMaterial3D = null
static var _mat_solid: StandardMaterial3D = null
static var _mat_glass: StandardMaterial3D = null
static var _house_engine = null

var _rng: RandomNumberGenerator
var _pending_parcel_jobs: Array[Dictionary] = []
var _progressive_active: bool = false
var _progressive_finished: bool = false


func _ready() -> void:
	_init_shared_resources()
	if auto_generate:
		generate_houses()


static func _init_shared_resources() -> void:
	if ClassDB.class_exists("ProceduralHouseEngine") and _house_engine == null:
		_house_engine = ClassDB.instantiate("ProceduralHouseEngine")

	CityTextureManager.ensure_initialized()

	if _unit_box_mesh == null:
		_unit_box_mesh = BoxMesh.new()
		_unit_box_mesh.size = Vector3(1.0, 1.0, 1.0)

	if _house_material == null:
		_house_material = StandardMaterial3D.new()
		_house_material.shading_mode = BaseMaterial3D.SHADING_MODE_PER_PIXEL
		_house_material.specular_mode = BaseMaterial3D.SPECULAR_SCHLICK_GGX
		_house_material.vertex_color_use_as_albedo = true
		_house_material.roughness = 0.88
		_house_material.metallic = 0.02
		_house_material.cull_mode = BaseMaterial3D.CULL_DISABLED

	if _mat_solid == null:
		_mat_solid = StandardMaterial3D.new()
		_mat_solid.shading_mode = BaseMaterial3D.SHADING_MODE_PER_PIXEL
		_mat_solid.specular_mode = BaseMaterial3D.SPECULAR_SCHLICK_GGX
		_mat_solid.vertex_color_use_as_albedo = true
		_mat_solid.roughness = 0.88
		_mat_solid.metallic = 0.05
		_mat_solid.cull_mode = BaseMaterial3D.CULL_BACK

	if _mat_glass == null:
		_mat_glass = StandardMaterial3D.new()
		_mat_glass.vertex_color_use_as_albedo = true
		_mat_glass.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_mat_glass.albedo_color = Color(0.25, 0.45, 0.65, 0.65)
		_mat_glass.roughness = 0.10
		_mat_glass.metallic = 0.30
		_mat_glass.cull_mode = BaseMaterial3D.CULL_BACK


func clear_houses() -> void:
	generated_houses.clear()
	vacant_parcels.clear()
	generated_interior_entries.clear()
	generated_electrical_entries.clear()
	_pending_parcel_jobs.clear()
	_progressive_active = false
	_progressive_finished = false
	for child in get_children():
		child.queue_free()


func _facing_dir_for_parcel(parcel_data: Dictionary, front_side: int) -> Vector3:
	match front_side:
		0: return Vector3(0.0, 0.0, -1.0)
		1: return Vector3(1.0, 0.0, 0.0)
		2: return Vector3(0.0, 0.0, 1.0)
		3: return Vector3(-1.0, 0.0, 0.0)
		_: return parcel_data.get("facing_direction", Vector3(0.0, 0.0, 1.0))


func _build_and_register_house(parcel_data: Dictionary, index: int, house_seed: int, facing_dir: Vector3) -> Dictionary:
	var parcel_rect: Rect2 = parcel_data.get("rect", Rect2())
	var front_side: int = int(parcel_data.get("front_side", 2))
	var zone_type: int = int(parcel_data.get("zone_type", -1))
	var prototype_seed: int = int(parcel_data.get("prototype_seed", rng_seed))

	var house_res := _build_single_house(parcel_rect, front_side, facing_dir, house_seed, zone_type, prototype_seed)
	if house_res.is_empty() or house_res.get("node") == null:
		return {}

	var house_node: Node3D = house_res["node"]
	add_child(house_node)
	var anchor_pos: Vector3 = house_res.get("anchor_pos", house_node.position)
	var house_entry := {
		"house_node": house_node,
		"parcel_rect": parcel_rect,
		"front_side": front_side,
		"facing_direction": facing_dir,
		"house_center": Vector2(parcel_rect.position.x + parcel_rect.size.x * 0.5, parcel_rect.position.y + parcel_rect.size.y * 0.5),
		"anchor_pos": anchor_pos,
		"rot_y": float(house_res.get("rot_y", 0.0)),
		"house_seed": house_seed,
		"block_index": int(parcel_data.get("block_index", 0)),
		"lot_index": int(parcel_data.get("lot_index", index)),
		"width": house_res.get("width", 8.0),
		"depth": house_res.get("depth", 8.0),
		"lot_w": house_res.get("lot_w", 8.0),
		"lot_d": house_res.get("lot_d", 8.0),
		"tier": house_res.get("tier", HouseZoneType.COLONIA_VIEJA),
		"zone_type": house_res.get("zone_type", HouseZoneType.COLONIA_VIEJA),
		"facade_meter_plan": house_res.get("facade_meter_plan", {})
	}
	generated_houses.append(house_entry)

	var obj_builder: ObjectBuilder = house_res.get("object_builder", null)
	var interior_entry: Dictionary = {}
	if obj_builder != null and obj_builder.get_total_instances() > 0:
		interior_entry = {
			"anchor_pos": anchor_pos,
			"builder": obj_builder
		}
		generated_interior_entries.append(interior_entry)

	return {
		"house_node": house_node,
		"anchor_pos": anchor_pos,
		"interior_entry": interior_entry
	}


func _prepare_generation_jobs(priority_origin: Vector2 = Vector2.ZERO, sort_by_priority: bool = false) -> void:
	_init_shared_resources()
	clear_houses()

	_rng = RandomNumberGenerator.new()
	if randomize_seed_on_run:
		_rng.randomize()
		rng_seed = _rng.seed
	else:
		_rng.seed = rng_seed

	var parcels := _gather_parcels()
	if parcels.is_empty():
		return

	for i in parcels.size():
		var parcel_data: Dictionary = parcels[i]
		var parcel_rect: Rect2 = parcel_data.get("rect", Rect2())
		var front_side: int = int(parcel_data.get("front_side", 2))
		var zone_type: int = int(parcel_data.get("zone_type", -1))
		var facing_dir := _facing_dir_for_parcel(parcel_data, front_side)

		if parcel_rect.size.x < 5.0 or parcel_rect.size.y < 5.0:
			continue

		if zone_type != HouseZoneType.COMMERCIAL and _rng.randf() < vacant_lot_probability:
			vacant_parcels.append({
				"rect": parcel_rect,
				"front_side": front_side,
				"facing_direction": facing_dir
			})
			continue

		var p_center := parcel_rect.position + parcel_rect.size * 0.5
		_pending_parcel_jobs.append({
			"parcel_data": parcel_data,
			"index": i,
			"house_seed": rng_seed + i * 31337,
			"facing_dir": facing_dir,
			"dist_sq": p_center.distance_squared_to(priority_origin)
		})

	if sort_by_priority and _pending_parcel_jobs.size() > 1:
		_pending_parcel_jobs.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
			return float(a["dist_sq"]) < float(b["dist_sq"])
		)


## Inicia la generación progresiva (time-sliced) priorizando las casas más cercanas a priority_origin.
func begin_progressive_generation(priority_origin: Vector2 = Vector2.ZERO) -> void:
	_prepare_generation_jobs(priority_origin, true)
	_progressive_active = true
	_progressive_finished = _pending_parcel_jobs.is_empty()
	if _progressive_finished:
		if generate_electrical_infrastructure:
			_generate_electrical_infrastructure()
		if not defer_object_engine_commit:
			_commit_standalone_object_engine()
		_progressive_active = false


## Ejecuta un lote acotado por presupuesto de tiempo (microsegundos) de generación de casas.
func step_progressive_generation(max_usec: int = 4000) -> Dictionary:
	var built: Array[Dictionary] = []
	if not _progressive_active or _progressive_finished:
		return { "done": true, "built": built }

	var t0 := Time.get_ticks_usec()
	while not _pending_parcel_jobs.is_empty():
		var job: Dictionary = _pending_parcel_jobs.pop_front()
		var item := _build_and_register_house(
			job["parcel_data"],
			int(job["index"]),
			int(job["house_seed"]),
			job["facing_dir"]
		)
		if not item.is_empty():
			built.append(item)
		if (Time.get_ticks_usec() - t0) >= max_usec:
			break

	var is_done := _pending_parcel_jobs.is_empty()
	if is_done:
		_progressive_finished = true
		_progressive_active = false
		if generate_electrical_infrastructure:
			_generate_electrical_infrastructure()
		if not defer_object_engine_commit:
			_commit_standalone_object_engine()
		print("[HouseGenerator] Generación progresiva completa: %d casas construidas, %d lotes baldíos, %d acometidas CFE (Semilla: %d)" % [
			generated_houses.size(), vacant_parcels.size(), generated_electrical_entries.size(), rng_seed
		])

	return { "done": is_done, "built": built }


## Punto de entrada principal para generar todas las casas en las parcelas disponibles
func generate_houses() -> void:
	_prepare_generation_jobs(Vector2.ZERO, false)
	for job in _pending_parcel_jobs:
		_build_and_register_house(
			job["parcel_data"],
			int(job["index"]),
			int(job["house_seed"]),
			job["facing_dir"]
		)
	_pending_parcel_jobs.clear()

	if generate_electrical_infrastructure:
		_generate_electrical_infrastructure()

	if not defer_object_engine_commit:
		_commit_standalone_object_engine()

	print("[HouseGenerator] Generación completa: %d casas construidas, %d lotes baldíos, %d acometidas CFE (Semilla: %d)" % [
		generated_houses.size(), vacant_parcels.size(), generated_electrical_entries.size(), rng_seed
	])


func _gather_parcels() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var source_node := get_node_or_null(parcel_source_path)
	if source_node != null and "block_parcels" in source_node:
		var list = source_node.block_parcels
		if list is Array:
			for item in list:
				if item is Dictionary:
					result.append(item)
	return result


# ==============================================================================
# CONSTRUCCIÓN DE UNA CASA INDIVIDUAL
# ==============================================================================

class BoxInstanceCollector:
	var transforms: Array[Transform3D] = []
	var colors: Array[Color] = []
	var collision_boxes: Array[Dictionary] = [] # { "pos": Vector3, "size": Vector3 }
	var door_entries: Array[Dictionary] = [] # { "pos": Vector3, "w": float, "h": float, "rot_y": float }
	var door_style_counter: int = 0

	func add_box(pos: Vector3, size: Vector3, color: Color, has_collision: bool = true) -> void:
		if size.x <= 0.001 or size.y <= 0.001 or size.z <= 0.001:
			return
		var t := Transform3D(Basis().scaled(size), pos)
		transforms.append(t)
		colors.append(color)
		if has_collision:
			collision_boxes.append({"pos": pos, "size": size})

	func add_door(pos: Vector3, width: float, height: float, rotation_y: float) -> void:
		var style_id := door_style_counter % 8
		door_style_counter += 1
		door_entries.append({"pos": pos, "w": width, "h": height, "rot_y": rotation_y, "style": style_id})


## Construye una casa individual utilizando el motor procedural nativo de Rust (ProceduralHouseEngine)
## 100% GPU Instanced con MultiMeshInstance3D (+0 Draw Calls) y tipologías mexicanas auténticas.
func _build_single_house_procedural_engine(
	parcel_rect: Rect2,
	front_side: int,
	facing_dir: Vector3,
	house_seed: int,
	zone_type_override: int = -1,
	prototype_seed: int = 0
) -> Dictionary:
	if _house_engine == null:
		return {}

	# 1. Dimensiones del lote y rotación según front_side
	var lot_w: float
	var lot_d: float
	var rot_y: float = 0.0

	match front_side:
		0: # Frente hacia -Z (Norte)
			rot_y = 0.0
			lot_w = parcel_rect.size.x
			lot_d = parcel_rect.size.y
		1: # Frente hacia +X (Este)
			rot_y = -PI * 0.5
			lot_w = parcel_rect.size.y
			lot_d = parcel_rect.size.x
		2: # Frente hacia +Z (Sur)
			rot_y = PI
			lot_w = parcel_rect.size.x
			lot_d = parcel_rect.size.y
		3: # Frente hacia -X (Oeste)
			rot_y = PI * 0.5
			lot_w = parcel_rect.size.y
			lot_d = parcel_rect.size.x
		_:
			lot_w = parcel_rect.size.x
			lot_d = parcel_rect.size.y

	# 2. Tipología de Zona
	var zone_type: int
	if zone_type_override >= 0:
		zone_type = zone_type_override
	else:
		var area := lot_w * lot_d
		if area >= 320.0 or lot_w >= 18.0:
			zone_type = 2 # ZONA_X
		elif lot_w <= 7.5:
			zone_type = 1 # COLONIA_NUEVA
		else:
			zone_type = 0 # COLONIA_VIEJA

	# Convertir a metros enteros estrictamente contenidos en el lote (estándar OTXO 15..19m x 20..26m, 300-450m²)
	var w: int = clampi(int(floor(lot_w - 0.1)), 15, 19) if zone_type == 3 else clampi(int(floor(lot_w - 0.2)), 4, 32)
	var d: int = clampi(int(floor(lot_d - 0.1)), 20, 26) if zone_type == 3 else clampi(int(floor(lot_d - 0.2)), 6, 32)

	# 3. Generar casa con el motor procedural Rust (GPU Instancing)
	var res: Dictionary = _house_engine.generate_house(w, d, zone_type, house_seed, show_roofs)
	if res.is_empty() or not res.has("solid_multimesh"):
		return {}

	var house_node := Node3D.new()
	house_node.name = "House_%s_%d" % [_zone_name(zone_type), house_seed % 10000]
	var anchor_pos := Vector3(
		parcel_rect.position.x + parcel_rect.size.x * 0.5,
		0.0,
		parcel_rect.position.y + parcel_rect.size.y * 0.5
	)
	if zone_type == 3 and lot_d > float(d) + 0.4:
		anchor_pos += facing_dir.normalized() * ((lot_d - float(d)) * 0.5 - 0.1)
	house_node.position = anchor_pos
	house_node.rotation.y = rot_y

	# 4a. Paredes Exteriores con Texture2DArray compartido (CityTextureManager)
	var ext_walls_mm: MultiMesh = res.get("ext_walls_multimesh", null)
	if ext_walls_mm:
		var ext_inst := MultiMeshInstance3D.new()
		ext_inst.name = "ExtWallsMultiMesh"
		ext_inst.multimesh = ext_walls_mm
		var layer_idx: int
		if zone_type == 3:
			layer_idx = CityTextureManager.get_wall_layer("amarilla")
		else:
			var wall_keys: Array[String] = CityTextureManager.get_all_wall_keys()
			var wall_key: String = wall_keys[int((house_seed ^ (house_seed >> 5)) & 0x7FFFFFFF) % wall_keys.size()]
			layer_idx = CityTextureManager.get_wall_layer(wall_key)
		ext_inst.material_override = CityTextureManager.get_walls_shared_material()
		ext_inst.set_instance_shader_parameter("wall_layer", layer_idx)
		ext_inst.visibility_range_end = 220.0
		ext_inst.visibility_range_end_margin = 25.0
		ext_inst.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
		house_node.add_child(ext_inst)

	# 4b. Estructura interna sólida (muros interiores, pisos, techos, marcos)
	var solid_mm: MultiMesh = res.get("solid_multimesh", null)
	if solid_mm:
		var solid_inst := MultiMeshInstance3D.new()
		solid_inst.name = "SolidMultiMesh"
		solid_inst.multimesh = solid_mm
		solid_inst.material_override = _mat_solid
		solid_inst.visibility_range_end = 110.0
		solid_inst.visibility_range_end_margin = 15.0
		solid_inst.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
		house_node.add_child(solid_inst)

	# 4c. Cristales de ventanas (1 Draw Call translúcido)
	var glass_mm: MultiMesh = res.get("glass_multimesh", null)
	if glass_mm:
		var glass_inst := MultiMeshInstance3D.new()
		glass_inst.name = "GlassMultiMesh"
		glass_inst.multimesh = glass_mm
		glass_inst.material_override = _mat_glass
		glass_inst.visibility_range_end = 130.0
		glass_inst.visibility_range_end_margin = 15.0
		glass_inst.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
		house_node.add_child(glass_inst)

	# 4d. Columnas y basamentos estructurales
	var columns_mm: MultiMesh = res.get("columns_multimesh", null)
	if columns_mm:
		var col_inst := MultiMeshInstance3D.new()
		col_inst.name = "ColumnsMultiMesh"
		col_inst.multimesh = columns_mm
		col_inst.material_override = CityTextureManager.get_walls_shared_material()
		col_inst.set_instance_shader_parameter("wall_layer", CityTextureManager.get_wall_layer("gris"))
		col_inst.visibility_range_end = 180.0
		col_inst.visibility_range_end_margin = 20.0
		col_inst.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
		house_node.add_child(col_inst)

	# 5. Colisiones físicas exactas (StaticBody3D)
	var col_boxes: Array = res.get("collision_boxes", [])
	if not col_boxes.is_empty():
		var col_body := StaticBody3D.new()
		col_body.name = "HouseCollision"
		for b_dict in col_boxes:
			var c_shape := CollisionShape3D.new()
			var b_shape := BoxShape3D.new()
			var raw_size: Vector3 = b_dict.get("size", Vector3.ONE)
			b_shape.size = Vector3(maxf(0.05, absf(raw_size.x)), maxf(0.05, absf(raw_size.y)), maxf(0.05, absf(raw_size.z)))
			c_shape.shape = b_shape
			c_shape.position = b_dict.get("position", Vector3.ZERO)
			col_body.add_child(c_shape)
		house_node.add_child(col_body)

	# 6. Puerta frontal texturizada (WoodenDoor)
	var door_data: Array = res.get("doors", [])
	var main_door_dict: Dictionary = {}
	for door_entry in door_data:
		if door_entry.get("is_main", false):
			main_door_dict = door_entry
			break
	if main_door_dict.is_empty() and not door_data.is_empty():
		main_door_dict = door_data[0]

	if not main_door_dict.is_empty() and zone_type != 3:
		var door_pos: Vector3 = main_door_dict.get("position", Vector3.ZERO)
		var door_size: Vector3 = main_door_dict.get("size", Vector3(0.85, 2.10, 0.06))
		var door_rot_y: float = main_door_dict.get("rotation_y", 0.0)

		var door_node := WoodenDoor.new()
		door_node.name = "FrontDoor"
		door_node.door_width = door_size.x
		door_node.door_height = door_size.y
		door_node.door_thickness = door_size.z
		door_node.door_style = int(main_door_dict.get("style_id", 0)) % 8
		door_node.position = door_pos
		door_node.rotation.y = door_rot_y
		house_node.add_child(door_node)

	# 6b. Protecciones de herrería en ventanas (WindowGrilleSystem, omitir en comercios)
	if generate_window_grilles and zone_type != 3:
		var windows_data: Array = res.get("windows", [])
		if not windows_data.is_empty():
			var grilles := WindowGrilleSystem.build_house_grilles(windows_data, house_seed, zone_type)
			if grilles:
				for g_child in grilles.get_children():
					if g_child is GeometryInstance3D:
						g_child.visibility_range_end = 90.0
						g_child.visibility_range_end_margin = 10.0
						g_child.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
				house_node.add_child(grilles)

	# 6c. Escaleras e interiores amueblados (casas + OTXOs) preparados en ObjectBuilder (espacio local de ciudad)
	var house_local_xf := Transform3D(Basis(Vector3.UP, rot_y), house_node.position)
	var obj_builder: ObjectBuilder = null
	if generate_stairs or generate_interiors:
		obj_builder = ObjectBuilderScript.new()
		if generate_stairs and zone_type != 3 and res.has("stair"):
			StairRecipeScript.build_from_house_result(obj_builder, house_local_xf, res, float(w), float(d), zone_type)
		if generate_interiors:
			HouseFurniturePlannerScript.populate_house_interior(obj_builder, res, house_local_xf, float(w), float(d), zone_type, house_seed)
		if obj_builder.get_total_instances() <= 0:
			obj_builder = null

	# 6d. Posición segura en fachada sólida para medidor/mufa incrustada de Colonia Vieja
	var facade_meter_plan: Dictionary = {}
	if generate_electrical_infrastructure and zone_type == HouseZoneType.COLONIA_VIEJA:
		facade_meter_plan = HouseFurniturePlannerScript.find_safe_facade_meter_position(
			res, house_local_xf, float(w), float(d)
		)

	# 7. Detalles y desgaste de pared (solo casas residenciales; OTXOs conservan pintura corporativa limpia)
	var wall_details: Array = res.get("wall_details", [])
	if zone_type != HouseZoneType.COMMERCIAL and not wall_details.is_empty():
		var decals_inst := CityTextureManager.create_house_decals_multimesh(wall_details)
		if decals_inst:
			decals_inst.visibility_range_end = 75.0
			decals_inst.visibility_range_end_margin = 10.0
			decals_inst.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
			house_node.add_child(decals_inst)

	# 8. Placa de asfalto del estacionamiento OTXO + Props Comerciales Exteriores
	var comm_data: Dictionary = res.get("commercial", {})
	if not comm_data.is_empty():
		var asphalt_body := StaticBody3D.new()
		asphalt_body.name = "LotAsphalt"
		asphalt_body.position = Vector3(0.0, -0.002, 0.0)
		var asphalt_mesh := BoxMesh.new()
		asphalt_mesh.size = Vector3(float(w), 0.04, float(d))
		var asphalt_mat := StandardMaterial3D.new()
		asphalt_mat.albedo_color = Color(0.18, 0.19, 0.21)
		asphalt_mat.roughness = 0.94
		var asphalt_inst := MeshInstance3D.new()
		asphalt_inst.mesh = asphalt_mesh
		asphalt_inst.material_override = asphalt_mat
		asphalt_inst.visibility_range_end = 220.0
		asphalt_inst.visibility_range_end_margin = 20.0
		asphalt_inst.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
		asphalt_inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		asphalt_body.add_child(asphalt_inst)
		var asphalt_col := CollisionShape3D.new()
		var asphalt_box := BoxShape3D.new()
		asphalt_box.size = asphalt_mesh.size
		asphalt_col.shape = asphalt_box
		asphalt_body.add_child(asphalt_col)
		house_node.add_child(asphalt_body)

		CommercialPropsBuilder.build_all_commercial_elements(house_node, comm_data, res.get("rooms", []), float(w), float(d), false)

	return {
		"node": house_node,
		"width": float(w),
		"depth": float(d),
		"lot_w": lot_w,
		"lot_d": lot_d,
		"wall_h": 3.40 if zone_type == 2 else (3.20 if zone_type == 3 else 2.80),
		"tier": zone_type,
		"zone_type": zone_type,
		"rot_y": rot_y,
		"anchor_pos": house_node.position,
		"house_seed": house_seed,
		"object_builder": obj_builder,
		"facade_meter_plan": facade_meter_plan
	}


func _build_single_house(
	parcel_rect: Rect2,
	front_side: int,
	facing_dir: Vector3,
	house_seed: int,
	zone_type_override: int = -1,
	prototype_seed: int = 0
) -> Dictionary:
	# Si ProceduralHouseEngine (Rust) está disponible, usar el nuevo motor procedural nativo:
	if _house_engine != null:
		var pe_res := _build_single_house_procedural_engine(parcel_rect, front_side, facing_dir, house_seed, zone_type_override, prototype_seed)
		if not pe_res.is_empty():
			return pe_res

	var h_rng := RandomNumberGenerator.new()
	h_rng.seed = house_seed

	# 1. Determinar dimensiones del lote según frente y fondo en espacio local
	var lot_w: float
	var lot_d: float
	if front_side == 1 or front_side == 3:
		lot_w = parcel_rect.size.y
		lot_d = parcel_rect.size.x
	else:
		lot_w = parcel_rect.size.x
		lot_d = parcel_rect.size.y

	# 2. Determinar zona / tipología
	var zone_type: HouseZoneType
	if zone_type_override >= 0:
		zone_type = zone_type_override as HouseZoneType
	else:
		var area := lot_w * lot_d
		if area > 350.0 or lot_w >= 18.0:
			zone_type = HouseZoneType.ZONA_X
		elif lot_w <= 7.2:
			zone_type = HouseZoneType.COLONIA_NUEVA
		else:
			zone_type = HouseZoneType.COLONIA_VIEJA

	# 3. Nodo contenedor de la casa
	var house_root := Node3D.new()
	house_root.name = "House_%s_%d" % [_zone_name(zone_type), house_seed % 10000]

	# Orientación: transformar de espacio local a espacio de mundo
	var parcel_center_3d := Vector3(
		parcel_rect.position.x + parcel_rect.size.x * 0.5,
		0.0,
		parcel_rect.position.y + parcel_rect.size.y * 0.5
	)
	house_root.position = parcel_center_3d

	var angle_y := atan2(facing_dir.x, facing_dir.z)
	house_root.rotation = Vector3(0.0, angle_y, 0.0)

	# 4. Dimensionamiento según Tipología
	var house_w: float
	var house_d: float
	var wall_h: float
	var wall_thick: float
	var f_yard: float
	var r_yard: float
	var house_offset_x: float = 0.0

	match zone_type:
		HouseZoneType.COLONIA_VIEJA:
			# PARED CON PARED: Ocupa el 100% del ancho del terreno
			house_w = lot_w
			f_yard = h_rng.randf_range(0.0, 1.5) # Directo a la banqueta o retiro muy corto
			house_d = clampf(lot_d * h_rng.randf_range(0.65, 0.78), 8.5, lot_d - f_yard - 3.0)
			r_yard = lot_d - f_yard - house_d # Patio trasero normal (3m a 6m)
			wall_h = h_rng.randf_range(2.65, 3.20) # Altura variada por vecino
			wall_thick = 0.20

		HouseZoneType.COLONIA_NUEVA:
			# FRACCIONAMIENTO INFONAVIT: Ocupa el 75-85% del lote con zotehuela trasera
			var proto_rng := RandomNumberGenerator.new()
			proto_rng.seed = prototype_seed if prototype_seed != 0 else (house_seed / 100)

			var service_hallway := 0.75 # Pasillo de servicio lateral exterior angosto
			house_w = minf(lot_w - service_hallway, 5.80)
			house_offset_x = -service_hallway * 0.5
			f_yard = 2.50 # Retiro uniforme frontal de cochera
			house_d = clampf(lot_d - f_yard - 2.8, 8.0, 12.5) # Ocupa casi todo el fondo
			r_yard = lot_d - f_yard - house_d # Zotehuela de servicio trasera (2.5m - 3.5m)
			wall_h = 2.65 # Altura idéntica institucional
			wall_thick = 0.18

		HouseZoneType.ZONA_X:
			# ZONA DE RIQUILLOS: Mansión con jardín perimetral amplio, alberca y cochera
			var side_yard := h_rng.randf_range(2.5, 4.5)
			house_w = clampf(lot_w - side_yard * 2.0, 14.0, 28.0)
			f_yard = h_rng.randf_range(4.5, 7.5)
			r_yard = h_rng.randf_range(6.0, 12.0)
			house_d = clampf(lot_d - f_yard - r_yard, 12.0, 24.0)
			wall_h = h_rng.randf_range(3.50, 4.30) # Techos altos
			wall_thick = 0.24

	# Centro local de la casa desplazado respecto al frente (+Z calle, -Z fondo)
	# Garantiza que el frente de la casa quede exactamente a f_yard de la calle
	var local_z_center := (lot_d * 0.5 - f_yard) - house_d * 0.5
	var house_origin := Vector3(house_offset_x, 0.0, local_z_center)

	# 5. Paleta de colores sólidos
	var palette := _pick_palette(zone_type, h_rng, prototype_seed)

	# 6. Generar geometría por GPU Instancing
	var collector := BoxInstanceCollector.new()

	# A. Losa de piso
	var floor_size := Vector3(house_w, 0.15, house_d)
	var floor_pos := house_origin + Vector3(0.0, 0.075, 0.0)
	collector.add_box(floor_pos, floor_size, palette["floor"], true)

	# B. Losa de techo con alero
	if show_roofs:
		# En Colonia Vieja, NO hay alero lateral en X para no chocar con la pared del vecino
		var overhang_x: float = 0.0 if zone_type == HouseZoneType.COLONIA_VIEJA else (0.35 if zone_type == HouseZoneType.COLONIA_NUEVA else 0.85)
		var overhang_z: float = 0.40 if zone_type == HouseZoneType.COLONIA_VIEJA else (0.50 if zone_type == HouseZoneType.COLONIA_NUEVA else 0.85)
		var roof_size := Vector3(house_w + overhang_x * 2.0, 0.20, house_d + overhang_z * 2.0)
		var roof_pos := house_origin + Vector3(0.0, wall_h + 0.10, 0.0)
		collector.add_box(roof_pos, roof_size, palette["roof"], true)

	# C. Distribución arquitectónica de cuartos y muros (SIN PASILLO EN MEDIO)
	_build_house_layout(collector, house_origin, house_w, house_d, wall_h, wall_thick, zone_type, palette, h_rng)

	# D. BARDAS ELIMINADAS: Ya no se generan bardas perimetrales según directiva

	# 7. Ensamblar MultiMeshInstance3D
	if collector.transforms.is_empty():
		house_root.queue_free()
		return {}

	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = _unit_box_mesh
	mm.instance_count = collector.transforms.size()

	for idx in collector.transforms.size():
		mm.set_instance_transform(idx, collector.transforms[idx])
		mm.set_instance_color(idx, collector.colors[idx])

	var mm_inst := MultiMeshInstance3D.new()
	mm_inst.name = "HouseGeometry_MultiMesh"
	mm_inst.multimesh = mm
	mm_inst.material_override = _house_material
	house_root.add_child(mm_inst)

	# 8. Ensamblar StaticBody3D de colisiones físicas exactas
	var body := StaticBody3D.new()
	body.name = "HouseCollision"
	for box in collector.collision_boxes:
		var col_shape := CollisionShape3D.new()
		var b_shape := BoxShape3D.new()
		b_shape.size = box["size"]
		col_shape.shape = b_shape
		col_shape.position = box["pos"]
		body.add_child(col_shape)
	house_root.add_child(body)

	# 9. Puertas texturizadas con WoodenDoor (texturas PSX variadas, interactivas con tecla E)
	for d_idx in collector.door_entries.size():
		var d_entry: Dictionary = collector.door_entries[d_idx]
		var door_node := WoodenDoor.new()
		door_node.name = "Door_%d" % d_idx
		door_node.door_width = d_entry["w"]
		door_node.door_height = d_entry["h"]
		door_node.door_thickness = 0.06
		door_node.door_style = d_entry["style"]
		door_node.position = d_entry["pos"]
		door_node.rotation.y = d_entry["rot_y"]
		house_root.add_child(door_node)

	return {
		"node": house_root,
		"width": house_w,
		"depth": house_d,
		"wall_h": wall_h,
		"tier": zone_type,
		"zone_type": zone_type
	}


## Helper público para construir una casa individual para escenas de prueba, depuración o colocación libre
func build_standalone_house(lot_w: float, lot_d: float, zone_or_tier: int, house_seed: int) -> Node3D:
	_init_shared_resources()
	var rect := Rect2(-lot_w * 0.5, -lot_d * 0.5, lot_w, lot_d)
	var res := _build_single_house(rect, 2, Vector3(0.0, 0.0, 1.0), house_seed, zone_or_tier, house_seed)
	return res.get("node", null) as Node3D


# ==============================================================================
# SUBDIVISIÓN ARQUITECTÓNICA Y GENERACIÓN DE MUROS CON VANOS
# ==============================================================================

func _build_house_layout(
	collector: BoxInstanceCollector,
	origin: Vector3,
	w: float,
	d: float,
	h: float,
	thick: float,
	zone_type: HouseZoneType,
	palette: Dictionary,
	rng: RandomNumberGenerator
) -> void:
	var half_w := w * 0.5
	var half_d := d * 0.5

	# Coordenadas locales de esquinas del perímetro
	var x_left := origin.x - half_w
	var x_right := origin.x + half_w
	var z_back := origin.z - half_d
	var z_front := origin.z + half_d

	match zone_type:
		HouseZoneType.COLONIA_VIEJA:
			_build_colonia_vieja_layout(collector, origin, x_left, x_right, z_back, z_front, h, thick, palette, rng)
		HouseZoneType.COLONIA_NUEVA:
			_build_colonia_nueva_layout(collector, origin, x_left, x_right, z_back, z_front, h, thick, palette, rng)
		HouseZoneType.ZONA_X:
			_build_zona_x_layout(collector, origin, x_left, x_right, z_back, z_front, h, thick, palette, rng)


## Tipología COLONIA VIEJA (Barrio Tradicional, Pared con Pared):
## - La casa ocupa todo el frente del lote (pared con pared con los vecinos de los lados).
## - Muros laterales IZQUIERDO Y DERECHO CIEGOS (sin ventanas a los lados, dan a la pared del vecino).
## - Ventilación e iluminación exclusivamente por el frente (calle) y por atrás (patio posterior).
## - DISTRIBUCIÓN SIN PASILLOS EN MEDIO:
##   * Frente: Sala y Cocina/Comedor comunicados abiertamente.
##   * Fondo: Muro divisorio transversal con puertas que abren DIRECTO a 1-2 recámaras y 1 baño.
func _build_colonia_vieja_layout(
	c: BoxInstanceCollector,
	origin: Vector3,
	x_l: float,
	x_r: float,
	z_b: float,
	z_f: float,
	h: float,
	th: float,
	pal: Dictionary,
	rng: RandomNumberGenerator
) -> void:
	var w := x_r - x_l
	var d := z_f - z_b

	var door_w := 0.90
	var door_h := 2.15
	var win_w := clampf(w * 0.28, 1.20, 1.60)
	var win_h := 1.20
	var win_sill := 0.95

	# 1. Fachada Frontal (+Z): Puerta de acceso peatonal + ventana a la calle
	var door_on_left := rng.randf() < 0.5
	var door_x := (x_l + 1.20) if door_on_left else (x_r - 1.20 - door_w)
	var win_x := (x_r - 1.40 - win_w) if door_on_left else (x_l + 1.40)

	_add_wall_x_with_openings(c, x_l, x_r, z_f, h, th, [
		{"type": "door", "start_x": door_x, "w": door_w, "h": door_h},
		{"type": "window", "start_x": win_x, "w": win_w, "h": win_h, "sill": win_sill}
	], pal["wall_ext"])

	# 2. Fachada Trasera (-Z): Ventanas de las recámaras y puerta de salida al patio
	var patio_door_w := 0.85
	var patio_door_h := 2.05
	var rear_win_w := 1.10
	var rear_win_h := 1.10
	var rear_sill := 1.00

	_add_wall_x_with_openings(c, x_l, x_r, z_b, h, th, [
		{"type": "window", "start_x": x_l + w * 0.22 - rear_win_w * 0.5, "w": rear_win_w, "h": rear_win_h, "sill": rear_sill},
		{"type": "door", "start_x": x_l + w * 0.52 - patio_door_w * 0.5, "w": patio_door_w, "h": patio_door_h},
		{"type": "window", "start_x": x_l + w * 0.82 - rear_win_w * 0.5, "w": rear_win_w, "h": rear_win_h, "sill": rear_sill}
	], pal["wall_ext"])

	# 3. Muros Laterales Exteriores CIEGOS (Pared con pared del vecino)
	_add_wall_z_solid(c, x_l, z_b, z_f, h, th, pal["wall_ext"])
	_add_wall_z_solid(c, x_r, z_b, z_f, h, th, pal["wall_ext"])

	# 4. Muro Divisorio Transversal (separa área social al frente de recámaras al fondo)
	# ¡SIN PASILLO EN MEDIO! Las puertas dan directo a la sala/comedor
	var z_divider := z_b + d * 0.48
	var x_split := x_l + w * 0.52
	var int_door_w := 0.85
	var int_door_h := 2.05

	# Puertas interiores a recámaras izquierda y derecha
	_add_wall_x_with_openings(c, x_l, x_r, z_divider, h, th, [
		{"type": "door", "start_x": x_l + (x_split - x_l) * 0.5 - int_door_w * 0.5, "w": int_door_w, "h": int_door_h},
		{"type": "door", "start_x": x_split + (x_r - x_split) * 0.5 - int_door_w * 0.5, "w": int_door_w, "h": int_door_h}
	], pal["wall_int"])

	# 5. Muro divisorio entre las dos recámaras traseras
	_add_wall_z_solid(c, x_split, z_b, z_divider, h, th, pal["wall_int"])

	# 6. Baño compacto dentro de una de las alas traseras con puerta directa
	var bath_w := 1.80
	var bath_z := z_b + 2.40
	if (x_r - x_split) >= 3.0:
		_add_wall_x_with_openings(c, x_r - bath_w, x_r, bath_z, h, th, [
			{"type": "door", "start_x": x_r - bath_w + 0.15, "w": 0.75, "h": 2.00}
		], pal["wall_int"])
		_add_wall_z_solid(c, x_r - bath_w, z_b, bath_z, h, th, pal["wall_int"])


## Tipología COLONIA NUEVA (Fraccionamiento / Infonavit):
## - Casas idénticas y serializadas en toda la calle/manzana.
## - Pasillo lateral exterior de servicio (1m) para acceder al patio trasero.
## - Retiro frontal uniforme (3.5m) para cochera abierta de 1 auto.
## - DISTRIBUCIÓN INFONAVIT SIN PASILLO EN MEDIO:
##   * Frente: Sala y Cocineta en concepto social continuo.
##   * Fondo: 2 recámaras y baño completo en medio, abriendo directamente al área social.
func _build_colonia_nueva_layout(
	c: BoxInstanceCollector,
	origin: Vector3,
	x_l: float,
	x_r: float,
	z_b: float,
	z_f: float,
	h: float,
	th: float,
	pal: Dictionary,
	rng: RandomNumberGenerator
) -> void:
	var w := x_r - x_l
	var d := z_f - z_b

	var door_w := 0.90
	var door_h := 2.15
	var win_w := 1.30
	var win_h := 1.15
	var win_sill := 0.95

	# 1. Fachada Frontal (+Z): Puerta peatonal + ventana amplia de sala
	var door_x := x_l + 0.90
	var win_x := x_r - win_w - 0.90

	_add_wall_x_with_openings(c, x_l, x_r, z_f, h, th, [
		{"type": "door", "start_x": door_x, "w": door_w, "h": door_h},
		{"type": "window", "start_x": win_x, "w": win_w, "h": win_h, "sill": win_sill}
	], pal["wall_ext"])

	# 2. Fachada Trasera (-Z): 2 ventanas de recámaras hacia el patio de servicio
	var rear_win_w := 1.10
	var rear_win_h := 1.10
	var rear_sill := 1.05

	_add_wall_x_with_openings(c, x_l, x_r, z_b, h, th, [
		{"type": "window", "start_x": x_l + w * 0.25 - rear_win_w * 0.5, "w": rear_win_w, "h": rear_win_h, "sill": rear_sill},
		{"type": "window", "start_x": x_l + w * 0.75 - rear_win_w * 0.5, "w": rear_win_w, "h": rear_win_h, "sill": rear_sill}
	], pal["wall_ext"])

	# 3. Muros Laterales:
	# Lado izquierdo (ciego)
	_add_wall_z_solid(c, x_l, z_b, z_f, h, th, pal["wall_ext"])
	# Lado derecho (con pasillo de servicio exterior): ventana de ventilación para cocina/patio y puerta de servicio
	_add_wall_z_with_openings(c, x_r, z_b, z_f, h, th, [
		{"type": "window", "start_z": z_f - 1.80, "w": 0.80, "h": 0.80, "sill": 1.40},
		{"type": "door", "start_z": z_b + 1.20, "w": 0.80, "h": 2.05}
	], pal["wall_ext"])

	# 4. Distribución Interior (Transversal a 46% de profundidad):
	# Separa área social frontal de las 2 recámaras y baño trasero
	# ¡SIN PASILLO EN MEDIO!
	var z_divider := z_b + d * 0.46
	var int_door_w := 0.80
	var int_door_h := 2.05

	# Puertas que dan directamente desde la sala-comedor
	var x_rec1_door := x_l + 0.60
	var x_bath_door := x_l + w * 0.50 - 0.40
	var x_rec2_door := x_r - 0.60 - int_door_w

	_add_wall_x_with_openings(c, x_l, x_r, z_divider, h, th, [
		{"type": "door", "start_x": x_rec1_door, "w": int_door_w, "h": int_door_h},
		{"type": "door", "start_x": x_bath_door, "w": 0.75, "h": int_door_h},
		{"type": "door", "start_x": x_rec2_door, "w": int_door_w, "h": int_door_h}
	], pal["wall_int"])

	# 5. Muros longitudinales del baño entre las dos recámaras
	var bath_x0 := x_l + w * 0.38
	var bath_x1 := x_l + w * 0.62
	_add_wall_z_solid(c, bath_x0, z_b, z_divider, h, th, pal["wall_int"])
	_add_wall_z_solid(c, bath_x1, z_b, z_divider, h, th, pal["wall_int"])


## Tipología ZONA X (Zona Residencial de Lujo / Riquillos):
## - Terreno enorme. Casa aislada centrada en el lote con jardines a los 4 lados.
## - Techos monumentales de 3.4m a 3.8m.
## - Gran puerta monumental pivotante (1.6m x 2.8m).
## - Ventanales panorámicos de piso a techo en todas las caras.
## - DISTRIBUCIÓN OPEN-CONCEPT CONTEMPORÁNEA (SIN PASILLOS OSCUROS):
##   * Gran Salón social (Great Room) a doble altura con ventanales continuos hacia la terraza.
##   * Ala privada con Master Suite con vestidor y baño propio, y recámaras secundarias amplias.
func _build_zona_x_layout(
	c: BoxInstanceCollector,
	origin: Vector3,
	x_l: float,
	x_r: float,
	z_b: float,
	z_f: float,
	h: float,
	th: float,
	pal: Dictionary,
	rng: RandomNumberGenerator
) -> void:
	var w := x_r - x_l
	var d := z_f - z_b

	# Puerta monumental y ventanales panorámicos
	var grand_door_w := 1.60
	var grand_door_h := 2.80
	var panorama_win_w := clampf(w * 0.35, 3.2, 5.5)
	var panorama_win_h := 2.60

	# 1. Fachada Frontal (+Z): Entrada monumental + ventanal elegante
	var door_x := x_l + w * 0.32 - grand_door_w * 0.5
	var win_x := x_l + w * 0.72 - panorama_win_w * 0.5
	_add_wall_x_with_openings(c, x_l, x_r, z_f, h, th, [
		{"type": "door", "start_x": door_x, "w": grand_door_w, "h": grand_door_h},
		{"type": "window", "start_x": win_x, "w": panorama_win_w, "h": panorama_win_h, "sill": 0.20}
	], pal["wall_ext"])

	# 2. Fachada Trasera (-Z): Ventanales panorámicos de piso a techo hacia el jardín/terraza
	_add_wall_x_with_openings(c, x_l, x_r, z_b, h, th, [
		{"type": "window", "start_x": x_l + w * 0.25 - panorama_win_w * 0.5, "w": panorama_win_w, "h": panorama_win_h, "sill": 0.05},
		{"type": "window", "start_x": x_l + w * 0.75 - panorama_win_w * 0.5, "w": panorama_win_w, "h": panorama_win_h, "sill": 0.05}
	], pal["wall_ext"])

	# 3. Muros Laterales Exteriores con ventanales esbeltos
	_add_wall_z_with_openings(c, x_l, z_b, z_f, h, th, [
		{"type": "window", "start_z": z_f - d * 0.40 - 0.75, "w": 1.50, "h": 2.20, "sill": 0.40}
	], pal["wall_ext"])
	_add_wall_z_with_openings(c, x_r, z_b, z_f, h, th, [
		{"type": "window", "start_z": z_f - d * 0.40 - 0.75, "w": 1.50, "h": 2.20, "sill": 0.40}
	], pal["wall_ext"])

	# 4. Distribución Open-Concept:
	# El 60% del ancho es el Gran Salón (Great Room) sin paredes divisorias
	# El 40% lateral aloja la Master Suite y el baño privado
	var x_wing_divider := x_l + w * 0.58
	var z_suite_split := z_b + d * 0.50

	var master_door_w := 1.00
	var master_door_h := 2.40
	_add_wall_z_with_openings(c, x_wing_divider, z_b, z_f, h, th, [
		{"type": "door", "start_z": z_f - d * 0.35 - master_door_w * 0.5, "w": master_door_w, "h": master_door_h}
	], pal["wall_int"])

	# Muro que separa la Master Suite del baño privado dentro del ala
	_add_wall_x_with_openings(c, x_wing_divider, x_r, z_suite_split, h, th, [
		{"type": "door", "start_x": x_wing_divider + (x_r - x_wing_divider) * 0.5 - master_door_w * 0.5, "w": master_door_w, "h": master_door_h}
	], pal["wall_int"])


# ==============================================================================
# SUBDIVISIÓN GEOMÉTRICA DE MUROS (BOX SPLITTING SIN BOOLEANOS)
# ==============================================================================

## Construye un muro continuo a lo largo del eje X (desde x0 hasta x1, en z_pos)
## cortando limpiamente los vanos de puertas y ventanas mediante cajas contiguas.
func _add_wall_x_with_openings(
	c: BoxInstanceCollector,
	x0: float,
	x1: float,
	z_pos: float,
	wall_h: float,
	thick: float,
	openings: Array[Dictionary], # [{ "type": "door"|"window", "start_x": float, "w": float, "h": float, "sill": float }]
	color: Color
) -> void:
	if x1 <= x0:
		return

	# Ordenar vanos de izquierda a derecha
	var sorted_openings := openings.duplicate()
	sorted_openings.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return float(a.get("start_x", 0.0)) < float(b.get("start_x", 0.0))
	)

	var current_x := x0
	for op in sorted_openings:
		var op_start: float = clampf(float(op.get("start_x", 0.0)), x0, x1)
		var op_w: float = minf(float(op.get("w", 0.9)), x1 - op_start)
		var op_end: float = op_start + op_w

		if op_start > current_x:
			# Tramo de muro sólido antes del vano
			var seg_w := op_start - current_x
			var seg_center_x := current_x + seg_w * 0.5
			c.add_box(Vector3(seg_center_x, wall_h * 0.5, z_pos), Vector3(seg_w, wall_h, thick), color)

		var op_type: String = op.get("type", "door")
		if op_type == "door":
			# Puerta: dintel superior sobre el vano
			var door_h: float = minf(float(op.get("h", 2.10)), wall_h - 0.15)
			var lintel_h := wall_h - door_h
			var lintel_y := door_h + lintel_h * 0.5
			c.add_box(Vector3(op_start + op_w * 0.5, lintel_y, z_pos), Vector3(op_w, lintel_h, thick), color)
			# Registrar puerta texturizada (rot_y = 0 para muros eje X)
			c.add_door(Vector3(op_start + op_w * 0.5, 0.0, z_pos), op_w, door_h, 0.0)

		elif op_type == "window":
			# Ventana: antepecho inferior y dintel superior
			var sill: float = clampf(float(op.get("sill", 0.90)), 0.0, wall_h - 0.6)
			var win_h: float = clampf(float(op.get("h", 1.20)), 0.3, wall_h - sill - 0.2)
			var lintel_h := wall_h - (sill + win_h)
			var lintel_y := sill + win_h + lintel_h * 0.5

			# Antepecho
			if sill > 0.01:
				c.add_box(Vector3(op_start + op_w * 0.5, sill * 0.5, z_pos), Vector3(op_w, sill, thick), color)
			# Dintel
			if lintel_h > 0.01:
				c.add_box(Vector3(op_start + op_w * 0.5, lintel_y, z_pos), Vector3(op_w, lintel_h, thick), color)

		current_x = op_end

	# Tramo final de muro si sobra espacio después del último vano
	if current_x < x1:
		var last_w := x1 - current_x
		c.add_box(Vector3(current_x + last_w * 0.5, wall_h * 0.5, z_pos), Vector3(last_w, wall_h, thick), color)


## Construye un muro continuo a lo largo del eje Z (desde z0 hasta z1, en x_pos) con vanos.
func _add_wall_z_with_openings(
	c: BoxInstanceCollector,
	x_pos: float,
	z0: float,
	z1: float,
	wall_h: float,
	thick: float,
	openings: Array[Dictionary],
	color: Color
) -> void:
	if z1 <= z0:
		return

	var sorted_openings := openings.duplicate()
	sorted_openings.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return float(a.get("start_z", 0.0)) < float(b.get("start_z", 0.0))
	)

	var current_z := z0
	for op in sorted_openings:
		var op_start: float = clampf(float(op.get("start_z", 0.0)), z0, z1)
		var op_w: float = minf(float(op.get("w", 0.9)), z1 - op_start)
		var op_end: float = op_start + op_w

		if op_start > current_z:
			var seg_d := op_start - current_z
			c.add_box(Vector3(x_pos, wall_h * 0.5, current_z + seg_d * 0.5), Vector3(thick, wall_h, seg_d), color)

		var op_type: String = op.get("type", "door")
		if op_type == "door":
			var door_h: float = minf(float(op.get("h", 2.10)), wall_h - 0.15)
			var lintel_h := wall_h - door_h
			var lintel_y := door_h + lintel_h * 0.5
			c.add_box(Vector3(x_pos, lintel_y, op_start + op_w * 0.5), Vector3(thick, lintel_h, op_w), color)
			# Registrar puerta texturizada (rot_y = PI/2 para muros eje Z)
			c.add_door(Vector3(x_pos, 0.0, op_start + op_w * 0.5), op_w, door_h, PI * 0.5)

		elif op_type == "window":
			var sill: float = clampf(float(op.get("sill", 0.90)), 0.0, wall_h - 0.6)
			var win_h: float = clampf(float(op.get("h", 1.20)), 0.3, wall_h - sill - 0.2)
			var lintel_h := wall_h - (sill + win_h)
			var lintel_y := sill + win_h + lintel_h * 0.5

			if sill > 0.01:
				c.add_box(Vector3(x_pos, sill * 0.5, op_start + op_w * 0.5), Vector3(thick, sill, op_w), color)
			if lintel_h > 0.01:
				c.add_box(Vector3(x_pos, lintel_y, op_start + op_w * 0.5), Vector3(thick, lintel_h, op_w), color)

		current_z = op_end

	if current_z < z1:
		var last_d := z1 - current_z
		c.add_box(Vector3(x_pos, wall_h * 0.5, current_z + last_d * 0.5), Vector3(thick, wall_h, last_d), color)


## Construye un muro sólido sin vanos en el eje X
func _add_wall_x_solid(c: BoxInstanceCollector, x0: float, x1: float, z_pos: float, wall_h: float, thick: float, color: Color) -> void:
	var w := x1 - x0
	if w <= 0.001:
		return
	c.add_box(Vector3(x0 + w * 0.5, wall_h * 0.5, z_pos), Vector3(w, wall_h, thick), color)


## Construye un muro sólido sin vanos en el eje Z
func _add_wall_z_solid(c: BoxInstanceCollector, x_pos: float, z0: float, z1: float, wall_h: float, thick: float, color: Color) -> void:
	var d := z1 - z0
	if d <= 0.001:
		return
	c.add_box(Vector3(x_pos, wall_h * 0.5, z0 + d * 0.5), Vector3(thick, wall_h, d), color)


# ==============================================================================
# PALETAS DE COLOR SÓLIDAS CALIBRADAS
# ==============================================================================

func _pick_palette(zone: HouseZoneType, rng: RandomNumberGenerator, proto_seed: int = 0) -> Dictionary:
	match zone:
		HouseZoneType.COLONIA_VIEJA:
			# Paleta viva e individual de barrio tradicional (bloques, adobe, colores contrastantes)
			var ext_colors: Array[Color] = [
				Color(0.50, 0.48, 0.45), # Bloque de cemento crudo
				Color(0.58, 0.42, 0.32), # Ladrillo / Adobe tostado
				Color(0.42, 0.48, 0.52), # Azul deslavado
				Color(0.68, 0.45, 0.35), # Teja / terracota
				Color(0.55, 0.52, 0.46), # Yeso grisáceo
				Color(0.72, 0.65, 0.45)  # Amarillo ocre tradicional
			]
			return {
				"wall_ext": ext_colors[rng.randi() % ext_colors.size()],
				"wall_int": Color(0.62, 0.60, 0.56),
				"floor": Color(0.38, 0.36, 0.33),
				"roof": Color(0.32, 0.30, 0.28)
			}

		HouseZoneType.COLONIA_NUEVA:
			# Paleta uniforme institucional estilo fraccionamiento / Infonavit
			var p_rng := RandomNumberGenerator.new()
			p_rng.seed = proto_seed if proto_seed != 0 else rng.seed
			var base_colors: Array[Color] = [
				Color(0.92, 0.90, 0.86), # Estuco marfil
				Color(0.85, 0.82, 0.74), # Arena cálida
				Color(0.80, 0.78, 0.75), # Gris perla uniforme
				Color(0.78, 0.68, 0.58)  # Cantera suave
			]
			var chosen_base := base_colors[p_rng.randi() % base_colors.size()]
			# Ligerísima variación para no verse plano computacional
			var jitter := rng.randf_range(-0.02, 0.02)
			var wall_color := Color(
				clampf(chosen_base.r + jitter, 0.0, 1.0),
				clampf(chosen_base.g + jitter, 0.0, 1.0),
				clampf(chosen_base.b + jitter, 0.0, 1.0)
			)
			return {
				"wall_ext": wall_color,
				"wall_int": Color(0.95, 0.94, 0.92),
				"floor": Color(0.56, 0.52, 0.48),
				"roof": Color(0.26, 0.28, 0.30)
			}

		HouseZoneType.ZONA_X:
			# Paleta de autor contemporánea / de lujo
			var ext_colors: Array[Color] = [
				Color(0.97, 0.97, 0.97), # Blanco minimalista puro
				Color(0.18, 0.20, 0.22), # Antracita moderno
				Color(0.25, 0.19, 0.14), # Madera oscura / acero corten
				Color(0.86, 0.84, 0.80)  # Concreto arquitectónico pulido
			]
			return {
				"wall_ext": ext_colors[rng.randi() % ext_colors.size()],
				"wall_int": Color(0.98, 0.98, 0.98),
				"floor": Color(0.88, 0.86, 0.82), # Mármol / Porcelanato
				"roof": Color(0.12, 0.14, 0.16)
			}

	return {
		"wall_ext": Color(0.7, 0.7, 0.7),
		"wall_int": Color(0.9, 0.9, 0.9),
		"floor": Color(0.4, 0.4, 0.4),
		"roof": Color(0.2, 0.2, 0.2)
	}


func _zone_name(zone: int) -> String:
	match zone:
		0, HouseZoneType.COLONIA_VIEJA: return "ColoniaVieja"
		1, HouseZoneType.COLONIA_NUEVA: return "ColoniaNueva_Infonavit"
		2, HouseZoneType.ZONA_X: return "ZonaX_Luxury"
		3, HouseZoneType.COMMERCIAL: return "Commercial_OTXO"
	return "House"


# ==============================================================================
# INFRAESTRUCTURA ELÉCTRICA PROCEDURAL POR MANZANA (MUFAS, MEDIDORES, SWITCHES)
# ==============================================================================

func _generate_electrical_infrastructure() -> void:
	generated_electrical_entries.clear()
	var infonavit_groups: Dictionary = {} # "block_frontSide" -> Array[Dictionary]

	for h in generated_houses:
		var zone_type: int = int(h.get("zone_type", 0))
		if zone_type == HouseZoneType.COMMERCIAL:
			continue

		if zone_type == HouseZoneType.COLONIA_VIEJA:
			_emit_wall_embedded_meter(h)
		elif zone_type == HouseZoneType.ZONA_X:
			_emit_single_corner_pillar(h)
		elif zone_type == HouseZoneType.COLONIA_NUEVA:
			var g_key := "%d_%d" % [int(h.get("block_index", 0)), int(h.get("front_side", 0))]
			if not infonavit_groups.has(g_key):
				infonavit_groups[g_key] = []
			infonavit_groups[g_key].append(h)

	for g_key in infonavit_groups:
		var group: Array = infonavit_groups[g_key]
		if group.is_empty():
			continue

		var f_side: int = int(group[0].get("front_side", 0))
		var along_x := (f_side == 0 or f_side == 2)
		group.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
			var ra: Rect2 = a["parcel_rect"]
			var rb: Rect2 = b["parcel_rect"]
			return (ra.position.x < rb.position.x) if along_x else (ra.position.y < rb.position.y)
		)

		var idx := 0
		while idx < group.size():
			var ha: Dictionary = group[idx]
			if idx + 1 < group.size():
				var hb: Dictionary = group[idx + 1]
				if _are_adjacent_streetfront_lots(ha, hb, along_x, f_side):
					_emit_shared_dual_pillar(ha, hb, along_x, f_side)
					idx += 2
					continue
			_emit_single_corner_pillar(ha)
			idx += 1


func _emit_wall_embedded_meter(house_entry: Dictionary) -> void:
	var plan: Dictionary = house_entry.get("facade_meter_plan", {})
	if plan.is_empty():
		return

	var meter_pos: Vector3 = plan["meter_world_pos"]
	var switch_pos: Vector3 = plan["switch_world_pos"]
	var meter_rot: float = float(plan.get("rotation_y", 0.0))
	var meter_basis := Basis(Vector3.UP, meter_rot)
	var meter_t := Transform3D(meter_basis, meter_pos)
	var switch_t := Transform3D(meter_basis, switch_pos)

	var h_node: Node = house_entry.get("house_node", null)
	var h_name: String = h_node.name if h_node != null else "ColoniaVieja"
	var h_seed: int = int(house_entry.get("house_seed", 0))
	var params := {
		"pillar_mode": ElectricServicePillarRecipeScript.PillarMode.WALL_EMBEDDED,
		"house_id_top": h_name,
		"meter_id_top": "CFE-CV-%04d" % absi(h_seed % 10000),
		"switch_transform": switch_t,
		"include_wall_mufa": true
	}

	var e_builder := ObjectBuilderScript.new()
	ElectricServicePillarRecipeScript.build(e_builder, meter_t, params)
	var levers := ElectricServicePillarRecipeScript.get_switch_lever_specs(meter_t, params)
	generated_electrical_entries.append({
		"anchor_pos": house_entry.get("anchor_pos", meter_pos),
		"builder": e_builder,
		"levers": levers
	})


func _emit_single_corner_pillar(house_entry: Dictionary) -> void:
	var rect: Rect2 = house_entry["parcel_rect"]
	var f_side: int = int(house_entry.get("front_side", 0))
	var f_dir: Vector3 = house_entry.get("facing_direction", Vector3(0.0, 0.0, 1.0))
	var edge_info := _get_lot_front_edge(rect, f_side)
	var t_len: float = edge_info["t_max"] - edge_info["t_min"]
	var t_pos: float = edge_info["t_min"] + minf(0.65, t_len * 0.25)
	var pos := _make_pillar_pos(t_pos, edge_info["front_coord"], edge_info["inward_sign"], f_side)
	var rot_y := atan2(f_dir.x, f_dir.z)
	var pillar_t := Transform3D(Basis(Vector3.UP, rot_y), pos)

	var h_node: Node = house_entry.get("house_node", null)
	var h_name: String = h_node.name if h_node != null else "LoteIndividual"
	var h_seed: int = int(house_entry.get("house_seed", 0))
	var params := {
		"pillar_mode": ElectricServicePillarRecipeScript.PillarMode.SINGLE_MONO,
		"house_id_top": h_name,
		"meter_id_top": "CFE-IND-%04d" % absi(h_seed % 10000)
	}

	var e_builder := ObjectBuilderScript.new()
	ElectricServicePillarRecipeScript.build(e_builder, pillar_t, params)
	var levers := ElectricServicePillarRecipeScript.get_switch_lever_specs(pillar_t, params)
	generated_electrical_entries.append({
		"anchor_pos": pos,
		"builder": e_builder,
		"levers": levers
	})


func _emit_shared_dual_pillar(ha: Dictionary, hb: Dictionary, along_x: bool, f_side: int) -> void:
	var ra: Rect2 = ha["parcel_rect"]
	var rb: Rect2 = hb["parcel_rect"]
	var ea := _get_lot_front_edge(ra, f_side)
	var eb := _get_lot_front_edge(rb, f_side)
	var shared_t: float = (ea["t_max"] + eb["t_min"]) * 0.5
	if not along_x:
		shared_t = (ea["t_max"] + eb["t_min"]) * 0.5
	var pos := _make_pillar_pos(shared_t, ea["front_coord"], ea["inward_sign"], f_side)
	var f_dir: Vector3 = ha.get("facing_direction", Vector3(0.0, 0.0, 1.0))
	var rot_y := atan2(f_dir.x, f_dir.z)
	var pillar_t := Transform3D(Basis(Vector3.UP, rot_y), pos)

	var node_a: Node = ha.get("house_node", null)
	var node_b: Node = hb.get("house_node", null)
	var name_a: String = node_a.name if node_a != null else "InfonavitA"
	var name_b: String = node_b.name if node_b != null else "InfonavitB"
	var seed_a: int = int(ha.get("house_seed", 0))
	var seed_b: int = int(hb.get("house_seed", 0))

	var params := {
		"pillar_mode": ElectricServicePillarRecipeScript.PillarMode.SHARED_DUAL,
		"house_id_top": name_a,
		"house_id_bottom": name_b,
		"meter_id_top": "CFE-CN-%04dA" % absi(seed_a % 10000),
		"meter_id_bottom": "CFE-CN-%04dB" % absi(seed_b % 10000)
	}

	var e_builder := ObjectBuilderScript.new()
	ElectricServicePillarRecipeScript.build(e_builder, pillar_t, params)
	var levers := ElectricServicePillarRecipeScript.get_switch_lever_specs(pillar_t, params)
	generated_electrical_entries.append({
		"anchor_pos": pos,
		"builder": e_builder,
		"levers": levers
	})


func _are_adjacent_streetfront_lots(ha: Dictionary, hb: Dictionary, along_x: bool, f_side: int) -> bool:
	var ra: Rect2 = ha["parcel_rect"]
	var rb: Rect2 = hb["parcel_rect"]
	var ea := _get_lot_front_edge(ra, f_side)
	var eb := _get_lot_front_edge(rb, f_side)
	var tangent_gap := absf(float(eb["t_min"]) - float(ea["t_max"])) if along_x else absf(float(eb["t_min"]) - float(ea["t_max"]))
	var front_align := absf(float(eb["front_coord"]) - float(ea["front_coord"]))
	return tangent_gap < 0.50 and front_align < 0.50


func _get_lot_front_edge(rect: Rect2, f_side: int) -> Dictionary:
	# Garantiza retranqueo de 0.27 m dentro del predio para no invadir jamás la banqueta
	match f_side:
		0: # Norte (-Z): cara frontal en rect.position.y, interior hacia +Z
			return { "t_min": rect.position.x, "t_max": rect.end.x, "front_coord": rect.position.y, "inward_sign": 1.0 }
		1: # Este (+X): cara frontal en rect.end.x, interior hacia -X
			return { "t_min": rect.position.y, "t_max": rect.end.y, "front_coord": rect.end.x, "inward_sign": -1.0 }
		2: # Sur (+Z): cara frontal en rect.end.y, interior hacia -Z
			return { "t_min": rect.position.x, "t_max": rect.end.x, "front_coord": rect.end.y, "inward_sign": -1.0 }
		_: # Oeste (-X): cara frontal en rect.position.x, interior hacia +X
			return { "t_min": rect.position.y, "t_max": rect.end.y, "front_coord": rect.position.x, "inward_sign": 1.0 }


func _make_pillar_pos(t_pos: float, front_coord: float, inward_sign: float, f_side: int) -> Vector3:
	var inset := 0.27 * inward_sign
	if f_side == 0 or f_side == 2:
		return Vector3(t_pos, 0.0, front_coord + inset)
	return Vector3(front_coord + inset, 0.0, t_pos)


func _commit_standalone_object_engine() -> void:
	if generated_interior_entries.is_empty() and generated_electrical_entries.is_empty():
		return

	var engine := ObjectEngineScript.new()
	engine.name = "HouseObjectEngine"
	add_child(engine)
	var master_builder := engine.get_builder()

	for item in generated_interior_entries:
		master_builder.merge_from(item["builder"])

	var levers_root: Node3D = null
	if not generated_electrical_entries.is_empty():
		levers_root = Node3D.new()
		levers_root.name = "ElectricalSwitchLevers"
		add_child(levers_root)

	for e_idx in range(generated_electrical_entries.size()):
		var entry: Dictionary = generated_electrical_entries[e_idx]
		master_builder.merge_from(entry["builder"])
		for spec in entry.get("levers", []):
			var lever := ElectricSwitchLeverScript.new()
			lever.name = "SwitchLever_%d_%s" % [e_idx, str(spec.get("slot", "0"))]
			lever.meter_id = str(spec.get("meter_id", "CFE-0000"))
			lever.assigned_house_id = str(spec.get("house_id", ""))
			lever.transform = spec.get("transform", Transform3D.IDENTITY)
			levers_root.add_child(lever)

	engine.commit()
