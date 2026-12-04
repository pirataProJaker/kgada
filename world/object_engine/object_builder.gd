class_name ObjectBuilder
extends RefCounted

## Constructor Fluido y Desacoplado para el Motor de Objetos (Play Sector X)
## Permite a cualquier mueble o prop definir su anatomía geométrica ensamblando
## primitivas estándar vinculadas semánticamente al Atlas Inteligente (ObjectAtlas).
## Toda la geometría acumulada se dibuja con +0 Draw Calls adicionales.

const FurnitureTextureManagerScript = preload("res://world/furniture/furniture_texture_manager.gd")
const ObjectAtlasScript = preload("res://world/object_engine/object_atlas.gd")
const PlanarPropsManagerScript = preload("res://world/furniture/planar_props_manager.gd")
const HouseFurnitureRecipesScript = preload("res://world/object_engine/recipes/house_furniture_recipes.gd")
const AppliancesRecipesScript = preload("res://world/object_engine/recipes/appliances_recipes.gd")
const CommercialRecipesScript = preload("res://world/object_engine/recipes/commercial_recipes.gd")
const ElectricMeterCFERecipeScript = preload("res://world/object_engine/recipes/electric_meter_cfe_recipe.gd")
const ElectricServicePillarRecipeScript = preload("res://world/object_engine/recipes/electric_service_pillar_recipe.gd")
const StreetlightPoleRecipeScript = preload("res://world/object_engine/recipes/streetlight_pole_recipe.gd")
const StairRecipeScript = preload("res://world/object_engine/recipes/stair_recipe.gd")
const OfficeRecipesScript = preload("res://world/object_engine/recipes/office_recipes.gd")
const Furniture2SeatingRecipesScript = preload("res://world/object_engine/recipes/furniture2_seating_recipes.gd")
const Furniture2BedsRecipesScript = preload("res://world/object_engine/recipes/furniture2_beds_recipes.gd")
const Furniture2StorageRecipesScript = preload("res://world/object_engine/recipes/furniture2_storage_recipes.gd")
const Furniture2KitchenRecipesScript = preload("res://world/object_engine/recipes/furniture2_kitchen_recipes.gd")
const Furniture2PropsRecipesScript = preload("res://world/object_engine/recipes/furniture2_props_recipes.gd")
const EggRecipeScript = preload("res://world/object_engine/recipes/egg_recipe.gd")
const SandbagsRecipesScript = preload("res://world/object_engine/recipes/sandbags_recipes.gd")
const BarrierGateRecipeScript = preload("res://world/object_engine/recipes/barrier_gate_recipe.gd")
const MilitaryPillarRecipeScript = preload("res://world/object_engine/recipes/military_pillar_recipe.gd")

const BedSingleOakScript = preload("res://world/furniture/bed_single_oak.gd")
const NightstandOakScript = preload("res://world/furniture/nightstand_oak.gd")
const WoodenTableScript = preload("res://world/furniture/wooden_table.gd")
const WoodenChairScript = preload("res://world/furniture/wooden_chair.gd")
const CoffeeTableScript = preload("res://world/furniture/coffee_table.gd")
const ArmchairLeatherScript = preload("res://world/furniture/armchair_leather.gd")
const BookcaseTallScript = preload("res://world/furniture/bookcase_tall.gd")
const WardrobeOakScript = preload("res://world/furniture/wardrobe_oak.gd")
const KitchenCabinetScript = preload("res://world/furniture/kitchen_cabinet.gd")
const SinkUnitWhiteScript = preload("res://world/furniture/sink_unit_white.gd")
const ApplianceRefrigeratorScript = preload("res://world/furniture/appliance_refrigerator.gd")
const ApplianceStoveScript = preload("res://world/furniture/appliance_stove.gd")
const ApplianceMicrowaveScript = preload("res://world/furniture/appliance_microwave.gd")
const ApplianceToasterScript = preload("res://world/furniture/appliance_toaster.gd")
const ApplianceWasherScript = preload("res://world/furniture/appliance_washer.gd")
const ApplianceDryerScript = preload("res://world/furniture/appliance_dryer.gd")
const CommercialShelfModularScript = preload("res://world/furniture/commercial_shelf_modular.gd")
const CommercialRefrigeratorModularScript = preload("res://world/furniture/commercial_refrigerator_modular.gd")

## Niveles de distancia de la Guía Oficial de Visibilidad/LOD/Sombras.
enum DistanceTier {
	AUTO = -1,
	MICRO = 0,
	INTERIOR = 1,
	EXTERIOR = 2,
	LANDMARK = 3,
}

var _instances: Dictionary = {} # primitive_name -> Array[Dictionary]
var _collisions: Array[Dictionary] = [] # Array de collision shapes descriptivas
var _tier_stack: Array[int] = [] # Pila de DistanceTier explícitos


func _init() -> void:
	clear()


## Limpia todos los registros del builder
func clear() -> void:
	_instances.clear()
	_collisions.clear()
	_tier_stack.clear()


## Activa un DistanceTier explícito para las primitivas registradas hasta el correspondiente pop_distance_tier().
func push_distance_tier(tier: int) -> void:
	_tier_stack.append(tier)


## Desapila el DistanceTier más reciente.
func pop_distance_tier() -> void:
	if not _tier_stack.is_empty():
		_tier_stack.pop_back()


## Retorna el DistanceTier activo en la cima de la pila (o DistanceTier.AUTO si está vacía).
func get_current_distance_tier() -> int:
	return DistanceTier.AUTO if _tier_stack.is_empty() else _tier_stack[_tier_stack.size() - 1]


func _resolve_distance_tier(t: Transform3D) -> int:
	var active_tier := get_current_distance_tier()
	if active_tier >= DistanceTier.MICRO:
		return active_tier
	var sx := t.basis.x.length()
	var sy := t.basis.y.length()
	var sz := t.basis.z.length()
	var max_extent := maxf(maxf(sx, sy), sz)
	if max_extent < 0.38:
		return DistanceTier.MICRO
	elif max_extent < 2.40:
		return DistanceTier.INTERIOR
	return DistanceTier.EXTERIOR


## Retorna el conteo total de piezas geométricas registradas
func get_total_instances() -> int:
	var total := 0
	for prim in _instances:
		total += (_instances[prim] as Array).size()
	return total


## Retorna el diccionario de instancias por primitiva
func get_instances_map() -> Dictionary:
	return _instances


## Retorna la lista de datos de colisión registrados
func get_collisions() -> Array[Dictionary]:
	return _collisions


# =========================================================================
# MÉTODOS BASE DE ADICIÓN DE PRIMITIVAS
# =========================================================================

## Registra una primitiva genérica con transform ya escalado
func add_primitive(
	primitive_name: String,
	t: Transform3D,
	texture_key: String = "roble_claro",
	uv_rect: Rect2 = Rect2(0.0, 0.0, 1.0, 1.0),
	roughness: float = 0.55,
	metallic: float = 0.02,
	collision: bool = true,
	collision_data: Dictionary = {}
) -> void:
	var key := primitive_name.to_lower()
	if not _instances.has(key):
		_instances[key] = []

	var resolved := ObjectAtlasScript.resolve_semantic_texture(texture_key)
	var final_tex: String = resolved["texture_key"]
	var layer_idx: int = resolved["layer"]
	var final_uv: Rect2 = uv_rect
	var r: float = roughness
	var m: float = metallic
	if uv_rect == Rect2(0.0, 0.0, 1.0, 1.0) and resolved["region_name"] != "":
		final_uv = resolved["uv_rect"]
		if r == 0.55: r = resolved["roughness"]
		if m == 0.02: m = resolved["metallic"]

	_instances[key].append({
		"transform": t,
		"layer": layer_idx,
		"texture_key": final_tex,
		"uv_rect": final_uv,
		"roughness": r,
		"metallic": m,
		"distance_tier": _resolve_distance_tier(t)
	})

	if collision and not collision_data.is_empty():
		_collisions.append(collision_data)


# =========================================================================
# MÉTODOS ESPECIALIZADOS DEL ATLAS INTELIGENTE (SMART BUILDERS)
# =========================================================================

## Agrega una caja consultando automáticamente el Atlas Inteligente por nombre de región
func add_smart_box(
	t: Transform3D,
	size: Vector3,
	texture_key: String,
	region_name: String = "",
	roughness: float = -1.0,
	metallic: float = -1.0,
	collision: bool = true
) -> void:
	var resolved := ObjectAtlasScript.resolve_semantic_texture(texture_key, region_name)
	var final_tex: String = resolved["texture_key"]
	var uv_rect: Rect2 = resolved["uv_rect"]
	var r: float = roughness if roughness >= 0.0 else resolved["roughness"]
	var m: float = metallic if metallic >= 0.0 else resolved["metallic"]
	add_box(t, size, final_tex, uv_rect, r, m, collision)


## Shorthand posicional para smart box
func add_smart_box_simple(
	pos: Vector3,
	size: Vector3,
	texture_key: String,
	region_name: String = "",
	rot_y_deg: float = 0.0,
	roughness: float = -1.0,
	metallic: float = -1.0,
	collision: bool = true
) -> void:
	var basis := Basis(Vector3.UP, deg_to_rad(rot_y_deg))
	var t := Transform3D(basis, pos)
	add_smart_box(t, size, texture_key, region_name, roughness, metallic, collision)


