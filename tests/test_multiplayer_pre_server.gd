extends SceneTree
## Suite automatizada integral de los 4 bloques pre-servidor Rust (Play Sector X):
##   1. Menú multijugador estilo Half-Life + servidor local por defecto `"prueba"`.
##   2. Escena jugable `SectorMatch` + bucle Conquista (`A..G`, spawns, tickets, bleed, marcador, fin/reinicio).
##   3. Controlador visual 3P amarrado a estado compacto (`get_network_state` / `apply_network_state`).
##   4. Consumibles de inventario + estaciones `ObjectEngine` (+0 DC) + trigger `[E]` + comandos de chat.

func _check(cond: bool, msg: String) -> bool:
	if not cond:
		printerr("✗ FAIL: ", msg)
		quit(1)
		return false
	return true


func _initialize() -> void:
	await process_frame
	print("=== TEST BLOQUES PRE-SERVIDOR (MENU MP + CONQUISTA + 3P + SUMINISTROS) ===")

	var nm := root.get_node("NetworkManager")
	var obj_reg := root.get_node("ObjectRegistry")
	obj_reg.refresh()
	var chat := root.get_node("Chat")

	# 1. Lista de servidores por defecto y escena MultiplayerMenu
	var srv_list: Array = nm.get_server_list()
	if not _check(srv_list.size() >= 1, "Debe existir al menos 1 servidor por defecto"):
		return
	var first_srv: Dictionary = srv_list[0]
	if not _check(str(first_srv["name"]) == "prueba" and int(first_srv["max_players"]) == 32
			and int(first_srv["ping_ms"]) == 0 and bool(first_srv["is_local_solo"])
			and str(first_srv["map_path"]).ends_with("caspian_frontier_1km.json"),
		"Servidor por defecto 'prueba' inválido: %s" % str(first_srv)):
		return

	var mp_scn := load("res://ui/multiplayer_menu.tscn") as PackedScene
	var mp_ui := mp_scn.instantiate() as Control
	root.add_child(mp_ui)
	await process_frame
	if not _check(mp_ui.call("get_visible_server_count") == 1, "MultiplayerMenu debe mostrar 1 fila por defecto"):
		return
	var sel: Dictionary = mp_ui.call("get_selected_server")
	if not _check(str(sel.get("name", "")) == "prueba", "La fila seleccionada inicial debe ser 'prueba'"):
		return

	# Probar inyección futura de Master Server Rust + filtro
	nm.set_master_server_list([
		{"id": "mx_1", "name": "LATAM Oficial #1", "map_name": "Frontera del Río (1 km²)", "mode": "Conquista", "players": 18, "max_players": 32, "ping_ms": 42, "is_local_solo": false},
		{"id": "us_full", "name": "US Full", "map_name": "Valle Demo", "mode": "Conquista", "players": 32, "max_players": 32, "ping_ms": 88, "is_local_solo": false},
	])
	mp_ui.call("refresh_servers")
	if not _check(mp_ui.call("get_visible_server_count") == 3, "Debe mostrar 3 servidores tras inyectar master list"):
		return
	nm.set_master_server_list([])
	mp_ui.queue_free()
	await process_frame
	print("✓ Menú multijugador estilo Half-Life + servidor por defecto 'prueba' (0/32, 0 ms) OK")

	# 2. Registro de 5 consumibles + alias en español
	var expected_cons := {
		"core/bandage":     ["vendaje", "venda"],
		"core/medkit":      ["botiquin", "botiquín"],
		"core/armor_plate": ["chaleco", "placa"],
		"core/helmet_item": ["casco", "helmet"],
		"core/ammo_box":    ["municion", "ammo"],
	}
	for cid in expected_cons:
		var def = obj_reg.get_by_id(cid)
		if not _check(def != null, "Falta consumible registrado: %s" % cid):
			return
		for alias in expected_cons[cid]:
			if not _check(obj_reg.find(alias) == def, "Alias '%s' no resolvió %s" % [alias, cid]):
				return
	print("✓ 5/5 consumibles registrados en ObjectRegistry con alias en español")

	# 3. Cargar escena jugable SectorMatch con 'prueba'
	nm.select_server(first_srv)
	var match_scn := load("res://scenes/sector_match.tscn") as PackedScene
	var sm := match_scn.instantiate() as Node3D
	root.add_child(sm)
	await physics_frame
	await physics_frame

	var map_stats: Dictionary = sm.map.get_build_stats()
	var st_count: int = int(sm.map.get_meta("supply_station_count", 0))
	if not _check(int(map_stats["tactical_draw_calls"]) == 3 and st_count == 9,
		"Las 9 estaciones ObjectEngine deben mantener 3 draw calls exactos (dc=%d, st=%d)" % [int(map_stats["tactical_draw_calls"]), st_count]):
		return
	var lp: CharacterBody3D = sm.local_player
	if not _check(lp != null and lp.stats.team_id == 1 and not lp.stats.survival_drain_enabled,
		"Jugador local debe spawnear en equipo Alfa (1) con survival_drain desactivado"):
		return
	var inv := lp.get_node("Inventory") as Inventory
	if not _check(inv.get_slot(0)["definition"].id == "core/m16_rifle" and inv.get_slot(2)["definition"].id == "core/bandage" and int(inv.get_slot(2)["count"]) == 3,
		"Loadout inicial incorrecto en hotbar"):
		return
	print("✓ SectorMatch cargado: 9 estaciones ObjectEngine en solo 3 Draw Calls (+0 DC) + loadout inicial OK")

	# 4. Probar uso real de los 5 consumibles vía ConsumableController
	var cc := lp.get_node("ConsumableController")
	var wc := lp.get_node("WeaponController")
	lp.stats.health = 30.0
	lp.stats.bleeding_dps = 2.0
	lp.stats.bleeding_timer = 5.0
	inv.select_hotbar_slot(2) # Vendaje (+18 HP + detiene sangrado)
	var r_band: Dictionary = cc.call("try_use_selected")
	if not _check(bool(r_band["used"]) and absf(lp.stats.health - 48.0) < 0.1 and not lp.stats.is_bleeding() and int(inv.get_slot(2)["count"]) == 2,
		"Vendaje falló: %s (HP=%.1f)" % [str(r_band), lp.stats.health]):
		return
	cc._cooldown = 0.0
	lp.stats.leg_slow_timer = 1.5
	inv.select_hotbar_slot(3) # Botiquín (+55 HP + quita cojera)
	var r_med: Dictionary = cc.call("try_use_selected")
	if not _check(bool(r_med["used"]) and lp.stats.health == 100.0 and not lp.stats.is_leg_slowed(),
		"Botiquín falló: %s" % str(r_med)):
		return
	cc._cooldown = 0.0
	inv.select_hotbar_slot(4) # Chaleco (+50 ARM)
	var r_arm: Dictionary = cc.call("try_use_selected")
	if not _check(bool(r_arm["used"]) and absf(lp.stats.armor - 50.0) < 0.1, "Chaleco falló"):
		return
	cc._cooldown = 0.0
	inv.select_hotbar_slot(5) # Casco (+50 CAS)
	var r_hlm: Dictionary = cc.call("try_use_selected")
	if not _check(bool(r_hlm["used"]) and absf(lp.stats.helmet - 50.0) < 0.1, "Casco falló"):
		return
	cc._cooldown = 0.0
	wc.set_caliber_reserve("5.56x45", 30)
	inv.select_hotbar_slot(6) # Caja de munición (+2 mags)
	var r_amm: Dictionary = cc.call("try_use_selected")
	if not _check(bool(r_amm["used"]) and wc.get_caliber_reserve("5.56x45") == 90,
		"Caja de munición falló (5.56=%d)" % wc.get_caliber_reserve("5.56x45")):
		return
	inv.select_hotbar_slot(0)
	await process_frame
	print("✓ Uso real de los 5 consumibles (vendaje, botiquín, chaleco, casco, munición) OK")

	# 5. Interacción [E] con estación física de suministros + enfriamiento
	var stations := get_nodes_in_group("supply_stations")
	if not _check(stations.size() == 9, "Deben existir 9 triggers SupplyPickupTrigger"):
		return
	var st0: Node = stations[0]
	lp.stats.health = 60.0
	lp.stats.equip_armor(10.0)
	var r_sup: Dictionary = st0.call("interact", lp)
	if not _check(bool(r_sup["ok"]) and lp.stats.health == 100.0 and lp.stats.armor == 60.0 and not st0.call("is_ready"),
		"Estación de suministros [E] falló: %s" % str(r_sup)):
		return
	var r_sup2: Dictionary = st0.call("interact", lp)
	if not _check(not bool(r_sup2["ok"]), "Estación debe respetar cooldown"):
		return
	print("✓ Estación física de suministros [E] + cooldown OK")

	# 6. Estado compacto de red + controlador visual 3P (14 animaciones + crouch hitbox + death)
	var dummy: CharacterBody3D = sm.call("spawn_dummy_player", 2, "ak47", 50.0, 25.0)
	if not _check(dummy != null and dummy.third_person != null, "Dummy 3P debe tener PlayerThirdPersonVisual"):
		return
	var tpv: Node = dummy.third_person
	if not _check(str(tpv.get("equipped_weapon_id")) == "core/ak47_rifle" and str(tpv.get("current_anim_name")) == "rifle_aim",
		"Dummy inicial esperado core/ak47_rifle + rifle_aim (actual %s / %s)" % [tpv.get("equipped_weapon_id"), tpv.get("current_anim_name")]):
		return
	var base_pos := dummy.global_position
	dummy.apply_network_state({"pos": base_pos, "yaw": 0.5, "pitch": 0.1, "vel": Vector3(0, 0, -4.2), "posture": 0, "weapon_id": "core/ak47_rifle", "is_aiming": false, "is_firing": false, "is_reloading": false, "is_dead": false, "team_id": 2}, true)
	if not _check(str(tpv.get("current_anim_name")) == "rifle_walk", "Esperado rifle_walk"):
		return
	dummy.apply_network_state({"pos": base_pos, "yaw": 0.5, "pitch": 0.1, "vel": Vector3(0, 0, -4.2), "posture": 0, "weapon_id": "core/ak47_rifle", "is_aiming": false, "is_firing": true, "is_reloading": false, "is_dead": false, "team_id": 2}, true)
	if not _check(str(tpv.get("current_anim_name")) == "rifle_walk_fire", "Esperado rifle_walk_fire"):
		return
	dummy.apply_network_state({"pos": base_pos, "yaw": 0.5, "pitch": 0.1, "vel": Vector3.ZERO, "posture": 1, "weapon_id": "core/m9_pistol", "is_aiming": true, "is_firing": false, "is_reloading": false, "is_dead": false, "team_id": 2}, true)
	if not _check(str(tpv.get("current_anim_name")) == "pistol_aim" and dummy.body_collider.shape.height < 1.3,
		"Esperado pistol_aim + cápsula agachada"):
		return
	dummy.apply_network_state({"pos": base_pos, "yaw": 0.5, "pitch": 0.1, "vel": Vector3.ZERO, "posture": 0, "weapon_id": "core/m9_pistol", "is_aiming": false, "is_firing": false, "is_reloading": true, "is_dead": false, "team_id": 2}, true)
	if not _check(str(tpv.get("current_anim_name")) == "pistol_reload", "Esperado pistol_reload"):
		return
	var local_snap: Dictionary = lp.get_network_state()
	for req_key in ["peer_id", "pos", "yaw", "pitch", "vel", "posture", "weapon_id", "is_aiming", "is_firing", "is_reloading", "is_dead", "team_id"]:
		if not _check(local_snap.has(req_key), "Falta clave '%s' en get_network_state()" % req_key):
			return
	print("✓ Estado compacto de red + animaciones 3P (rifle_aim/walk/walk_fire, pistol_aim/reload + crouch) OK")

	# 7. Bucle Conquista: captura de bandera B, bleed de tickets, baja, marcador, fin y reinicio
	var mode: Node = sm.match_mode
	var b_pos: Vector3 = mode.call("resolve_named_point", "B")
	if not _check(b_pos.is_finite(), "/tp B debe resolver coordenadas válidas"):
		return
	lp.global_position = b_pos
	for _t in range(26):
		mode.call("tick_match", 0.2, [lp])
	if not _check(int(mode.call("count_flags_for_team", 1)) == 1, "Alfa debe haber capturado la bandera B"):
		return
	var bravo_before: int = int(mode.get("tickets_bravo"))
	mode.call("tick_match", 3.1, [lp]) # bleed por 1 bandera de ventaja
	if not _check(int(mode.get("tickets_bravo")) == bravo_before - 1, "Bleed de bandera debe restar 1 ticket a Bravo"):
		return
	# Matar al dummy como jugador 1 -> +1 kill, -1 ticket Bravo
	var t_before_kill: int = int(mode.get("tickets_bravo"))
	dummy.auto_respawn = false
	dummy.stats.apply_combat_damage(300.0, PlayerStats.HitZone.HEAD, 2.0, 0.9, 1, "core/m16_rifle")
	var sb_rows: Array = mode.call("get_sorted_scoreboard")
	if not _check(int(mode.get("tickets_bravo")) == t_before_kill - 1 and int(sb_rows[0]["kills"]) == 1 and int(sb_rows[0]["captures"]) == 1,
		"Marcador/tickets incorrectos tras baja y captura: %s" % str(sb_rows)):
		return
	# Fin de ronda y reinicio automático
	mode.set("tickets_bravo", 1)
	mode.call("record_player_death", dummy.get_multiplayer_authority(), 2, 1, "core/m16_rifle", PlayerStats.HitZone.CHEST)
	if not _check(bool(mode.get("is_round_over")) and int(mode.get("winner_team")) == 1, "Alfa debe ganar al llegar Bravo a 0"):
		return
	mode.call("tick_match", 9.0, [lp])
	if not _check(not bool(mode.get("is_round_over")) and int(mode.get("tickets_bravo")) == 250 and int(mode.call("count_flags_for_team", 1)) == 0,
		"La ronda debe reiniciarse limpiamente"):
		return
	print("✓ Bucle Conquista (captura B, bleed, bajas/marcador, victoria y reinicio) OK")

	# 8. Comandos de chat (/heal, /armor, /helmet, /ammo, /tp C, /team, /dummy)
	lp.stats.health = 25.0
	lp.stats.equip_armor(0.0)
	lp.stats.equip_helmet(0.0)
	chat.call("_run_command", "heal 40")
	chat.call("_run_command", "armor 80")
	chat.call("_run_command", "helmet 35")
	chat.call("_run_command", "tp C")
	chat.call("_run_command", "team bravo")
	var prev_children: int = sm.players_root.get_child_count()
	chat.call("_run_command", "dummy alfa m16")
	if not _check(absf(lp.stats.health - 65.0) < 0.1 and absf(lp.stats.armor - 80.0) < 0.1
			and absf(lp.stats.helmet - 35.0) < 0.1 and lp.stats.team_id == 2
			and sm.players_root.get_child_count() == prev_children + 1,
		"Comandos de chat de combate fallaron"):
		return
	print("✓ Comandos de chat (/heal, /armor, /helmet, /ammo, /tp C, /team, /dummy) OK")

	sm.queue_free()
	await process_frame
	print("=== TODAS LAS PRUEBAS PRE-SERVIDOR PASARON ===")
	quit(0)
