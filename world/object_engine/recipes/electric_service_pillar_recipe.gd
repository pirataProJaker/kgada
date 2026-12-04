class_name ElectricServicePillarRecipe
extends ObjectRecipeBase

## Receta Oficial del Sistema de Mufa, Pilar y Caja de Switch CFE (Play Sector X)
## Arquitectura: +0 Draw Calls vía ObjectEngine + Texture2DArray (ObjectAtlas)
##
## Modos soportados:
## - SHARED_DUAL (0): Mufa compartida en lindero de casas pareadas (Infonavit / Colonia Nueva)
##                    con 2 medidores CFE al frente (+Z) y 2 gabinetes de switch atrás (-Z).
## - SINGLE_MONO (1): Pilar individual exclusivo (Zona X / Mansión) con 1 medidor y 1 switch.
## - WALL_EMBEDDED (2): Medidor empotrado en fachada sólida + caja de switch adyacente
##                      (Colonia Vieja / pared compartida), con mástil y mufa en azotea opcional.

const ElectricMeterCFERecipeScript = preload("res://world/object_engine/recipes/electric_meter_cfe_recipe.gd")

enum PillarMode {
	SHARED_DUAL = 0,
	SINGLE_MONO = 1,
	WALL_EMBEDDED = 2
}

const ROT_BACK_Z := Basis(Vector3.UP, PI)
const ROT_CABLE_TILT := Basis(Vector3.RIGHT, deg_to_rad(25.0))
const LEVER_LOCAL_OFFSET := Vector3(0.105, 0.02, 0.05)


static func build(builder: Variant, base_transform: Transform3D, params: Dictionary = {}) -> void:
	var mode: int = int(params.get("pillar_mode", params.get("mode", PillarMode.SHARED_DUAL)))
	var has_tiers: bool = (builder != null) and builder.has_method("push_distance_tier")
	if has_tiers:
		builder.push_distance_tier(ObjectBuilder.DistanceTier.EXTERIOR)

	if mode == PillarMode.WALL_EMBEDDED:
		_build_wall_embedded(builder, base_transform, params)
	else:
		_build_pillar(builder, base_transform, mode, params)

	if has_tiers:
		builder.pop_distance_tier()


