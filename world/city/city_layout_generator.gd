extends Node3D
class_name CityLayoutGenerator
## Generador procedural automatizado de trazados urbanos completos.
## Genera avenidas jerarquizadas (boulevards con camellón arbolado, arroyos naturales,
## avenidas comerciales) y colonias residenciales con patrones de manzana orgánicos
## utilizando exclusivamente el motor matemático RoadTrajectorySystem.

const RoadTrajectorySystem = preload("res://world/city/road_trajectory_system.gd")
const CityRoadPatterns = preload("res://world/city/city_road_patterns.gd")
const ProceduralRoadMaterials = preload("res://world/city/procedural_road_materials.gd")
const HOUSE_GENERATOR_SCRIPT := preload("res://world/city/house_generator.gd")
const DECORATION_GENERATOR_SCRIPT := preload("res://world/city/city_decoration.gd")
const ObjectEngineScript := preload("res://world/object_engine/object_engine.gd")
const StreetlightPoleRecipeScript := preload("res://world/object_engine/recipes/streetlight_pole_recipe.gd")


@export_group("Configuración de Ciudad")
@export var auto_generate: bool = true
@export var defer_tree_instantiation: bool = false
@export var rng_seed: int = 0
@export var randomize_seed_on_run: bool = false
@export var avenue_type: CityRoadPatterns.AvenueType = CityRoadPatterns.AvenueType.DIVIDED_BOULEVARD
@export var neighborhood_pattern: CityRoadPatterns.NeighborhoodPattern = CityRoadPatterns.NeighborhoodPattern.STAGGERED_GRID
@export var neighborhood_zone: CityRoadPatterns.NeighborhoodZoneType = CityRoadPatterns.NeighborhoodZoneType.ZONAS_MIXTAS
@export_range(200.0, 3000.0, 20.0) var city_length: float = 720.0
@export_range(1, 8, 1) var neighborhood_blocks_per_side: int = 4

@export_group("Casas")
@export var generate_houses: bool = true
@export var house_randomize_seed_on_run: bool = false
@export var house_rng_seed_offset: int = 1009
@export var house_show_debug_labels: bool = false
@export var house_show_roofs: bool = true
@export var house_show_fences: bool = true
@export_range(0.0, 1.0, 0.05) var house_fence_probability: float = 0.70
@export_range(0.0, 1.0, 0.05) var vacant_lot_probability: float = 0.15
@export var defer_interior_commit: bool = false

@export_group("Comercios OTXO")
@export_range(0, 4, 1) var otxo_min_count: int = 2
@export_range(0, 8, 1) var otxo_max_count: int = 4

@export_group("Decoraciones Urbanas")
@export var scatter_decorations: bool = true
@export var decoration_randomize_seed_on_run: bool = false
@export var decoration_rng_seed_offset: int = 2027

@export_group("Visualización de Lotes")
@export var show_parcel_outlines: bool = true
@export var parcel_outline_color: Color = Color(1.0, 0.05, 0.45, 1.0)
@export var parcel_outline_thickness: float = 0.6

# Propiedades públicas consumidas por CityWorldSpawner y HouseGenerator
var block_parcels: Array[Dictionary] = []
var block_rects: Array[Rect2] = []
var otxo_parcel_indices: Array[int] = []
var generated_footprint_aabb: AABB = AABB()
var deferred_tree_requests: Array[Dictionary] = []

static var _median_grass_mat: StandardMaterial3D = null
static var _stream_bank_mat: StandardMaterial3D = null
static var _stream_stone_mat: StandardMaterial3D = null
static var _stream_water_mat: StandardMaterial3D = null

var _road_system: RoadTrajectorySystem
var _median_root: Node3D
var _parcel_outline_root: Node3D
var _house_generator: HouseGenerator
var _decoration_generator: CityDecoration
var _object_engine: ObjectEngine
var _rng: RandomNumberGenerator


func _ready() -> void:
	if auto_generate:
		generate_city()


func get_generated_footprint_aabb() -> AABB:
	if generated_footprint_aabb.size.x <= 0.0 or generated_footprint_aabb.size.z <= 0.0:
		_compute_footprint()
	return generated_footprint_aabb


## Punto de entrada principal para generar la ciudad completa
func generate_city() -> void:
	_rng = RandomNumberGenerator.new()
	if randomize_seed_on_run:
		_rng.randomize()
		rng_seed = _rng.seed
	else:
		_rng.seed = rng_seed

	_cleanup_children()

	_road_system = RoadTrajectorySystem.new()
	_road_system.name = "RoadTrajectorySystem"
	add_child(_road_system)

	_median_root = Node3D.new()
	_median_root.name = "CentralMedians"
	add_child(_median_root)

	var avenue_cfg := CityRoadPatterns.get_avenue_config(avenue_type)
	var hood_cfg := CityRoadPatterns.get_neighborhood_config(neighborhood_pattern)

	# 1. Trazado jerárquico de la red vial
	_road_system.begin_batch()
	var layout_data := _build_road_network(avenue_cfg, hood_cfg)

	# 2. Generación geométrica procedural continua (asfalto, banquetas, bordillos, señalización)
	_road_system.end_batch()

	# 3. Construcción y ambientación del camellón central / arroyo con árboles
	_build_median_features(avenue_cfg, layout_data["crossover_z"], hood_cfg, layout_data.get("z_splits", []))

	# 3b. Postes de luz y luminarias con el Motor de Objetos (+0 Draw Calls)
	_build_streetlights()

	# 4. Cálculo de manzanas y parcelamiento de lotes
	_build_parcels(layout_data["blocks"], avenue_cfg, hood_cfg, layout_data.get("block_zones", []), layout_data.get("block_sectors", []))

	# 5. Medir huella total para el aplanado de terreno
	_compute_footprint()

	# 6. Spawners de casas y decoración urbana
	_create_house_generator()
	_create_decoration_generator()

	print("[CityLayoutGenerator] Ciudad generada: %d tramos viales, %d manzanas, %d parcelas, %d OTXOs (Semilla: %d)" % [
		_road_system.get_all_segments().size(),
		block_rects.size(),
		block_parcels.size(),
		otxo_parcel_indices.size(),
		rng_seed
	])


func _cleanup_children() -> void:
	block_parcels.clear()
	block_rects.clear()
	otxo_parcel_indices.clear()
	deferred_tree_requests.clear()
	for child in get_children():
		child.queue_free()
	_road_system = null
	_median_root = null
	_parcel_outline_root = null
	_house_generator = null
	_decoration_generator = null
	_object_engine = null


# ==============================================================================
# TRAZADO JERÁRQUICO VIAL (AVENIDAS Y COLONIAS)
# ==============================================================================

func _build_road_network(avenue_cfg: CityRoadPatterns.AvenueConfig, hood_cfg: CityRoadPatterns.NeighborhoodConfig) -> Dictionary:
	var half_len := city_length * 0.5
	var half_width := half_len
	var cols := 3
	var rows := 3

	var step_z := city_length / float(rows)
	var z_splits: Array[float] = []
	for i in range(rows + 1):
		z_splits.append(-half_len + float(i) * step_z)

	var step_x := (half_width * 2.0) / float(cols)
	var x_splits: Array[float] = []
	for i in range(cols + 1):
		x_splits.append(-half_width + float(i) * step_x)

	# 1. Asignación de Zonificación Urbana (Macro-Colonias con reglas contiguas)
	var sector_zones := _assign_sector_zones(cols, rows)

	# 2. Asignación de Orientación por Sector ("Calles acostadas" vs "Calles paradas")
	var sector_orientations := _assign_sector_orientations(cols, rows)

	# 3. Trazado de Avenida Central / Boulevard Longitudinal (Eje X = 0)
	var crossover_z: Array[float] = []
	for i in range(z_splits.size()):
		crossover_z.append(z_splits[i])
		if i < z_splits.size() - 1:
			var mid_z := (z_splits[i] + z_splits[i + 1]) * 0.5
			crossover_z.append(mid_z)
	crossover_z.sort()

	if avenue_cfg.type == CityRoadPatterns.AvenueType.COMMERCIAL_MAIN:
		_build_commercial_avenue(avenue_cfg, crossover_z)
	else:
		_build_divided_avenue(avenue_cfg, crossover_z, hood_cfg)

	# 4. Trazado de Avenidas Transversales Colectoras (Este-Oeste)
	_build_transverse_avenues(z_splits, x_splits, avenue_cfg, hood_cfg)

	# 5. Trazado de Avenidas Secundarias Longitudinales (Norte-Sur)
	_build_secondary_avenues(x_splits, z_splits, hood_cfg)

	# 6. Trazado de Manzanas e Internos de cada Sector con medidas y orientaciones irregulares
	var blocks: Array[Rect2] = []
	var block_zones: Array = []
	var block_sectors: Array[Vector2i] = []

	var r_w := avenue_cfg.roadway_width
	var m_w := avenue_cfg.median_width
	var avenue_outer_w: float
	var avenue_outer_e: float
	if avenue_cfg.type == CityRoadPatterns.AvenueType.COMMERCIAL_MAIN:
		avenue_outer_w = -r_w * 0.5
		avenue_outer_e = +r_w * 0.5
	else:
		avenue_outer_w = -(m_w * 0.5 + r_w)
		avenue_outer_e = +(m_w * 0.5 + r_w)

	for gx in range(cols):
		for gz in range(rows):
			var z0: float = z_splits[gz]
			var z1: float = z_splits[gz + 1]
			var zone: CityRoadPatterns.NeighborhoodZoneType = sector_zones[gx][gz]
			var is_horiz: bool = sector_orientations[gx][gz]
			var s_coord := Vector2i(gx, gz)

			if gx == 0:
				# Flanco Oeste exterior: de x_splits[0] a x_splits[1]
				_build_sector_blocks(x_splits[0], x_splits[1], z0, z1, zone, is_horiz, hood_cfg, blocks, block_zones, avenue_cfg, x_splits, z_splits, avenue_outer_w, avenue_outer_e, block_sectors, s_coord)
			elif gx == 1:
				# Columna Central dividida por el boulevard en Ala Oeste y Ala Este:
				if avenue_outer_w > x_splits[1] + 25.0:
					_build_sector_blocks(x_splits[1], avenue_outer_w, z0, z1, zone, is_horiz, hood_cfg, blocks, block_zones, avenue_cfg, x_splits, z_splits, avenue_outer_w, avenue_outer_e, block_sectors, s_coord)
				if x_splits[2] > avenue_outer_e + 25.0:
					_build_sector_blocks(avenue_outer_e, x_splits[2], z0, z1, zone, is_horiz, hood_cfg, blocks, block_zones, avenue_cfg, x_splits, z_splits, avenue_outer_w, avenue_outer_e, block_sectors, s_coord)
			elif gx == 2:
				# Flanco Este exterior: de x_splits[2] a x_splits[3]
				_build_sector_blocks(x_splits[2], x_splits[3], z0, z1, zone, is_horiz, hood_cfg, blocks, block_zones, avenue_cfg, x_splits, z_splits, avenue_outer_w, avenue_outer_e, block_sectors, s_coord)

	return {
		"crossover_z": crossover_z,
		"blocks": blocks,
		"block_zones": block_zones,
		"block_sectors": block_sectors,
		"z_splits": z_splits
	}


