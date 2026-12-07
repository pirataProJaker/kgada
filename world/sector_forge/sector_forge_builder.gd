extends RefCounted
class_name SectorForgeBuilder
## Constructor "One-Shot" de SectorForge:
## Genera el mapa completo de una sola vez al cargar la partida (sin streaming de chunks),
## optimizado para correr en hardware humilde ("potato-ready"):
##   - Cuadrantes estáticos (ej. 4x4) con frustum culling automático y 1 solo material PSX
##   - Colisión única HeightMapShape3D con escala uniforme (cero avisos en GodotPhysics/Jolt)
##   - Auto-texturizado pre-horneado por pendiente/altura/orilla/máscara en vertex COLOR
##   - Pipeline extensible de capas (`register_layer`) para añadir ríos, canales,
##     carreteras, edificios o cobertura ObjectEngine sin modificar el núcleo.

const TERRAIN_SHADER := preload("res://world/sector_forge/sector_forge_terrain.gdshader")
const TERRAIN_MOBILE_SHADER := preload("res://world/sector_forge/sector_forge_terrain_mobile.gdshader")
const PROCEDURAL_TREE_SCRIPT := preload("res://world/procedural_trees/procedural_tree.gd")
const TACTICAL_LAYER_SCRIPT := preload("res://world/sector_forge/sector_forge_tactical_layer.gd")
const WEAR_BAKER_SCRIPT := preload("res://world/sector_forge/sector_forge_wear_baker.gd")

static var _custom_layers: Array[Dictionary] = [] # [{id: String, callback: Callable(map, bp, hf)}]


static func register_layer(layer_id: String, callback: Callable) -> void:
	for entry in _custom_layers:
		if entry["id"] == layer_id:
			entry["callback"] = callback
			return
	_custom_layers.append({"id": layer_id, "callback": callback})


static func unregister_layer(layer_id: String) -> void:
	for i in range(_custom_layers.size() - 1, -1, -1):
		if _custom_layers[i]["id"] == layer_id:
			_custom_layers.remove_at(i)


static func build_from_json(json_path: String) -> SectorForgeMap:
	var bp := SectorForgeBlueprint.from_json_file(json_path)
	if bp == null:
		return null
	return build(bp)


static func build(bp: SectorForgeBlueprint) -> SectorForgeMap:
	var t0 := Time.get_ticks_usec()

	var hf := SectorForgeHeightfield.new()
	hf.generate_from_blueprint(bp)
	var t_hf := Time.get_ticks_usec()

	var map := SectorForgeMap.new()
	map.name = "SectorForgeMap_" + bp.id
	map.blueprint = bp
	map.heightfield = hf

	map.terrain_sectors_root = Node3D.new()
	map.terrain_sectors_root.name = "TerrainSectors"
	map.add_child(map.terrain_sectors_root)

	map.water_root = Node3D.new()
	map.water_root.name = "WaterRoot"
	map.add_child(map.water_root)

	map.vegetation_root = Node3D.new()
	map.vegetation_root.name = "VegetationRoot"
	map.add_child(map.vegetation_root)

	map.gameplay_root = Node3D.new()
	map.gameplay_root.name = "GameplayRoot"
	map.add_child(map.gameplay_root)

	map.custom_layers_root = Node3D.new()
	map.custom_layers_root.name = "CustomLayersRoot"
	map.add_child(map.custom_layers_root)

	# 1. Material único PSX compartido por todos los cuadrantes estáticos
	var wear_res := {"texture": null, "ms": 0.0, "resolution": 0}
	if DisplayServer.get_name() != "headless":
		wear_res = WEAR_BAKER_SCRIPT.bake_for_blueprint(bp, hf)
	var terrain_mat := _build_terrain_material(bp, wear_res.get("texture", null) as Texture2D)

	# 2. Mallas estáticas (sector_grid x sector_grid) compartiendo exactamente los bordes (0 costuras)
	var mesh_stats := _build_terrain_sectors(map, bp, hf, terrain_mat)
	var t_mesh := Time.get_ticks_usec()

	# 3. Colisión única HeightMapShape3D con escala uniforme cell_size
	_build_terrain_collision(map, hf)
	var t_col := Time.get_ticks_usec()

	# 4. Capas integradas: agua (ríos/canales/lagos), vegetación (ProceduralTree), capa táctica ObjectEngine y anclas
	var water_count := _build_water_layer(map, bp, hf)
	var tree_count := _build_vegetation_layer(map, bp, hf)
	var tac_stats: Dictionary = TACTICAL_LAYER_SCRIPT.apply(map, bp, hf)
	_build_gameplay_anchors(map, bp, hf)

	# 5. Capas personalizadas registradas externamente (carreteras, edificios, puentes, ObjectEngine...)
	for layer in _custom_layers:
		var cb: Callable = layer["callback"]
		if cb.is_valid():
			cb.call(map, bp, hf)

	var t_end := Time.get_ticks_usec()
	map.build_stats = {
		"id": bp.id,
		"size_x": hf.size_x,
		"size_z": hf.size_z,
		"cell_size": hf.cell_size,
		"grid_w": hf.grid_w,
		"grid_d": hf.grid_d,
		"min_height": hf.min_height,
		"max_height": hf.max_height,
		"sector_count": mesh_stats["sector_count"],
		"total_triangles": mesh_stats["total_triangles"],
		"total_vertices": mesh_stats["total_vertices"],
		"water_planes": water_count,
		"tree_count": tree_count,
		"tactical_instances": int(tac_stats.get("instances", 0)),
		"tactical_draw_calls": int(tac_stats.get("multimeshes", 0)),
		"heightfield_ms": float(t_hf - t0) / 1000.0,
		"mesh_ms": float(t_mesh - t_hf) / 1000.0,
		"collision_ms": float(t_col - t_mesh) / 1000.0,
		"wear_map_ms": float(wear_res.get("ms", 0.0)),
		"wear_map_res": int(wear_res.get("resolution", 0)),
		"total_ms": float(t_end - t0) / 1000.0,
	}
	return map