## Agrega una caja compuesta donde el frente (+Z) tiene una región de textura gráfica (puerta, cajón, panel)
## y las caras laterales/superior/inferior/trasera tienen la textura de cuerpo (esmalte, madera, etc.)
## Ambas partes son cubos en la misma MultiMeshInstance3D (+0 draw calls).
func add_panel_box(
	t: Transform3D,
	size: Vector3,
	texture_key: String,
	front_region: String,
	body_region: String = "",
	roughness: float = -1.0,
	metallic: float = -1.0,
	collision: bool = true
) -> void:
	# 1. Cuerpo principal (bloque con esmalte o madera para lados y dorso)
	var front_thickness := 0.003
	var body_depth := maxf(size.z - front_thickness, 0.002)
	var body_sz := Vector3(size.x, size.y, body_depth)
	var body_offset_z := -front_thickness * 0.5
	var body_t := t * Transform3D(Basis.IDENTITY, Vector3(0.0, 0.0, body_offset_z))
	var body_final_key: String = texture_key
	var body_final_region: String = body_region
	if not body_region.is_empty() and (body_region.contains("/") or not ObjectAtlasScript.has_region(texture_key, body_region)):
		body_final_key = body_region
		body_final_region = ""
	add_smart_box(body_t, body_sz, body_final_key, body_final_region, roughness, metallic, false)

	# 2. Panel frontal exterior (+Z) con la textura detallada (manijas, botones, biseles)
	var front_sz := Vector3(size.x, size.y, front_thickness)
	var front_offset_z := (size.z * 0.5) - (front_thickness * 0.5)
	var front_t := t * Transform3D(Basis.IDENTITY, Vector3(0.0, 0.0, front_offset_z))
	var front_final_key: String = texture_key
	var front_final_region: String = front_region
	if not front_region.is_empty() and (front_region.contains("/") or not ObjectAtlasScript.has_region(texture_key, front_region)):
		front_final_key = front_region
		front_final_region = ""
	add_smart_box(front_t, front_sz, front_final_key, front_final_region, roughness, metallic, false)

	# 3. Colisión física consolidada única
	if collision:
		_collisions.append({
			"type": "box",
			"transform": t,
			"size": size
		})


## Shorthand posicional para panel box
func add_panel_box_simple(
	pos: Vector3,
	size: Vector3,
	texture_key: String,
	front_region: String,
	body_region: String = "",
	rot_y_deg: float = 0.0,
	roughness: float = -1.0,
	metallic: float = -1.0,
	collision: bool = true
) -> void:
	var basis := Basis(Vector3.UP, deg_to_rad(rot_y_deg))
	var t := Transform3D(basis, pos)
	add_panel_box(t, size, texture_key, front_region, body_region, roughness, metallic, collision)


## Agrega una caja compuesta donde la tapa superior (+Y) tiene una región gráfica (quemadores, granito)
## y el contorno perimetral tiene textura lisa o lateral (+0 draw calls).
func add_top_panel_box(
	t: Transform3D,
	size: Vector3,
	texture_key: String,
	top_region: String,
	body_region: String = "",
	roughness: float = -1.0,
	metallic: float = -1.0,
	collision: bool = true
) -> void:
	var top_thickness := 0.003
	var body_height := maxf(size.y - top_thickness, 0.002)
	var body_sz := Vector3(size.x, body_height, size.z)
	var body_offset_y := -top_thickness * 0.5
	var body_t := t * Transform3D(Basis.IDENTITY, Vector3(0.0, body_offset_y, 0.0))
	var body_final_key: String = texture_key
	var body_final_region: String = body_region
	if not body_region.is_empty() and (body_region.contains("/") or not ObjectAtlasScript.has_region(texture_key, body_region)):
		body_final_key = body_region
		body_final_region = ""
	add_smart_box(body_t, body_sz, body_final_key, body_final_region, roughness, metallic, false)

	var top_sz := Vector3(size.x, top_thickness, size.z)
	var top_offset_y := (size.y * 0.5) - (top_thickness * 0.5)
	var top_t := t * Transform3D(Basis.IDENTITY, Vector3(0.0, top_offset_y, 0.0))
	var top_final_key: String = texture_key
	var top_final_region: String = top_region
	if not top_region.is_empty() and (top_region.contains("/") or not ObjectAtlasScript.has_region(texture_key, top_region)):
		top_final_key = top_region
		top_final_region = ""
	add_smart_box(top_t, top_sz, top_final_key, top_final_region, roughness, metallic, false)

	if collision:
		_collisions.append({
			"type": "box",
			"transform": t,
			"size": size
		})


## Agrega una superficie continua con un hueco central (ej. encimera con tarja, marco con apertura)
## descomponiéndola en 4 piezas donde la textura está perfectamente sincronizada:
## - Misma escala y dirección en toda la superficie.
## - Cero estiramiento (las piezas largas no deforman la textura).
## - Continuidad matemática exacta en las juntas.
## - Si uv_window define un tiling o desplazamiento, se propaga de forma continua.
func add_cutout_surface(
	surface_t: Transform3D,
	total_size: Vector3, # (ancho_total, espesor, profundidad_total)
	hole_size: Vector2,  # (ancho_hueco, prof_hueco)
	hole_offset: Vector2 = Vector2.ZERO, # (offset_x, offset_z) desde el centro de la superficie
	texture_key: String = "cabinets",
	region_name: String = "granite",
	uv_window: Rect2 = Rect2(0.0, 0.0, 1.0, 1.0),
	roughness: float = -1.0,
	metallic: float = -1.0,
	collision: bool = true
) -> void:
	var total_w := total_size.x
	var thick := total_size.y
	var total_d := total_size.z

	var hole_w := clampf(hole_size.x, 0.001, total_w - 0.002)
	var hole_d := clampf(hole_size.y, 0.001, total_d - 0.002)

	# Límites del hueco en coordenadas locales centradas en (0, 0)
	var hole_min_x := hole_offset.x - hole_w * 0.5
	var hole_max_x := hole_offset.x + hole_w * 0.5
	var hole_min_z := hole_offset.y - hole_d * 0.5
	var hole_max_z := hole_offset.y + hole_d * 0.5

	# Límites exteriores
	var surf_min_x := -total_w * 0.5
	var surf_max_x := total_w * 0.5
	var surf_min_z := -total_d * 0.5
	var surf_max_z := total_d * 0.5

	# Resolver la textura base en el atlas
	var resolved := ObjectAtlasScript.resolve_semantic_texture(texture_key, region_name)
	var final_tex: String = resolved["texture_key"]
	var base_rect: Rect2 = resolved["uv_rect"]
	var r: float = roughness if roughness >= 0.0 else resolved["roughness"]
	var m: float = metallic if metallic >= 0.0 else resolved["metallic"]

	# Función auxiliar para calcular el sub-rectángulo continuo en el atlas
	var make_sub_rect := func(local_min_x: float, local_max_x: float, local_min_z: float, local_max_z: float) -> Rect2:
		var u0 := (local_min_x - surf_min_x) / total_w
		var u1 := (local_max_x - surf_min_x) / total_w
		var v0 := (local_min_z - surf_min_z) / total_d
		var v1 := (local_max_z - surf_min_z) / total_d

		# Remapear según uv_window (para soportar tiling o ventanas continuas modulares)
		var win_u0 := uv_window.position.x + u0 * uv_window.size.x
		var win_u1 := uv_window.position.x + u1 * uv_window.size.x
		var win_v0 := uv_window.position.y + v0 * uv_window.size.y
		var win_v1 := uv_window.position.y + v1 * uv_window.size.y

		var final_u := base_rect.position.x + win_u0 * base_rect.size.x
		var final_v := base_rect.position.y + win_v0 * base_rect.size.y
		var final_uw := (win_u1 - win_u0) * base_rect.size.x
		var final_vh := (win_v1 - win_v0) * base_rect.size.y
		return Rect2(final_u, final_v, final_uw, final_vh)

	# 1. Ala Izquierda (abarca todo Z, de surf_min_x a hole_min_x)
	var w_left := maxf(hole_min_x - surf_min_x, 0.0)
	if w_left > 0.001:
		var pos_left := Vector3(surf_min_x + w_left * 0.5, 0.0, 0.0)
		var t_left := surface_t * Transform3D(Basis.IDENTITY, pos_left)
		var sz_left := Vector3(w_left, thick, total_d)
		var rect_left: Rect2 = make_sub_rect.call(surf_min_x, hole_min_x, surf_min_z, surf_max_z)
		add_box(t_left, sz_left, final_tex, rect_left, r, m, false)

	# 2. Ala Derecha (abarca todo Z, de hole_max_x a surf_max_x)
	var w_right := maxf(surf_max_x - hole_max_x, 0.0)
	if w_right > 0.001:
		var pos_right := Vector3(hole_max_x + w_right * 0.5, 0.0, 0.0)
		var t_right := surface_t * Transform3D(Basis.IDENTITY, pos_right)
		var sz_right := Vector3(w_right, thick, total_d)
		var rect_right: Rect2 = make_sub_rect.call(hole_max_x, surf_max_x, surf_min_z, surf_max_z)
		add_box(t_right, sz_right, final_tex, rect_right, r, m, false)

	# 3. Franja Posterior (entre hole_min_x y hole_max_x, de surf_min_z a hole_min_z)
	var d_back := maxf(hole_min_z - surf_min_z, 0.0)
	if d_back > 0.001:
		var pos_back := Vector3(hole_offset.x, 0.0, surf_min_z + d_back * 0.5)
		var t_back := surface_t * Transform3D(Basis.IDENTITY, pos_back)
		var sz_back := Vector3(hole_w, thick, d_back)
		var rect_back: Rect2 = make_sub_rect.call(hole_min_x, hole_max_x, surf_min_z, hole_min_z)
		add_box(t_back, sz_back, final_tex, rect_back, r, m, false)

	# 4. Franja Frontal (entre hole_min_x y hole_max_x, de hole_max_z a surf_max_z)
	var d_front := maxf(surf_max_z - hole_max_z, 0.0)
	if d_front > 0.001:
		var pos_front := Vector3(hole_offset.x, 0.0, hole_max_z + d_front * 0.5)
		var t_front := surface_t * Transform3D(Basis.IDENTITY, pos_front)
		var sz_front := Vector3(hole_w, thick, d_front)
		var rect_front: Rect2 = make_sub_rect.call(hole_min_x, hole_max_x, hole_max_z, surf_max_z)
		add_box(t_front, sz_front, final_tex, rect_front, r, m, false)

	if collision:
		_collisions.append({
			"type": "box",
			"transform": surface_t,
			"size": total_size
		})


