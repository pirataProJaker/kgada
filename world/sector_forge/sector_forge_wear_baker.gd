extends RefCounted
class_name SectorForgeWearBaker
## Generador one-shot de máscara de desgaste y huellas vehiculares de alta resolución
## para SectorForge (+0 Draw Calls, +0 triángulos).
##
## Hornea una textura `FORMAT_RG8` cubriendo el mapa completo (UV 0..1):
##   - Canal R (`wear`): tierra pisada / seca donde suele caminar gente
##                       (entradas de casas, porches, escaleras, plazas de bandera,
##                       senderos peatonales, patios de hangares y banquinas).
##   - Canal G (`rut`):  huellas dobles compactadas de llantas (2 surcos paralelos
##                       con franja central de césped o tierra polvorienta).
##
## Solo se genera en modo gráfico (en servidor `--headless` cuesta 0 ms y 0 MB).

const DEFAULT_RESOLUTION := 2048

var _res: int = DEFAULT_RESOLUTION
var _buf: PackedByteArray = PackedByteArray()
var _half_x: float = 512.0
var _half_z: float = 512.0
var _inv_size_x: float = 1.0 / 1024.0
var _inv_size_z: float = 1.0 / 1024.0
var _px_to_world_x: float = 0.5
var _px_to_world_z: float = 0.5
var _world_to_px_x: float = 2.0
var _world_to_px_z: float = 2.0


static func bake_for_blueprint(bp: SectorForgeBlueprint, hf: SectorForgeHeightfield) -> Dictionary:
	var biome := bp.biome
	var wear_cfg: Dictionary = {}
	if biome.get("wear_map", null) is Dictionary:
		wear_cfg = biome["wear_map"] as Dictionary
	var enabled := bool(wear_cfg.get("enabled", false))
	if not enabled:
		return {"texture": null, "ms": 0.0, "resolution": 0}

	var t0 := Time.get_ticks_usec()
	var is_mobile_atlas := OS.has_feature("mobile") or bool(ProjectSettings.get_setting("play_sector_x/force_mobile_2d_atlas", false))
	var res := clampi(int(wear_cfg.get("resolution", DEFAULT_RESOLUTION)), 256, 1024 if is_mobile_atlas else 2048)

	var baker := new()
	baker._init_buffer(res, hf.size_x, hf.size_z)

	# 1. Caminos `path` de `flatten_zones` -> huellas dobles de autos/camiones
	var track_idx := 0
	for fz_raw in bp.flatten_zones:
		if not (fz_raw is Dictionary):
			continue
		var fz := fz_raw as Dictionary
		var ftype := str(fz.get("type", "")).to_lower()
		if ftype != "path" and ftype != "road":
			continue
		var pts := _polyline_from(fz.get("points", []))
		if pts.size() < 2:
			continue
		var width := float(fz.get("width", 11.0))
		var default_style := "dust_center" if width >= 13.0 else "grass_center"
		var style := str(fz.get("track_style", default_style)).to_lower()
		if style == "none":
			continue
		baker._paint_vehicle_track(pts, style, width, float(bp.map_seed + track_idx * 97))
		track_idx += 1

	# 2. Pistas vehiculares explícitas (continuidad dentro de pueblos/bases/puentes)
	var extra_tracks = wear_cfg.get("vehicle_tracks", [])
	if extra_tracks is Array:
		for tr_raw in extra_tracks:
			if not (tr_raw is Dictionary):
				continue
			var tr := tr_raw as Dictionary
			var pts := _polyline_from(tr.get("points", []))
			if pts.size() < 2:
				continue
			var style := str(tr.get("style", "grass_center")).to_lower()
			var width := float(tr.get("width", 9.0))
			baker._paint_vehicle_track(pts, style, width, float(bp.map_seed + track_idx * 131))
			track_idx += 1

	# 3. Senderos peatonales explícitos opcionales
	var extra_paths = wear_cfg.get("footpaths", [])
	if extra_paths is Array:
		for fp_raw in extra_paths:
			if not (fp_raw is Dictionary):
				continue
			var fp := fp_raw as Dictionary
			var pts := _polyline_from(fp.get("points", []))
			if pts.size() < 2:
				continue
			baker._paint_footpath(pts, float(fp.get("width", 2.2)), float(fp.get("strength", 0.82)))

	# 4. Zonas de tierra explícitas (patios/plazas/estacionamientos puntuales)
	var extra_yards = wear_cfg.get("dirt_patches", [])
	if extra_yards is Array:
		for dp_raw in extra_yards:
			if not (dp_raw is Dictionary):
				continue
			var dp := dp_raw as Dictionary
			baker._paint_organic_disc(
				float(dp.get("x", 0.0)),
				float(dp.get("z", 0.0)),
				float(dp.get("radius", 8.0)),
				float(dp.get("blend", 4.5)),
				float(dp.get("strength", 0.82)),
				float(dp.get("rut", 0.0)),
				float(bp.map_seed) * 0.13
			)

	# 5. Desgaste automático basado en estructuras reales (edificios, puertas, banderas, hangares)
	if bool(wear_cfg.get("auto_from_tactical", true)):
		baker._paint_auto_tactical_wear(bp, wear_cfg)

	var img := Image.create_from_data(res, res, false, Image.FORMAT_RG8, baker._buf)
	if is_mobile_atlas:
		img.convert(Image.FORMAT_RGBA8)
	else:
		img.generate_mipmaps()
	var tex := ImageTexture.create_from_image(img)
	var ms := float(Time.get_ticks_usec() - t0) / 1000.0
	return {"texture": tex, "ms": ms, "resolution": res}


