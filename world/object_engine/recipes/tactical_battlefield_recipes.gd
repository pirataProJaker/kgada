class_name TacticalBattlefieldRecipes
extends ObjectRecipeBase

## Paquete Oficial de Recetas Tácticas Paramétricas para Mapas Battlefield (Play Sector X)
## Arquitectura: 100% ObjectEngine (+0 Draw Calls adicionales vía MultiMeshInstance3D).
##
## Principio de diseño matemático:
##   Cada receta calcula automáticamente el número entero óptimo de tramos, pilares,
##   postes, diagonales y repeticiones UV (`round(largo / modulo_ideal)`) y los reparte
##   en PARTES EXACTAMENTE IGUALES. Así cualquier puente, muro, hangar, búnker o torre
##   se adapta de forma natural a cualquier medida sin estirarse ni dejar sobrantes.

const TEX_ASPHALT := "tactical_bridge_asphalt"
const TEX_CONCRETE := "tactical_concrete"
const TEX_STEEL := "tactical_steel"
const TEX_HAZARD_TOWER := "tactical_tower_hazard"
const TEX_CONT_RED := "tactical_container_red"
const TEX_CONT_BLUE := "tactical_container_blue"
const TEX_CONT_OLIVE := "tactical_container_olive"
const TEX_HESCO := "tactical_hesco"
const TEX_SHEET_METAL := "tactical_sheet_metal"
const TEX_RADOME := "tactical_radome"
const TEX_FLAGS := "tactical_flags"
const TEX_HELIPAD := "tactical_helipad"

const UV_FLAG_ALPHA := Rect2(0.02, 0.02, 0.46, 0.46)
const UV_FLAG_BRAVO := Rect2(0.52, 0.02, 0.46, 0.46)
const UV_FLAG_NEUTRAL := Rect2(0.02, 0.52, 0.46, 0.46)
const UV_FLAG_HAZARD := Rect2(0.52, 0.52, 0.46, 0.46)


static func build(builder: Variant, base_transform: Transform3D, params: Dictionary = {}) -> void:
	var kind := str(params.get("kind", "container")).to_lower()
	match kind:
		"bridge":
			build_bridge(builder, base_transform, params)
		"container", "shipping_container":
			build_shipping_container(builder, base_transform, params)
		"barrier_line":
			build_barrier_line(builder, base_transform, params)
		"jersey":
			build_jersey_barrier(builder, base_transform, params)
		"hesco":
			build_hesco_block(builder, base_transform, params)
		"watchtower":
			build_watchtower(builder, base_transform, params)
		"radio_tower":
			build_radio_tower(builder, base_transform, params)
		"radar_station":
			build_radar_station(builder, base_transform, params)
		"hangar", "warehouse":
			build_hangar(builder, base_transform, params)
		"bunker":
			build_bunker(builder, base_transform, params)
		"flag", "capture_flag":
			build_capture_flag(builder, base_transform, params)
		"helipad":
			build_helipad(builder, base_transform, params)