func _build_divided_avenue(avenue_cfg: CityRoadPatterns.AvenueConfig, crossover_z: Array[float], hood_cfg: CityRoadPatterns.NeighborhoodConfig = null) -> void:
	var r_w := avenue_cfg.roadway_width
	var m_w := avenue_cfg.median_width
	var x_west := -(m_w * 0.5 + r_w * 0.5)
	var x_east := +(m_w * 0.5 + r_w * 0.5)
	var cross_w: float = hood_cfg.primary_collector_width if hood_cfg != null else RoadTrajectorySystem.STANDARD_WIDTH_DIVIDED_3LANE
	var cross_road_type: RoadTrajectorySystem.RoadType = RoadTrajectorySystem.RoadType.RURAL_PLAIN_2LANE

	var z_count := crossover_z.size()
	# Calzadas longitudinales de la avenida
	for i in range(z_count - 1):
		var z0: float = crossover_z[i]
		var z1: float = crossover_z[i + 1]

		# 1. Calzada Oeste (sentido Sur, dirección +Z)
		var p0_w := Vector3(x_west, 0.0, z0)
		var p1_w := Vector3(x_west, 0.0, z1)
		var ep0_w := _road_system.add_endpoint(p0_w, Vector3(0.0, 0.0, 1.0), r_w, avenue_cfg.road_type)
		var ep1_w := _road_system.add_endpoint(p1_w, Vector3(0.0, 0.0, 1.0), r_w, avenue_cfg.road_type)
		var seg_w = _road_system.connect_endpoints(ep0_w.id, ep1_w.id, r_w, avenue_cfg.road_type)
		# Banqueta exterior amplia hacia lotes (derecha en sentido +Z)
		_road_system.set_sidewalk(seg_w.id, false, true, avenue_cfg.outer_sidewalk_width)
		# Banqueta interior angosta hacia el camellón (izquierda en sentido +Z)
		_road_system.set_sidewalk(seg_w.id, true, avenue_cfg.inner_sidewalk_width > 0.1, avenue_cfg.inner_sidewalk_width)

		# 2. Calzada Este (sentido Norte, dirección -Z)
		var p0_e := Vector3(x_east, 0.0, z1)
		var p1_e := Vector3(x_east, 0.0, z0)
		var ep0_e := _road_system.add_endpoint(p0_e, Vector3(0.0, 0.0, -1.0), r_w, avenue_cfg.road_type)
		var ep1_e := _road_system.add_endpoint(p1_e, Vector3(0.0, 0.0, -1.0), r_w, avenue_cfg.road_type)
		var seg_e = _road_system.connect_endpoints(ep0_e.id, ep1_e.id, r_w, avenue_cfg.road_type)
		# Banqueta exterior amplia hacia lotes (derecha en sentido -Z)
		_road_system.set_sidewalk(seg_e.id, false, true, avenue_cfg.outer_sidewalk_width)
		# Banqueta interior angosta hacia el camellón (izquierda en sentido -Z)
		_road_system.set_sidewalk(seg_e.id, true, avenue_cfg.inner_sidewalk_width > 0.1, avenue_cfg.inner_sidewalk_width)

	# Cruces transversales (retornos y conectores entre calzadas)
	for i in range(z_count):
		var z_c: float = crossover_z[i]
		# Segmento conector cruzando el camellón de x_west a x_east
		var ep_c_w := _road_system.add_endpoint(Vector3(x_west, 0.0, z_c), Vector3(1.0, 0.0, 0.0), cross_w, cross_road_type)
		var ep_c_e := _road_system.add_endpoint(Vector3(x_east, 0.0, z_c), Vector3(1.0, 0.0, 0.0), cross_w, cross_road_type)
		var seg_cross = _road_system.connect_endpoints(ep_c_w.id, ep_c_e.id, cross_w, cross_road_type)
		if i == 0:
			# Extremo Norte de la avenida: banqueta exterior continua cerrando la avenida hacia el Norte (lado izquierdo)
			_road_system.set_sidewalk(seg_cross.id, true, true, CityRoadPatterns.SIDEWALK_WIDTH_RESIDENTIAL)
			_road_system.set_sidewalk(seg_cross.id, false, false)
		elif i == z_count - 1:
			# Extremo Sur de la avenida: banqueta exterior continua cerrando la avenida hacia el Sur (lado derecho)
			_road_system.set_sidewalk(seg_cross.id, true, false)
			_road_system.set_sidewalk(seg_cross.id, false, true, CityRoadPatterns.SIDEWALK_WIDTH_RESIDENTIAL)
		else:
			# Cruces intermedios del camellón: sin banquetas laterales para permitir giros vehiculares limpios
			_road_system.set_sidewalk(seg_cross.id, true, false)
			_road_system.set_sidewalk(seg_cross.id, false, false)


func _build_commercial_avenue(avenue_cfg: CityRoadPatterns.AvenueConfig, crossover_z: Array[float]) -> void:
	var r_w := avenue_cfg.roadway_width
	var z_count := crossover_z.size()
	for i in range(z_count - 1):
		var z0: float = crossover_z[i]
		var z1: float = crossover_z[i + 1]
		var ep0 := _road_system.add_endpoint(Vector3(0.0, 0.0, z0), Vector3(0.0, 0.0, 1.0), r_w, avenue_cfg.road_type)
		var ep1 := _road_system.add_endpoint(Vector3(0.0, 0.0, z1), Vector3(0.0, 0.0, 1.0), r_w, avenue_cfg.road_type)
		var seg = _road_system.connect_endpoints(ep0.id, ep1.id, r_w, avenue_cfg.road_type)
		_road_system.set_sidewalk(seg.id, true, true, avenue_cfg.outer_sidewalk_width)
		_road_system.set_sidewalk(seg.id, false, true, avenue_cfg.outer_sidewalk_width)


# ==============================================================================
# SUB-SISTEMA DE MACRO-SECTORES, ZONIFICACIÓN Y MANZANAS IRREGULARES
# ==============================================================================

func _assign_sector_zones(cols: int, rows: int) -> Array:
	var zones: Array = []
	for x in range(cols):
		var col_arr: Array = []
		for z in range(rows):
			col_arr.append(CityRoadPatterns.NeighborhoodZoneType.COLONIA_VIEJA)
		zones.append(col_arr)

	if neighborhood_zone != CityRoadPatterns.NeighborhoodZoneType.ZONAS_MIXTAS:
		for x in range(cols):
			for z in range(rows):
				zones[x][z] = neighborhood_zone
		return zones

	# REGLAS DE ZONIFICACIÓN URBANA:
	# 1. El Centro de la ciudad (1, 1) es SIEMPRE Colonia Vieja / Centro Histórico
	zones[1][1] = CityRoadPatterns.NeighborhoodZoneType.COLONIA_VIEJA

	# 2. Zona X (Zona de Ricos): Cluster contiguo obligatorio (en flanco/esquina Norte-Oeste)
	zones[0][0] = CityRoadPatterns.NeighborhoodZoneType.ZONA_X
	zones[0][1] = CityRoadPatterns.NeighborhoodZoneType.ZONA_X

	# 3. Colonia Nueva (Fraccionamiento Infonavit): Cluster contiguo obligatorio (en flanco/esquina Sur-Este)
	zones[2][1] = CityRoadPatterns.NeighborhoodZoneType.COLONIA_NUEVA
	zones[2][2] = CityRoadPatterns.NeighborhoodZoneType.COLONIA_NUEVA

	# 4. Los demás sectores ([0, 2], [1, 0], [1, 2], [2, 0]) son Barrios Tradicionales (Colonia Vieja)
	zones[0][2] = CityRoadPatterns.NeighborhoodZoneType.COLONIA_VIEJA
	zones[1][0] = CityRoadPatterns.NeighborhoodZoneType.COLONIA_VIEJA
	zones[1][2] = CityRoadPatterns.NeighborhoodZoneType.COLONIA_VIEJA
	zones[2][0] = CityRoadPatterns.NeighborhoodZoneType.COLONIA_VIEJA

	return zones


func _assign_sector_orientations(cols: int, rows: int) -> Array:
	var orientations: Array = []
	for x in range(cols):
		var col_arr: Array = []
		for z in range(rows):
			# Alternancia en patrón ortogonal:
			# true = Calles acostadas (orientación Este-Oeste, eje X)
			# false = Calles paradas (orientación Norte-Sur, eje Z)
			var is_horiz := ((x + z) % 2 == 0)
			col_arr.append(is_horiz)
		orientations.append(col_arr)
	return orientations