static func _build_terrain_material(bp: SectorForgeBlueprint, wear_tex: Texture2D = null) -> ShaderMaterial:
	var use_mobile_atlas := OS.has_feature("mobile") or bool(ProjectSettings.get_setting("play_sector_x/force_mobile_2d_atlas", false))
	var mat := ShaderMaterial.new()
	mat.shader = TERRAIN_MOBILE_SHADER if use_mobile_atlas else TERRAIN_SHADER
	var b := bp.biome

	var tex_grass := SectorForgeTextures.load_or_fallback(str(b.get("grass_texture", "")), "grass")
	var tex_dirt := SectorForgeTextures.load_or_fallback(str(b.get("dirt_texture", "")), "dirt")
	var grass_alt_path := str(b.get("grass_alt_texture", ""))
	var forest_path := str(b.get("forest_floor_texture", ""))
	var gravel_path := str(b.get("gravel_texture", ""))
	var tex_grass_alt: Texture2D = SectorForgeTextures.load_or_fallback(grass_alt_path, "grass") if not grass_alt_path.is_empty() else tex_grass
	var tex_forest: Texture2D = SectorForgeTextures.load_or_fallback(forest_path, "grass") if not forest_path.is_empty() else tex_grass
	var tex_gravel: Texture2D = SectorForgeTextures.load_or_fallback(gravel_path, "dirt") if not gravel_path.is_empty() else tex_dirt
	var tex_rock := SectorForgeTextures.load_or_fallback(str(b.get("rock_texture", "")), "rock")
	var tex_pad := SectorForgeTextures.load_or_fallback(str(b.get("pad_texture", "")), "pad")

	if use_mobile_atlas:
		var tiles: Array[Texture2D] = [tex_grass, tex_grass_alt, tex_forest, tex_dirt, tex_gravel, tex_rock, tex_pad]
		var fallbacks: Array[String] = ["grass", "grass", "grass", "dirt", "dirt", "rock", "pad"]
		var atlas_img := Image.create(512, 256, false, Image.FORMAT_RGBA8)
		for ti in tiles.size():
			var t_img := _extract_terrain_tile_image(tiles[ti], fallbacks[ti], 128)
			var cx := (ti % 4) * 128
			var cy := int(ti / 4) * 128
			atlas_img.blit_rect(t_img, Rect2i(0, 0, 128, 128), Vector2i(cx, cy))
		mat.set_shader_parameter("tex_atlas", ImageTexture.create_from_image(atlas_img))
	else:
		mat.set_shader_parameter("tex_grass", tex_grass)
		mat.set_shader_parameter("tex_grass_alt", tex_grass_alt)
		mat.set_shader_parameter("tex_forest_floor", tex_forest)
		mat.set_shader_parameter("tex_dirt", tex_dirt)
		mat.set_shader_parameter("tex_gravel", tex_gravel)
		mat.set_shader_parameter("tex_rock", tex_rock)
		mat.set_shader_parameter("tex_pad", tex_pad)
		mat.set_shader_parameter("vertex_snap_precision", float(b.get("vertex_snap_precision", 0.0)))

	mat.set_shader_parameter("uv_scale", float(b.get("uv_scale", 0.14)))
	mat.set_shader_parameter("forest_uv_scale", float(b.get("forest_uv_scale", 0.16)))
	mat.set_shader_parameter("gravel_uv_scale", float(b.get("gravel_uv_scale", 0.24)))
	mat.set_shader_parameter("rock_uv_scale", float(b.get("rock_uv_scale", 0.085)))
	mat.set_shader_parameter("pad_uv_scale", float(b.get("pad_uv_scale", 0.12)))
	mat.set_shader_parameter("has_water", 1.0 if bp.has_water else 0.0)
	mat.set_shader_parameter("water_level", bp.water_level)
	mat.set_shader_parameter("shore_band", float(b.get("shore_height_band", 2.4)))
	mat.set_shader_parameter("grass_tint", _color_from(b.get("grass_tint", [0.84, 0.89, 0.77])))
	mat.set_shader_parameter("forest_tint", _color_from(b.get("forest_tint", [0.90, 0.89, 0.82])))
	mat.set_shader_parameter("dirt_tint", _color_from(b.get("dirt_tint", [0.88, 0.84, 0.78])))
	mat.set_shader_parameter("gravel_tint", _color_from(b.get("gravel_tint", [0.76, 0.77, 0.75])))
	mat.set_shader_parameter("rock_tint", _color_from(b.get("rock_tint", [0.82, 0.84, 0.85])))
	mat.set_shader_parameter("pad_tint", _color_from(b.get("pad_tint", [0.86, 0.86, 0.84])))
	mat.set_shader_parameter("wear_dirt_tint", _color_from(b.get("wear_dirt_tint", [0.85, 0.78, 0.67])))
	mat.set_shader_parameter("wear_rut_tint", _color_from(b.get("wear_rut_tint", [0.54, 0.45, 0.36])))
	if wear_tex != null:
		mat.set_shader_parameter("tex_wear", wear_tex)
		mat.set_shader_parameter("has_wear_map", 1.0)
	else:
		mat.set_shader_parameter("has_wear_map", 0.0)
	return mat


