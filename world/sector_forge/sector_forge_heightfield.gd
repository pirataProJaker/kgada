extends RefCounted
class_name SectorForgeHeightfield
## Núcleo matemático puro de SectorForge (sin dependencia de nodos ni SceneTree).
## Evaluado una sola vez al cargar la partida; su diseño en arrays planos
## (PackedFloat32Array / PackedByteArray) permite portarlo 1:1 a Rust si en el
## futuro se requieren mapas gigantes (1+ km) en <30 ms.
##
## Extensible mediante `SectorForgeHeightfield.register_op("mi_op", callable)`
## para añadir nuevas primitivas (terrazas, diques, canales escalonados, etc.)
## sin modificar el núcleo.

enum SurfaceId {
	AUTO = 0,
	GRASS = 1,
	DIRT = 2,
	ROCK = 3,
	PAD = 4,
}

static var _custom_ops: Dictionary = {} # op_type (String) -> Callable(hf, op_dict)

var size_x: float = 512.0
var size_z: float = 512.0
var cell_size: float = 4.0
var cells_x: int = 128
var cells_z: int = 128
var grid_w: int = 129
var grid_d: int = 129
var half_x: float = 256.0
var half_z: float = 256.0

var heights: PackedFloat32Array = PackedFloat32Array()
var surface_ids: PackedByteArray = PackedByteArray()
var surface_strengths: PackedFloat32Array = PackedFloat32Array()
var flat_mask: PackedFloat32Array = PackedFloat32Array()

var min_height: float = 0.0
var max_height: float = 0.0


static func register_op(op_type: String, handler: Callable) -> void:
	_custom_ops[op_type] = handler


static func unregister_op(op_type: String) -> void:
	_custom_ops.erase(op_type)


static func parse_surface_name(name_str: String) -> int:
	match name_str.to_lower():
		"grass", "pasto":
			return SurfaceId.GRASS
		"dirt", "tierra", "path", "camino":
			return SurfaceId.DIRT
		"rock", "roca", "cliff":
			return SurfaceId.ROCK
		"pad", "concrete", "concreto", "gravel", "asphalt", "sand", "arena":
			return SurfaceId.PAD
		_:
			return SurfaceId.AUTO


func generate_from_blueprint(bp: SectorForgeBlueprint) -> void:
	cell_size = bp.cell_size
	var grid_div := maxi(bp.sector_grid, 1)
	# Ajustar el número de celdas al múltiplo más cercano de sector_grid para partición exacta sin costuras
	var raw_cx := maxi(grid_div, int(round(bp.size_x / cell_size)))
	var raw_cz := maxi(grid_div, int(round(bp.size_z / cell_size)))
	cells_x = int(ceil(float(raw_cx) / float(grid_div))) * grid_div
	cells_z = int(ceil(float(raw_cz) / float(grid_div))) * grid_div
	size_x = float(cells_x) * cell_size
	size_z = float(cells_z) * cell_size
	grid_w = cells_x + 1
	grid_d = cells_z + 1
	half_x = size_x * 0.5
	half_z = size_z * 0.5

	var total := grid_w * grid_d
	heights.resize(total)
	heights.fill(bp.base_height)
	surface_ids.resize(total)
	surface_ids.fill(SurfaceId.AUTO)
	surface_strengths.resize(total)
	surface_strengths.fill(0.0)
	flat_mask.resize(total)
	flat_mask.fill(0.0)

	# Capa 1: Escultura de relieve (montañas, cordilleras, acantilados, canales/ríos, cráteres, ruido)
	for op_raw in bp.terrain_ops:
		if not (op_raw is Dictionary):
			continue
		var op := op_raw as Dictionary
		var op_type := str(op.get("type", "")).to_lower()
		match op_type:
			"hill":
				_apply_hill(op)
			"ridge":
				_apply_ridge(op)
			"plateau", "cliff":
				_apply_plateau(op)
			"channel", "river", "canal", "valley", "trench":
				_apply_channel(op)
			"crater":
				_apply_crater(op)
			"noise":
				_apply_noise(op, bp.map_seed)
			_:
				if _custom_ops.has(op_type):
					(_custom_ops[op_type] as Callable).call(self, op)
				else:
					push_warning("[SectorForgeHeightfield] Operación desconocida: '%s'" % op_type)

	# Capa 2: Zonas aplanadas (con talud suave automático + máscara para evitar árboles)
	for fz_raw in bp.flatten_zones:
		if not (fz_raw is Dictionary):
			continue
		var fz := fz_raw as Dictionary
		var ftype := str(fz.get("type", "rect")).to_lower()
		match ftype:
			"rect":
				_apply_flatten_rect(fz)
			"circle":
				_apply_flatten_circle(fz)
			"path", "road":
				_apply_flatten_path(fz)

	# Capa 3: Zonas pintadas (textura manual sin modificar altura)
	for pz_raw in bp.paint_zones:
		if not (pz_raw is Dictionary):
			continue
		_apply_paint_zone(pz_raw as Dictionary)

	_recompute_height_bounds()


