extends SceneTree
## Pruebas automatizadas del paquete táctico paramétrico (ObjectEngine +0 DC)
## montado sobre el mapa Battlefield 1 km² (`caspian_frontier_1km.json`).

const MAP_JSON := "res://world/sector_forge/maps/caspian_frontier_1km.json"
const VillageRecipes = preload("res://world/object_engine/recipes/village_building_recipes.gd")


func _check(cond: bool, msg: String) -> bool:
	if not cond:
		printerr("✗ FAIL: ", msg)
		quit(1)
		return false
	return true


func _initialize() -> void:
	await process_frame
	print("=== TEST PAQUETE TÁCTICO PARAMÉTRICO (OBJECT ENGINE +0 DC) ===")

	# 1. Prueba unitaria de adaptabilidad matemática en puentes de distintos largos
	var b_short := ObjectBuilder.new()
	TacticalBattlefieldRecipes.build_bridge(b_short, Transform3D.IDENTITY, {"length": 20.0, "width": 8.0, "style": "truss"})
	var b_mid := ObjectBuilder.new()
	TacticalBattlefieldRecipes.build_bridge(b_mid, Transform3D.IDENTITY, {"length": 55.0, "width": 12.0, "style": "truss"})
	var b_long := ObjectBuilder.new()
	TacticalBattlefieldRecipes.build_bridge(b_long, Transform3D.IDENTITY, {"length": 115.0, "width": 16.0, "style": "truss"})
	if not _check(b_short.get_total_instances() < b_mid.get_total_instances() and b_mid.get_total_instances() < b_long.get_total_instances(),
		"Puente paramétrico debe escalar proporcionalmente sus tramos/pilares (%d < %d < %d)" % [b_short.get_total_instances(), b_mid.get_total_instances(), b_long.get_total_instances()]):
		return
	print("✓ Puente paramétrico subdivide dinámicamente según largo: 20m=%d, 55m=%d, 115m=%d primitivas" % [b_short.get_total_instances(), b_mid.get_total_instances(), b_long.get_total_instances()])

	# 1b. Prueba unitaria de casa modular paramétrica (escala por tamaño y pisos)
	var h_small := ObjectBuilder.new()
	VillageRecipes.build_house(h_small, Transform3D.IDENTITY, {"width": 6.0, "depth": 5.0, "floors": 1, "roof_style": "gable"})
	var h_med := ObjectBuilder.new()
	VillageRecipes.build_house(h_med, Transform3D.IDENTITY, {"width": 10.5, "depth": 8.0, "floors": 1, "roof_style": "gable", "porch": true})
	var h_big := ObjectBuilder.new()
	VillageRecipes.build_house(h_big, Transform3D.IDENTITY, {"width": 13.5, "depth": 9.5, "floors": 2, "roof_style": "gable", "balcony": true, "exterior_stairs": true})
	if not _check(h_small.get_total_instances() < h_med.get_total_instances() and h_med.get_total_instances() < h_big.get_total_instances(),
		"Casa modular debe escalar dinámicamente ventanas/pisos (%d < %d < %d)" % [h_small.get_total_instances(), h_med.get_total_instances(), h_big.get_total_instances()]):
		return
	print("✓ Casa modular paramétrica subdivide dinámicamente: 6x5(1F)=%d, 10.5x8(1F)=%d, 13.5x9.5(2F)=%d primitivas" % [h_small.get_total_instances(), h_med.get_total_instances(), h_big.get_total_instances()])

	# 2. Construir mapa completo de 1 km² poblado
	var map := SectorForgeBuilder.build_from_json(MAP_JSON)
	if not _check(map != null, "caspian_frontier_1km.json debe cargar y construirse"):
		return
	root.add_child(map)
	await physics_frame
	await physics_frame

	var stats := map.get_build_stats()
	print("Stats 1km poblado: ", stats)
	var inst_count := int(stats.get("tactical_instances", 0))
	var tac_dc := int(stats.get("tactical_draw_calls", 0))
	if not _check(inst_count >= 1200, "Se esperaban >= 1200 primitivas tácticas instanciadas (actual=%d)" % inst_count):
		return
	if not _check(tac_dc > 0 and tac_dc <= 4, "TODO el arsenal de estructuras debe consolidarse en <= 4 MultiMesh draw calls (actual=%d)" % tac_dc):
		return
	print("✓ %d primitivas tácticas en TODO el mapa de 1 km² consolidadas en solo %d Draw Calls (+0 DC garantizado)" % [inst_count, tac_dc])

	# 3. Raycasts físicos reales sobre el centro de los 6 puentes (deben impactar tablero elevado, NO el fondo del río)
	var space := map.get_world_3d().direct_space_state
	var bridges: Array = map.blueprint.extra_layers["tactical"]["bridges"]
	for i in bridges.size():
		var br: Dictionary = bridges[i]
		var p0 := Vector2(float(br["from"][0]), float(br["from"][1]))
		var p1 := Vector2(float(br["to"][0]), float(br["to"][1]))
		var mid := (p0 + p1) * 0.5
		var expected_deck := float(br["deck_y"])
		var q := PhysicsRayQueryParameters3D.create(Vector3(mid.x, expected_deck + 25.0, mid.y), Vector3(mid.x, -20.0, mid.y))
		var hit := space.intersect_ray(q)
		if not _check(not hit.is_empty(), "Raycast falló sobre puente #%d" % i):
			return
		var hy: float = (hit["position"] as Vector3).y
		if not _check(absf(hy - expected_deck) < 0.35, "Puente #%d colisión esperada ~%.2f m, actual %.2f m (lecho=%.2f)" % [i, expected_deck, hy, map.get_height_at(mid.x, mid.y)]):
			return
		print("  [PUENTE #%d] %-6s len=%5.1fm | lecho=%5.2fm | deck=%4.2fm | hit=%4.2fm OK" % [i, str(br["style"]), p0.distance_to(p1), map.get_height_at(mid.x, mid.y), expected_deck, hy])
	print("✓ 6/6 puentes con colisión vial transitable exacta sobre el río/canal")

	# 4. Raycast sobre azotea táctica transitable (casa ladrillo 2 pisos en Pueblo Sur B: -47, 178)
	var roof_q := PhysicsRayQueryParameters3D.create(Vector3(-47.0, 28.0, 178.0), Vector3(-47.0, 4.0, 178.0))
	var roof_hit := space.intersect_ray(roof_q)
	if not _check(not roof_hit.is_empty(), "Raycast falló sobre azotea de casa 2 pisos en Pueblo Sur"):
		return
	var expected_roof_y := map.get_height_at(-47.0, 178.0) + 0.26 + 2.0 * 3.10 + 0.26
	var got_roof_y: float = (roof_hit["position"] as Vector3).y
	if not _check(absf(got_roof_y - expected_roof_y) < 0.35, "Azotea casa 2F esperada ~%.2fm, actual %.2fm" % [expected_roof_y, got_roof_y]):
		return
	print("✓ Azotea táctica transitable verificada en Pueblo Sur: esperada=%.2fm, hit=%.2fm" % [expected_roof_y, got_roof_y])

	# 5. Raycast horizontal a través de ventana/puerta abierta (verificar interior hueco)
	var door_y := map.get_height_at(-142.0, 166.0) + 1.35
	var thru_q := PhysicsRayQueryParameters3D.create(Vector3(-142.0, door_y, 171.8), Vector3(-142.0, door_y, 160.2))
	var thru_hit := space.intersect_ray(thru_q)
	if not _check(thru_hit.is_empty(), "Casa modular debe ser transitable puerta-a-puerta (impacto inesperado en %s)" % str(thru_hit.get("position", Vector3.ZERO))):
		return
	print("✓ Casa modular transitable verificada (raycast libre de puerta frontal a trasera)")

	# 6. Verificar bosques 100% ProceduralTree (0 FBX), fuera del agua y sin invadir puentes
	var tree_count := int(stats.get("tree_count", 0))
	if not _check(tree_count >= 120, "Se esperaban >= 120 árboles ProceduralTree en el mapa 1 km² (actual=%d)" % tree_count):
		return
	if not _check(map.vegetation_root.get_child_count() == tree_count, "Todos los hijos de VegetationRoot deben coincidir con tree_count"):
		return
	for ch in map.vegetation_root.get_children():
		if not _check(ch is ProceduralTree, "PROHIBIDO árbol no-ProceduralTree: %s" % ch.name):
			return
		var tp := (ch as Node3D).position
		if not _check(tp.y > map.blueprint.water_level + 0.4, "Árbol sumergido en agua: %s (y=%.2f)" % [ch.name, tp.y]):
			return
		var t2 := Vector2(tp.x, tp.z)
		for br in bridges:
			var p0 := Vector2(float(br["from"][0]), float(br["from"][1]))
			var p1 := Vector2(float(br["to"][0]), float(br["to"][1]))
			var ab := p1 - p0
			var u := clampf((t2 - p0).dot(ab) / maxf(ab.length_squared(), 0.001), 0.0, 1.0)
			var dist := t2.distance_to(p0 + ab * u)
			if not _check(dist >= float(br.get("width", 11.0)) * 0.5 + 4.0, "Árbol demasiado cerca de un puente (dist=%.1fm)" % dist):
				return
	print("✓ %d árboles verificados: 100%% ProceduralTree, 0 sumergidos, 0 invadiendo puentes" % tree_count)

	map.queue_free()
	await process_frame
	print("=== TODAS LAS PRUEBAS TÁCTICAS PASARON ===")
	quit(0)