static func _build_terrain_sectors(
	map: SectorForgeMap,
	bp: SectorForgeBlueprint,
	hf: SectorForgeHeightfield,
	mat: ShaderMaterial
) -> Dictionary:
	var b := bp.biome
	var dirt_start := float(b.get("dirt_slope_start_deg", 15.0))
	var rock_start := float(b.get("rock_slope_start_deg", 28.0))
	var rock_full := float(b.get("rock_slope_full_deg", 42.0))
	var shore_band := float(b.get("shore_height_band", 1.6))
	var has_w := bp.has_water
	var wl := bp.water_level

	# Pre-calcular normales, pesos de splat y cavidad una sola vez para todos los vértices (0 costuras entre sectores)
	var total_v := hf.grid_w * hf.grid_d
	var all_normals := PackedVector3Array()
	all_normals.resize(total_v)
	var all_splats := PackedColorArray()
	all_splats.resize(total_v)
	var all_cavities := PackedFloat32Array()
	all_cavities.resize(total_v)
	var all_forest := _bake_forest_floor_mask(bp, hf)

	for gz in hf.grid_d:
		var row := gz * hf.grid_w
		var zm := maxi(gz - 1, 0) * hf.grid_w
		var zp := mini(gz + 1, hf.grid_d - 1) * hf.grid_w
		for gx in hf.grid_w:
			var idx := row + gx
			var n := hf.get_vertex_normal(gx, gz)
			all_normals[idx] = n

			var slope := rad_to_deg(acos(clampf(n.y, -1.0, 1.0)))
			var h := hf.heights[idx]

			# Pesos automáticos por pendiente y altura (R=pasto, G=tierra, B=roca, A=pad/orilla)
			var w_rock := clampf((slope - rock_start) / maxf(rock_full - rock_start, 1.0), 0.0, 1.0)
			var w_dirt := clampf((slope - dirt_start) / maxf(rock_start - dirt_start, 1.0), 0.0, 1.0) * (1.0 - w_rock)
			var w_grass := maxf(0.0, 1.0 - w_rock - w_dirt)
			var w_pad := 0.0

			# Orilla / lecho de río/canal: mezcla natural hacia tierra/grava húmeda
			if has_w and h <= wl + shore_band:
				var shore_w := clampf(1.0 - (h - wl) / maxf(shore_band, 0.1), 0.0, 1.0) * (1.0 - w_rock * 0.65)
				w_grass *= (1.0 - shore_w)
				w_dirt += shore_w

			# Sobrescritura explícita del blueprint (zonas aplanadas, caminos, plazas, canales revestidos)
			var sid := hf.surface_ids[idx]
			var sstr := hf.surface_strengths[idx]
			if sid != SectorForgeHeightfield.SurfaceId.AUTO and sstr > 0.001:
				var keep := 1.0 - sstr
				w_grass *= keep
				w_dirt *= keep
				w_rock *= keep
				w_pad *= keep
				match sid:
					SectorForgeHeightfield.SurfaceId.GRASS:
						w_grass += sstr
					SectorForgeHeightfield.SurfaceId.DIRT:
						w_dirt += sstr
					SectorForgeHeightfield.SurfaceId.ROCK:
						w_rock += sstr
					SectorForgeHeightfield.SurfaceId.PAD:
						w_pad += sstr

			var ssum := maxf(w_grass + w_dirt + w_rock + w_pad, 0.0001)
			all_splats[idx] = Color(w_grass / ssum, w_dirt / ssum, w_rock / ssum, w_pad / ssum)

			# Cavidad barata (Laplaciano discreto): oscurece sutilmente valles/cauces y realza crestas
			var xm := maxi(gx - 1, 0)
			var xp := mini(gx + 1, hf.grid_w - 1)
			var avg_nb := 0.25 * (hf.heights[row + xm] + hf.heights[row + xp] + hf.heights[zm + gx] + hf.heights[zp + gx])
			var curv := clampf((h - avg_nb) * 0.12, -0.14, 0.08)
			all_cavities[idx] = 0.98 + curv

	var sg := maxi(bp.sector_grid, 1)
	var scx := int(hf.cells_x / sg)
	var scz := int(hf.cells_z / sg)
	var total_tris := 0
	var total_mesh_verts := 0
	var sector_count := 0

	for sz in sg:
		var gz0 := sz * scz
		var gz1 := gz0 + scz
		for sx in sg:
			var gx0 := sx * scx
			var gx1 := gx0 + scx
			var vw := scx + 1
			var vd := scz + 1
			var vcount := vw * vd

			var verts := PackedVector3Array()
			var norms := PackedVector3Array()
			var cols := PackedColorArray()
			var uvs := PackedVector2Array()
			var uv2s := PackedVector2Array()
			verts.resize(vcount)
			norms.resize(vcount)
			cols.resize(vcount)
			uvs.resize(vcount)
			uv2s.resize(vcount)

			var vi := 0
			for gz in range(gz0, gz1 + 1):
				var wz := hf.grid_to_world_z(gz)
				var g_row := gz * hf.grid_w
				for gx in range(gx0, gx1 + 1):
					var g_idx := g_row + gx
					var wx := hf.grid_to_world_x(gx)
					verts[vi] = Vector3(wx, hf.heights[g_idx], wz)
					norms[vi] = all_normals[g_idx]
					cols[vi] = all_splats[g_idx]
					uvs[vi] = Vector2(float(gx) / float(hf.cells_x), float(gz) / float(hf.cells_z))
					uv2s[vi] = Vector2(all_cavities[g_idx], all_forest[g_idx])
					vi += 1

			var indices := PackedInt32Array()
			indices.resize(scx * scz * 6)
			var ii := 0
			for lz in scz:
				var r0 := lz * vw
				var r1 := (lz + 1) * vw
				for lx in scx:
					var i00 := r0 + lx
					var i10 := i00 + 1
					var i01 := r1 + lx
					var i11 := i01 + 1
					# Winding CW visto desde +Y -> caras apuntando arriba (+Y)
					indices[ii] = i00
					indices[ii + 1] = i10
					indices[ii + 2] = i01
					indices[ii + 3] = i10
					indices[ii + 4] = i11
					indices[ii + 5] = i01
					ii += 6

			var arrays := []
			arrays.resize(Mesh.ARRAY_MAX)
			arrays[Mesh.ARRAY_VERTEX] = verts
			arrays[Mesh.ARRAY_NORMAL] = norms
			arrays[Mesh.ARRAY_COLOR] = cols
			arrays[Mesh.ARRAY_TEX_UV] = uvs
			arrays[Mesh.ARRAY_TEX_UV2] = uv2s
			arrays[Mesh.ARRAY_INDEX] = indices

			var mesh := ArrayMesh.new()
			mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
			mesh.surface_set_material(0, mat)

			var mi := MeshInstance3D.new()
			mi.name = "Sector_%d_%d" % [sx, sz]
			mi.mesh = mesh
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF if bp.potato_mode else GeometryInstance3D.SHADOW_CASTING_SETTING_ON
			map.terrain_sectors_root.add_child(mi)

			total_tris += scx * scz * 2
			total_mesh_verts += vcount
			sector_count += 1

	return {
		"sector_count": sector_count,
		"total_triangles": total_tris,
		"total_vertices": total_mesh_verts,
	}