func _recompute_height_bounds() -> void:
	if heights.is_empty():
		min_height = 0.0
		max_height = 0.0
		return
	var mn := heights[0]
	var mx := heights[0]
	for h in heights:
		if h < mn:
			mn = h
		if h > mx:
			mx = h
	min_height = mn
	max_height = mx


func grid_to_world_x(gx: int) -> float:
	return -half_x + float(gx) * cell_size


func grid_to_world_z(gz: int) -> float:
	return -half_z + float(gz) * cell_size


func _world_bounds_to_grid(min_wx: float, max_wx: float, min_wz: float, max_wz: float) -> Vector4i:
	var x0 := clampi(int(floor((min_wx + half_x) / cell_size)) - 1, 0, grid_w - 1)
	var x1 := clampi(int(ceil((max_wx + half_x) / cell_size)) + 1, 0, grid_w - 1)
	var z0 := clampi(int(floor((min_wz + half_z) / cell_size)) - 1, 0, grid_d - 1)
	var z1 := clampi(int(ceil((max_wz + half_z) / cell_size)) + 1, 0, grid_d - 1)
	return Vector4i(x0, x1, z0, z1)


func is_in_bounds(world_x: float, world_z: float, margin: float = 0.0) -> bool:
	return absf(world_x) <= (half_x - margin) and absf(world_z) <= (half_z - margin)


func sample_height(world_x: float, world_z: float) -> float:
	if heights.is_empty():
		return 0.0
	var fx := clampf((world_x + half_x) / cell_size, 0.0, float(grid_w - 1))
	var fz := clampf((world_z + half_z) / cell_size, 0.0, float(grid_d - 1))
	var x0 := mini(int(floor(fx)), grid_w - 2)
	var z0 := mini(int(floor(fz)), grid_d - 2)
	var tx := fx - float(x0)
	var tz := fz - float(z0)
	var row0 := z0 * grid_w
	var row1 := (z0 + 1) * grid_w
	var h00 := heights[row0 + x0]
	var h10 := heights[row0 + x0 + 1]
	var h01 := heights[row1 + x0]
	var h11 := heights[row1 + x0 + 1]
	var hx0 := lerpf(h00, h10, tx)
	var hx1 := lerpf(h01, h11, tx)
	return lerpf(hx0, hx1, tz)


func sample_flat_mask(world_x: float, world_z: float) -> float:
	if flat_mask.is_empty():
		return 0.0
	var gx := clampi(int(round((world_x + half_x) / cell_size)), 0, grid_w - 1)
	var gz := clampi(int(round((world_z + half_z) / cell_size)), 0, grid_d - 1)
	return flat_mask[gz * grid_w + gx]


func get_vertex_normal(gx: int, gz: int) -> Vector3:
	var xm := maxi(gx - 1, 0)
	var xp := mini(gx + 1, grid_w - 1)
	var zm := maxi(gz - 1, 0)
	var zp := mini(gz + 1, grid_d - 1)
	var dx := float(xp - xm) * cell_size
	var dz := float(zp - zm) * cell_size
	var dhx := (heights[gz * grid_w + xp] - heights[gz * grid_w + xm]) / maxf(dx, 0.001)
	var dhz := (heights[zp * grid_w + gx] - heights[zm * grid_w + gx]) / maxf(dz, 0.001)
	return Vector3(-dhx, 1.0, -dhz).normalized()


