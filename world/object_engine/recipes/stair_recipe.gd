class_name StairRecipe
extends ObjectRecipeBase

## Receta Oficial de Escaleras Modulares Normalizadas (Play Sector X)
## Arquitectura: +0 Draw Calls vía ObjectEngine + Texture2DArray (ObjectAtlas)
##
## Soporta 100% los tres tipos de StairModule:
## - STRAIGHT (0): Tramo recto con huellas, contrahuellas, zancas y barandal inclinado.
## - U_SHAPE (1): Doble tramo en "U" con descanso intermedio, 4 pilares y divisoria central.
## - L_SHAPE (2): Escalera en "L" rotada por orientation (0..3) con descanso en esquina.
##
## Conserva rampas continuas ConvexPolygonShape3D para caminado suave con CharacterBody3D.

enum StairType {
	STRAIGHT = 0,
	U_SHAPE = 1,
	L_SHAPE = 2
}

enum MaterialStyle {
	WOOD = 0,
	CONCRETE = 1,
	DARK_OAK = 2
}


## Calcula posición local dentro de la casa aplicando el retranqueo anti-Z-fighting (0.12 m) respecto a muros exteriores
static func compute_stair_local_position(
	stair_data: Dictionary,
	room_map_floor1: PackedByteArray,
	house_w: float,
	house_d: float
) -> Vector3:
	var s_type: int = int(stair_data.get("type", 0))
	var s_x: float = float(stair_data.get("x", 0.0))
	var s_z: float = float(stair_data.get("z", 0.0))
	var s_w: float = float(stair_data.get("width", 1.0))
	var s_l: float = float(stair_data.get("length", 3.0))

	var grid_w: int = int(house_w)
	var grid_d: int = int(house_d)
	var ix: int = int(s_x)
	var iz: int = int(s_z)

	var ext_west: bool = (ix == 0) or (not room_map_floor1.is_empty() and ix > 0 and iz >= 0 and iz < grid_d and room_map_floor1[iz * grid_w + (ix - 1)] == 0)
	var ext_east: bool = (ix + int(s_w) >= grid_w) or (not room_map_floor1.is_empty() and ix + int(s_w) < grid_w and iz >= 0 and iz < grid_d and room_map_floor1[iz * grid_w + (ix + int(s_w))] == 0)
	var ext_north: bool = (iz == 0) or (not room_map_floor1.is_empty() and iz > 0 and ix >= 0 and ix < grid_w and room_map_floor1[(iz - 1) * grid_w + ix] == 0)
	var ext_south: bool = (iz + int(s_l) >= grid_d) or (not room_map_floor1.is_empty() and iz + int(s_l) < grid_d and ix >= 0 and ix < grid_w and room_map_floor1[(iz + int(s_l)) * grid_w + ix] == 0)

	var inset_offset: float = 0.12
	var inset_x: float = inset_offset if ext_west else (-inset_offset if ext_east else 0.0)
	var inset_z: float = inset_offset if ext_north else (-inset_offset if ext_south else 0.0)

	var sx: float = 0.0
	var sz: float = 0.0
	if s_type == StairType.L_SHAPE:
		sx = s_x + 1.0 - house_w * 0.5 + inset_x
		sz = s_z + 1.0 - house_d * 0.5 + inset_z
	else:
		sx = s_x + s_w * 0.5 - house_w * 0.5 + inset_x
		sz = s_z - house_d * 0.5 + (inset_z if ext_north else 0.0)

	return Vector3(sx, 0.0, sz)


