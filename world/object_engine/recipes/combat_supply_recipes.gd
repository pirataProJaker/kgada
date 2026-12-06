class_name CombatSupplyRecipes
extends ObjectRecipeBase
## Recetas de cajas y estaciones de suministros de combate 100% ObjectEngine (+0 Draw Calls).
## Reutilizan texturas existentes del atlas táctico unificado (`Texture2DArray`), por lo que
## añadir estaciones en HQs y banderas A..G agrega exactamente +0 Draw Calls al mapa.

const TEX_OLIVE := "tactical_container_olive"
const TEX_RED := "tactical_container_red"
const TEX_BLUE := "tactical_container_blue"
const TEX_STEEL := "tactical_steel"
const TEX_WOOD := "roble_claro"
const TEX_WHITE := "pared_blanca_ext"
const TEX_FLAGS := "tactical_flags"
const UV_YELLOW := Rect2(0.06, 0.56, 0.36, 0.36)
const UV_FULL := Rect2(0.0, 0.0, 1.0, 1.0)


static func build(builder: Variant, base_t: Transform3D, params: Dictionary = {}) -> void:
	var kind := str(params.get("kind", "supply_station")).to_lower()
	match kind:
		"medkit", "medkit_crate":
			build_medkit_crate(builder, base_t, params)
		"ammo", "ammo_crate":
			build_ammo_crate(builder, base_t, params)
		"armor", "armor_crate":
			build_armor_crate(builder, base_t, params)
		_:
			build_supply_station(builder, base_t, params)


## Maletín / caja médica blanca con cruz roja en la tapa y el frente.
static func build_medkit_crate(builder: Variant, base_t: Transform3D, params: Dictionary = {}) -> void:
	var has_col := bool(params.get("collision", true))
	# Cuerpo blanco + tapa ligeramente más ancha
	builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, 0.14, 0.0)), Vector3(0.56, 0.28, 0.38), TEX_WHITE, UV_FULL, 0.72, 0.05, has_col)
	builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, 0.30, 0.0)), Vector3(0.59, 0.06, 0.41), TEX_WHITE, UV_FULL, 0.68, 0.05, false)
	# Cruz roja superior
	builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, 0.338, 0.0)), Vector3(0.22, 0.018, 0.065), TEX_RED, UV_FULL, 0.6, 0.0, false)
	builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, 0.338, 0.0)), Vector3(0.065, 0.018, 0.22), TEX_RED, UV_FULL, 0.6, 0.0, false)
	# Cruz roja frontal (+Z) y trasera (-Z)
	for sz: float in [-1.0, 1.0]:
		var fz := sz * 0.194
		builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, 0.15, fz)), Vector3(0.16, 0.048, 0.015), TEX_RED, UV_FULL, 0.6, 0.0, false)
		builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, 0.15, fz)), Vector3(0.048, 0.16, 0.015), TEX_RED, UV_FULL, 0.6, 0.0, false)
	# Broches metálicos
	for sx: float in [-0.18, 0.18]:
		builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(sx, 0.26, 0.20)), Vector3(0.05, 0.08, 0.025), TEX_STEEL, UV_FULL, 0.45, 0.5, false)


## Caja militar de munición verde oliva con banda amarilla y asas metálicas.
static func build_ammo_crate(builder: Variant, base_t: Transform3D, params: Dictionary = {}) -> void:
	var has_col := bool(params.get("collision", true))
	builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, 0.17, 0.0)), Vector3(0.70, 0.34, 0.42), TEX_OLIVE, UV_FULL, 0.78, 0.22, has_col)
	builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, 0.36, 0.0)), Vector3(0.74, 0.07, 0.46), TEX_OLIVE, UV_FULL, 0.74, 0.24, false)
	# Franja amarilla identificadora de munición
	builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, 0.19, 0.0)), Vector3(0.715, 0.065, 0.435), TEX_FLAGS, UV_YELLOW, 0.65, 0.1, false)
	# Refuerzos verticales y asas laterales
	for sx: float in [-0.26, 0.26]:
		builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(sx, 0.18, 0.0)), Vector3(0.05, 0.36, 0.45), TEX_STEEL, UV_FULL, 0.55, 0.45, false)
	for sx: float in [-0.37, 0.37]:
		builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(sx, 0.22, 0.0)), Vector3(0.04, 0.04, 0.18), TEX_STEEL, UV_FULL, 0.45, 0.55, false)