func sample_normal(world_x: float, world_z: float) -> Vector3:
	var eps := cell_size * 0.5
	var hl := sample_height(world_x - eps, world_z)
	var hr := sample_height(world_x + eps, world_z)
	var hd := sample_height(world_x, world_z - eps)
	var hu := sample_height(world_x, world_z + eps)
	return Vector3(hl - hr, 2.0 * eps, hd - hu).normalized()


func sample_slope_deg(world_x: float, world_z: float) -> float:
	var n := sample_normal(world_x, world_z)
	return rad_to_deg(acos(clampf(n.y, -1.0, 1.0)))


func paint_vertex(idx: int, surf_id: int, strength: float) -> void:
	if surf_id == SurfaceId.AUTO or strength <= 0.001:
		return
	var clamped := clampf(strength, 0.0, 1.0)
	if clamped >= surface_strengths[idx] or surface_ids[idx] == surf_id:
		surface_ids[idx] = surf_id
		surface_strengths[idx] = maxf(surface_strengths[idx], clamped)


# =============================================================================
# Primitivas de Escultura de Relieve
# =============================================================================

func _apply_hill(op: Dictionary) -> void:
	var cx := float(op.get("x", 0.0))
	var cz := float(op.get("z", 0.0))
	var radius := maxf(float(op.get("radius", 60.0)), 1.0)
	var height := float(op.get("height", 20.0))
	var sharpness := clampf(float(op.get("sharpness", 1.2)), 0.3, 4.0)
	var mode := str(op.get("mode", "add")).to_lower()
	var b := _world_bounds_to_grid(cx - radius, cx + radius, cz - radius, cz + radius)
	var r2 := radius * radius

	for gz in range(b.z, b.w + 1):
		var wz := grid_to_world_z(gz)
		var dz := wz - cz
		var dz2 := dz * dz
		var row := gz * grid_w
		for gx in range(b.x, b.y + 1):
			var wx := grid_to_world_x(gx)
			var dx := wx - cx
			var d2 := dx * dx + dz2
			if d2 >= r2:
				continue
			var u := sqrt(d2) / radius
			var falloff := pow(0.5 * (1.0 + cos(PI * u)), sharpness)
			var idx := row + gx
			var delta := height * falloff
			if mode == "max":
				heights[idx] = maxf(heights[idx], delta)
			else:
				heights[idx] += delta


func _apply_ridge(op: Dictionary) -> void:
	var p0 := _vec2_from(op.get("from", [-100.0, 0.0]))
	var p1 := _vec2_from(op.get("to", [100.0, 0.0]))
	var width := maxf(float(op.get("width", 45.0)), 1.0)
	var height := float(op.get("height", 24.0))
	var sharpness := clampf(float(op.get("sharpness", 1.35)), 0.4, 4.0)
	var mode := str(op.get("mode", "add")).to_lower()

	var min_wx := minf(p0.x, p1.x) - width
	var max_wx := maxf(p0.x, p1.x) + width
	var min_wz := minf(p0.y, p1.y) - width
	var max_wz := maxf(p0.y, p1.y) + width
	var b := _world_bounds_to_grid(min_wx, max_wx, min_wz, max_wz)
	var ab := p1 - p0
	var ab_len2 := maxf(ab.length_squared(), 0.0001)

	for gz in range(b.z, b.w + 1):
		var wz := grid_to_world_z(gz)
		var row := gz * grid_w
		for gx in range(b.x, b.y + 1):
			var wx := grid_to_world_x(gx)
			var ap := Vector2(wx - p0.x, wz - p0.y)
			var t := clampf(ap.dot(ab) / ab_len2, 0.0, 1.0)
			var closest := p0 + ab * t
			var dist := Vector2(wx, wz).distance_to(closest)
			if dist >= width:
				continue
			var u := dist / width
			var w_profile := pow(0.5 * (1.0 + cos(PI * u)), sharpness)
			# Leve caída en los extremos para remates orgánicos
			var end_taper := smoothstep(0.0, 0.14, t) * smoothstep(1.0, 0.86, t)
			var delta := height * w_profile * lerpf(0.35, 1.0, end_taper)
			var idx := row + gx
			if mode == "max":
				heights[idx] = maxf(heights[idx], delta)
			else:
				heights[idx] += delta