# =========================================================================
# MÉTODOS ESTÁNDAR DE CONSTRUCCIÓN GEOMÉTRICA
# =========================================================================

## 1. Agrega una Caja / Cubo escalado a 'size' centrado en el transform dado
func add_box(
	t: Transform3D,
	size: Vector3,
	texture_key: String = "roble_claro",
	uv_rect: Rect2 = Rect2(0.0, 0.0, 1.0, 1.0),
	roughness: float = 0.55,
	metallic: float = 0.02,
	collision: bool = true
) -> void:
	var scaled_t := t.scaled_local(size)
	var col_data := {}
	if collision:
		col_data = {
			"type": "box",
			"transform": t,
			"size": size
		}
	add_primitive("cube", scaled_t, texture_key, uv_rect, roughness, metallic, collision, col_data)


## Shorthand rápido para cajas posicionales
func add_box_simple(
	pos: Vector3,
	size: Vector3,
	texture_key: String = "roble_claro",
	uv_rect: Rect2 = Rect2(0.0, 0.0, 1.0, 1.0),
	rot_y_deg: float = 0.0,
	roughness: float = 0.55,
	metallic: float = 0.02,
	collision: bool = true
) -> void:
	var basis := Basis(Vector3.UP, deg_to_rad(rot_y_deg))
	var t := Transform3D(basis, pos)
	add_box(t, size, texture_key, uv_rect, roughness, metallic, collision)


## 2. Agrega un Cilindro (tubo, pata, botella) con radio y altura especificados
func add_cylinder(
	t: Transform3D,
	radius: float,
	height: float,
	texture_key: String = "commercial_cooler",
	uv_rect: Rect2 = Rect2(0.0, 0.0, 1.0, 1.0),
	roughness: float = 0.35,
	metallic: float = 0.60,
	collision: bool = true
) -> void:
	var scale_vec := Vector3(radius * 2.0, height, radius * 2.0)
	var scaled_t := t.scaled_local(scale_vec)
	var col_data := {}
	if collision:
		col_data = {
			"type": "cylinder",
			"transform": t,
			"radius": radius,
			"height": height
		}
	add_primitive("cylinder", scaled_t, texture_key, uv_rect, roughness, metallic, collision, col_data)


## Shorthand rápido para cilindros posicionales
func add_cylinder_simple(
	pos: Vector3,
	radius: float,
	height: float,
	texture_key: String = "commercial_cooler",
	uv_rect: Rect2 = Rect2(0.0, 0.0, 1.0, 1.0),
	roughness: float = 0.35,
	metallic: float = 0.60,
	collision: bool = true
) -> void:
	var t := Transform3D(Basis.IDENTITY, pos)
	add_cylinder(t, radius, height, texture_key, uv_rect, roughness, metallic, collision)


## Cilindro inteligente que consulta región de material en ObjectAtlas
func add_smart_cylinder(
	t: Transform3D,
	radius: float,
	height: float,
	texture_key: String,
	region_name: String = "",
	roughness: float = -1.0,
	metallic: float = -1.0,
	collision: bool = true
) -> void:
	var resolved := ObjectAtlasScript.resolve_semantic_texture(texture_key, region_name)
	var final_tex: String = resolved["texture_key"]
	var uv_rect: Rect2 = resolved["uv_rect"]
	var r: float = roughness if roughness >= 0.0 else resolved["roughness"]
	var m: float = metallic if metallic >= 0.0 else resolved["metallic"]
	add_cylinder(t, radius, height, final_tex, uv_rect, r, m, collision)


## Agrega un cilindro moldeable escalado elípticamente con size = Vector3(ancho_x, alto_y, prof_z)
## Permite usar la misma primitiva del poste de luz/patas para carcasas curvadas, radios y despertadores (+0 DC)
func add_cylinder_scaled(
	t: Transform3D,
	size: Vector3,
	texture_key: String = "commercial_cooler",
	uv_rect: Rect2 = Rect2(0.0, 0.0, 1.0, 1.0),
	roughness: float = 0.35,
	metallic: float = 0.60,
	collision: bool = true
) -> void:
	var scaled_t := t.scaled_local(size)
	var col_data := {}
	if collision:
		col_data = {
			"type": "box",
			"transform": t,
			"size": size
		}
	add_primitive("cylinder", scaled_t, texture_key, uv_rect, roughness, metallic, collision, col_data)


## Cilindro moldeable inteligente que consulta región de material en ObjectAtlas
func add_smart_cylinder_scaled(
	t: Transform3D,
	size: Vector3,
	texture_key: String,
	region_name: String = "",
	roughness: float = -1.0,
	metallic: float = -1.0,
	collision: bool = true
) -> void:
	var resolved := ObjectAtlasScript.resolve_semantic_texture(texture_key, region_name)
	var final_tex: String = resolved["texture_key"]
	var uv_rect: Rect2 = resolved["uv_rect"]
	var r: float = roughness if roughness >= 0.0 else resolved["roughness"]
	var m: float = metallic if metallic >= 0.0 else resolved["metallic"]
	add_cylinder_scaled(t, size, final_tex, uv_rect, r, m, collision)



## 3. Agrega una Cuña / Rampa triangular (Wedge/Prism) escalada a 'size'
func add_wedge(
	t: Transform3D,
	size: Vector3,
	texture_key: String = "sofa_leather",
	uv_rect: Rect2 = Rect2(0.0, 0.0, 1.0, 1.0),
	roughness: float = 0.65,
	metallic: float = 0.05,
	collision: bool = true
) -> void:
	var scaled_t := t.scaled_local(size)
	var col_data := {}
	if collision:
		col_data = {
			"type": "box",
			"transform": t,
			"size": size
		}
	add_primitive("wedge", scaled_t, texture_key, uv_rect, roughness, metallic, collision, col_data)


## Cuña inteligente con región del Atlas
func add_smart_wedge(
	t: Transform3D,
	size: Vector3,
	texture_key: String,
	region_name: String = "",
	roughness: float = -1.0,
	metallic: float = -1.0,
	collision: bool = true
) -> void:
	var resolved := ObjectAtlasScript.resolve_semantic_texture(texture_key, region_name)
	var final_tex: String = resolved["texture_key"]
	var uv_rect: Rect2 = resolved["uv_rect"]
	var r: float = roughness if roughness >= 0.0 else resolved["roughness"]
	var m: float = metallic if metallic >= 0.0 else resolved["metallic"]
	add_wedge(t, size, final_tex, uv_rect, r, m, collision)


## 4. Agrega una Esfera (perilla, foco, bola) con radio especificado
func add_sphere(
	t: Transform3D,
	radius: float,
	texture_key: String = "commercial_cooler",
	uv_rect: Rect2 = Rect2(0.0, 0.0, 1.0, 1.0),
	roughness: float = 0.40,
	metallic: float = 0.10,
	collision: bool = true
) -> void:
	var scale_vec := Vector3(radius * 2.0, radius * 2.0, radius * 2.0)
	var scaled_t := t.scaled_local(scale_vec)
	var col_data := {}
	if collision:
		col_data = {
			"type": "sphere",
			"transform": t,
			"radius": radius
		}
	add_primitive("sphere", scaled_t, texture_key, uv_rect, roughness, metallic, collision, col_data)


