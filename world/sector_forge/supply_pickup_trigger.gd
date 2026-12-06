extends StaticBody3D
class_name SupplyPickupTrigger
## Trigger interactuable `[E]` colocado exactamente sobre cada estación de suministros
## renderizada por `TacticalObjectEngine` (+0 Draw Calls visuales).

signal resupplied(player: Node, summary: String)

@export var station_label: String = "Suministros"
@export var cooldown_seconds: float = 18.0

var _cooldown_left: float = 0.0


func _ready() -> void:
	collision_layer = 1
	collision_mask = 0
	add_to_group("supply_stations")
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(2.45, 1.15, 1.25)
	cs.shape = box
	cs.position = Vector3(0.0, 0.58, 0.0)
	add_child(cs)


func _process(delta: float) -> void:
	if _cooldown_left > 0.0:
		_cooldown_left = maxf(_cooldown_left - delta, 0.0)


func is_ready() -> bool:
	return _cooldown_left <= 0.01


func get_cooldown_left() -> float:
	return _cooldown_left


func get_prompt_text() -> String:
	if _cooldown_left > 0.05:
		return "%s — Recargando (%.0f s)" % [station_label, ceil(_cooldown_left)]
	return "[E] Reabastecer — %s" % station_label


## Llamado por `InteractController` cuando el jugador pulsa E mirando la caja.
func interact(interactor: Node) -> Dictionary:
	if interactor == null or not is_ready():
		return {"ok": false, "reason": "En enfriamiento"}

	if multiplayer.has_multiplayer_peer() and not multiplayer.is_server():
		var match_n := get_tree().get_first_node_in_group("sector_match")
		if match_n != null and match_n.has_method("send_use_supply_station_to_server"):
			match_n.call("send_use_supply_station_to_server", station_label, global_position)
			return {"ok": true, "pending": true, "summary": "Solicitando suministros..."}

	var stats := interactor.get_node_or_null("PlayerStats") as PlayerStats
	var wc := interactor.get_node_or_null("WeaponController")
	var inv := interactor.get_node_or_null("Inventory") as Inventory
	if stats == null or stats.is_dead:
		return {"ok": false, "reason": "Jugador inactivo"}

	var parts: Array[String] = []
	var did_anything := false

	if stats.health < stats.max_health - 0.5 or stats.is_bleeding() or stats.is_leg_slowed():
		var before_hp := stats.health
		stats.heal(45.0)
		stats.stop_bleeding()
		stats.leg_slow_timer = 0.0
		var diff := int(round(stats.health - before_hp))
		if diff > 0:
			parts.append("+%d HP" % diff)
		else:
			parts.append("Curado")
		did_anything = true

	if stats.armor < PlayerStats.MAX_ARMOR - 0.5:
		var before_a := stats.armor
		stats.equip_armor(minf(before_a + 50.0, PlayerStats.MAX_ARMOR))
		parts.append("+%d ARM" % int(round(stats.armor - before_a)))
		did_anything = true

	if stats.helmet < PlayerStats.MAX_HELMET - 0.5:
		var before_h := stats.helmet
		stats.equip_helmet(PlayerStats.MAX_HELMET)
		parts.append("+%d CAS" % int(round(stats.helmet - before_h)))
		did_anything = true

	if wc != null and inv != null:
		var added_ammo := 0
		var seen: Dictionary = {}
		for slot_raw in inv.slots:
			var slot: Dictionary = slot_raw
			var sdef = slot.get("definition", null)
			if sdef is WeaponConfig:
				var w: WeaponConfig = sdef
				if seen.has(w.ammo_caliber):
					continue
				seen[w.ammo_caliber] = true
				added_ammo += int(wc.call("add_ammo", w.ammo_caliber, w.clip_size * 3))
		if added_ammo > 0:
			parts.append("+%d balas" % added_ammo)
			did_anything = true

	if inv != null:
		var reg := get_node_or_null("/root/ObjectRegistry")
		if reg != null:
			var bdef: ObjectDefinition = reg.get_by_id("core/bandage")
			if bdef != null and _count_item(inv, bdef.id) < 3:
				inv.add_item(bdef, 1)
				parts.append("+1 Vendaje")
				did_anything = true

	if not did_anything:
		var chat := get_node_or_null("/root/Chat")
		if chat != null and chat.has_method("log_message"):
			chat.log_message("[color=#a0b4c8]Ya tienes salud, blindaje y munición al máximo.[/color]")
		return {"ok": false, "reason": "Todo al máximo"}

	_cooldown_left = cooldown_seconds
	var summary := " · ".join(parts)
	resupplied.emit(interactor, summary)
	var chat_n := get_node_or_null("/root/Chat")
	if chat_n != null and chat_n.has_method("log_message"):
		chat_n.log_message("[color=#66ee88][Suministros][/color] %s" % summary)
	return {"ok": true, "summary": summary}


static func _count_item(inv: Inventory, def_id: String) -> int:
	var total := 0
	for slot_raw in inv.slots:
		var slot: Dictionary = slot_raw
		var sdef = slot.get("definition", null)
		if sdef is ObjectDefinition and (sdef as ObjectDefinition).id == def_id:
			total += int(slot.get("count", 0))
	return total
