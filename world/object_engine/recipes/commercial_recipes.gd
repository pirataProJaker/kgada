class_name CommercialRecipes
extends RefCounted

## Recetas Oficiales de Mobiliario Comercial para el Motor de Objetos (Play Sector X)
## Arquitectura: +0 Draw Calls (Vinculado 100% al Atlas Inteligente ObjectAtlas)

const ObjectAtlasScript = preload("res://world/object_engine/object_atlas.gd")
const AppliancesRecipesScript = preload("res://world/object_engine/recipes/appliances_recipes.gd")


# =========================================================================
# 1. ESTANTERÍA / GÓNDOLA MODULAR DE TIENDA OXXO (COMMERCIAL SHELF)
# =========================================================================
class CommercialShelfRecipe extends ObjectRecipeBase:
	const SHELF_LEVELS: Array[float] = [0.55, 0.95, 1.35, 1.70]

	static func get_shelf_tops(include_top: bool = false) -> Array[float]:
		var tops: Array[float] = [0.24, 0.57, 0.97, 1.37]
		if include_top:
			tops.append(1.72)
		return tops

	static func build(builder: Variant, base_t: Transform3D, params: Dictionary = {}) -> void:
		var modules: int = clampi(params.get("modules", 1), 1, 8)
		var double_sided: bool = bool(params.get("double_sided", false))
		var has_price_strips: bool = bool(params.get("has_price_strips", true))
		var texture_key: String = params.get("texture_key", "commercial_shelf")

		var module_w := 1.00
		var total_w := float(modules) * module_w
		var d: float = 0.86 if double_sided else 0.55
		var h := 1.80
		var back_z: float = 0.0 if double_sided else (-d * 0.5 + 0.02)

		# 1. Fondo ranurado panel pegboard
		var back_t := base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, h * 0.5, back_z))
		builder.add_smart_box(back_t, Vector3(total_w, h, 0.03), texture_key, "shelf_surface")

		# 2. Zócalo base inferior (doble cara o simple)
		var base_shelf_t := base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, 0.12, 0.0))
		builder.add_smart_box(base_shelf_t, Vector3(total_w, 0.24, d), texture_key, "shelf_surface", 0.55, 0.35, true)

		# 3. Postes estructurales verticales en cada unión de módulos
		var half_w := total_w * 0.5
		for m in range(modules + 1):
			var px := -half_w + float(m) * module_w
			var post_t := base_t * Transform3D(Basis.IDENTITY, Vector3(px, h * 0.5, back_z))
			builder.add_smart_box(post_t, Vector3(0.05, h, 0.05), texture_key, "upright_post", 0.50, 0.50, false)

		# 4. 4 Repisas horizontales intermedias + portaprecios rojos OTXO
		var tray_d: float = (d - 0.04) if double_sided else (d - 0.10)
		var tray_z: float = 0.0 if double_sided else -0.04
		for sy in SHELF_LEVELS:
			var shelf_t := base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, sy, tray_z))
			builder.add_smart_box(shelf_t, Vector3(total_w - 0.02, 0.04, tray_d), texture_key, "shelf_surface", 0.50, 0.40, false)
			if has_price_strips:
				var front_strip_z: float = tray_z + tray_d * 0.5 + 0.006
				builder.add_smart_box(
					base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, sy, front_strip_z)),
					Vector3(total_w - 0.02, 0.032, 0.010),
					"cookie_packs_atlas",
					"fresa_color",
					0.35,
					0.05,
					false
				)
				if double_sided:
					builder.add_smart_box(
						base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, sy, -front_strip_z)),
						Vector3(total_w - 0.02, 0.032, 0.010),
						"cookie_packs_atlas",
						"fresa_color",
						0.35,
						0.05,
						false
					)