func _build_transverse_avenues(
	z_splits: Array[float],
	x_splits: Array[float],
	avenue_cfg: CityRoadPatterns.AvenueConfig,
	hood_cfg: CityRoadPatterns.NeighborhoodConfig
) -> void:
	var trans_w: float = hood_cfg.primary_collector_width
	var x_min: float = x_splits[0]
	var x_max: float = x_splits[x_splits.size() - 1]

	var r_w := avenue_cfg.roadway_width
	var m_w := avenue_cfg.median_width
	var x_center_w := -(m_w * 0.5 + r_w * 0.5) if avenue_cfg.type != CityRoadPatterns.AvenueType.COMMERCIAL_MAIN else 0.0
	var x_center_e := +(m_w * 0.5 + r_w * 0.5) if avenue_cfg.type != CityRoadPatterns.AvenueType.COMMERCIAL_MAIN else 0.0

	var collector_type: RoadTrajectorySystem.RoadType = hood_cfg.primary_collector_road_type if ("primary_collector_road_type" in hood_cfg) else RoadTrajectorySystem.RoadType.DIVIDED_MEDIAN_3LANE

	for i in range(1, z_splits.size() - 1):
		var z_c: float = z_splits[i]

		# 1. Tramo Oeste: desde x_min pasando por x_splits[1] (Avenida Secundaria) hasta el boulevard central
		var ep_w0 := _road_system.add_endpoint(Vector3(x_min, 0.0, z_c), Vector3(1.0, 0.0, 0.0), trans_w, collector_type)
		var ep_w_mid := _road_system.add_endpoint(Vector3(x_splits[1], 0.0, z_c), Vector3(1.0, 0.0, 0.0), trans_w, collector_type)
		var seg_w0 := _road_system.connect_endpoints(ep_w0.id, ep_w_mid.id, trans_w, collector_type)
		_road_system.set_both_sidewalks(seg_w0.id, true, true, CityRoadPatterns.SIDEWALK_WIDTH_AVENUE)

		var ep_w1 := _road_system.add_endpoint(Vector3(x_center_w, 0.0, z_c), Vector3(1.0, 0.0, 0.0), trans_w, collector_type)
		var seg_w1 := _road_system.connect_endpoints(ep_w_mid.id, ep_w1.id, trans_w, collector_type)
		_road_system.set_both_sidewalks(seg_w1.id, true, true, CityRoadPatterns.SIDEWALK_WIDTH_AVENUE)

		# 2. Tramo Este: desde el boulevard central pasando por x_splits[2] (Avenida Secundaria) hasta x_max
		var ep_e0 := _road_system.add_endpoint(Vector3(x_center_e, 0.0, z_c), Vector3(1.0, 0.0, 0.0), trans_w, collector_type)
		var ep_e_mid := _road_system.add_endpoint(Vector3(x_splits[2], 0.0, z_c), Vector3(1.0, 0.0, 0.0), trans_w, collector_type)
		var seg_e0 := _road_system.connect_endpoints(ep_e0.id, ep_e_mid.id, trans_w, collector_type)
		_road_system.set_both_sidewalks(seg_e0.id, true, true, CityRoadPatterns.SIDEWALK_WIDTH_AVENUE)

		var ep_e1 := _road_system.add_endpoint(Vector3(x_max, 0.0, z_c), Vector3(1.0, 0.0, 0.0), trans_w, collector_type)
		var seg_e1 := _road_system.connect_endpoints(ep_e_mid.id, ep_e1.id, trans_w, collector_type)
		_road_system.set_both_sidewalks(seg_e1.id, true, true, CityRoadPatterns.SIDEWALK_WIDTH_AVENUE)


func _build_secondary_avenues(
	x_splits: Array[float],
	z_splits: Array[float],
	hood_cfg: CityRoadPatterns.NeighborhoodConfig
) -> void:
	var sec_w: float = hood_cfg.primary_collector_width
	var collector_type: RoadTrajectorySystem.RoadType = hood_cfg.primary_collector_road_type if ("primary_collector_road_type" in hood_cfg) else RoadTrajectorySystem.RoadType.DIVIDED_MEDIAN_3LANE

	for i in range(1, x_splits.size() - 1):
		var x_c: float = x_splits[i]
		for z_idx in range(z_splits.size() - 1):
			var z0: float = z_splits[z_idx]
			var z1: float = z_splits[z_idx + 1]
			var ep0 := _road_system.add_endpoint(Vector3(x_c, 0.0, z0), Vector3(0.0, 0.0, 1.0), sec_w, collector_type)
			var ep1 := _road_system.add_endpoint(Vector3(x_c, 0.0, z1), Vector3(0.0, 0.0, 1.0), sec_w, collector_type)
			var seg := _road_system.connect_endpoints(ep0.id, ep1.id, sec_w, collector_type)
			_road_system.set_both_sidewalks(seg.id, true, true, CityRoadPatterns.SIDEWALK_WIDTH_RESIDENTIAL)


func _build_sector_blocks(
	sec_x0: float, sec_x1: float,
	sec_z0: float, sec_z1: float,
	zone: CityRoadPatterns.NeighborhoodZoneType,
	default_is_horiz: bool,
	hood_cfg: CityRoadPatterns.NeighborhoodConfig,
	out_blocks: Array[Rect2],
	out_zones: Array,
	avenue_cfg: CityRoadPatterns.AvenueConfig = null,
	x_splits: Array[float] = [],
	z_splits: Array[float] = [],
	avenue_outer_w: float = 0.0,
	avenue_outer_e: float = 0.0,
	out_sectors: Array[Vector2i] = [],
	sector_coord: Vector2i = Vector2i.ZERO
) -> void:
	var res_w := hood_cfg.residential_street_width
	var sw_w := CityRoadPatterns.SIDEWALK_WIDTH_RESIDENTIAL
	var corridor_w := res_w + 2.0 * sw_w

	var sec_w := absf(sec_x1 - sec_x0)
	var sec_h := absf(sec_z1 - sec_z0)

	if sec_w < 35.0 or sec_h < 35.0:
		return

	# Margen de seguridad amplio contra avenidas principales (para que las banquetas y calzadas nunca sean invadidas)
	var col_half_clearance: float = (hood_cfg.primary_collector_width * 0.5) + CityRoadPatterns.SIDEWALK_WIDTH_AVENUE + 2.0

	var sec_m_west: float
	if not x_splits.is_empty() and absf(sec_x0 - x_splits[0]) < 1.0:
		sec_m_west = 12.0
	elif absf(sec_x0 - avenue_outer_e) < 1.0:
		sec_m_west = (avenue_cfg.outer_sidewalk_width if avenue_cfg != null else 3.0) + 2.0
	elif not x_splits.is_empty() and (absf(sec_x0 - x_splits[1]) < 1.0 or absf(sec_x0 - x_splits[2]) < 1.0):
		sec_m_west = col_half_clearance
	else:
		sec_m_west = 12.0

	var sec_m_east: float
	if not x_splits.is_empty() and absf(sec_x1 - x_splits[x_splits.size() - 1]) < 1.0:
		sec_m_east = 12.0
	elif absf(sec_x1 - avenue_outer_w) < 1.0:
		sec_m_east = (avenue_cfg.outer_sidewalk_width if avenue_cfg != null else 3.0) + 2.0
	elif not x_splits.is_empty() and (absf(sec_x1 - x_splits[1]) < 1.0 or absf(sec_x1 - x_splits[2]) < 1.0):
		sec_m_east = col_half_clearance
	else:
		sec_m_east = 12.0

	var sec_m_north: float
	if not z_splits.is_empty() and absf(sec_z0 - z_splits[0]) < 1.0:
		sec_m_north = 12.0
	else:
		sec_m_north = col_half_clearance

	var sec_m_south: float
	if not z_splits.is_empty() and absf(sec_z1 - z_splits[z_splits.size() - 1]) < 1.0:
		sec_m_south = 12.0
	else:
		sec_m_south = col_half_clearance

	var b_rng := RandomNumberGenerator.new()
	b_rng.seed = rng_seed + int(absf(sec_x0) * 19.0 + absf(sec_z0) * 37.0)

	var macro_cols := 2 if sec_w >= 150.0 else 1
	var macro_rows := 2 if sec_h >= 150.0 else 1

	var step_mx := sec_w / float(macro_cols)
	var step_mz := sec_h / float(macro_rows)

	var res_road_type: RoadTrajectorySystem.RoadType = hood_cfg.residential_road_type if ("residential_road_type" in hood_cfg) else RoadTrajectorySystem.RoadType.RESIDENTIAL_3LANE

	# 1. Calles divisorias macro (conectadas tramo por tramo compartiendo endpoints)
	if macro_cols > 1:
		for c in range(1, macro_cols):
			var div_x := sec_x0 + float(c) * step_mx
			for r in range(macro_rows):
				var rz0 := sec_z0 + float(r) * step_mz
				var rz1 := rz0 + step_mz
				var ep0 := _road_system.add_endpoint(Vector3(div_x, 0.0, rz0), Vector3(0.0, 0.0, 1.0), res_w, res_road_type)
				var ep1 := _road_system.add_endpoint(Vector3(div_x, 0.0, rz1), Vector3(0.0, 0.0, 1.0), res_w, res_road_type)
				var seg := _road_system.connect_endpoints(ep0.id, ep1.id, res_w, res_road_type)
				_road_system.set_both_sidewalks(seg.id, true, true, sw_w)

	if macro_rows > 1:
		for r in range(1, macro_rows):
			var div_z := sec_z0 + float(r) * step_mz
			for c in range(macro_cols):
				var cx0 := sec_x0 + float(c) * step_mx
				var cx1 := cx0 + step_mx
				var ep0 := _road_system.add_endpoint(Vector3(cx0, 0.0, div_z), Vector3(1.0, 0.0, 0.0), res_w, res_road_type)
				var ep1 := _road_system.add_endpoint(Vector3(cx1, 0.0, div_z), Vector3(1.0, 0.0, 0.0), res_w, res_road_type)
				var seg := _road_system.connect_endpoints(ep0.id, ep1.id, res_w, res_road_type)
				_road_system.set_both_sidewalks(seg.id, true, true, sw_w)

	# 2. Generar cada macro-cuadra con su orientación y calles internas compartiendo cruces
	var target_depth := CityRoadPatterns.get_zone_block_depth(zone)

	for mc in range(macro_cols):
		for mr in range(macro_rows):
			var mx0 := sec_x0 + float(mc) * step_mx
			var mx1 := mx0 + step_mx
			var mz0 := sec_z0 + float(mr) * step_mz
			var mz1 := mz0 + step_mz

			var mb_w := mx1 - mx0
			var mb_h := mz1 - mz0

			var is_horiz := ((mc + mr) % 2 == 0) if default_is_horiz else ((mc + mr) % 2 == 1)
			if b_rng.randf() < 0.15:
				is_horiz = not is_horiz

			var bx_coords: Array[float] = []
			var bz_coords: Array[float] = []

			if is_horiz:
				var num_tiers := maxi(int(round(mb_h / (target_depth + corridor_w))), 1)
				var pitch_z := mb_h / float(num_tiers)
				for t in range(num_tiers + 1):
					bz_coords.append(mz0 + float(t) * pitch_z)

				var target_len := 150.0 if zone != CityRoadPatterns.NeighborhoodZoneType.ZONA_X else 200.0
				var num_cuts := maxi(int(round(mb_w / target_len)), 1)
				var pitch_x := mb_w / float(num_cuts)
				for c in range(num_cuts + 1):
					bx_coords.append(mx0 + float(c) * pitch_x)

			else:
				var num_tiers := maxi(int(round(mb_w / (target_depth + corridor_w))), 1)
				var pitch_x := mb_w / float(num_tiers)
				for t in range(num_tiers + 1):
					bx_coords.append(mx0 + float(t) * pitch_x)

				var target_len := 150.0 if zone != CityRoadPatterns.NeighborhoodZoneType.ZONA_X else 200.0
				var num_cuts := maxi(int(round(mb_h / target_len)), 1)
				var pitch_z := mb_h / float(num_cuts)
				for c in range(num_cuts + 1):
					bz_coords.append(mz0 + float(c) * pitch_z)

			# Trazar calles internas horizontales conectadas tramo por tramo entre los cruces
			for r in range(1, bz_coords.size() - 1):
				var z_line := bz_coords[r]
				for c in range(bx_coords.size() - 1):
					var cx0 := bx_coords[c]
					var cx1 := bx_coords[c + 1]
					var ep0 := _road_system.add_endpoint(Vector3(cx0, 0.0, z_line), Vector3(1.0, 0.0, 0.0), res_w, res_road_type)
					var ep1 := _road_system.add_endpoint(Vector3(cx1, 0.0, z_line), Vector3(1.0, 0.0, 0.0), res_w, res_road_type)
					var seg := _road_system.connect_endpoints(ep0.id, ep1.id, res_w, res_road_type)
					_road_system.set_both_sidewalks(seg.id, true, true, sw_w)

			# Trazar calles internas verticales conectadas tramo por tramo entre los cruces
			for c in range(1, bx_coords.size() - 1):
				var x_line := bx_coords[c]
				for r in range(bz_coords.size() - 1):
					var rz0 := bz_coords[r]
					var rz1 := bz_coords[r + 1]
					var ep0 := _road_system.add_endpoint(Vector3(x_line, 0.0, rz0), Vector3(0.0, 0.0, 1.0), res_w, res_road_type)
					var ep1 := _road_system.add_endpoint(Vector3(x_line, 0.0, rz1), Vector3(0.0, 0.0, 1.0), res_w, res_road_type)
					var seg := _road_system.connect_endpoints(ep0.id, ep1.id, res_w, res_road_type)
					_road_system.set_both_sidewalks(seg.id, true, true, sw_w)

			# Generar manzanas parcelables respetando márgenes según calle colindante
			var internal_margin := res_w * 0.5 + sw_w
			for c in range(bx_coords.size() - 1):
				var bx0 := bx_coords[c]
				var bx1 := bx_coords[c + 1]
				var m_w := sec_m_west if absf(bx0 - sec_x0) < 0.5 else internal_margin
				var m_e := sec_m_east if absf(bx1 - sec_x1) < 0.5 else internal_margin

				for r in range(bz_coords.size() - 1):
					var bz0 := bz_coords[r]
					var bz1 := bz_coords[r + 1]
					var m_n := sec_m_north if absf(bz0 - sec_z0) < 0.5 else internal_margin
					var m_s := sec_m_south if absf(bz1 - sec_z1) < 0.5 else internal_margin

					var block_rect := Rect2(
						Vector2(bx0 + m_w, bz0 + m_n),
						Vector2((bx1 - bx0) - (m_w + m_e), (bz1 - bz0) - (m_n + m_s))
					)
					if block_rect.size.x >= 14.0 and block_rect.size.y >= 14.0:
						out_blocks.append(block_rect)
						out_zones.append(zone)
						out_sectors.append(sector_coord)


