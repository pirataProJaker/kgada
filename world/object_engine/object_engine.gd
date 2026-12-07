class_name ObjectEngine
extends Node3D

## Motor Central de Objetos, Mobiliario y Props (Play Sector X)
## Arquitectura de Renderizado Ultra-Optimizado a +0 Draw Calls:
## - Ensambla cualquier objeto a partir de una biblioteca de primitivas geométricas estándar.
## - Renderiza todos los objetos del juego en Hardware Instancing agrupados estrictamente por tipo de primitiva.
## - Costo de renderizado: Exactamente 1 Draw Call por tipo de primitiva presente en la escena (típicamente 2 a 4 en total).
## - Todo nuevo objeto/mueble añadido al juego consume +0 Draw Calls adicionales.
## - Integra el Atlas Inteligente (Texture2DArray) con recortes UV por instancia (INSTANCE_CUSTOM).

const ObjectPrimitivesScript = preload("res://world/object_engine/object_primitives.gd")
const ObjectBuilderScript = preload("res://world/object_engine/object_builder.gd")
const FurnitureTextureManagerScript = preload("res://world/furniture/furniture_texture_manager.gd")
const OBJECT_SHADER: Shader = preload("res://world/object_engine/object_engine.gdshader")
const OBJECT_MOBILE_SHADER: Shader = preload("res://world/object_engine/object_engine_mobile.gdshader")

@export var generate_collisions: bool = true
@export var default_roughness: float = 0.75
@export var default_metallic: float = 0.0
@export var visibility_range_end: float = 0.0
@export var enable_distance_guide: bool = true
@export var enable_lod1: bool = true

## Guía Oficial de Distancias, LOD1 y Sombras por categoría de objeto.
const DISTANCE_TIER_GUIDE: Dictionary = {
	ObjectBuilder.DistanceTier.MICRO: {
		"name": "MICRO",
		"lod1_dist": 14.0,
		"end_dist": 32.0,
		"margin": 4.0,
		"cast_shadow": false,
	},
	ObjectBuilder.DistanceTier.INTERIOR: {
		"name": "INTERIOR",
		"lod1_dist": 32.0,
		"end_dist": 72.0,
		"margin": 10.0,
		"cast_shadow": false,
	},
	ObjectBuilder.DistanceTier.EXTERIOR: {
		"name": "EXTERIOR",
		"lod1_dist": 55.0,
		"end_dist": 140.0,
		"margin": 15.0,
		"cast_shadow": true,
	},
	ObjectBuilder.DistanceTier.LANDMARK: {
		"name": "LANDMARK",
		"lod1_dist": 85.0,
		"end_dist": 210.0,
		"margin": 20.0,
		"cast_shadow": true,
	},
}

var _builder: ObjectBuilder = null
var _shared_material: ShaderMaterial = null
var _multimesh_nodes: Dictionary = {} # bucket_key -> MultiMeshInstance3D
var _bucket_meta: Dictionary = {} # bucket_key -> {"prim_type": String, "tier": int, "lod": int}
var _collision_body: StaticBody3D = null


func _init() -> void:
	_builder = ObjectBuilderScript.new()


func _ready() -> void:
	add_to_group("object_engine")
	_init_shared_material()


## Retorna el builder principal para comenzar a alimentar piezas y muebles
func get_builder() -> ObjectBuilder:
	if _builder == null:
		_builder = ObjectBuilderScript.new()
	return _builder


## Añade cualquier mueble o prop delegando al ObjectBuilder
## Compatible 100% con HouseFurniturePlanner y con FurnitureMultiMeshSystem.
func add_furniture_by_script(scr: Variant, t: Transform3D, extra_params: Dictionary = {}) -> void:
	get_builder().add_furniture_by_script(scr, t, extra_params)


## Añade un juego de comedor completo al ObjectBuilder
func add_dining_set(center_t: Transform3D, finish: Variant = 0, chairs_count: int = 4, chair_tucked_dist: float = 0.48) -> void:
	get_builder().add_dining_set(center_t, finish, chairs_count, chair_tucked_dist)


## Añade una alfombra o plano 2D de suelo al ObjectBuilder
func add_planar_floor_prop(t: Transform3D, prop_id: Variant = "rug_00") -> void:
	get_builder().add_planar_floor_prop(t, prop_id)


## Añade un plano 2D de pared al ObjectBuilder
func add_planar_wall_prop(t: Transform3D, prop_id: String) -> void:
	get_builder().add_planar_wall_prop(t, prop_id)


