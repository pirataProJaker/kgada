extends SceneTree
## Test unitario y benchmark para FaunaEngine + Paloma PSX (VAT).
##
## Uso:
##   Godot_v4.7.2-stable_win64_console.exe --headless --path . -s res://tests/test_fauna_pigeon.gd

const FaunaEngineScript = preload("res://world/fauna_engine/fauna_engine.gd")
const FaunaSpeciesDataScript = preload("res://world/fauna_engine/fauna_species_data.gd")
const PIGEON_RES_PATH := "res://assets/fauna/pigeon/pigeon_species.res"


func _initialize() -> void:
	print("=== TEST FAUNA ENGINE + PALOMA PSX (VAT) ===")

	var pigeon_data: FaunaSpeciesData = load(PIGEON_RES_PATH) as FaunaSpeciesData
	assert(pigeon_data != null, "No se pudo cargar %s" % PIGEON_RES_PATH)
	assert(pigeon_data.species_id == "pigeon", "species_id inesperado: %s" % pigeon_data.species_id)
	assert(pigeon_data.vat_mesh != null, "vat_mesh nulo")
	assert(pigeon_data.albedo_texture != null, "albedo_texture nulo")
	assert(pigeon_data.vat_position_texture != null, "vat_position_texture nulo")
	assert(pigeon_data.vat_normal_texture != null, "vat_normal_texture nulo")

	for anim_name in ["idle", "walk", "run", "eat", "coo", "hurt", "death", "fly", "glide"]:
		assert(pigeon_data.has_animation(anim_name), "Falta animación '%s'" % anim_name)

	var arrays := pigeon_data.vat_mesh.surface_get_arrays(0)
	var tri_count: int = arrays[Mesh.ARRAY_INDEX].size() / 3
	print("✓ Paloma PSX cargada: %d vértices, %d triángulos, %d frames VAT" % [
		pigeon_data.vertex_count, tri_count, pigeon_data.total_frames
	])
	assert(tri_count >= 150 and tri_count <= 550, "Triángulos fuera de rango PSX: %d" % tri_count)

	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var min_y := INF
	var max_y := -INF
	var min_z := INF
	var max_z := -INF
	for v in verts:
		min_y = minf(min_y, v.y)
		max_y = maxf(max_y, v.y)
		min_z = minf(min_z, v.z)
		max_z = maxf(max_z, v.z)
	print("✓ Bounds reposo: y=[%.4f, %.4f], z=[%.4f, %.4f]" % [min_y, max_y, min_z, max_z])
	assert(absf(min_y) < 0.02, "Las patas deben descansar en y=0 (min_y=%.4f)" % min_y)
	assert(min_z < -0.15 and max_z > 0.18, "El pico debe mirar a -Z y la cola a +Z")

	var engine: FaunaEngine = FaunaEngineScript.new()
	root.add_child(engine)
	await process_frame

	engine.register_species(pigeon_data, 128)
	var indices := engine.spawn_herd("pigeon", Vector3.ZERO, 100, 28.0, 505)
	assert(indices.size() == 100, "Se esperaban 100 palomas")
	assert(engine.get_child_count() == 1, "FaunaEngine debe tener exactamente 1 nodo hijo (MultiMeshInstance3D)")

	var stats := engine.get_stats()
	print("✓ Parvada creada: %d palomas, %d Draw Call(s), %d triángulos totales" % [
		stats["total_instances"], stats["draw_calls"], stats["triangles_rendered"]
	])
	assert(int(stats["total_instances"]) == 100, "Total de instancias != 100")
	assert(int(stats["draw_calls"]) == 1, "Debe consumir exactamente 1 Draw Call")

	var p0 := engine.get_instance_position("pigeon", 0)
	var hit := engine.raycast_hit(p0 + Vector3(0.0, 0.20, -2.0), Vector3(0.0, 0.0, 1.0), 10.0, 0.5)
	assert(bool(hit["hit"]), "raycast_hit debe detectar a la paloma")
	var target_idx := int(hit["index"])
	assert(engine.apply_damage("pigeon", target_idx, 40.0, Vector3.ZERO), "apply_damage debe aplicar daño")
	assert(engine.get_instance_state("pigeon", target_idx) == FaunaEngineScript.State.HURT, "Estado debe ser HURT")
	assert(engine.apply_damage("pigeon", target_idx, 80.0, Vector3.ZERO), "apply_damage letal debe matar")
	assert(engine.get_instance_state("pigeon", target_idx) == FaunaEngineScript.State.DEAD, "Estado debe ser DEAD")

	var flyer_idx := engine.spawn_instance("pigeon", Vector3(5.0, 0.0, 5.0), 0.0, FaunaEngineScript.State.GLIDE)
	var flyer_pos := engine.get_instance_position("pigeon", flyer_idx)
	assert(flyer_pos.y > 5.0, "La paloma en GLIDE debe aparecer volando en altura (y=%.2f)" % flyer_pos.y)
	engine.set_instance_animation("pigeon", flyer_idx, "fly", true, 0.0)
	for _f in range(60):
		engine.step_simulation(1.0 / 60.0)

	print("=== TODAS LAS PRUEBAS DEL MOTOR DE FAUNA Y PALOMA PASARON ===")
	quit(0)