# ==============================================================================
# CAMELLONES CENTRALES, ÁRBOLES Y ARROYOS
# ==============================================================================

func _build_median_features(
	avenue_cfg: CityRoadPatterns.AvenueConfig,
	crossover_z: Array[float],
	hood_cfg: CityRoadPatterns.NeighborhoodConfig = null,
	z_splits: Array[float] = []
) -> void:
	if avenue_cfg.type == CityRoadPatterns.AvenueType.COMMERCIAL_MAIN:
		return

	var m_w := avenue_cfg.median_width
	var z_count := crossover_z.size()

	var cross_ave_w: float = hood_cfg.primary_collector_width if hood_cfg != null else RoadTrajectorySystem.STANDARD_WIDTH_DIVIDED_3LANE
	var cross_res_w: float = hood_cfg.residential_street_width if hood_cfg != null else RoadTrajectorySystem.STANDARD_WIDTH_RESIDENTIAL_3LANE
	var ave_gap: float = (cross_ave_w * 0.5) + CityRoadPatterns.SIDEWALK_WIDTH_AVENUE + 2.5
	var res_gap: float = (cross_res_w * 0.5) + CityRoadPatterns.SIDEWALK_WIDTH_RESIDENTIAL + 2.0

	for i in range(z_count - 1):
		var z0: float = crossover_z[i]
		var z1: float = crossover_z[i + 1]

		var is_z0_ave := false
		for zs in z_splits:
			if absf(z0 - zs) < 2.0:
				is_z0_ave = true
				break
		var gap0 := ave_gap if is_z0_ave else res_gap

		var is_z1_ave := false
		for zs in z_splits:
			if absf(z1 - zs) < 2.0:
				is_z1_ave = true
				break
		var gap1 := ave_gap if is_z1_ave else res_gap

		var seg_z0 := z0 + gap0
		var seg_z1 := z1 - gap1
		var seg_len := seg_z1 - seg_z0
		if seg_len <= 5.0:
			continue

		if avenue_cfg.has_stream:
			_create_stream_segment(seg_z0, seg_z1, m_w, avenue_cfg)
		else:
			_create_boulevard_median_segment(seg_z0, seg_z1, m_w, avenue_cfg)

	# 2. Ambientar los camellones de tierra de todas las Avenidas Divididas de 6 carriles (DIVIDED_MEDIAN_3LANE)
	# tanto secundarias como transversales: árboles ProceduralTree y macetas cuadradas adaptativas
	var tree_req_target: Variant = deferred_tree_requests if defer_tree_instantiation else null
	for seg_item in _road_system.get_all_segments():
		var seg: RoadTrajectorySystem.RoadSegment = seg_item
		if seg.road_type == RoadTrajectorySystem.RoadType.DIVIDED_MEDIAN_3LANE:
			if seg.id % 2 == 0:
				_road_system.spawn_median_trees(_median_root, "classic_oak" if _rng.randf() < 0.6 else "autumn_birch", seg.id, tree_req_target)
			else:
				_road_system.spawn_median_planters(_median_root, true, seg.id, tree_req_target)


func _create_boulevard_median_segment(z0: float, z1: float, m_w: float, avenue_cfg: CityRoadPatterns.AvenueConfig) -> void:
	var seg_len := z1 - z0
	if seg_len <= 4.0:
		return

	var mesh_inst := MeshInstance3D.new()
	mesh_inst.name = "Median_Grass_%.0f" % z0
	var plane := PlaneMesh.new()
	plane.size = Vector2(m_w, seg_len)
	mesh_inst.mesh = plane

	if _median_grass_mat == null:
		_median_grass_mat = StandardMaterial3D.new()
		_median_grass_mat.albedo_color = Color(0.25, 0.42, 0.20)
		_median_grass_mat.roughness = 0.90
	mesh_inst.material_override = _median_grass_mat
	mesh_inst.position = Vector3(0.0, 0.12, (z0 + z1) * 0.5)
	_median_root.add_child(mesh_inst)

	# Plantar árboles procedurales con margen de seguridad respecto a las cabeceras/cruces
	var tree_safety := 4.0
	var usable_dist := seg_len - 2.0 * tree_safety
	if usable_dist >= 4.0:
		var tree_step: float = avenue_cfg.tree_spacing
		var tree_count := maxi(1, int(round(usable_dist / tree_step)))
		var step := usable_dist / float(tree_count + 1)
		for t in range(1, tree_count + 1):
			var tz := z0 + tree_safety + float(t) * step
			var prof := "classic_oak" if _rng.randf() < 0.7 else "autumn_birch"
			var t_seed := _rng.randi()
			var tx := _rng.randf_range(-0.35, 0.35)
			var rot_y := _rng.randf_range(0.0, TAU)
			if defer_tree_instantiation:
				deferred_tree_requests.append({
					"pos": Vector3(tx, 0.12, tz),
					"profile_id": prof,
					"scale": 1.0,
					"rotation_y": rot_y
				})
				continue
			var tree := ProceduralTree.new()
			tree.profile_id = prof
			tree.tree_seed = t_seed
			_median_root.add_child(tree)
			tree.position = Vector3(tx, 0.12, tz)
			tree.rotation.y = rot_y


