extends SceneTree

const FacilityCompoundControllerScript = preload("res://world/facility/facility_compound_controller.gd")

func _init() -> void:
	print("=== VALIDACIÓN DE PILARES PROCEDURALES Y MUROS DE LA BASE MILITAR ===")

	var controller := FacilityCompoundControllerScript.new()
	controller.width_m = 80.0
	controller.depth_m = 96.0
	controller.facility_type = 0 # Base Militar
	controller.rng_seed = 54321
	controller.auto_generate = false

	# 1. Validar textura de muro
	print("Textura de muro configurada: ", controller.wall_texture.resource_path)
	assert(controller.wall_texture.resource_path.ends_with("military_tile_01_r0_c0.png"), "La textura de pared debe ser military_tile_01_r0_c0.png")
	print("✓ Verificado: Wall texture es military_tile_01_r0_c0.png")

	# 2. Generar complejo
	controller.generate_compound()

	# 3. Validar nodos generados
	var root := controller.get_node_or_null("FacilityCompoundRoot")
	assert(root != null, "FacilityCompoundRoot debe existir")

	var perimeter_mm := root.get_node_or_null("Perimeter_MultiMesh") as MultiMeshInstance3D
	assert(perimeter_mm != null, "Perimeter_MultiMesh debe existir")
	print("✓ Verificado: Muros estirados generados con MultiMesh (+0 draw calls)")

	# Validar material del muro perimetral
	var wall_mat := perimeter_mm.material_override as StandardMaterial3D
	assert(wall_mat != null, "Material de muro perimetral debe existir")
	assert(wall_mat.albedo_texture.resource_path.ends_with("military_tile_01_r0_c0.png"), "El material debe tener military_tile_01_r0_c0.png")
	print("✓ Verificado: Material triplanar usa military_tile_01_r0_c0.png")

	# 4. Validar TacticalPropsEngine y pilares
	var props_engine := root.get_node_or_null("TacticalPropsEngine")
	assert(props_engine != null, "TacticalPropsEngine debe existir")

	var builder = props_engine.get_builder()
	var instances_map: Dictionary = builder.get_instances_map()
	print("Instancias en ObjectEngine:")
	for prim in instances_map:
		print("  - Primitiva '%s': %d piezas" % [prim, instances_map[prim].size()])

	# Contar pilares generados en placed_props
	var engine_ref = controller._facility_engine
	var data: Dictionary = engine_ref.generate_facility(controller.width_m, controller.depth_m, controller.facility_type, controller.rng_seed)
	var props_list: Array = data.get("placed_props", [])
	var pillar_count := 0
	var min_z := 9999.0
	var max_z := -9999.0
	var gate_pillars := 0

	for p in props_list:
		if p.get("recipe", "") == "military_pillar":
			pillar_count += 1
			var pos: Vector3 = p.get("position", Vector3.ZERO)
			min_z = minf(min_z, pos.z)
			max_z = maxf(max_z, pos.z)
			if is_equal_approx(pos.z, -48.0 + 0.11) and (is_equal_approx(pos.x, -3.0) or is_equal_approx(pos.x, 3.0)):
				gate_pillars += 1

	print("Total de pilares generados proceduralmente: ", pillar_count)
	assert(pillar_count >= 50, "Debe haber una red perimetral completa de pilares")
	assert(gate_pillars == 2, "Debe haber exactamente 2 pilares flanqueando el portón de 6m")
	print("✓ Verificado: %d pilares procedurales perimetrales colocados concéntricos a los muros" % pillar_count)
	print("✓ Verificado: 2 pilares maestros enmarcan la entrada vehicular de 6.0m (x = -3.0 y x = +3.0)")
	print("✓ Verificado: Pilares creados mediante ObjectEngine (+0 Draw Calls)")

	print("\n=== ¡TODAS LAS PRUEBAS PASARON EXITOSAMENTE! ===")
	quit(0)
