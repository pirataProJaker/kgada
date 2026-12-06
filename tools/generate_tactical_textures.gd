extends SceneTree
## Genera las 12 texturas PSX (128x128 .png) editables/reemplazables para el
## paquete táctico de ObjectEngine en res://assets/textures/military/tactical/.
## Cualquier archivo puede reemplazarse manualmente por arte propio manteniendo el nombre.

const OUT_DIR := "res://assets/textures/military/tactical"
const SZ := 128


func _init() -> void:
	var abs_dir := ProjectSettings.globalize_path(OUT_DIR)
	DirAccess.make_dir_recursive_absolute(abs_dir)

	_save("bridge_asphalt.png", _make_bridge_asphalt())
	_save("bridge_concrete.png", _make_concrete())
	_save("steel_truss.png", _make_steel_truss())
	_save("steel_red_white.png", _make_tower_hazard())
	_save("container_red.png", _make_container(Color(0.58, 0.19, 0.15)))
	_save("container_blue.png", _make_container(Color(0.17, 0.32, 0.50)))
	_save("container_olive.png", _make_container(Color(0.28, 0.34, 0.21)))
	_save("hesco_bastion.png", _make_hesco())
	_save("hangar_corrugated.png", _make_hangar_metal())
	_save("radar_radome.png", _make_radome())
	_save("flag_atlas.png", _make_flag_atlas())
	_save("helipad_deck.png", _make_helipad())
	_save("roof_terracotta.png", _make_roof_terracotta())

	print("✓ 13 texturas tácticas PSX generadas en ", OUT_DIR)
	quit(0)


func _save(fname: String, img: Image) -> void:
	var path := ProjectSettings.globalize_path(OUT_DIR.path_join(fname))
	var err := img.save_png(path)
	if err != OK:
		printerr("Error guardando ", path, " err=", err)


func _h(x: int, y: int, salt: int) -> float:
	var n: int = ((x & 127) * 374761393 + (y & 127) * 668265263 + salt * 1442695041) & 0x7fffffff
	n = (n ^ (n >> 13)) * 1274126177
	n = (n ^ (n >> 16)) & 0x7fffffff
	return float(n % 1000) / 1000.0


func _q(v: float, steps: float = 24.0) -> float:
	return round(clampf(v, 0.0, 1.0) * steps) / steps


func _make_bridge_asphalt() -> Image:
	var img := Image.create(SZ, SZ, false, Image.FORMAT_RGBA8)
	for y in SZ:
		for x in SZ:
			var g := _h(x, y, 11)
			var g2 := _h(int(x / 2), int(y / 2), 23)
			var base := 0.20 + (g - 0.5) * 0.08 + (g2 - 0.5) * 0.05
			# Rodadas tenues de neumáticos
			var track := exp(-pow((float(x) - 34.0) / 10.0, 2.0)) + exp(-pow((float(x) - 94.0) / 10.0, 2.0))
			base -= track * 0.035
			# Junta transversal de dilatación
			if y == 0 or y == 1:
				base *= 0.65
			var col := Color(_q(base), _q(base * 1.01), _q(base * 1.04), 1.0)
			# Línea central amarilla discontinua
			if abs(x - 64) <= 2 and (y % 64) >= 12 and (y % 64) <= 48:
				var wear := 0.78 + g * 0.22
				col = Color(_q(0.76 * wear), _q(0.62 * wear), _q(0.18 * wear), 1.0)
			# Bordes laterales blancos desgastados
			elif (x >= 5 and x <= 7) or (x >= 120 and x <= 122):
				if g > 0.18:
					col = Color(_q(0.68), _q(0.68), _q(0.66), 1.0)
			img.set_pixel(x, y, col)
	return img


func _make_concrete() -> Image:
	var img := Image.create(SZ, SZ, false, Image.FORMAT_RGBA8)
	for y in SZ:
		for x in SZ:
			var g := _h(x, y, 31)
			var macro := _h(int(x / 8), int(y / 8), 47)
			var streak := sin(float(x) * 0.25 + macro * 2.0) * 0.02
			var base := 0.54 + (g - 0.5) * 0.09 + (macro - 0.5) * 0.10 + streak
			# Juntas de encofrado cada 64 px
			if x == 0 or x == 64 or y == 0 or y == 64:
				base *= 0.74
			elif x == 1 or x == 65 or y == 1 or y == 65:
				base *= 1.06
			# Pequeños orificios de tensor
			if ((x % 32) == 16 and (y % 32) == 16) or ((x % 32) == 17 and (y % 32) == 16):
				base *= 0.55
			# Suciedad sutil en borde inferior
			var grime := 1.0 - maxf(0.0, float(y - 104) / 24.0) * 0.16
			base *= grime
			img.set_pixel(x, y, Color(_q(base * 1.01), _q(base), _q(base * 0.96), 1.0))
	return img


