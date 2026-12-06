class_name VillageBuildingRecipes
extends ObjectRecipeBase

## Recetas Modulares Paramétricas de Pueblos y Aldeas (Play Sector X)
## Arquitectura: 100% ObjectEngine (+0 Draw Calls — solo usa box y cylinder existentes).
##
## Todo edificio, muro perimetral y torre de agua divide automáticamente sus claros
## (ventanas, puertas, pilastras, postes de porche/balcón, peldaños y niveles de celosía)
## en PARTES EXACTAMENTE IGUALES según sus dimensiones. Todas las casas son transitables
## con ventanas abiertas reales para cobertura y combate táctico.

const TEX_CONCRETE := "tactical_concrete"
const TEX_STEEL := "tactical_steel"
const TEX_SHEET_METAL := "tactical_sheet_metal"
const TEX_ROOF_TERRACOTTA := "tactical_roof_terracotta"
const TEX_ROOF_SLATE := "rooftilesslate"
const TEX_WOOD_LIGHT := "roble_claro"
const TEX_WOOD_DARK := "nogal_oscuro"

const WALL_STYLES := {
	"cream": "pared_cremita_ext",
	"yellow": "pared_amarilla_ext",
	"white": "pared_blanca_ext",
	"grey": "pared_gris_ext",
	"blue": "pared_azul_ext",
	"brick": "pared_ladrillo",
	"concrete": "tactical_concrete",
}

const ROOF_STYLES_TEX := {
	"terracotta": TEX_ROOF_TERRACOTTA,
	"slate": TEX_ROOF_SLATE,
	"metal": TEX_SHEET_METAL,
	"concrete": TEX_CONCRETE,
}


static func build(builder: Variant, base_transform: Transform3D, params: Dictionary = {}) -> void:
	var kind := str(params.get("kind", "house")).to_lower()
	match kind:
		"house", "building":
			build_house(builder, base_transform, params)
		"compound_wall", "wall":
			build_compound_wall(builder, base_transform, params)
		"water_tower":
			build_water_tower(builder, base_transform, params)


static func _resolve_wall_tex(style_name: String) -> String:
	var key := style_name.to_lower()
	return str(WALL_STYLES.get(key, "pared_cremita_ext"))


static func _resolve_roof_tex(roof_name: String) -> String:
	var key := roof_name.to_lower()
	return str(ROOF_STYLES_TEX.get(key, TEX_ROOF_TERRACOTTA))