func _create_stream_segment(z0: float, z1: float, m_w: float, avenue_cfg: CityRoadPatterns.AvenueConfig) -> void:
	var bed_w := avenue_cfg.stream_bed_width
	var half_len := (z1 - z0)

	# Pasto y taludes a los lados del canal
	var bank_mesh := MeshInstance3D.new()
	bank_mesh.name = "Stream_Bank_%.0f" % z0
	var bank_plane := PlaneMesh.new()
	bank_plane.size = Vector2(m_w, half_len)
	bank_mesh.mesh = bank_plane
	if _stream_bank_mat == null:
		_stream_bank_mat = StandardMaterial3D.new()
		_stream_bank_mat.albedo_color = Color(0.24, 0.38, 0.18)
		_stream_bank_mat.roughness = 0.90
	bank_mesh.material_override = _stream_bank_mat
	bank_mesh.position = Vector3(0.0, 0.04, (z0 + z1) * 0.5)
	_median_root.add_child(bank_mesh)

	# Lecho rocoso del canal
	var bed_mesh := MeshInstance3D.new()
	bed_mesh.name = "Stream_Bed_%.0f" % z0
	var bed_plane := PlaneMesh.new()
	bed_plane.size = Vector2(bed_w + 1.5, half_len)
	bed_mesh.mesh = bed_plane
	if _stream_stone_mat == null:
		_stream_stone_mat = StandardMaterial3D.new()
		_stream_stone_mat.albedo_color = Color(0.35, 0.36, 0.32)
		_stream_stone_mat.roughness = 0.85
	bed_mesh.material_override = _stream_stone_mat
	bed_mesh.position = Vector3(0.0, 0.06, (z0 + z1) * 0.5)
	_median_root.add_child(bed_mesh)

	# Lámina de agua del arroyo
	var water_mesh := MeshInstance3D.new()
	water_mesh.name = "Stream_Water_%.0f" % z0
	var water_plane := PlaneMesh.new()
	water_plane.size = Vector2(bed_w, half_len)
	water_mesh.mesh = water_plane
	if _stream_water_mat == null:
		_stream_water_mat = StandardMaterial3D.new()
		_stream_water_mat.albedo_color = Color(0.14, 0.48, 0.65, 0.92)
		_stream_water_mat.roughness = 0.08
		_stream_water_mat.metallic = 0.25
		_stream_water_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	water_mesh.material_override = _stream_water_mat
	water_mesh.position = Vector3(0.0, 0.09, (z0 + z1) * 0.5)
	_median_root.add_child(water_mesh)

	# Vegetación de ribera a los lados del arroyo con ProceduralTree con margen de seguridad
	var tree_safety := 4.5
	var usable_len := half_len - 2.0 * tree_safety
	if usable_len >= 4.0:
		var tree_step := avenue_cfg.tree_spacing * 1.2
		var tree_count := maxi(1, int(round(usable_len / tree_step)))
		var step := usable_len / float(tree_count + 1)
		for t in range(1, tree_count + 1):
			var tz := z0 + tree_safety + float(t) * step
			for side in [-1.0, 1.0]:
				var prof := "weeping_willow" if _rng.randf() < 0.65 else "classic_oak"
				var t_seed := _rng.randi()
				var rot_y := _rng.randf_range(0.0, TAU)
				var pos := Vector3(side * (bed_w * 0.5 + 2.0), 0.05, tz)
				if defer_tree_instantiation:
					deferred_tree_requests.append({
						"pos": pos,
						"profile_id": prof,
						"scale": 1.0,
						"rotation_y": rot_y
					})
					continue
				var tree := ProceduralTree.new()
				tree.profile_id = prof
				tree.tree_seed = t_seed
				_median_root.add_child(tree)
				tree.position = pos
				tree.rotation.y = rot_y



# ==============================================================================
# SUBDIVISIÓN DE MANZANAS EN PARCELAS / LOTES (block_parcels)
# ==============================================================================

func _build_parcels(
	blocks: Array[Rect2],
	avenue_cfg: CityRoadPatterns.AvenueConfig,
	hood_cfg: CityRoadPatterns.NeighborhoodConfig,
	block_zones: Array = [],
	block_sectors: Array = []
) -> void:
	block_rects = blocks
	block_parcels.clear()
	otxo_parcel_indices.clear()

	if show_parcel_outlines:
		_parcel_outline_root = Node3D.new()
		_parcel_outline_root.name = "ParcelOutlines"
		add_child(_parcel_outline_root)

	for b_idx in range(blocks.size()):
		var block := blocks[b_idx]

		# Determinar la zona y sector macro (gx, gz) de la manzana
		var eff_zone := neighborhood_zone
		if b_idx < block_zones.size() and block_zones[b_idx] != null:
			eff_zone = block_zones[b_idx]
		elif neighborhood_zone == CityRoadPatterns.NeighborhoodZoneType.ZONAS_MIXTAS:
			var b_center := block.position + block.size * 0.5
			if b_center.x < 0.0:
				if b_center.y < 0.0:
					eff_zone = CityRoadPatterns.NeighborhoodZoneType.COLONIA_VIEJA
				else:
					eff_zone = CityRoadPatterns.NeighborhoodZoneType.ZONA_X
			else:
				eff_zone = CityRoadPatterns.NeighborhoodZoneType.COLONIA_NUEVA

		var sector_coord := Vector2i(0, 0)
		if b_idx < block_sectors.size():
			sector_coord = block_sectors[b_idx]
		else:
			var half_l := maxf(city_length * 0.5, 1.0)
			var bc := block.position + block.size * 0.5
			sector_coord = Vector2i(
				clampi(int(floor(((bc.x + half_l) / (half_l * 2.0)) * 3.0)), 0, 2),
				clampi(int(floor(((bc.y + half_l) / (half_l * 2.0)) * 3.0)), 0, 2)
			)

		var block_prototype_seed := rng_seed + b_idx * 1337
		var lots := _subdivide_single_block(block, eff_zone, block_prototype_seed)
		for l_idx in range(lots.size()):
			var lot: Dictionary = lots[l_idx]
			lot["source_index"] = block_parcels.size()
			lot["block_index"] = b_idx
			lot["lot_index"] = l_idx
			lot["zone_type"] = eff_zone
			lot["sector_coord"] = sector_coord
			lot["prototype_seed"] = block_prototype_seed
			block_parcels.append(lot)

	# Asignar proceduralmente entre 2 y 4 tiendas OTXO (zone_type = 3) repartidas por cuadrícula
	_assign_otxo_commercial_lots()

	# Re-indexar source_index tras fusiones o divisiones de esquinas comerciales y dibujar contornos
	otxo_parcel_indices.clear()
	for i in range(block_parcels.size()):
		block_parcels[i]["source_index"] = i
		if int(block_parcels[i].get("zone_type", 0)) == 3:
			otxo_parcel_indices.append(i)
		if show_parcel_outlines and _parcel_outline_root != null:
			_add_parcel_outline_visual(block_parcels[i]["rect"])


func _lot_front_and_depth(rect: Rect2, front_side: int) -> Vector2:
	if front_side == 0 or front_side == 2:
		return Vector2(rect.size.x, rect.size.y)
	return Vector2(rect.size.y, rect.size.x)


func _merge_frontage_rects(rects: Array[Rect2], front_side: int) -> Rect2:
	var min_x := INF
	var max_x := -INF
	var min_y := INF
	var max_y := -INF
	var min_depth := INF
	for r in rects:
		min_x = minf(min_x, r.position.x)
		max_x = maxf(max_x, r.end.x)
		min_y = minf(min_y, r.position.y)
		max_y = maxf(max_y, r.end.y)
		var fd := _lot_front_and_depth(r, front_side)
		min_depth = minf(min_depth, fd.y)

	match front_side:
		0: # Frente Norte (-Y en Rect2)
			return Rect2(Vector2(min_x, min_y), Vector2(max_x - min_x, min_depth))
		2: # Frente Sur (+Y en Rect2)
			return Rect2(Vector2(min_x, max_y - min_depth), Vector2(max_x - min_x, min_depth))
		3: # Frente Oeste (-X en Rect2)
			return Rect2(Vector2(min_x, min_y), Vector2(min_depth, max_y - min_y))
		_: # Frente Este (+X en Rect2)
			return Rect2(Vector2(max_x - min_depth, min_y), Vector2(min_depth, max_y - min_y))