## Alias de compatibilidad con FurnitureMultiMeshSystem
func build(include_collisions: bool = true) -> void:
	generate_collisions = include_collisions
	commit()


## Compatibilidad con estadísticas de UI previas
func get_total_furniture_count() -> int:
	return _builder.get_total_instances() if _builder != null else 0


## Compatibilidad con estadísticas de UI previas
func get_active_multimesh_count() -> int:
	return _multimesh_nodes.size()


## Limpia todos los nodos y registros
func clear() -> void:
	if _builder != null:
		_builder.clear()

	for node in _multimesh_nodes.values():
		if is_instance_valid(node):
			node.queue_free()
	_multimesh_nodes.clear()
	_bucket_meta.clear()

	if is_instance_valid(_collision_body):
		_collision_body.queue_free()
		_collision_body = null


## Construye y envía toda la geometría a la GPU y crea las colisiones consolidadas
func commit(external_builder: ObjectBuilder = null) -> void:
	if external_builder != null and external_builder != _builder:
		_builder.merge_from(external_builder)

	_init_shared_material()

	# Limpiar MultiMeshes y colisiones previas si las hubiera
	for node in _multimesh_nodes.values():
		if is_instance_valid(node):
			node.queue_free()
	_multimesh_nodes.clear()
	_bucket_meta.clear()

	if is_instance_valid(_collision_body):
		_collision_body.queue_free()
		_collision_body = null

	var instances_map := _builder.get_instances_map()
	if instances_map.is_empty():
		return

	# 1. GENERACIÓN DE MULTIMESHES POR PRIMITIVA / TIER / LOD
	if not enable_distance_guide or visibility_range_end > 0.0:
		for prim_type in instances_map:
			var items: Array = instances_map[prim_type]
			if items.is_empty():
				continue

			var mesh := ObjectPrimitivesScript.get_mesh(prim_type)
			if mesh == null:
				continue

			var mmi := MultiMeshInstance3D.new()
			mmi.name = "ObjectEngine_%s_MultiMesh" % prim_type.capitalize()
			mmi.multimesh = _create_multimesh(mesh, items)
			mmi.material_override = _shared_material
			if visibility_range_end > 0.0:
				mmi.visibility_range_end = visibility_range_end
			add_child(mmi)
			_multimesh_nodes[prim_type] = mmi
			_bucket_meta[prim_type] = {
				"prim_type": prim_type,
				"tier": ObjectBuilder.DistanceTier.AUTO,
				"lod": 0
			}
	else:
		for prim_type in instances_map:
			var items: Array = instances_map[prim_type]
			if items.is_empty():
				continue

			var mesh_lod0: ArrayMesh = ObjectPrimitivesScript.get_lod_mesh(prim_type, 0)
			if mesh_lod0 == null:
				continue

			var has_lod := enable_lod1 and ObjectPrimitivesScript.has_lod1(prim_type)
			var mesh_lod1: ArrayMesh = ObjectPrimitivesScript.get_lod_mesh(prim_type, 1) if has_lod else null

			var by_tier: Dictionary = {}
			for raw_entry in items:
				var entry: Dictionary = raw_entry
				var tier_id: int = clampi(
					int(entry.get("distance_tier", ObjectBuilder.DistanceTier.INTERIOR)),
					ObjectBuilder.DistanceTier.MICRO,
					ObjectBuilder.DistanceTier.LANDMARK
				)
				if not by_tier.has(tier_id):
					by_tier[tier_id] = []
				(by_tier[tier_id] as Array).append(entry)

			for tier_key in by_tier:
				var tier_id: int = int(tier_key)
				var tier_items: Array = by_tier[tier_id]
				if tier_items.is_empty():
					continue

				var cfg: Dictionary = DISTANCE_TIER_GUIDE.get(
					tier_id,
					DISTANCE_TIER_GUIDE[ObjectBuilder.DistanceTier.INTERIOR]
				)
				var tier_name: String = str(cfg["name"])
				var lod1_dist: float = float(cfg["lod1_dist"])
				var end_dist: float = float(cfg["end_dist"])
				var margin: float = float(cfg["margin"])
				var shadow_enabled: bool = bool(cfg["cast_shadow"])

				if has_lod and mesh_lod1 != null:
					var key0 := "%s__%s__LOD0" % [prim_type, tier_name]
					var mmi0 := MultiMeshInstance3D.new()
					mmi0.name = "ObjectEngine_%s_%s_LOD0" % [prim_type.capitalize(), tier_name]
					mmi0.multimesh = _create_multimesh(mesh_lod0, tier_items)
					mmi0.material_override = _shared_material
					mmi0.visibility_range_begin = 0.0
					mmi0.visibility_range_begin_margin = 0.0
					mmi0.visibility_range_end = lod1_dist
					mmi0.visibility_range_end_margin = 2.0
					mmi0.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
					mmi0.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadow_enabled else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
					add_child(mmi0)
					_multimesh_nodes[key0] = mmi0
					_bucket_meta[key0] = {"prim_type": prim_type, "tier": tier_id, "lod": 0}

					var key1 := "%s__%s__LOD1" % [prim_type, tier_name]
					var mmi1 := MultiMeshInstance3D.new()
					mmi1.name = "ObjectEngine_%s_%s_LOD1" % [prim_type.capitalize(), tier_name]
					mmi1.multimesh = _create_multimesh(mesh_lod1, tier_items)
					mmi1.material_override = _shared_material
					mmi1.visibility_range_begin = lod1_dist
					mmi1.visibility_range_begin_margin = 2.0
					mmi1.visibility_range_end = end_dist
					mmi1.visibility_range_end_margin = margin
					mmi1.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
					mmi1.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
					add_child(mmi1)
					_multimesh_nodes[key1] = mmi1
					_bucket_meta[key1] = {"prim_type": prim_type, "tier": tier_id, "lod": 1}
				else:
					var key0 := "%s__%s__LOD0" % [prim_type, tier_name]
					var mmi0 := MultiMeshInstance3D.new()
					mmi0.name = "ObjectEngine_%s_%s_LOD0" % [prim_type.capitalize(), tier_name]
					mmi0.multimesh = _create_multimesh(mesh_lod0, tier_items)
					mmi0.material_override = _shared_material
					mmi0.visibility_range_begin = 0.0
					mmi0.visibility_range_begin_margin = 0.0
					mmi0.visibility_range_end = end_dist
					mmi0.visibility_range_end_margin = margin
					mmi0.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
					mmi0.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadow_enabled else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
					add_child(mmi0)
					_multimesh_nodes[key0] = mmi0
					_bucket_meta[key0] = {"prim_type": prim_type, "tier": tier_id, "lod": 0}

	# 2. GENERACIÓN DE COLISIONES CONSOLIDADAS EN 1 SOLO STATICBODY3D
	if generate_collisions:
		var col_list := _builder.get_collisions()
		if not col_list.is_empty():
			_collision_body = StaticBody3D.new()
			_collision_body.name = "ObjectEngine_ConsolidatedCollision"

			for col_data in col_list:
				var col_shape := CollisionShape3D.new()
				var type: String = col_data.get("type", "box")
				var t: Transform3D = col_data.get("transform", Transform3D.IDENTITY)

				match type:
					"box":
						var shape := BoxShape3D.new()
						shape.size = col_data.get("size", Vector3.ONE)
						col_shape.shape = shape
					"cylinder":
						var shape := CylinderShape3D.new()
						shape.radius = col_data.get("radius", 0.5)
						shape.height = col_data.get("height", 1.0)
						col_shape.shape = shape
					"sphere":
						var shape := SphereShape3D.new()
						shape.radius = col_data.get("radius", 0.5)
						col_shape.shape = shape
					"capsule":
						var shape := CapsuleShape3D.new()
						shape.radius = col_data.get("radius", 0.25)
						shape.height = col_data.get("height", 1.0)
						col_shape.shape = shape
					"convex":
						var shape := ConvexPolygonShape3D.new()
						shape.points = col_data.get("points", PackedVector3Array())
						col_shape.shape = shape
					_:
						var shape := BoxShape3D.new()
						shape.size = col_data.get("size", Vector3.ONE)
						col_shape.shape = shape

				col_shape.transform = t
				_collision_body.add_child(col_shape)

			add_child(_collision_body)