## Construye el pilar de concreto con mufa aérea, tubo conduit, medidor(es) CFE y cajas NEMA
static func _build_pillar(builder: Variant, base_transform: Transform3D, mode: int, _params: Dictionary) -> void:
	var p_width := 0.48 if mode == PillarMode.SHARED_DUAL else 0.42
	var p_depth := 0.34
	var p_height := 1.85

	# 1. Cuerpo de concreto aparente + zapata de banqueta
	var pillar_t := base_transform * Transform3D(Basis.IDENTITY, Vector3(0.0, p_height * 0.5, 0.0))
	builder.add_box(pillar_t, Vector3(p_width, p_height, p_depth), "concrete", Rect2(0.0, 0.0, 1.0, 2.0), 0.92, 0.02, true)

	var plinth_t := base_transform * Transform3D(Basis.IDENTITY, Vector3(0.0, 0.06, 0.0))
	builder.add_box(plinth_t, Vector3(p_width + 0.05, 0.12, p_depth + 0.05), "concrete_01", Rect2(0.0, 0.0, 1.0, 1.0), 0.94, 0.02, false)

	# 2. Mástil de acometida CFE (tubo conduit galvanizado hasta 4.30 m locales)
	var mast_len := 2.45
	var mast_t := base_transform * Transform3D(Basis.IDENTITY, Vector3(0.0, p_height + mast_len * 0.5, 0.0))
	builder.add_smart_cylinder(mast_t, 0.022, mast_len, "commercial_cooler", "aluminum_frame", 0.35, 0.85, false)

	# 3. Mufa CFE (campana/pera en la punta del mástil)
	var mufa_top_y := p_height + mast_len
	var mufa_t := base_transform * Transform3D(Basis.IDENTITY, Vector3(0.0, mufa_top_y, 0.02))
	builder.add_smart_sphere_scaled(mufa_t, Vector3(0.10, 0.08, 0.10), "commercial_cooler", "aluminum_frame", 0.35, 0.85, false)

	# 4. Dos cables de acometida curvados saliendo de la mufa
	for cable_x in [-0.025, 0.025]:
		var cable_t := base_transform * Transform3D(ROT_CABLE_TILT, Vector3(cable_x, mufa_top_y - 0.06, 0.05))
		builder.add_smart_box(cable_t, Vector3(0.015, 0.15, 0.015), "commercial_cooler", "black_enamel", 0.80, 0.02, false)

	# 5. Medidores CFE al frente (+Z) y cajas NEMA 1 de switch atrás (-Z)
	var front_z := p_depth * 0.5
	var back_z := -(p_depth * 0.5)

	if mode == PillarMode.SHARED_DUAL:
		# Medidor y switch superior (lote izquierdo / top)
		ElectricMeterCFERecipeScript.build(builder, base_transform * Transform3D(Basis.IDENTITY, Vector3(0.0, 1.48, front_z)), {
			"include_enclosure": false,
			"include_switch_box": false
		})
		_build_switch_box_static(builder, base_transform * Transform3D(ROT_BACK_Z, Vector3(0.0, 1.48, back_z)))

		# Medidor y switch inferior (lote derecho / bottom)
		ElectricMeterCFERecipeScript.build(builder, base_transform * Transform3D(Basis.IDENTITY, Vector3(0.0, 1.05, front_z)), {
			"include_enclosure": false,
			"include_switch_box": false
		})
		_build_switch_box_static(builder, base_transform * Transform3D(ROT_BACK_Z, Vector3(0.0, 1.05, back_z)))
	else:
		# Medidor y switch único (SINGLE_MONO)
		ElectricMeterCFERecipeScript.build(builder, base_transform * Transform3D(Basis.IDENTITY, Vector3(0.0, 1.35, front_z)), {
			"include_enclosure": false,
			"include_switch_box": false
		})
		_build_switch_box_static(builder, base_transform * Transform3D(ROT_BACK_Z, Vector3(0.0, 1.35, back_z)))


## Construye medidor empotrado en fachada y caja de switch adyacente
static func _build_wall_embedded(builder: Variant, base_transform: Transform3D, params: Dictionary) -> void:
	ElectricMeterCFERecipeScript.build(builder, base_transform, {
		"include_enclosure": false,
		"include_switch_box": false
	})

	var switch_offset: Vector3 = params.get("switch_local_offset", Vector3(0.45, 0.0, 0.0))
	var switch_t: Transform3D = params.get("switch_transform", base_transform * Transform3D(Basis.IDENTITY, switch_offset))
	_build_switch_box_static(builder, switch_t)

	# Tubo conduit y mufa subiendo por la fachada hacia el techo si se solicita
	if params.get("include_wall_mufa", true):
		var mast_h: float = float(params.get("wall_mast_height", 2.25))
		var mast_t := base_transform * Transform3D(Basis.IDENTITY, Vector3(0.0, mast_h * 0.5 + 0.10, 0.03))
		builder.add_smart_cylinder(mast_t, 0.020, mast_h, "commercial_cooler", "aluminum_frame", 0.35, 0.85, false)
		var mufa_t := base_transform * Transform3D(Basis.IDENTITY, Vector3(0.0, mast_h + 0.12, 0.05))
		builder.add_smart_sphere_scaled(mufa_t, Vector3(0.09, 0.07, 0.09), "commercial_cooler", "aluminum_frame", 0.35, 0.85, false)
		for cable_x in [-0.02, 0.02]:
			var cable_t := base_transform * Transform3D(ROT_CABLE_TILT, Vector3(cable_x, mast_h + 0.07, 0.08))
			builder.add_smart_box(cable_t, Vector3(0.014, 0.14, 0.014), "commercial_cooler", "black_enamel", 0.80, 0.02, false)


