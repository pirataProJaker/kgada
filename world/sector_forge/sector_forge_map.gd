extends Node3D
class_name SectorForgeMap
## Nodo raíz de un mapa finito generado de una sola vez por SectorForge.
## Expone un contrato limpio e independiente del modo de juego para consultar
## altura, pendiente, límites jugables, HQs, banderas y vista cenital 2D.

var blueprint: SectorForgeBlueprint = null
var heightfield: SectorForgeHeightfield = null
var build_stats: Dictionary = {}

var terrain_sectors_root: Node3D = null
var terrain_collision_body: StaticBody3D = null
var water_root: Node3D = null
var vegetation_root: Node3D = null
var gameplay_root: Node3D = null
var custom_layers_root: Node3D = null


func get_height_at(world_x: float, world_z: float) -> float:
	if heightfield == null:
		return 0.0
	return heightfield.sample_height(world_x, world_z)


func get_normal_at(world_x: float, world_z: float) -> Vector3:
	if heightfield == null:
		return Vector3.UP
	return heightfield.sample_normal(world_x, world_z)


func get_slope_deg_at(world_x: float, world_z: float) -> float:
	if heightfield == null:
		return 0.0
	return heightfield.sample_slope_deg(world_x, world_z)


func is_inside_playable_bounds(world_pos: Vector3) -> bool:
	if heightfield == null:
		return true
	var margin := 16.0
	if blueprint != null and blueprint.gameplay.has("playable_margin"):
		margin = float(blueprint.gameplay.get("playable_margin", 16.0))
	return heightfield.is_in_bounds(world_pos.x, world_pos.z, margin)


func get_capture_points() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if blueprint == null:
		return out
	var raw_pts = blueprint.gameplay.get("capture_points", [])
	if not (raw_pts is Array):
		return out
	for item in raw_pts:
		if not (item is Dictionary):
			continue
		var d := (item as Dictionary).duplicate(true)
		var x := float(d.get("x", 0.0))
		var z := float(d.get("z", 0.0))
		d["position"] = Vector3(x, get_height_at(x, z), z)
		out.append(d)
	return out


func get_team_hq(team_key: String) -> Vector3:
	if blueprint == null:
		return Vector3.ZERO
	var hq = blueprint.gameplay.get(team_key, null)
	if hq is Dictionary:
		var x := float((hq as Dictionary).get("x", 0.0))
		var z := float((hq as Dictionary).get("z", 0.0))
		return Vector3(x, get_height_at(x, z), z)
	return Vector3.ZERO


func get_team_spawns(team_key: String, count: int = 8, radius: float = 12.0) -> Array[Vector3]:
	var center := get_team_hq(team_key)
	var out: Array[Vector3] = []
	for i in maxi(count, 1):
		var ang := (float(i) / float(maxi(count, 1))) * TAU
		var sx := center.x + cos(ang) * radius
		var sz := center.z + sin(ang) * radius
		out.append(Vector3(sx, get_height_at(sx, sz) + 0.1, sz))
	return out


func get_build_stats() -> Dictionary:
	return build_stats.duplicate(true)