func _make_steel_truss() -> Image:
	var img := Image.create(SZ, SZ, false, Image.FORMAT_RGBA8)
	for y in SZ:
		for x in SZ:
			var g := _h(x, y, 61)
			var m := _h(int(x / 6), int(y / 6), 73)
			var base := 0.27 + (g - 0.5) * 0.06 + (m - 0.5) * 0.07
			# Franja de remaches en bordes superior/inferior
			var rivet := ((x % 16) in [7, 8]) and (y in [6, 7, 120, 121])
			if rivet:
				base += 0.11
			if y in [0, 1, 126, 127] or x in [0, 127]:
				base *= 0.72
			# Puntos sutiles de óxido
			var rust := clampf((m - 0.74) * 2.6, 0.0, 0.55)
			var r := lerpf(base * 0.92, 0.44, rust)
			var gr := lerpf(base * 0.98, 0.24, rust)
			var b := lerpf(base * 1.02, 0.14, rust)
			img.set_pixel(x, y, Color(_q(r), _q(gr), _q(b), 1.0))
	return img


func _make_tower_hazard() -> Image:
	var img := Image.create(SZ, SZ, false, Image.FORMAT_RGBA8)
	for y in SZ:
		var is_red := (int(y / 64) % 2) == 0
		for x in SZ:
			var g := (_h(x, y, 89) - 0.5) * 0.07
			var seam := 0.80 if (y == 0 or y == 64 or x == 0) else 1.0
			if is_red:
				img.set_pixel(x, y, Color(_q((0.76 + g) * seam), _q((0.20 + g * 0.5) * seam), _q((0.14 + g * 0.5) * seam), 1.0))
			else:
				img.set_pixel(x, y, Color(_q((0.86 + g) * seam), _q((0.85 + g) * seam), _q((0.80 + g) * seam), 1.0))
	return img


func _make_container(tint: Color) -> Image:
	var img := Image.create(SZ, SZ, false, Image.FORMAT_RGBA8)
	for y in SZ:
		for x in SZ:
			# Costillas verticales corrugadas cada 16 px
			var phase := x % 16
			var rib := 1.0
			if phase in [0, 1]:
				rib = 0.68
			elif phase in [2, 3]:
				rib = 0.86
			elif phase in [4, 5, 6, 7]:
				rib = 1.12
			elif phase in [8, 9]:
				rib = 0.92
			else:
				rib = 0.80
			# Marco superior e inferior liso
			if y < 10 or y >= 118:
				rib = 0.88 if (y in [0, 9, 118, 127]) else 1.02
			var g := (_h(x, y, 103) - 0.5) * 0.08
			var wear := _h(int(x / 8), int(y / 12), 131)
			var rust := clampf((wear - 0.78) * 2.5, 0.0, 0.50)
			if y > 106:
				rust = maxf(rust, float(y - 106) / 48.0 * 0.45)
			var r := lerpf(tint.r * rib + g, 0.36, rust)
			var gr := lerpf(tint.g * rib + g, 0.20, rust)
			var b := lerpf(tint.b * rib + g, 0.12, rust)
			img.set_pixel(x, y, Color(_q(r), _q(gr), _q(b), 1.0))
	return img


func _make_hesco() -> Image:
	var img := Image.create(SZ, SZ, false, Image.FORMAT_RGBA8)
	for y in SZ:
		for x in SZ:
			var g := (_h(x, y, 151) - 0.5) * 0.08
			var bulge_x := sin((float(x % 16) / 16.0) * PI)
			var bulge_y := sin((float(y % 16) / 16.0) * PI)
			var cloth := 0.88 + bulge_x * bulge_y * 0.18
			var r := 0.66 * cloth + g
			var gr := 0.58 * cloth + g
			var b := 0.42 * cloth + g
			# Malla metálica galvanizada cada 16 px
			if (x % 16) == 0 or (y % 16) == 0:
				r = 0.34; gr = 0.36; b = 0.37
			elif (x % 16) == 1 or (y % 16) == 1:
				r = 0.52; gr = 0.54; b = 0.55
			# Borde de arena/refuerzo grueso
			if y < 6 or y >= 122 or x < 4 or x >= 124:
				r *= 0.82; gr *= 0.82; b *= 0.80
			img.set_pixel(x, y, Color(_q(r), _q(gr), _q(b), 1.0))
	return img


func _make_hangar_metal() -> Image:
	var img := Image.create(SZ, SZ, false, Image.FORMAT_RGBA8)
	for y in SZ:
		for x in SZ:
			var rib := 0.88 + sin(float(x) * TAU / 12.0) * 0.10
			var g := (_h(x, y, 179) - 0.5) * 0.06
			var m := _h(int(x / 10), int(y / 14), 191)
			var base := (0.48 + (m - 0.5) * 0.09) * rib + g
			if y == 64 or y == 0:
				base *= 0.72
			var grime := 1.0 - maxf(0.0, float(y - 98) / 30.0) * 0.22
			base *= grime
			img.set_pixel(x, y, Color(_q(base * 0.96), _q(base * 0.99), _q(base * 1.03), 1.0))
	return img