# =============================================================================
# 1. CASA / EDIFICIO MODULAR TRANSITABLE (1..3 pisos, 3 tipos de techo)
#    Eje local X = ancho (-W/2..+W/2), Z = fondo (-D/2..+D/2, frente en +Z), Y = 0 suelo.
# =============================================================================
static func build_house(builder: Variant, base_t: Transform3D, params: Dictionary = {}) -> void:
	var width := maxf(float(params.get("width", 10.0)), 4.8)
	var depth := maxf(float(params.get("depth", 7.8)), 4.6)
	var floors := clampi(int(params.get("floors", 1)), 1, 3)
	var floor_h := clampf(float(params.get("floor_height", 3.10)), 2.6, 4.2)
	var roof_style := str(params.get("roof_style", "gable")).to_lower()
	var wall_style := str(params.get("wall_style", "cream")).to_lower()
	var wall_tex := _resolve_wall_tex(wall_style)
	var default_roof := "concrete" if roof_style == "flat" else ("metal" if roof_style == "shed" else "terracotta")
	var roof_tex := _resolve_roof_tex(str(params.get("roof_tex", default_roof)))
	var door_front := bool(params.get("door_front", true))
	var door_back := bool(params.get("door_back", true))
	var porch := bool(params.get("porch", false))
	var balcony := bool(params.get("balcony", false)) and floors >= 2
	var ext_stairs := bool(params.get("exterior_stairs", false))
	var shutters := bool(params.get("shutters", roof_style == "gable" and wall_style != "brick"))
	var chimney := bool(params.get("chimney", roof_style == "gable"))
	var interior_wall := bool(params.get("interior_wall", width >= 9.4))
	var win_spacing := clampf(float(params.get("window_spacing", 3.35)), 2.2, 4.8)
	var has_col := bool(params.get("collision", true))

	var wt := 0.28 # espesor de muro exterior
	var hw := width * 0.5
	var hd := depth * 0.5
	var slab_top := 0.26
	var slab_sink := 0.30 # ancla anti-flotación en micro-pendientes

	# 1) Cimiento / losa base de concreto
	builder.add_box(
		base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, (slab_top - slab_sink) * 0.5, 0.0)),
		Vector3(width + 0.36, slab_top + slab_sink, depth + 0.36),
		TEX_CONCRETE,
		Rect2(0.0, 0.0, maxf(1.0, round(width / 3.0)), maxf(1.0, round(depth / 3.0))),
		0.90,
		0.02,
		has_col
	)

	# Escalones de entrada en puertas de planta baja
	if door_front and not porch:
		builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, slab_top * 0.35, hd + 0.44)), Vector3(1.9, slab_top * 0.70, 0.58), TEX_CONCRETE, Rect2(0, 0, 1, 1), 0.90, 0.02, has_col)
	if door_back:
		builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, slab_top * 0.35, -hd - 0.44)), Vector3(1.9, slab_top * 0.70, 0.58), TEX_CONCRETE, Rect2(0, 0, 1, 1), 0.90, 0.02, has_col)

	var side_span := depth - wt * 2.0
	var roof_access_on_right := ext_stairs and floors == 1 and roof_style == "flat"
	var roof_ladder_on_back := ext_stairs and floors >= 2 and roof_style == "flat"

	# 2) Pisos apilados (subdivisión exacta de ventanas/puertas en cada fachada)
	for fl: int in range(floors):
		var y0 := slab_top + float(fl) * floor_h

		# Losa intermedia y cornisa perimetral entre pisos
		if fl >= 1:
			var mid_t := 0.22
			builder.add_box(
				base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, y0 - mid_t * 0.5, 0.0)),
				Vector3(width - wt * 0.4, mid_t, depth - wt * 0.4),
				TEX_CONCRETE,
				Rect2(0.0, 0.0, maxf(1.0, round(width / 3.0)), maxf(1.0, round(depth / 3.0))),
				0.88,
				0.02,
				has_col
			)
			# Moldura exterior de entrepiso (4 tiras sin solape)
			var bh := 0.16
			builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, y0 - bh * 0.5, hd + 0.05)), Vector3(width + 0.22, bh, 0.10), TEX_CONCRETE, Rect2(0, 0, maxf(1.0, round(width / 3.0)), 1), 0.88, 0.02, false)
			builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, y0 - bh * 0.5, -hd - 0.05)), Vector3(width + 0.22, bh, 0.10), TEX_CONCRETE, Rect2(0, 0, maxf(1.0, round(width / 3.0)), 1), 0.88, 0.02, false)
			builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(hw + 0.05, y0 - bh * 0.5, 0.0)), Vector3(0.10, bh, depth + 0.02), TEX_CONCRETE, Rect2(0, 0, maxf(1.0, round(depth / 3.0)), 1), 0.88, 0.02, false)
			builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(-hw - 0.05, y0 - bh * 0.5, 0.0)), Vector3(0.10, bh, depth + 0.02), TEX_CONCRETE, Rect2(0, 0, maxf(1.0, round(depth / 3.0)), 1), 0.88, 0.02, false)

		var front_has_door := (door_front if fl == 0 else (balcony and fl == 1))
		var back_has_door := (door_back if fl == 0 else false)
		var right_has_door := (ext_stairs and fl >= 1)
		var eff_h := floor_h - (0.22 if fl < floors - 1 else 0.0)

		# Frente (+Z, normal +Z)
		var front_t := base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, y0, hd - wt * 0.5))
		_build_wall_face(builder, front_t, width, eff_h, wt, wall_tex, front_has_door, 1.45, 2.26, win_spacing, shutters, has_col)

		# Trasera (-Z, rotada 180° para que exterior sea +Z local del muro)
		var back_t := base_t * Transform3D(Basis(Vector3.UP, PI), Vector3(0.0, y0, -hd + wt * 0.5))
		_build_wall_face(builder, back_t, width, eff_h, wt, wall_tex, back_has_door, 1.45, 2.26, win_spacing, shutters, has_col)

		# Derecha (+X, rotada +90° alrededor de Y -> +Z local apunta a +X)
		var right_t := base_t * Transform3D(Basis(Vector3.UP, PI * 0.5), Vector3(hw - wt * 0.5, y0, 0.0))
		_build_wall_face(builder, right_t, side_span, eff_h, wt, wall_tex, right_has_door, 1.35, 2.22, win_spacing, shutters and not ext_stairs, has_col)

		# Izquierda (-X, rotada -90° alrededor de Y -> +Z local apunta a -X)
		var left_t := base_t * Transform3D(Basis(Vector3.UP, -PI * 0.5), Vector3(-hw + wt * 0.5, y0, 0.0))
		_build_wall_face(builder, left_t, side_span, eff_h, wt, wall_tex, false, 1.35, 2.22, win_spacing, shutters, has_col)

		# Pilastras decorativas en las 4 esquinas (sutil relieve sin z-fighting)
		for sx: float in [-1.0, 1.0]:
			for sz: float in [-1.0, 1.0]:
				builder.add_box(
					base_t * Transform3D(Basis.IDENTITY, Vector3(sx * (hw + 0.03), y0 + eff_h * 0.5, sz * (hd + 0.03))),
					Vector3(0.24, eff_h, 0.24),
					TEX_CONCRETE if wall_style == "brick" else wall_tex,
					Rect2(0.0, 0.0, 1.0, 1.0),
					0.88,
					0.02,
					false
				)

		# Muro divisor interior en eje X (z = 0) con vano amplio en el centro para combate CQB sin bloquear puertas
		if interior_wall and fl == 0:
			var part_span := width - wt * 2.0 - 0.08
			var gap_w := minf(2.2, part_span * 0.42)
			var seg_w := (part_span - gap_w) * 0.5
			if seg_w > 0.7:
				for sx: float in [-1.0, 1.0]:
					builder.add_box(
						base_t * Transform3D(Basis.IDENTITY, Vector3(sx * (gap_w * 0.5 + seg_w * 0.5), y0 + eff_h * 0.5, 0.0)),
						Vector3(seg_w, eff_h, 0.18),
						wall_tex,
						Rect2(0.0, 0.0, maxf(1.0, seg_w / 2.2), maxf(1.0, eff_h / 2.5)),
						0.88,
						0.02,
						has_col
					)
				var lintel_h := maxf(eff_h - 2.30, 0.30)
				builder.add_box(
					base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, y0 + eff_h - lintel_h * 0.5, 0.0)),
					Vector3(gap_w, lintel_h, 0.18),
					wall_tex,
					Rect2(0.0, 0.0, maxf(1.0, gap_w / 2.2), maxf(1.0, lintel_h / 2.5)),
					0.88,
					0.02,
					false
				)

		# Balcón en 2.º piso (+Z) con barandal y balaustres equidistantes
		if balcony and fl == 1:
			var proj := 1.65
			var bw := clampf(width * 0.54, 3.6, width - 1.2)
			var bz := hd + proj * 0.5
			builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, y0 - 0.10, bz)), Vector3(bw, 0.20, proj), TEX_CONCRETE, Rect2(0, 0, 2, 1), 0.88, 0.02, has_col)
			var rh := 1.00
			# Pasamanos frontal y laterales
			builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, y0 + rh, hd + proj - 0.06)), Vector3(bw, 0.08, 0.08), TEX_STEEL, Rect2(0, 0, 2, 1), 0.52, 0.55, has_col)
			for sx: float in [-1.0, 1.0]:
				builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(sx * (bw * 0.5 - 0.04), y0 + rh, bz)), Vector3(0.08, 0.08, proj), TEX_STEEL, Rect2(0, 0, 1, 1), 0.52, 0.55, false)
				# Ménsulas diagonales de soporte
				_add_beam_between(builder, base_t, Vector3(sx * (bw * 0.42), y0 - 0.85, hd), Vector3(sx * (bw * 0.42), y0 - 0.14, hd + proj - 0.18), 0.12, 0.12, TEX_STEEL, 0.55, 0.55, false)
			var post_cnt := maxi(3, int(round(bw / 0.85)) + 1)
			for pi: int in range(post_cnt):
				var px := -bw * 0.5 + 0.06 + (bw - 0.12) * (float(pi) / float(post_cnt - 1))
				builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(px, y0 + rh * 0.5, hd + proj - 0.06)), Vector3(0.06, rh, 0.06), TEX_STEEL, Rect2(0, 0, 1, 1), 0.55, 0.55, false)
			# Panel bajo sólido de cobertura parcial en balcón (frente y laterales)
			builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, y0 + 0.36, hd + proj - 0.06)), Vector3(bw - 0.08, 0.72, 0.08), TEX_WOOD_DARK, Rect2(0, 0, maxf(1.0, round(bw / 2.0)), 1), 0.80, 0.05, has_col)
			for sx: float in [-1.0, 1.0]:
				builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(sx * (bw * 0.5 - 0.04), y0 + 0.36, bz)), Vector3(0.08, 0.72, proj - 0.08), TEX_WOOD_DARK, Rect2(0, 0, 1, 1), 0.80, 0.05, false)

	# 3) Porche frontal techado con postes repartidos exactamente
	if porch:
		var p_proj := 1.95
		var p_w := clampf(width * 0.54, 3.6, width - 1.0)
		var pz := hd + p_proj * 0.5
		builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, (slab_top - 0.18) * 0.5, pz)), Vector3(p_w, slab_top + 0.18, p_proj), TEX_CONCRETE, Rect2(0, 0, 2, 1), 0.90, 0.02, has_col)
		var post_h := 2.38
		var post_n := maxi(2, int(round(p_w / 2.3)) + 1)
		for pi: int in range(post_n):
			var px := -p_w * 0.5 + 0.16 + (p_w - 0.32) * (float(pi) / float(post_n - 1))
			# Si hay un poste justo frente a la puerta central (n impar), desplazar a 4 postes simétricos
			if post_n == 3 and pi == 1:
				continue
			builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(px, slab_top + post_h * 0.5, hd + p_proj - 0.16)), Vector3(0.14, post_h, 0.14), TEX_WOOD_DARK, Rect2(0, 0, 1, 2), 0.80, 0.04, has_col)
		# Viga frontal + tejadillo inclinado
		builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, slab_top + post_h + 0.08, hd + p_proj - 0.16)), Vector3(p_w, 0.16, 0.16), TEX_WOOD_DARK, Rect2(0, 0, 2, 1), 0.80, 0.04, false)
		var p_rise := 0.42
		var p_len := sqrt((p_proj + 0.35) * (p_proj + 0.35) + p_rise * p_rise)
		var p_ang := atan2(p_rise, p_proj + 0.35)
		var p_basis := Basis(Vector3.RIGHT, p_ang)
		builder.add_box(base_t * Transform3D(p_basis, Vector3(0.0, slab_top + post_h + p_rise * 0.5 + 0.16, hd + p_proj * 0.5 + 0.12)), Vector3(p_w + 0.5, 0.14, p_len), roof_tex, Rect2(0, 0, maxf(1.0, round(p_w / 2.0)), 1.0), 0.78, 0.10, false)

	# 4) Escalera exterior transitable (lado +X) + escalera vertical a azotea si es de 2+ pisos planos
	var top_y := slab_top + float(floors) * floor_h
	if ext_stairs:
		var stair_w := 1.28
		var sx_center := hw + stair_w * 0.5 + 0.02
		var target_y := slab_top + floor_h
		var flights := (floors - 1) if floors >= 2 else (1 if roof_style == "flat" else 0)
		for fl_i: int in range(flights):
			var fy0 := 0.0 if fl_i == 0 else (slab_top + float(fl_i) * floor_h)
			var fy1 := target_y + float(fl_i) * floor_h
			var land_len := 1.85
			# Descanso alineado al centro (puerta lateral en z = 0)
			builder.add_box(
				base_t * Transform3D(Basis.IDENTITY, Vector3(sx_center, fy1 - 0.10, 0.0)),
				Vector3(stair_w + 0.12, 0.20, land_len),
				TEX_CONCRETE,
				Rect2(0, 0, 1, 1),
				0.88,
				0.02,
				has_col
			)
			# Poste de apoyo bajo el descanso
			builder.add_box(
				base_t * Transform3D(Basis.IDENTITY, Vector3(hw + stair_w, fy1 * 0.5, land_len * 0.42)),
				Vector3(0.16, fy1, 0.16),
				TEX_STEEL,
				Rect2(0, 0, 1, 2),
				0.55,
				0.55,
				false
			)
			# Rampa / escalera de z_start a z_land (de -hd..-(land_len/2) en fl_i par, invertida en impar)
			var dir_z := -1.0 if (fl_i % 2 == 0) else 1.0
			var z_land := dir_z * (land_len * 0.5)
			var rise := fy1 - fy0
			# Pendiente máxima ~37° (floor_max_angle del jugador = 45°): garantiza que la rampa sea caminable
			var run_len := maxf(maxf(hd - land_len * 0.5 + 0.8, 3.0), rise * 1.34)
			var z_bot := z_land + dir_z * run_len
			var steps := maxi(6, int(round(rise / 0.26)))
			# Colisión inclinada suave para subir corriendo sin trabarse en peldaños
			_add_beam_between(
				builder,
				base_t,
				Vector3(sx_center, fy0 + 0.04, z_bot),
				Vector3(sx_center, fy1 - 0.06, z_land),
				stair_w,
				0.18,
				TEX_STEEL,
				0.58,
				0.52,
				has_col
			)
			# Peldaños equidistantes visibles
			for si: int in range(steps):
				var t_s := (float(si) + 0.5) / float(steps)
				var sy := lerpf(fy0, fy1, t_s)
				var sz := lerpf(z_bot, z_land, t_s)
				builder.add_box(
					base_t * Transform3D(Basis.IDENTITY, Vector3(sx_center, sy, sz)),
					Vector3(stair_w - 0.06, 0.08, run_len / float(steps) + 0.04),
					TEX_CONCRETE,
					Rect2(0, 0, 1, 1),
					0.88,
					0.04,
					false
				)
			# Barandal exterior metálico
			var rail_x := hw + stair_w
			_add_beam_between(builder, base_t, Vector3(rail_x, fy0 + 0.95, z_bot), Vector3(rail_x, fy1 + 0.95, z_land), 0.07, 0.07, TEX_STEEL, 0.50, 0.58, false)
			builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(rail_x, fy1 + 0.95, 0.0)), Vector3(0.07, 0.07, land_len), TEX_STEEL, Rect2(0, 0, 1, 1), 0.50, 0.58, false)
			for r_pi: int in range(4):
				var tr := float(r_pi) / 3.0
				builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(rail_x, lerpf(fy0, fy1, tr) + 0.48, lerpf(z_bot, z_land, tr))), Vector3(0.06, 0.96, 0.06), TEX_STEEL, Rect2(0, 0, 1, 1), 0.52, 0.55, false)

	# 5) Cubierta / Techo según estilo ("gable" | "flat" | "shed")
	if roof_style == "flat":
		var roof_t := 0.26
		builder.add_box(
			base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, top_y + roof_t * 0.5, 0.0)),
			Vector3(width + 0.44, roof_t, depth + 0.44),
			roof_tex,
			Rect2(0.0, 0.0, maxf(1.0, round(width / 3.0)), maxf(1.0, round(depth / 3.0))),
			0.88,
			0.04,
			has_col
		)
		# Pretil táctico perimetral (altura de pecho para francotiradores)
		var ph := 1.06
		var pt := 0.26
		var py := top_y + roof_t + ph * 0.5
		# Frente (+Z) completo
		builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, py, hd - pt * 0.5)), Vector3(width, ph, pt), wall_tex, Rect2(0, 0, maxf(1.0, round(width / 3.0)), 1), 0.88, 0.02, has_col)
		builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, top_y + roof_t + ph + 0.05, hd - pt * 0.5)), Vector3(width + 0.14, 0.10, pt + 0.12), TEX_CONCRETE, Rect2(0, 0, maxf(1.0, round(width / 3.0)), 1), 0.88, 0.02, false)
		# Trasera (-Z): hueco desplazado lateralmente si tiene escalera vertical (para no tapar la puerta central)
		if roof_ladder_on_back:
			var gap := 1.25
			var lad_x := clampf(-hw * 0.56, -hw + gap * 0.5 + 0.55, -1.35)
			var left_w := (lad_x - gap * 0.5) - (-hw)
			var right_w := hw - (lad_x + gap * 0.5)
			if left_w > 0.15:
				builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(-hw + left_w * 0.5, py, -hd + pt * 0.5)), Vector3(left_w, ph, pt), wall_tex, Rect2(0, 0, maxf(1.0, round(left_w / 3.0)), 1), 0.88, 0.02, has_col)
				builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(-hw + left_w * 0.5, top_y + roof_t + ph + 0.05, -hd + pt * 0.5)), Vector3(left_w + 0.06, 0.10, pt + 0.12), TEX_CONCRETE, Rect2(0, 0, maxf(1.0, round(left_w / 3.0)), 1), 0.88, 0.02, false)
			if right_w > 0.15:
				builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(hw - right_w * 0.5, py, -hd + pt * 0.5)), Vector3(right_w, ph, pt), wall_tex, Rect2(0, 0, maxf(1.0, round(right_w / 3.0)), 1), 0.88, 0.02, has_col)
				builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(hw - right_w * 0.5, top_y + roof_t + ph + 0.05, -hd + pt * 0.5)), Vector3(right_w + 0.06, 0.10, pt + 0.12), TEX_CONCRETE, Rect2(0, 0, maxf(1.0, round(right_w / 3.0)), 1), 0.88, 0.02, false)
			# Escalera metálica vertical trasera desplazada junto a una esquina sólida
			var lad_z := -hd - 0.20
			var lad_h := top_y + roof_t + 0.9
			LadderRegistry.add(base_t, Vector3(lad_x, (top_y + roof_t - 0.05) * 0.5, lad_z - 0.55), Vector3(0.95, top_y + roof_t - 0.05, 1.0))
			for side_x: float in [-0.26, 0.26]:
				builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(lad_x + side_x, lad_h * 0.5, lad_z)), Vector3(0.06, lad_h, 0.06), TEX_STEEL, Rect2(0, 0, 1, 4), 0.5, 0.6, false)
			var rungs := maxi(6, int(round((top_y + roof_t) / 0.40)))
			for ri: int in range(1, rungs):
				builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(lad_x, (float(ri) / float(rungs)) * (top_y + roof_t), lad_z)), Vector3(0.52, 0.04, 0.04), TEX_STEEL, Rect2(0, 0, 1, 1), 0.5, 0.6, false)
		else:
			builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, py, -hd + pt * 0.5)), Vector3(width, ph, pt), wall_tex, Rect2(0, 0, maxf(1.0, round(width / 3.0)), 1), 0.88, 0.02, has_col)
			builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, top_y + roof_t + ph + 0.05, -hd + pt * 0.5)), Vector3(width + 0.14, 0.10, pt + 0.12), TEX_CONCRETE, Rect2(0, 0, maxf(1.0, round(width / 3.0)), 1), 0.88, 0.02, false)
		# Izquierda (-X)
		var inner_d := depth - pt * 2.0
		builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(-hw + pt * 0.5, py, 0.0)), Vector3(pt, ph, inner_d), wall_tex, Rect2(0, 0, maxf(1.0, round(inner_d / 3.0)), 1), 0.88, 0.02, has_col)
		builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(-hw + pt * 0.5, top_y + roof_t + ph + 0.05, 0.0)), Vector3(pt + 0.12, 0.10, inner_d), TEX_CONCRETE, Rect2(0, 0, maxf(1.0, round(inner_d / 3.0)), 1), 0.88, 0.02, false)
		# Derecha (+X): hueco si la escalera exterior sube directo a azotea (1 piso)
		if roof_access_on_right:
			var gap_r := 1.65
			var sd := (inner_d - gap_r) * 0.5
			for sz: float in [-1.0, 1.0]:
				builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(hw - pt * 0.5, py, sz * (gap_r * 0.5 + sd * 0.5))), Vector3(pt, ph, sd), wall_tex, Rect2(0, 0, maxf(1.0, round(sd / 3.0)), 1), 0.88, 0.02, has_col)
		else:
			builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(hw - pt * 0.5, py, 0.0)), Vector3(pt, ph, inner_d), wall_tex, Rect2(0, 0, maxf(1.0, round(inner_d / 3.0)), 1), 0.88, 0.02, has_col)
			builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(hw - pt * 0.5, top_y + roof_t + ph + 0.05, 0.0)), Vector3(pt + 0.12, 0.10, inner_d), TEX_CONCRETE, Rect2(0, 0, maxf(1.0, round(inner_d / 3.0)), 1), 0.88, 0.02, false)
		# Unidad de clima / caseta de servicio en azotea (cobertura extra y silueta realista)
		builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(-hw * 0.42, top_y + roof_t + 0.52, -hd * 0.32)), Vector3(1.6, 1.04, 1.25), TEX_SHEET_METAL, Rect2(0, 0, 1, 1), 0.65, 0.35, has_col)
		builder.add_cylinder(base_t * Transform3D(Basis.IDENTITY, Vector3(hw * 0.45, top_y + roof_t + 1.45, -hd * 0.42)), 0.06, 2.9, TEX_STEEL, Rect2(0, 0, 1, 2), 0.5, 0.6, false)

	elif roof_style == "shed":
		var rise := clampf(depth * 0.17, 0.85, 1.80)
		var over_z := 0.55
		var over_x := 0.45
		var run_z := depth + over_z * 2.0
		var s_len := sqrt(run_z * run_z + rise * rise)
		var s_ang := atan2(rise, depth)
		var s_basis := Basis(Vector3.RIGHT, -s_ang) # más alto en frente (+Z), cae hacia atrás (-Z)
		builder.add_box(
			base_t * Transform3D(s_basis, Vector3(0.0, top_y + rise * 0.5 + 0.12, 0.0)),
			Vector3(width + over_x * 2.0, 0.20, s_len),
			roof_tex,
			Rect2(0.0, 0.0, maxf(1.0, round(width / 2.2)), maxf(1.0, round(depth / 2.2))),
			0.72,
			0.30,
			has_col
		)
		# Muro frontal suplementario para cerrar el desnivel superior (+Z)
		builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, top_y + rise * 0.5, hd - wt * 0.5)), Vector3(width, rise, wt), wall_tex, Rect2(0, 0, maxf(1.0, round(width / 3.0)), 1), 0.88, 0.02, false)
		# Rellenos laterales triangulares escalonados ocultos bajo el alero
		var bands := 5
		var band_h := rise / float(bands)
		for bi: int in range(bands):
			var frac := 1.0 - (float(bi) + 0.5) / float(bands)
			var seg_d := maxf(side_span * frac - 0.12, 0.25)
			var cz := (hd - wt) - seg_d * 0.5
			var cy := top_y + (float(bi) + 0.5) * band_h
			for sx: float in [-1.0, 1.0]:
				var s_rot := Basis(Vector3.UP, sx * PI * 0.5)
				builder.add_box(base_t * Transform3D(s_rot, Vector3(sx * (hw - wt * 0.5), cy, cz)), Vector3(seg_d, band_h, wt), wall_tex, Rect2(0, 0, maxf(1.0, round(seg_d / 3.0)), 1), 0.88, 0.02, false)

	else:
		# Techo clásico a dos aguas ("gable"), cumbrera paralela al eje X
		var rise := clampf(depth * 0.29, 1.45, 2.85)
		var over_x := 0.55
		var over_z := 0.55
		var half_run := hd + over_z
		var slope_rise := rise * (half_run / hd)
		var slope_len := sqrt(half_run * half_run + slope_rise * slope_rise)
		var slope_ang := atan2(rise, hd)

		# Falso plafón interior (para que al mirar hacia arriba desde adentro se vea cerrado)
		builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, top_y + 0.07, 0.0)), Vector3(width - 0.2, 0.14, depth - 0.2), TEX_WOOD_LIGHT, Rect2(0, 0, 2, 2), 0.85, 0.02, has_col)

		# Dos faldones inclinados + viga de cumbrera
		for sz: float in [-1.0, 1.0]:
			var rb := Basis(Vector3.RIGHT, sz * slope_ang)
			var cy := top_y + rise - slope_rise * 0.5 + 0.16
			var cz := sz * (half_run * 0.5)
			builder.add_box(
				base_t * Transform3D(rb, Vector3(0.0, cy, cz)),
				Vector3(width + over_x * 2.0, 0.22, slope_len),
				roof_tex,
				Rect2(0.0, 0.0, maxf(1.0, round(width / 2.2)), maxf(1.0, round(slope_len / 2.0))),
				0.78,
				0.08,
				has_col
			)
		builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, top_y + rise + 0.22, 0.0)), Vector3(width + over_x * 2.0 + 0.08, 0.18, 0.30), roof_tex, Rect2(0, 0, maxf(1.0, round(width / 2.0)), 1), 0.78, 0.08, false)

		# Hastiales triangulares en ambos extremos (±X) mediante franjas discretas remetidas bajo los faldones
		var g_bands := 6
		var gh := rise / float(g_bands)
		for bi: int in range(g_bands):
			var u := (float(bi) + 0.75) / float(g_bands)
			var span_z := maxf(depth * (1.0 - u), 0.35)
			var gy := top_y + (float(bi) + 0.5) * gh
			for sx: float in [-1.0, 1.0]:
				var g_rot := Basis(Vector3.UP, sx * PI * 0.5)
				builder.add_box(base_t * Transform3D(g_rot, Vector3(sx * (hw - wt * 0.5), gy, 0.0)), Vector3(span_z, gh, wt), wall_tex, Rect2(0, 0, maxf(1.0, round(span_z / 2.6)), 1), 0.88, 0.02, false)
		# Vigas diagonales de madera rematando ambos hastiales
		for sx: float in [-1.0, 1.0]:
			var gx := sx * (hw + over_x * 0.55)
			for sz: float in [-1.0, 1.0]:
				_add_beam_between(builder, base_t, Vector3(gx, top_y - rise * (over_z / hd) + 0.10, sz * half_run), Vector3(gx, top_y + rise + 0.12, 0.0), 0.16, 0.22, TEX_WOOD_DARK, 0.80, 0.04, false)

		# Chimenea de ladrillo/concreto opcional
		if chimney:
			var ch_x := -hw * 0.48
			var ch_z := -hd * 0.34
			var ch_base := top_y + rise * 0.52
			var ch_h := rise * 0.78 + 0.85
			builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(ch_x, ch_base + ch_h * 0.5, ch_z)), Vector3(0.78, ch_h, 0.78), "pared_ladrillo", Rect2(0, 0, 1, 2), 0.88, 0.02, false)
			builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(ch_x, ch_base + ch_h + 0.07, ch_z)), Vector3(0.96, 0.14, 0.96), TEX_CONCRETE, Rect2(0, 0, 1, 1), 0.88, 0.02, false)


