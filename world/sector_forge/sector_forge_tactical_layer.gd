extends RefCounted
class_name SectorForgeTacticalLayer
## Capa modular de SectorForge respaldada 100% por ObjectEngine (+0 Draw Calls).
## Lee `blueprint.extra_layers.tactical` y ensambla en un ÚNICO nodo ObjectEngine:
##   - bridges        (puentes auto-adaptados entre [x0,z0] -> [x1,z1] con pilares al lecho)
##   - hangars        (hangares/bodegas transitables con pórticos equidistantes)
##   - bunkers        (búnkeres con aspilleras equidistantes)
##   - watchtowers    (torres de vigilancia con cruces X-brace)
##   - containers     (contenedores 20/40ft, apilables o huecos transitables)
##   - barrier_lines  (líneas auto-repartidas de HESCO o barreras Jersey)
##   - radio_towers   (antenas estilo Caspian Border)
##   - radar_stations (estaciones de radar con domo geodésico)
##   - helipads       (plataformas de helicóptero con H)
##   - houses         (casas/edificios modulares transitables 1..3 pisos, techo gable/flat/shed)
##   - compound_walls (bardas rurales auto-subdivididas entre [x0,z0] -> [x1,z1])
##   - water_towers   (torres de agua rurales con celosía cónica)
##   - flags / auto_gameplay_flags (astas de bandera en HQs y capture_points)

const ObjectEngineScript = preload("res://world/object_engine/object_engine.gd")
const TacticalRecipes = preload("res://world/object_engine/recipes/tactical_battlefield_recipes.gd")
const VillageRecipes = preload("res://world/object_engine/recipes/village_building_recipes.gd")
const BarrierGateScript = preload("res://world/object_engine/recipes/barrier_gate_recipe.gd")
const SupplyRecipes = preload("res://world/object_engine/recipes/combat_supply_recipes.gd")
const SupplyTriggerScript = preload("res://world/sector_forge/supply_pickup_trigger.gd")