## Agrega una Esfera Moldeable escalada elípticamente con size = Vector3(ancho_x, alto_y, prof_z)
## Permite estirar la esfera hacia arriba o hacia los lados (óvalos, huevos, bombillas, perillas alargadas) manteniendo +0 Draw Calls
func add_sphere_scaled(
	t: Transform3D,
	size: Vector3,
	texture_key: String = "commercial_cooler",
	uv_rect: Rect2 = Rect2(0.0, 0.0, 1.0, 1.0),
	roughness: float = 0.40,
	metallic: float = 0.10,
	collision: bool = true
) -> void:
	var scaled_t := t.scaled_local(size)
	var col_data := {}
	if collision:
		col_data = {
			"type": "box",
			"transform": t,
			"size": size
		}
	add_primitive("sphere", scaled_t, texture_key, uv_rect, roughness, metallic, collision, col_data)


## Esfera moldeable inteligente que consulta región de material en ObjectAtlas
func add_smart_sphere_scaled(
	t: Transform3D,
	size: Vector3,
	texture_key: String,
	region_name: String = "",
	roughness: float = -1.0,
	metallic: float = -1.0,
	collision: bool = true
) -> void:
	var resolved := ObjectAtlasScript.resolve_semantic_texture(texture_key, region_name)
	var final_tex: String = resolved["texture_key"]
	var uv_rect: Rect2 = resolved["uv_rect"]
	var r: float = roughness if roughness >= 0.0 else resolved["roughness"]
	var m: float = metallic if metallic >= 0.0 else resolved["metallic"]
	add_sphere_scaled(t, size, final_tex, uv_rect, r, m, collision)


## Esfera uniforme inteligente con radio especificado que consulta región de material en ObjectAtlas
func add_smart_sphere(
	t: Transform3D,
	radius: float,
	texture_key: String,
	region_name: String = "",
	roughness: float = -1.0,
	metallic: float = -1.0,
	collision: bool = true
) -> void:
	var resolved := ObjectAtlasScript.resolve_semantic_texture(texture_key, region_name)
	var final_tex: String = resolved["texture_key"]
	var uv_rect: Rect2 = resolved["uv_rect"]
	var r: float = roughness if roughness >= 0.0 else resolved["roughness"]
	var m: float = metallic if metallic >= 0.0 else resolved["metallic"]
	add_sphere(t, radius, final_tex, uv_rect, r, m, collision)


## 5. Agrega una Cápsula (tanque, píldora, extintor)
func add_capsule(
	t: Transform3D,
	radius: float,
	height: float,
	texture_key: String = "refrigerador",
	uv_rect: Rect2 = Rect2(0.0, 0.0, 1.0, 1.0),
	roughness: float = 0.40,
	metallic: float = 0.20,
	collision: bool = true
) -> void:
	var scale_vec := Vector3(radius * 4.0, height, radius * 4.0)
	var scaled_t := t.scaled_local(scale_vec)
	var col_data := {}
	if collision:
		col_data = {
			"type": "capsule",
			"transform": t,
			"radius": radius,
			"height": height
		}
	add_primitive("capsule", scaled_t, texture_key, uv_rect, roughness, metallic, collision, col_data)


## 6. Agrega un Panel Plano (Quad) en el plano XY mirando hacia +Z
func add_smart_quad(
	t: Transform3D,
	size: Vector2,
	texture_key: String,
	region_name: String = "",
	roughness: float = -1.0,
	metallic: float = -1.0
) -> void:
	var uv_rect: Rect2 = ObjectAtlasScript.get_region(texture_key, region_name)
	var props: Dictionary = ObjectAtlasScript.get_material_properties(texture_key, region_name)
	var r: float = roughness if roughness >= 0.0 else props.get("roughness", 0.55)
	var m: float = metallic if metallic >= 0.0 else props.get("metallic", 0.02)
	var scale_vec := Vector3(size.x, size.y, 1.0)
	var scaled_t := t.scaled_local(scale_vec)
	add_primitive("quad", scaled_t, texture_key, uv_rect, r, m, false, {})


## 7. Agrega una Caja Achaflanada (Chamfer Box / Prisma Octogonal) escalada a 'size'
func add_chamfer_box(
	t: Transform3D,
	size: Vector3,
	texture_key: String = "roble_claro",
	uv_rect: Rect2 = Rect2(0.0, 0.0, 1.0, 1.0),
	roughness: float = 0.55,
	metallic: float = 0.02,
	collision: bool = true
) -> void:
	var scaled_t := t.scaled_local(size)
	var col_data := {}
	if collision:
		col_data = {
			"type": "box",
			"transform": t,
			"size": size
		}
	add_primitive("chamfer", scaled_t, texture_key, uv_rect, roughness, metallic, collision, col_data)


## Shorthand inteligente para caja achaflanada consultando ObjectAtlas
func add_smart_chamfer_box(
	t: Transform3D,
	size: Vector3,
	texture_key: String,
	region_name: String = "",
	roughness: float = -1.0,
	metallic: float = -1.0,
	collision: bool = true
) -> void:
	var resolved := ObjectAtlasScript.resolve_semantic_texture(texture_key, region_name)
	var final_tex: String = resolved["texture_key"]
	var uv_rect: Rect2 = resolved["uv_rect"]
	var r: float = roughness if roughness >= 0.0 else resolved["roughness"]
	var m: float = metallic if metallic >= 0.0 else resolved["metallic"]
	add_chamfer_box(t, size, final_tex, uv_rect, r, m, collision)


## 8. Agrega una Caja con Esquinas Redondeadas (Rounded Box / Squircle) escalada a 'size'
func add_rounded_box(
	t: Transform3D,
	size: Vector3,
	texture_key: String = "roble_claro",
	uv_rect: Rect2 = Rect2(0.0, 0.0, 1.0, 1.0),
	roughness: float = 0.55,
	metallic: float = 0.02,
	collision: bool = true
) -> void:
	var scaled_t := t.scaled_local(size)
	var col_data := {}
	if collision:
		col_data = {
			"type": "box",
			"transform": t,
			"size": size
		}
	add_primitive("rounded_box", scaled_t, texture_key, uv_rect, roughness, metallic, collision, col_data)


## Shorthand inteligente para caja redondeada consultando ObjectAtlas
func add_smart_rounded_box(
	t: Transform3D,
	size: Vector3,
	texture_key: String,
	region_name: String = "",
	roughness: float = -1.0,
	metallic: float = -1.0,
	collision: bool = true
) -> void:
	var resolved := ObjectAtlasScript.resolve_semantic_texture(texture_key, region_name)
	var final_tex: String = resolved["texture_key"]
	var uv_rect: Rect2 = resolved["uv_rect"]
	var r: float = roughness if roughness >= 0.0 else resolved["roughness"]
	var m: float = metallic if metallic >= 0.0 else resolved["metallic"]
	add_rounded_box(t, size, final_tex, uv_rect, r, m, collision)


## 9. Agrega un Cojín / Almohada / Saco / Bipirámide Truncada (Pillow / Cushion / Sack)
## Centro abultado y 4 bordes piramidales con normales suaves (smooth=true) o facetadas (smooth=false).
## Ideal para almohadas, cojines de sofá, sacos de cemento/harina, bolsas de botana y bolsas infladas (+0 Draw Calls).
func add_pillow(
	t: Transform3D,
	size: Vector3,
	texture_key: String = "sofa_leather",
	uv_rect: Rect2 = Rect2(0.0, 0.0, 1.0, 1.0),
	roughness: float = 0.65,
	metallic: float = 0.05,
	collision: bool = true,
	smooth: bool = true
) -> void:
	var scaled_t := t.scaled_local(size)
	var col_data := {}
	if collision:
		col_data = {
			"type": "box",
			"transform": t,
			"size": size
		}
	var prim_name := "pillow" if smooth else "pillow_flat"
	add_primitive(prim_name, scaled_t, texture_key, uv_rect, roughness, metallic, collision, col_data)


## Shorthand posicional rápido para cojín / almohada / saco
func add_pillow_simple(
	pos: Vector3,
	size: Vector3,
	texture_key: String = "sofa_leather",
	uv_rect: Rect2 = Rect2(0.0, 0.0, 1.0, 1.0),
	rot_y_deg: float = 0.0,
	roughness: float = 0.65,
	metallic: float = 0.05,
	collision: bool = true,
	smooth: bool = true
) -> void:
	var basis := Basis(Vector3.UP, deg_to_rad(rot_y_deg))
	var t := Transform3D(basis, pos)
	add_pillow(t, size, texture_key, uv_rect, roughness, metallic, collision, smooth)


## Cojín / almohada / saco inteligente que consulta región de material en ObjectAtlas
func add_smart_pillow(
	t: Transform3D,
	size: Vector3,
	texture_key: String,
	region_name: String = "",
	roughness: float = -1.0,
	metallic: float = -1.0,
	collision: bool = true,
	smooth: bool = true
) -> void:
	var resolved := ObjectAtlasScript.resolve_semantic_texture(texture_key, region_name)
	var final_tex: String = resolved["texture_key"]
	var uv_rect: Rect2 = resolved["uv_rect"]
	var r: float = roughness if roughness >= 0.0 else resolved["roughness"]
	var m: float = metallic if metallic >= 0.0 else resolved["metallic"]
	add_pillow(t, size, final_tex, uv_rect, r, m, collision, smooth)