# Subdivisión matemática exacta de una fachada en módulos iguales con ventanas/puerta abiertas
static func _build_wall_face(
	builder: Variant,
	wall_t: Transform3D,
	span_len: float,
	wall_h: float,
	wt: float,
	wall_tex: String,
	has_door: bool,
	door_w: float,
	door_h: float,
	target_bay: float,
	shutters: bool,
	has_col: bool
) -> void:
	if span_len < 0.4:
		return
	var bays := maxi(1, int(round(span_len / target_bay)))
	if has_door and bays >= 2 and (bays % 2 == 0):
		if span_len / float(bays + 1) >= 2.05:
			bays += 1
		else:
			bays = maxi(1, bays - 1)
	var bay_w := span_len / float(bays)
	var half_span := span_len * 0.5
	var center_bay := int(bays / 2)

	for bi: int in range(bays):
		var cx := -half_span + (float(bi) + 0.5) * bay_w
		var is_door := has_door and (bi == center_bay)
		if is_door:
			var ow := clampf(door_w, 1.05, maxf(bay_w - 0.36, 1.05))
			var oh := minf(door_h, wall_h - 0.32)
			var jamb_w := (bay_w - ow) * 0.5
			if jamb_w > 0.06:
				for s: float in [-1.0, 1.0]:
					builder.add_box(
						wall_t * Transform3D(Basis.IDENTITY, Vector3(cx + s * (ow * 0.5 + jamb_w * 0.5), wall_h * 0.5, 0.0)),
						Vector3(jamb_w, wall_h, wt),
						wall_tex,
						_tile(jamb_w, wall_h),
						0.88,
						0.02,
						has_col
					)
			var top_h := wall_h - oh
			if top_h > 0.06:
				builder.add_box(
					wall_t * Transform3D(Basis.IDENTITY, Vector3(cx, oh + top_h * 0.5, 0.0)),
					Vector3(ow, top_h, wt),
					wall_tex,
					_tile(ow, top_h),
					0.88,
					0.02,
					has_col
				)
			# Marco de madera exterior/interior de la puerta
			builder.add_box(wall_t * Transform3D(Basis.IDENTITY, Vector3(cx, oh + 0.05, 0.0)), Vector3(ow + 0.22, 0.10, wt + 0.08), TEX_WOOD_DARK, Rect2(0, 0, 1, 1), 0.78, 0.04, false)
			for s: float in [-1.0, 1.0]:
				builder.add_box(wall_t * Transform3D(Basis.IDENTITY, Vector3(cx + s * (ow * 0.5 - 0.04), oh * 0.5, 0.0)), Vector3(0.08, oh, wt + 0.06), TEX_WOOD_DARK, Rect2(0, 0, 1, 2), 0.78, 0.04, false)

		elif bay_w >= 2.00:
			# Módulo con ventana táctica abierta (cobertura a cintura)
			var win_w := clampf(bay_w * 0.45, 0.92, 1.50)
			var sill_h := 0.98
			var win_h := clampf(wall_h - sill_h - 0.52, 0.90, 1.24)
			var head_h := maxf(wall_h - sill_h - win_h, 0.24)
			var pier_w := (bay_w - win_w) * 0.5

			# Antepecho inferior
			builder.add_box(wall_t * Transform3D(Basis.IDENTITY, Vector3(cx, sill_h * 0.5, 0.0)), Vector3(bay_w, sill_h, wt), wall_tex, _tile(bay_w, sill_h), 0.88, 0.02, has_col)
			# Dintel superior
			builder.add_box(wall_t * Transform3D(Basis.IDENTITY, Vector3(cx, sill_h + win_h + head_h * 0.5, 0.0)), Vector3(bay_w, head_h, wt), wall_tex, _tile(bay_w, head_h), 0.88, 0.02, has_col)
			# Pilares laterales de la ventana
			for s: float in [-1.0, 1.0]:
				builder.add_box(wall_t * Transform3D(Basis.IDENTITY, Vector3(cx + s * (win_w * 0.5 + pier_w * 0.5), sill_h + win_h * 0.5, 0.0)), Vector3(pier_w, win_h, wt), wall_tex, _tile(pier_w, win_h), 0.88, 0.02, has_col)

			# Alféizar y dintel de madera + contraventanas opcionales
			builder.add_box(wall_t * Transform3D(Basis.IDENTITY, Vector3(cx, sill_h + 0.04, 0.04)), Vector3(win_w + 0.26, 0.09, wt + 0.16), TEX_WOOD_DARK, Rect2(0, 0, 1, 1), 0.78, 0.04, false)
			builder.add_box(wall_t * Transform3D(Basis.IDENTITY, Vector3(cx, sill_h + win_h - 0.04, 0.02)), Vector3(win_w + 0.24, 0.09, wt + 0.10), TEX_WOOD_DARK, Rect2(0, 0, 1, 1), 0.78, 0.04, false)
			if shutters and pier_w >= 0.42:
				var sh_w := minf(win_w * 0.34, pier_w - 0.08)
				for s: float in [-1.0, 1.0]:
					builder.add_box(
						wall_t * Transform3D(Basis.IDENTITY, Vector3(cx + s * (win_w * 0.5 + sh_w * 0.5 + 0.04), sill_h + win_h * 0.5, wt * 0.5 + 0.035)),
						Vector3(sh_w, win_h - 0.04, 0.05),
						TEX_WOOD_DARK,
						Rect2(0, 0, 1, 1),
						0.82,
						0.03,
						false
					)
		else:
			# Paño ciego sólido
			builder.add_box(wall_t * Transform3D(Basis.IDENTITY, Vector3(cx, wall_h * 0.5, 0.0)), Vector3(bay_w, wall_h, wt), wall_tex, _tile(bay_w, wall_h), 0.88, 0.02, has_col)


