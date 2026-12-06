class_name LadderZone
extends Area3D
## Volumen de trepado. Mientras el jugador esté dentro, `player.gd` sustituye la gravedad
## por movimiento vertical (W sube, S baja).

@export var zone_size: Vector3 = Vector3(0.9, 3.0, 0.9)


func _ready() -> void:
	collision_layer = 0
	collision_mask = 1
	monitoring = true
	monitorable = false
	add_to_group("ladder_zones")
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = zone_size
	cs.shape = box
	add_child(cs)
	body_entered.connect(_on_body_entered)
	body_exited.connect(_on_body_exited)


func _on_body_entered(body: Node3D) -> void:
	if body.has_method("ladder_enter"):
		body.call("ladder_enter", global_position.y + zone_size.y * 0.5)


func _on_body_exited(body: Node3D) -> void:
	if body.has_method("ladder_exit"):
		body.call("ladder_exit")