func _init_buffer(res: int, size_x: float, size_z: float) -> void:
	_res = res
	_half_x = size_x * 0.5
	_half_z = size_z * 0.5
	_inv_size_x = 1.0 / maxf(size_x, 1.0)
	_inv_size_z = 1.0 / maxf(size_z, 1.0)
	_px_to_world_x = size_x / float(res)
	_px_to_world_z = size_z / float(res)
	_world_to_px_x = float(res) / maxf(size_x, 1.0)
	_world_to_px_z = float(res) / maxf(size_z, 1.0)
	_buf.resize(res * res * 2)
	_buf.fill(0)


func _paint_auto_tactical_wear(bp: SectorForgeBlueprint, cfg: Dictionary) -> void:
	var anchors: Array[Vector2] = []
	var seed_f := float(bp.map_seed % 1000)

	# Plazas de tierra compactada moderada alrededor de cada bandera / HQ (no todo el rectángulo!)
	var flag_r := float(cfg.get("flag_yard_radius", 6.8))
	for hq_key in ["hq_alpha", "hq_bravo"]:
		var hq = bp.gameplay.get(hq_key, null)
		if hq is Dictionary:
			var p := Vector2(float((hq as Dictionary).get("x", 0.0)), float((hq as Dictionary).get("z", 0.0)))
			anchors.append(p)
			_paint_organic_disc(p.x, p.y, flag_r * 1.15, 8.2, 0.72, 0.05, seed_f + p.x * 0.1)

	var cps = bp.gameplay.get("capture_points", [])
	if cps is Array:
		for cp_raw in cps:
			if not (cp_raw is Dictionary):
				continue
			var cp := cp_raw as Dictionary
			var p := Vector2(float(cp.get("x", 0.0)), float(cp.get("z", 0.0)))
			anchors.append(p)
			_paint_organic_disc(p.x, p.y, flag_r * 0.88, 6.8, 0.68, 0.04, seed_f + p.y * 0.1)

	var tac_raw = bp.extra_layers.get("tactical", null)
	if not (tac_raw is Dictionary):
		return
	var tac := tac_raw as Dictionary

	# Casas modulares: tierra frente a puerta/porche (+Z), parche pequeño atrás (-Z)
	# y base de escalera exterior (+X); esquinas/lados sin paso quedan en césped natural!
	for raw in _arr(tac.get("houses")):
		var d := raw as Dictionary
		var cx := float(d.get("x", 0.0))
		var cz := float(d.get("z", 0.0))
		var w := float(d.get("width", 9.6))
		var depth := float(d.get("depth", 7.2))
		var rot := deg_to_rad(float(d.get("rotation_deg", 0.0)))
		var fwd := Vector2(sin(rot), cos(rot))     # local +Z (frente)
		var right := Vector2(cos(rot), -sin(rot))  # local +X (escalera exterior)
		var center := Vector2(cx, cz)
		var porch := bool(d.get("porch", false))
		var door_front := bool(d.get("door_front", true))
		var door_back := bool(d.get("door_back", true))
		var ext_stairs := bool(d.get("exterior_stairs", false))

		# Borde de cimentación muy ceñido (0.55 m) para que el césped llegue cerca de los muros sin tráfico
		_paint_oriented_rect(cx, cz, w * 0.5 + 0.45, depth * 0.5 + 0.45, rot, 1.3, 0.62, 0.0)

		if door_front:
			var front_dist := depth * 0.5 + (2.4 if porch else 1.55)
			var f_pt := center + fwd * front_dist
			_paint_organic_disc(f_pt.x, f_pt.y, 2.3, 2.2, 0.88, 0.0, cx + cz)
			var near := _nearest_anchor(f_pt, anchors, 64.0)
			if near.x < 1e10:
				var approach := f_pt + fwd * 3.0
				_paint_wavy_footpath(f_pt, approach, near, 1.95, 0.78, cx * 0.37 + cz * 0.19)

		if door_back:
			var b_pt := center - fwd * (depth * 0.5 + 1.25)
			_paint_organic_disc(b_pt.x, b_pt.y, 1.65, 1.8, 0.74, 0.0, cx * 1.3 - cz)

		if ext_stairs:
			var s_pt := center + right * (w * 0.5 + 1.15) - fwd * 1.4
			_paint_organic_disc(s_pt.x, s_pt.y, 1.8, 1.8, 0.80, 0.0, cx - cz * 0.7)

	# Hangares: delantal de tierra pisada/rodada y huellas entrando por ambos portones (±length/2)
	for raw in _arr(tac.get("hangars")):
		var d := raw as Dictionary
		var cx := float(d.get("x", 0.0))
		var cz := float(d.get("z", 0.0))
		var hw := float(d.get("width", 16.0)) * 0.5
		var hl := float(d.get("length", 26.0)) * 0.5
		var rot := deg_to_rad(float(d.get("rotation_deg", 0.0)))
		var fwd := Vector2(sin(rot), cos(rot))
		var open_ends := bool(d.get("open_ends", true))
		var center := Vector2(cx, cz)

		_paint_oriented_rect(cx, cz, hw + 0.9, hl + 1.1, rot, 2.2, 0.78, 0.0)
		var ends: Array = [-1.0, 1.0] if open_ends else [-1.0]
		for es_raw in ends:
			var es: float = float(es_raw)
			var mouth := center + fwd * (es * (hl + 1.2))
			var apron := center + fwd * (es * (hl + 5.2))
			_paint_oriented_rect(apron.x, apron.y, hw * 0.78, 4.4, rot, 4.8, 0.74, 0.12)
			var far_pt := center + fwd * (es * (hl + 9.5))
			var near := _nearest_anchor(apron, anchors, 48.0)
			if near.x < 1e10 and (near - center).dot(fwd * es) > 0.0:
				var pts_h: Array[Vector2] = [mouth, far_pt, near]
				_paint_vehicle_track(pts_h, "grass_center", 9.2, cx * 0.5 + cz)
			else:
				var pts_short: Array[Vector2] = [mouth, far_pt]
				_paint_vehicle_track(pts_short, "grass_center", 9.2, cx + cz * es)

	# Búnkeres: entrada en +Z + sendero angosto hacia la plaza del sector
	for raw in _arr(tac.get("bunkers")):
		var d := raw as Dictionary
		var cx := float(d.get("x", 0.0))
		var cz := float(d.get("z", 0.0))
		var hw := float(d.get("width", 10.0)) * 0.5
		var hd := float(d.get("depth", 6.8)) * 0.5
		var rot := deg_to_rad(float(d.get("rotation_deg", 0.0)))
		var fwd := Vector2(sin(rot), cos(rot))
		var center := Vector2(cx, cz)
		_paint_oriented_rect(cx, cz, hw + 0.5, hd + 0.5, rot, 1.5, 0.65, 0.0)
		var door_pt := center + fwd * (hd + 1.6)
		_paint_organic_disc(door_pt.x, door_pt.y, 2.2, 2.0, 0.84, 0.0, cx * 0.7 + cz)
		var near := _nearest_anchor(door_pt, anchors, 55.0)
		if near.x < 1e10:
			_paint_wavy_footpath(door_pt, door_pt + fwd * 2.5, near, 1.75, 0.72, cx - cz)

	# Torres de vigilancia: círculo chico de tierra al pie + sendero ligero
	for raw in _arr(tac.get("watchtowers")):
		var d := raw as Dictionary
		var p := Vector2(float(d.get("x", 0.0)), float(d.get("z", 0.0)))
		_paint_organic_disc(p.x, p.y, 2.3, 2.2, 0.78, 0.0, p.x + p.y)
		var near := _nearest_anchor(p, anchors, 56.0)
		if near.x < 1e10:
			_paint_wavy_footpath(p, p.lerp(near, 0.25), near, 1.45, 0.62, p.x * 0.4 - p.y)

	# Torres de agua: parche de tierra bajo los pilotes
	for raw in _arr(tac.get("water_towers")):
		var d := raw as Dictionary
		_paint_organic_disc(float(d.get("x", 0.0)), float(d.get("z", 0.0)), 3.2, 2.8, 0.72, 0.0, 41.0)

	# Antena de radio y radar: patio operativo justo bajo la base, rodeado de pasto
	for raw in _arr(tac.get("radio_towers")):
		var d := raw as Dictionary
		var bw := float(d.get("base_width", 11.0))
		_paint_organic_disc(float(d.get("x", 0.0)), float(d.get("z", 0.0)), bw * 0.72, 4.2, 0.80, 0.0, 73.0)

	for raw in _arr(tac.get("radar_stations")):
		var d := raw as Dictionary
		var bs := float(d.get("base_size", 12.5))
		_paint_organic_disc(float(d.get("x", 0.0)), float(d.get("z", 0.0)), bs * 0.68, 4.0, 0.80, 0.0, 89.0)

	# Helipuertos: ya tienen su losa de concreto ObjectEngine -> solo borde angosto de tierra/polvo alrededor
	for raw in _arr(tac.get("helipads")):
		var d := raw as Dictionary
		var hs := float(d.get("size", 18.0)) * 0.5
		var rot := deg_to_rad(float(d.get("rotation_deg", 0.0)))
		_paint_oriented_rect(float(d.get("x", 0.0)), float(d.get("z", 0.0)), hs + 1.4, hs + 1.4, rot, 3.6, 0.74, 0.0)

	# Contenedores (nivel suelo): franja mínima de tierra alrededor y acceso en extremos abiertos
	for raw in _arr(tac.get("containers")):
		var d := raw as Dictionary
		if int(d.get("stack_level", 0)) > 0:
			continue
		var cx := float(d.get("x", 0.0))
		var cz := float(d.get("z", 0.0))
		var hl := float(d.get("length", 6.1)) * 0.5
		var rot := deg_to_rad(float(d.get("rotation_deg", 0.0)))
		_paint_oriented_rect(cx, cz, 1.55, hl + 0.5, rot, 1.6, 0.68, 0.0)
		if bool(d.get("open_ends", false)):
			var fwd := Vector2(sin(rot), cos(rot))
			for es: float in [-1.0, 1.0]:
				var ep := Vector2(cx, cz) + fwd * (es * (hl + 2.2))
				_paint_organic_disc(ep.x, ep.y, 1.9, 1.8, 0.82, 0.0, cx + cz * es)

	# Plumas de control militar: parche desgastado de retén (las rodadas llegan por `vehicle_tracks`)
	for raw in _arr(tac.get("barrier_gates")):
		var d := raw as Dictionary
		var cx := float(d.get("x", 0.0))
		var cz := float(d.get("z", 0.0))
		_paint_organic_disc(cx, cz, 2.8, 2.6, 0.70, 0.10, cx)

	# Huecos de puerta (`doorway_gap`) en bardas y barreras: umbral desgastado por paso
	for list_key in ["barrier_lines", "compound_walls"]:
		for raw in _arr(tac.get(list_key)):
			var d := raw as Dictionary
			if not bool(d.get("doorway_gap", false)):
				continue
			var p0 := _v2(d.get("from", [0.0, 0.0]))
			var p1 := _v2(d.get("to", [0.0, 0.0]))
			var mid := (p0 + p1) * 0.5
			_paint_organic_disc(mid.x, mid.y, 2.2, 2.0, 0.80, 0.0, mid.x - mid.y)

	# Cabeceras de puentes: transición natural de tierra/huellas al entrar y salir de las rampas
	for raw in _arr(tac.get("bridges")):
		var d := raw as Dictionary
		var p0 := _v2(d.get("from", [0.0, 0.0]))
		var p1 := _v2(d.get("to", [0.0, 0.0]))
		var dir := (p1 - p0).normalized()
		var bw := float(d.get("width", 11.0))
		var style := "dust_center" if bw >= 11.5 else "grass_center"
		var b_in: Array[Vector2] = [p0 - dir * 11.0, p0 + dir * 2.0]
		var b_out: Array[Vector2] = [p1 - dir * 2.0, p1 + dir * 11.0]
		_paint_vehicle_track(b_in, style, bw, p0.x)
		_paint_vehicle_track(b_out, style, bw, p1.x)