func _apply_plateau(op: Dictionary) -> void:
	var shape := str(op.get("shape", "rect")).to_lower()
	var cx := float(op.get("x", 0.0))
	var cz := float(op.get("z", 0.0))
	var height := float(op.get("height", 18.0))
	var cliff_w := maxf(float(op.get("cliff_width", 10.0)), 1.0)
	var mode := str(op.get("mode", "max")).to_lower()
	var rot := deg_to_rad(float(op.get("rotation_deg", 0.0)))
	var cos_r := cos(-rot)
	var sin_r := sin(-rot)

	var hx := float(op.get("size_x", 80.0)) * 0.5
	var hz := float(op.get("size_z", 60.0)) * 0.5
	var radius := float(op.get("radius", 45.0))
	var pad := (radius if shape == "circle" else sqrt(hx * hx + hz * hz)) + cliff_w
	var b := _world_bounds_to_grid(cx - pad, cx + pad, cz - pad, cz + pad)

	for gz in range(b.z, b.w + 1):
		var wz := grid_to_world_z(gz)
		var row := gz * grid_w
		for gx in range(b.x, b.y + 1):
			var wx := grid_to_world_x(gx)
			var dist := 0.0
			if shape == "circle":
				dist = maxf(0.0, Vector2(wx - cx, wz - cz).length() - radius)
			else:
				var dx := wx - cx
				var dz := wz - cz
				var lx := dx * cos_r - dz * sin_r
				var lz := dx * sin_r + dz * cos_r
				var qx := maxf(absf(lx) - hx, 0.0)
				var qz := maxf(absf(lz) - hz, 0.0)
				dist = sqrt(qx * qx + qz * qz)
			if dist >= cliff_w:
				continue
			var u := dist / cliff_w
			var w := 1.0 - _smootherstep(0.0, 1.0, u)
			var idx := row + gx
			if mode == "add":
				heights[idx] += height * w
			elif mode == "set":
				heights[idx] = lerpf(heights[idx], height, w)
			else:
				heights[idx] = maxf(heights[idx], lerpf(heights[idx], height, w))


func _apply_channel(op: Dictionary) -> void:
	# Talla un río, canal, trinchera o valle a lo largo de una polilínea `points`.
	var pts := _polyline_from(op.get("points", []))
	if pts.size() < 2:
		return
	var width := maxf(float(op.get("width", 14.0)), 1.0)
	var bank_w := maxf(float(op.get("bank_width", 12.0)), 1.0)
	var depth := float(op.get("depth", 5.5))
	var mode := str(op.get("mode", "carve")).to_lower() # "carve" (resta) o "target_bed" (cota fija de lecho)
	var bed_height := float(op.get("bed_height", -3.5))
	var surf_id := parse_surface_name(str(op.get("surface", "auto")))

	var half_w := width * 0.5
	var total_r := half_w + bank_w
	var aabb := _polyline_bounds(pts, total_r)
	var b := _world_bounds_to_grid(aabb.x, aabb.y, aabb.z, aabb.w)

	for gz in range(b.z, b.w + 1):
		var wz := grid_to_world_z(gz)
		var row := gz * grid_w
		for gx in range(b.x, b.y + 1):
			var wx := grid_to_world_x(gx)
			var d := _dist_to_polyline(Vector2(wx, wz), pts)
			if d >= total_r:
				continue
			var factor := 1.0
			if d > half_w:
				factor = 1.0 - _smootherstep(0.0, 1.0, (d - half_w) / bank_w)
			var idx := row + gx
			if mode == "target_bed":
				heights[idx] = minf(heights[idx], lerpf(heights[idx], bed_height, factor))
			else:
				heights[idx] -= depth * factor
			if surf_id != SurfaceId.AUTO:
				paint_vertex(idx, surf_id, factor)


