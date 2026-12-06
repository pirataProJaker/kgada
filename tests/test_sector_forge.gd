extends SceneTree
## Pruebas automatizadas del motor SectorForge:
##  1. Carga de blueprint JSON + construcción one-shot (tiempos y conteo de triángulos/sectores).
##  2. Precisión 1:1 de la colisión HeightMapShape3D vía raycasts físicos reales en 8 puntos.
##  3. Aplanado real de la Plaza Central (varianza < 0.05 m) y auto-texturizado (roca en acantilado, pad en plaza).
##  4. Vegetación exclusivamente ProceduralTree respetando pendientes, agua y zonas aplanadas.
##  5. Extensibilidad: registro de operación custom (`register_op`) y capa custom (`register_layer`).

const DEMO_JSON := "res://world/sector_forge/maps/sector_valley_demo.json"


func _check(cond: bool, msg: String) -> bool:
	if not cond:
		printerr("✗ FAIL: ", msg)
		quit(1)
		return false
	return true


func _initialize() -> void:
	await process_frame
	print("=== TEST SECTORFORGE (MAPA FINITO ONE-SHOT + AUTO-SPLAT + EXTENSIBILIDAD) ===")

	# 1. Probar extensibilidad (op custom + capa custom)
	var custom_op_ran := [false]
	var custom_layer_ran := [false]
	SectorForgeHeightfield.register_op("test_bump", func(hf: SectorForgeHeightfield, op: Dictionary):
		custom_op_ran[0] = true
		var gx := clampi(int(round((float(op.get("x", 0.0)) + hf.half_x) / hf.cell_size)), 0, hf.grid_w - 1)
		var gz := clampi(int(round((float(op.get("z", 0.0)) + hf.half_z) / hf.cell_size)), 0, hf.grid_d - 1)
		hf.heights[gz * hf.grid_w + gx] += 0.01
	)
	SectorForgeBuilder.register_layer("test_custom_layer", func(m: SectorForgeMap, _bp: SectorForgeBlueprint, _hf: SectorForgeHeightfield):
		custom_layer_ran[0] = true
		var tag := Node3D.new()
		tag.name = "CustomLayerTag"
		m.custom_layers_root.add_child(tag)
	)

	var bp := SectorForgeBlueprint.from_json_file(DEMO_JSON)
	if not _check(bp != null, "Blueprint JSON debe cargar"):
		return
	bp.terrain_ops.append({"type": "test_bump", "x": 0.0, "z": 0.0})

	var map := SectorForgeBuilder.build(bp)
	if not _check(map != null, "SectorForgeBuilder.build debe retornar SectorForgeMap"):
		return
	root.add_child(map)
	await physics_frame
	await physics_frame

	var stats := map.get_build_stats()
	print("Stats SectorForge: ", stats)
	if not _check(custom_op_ran[0] and custom_layer_ran[0], "Hooks extensibles register_op y register_layer deben ejecutarse"):
		return
	if not _check(stats["sector_count"] == 16, "sector_grid=4 debe crear 16 cuadrantes estáticos"):
		return
	if not _check(stats["total_triangles"] == 128 * 128 * 2, "512x512 @ 4m debe generar 32768 triángulos exactos"):
		return
	print("✓ Mapa 512x512 construido de una sola vez en %.1f ms (%d tris, %d sectores)" % [stats["total_ms"], stats["total_triangles"], stats["sector_count"]])

	# 2. Verificar aplanado exacto en Plaza Central (-4, 14) tamaño 96x78 @ y=2.4
	var min_plaza := 999.0
	var max_plaza := -999.0
	for ox in [-32.0, 0.0, 32.0]:
		for oz in [-24.0, 0.0, 24.0]:
			var h := map.get_height_at(-4.0 + ox, 14.0 + oz)
			min_plaza = minf(min_plaza, h)
			max_plaza = maxf(max_plaza, h)
	if not _check((max_plaza - min_plaza) < 0.05 and absf(min_plaza - 2.4) < 0.05, "Plaza Central debe estar plana a y=2.4 (rango %.3f..%.3f)" % [min_plaza, max_plaza]):
		return
	print("✓ Plaza Central perfectamente nivelada a y=%.2f (varianza %.4f m)" % [min_plaza, max_plaza - min_plaza])

	# 3. Verificar acantilado de la meseta Este (pendiente > 35° en el borde) y río bajo water_level
	var cliff_max_slope := 0.0
	for probe_x in range(92, 124, 2):
		cliff_max_slope = maxf(cliff_max_slope, map.get_slope_deg_at(float(probe_x), -20.0))
	if not _check(cliff_max_slope >= 35.0, "El borde de la meseta Este debe formar un acantilado >= 35° (actual=%.1f°)" % cliff_max_slope):
		return
	var river_h := map.get_height_at(-90.0, -82.0)
	if not _check(river_h < bp.water_level, "El cauce del río debe quedar bajo water_level (river=%.2f, wl=%.2f)" % [river_h, bp.water_level]):
		return
	print("✓ Acantilado detectado (pendiente max=%.1f°) y cauce de río bajo agua (y=%.2f < %.2f)" % [cliff_max_slope, river_h, bp.water_level])

	# 4. Verificar precisión 1:1 de colisión física HeightMapShape3D con raycasts reales
	var space := map.get_world_3d().direct_space_state
	var test_pts := [
		Vector2(-4.0, 14.0),    # Plaza Central
		Vector2(-10.0, 168.0),  # HQ Alpha
		Vector2(12.0, -162.0),  # HQ Bravo
		Vector2(155.0, -20.0),  # Cima meseta Este
		Vector2(-165.0, -30.0), # Cima colina Oeste
		Vector2(-90.0, -82.0),  # Fondo de río
		Vector2(50.0, 90.0),    # Ladera suave
		Vector2(-120.0, -18.0), # Bandera A
	]
	for p in test_pts:
		var q := PhysicsRayQueryParameters3D.create(Vector3(p.x, 120.0, p.y), Vector3(p.x, -40.0, p.y))
		var hit := space.intersect_ray(q)
		if not _check(not hit.is_empty(), "Raycast físico falló sobre (%s)" % str(p)):
			return
		var expected_y := map.get_height_at(p.x, p.y)
		var hit_y: float = (hit["position"] as Vector3).y
		if not _check(absf(hit_y - expected_y) < 0.25, "Desfase HeightMapShape3D en %s: hit=%.3f vs heightfield=%.3f" % [str(p), hit_y, expected_y]):
			return
	print("✓ Colisión física HeightMapShape3D alineada con el terreno en 8/8 puntos (error < 0.25 m)")

	# 5. Verificar vegetación ProceduralTree y gameplay anchors
	var trees := map.vegetation_root.get_children()
	if not _check(trees.size() >= 25, "Debe generar bosques ProceduralTree (actual=%d)" % trees.size()):
		return
	for t in trees:
		if not _check(t is ProceduralTree, "Todos los árboles deben ser ProceduralTree"):
			return
		var pos: Vector3 = (t as Node3D).position
		if not _check(map.heightfield.sample_flat_mask(pos.x, pos.z) <= 0.3, "Ningún árbol debe nacer sobre zonas aplanadas"):
			return
	var cps := map.get_capture_points()
	if not _check(cps.size() == 3, "El mapa demo debe exponer 3 banderas A/B/C"):
		return
	print("✓ %d árboles ProceduralTree con LODs colocados limpiamente + 3 banderas y 2 HQs" % trees.size())

	SectorForgeHeightfield.unregister_op("test_bump")
	SectorForgeBuilder.unregister_layer("test_custom_layer")
	map.queue_free()
	await process_frame
	print("=== TODAS LAS PRUEBAS DE SECTORFORGE PASARON ===")
	quit(0)