# =============================================================================
# 1. PUENTE MODULAR AUTO-ADAPTABLE ("truss" | "bailey" | "girder")
#    Eje local Z = largo (-L/2 .. +L/2), X = ancho (-W/2 .. +W/2), Y = 0 superficie vial.
# =============================================================================
static func build_bridge(builder: Variant, base_t: Transform3D, params: Dictionary = {}) -> void:
	var length := maxf(float(params.get("length", 48.0)), 8.0)
	var width := maxf(float(params.get("width", 11.0)), 4.0)
	var deck_h := maxf(float(params.get("deck_thickness", 0.65)), 0.30)
	var pier_depth := maxf(float(params.get("pier_depth", 11.5)), 2.0)
	var style := str(params.get("style", "truss")).to_lower()
	var has_col := bool(params.get("collision", true))
	var ramp_len := maxf(float(params.get("ramp_length", 0.0)), 0.0)
	var ramp_drop := float(params.get("ramp_drop", 0.0))

	var half_l := length * 0.5
	var curb_w := clampf(width * 0.085, 0.55, 1.05)
	var road_w := maxf(width - curb_w * 2.0, 2.5)
	var curb_h := 0.34
	var half_w := width * 0.5
	var side_x := half_w - curb_w * 0.5

	# Subdivisión matemática exacta en tramos iguales (bays)
	var target_bay := 7.2 if style == "truss" else (4.6 if style == "bailey" else 5.5)
	target_bay = maxf(float(params.get("max_bay_length", target_bay)), 2.5)
	var bay_count := maxi(2, int(round(length / target_bay)))
	if style == "truss" and bay_count % 2 != 0:
		bay_count += 1 # simetría perfecta izquierda-derecha en diagonales Pratt
	var bay_len := length / float(bay_count)

	# 1) Tablero vial asfaltado + base estructural de concreto (1 sola colisión limpia para rodar/caminar)
	var asphalt_v := maxf(1.0, round(length / 8.0))
	builder.add_box(
		base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, -0.06, 0.0)),
		Vector3(road_w, 0.12, length),
		TEX_ASPHALT,
		Rect2(0.0, 0.0, 1.0, asphalt_v),
		0.88,
		0.02,
		false
	)
	builder.add_box(
		base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, -deck_h * 0.5 - 0.04, 0.0)),
		Vector3(width, deck_h, length),
		TEX_CONCRETE,
		Rect2(0.0, 0.0, maxf(1.0, round(width / 4.0)), maxf(1.0, round(length / 4.0))),
		0.86,
		0.04,
		has_col
	)

	# Vigas longitudinales inferiores de acero (I-beams repartidas en partes iguales en X)
	var stringer_count := maxi(2, int(round(width / 3.4)))
	for si in stringer_count:
		var frac := (float(si) / float(stringer_count - 1)) - 0.5
		var sx := frac * (width - 1.2)
		builder.add_box(
			base_t * Transform3D(Basis.IDENTITY, Vector3(sx, -deck_h - 0.28, 0.0)),
			Vector3(0.36, 0.52, length - 0.4),
			TEX_STEEL,
			Rect2(0.0, 0.0, 1.0, maxf(1.0, round(length / 4.0))),
			0.55,
			0.55,
			false
		)

	# 2) Banquetas / guarniciones laterales de concreto (con colisión de contención)
	for side: float in [-1.0, 1.0]:
		builder.add_box(
			base_t * Transform3D(Basis.IDENTITY, Vector3(side * side_x, curb_h * 0.5, 0.0)),
			Vector3(curb_w, curb_h, length),
			TEX_CONCRETE,
			Rect2(0.0, 0.0, 1.0, maxf(1.0, round(length / 4.0))),
			0.85,
			0.03,
			has_col
		)

	# 3) Estribos masivos de concreto en ambos extremos (anclados en las orillas del río)
	var abut_len := clampf(length * 0.08, 2.4, 4.2)
	var abut_h := minf(pier_depth, 7.5)
	for end_s: float in [-1.0, 1.0]:
		var az := end_s * (half_l - abut_len * 0.25)
		builder.add_box(
			base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, -deck_h - abut_h * 0.5, az)),
			Vector3(width + 1.4, abut_h, abut_len),
			TEX_CONCRETE,
			Rect2(0.0, 0.0, maxf(1.0, round(width / 3.0)), maxf(1.0, round(abut_h / 3.0))),
			0.90,
			0.02,
			has_col
		)
		# Muros aleros laterales de entrada
		for side: float in [-1.0, 1.0]:
			builder.add_box(
				base_t * Transform3D(Basis.IDENTITY, Vector3(side * (half_w + 0.35), 0.55, end_s * (half_l - 0.6))),
				Vector3(0.70, 1.15, 1.6),
				TEX_CONCRETE,
				Rect2(0.0, 0.0, 1.0, 1.0),
				0.88,
				0.02,
				has_col
			)

	# 4) Pilares intermedios repartidos exactamente en partes iguales
	var max_pier_span := maxf(float(params.get("max_pier_span", 22.0 if style == "truss" else 16.0)), 8.0)
	var pier_spans := maxi(1, int(round(length / max_pier_span)))
	for pi in range(1, pier_spans):
		var pz := -half_l + (float(pi) / float(pier_spans)) * length
		# Cabezal transversal de concreto bajo las vigas
		builder.add_box(
			base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, -deck_h - 0.85, pz)),
			Vector3(width + 0.6, 0.85, 1.55),
			TEX_CONCRETE,
			Rect2(0.0, 0.0, maxf(1.0, round(width / 3.0)), 1.0),
			0.88,
			0.02,
			false
		)
		# Columnas dobles (o triples si el puente es muy ancho)
		var col_count := 3 if width >= 14.0 else 2
		var col_h := maxf(pier_depth - 1.2, 1.5)
		for ci in col_count:
			var cf := (float(ci) / float(col_count - 1)) - 0.5
			var cx := cf * (width - 2.6)
			builder.add_cylinder(
				base_t * Transform3D(Basis.IDENTITY, Vector3(cx, -deck_h - 1.2 - col_h * 0.5, pz)),
				0.68,
				col_h,
				TEX_CONCRETE,
				Rect2(0.0, 0.0, 1.0, maxf(1.0, round(col_h / 3.0))),
				0.90,
				0.02,
				has_col
			)
		# Zapata sumergida consolidada
		builder.add_box(
			base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, -deck_h - pier_depth + 0.45, pz)),
			Vector3(width + 1.0, 0.90, 2.3),
			TEX_CONCRETE,
			Rect2(0.0, 0.0, 3.0, 1.0),
			0.92,
			0.02,
			false
		)

	# 5) Superestructura por estilo (tramos 100% iguales!)
	if style == "truss":
		var truss_h := clampf(float(params.get("truss_height", 5.8)), 4.2, 8.0)
		var chord_t := 0.34
		var rail_x := half_w - 0.24
		var half_bays := bay_count / 2

		for side: float in [-1.0, 1.0]:
			var sx := side * rail_x
			# Cordón inferior y barandal de protección de infantería/vehículos
			builder.add_box(
				base_t * Transform3D(Basis.IDENTITY, Vector3(sx, curb_h + 0.16, 0.0)),
				Vector3(chord_t, chord_t, length),
				TEX_STEEL,
				Rect2(0.0, 0.0, 1.0, float(bay_count)),
				0.52,
				0.60,
				false
			)
			builder.add_box(
				base_t * Transform3D(Basis.IDENTITY, Vector3(sx, 1.08, 0.0)),
				Vector3(0.22, 0.32, length),
				TEX_STEEL,
				Rect2(0.0, 0.0, 1.0, float(bay_count)),
				0.55,
				0.55,
				has_col
			)
			# Cordón superior (de primer poste interior a último poste interior para portal biselado)
			var top_len := maxf(length - bay_len * 2.0, bay_len)
			builder.add_box(
				base_t * Transform3D(Basis.IDENTITY, Vector3(sx, truss_h, 0.0)),
				Vector3(chord_t, chord_t, top_len),
				TEX_STEEL,
				Rect2(0.0, 0.0, 1.0, maxf(1.0, float(bay_count - 2))),
				0.50,
				0.62,
				false
			)
			# Postes verticales y diagonales Pratt simétricas
			for bi in range(bay_count):
				var z0 := -half_l + float(bi) * bay_len
				var z1 := z0 + bay_len
				if bi == 0:
					# Portal inclinado de entrada
					_add_beam_between(builder, base_t, Vector3(sx, curb_h, z0), Vector3(sx, truss_h, z1), 0.34, 0.34, TEX_STEEL, 0.50, 0.62, has_col)
					_add_beam_between(builder, base_t, Vector3(sx, curb_h, z1), Vector3(sx, truss_h, z1), 0.28, 0.28, TEX_STEEL, 0.52, 0.60, has_col)
				elif bi == bay_count - 1:
					# Portal inclinado de salida
					_add_beam_between(builder, base_t, Vector3(sx, truss_h, z0), Vector3(sx, curb_h, z1), 0.34, 0.34, TEX_STEEL, 0.50, 0.62, has_col)
				else:
					_add_beam_between(builder, base_t, Vector3(sx, curb_h, z1), Vector3(sx, truss_h, z1), 0.26, 0.26, TEX_STEEL, 0.52, 0.60, has_col)
					if bi < half_bays:
						_add_beam_between(builder, base_t, Vector3(sx, truss_h, z0), Vector3(sx, curb_h, z1), 0.20, 0.20, TEX_STEEL, 0.55, 0.58, has_col)
					else:
						_add_beam_between(builder, base_t, Vector3(sx, curb_h, z0), Vector3(sx, truss_h, z1), 0.20, 0.20, TEX_STEEL, 0.55, 0.58, has_col)

		# Vigas transversales superiores y arriostramiento de techo
		for bi in range(1, bay_count):
			var z := -half_l + float(bi) * bay_len
			builder.add_box(
				base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, truss_h, z)),
				Vector3(rail_x * 2.0, 0.28, 0.28),
				TEX_STEEL,
				Rect2(0.0, 0.0, 3.0, 1.0),
				0.52,
				0.60,
				false
			)
			if bi < bay_count - 1:
				var zn := z + bay_len
				_add_beam_between(builder, base_t, Vector3(-rail_x, truss_h, z), Vector3(rail_x, truss_h, zn), 0.14, 0.14, TEX_STEEL, 0.55, 0.58, false)
				_add_beam_between(builder, base_t, Vector3(rail_x, truss_h, z), Vector3(-rail_x, truss_h, zn), 0.14, 0.14, TEX_STEEL, 0.55, 0.58, false)

	elif style == "bailey":
		# Puente táctico militar con celosía lateral de 1.75 m (cobertura lateral sin techo)
		var wall_h := 1.75
		var rail_x := half_w - 0.22
		for side: float in [-1.0, 1.0]:
			var sx := side * rail_x
			builder.add_box(
				base_t * Transform3D(Basis.IDENTITY, Vector3(sx, wall_h, 0.0)),
				Vector3(0.26, 0.22, length),
				TEX_STEEL,
				Rect2(0.0, 0.0, 1.0, float(bay_count)),
				0.55,
				0.58,
				false
			)
			# Colisión lateral continua a altura de cintura/pecho
			builder.add_box(
				base_t * Transform3D(Basis.IDENTITY, Vector3(sx, curb_h + 0.55, 0.0)),
				Vector3(0.24, 0.90, length),
				TEX_STEEL,
				Rect2(0.0, 0.0, 1.0, float(bay_count)),
				0.60,
				0.50,
				has_col
			)
			for bi in range(bay_count + 1):
				var z := -half_l + float(bi) * bay_len
				_add_beam_between(builder, base_t, Vector3(sx, curb_h, z), Vector3(sx, wall_h, z), 0.20, 0.20, TEX_STEEL, 0.55, 0.58, has_col)
				if bi < bay_count:
					var zn := z + bay_len
					_add_beam_between(builder, base_t, Vector3(sx, curb_h, z), Vector3(sx, wall_h, zn), 0.14, 0.14, TEX_STEEL, 0.58, 0.55, has_col)
					_add_beam_between(builder, base_t, Vector3(sx, wall_h, z), Vector3(sx, curb_h, zn), 0.14, 0.14, TEX_STEEL, 0.58, 0.55, has_col)
	else:
		# Estilo "girder": parapeto de concreto + barandal metálico bajo con postes equidistantes
		var rail_x := half_w - 0.22
		for side: float in [-1.0, 1.0]:
			var sx := side * rail_x
			builder.add_box(
				base_t * Transform3D(Basis.IDENTITY, Vector3(sx, curb_h + 0.36, 0.0)),
				Vector3(0.32, 0.72, length),
				TEX_CONCRETE,
				Rect2(0.0, 0.0, 1.0, maxf(1.0, round(length / 4.0))),
				0.86,
				0.03,
				has_col
			)
			builder.add_box(
				base_t * Transform3D(Basis.IDENTITY, Vector3(sx, curb_h + 0.96, 0.0)),
				Vector3(0.14, 0.12, length),
				TEX_STEEL,
				Rect2(0.0, 0.0, 1.0, float(bay_count)),
				0.55,
				0.58,
				false
			)
			for bi in range(bay_count + 1):
				var z := -half_l + float(bi) * bay_len
				builder.add_box(
					base_t * Transform3D(Basis.IDENTITY, Vector3(sx, curb_h + 0.84, z)),
					Vector3(0.14, 0.28, 0.14),
					TEX_STEEL,
					Rect2(0.0, 0.0, 1.0, 1.0),
					0.55,
					0.58,
					false
				)

	# 6) Rampas de transición opcionales en ambos extremos
	if ramp_len > 0.5 and absf(ramp_drop) > 0.05:
		var ang := atan2(ramp_drop, ramp_len)
		var hyp := sqrt(ramp_len * ramp_len + ramp_drop * ramp_drop)
		for end_s: float in [-1.0, 1.0]:
			var mid_z := end_s * (half_l + ramp_len * 0.5 - 0.15)
			var mid_y := -ramp_drop * 0.5 - deck_h * 0.45
			var rb := Basis(Vector3.RIGHT, end_s * ang)
			builder.add_box(
				base_t * Transform3D(rb, Vector3(0.0, mid_y, mid_z)),
				Vector3(road_w + 0.8, deck_h * 0.9, hyp),
				TEX_ASPHALT,
				Rect2(0.0, 0.0, 1.0, maxf(1.0, round(hyp / 6.0))),
				0.88,
				0.02,
				has_col
			)