# =========================================================================
# 2. VITRINA REFRIGERADA COMERCIAL (COMMERCIAL COOLER 1 Y 2 PUERTAS)
# =========================================================================
class CommercialCoolerRecipe extends ObjectRecipeBase:
	static func get_shelf_tops(h: float = 2.05) -> Array[float]:
		var canopy_h := 0.26
		var grille_h := 0.28
		var interior_h := h - canopy_h - grille_h
		var tops: Array[float] = []
		for s in range(1, 5):
			var sy := grille_h + float(s) * (interior_h / 5.0)
			tops.append(sy + 0.01)
		return tops

	static func build(builder: Variant, base_t: Transform3D, params: Dictionary = {}) -> void:
		var is_double: bool = params.get("is_double", false)
		var doors_open: bool = params.get("doors_open", false)
		var texture_key: String = params.get("texture_key", "commercial_cooler")
		var is_black: bool = params.get("is_black", false)
		var body_region: String = "black_enamel" if is_black else "white_enamel"

		var w: float = 1.80 if is_double else 1.00
		var d: float = 0.90
		var h: float = 2.05
		var t_wall: float = 0.05
		var canopy_h := 0.26
		var grille_h := 0.28

		# 1. Gabinete comercial esmaltado
		builder.add_smart_box(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, h - 0.025, 0.0)), Vector3(w, 0.05, d), texture_key, body_region)
		builder.add_smart_box(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, 0.025, 0.0)), Vector3(w, 0.05, d), texture_key, body_region)
		builder.add_smart_box(base_t * Transform3D(Basis.IDENTITY, Vector3(-w * 0.5 + t_wall * 0.5, h * 0.5, 0.0)), Vector3(t_wall, h, d), texture_key, body_region)
		builder.add_smart_box(base_t * Transform3D(Basis.IDENTITY, Vector3( w * 0.5 - t_wall * 0.5, h * 0.5, 0.0)), Vector3(t_wall, h, d), texture_key, body_region)
		builder.add_smart_box(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, h * 0.5, -d * 0.5 + 0.02)), Vector3(w - t_wall * 2.0, h - 0.10, 0.04), texture_key, body_region, 0.35, 0.05, false)

		# 2. Marquesina Luminosa Superior (Lightbox Canopy)
		var canopy_y := h - canopy_h * 0.5
		var canopy_z := d * 0.5 - 0.03
		if is_double:
			var logo_w := 0.90
			var wing_w := (w - logo_w) * 0.5
			# Sección central con logo
			builder.add_panel_box(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, canopy_y, canopy_z)), Vector3(logo_w, canopy_h, 0.06), texture_key, "canopy_logo", body_region)
			# Alas retroiluminadas
			builder.add_panel_box(base_t * Transform3D(Basis.IDENTITY, Vector3(-w * 0.5 + wing_w * 0.5, canopy_y, canopy_z)), Vector3(wing_w, canopy_h, 0.06), texture_key, "canopy_wings", body_region)
			builder.add_panel_box(base_t * Transform3D(Basis.IDENTITY, Vector3( w * 0.5 - wing_w * 0.5, canopy_y, canopy_z)), Vector3(wing_w, canopy_h, 0.06), texture_key, "canopy_wings", body_region)
		else:
			builder.add_panel_box(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, canopy_y, canopy_z)), Vector3(w - 0.02, canopy_h, 0.06), texture_key, "canopy_logo", body_region)

		# 3. Rejilla Inferior Louver con Termostato Digital
		var grille_y := grille_h * 0.5
		var grille_z := d * 0.5 - 0.03
		builder.add_panel_box(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, grille_y, grille_z)), Vector3(w - 0.02, grille_h, 0.06), texture_key, "stripes", body_region)

		# Display digital -2.4°C en la esquina inferior derecha
		var disp_w := 0.18
		var disp_h := 0.09
		var disp_x := w * 0.5 - t_wall - disp_w * 0.5 - 0.04
		var disp_y := grille_h * 0.55
		var disp_z := d * 0.5 + 0.012
		builder.add_smart_box(base_t * Transform3D(Basis.IDENTITY, Vector3(disp_x, disp_y, disp_z)), Vector3(disp_w, disp_h, 0.02), texture_key, "thermostat", 0.20, 0.05, false)

		# 4. Estantes Interiores de Alambre
		var shelf_count := 4
		var interior_h := h - canopy_h - grille_h
		for s in range(1, shelf_count + 1):
			var sy := grille_h + float(s) * (interior_h / float(shelf_count + 1))
			builder.add_smart_box(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, sy, -0.05)), Vector3(w - t_wall * 2.0 - 0.02, 0.02, d - 0.16), texture_key, "wire_shelf", 0.30, 0.80, true)

		# 5. Puertas de Cristal con Marco de Aluminio
		var door_count := 2 if is_double else 1
		var single_door_w := (w - t_wall * 2.0) / float(door_count) - 0.005
		var door_h := interior_h - 0.02
		var door_y := grille_h + interior_h * 0.5
		var door_z := d * 0.5 - 0.02

		for i in range(door_count):
			var pivot_x: float = (-w * 0.5 + t_wall) if i == 0 else (w * 0.5 - t_wall)
			var door_sign: float = 1.0 if i == 0 else -1.0

			if not doors_open:
				var closed_x := -w * 0.5 + t_wall + float(i) * single_door_w + single_door_w * 0.5
				var d_t := base_t * Transform3D(Basis.IDENTITY, Vector3(closed_x, door_y, door_z))
				# Marco exterior de aluminio
				builder.add_smart_box(d_t, Vector3(single_door_w, door_h, 0.035), texture_key, "aluminum_frame", 0.30, 0.85, true)
				# Vidrio interior transparente
				builder.add_smart_box(d_t, Vector3(single_door_w - 0.08, door_h - 0.08, 0.010), texture_key, "glass", 0.05, 0.10, false)
			else:
				var rot_open := Basis(Vector3.UP, deg_to_rad(95.0 * door_sign))
				var door_pivot := base_t * Transform3D(rot_open, Vector3(pivot_x, door_y, d * 0.5))
				var offset_t := Transform3D(Basis.IDENTITY, Vector3(single_door_w * 0.5 * door_sign, 0.0, 0.0))
				builder.add_smart_box(door_pivot * offset_t, Vector3(single_door_w, door_h, 0.035), texture_key, "aluminum_frame", 0.30, 0.85, true)
				builder.add_smart_box(door_pivot * offset_t, Vector3(single_door_w - 0.08, door_h - 0.08, 0.010), texture_key, "glass", 0.05, 0.10, false)