## Agrega un saco o costal de arena individual paramétrico
func add_sandbag(t: Transform3D, params: Dictionary = {}) -> void:
	SandbagsRecipesScript.SandbagRecipe.build(self, t, params)


## Agrega una barricada / parapeto militar de sacos de arena apilados
func add_sandbag_barricade(t: Transform3D, params: Dictionary = {}) -> void:
	SandbagsRecipesScript.SandbagBarricadeRecipe.build(self, t, params)


## Agrega una pluma de acceso vehicular / barrera de control
func add_barrier_gate(t: Transform3D, params: Dictionary = {}) -> void:
	BarrierGateRecipeScript.build(self, t, params)


## Agrega un pilar / poste militar táctico perimetral (+0 draw calls)
func add_military_pillar(t: Transform3D, params: Dictionary = {}) -> void:
	MilitaryPillarRecipeScript.build(self, t, params)


## Agrega un poste de alumbrado público / poste de luz (100% Object Engine, +0 Draw Calls)
func add_streetlight_pole(t: Transform3D, params: Dictionary = {}) -> void:
	StreetlightPoleRecipeScript.build(self, t, params)


## Agrega un pilar / mufa eléctrica CFE con medidor y gabinete NEMA (+0 Draw Calls)
func add_electric_service_pillar(t: Transform3D, params: Dictionary = {}) -> void:
	ElectricServicePillarRecipeScript.build(self, t, params)


## Agrega una escalera modular normalizada con rampas convexas continuas (+0 Draw Calls)
func add_stair(t: Transform3D, params: Dictionary = {}) -> void:
	StairRecipeScript.build(self, t, params)


## Agrega una colisión convexa arbitraria (ej. rampas continuas de escaleras) al cuerpo consolidado
func add_convex_collision(pts: PackedVector3Array, t: Transform3D = Transform3D.IDENTITY) -> void:
	if pts.is_empty():
		return
	_collisions.append({
		"type": "convex",
		"transform": t,
		"points": pts
	})


## Normaliza acabados de madera recibidos como int (enum WoodFinish) o String
static func _resolve_wood_finish(finish_val: Variant) -> String:
	if finish_val is int or finish_val is float:
		var idx := clampi(int(finish_val), 0, 3)
		var names := ["roble_claro", "nogal_oscuro", "caoba_rojiza", "pino_natural"]
		return names[idx]
	var s := str(finish_val).strip_edges().to_lower()
	return s if not s.is_empty() else "roble_claro"


## Agrega un juego de comedor completo (mesa + 4 o 6 sillas)
func add_dining_set(center_t: Transform3D, finish: Variant = 0, chairs_count: int = 4, chair_tucked_dist: float = 0.48) -> void:
	var finish_str := _resolve_wood_finish(finish)
	var params := { "finish": finish_str }
	HouseFurnitureRecipesScript.TableRecipe.build(self, center_t, params)

	var x_offsets := [-0.35, 0.35]
	for xo in x_offsets:
		var local_pos := Vector3(xo, 0.0, chair_tucked_dist)
		var local_rot := Basis(Vector3.UP, PI)
		HouseFurnitureRecipesScript.ChairRecipe.build(self, center_t * Transform3D(local_rot, local_pos), params)

	for xo in x_offsets:
		var local_pos := Vector3(xo, 0.0, -chair_tucked_dist)
		HouseFurnitureRecipesScript.ChairRecipe.build(self, center_t * Transform3D(Basis.IDENTITY, local_pos), params)

	if chairs_count >= 6:
		var head_dist := 1.40 * 0.5 + 0.22
		HouseFurnitureRecipesScript.ChairRecipe.build(self, center_t * Transform3D(Basis(Vector3.UP, -PI * 0.5), Vector3(head_dist, 0.0, 0.0)), params)
		HouseFurnitureRecipesScript.ChairRecipe.build(self, center_t * Transform3D(Basis(Vector3.UP, PI * 0.5), Vector3(-head_dist, 0.0, 0.0)), params)


## Agrega una alfombra o tapete horizontal en suelo dentro del batch único (+0 Draw Calls)
func add_planar_floor_prop(t: Transform3D, prop_id: Variant = "rug_00") -> void:
	var p_id := ""
	if prop_id is int:
		p_id = "rug_%02d" % clampi(int(prop_id), 0, 99)
	else:
		p_id = str(prop_id)
	if p_id.is_empty():
		p_id = "rug_00"

	PlanarPropsManagerScript.ensure_initialized()
	var prop: Dictionary = PlanarPropsManagerScript.get_prop(p_id)
	var size_v: Vector2 = prop.get("size", Vector2(1.75, 1.20))
	var roughness: float = float(prop.get("roughness", 0.90))
	var metallic: float = float(prop.get("metallic", 0.0))
	var surf_offset: float = float(prop.get("surface_offset", 0.005))
	var thickness := 0.008
	var rug_t := Transform3D(t.basis, t.origin + Vector3(0.0, surf_offset + thickness * 0.5, 0.0))
	add_box(rug_t, Vector3(size_v.x, thickness, size_v.y), "planar_" + p_id, Rect2(0.0, 0.0, 1.0, 1.0), roughness, metallic, false)


## Agrega un cuadro o póster vertical en pared dentro del batch único (+0 Draw Calls)
func add_planar_wall_prop(t: Transform3D, prop_id: String) -> void:
	if prop_id.is_empty():
		return
	PlanarPropsManagerScript.ensure_initialized()
	var prop: Dictionary = PlanarPropsManagerScript.get_prop(prop_id)
	var size_v: Vector2 = prop.get("size", Vector2(0.60, 0.90))
	var roughness: float = float(prop.get("roughness", 0.40))
	var metallic: float = float(prop.get("metallic", 0.0))
	add_box(t, Vector3(size_v.x, size_v.y, 0.02), "planar_" + prop_id, Rect2(0.0, 0.0, 1.0, 1.0), roughness, metallic, false)


# =========================================================================
# FUSIÓN DE BUILDERS Y EJECUCIÓN DE RECETAS
# =========================================================================

## Fusiona otro builder aplicándole un offset de transformación
func merge_from(other: ObjectBuilder, offset: Transform3D = Transform3D.IDENTITY) -> void:
	if other == null:
		return

	var other_map := other.get_instances_map()
	for prim in other_map:
		if not _instances.has(prim):
			_instances[prim] = []
		var arr: Array = other_map[prim]
		for item in arr:
			var copied: Dictionary = item.duplicate()
			copied["transform"] = offset * copied["transform"]
			_instances[prim].append(copied)

	for col in other.get_collisions():
		var col_copied: Dictionary = col.duplicate()
		col_copied["transform"] = offset * col_copied["transform"]
		_collisions.append(col_copied)