# =============================================================================
# 2. BARRERA JERSEY, BLOQUE HESCO Y LÍNEA AUTO-REPARTIDA
# =============================================================================
static func build_jersey_barrier(builder: Variant, base_t: Transform3D, params: Dictionary = {}) -> void:
	var length := maxf(float(params.get("length", 2.8)), 0.8)
	var height := maxf(float(params.get("height", 1.05)), 0.5)
	var base_w := maxf(float(params.get("width", 0.68)), 0.35)
	var has_col := bool(params.get("collision", true))
	var uv_u := maxf(1.0, round(length / 2.2))

	# Base ancha -> cuerpo inclinado -> cresta estrecha (perfil clásico Jersey sin z-fighting)
	builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, height * 0.16, 0.0)), Vector3(base_w, height * 0.32, length), TEX_CONCRETE, Rect2(0, 0, uv_u, 1), 0.90, 0.02, has_col)
	builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, height * 0.46, 0.0)), Vector3(base_w * 0.68, height * 0.30, length), TEX_CONCRETE, Rect2(0, 0, uv_u, 1), 0.88, 0.02, has_col)
	builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, height * 0.80, 0.0)), Vector3(base_w * 0.38, height * 0.40, length), TEX_CONCRETE, Rect2(0, 0, uv_u, 1), 0.86, 0.02, has_col)


static func build_hesco_block(builder: Variant, base_t: Transform3D, params: Dictionary = {}) -> void:
	var w := maxf(float(params.get("width", 1.25)), 0.6)
	var h := maxf(float(params.get("height", 1.45)), 0.6)
	var d := maxf(float(params.get("length", 1.25)), 0.6)
	var has_col := bool(params.get("collision", true))

	builder.add_box(
		base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, h * 0.5, 0.0)),
		Vector3(w, h, d),
		TEX_HESCO,
		Rect2(0.0, 0.0, maxf(1.0, round(d / 1.2)), maxf(1.0, round(h / 1.2))),
		0.92,
		0.08,
		has_col
	)
	# Tapa de arena ligeramente abultada arriba
	builder.add_box(
		base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, h + 0.04, 0.0)),
		Vector3(w * 0.90, 0.08, d * 0.90),
		TEX_HESCO,
		Rect2(0.1, 0.1, 0.8, 0.8),
		0.96,
		0.0,
		false
	)