## Construye un MultiMesh para un subconjunto de instancias preservando el encoding de 16 bits + INSTANCE_CUSTOM.
func _create_multimesh(mesh: ArrayMesh, items: Array) -> MultiMesh:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.use_custom_data = true
	mm.mesh = mesh
	mm.instance_count = items.size()

	for i in range(items.size()):
		var entry: Dictionary = items[i]
		var t: Transform3D = entry["transform"]
		var layer_idx: int = clampi(int(entry.get("layer", 0)), 0, 65535)
		var low_byte: int = layer_idx % 256
		var high_byte: int = int(layer_idx / 256)
		var r: float = entry.get("roughness", default_roughness)
		var m: float = entry.get("metallic", default_metallic)
		var uv: Rect2 = entry.get("uv_rect", Rect2(0.0, 0.0, 1.0, 1.0))

		mm.set_instance_transform(i, t)
		# COLOR: r = byte bajo capa atlas (0..255), g = roughness, b = metallic, a = byte alto capa atlas (0..255) -> 65,536 capas
		mm.set_instance_color(i, Color(float(low_byte) / 255.0, r, m, float(high_byte) / 255.0))
		# INSTANCE_CUSTOM: (uv_min.x, uv_min.y, uv_size.x, uv_size.y)
		mm.set_instance_custom_data(i, Color(uv.position.x, uv.position.y, uv.size.x, uv.size.y))

	return mm


