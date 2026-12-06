extends Node
class_name ConsumableController
## Controlador de uso rápido de consumibles (`ConsumableConfig`) desde el hotbar.
## Al seleccionar un vendaje, botiquín, chaleco, casco o caja de munición y pulsar
## clic izquierdo (o llamar `try_use_selected()`), aplica el efecto real sobre
## `PlayerStats` / `WeaponController` y descuenta 1 unidad del `Inventory`.

signal consumable_used(display_name: String, summary: String)
signal consumable_rejected(reason: String)

const ConsumableConfigScript = preload("res://content/consumable_config.gd")

var _player: Node = null
var _inventory: Inventory = null
var _stats: PlayerStats = null
var _wc: Node = null
var _cooldown: float = 0.0


func _ready() -> void:
	_player = get_parent()
	if _player == null or not _player.is_multiplayer_authority():
		set_process(false)
		set_process_unhandled_input(false)
		return
	_inventory = _player.get_node_or_null("Inventory") as Inventory
	_stats = _player.get_node_or_null("PlayerStats") as PlayerStats
	_wc = _player.get_node_or_null("WeaponController")


func _process(delta: float) -> void:
	if _cooldown > 0.0:
		_cooldown = maxf(_cooldown - delta, 0.0)


func _unhandled_input(event: InputEvent) -> void:
	if Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
		return
	if not (event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT):
		return
	if _inventory == null:
		return
	var def := _inventory.get_selected_definition()
	if not (def is ConsumableConfigScript):
		return
	try_use_selected()
	get_viewport().set_input_as_handled()


func get_cooldown() -> float:
	return _cooldown


func try_use_selected() -> Dictionary:
	if _inventory == null or _stats == null:
		return {"used": false, "reason": "Sin jugador activo"}
	if _stats.is_dead:
		return {"used": false, "reason": "Estás caído"}
	if _cooldown > 0.0:
		return {"used": false, "reason": "Espera %.1f s" % _cooldown}

	var def := _inventory.get_selected_definition()
	if not (def is ConsumableConfigScript):
		return {"used": false, "reason": "No es un consumible"}

	# En cliente multijugador el servidor valida inventario, cooldown y aplica el efecto real
	if multiplayer.has_multiplayer_peer() and not multiplayer.is_server():
		var match_n := get_tree().get_first_node_in_group("sector_match")
		if match_n != null and match_n.has_method("send_use_consumable_to_server"):
			_cooldown = 0.25
			match_n.call("send_use_consumable_to_server", (def as ObjectDefinition).id)
			return {"used": true, "pending": true, "display_name": str(def.get("display_name")), "summary": "Aplicando..."}

	var cfg: Resource = def
	var ctype: String = str(cfg.get("consumable_type"))
	var summary_parts: Array[String] = []
	var applied := false

	match ctype:
		"heal":
			var heal_amt := float(cfg.get("heal_amount"))
			var stop_b := bool(cfg.get("stops_bleeding"))
			var clear_leg := bool(cfg.get("clears_leg_slow"))
			var needs_hp := _stats.health < _stats.max_health - 0.05
			var needs_bleed := stop_b and _stats.is_bleeding()
			var needs_leg := clear_leg and _stats.is_leg_slowed()
			if not (needs_hp or needs_bleed or needs_leg):
				consumable_rejected.emit("Salud al máximo")
				return {"used": false, "reason": "Salud al máximo"}
			var before_hp := _stats.health
			if heal_amt > 0.0:
				_stats.heal(heal_amt)
			var gained := _stats.health - before_hp
			if gained >= 0.5:
				summary_parts.append("+%d HP" % int(round(gained)))
			if needs_bleed:
				_stats.stop_bleeding()
				summary_parts.append("Sangrado detenido")
			if needs_leg:
				_stats.leg_slow_timer = 0.0
				summary_parts.append("Pierna recuperada")
			applied = true

		"armor":
			var amt := float(cfg.get("armor_amount"))
			if _stats.armor >= PlayerStats.MAX_ARMOR - 0.05:
				consumable_rejected.emit("Chaleco al máximo")
				return {"used": false, "reason": "Chaleco al máximo"}
			var before_a := _stats.armor
			_stats.equip_armor(minf(before_a + amt, PlayerStats.MAX_ARMOR))
			summary_parts.append("+%d ARM" % int(round(_stats.armor - before_a)))
			applied = true

		"helmet":
			var amt := float(cfg.get("helmet_amount"))
			if _stats.helmet >= PlayerStats.MAX_HELMET - 0.05:
				consumable_rejected.emit("Casco al máximo")
				return {"used": false, "reason": "Casco al máximo"}
			var before_h := _stats.helmet
			_stats.equip_helmet(minf(before_h + amt, PlayerStats.MAX_HELMET))
			summary_parts.append("+%d CAS" % int(round(_stats.helmet - before_h)))
			applied = true

		"ammo":
			if _wc == null:
				return {"used": false, "reason": "Sin controlador de armas"}
			var mags := maxi(1, int(cfg.get("ammo_mags")))
			var total_added := 0
			var seen_cals: Dictionary = {}
			for slot_raw in _inventory.slots:
				var slot: Dictionary = slot_raw
				var sdef = slot.get("definition", null)
				if sdef is WeaponConfig:
					var w: WeaponConfig = sdef
					var cal := w.ammo_caliber
					if seen_cals.has(cal):
						continue
					seen_cals[cal] = true
					var add_cnt: int = int(_wc.call("add_ammo", cal, w.clip_size * mags))
					total_added += add_cnt
			if total_added <= 0:
				consumable_rejected.emit("Munición al máximo")
				return {"used": false, "reason": "Munición al máximo"}
			summary_parts.append("+%d balas" % total_added)
			applied = true

	if not applied:
		return {"used": false, "reason": "Sin efecto"}

	_inventory.consume_selected(1)
	_cooldown = maxf(float(cfg.get("use_cooldown")), 0.15)
	var summary := " · ".join(summary_parts)
	var dname: String = str(cfg.get("display_name"))
	consumable_used.emit(dname, summary)
	return {"used": true, "summary": summary, "display_name": dname}