## Estuche táctico de blindaje (chaleco/placas azul-acero + casco posado arriba).
static func build_armor_crate(builder: Variant, base_t: Transform3D, params: Dictionary = {}) -> void:
	var has_col := bool(params.get("collision", true))
	builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, 0.15, 0.0)), Vector3(0.62, 0.30, 0.44), TEX_BLUE, UV_FULL, 0.72, 0.28, has_col)
	builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, 0.31, 0.0)), Vector3(0.65, 0.05, 0.47), TEX_STEEL, UV_FULL, 0.58, 0.42, false)
	# Casco balístico decorativo encima (cilindro + cúpula)
	builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(0.14, 0.36, 0.0)), Vector3(0.24, 0.07, 0.26), TEX_OLIVE, UV_FULL, 0.72, 0.18, false)
	builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(0.14, 0.42, 0.0)), Vector3(0.20, 0.09, 0.22), TEX_OLIVE, UV_FULL, 0.72, 0.18, false)
	# Placa balística apoyada a la izquierda
	builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(-0.15, 0.36, 0.0)), Vector3(0.24, 0.045, 0.30), TEX_STEEL, UV_FULL, 0.50, 0.52, false)


## Estación táctica completa (tarima de madera + 3 cajas: munición, botiquín y blindaje).
## Se coloca automáticamente en HQs y banderas A..G (+0 Draw Calls dentro de TacticalObjectEngine).
static func build_supply_station(builder: Variant, base_t: Transform3D, params: Dictionary = {}) -> void:
	var has_col := bool(params.get("collision", true))
	# Tarima / pallet robusto de madera (2.4 × 1.15 m, altura 0.16 m)
	for sz: float in [-0.42, 0.0, 0.42]:
		builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, 0.05, sz)), Vector3(2.34, 0.10, 0.12), TEX_WOOD, UV_FULL, 0.88, 0.02, false)
	builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, 0.13, 0.0)), Vector3(2.40, 0.06, 1.14), TEX_WOOD, UV_FULL, 0.86, 0.02, has_col)

	# Mesa/cajón trasero elevado para visibilidad táctica desde lejos
	builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, 0.40, -0.22)), Vector3(2.16, 0.48, 0.58), TEX_OLIVE, UV_FULL, 0.82, 0.15, has_col)

	# 3 cajas claramente reconocibles por color (amarillo/oliva=munición, blanco/rojo=médico, azul/acero=blindaje)
	build_ammo_crate(builder, base_t * Transform3D(Basis(Vector3.UP, 0.08), Vector3(-0.68, 0.64, -0.20)), {"collision": false})
	build_medkit_crate(builder, base_t * Transform3D(Basis(Vector3.UP, -0.05), Vector3(0.02, 0.64, -0.18)), {"collision": false})
	build_armor_crate(builder, base_t * Transform3D(Basis(Vector3.UP, -0.10), Vector3(0.70, 0.64, -0.20)), {"collision": false})

	# Caja de munición extra apoyada en el frente de la tarima
	build_ammo_crate(builder, base_t * Transform3D(Basis(Vector3.UP, 0.16), Vector3(-0.54, 0.16, 0.30)), {"collision": false})

	# Señal vertical corta con baliza amarilla/blanca para ubicarla rápido en combate
	builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(-1.12, 0.96, -0.46)), Vector3(0.07, 1.72, 0.07), TEX_STEEL, UV_FULL, 0.55, 0.45, false)
	builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(-0.92, 1.66, -0.46)), Vector3(0.46, 0.24, 0.05), TEX_FLAGS, UV_YELLOW, 0.65, 0.05, false)