# =============================================================================
# Primitivas de Rasterización en `PackedByteArray` (RG8: R=wear, G=rut)
# =============================================================================

func _paint_vehicle_track(raw_pts: Array[Vector2], style: String, road_width: float, seed_val: float) -> void:
	if raw_pts.size() < 2:
		return
	var pts := _smooth_polyline(raw_pts, 2)

	# Parámetros calibrados para legibilidad en 1P y vista panorámica:
	#   - `grass_center`: 2 surcos oscuros marcados con franja verde de césped al centro
	#   - `dust_center`:  2 surcos oscuros profundos con tierra seca/clara (y matas sueltas) al centro
	var is_heavy := (style == "dust_center" or style == "heavy")
	var half_sep := clampf(road_width * 0.125, 1.32, 1.62) if is_heavy else clampf(road_width * 0.128, 1.25, 1.48)
	var rut_hw := 0.76 if is_heavy else 0.65
	var shoulder_w := 2.45 if is_heavy else 1.75
	var center_wear := 0.50 if is_heavy else 0.05
	var shoulder_wear := 0.66 if is_heavy else 0.44
	var rut_strength := 0.96 if is_heavy else 0.90
	var rut_base_wear := 0.94 if is_heavy else 0.88
	var outer_r := half_sep + rut_hw + shoulder_w + 0.45
	var wobble_amp := 0.22 if is_heavy else 0.18

	var cum_s := 0.0
	for i in range(pts.size() - 1):
		var a := pts[i]
		var b := pts[i + 1]
		var ab := b - a
		var seg_len := ab.length()
		if seg_len < 0.05:
			continue
		var inv_len := 1.0 / seg_len
		var tx := ab.x * inv_len
		var tz := ab.y * inv_len
		# Normal derecha perpendicular al segmento
		var nx := -tz
		var nz := tx

		# Subdividir segmentos largos en ventanas <= 18 m para que el AABB en diagonales sea diminuto
		var sub_count := maxi(1, int(ceil(seg_len / 18.0)))
		var sub_len := seg_len / float(sub_count)
		for si in sub_count:
			var t0 := float(si) / float(sub_count)
			var t1 := float(si + 1) / float(sub_count)
			var sa := a + ab * t0
			var sb := a + ab * t1
			var pad := outer_r + (0.0 if (si > 0 and si < sub_count - 1) else 0.5)
			var x0 := clampi(int(floor((minf(sa.x, sb.x) - pad + _half_x) * _world_to_px_x)), 0, _res - 1)
			var x1 := clampi(int(ceil((maxf(sa.x, sb.x) + pad + _half_x) * _world_to_px_x)), 0, _res - 1)
			var z0 := clampi(int(floor((minf(sa.y, sb.y) - pad + _half_z) * _world_to_px_z)), 0, _res - 1)
			var z1 := clampi(int(ceil((maxf(sa.y, sb.y) + pad + _half_z) * _world_to_px_z)), 0, _res - 1)

			var s_min := float(si) * sub_len - (outer_r if si == 0 else 0.5)
			var s_max := float(si + 1) * sub_len + (outer_r if si == sub_count - 1 else 0.5)
			var inv_rut_hw := 1.0 / maxf(rut_hw, 0.05)
			var inv_sh_w := 1.0 / maxf(shoulder_w, 0.1)

			for pz in range(z0, z1 + 1):
				var wz := -_half_z + (float(pz) + 0.5) * _px_to_world_z
				var dz := wz - a.y
				var row_off := pz * _res * 2
				for px in range(x0, x1 + 1):
					var wx := -_half_x + (float(px) + 0.5) * _px_to_world_x
					var dx := wx - a.x
					var along := dx * tx + dz * tz
					if along < s_min or along > s_max:
						continue
					var end_fade := 1.0
					if along < 0.0:
						var ec := -along
						if ec >= outer_r:
							continue
						end_fade = 1.0 - ec / outer_r
						if i > 0:
							# Unión suave entre segmentos consecutivos
							end_fade = maxf(end_fade, 1.0 - ec / (half_sep + rut_hw + 0.35))
					elif along > seg_len:
						var ec := along - seg_len
						if ec >= outer_r:
							continue
						end_fade = 1.0 - ec / outer_r
						if i < pts.size() - 2:
							end_fade = maxf(end_fade, 1.0 - ec / (half_sep + rut_hw + 0.35))
					end_fade = clampf(end_fade, 0.0, 1.0)

					var signed_lat := dx * nx + dz * nz
					var s_world := cum_s + clampf(along, 0.0, seg_len)
					var wobble := (sin(s_world * 0.085 + seed_val) * 0.68 + sin(s_world * 0.21 + seed_val * 1.7) * 0.32) * wobble_amp
					var lat := absf(signed_lat - wobble)
					if lat >= outer_r:
						continue

					# Perfil de las 2 rodadas paralelas (±half_sep)
					var d_rut := absf(lat - half_sep)
					var rut_v := 0.0
					var wear_v := 0.0
					if d_rut < rut_hw:
						var u := 1.0 - d_rut * inv_rut_hw
						var sm := u * u * (3.0 - 2.0 * u)
						rut_v = sm * rut_strength
						wear_v = maxf(wear_v, sm * rut_base_wear)

					if lat < half_sep:
						# Franja central entre las dos huellas de llanta:
						#   - En `grass_center`: casi 0 -> se ve el césped natural al centro
						#   - En `dust_center`: tierra seca clara (~0.48) distinta al surco oscuro
						var center_t := clampf((half_sep - lat - rut_hw * 0.55) / maxf(half_sep - rut_hw * 0.55, 0.15), 0.0, 1.0)
						var edge_dust := lerpf(shoulder_wear * 0.85, center_wear, center_t)
						wear_v = maxf(wear_v, edge_dust)
					else:
						# Banquina exterior que difumina suavemente hacia el césped
						var sh_d := lat - (half_sep + rut_hw * 0.35)
						if sh_d > 0.0 and sh_d < shoulder_w:
							var su := 1.0 - sh_d * inv_sh_w
							wear_v = maxf(wear_v, su * su * shoulder_wear)

					# En remates de extremo (sin segmento contiguo), atenuar limpio
					var cap_w := end_fade * end_fade * (3.0 - 2.0 * end_fade)
					var bi := row_off + px * 2
					var w_byte := int(clampf(wear_v * cap_w, 0.0, 1.0) * 255.0)
					var r_byte := int(clampf(rut_v * cap_w, 0.0, 1.0) * 255.0)
					if w_byte > _buf[bi]:
						_buf[bi] = w_byte
					if r_byte > _buf[bi + 1]:
						_buf[bi + 1] = r_byte

		cum_s += seg_len


