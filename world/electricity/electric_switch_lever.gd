class_name ElectricSwitchLever
extends StaticBody3D

## Palanca física interactiva para cajas de switch eléctrico CFE (Play Sector X).
## Toda la geometría estática del pilar, medidor CFE, mufa y gabinete se renderiza
## vía ObjectEngine (+0 Draw Calls); este nodo ligero provee exclusivamente la
## palanca articulada y su colisión de interacción (interact / toggle_switch).

signal switch_toggled(is_closed: bool)

@export var meter_id: String = "CFE-0000"
@export var assigned_house_id: String = ""
@export var switch_closed: bool = true:
	set(val):
		switch_closed = val
		_update_switch_visual()
		switch_toggled.emit(switch_closed)

static var _shared_arm_mesh: BoxMesh = null
static var _shared_handle_mesh: BoxMesh = null
static var _shared_arm_mat: StandardMaterial3D = null
static var _shared_handle_mat: StandardMaterial3D = null
static var _shared_hitbox_shape: BoxShape3D = null

var _lever_pivot: Node3D = null


func _ready() -> void:
	add_to_group("interactable")
	add_to_group("electric_switch")
	_ensure_shared_resources()
	_build_lever()


## Alterna el estado físico del switch eléctrico (+35° conectado / -35° cortado)
func toggle_switch() -> void:
	self.switch_closed = not self.switch_closed
	print("[ElectricSwitch %s] Switch %s para casa '%s'" % [
		meter_id,
		"CONECTADO" if switch_closed else "CORTADO",
		assigned_house_id
	])


## Compatibilidad con sistema estándar de raycast del jugador
func interact(_interactor: Node = null) -> void:
	toggle_switch()


static func _ensure_shared_resources() -> void:
	if _shared_arm_mesh == null:
		_shared_arm_mesh = BoxMesh.new()
		_shared_arm_mesh.size = Vector3(0.012, 0.055, 0.012)

	if _shared_handle_mesh == null:
		_shared_handle_mesh = BoxMesh.new()
		_shared_handle_mesh.size = Vector3(0.018, 0.022, 0.018)

	if _shared_arm_mat == null:
		_shared_arm_mat = StandardMaterial3D.new()
		_shared_arm_mat.albedo_color = Color(0.20, 0.20, 0.20)
		_shared_arm_mat.metallic = 0.60
		_shared_arm_mat.roughness = 0.45

	if _shared_handle_mat == null:
		_shared_handle_mat = StandardMaterial3D.new()
		_shared_handle_mat.albedo_color = Color(0.85, 0.15, 0.10) # Rojo CFE
		_shared_handle_mat.roughness = 0.40

	if _shared_hitbox_shape == null:
		_shared_hitbox_shape = BoxShape3D.new()
		_shared_hitbox_shape.size = Vector3(0.08, 0.14, 0.10)


func _build_lever() -> void:
	for child in get_children():
		child.queue_free()

	var hitbox := CollisionShape3D.new()
	hitbox.name = "SwitchHitbox"
	hitbox.shape = _shared_hitbox_shape
	hitbox.position = Vector3(0.008, 0.025, 0.0)
	add_child(hitbox)

	_lever_pivot = Node3D.new()
	_lever_pivot.name = "LeverPivot"
	add_child(_lever_pivot)

	var arm := MeshInstance3D.new()
	arm.name = "LeverArm"
	arm.mesh = _shared_arm_mesh
	arm.material_override = _shared_arm_mat
	arm.position = Vector3(0.008, 0.025, 0.0)
	_lever_pivot.add_child(arm)

	var handle := MeshInstance3D.new()
	handle.name = "HandleGrip"
	handle.mesh = _shared_handle_mesh
	handle.material_override = _shared_handle_mat
	handle.position = Vector3(0.008, 0.055, 0.0)
	_lever_pivot.add_child(handle)

	_update_switch_visual()


func _update_switch_visual() -> void:
	if _lever_pivot != null:
		_lever_pivot.rotation_degrees.z = 35.0 if switch_closed else -35.0
