@tool
extends Node3D
class_name WoodenDoor

## Puerta de madera con textura PSX y bisagra interactiva (tecla E).
## Medida estándar correspondiente al marco de puerta: 1.30m ancho x 2.10m alto.

@export var door_width: float = 1.30
@export var door_height: float = 2.10
@export var door_thickness: float = 0.06
@export var open_angle_deg: float = 105.0
@export var angular_speed: float = 220.0
@export_range(0, 7) var door_style: int = 0:
	set(val):
		door_style = clampi(val, 0, 7)
		if is_inside_tree() and door_slab != null:
			_setup_door_geometry()

var _is_open := false
var _current_angle := 0.0
var _target_angle := 0.0

var hinge: Node3D
var door_slab: StaticBody3D
var mesh_instance: MeshInstance3D
var collision_shape: CollisionShape3D

static var _door_mesh_cache: Dictionary = {}
static var _door_mat_cache: Dictionary = {}
const DOOR_SLAB_SCRIPT := preload("res://world/city/door_slab.gd")

func _ready() -> void:
	_setup_door_geometry()
	set_physics_process(false)

func _setup_door_geometry() -> void:
	# 1. Hinge (Pivote en el marco izquierdo x = -w/2)
	hinge = get_node_or_null("Hinge")
	if hinge == null:
		hinge = Node3D.new()
		hinge.name = "Hinge"
		add_child(hinge)

	hinge.position = Vector3(-door_width * 0.5, 0.0, 0.0)

	# 2. Hoja de la puerta (StaticBody3D)
	door_slab = hinge.get_node_or_null("DoorSlab")
	if door_slab == null:
		door_slab = StaticBody3D.new()
		door_slab.name = "DoorSlab"
		door_slab.set_script(DOOR_SLAB_SCRIPT)
		hinge.add_child(door_slab)

	door_slab.position = Vector3(door_width * 0.5, door_height * 0.5, 0.0)

	# 3. Colisión de la hoja
	collision_shape = door_slab.get_node_or_null("CollisionShape3D")
	if collision_shape == null:
		collision_shape = CollisionShape3D.new()
		collision_shape.name = "CollisionShape3D"
		var box := BoxShape3D.new()
		box.size = Vector3(door_width, door_height, door_thickness)
		collision_shape.shape = box
		door_slab.add_child(collision_shape)
	elif collision_shape.shape is BoxShape3D:
		collision_shape.shape.size = Vector3(door_width, door_height, door_thickness)

	# 4. Malla texturizada compartida + material compartido por estilo
	var mesh_key := "%d_%d_%d" % [roundi(door_width * 100.0), roundi(door_height * 100.0), roundi(door_thickness * 100.0)]
	var door_mesh: ArrayMesh = _door_mesh_cache.get(mesh_key, null)
	if door_mesh == null:
		door_mesh = _generate_door_mesh(door_width, door_height, door_thickness)
		_door_mesh_cache[mesh_key] = door_mesh

	var mat: StandardMaterial3D = _door_mat_cache.get(door_style, null)
	if mat == null:
		mat = StandardMaterial3D.new()
		var tex: Texture2D
		var path := "res://assets/building/doors/door_%d.png" % door_style
		if not ResourceLoader.exists(path):
			path = "res://assets/building/wood_door.png"
		if ResourceLoader.exists(path):
			tex = load(path)
		if tex == null:
			var img := Image.new()
			if img.load(path) == OK:
				tex = ImageTexture.create_from_image(img)
		mat.albedo_texture = tex
		mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
		mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		mat.roughness = 0.85
		_door_mat_cache[door_style] = mat

	mesh_instance = door_slab.get_node_or_null("MeshInstance3D")
	if mesh_instance == null:
		mesh_instance = MeshInstance3D.new()
		mesh_instance.name = "MeshInstance3D"
		mesh_instance.mesh = door_mesh
		mesh_instance.material_override = mat
		door_slab.add_child(mesh_instance)
	else:
		mesh_instance.mesh = door_mesh
		mesh_instance.material_override = mat
	mesh_instance.visibility_range_end = 95.0
	mesh_instance.visibility_range_end_margin = 10.0
	mesh_instance.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF

func _physics_process(delta: float) -> void:
	if Engine.is_editor_hint():
		return
	if hinge == null:
		set_physics_process(false)
		return
	if absf(_target_angle - _current_angle) > 0.05:
		var step := clampf(_target_angle - _current_angle, -angular_speed * delta, angular_speed * delta)
		_current_angle += step
		hinge.rotation_degrees.y = _current_angle
	else:
		_current_angle = _target_angle
		hinge.rotation_degrees.y = _current_angle
		set_physics_process(false)

## Punto de interacción al presionar [E] (ver InteractController)
func interact(interactor: Node = null) -> void:
	toggle_door(interactor)