func _apply_crater(op: Dictionary) -> void:
	var cx := float(op.get("x", 0.0))
	var cz := float(op.get("z", 0.0))
	var radius := maxf(float(op.get("radius", 18.0)), 1.0)
	var depth := float(op.get("depth", 4.0))
	var rim_h := float(op.get("rim_height", 1.2))
	var outer := radius * 1.45
	var b := _world_bounds_to_grid(cx - outer, cx + outer, cz - outer, cz + outer)

	for gz in range(b.z, b.w + 1):
		var wz := grid_to_world_z(gz)
		var row := gz * grid_w
		for gx in range(b.x, b.y + 1):
			var wx := grid_to_world_x(gx)
			var d := Vector2(wx - cx, wz - cz).length()
			if d >= outer:
				continue
			var idx := row + gx
			if d < radius:
				var u := d / radius
				heights[idx] -= depth * (1.0 - u * u)
			var rim_u := absf(d - radius) / (radius * 0.45)
			if rim_u < 1.0 and rim_h > 0.0:
				heights[idx] += rim_h * 0.5 * (1.0 + cos(PI * rim_u))


func _apply_noise(op: Dictionary, default_seed: int) -> void:
	var amp := float(op.get("amplitude", 1.2))
	var freq := maxf(float(op.get("frequency", 0.015)), 0.0005)
	var octaves := clampi(int(op.get("octaves", 3)), 1, 5)
	var nseed := int(op.get("seed", default_seed))
	var noise := FastNoiseLite.new()
	noise.seed = nseed
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = freq
	noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	noise.fractal_octaves = octaves

	for gz in grid_d:
		var wz := grid_to_world_z(gz)
		var row := gz * grid_w
		for gx in grid_w:
			var wx := grid_to_world_x(gx)
			heights[row + gx] += noise.get_noise_2d(wx, wz) * amp


# =============================================================================
# Zonas Aplanadas con Talud Automático y Pintado de Superficie
# =============================================================================

func _apply_flatten_rect(fz: Dictionary) -> void:
	var cx := float(fz.get("x", 0.0))
	var cz := float(fz.get("z", 0.0))
	var hx := maxf(float(fz.get("size_x", 80.0)) * 0.5, 1.0)
	var hz := maxf(float(fz.get("size_z", 80.0)) * 0.5, 1.0)
	var blend_w := maxf(float(fz.get("blend_width", 18.0)), 1.0)
	var rot := deg_to_rad(float(fz.get("rotation_deg", 0.0)))
	var cos_r := cos(-rot)
	var sin_r := sin(-rot)
	var target_h := sample_height(cx, cz) if str(fz.get("target_height", "auto")) == "auto" else float(fz.get("target_height", 0.0))
	var surf_id := parse_surface_name(str(fz.get("surface", "auto")))
	var pad := sqrt(hx * hx + hz * hz) + blend_w
	var b := _world_bounds_to_grid(cx - pad, cx + pad, cz - pad, cz + pad)

	for gz in range(b.z, b.w + 1):
		var wz := grid_to_world_z(gz)
		var row := gz * grid_w
		for gx in range(b.x, b.y + 1):
			var wx := grid_to_world_x(gx)
			var dx := wx - cx
			var dz := wz - cz
			var lx := dx * cos_r - dz * sin_r
			var lz := dx * sin_r + dz * cos_r
			var qx := maxf(absf(lx) - hx, 0.0)
			var qz := maxf(absf(lz) - hz, 0.0)
			var dist := sqrt(qx * qx + qz * qz)
			if dist >= blend_w:
				continue
			var w := 1.0 - _smootherstep(0.0, 1.0, dist / blend_w)
			var idx := row + gx
			heights[idx] = lerpf(heights[idx], target_h, w)
			flat_mask[idx] = maxf(flat_mask[idx], w)
			if surf_id != SurfaceId.AUTO:
				var paint_w := 1.0 if dist <= 0.5 else clampf(1.0 - dist / (blend_w * 0.45), 0.0, 1.0)
				paint_vertex(idx, surf_id, paint_w)