# Repetición UV uniforme (~2.2 m por tile) para que la textura nunca se estire.
# IMPORTANTE: el shader trata cualquier tamaño UV < 1 como sub-región de atlas, por eso el mínimo es 1.
static func _tile(w: float, h: float, size: float = 2.2) -> Rect2:
	return Rect2(0.0, 0.0, maxf(1.0, round(w / size)), maxf(1.0, round(h / size)))


# =============================================================================
# 2. MURO DE PATIO / BARDA RURAL AUTO-SUBDIVIDIDA (pilastras equidistantes)
#    Eje local Z = largo (-L/2..+L/2), Y = 0 suelo.
# =============================================================================
static func build_compound_wall(builder: Variant, base_t: Transform3D, params: Dictionary = {}) -> void:
	var length := maxf(float(params.get("length", 14.0)), 2.5)
	var height := clampf(float(params.get("height", 1.85)), 1.0, 3.2)
	var wt := clampf(float(params.get("thickness", 0.28)), 0.18, 0.50)
	var wall_tex := _resolve_wall_tex(str(params.get("style", "brick")))
	var doorway_gap := bool(params.get("doorway_gap", false))
	var gap_w := clampf(float(params.get("gap_width", 3.6)), 1.8, 6.0)
	var has_col := bool(params.get("collision", true))

	var bay_target := maxf(float(params.get("bay_length", 3.8)), 2.0)
	if doorway_gap and length >= gap_w + 4.0:
		var side_l := (length - gap_w) * 0.5
		for sz: float in [-1.0, 1.0]:
			var sub_t := base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, 0.0, sz * (gap_w * 0.5 + side_l * 0.5)))
			_build_wall_run(builder, sub_t, side_l, height, wt, wall_tex, bay_target, has_col)
	else:
		_build_wall_run(builder, base_t, length, height, wt, wall_tex, bay_target, has_col)