## Retorna estadísticas de telemetría de rendimiento y draw calls
func get_stats() -> Dictionary:
	var total_instances := _builder.get_total_instances() if _builder != null else 0
	var active_draw_calls := 0
	var lod1_nodes := 0
	var primitives_unique: Array[String] = []
	var tiers_unique: Array[int] = []
	var collision_shapes_count := 0
	if is_instance_valid(_collision_body):
		collision_shapes_count = _collision_body.get_child_count()

	var total_triangles := 0
	var total_vertices := 0
	for bucket_key in _multimesh_nodes:
		var mm_node = _multimesh_nodes[bucket_key]
		if not is_instance_valid(mm_node) or not is_instance_valid(mm_node.multimesh):
			continue
		var meta: Dictionary = _bucket_meta.get(bucket_key, {"prim_type": str(bucket_key), "tier": -1, "lod": 0})
		var prim_name: String = str(meta.get("prim_type", str(bucket_key)))
		var tier_val: int = int(meta.get("tier", -1))
		var lod_val: int = int(meta.get("lod", 0))
		if not primitives_unique.has(prim_name):
			primitives_unique.append(prim_name)
		if tier_val >= 0 and not tiers_unique.has(tier_val):
			tiers_unique.append(tier_val)

		if lod_val == 0:
			active_draw_calls += 1
			var count: int = mm_node.multimesh.instance_count
			var mesh: Mesh = mm_node.multimesh.mesh
			if mesh:
				var faces: PackedVector3Array = mesh.get_faces()
				total_triangles += (faces.size() / 3) * count
				total_vertices += faces.size() * count
		else:
			lod1_nodes += 1

	return {
		"draw_calls": active_draw_calls,
		"multimesh_nodes": _multimesh_nodes.size(),
		"lod1_nodes": lod1_nodes,
		"tiers_active": tiers_unique,
		"total_instances": total_instances,
		"primitives_active": primitives_unique,
		"collision_shapes": collision_shapes_count,
		"triangles": total_triangles,
		"vertices": total_vertices
	}


# =========================================================================
# GESTIÓN DEL MATERIAL COMPARTIDO
# =========================================================================

func _init_shared_material() -> void:
	if _shared_material != null:
		return

	# Asegurar que el FurnitureTextureManager tenga inicializado el atlas
	FurnitureTextureManagerScript.init_manager()

	_shared_material = ShaderMaterial.new()
	if FurnitureTextureManagerScript.is_mobile_2d_atlas_active():
		var grid := FurnitureTextureManagerScript.get_atlas_2d_grid()
		_shared_material.shader = OBJECT_MOBILE_SHADER
		_shared_material.set_shader_parameter("atlas_texture", FurnitureTextureManagerScript.get_atlas_2d_texture())
		_shared_material.set_shader_parameter("atlas_cols", float(grid.x))
		_shared_material.set_shader_parameter("atlas_rows", float(grid.y))
		_shared_material.set_shader_parameter("tile_px", float(FurnitureTextureManagerScript.MOBILE_ATLAS_TILE_RES))
		_shared_material.set_shader_parameter("default_roughness", default_roughness)
		_shared_material.set_shader_parameter("default_metallic", default_metallic)
		return

	_shared_material.shader = OBJECT_SHADER
	_shared_material.set_shader_parameter("texture_array", FurnitureTextureManagerScript.get_texture_array())
	_shared_material.set_shader_parameter("atlas_tex_size", float(FurnitureTextureManagerScript.TEXTURE_RESOLUTION))
	_shared_material.set_shader_parameter("default_roughness", default_roughness)
	_shared_material.set_shader_parameter("default_metallic", default_metallic)