func _apply_flatten_circle(fz: Dictionary) -> void:
	var cx := float(fz.get("x", 0.0))
	var cz := float(fz.get("z", 0.0))
	var radius := maxf(float(fz.get("radius", 40.0)), 1.0)
	var blend_w := maxf(float(fz.get("blend_width", 16.0)), 1.0)
	var target_h := sample_height(cx, cz) if str(fz.get("target_height", "auto")) == "auto" else float(fz.get("target_height", 0.0))
	var surf_id := parse_surface_name(str(fz.get("surface", "auto")))
	var outer := radius + blend_w
	var b := _world_bounds_to_grid(cx - outer, cx + outer, cz - outer, cz + outer)

	for gz in range(b.z, b.w + 1):
		var wz := grid_to_world_z(gz)
		var row := gz * grid_w
		for gx in range(b.x, b.y + 1):
			var wx := grid_to_world_x(gx)
			var d := Vector2(wx - cx, wz - cz).length()
			if d >= outer:
				continue
			var dist := maxf(0.0, d - radius)
			var w := 1.0 - _smootherstep(0.0, 1.0, dist / blend_w)
			var idx := row + gx
			heights[idx] = lerpf(heights[idx], target_h, w)
			flat_mask[idx] = maxf(flat_mask[idx], w)
			if surf_id != SurfaceId.AUTO:
				var paint_w := 1.0 if dist <= 0.5 else clampf(1.0 - dist / (blend_w * 0.45), 0.0, 1.0)
				paint_vertex(idx, surf_id, paint_w)


func _apply_flatten_path(fz: Dictionary) -> void:
	var pts := _polyline_from(fz.get("points", []))
	if pts.size() < 2:
		return
	var half_w := maxf(float(fz.get("width", 10.0)) * 0.5, 1.0)
	var blend_w := maxf(float(fz.get("blend_width", 10.0)), 1.0)
	var surf_id := parse_surface_name(str(fz.get("surface", "dirt")))
	var follow_terrain := str(fz.get("target_height", "follow_terrain")) == "follow_terrain"
	var fixed_h := 0.0 if follow_terrain else float(fz.get("target_height", 0.0))

	# Pre-muestrear cotas suaves en los nodos de la polilínea para rampas naturales
	var pt_heights := PackedFloat32Array()
	pt_heights.resize(pts.size())
	for i in pts.size():
		pt_heights[i] = sample_height(pts[i].x, pts[i].y) if follow_terrain else fixed_h

	var total_r := half_w + blend_w
	var aabb := _polyline_bounds(pts, total_r)
	var b := _world_bounds_to_grid(aabb.x, aabb.y, aabb.z, aabb.w)

	for gz in range(b.z, b.w + 1):
		var wz := grid_to_world_z(gz)
		var row := gz * grid_w
		for gx in range(b.x, b.y + 1):
			var wx := grid_to_world_x(gx)
			var proj := _closest_on_polyline_with_height(Vector2(wx, wz), pts, pt_heights)
			var d := proj.x
			var path_h := proj.y
			if d >= total_r:
				continue
			var dist := maxf(0.0, d - half_w)
			var w := 1.0 - _smootherstep(0.0, 1.0, dist / blend_w)
			var idx := row + gx
			heights[idx] = lerpf(heights[idx], path_h, w)
			flat_mask[idx] = maxf(flat_mask[idx], w)
			if surf_id != SurfaceId.AUTO:
				var paint_w := 1.0 if d <= half_w else clampf(1.0 - dist / (blend_w * 0.4), 0.0, 1.0)
				paint_vertex(idx, surf_id, paint_w)