# =========================================================================
# 3. MOSTRADOR DE CAJAS OTXO + POS REGISTERS (CAJA 1 ACTIVA / CAJA 2 CERRADA)
# =========================================================================
class CommercialCounterRecipe extends ObjectRecipeBase:
	static func build(builder: Variant, base_t: Transform3D, params: Dictionary = {}) -> void:
		var c_len: float = clampf(float(params.get("width", 2.30)), 1.4, 3.4)
		var c_w: float = float(params.get("depth", 0.82))
		var c_h: float = 0.95

		# 1. Cuerpo principal antracita con colisión consolidada
		builder.add_smart_box(
			base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, c_h * 0.5, 0.0)),
			Vector3(c_len, c_h, c_w),
			"commercial_cooler",
			"black_enamel",
			0.62,
			0.05,
			true
		)

		# 2. Franja corporativa roja OTXO hacia clientes (+Z)
		builder.add_smart_box(
			base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, c_h * 0.62, c_w * 0.5 + 0.01)),
			Vector3(c_len + 0.02, 0.13, 0.02),
			"cookie_packs_atlas",
			"fresa_color",
			0.35,
			0.05,
			false
		)

		# 3. Encimera superior granito claro
		builder.add_smart_box(
			base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, c_h + 0.03, 0.0)),
			Vector3(c_len + 0.06, 0.06, c_w + 0.06),
			"marble",
			"default",
			0.35,
			0.04,
			true
		)

		# 4. Dos Cajas Registradoras POS encima (Caja 1 abierta verde, Caja 2 cerrada amarilla)
		var top_y := c_h + 0.06
		var reg_offsets := [-c_len * 0.24, c_len * 0.24]
		for i in range(2):
			var is_active := (i == 0)
			var rx: float = reg_offsets[i]
			var reg_t := base_t * Transform3D(Basis.IDENTITY, Vector3(rx, top_y, 0.0))

			# Base gaveta metálica
			builder.add_smart_box(
				reg_t * Transform3D(Basis.IDENTITY, Vector3(0.0, 0.04, 0.0)),
				Vector3(0.38, 0.08, 0.36),
				"metal",
				"default",
				0.45,
				0.40,
				false
			)
			# Poste del monitor
			builder.add_smart_cylinder(
				reg_t * Transform3D(Basis.IDENTITY, Vector3(0.0, 0.15, -0.05)),
				0.022,
				0.18,
				"metal",
				"default",
				0.35,
				0.65,
				false
			)
			# Monitor táctil (verde vitagom si activa, rojo krix si cerrada)
			builder.add_smart_box(
				reg_t * Transform3D(Basis(Vector3.RIGHT, deg_to_rad(-15.0)), Vector3(0.0, 0.28, -0.05)),
				Vector3(0.34, 0.24, 0.04),
				"candy_bags_atlas",
				"vitagom_color" if is_active else "krix_color",
				0.20,
				0.10,
				false
			)
			# Placa amarilla "CERRADA" en Caja 2
			if not is_active:
				builder.add_smart_box(
					reg_t * Transform3D(Basis.IDENTITY, Vector3(0.0, 0.42, 0.02)),
					Vector3(0.22, 0.10, 0.02),
					"candy_bags_atlas",
					"dulcitos_color",
					0.35,
					0.02,
					false
				)