static func build_barrier_line(builder: Variant, base_t: Transform3D, params: Dictionary = {}) -> void:
	var length := maxf(float(params.get("length", 16.0)), 1.5)
	var style := str(params.get("style", "hesco")).to_lower() # "hesco" | "jersey"
	var gap := maxf(float(params.get("gap", 0.06 if style == "hesco" else 0.14)), 0.0)
	var skip_center := bool(params.get("doorway_gap", false))
	var has_col := bool(params.get("collision", true))

	var unit_ideal := 1.45 if style == "hesco" else 3.0
	var count := maxi(1, int(round(length / (unit_ideal + gap))))
	var actual_unit := (length - float(count - 1) * gap) / float(count)
	var start_z := -length * 0.5 + actual_unit * 0.5
	var height := float(params.get("height", 1.45 if style == "hesco" else 1.05))
	var width := float(params.get("width", 1.25 if style == "hesco" else 0.68))
	var mid_idx := count / 2

	for i in count:
		if skip_center and count >= 4 and (i == mid_idx or (count % 2 == 0 and i == mid_idx - 1)):
			continue
		var z := start_z + float(i) * (actual_unit + gap)
		var ut := base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, 0.0, z))
		if style == "jersey":
			build_jersey_barrier(builder, ut, {"length": actual_unit, "height": height, "width": width, "collision": has_col})
		else:
			build_hesco_block(builder, ut, {"length": actual_unit, "height": height, "width": width, "collision": has_col})


# =============================================================================
# 3. CONTENEDOR MARÍTIMO PARAMÉTRICO (20ft / 40ft / hueco transitable)
# =============================================================================
static func build_shipping_container(builder: Variant, base_t: Transform3D, params: Dictionary = {}) -> void:
	var length := maxf(float(params.get("length", 6.1)), 2.5)
	var width := maxf(float(params.get("width", 2.45)), 1.8)
	var height := maxf(float(params.get("height", 2.60)), 2.0)
	var open_ends := bool(params.get("open_ends", false))
	var has_col := bool(params.get("collision", true))
	var color_name := str(params.get("color", "olive")).to_lower()
	var tex := TEX_CONT_OLIVE
	if color_name == "red":
		tex = TEX_CONT_RED
	elif color_name == "blue":
		tex = TEX_CONT_BLUE

	var len_tiles := maxf(1.0, round(length / 3.0))
	var wt := 0.12

	if open_ends:
		# Hueco transitable (piso, techo, 2 paredes laterales + puertas abiertas)
		builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, 0.09, 0.0)), Vector3(width, 0.18, length), TEX_STEEL, Rect2(0, 0, 1, len_tiles), 0.78, 0.35, has_col)
		builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, height - 0.08, 0.0)), Vector3(width, 0.16, length), tex, Rect2(0, 0, 1, len_tiles), 0.72, 0.30, has_col)
		for side: float in [-1.0, 1.0]:
			builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(side * (width * 0.5 - wt * 0.5), height * 0.5, 0.0)), Vector3(wt, height - 0.24, length), tex, Rect2(0, 0, len_tiles, 1), 0.70, 0.30, has_col)
			# Puertas abiertas a 125° en ambos extremos
			for end_s: float in [-1.0, 1.0]:
				var door_w := width * 0.46
				var hinge := Vector3(side * (width * 0.5 - 0.06), height * 0.5, end_s * (length * 0.5))
				var ang := side * end_s * deg_to_rad(132.0)
				var dt := base_t * Transform3D(Basis.IDENTITY, hinge) * Transform3D(Basis(Vector3.UP, ang), Vector3(-side * door_w * 0.5, 0.0, 0.0))
				builder.add_box(dt, Vector3(door_w, height - 0.26, 0.08), tex, Rect2(0, 0, 1, 1), 0.72, 0.32, false)
	else:
		builder.add_box(
			base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, height * 0.5, 0.0)),
			Vector3(width - 0.06, height - 0.06, length - 0.06),
			tex,
			Rect2(0.0, 0.0, len_tiles, 1.0),
			0.72,
			0.28,
			has_col
		)

	# Postes y rieles de acero perimetrales (esquineros ISO)
	var rail := 0.16
	for sx: float in [-1.0, 1.0]:
		for sz: float in [-1.0, 1.0]:
			builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(sx * (width * 0.5 - rail * 0.5), height * 0.5, sz * (length * 0.5 - rail * 0.5))), Vector3(rail, height, rail), TEX_STEEL, Rect2(0, 0, 1, 2), 0.55, 0.55, false)
		for sy in [rail * 0.5, height - rail * 0.5]:
			builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(sx * (width * 0.5 - rail * 0.5), sy, 0.0)), Vector3(rail, rail, length), TEX_STEEL, Rect2(0, 0, 1, len_tiles), 0.55, 0.55, false)


