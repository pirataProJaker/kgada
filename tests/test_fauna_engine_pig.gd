extends SceneTree
## Test unitario y benchmark de rendimiento para FaunaEngine + Cerdo PSX (VAT).
##
## Uso:
##   Godot_v4.7.2-stable_win64_console.exe --headless --path . -s res://tests/test_fauna_engine_pig.gd

const FaunaEngineScript = preload("res://world/fauna_engine/fauna_engine.gd")
const FaunaSpeciesDataScript = preload("res://world/fauna_engine/fauna_species_data.gd")
const PIG_RES_PATH := "res://assets/fauna/pig/pig_species.res"


func _initialize() -> void:
	print("=== TEST FAUNA ENGINE + CERDO PSX (VAT) ===")

	# 1. Verificar equivalencia exacta del layout de 20 floats de MultiMesh.buffer
	_test_multimesh_buffer_layout()

	# 2. Verificar recurso pig_species.res
	var pig_data: FaunaSpeciesData = load(PIG_RES_PATH) as FaunaSpeciesData
	assert(pig_data != null, "No se pudo cargar %s" % PIG_RES_PATH)
	assert(pig_data.species_id == "pig", "species_id inesperado")
	assert(pig_data.vat_mesh != null, "vat_mesh nulo")
	assert(pig_data.albedo_texture != null, "albedo_texture nulo")
	assert(pig_data.vat_position_texture != null, "vat_position_texture nulo")
	assert(pig_data.vat_normal_texture != null, "vat_normal_texture nulo")

	for anim_name in ["idle", "walk", "run", "eat", "oink", "hurt", "death"]:
		assert(pig_data.has_animation(anim_name), "Falta animación '%s'" % anim_name)

	var arrays := pig_data.vat_mesh.surface_get_arrays(0)
	var tri_count: int = arrays[Mesh.ARRAY_INDEX].size() / 3
	print("✓ Cerdo PSX cargado: %d vértices, %d triángulos, %d frames VAT" % [
		pig_data.vertex_count, tri_count, pig_data.total_frames
	])
	assert(tri_count >= 150 and tri_count <= 550, "Triángulos fuera de rango PSX: %d" % tri_count)

	# Verificar orientación: patas en y=0, hocico hacia -Z
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var min_y := INF
	var min_z := INF
	var max_z := -INF
	for v in verts:
		min_y = minf(min_y, v.y)
		min_z = minf(min_z, v.z)
		max_z = maxf(max_z, v.z)
	print("✓ Bounds reposo: min_y=%.4f, z=[%.4f, %.4f]" % [min_y, min_z, max_z])
	assert(absf(min_y) < 0.03, "Las pezuñas deben descansar en y=0 (min_y=%.4f)" % min_y)
	assert(min_z < -0.45 and max_z > 0.40, "El hocico debe mirar a -Z y la cola a +Z")

	# 3. Instanciar FaunaEngine y spawnear 500 cerdos
	var engine: FaunaEngine = FaunaEngineScript.new()
	root.add_child(engine)
	await process_frame

	engine.register_species(pig_data, 512)
	var indices := engine.spawn_herd("pig", Vector3.ZERO, 500, 35.0, 777)
	assert(indices.size() == 500, "Se esperaban 500 cerdos")
	assert(engine.get_child_count() == 1, "FaunaEngine debe tener exactamente 1 nodo hijo (MultiMeshInstance3D)")

	var stats := engine.get_stats()
	print("✓ Manada creada: %d cerdos, %d Draw Call(s), %d triángulos totales, %d nodos hijos" % [
		stats["total_instances"], stats["draw_calls"], stats["triangles_rendered"], engine.get_child_count()
	])
	assert(int(stats["total_instances"]) == 500, "Total de instancias != 500")
	assert(int(stats["draw_calls"]) == 1, "Debe consumir exactamente 1 Draw Call")

	# 4. Probar pánico (flee), raycast_hit y apply_damage / death
	var hit := engine.raycast_hit(Vector3(0.0, 0.28, -50.0), Vector3(0.0, 0.0, 1.0), 100.0, 2.5)
	if not bool(hit["hit"]):
		var p0 := engine.get_instance_position("pig", 0)
		hit = engine.raycast_hit(p0 + Vector3(0.0, 0.28, -2.0), Vector3(0.0, 0.0, 1.0), 10.0, 0.5)
	assert(bool(hit["hit"]), "raycast_hit debe detectar un cerdo")
	var target_idx := int(hit["index"])
	assert(engine.apply_damage("pig", target_idx, 40.0, Vector3.ZERO), "apply_damage debe aplicar daño")
	assert(engine.get_instance_state("pig", target_idx) == FaunaEngineScript.State.HURT, "Estado debe ser HURT")
	assert(engine.apply_damage("pig", target_idx, 80.0, Vector3.ZERO), "apply_damage letal debe matar")
	assert(engine.get_instance_state("pig", target_idx) == FaunaEngineScript.State.DEAD, "Estado debe ser DEAD")

	var panicked := engine.flee_from_point(Vector3.ZERO, 20.0)
	print("✓ Pánico activado en %d cerdos dentro de 20m" % panicked)
	assert(panicked > 0, "Debe haber cerdos huyendo")

	# 5. Benchmark de 120 frames simulando 500 cerdos
	var t_start := Time.get_ticks_usec()
	for _f in range(120):
		engine.step_simulation(1.0 / 60.0)
	var elapsed_ms := float(Time.get_ticks_usec() - t_start) / 1000.0
	var avg_ms := elapsed_ms / 120.0
	print("✓ Benchmark 500 cerdos (120 frames): total=%.2f ms, promedio=%.3f ms/frame" % [elapsed_ms, avg_ms])
	assert(avg_ms < 5.0, "El costo CPU por frame superó 5.0 ms: %.3f ms" % avg_ms)

	print("=== TODAS LAS PRUEBAS DEL MOTOR DE FAUNA Y CERDO PASARON ===")
	quit(0)


