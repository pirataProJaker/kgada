class_name MilitaryPillarRecipe
extends ObjectRecipeBase

## Receta Oficial de Pilar / Poste Militar Perimetral (Play Sector X)
## Arquitectura: +0 Draw Calls (Vinculado 100% al Atlas Inteligente del Motor de Objetos)
##
## Características:
## 1. Sección de ~30x30 cm (0.30 x 0.30 m) con fuste vertical sólido.
## 2. Altura superior al muro (3.90 m estándar vs muro de 3.60 m) para relieve y estética táctica.
## 3. Zapata / base ensanchada de hormigón (0.38 x 0.38 x 0.15 m).
## 4. Capitel achaflanado / biselado superior (0.36 x 0.12 x 0.36 m).
## 5. Abrazadera o anillo metálico de sujeción a la altura de la junta con el muro (3.55 m).
## 6. Colisión física consolidada única BoxShape3D.

const ObjectAtlasScript = preload("res://world/object_engine/object_atlas.gd")


static func build(builder: Variant, base_transform: Transform3D, params: Dictionary = {}) -> void:
	var total_height: float = float(params.get("height", params.get("total_height", 3.90)))
	var section_size: float = float(params.get("width", params.get("section_size", 0.30)))
	var base_width: float = float(params.get("base_width", section_size + 0.08)) # 0.38m estándar
	var cap_width: float = float(params.get("cap_width", section_size + 0.06))   # 0.36m estándar
	var wall_height: float = float(params.get("wall_height", 3.60))
	var has_collision: bool = bool(params.get("collision", true))
	var has_clamp: bool = bool(params.get("has_clamp", true))

	var texture_key: String = str(params.get("texture_key", "military_tile_01"))

	# =========================================================================
	# 1. ZAPATA / BASE INFERIOR DE HORMIGÓN (0.15 m de altura)
	# =========================================================================
	var footing_h: float = 0.15
	var footing_pos := Vector3(0.0, footing_h * 0.5, 0.0)
	var footing_t := base_transform * Transform3D(Basis.IDENTITY, footing_pos)
	builder.add_box(
		footing_t,
		Vector3(base_width, footing_h, base_width),
		texture_key,
		Rect2(0.0, 0.0, 1.0, 1.0),
		0.88, # rugosidad de hormigón
		0.05, # metálico bajo
		false
	)

	# =========================================================================
	# 2. FUSTE PRINCIPAL DE LA COLUMNA (30 x 30 cm)
	# =========================================================================
	var cap_h: float = 0.12
	var shaft_h: float = maxf(total_height - footing_h - cap_h, 0.5)
	var shaft_center_y: float = footing_h + shaft_h * 0.5
	var shaft_pos := Vector3(0.0, shaft_center_y, 0.0)
	var shaft_t := base_transform * Transform3D(Basis.IDENTITY, shaft_pos)
	
	# Usamos box con repetición vertical proporcional (1 baldosa cuadrada por cada 30 cm)
	# garantizando relación de aspecto 1:1 perfecta y CERO estiramiento de textura
	var shaft_v_repeats: float = maxf(round(shaft_h / section_size), 1.0)
	var shaft_uv := Rect2(0.0, 0.0, 1.0, shaft_v_repeats)
	builder.add_box(
		shaft_t,
		Vector3(section_size, shaft_h, section_size),
		texture_key,
		shaft_uv,
		0.82,
		0.05,
		has_collision
	)

	# =========================================================================
	# 3. ABRAZADERA METÁLICA DE SUJECIÓN A MURO (A la altura del muro = 3.55 m)
	# =========================================================================
	if has_clamp and wall_height < total_height:
		var clamp_h: float = 0.08
		var clamp_pos := Vector3(0.0, wall_height - 0.04, 0.0)
		var clamp_t := base_transform * Transform3D(Basis.IDENTITY, clamp_pos)
		builder.add_smart_box(
			clamp_t,
			Vector3(section_size + 0.02, clamp_h, section_size + 0.02),
			"barrier_gate_atlas",
			"pivot_metal",
			0.35,
			0.75,
			false
		)

	# =========================================================================
	# 4. CAPITEL / REMATE SUPERIOR (Sobresale por encima del muro)
	# =========================================================================
	var cap_pos := Vector3(0.0, total_height - cap_h * 0.5, 0.0)
	var cap_t := base_transform * Transform3D(Basis.IDENTITY, cap_pos)
	builder.add_box(
		cap_t,
		Vector3(cap_width, cap_h, cap_width),
		texture_key,
		Rect2(0.0, 0.0, 1.0, 1.0),
		0.78,
		0.08,
		false
	)

	# Remate superior piramidal / vértice
	var tip_h: float = 0.05
	var tip_pos := Vector3(0.0, total_height + tip_h * 0.5, 0.0)
	var tip_t := base_transform * Transform3D(Basis.IDENTITY, tip_pos)
	builder.add_box(
		tip_t,
		Vector3(cap_width * 0.65, tip_h, cap_width * 0.65),
		texture_key,
		Rect2(0.0, 0.0, 1.0, 1.0),
		0.75,
		0.10,
		false
	)