func _collect_otxo_corner_candidates() -> Dictionary:
	var by_block_side: Dictionary = {} # "b_f" -> Array[int]
	for i in range(block_parcels.size()):
		var lot := block_parcels[i]
		var key := "%d_%d" % [int(lot.get("block_index", -1)), int(lot.get("front_side", 0))]
		if not by_block_side.has(key):
			by_block_side[key] = []
		(by_block_side[key] as Array).append(i)

	var by_sector: Dictionary = {} # Vector2i -> Array[Dictionary]
	for key in by_block_side:
		var indices: Array = by_block_side[key]
		if indices.is_empty():
			continue
		var front_side: int = int(block_parcels[indices[0]].get("front_side", 0))
		var along_x := (front_side == 0 or front_side == 2)

		indices.sort_custom(func(ia: int, ib: int) -> bool:
			var ra: Rect2 = block_parcels[ia]["rect"]
			var rb: Rect2 = block_parcels[ib]["rect"]
			return (ra.position.x < rb.position.x) if along_x else (ra.position.y < rb.position.y)
		)

		var corner_starts: Array[bool] = [true]
		if indices.size() > 1:
			corner_starts.append(false)

		for from_start in corner_starts:
			var idx_seq: Array[int] = []
			var rects_seq: Array[Rect2] = []
			var cur := 0 if from_start else (indices.size() - 1)
			var step := 1 if from_start else -1

			var first_p_idx: int = indices[cur]
			var first_fd := _lot_front_and_depth(block_parcels[first_p_idx]["rect"], front_side)
			var mode := "direct"

			if first_fd.x > 21.5:
				mode = "split"
				idx_seq.append(first_p_idx)
				rects_seq.append(block_parcels[first_p_idx]["rect"])
			else:
				var sum_front := 0.0
				while cur >= 0 and cur < indices.size() and idx_seq.size() < 3:
					var p_idx: int = indices[cur]
					var r_cur: Rect2 = block_parcels[p_idx]["rect"]
					var fd_cur := _lot_front_and_depth(r_cur, front_side)
					if not rects_seq.is_empty():
						var r_prev: Rect2 = rects_seq[-1]
						var gap := (absf(r_cur.position.x - r_prev.end.x) if from_start else absf(r_prev.position.x - r_cur.end.x)) if along_x else (absf(r_cur.position.y - r_prev.end.y) if from_start else absf(r_prev.position.y - r_cur.end.y))
						var front_line_diff := absf((r_cur.position.y if front_side == 0 else r_cur.end.y) - (r_prev.position.y if front_side == 0 else r_prev.end.y)) if along_x else absf((r_cur.position.x if front_side == 3 else r_cur.end.x) - (r_prev.position.x if front_side == 3 else r_prev.end.x))
						if gap > 0.15 or front_line_diff > 0.15:
							break
					if sum_front >= 14.0 and (sum_front + fd_cur.x) > 22.0:
						break
					idx_seq.append(p_idx)
					rects_seq.append(r_cur)
					sum_front += fd_cur.x
					if sum_front >= 15.5:
						break
					cur += step
				if idx_seq.size() > 1:
					mode = "merge"

			var cand_rect := _merge_frontage_rects(rects_seq, front_side) if mode == "merge" else rects_seq[0]
			var cand_fd := _lot_front_and_depth(cand_rect, front_side)

			# Si el bloque es poco profundo (p. ej. Infonavit 25m partido en 12.5m), absorber también
			# los lotes espalda-con-espalda de la esquina (de calle a calle) para obtener ~20-26m de fondo OTXO
			if cand_fd.y < 19.5:
				var opp_side := (front_side + 2) % 4
				var opp_key := "%d_%d" % [int(block_parcels[first_p_idx]["block_index"]), opp_side]
				if by_block_side.has(opp_key):
					var c_t0 := cand_rect.position.x if along_x else cand_rect.position.y
					var c_t1 := cand_rect.end.x if along_x else cand_rect.end.y
					var paired_indices: Array[int] = idx_seq.duplicate()
					var paired_rects: Array[Rect2] = rects_seq.duplicate()
					var covered := 0.0
					for oi in by_block_side[opp_key]:
						var ro: Rect2 = block_parcels[oi]["rect"]
						var o_t0 := ro.position.x if along_x else ro.position.y
						var o_t1 := ro.end.x if along_x else ro.end.y
						var ov := minf(c_t1, o_t1) - maxf(c_t0, o_t0)
						if ov > 0.2:
							paired_indices.append(int(oi))
							paired_rects.append(ro)
							covered += ov
					if covered >= (c_t1 - c_t0) - 0.25 and paired_indices.size() > idx_seq.size():
						var min_x := INF
						var max_x := -INF
						var min_y := INF
						var max_y := -INF
						for pr in paired_rects:
							min_x = minf(min_x, pr.position.x)
							max_x = maxf(max_x, pr.end.x)
							min_y = minf(min_y, pr.position.y)
							max_y = maxf(max_y, pr.end.y)
						var full_corner := Rect2(Vector2(min_x, min_y), Vector2(max_x - min_x, max_y - min_y))
						var full_fd := _lot_front_and_depth(full_corner, front_side)
						if full_fd.y >= 19.5 and absf(full_fd.x - cand_fd.x) < 0.25:
							idx_seq = paired_indices
							cand_rect = full_corner
							cand_fd = full_fd
							mode = "merge"

			# Estándar OTXO oficial (ProceduralStoreShowcase): mínimo ~15m frente x 20m fondo (300-450 m²)
			if cand_fd.x < 14.5 or cand_fd.y < 19.0:
				continue

			var sector: Vector2i = block_parcels[first_p_idx].get("sector_coord", Vector2i.ZERO)
			if not by_sector.has(sector):
				by_sector[sector] = []
			(by_sector[sector] as Array).append({
				"sector": sector,
				"block_index": int(block_parcels[first_p_idx]["block_index"]),
				"front_side": front_side,
				"from_start": from_start,
				"mode": mode,
				"parcel_indices": idx_seq,
				"merged_rect": cand_rect,
				"center": cand_rect.position + cand_rect.size * 0.5,
				"depth_ok": cand_fd.y >= 20.0
			})

	return by_sector


func _assign_otxo_commercial_lots() -> void:
	if block_parcels.is_empty():
		return
	var min_c := maxi(0, otxo_min_count)
	var max_c := maxi(min_c, otxo_max_count)
	if max_c <= 0:
		return

	var otxo_rng := RandomNumberGenerator.new()
	otxo_rng.seed = rng_seed + 5517

	var by_sector := _collect_otxo_corner_candidates()
	if by_sector.is_empty():
		return

	var sectors: Array[Vector2i] = []
	for s in by_sector:
		sectors.append(s)

	# Determinar aleatoriamente (dependiente de semilla) entre min_c y max_c tiendas OTXO en total
	var capped_max := mini(max_c, sectors.size())
	var capped_min := mini(min_c, capped_max)
	var target_count := otxo_rng.randi_range(capped_min, capped_max)
	if target_count <= 0:
		return

	# Mezclar sectores y aplicar selección dispersa por distancia máxima en cuadrícula + espacio
	for i in range(sectors.size() - 1, 0, -1):
		var j := otxo_rng.randi_range(0, i)
		var tmp := sectors[i]
		sectors[i] = sectors[j]
		sectors[j] = tmp

	var chosen_candidates: Array[Dictionary] = []
	var chosen_sectors: Dictionary = {}

	var _pick_best_cand_in_sector := func(sec: Vector2i) -> Dictionary:
		var list: Array = by_sector[sec]
		var preferred: Array[Dictionary] = []
		for item in list:
			if item["depth_ok"]:
				preferred.append(item)
		var pool: Array = preferred if not preferred.is_empty() else list
		return pool[otxo_rng.randi_range(0, pool.size() - 1)]

	# Primer OTXO en un sector aleatorio de la mezcla
	var first_cand: Dictionary = _pick_best_cand_in_sector.call(sectors[0])
	chosen_candidates.append(first_cand)
	chosen_sectors[sectors[0]] = true

	# Siguientes OTXOs eligiendo sectores distintos lo más separados posible del resto
	while chosen_candidates.size() < target_count:
		var best_sector := Vector2i(-1, -1)
		var best_cand: Dictionary = {}
		var best_score := -1.0

		for sec in sectors:
			if chosen_sectors.has(sec):
				continue
			var cand: Dictionary = _pick_best_cand_in_sector.call(sec)
			var cpos: Vector2 = cand["center"]
			var min_dist := INF
			var min_grid_d := INF
			for prev in chosen_candidates:
				min_dist = minf(min_dist, cpos.distance_to(prev["center"]))
				min_grid_d = minf(min_grid_d, Vector2(sec).distance_to(Vector2(prev["sector"])))
			# Priorizar separación real entre cuadrículas y algo de variación procedural
			var score := min_grid_d * 100.0 + min_dist * 0.25 + otxo_rng.randf_range(0.0, 35.0)
			if score > best_score:
				best_score = score
				best_sector = sec
				best_cand = cand

		if best_cand.is_empty():
			break
		chosen_sectors[best_sector] = true
		chosen_candidates.append(best_cand)

	# Aplicar fusiones, divisiones de mega-lotes y marcado zone_type = 3 (COMMERCIAL)
	var indices_to_remove: Array[int] = []
	var lots_to_append: Array[Dictionary] = []

	for cand in chosen_candidates:
		var mode: String = cand["mode"]
		var p_indices: Array = cand["parcel_indices"]
		var front_side: int = int(cand["front_side"])
		var from_start: bool = bool(cand["from_start"])
		var along_x := (front_side == 0 or front_side == 2)

		if mode == "direct":
			var p_idx: int = p_indices[0]
			var d_lot: Dictionary = block_parcels[p_idx]
			d_lot["zone_type"] = 3
			var d_rect: Rect2 = d_lot["rect"]
			var d_fd := _lot_front_and_depth(d_rect, front_side)
			if d_fd.y > 27.5:
				# Recortar fondo excesivo (>27.5m, ej. lote pasante de 50m) dejando el remanente como lote trasero
				var target_d := clampf(otxo_rng.randf_range(22.0, 26.0), 20.0, d_fd.y - 12.0)
				var rem_d := d_fd.y - target_d
				var r_otxo_d: Rect2
				var r_back_d: Rect2
				match front_side:
					0:
						r_otxo_d = Rect2(d_rect.position, Vector2(d_rect.size.x, target_d))
						r_back_d = Rect2(Vector2(d_rect.position.x, d_rect.position.y + target_d), Vector2(d_rect.size.x, rem_d))
					2:
						r_back_d = Rect2(d_rect.position, Vector2(d_rect.size.x, rem_d))
						r_otxo_d = Rect2(Vector2(d_rect.position.x, d_rect.position.y + rem_d), Vector2(d_rect.size.x, target_d))
					3:
						r_otxo_d = Rect2(d_rect.position, Vector2(target_d, d_rect.size.y))
						r_back_d = Rect2(Vector2(d_rect.position.x + target_d, d_rect.position.y), Vector2(rem_d, d_rect.size.y))
					_:
						r_back_d = Rect2(d_rect.position, Vector2(rem_d, d_rect.size.y))
						r_otxo_d = Rect2(Vector2(d_rect.position.x + rem_d, d_rect.position.y), Vector2(target_d, d_rect.size.y))
				var back_lot := d_lot.duplicate()
				back_lot["rect"] = r_back_d
				back_lot["front_side"] = (front_side + 2) % 4
				back_lot["zone_type"] = CityRoadPatterns.NeighborhoodZoneType.ZONA_X
				lots_to_append.append(back_lot)
				d_lot["rect"] = r_otxo_d
		elif mode == "merge":
			var keep_idx: int = p_indices[0]
			block_parcels[keep_idx]["rect"] = cand["merged_rect"]
			block_parcels[keep_idx]["zone_type"] = 3
			for k in range(1, p_indices.size()):
				indices_to_remove.append(int(p_indices[k]))
		elif mode == "split":
			var p_idx: int = p_indices[0]
			var orig_lot: Dictionary = block_parcels[p_idx]
			var orig_rect: Rect2 = orig_lot["rect"]
			var full_front := orig_rect.size.x if along_x else orig_rect.size.y
			var otxo_front := clampf(otxo_rng.randf_range(15.5, 18.5), 15.0, full_front - 8.5)
			var rem_front := full_front - otxo_front
			var r_otxo: Rect2
			var r_rem: Rect2
			if along_x:
				if from_start:
					r_otxo = Rect2(orig_rect.position, Vector2(otxo_front, orig_rect.size.y))
					r_rem = Rect2(Vector2(orig_rect.position.x + otxo_front, orig_rect.position.y), Vector2(rem_front, orig_rect.size.y))
				else:
					r_rem = Rect2(orig_rect.position, Vector2(rem_front, orig_rect.size.y))
					r_otxo = Rect2(Vector2(orig_rect.position.x + rem_front, orig_rect.position.y), Vector2(otxo_front, orig_rect.size.y))
			else:
				if from_start:
					r_otxo = Rect2(orig_rect.position, Vector2(orig_rect.size.x, otxo_front))
					r_rem = Rect2(Vector2(orig_rect.position.x, orig_rect.position.y + otxo_front), Vector2(orig_rect.size.x, rem_front))
				else:
					r_rem = Rect2(orig_rect.position, Vector2(orig_rect.size.x, rem_front))
					r_otxo = Rect2(Vector2(orig_rect.position.x, orig_rect.position.y + rem_front), Vector2(orig_rect.size.x, otxo_front))

			# Si también tiene fondo > 27.5m, acotar el OTXO a 22..26m y liberar el lote trasero
			var split_fd := _lot_front_and_depth(r_otxo, front_side)
			if split_fd.y > 27.5:
				var target_sd := clampf(otxo_rng.randf_range(22.0, 26.0), 20.0, split_fd.y - 12.0)
				var rem_sd := split_fd.y - target_sd
				var r_back_s: Rect2
				match front_side:
					0:
						r_back_s = Rect2(Vector2(r_otxo.position.x, r_otxo.position.y + target_sd), Vector2(r_otxo.size.x, rem_sd))
						r_otxo = Rect2(r_otxo.position, Vector2(r_otxo.size.x, target_sd))
					2:
						r_back_s = Rect2(r_otxo.position, Vector2(r_otxo.size.x, rem_sd))
						r_otxo = Rect2(Vector2(r_otxo.position.x, r_otxo.position.y + rem_sd), Vector2(r_otxo.size.x, target_sd))
					3:
						r_back_s = Rect2(Vector2(r_otxo.position.x + target_sd, r_otxo.position.y), Vector2(rem_sd, r_otxo.size.y))
						r_otxo = Rect2(r_otxo.position, Vector2(target_sd, r_otxo.size.y))
					_:
						r_back_s = Rect2(r_otxo.position, Vector2(rem_sd, r_otxo.size.y))
						r_otxo = Rect2(Vector2(r_otxo.position.x + rem_sd, r_otxo.position.y), Vector2(target_sd, r_otxo.size.y))
				var s_back_lot := orig_lot.duplicate()
				s_back_lot["rect"] = r_back_s
				s_back_lot["front_side"] = (front_side + 2) % 4
				lots_to_append.append(s_back_lot)

			var rem_lot := orig_lot.duplicate()
			rem_lot["rect"] = r_rem
			lots_to_append.append(rem_lot)

			orig_lot["rect"] = r_otxo
			orig_lot["zone_type"] = 3

	indices_to_remove.sort()
	for r_i in range(indices_to_remove.size() - 1, -1, -1):
		block_parcels.remove_at(indices_to_remove[r_i])
	for extra_lot in lots_to_append:
		block_parcels.append(extra_lot)