static func _build_terrain_collision(map: SectorForgeMap, hf: SectorForgeHeightfield) -> void:
	var body := StaticBody3D.new()
	body.name = "TerrainCollision"
	body.collision_layer = 1
	body.collision_mask = 0

	var shape := HeightMapShape3D.new()
	shape.map_width = hf.grid_w
	shape.map_depth = hf.grid_d

	# Escala uniforme Vector3(cell_size, cell_size, cell_size) dividiendo Y por cell_size:
	# evita advertencias de escala no uniforme en GodotPhysics y Jolt con precisión exacta.
	var inv_cs := 1.0 / hf.cell_size
	var data := PackedFloat32Array()
	data.resize(hf.heights.size())
	for i in hf.heights.size():
		data[i] = hf.heights[i] * inv_cs
	shape.map_data = data

	var col_shape := CollisionShape3D.new()
	col_shape.name = "HeightMapCollision"
	col_shape.shape = shape
	col_shape.scale = Vector3(hf.cell_size, hf.cell_size, hf.cell_size)
	body.add_child(col_shape)

	map.add_child(body)
	map.terrain_collision_body = body


static func _build_water_layer(map: SectorForgeMap, bp: SectorForgeBlueprint, hf: SectorForgeHeightfield) -> int:
	var count := 0
	var water_mat := StandardMaterial3D.new()
	water_mat.albedo_color = Color(0.14, 0.36, 0.48, 0.80)
	water_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	water_mat.roughness = 0.25
	water_mat.metallic = 0.10
	water_mat.cull_mode = BaseMaterial3D.CULL_DISABLED

	if bp.has_water:
		var plane := PlaneMesh.new()
		plane.size = Vector2(hf.size_x, hf.size_z)
		var mi := MeshInstance3D.new()
		mi.name = "GlobalWaterPlane"
		mi.mesh = plane
		mi.material_override = water_mat
		mi.position = Vector3(0.0, bp.water_level, 0.0)
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		map.water_root.add_child(mi)
		count += 1

	for idx in bp.water_bodies.size():
		var wb_raw = bp.water_bodies[idx]
		if not (wb_raw is Dictionary):
			continue
		var wb := wb_raw as Dictionary
		var plane := PlaneMesh.new()
		plane.size = Vector2(float(wb.get("size_x", 40.0)), float(wb.get("size_z", 40.0)))
		var mi := MeshInstance3D.new()
		mi.name = "WaterBody_%d" % idx
		mi.mesh = plane
		mi.material_override = water_mat
		mi.position = Vector3(float(wb.get("x", 0.0)), float(wb.get("y", bp.water_level)), float(wb.get("z", 0.0)))
		mi.rotation_degrees.y = float(wb.get("rotation_deg", 0.0))
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		map.water_root.add_child(mi)
		count += 1

	return count


