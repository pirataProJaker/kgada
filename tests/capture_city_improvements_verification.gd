extends Node3D

const ARTIFACT_DIR := "C:/Users/Eduardo Contreras/.gemini/antigravity-ide/brain/248539f5-aab5-4f97-8211-5430bc2e0839"

var _city: CityLayoutGenerator
var _camera: Camera3D

func _ready() -> void:
	_setup_environment()
	_setup_camera()
	_setup_city()
	_run_captures()

func _setup_environment() -> void:
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.28, 0.45, 0.68)
	sky_mat.sky_horizon_color = Color(0.74, 0.80, 0.88)
	sky_mat.ground_bottom_color = Color(0.18, 0.22, 0.16)

	var sky := Sky.new()
	sky.sky_material = sky_mat

	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_color = Color(0.70, 0.74, 0.80)
	env.ambient_light_energy = 1.2
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC

	var world_env := WorldEnvironment.new()
	world_env.environment = env
	add_child(world_env)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50.0, 45.0, 0.0)
	sun.light_color = Color(1.0, 0.98, 0.92)
	sun.light_energy = 1.35
	sun.shadow_enabled = true
	add_child(sun)

	var ground := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(1000.0, 1000.0)
	ground.mesh = plane
	var ground_mat := StandardMaterial3D.new()
	ground_mat.albedo_color = Color(0.28, 0.38, 0.22)
	ground_mat.roughness = 0.95
	ground.material_override = ground_mat
	add_child(ground)

func _setup_camera() -> void:
	_camera = Camera3D.new()
	_camera.name = "CaptureCamera"
	_camera.current = true
	_camera.fov = 65.0
	_camera.far = 2000.0
	add_child(_camera)

func _setup_city() -> void:
	_city = CityLayoutGenerator.new()
	_city.name = "City"
	_city.city_length = 360.0
	_city.neighborhood_zone = CityRoadPatterns.NeighborhoodZoneType.ZONAS_MIXTAS
	_city.avenue_type = CityRoadPatterns.AvenueType.DIVIDED_BOULEVARD
	_city.neighborhood_pattern = CityRoadPatterns.NeighborhoodPattern.STAGGERED_GRID
	_city.generate_houses = true
	_city.scatter_decorations = true
	_city.show_parcel_outlines = false
	add_child(_city)
	_city.generate_city()

func _wait_frames(count: int) -> void:
	for i in range(count):
		await get_tree().process_frame

func _capture_and_save(filename: String) -> void:
	await _wait_frames(6)
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	if img != null:
		var target_path := ARTIFACT_DIR + "/" + filename
		img.save_png(target_path)
		print("[VisualVerification] Captura guardada: ", filename)

func _run_captures() -> void:
	await _wait_frames(12)

	# 1. VERIFICACIÓN CRUCIAL DE INTERSECCIÓN CON CAMELLÓN CENTRAL:
	# El camellón se corta antes del cruce de la avenida transversal (Z = -60).
	# Cámara a media altura enfocando el cruce de la avenida de 6 carriles y el boulevard central.
	_camera.position = Vector3(28.0, 18.0, -28.0)
	_camera.look_at(Vector3(0.0, 0.0, -60.0), Vector3.UP)
	await _capture_and_save("verification_intersection_median_open.png")

	# 1b. VISTA CENITAL (TOP-DOWN) DEL CRUCE: Demostrar que dentro de la caja de intersección NO hay líneas cruzadas
	_camera.position = Vector3(0.0, 32.0, -60.0)
	_camera.look_at(Vector3(0.0, 0.0, -60.0), Vector3.FORWARD)
	await _capture_and_save("verification_intersection_topdown.png")

	# 1c. VISTA A NIVEL DEL OJO DESDE LA BANQUETA DE LA ESQUINA (Similar a la perspectiva del usuario):
	_camera.position = Vector3(14.0, 1.7, -74.0)
	_camera.look_at(Vector3(-5.0, 0.2, -60.0), Vector3.UP)
	await _capture_and_save("verification_intersection_lines_stopped.png")

	# 2. VISTA DETALLADA RASANTE DE LA INTERSECCIÓN (CERO ARBOLES/MACETAS EN EL CRUCE)
	_camera.position = Vector3(0.0, 3.5, -95.0)
	_camera.look_at(Vector3(0.0, 1.0, -40.0), Vector3.UP)
	await _capture_and_save("verification_intersection_ground_level.png")

	# 3. VERIFICACIÓN DE CASAS Y BANQUETAS EN ESQUINAS Y CUADRAS:
	# Inspeccionar que las casas respetan estrictamente el retiro de banqueta y nunca invaden la calle
	var sample_house_pos := Vector3(-25.0, 0.0, -20.0)
	if _city.block_parcels.size() > 0:
		var p0: Rect2 = _city.block_parcels[0].get("rect", Rect2())
		sample_house_pos = Vector3(p0.position.x + p0.size.x * 0.5, 0.0, p0.position.y + p0.size.y * 0.5)

	_camera.position = sample_house_pos + Vector3(18.0, 6.0, 18.0)
	_camera.look_at(sample_house_pos, Vector3.UP)
	await _capture_and_save("verification_houses_sidewalk_clearance.png")

	# 4. VISTA PANORÁMICA DE LA CIUDAD PROCEDURAL:
	# Jerarquía vial completa (avenidas de 6 carriles y calles residenciales de 3 carriles)
	_camera.position = Vector3(140.0, 130.0, 150.0)
	_camera.look_at(Vector3(0.0, 0.0, 0.0), Vector3.UP)
	await _capture_and_save("verification_city_panoramic_overview.png")

	# 5. VISTA DE CALLE RESIDENCIAL DE 3 CARRILES CON CASAS Y BANQUETAS
	_camera.position = Vector3(-55.0, 2.5, 0.0)
	_camera.look_at(Vector3(-55.0, 2.0, 40.0), Vector3.UP)
	await _capture_and_save("verification_residential_3lane_streetview.png")

	# 6. VISTA EXACTA AL FRENTE DEL CAMELLÓN DE 6 CARRILES (Árboles/Macetas y Postes del Motor de Objetos)
	_camera.position = Vector3(4.5, 2.0, -35.0)
	_camera.look_at(Vector3(0.0, 2.0, 10.0), Vector3.UP)
	await _capture_and_save("verification_median_trees_and_streetlights.png")

	# 7. VISTA EN PRIMER PLANO DE LA ESQUINA REDONDEADA (Curved Sidewalk Corner)
	_camera.position = Vector3(18.0, 5.0, -78.0)
	_camera.look_at(Vector3(13.5, 0.2, -73.5), Vector3.UP)
	await _capture_and_save("verification_curved_corner_closeup.png")

	print("[VisualVerification] ✓ Todas las capturas de verificación completadas exitosamente.")
	get_tree().quit(0)
