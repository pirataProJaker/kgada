extends SceneTree
## Suite automatizada de normalización de estadísticas del jugador, municiones reales
## e interacciones completas de combate (Play Sector X).

func _check(cond: bool, msg: String) -> bool:
	if not cond:
		printerr("✗ FAIL: ", msg)
		quit(1)
		return false
	return true


func _spawn_player(peer_id: int, pos: Vector3, team_id: int = 0) -> CharacterBody3D:
	var p_scn := load("res://player/player.tscn") as PackedScene
	var p := p_scn.instantiate() as CharacterBody3D
	p.name = "P_%d" % peer_id
	p.set_multiplayer_authority(peer_id)
	p.auto_respawn = false
	root.add_child(p)
	p.global_position = pos
	p.set_spawn_position(pos)
	p.set_team_id(team_id)
	p.set_physics_process(false)
	return p


func _initialize() -> void:
	await process_frame
	print("=== TEST NORMALIZACIÓN DE JUGADOR, MUNICIONES Y COMBATE ===")

	var obj_reg := root.get_node("ObjectRegistry")
	obj_reg.refresh()
	var bm := root.get_node("BallisticsManager")
	bm.set_seed(1337)
	bm.friendly_fire = false
	bm.clear_all()

	# 1. Capacidades reales de cargador, calibres, recarga táctica vs vacía y peso
	var expected := {
		"ak47":         {"clip": 30, "cal": "7.62x39", "sf": true},
		"m16":          {"clip": 30, "cal": "5.56x45", "sf": true},
		"scar":         {"clip": 20, "cal": "7.62x51", "sf": true},
		"m14":          {"clip": 20, "cal": "7.62x51", "sf": false},
		"honey_badger": {"clip": 30, "cal": "300blk",  "sf": true},
		"mp5sd":        {"clip": 30, "cal": "9x19",    "sf": true},
		"ump9":         {"clip": 30, "cal": "9x19",    "sf": true},
		"mac10":        {"clip": 30, "cal": "45acp",   "sf": true},
		"python":       {"clip": 6,  "cal": "357mag",  "sf": false},
		"socom":        {"clip": 12, "cal": "45acp",   "sf": false},
		"m9":           {"clip": 15, "cal": "9x19",    "sf": false},
		"p226":         {"clip": 15, "cal": "9x19",    "sf": false},
	}
	for q in expected:
		var w: WeaponConfig = obj_reg.find(q)
		var ex: Dictionary = expected[q]
		if not _check(w != null and w.clip_size == ex["clip"] and w.ammo_caliber == ex["cal"] and w.select_fire == ex["sf"],
			"%s spec incorrecta (clip=%d cal=%s sf=%s)" % [q, w.clip_size, w.ammo_caliber, str(w.select_fire)]):
			return
		if not _check(w.reload_empty_duration > w.reload_duration, "%s reload_empty debe ser > reload_duration" % q):
			return
	print("✓ 12/12 armas normalizadas con cargadores reales (incl. UMP-9 = 30), calibres y recarga táctica/vacía")

	var m14: WeaponConfig = obj_reg.find("m14")
	var mp5: WeaponConfig = obj_reg.find("mp5sd")
	var m9: WeaponConfig = obj_reg.find("m9")
	var ak47: WeaponConfig = obj_reg.find("ak47")

	# 2. Reserva compartida por calibre + recarga parcial + disparo en seco + selector AUTO/SEMI
	var shooter := _spawn_player(1, Vector3(0, 10, 0), 1)
	await process_frame
	var inv := shooter.get_node("Inventory")
	var wc := shooter.get_node("WeaponController")
	inv.set_slot(0, mp5, 1)
	inv.set_slot(1, m9, 1)
	inv.set_slot(2, m14, 1)
	inv.select_hotbar_slot(0)
	await process_frame
	await process_frame

	if not _check(wc.get_ammo() == 30 and wc.get_reserve_ammo() == 120, "MP5SD debe iniciar 30/120 (actual %d/%d)" % [wc.get_ammo(), wc.get_reserve_ammo()]):
		return
	for _i in range(5):
		wc._cooldown = 0.0
		wc._try_fire()
	wc._try_reload()
	if not _check(absf(wc._reload_total - mp5.reload_duration) < 0.01, "Recarga con balas debe usar reload_duration táctica"):
		return
	wc._finish_reload()
	if not _check(wc.get_ammo() == 30 and wc.get_reserve_ammo() == 115, "MP5SD tras recarga debe quedar 30/115 (actual %d/%d)" % [wc.get_ammo(), wc.get_reserve_ammo()]):
		return

	# Cambiar a M9 (también 9x19) -> debe compartir la misma reserva (115)
	inv.select_hotbar_slot(1)
	await process_frame
	await process_frame
	if not _check(wc.get_reserve_ammo() == 115, "Beretta M9 debe compartir reserva 9x19 (esperado 115, actual %d)" % wc.get_reserve_ammo()):
		return

	# Recarga vacía más lenta + recarga parcial + dry_fire en 0/0
	var dry_fired := [false]
	wc.dry_fire.connect(func(_id: String) -> void: dry_fired[0] = true)
	wc._ammo_by_id[m9.id] = 0
	wc.set_caliber_reserve("9x19", 4)
	wc._try_reload()
	if not _check(absf(wc._reload_total - m9.reload_empty_duration) < 0.01, "Recarga con 0 balas debe usar reload_empty_duration"):
		return
	wc._finish_reload()
	if not _check(wc.get_ammo() == 4 and wc.get_reserve_ammo() == 0, "Recarga parcial esperada 4/0 (actual %d/%d)" % [wc.get_ammo(), wc.get_reserve_ammo()]):
		return
	wc._ammo_by_id[m9.id] = 0
	wc._cooldown = 0.0
	wc._try_fire()
	if not _check(dry_fired[0], "Disparar en 0/0 debe emitir dry_fire"):
		return
	var added: int = wc.add_ammo("9x19", 999)
	if not _check(added == 240 and wc.get_reserve_ammo() == 240, "add_ammo debe respetar tope máximo (240, actual %d)" % wc.get_reserve_ammo()):
		return

	# Selector de tiro AUTO <-> SEMI
	inv.select_hotbar_slot(0)
	await process_frame
	await process_frame
	if not _check(wc.is_auto_mode() and wc.toggle_fire_mode() and not wc.is_auto_mode(), "MP5SD debe alternar AUTO <-> SEMI"):
		return
	inv.select_hotbar_slot(2)
	await process_frame
	await process_frame
	if not _check(not wc.toggle_fire_mode() and not wc.is_auto_mode(), "M14 no debe activar AUTO"):
		return
	print("✓ Reserva compartida 9x19, recarga táctica/vacía/parcial, dry_fire y selector AUTO/SEMI OK")

	# 3. Bono de agachado (crouch) y estamina
	var stand_sp: float = wc.get_current_spread_deg()
	shooter.set_crouching_override(true)
	var crouch_sp: float = wc.get_current_spread_deg()
	if not _check(crouch_sp < stand_sp * 0.72 and shooter.body_collider.shape.height < 1.3, "Agacharse debe encoger cápsula y reducir dispersión"):
		return
	shooter.set_crouching_override(false)
	shooter.stats.consume_stamina(100.0)
	if not _check(shooter.stats.stamina_exhausted and not shooter.stats.can_sprint(), "Agotar estamina debe bloquear sprint"):
		return
	for _t in range(25):
		shooter.stats.tick(0.1)
	if not _check(not shooter.stats.stamina_exhausted and shooter.stats.can_sprint(), "Estamina debe recuperarse tras pausa"):
		return
	print("✓ Postura agachado (spread %.2f° -> %.2f°) y agotamiento/recuperación de estamina OK" % [stand_sp, crouch_sp])

	# 4. Hitboxes anatómicas reales en Jolt (HEAD > CHEST > STOMACH > ARM > LEG + roce fallido)
	var victim := _spawn_player(2, Vector3(0, 10, -14), 2)
	await physics_frame
	await physics_frame

	var zone_dmgs := {}
	var shots := {
		"head":    Vector3(0.0, 11.63, 0.0),
		"chest":   Vector3(0.0, 11.24, 0.0),
		"stomach": Vector3(0.0, 10.89, 0.0),
		"arm":     Vector3(0.31, 11.16, 0.0),
		"leg":     Vector3(0.13, 10.38, 0.0),
	}
	for label in shots:
		victim.stats.reset_full(false)
		victim.stats.enable_bleeding = false
		bm.clear_all()
		var orig: Vector3 = shots[label]
		bm.fire_weapon(ak47, orig, Vector3.FORWARD, 0.0, 1, orig, shooter.get_rid(), 1)
		for _s in range(6):
			bm.step_simulation(0.01)
		zone_dmgs[label] = 100.0 - victim.stats.health
	if not _check(zone_dmgs["head"] > zone_dmgs["chest"] and zone_dmgs["chest"] > zone_dmgs["stomach"]
			and zone_dmgs["stomach"] > zone_dmgs["arm"] and zone_dmgs["arm"] > zone_dmgs["leg"] and zone_dmgs["leg"] > 15.0,
		"Orden anatómico inválido: %s" % str(zone_dmgs)):
		return
	if not _check(victim.stats.is_leg_slowed(), "Disparo en pierna debe activar cojera temporal"):
		return
	print("✓ Zonas anatómicas AK-47: cabeza=%.1f > pecho=%.1f > abdomen=%.1f > brazo=%.1f > pierna=%.1f (+cojera)" % [
		zone_dmgs["head"], zone_dmgs["chest"], zone_dmgs["stomach"], zone_dmgs["arm"], zone_dmgs["leg"]
	])

	# Roce junto a la cabeza (dentro de la cápsula exterior r=0.40 pero fuera de Hitbox_Head r=0.20) -> NO debe pegar
	victim.stats.reset_full(false)
	bm.clear_all()
	bm.fire_weapon(ak47, Vector3(0.32, 11.66, 0.0), Vector3.FORWARD, 0.0, 1, Vector3.INF, shooter.get_rid(), 1)
	for _s in range(6):
		bm.step_simulation(0.01)
	if not _check(absf(victim.stats.health - 100.0) < 0.01, "Roce fuera de hitbox real de cabeza no debe dañar (HP=%.1f)" % victim.stats.health):
		return
	print("✓ Roce en borde vacío de cápsula ignorado limpiamente (cero headshots invisibles)")

	# 5. Chaleco, casco y penetración por calibre + sangrado sin chaleco
	victim.stats.reset_full(false)
	victim.stats.equip_armor(100.0)
	var hp_smg_before: float = victim.stats.health
	bm.clear_all()
	bm.fire_weapon(mp5, Vector3(0, 11.24, 0), Vector3.FORWARD, 0.0, 1, Vector3.INF, shooter.get_rid(), 1)
	for _s in range(8):
		bm.step_simulation(0.01)
	var smg_hp_loss: float = hp_smg_before - victim.stats.health
	var smg_arm_loss: float = 100.0 - victim.stats.armor
	if not _check(smg_arm_loss > smg_hp_loss, "Chaleco debe absorber más del 50%% de un 9mm (hp=-%.1f arm=-%.1f)" % [smg_hp_loss, smg_arm_loss]):
		return

	# Casco absorbe y se rompe
	var helm_broke := [false]
	victim.stats.armor_broken.connect(func(is_h: bool) -> void:
		if is_h:
			helm_broke[0] = true
	)
	victim.stats.reset_full(false)
	victim.stats.equip_helmet(12.0)
	bm.clear_all()
	bm.fire_weapon(m14, Vector3(0, 11.63, 0), Vector3.FORWARD, 0.0, 1, Vector3.INF, shooter.get_rid(), 1)
	for _s in range(6):
		bm.step_simulation(0.01)
	if not _check(helm_broke[0] and victim.stats.helmet == 0.0, "Casco de 12 debe romperse ante headshot de M14"):
		return

	# Disparo fuerte sin chaleco activa sangrado y pausa regeneración
	victim.stats.reset_full(false)
	victim.stats.enable_bleeding = true
	victim.stats.apply_combat_damage(35.0, PlayerStats.HitZone.CHEST, 2.0, 0.72, 1, m14.id)
	if not _check(victim.stats.is_bleeding(), "Disparo fuerte sin chaleco debe activar sangrado leve"):
		return
	var hp_bleed0: float = victim.stats.health
	victim.stats.tick(1.0)
	if not _check(victim.stats.health < hp_bleed0, "Sangrado debe drenar HP"):
		return
	victim.stats.heal(20.0)
	if not _check(not victim.stats.is_bleeding(), "Curación >= 15 debe detener sangrado"):
		return
	print("✓ Chaleco (9mm hp=-%.1f arm=-%.1f), rotura de casco y sangrado/curación OK" % [smg_hp_loss, smg_arm_loss])

	# 6. Fuego amigo (team_id)
	victim.stats.reset_full(false)
	victim.set_team_id(1) # mismo equipo que shooter (1)
	bm.friendly_fire = false
	bm.clear_all()
	bm.fire_weapon(m14, Vector3(0, 11.24, 0), Vector3.FORWARD, 0.0, 1, Vector3.INF, shooter.get_rid(), 1)
	for _s in range(6):
		bm.step_simulation(0.01)
	if not _check(victim.stats.health == 100.0, "Fuego amigo desactivado debe bloquear daño aliado"):
		return
	bm.friendly_fire = true
	bm.fire_weapon(m14, Vector3(0, 11.24, 0), Vector3.FORWARD, 0.0, 1, Vector3.INF, shooter.get_rid(), 1)
	for _s in range(6):
		bm.step_simulation(0.01)
	if not _check(victim.stats.health < 60.0, "Fuego amigo activado debe permitir daño"):
		return
	bm.friendly_fire = false
	victim.set_team_id(2)
	print("✓ Reglas de equipo / fuego amigo OK")

	# 7. Daño por caída + muerte + respawn + spawn protection (cancelada al disparar)
	victim.stats.reset_full(false)
	victim._resolve_landing_fall_damage(10.0)
	if not _check(victim.stats.health == 100.0, "Caída baja (10 m/s) debe ser segura"):
		return
	victim._resolve_landing_fall_damage(18.0)
	if not _check(victim.stats.health < 90.0 and victim.stats.is_leg_slowed(), "Caída media (18 m/s) debe herir y ralentizar"):
		return
	var died_flag := [false]
	victim.player_died.connect(func(_a: int, _w: String, _z: int) -> void: died_flag[0] = true)
	victim._resolve_landing_fall_damage(27.0)
	if not _check(died_flag[0] and victim.is_dead() and victim.stats.health == 0.0, "Caída letal (27 m/s) debe matar al jugador"):
		return

	# Respawn activa protección 2s -> bloquea bala -> disparar cancela protección
	victim.respawn(Vector3(0, 10, -14))
	await physics_frame
	if not _check(not victim.is_dead() and victim.stats.health == 100.0 and victim.stats.has_spawn_protection(),
		"Respawn debe restaurar HP y activar spawn protection"):
		return
	bm.clear_all()
	bm.fire_weapon(m14, Vector3(0, 11.24, 0), Vector3.FORWARD, 0.0, 1, Vector3.INF, shooter.get_rid(), 1)
	for _s in range(6):
		bm.step_simulation(0.01)
	if not _check(victim.stats.health == 100.0, "Spawn protection debe bloquear daño recién reaparecido"):
		return
	victim.stats.cancel_spawn_protection()
	bm.fire_weapon(m14, Vector3(0, 11.24, 0), Vector3.FORWARD, 0.0, 1, Vector3.INF, shooter.get_rid(), 1)
	for _s in range(6):
		bm.step_simulation(0.01)
	if not _check(victim.stats.health < 60.0, "Sin spawn protection debe recibir daño normal"):
		return

	# Regeneración pasiva bloqueada durante combate (6s) y activa después
	var hp_post: float = victim.stats.health
	victim.stats.stop_bleeding()
	victim.stats.tick(2.0)
	if not _check(absf(victim.stats.health - hp_post) < 0.01, "No debe regenerar salud a los 2s de recibir daño"):
		return
	victim.stats.tick(5.0)
	victim.stats.tick(2.0)
	if not _check(victim.stats.health > hp_post + 3.0, "Debe regenerar salud tras pasar 6s fuera de combate"):
		return
	print("✓ Daño por caída, muerte, respawn, spawn protection y regeneración fuera de combate OK")

	shooter.queue_free()
	victim.queue_free()
	await process_frame
	bm.clear_all()
	print("=== TODAS LAS PRUEBAS DE NORMALIZACIÓN PASARON ===")
	quit(0)