func _make_radome() -> Image:
	var img := Image.create(SZ, SZ, false, Image.FORMAT_RGBA8)
	for y in SZ:
		for x in SZ:
			var g := (_h(x, y, 211) - 0.5) * 0.035
			var base := 0.84 + g
			# Paneles triangulares/geodésicos sutiles
			var gx := x % 32
			var gy := y % 32
			if gx == 0 or gy == 0 or abs(gx - gy) <= 0:
				base *= 0.82
			img.set_pixel(x, y, Color(_q(base), _q(base * 0.99), _q(base * 0.96), 1.0))
	return img


func _make_flag_atlas() -> Image:
	# Atlas 2x2:
	# [0,0] Azul Alfa | [1,0] Rojo Bravo
	# [0,1] Amarillo Neutral | [1,1] Franjas de peligro negro/amarillo
	var img := Image.create(SZ, SZ, false, Image.FORMAT_RGBA8)
	for y in SZ:
		for x in SZ:
			var wave := sin(float(x) * 0.25 + float(y) * 0.08) * 0.06
			var g := (_h(x, y, 241) - 0.5) * 0.04 + wave
			if x < 64 and y < 64:
				img.set_pixel(x, y, Color(_q(0.16 + g), _q(0.46 + g), _q(0.86 + g), 1.0))
			elif x >= 64 and y < 64:
				img.set_pixel(x, y, Color(_q(0.84 + g), _q(0.20 + g), _q(0.18 + g), 1.0))
			elif x < 64 and y >= 64:
				img.set_pixel(x, y, Color(_q(0.90 + g), _q(0.78 + g), _q(0.18 + g), 1.0))
			else:
				var stripe := (int((x + y) / 10) % 2) == 0
				if stripe:
					img.set_pixel(x, y, Color(_q(0.86 + g), _q(0.70 + g), _q(0.12 + g), 1.0))
				else:
					img.set_pixel(x, y, Color(_q(0.14 + g), _q(0.14 + g), _q(0.15 + g), 1.0))
	return img


func _make_helipad() -> Image:
	var img := Image.create(SZ, SZ, false, Image.FORMAT_RGBA8)
	var c := Vector2(63.5, 63.5)
	for y in SZ:
		for x in SZ:
			var g := (_h(x, y, 277) - 0.5) * 0.07
			var base := 0.28 + g
			if x < 4 or x >= 124 or y < 4 or y >= 124:
				base = 0.45 + g
			var col := Color(_q(base), _q(base * 1.01), _q(base * 1.02), 1.0)
			var d := Vector2(float(x), float(y)).distance_to(c)
			# Anillo amarillo exterior
			if d >= 44.0 and d <= 51.0:
				col = Color(_q(0.86 + g), _q(0.72 + g), _q(0.16 + g), 1.0)
			# Letra H blanca centrada
			var in_left := x >= 42 and x <= 50 and y >= 36 and y <= 91
			var in_right := x >= 77 and x <= 85 and y >= 36 and y <= 91
			var in_bar := x >= 42 and x <= 85 and y >= 59 and y <= 68
			if in_left or in_right or in_bar:
				col = Color(_q(0.88 + g), _q(0.88 + g), _q(0.86 + g), 1.0)
			img.set_pixel(x, y, col)
	return img


func _make_roof_terracotta() -> Image:
	var img := Image.create(SZ, SZ, false, Image.FORMAT_RGBA8)
	var row_h := 16
	var col_w := 16
	for y in SZ:
		var ry := int(y / row_h)
		var ly := y % row_h
		var x_off := (ry % 2) * 8
		for x in SZ:
			var sx := (x + x_off) & 127
			var cx := int(sx / col_w)
			var lx := sx % col_w
			var tile_var := (_h(cx, ry, 311) - 0.5) * 0.14
			var grain := (_h(x, y, 317) - 0.5) * 0.06
			# Curvatura cilíndrica de teja española (más clara en cresta, oscura en canal)
			var u := float(lx) / float(col_w)
			var arch := sin(u * PI)
			# Sombra de solape horizontal entre hileras de tejas
			var v := float(ly) / float(row_h)
			var lip := 0.58 if ly == 0 else (0.78 if ly == 1 else (0.94 + v * 0.10))
			var shade := (0.74 + arch * 0.32) * lip
			var r := _q((0.64 + tile_var + grain) * shade)
			var g := _q((0.28 + tile_var * 0.65 + grain * 0.6) * shade)
			var b := _q((0.18 + tile_var * 0.45 + grain * 0.5) * shade)
			img.set_pixel(x, y, Color(r, g, b, 1.0))
	return img