## Construye el gabinete metálico NEMA 1 y calcomanía amarilla de advertencia (+0 Draw Calls)
static func _build_switch_box_static(builder: Variant, switch_t: Transform3D) -> void:
	# 1. Gabinete Square D / IUSA gris industrial
	builder.add_smart_box(
		switch_t * Transform3D(Basis.IDENTITY, Vector3(0.0, 0.0, 0.05)),
		Vector3(0.20, 0.28, 0.10),
		"barrier_gate_atlas",
		"housing_gray",
		0.60,
		0.50,
		true
	)
	# 2. Tapa frontal abatible
	builder.add_smart_box(
		switch_t * Transform3D(Basis.IDENTITY, Vector3(0.0, 0.0, 0.105)),
		Vector3(0.185, 0.265, 0.015),
		"barrier_gate_atlas",
		"housing_gray",
		0.55,
		0.50,
		false
	)
	# 3. Calcomanía frontal amarilla de advertencia 220V
	builder.add_smart_box(
		switch_t * Transform3D(Basis.IDENTITY, Vector3(0.0, 0.03, 0.114)),
		Vector3(0.06, 0.06, 0.004),
		"barrier_gate_atlas",
		"housing_yellow",
		0.45,
		0.05,
		false
	)


## Retorna las posiciones exactas de las palancas interactivas ElectricSwitchLever asociadas a esta acometida
static func get_switch_lever_specs(base_transform: Transform3D, params: Dictionary = {}) -> Array[Dictionary]:
	var mode: int = int(params.get("pillar_mode", params.get("mode", PillarMode.SHARED_DUAL)))
	var house_top: String = str(params.get("house_id_top", ""))
	var house_bottom: String = str(params.get("house_id_bottom", ""))
	var meter_top_id: String = str(params.get("meter_id_top", "CFE-TOP-01"))
	var meter_bottom_id: String = str(params.get("meter_id_bottom", "CFE-BOT-02"))
	var specs: Array[Dictionary] = []

	if mode == PillarMode.WALL_EMBEDDED:
		var switch_offset: Vector3 = params.get("switch_local_offset", Vector3(0.45, 0.0, 0.0))
		var switch_t: Transform3D = params.get("switch_transform", base_transform * Transform3D(Basis.IDENTITY, switch_offset))
		specs.append({
			"transform": switch_t * Transform3D(Basis.IDENTITY, LEVER_LOCAL_OFFSET),
			"house_id": house_top,
			"meter_id": meter_top_id,
			"slot": "embedded"
		})
		return specs

	var p_depth := 0.34
	var back_z := -(p_depth * 0.5)
	if mode == PillarMode.SHARED_DUAL:
		var sw_top_t := base_transform * Transform3D(ROT_BACK_Z, Vector3(0.0, 1.48, back_z))
		var sw_bot_t := base_transform * Transform3D(ROT_BACK_Z, Vector3(0.0, 1.05, back_z))
		specs.append({
			"transform": sw_top_t * Transform3D(Basis.IDENTITY, LEVER_LOCAL_OFFSET),
			"house_id": house_top,
			"meter_id": meter_top_id,
			"slot": "top"
		})
		specs.append({
			"transform": sw_bot_t * Transform3D(Basis.IDENTITY, LEVER_LOCAL_OFFSET),
			"house_id": house_bottom,
			"meter_id": meter_bottom_id,
			"slot": "bottom"
		})
	else:
		var sw_mono_t := base_transform * Transform3D(ROT_BACK_Z, Vector3(0.0, 1.35, back_z))
		specs.append({
			"transform": sw_mono_t * Transform3D(Basis.IDENTITY, LEVER_LOCAL_OFFSET),
			"house_id": house_top,
			"meter_id": meter_top_id,
			"slot": "mono"
		})

	return specs


static func get_metadata() -> Dictionary:
	return {
		"name": "Pilar / Mufa Eléctrica CFE con Gabinete Switch",
		"category": "electricity",
		"dimensions": Vector3(0.53, 4.30, 0.39),
		"primitives": ["cube", "cylinder_12", "sphere"],
		"draw_calls": "+0 Draw Calls (mallas estáticas) + palanca física interactiva"
	}