func _subdivide_single_block(block: Rect2, zone: CityRoadPatterns.NeighborhoodZoneType, b_seed: int) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var w := block.size.x
	var h := block.size.y

	var b_rng := RandomNumberGenerator.new()
	b_rng.seed = b_seed

	if w >= h:
		# Manzana horizontal: calles en Norte y Sur. Slices a lo largo del eje X, fondo transversal en eje Y.
		var cur_x := block.position.x
		var end_x := block.position.x + w

		while cur_x < end_x - 0.5:
			var rem_x := end_x - cur_x
			var slice_len: float

			match zone:
				CityRoadPatterns.NeighborhoodZoneType.COLONIA_NUEVA:
					var target_len := 6.50
					var count := maxi(int(round(rem_x / target_len)), 1)
					slice_len = rem_x / float(count) if count == 1 else target_len

				CityRoadPatterns.NeighborhoodZoneType.COLONIA_VIEJA:
					if rem_x <= 15.0:
						slice_len = rem_x
					else:
						slice_len = b_rng.randf_range(8.0, 14.0)
						if rem_x - slice_len < 7.5:
							slice_len = rem_x * 0.5

				CityRoadPatterns.NeighborhoodZoneType.ZONA_X:
					if rem_x <= 46.0:
						slice_len = rem_x
					else:
						slice_len = b_rng.randf_range(22.0, 44.0)
						if rem_x - slice_len < 20.0:
							slice_len = rem_x * 0.5

				_:
					var count := maxi(int(round(rem_x / 12.0)), 1)
					slice_len = rem_x / float(count)

			# Partición en el eje transversal Y (fondo h entre Norte y Sur)
			# ¡Garantía matemática: depth_norte + depth_sur = h EXACTO (cero traslapes, cero vacíos)!
			match zone:
				CityRoadPatterns.NeighborhoodZoneType.COLONIA_NUEVA:
					var d := h * 0.50
					var r_n := Rect2(Vector2(cur_x, block.position.y), Vector2(slice_len, d))
					var r_s := Rect2(Vector2(cur_x, block.position.y + d), Vector2(slice_len, d))
					result.append({ "rect": r_n, "front_side": 0 })
					result.append({ "rect": r_s, "front_side": 2 })

				CityRoadPatterns.NeighborhoodZoneType.COLONIA_VIEJA:
					var split := b_rng.randf_range(0.46, 0.54)
					var d_n := h * split
					var d_s := h - d_n
					var r_n := Rect2(Vector2(cur_x, block.position.y), Vector2(slice_len, d_n))
					var r_s := Rect2(Vector2(cur_x, block.position.y + d_n), Vector2(slice_len, d_s))
					result.append({ "rect": r_n, "front_side": 0 })
					result.append({ "rect": r_s, "front_side": 2 })

				CityRoadPatterns.NeighborhoodZoneType.ZONA_X:
					var roll := b_rng.randf()
					if roll < 0.15 and slice_len >= 26.0 and slice_len <= 38.0:
						# Lote pasante / mega finca de doble frente (abarca todo el fondo de calle a calle)
						var r_full := Rect2(Vector2(cur_x, block.position.y), Vector2(slice_len, h))
						result.append({ "rect": r_full, "front_side": 0 })
					elif roll < 0.45 and slice_len >= 38.0:
						# Asimétrico: 1 lote monumental de un lado frente a 2 lotes en la espalda
						var wide_is_north := b_rng.randf() < 0.5
						var split := b_rng.randf_range(0.42, 0.48)
						var sub_len := slice_len * 0.5
						if wide_is_north:
							var d_n := h * split
							var d_s := h - d_n
							var r_n := Rect2(Vector2(cur_x, block.position.y), Vector2(slice_len, d_n))
							var r_s1 := Rect2(Vector2(cur_x, block.position.y + d_n), Vector2(sub_len, d_s))
							var r_s2 := Rect2(Vector2(cur_x + sub_len, block.position.y + d_n), Vector2(sub_len, d_s))
							result.append({ "rect": r_n, "front_side": 0 })
							result.append({ "rect": r_s1, "front_side": 2 })
							result.append({ "rect": r_s2, "front_side": 2 })
						else:
							var d_s := h * split
							var d_n := h - d_s
							var r_n1 := Rect2(Vector2(cur_x, block.position.y), Vector2(sub_len, d_n))
							var r_n2 := Rect2(Vector2(cur_x + sub_len, block.position.y), Vector2(sub_len, d_n))
							var r_s := Rect2(Vector2(cur_x, block.position.y + d_n), Vector2(slice_len, d_s))
							result.append({ "rect": r_n1, "front_side": 0 })
							result.append({ "rect": r_n2, "front_side": 0 })
							result.append({ "rect": r_s, "front_side": 2 })
					else:
						# Dos lotes espalda con espalda con fondo aleatorio complementario
						var split := b_rng.randf_range(0.38, 0.62)
						var d_n := h * split
						var d_s := h - d_n
						var r_n := Rect2(Vector2(cur_x, block.position.y), Vector2(slice_len, d_n))
						var r_s := Rect2(Vector2(cur_x, block.position.y + d_n), Vector2(slice_len, d_s))
						result.append({ "rect": r_n, "front_side": 0 })
						result.append({ "rect": r_s, "front_side": 2 })

				_:
					var d := h * 0.50
					var r_n := Rect2(Vector2(cur_x, block.position.y), Vector2(slice_len, d))
					var r_s := Rect2(Vector2(cur_x, block.position.y + d), Vector2(slice_len, d))
					result.append({ "rect": r_n, "front_side": 0 })
					result.append({ "rect": r_s, "front_side": 2 })

			cur_x += slice_len

	else:
		# Manzana vertical (más común, paralela a la avenida en eje Z)
		# Slices a lo largo del eje Z, fondo transversal en eje X (entre Oeste y Este).
		var cur_z := block.position.y
		var end_z := block.position.y + h

		while cur_z < end_z - 0.5:
			var rem_z := end_z - cur_z
			var slice_len: float

			match zone:
				CityRoadPatterns.NeighborhoodZoneType.COLONIA_NUEVA:
					var target_len := 6.50
					var count := maxi(int(round(rem_z / target_len)), 1)
					slice_len = rem_z / float(count) if count == 1 else target_len

				CityRoadPatterns.NeighborhoodZoneType.COLONIA_VIEJA:
					if rem_z <= 15.0:
						slice_len = rem_z
					else:
						slice_len = b_rng.randf_range(8.0, 14.0)
						if rem_z - slice_len < 7.5:
							slice_len = rem_z * 0.5

				CityRoadPatterns.NeighborhoodZoneType.ZONA_X:
					if rem_z <= 46.0:
						slice_len = rem_z
					else:
						slice_len = b_rng.randf_range(22.0, 44.0)
						if rem_z - slice_len < 20.0:
							slice_len = rem_z * 0.5

				_:
					var count := maxi(int(round(rem_z / 12.0)), 1)
					slice_len = rem_z / float(count)

			# Partición en el eje transversal X (fondo w entre Oeste y Este)
			# ¡Garantía matemática: depth_oeste + depth_este = w EXACTO (cero traslapes, cero vacíos)!
			match zone:
				CityRoadPatterns.NeighborhoodZoneType.COLONIA_NUEVA:
					var d := w * 0.50
					var r_w := Rect2(Vector2(block.position.x, cur_z), Vector2(d, slice_len))
					var r_e := Rect2(Vector2(block.position.x + d, cur_z), Vector2(d, slice_len))
					result.append({ "rect": r_w, "front_side": 3 })
					result.append({ "rect": r_e, "front_side": 1 })

				CityRoadPatterns.NeighborhoodZoneType.COLONIA_VIEJA:
					var split := b_rng.randf_range(0.46, 0.54)
					var d_w := w * split
					var d_e := w - d_w
					var r_w := Rect2(Vector2(block.position.x, cur_z), Vector2(d_w, slice_len))
					var r_e := Rect2(Vector2(block.position.x + d_w, cur_z), Vector2(d_e, slice_len))
					result.append({ "rect": r_w, "front_side": 3 })
					result.append({ "rect": r_e, "front_side": 1 })

				CityRoadPatterns.NeighborhoodZoneType.ZONA_X:
					var roll := b_rng.randf()
					if roll < 0.15 and slice_len >= 26.0 and slice_len <= 38.0:
						# Lote pasante / mega finca de doble frente (abarca todo el fondo de calle a calle)
						var r_full := Rect2(Vector2(block.position.x, cur_z), Vector2(w, slice_len))
						result.append({ "rect": r_full, "front_side": 3 })
					elif roll < 0.45 and slice_len >= 38.0:
						# Asimétrico: 1 lote monumental de un lado frente a 2 lotes en la espalda
						var wide_is_west := b_rng.randf() < 0.5
						var split := b_rng.randf_range(0.42, 0.48)
						var sub_len := slice_len * 0.5
						if wide_is_west:
							var d_w := w * split
							var d_e := w - d_w
							var r_w := Rect2(Vector2(block.position.x, cur_z), Vector2(d_w, slice_len))
							var r_e1 := Rect2(Vector2(block.position.x + d_w, cur_z), Vector2(d_e, sub_len))
							var r_e2 := Rect2(Vector2(block.position.x + d_w, cur_z + sub_len), Vector2(d_e, sub_len))
							result.append({ "rect": r_w, "front_side": 3 })
							result.append({ "rect": r_e1, "front_side": 1 })
							result.append({ "rect": r_e2, "front_side": 1 })
						else:
							var d_e := w * split
							var d_w := w - d_e
							var r_w1 := Rect2(Vector2(block.position.x, cur_z), Vector2(d_w, sub_len))
							var r_w2 := Rect2(Vector2(block.position.x, cur_z + sub_len), Vector2(d_w, sub_len))
							var r_e := Rect2(Vector2(block.position.x + d_w, cur_z), Vector2(d_e, slice_len))
							result.append({ "rect": r_w1, "front_side": 3 })
							result.append({ "rect": r_w2, "front_side": 3 })
							result.append({ "rect": r_e, "front_side": 1 })
					else:
						# Dos lotes espalda con espalda con fondo aleatorio complementario
						var split := b_rng.randf_range(0.38, 0.62)
						var d_w := w * split
						var d_e := w - d_w
						var r_w := Rect2(Vector2(block.position.x, cur_z), Vector2(d_w, slice_len))
						var r_e := Rect2(Vector2(block.position.x + d_w, cur_z), Vector2(d_e, slice_len))
						result.append({ "rect": r_w, "front_side": 3 })
						result.append({ "rect": r_e, "front_side": 1 })

				_:
					var d := w * 0.50
					var r_w := Rect2(Vector2(block.position.x, cur_z), Vector2(d, slice_len))
					var r_e := Rect2(Vector2(block.position.x + d, cur_z), Vector2(d, slice_len))
					result.append({ "rect": r_w, "front_side": 3 })
					result.append({ "rect": r_e, "front_side": 1 })

			cur_z += slice_len

	return result