# =============================================================================
# 4. TORRE DE VIGILANCIA MILITAR PARAMÉTRICA (tramos X-braced equidistantes)
# =============================================================================
static func build_watchtower(builder: Variant, base_t: Transform3D, params: Dictionary = {}) -> void:
	var deck_h := maxf(float(params.get("height", 7.8)), 3.2)
	var size := maxf(float(params.get("platform_size", 3.6)), 2.4)
	var has_roof := bool(params.get("has_roof", true))
	var has_col := bool(params.get("collision", true))

	var hs := size * 0.5 - 0.15
	var tiers := maxi(1, int(round(deck_h / 2.6)))
	var tier_h := deck_h / float(tiers)

	# 4 columnas + zapatas de concreto
	for sx: float in [-1.0, 1.0]:
		for sz: float in [-1.0, 1.0]:
			builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(sx * hs, 0.25, sz * hs)), Vector3(0.55, 0.5, 0.55), TEX_CONCRETE, Rect2(0, 0, 1, 1), 0.9, 0.02, false)
			builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(sx * hs, deck_h * 0.5, sz * hs)), Vector3(0.22, deck_h, 0.22), TEX_STEEL, Rect2(0, 0, 1, float(tiers)), 0.55, 0.58, has_col)

	# Niveles equidistantes con cruces de San Andrés en las 4 caras
	for ti in tiers:
		var y0 := float(ti) * tier_h
		var y1 := y0 + tier_h
		for s: float in [-1.0, 1.0]:
			_add_beam_between(builder, base_t, Vector3(-hs, y1, s * hs), Vector3(hs, y1, s * hs), 0.14, 0.14, TEX_STEEL, 0.55, 0.58, has_col)
			_add_beam_between(builder, base_t, Vector3(s * hs, y1, -hs), Vector3(s * hs, y1, hs), 0.14, 0.14, TEX_STEEL, 0.55, 0.58, has_col)
			_add_beam_between(builder, base_t, Vector3(-hs, y0, s * hs), Vector3(hs, y1, s * hs), 0.09, 0.09, TEX_STEEL, 0.58, 0.55, has_col)
			_add_beam_between(builder, base_t, Vector3(hs, y0, s * hs), Vector3(-hs, y1, s * hs), 0.09, 0.09, TEX_STEEL, 0.58, 0.55, has_col)
			_add_beam_between(builder, base_t, Vector3(s * hs, y0, -hs), Vector3(s * hs, y1, hs), 0.09, 0.09, TEX_STEEL, 0.58, 0.55, has_col)
			_add_beam_between(builder, base_t, Vector3(s * hs, y0, hs), Vector3(s * hs, y1, -hs), 0.09, 0.09, TEX_STEEL, 0.58, 0.55, has_col)

	# Plataforma superior + parapeto balístico a altura de pecho
	builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, deck_h + 0.12, 0.0)), Vector3(size + 0.5, 0.24, size + 0.5), TEX_CONCRETE, Rect2(0, 0, 2, 2), 0.85, 0.05, has_col)
	var ph := 1.15
	var py := deck_h + 0.24 + ph * 0.5
	var pw := size + 0.42
	builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, py, -pw * 0.5)), Vector3(pw, ph, 0.16), TEX_SHEET_METAL, Rect2(0, 0, 2, 1), 0.70, 0.35, has_col)
	# Parapeto +Z con vano central de 1.2 m para poder subir desde la escalera de mano
	var gap_ph := 1.2
	var seg_pw := (pw - gap_ph) * 0.5
	for gs: float in [-1.0, 1.0]:
		builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(gs * (gap_ph * 0.5 + seg_pw * 0.5), py, pw * 0.5)), Vector3(seg_pw, ph, 0.16), TEX_SHEET_METAL, Rect2(0, 0, maxf(1.0, round(seg_pw / 1.8)), 1), 0.70, 0.35, has_col)
	builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(-pw * 0.5, py, 0.0)), Vector3(0.16, ph, pw), TEX_SHEET_METAL, Rect2(0, 0, 2, 1), 0.70, 0.35, has_col)
	builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(pw * 0.5, py, 0.0)), Vector3(0.16, ph, pw), TEX_SHEET_METAL, Rect2(0, 0, 2, 1), 0.70, 0.35, has_col)

	# Escalera vertical con peldaños equidistantes
	var lx := 0.0
	var lz := hs + 0.62
	for side in [-0.26, 0.26]:
		builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(lx + side, deck_h * 0.5, lz)), Vector3(0.06, deck_h + 0.4, 0.06), TEX_STEEL, Rect2(0, 0, 1, 4), 0.5, 0.6, false)
	var rungs := maxi(4, int(round(deck_h / 0.42)))
	LadderRegistry.add(base_t, Vector3(lx, (deck_h + 0.20) * 0.5, lz + 0.23), Vector3(0.95, deck_h + 0.20, 0.95))
	for ri in range(1, rungs):
		var ry := (float(ri) / float(rungs)) * deck_h
		builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(lx, ry, lz)), Vector3(0.52, 0.04, 0.04), TEX_STEEL, Rect2(0, 0, 1, 1), 0.5, 0.6, false)

	if has_roof:
		var cabin_h := 2.45
		for sx: float in [-1.0, 1.0]:
			for sz: float in [-1.0, 1.0]:
				builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(sx * (pw * 0.48), deck_h + 0.24 + cabin_h * 0.5, sz * (pw * 0.48))), Vector3(0.14, cabin_h, 0.14), TEX_STEEL, Rect2(0, 0, 1, 1), 0.55, 0.58, false)
		builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, deck_h + 0.24 + cabin_h + 0.10, 0.0)), Vector3(size + 1.2, 0.18, size + 1.2), TEX_SHEET_METAL, Rect2(0, 0, 2, 2), 0.68, 0.38, false)