static func _build_vegetation_layer(map: SectorForgeMap, bp: SectorForgeBlueprint, hf: SectorForgeHeightfield) -> int:
	# Regla estricta del proyecto: TODOS los árboles se instancian vía ProceduralTree.
	if bp.forest_zones.is_empty():
		return 0

	var rng := RandomNumberGenerator.new()
	rng.seed = bp.map_seed ^ 0x51A7F3
	var placed_positions: Array[Vector2] = []
	var total_trees := 0

	# Recopilar corredores de puentes para que ningún árbol invada tableros ni rampas
	var bridge_segs: Array[Dictionary] = []
	var tac_raw = bp.extra_layers.get("tactical", null)
	if tac_raw is Dictionary:
		var br_list = (tac_raw as Dictionary).get("bridges", [])
		if br_list is Array:
			for br in br_list:
				if br is Dictionary:
					var bd := br as Dictionary
					var f_arr = bd.get("from", [0.0, 0.0])
					var t_arr = bd.get("to", [0.0, 0.0])
					if f_arr is Array and f_arr.size() >= 2 and t_arr is Array and t_arr.size() >= 2:
						var p0 := Vector2(float(f_arr[0]), float(f_arr[1]))
						var p1 := Vector2(float(t_arr[0]), float(t_arr[1]))
						var dir := (p1 - p0).normalized()
						var pad_end := 9.0
						var clearance := float(bd.get("width", 11.0)) * 0.5 + 8.5
						bridge_segs.append({
							"a": p0 - dir * pad_end,
							"b": p1 + dir * pad_end,
							"r2": clearance * clearance,
						})

	var trunk_body: StaticBody3D = null
	var shared_trunk_shape: CylinderShape3D = null
	var batch_placements: Array = []

	for fz_idx in bp.forest_zones.size():
		var fz_raw = bp.forest_zones[fz_idx]
		if not (fz_raw is Dictionary):
			continue
		var fz := fz_raw as Dictionary
		var shape := str(fz.get("shape", "circle")).to_lower()
		var cx := float(fz.get("x", 0.0))
		var cz := float(fz.get("z", 0.0))
		var radius := float(fz.get("radius", 60.0))
		var hx := float(fz.get("size_x", 80.0)) * 0.5
		var hz := float(fz.get("size_z", 80.0)) * 0.5
		var target_count := maxi(int(fz.get("count", 16)), 0)
		var min_spacing := maxf(float(fz.get("min_spacing", 8.0)), 2.0)
		var min_sp2 := min_spacing * min_spacing
		var max_slope := float(fz.get("max_slope_deg", 26.0))
		var min_h := float(fz.get("min_height", -9999.0))
		var max_h := float(fz.get("max_height", 9999.0))
		var avoid_flat := bool(fz.get("avoid_flat_zones", true))
		var avoid_water := bool(fz.get("avoid_water", true))
		var scale_min := maxf(float(fz.get("scale_min", 1.0)), 0.45)
		var scale_max := maxf(float(fz.get("scale_max", scale_min)), scale_min)
		var add_col := bool(fz.get("collision", false))
		var lod0_end := float(fz.get("lod0_range_end", -1.0))
		var lod1_end := float(fz.get("lod1_range_end", -1.0))
		var lod2_end := float(fz.get("lod2_range_end", -1.0))

		var profile_pool: Array[String] = []
		var raw_profiles = fz.get("profiles", null)
		if raw_profiles is Array and not (raw_profiles as Array).is_empty():
			for rp in raw_profiles:
				profile_pool.append(str(rp))
		else:
			profile_pool.append(str(fz.get("profile_id", "pine_boreal")))

		var spawned := 0
		var attempts := target_count * 14
		for _a in attempts:
			if spawned >= target_count:
				break
			var wx := cx
			var wz := cz
			if shape == "rect":
				wx = cx + rng.randf_range(-hx, hx)
				wz = cz + rng.randf_range(-hz, hz)
			else:
				var ang := rng.randf() * TAU
				var r := sqrt(rng.randf()) * radius
				wx = cx + cos(ang) * r
				wz = cz + sin(ang) * r

			if not hf.is_in_bounds(wx, wz, 8.0):
				continue
			if avoid_flat and hf.sample_flat_mask(wx, wz) > 0.22:
				continue
			var wy := hf.sample_height(wx, wz)
			if wy < min_h or wy > max_h:
				continue
			if avoid_water and bp.has_water and wy <= bp.water_level + 0.9:
				continue
			if hf.sample_slope_deg(wx, wz) > max_slope:
				continue

			var p2 := Vector2(wx, wz)
			var blocked := false
			for seg in bridge_segs:
				if _point_seg_dist_sq(p2, seg["a"], seg["b"]) < float(seg["r2"]):
					blocked = true
					break
			if blocked:
				continue
			for other in placed_positions:
				if p2.distance_squared_to(other) < min_sp2:
					blocked = true
					break
			if blocked:
				continue

			var chosen_profile := profile_pool[rng.randi() % profile_pool.size()]
			var tree_seed_val := rng.randi()
			var tree: Node3D = PROCEDURAL_TREE_SCRIPT.new()
			tree.set("profile_id", chosen_profile)
			tree.set("tree_seed", tree_seed_val)
			tree.set("disable_lod", false)
			tree.set("batched_visual", true)
			tree.set("cast_shadows", not bp.potato_mode)
			if lod0_end > 0.0:
				tree.set("lod0_range_end", lod0_end)
			if lod1_end > 0.0:
				tree.set("lod1_range_end", lod1_end)
			if lod2_end > 0.0:
				tree.set("lod2_range_end", lod2_end)
			var sc := rng.randf_range(scale_min, scale_max)
			tree.scale = Vector3(sc, sc, sc)
			tree.rotation.y = rng.randf() * TAU
			tree.position = Vector3(wx, wy - 0.18, wz)
			map.vegetation_root.add_child(tree)
			batch_placements.append({
				"profile_id": chosen_profile,
				"seed": tree_seed_val,
				"transform": tree.transform,
			})

			if add_col and chosen_profile != "shrub_sapling":
				if trunk_body == null:
					trunk_body = StaticBody3D.new()
					trunk_body.name = "TreeTrunksCollision"
					map.add_child(trunk_body)
					shared_trunk_shape = CylinderShape3D.new()
					shared_trunk_shape.radius = 0.42
					shared_trunk_shape.height = 5.5
				var cs := CollisionShape3D.new()
				cs.shape = shared_trunk_shape
				cs.position = Vector3(wx, wy + 2.6, wz)
				trunk_body.add_child(cs)

			placed_positions.append(p2)
			spawned += 1
			total_trees += 1

	PROCEDURAL_TREE_SCRIPT.build_batched_forest(map.custom_layers_root, batch_placements, not bp.potato_mode)
	return total_trees