## Construye la escalera completa directamente desde el Dictionary `res` retornado por ProceduralHouseEngine
static func build_from_house_result(
	builder: Variant,
	house_transform: Transform3D,
	res: Dictionary,
	house_w: float,
	house_d: float,
	zone_type: int
) -> void:
	if not res.has("stair"):
		return
	var s_data: Dictionary = res["stair"]
	if s_data.is_empty():
		return

	var b_f1: PackedByteArray = res.get("room_map_floor1", PackedByteArray())
	var local_pos := compute_stair_local_position(s_data, b_f1, house_w, house_d)
	var params := {
		"stair_type": int(s_data.get("type", 0)),
		"orientation": int(s_data.get("orientation", 0)),
		"stair_width": 0.88 if zone_type != 2 else 0.95,
		"straight_length": float(s_data.get("length", 3.0)),
		"target_height": 3.40 if zone_type == 2 else 2.80,
		"material_style": MaterialStyle.DARK_OAK if zone_type == 2 else MaterialStyle.WOOD,
		"railing_left": true,
		"railing_right": true,
		"add_upper_guardrails": true
	}
	build(builder, house_transform * Transform3D(Basis.IDENTITY, local_pos), params)


static func build(builder: Variant, base_transform: Transform3D, params: Dictionary = {}) -> void:
	var has_tiers: bool = (builder != null) and builder.has_method("push_distance_tier")
	if has_tiers:
		builder.push_distance_tier(ObjectBuilder.DistanceTier.INTERIOR)

	var stair_type: int = int(params.get("stair_type", StairType.STRAIGHT))
	var orientation: int = int(params.get("orientation", 0))
	var stair_width: float = maxf(0.75, float(params.get("stair_width", 0.90)))
	var target_height: float = maxf(1.5, float(params.get("target_height", 2.80)))
	var straight_length: float = maxf(2.0, float(params.get("straight_length", 3.0)))
	var material_style: int = int(params.get("material_style", MaterialStyle.WOOD))
	var railing_left: bool = bool(params.get("railing_left", false))
	var railing_right: bool = bool(params.get("railing_right", true))
	var add_upper_guardrails: bool = bool(params.get("add_upper_guardrails", true))

	var mats := _resolve_material_keys(material_style)
	match stair_type:
		StairType.STRAIGHT:
			_build_straight_stair(builder, base_transform, stair_width, target_height, straight_length, railing_left, railing_right, add_upper_guardrails, mats)
		StairType.U_SHAPE:
			_build_u_shape_stair(builder, base_transform, target_height, mats)
		StairType.L_SHAPE:
			_build_l_shape_stair(builder, base_transform, orientation, target_height, add_upper_guardrails, mats)

	if has_tiers:
		builder.pop_distance_tier()


static func _resolve_material_keys(style: int) -> Dictionary:
	var tread_tex := "roble_claro"
	var tread_region := "surface"
	var tread_rough := 0.80
	var handrail_tex := "roble_claro"

	match style:
		MaterialStyle.CONCRETE:
			tread_tex = "concrete"
			tread_region = ""
			tread_rough = 0.88
		MaterialStyle.DARK_OAK:
			tread_tex = "nogal_oscuro"
			handrail_tex = "nogal_oscuro"

	return {
		"tread_tex": tread_tex,
		"tread_region": tread_region,
		"tread_rough": tread_rough,
		"handrail_tex": handrail_tex,
		"rail_tex": "barrier_gate_atlas",
		"rail_region": "pivot_metal"
	}


static func _add_tread_box(builder: Variant, t: Transform3D, size: Vector3, mats: Dictionary) -> void:
	if str(mats["tread_region"]).is_empty():
		builder.add_box(t, size, mats["tread_tex"], Rect2(0.0, 0.0, 1.0, 1.0), mats["tread_rough"], 0.02, false)
	else:
		builder.add_smart_box(t, size, mats["tread_tex"], mats["tread_region"], mats["tread_rough"], 0.02, false)


static func _add_landing_box(builder: Variant, t: Transform3D, size: Vector3, mats: Dictionary) -> void:
	if str(mats["tread_region"]).is_empty():
		builder.add_box(t, size, mats["tread_tex"], Rect2(0.0, 0.0, 1.0, 1.0), mats["tread_rough"], 0.02, true)
	else:
		builder.add_smart_box(t, size, mats["tread_tex"], mats["tread_region"], mats["tread_rough"], 0.02, true)


