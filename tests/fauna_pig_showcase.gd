extends Node3D
## Escena de prueba interactiva del Motor de Fauna (500 cerdos PSX animados en 1 Draw Call).
## Controles:
## - WASD + Mouse (clic derecho): mover cámara libre
## - ESPACIO: asustar a los cerdos cercanos (huida)
## - CLIC IZQUIERDO: disparar rayo de daño al cerdo bajo el cursor

const FaunaEngineScript = preload("res://world/fauna_engine/fauna_engine.gd")
const PIG_SPECIES: FaunaSpeciesData = preload("res://assets/fauna/pig/pig_species.res")

@export var pig_count: int = 500
@export var herd_radius: float = 28.0

var _fauna_engine: FaunaEngine = null
var _camera: Camera3D = null
var _stats_label: Label = null
var _yaw: float = 0.0
var _pitch: float = -0.45


func _ready() -> void:
	_setup_environment()
	_setup_fauna()
	_setup_ui()


func _setup_environment() -> void:
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.45, 0.65, 0.85)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.55, 0.58, 0.62)
	e.ambient_light_energy = 0.9
	env.environment = e
	add_child(env)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-52.0, 35.0, 0.0)
	sun.light_energy = 1.25
	sun.shadow_enabled = true
	add_child(sun)

	var ground := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(120.0, 120.0)
	ground.mesh = plane
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.24, 0.42, 0.18)
	mat.roughness = 0.95
	ground.material_override = mat
	add_child(ground)

	_camera = Camera3D.new()
	_camera.position = Vector3(0.0, 8.5, 18.0)
	_camera.rotation = Vector3(_pitch, _yaw, 0.0)
	_camera.current = true
	add_child(_camera)


func _setup_fauna() -> void:
	_fauna_engine = FaunaEngineScript.new()
	_fauna_engine.wander_bounds_radius = herd_radius + 6.0
	add_child(_fauna_engine)
	_fauna_engine.register_species(PIG_SPECIES, pig_count)
	_fauna_engine.spawn_herd("pig", Vector3.ZERO, pig_count, herd_radius, 1337)


func _setup_ui() -> void:
	var canvas := CanvasLayer.new()
	add_child(canvas)

	_stats_label = Label.new()
	_stats_label.position = Vector2(300, 16)
	_stats_label.add_theme_font_size_override("font_size", 18)
	_stats_label.add_theme_color_override("font_color", Color.WHITE)
	_stats_label.add_theme_color_override("font_shadow_color", Color.BLACK)
	_stats_label.add_theme_constant_override("shadow_offset_x", 2)
	_stats_label.add_theme_constant_override("shadow_offset_y", 2)
	canvas.add_child(_stats_label)


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT):
		_yaw -= event.relative.x * 0.004
		_pitch = clampf(_pitch - event.relative.y * 0.004, -1.45, 1.2)
		_camera.rotation = Vector3(_pitch, _yaw, 0.0)
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
		var origin := _camera.project_ray_origin(event.position)
		var dir := _camera.project_ray_normal(event.position)
		var hit := _fauna_engine.raycast_hit(origin, dir, 120.0, 0.45)
		if bool(hit["hit"]):
			_fauna_engine.apply_damage(str(hit["species_id"]), int(hit["index"]), 50.0, origin)
			_fauna_engine.flee_from_point(hit["position"], 8.0)
	elif event is InputEventKey and event.pressed and event.keycode == KEY_SPACE:
		_fauna_engine.flee_from_point(_camera.global_position, 22.0)


func _process(delta: float) -> void:
	var move := Vector3.ZERO
	var fwd := -_camera.global_transform.basis.z
	var right := _camera.global_transform.basis.x
	if Input.is_key_pressed(KEY_W):
		move += fwd
	if Input.is_key_pressed(KEY_S):
		move -= fwd
	if Input.is_key_pressed(KEY_D):
		move += right
	if Input.is_key_pressed(KEY_A):
		move -= right
	if Input.is_key_pressed(KEY_E):
		move += Vector3.UP
	if Input.is_key_pressed(KEY_Q):
		move -= Vector3.UP
	if move.length_squared() > 0.001:
		var spd := 24.0 if Input.is_key_pressed(KEY_SHIFT) else 10.0
		_camera.global_position += move.normalized() * spd * delta

	var stats := _fauna_engine.get_stats()
	_stats_label.text = (
		"FaunaEngine (VAT + MultiMesh)\n"
		+ "Cerdos: %d activos (%d totales) | Draw Calls: %d | Triángulos: %d\n"
		+ "CPU Simulación: %.3f ms/frame | FPS: %d\n"
		+ "[WASD+ClickDer: Mover | Espacio: Asustar | ClickIzq: Golpear]"
	) % [
		stats["alive_instances"],
		stats["total_instances"],
		stats["draw_calls"],
		stats["triangles_rendered"],
		stats["last_tick_cpu_ms"],
		Engine.get_frames_per_second(),
	]