func _paint_wavy_footpath(p0: Vector2, p_mid_hint: Vector2, p1: Vector2, width: float, strength: float, seed_val: float) -> void:
	var dir := p1 - p0
	var dist := dir.length()
	if dist < 2.2:
		return
	var perp := Vector2(-dir.y, dir.x) / dist
	var sway := sin(seed_val * 2.13) * clampf(dist * 0.09, 0.8, 3.6)
	var mid := p0.lerp(p1, 0.52) + perp * sway
	var ctrl := p_mid_hint.lerp(p0.lerp(mid, 0.5), 0.35)
	var fp_pts: Array[Vector2] = [p0, ctrl, mid, p1]
	_paint_footpath(fp_pts, width, strength)


func _paint_footpath(raw_pts: Array[Vector2], width: float, strength: float) -> void:
	if raw_pts.size() < 2:
		return
	var pts := _smooth_polyline(raw_pts, 2)
	var hw := maxf(width * 0.5, 0.45)
	var blend := hw * 1.15
	var outer := hw + blend
	var inv_blend := 1.0 / maxf(blend, 0.1)

	for i in range(pts.size() - 1):
		var a := pts[i]
		var b := pts[i + 1]
		var ab := b - a
		var seg_len := ab.length()
		if seg_len < 0.05:
			continue
		var inv_l2 := 1.0 / (seg_len * seg_len)
		var sub_count := maxi(1, int(ceil(seg_len / 14.0)))
		for si in sub_count:
			var sa := a + ab * (float(si) / float(sub_count))
			var sb := a + ab * (float(si + 1) / float(sub_count))
			var x0 := clampi(int(floor((minf(sa.x, sb.x) - outer + _half_x) * _world_to_px_x)), 0, _res - 1)
			var x1 := clampi(int(ceil((maxf(sa.x, sb.x) + outer + _half_x) * _world_to_px_x)), 0, _res - 1)
			var z0 := clampi(int(floor((minf(sa.y, sb.y) - outer + _half_z) * _world_to_px_z)), 0, _res - 1)
			var z1 := clampi(int(ceil((maxf(sa.y, sb.y) + outer + _half_z) * _world_to_px_z)), 0, _res - 1)
			for pz in range(z0, z1 + 1):
				var wz := -_half_z + (float(pz) + 0.5) * _px_to_world_z
				var row_off := pz * _res * 2
				for px in range(x0, x1 + 1):
					var wx := -_half_x + (float(px) + 0.5) * _px_to_world_x
					var t := clampf(((wx - a.x) * ab.x + (wz - a.y) * ab.y) * inv_l2, 0.0, 1.0)
					var dx := wx - (a.x + ab.x * t)
					var dz := wz - (a.y + ab.y * t)
					var d2 := dx * dx + dz * dz
					if d2 >= outer * outer:
						continue
					var d := sqrt(d2)
					var w := 1.0
					if d > hw:
						var u := 1.0 - (d - hw) * inv_blend
						w = u * u * (3.0 - 2.0 * u)
					var bi := row_off + px * 2
					var wb := int(clampf(w * strength, 0.0, 1.0) * 255.0)
					if wb > _buf[bi]:
						_buf[bi] = wb