static func _point_seg_dist_sq(p: Vector2, a: Vector2, b: Vector2) -> float:
	var ab := b - a
	var len_sq := ab.length_squared()
	if len_sq < 0.0001:
		return p.distance_squared_to(a)
	var t := clampf((p - a).dot(ab) / len_sq, 0.0, 1.0)
	return p.distance_squared_to(a + ab * t)


static func _build_gameplay_anchors(map: SectorForgeMap, bp: SectorForgeBlueprint, hf: SectorForgeHeightfield) -> void:
	for hq_key in ["hq_alpha", "hq_bravo"]:
		var hq = bp.gameplay.get(hq_key, null)
		if hq is Dictionary:
			var m := Marker3D.new()
			m.name = hq_key.to_upper()
			var x := float((hq as Dictionary).get("x", 0.0))
			var z := float((hq as Dictionary).get("z", 0.0))
			m.position = Vector3(x, hf.sample_height(x, z), z)
			map.gameplay_root.add_child(m)

	var cps = bp.gameplay.get("capture_points", [])
	if cps is Array:
		for item in cps:
			if not (item is Dictionary):
				continue
			var cp := item as Dictionary
			var m := Marker3D.new()
			m.name = "CapturePoint_" + str(cp.get("id", "X"))
			var x := float(cp.get("x", 0.0))
			var z := float(cp.get("z", 0.0))
			m.position = Vector3(x, hf.sample_height(x, z), z)
			m.set_meta("radius", float(cp.get("radius", 18.0)))
			m.set_meta("display_name", str(cp.get("name", m.name)))
			map.gameplay_root.add_child(m)


