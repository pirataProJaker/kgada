extends SceneTree
## Pruebas unitarias de `AuthoritativeNetEngine` (Rust), `BallisticsEngine.step_single_projectile`,
## anti-cheat (speedhack por spam, NaN, arma no poseída, recarga instantánea) y `TeamSelectOverlay`.

func _check(cond: bool, msg: String) -> bool:
	if not cond:
		printerr("✗ FAIL: ", msg)
		quit(1)
		return false
	return true


func _initialize() -> void:
	await process_frame
	print("=== TEST MOTOR DE RED AUTORITATIVO EN RUST (ENDURECIDO) ===")

	if not _check(ClassDB.class_exists("AuthoritativeNetEngine"), "AuthoritativeNetEngine debe existir en rust_core"):
		return
	var net := ClassDB.instantiate("AuthoritativeNetEngine") as Node
	root.add_child(net)

	# 1. Validación anti-cheat de movimiento (legítimo, teleport, spam 100 Hz, NaN/Inf, fly-hack)
	net.call("register_peer", 2, Vector3(0.0, 5.0, 0.0), 10.0)
	var ok_move: Vector4 = net.call("validate_player_move", 2, Vector3(0.7, 5.0, 0.0), 10.1, 7.5)
	if not _check(ok_move.w < 0.5 and absf(ok_move.x - 0.7) < 0.01, "Movimiento legítimo debe aceptarse"):
		return
	var hack_move: Vector4 = net.call("validate_player_move", 2, Vector3(85.0, 5.0, 0.0), 10.2, 7.5)
	if not _check(hack_move.w > 0.5 and absf(hack_move.x - 0.7) < 0.01, "Teleport/speedhack (85m en 0.1s) debe rechazarse y corregir"):
		return

	# Spam 100 paq/s intentando avanzar 0.5 m por paquete (= 50 m/s): debe bloquearse al agotar el token bucket
	net.call("register_peer", 9, Vector3(0.0, 0.0, 0.0), 1.0)
	var spam_x := 0.0
	var rejected_cnt := 0
	var t_now := 1.0
	for _i in range(40):
		t_now += 0.01
		var res: Vector4 = net.call("validate_player_move", 9, Vector3(spam_x + 0.5, 0.0, 0.0), t_now, 7.4)
		if res.w > 0.5:
			rejected_cnt += 1
		else:
			spam_x = res.x
	if not _check(rejected_cnt >= 30 and spam_x < 5.5, "Speedhack por spam 100Hz debe rechazarse (rej=%d, x=%.2f)" % [rejected_cnt, spam_x]):
		return

	# Inyección NaN/Inf no debe aceptarse ni corromper last_pos
	var nan_res: Vector4 = net.call("validate_player_move", 2, Vector3(NAN, 5.0, 0.0), 10.3, 7.5)
	if not _check(nan_res.w > 0.5 and is_finite(nan_res.x) and absf(nan_res.x - 0.7) < 0.01, "Posición NaN debe rechazarse sin corromper last_pos"):
		return
	var inf_res: Vector4 = net.call("validate_player_move", 2, Vector3(INF, 5.0, 0.0), 10.4, 7.5)
	if not _check(inf_res.w > 0.5 and is_finite(inf_res.x), "Posición INF debe rechazarse"):
		return

	# Fly-hack vertical sostenido hacia arriba
	var fly_res: Vector4 = net.call("validate_player_move", 2, Vector3(0.7, 15.0, 0.0), 10.5, 7.5)
	if not _check(fly_res.w > 0.5 and absf(fly_res.y - 5.0) < 0.01, "Fly-hack vertical debe rechazarse"):
		return
	print("✓ Anti-speedhack (token bucket spam 100Hz), anti-teleport, anti-fly y guardia NaN/Inf OK")

	# 2. Propiedad de armas, cadencia, recarga con duración real y reserva por calibre
	net.call("register_weapon_spec_full", "core/m16_rifle", 0.09, 30, 1.8, 2.3, "5.56x45", 12, 180)
	net.call("register_weapon_spec_full", "core/m14_rifle", 0.18, 20, 2.2, 2.7, "7.62x51", 40, 120)
	net.call("clear_peer_weapons", 2)
	net.call("set_peer_weapon_ammo", 2, "core/m16_rifle", 2)
	net.call("set_peer_caliber_reserve", 2, "5.56x45", 5)

	# Intentar disparar arma que no posee (m14) -> rechazado
	if not _check(not bool(net.call("validate_fire_intent", 2, "core/m14_rifle", 20.0)), "Disparar arma no poseída debe rechazarse"):
		return
	if not _check(bool(net.call("validate_fire_intent", 2, "core/m16_rifle", 20.0)), "Disparo #1 válido debe aceptarse"):
		return
	if not _check(not bool(net.call("validate_fire_intent", 2, "core/m16_rifle", 20.02)), "Rapid-fire (20 ms) debe rechazarse"):
		return
	if not _check(bool(net.call("validate_fire_intent", 2, "core/m16_rifle", 20.12)), "Disparo #2 tras cooldown debe aceptarse"):
		return
	if not _check(not bool(net.call("validate_fire_intent", 2, "core/m16_rifle", 20.30)), "Disparo #3 con cargador vacío (0) debe rechazarse"):
		return

	# Completar recarga sin haberla iniciado -> rechazado
	var fake_rel: Vector2i = net.call("complete_peer_reload", 2, "core/m16_rifle", 20.35)
	if not _check(fake_rel.x < 0, "Recarga instantánea sin begin_peer_reload debe rechazarse"):
		return
	# Iniciar recarga en seco (0 balas -> 2.3 s)
	var dur: float = float(net.call("begin_peer_reload", 2, "core/m16_rifle", 21.0))
	if not _check(absf(dur - 2.3) < 0.05, "Duración de recarga en seco esperada 2.3s, actual=%.2f" % dur):
		return
	# Intentar completar antes de tiempo (0.5 s después) -> rechazado
	var early_rel: Vector2i = net.call("complete_peer_reload", 2, "core/m16_rifle", 21.5)
	if not _check(early_rel.x < 0, "Recarga prematura (0.5s < 2.3s) debe rechazarse"):
		return
	# Completar a tiempo (23.35 s) -> carga solo las 5 balas de reserva disponibles
	var ok_rel: Vector2i = net.call("complete_peer_reload", 2, "core/m16_rifle", 23.35)
	if not _check(ok_rel.x == 5 and ok_rel.y == 0, "Recarga válida esperada (5, 0), actual=%s" % str(ok_rel)):
		return
	# Intentar recargar de nuevo sin reserva -> rechazado
	var no_res: float = float(net.call("begin_peer_reload", 2, "core/m16_rifle", 24.0))
	if not _check(no_res < 0.0, "Recarga sin reserva debe rechazarse"):
		return
	if not _check(int(net.call("get_peer_violations", 2)) >= 5, "Contador de infracciones debe incrementarse"):
		return
	print("✓ Propiedad de armas, cadencia, recarga con duración y reserva por calibre OK")

	# 3. Lag compensation (interpolación + wrap de yaw más corto en ±PI + crouched)
	net.call("record_player_pose", 3, 100, Vector3(0.0, 0.0, 0.0), PI - 0.1, true, false)
	net.call("record_player_pose", 3, 110, Vector3(10.0, 0.0, 0.0), -PI + 0.1, false, false)
	var rw: Vector4 = net.call("rewind_player_pose", 3, 105, 115, Vector3.ZERO, 0.0)
	if not _check(absf(rw.x - 5.0) < 0.05 and absf(rw.w) > 3.0, "Lag compensation debe interpolar yaw por camino más corto en ±PI (actual=%s)" % str(rw)):
		return
	var rwf: Dictionary = net.call("rewind_player_pose_full", 3, 102, 115, Vector3.ZERO, 0.0, false, false)
	if not _check(bool(rwf.get("crouched", false)) and not bool(rwf.get("dead", true)), "rewind_player_pose_full debe preservar crouched/dead"):
		return
	print("✓ Lag compensation (shortest-angle yaw ±PI + crouched/dead) OK")

	# 4. Empaquetado/desempaquetado binario de snapshots (32 B/jugador + piso 1 HP vivo + flags estado)
	var fdata := PackedFloat32Array([1.0, 1.0, 0.0, 2.0, -0.5, 1.0])
	var pdata: Array[Dictionary] = [
		{
			"peer_id": 2, "pos": Vector3(12.5, 4.0, -8.25), "yaw": 1.1, "pitch": -0.2,
			"vel": Vector3(2.4, 0.0, -3.1), "posture": 2, "is_aiming": true, "is_firing": false,
			"is_reloading": false, "is_dead": false, "is_bleeding": true, "is_leg_slowed": true,
			"has_spawn_prot": false, "team_id": 1, "hp": 0.3, "armor": 50.0,
			"helmet": 25.0, "weapon_id": "core/m16_rifle",
		},
		{
			"peer_id": 3, "pos": Vector3(-20.0, 6.0, 14.0), "yaw": -0.8, "pitch": 0.1,
			"vel": Vector3.ZERO, "posture": 1, "is_aiming": false, "is_firing": true,
			"is_reloading": false, "is_dead": true, "is_bleeding": false, "is_leg_slowed": false,
			"has_spawn_prot": false, "team_id": 2, "hp": 0.0, "armor": 0.0,
			"helmet": 0.0, "weapon_id": "core/ak47_rifle",
		},
	]
	var bytes: PackedByteArray = net.call("pack_world_snapshot", 555, 241, 230, false, 0, fdata, pdata)
	if not _check(bytes.size() == 11 + 2 * 3 + 2 * 32, "Tamaño binario esperado=81 B, actual=%d B" % bytes.size()):
		return
	var snap: Dictionary = net.call("unpack_world_snapshot", bytes)
	var u_players: Array = snap.get("players", [])
	if not _check(int(snap["server_tick"]) == 555 and int(snap["tickets_alpha"]) == 241 and u_players.size() == 2, "Unpack snapshot inválido"):
		return
	var up0: Dictionary = u_players[0]
	var up1: Dictionary = u_players[1]
	if not _check(int(up0["peer_id"]) == 2 and float(up0["hp"]) == 1.0 and bool(up0["is_bleeding"]) and bool(up0["is_leg_slowed"]) and float(up1["hp"]) == 0.0,
		"HP mínimo vivo o flags de estado incorrectos: up0=%s up1=%s" % [str(up0), str(up1)]):
		return
	print("✓ Snapshots binarios (81 B, piso 1 HP vivo, bleeding/leg_slow flags) OK")

	# 5. BallisticsEngine.step_single_projectile NO debe acelerar proyectiles ajenos
	if not _check(ClassDB.class_exists("BallisticsEngine"), "BallisticsEngine debe existir en rust_core"):
		return
	var be := ClassDB.instantiate("BallisticsEngine") as Node
	root.add_child(be)
	var s0 := int(be.call("spawn_projectile", 2, Vector3.ZERO, Vector3.FORWARD, Vector3.ZERO, Vector4(400.0, 0.0, 0.0, 0.0), Vector3(30.0, 2.0, 0.2), Vector4(50.0, 200.0, 0.5, 500.0)))
	var s1 := int(be.call("spawn_projectile", 3, Vector3(10, 0, 0), Vector3.FORWARD, Vector3(10, 0, 0), Vector4(400.0, 0.0, 0.0, 0.0), Vector3(30.0, 2.0, 0.2), Vector4(50.0, 200.0, 0.5, 500.0)))
	var seg1: PackedVector3Array = be.call("step_single_projectile", s1, 0.02)
	var pos0: Vector3 = be.call("get_projectile_pos", s0)
	if not _check(seg1.size() == 2 and pos0.length() < 0.001 and absf(seg1[1].z + 8.0) < 0.1,
		"step_single_projectile solo debe mover slot 1 (pos0=%s, seg1=%s)" % [str(pos0), str(seg1)]):
		return
	be.queue_free()
	print("✓ step_single_projectile aislado (sin acelerar balas ajenas) OK")

	# 6. Selector de equipo Alfa / Bravo + normalización de URL Master Server
	var ts_scn := load("res://ui/team_select_overlay.gd") as GDScript
	var ts := ts_scn.new() as CanvasLayer
	root.add_child(ts)
	await process_frame
	ts.call("setup", "Sala Rust #1", "Frontera del Río", "Eduardo", 2, 1)
	var picked := ["", 0]
	ts.connect("team_selected", func(n: String, t: int) -> void:
		picked[0] = n
		picked[1] = t
	)
	ts.call("_select_team", 2)
	ts.call("_on_deploy_pressed")
	if not _check(picked[0] == "Eduardo" and picked[1] == 2, "TeamSelectOverlay debe emitir apodo y equipo Bravo (2)"):
		return
	var nm := root.get_node_or_null("NetworkManager")
	var norm_ip: String = str(nm.call("normalize_master_url", "54.12.34.56")) if nm != null else ""
	if not _check(norm_ip == "http://54.12.34.56:8787", "normalize_master_url falló: %s" % norm_ip):
		return
	print("✓ Selector de equipo + normalize_master_url OK")

	net.queue_free()
	await process_frame
	print("=== TODAS LAS PRUEBAS DE RED AUTORITATIVA PASARON ===")
	quit(0)