func _paint_organic_disc(cx: float, cz: float, radius: float, blend: float, strength: float, rut: float, seed_val: float) -> void:
	var max_r := radius * 1.24 + blend
	var x0 := clampi(int(floor((cx - max_r + _half_x) * _world_to_px_x)), 0, _res - 1)
	var x1 := clampi(int(ceil((cx + max_r + _half_x) * _world_to_px_x)), 0, _res - 1)
	var z0 := clampi(int(floor((cz - max_r + _half_z) * _world_to_px_z)), 0, _res - 1)
	var z1 := clampi(int(ceil((cz + max_r + _half_z) * _world_to_px_z)), 0, _res - 1)
	var inv_blend := 1.0 / maxf(blend, 0.1)

	for pz in range(z0, z1 + 1):
		var wz := -_half_z + (float(pz) + 0.5) * _px_to_world_z
		var dz := wz - cz
		var dz2 := dz * dz
		var row_off := pz * _res * 2
		for px in range(x0, x1 + 1):
			var wx := -_half_x + (float(px) + 0.5) * _px_to_world_x
			var dx := wx - cx
			var d2 := dx * dx + dz2
			if d2 >= max_r * max_r:
				continue
			var d := sqrt(d2)
			var ang := atan2(dz, dx)
			var lobe := 1.0 + sin(ang * 3.0 + seed_val) * 0.13 + cos(ang * 5.0 - seed_val * 1.4) * 0.08
			var eff_r := radius * lobe
			if d >= eff_r + blend:
				continue
			var w := 1.0
			if d > eff_r:
				var u := 1.0 - (d - eff_r) * inv_blend
				w = u * u * (3.0 - 2.0 * u)
			var bi := row_off + px * 2
			var wb := int(clampf(w * strength, 0.0, 1.0) * 255.0)
			if wb > _buf[bi]:
				_buf[bi] = wb
			if rut > 0.005:
				var rb := int(clampf(w * rut, 0.0, 1.0) * 255.0)
				if rb > _buf[bi + 1]:
					_buf[bi + 1] = rb