# =========================================================================
# 4. EXHIBIDOR TRASERO DE CIGARROS (DETRÁS DE CAJAS)
# =========================================================================
class CommercialCigaretteRackRecipe extends ObjectRecipeBase:
	static func get_shelf_tops() -> Array[float]:
		return [0.72, 1.04, 1.36, 1.68]

	static func build(builder: Variant, base_t: Transform3D, params: Dictionary = {}) -> void:
		var rw: float = clampf(float(params.get("width", 2.10)), 1.2, 3.0)
		var rh: float = 1.90
		var rd: float = 0.24

		# Armazón metálico oscuro trasero
		builder.add_smart_box(
			base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, rh * 0.5, 0.0)),
			Vector3(rw, rh, rd - 0.06),
			"commercial_cooler",
			"black_enamel",
			0.55,
			0.20,
			true
		)
		# Encabezado rojo superior
		builder.add_smart_box(
			base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, rh - 0.10, 0.02)),
			Vector3(rw + 0.02, 0.18, rd),
			"cookie_packs_atlas",
			"fresa_color",
			0.35,
			0.05,
			false
		)
		# 4 bandejas frontales para cajetillas
		for sy in get_shelf_tops():
			builder.add_smart_box(
				base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, sy - 0.012, 0.03)),
				Vector3(rw - 0.08, 0.024, rd - 0.04),
				"commercial_shelf",
				"shelf_surface",
				0.45,
				0.50,
				false
			)


# =========================================================================
# 5. BARRA DE CAFÉ ANDATTI Y SNACKS CALIENTES
# =========================================================================
class CommercialCoffeeBarRecipe extends ObjectRecipeBase:
	static func build(builder: Variant, base_t: Transform3D, params: Dictionary = {}) -> void:
		var bar_len: float = clampf(float(params.get("width", 2.20)), 1.4, 3.0)
		var bar_d: float = float(params.get("depth", 0.65))
		var bar_h: float = 0.92

		# Base mueble madera oscura cafetería
		builder.add_smart_box(
			base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, bar_h * 0.5, 0.0)),
			Vector3(bar_len, bar_h, bar_d),
			"nogal_oscuro",
			"default",
			0.75,
			0.05,
			true
		)
		# Franja superior roja Andatti/OTXO
		builder.add_smart_box(
			base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, bar_h * 0.72, bar_d * 0.5 + 0.008)),
			Vector3(bar_len, 0.12, 0.016),
			"cookie_packs_atlas",
			"fresa_color",
			0.35,
			0.05,
			false
		)
		# Cubierta acero inoxidable
		builder.add_smart_box(
			base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, bar_h + 0.025, 0.0)),
			Vector3(bar_len + 0.04, 0.05, bar_d + 0.04),
			"metal",
			"default",
			0.25,
			0.82,
			true
		)

		var top_y := bar_h + 0.05
		# 2 Termos cafeteros metálicos
		for c in range(2):
			var cx := -bar_len * 0.25 + float(c) * 0.48
			builder.add_smart_cylinder(
				base_t * Transform3D(Basis.IDENTITY, Vector3(cx, top_y + 0.21, -0.05)),
				0.12,
				0.42,
				"metal",
				"default",
				0.22,
				0.85,
				false
			)
			builder.add_smart_cylinder(
				base_t * Transform3D(Basis.IDENTITY, Vector3(cx, top_y + 0.43, -0.05)),
				0.125,
				0.04,
				"commercial_cooler",
				"black_enamel",
				0.40,
				0.20,
				false
			)

		# Microondas comercial a un costado sobre la barra
		AppliancesRecipesScript.MicrowaveRecipe.build(
			builder,
			base_t * Transform3D(Basis.IDENTITY, Vector3(bar_len * 0.26, top_y, -0.02)),
			{"collision": false}
		)