## Genera una vista cenital 2D (minimapa táctico con relieve sombreado, roca en acantilados,
## zonas aplanadas, agua y marcadores de HQ/banderas) para inspección rápida o UI de despliegue.
func export_topdown_preview(size_px: int = 512) -> Image:
	var img := Image.create(size_px, size_px, false, Image.FORMAT_RGBA8)
	if heightfield == null or blueprint == null:
		img.fill(Color(0.15, 0.15, 0.18))
		return img

	var biome := blueprint.biome
	var rock_start := float(biome.get("rock_slope_start_deg", 28.0))
	var rock_full := float(biome.get("rock_slope_full_deg", 42.0))
	var dirt_start := float(biome.get("dirt_slope_start_deg", 15.0))
	var has_w := blueprint.has_water
	var wl := blueprint.water_level
	var light_dir := Vector3(-0.55, 0.72, -0.42).normalized()

	for py in size_px:
		var vz := (float(py) / float(size_px - 1) - 0.5) * heightfield.size_z
		for px in size_px:
			var vx := (float(px) / float(size_px - 1) - 0.5) * heightfield.size_x
			var h := heightfield.sample_height(vx, vz)
			var n := heightfield.sample_normal(vx, vz)
			var slope := rad_to_deg(acos(clampf(n.y, -1.0, 1.0)))
			var shade := clampf(0.45 + 0.65 * maxf(n.dot(light_dir), 0.0), 0.35, 1.15)

			var col: Color
			if has_w and h < wl:
				var depth_f := clampf((wl - h) / 6.0, 0.0, 1.0)
				col = Color(0.18, 0.42, 0.56).lerp(Color(0.08, 0.20, 0.34), depth_f)
			else:
				var gx := clampi(int(round((vx + heightfield.half_x) / heightfield.cell_size)), 0, heightfield.grid_w - 1)
				var gz := clampi(int(round((vz + heightfield.half_z) / heightfield.cell_size)), 0, heightfield.grid_d - 1)
				var idx := gz * heightfield.grid_w + gx
				var sid := heightfield.surface_ids[idx]
				var sstr := heightfield.surface_strengths[idx]

				var base_c := Color(0.30, 0.48, 0.24)
				if slope >= rock_start:
					var rf := clampf((slope - rock_start) / maxf(rock_full - rock_start, 1.0), 0.0, 1.0)
					base_c = Color(0.46, 0.38, 0.28).lerp(Color(0.48, 0.48, 0.50), rf)
				elif slope >= dirt_start:
					var df := clampf((slope - dirt_start) / maxf(rock_start - dirt_start, 1.0), 0.0, 1.0)
					base_c = base_c.lerp(Color(0.46, 0.38, 0.28), df)

				if sid == SectorForgeHeightfield.SurfaceId.PAD:
					base_c = base_c.lerp(Color(0.62, 0.62, 0.60), sstr)
				elif sid == SectorForgeHeightfield.SurfaceId.DIRT:
					base_c = base_c.lerp(Color(0.54, 0.42, 0.28), sstr)
				elif sid == SectorForgeHeightfield.SurfaceId.ROCK:
					base_c = base_c.lerp(Color(0.46, 0.46, 0.48), sstr)

				# Curvas de nivel cada 5 m para lectura táctica instantánea
				var contour := absf(fposmod(h, 5.0))
				if contour < 0.22:
					shade *= 0.88
				col = Color(base_c.r * shade, base_c.g * shade, base_c.b * shade, 1.0)

			img.set_pixel(px, py, col)

	# Dibujar marcadores de HQ y Banderas
	_draw_dot(img, get_team_hq("hq_alpha"), 7, Color(0.20, 0.55, 1.0))
	_draw_dot(img, get_team_hq("hq_bravo"), 7, Color(0.95, 0.24, 0.22))
	for cp in get_capture_points():
		_draw_dot(img, cp["position"] as Vector3, 6, Color(1.0, 0.88, 0.20))

	return img


func _draw_dot(img: Image, world_pos: Vector3, radius_px: int, color: Color) -> void:
	if world_pos == Vector3.ZERO and not blueprint.gameplay.has("capture_points"):
		return
	var w := img.get_width()
	var h := img.get_height()
	var cx := int(round((world_pos.x / heightfield.size_x + 0.5) * float(w - 1)))
	var cy := int(round((world_pos.z / heightfield.size_z + 0.5) * float(h - 1)))
	for dy in range(-radius_px - 1, radius_px + 2):
		for dx in range(-radius_px - 1, radius_px + 2):
			var px := cx + dx
			var py := cy + dy
			if px < 0 or px >= w or py < 0 or py >= h:
				continue
			var d2 := dx * dx + dy * dy
			if d2 <= radius_px * radius_px:
				img.set_pixel(px, py, color)
			elif d2 <= (radius_px + 1) * (radius_px + 1):
				img.set_pixel(px, py, Color(0.08, 0.08, 0.10))
