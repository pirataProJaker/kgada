extends Node3D
class_name PlayerHitboxes
## Hitboxes anatómicas ligeras del jugador (7 Area3D sin colisión de movimiento).
## Zonas (coinciden con `PlayerStats.HitZone` y `rust_core::ballistics`):
##   - HEAD (0):    multiplicador del arma (`1.6x–2.4x`), protegido por casco
##   - CHEST (1):   `1.05x`, protegido por chaleco
##   - STOMACH (2): `0.95x`, protegido por chaleco
##   - ARM (3):     `0.72x`, sin chaleco, provoca *aim punch*
##   - LEG (4):     `0.68x`, sin chaleco, ralentiza brevemente

const HITBOX_COLLISION_LAYER := 1 << 7 # Capa 8 dedicada exclusivamente a raycasts balísticos

var _owner_player: Node3D = null
var _areas: Array[Area3D] = []
var _stand_positions: Array[Vector3] = []
var _crouch_positions: Array[Vector3] = []
var _is_crouched := false


func setup(owner_player: Node3D) -> void:
	_owner_player = owner_player
	if not _areas.is_empty():
		return

	# 1. Cabeza (esfera)
	var head_sh := SphereShape3D.new()
	head_sh.radius = 0.20
	_add_zone("Hitbox_Head", PlayerStats.HitZone.HEAD, head_sh, Vector3(0.0, 1.63, 0.0), Vector3(0.0, 1.05, 0.0))

	# 2. Pecho / torso superior
	var chest_sh := BoxShape3D.new()
	chest_sh.size = Vector3(0.42, 0.44, 0.28)
	_add_zone("Hitbox_Chest", PlayerStats.HitZone.CHEST, chest_sh, Vector3(0.0, 1.24, 0.0), Vector3(0.0, 0.74, 0.0))

	# 3. Abdomen
	var stom_sh := BoxShape3D.new()
	stom_sh.size = Vector3(0.38, 0.28, 0.26)
	_add_zone("Hitbox_Stomach", PlayerStats.HitZone.STOMACH, stom_sh, Vector3(0.0, 0.89, 0.0), Vector3(0.0, 0.49, 0.0))

	# 4. Brazos izquierdo y derecho
	var arm_sh := BoxShape3D.new()
	arm_sh.size = Vector3(0.16, 0.56, 0.18)
	_add_zone("Hitbox_ArmL", PlayerStats.HitZone.ARM, arm_sh, Vector3(-0.31, 1.16, 0.0), Vector3(-0.31, 0.69, 0.0))
	_add_zone("Hitbox_ArmR", PlayerStats.HitZone.ARM, arm_sh, Vector3(0.31, 1.16, 0.0), Vector3(0.31, 0.69, 0.0))

	# 5. Piernas izquierda y derecha
	var leg_sh := BoxShape3D.new()
	leg_sh.size = Vector3(0.18, 0.76, 0.22)
	_add_zone("Hitbox_LegL", PlayerStats.HitZone.LEG, leg_sh, Vector3(-0.13, 0.38, 0.0), Vector3(-0.14, 0.22, 0.0))
	_add_zone("Hitbox_LegR", PlayerStats.HitZone.LEG, leg_sh, Vector3(0.13, 0.38, 0.0), Vector3(0.14, 0.22, 0.0))


func _add_zone(zone_name: String, zone_id: int, shape: Shape3D, stand_pos: Vector3, crouch_pos: Vector3) -> void:
	var area := Area3D.new()
	area.name = zone_name
	area.collision_layer = HITBOX_COLLISION_LAYER
	area.collision_mask = 0
	area.monitoring = false
	area.monitorable = true
	area.position = stand_pos
	area.set_meta("hit_zone", zone_id)
	area.set_meta("is_headshot", zone_id == PlayerStats.HitZone.HEAD)
	area.set_meta("damage_target", _owner_player)
	area.add_to_group("player_hitbox")
	if zone_id == PlayerStats.HitZone.HEAD:
		area.add_to_group("hitbox_head")

	var cs := CollisionShape3D.new()
	cs.shape = shape
	area.add_child(cs)
	add_child(area)

	_areas.append(area)
	_stand_positions.append(stand_pos)
	_crouch_positions.append(crouch_pos)


func get_all_rids() -> Array[RID]:
	var rids: Array[RID] = []
	for a in _areas:
		if is_instance_valid(a):
			rids.append(a.get_rid())
	return rids


func set_crouched(crouched: bool) -> void:
	if _is_crouched == crouched:
		return
	_is_crouched = crouched
	for i in range(_areas.size()):
		var a := _areas[i]
		if is_instance_valid(a):
			a.position = _crouch_positions[i] if crouched else _stand_positions[i]


func set_enabled(enabled: bool) -> void:
	for a in _areas:
		if is_instance_valid(a):
			a.monitorable = enabled
			a.collision_layer = HITBOX_COLLISION_LAYER if enabled else 0


## Fuerza la sincronización inmediata de los `Area3D` en el servidor físico (Jolt/Godot)
## para que un `intersect_ray` dentro del mismo callback RPC vea la pose retrocedida.
func sync_physics_transforms() -> void:
	force_update_transform()
	for a in _areas:
		if is_instance_valid(a):
			a.force_update_transform()
			PhysicsServer3D.area_set_transform(a.get_rid(), a.global_transform)
