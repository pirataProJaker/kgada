extends RefCounted
class_name SectorForgeTextures
## Carga y caché de texturas PSX para SectorForge, incluyendo generador procedural
## de textura de roca de acantilado PSX (64x64) para que cualquier mapa tenga
## paredes rocosas nítidas incluso sin asignar una textura externa.

static var _cache: Dictionary = {} # key -> Texture2D


static func load_or_fallback(path: String, fallback_kind: String) -> Texture2D:
	if not path.is_empty() and ResourceLoader.exists(path):
		var tex := load(path) as Texture2D
		if tex != null:
			return tex
	return get_procedural_texture(fallback_kind)


static func get_procedural_texture(kind: String) -> Texture2D:
	var key := "proc_" + kind
	if _cache.has(key):
		return _cache[key] as Texture2D

	var img := Image.create(64, 64, false, Image.FORMAT_RGBA8)
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(key)

	match kind:
		"rock":
			# Roca de acantilado orgánica estilo PS1 (ruido periódico 4D sin costuras + vetas irregulares)
			var n_macro := FastNoiseLite.new()
			n_macro.seed = 4109
			n_macro.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
			n_macro.fractal_type = FastNoiseLite.FRACTAL_FBM
			n_macro.fractal_octaves = 4
			var n_crack := FastNoiseLite.new()
			n_crack.seed = 8821
			n_crack.noise_type = FastNoiseLite.TYPE_CELLULAR
			n_crack.cellular_return_type = FastNoiseLite.RETURN_DISTANCE2_SUB
			var tex_sz := 128
			img = Image.create(tex_sz, tex_sz, false, Image.FORMAT_RGBA8)
			for y in tex_sz:
				var ay := (float(y) / float(tex_sz)) * TAU
				for x in tex_sz:
					var ax := (float(x) / float(tex_sz)) * TAU
					# Muestreo toroidal 3D/aproximado continuo para tileo sin costuras
					var cx := cos(ax) * 1.4
					var sx := sin(ax) * 1.4
					var cy := cos(ay) * 2.2
					var sy := sin(ay) * 2.2
					var macro := n_macro.get_noise_3d(cx + cy * 0.35, sx - sy * 0.35, cy * 1.2 + sy * 0.8)
					var mid_n := n_macro.get_noise_3d(cx * 2.4 - sy * 0.6, cy * 2.4 + sx * 0.6, (sx + sy) * 1.9) * 0.11
					var cell := n_crack.get_noise_3d(cx * 2.1, sx * 2.1, cy * 2.1 + sy * 2.1)
					var crack_shade := clampf(0.72 + (cell + 0.5) * 0.38, 0.50, 1.06)
					var grain := (_tile_hash(x, y, 17) - 0.5) * 0.08
					var base := clampf((0.46 + macro * 0.20 + mid_n + grain) * crack_shade, 0.16, 0.74)
					# Cuantización sutil PSX + variación tonal fría/cálida en veta rocosa
					base = round(base * 20.0) / 20.0
					var tint_w := macro * 0.05
					img.set_pixel(x, y, Color(base + tint_w, base + tint_w * 0.35, base - tint_w * 0.45, 1.0))
		"pad":
			# Grava / concreto militar PS1 sutil
			for y in 64:
				for x in 64:
					var h := _tile_hash(x, y, 91)
					var seam := 0.86 if (x % 32 == 0 or y % 32 == 0) else 1.0
					var v := clampf((0.54 + (h - 0.5) * 0.10) * seam, 0.30, 0.74)
					img.set_pixel(x, y, Color(v, v * 0.99, v * 0.96, 1.0))
		"dirt":
			for y in 64:
				for x in 64:
					var h := _tile_hash(x, y, 31)
					var v := 0.36 + (h - 0.5) * 0.12
					img.set_pixel(x, y, Color(v * 1.15, v * 0.90, v * 0.64, 1.0))
		_:
			# grass fallback
			for y in 64:
				for x in 64:
					var h := _tile_hash(x, y, 7)
					var v := 0.34 + (h - 0.5) * 0.12
					img.set_pixel(x, y, Color(v * 0.75, v * 1.15, v * 0.62, 1.0))

	var tex := ImageTexture.create_from_image(img)
	_cache[key] = tex
	return tex


static func _tile_hash(x: int, y: int, salt: int) -> float:
	var n: int = ((x & 63) * 374761393 + (y & 63) * 668265263 + salt * 1442695041) & 0x7fffffff
	n = (n ^ (n >> 13)) * 1274126177
	n = (n ^ (n >> 16)) & 0x7fffffff
	return float(n % 1000) / 1000.0