static func _build_straight_stair(
	builder: Variant,
	base_t: Transform3D,
	w: float,
	total_h: float,
	total_l: float,
	railing_left: bool,
	railing_right: bool,
	add_upper_guardrails: bool,
	mats: Dictionary
) -> void:
	var num_steps := maxi(6, int(round(total_h / 0.175)))
	var riser_h := total_h / float(num_steps)
	var tread_d := total_l / float(num_steps)
	var plank_thickness := 0.045
	var nosing := 0.025

	for i in range(num_steps):
		var step_top_y := float(i + 1) * riser_h
		var z_start := float(i) * tread_d
		var z_center := z_start + tread_d * 0.5 + nosing * 0.5

		_add_tread_box(builder, base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, step_top_y - plank_thickness * 0.5, z_center)), Vector3(w, plank_thickness, tread_d + nosing), mats)
		_add_tread_box(builder, base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, step_top_y - riser_h * 0.5, z_start + 0.01)), Vector3(w, riser_h - plank_thickness, 0.02), mats)

	# Zancas laterales
	var hyp := sqrt(total_l * total_l + total_h * total_h)
	var slope_basis := Basis(Vector3.RIGHT, -atan2(total_h, total_l))
	for side in [-1.0, 1.0]:
		var s_t := base_t * Transform3D(slope_basis, Vector3(side * (w * 0.5 - 0.02), total_h * 0.5 - 0.05, total_l * 0.5))
		builder.add_smart_box(s_t, Vector3(0.04, 0.16, hyp), mats["rail_tex"], mats["rail_region"], 0.45, 0.40, false)

	# Rampa inclinada continua (ConvexPolygonShape3D)
	var hw := w * 0.5
	var slope_pts := PackedVector3Array([
		Vector3(-hw, 0.0, 0.0), Vector3(hw, 0.0, 0.0),
		Vector3(hw, total_h, total_l), Vector3(-hw, total_h, total_l),
		Vector3(-hw, 0.0, total_l), Vector3(hw, 0.0, total_l)
	])
	builder.add_convex_collision(slope_pts, base_t)

	# Barandales laterales inclinados
	if railing_left:
		_build_straight_railing(builder, base_t, -hw + 0.04, total_l, total_h, mats)
	if railing_right:
		_build_straight_railing(builder, base_t, hw - 0.04, total_l, total_h, mats)

	if add_upper_guardrails:
		var rail_x := (hw - 0.04) if railing_right else (-hw + 0.04)
		var guard_len := maxf(1.0, total_l - 0.85)
		_build_horizontal_guardrail(builder, base_t, Vector3(rail_x, total_h, guard_len * 0.5), guard_len, 0.90, false, mats)


static func _build_straight_railing(
	builder: Variant,
	base_t: Transform3D,
	x_pos: float,
	length: float,
	height: float,
	mats: Dictionary
) -> void:
	var rail_h := 0.90
	var num_posts := maxi(3, int(length / 0.75) + 1)

	for i in range(num_posts):
		var t_ratio := float(i) / float(num_posts - 1)
		var post_z := t_ratio * length
		var post_y_base := t_ratio * height
		var post_t := base_t * Transform3D(Basis.IDENTITY, Vector3(x_pos, post_y_base + rail_h * 0.5, post_z))
		builder.add_smart_box(post_t, Vector3(0.04, rail_h, 0.04), mats["rail_tex"], mats["rail_region"], 0.45, 0.40, false)

	var hyp := sqrt(length * length + height * height)
	var slope_basis := Basis(Vector3.RIGHT, -atan2(height, length))
	var handrail_t := base_t * Transform3D(slope_basis, Vector3(x_pos, height * 0.5 + rail_h, length * 0.5))
	builder.add_smart_box(handrail_t, Vector3(0.06, 0.04, hyp), mats["handrail_tex"], "surface", 0.55, 0.02, false)

	# Colisión del barandal inclinado
	var rail_col_t := base_t * Transform3D(slope_basis, Vector3(x_pos, height * 0.5 + rail_h * 0.5, length * 0.5))
	builder.add_smart_box(rail_col_t, Vector3(0.08, rail_h, hyp), mats["rail_tex"], mats["rail_region"], 0.45, 0.40, true)