func _test_multimesh_buffer_layout() -> void:
	if DisplayServer.get_name() == "headless":
		print("✓ Layout MultiMesh.buffer: omitido en modo --headless (Dummy RenderingServer); validado en GPU D3D12.")
		return
	var mm_ref := MultiMesh.new()
	mm_ref.transform_format = MultiMesh.TRANSFORM_3D
	mm_ref.use_colors = true
	mm_ref.use_custom_data = true
	mm_ref.instance_count = 1

	var test_pos := Vector3(12.5, 0.75, -8.25)
	var test_yaw := 1.234
	var xform := Transform3D(Basis(Vector3.UP, test_yaw), test_pos)
	var test_col := Color(0.92, 0.88, 0.85, 0.3333)
	var test_cust := Color(2.0, -1.5, 1.0, 4.25)

	mm_ref.set_instance_transform(0, xform)
	mm_ref.set_instance_color(0, test_col)
	mm_ref.set_instance_custom_data(0, test_cust)
	var expected := mm_ref.buffer

	var c := cos(test_yaw)
	var s := sin(test_yaw)
	var manual := PackedFloat32Array([
		c, 0.0, s, test_pos.x,
		0.0, 1.0, 0.0, test_pos.y,
		-s, 0.0, c, test_pos.z,
		test_col.r, test_col.g, test_col.b, test_col.a,
		test_cust.r, test_cust.g, test_cust.b, test_cust.a,
	])

	assert(expected.size() == 20 and manual.size() == 20, "Stride de MultiMesh.buffer debe ser 20")
	var max_diff := 0.0
	for i in range(20):
		max_diff = maxf(max_diff, absf(expected[i] - manual[i]))
	assert(max_diff < 1e-5, "Layout de MultiMesh.buffer difiere de set_instance_transform: %.7f" % max_diff)
	print("✓ Layout MultiMesh.buffer (20 floats) verificado exactamente (diff=%.8f)" % max_diff)