# =============================================================================
# 5. ANTENA / TORRE DE COMUNICACIONES (Landmark estilo Caspian Border)
# =============================================================================
static func build_radio_tower(builder: Variant, base_t: Transform3D, params: Dictionary = {}) -> void:
	var height := maxf(float(params.get("height", 56.0)), 16.0)
	var base_w := maxf(float(params.get("base_width", 10.0)), 3.0)
	var top_w := maxf(float(params.get("top_width", 1.8)), 0.8)
	var has_col := bool(params.get("collision", true))

	var tiers := maxi(4, int(round(height / 5.8)))
	var tier_h := height / float(tiers)

	# 4 bases de anclaje de concreto masivas
	var bh := base_w * 0.5
	for sx: float in [-1.0, 1.0]:
		for sz: float in [-1.0, 1.0]:
			builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(sx * bh, 0.65, sz * bh)), Vector3(2.2, 1.3, 2.2), TEX_CONCRETE, Rect2(0, 0, 1, 1), 0.90, 0.02, has_col)

	for ti in tiers:
		var u0 := float(ti) / float(tiers)
		var u1 := float(ti + 1) / float(tiers)
		var y0 := float(ti) * tier_h
		var y1 := y0 + tier_h
		var hw0 := lerpf(base_w, top_w, pow(u0, 0.82)) * 0.5
		var hw1 := lerpf(base_w, top_w, pow(u1, 0.82)) * 0.5
		var leg_t := lerpf(0.46, 0.22, u0)
		var brace_t := lerpf(0.20, 0.11, u0)
		# Alternancia visual rojo/blanco de aviación por cada tramo
		var uv_band := Rect2(0.0, 0.02, 1.0, 0.44) if (ti % 2 == 0) else Rect2(0.0, 0.54, 1.0, 0.44)

		# 4 patas inclinadas exactas de nodo a nodo
		for sx: float in [-1.0, 1.0]:
			for sz: float in [-1.0, 1.0]:
				_add_beam_between(builder, base_t, Vector3(sx * hw0, y0, sz * hw0), Vector3(sx * hw1, y1, sz * hw1), leg_t, leg_t, TEX_HAZARD_TOWER, 0.55, 0.45, has_col, uv_band)

		# Travesaños horizontales y diagonales en X en las 4 caras
		for s: float in [-1.0, 1.0]:
			_add_beam_between(builder, base_t, Vector3(-hw1, y1, s * hw1), Vector3(hw1, y1, s * hw1), brace_t * 1.2, brace_t * 1.2, TEX_HAZARD_TOWER, 0.55, 0.45, has_col, uv_band)
			_add_beam_between(builder, base_t, Vector3(s * hw1, y1, -hw1), Vector3(s * hw1, y1, hw1), brace_t * 1.2, brace_t * 1.2, TEX_HAZARD_TOWER, 0.55, 0.45, has_col, uv_band)
			_add_beam_between(builder, base_t, Vector3(-hw0, y0, s * hw0), Vector3(hw1, y1, s * hw1), brace_t, brace_t, TEX_HAZARD_TOWER, 0.55, 0.45, has_col, uv_band)
			_add_beam_between(builder, base_t, Vector3(hw0, y0, s * hw0), Vector3(-hw1, y1, s * hw1), brace_t, brace_t, TEX_HAZARD_TOWER, 0.55, 0.45, has_col, uv_band)
			_add_beam_between(builder, base_t, Vector3(s * hw0, y0, -hw0), Vector3(s * hw1, y1, hw1), brace_t, brace_t, TEX_HAZARD_TOWER, 0.55, 0.45, has_col, uv_band)
			_add_beam_between(builder, base_t, Vector3(s * hw0, y0, hw0), Vector3(s * hw1, y1, -hw1), brace_t, brace_t, TEX_HAZARD_TOWER, 0.55, 0.45, has_col, uv_band)

		# Plataforma de mantenimiento a ~60% de altura y antenas parabólicas de microondas
		if ti == int(tiers * 0.6):
			var pw := hw1 * 2.0 + 2.4
			builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, y1, 0.0)), Vector3(pw, 0.28, pw), TEX_STEEL, Rect2(0, 0, 2, 2), 0.55, 0.55, false)
			for dir_s: float in [-1.0, 1.0]:
				var dish_t := base_t * Transform3D(Basis(Vector3.FORWARD, dir_s * PI * 0.5), Vector3(dir_s * (hw1 + 1.0), y1 + 1.6, 0.0))
				builder.add_cylinder(dish_t, 1.45, 0.42, TEX_RADOME, Rect2(0, 0, 1, 1), 0.45, 0.15, false)

	# Plataforma cimera + mástil pararrayos + baliza roja
	builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, height + 0.15, 0.0)), Vector3(top_w + 1.8, 0.30, top_w + 1.8), TEX_STEEL, Rect2(0, 0, 1, 1), 0.55, 0.58, false)
	var spire_h := height * 0.22
	builder.add_cylinder(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, height + spire_h * 0.5, 0.0)), 0.18, spire_h, TEX_HAZARD_TOWER, Rect2(0, 0, 1, 3), 0.50, 0.50, false)
	builder.add_sphere(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, height + spire_h + 0.35, 0.0)), 0.52, TEX_FLAGS, UV_FLAG_BRAVO, 0.3, 0.1, false)


# =============================================================================
# 6. ESTACIÓN / DOMO DE RADAR GEODÉSICO (Landmark Acantilado G)
# =============================================================================
static func build_radar_station(builder: Variant, base_t: Transform3D, params: Dictionary = {}) -> void:
	var base_sz := maxf(float(params.get("base_size", 11.5)), 6.0)
	var ped_h := maxf(float(params.get("tower_height", 10.5)), 4.0)
	var dome_r := maxf(float(params.get("dome_radius", 6.4)), 2.5)
	var has_col := bool(params.get("collision", true))

	# Zócalo búnker de concreto + contrafuertes equidistantes
	builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, ped_h * 0.28, 0.0)), Vector3(base_sz, ped_h * 0.56, base_sz), TEX_CONCRETE, Rect2(0, 0, 3, 2), 0.88, 0.03, has_col)
	builder.add_cylinder(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, ped_h * 0.72, 0.0)), base_sz * 0.42, ped_h * 0.56, TEX_CONCRETE, Rect2(0, 0, 4, 2), 0.88, 0.03, has_col)
	for i in 4:
		var ang := float(i) * PI * 0.5 + PI * 0.25
		var bt := base_t * Transform3D(Basis(Vector3.UP, ang), Vector3(cos(ang) * base_sz * 0.48, ped_h * 0.32, sin(ang) * base_sz * 0.48))
		builder.add_box(bt, Vector3(1.6, ped_h * 0.64, 1.2), TEX_CONCRETE, Rect2(0, 0, 1, 2), 0.90, 0.02, false)

	# Pasarela perimetral metálica + postes equidistantes
	var deck_r := dome_r + 1.4
	builder.add_cylinder(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, ped_h + 0.18, 0.0)), deck_r, 0.36, TEX_STEEL, Rect2(0, 0, 4, 1), 0.58, 0.52, has_col)
	var post_count := 12
	for i in post_count:
		var a0 := (float(i) / float(post_count)) * TAU
		var a1 := (float(i + 1) / float(post_count)) * TAU
		var p0 := Vector3(cos(a0) * (deck_r - 0.15), ped_h + 1.25, sin(a0) * (deck_r - 0.15))
		var p1 := Vector3(cos(a1) * (deck_r - 0.15), ped_h + 1.25, sin(a1) * (deck_r - 0.15))
		builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(p0.x, ped_h + 0.8, p0.z)), Vector3(0.12, 1.0, 0.12), TEX_STEEL, Rect2(0, 0, 1, 1), 0.55, 0.55, false)
		_add_beam_between(builder, base_t, p0, p1, 0.10, 0.10, TEX_STEEL, 0.55, 0.55, false)

	# Collarín de soporte y domo esférico geodésico blanco
	builder.add_cylinder(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, ped_h + 1.0, 0.0)), dome_r * 0.82, 1.8, TEX_STEEL, Rect2(0, 0, 4, 1), 0.50, 0.55, false)
	builder.add_sphere(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, ped_h + 1.2 + dome_r * 0.72, 0.0)), dome_r, TEX_RADOME, Rect2(0, 0, 3, 3), 0.52, 0.08, has_col)

	# Baliza superior
	builder.add_cylinder(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, ped_h + 1.2 + dome_r * 1.72 + 1.5, 0.0)), 0.12, 3.0, TEX_STEEL, Rect2(0, 0, 1, 2), 0.5, 0.6, false)
	builder.add_sphere(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, ped_h + 1.2 + dome_r * 1.72 + 3.1, 0.0)), 0.35, TEX_FLAGS, UV_FLAG_BRAVO, 0.3, 0.1, false)