func _apply_paint_zone(pz: Dictionary) -> void:
	var ptype := str(pz.get("type", "circle")).to_lower()
	var surf_id := parse_surface_name(str(pz.get("surface", "dirt")))
	if surf_id == SurfaceId.AUTO:
		return
	var blend_w := maxf(float(pz.get("blend_width", 6.0)), 1.0)
	if ptype == "circle":
		var cx := float(pz.get("x", 0.0))
		var cz := float(pz.get("z", 0.0))
		var radius := maxf(float(pz.get("radius", 20.0)), 1.0)
		var outer := radius + blend_w
		var b := _world_bounds_to_grid(cx - outer, cx + outer, cz - outer, cz + outer)
		for gz in range(b.z, b.w + 1):
			var wz := grid_to_world_z(gz)
			var row := gz * grid_w
			for gx in range(b.x, b.y + 1):
				var wx := grid_to_world_x(gx)
				var d := Vector2(wx - cx, wz - cz).length()
				if d >= outer:
					continue
				var w := 1.0 if d <= radius else (1.0 - _smootherstep(0.0, 1.0, (d - radius) / blend_w))
				paint_vertex(row + gx, surf_id, w)
	elif ptype == "path":
		var pts := _polyline_from(pz.get("points", []))
		if pts.size() < 2:
			return
		var half_w := maxf(float(pz.get("width", 8.0)) * 0.5, 1.0)
		var total_r := half_w + blend_w
		var aabb := _polyline_bounds(pts, total_r)
		var b := _world_bounds_to_grid(aabb.x, aabb.y, aabb.z, aabb.w)
		for gz in range(b.z, b.w + 1):
			var wz := grid_to_world_z(gz)
			var row := gz * grid_w
			for gx in range(b.x, b.y + 1):
				var wx := grid_to_world_x(gx)
				var d := _dist_to_polyline(Vector2(wx, wz), pts)
				if d >= total_r:
					continue
				var w := 1.0 if d <= half_w else (1.0 - _smootherstep(0.0, 1.0, (d - half_w) / blend_w))
				paint_vertex(row + gx, surf_id, w)


# =============================================================================
# Utilidades Geométricas
# =============================================================================

static func _smootherstep(edge0: float, edge1: float, x: float) -> float:
	var t := clampf((x - edge0) / maxf(edge1 - edge0, 0.0001), 0.0, 1.0)
	return t * t * t * (t * (t * 6.0 - 15.0) + 10.0)


static func _vec2_from(v) -> Vector2:
	if v is Array and v.size() >= 2:
		return Vector2(float(v[0]), float(v[1]))
	if v is Vector2:
		return v
	return Vector2.ZERO


static func _polyline_from(arr) -> Array[Vector2]:
	var out: Array[Vector2] = []
	if arr is Array:
		for item in arr:
			out.append(_vec2_from(item))
	return out


static func _polyline_bounds(pts: Array[Vector2], margin: float) -> Vector4:
	var x0 := pts[0].x
	var x1 := pts[0].x
	var z0 := pts[0].y
	var z1 := pts[0].y
	for p in pts:
		x0 = minf(x0, p.x)
		x1 = maxf(x1, p.x)
		z0 = minf(z0, p.y)
		z1 = maxf(z1, p.y)
	return Vector4(x0 - margin, x1 + margin, z0 - margin, z1 + margin)


static func _dist_to_polyline(p: Vector2, pts: Array[Vector2]) -> float:
	var best := 1e20
	for i in range(pts.size() - 1):
		var a := pts[i]
		var b := pts[i + 1]
		var ab := b - a
		var len2 := maxf(ab.length_squared(), 0.0001)
		var t := clampf((p - a).dot(ab) / len2, 0.0, 1.0)
		var d := p.distance_to(a + ab * t)
		if d < best:
			best = d
	return best


static func _closest_on_polyline_with_height(p: Vector2, pts: Array[Vector2], pt_heights: PackedFloat32Array) -> Vector2:
	var best_d := 1e20
	var best_h := 0.0
	for i in range(pts.size() - 1):
		var a := pts[i]
		var b := pts[i + 1]
		var ab := b - a
		var len2 := maxf(ab.length_squared(), 0.0001)
		var t := clampf((p - a).dot(ab) / len2, 0.0, 1.0)
		var d := p.distance_to(a + ab * t)
		if d < best_d:
			best_d = d
			best_h = lerpf(pt_heights[i], pt_heights[i + 1], t)
	return Vector2(best_d, best_h)