func _add_parcel_outline_visual(rect: Rect2) -> void:
	var im := ImmediateMesh.new()
	im.surface_begin(Mesh.PRIMITIVE_LINE_STRIP)
	var y := 0.20
	im.surface_add_vertex(Vector3(rect.position.x, y, rect.position.y))
	im.surface_add_vertex(Vector3(rect.position.x + rect.size.x, y, rect.position.y))
	im.surface_add_vertex(Vector3(rect.position.x + rect.size.x, y, rect.position.y + rect.size.y))
	im.surface_add_vertex(Vector3(rect.position.x, y, rect.position.y + rect.size.y))
	im.surface_add_vertex(Vector3(rect.position.x, y, rect.position.y))
	im.surface_end()

	var mi := MeshInstance3D.new()
	mi.mesh = im
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = parcel_outline_color
	mi.material_override = mat
	_parcel_outline_root.add_child(mi)


# ==============================================================================
# HUELLA FÍSICA TOTAL
# ==============================================================================

func _compute_footprint() -> void:
	var min_x := INF
	var max_x := -INF
	var min_z := INF
	var max_z := -INF

	for seg in _road_system.get_all_segments():
		min_x = minf(min_x, minf(seg.start_pos.x - seg.width, seg.end_pos.x - seg.width))
		max_x = maxf(max_x, maxf(seg.start_pos.x + seg.width, seg.end_pos.x + seg.width))
		min_z = minf(min_z, minf(seg.start_pos.z - seg.width, seg.end_pos.z - seg.width))
		max_z = maxf(max_z, maxf(seg.start_pos.z + seg.width, seg.end_pos.z + seg.width))

	for b in block_rects:
		min_x = minf(min_x, b.position.x)
		max_x = maxf(max_x, b.position.x + b.size.x)
		min_z = minf(min_z, b.position.y)
		max_z = maxf(max_z, b.position.y + b.size.y)

	if min_x == INF:
		generated_footprint_aabb = AABB(Vector3(-100.0, 0.0, -100.0), Vector3(200.0, 10.0, 200.0))
	else:
		var size_x := maxf(max_x - min_x, 10.0)
		var size_z := maxf(max_z - min_z, 10.0)
		generated_footprint_aabb = AABB(Vector3(min_x, 0.0, min_z), Vector3(size_x, 25.0, size_z))


# ==============================================================================
# INTEGRACIÓN CON HOUSE_GENERATOR Y CITY_DECORATION
# ==============================================================================

func create_house_generator_node() -> HouseGenerator:
	if block_parcels.is_empty():
		return null

	_house_generator = HOUSE_GENERATOR_SCRIPT.new() as HouseGenerator
	if _house_generator == null:
		return null

	_house_generator.name = "HouseGenerator"
	_house_generator.auto_generate = false
	_house_generator.parcel_source_path = NodePath("..")
	_house_generator.house_count = block_parcels.size()
	_house_generator.randomize_seed_on_run = house_randomize_seed_on_run
	_house_generator.rng_seed = rng_seed + house_rng_seed_offset
	_house_generator.show_debug_labels = house_show_debug_labels
	_house_generator.show_roofs = house_show_roofs
	_house_generator.show_fences = house_show_fences
	_house_generator.fence_probability = house_fence_probability
	_house_generator.vacant_lot_probability = vacant_lot_probability
	_house_generator.defer_object_engine_commit = defer_interior_commit
	_house_generator.front_yard_depth = 4.5
	_house_generator.rear_yard_depth = 2.5
	add_child(_house_generator)
	return _house_generator


func _create_house_generator() -> void:
	if not generate_houses or block_parcels.is_empty():
		return
	if create_house_generator_node() != null:
		_house_generator.generate_houses()


func run_decoration_pass_now() -> void:
	if _house_generator == null:
		return
	_decoration_generator = DECORATION_GENERATOR_SCRIPT.new() as CityDecoration
	if _decoration_generator == null:
		return

	_decoration_generator.name = "CityDecoration"
	if decoration_randomize_seed_on_run:
		_decoration_generator.rng_seed = randi()
	else:
		_decoration_generator.rng_seed = rng_seed + decoration_rng_seed_offset
	_decoration_generator.defer_tree_instantiation = defer_tree_instantiation

	add_child(_decoration_generator)
	_run_decoration_pass()


func _create_decoration_generator() -> void:
	if not scatter_decorations or _house_generator == null:
		return
	run_decoration_pass_now()


func _run_decoration_pass() -> void:
	if _decoration_generator != null and is_instance_valid(_decoration_generator) and _house_generator != null:
		_decoration_generator.generate_decorations(_house_generator)
		if defer_tree_instantiation and not _decoration_generator.deferred_tree_requests.is_empty():
			deferred_tree_requests.append_array(_decoration_generator.deferred_tree_requests)
			_decoration_generator.deferred_tree_requests.clear()


## Genera postes de alumbrado público en toda la red vial utilizando el Motor de Objetos (+0 Draw Calls)
func _build_streetlights() -> void:
	if _object_engine == null:
		_object_engine = ObjectEngineScript.new()
		_object_engine.name = "CityObjectEngine"
		add_child(_object_engine)

	var builder := _object_engine.get_builder()

	for seg_item in _road_system.get_all_segments():
		var seg: RoadTrajectorySystem.RoadSegment = seg_item
		var xfs := _road_system.get_streetlight_transforms_for_segment(seg.id)
		if xfs.is_empty():
			continue

		var is_median := (seg.road_type == RoadTrajectorySystem.RoadType.DIVIDED_MEDIAN_3LANE)
		var is_major := _road_system.is_major_street(seg.road_type, seg.width)

		for xf in xfs:
			if is_median:
				# Camellón central de avenida: poste de doble brazo voladizo iluminando ambos sentidos
				StreetlightPoleRecipeScript.build(builder, xf, {
					"height": 7.2,
					"double_arm": true,
					"arm_reach": 1.4,
					"texture_key": "commercial_cooler"
				})
			else:
				# Banqueta: poste de un solo brazo orientado hacia el arroyo vehicular
				var arm_facing := xf
				var to_center := (seg.start_pos + (seg.end_pos - seg.start_pos) * 0.5) - xf.origin
				var local_right := xf.basis.x
				if local_right.dot(to_center) < 0.0:
					arm_facing = xf.rotated_local(Vector3.UP, PI)

				StreetlightPoleRecipeScript.build(builder, arm_facing, {
					"height": 6.8,
					"double_arm": false,
					"arm_reach": 1.3,
					"texture_key": "commercial_cooler" if is_major else "black_enamel"
				})

	_object_engine.commit()