static func _build_wall_run(builder: Variant, base_t: Transform3D, length: float, height: float, wt: float, wall_tex: String, bay_target: float, has_col: bool) -> void:
	var bays := maxi(1, int(round(length / bay_target)))
	var bay_l := length / float(bays)
	var half_l := length * 0.5
	var pil_sz := wt + 0.18

	# Paño continuo + remate de concreto superior
	builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, height * 0.5 - 0.08, 0.0)), Vector3(wt, height + 0.16, length), wall_tex, Rect2(0.0, 0.0, maxf(1.0, round(length / 2.5)), 1.0), 0.90, 0.02, has_col)
	builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, height + 0.05, 0.0)), Vector3(wt + 0.10, 0.10, length + 0.04), TEX_CONCRETE, Rect2(0.0, 0.0, float(bays), 1.0), 0.88, 0.02, false)

	for bi: int in range(bays + 1):
		var pz := -half_l + float(bi) * bay_l
		builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, (height + 0.18) * 0.5, pz)), Vector3(pil_sz, height + 0.18, pil_sz), TEX_CONCRETE, Rect2(0, 0, 1, 1), 0.88, 0.02, false)
		builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, height + 0.22, pz)), Vector3(pil_sz + 0.10, 0.09, pil_sz + 0.10), TEX_CONCRETE, Rect2(0, 0, 1, 1), 0.86, 0.02, false)