static func _build_u_shape_stair(builder: Variant, base_t: Transform3D, target_height: float, mats: Dictionary) -> void:
	var flight_w := 0.95
	var flight_len := 2.0
	var landing_depth := 1.20
	var mid_y := target_height * 0.5
	var steps_per_flight := 8
	var riser_1 := mid_y / float(steps_per_flight)
	var tread_1 := flight_len / float(steps_per_flight)
	var plank_thickness := 0.045
	var nosing := 0.025

	# Tramo 1 (+Z en X = -flight_w * 0.5)
	for i in range(steps_per_flight):
		var step_top_y := float(i + 1) * riser_1
		var z_start := float(i) * tread_1
		var z_center := z_start + tread_1 * 0.5 + nosing * 0.5
		_add_tread_box(builder, base_t * Transform3D(Basis.IDENTITY, Vector3(-flight_w * 0.5, step_top_y - plank_thickness * 0.5, z_center)), Vector3(flight_w, plank_thickness, tread_1 + nosing), mats)
		_add_tread_box(builder, base_t * Transform3D(Basis.IDENTITY, Vector3(-flight_w * 0.5, step_top_y - riser_1 * 0.5, z_start + 0.01)), Vector3(flight_w, riser_1 - plank_thickness, 0.02), mats)

	_add_slope_collision(builder, base_t, Vector3(-flight_w * 0.5, 0.0, 0.0), flight_w, flight_len, mid_y)

	# Descanso intermedio + colisión + 4 postes de esquina
	var landing_t := base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, mid_y - 0.05, flight_len + landing_depth * 0.5))
	_add_landing_box(builder, landing_t, Vector3(flight_w * 2.0, 0.10, landing_depth), mats)

	var post_corners := [
		Vector3(-flight_w + 0.05, 0.0, flight_len + 0.05),
		Vector3( flight_w - 0.05, 0.0, flight_len + 0.05),
		Vector3(-flight_w + 0.05, 0.0, flight_len + landing_depth - 0.05),
		Vector3( flight_w - 0.05, 0.0, flight_len + landing_depth - 0.05)
	]
	for p_pos in post_corners:
		var post_t := base_t * Transform3D(Basis.IDENTITY, Vector3(p_pos.x, (mid_y - 0.10) * 0.5, p_pos.z))
		builder.add_smart_box(post_t, Vector3(0.06, mid_y - 0.10, 0.06), mats["rail_tex"], mats["rail_region"], 0.45, 0.40, false)

	# Tramo 2 (-Z en X = +flight_w * 0.5)
	var riser_2 := (target_height - mid_y) / float(steps_per_flight)
	for i in range(steps_per_flight):
		var step_top_y := mid_y + float(i + 1) * riser_2
		var z_start := flight_len - float(i) * tread_1
		var z_center := z_start - tread_1 * 0.5 - nosing * 0.5
		_add_tread_box(builder, base_t * Transform3D(Basis.IDENTITY, Vector3(flight_w * 0.5, step_top_y - plank_thickness * 0.5, z_center)), Vector3(flight_w, plank_thickness, tread_1 + nosing), mats)
		_add_tread_box(builder, base_t * Transform3D(Basis.IDENTITY, Vector3(flight_w * 0.5, step_top_y - riser_2 * 0.5, z_start - 0.01)), Vector3(flight_w, riser_2 - plank_thickness, 0.02), mats)

	_add_slope_collision(builder, base_t, Vector3(flight_w * 0.5, mid_y, flight_len), flight_w, -flight_len, target_height - mid_y)

	# Barandal divisor central y trasero del descanso
	var rail_h := 0.90
	var div_len := maxf(0.5, flight_len - 0.25)
	var div_t := base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, (target_height + rail_h) * 0.5, div_len * 0.5))
	builder.add_smart_box(div_t, Vector3(0.04, target_height + rail_h, div_len), mats["rail_tex"], mats["rail_region"], 0.45, 0.40, true)

	var back_t := base_t * Transform3D(Basis.IDENTITY, Vector3(0.0, mid_y + rail_h * 0.5, flight_len + landing_depth - 0.03))
	builder.add_smart_box(back_t, Vector3(2.0, rail_h, 0.05), mats["rail_tex"], mats["rail_region"], 0.45, 0.40, true)