static func _extract_terrain_tile_image(tex: Texture2D, fallback_kind: String, tile_sz: int) -> Image:
	var img: Image = tex.get_image() if tex != null else null
	if img == null or img.is_empty():
		var fb := SectorForgeTextures.get_procedural_texture(fallback_kind)
		img = fb.get_image() if fb != null else null
	if img == null or img.is_empty():
		var solid := Image.create(tile_sz, tile_sz, false, Image.FORMAT_RGBA8)
		solid.fill(Color(0.38, 0.48, 0.30, 1.0))
		return solid
	img = img.duplicate()
	if img.is_compressed():
		img.decompress()
	if img.get_format() != Image.FORMAT_RGBA8:
		img.convert(Image.FORMAT_RGBA8)
	if img.get_width() != tile_sz or img.get_height() != tile_sz:
		img.resize(tile_sz, tile_sz, Image.INTERPOLATE_NEAREST)
	return img


static func _color_from(arr) -> Color:
	if arr is Array and arr.size() >= 3:
		return Color(float(arr[0]), float(arr[1]), float(arr[2]), 1.0)
	return Color.WHITE


static func _bake_forest_floor_mask(bp: SectorForgeBlueprint, hf: SectorForgeHeightfield) -> PackedFloat32Array:
	var mask := PackedFloat32Array()
	mask.resize(hf.grid_w * hf.grid_d)
	mask.fill(0.0)
	if bp.forest_zones.is_empty():
		return mask

	for fz_raw in bp.forest_zones:
		if not (fz_raw is Dictionary):
			continue
		var fz := fz_raw as Dictionary
		var shape := str(fz.get("shape", "circle")).to_lower()
		var cx := float(fz.get("x", 0.0))
		var cz := float(fz.get("z", 0.0))
		var radius := maxf(float(fz.get("radius", 60.0)), 4.0)
		var hx := maxf(float(fz.get("size_x", 80.0)) * 0.5, 4.0)
		var hz := maxf(float(fz.get("size_z", 80.0)) * 0.5, 4.0)
		var margin := 18.0
		var rx := (hx if shape == "rect" else radius) + margin
		var rz := (hz if shape == "rect" else radius) + margin
		var gx0 := clampi(int(floor((cx - rx + hf.size_x * 0.5) / hf.cell_size)), 0, hf.grid_w - 1)
		var gx1 := clampi(int(ceil((cx + rx + hf.size_x * 0.5) / hf.cell_size)), 0, hf.grid_w - 1)
		var gz0 := clampi(int(floor((cz - rz + hf.size_z * 0.5) / hf.cell_size)), 0, hf.grid_d - 1)
		var gz1 := clampi(int(ceil((cz + rz + hf.size_z * 0.5) / hf.cell_size)), 0, hf.grid_d - 1)

		for gz in range(gz0, gz1 + 1):
			var wz := hf.grid_to_world_z(gz)
			var dz := wz - cz
			var row := gz * hf.grid_w
			for gx in range(gx0, gx1 + 1):
				var idx := row + gx
				if hf.flat_mask[idx] > 0.45:
					continue
				var wx := hf.grid_to_world_x(gx)
				var dx := wx - cx
				var w := 0.0
				if shape == "rect":
					var ox := maxf(absf(dx) - hx * 0.72, 0.0) / maxf(hx * 0.28 + margin, 1.0)
					var oz := maxf(absf(dz) - hz * 0.72, 0.0) / maxf(hz * 0.28 + margin, 1.0)
					var d := sqrt(ox * ox + oz * oz)
					w = clampf(1.0 - d, 0.0, 1.0)
				else:
					var d := sqrt(dx * dx + dz * dz)
					w = clampf(1.0 - maxf(d - radius * 0.52, 0.0) / maxf(radius * 0.48 + margin, 1.0), 0.0, 1.0)
				if w > 0.0:
					w = w * w * (3.0 - 2.0 * w) * (1.0 - clampf(hf.flat_mask[idx] * 1.8, 0.0, 1.0))
					if w > mask[idx]:
						mask[idx] = w
	return mask
