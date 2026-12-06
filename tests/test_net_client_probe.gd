extends SceneTree
## Cliente real headless para probar conexión ENet contra `sector_match --server`:
##   Args: `-- --name=ClienteA --team=1 --port=8910`
## Verifica:
##   1. Conecta al servidor dedicado y recibe spawn propio + snapshot binario de Rust.
##   2. Recibe marcador sincronizado (`scores.size() >= 2`) y 2 nodos jugador.
##   3. Envía disparo con su arma oficial (M16 Alfa / AK-47 Bravo) y verifica intento de doble join ignorado.

func _initialize() -> void:
	await process_frame
	var cname := "Cliente"
	var team_id := 1
	var port := 8910
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--name="): cname = a.substr(7)
		elif a.begins_with("--team="): team_id = a.substr(7).to_int()
		elif a.begins_with("--port="): port = a.substr(7).to_int()

	var nm := root.get_node("NetworkManager")
	nm.set_player_name(cname)
	nm.preferred_team = team_id
	nm.select_server({
		"id": "probe",
		"name": "Sala Probe",
		"map_id": "caspian_frontier_1km",
		"map_name": "Frontera del Río",
		"map_path": "res://world/sector_forge/maps/caspian_frontier_1km.json",
		"address": "127.0.0.1",
		"port": port,
		"is_local_solo": false,
	})

	var sm_scn := load("res://scenes/sector_match.tscn") as PackedScene
	var sm := sm_scn.instantiate() as Node3D
	root.add_child(sm)

	var ok_two_players := false
	var ok_snapshot := false
	var ok_scores := false
	for _tick in range(220): # hasta ~11 segundos
		await create_timer(0.05).timeout
		if sm.players_root != null and sm.players_root.get_child_count() >= 2:
			ok_two_players = true
		if int(sm.get("_server_tick")) > 1 and is_instance_valid(sm.local_player):
			ok_snapshot = true
		if sm.match_mode != null and (sm.match_mode.get("scores") as Dictionary).size() >= 2:
			ok_scores = true
		if ok_two_players and ok_snapshot and ok_scores:
			break

	if not (ok_two_players and ok_snapshot and ok_scores):
		printerr("[%s] FAIL: two_players=%s snap=%s scores=%s players=%d" % [
			cname, str(ok_two_players), str(ok_snapshot), str(ok_scores),
			sm.players_root.get_child_count() if sm.players_root != null else -1
		])
		quit(1)
		return

	# Verificar que el doble RPC legacy está desactivado en clientes de sector_match
	var lp: CharacterBody3D = sm.local_player
	if lp.use_legacy_peer_sync:
		printerr("[%s] FAIL: use_legacy_peer_sync debe ser false" % cname)
		quit(1)
		return

	# Intentar doble join (el servidor debe ignorarlo y mantener exactamente 2 nodos jugador)
	sm._rpc_request_join.rpc_id(1, "HackerDup", team_id)
	var own_weapon := "core/ak47_rifle" if team_id == 2 else "core/m16_rifle"
	sm.call("send_fire_intent_to_server", own_weapon, lp.global_position + Vector3(0, 1.60, 0), Vector3.FORWARD, 0.0)
	await create_timer(0.35).timeout

	var final_cnt: int = int(sm.players_root.get_child_count())
	var my_pid: int = sm.multiplayer.get_unique_id()
	var own_nodes := 0
	for ch in sm.players_root.get_children():
		if ch.get_multiplayer_authority() == my_pid:
			own_nodes += 1
	if final_cnt > 2 or own_nodes != 1:
		printerr("[%s] FAIL: doble join creó nodos extra (players=%d own=%d)" % [cname, final_cnt, own_nodes])
		quit(1)
		return

	print("[%s] OK: conectado, 2 jugadores + marcador + snapshot Rust + anti-doble-join OK (tick=%d)" % [cname, int(sm.get("_server_tick"))])
	sm.queue_free()
	await process_frame
	quit(0)