func _paint_oriented_rect(cx: float, cz: float, hx: float, hz: float, rot: float, blend: float, strength: float, rut: float) -> void:
	var cos_r := cos(rot)
	var sin_r := sin(rot)
	var pad := sqrt(hx * hx + hz * hz) + blend
	var x0 := clampi(int(floor((cx - pad + _half_x) * _world_to_px_x)), 0, _res - 1)
	var x1 := clampi(int(ceil((cx + pad + _half_x) * _world_to_px_x)), 0, _res - 1)
	var z0 := clampi(int(floor((cz - pad + _half_z) * _world_to_px_z)), 0, _res - 1)
	var z1 := clampi(int(ceil((cz + pad + _half_z) * _world_to_px_z)), 0, _res - 1)
	var inv_blend := 1.0 / maxf(blend, 0.1)

	for pz in range(z0, z1 + 1):
		var wz := -_half_z + (float(pz) + 0.5) * _px_to_world_z
		var dz := wz - cz
		var row_off := pz * _res * 2
		for px in range(x0, x1 + 1):
			var wx := -_half_x + (float(px) + 0.5) * _px_to_world_x
			var dx := wx - cx
			var lx := dx * cos_r - dz * sin_r
			var lz := dx * sin_r + dz * cos_r
			var qx := maxf(absf(lx) - hx, 0.0)
			var qz := maxf(absf(lz) - hz, 0.0)
			var d2 := qx * qx + qz * qz
			if d2 >= blend * blend:
				continue
			var w := 1.0
			if d2 > 0.0001:
				var u := 1.0 - sqrt(d2) * inv_blend
				w = u * u * (3.0 - 2.0 * u)
			var bi := row_off + px * 2
			var wb := int(clampf(w * strength, 0.0, 1.0) * 255.0)
			if wb > _buf[bi]:
				_buf[bi] = wb
			if rut > 0.005:
				var rb := int(clampf(w * rut, 0.0, 1.0) * 255.0)
				if rb > _buf[bi + 1]:
					_buf[bi + 1] = rb


