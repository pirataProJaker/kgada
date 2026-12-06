extends Resource
class_name SectorForgeBlueprint
## Receta declarativa por capas para un mapa finito de SectorForge.
## Diseñada para que tanto una IA como un diseñador puedan describir mapas
## completos en un archivo JSON ligero (~10-80 KB) sin guardar geometría pesada.
##
## Capas ordenadas:
##   0. meta          -> tamaño, resolución, cuadrantes estáticos, nivel de agua, potato_mode
##   1. biome         -> texturas PSX y umbrales de pendiente/altura para auto-texturizado
##   2. terrain_ops   -> primitivas de relieve (hill, ridge, plateau, channel, crater, noise, custom)
##   3. flatten_zones -> terrenos planos con talud suave automático (rect, circle, path)
##   4. paint_zones   -> sobrescritura opcional de textura sin alterar altura (caminos, plazas)
##   5. water_bodies  -> planos de agua adicionales para lagos, ríos o canales
##   6. forest_zones  -> zonas de árboles ProceduralTree (evitan planos, acantilados y agua)
##   7. gameplay      -> límites jugables, HQs, banderas de captura y capas custom futuras

const DEFAULT_GRASS_TEX        := "res://assets/textures/terrain/RG Retro Textures Nature FREE/128px/24 bit colour/grass_1.png"
const DEFAULT_GRASS_ALT_TEX    := ""
const DEFAULT_FOREST_FLOOR_TEX := "res://assets/textures/terrain/psx_forest_ground/PSX_Seamless_ForestWildGround_128px.png"
const DEFAULT_DIRT_TEX         := "res://assets/textures/terrain/psx_forest_ground/PSX_Seamless_ForestDryGround_128px.png"
const DEFAULT_GRAVEL_TEX       := "res://assets/textures/terrain/psx_forest_ground/PSX_Seamless_ForestGravel_Ground_128px.png"
const DEFAULT_ROCK_TEX         := "res://assets/entorno/PSX_Forest_AssetCollection_byStarkCrafts_2.png"
const DEFAULT_PAD_TEX          := "res://assets/textures/furniture 2.0/Concrete_01.png"

@export var id: String = "sector_custom"
@export var display_name: String = "Sector Personalizado"
@export var size_x: float = 512.0
@export var size_z: float = 512.0
@export var cell_size: float = 4.0
@export var sector_grid: int = 4
@export var base_height: float = 0.0
@export var has_water: bool = false
@export var water_level: float = -1.5
@export var map_seed: int = 42
@export var potato_mode: bool = true

@export var biome: Dictionary = {}
@export var terrain_ops: Array = []
@export var flatten_zones: Array = []
@export var paint_zones: Array = []
@export var water_bodies: Array = []
@export var forest_zones: Array = []
@export var gameplay: Dictionary = {}
@export var extra_layers: Dictionary = {}


static func default_biome() -> Dictionary:
	return {
		"grass_texture": DEFAULT_GRASS_TEX,
		"grass_alt_texture": DEFAULT_GRASS_ALT_TEX,
		"forest_floor_texture": DEFAULT_FOREST_FLOOR_TEX,
		"dirt_texture": DEFAULT_DIRT_TEX,
		"gravel_texture": DEFAULT_GRAVEL_TEX,
		"rock_texture": DEFAULT_ROCK_TEX,
		"pad_texture": DEFAULT_PAD_TEX,
		"uv_scale": 0.14,
		"forest_uv_scale": 0.16,
		"gravel_uv_scale": 0.24,
		"rock_uv_scale": 0.085,
		"pad_uv_scale": 0.12,
		"dirt_slope_start_deg": 15.0,
		"rock_slope_start_deg": 26.0,
		"rock_slope_full_deg": 40.0,
		"shore_height_band": 2.4,
		"snow_height_start": 999.0,
		"vertex_snap_precision": 0.0,
		"grass_tint": [0.88, 0.94, 0.80],
		"forest_tint": [0.90, 0.89, 0.82],
		"dirt_tint": [0.88, 0.84, 0.78],
		"gravel_tint": [0.76, 0.77, 0.75],
		"rock_tint": [0.82, 0.84, 0.85],
		"pad_tint": [0.86, 0.86, 0.84],
	}