static func _build_l_shape_stair(
	builder: Variant,
	base_t: Transform3D,
	orientation: int,
	target_height: float,
	add_upper_guardrails: bool,
	mats: Dictionary
) -> void:
	var flight_w := 0.90
	var mid_y := target_height * 0.5
	var steps_per_flight := 8
	var plank_thickness := 0.045
	var nosing := 0.025

	var rot_y := 0.0
	match orientation:
		1: rot_y = -PI * 0.5
		2: rot_y = PI * 0.5
		3: rot_y = PI
	var l_root_t := base_t * Transform3D(Basis(Vector3.UP, rot_y), Vector3.ZERO)

	# 1. Descanso cuadrado en (-0.5, -0.5)
	var land_t := l_root_t * Transform3D(Basis.IDENTITY, Vector3(-0.5, mid_y - 0.05, -0.5))
	_add_landing_box(builder, land_t, Vector3(flight_w, 0.10, flight_w), mats)

	var l_posts := [
		Vector3(-0.5 - flight_w * 0.5 + 0.05, 0.0, -0.5 - flight_w * 0.5 + 0.05),
		Vector3(-0.5 + flight_w * 0.5 - 0.05, 0.0, -0.5 - flight_w * 0.5 + 0.05),
		Vector3(-0.5 - flight_w * 0.5 + 0.05, 0.0, -0.5 + flight_w * 0.5 - 0.05),
		Vector3(-0.5 + flight_w * 0.5 - 0.05, 0.0, -0.5 + flight_w * 0.5 - 0.05)
	]
	for lp in l_posts:
		builder.add_smart_box(l_root_t * Transform3D(Basis.IDENTITY, Vector3(lp.x, (mid_y - 0.10) * 0.5, lp.z)), Vector3(0.05, mid_y - 0.10, 0.05), mats["rail_tex"], mats["rail_region"], 0.45, 0.40, false)

	# 2. Tramo 1: hacia el descanso (-Z)
	var leg1_len := 2.0
	var riser_1 := mid_y / float(steps_per_flight)
	var tread_1 := leg1_len / float(steps_per_flight)
	var leg1_start_z := -0.5 + flight_w * 0.5 + leg1_len

	for i in range(steps_per_flight):
		var step_top_y := float(i + 1) * riser_1
		var z_pos := leg1_start_z - (float(i) * tread_1 + tread_1 * 0.5)
		_add_tread_box(builder, l_root_t * Transform3D(Basis.IDENTITY, Vector3(-0.5, step_top_y - plank_thickness * 0.5, z_pos)), Vector3(flight_w, plank_thickness, tread_1 + nosing), mats)
		_add_tread_box(builder, l_root_t * Transform3D(Basis.IDENTITY, Vector3(-0.5, step_top_y - riser_1 * 0.5, leg1_start_z - float(i) * tread_1 - 0.01)), Vector3(flight_w, riser_1 - plank_thickness, 0.02), mats)

	_add_slope_collision(builder, l_root_t, Vector3(-0.5, 0.0, leg1_start_z), flight_w, -leg1_len, mid_y)

	# 3. Tramo 2: gira 90 grados hacia +X
	var leg2_len := 1.8
	var riser_2 := (target_height - mid_y) / float(steps_per_flight)
	var tread_2 := leg2_len / float(steps_per_flight)
	var leg2_start_x := -0.5 + flight_w * 0.5

	for i in range(steps_per_flight):
		var step_top_y := mid_y + float(i + 1) * riser_2
		var x_pos := leg2_start_x + float(i) * tread_2 + tread_2 * 0.5
		_add_tread_box(builder, l_root_t * Transform3D(Basis.IDENTITY, Vector3(x_pos, step_top_y - plank_thickness * 0.5, -0.5)), Vector3(tread_2 + nosing, plank_thickness, flight_w), mats)
		_add_tread_box(builder, l_root_t * Transform3D(Basis.IDENTITY, Vector3(leg2_start_x + float(i) * tread_2 + 0.01, step_top_y - riser_2 * 0.5, -0.5)), Vector3(0.02, riser_2 - plank_thickness, flight_w), mats)

	_add_slope_collision_x(builder, l_root_t, Vector3(leg2_start_x, mid_y, -0.5), leg2_len, flight_w, target_height - mid_y)

	# 4. Poste interior y barandales superiores de protección
	var inner_post_t := l_root_t * Transform3D(Basis.IDENTITY, Vector3(-0.05, (target_height + 0.90) * 0.5, -0.05))
	builder.add_smart_box(inner_post_t, Vector3(0.04, target_height + 0.90, 0.04), mats["rail_tex"], mats["rail_region"], 0.45, 0.40, false)

	if add_upper_guardrails:
		_build_horizontal_guardrail(builder, l_root_t, Vector3(leg2_start_x + leg2_len * 0.5, target_height, -0.5 + flight_w * 0.5), leg2_len, 0.90, true, mats)
		_build_horizontal_guardrail(builder, l_root_t, Vector3(-0.5 + flight_w * 0.5, target_height, leg1_start_z - leg1_len * 0.5), leg1_len, 0.90, false, mats)