## Añade cualquier mueble o prop a partir de su clase de script o clave semántica
## Compatible 100% con HouseFurniturePlanner y con FurnitureMultiMeshSystem.
func add_furniture_by_script(scr: Variant, t: Transform3D, extra_params: Dictionary = {}) -> void:
	if extra_params.has("finish") and (extra_params["finish"] is int or extra_params["finish"] is float):
		extra_params = extra_params.duplicate()
		extra_params["finish"] = _resolve_wood_finish(extra_params["finish"])

	if scr is String:
		var s_key: String = (scr as String).to_lower()
		if s_key == "mug":
			add_cylinder(t * Transform3D(Basis.IDENTITY, Vector3(0.0, 0.045, 0.0)), 0.04, 0.09, "props_atlas", Rect2(0.5, 0.5, 0.1, 0.1), 0.35, 0.02, false)
			return
		elif s_key == "book" or s_key == "bible":
			add_box(t * Transform3D(Basis.IDENTITY, Vector3(0.0, 0.018, 0.0)), Vector3(0.16, 0.035, 0.22), "props_atlas", Rect2(0.28, 0.12, 0.1, 0.05), 0.70, 0.01, false)
			return
		elif s_key == "book_stack":
			add_box(t * Transform3D(Basis.IDENTITY, Vector3(0.0, 0.05, 0.0)), Vector3(0.18, 0.10, 0.24), "props_atlas", Rect2(0.28, 0.12, 0.1, 0.05), 0.70, 0.01, false)
			return
		elif s_key == "newspaper":
			add_box(t * Transform3D(Basis.IDENTITY, Vector3(0.0, 0.008, 0.0)), Vector3(0.25, 0.016, 0.32), "props_atlas", Rect2(0.0, 0.0, 0.1, 0.1), 0.85, 0.0, false)
			return
		elif s_key == "dining_set":
			add_dining_set(t, extra_params.get("finish", 0), int(extra_params.get("chairs_count", 4)), float(extra_params.get("chair_tucked_distance", 0.48)))
			return
		elif s_key.begins_with("rug") or s_key == "planar_floor":
			add_planar_floor_prop(t, extra_params.get("prop_id", s_key if s_key.begins_with("rug") else "rug_00"))
			return
		elif s_key == "planar_wall":
			add_planar_wall_prop(t, str(extra_params.get("prop_id", "")))
			return
		elif s_key == "picture_landscape":
			Furniture2PropsRecipesScript.PaintingsWallCanvasRecipe.build(self, t, extra_params)
			return
		elif s_key == "bed" or s_key == "cama" or s_key == "bedroombed":
			HouseFurnitureRecipesScript.BedRecipe.build(self, t, extra_params)
			return
		elif s_key == "nightstand" or s_key == "bedroomnightstand":
			HouseFurnitureRecipesScript.NightstandRecipe.build(self, t, extra_params)
			return
		elif s_key == "table" or s_key == "dining_table":
			HouseFurnitureRecipesScript.TableRecipe.build(self, t, extra_params)
			return
		elif s_key == "chair":
			HouseFurnitureRecipesScript.ChairRecipe.build(self, t, extra_params)
			return
		elif s_key == "coffee_table" or s_key == "livingcoffeetable":
			HouseFurnitureRecipesScript.CoffeeTableRecipe.build(self, t, extra_params)
			return
		elif s_key == "armchair" or s_key == "livingarmchair":
			HouseFurnitureRecipesScript.ArmchairRecipe.build(self, t, extra_params)
			return
		elif s_key == "bookcase" or s_key == "livingbookcase":
			HouseFurnitureRecipesScript.BookcaseRecipe.build(self, t, extra_params)
			return
		elif s_key == "wardrobe" or s_key == "bedroomwardrobe":
			HouseFurnitureRecipesScript.WardrobeRecipe.build(self, t, extra_params)
			return
		elif s_key == "refrigerator" or s_key == "kitchenrefrigerator":
			AppliancesRecipesScript.RefrigeratorRecipe.build(self, t, extra_params)
			return
		elif s_key == "stove" or s_key == "kitchenstove":
			AppliancesRecipesScript.StoveRecipe.build(self, t, extra_params)
			return
		elif s_key == "microwave" or s_key == "kitchenmicrowave":
			AppliancesRecipesScript.MicrowaveRecipe.build(self, t, extra_params)
			return
		elif s_key == "toaster" or s_key == "kitchentoaster":
			AppliancesRecipesScript.ToasterRecipe.build(self, t, extra_params)
			return
		elif s_key == "washer" or s_key == "laundrywasher":
			AppliancesRecipesScript.WasherRecipe.build(self, t, extra_params)
			return
		elif s_key == "dryer" or s_key == "laundrydryer":
			AppliancesRecipesScript.DryerRecipe.build(self, t, extra_params)
			return
		elif s_key.begins_with("kitchen") and s_key.ends_with("cabinet"):
			var is_wall: bool = (s_key == "kitchenwallcabinet")
			var p := extra_params.duplicate()
			p["is_wall"] = is_wall
			AppliancesRecipesScript.CabinetRecipe.build(self, t, p)
			return
		elif s_key == "sink":
			AppliancesRecipesScript.SinkRecipe.build(self, t, extra_params)
			return
		elif s_key == "commercial_shelf":
			CommercialRecipesScript.CommercialShelfRecipe.build(self, t, extra_params)
			return
		elif s_key == "commercial_cooler":
			CommercialRecipesScript.CommercialCoolerRecipe.build(self, t, extra_params)
			return
		elif s_key == "commercial_counter":
			CommercialRecipesScript.CommercialCounterRecipe.build(self, t, extra_params)
			return
		elif s_key == "commercial_cigarette_rack":
			CommercialRecipesScript.CommercialCigaretteRackRecipe.build(self, t, extra_params)
			return
		elif s_key == "commercial_coffee_bar":
			CommercialRecipesScript.CommercialCoffeeBarRecipe.build(self, t, extra_params)
			return
		elif s_key == "medidor_cfe":
			ElectricMeterCFERecipeScript.build(self, t, extra_params)
			return
		elif s_key == "streetlight":
			StreetlightPoleRecipeScript.build(self, t, extra_params)
			return
		elif s_key == "office_desk_double" or s_key == "office_desk01" or s_key == "desk01":
			OfficeRecipesScript.OfficeDeskDoublePedestalRecipe.build(self, t, extra_params)
			return
		elif s_key == "office_desk_metal" or s_key == "office_desk02" or s_key == "desk02":
			OfficeRecipesScript.OfficeDeskMetalTankerRecipe.build(self, t, extra_params)
			return
		elif s_key == "office_desk_l_shaped" or s_key == "office_desk03" or s_key == "desk03":
			OfficeRecipesScript.OfficeDeskLShapedRecipe.build(self, t, extra_params)
			return
		elif s_key == "office_desk_single" or s_key == "office_desk04" or s_key == "desk04":
			OfficeRecipesScript.OfficeDeskSinglePedestalRecipe.build(self, t, extra_params)
			return
		elif s_key == "office_chair_green" or s_key == "office_chair01" or s_key == "chair01":
			OfficeRecipesScript.OfficeChairGreenRecipe.build(self, t, extra_params)
			return
		elif s_key == "office_chair_red" or s_key == "office_chair02" or s_key == "chair02":
			OfficeRecipesScript.OfficeChairRedRecipe.build(self, t, extra_params)
			return
		elif s_key == "office_file_cabinet" or s_key == "office_file_cabinet_closed" or s_key == "file_cabinet":
			OfficeRecipesScript.OfficeFileCabinetRecipe.build(self, t, extra_params)
			return
		elif s_key == "office_file_cabinet_open":
			var p := extra_params.duplicate()
			if not p.has("is_open") and not p.has("drawer_slides"):
				p["is_open"] = true
			OfficeRecipesScript.OfficeFileCabinetRecipe.build(self, t, p)
			return
		elif s_key == "office_cabinet_tall" or s_key == "cupboard02_tall":
			OfficeRecipesScript.OfficeCabinetTallRecipe.build(self, t, extra_params)
			return
		elif s_key == "office_cabinet_low" or s_key == "cupboard02_low":
			OfficeRecipesScript.OfficeCabinetLowRecipe.build(self, t, extra_params)
			return
		elif s_key == "office_bookcase_tall" or s_key == "cupboard01_tall":
			OfficeRecipesScript.OfficeBookcaseTallRecipe.build(self, t, extra_params)
			return
		elif s_key == "office_bookcase_low" or s_key == "cupboard01_low":
			OfficeRecipesScript.OfficeBookcaseLowRecipe.build(self, t, extra_params)
			return

		# --- MOBILIARIO 2.0 (Interior Village Asset Pack) ---
		# Tanda 1: Asientos y Sofás (Imagen 5)
		elif s_key == "sofa_damask_gold" or s_key == "armchair_08":
			Furniture2SeatingRecipesScript.SofaDamaskGoldRecipe.build(self, t, extra_params)
			return
		elif s_key == "sofa_floral_cottage" or s_key == "armchair_06":
			Furniture2SeatingRecipesScript.SofaFloralCottageRecipe.build(self, t, extra_params)
			return
		elif s_key == "sofa_wood_minimal" or s_key == "armchair_07":
			Furniture2SeatingRecipesScript.SofaWoodMinimalRecipe.build(self, t, extra_params)
			return
		elif s_key == "sofa_chesterfield_red" or s_key == "armchair_03":
			Furniture2SeatingRecipesScript.SofaChesterfieldRedRecipe.build(self, t, extra_params)
			return
		elif s_key == "armchair_chesterfield_red" or s_key == "armchair_04":
			Furniture2SeatingRecipesScript.ArmchairChesterfieldRedRecipe.build(self, t, extra_params)
			return
		elif s_key == "armchair_wingback_leather" or s_key == "armchair_vintage":
			Furniture2SeatingRecipesScript.ArmchairWingbackLeatherRecipe.build(self, t, extra_params)
			return
		elif s_key == "armchair_tufted_charcoal" or s_key == "armchair_01":
			Furniture2SeatingRecipesScript.ArmchairTuftedCharcoalRecipe.build(self, t, extra_params)
			return
		elif s_key == "armchair_tufted_skyblue" or s_key == "armchair_02":
			Furniture2SeatingRecipesScript.ArmchairTuftedSkyBlueRecipe.build(self, t, extra_params)
			return
		elif s_key == "armchair_velvet_mustard" or s_key == "armchair_05":
			Furniture2SeatingRecipesScript.ArmchairVelvetMustardRecipe.build(self, t, extra_params)
			return
		elif s_key == "chair_dining_cream" or s_key == "chair_dining":
			Furniture2SeatingRecipesScript.ChairDiningCreamRecipe.build(self, t, extra_params)
			return
		elif s_key == "chair_baroque_oval" or s_key == "chair_04":
			Furniture2SeatingRecipesScript.ChairBaroqueOvalRecipe.build(self, t, extra_params)
			return
		elif s_key == "armchair_louis_xv_blue" or s_key == "chair_05":
			Furniture2SeatingRecipesScript.ArmchairLouisXVBlueRecipe.build(self, t, extra_params)
			return

		# Tanda 2: Camas y Ropa de Cama (Imagen 3)
		elif s_key == "bed_single_plaid" or s_key == "bed_plaid":
			Furniture2BedsRecipesScript.BedSinglePlaidRecipe.build(self, t, extra_params)
			return
		elif s_key == "bed_double_iron_arabesque" or s_key == "bed_02":
			Furniture2BedsRecipesScript.BedDoubleIronArabesqueRecipe.build(self, t, extra_params)
			return
		elif s_key == "bed_double_grey_duvet" or s_key == "bed_03":
			Furniture2BedsRecipesScript.BedDoubleGreyDuvetRecipe.build(self, t, extra_params)
			return
		elif s_key == "bed_double_rustic_band" or s_key == "bed_01":
			Furniture2BedsRecipesScript.BedDoubleRusticBandRecipe.build(self, t, extra_params)
			return
		elif s_key == "bed_double_rustic_wrinkled" or s_key == "bed_04":
			Furniture2BedsRecipesScript.BedDoubleRusticWrinkledRecipe.build(self, t, extra_params)
			return

		# Tanda 3: Almacenamiento, Cómodas y Roperos (Imagen 4)
		elif s_key == "chest_drawers_tall_5" or s_key == "chest_drawers":
			Furniture2StorageRecipesScript.ChestDrawersTall5Recipe.build(self, t, extra_params)
			return
		elif s_key == "chest_drawers_light_4" or s_key == "chest_drawers_01":
			Furniture2StorageRecipesScript.ChestDrawersLight4Recipe.build(self, t, extra_params)
			return
		elif s_key == "chest_drawers_white_3" or s_key == "chest_drawers_02":
			Furniture2StorageRecipesScript.ChestDrawersWhite3Recipe.build(self, t, extra_params)
			return
		elif s_key == "nightstand_tapered_legs_3" or s_key == "chest_drawers_03":
			Furniture2StorageRecipesScript.NightstandTaperedLegs3Recipe.build(self, t, extra_params)
			return
		elif s_key == "nightstand_tapered_legs_2" or s_key == "chest_drawers_04":
			Furniture2StorageRecipesScript.NightstandTaperedLegs2Recipe.build(self, t, extra_params)
			return
		elif s_key == "sideboard_buffet_3drawers" or s_key == "chest_drawers_05":
			Furniture2StorageRecipesScript.SideboardBuffet3DrawersRecipe.build(self, t, extra_params)
			return
		elif s_key == "sideboard_low_2doors" or s_key == "chest_drawers_06":
			Furniture2StorageRecipesScript.SideboardLow2DoorsRecipe.build(self, t, extra_params)
			return
		elif s_key == "cupboard_welsh_dresser" or s_key == "cupboard_rustic":
			Furniture2StorageRecipesScript.CupboardWelshDresserRecipe.build(self, t, extra_params)
			return
		elif s_key == "cupboard_vitrine_books" or s_key == "cupboard_01":
			Furniture2StorageRecipesScript.CupboardVitrineBooksRecipe.build(self, t, extra_params)
			return
		elif s_key == "cupboard_vitrine_books_02" or s_key == "cupboard_02":
			Furniture2StorageRecipesScript.CupboardVitrineBooks02Recipe.build(self, t, extra_params)
			return
		elif s_key == "cupboard_glass_tall" or s_key == "cupboard_03":
			Furniture2StorageRecipesScript.CupboardGlassTallRecipe.build(self, t, extra_params)
			return
		elif s_key == "bookcase_full_books_tall" or s_key == "bookcase_tall":
			Furniture2StorageRecipesScript.BookcaseFullBooksTallRecipe.build(self, t, extra_params)
			return
		elif s_key == "bookcase_full_books_tall_01" or s_key == "bookcase_01":
			Furniture2StorageRecipesScript.BookcaseFullBooksTall01Recipe.build(self, t, extra_params)
			return
		elif s_key == "bookcase_books_low" or s_key == "bookcase_02":
			Furniture2StorageRecipesScript.BookcaseBooksLowRecipe.build(self, t, extra_params)
			return
		elif s_key == "wardrobe_open_clothes" or s_key == "wardrobe_clothes":
			Furniture2StorageRecipesScript.WardrobeOpenClothesRecipe.build(self, t, extra_params)
			return
		elif s_key == "wardrobe_open_coats" or s_key == "wardrobe_01":
			Furniture2StorageRecipesScript.WardrobeOpenCoatsRecipe.build(self, t, extra_params)
			return

		# Tanda 4: Cocina y Comedor (Imagen 2)
		elif s_key == "kitchen_corner_wall_cabinet" or s_key == "kitchen_fitment_wall":
			Furniture2KitchenRecipesScript.KitchenCornerWallCabinetRecipe.build(self, t, extra_params)
			return
		elif s_key == "kitchen_base_counter_sink" or s_key == "kitchen_counter_sink":
			Furniture2KitchenRecipesScript.KitchenBaseCounterSinkRecipe.build(self, t, extra_params)
			return
		elif s_key == "kitchen_island":
			Furniture2KitchenRecipesScript.KitchenIslandRecipe.build(self, t, extra_params)
			return
		elif s_key == "kitchen_stove_gas_white" or s_key == "kitchen_stove_white":
			Furniture2KitchenRecipesScript.KitchenStoveGasWhiteRecipe.build(self, t, extra_params)
			return
		elif s_key == "kitchen_refrigerator_beige" or s_key == "kitchen_refrigerator_retro":
			Furniture2KitchenRecipesScript.KitchenRefrigeratorBeigeRecipe.build(self, t, extra_params)
			return
		elif s_key == "table_hex_gingham_rack" or s_key == "table_hex":
			Furniture2KitchenRecipesScript.TableHexGinghamRackRecipe.build(self, t, extra_params)
			return
		elif s_key == "table_rect_gingham" or s_key == "table_01":
			Furniture2KitchenRecipesScript.TableRectGinghamRecipe.build(self, t, extra_params)
			return
		elif s_key == "table_rect_lace_floral" or s_key == "table_02":
			Furniture2KitchenRecipesScript.TableRectLaceFloralRecipe.build(self, t, extra_params)
			return
		elif s_key == "kitchen_hanging_utensils" or s_key == "hanging_cutlery":
			Furniture2KitchenRecipesScript.KitchenHangingUtensilsRecipe.build(self, t, extra_params)
			return
		elif s_key == "chair_kitchen_slat":
			Furniture2KitchenRecipesScript.ChairKitchenSlatRecipe.build(self, t, extra_params)
			return
		elif s_key == "chair_kitchen_spindle" or s_key == "chair_windsor":
			Furniture2KitchenRecipesScript.ChairKitchenSpindleRecipe.build(self, t, extra_params)
			return
		elif s_key == "chair_kitchen_upholstered":
			Furniture2KitchenRecipesScript.ChairKitchenUpholsteredRecipe.build(self, t, extra_params)
			return

		# Tanda 5: Decoración, Lámparas, Radios, Comida y Props (Imagen 1)
		elif s_key == "fan_pedestal_tall" or s_key == "ventilator_tall":
			Furniture2PropsRecipesScript.FanPedestalTallRecipe.build(self, t, extra_params)
			return
		elif s_key == "fan_desk_table" or s_key == "ventilator_table":
			Furniture2PropsRecipesScript.FanDeskTableRecipe.build(self, t, extra_params)
			return
		elif s_key == "fan_ceiling" or s_key == "ceiling_fan":
			Furniture2PropsRecipesScript.FanCeilingRecipe.build(self, t, extra_params)
			return
		elif s_key == "lamp_table_shade" or s_key == "lamp_shade":
			Furniture2PropsRecipesScript.LampTableShadeRecipe.build(self, t, extra_params)
			return
		elif s_key == "lamp_banker_green" or s_key == "lamp_banker":
			Furniture2PropsRecipesScript.LampBankerGreenRecipe.build(self, t, extra_params)
			return
		elif s_key == "lamp_desk_gooseneck_black" or s_key == "desk_lamp_black":
			Furniture2PropsRecipesScript.LampDeskGooseneckBlackRecipe.build(self, t, extra_params)
			return
		elif s_key == "lamp_desk_gooseneck_white" or s_key == "desk_lamp_white":
			Furniture2PropsRecipesScript.LampDeskGooseneckWhiteRecipe.build(self, t, extra_params)
			return
		elif s_key == "socket_lightbulb_stand" or s_key == "focus_bulb":
			Furniture2PropsRecipesScript.SocketLightbulbStandRecipe.build(self, t, extra_params)
			return
		elif s_key == "alarm_clock_digital_red" or s_key == "alarm_clock_red":
			Furniture2PropsRecipesScript.AlarmClockDigitalRedRecipe.build(self, t, extra_params)
			return
		elif s_key == "alarm_clock_digital_green" or s_key == "alarm_clock_green" or s_key == "alarm_clock_01" or s_key == "reloj" or s_key == "clock":
			Furniture2PropsRecipesScript.AlarmClockDigitalGreenRecipe.build(self, t, extra_params)
			return
		elif s_key == "radio_vintage_dial" or s_key == "radio_vintage":
			Furniture2PropsRecipesScript.RadioVintageDialRecipe.build(self, t, extra_params)
			return
		elif s_key == "radio_portable":
			Furniture2PropsRecipesScript.RadioPortableRecipe.build(self, t, extra_params)
			return
		elif s_key == "walkie_talkie_military" or s_key == "gadgets_walkie":
			Furniture2PropsRecipesScript.WalkieTalkieMilitaryRecipe.build(self, t, extra_params)
			return
		elif s_key == "phone_rotary_black" or s_key == "phone_rotary":
			Furniture2PropsRecipesScript.PhoneRotaryBlackRecipe.build(self, t, extra_params)
			return
		elif s_key == "phone_pushbutton_beige" or s_key == "phone_beige":
			Furniture2PropsRecipesScript.PhonePushbuttonBeigeRecipe.build(self, t, extra_params)
			return
		elif s_key == "paintings_wall_canvas" or s_key == "paintings_canvas":
			Furniture2PropsRecipesScript.PaintingsWallCanvasRecipe.build(self, t, extra_params)
			return
		elif s_key == "magazines_books_stack" or s_key == "books_stack":
			Furniture2PropsRecipesScript.MagazinesBooksStackRecipe.build(self, t, extra_params)
			return
		elif s_key == "trash_can_liner" or s_key == "trash_can_prop":
			Furniture2PropsRecipesScript.TrashCanLinerRecipe.build(self, t, extra_params)
			return
		elif s_key == "garbage_bag_full" or s_key == "garbage_bag_prop":
			Furniture2PropsRecipesScript.GarbageBagFullRecipe.build(self, t, extra_params)
			return
		elif s_key == "vase_flower_rose":
			Furniture2PropsRecipesScript.VaseFlowerRoseRecipe.build(self, t, extra_params)
			return
		elif s_key == "vase_flower_lavender":
			Furniture2PropsRecipesScript.VaseFlowerLavenderRecipe.build(self, t, extra_params)
			return
		elif s_key == "food_pizza_box_open" or s_key == "pizza_box":
			Furniture2PropsRecipesScript.FoodPizzaBoxOpenRecipe.build(self, t, extra_params)
			return
		elif s_key == "food_pizza_slice" or s_key == "pizza_slice":
			Furniture2PropsRecipesScript.FoodPizzaSliceRecipe.build(self, t, extra_params)
			return
		elif s_key == "food_roast_chicken" or s_key == "roast_chicken":
			Furniture2PropsRecipesScript.FoodRoastChickenRecipe.build(self, t, extra_params)
			return
		elif s_key == "food_fried_basket" or s_key == "fried_foods":
			Furniture2PropsRecipesScript.FoodFriedBasketRecipe.build(self, t, extra_params)
			return
		elif s_key == "food_meat_cuts" or s_key == "meat_tray":
			Furniture2PropsRecipesScript.FoodMeatCutsRecipe.build(self, t, extra_params)
			return
		elif s_key == "food_soup_bowl" or s_key == "ramen_bowl":
			Furniture2PropsRecipesScript.FoodSoupBowlRecipe.build(self, t, extra_params)
			return
		elif s_key == "food_dinner_plate" or s_key == "dinner_plate":
			Furniture2PropsRecipesScript.FoodDinnerPlateRecipe.build(self, t, extra_params)
			return
		elif s_key == "food_pie_slice" or s_key == "cake_slice":
			Furniture2PropsRecipesScript.FoodPieSliceRecipe.build(self, t, extra_params)
			return
		elif s_key == "food_flan" or s_key == "flan_slice":
			Furniture2PropsRecipesScript.FoodFlanRecipe.build(self, t, extra_params)
			return
		elif s_key == "food_ice_cream_tub" or s_key == "ice_cream_tub":
			Furniture2PropsRecipesScript.FoodIceCreamTubRecipe.build(self, t, extra_params)
			return
		elif s_key == "food_popsicle_red" or s_key == "paleta_hielo":
			Furniture2PropsRecipesScript.FoodPopsicleRedRecipe.build(self, t, extra_params)
			return
		elif s_key == "drink_soda_bottle" or s_key == "soda_bottle":
			Furniture2PropsRecipesScript.DrinkSodaBottleRecipe.build(self, t, extra_params)
			return
		elif s_key == "drink_milk_jug" or s_key == "milk_jug":
			Furniture2PropsRecipesScript.DrinkMilkJugRecipe.build(self, t, extra_params)
			return
		elif s_key == "drink_milk_strawberry" or s_key == "strawberry_milk":
			Furniture2PropsRecipesScript.DrinkMilkStrawberryRecipe.build(self, t, extra_params)
			return
		elif s_key == "drink_can" or s_key == "soda_can":
			Furniture2PropsRecipesScript.DrinkCanRecipe.build(self, t, extra_params)
			return
		elif s_key == "egg" or s_key == "huevo" or s_key == "egg_chicken":
			EggRecipeScript.build(self, t, extra_params)
			return
		elif s_key == "sandbag" or s_key == "saco_arena" or s_key == "costal_arena":
			SandbagsRecipesScript.SandbagRecipe.build(self, t, extra_params)
			return
		elif s_key == "sandbag_barricade" or s_key == "barricada_arena" or s_key == "trinchera":
			SandbagsRecipesScript.SandbagBarricadeRecipe.build(self, t, extra_params)
			return
		elif s_key == "barrier_gate" or s_key == "pluma_acceso" or s_key == "pluma":
			BarrierGateRecipeScript.build(self, t, extra_params)
			return
		elif s_key == "military_pillar" or s_key == "pillar_military" or s_key == "pilar_militar" or s_key == "pilar":
			MilitaryPillarRecipeScript.build(self, t, extra_params)
			return
		elif s_key == "streetlight_pole" or s_key == "poste_luz" or s_key == "poste":
			StreetlightPoleRecipeScript.build(self, t, extra_params)
			return
		elif s_key == "electric_service_pillar" or s_key == "mufa" or s_key == "pilar_electrico":
			ElectricServicePillarRecipeScript.build(self, t, extra_params)
			return
		elif s_key == "stair" or s_key == "stair_module" or s_key == "escalera":
			StairRecipeScript.build(self, t, extra_params)
			return

	if scr == StreetlightPoleRecipeScript:
		StreetlightPoleRecipeScript.build(self, t, extra_params)
	elif scr == ElectricServicePillarRecipeScript:
		ElectricServicePillarRecipeScript.build(self, t, extra_params)
	elif scr == StairRecipeScript:
		StairRecipeScript.build(self, t, extra_params)
	elif scr == BedSingleOakScript:
		HouseFurnitureRecipesScript.BedRecipe.build(self, t, extra_params)
	elif scr == NightstandOakScript:
		HouseFurnitureRecipesScript.NightstandRecipe.build(self, t, extra_params)
	elif scr == WoodenTableScript:
		HouseFurnitureRecipesScript.TableRecipe.build(self, t, extra_params)
	elif scr == WoodenChairScript:
		HouseFurnitureRecipesScript.ChairRecipe.build(self, t, extra_params)
	elif scr == CoffeeTableScript:
		HouseFurnitureRecipesScript.CoffeeTableRecipe.build(self, t, extra_params)
	elif scr == ArmchairLeatherScript:
		HouseFurnitureRecipesScript.ArmchairRecipe.build(self, t, extra_params)
	elif scr == BookcaseTallScript:
		HouseFurnitureRecipesScript.BookcaseRecipe.build(self, t, extra_params)
	elif scr == WardrobeOakScript:
		HouseFurnitureRecipesScript.WardrobeRecipe.build(self, t, extra_params)
	elif scr == KitchenCabinetScript:
		var c_type: int = extra_params.get("cabinet_type", 0)
		var p := extra_params.duplicate()
		p["is_wall"] = (c_type == 1)
		AppliancesRecipesScript.CabinetRecipe.build(self, t, p)
	elif scr == SinkUnitWhiteScript:
		AppliancesRecipesScript.SinkRecipe.build(self, t, extra_params)
	elif scr == ApplianceRefrigeratorScript:
		AppliancesRecipesScript.RefrigeratorRecipe.build(self, t, extra_params)
	elif scr == ApplianceStoveScript:
		AppliancesRecipesScript.StoveRecipe.build(self, t, extra_params)
	elif scr == ApplianceMicrowaveScript:
		AppliancesRecipesScript.MicrowaveRecipe.build(self, t, extra_params)
	elif scr == ApplianceToasterScript:
		AppliancesRecipesScript.ToasterRecipe.build(self, t, extra_params)
	elif scr == ApplianceWasherScript:
		AppliancesRecipesScript.WasherRecipe.build(self, t, extra_params)
	elif scr == ApplianceDryerScript:
		AppliancesRecipesScript.DryerRecipe.build(self, t, extra_params)
	elif scr == CommercialShelfModularScript:
		CommercialRecipesScript.CommercialShelfRecipe.build(self, t, extra_params)
	elif scr == CommercialRefrigeratorModularScript:
		CommercialRecipesScript.CommercialCoolerRecipe.build(self, t, extra_params)