# =============================================================================
# Utilidades
# =============================================================================

static func _smooth_polyline(pts: Array[Vector2], iterations: int) -> Array[Vector2]:
	var cur := pts
	if cur.size() <= 2:
		return cur
	for _it in iterations:
		var nxt: Array[Vector2] = [cur[0]]
		for i in range(cur.size() - 1):
			var p0 := cur[i]
			var p1 := cur[i + 1]
			if i > 0:
				nxt.append(p0.lerp(p1, 0.25))
			if i < cur.size() - 2:
				nxt.append(p0.lerp(p1, 0.75))
		nxt.append(cur[cur.size() - 1])
		cur = nxt
	return cur


static func _nearest_anchor(p: Vector2, anchors: Array[Vector2], max_dist: float) -> Vector2:
	var best_d2 := max_dist * max_dist
	var best := Vector2(1e20, 1e20)
	for a in anchors:
		var d2 := p.distance_squared_to(a)
		if d2 < best_d2 and d2 > 4.0:
			best_d2 = d2
			best = a
	return best


static func _arr(v) -> Array:
	var out: Array = []
	if v is Array:
		for item in v:
			if item is Dictionary:
				out.append(item)
	return out


static func _v2(v) -> Vector2:
	if v is Array and v.size() >= 2:
		return Vector2(float(v[0]), float(v[1]))
	if v is Vector2:
		return v
	return Vector2.ZERO


static func _polyline_from(v) -> Array[Vector2]:
	var out: Array[Vector2] = []
	if v is Array:
		for item in v:
			out.append(_v2(item))
	return out