static func _add_slope_collision(builder: Variant, space_t: Transform3D, base_pos: Vector3, width: float, length: float, height: float) -> void:
	var hw := width * 0.5
	var x0 := base_pos.x - hw
	var x1 := base_pos.x + hw
	var y0 := base_pos.y
	var y1 := base_pos.y + height
	var z0 := base_pos.z
	var z1 := base_pos.z + length

	var pts := PackedVector3Array([
		Vector3(x0, y0, z0), Vector3(x1, y0, z0),
		Vector3(x1, y1, z1), Vector3(x0, y1, z1),
		Vector3(x0, y0, z1), Vector3(x1, y0, z1)
	])
	builder.add_convex_collision(pts, space_t)


static func _add_slope_collision_x(builder: Variant, space_t: Transform3D, base_pos: Vector3, length_x: float, width_z: float, height: float) -> void:
	var hz := width_z * 0.5
	var x0 := base_pos.x
	var x1 := base_pos.x + length_x
	var y0 := base_pos.y
	var y1 := base_pos.y + height
	var z0 := base_pos.z - hz
	var z1 := base_pos.z + hz

	var pts := PackedVector3Array([
		Vector3(x0, y0, z0), Vector3(x0, y0, z1),
		Vector3(x1, y1, z0), Vector3(x1, y1, z1),
		Vector3(x1, y0, z0), Vector3(x1, y0, z1)
	])
	builder.add_convex_collision(pts, space_t)


static func _build_horizontal_guardrail(
	builder: Variant,
	space_t: Transform3D,
	pos: Vector3,
	length: float,
	height: float,
	along_x: bool,
	mats: Dictionary
) -> void:
	var g_size := Vector3(length, height, 0.04) if along_x else Vector3(0.04, height, length)
	var h_size := Vector3(length, 0.04, 0.06) if along_x else Vector3(0.06, 0.04, length)
	builder.add_smart_box(space_t * Transform3D(Basis.IDENTITY, pos + Vector3(0.0, height * 0.5, 0.0)), g_size, mats["rail_tex"], mats["rail_region"], 0.45, 0.40, true)
	builder.add_smart_box(space_t * Transform3D(Basis.IDENTITY, pos + Vector3(0.0, height + 0.02, 0.0)), h_size, mats["handrail_tex"], "surface", 0.55, 0.02, false)


static func get_metadata() -> Dictionary:
	return {
		"name": "Escalera Modular Normalizada",
		"category": "architecture",
		"dimensions": Vector3(2.0, 2.8, 3.2),
		"primitives": ["cube"],
		"draw_calls": "+0 Draw Calls (con rampas convexas continuas)"
	}