# =============================================================================
# 7. HANGAR / BODEGA INDUSTRIAL TRANSITABLE (pórticos equidistantes)
# =============================================================================
static func build_hangar(builder: Variant, base_t: Transform3D, params: Dictionary = {}) -> void:
	var length := maxf(float(params.get("length", 26.0)), 10.0)
	var width := maxf(float(params.get("width", 16.0)), 8.0)
	var wall_h := maxf(float(params.get("wall_height", 6.2)), 3.2)
	var roof_rise := maxf(float(params.get("roof_height", 2.8)), 1.0)
	var open_ends := bool(params.get("open_ends", true))
	var has_col := bool(params.get("collision", true))

	var bays := maxi(2, int(round(length / 5.4)))
	var bay_len := length / float(bays)
	var half_l := length * 0.5
	var half_w := width * 0.5
	var slope_len := sqrt(half_w * half_w + roof_rise * roof_rise) + 0.55
	var slope_ang := atan2(roof_rise, half_w)

	# Losa de piso de concreto
	builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, 0.10, 0.0)), Vector3(width + 0.8, 0.20, length + 0.8), TEX_CONCRETE, Rect2(0, 0, maxf(1.0, round(width / 4.0)), maxf(1.0, round(length / 4.0))), 0.88, 0.02, has_col)

	# Paredes laterales con zócalo de concreto + lámina corrugada
	var stem_h := minf(1.4, wall_h * 0.3)
	for side: float in [-1.0, 1.0]:
		var sx := side * (half_w - 0.14)
		builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(sx, 0.20 + stem_h * 0.5, 0.0)), Vector3(0.32, stem_h, length), TEX_CONCRETE, Rect2(0, 0, float(bays), 1.0), 0.90, 0.02, has_col)
		builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(sx, 0.20 + stem_h + (wall_h - stem_h) * 0.5, 0.0)), Vector3(0.22, wall_h - stem_h, length), TEX_SHEET_METAL, Rect2(0, 0, float(bays) * 2.0, 2.0), 0.68, 0.38, has_col)

	# Pórticos de acero (columnas + cerchas a dos aguas) repartidos en partes exactamente iguales
	for bi in range(bays + 1):
		var z := -half_l + float(bi) * bay_len
		for side: float in [-1.0, 1.0]:
			builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(side * (half_w - 0.26), wall_h * 0.5, z)), Vector3(0.36, wall_h, 0.36), TEX_STEEL, Rect2(0, 0, 1, 2), 0.52, 0.58, false)
			_add_beam_between(builder, base_t, Vector3(side * (half_w - 0.26), wall_h, z), Vector3(0.0, wall_h + roof_rise, z), 0.28, 0.32, TEX_STEEL, 0.52, 0.58, false)
		# Tirante horizontal superior
		_add_beam_between(builder, base_t, Vector3(-half_w + 0.3, wall_h - 0.1, z), Vector3(half_w - 0.3, wall_h - 0.1, z), 0.16, 0.16, TEX_STEEL, 0.55, 0.58, false)

	# Faldones de techo a dos aguas
	for side: float in [-1.0, 1.0]:
		var rx := side * (half_w * 0.5)
		var ry := wall_h + roof_rise * 0.5 + 0.16
		var rb := Basis(Vector3.FORWARD, side * slope_ang)
		builder.add_box(base_t * Transform3D(rb, Vector3(rx, ry, 0.0)), Vector3(slope_len, 0.20, length + 0.8), TEX_SHEET_METAL, Rect2(0, 0, 2.0, float(bays) * 2.0), 0.65, 0.42, has_col)

	# Dinteles en ambos portones (o muro trasero cerrado si open_ends=false)
	for end_s: float in [-1.0, 1.0]:
		var ez := end_s * (half_l - 0.12)
		if not open_ends and end_s > 0.0:
			builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, wall_h * 0.5, ez)), Vector3(width, wall_h, 0.28), TEX_SHEET_METAL, Rect2(0, 0, 4, 2), 0.70, 0.35, has_col)
		else:
			# Dintel con franja de advertencia amarillo/negro arriba de la entrada
			builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, wall_h - 0.45, ez)), Vector3(width - 0.5, 0.90, 0.30), TEX_STEEL, Rect2(0, 0, 4, 1), 0.55, 0.50, false)
			builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, wall_h - 0.85, ez + end_s * 0.16)), Vector3(width - 0.6, 0.26, 0.06), TEX_FLAGS, UV_FLAG_HAZARD, 0.65, 0.1, false)