func toggle_door(interactor: Node = null) -> void:
	_is_open = not _is_open
	if _is_open:
		var open_sign := 1.0
		if interactor and interactor is Node3D:
			var local_pos := to_local(interactor.global_position)
			if local_pos.z > 0.0:
				open_sign = -1.0
			else:
				open_sign = 1.0
		_target_angle = open_angle_deg * open_sign
	else:
		_target_angle = 0.0
	set_physics_process(true)

static func _generate_door_mesh(w: float, h: float, d: float) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	var hx := w * 0.5
	var hy := h * 0.5
	var hz := d * 0.5

	# Cara frontal (+Z)
	st.set_normal(Vector3(0, 0, 1))
	st.set_uv(Vector2(0, 1)); st.add_vertex(Vector3(-hx, -hy, hz))
	st.set_uv(Vector2(1, 1)); st.add_vertex(Vector3(hx, -hy, hz))
	st.set_uv(Vector2(1, 0)); st.add_vertex(Vector3(hx, hy, hz))

	st.set_uv(Vector2(0, 1)); st.add_vertex(Vector3(-hx, -hy, hz))
	st.set_uv(Vector2(1, 0)); st.add_vertex(Vector3(hx, hy, hz))
	st.set_uv(Vector2(0, 0)); st.add_vertex(Vector3(-hx, hy, hz))

	# Cara trasera (-Z)
	st.set_normal(Vector3(0, 0, -1))
	st.set_uv(Vector2(0, 1)); st.add_vertex(Vector3(hx, -hy, -hz))
	st.set_uv(Vector2(1, 1)); st.add_vertex(Vector3(-hx, -hy, -hz))
	st.set_uv(Vector2(1, 0)); st.add_vertex(Vector3(-hx, hy, -hz))

	st.set_uv(Vector2(0, 1)); st.add_vertex(Vector3(hx, -hy, -hz))
	st.set_uv(Vector2(1, 0)); st.add_vertex(Vector3(-hx, hy, -hz))
	st.set_uv(Vector2(0, 0)); st.add_vertex(Vector3(hx, hy, -hz))

	# Borde izquierdo (-X)
	st.set_normal(Vector3(-1, 0, 0))
	st.set_uv(Vector2(0.05, 1)); st.add_vertex(Vector3(-hx, -hy, -hz))
	st.set_uv(Vector2(0.05, 1)); st.add_vertex(Vector3(-hx, -hy, hz))
	st.set_uv(Vector2(0.05, 0)); st.add_vertex(Vector3(-hx, hy, hz))

	st.set_uv(Vector2(0.05, 1)); st.add_vertex(Vector3(-hx, -hy, -hz))
	st.set_uv(Vector2(0.05, 0)); st.add_vertex(Vector3(-hx, hy, hz))
	st.set_uv(Vector2(0.05, 0)); st.add_vertex(Vector3(-hx, hy, -hz))

	# Borde derecho (+X)
	st.set_normal(Vector3(1, 0, 0))
	st.set_uv(Vector2(0.95, 1)); st.add_vertex(Vector3(hx, -hy, hz))
	st.set_uv(Vector2(0.95, 1)); st.add_vertex(Vector3(hx, -hy, -hz))
	st.set_uv(Vector2(0.95, 0)); st.add_vertex(Vector3(hx, hy, -hz))

	st.set_uv(Vector2(0.95, 1)); st.add_vertex(Vector3(hx, -hy, hz))
	st.set_uv(Vector2(0.95, 0)); st.add_vertex(Vector3(hx, hy, -hz))
	st.set_uv(Vector2(0.95, 0)); st.add_vertex(Vector3(hx, hy, hz))

	# Borde superior (+Y)
	st.set_normal(Vector3(0, 1, 0))
	st.set_uv(Vector2(0, 0.05)); st.add_vertex(Vector3(-hx, hy, hz))
	st.set_uv(Vector2(1, 0.05)); st.add_vertex(Vector3(hx, hy, hz))
	st.set_uv(Vector2(1, 0.05)); st.add_vertex(Vector3(hx, hy, -hz))

	st.set_uv(Vector2(0, 0.05)); st.add_vertex(Vector3(-hx, hy, hz))
	st.set_uv(Vector2(1, 0.05)); st.add_vertex(Vector3(hx, hy, -hz))
	st.set_uv(Vector2(0, 0.05)); st.add_vertex(Vector3(-hx, hy, -hz))

	# Borde inferior (-Y)
	st.set_normal(Vector3(0, -1, 0))
	st.set_uv(Vector2(0, 0.95)); st.add_vertex(Vector3(-hx, -hy, -hz))
	st.set_uv(Vector2(1, 0.95)); st.add_vertex(Vector3(hx, -hy, -hz))
	st.set_uv(Vector2(1, 0.95)); st.add_vertex(Vector3(hx, -hy, hz))

	st.set_uv(Vector2(0, 0.95)); st.add_vertex(Vector3(-hx, -hy, -hz))
	st.set_uv(Vector2(1, 0.95)); st.add_vertex(Vector3(hx, -hy, hz))
	st.set_uv(Vector2(0, 0.95)); st.add_vertex(Vector3(-hx, -hy, hz))

	return st.commit()
