extends Node3D

const ARTIFACT_DIR := "C:/Users/Eduardo Contreras/.gemini/antigravity-ide/brain/248539f5-aab5-4f97-8211-5430bc2e0839"
const ShowcaseScript = preload("res://tests/test_street_types_showcase.gd")

var _showcase: Node3D
var _camera: Camera3D

func _ready() -> void:
	_showcase = ShowcaseScript.new()
	_showcase.is_capture_mode = true
	add_child(_showcase)

	_camera = _showcase.get_node("ShowcaseCamera") as Camera3D
	if _camera == null:
		_camera = Camera3D.new()
		_camera.current = true
		add_child(_camera)

	_run_captures()

func _wait_frames(count: int) -> void:
	for i in range(count):
		await get_tree().process_frame

func _capture_and_save(filename: String) -> void:
	await _wait_frames(10)
	var img := get_viewport().get_texture().get_image()
	if img != null:
		var target_path := ARTIFACT_DIR + "/" + filename
		img.save_png(target_path)
		print("[StreetsCapture] Guardado: ", filename)

func _run_captures() -> void:
	await _wait_frames(15)

	# 1. Vista Panorámica de Todo el Catálogo (Bahías 1 a 6 + Manzana)
	_camera.position = Vector3(-15.0, 48.0, 80.0)
	_camera.look_at(Vector3(-15.0, 0.0, -10.0), Vector3.UP)
	await _capture_and_save("streets_panoramic_hierarchy.png")

	# 2. Calle de Colonia de 3 Carriles (Bahía 6 en X = +65.0)
	# 1 carril central de circulación continua + 2 carriles de estacionamiento laterales
	_camera.position = Vector3(65.0 + 8.0, 4.5, 22.0)
	_camera.look_at(Vector3(65.0, 0.5, 0.0), Vector3.UP)
	await _capture_and_save("residential_3lane_colonia.png")

	# 3. Vista Top-Down rasante de la Calle de Colonia (3 carriles) mostrando líneas blancas discontinuas y banqueta
	_camera.position = Vector3(65.0, 14.0, 5.0)
	_camera.look_at(Vector3(65.0, 0.0, 0.0), Vector3.UP)
	await _capture_and_save("residential_3lane_topdown.png")

	# 4. Avenida de 6 Carriles con Camellón de 2m (Bahía 3 en X = -40.0)
	# Arteria principal conectora de colonias / camino al centro
	_camera.position = Vector3(-40.0 + 15.0, 6.0, 24.0)
	_camera.look_at(Vector3(-40.0, 0.8, -4.0), Vector3.UP)
	await _capture_and_save("avenue_6lane_collector.png")

	# 5. Manzana interactiva con calle de colonia de 3 carriles (X = +105.0)
	_camera.position = Vector3(105.0, 22.0, 60.0)
	_camera.look_at(Vector3(105.0, 0.0, 0.0), Vector3.UP)
	await _capture_and_save("interactive_block_3lane_colonia.png")

	print("[StreetsCapture] ¡Todas las capturas completadas con éxito!")
	await _wait_frames(5)
	get_tree().quit(0)