static func from_json_file(path: String) -> SectorForgeBlueprint:
	if not FileAccess.file_exists(path):
		push_error("[SectorForgeBlueprint] No existe el archivo JSON: %s" % path)
		return null
	var text := FileAccess.get_file_as_string(path)
	var parsed = JSON.parse_string(text)
	if not (parsed is Dictionary):
		push_error("[SectorForgeBlueprint] JSON inválido en: %s" % path)
		return null
	return from_dict(parsed as Dictionary)


static func from_dict(data: Dictionary) -> SectorForgeBlueprint:
	var bp := SectorForgeBlueprint.new()
	var meta: Dictionary = data.get("meta", {}) if data.get("meta") is Dictionary else {}

	bp.id = str(meta.get("id", data.get("id", "sector_custom")))
	bp.display_name = str(meta.get("display_name", data.get("display_name", bp.id)))
	bp.size_x = maxf(32.0, float(meta.get("size_x", data.get("size_x", 512.0))))
	bp.size_z = maxf(32.0, float(meta.get("size_z", data.get("size_z", 512.0))))
	bp.cell_size = clampf(float(meta.get("cell_size", data.get("cell_size", 4.0))), 1.0, 16.0)
	bp.sector_grid = clampi(int(meta.get("sector_grid", data.get("sector_grid", 4))), 1, 16)
	bp.base_height = float(meta.get("base_height", data.get("base_height", 0.0)))
	bp.has_water = bool(meta.get("has_water", data.get("has_water", false)))
	bp.water_level = float(meta.get("water_level", data.get("water_level", -1.5)))
	bp.map_seed = int(meta.get("seed", data.get("seed", 42)))
	bp.potato_mode = bool(meta.get("potato_mode", data.get("potato_mode", true)))

	var merged_biome := default_biome()
	var user_biome = data.get("biome", {})
	if user_biome is Dictionary:
		for k in user_biome.keys():
			merged_biome[k] = user_biome[k]
	bp.biome = merged_biome

	bp.terrain_ops = _as_array(data.get("terrain_ops", []))
	bp.flatten_zones = _as_array(data.get("flatten_zones", []))
	bp.paint_zones = _as_array(data.get("paint_zones", []))
	bp.water_bodies = _as_array(data.get("water_bodies", []))
	bp.forest_zones = _as_array(data.get("forest_zones", []))
	bp.gameplay = (data.get("gameplay", {}) as Dictionary).duplicate(true) if data.get("gameplay") is Dictionary else {}
	bp.extra_layers = (data.get("extra_layers", {}) as Dictionary).duplicate(true) if data.get("extra_layers") is Dictionary else {}
	return bp


func to_dict() -> Dictionary:
	return {
		"meta": {
			"id": id,
			"display_name": display_name,
			"size_x": size_x,
			"size_z": size_z,
			"cell_size": cell_size,
			"sector_grid": sector_grid,
			"base_height": base_height,
			"has_water": has_water,
			"water_level": water_level,
			"seed": map_seed,
			"potato_mode": potato_mode,
		},
		"biome": biome.duplicate(true),
		"terrain_ops": terrain_ops.duplicate(true),
		"flatten_zones": flatten_zones.duplicate(true),
		"paint_zones": paint_zones.duplicate(true),
		"water_bodies": water_bodies.duplicate(true),
		"forest_zones": forest_zones.duplicate(true),
		"gameplay": gameplay.duplicate(true),
		"extra_layers": extra_layers.duplicate(true),
	}


static func _as_array(v) -> Array:
	return (v as Array).duplicate(true) if v is Array else []