static func apply(map: SectorForgeMap, bp: SectorForgeBlueprint, hf: SectorForgeHeightfield) -> Dictionary:
	var tactical_raw = bp.extra_layers.get("tactical", null)
	if not (tactical_raw is Dictionary):
		return {"instances": 0, "multimeshes": 0}
	var tac := tactical_raw as Dictionary

	var engine: ObjectEngine = ObjectEngineScript.new()
	engine.name = "TacticalObjectEngine"
	engine.generate_collisions = bool(tac.get("generate_collisions", true))
	# En mapas de 1 km², un solo lote consolidado por primitiva mantiene solo ~3-4 draw calls
	# y permite ver la torre de radio, el radar y los puentes desde todo el valle.
	engine.enable_distance_guide = false
	engine.visibility_range_end = float(tac.get("visibility_range_end", 1600.0))
	map.custom_layers_root.add_child(engine)

	var builder: ObjectBuilder = engine.get_builder()
	LadderRegistry.clear()

	# 1. Puentes auto-calculados de orilla a orilla (`from` -> `to`)
	for raw in _arr(tac.get("bridges")):
		var d := raw as Dictionary
		var p0 := _v2(d.get("from", [0, 0]))
		var p1 := _v2(d.get("to", [0, 40]))
		var delta := p1 - p0
		var length := maxf(delta.length(), 8.0)
		var mid := (p0 + p1) * 0.5
		var yaw := atan2(delta.x, delta.y) # +Z local apunta de p0 -> p1

		var h0 := hf.sample_height(p0.x, p0.y)
		var h1 := hf.sample_height(p1.x, p1.y)
		var deck_y: float = float(d["deck_y"]) if d.has("deck_y") else (maxf(h0, h1) + float(d.get("deck_clearance", 0.35)))

		# Medir profundidad mínima real del lecho a lo largo del puente para anclar los pilares
		var min_bed := deck_y - 4.0
		for si in 9:
			var sp := p0.lerp(p1, float(si) / 8.0)
			min_bed = minf(min_bed, hf.sample_height(sp.x, sp.y))
		var pier_depth := maxf(deck_y - min_bed + 2.2, 4.0)

		var params := d.duplicate()
		params["length"] = length
		params["pier_depth"] = pier_depth
		if not params.has("ramp_length") and deck_y > minf(h0, h1) + 0.15:
			params["ramp_length"] = float(d.get("auto_ramp_length", 4.5))
			params["ramp_drop"] = maxf(deck_y - 0.5 * (h0 + h1), 0.25)

		var bt := Transform3D(Basis(Vector3.UP, yaw), Vector3(mid.x, deck_y, mid.y))
		TacticalRecipes.build_bridge(builder, bt, params)

	# 2. Hangares / Bodegas
	for raw in _arr(tac.get("hangars")):
		var d := raw as Dictionary
		TacticalRecipes.build_hangar(builder, _grounded_transform(hf, d), d)

	# 3. Búnkeres tácticos
	for raw in _arr(tac.get("bunkers")):
		var d := raw as Dictionary
		TacticalRecipes.build_bunker(builder, _grounded_transform(hf, d), d)

	# 4. Torres de vigilancia
	for raw in _arr(tac.get("watchtowers")):
		var d := raw as Dictionary
		TacticalRecipes.build_watchtower(builder, _grounded_transform(hf, d), d)

	# 5. Contenedores marítimos (soporta `stack_level` para apilar 2 o 3 de alto fácilmente)
	for raw in _arr(tac.get("containers")):
		var d := raw as Dictionary
		var h_unit := float(d.get("height", 2.60))
		var stack := int(d.get("stack_level", 0))
		var t := _grounded_transform(hf, d, float(stack) * h_unit)
		TacticalRecipes.build_shipping_container(builder, t, d)

	# 6. Líneas auto-repartidas de barreras HESCO o Jersey (`from` -> `to`)
	for raw in _arr(tac.get("barrier_lines")):
		var d := raw as Dictionary
		var p0 := _v2(d.get("from", [0, 0]))
		var p1 := _v2(d.get("to", [0, 12]))
		var delta := p1 - p0
		var length := delta.length()
		if length < 0.8:
			continue
		var mid := (p0 + p1) * 0.5
		var yaw := atan2(delta.x, delta.y)
		var y := hf.sample_height(mid.x, mid.y) + float(d.get("y_offset", 0.0))
		var params := d.duplicate()
		params["length"] = length
		TacticalRecipes.build_barrier_line(builder, Transform3D(Basis(Vector3.UP, yaw), Vector3(mid.x, y, mid.y)), params)

	# 7. Plumas de control militar existentes (reutilizando BarrierGateRecipe del proyecto!)
	for raw in _arr(tac.get("barrier_gates")):
		var d := raw as Dictionary
		BarrierGateScript.build(builder, _grounded_transform(hf, d), d)

	# 8. Landmarks: Torres de Radio y Estaciones de Radar
	for raw in _arr(tac.get("radio_towers")):
		var d := raw as Dictionary
		TacticalRecipes.build_radio_tower(builder, _grounded_transform(hf, d), d)

	for raw in _arr(tac.get("radar_stations")):
		var d := raw as Dictionary
		TacticalRecipes.build_radar_station(builder, _grounded_transform(hf, d), d)

	# 9. Helipuertos
	for raw in _arr(tac.get("helipads")):
		var d := raw as Dictionary
		TacticalRecipes.build_helipad(builder, _grounded_transform(hf, d), d)

	# 10. Casas / Edificios modulares transitables (Pueblos y Aldeas, +0 Draw Calls)
	for raw in _arr(tac.get("houses")):
		var d := raw as Dictionary
		VillageRecipes.build_house(builder, _grounded_transform(hf, d), d)

	# 11. Bardas / Muros de patio auto-subdivididos (`from` -> `to`)
	for raw in _arr(tac.get("compound_walls")):
		var d := raw as Dictionary
		var p0 := _v2(d.get("from", [0, 0]))
		var p1 := _v2(d.get("to", [0, 12]))
		var delta := p1 - p0
		var length := delta.length()
		if length < 1.5:
			continue
		var mid := (p0 + p1) * 0.5
		var yaw := atan2(delta.x, delta.y)
		var y := hf.sample_height(mid.x, mid.y) + float(d.get("y_offset", 0.0))
		var params := d.duplicate()
		params["length"] = length
		VillageRecipes.build_compound_wall(builder, Transform3D(Basis(Vector3.UP, yaw), Vector3(mid.x, y, mid.y)), params)

	# 12. Torres de agua rurales
	for raw in _arr(tac.get("water_towers")):
		var d := raw as Dictionary
		VillageRecipes.build_water_tower(builder, _grounded_transform(hf, d), d)

	# 13. Astas de bandera automáticas sobre HQs y capture_points + banderas extra
	if bool(tac.get("auto_gameplay_flags", true)):
		var hq_a = bp.gameplay.get("hq_alpha", null)
		if hq_a is Dictionary:
			var x := float(hq_a.get("x", 0.0))
			var z := float(hq_a.get("z", 0.0))
			TacticalRecipes.build_capture_flag(builder, Transform3D(Basis.IDENTITY, Vector3(x, hf.sample_height(x, z), z)), {"team": "alpha", "pole_height": 15.0})
		var hq_b = bp.gameplay.get("hq_bravo", null)
		if hq_b is Dictionary:
			var x := float(hq_b.get("x", 0.0))
			var z := float(hq_b.get("z", 0.0))
			TacticalRecipes.build_capture_flag(builder, Transform3D(Basis.IDENTITY, Vector3(x, hf.sample_height(x, z), z)), {"team": "bravo", "pole_height": 15.0})
		for cp in _arr(bp.gameplay.get("capture_points")):
			var cd := cp as Dictionary
			var x := float(cd.get("x", 0.0))
			var z := float(cd.get("z", 0.0))
			TacticalRecipes.build_capture_flag(builder, Transform3D(Basis.IDENTITY, Vector3(x, hf.sample_height(x, z), z)), {"team": "neutral", "pole_height": 13.5})

	for raw in _arr(tac.get("flags")):
		var d := raw as Dictionary
		TacticalRecipes.build_capture_flag(builder, _grounded_transform(hf, d), d)

	# 14. Estaciones de suministros de combate (ObjectEngine +0 Draw Calls + trigger [E])
	var station_defs: Array[Dictionary] = []
	if bool(tac.get("auto_supply_stations", false)):
		for hq_pair in [["hq_alpha", "Suministros HQ Alfa", 4.6, -2.2, 20.0], ["hq_bravo", "Suministros HQ Bravo", -4.6, 2.2, -160.0]]:
			var hq_data = bp.gameplay.get(hq_pair[0], null)
			if hq_data is Dictionary:
				station_defs.append({
					"x": float((hq_data as Dictionary).get("x", 0.0)) + float(hq_pair[2]),
					"z": float((hq_data as Dictionary).get("z", 0.0)) + float(hq_pair[3]),
					"rotation_deg": float(hq_pair[4]),
					"label": str(hq_pair[1]),
				})
		for cp in _arr(bp.gameplay.get("capture_points")):
			var cd := cp as Dictionary
			var cid := str(cd.get("id", "X"))
			station_defs.append({
				"x": float(cd.get("x", 0.0)) + 4.4,
				"z": float(cd.get("z", 0.0)) + 2.8,
				"rotation_deg": -25.0,
				"label": "Suministros %s" % cid,
			})
	for raw in _arr(tac.get("supply_stations")):
		station_defs.append(raw as Dictionary)

	var station_count := 0
	for sd in station_defs:
		var st_t := _grounded_transform(hf, sd)
		SupplyRecipes.build_supply_station(builder, st_t, {"collision": false})
		var trig: StaticBody3D = SupplyTriggerScript.new()
		trig.name = "SupplyStation_%d" % station_count
		trig.set("station_label", str(sd.get("label", "Suministros")))
		trig.transform = st_t
		map.gameplay_root.add_child(trig)
		station_count += 1
	map.set_meta("supply_station_count", station_count)

	engine.commit()

	# Zonas de trepado para escaleras de mano (torres de vigilancia, azoteas, torres de agua)
	var ladder_idx := 0
	for lz in LadderRegistry.zones:
		var zone: LadderZone = LadderZone.new()
		zone.name = "LadderZone_%d" % ladder_idx
		zone.zone_size = lz["size"]
		zone.transform = lz["transform"]
		map.gameplay_root.add_child(zone)
		ladder_idx += 1
	map.set_meta("ladder_zone_count", ladder_idx)
	LadderRegistry.clear()

	# Optimización extra en modo patata: desactivar sombras proyectadas en las mallas instanciadas
	if bp.potato_mode:
		for child in engine.get_children():
			if child is GeometryInstance3D:
				(child as GeometryInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	return {
		"instances": engine.get_total_furniture_count(),
		"multimeshes": engine.get_active_multimesh_count(),
	}


static func _grounded_transform(hf: SectorForgeHeightfield, d: Dictionary, extra_y: float = 0.0) -> Transform3D:
	var x := float(d.get("x", 0.0))
	var z := float(d.get("z", 0.0))
	var y := hf.sample_height(x, z) + float(d.get("y_offset", 0.0)) + extra_y
	var rot := deg_to_rad(float(d.get("rotation_deg", 0.0)))
	return Transform3D(Basis(Vector3.UP, rot), Vector3(x, y, z))


static func _arr(v) -> Array:
	var out: Array = []
	if v is Array:
		for item in v:
			if item is Dictionary:
				out.append(item)
	return out


static func _v2(v) -> Vector2:
	if v is Array and v.size() >= 2:
		return Vector2(float(v[0]), float(v[1]))
	return Vector2.ZERO