# =============================================================================
# 3. TORRE DE AGUA RURAL (Landmark para Pueblo Sur y Aldea Norte)
# =============================================================================
static func build_water_tower(builder: Variant, base_t: Transform3D, params: Dictionary = {}) -> void:
	var leg_h := clampf(float(params.get("height", 11.5)), 6.0, 22.0)
	var base_w := clampf(float(params.get("base_width", 4.8)), 3.0, 8.0)
	var top_w := clampf(float(params.get("top_width", 3.4)), 2.2, 6.0)
	var tank_r := clampf(float(params.get("tank_radius", 2.35)), 1.4, 4.0)
	var tank_h := clampf(float(params.get("tank_height", 3.40)), 2.0, 5.5)
	var tank_style := str(params.get("tank_style", "metal")).to_lower()
	var tank_tex := TEX_WOOD_LIGHT if tank_style == "wood" else TEX_SHEET_METAL
	var has_col := bool(params.get("collision", true))

	var tiers := maxi(2, int(round(leg_h / 3.6)))
	var tier_h := leg_h / float(tiers)

	# 4 zapatas de concreto + tubo central vertical
	var bh := base_w * 0.5
	for sx: float in [-1.0, 1.0]:
		for sz: float in [-1.0, 1.0]:
			builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(sx * bh, 0.35, sz * bh)), Vector3(0.95, 0.70, 0.95), TEX_CONCRETE, Rect2(0, 0, 1, 1), 0.90, 0.02, has_col)
	builder.add_cylinder(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, leg_h * 0.5, 0.0)), 0.34, leg_h, TEX_STEEL, Rect2(0, 0, 1, 4), 0.55, 0.58, has_col)

	# Estructura metálica cónica de 4 patas con cruces en X equidistantes
	for ti: int in range(tiers):
		var u0 := float(ti) / float(tiers)
		var u1 := float(ti + 1) / float(tiers)
		var y0 := float(ti) * tier_h
		var y1 := y0 + tier_h
		var hw0 := lerpf(base_w, top_w, u0) * 0.5
		var hw1 := lerpf(base_w, top_w, u1) * 0.5
		for sx: float in [-1.0, 1.0]:
			for sz: float in [-1.0, 1.0]:
				_add_beam_between(builder, base_t, Vector3(sx * hw0, y0, sz * hw0), Vector3(sx * hw1, y1, sz * hw1), 0.24, 0.24, TEX_STEEL, 0.55, 0.58, has_col)
		for s: float in [-1.0, 1.0]:
			_add_beam_between(builder, base_t, Vector3(-hw1, y1, s * hw1), Vector3(hw1, y1, s * hw1), 0.14, 0.14, TEX_STEEL, 0.55, 0.58, has_col)
			_add_beam_between(builder, base_t, Vector3(s * hw1, y1, -hw1), Vector3(s * hw1, y1, hw1), 0.14, 0.14, TEX_STEEL, 0.55, 0.58, has_col)
			_add_beam_between(builder, base_t, Vector3(-hw0, y0, s * hw0), Vector3(hw1, y1, s * hw1), 0.09, 0.09, TEX_STEEL, 0.58, 0.55, has_col)
			_add_beam_between(builder, base_t, Vector3(hw0, y0, s * hw0), Vector3(-hw1, y1, s * hw1), 0.09, 0.09, TEX_STEEL, 0.58, 0.55, has_col)
			_add_beam_between(builder, base_t, Vector3(s * hw0, y0, -hw0), Vector3(s * hw1, y1, hw1), 0.09, 0.09, TEX_STEEL, 0.58, 0.55, has_col)
			_add_beam_between(builder, base_t, Vector3(s * hw0, y0, hw0), Vector3(s * hw1, y1, -hw1), 0.09, 0.09, TEX_STEEL, 0.58, 0.55, has_col)

	# Pasarela circular con barandal (12 postes equidistantes)
	var deck_r := tank_r + 0.85
	builder.add_cylinder(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, leg_h + 0.14, 0.0)), deck_r, 0.28, TEX_STEEL, Rect2(0, 0, 3, 1), 0.58, 0.50, has_col)
	var p_cnt := 12
	for pi: int in range(p_cnt):
		var a0 := float(pi) * TAU / float(p_cnt)
		var a1 := float(pi + 1) * TAU / float(p_cnt)
		var r_rail := deck_r - 0.10
		var p0 := Vector3(cos(a0) * r_rail, leg_h + 1.18, sin(a0) * r_rail)
		var p1 := Vector3(cos(a1) * r_rail, leg_h + 1.18, sin(a1) * r_rail)
		builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(p0.x, leg_h + 0.72, p0.z)), Vector3(0.07, 0.96, 0.07), TEX_STEEL, Rect2(0, 0, 1, 1), 0.55, 0.58, false)
		_add_beam_between(builder, base_t, p0, p1, 0.06, 0.06, TEX_STEEL, 0.52, 0.58, false)

	# Tanque cilíndrico + zunchos metálicos equidistantes + tapa escalonada cónica
	var tank_y0 := leg_h + 0.28
	builder.add_cylinder(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, tank_y0 + tank_h * 0.5, 0.0)), tank_r, tank_h, tank_tex, Rect2(0, 0, 4, 2), 0.72, 0.25 if tank_style == "metal" else 0.04, has_col)
	var bands := maxi(3, int(round(tank_h / 0.85)))
	for bi: int in range(bands):
		var by := tank_y0 + (float(bi) + 0.5) / float(bands) * tank_h
		builder.add_cylinder(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, by, 0.0)), tank_r + 0.05, 0.10, TEX_STEEL, Rect2(0, 0, 4, 1), 0.5, 0.65, false)
	# Tapa cónica escalonada (3 discos + respiradero)
	var lid_y := tank_y0 + tank_h
	builder.add_cylinder(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, lid_y + 0.18, 0.0)), tank_r + 0.24, 0.36, TEX_ROOF_SLATE, Rect2(0, 0, 3, 1), 0.78, 0.15, false)
	builder.add_cylinder(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, lid_y + 0.54, 0.0)), tank_r * 0.68, 0.36, TEX_ROOF_SLATE, Rect2(0, 0, 2, 1), 0.78, 0.15, false)
	builder.add_cylinder(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, lid_y + 0.88, 0.0)), tank_r * 0.34, 0.32, TEX_ROOF_SLATE, Rect2(0, 0, 1, 1), 0.78, 0.15, false)
	builder.add_cylinder(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, lid_y + 1.40, 0.0)), 0.14, 0.75, TEX_STEEL, Rect2(0, 0, 1, 1), 0.5, 0.6, false)

	# Escalera vertical de mantenimiento hasta la pasarela (fuera del borde, con 3 ménsulas a las patas)
	var lz := deck_r + 0.45
	for sx: float in [-0.24, 0.24]:
		builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(sx, (leg_h + 0.3) * 0.5, lz)), Vector3(0.06, leg_h + 0.3, 0.06), TEX_STEEL, Rect2(0, 0, 1, maxf(1.0, round(leg_h / 2.0))), 0.5, 0.6, false)
		for k: float in [0.2, 0.5, 0.8]:
			var hwk := lerpf(base_w, top_w, k) * 0.5
			_add_beam_between(builder, base_t, Vector3(sx, leg_h * k, hwk), Vector3(sx, leg_h * k, lz), 0.06, 0.06, TEX_STEEL, 0.5, 0.6, false)
	var rungs := maxi(8, int(round(leg_h / 0.42)))
	for ri: int in range(1, rungs):
		var u := float(ri) / float(rungs)
		builder.add_box(base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, u * leg_h, lz)), Vector3(0.48, 0.04, 0.04), TEX_STEEL, Rect2(0, 0, 1, 1), 0.5, 0.6, false)
	LadderRegistry.add(base_t, Vector3(0.0, (leg_h + 0.23) * 0.5, lz + 0.45), Vector3(1.0, leg_h + 0.23, 1.0))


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
	collision: bool = false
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
	var uv := Rect2(0.0, 0.0, 1.0, maxf(1.0, round(seg_len / maxf(thick_x * 4.5, 1.0))))
	builder.add_box(base_t * local_t, Vector3(thick_x, thick_y, seg_len), tex_key, uv, roughness, metallic, collision)