# =============================================================================
# 8. BÚNKER TÁCTICO CON ASPILLERAS EQUIDISTANTES
# =============================================================================
static func build_bunker(builder: Variant, base_t: Transform3D, params: Dictionary = {}) -> void:
	var w := maxf(float(params.get("width", 9.0)), 4.5)
	var d := maxf(float(params.get("depth", 6.5)), 4.0)
	var h := maxf(float(params.get("height", 3.2)), 2.6)
	var has_col := bool(params.get("collision", true))

	var wt := 0.45
	var low_h := 1.15
	var slit_h := 0.78
	var top_h := maxf(h - low_h - slit_h, 0.6)
	var hw := w * 0.5 - wt * 0.5
	var hd := d * 0.5 - wt * 0.5

	# Piso + techo blindado volado
	builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, 0.12, 0.0)), Vector3(w + 0.6, 0.24, d + 0.6), TEX_CONCRETE, Rect2(0, 0, 2, 2), 0.90, 0.02, has_col)
	builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, h + 0.22, 0.0)), Vector3(w + 1.0, 0.48, d + 1.0), TEX_CONCRETE, Rect2(0, 0, 3, 2), 0.90, 0.02, has_col)

	# Muros bajos (cobertura a cintura) dejando puerta trasera en +Z
	builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, low_h * 0.5, -hd)), Vector3(w, low_h, wt), TEX_CONCRETE, Rect2(0, 0, 3, 1), 0.90, 0.02, has_col)
	builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(-hw, low_h * 0.5, 0.0)), Vector3(wt, low_h, d), TEX_CONCRETE, Rect2(0, 0, 2, 1), 0.90, 0.02, has_col)
	builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(hw, low_h * 0.5, 0.0)), Vector3(wt, low_h, d), TEX_CONCRETE, Rect2(0, 0, 2, 1), 0.90, 0.02, has_col)

	var door_w := clampf(w * 0.28, 1.8, 2.6)
	var wing_w := (w - door_w) * 0.5
	for side: float in [-1.0, 1.0]:
		builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(side * (door_w * 0.5 + wing_w * 0.5), h * 0.5, hd)), Vector3(wing_w, h, wt), TEX_CONCRETE, Rect2(0, 0, 1, 2), 0.90, 0.02, has_col)

	# Franjas superiores (sobre las aspilleras)
	var ty := low_h + slit_h + top_h * 0.5
	builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, ty, -hd)), Vector3(w, top_h, wt), TEX_CONCRETE, Rect2(0, 0, 3, 1), 0.88, 0.02, has_col)
	builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(-hw, ty, 0.0)), Vector3(wt, top_h, d), TEX_CONCRETE, Rect2(0, 0, 2, 1), 0.88, 0.02, has_col)
	builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(hw, ty, 0.0)), Vector3(wt, top_h, d), TEX_CONCRETE, Rect2(0, 0, 2, 1), 0.88, 0.02, has_col)
	builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, ty, hd)), Vector3(door_w, top_h, wt), TEX_CONCRETE, Rect2(0, 0, 1, 1), 0.88, 0.02, has_col)

	# Pilares de aspillera repartidos en partes iguales en frente y costados
	var front_piers := maxi(2, int(round(w / 3.0)) + 1)
	var sy := low_h + slit_h * 0.5
	for i in front_piers:
		var fx := lerpf(-hw, hw, float(i) / float(front_piers - 1))
		builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(fx, sy, -hd)), Vector3(0.55, slit_h, wt + 0.04), TEX_CONCRETE, Rect2(0, 0, 1, 1), 0.90, 0.02, has_col)
	var side_piers := maxi(2, int(round(d / 3.0)) + 1)
	for i in side_piers:
		var fz := lerpf(-hd, hd, float(i) / float(side_piers - 1))
		for side: float in [-1.0, 1.0]:
			builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(side * hw, sy, fz)), Vector3(wt + 0.04, slit_h, 0.55), TEX_CONCRETE, Rect2(0, 0, 1, 1), 0.90, 0.02, has_col)


# =============================================================================
# 9. ASTA DE BANDERA DE CAPTURA Y HELIPUERTO
# =============================================================================
static func build_capture_flag(builder: Variant, base_t: Transform3D, params: Dictionary = {}) -> void:
	var pole_h := maxf(float(params.get("pole_height", 13.5)), 5.0)
	var team := str(params.get("team", "neutral")).to_lower()
	var uv_flag := UV_FLAG_NEUTRAL
	if team == "alpha":
		uv_flag = UV_FLAG_ALPHA
	elif team == "bravo":
		uv_flag = UV_FLAG_BRAVO

	# Pedestal de concreto con 4 bolardos esquineros
	builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, 0.22, 0.0)), Vector3(2.8, 0.44, 2.8), TEX_CONCRETE, Rect2(0, 0, 1, 1), 0.88, 0.02, true)
	builder.add_cylinder(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, 0.56, 0.0)), 0.72, 0.30, TEX_CONCRETE, Rect2(0, 0, 2, 1), 0.86, 0.02, false)
	for sx in [-1.15, 1.15]:
		for sz in [-1.15, 1.15]:
			builder.add_cylinder(base_t * Transform3D(Basis.IDENTITY, Vector3(sx, 0.58, sz)), 0.12, 0.55, TEX_STEEL, Rect2(0, 0, 1, 1), 0.55, 0.55, false)

	# Mástil metálico + remate esférico + bandera visible a larga distancia
	builder.add_cylinder(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, 0.6 + pole_h * 0.5, 0.0)), 0.14, pole_h, TEX_STEEL, Rect2(0, 0, 1, 4), 0.42, 0.72, true)
	builder.add_sphere(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, 0.6 + pole_h + 0.22, 0.0)), 0.28, TEX_FLAGS, UV_FLAG_NEUTRAL, 0.35, 0.55, false)
	var flag_w := 3.6
	var flag_h := 2.1
	builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(flag_w * 0.5 + 0.12, 0.6 + pole_h - flag_h * 0.55, 0.0)), Vector3(flag_w, flag_h, 0.08), TEX_FLAGS, uv_flag, 0.82, 0.02, false)


static func build_helipad(builder: Variant, base_t: Transform3D, params: Dictionary = {}) -> void:
	var size := maxf(float(params.get("size", 18.0)), 8.0)
	var h := 0.22
	builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, h * 0.5, 0.0)), Vector3(size + 1.2, h, size + 1.2), TEX_CONCRETE, Rect2(0, 0, 4, 4), 0.88, 0.02, true)
	builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, h + 0.02, 0.0)), Vector3(size, 0.04, size), TEX_HELIPAD, Rect2(0, 0, 1, 1), 0.84, 0.02, false)
	var offset := size * 0.5 + 0.35
	for sx in [-offset, offset]:
		for sz in [-offset, offset]:
			builder.add_cylinder(base_t * Transform3D(Basis.IDENTITY, Vector3(sx, h + 0.26, sz)), 0.22, 0.52, TEX_FLAGS, UV_FLAG_HAZARD, 0.60, 0.15, false)


# =============================================================================
# UTILIDAD MATEMÁTICA: VIGA EXACTA ENTRE DOS PUNTOS 3D CUALQUIERA
# =============================================================================
static func _add_beam_between(
	builder: Variant,
	base_t: Transform3D,
	p0: Vector3,
	p1: Vector3,
	thick_x: float,
	thick_y: float,
	tex_key: String,
	roughness: float = 0.55,
	metallic: float = 0.55,
	collision: bool = false,
	uv_override: Rect2 = Rect2(0.0, 0.0, 0.0, 0.0)
) -> void:
	var delta := p1 - p0
	var seg_len := delta.length()
	if seg_len < 0.01:
		return
	var dir := delta / seg_len
	var up_ref := Vector3.UP if absf(dir.y) < 0.96 else Vector3.RIGHT
	var right := up_ref.cross(dir).normalized()
	var up := dir.cross(right).normalized()
	var local_t := Transform3D(Basis(right, up, dir), (p0 + p1) * 0.5)
	var uv := uv_override
	if uv.size.x <= 0.0 or uv.size.y <= 0.0:
		uv = Rect2(0.0, 0.0, 1.0, maxf(1.0, round(seg_len / maxf(thick_x * 4.5, 1.0))))
	builder.add_box(base_t * local_t, Vector3(thick_x, thick_y, seg_len), tex_key, uv, roughness, metallic, collision)
