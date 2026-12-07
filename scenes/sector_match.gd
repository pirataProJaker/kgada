extends Node3D
## Escena jugable principal para mapas `SectorForge` (local `"prueba"`, cliente MP y `--server` dedicado).
##
## Modos de ejecución:
##   1. **Servidor Dedicado (`--headless -- --server`)**:
##      - Carga el mapa `SectorForge` sin visuales pesados, inicia `ENetMultiplayerPeer`,
##        ejecuta `AuthoritativeNetEngine` (Rust) + `BallisticsEngine` (Rust).
##      - Valida movimiento (token bucket anti-speedhack/fly/NaN + anti-noclip + piso),
##        propiedad de armas, cadencia, recarga con duración y reserva por calibre,
##        spread autoritativo en servidor, daño por caída, consumibles y estaciones `[E]`.
##      - Aplica *lag compensation* real sincronizando `PhysicsServer3D` y avanzando solo
##        el disparo recién creado (`fire_weapon_lag_comp`), y emite snapshots binarios a 20 Hz.
##   2. **Cliente Multijugador**:
##      - Conecta por ENet al servidor elegido, muestra `TeamSelectOverlay` con conteo real,
##        predice movimiento/trazadoras locales y sincroniza estado/HUD/marcador del servidor.
##   3. **Modo Solo (`"prueba"`)**:
##      - Muestra `TeamSelectOverlay` en cliente gráfico (omitido en `--headless` para tests)
##        y corre Conquista + `/dummy` + suministros localmente.

const DEFAULT_MAP_PATH := "res://world/sector_forge/maps/caspian_frontier_1km.json"
const PLAYER_SCENE := preload("res://player/player.tscn")
const PAUSE_MENU_SCENE := preload("res://ui/pause_menu.tscn")
const MATCH_MODE_SCRIPT := preload("res://world/sector_forge/sector_match_mode.gd")
const MATCH_HUD_SCRIPT := preload("res://ui/match_hud.gd")
const TEAM_SELECT_SCRIPT := preload("res://ui/team_select_overlay.gd")
const CONSUMABLE_CONFIG_SCRIPT := preload("res://content/consumable_config.gd")

const SNAPSHOT_HZ := 20.0
const CLIENT_INPUT_HZ := 20.0
const MATCH_META_HZ := 1.0
const HEARTBEAT_INTERVAL := 5.0
const MASTER_SECRET_ENV := "PLAY_SECTOR_X_MASTER_SECRET"
const MAX_SERVER_MOVE_SPEED := 7.4 # SPRINT_SPEED (6.8) + margen ligero por pendientes/escaleras
const MAX_EYE_ORIGIN_TOLERANCE := 1.85
const SUPPLY_INTERACT_MAX_DIST := 4.8
const VIOLATION_WARN_STEP := 25

var server_info: Dictionary = {}
var map: SectorForgeMap = null
var match_mode: Node = null
var match_hud: CanvasLayer = null
var team_overlay: CanvasLayer = null
var players_root: Node3D = null
var local_player: CharacterBody3D = null
var _lobby_camera: Camera3D = null

var _is_dedicated_server: bool = false
var _is_net_client: bool = false
var _is_headless: bool = false
var _auth_net: Node = null # AuthoritativeNetEngine (Rust)

var _server_tick: int = 0
var _snapshot_accum: float = 0.0
var _meta_accum: float = 0.0
var _client_send_accum: float = 0.0
var _heartbeat_accum: float = 0.0
var _dummy_next_id: int = 9001

# Datos de servidor dedicado (leídos desde `-- --server ...`)
var _srv_port: int = 8910
var _srv_name: String = "Servidor Dedicado"
var _srv_map_id: String = "caspian_frontier_1km"
var _srv_max_players: int = 32
var _srv_master_url: String = ""
var _srv_public_ip: String = ""
var _srv_master_secret: String = ""
var _hb_http: HTTPRequest = null

# Estado autoritativo por peer en servidor
var _peer_roster: Dictionary = {}        # peer_id -> {name, team_id}
var _peer_consumables: Dictionary = {}   # peer_id -> {item_id -> count}
var _peer_consumable_cd: Dictionary = {} # peer_id -> ready_time_sec (float)
var _peer_bloom: Dictionary = {}         # peer_id -> {deg: float, last_t: float, decay: float}
var _peer_fall: Dictionary = {}          # peer_id -> {last_y: float, last_t: float, peak_down: float}
var _peer_last_warn: Dictionary = {}     # peer_id -> last logged violation multiple
var _noclip_query: PhysicsRayQueryParameters3D = null

var _pending_team_select: bool = false


func _ready() -> void:
	add_to_group("sector_match")
	_is_headless = DisplayServer.get_name() == "headless"
	var cli := _parse_cli_args()
	_is_dedicated_server = bool(cli.get("is_server", false))

	if ClassDB.class_exists("AuthoritativeNetEngine"):
		_auth_net = ClassDB.instantiate("AuthoritativeNetEngine") as Node
		_auth_net.name = "AuthoritativeNetEngine"
		add_child(_auth_net)
		_register_all_weapon_specs()

	var nm := get_node_or_null("/root/NetworkManager")
	if _is_dedicated_server:
		_srv_port = clampi(int(cli.get("port", NetworkManager.PORT)), 1024, 65535)
		_srv_name = str(cli.get("name", "Play Sector X Dedicado")).strip_edges().substr(0, 48)
		_srv_map_id = _sanitize_map_id(str(cli.get("map", "caspian_frontier_1km")))
		_srv_max_players = clampi(int(cli.get("max_players", 32)), 1, 64)
		_srv_master_url = str(cli.get("master_url", "")).strip_edges()
		_srv_public_ip = str(cli.get("public_ip", OS.get_environment("PUBLIC_IP"))).strip_edges()
		var env_secret := OS.get_environment(MASTER_SECRET_ENV).strip_edges()
		_srv_master_secret = env_secret if not env_secret.is_empty() else str(cli.get("master_secret", "")).strip_edges()
		server_info = {
			"name": _srv_name,
			"map_id": _srv_map_id,
			"map_name": _srv_map_id,
			"map_path": "res://world/sector_forge/maps/%s.json" % _srv_map_id,
			"is_local_solo": false,
		}
		_noclip_query = PhysicsRayQueryParameters3D.new()
		_noclip_query.collide_with_areas = false
		_noclip_query.collide_with_bodies = true
		_noclip_query.collision_mask = 1
	elif nm != null and nm.has_method("get_active_server_info"):
		server_info = nm.call("get_active_server_info")
	else:
		server_info = {
			"name": "prueba",
			"map_name": "Frontera del Río (1 km²)",
			"map_path": DEFAULT_MAP_PATH,
			"is_local_solo": true,
		}

	if not _is_headless and not _is_dedicated_server:
		_setup_environment()

	var map_path := str(server_info.get("map_path", DEFAULT_MAP_PATH))
	map = SectorForgeBuilder.build_from_json(map_path)
	if map == null:
		push_error("[SectorMatch] No se pudo cargar el mapa: %s" % map_path)
		return
	add_child(map)

	players_root = Node3D.new()
	players_root.name = "Players"
	add_child(players_root)

	match_mode = MATCH_MODE_SCRIPT.new()
	match_mode.name = "MatchMode"
	add_child(match_mode)
	match_mode.call("configure_from_map", map)
	match_mode.connect("flag_captured", _on_flag_captured)
	match_mode.connect("round_ended", _on_round_ended)
	match_mode.connect("round_restarted", _on_round_restarted)

	if not _is_headless and not _is_dedicated_server:
		match_hud = MATCH_HUD_SCRIPT.new()
		match_hud.name = "MatchHud"
		add_child(match_hud)
		match_hud.call("setup", match_mode, str(server_info.get("name", "prueba")), str(server_info.get("map_name", map.blueprint.display_name)))

		var pause_menu := PAUSE_MENU_SCENE.instantiate()
		pause_menu.name = "PauseMenu"
		add_child(pause_menu)

	var bm := get_node_or_null("/root/BallisticsManager")
	if bm != null:
		bm.clear_all()
		bm.friendly_fire = false
		if _is_dedicated_server and not bm.hit_confirmed.is_connected(_on_server_hit_confirmed):
			bm.hit_confirmed.connect(_on_server_hit_confirmed)

	if _is_dedicated_server:
		_start_dedicated_server()
	elif bool(server_info.get("is_local_solo", true)):
		if _is_headless:
			_spawn_local_solo_player("Tú (Alfa)", 1)
		else:
			_open_team_selector()
	else:
		_is_net_client = true
		_start_net_client()


func _exit_tree() -> void:
	var bm := get_node_or_null("/root/BallisticsManager")
	if bm != null:
		bm.clear_all()
		if bm.hit_confirmed.is_connected(_on_server_hit_confirmed):
			bm.hit_confirmed.disconnect(_on_server_hit_confirmed)
	if multiplayer.connected_to_server.is_connected(_on_client_connected):
		multiplayer.connected_to_server.disconnect(_on_client_connected)
	if multiplayer.connection_failed.is_connected(_on_client_conn_failed):
		multiplayer.connection_failed.disconnect(_on_client_conn_failed)
	if multiplayer.peer_connected.is_connected(_on_server_peer_connected):
		multiplayer.peer_connected.disconnect(_on_server_peer_connected)
	if multiplayer.peer_disconnected.is_connected(_on_server_peer_disconnected):
		multiplayer.peer_disconnected.disconnect(_on_server_peer_disconnected)
	var nm := get_node_or_null("/root/NetworkManager")
	if nm != null and nm.has_method("disconnect_session"):
		nm.call("disconnect_session")


func _physics_process(delta: float) -> void:
	_server_tick += 1

	if _is_dedicated_server:
		if match_mode != null and players_root != null:
			match_mode.call("tick_match", delta, players_root.get_children())
		_record_all_poses_for_lag_comp()
		_snapshot_accum += delta
		if _snapshot_accum >= 1.0 / SNAPSHOT_HZ:
			_snapshot_accum = 0.0
			_broadcast_world_snapshot()
		_meta_accum += delta
		if _meta_accum >= 1.0 / MATCH_META_HZ:
			_meta_accum = 0.0
			_broadcast_match_meta()
		if not _srv_master_url.is_empty():
			_heartbeat_accum += delta
			if _heartbeat_accum >= HEARTBEAT_INTERVAL:
				_heartbeat_accum = 0.0
				_send_master_heartbeat()
		return

	if _is_net_client:
		if match_mode != null:
			if bool(match_mode.get("is_round_over")):
				var rt := float(match_mode.get("restart_timer"))
				match_mode.set("restart_timer", maxf(rt - delta, 0.0))
			else:
				match_mode.set("round_elapsed", float(match_mode.get("round_elapsed")) + delta)
		if is_instance_valid(local_player) and multiplayer.has_multiplayer_peer():
			_client_send_accum += delta
			if _client_send_accum >= 1.0 / CLIENT_INPUT_HZ:
				_client_send_accum = 0.0
				var st: Dictionary = local_player.get_network_state()
				var flags := (1 if bool(st["is_aiming"]) else 0) | (2 if bool(st["is_firing"]) else 0) | (4 if bool(st["is_reloading"]) else 0) | (8 if bool(st["is_dead"]) else 0)
				_rpc_submit_client_state.rpc_id(
					1,
					st["pos"], float(st["yaw"]), float(st["pitch"]),
					st["vel"], int(st["posture"]), str(st["weapon_id"]), flags,
					int(Time.get_ticks_msec())
				)
		return

	# Modo solo local ("prueba")
	if match_mode != null and players_root != null:
		match_mode.call("tick_match", delta, players_root.get_children())


# =============================================================================
# CLI & Registro de Armas en Rust
# =============================================================================

func _parse_cli_args() -> Dictionary:
	var out := {"is_server": false}
	var all_args: PackedStringArray = OS.get_cmdline_user_args()
	if all_args.is_empty():
		all_args = OS.get_cmdline_args()
	for a in all_args:
		if a == "--server":
			out["is_server"] = true
		elif a.begins_with("--port="):
			out["port"] = a.substr(7).to_int()
		elif a.begins_with("--name="):
			out["name"] = a.substr(7)
		elif a.begins_with("--map="):
			out["map"] = a.substr(6)
		elif a.begins_with("--max-players="):
			out["max_players"] = a.substr(14).to_int()
		elif a.begins_with("--master-url="):
			out["master_url"] = a.substr(13)
		elif a.begins_with("--public-ip="):
			out["public_ip"] = a.substr(12)
		elif a.begins_with("--master-secret="):
			out["master_secret"] = a.substr(16)
	return out


static func _sanitize_map_id(raw: String) -> String:
	var clean := raw.strip_edges()
	if clean.is_empty() or clean.length() > 64:
		return "caspian_frontier_1km"
	var rx := RegEx.new()
	rx.compile("^[A-Za-z0-9_-]+$")
	if rx.search(clean) == null:
		return "caspian_frontier_1km"
	return clean


func _register_all_weapon_specs() -> void:
	if _auth_net == null:
		return
	var reg := get_node_or_null("/root/ObjectRegistry")
	if reg == null:
		return
	for def in reg.get_all():
		if def is WeaponConfig:
			var w := def as WeaponConfig
			var start_res := mini(w.clip_size * w.starting_reserve_mags, w.max_reserve_ammo)
			if _auth_net.has_method("register_weapon_spec_full"):
				_auth_net.call(
					"register_weapon_spec_full",
					w.id,
					w.fire_cooldown,
					w.clip_size,
					w.reload_duration,
					w.reload_empty_duration,
					w.ammo_caliber,
					start_res,
					w.max_reserve_ammo
				)
			else:
				_auth_net.call("register_weapon_spec", w.id, w.fire_cooldown, w.clip_size)


func _grant_server_starting_loadout(peer_id: int, team_id: int) -> void:
	if _auth_net != null:
		_auth_net.call("clear_peer_weapons", peer_id)
		var primary_id := "core/ak47_rifle" if team_id == 2 else "core/m16_rifle"
		_auth_net.call("grant_peer_weapon", peer_id, primary_id)
		_auth_net.call("grant_peer_weapon", peer_id, "core/m9_pistol")
	_reset_server_consumables(peer_id)


func _reset_server_consumables(peer_id: int) -> void:
	_peer_consumables[peer_id] = {
		"core/bandage": 3,
		"core/medkit": 1,
		"core/armor_plate": 1,
		"core/helmet_item": 1,
		"core/ammo_box": 1,
	}
	_peer_consumable_cd[peer_id] = 0.0


func _get_team_counts() -> Vector2i:
	var a := 0
	var b := 0
	for raw_info in _peer_roster.values():
		var info: Dictionary = raw_info
		if int(info.get("team_id", 1)) == 2:
			b += 1
		else:
			a += 1
	return Vector2i(a, b)


func _check_violation_log(peer_id: int, reason: String) -> void:
	if _auth_net == null or not _auth_net.has_method("get_peer_violations"):
		return
	var vcount := int(_auth_net.call("get_peer_violations", peer_id))
	var prev := int(_peer_last_warn.get(peer_id, 0))
	if vcount >= prev + VIOLATION_WARN_STEP:
		_peer_last_warn[peer_id] = vcount
		push_warning("[SectorMatch ANTI-CHEAT] Peer %d acumula %d infracciones (%s)." % [peer_id, vcount, reason])


# =============================================================================
# Servidor Dedicado Autoritativo (--server)
# =============================================================================

func _start_dedicated_server() -> void:
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_server(_srv_port, _srv_max_players)
	if err != OK:
		push_error("[SectorMatch SERVER] Error al abrir puerto %d: %s" % [_srv_port, str(err)])
		get_tree().quit(1)
		return
	multiplayer.multiplayer_peer = peer
	multiplayer.peer_connected.connect(_on_server_peer_connected)
	multiplayer.peer_disconnected.connect(_on_server_peer_disconnected)

	if not _srv_master_url.is_empty():
		_hb_http = HTTPRequest.new()
		_hb_http.name = "MasterHeartbeatHTTP"
		_hb_http.timeout = 4.0
		add_child(_hb_http)
		_send_master_heartbeat()

	print("[SectorMatch SERVER] '%s' escuchando ENet en puerto %d (mapa=%s, max=%d, public_ip=%s, auth_token=%s, RustAuth=%s)" % [
		_srv_name,
		_srv_port,
		_srv_map_id,
		_srv_max_players,
		_srv_public_ip if not _srv_public_ip.is_empty() else "auto",
		"si" if not _srv_master_secret.is_empty() else "no(local)",
		str(_auth_net != null)
	])


func _send_master_heartbeat() -> void:
	if _hb_http == null or _srv_master_url.is_empty():
		return
	if _hb_http.get_http_client_status() != HTTPClient.STATUS_DISCONNECTED:
		return
	var payload: Dictionary = {
		"id": "dedicated_%d" % _srv_port,
		"name": _srv_name,
		"map_id": _srv_map_id,
		"map_name": map.blueprint.display_name if (map != null and map.blueprint != null) else _srv_map_id,
		"map_path": "res://world/sector_forge/maps/%s.json" % _srv_map_id,
		"mode": "Conquista",
		"players": _peer_roster.size(),
		"max_players": _srv_max_players,
		"port": _srv_port,
	}
	if not _srv_public_ip.is_empty():
		payload["address"] = _srv_public_ip
	var body := JSON.stringify(payload)
	var headers := PackedStringArray(["Content-Type: application/json"])
	if not _srv_master_secret.is_empty():
		headers.append("X-Master-Secret: %s" % _srv_master_secret)
	_hb_http.request(_srv_master_url.rstrip("/") + "/api/servers/heartbeat", headers, HTTPClient.METHOD_POST, body)


func _on_server_peer_connected(peer_id: int) -> void:
	print("[SectorMatch SERVER] Peer %d conectado (esperando selección de equipo)." % peer_id)
	# Enviar jugadores ya desplegados al recién llegado
	for existing_id in _peer_roster.keys():
		var info: Dictionary = _peer_roster[existing_id]
		var pn := players_root.get_node_or_null(str(existing_id)) as CharacterBody3D
		if pn != null:
			_rpc_spawn_peer_player.rpc_id(peer_id, int(existing_id), str(info["name"]), int(info["team_id"]), pn.global_position, pn.rotation.y)
	# Enviar conteo actual de equipos + marcador/reloj para TeamSelectOverlay
	_send_match_meta_to(peer_id)


func _on_server_peer_disconnected(peer_id: int) -> void:
	print("[SectorMatch SERVER] Peer %d desconectado." % peer_id)
	_peer_roster.erase(peer_id)
	_peer_consumables.erase(peer_id)
	_peer_consumable_cd.erase(peer_id)
	_peer_bloom.erase(peer_id)
	_peer_fall.erase(peer_id)
	_peer_last_warn.erase(peer_id)
	if _auth_net != null:
		_auth_net.call("unregister_peer", peer_id)
	if match_mode != null:
		match_mode.call("unregister_player", peer_id)
	var p := players_root.get_node_or_null(str(peer_id))
	if p != null:
		p.queue_free()
	_rpc_despawn_peer_player.rpc(peer_id)
	_broadcast_match_meta()


@rpc("any_peer", "call_remote", "reliable")
func _rpc_request_join(p_name: String, team_id: int) -> void:
	if not multiplayer.is_server():
		return
	var sender_id := multiplayer.get_remote_sender_id()
	# Evitar exploit de doble join (nodo duplicado, curación gratis y teleport al HQ)
	if _peer_roster.has(sender_id) or players_root.get_node_or_null(str(sender_id)) != null:
		return
	if _peer_roster.size() >= _srv_max_players:
		return

	var clean_name := p_name.strip_edges().substr(0, 20)
	if clean_name.is_empty():
		clean_name = "Soldado_%d" % sender_id
	var tid := 2 if team_id == 2 else 1
	var sp: Vector3 = match_mode.call("pick_spawn_position", tid)
	var look_dir := Vector3(0.0, sp.y, 0.0) - sp
	var yaw := atan2(-look_dir.x, -look_dir.z) if look_dir.length_squared() > 1.0 else 0.0
	var now_sec := Time.get_ticks_msec() / 1000.0

	_peer_roster[sender_id] = {"name": clean_name, "team_id": tid}
	match_mode.call("register_player", sender_id, clean_name, tid)
	if _auth_net != null:
		_auth_net.call("register_peer", sender_id, sp, now_sec)
	_grant_server_starting_loadout(sender_id, tid)
	_peer_bloom[sender_id] = {"deg": 0.0, "last_t": now_sec, "decay": 6.0}
	_peer_fall[sender_id] = {"last_y": sp.y, "last_t": now_sec, "peak_down": 0.0}

	_spawn_network_player_node(sender_id, clean_name, tid, sp, yaw)
	_rpc_spawn_peer_player.rpc(sender_id, clean_name, tid, sp, yaw)
	_broadcast_match_meta()
	print("[SectorMatch SERVER] Peer %d (%s) desplegado en equipo %d en %s" % [sender_id, clean_name, tid, str(sp)])


@rpc("any_peer", "call_remote", "unreliable_ordered")
func _rpc_submit_client_state(
	pos: Vector3,
	yaw: float,
	pitch: float,
	vel: Vector3,
	posture: int,
	weapon_id: String,
	flags: int,
	_client_ms: int
) -> void:
	if not multiplayer.is_server():
		return
	var sender_id := multiplayer.get_remote_sender_id()
	var p := players_root.get_node_or_null(str(sender_id)) as CharacterBody3D
	if p == null or p.is_dead():
		return

	# Rechazar NaN / Inf antes de tocar física o estado autoritativo
	if not pos.is_finite() or not vel.is_finite() or not is_finite(yaw) or not is_finite(pitch):
		_rpc_correct_position.rpc_id(sender_id, p.global_position)
		return

	var prev_pos := p.global_position
	var now_sec := Time.get_ticks_msec() / 1000.0
	var final_pos := pos
	var rejected := false

	# Límite de piso del terreno (bloquea volar bajo el mapa)
	if map != null:
		var floor_y := map.get_height_at(pos.x, pos.z)
		if pos.y < floor_y - 2.5 or absf(pos.x) > 1200.0 or absf(pos.z) > 1200.0 or pos.y > 420.0:
			final_pos = prev_pos
			rejected = true

	if not rejected and _auth_net != null:
		var vres: Vector4 = _auth_net.call("validate_player_move", sender_id, pos, now_sec, MAX_SERVER_MOVE_SPEED)
		if vres.w > 0.5:
			final_pos = Vector3(vres.x, vres.y, vres.z)
			rejected = true
			_check_violation_log(sender_id, "move_speed")

	# Validación ligera anti-noclip (raycast a altura de pecho contra geometría estática)
	if not rejected and _is_move_blocked_by_wall(p, prev_pos, final_pos):
		final_pos = prev_pos
		rejected = true
		if _auth_net != null:
			_auth_net.call("reset_peer_position", sender_id, prev_pos, now_sec)

	if rejected:
		_rpc_correct_position.rpc_id(sender_id, final_pos)
	else:
		_update_server_fall_damage(sender_id, p, final_pos, vel, now_sec)
		if p.is_dead():
			return

	var safe_wid := weapon_id
	if not safe_wid.is_empty() and _auth_net != null:
		if not bool(_auth_net.call("peer_owns_weapon", sender_id, safe_wid)):
			safe_wid = ""

	var clamped_vel := Vector3(clampf(vel.x, -12.0, 12.0), clampf(vel.y, -40.0, 15.0), clampf(vel.z, -12.0, 12.0))
	var tid: int = p.stats.team_id if p.stats != null else 1
	p.apply_network_state({
		"pos": final_pos,
		"yaw": wrapf(yaw, -PI, PI),
		"pitch": clampf(pitch, -1.45, 1.45),
		"vel": clamped_vel,
		"posture": clampi(posture, 0, 3),
		"weapon_id": safe_wid,
		"is_aiming": (flags & 1) != 0,
		"is_firing": (flags & 2) != 0,
		"is_reloading": (flags & 4) != 0,
		"is_dead": false,
		"team_id": tid,
	}, true)


func _is_move_blocked_by_wall(player: CharacterBody3D, from_pos: Vector3, to_pos: Vector3) -> bool:
	if _noclip_query == null:
		return false
	var hdist := Vector2(to_pos.x - from_pos.x, to_pos.z - from_pos.z).length()
	if hdist <= 0.35:
		return false
	var w3d := get_world_3d()
	if w3d == null:
		return false
	var space := w3d.direct_space_state
	if space == null:
		return false
	var chest_offset := Vector3(0.0, 0.78 if player.is_crouching() else 1.18, 0.0)
	_noclip_query.from = from_pos + chest_offset
	_noclip_query.to = to_pos + chest_offset
	var excl: Array[RID] = [player.get_rid()]
	for ch in players_root.get_children():
		if ch is CollisionObject3D and ch != player:
			excl.append((ch as CollisionObject3D).get_rid())
	_noclip_query.exclude = excl
	var hit := space.intersect_ray(_noclip_query)
	if hit.is_empty():
		return false
	var hit_n: Vector3 = hit.get("normal", Vector3.UP)
	# Solo bloquear contra paredes verticales (no rampas ni terreno inclinado)
	return absf(hit_n.y) < 0.45


func _update_server_fall_damage(peer_id: int, p: CharacterBody3D, pos: Vector3, vel: Vector3, now_sec: float) -> void:
	if p.stats == null or p.stats.is_dead:
		return
	var fs: Dictionary = _peer_fall.get(peer_id, {"last_y": pos.y, "last_t": now_sec, "peak_down": 0.0})
	var dt := now_sec - float(fs["last_t"])
	if dt <= 0.004:
		return
	var dy := pos.y - float(fs["last_y"])
	var observed_vy := dy / minf(dt, 0.25)
	var peak := float(fs["peak_down"])
	if observed_vy < -1.2:
		peak = maxf(peak, -observed_vy)
	elif peak > 12.5 and (vel.y >= -1.0 or observed_vy >= -0.6):
		var bm := get_node_or_null("/root/BallisticsManager")
		var dmg := 0.0
		if bm != null and bm.has_method("compute_fall_damage"):
			dmg = float(bm.compute_fall_damage(peak))
		if dmg >= 1.0:
			p.stats.take_damage(dmg, 0, "fall", PlayerStats.HitZone.LEG)
			if dmg >= 18.0 and not p.stats.is_dead:
				p.stats.leg_slow_timer = maxf(p.stats.leg_slow_timer, 1.4)
		peak = 0.0
	elif observed_vy >= -0.2:
		peak = 0.0
	fs["last_y"] = pos.y
	fs["last_t"] = now_sec
	fs["peak_down"] = peak
	_peer_fall[peer_id] = fs


func _compute_server_spread_deg(peer_id: int, shooter: CharacterBody3D, weapon: WeaponConfig, now_sec: float) -> float:
	var bm := get_node_or_null("/root/BallisticsManager")
	var bstate: Dictionary = _peer_bloom.get(peer_id, {"deg": 0.0, "last_t": now_sec, "decay": weapon.bloom_decay_per_sec})
	var dt := maxf(now_sec - float(bstate["last_t"]), 0.0)
	var bloom := float(bstate["deg"])
	if bm != null and bm.has_method("step_bloom"):
		bloom = float(bm.step_bloom(bloom, weapon.bloom_decay_per_sec, dt))
	else:
		bloom = maxf(bloom - weapon.bloom_decay_per_sec * dt, 0.0)

	var is_aiming := bool(shooter._remote_state.get("is_aiming", false)) if shooter._has_remote_state else false
	var rvel: Vector3 = shooter._remote_state.get("vel", Vector3.ZERO) if shooter._has_remote_state else Vector3.ZERO
	var move_ratio := Vector2(rvel.x, rvel.z).length() / 4.2
	var spread := weapon.ads_spread_deg if is_aiming else weapon.hip_spread_deg
	if bm != null and bm.has_method("compute_spread_deg"):
		spread = float(bm.compute_spread_deg(weapon, is_aiming, move_ratio, bloom))
	if shooter.is_crouching():
		spread *= 0.68

	bstate["deg"] = minf(bloom + weapon.bloom_per_shot_deg, weapon.bloom_max_deg)
	bstate["last_t"] = now_sec
	bstate["decay"] = weapon.bloom_decay_per_sec
	_peer_bloom[peer_id] = bstate
	return maxf(spread, 0.02)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_submit_fire_intent(weapon_id: String, origin: Vector3, dir: Vector3, _client_spread_deg: float, approx_client_tick: int) -> void:
	if not multiplayer.is_server():
		return
	var sender_id := multiplayer.get_remote_sender_id()
	var shooter := players_root.get_node_or_null(str(sender_id)) as CharacterBody3D
	if shooter == null or shooter.is_dead():
		return
	if not origin.is_finite() or not dir.is_finite() or dir.length_squared() < 0.0001:
		return

	# Validar distancia anti-teleport de bala desde el ojo real del jugador en el servidor
	var eye_y := 1.02 if shooter.is_crouching() else 1.60
	var expected_eye := shooter.global_position + Vector3(0.0, eye_y, 0.0)
	if origin.distance_to(expected_eye) > MAX_EYE_ORIGIN_TOLERANCE:
		return

	var reg := get_node_or_null("/root/ObjectRegistry")
	var wdef: ObjectDefinition = reg.get_by_id(weapon_id) if reg != null else null
	if not (wdef is WeaponConfig):
		return
	var weapon := wdef as WeaponConfig

	var now_sec := Time.get_ticks_msec() / 1000.0
	if _auth_net != null:
		var ok: bool = bool(_auth_net.call("validate_fire_intent", sender_id, weapon.id, now_sec))
		if not ok:
			_check_violation_log(sender_id, "fire_intent")
			if bool(_auth_net.call("peer_owns_weapon", sender_id, weapon.id)):
				var cur_clip := int(_auth_net.call("get_peer_weapon_ammo", sender_id, weapon.id))
				var cur_res := int(_auth_net.call("get_peer_caliber_reserve", sender_id, weapon.ammo_caliber))
				_rpc_sync_ammo.rpc_id(sender_id, weapon.id, cur_clip, weapon.ammo_caliber, cur_res)
			return

	if shooter.stats != null and shooter.stats.has_spawn_protection():
		shooter.stats.cancel_spawn_protection()

	# Lag compensation real: retroceder pose + sincronizar PhysicsServer3D (Area3D en Jolt)
	var saved_poses: Array[Dictionary] = []
	if _auth_net != null:
		for child in players_root.get_children():
			if child == shooter or not (child is CharacterBody3D):
				continue
			var victim := child as CharacterBody3D
			if victim.is_dead():
				continue
			var vpid := victim.get_multiplayer_authority()
			var was_crouched: bool = victim.is_crouching()
			saved_poses.append({
				"node": victim,
				"pos": victim.global_position,
				"yaw": victim.rotation.y,
				"crouched": was_crouched,
			})
			var rwd: Dictionary = _auth_net.call(
				"rewind_player_pose_full",
				vpid,
				approx_client_tick,
				_server_tick,
				victim.global_position,
				victim.rotation.y,
				was_crouched,
				false
			)
			if bool(rwd.get("dead", false)):
				continue
			victim.global_position = rwd.get("pos", victim.global_position) as Vector3
			victim.rotation.y = float(rwd.get("yaw", victim.rotation.y))
			if victim.hitboxes != null:
				victim.hitboxes.set_crouched(bool(rwd.get("crouched", was_crouched)))
			victim.force_sync_hitboxes_to_physics()

	var fwd := dir.normalized()
	var auth_spread := _compute_server_spread_deg(sender_id, shooter, weapon, now_sec)
	var bm := get_node_or_null("/root/BallisticsManager")
	if bm != null:
		# Avanza ÚNICAMENTE los proyectiles de este disparo (sin acelerar balas ajenas)
		bm.fire_weapon_lag_comp(weapon, origin, fwd, auth_spread, sender_id, origin, shooter.get_rid(), shooter.get_team_id(), 0.016)

	for sp_entry in saved_poses:
		var vn: CharacterBody3D = sp_entry["node"]
		if is_instance_valid(vn):
			vn.global_position = sp_entry["pos"] as Vector3
			vn.rotation.y = float(sp_entry["yaw"])
			if vn.hitboxes != null:
				vn.hitboxes.set_crouched(bool(sp_entry["crouched"]))
			vn.force_sync_hitboxes_to_physics()

	# Replicar trazadora visual a los otros clientes
	for pid in _peer_roster.keys():
		if int(pid) != sender_id:
			_rpc_spawn_remote_tracer.rpc_id(int(pid), sender_id, weapon.id, origin, fwd)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_begin_reload(weapon_id: String) -> void:
	if not multiplayer.is_server() or _auth_net == null:
		return
	var sender_id := multiplayer.get_remote_sender_id()
	var p := players_root.get_node_or_null(str(sender_id)) as CharacterBody3D
	if p == null or p.is_dead():
		return
	var now_sec := Time.get_ticks_msec() / 1000.0
	var dur := float(_auth_net.call("begin_peer_reload", sender_id, weapon_id, now_sec))
	if dur < 0.0:
		_check_violation_log(sender_id, "begin_reload")


@rpc("any_peer", "call_remote", "reliable")
func _rpc_cancel_reload() -> void:
	if not multiplayer.is_server() or _auth_net == null:
		return
	_auth_net.call("cancel_peer_reload", multiplayer.get_remote_sender_id())


@rpc("any_peer", "call_remote", "reliable")
func _rpc_complete_reload(weapon_id: String) -> void:
	if not multiplayer.is_server() or _auth_net == null:
		return
	var sender_id := multiplayer.get_remote_sender_id()
	var p := players_root.get_node_or_null(str(sender_id)) as CharacterBody3D
	if p == null or p.is_dead():
		return
	var reg := get_node_or_null("/root/ObjectRegistry")
	var wdef: ObjectDefinition = reg.get_by_id(weapon_id) if reg != null else null
	if not (wdef is WeaponConfig):
		return
	var w := wdef as WeaponConfig
	var now_sec := Time.get_ticks_msec() / 1000.0
	var res: Vector2i = _auth_net.call("complete_peer_reload", sender_id, weapon_id, now_sec)
	if res.x >= 0:
		_rpc_sync_ammo.rpc_id(sender_id, weapon_id, res.x, w.ammo_caliber, res.y)
	else:
		_check_violation_log(sender_id, "early_or_fake_reload")
		if bool(_auth_net.call("peer_owns_weapon", sender_id, weapon_id)):
			var clip := int(_auth_net.call("get_peer_weapon_ammo", sender_id, weapon_id))
			var reserve := int(_auth_net.call("get_peer_caliber_reserve", sender_id, w.ammo_caliber))
			_rpc_sync_ammo.rpc_id(sender_id, weapon_id, clip, w.ammo_caliber, reserve)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_request_use_consumable(item_id: String) -> void:
	if not multiplayer.is_server():
		return
	var sender_id := multiplayer.get_remote_sender_id()
	var p := players_root.get_node_or_null(str(sender_id)) as CharacterBody3D
	if p == null or p.stats == null or p.stats.is_dead:
		_rpc_consumable_result.rpc_id(sender_id, false, item_id, "", "Estás caído", {}, 0.2)
		return
	var now_sec := Time.get_ticks_msec() / 1000.0
	var cd_ready := float(_peer_consumable_cd.get(sender_id, 0.0))
	if now_sec + 0.02 < cd_ready:
		_rpc_consumable_result.rpc_id(sender_id, false, item_id, "", "Espera %.1f s" % (cd_ready - now_sec), {}, cd_ready - now_sec)
		return

	var bag: Dictionary = _peer_consumables.get(sender_id, {})
	var have := int(bag.get(item_id, 0))
	if have <= 0:
		_rpc_consumable_result.rpc_id(sender_id, false, item_id, "", "Sin existencias", {}, 0.2)
		return

	var reg := get_node_or_null("/root/ObjectRegistry")
	var def: ObjectDefinition = reg.get_by_id(item_id) if reg != null else null
	if def == null or not (def is CONSUMABLE_CONFIG_SCRIPT):
		_rpc_consumable_result.rpc_id(sender_id, false, item_id, "", "No es un consumible", {}, 0.2)
		return

	var ctype := str(def.get("consumable_type"))
	var dname := str(def.get("display_name"))
	var parts: Array[String] = []
	var ammo_updates: Dictionary = {}
	var applied := false

	var p_stats: PlayerStats = p.get_node_or_null("PlayerStats") as PlayerStats
	if p_stats == null:
		return
	match ctype:
		"heal":
			var heal_amt: float = float(def.get("heal_amount"))
			var stop_b: bool = bool(def.get("stops_bleeding"))
			var clear_leg: bool = bool(def.get("clears_leg_slow"))
			var needs_hp: bool = p_stats.health < p_stats.max_health - 0.05
			var needs_bleed: bool = stop_b and p_stats.is_bleeding()
			var needs_leg: bool = clear_leg and p_stats.is_leg_slowed()
			if not (needs_hp or needs_bleed or needs_leg):
				_rpc_consumable_result.rpc_id(sender_id, false, item_id, dname, "Salud al máximo", {}, 0.2)
				return
			var before_hp: float = p_stats.health
			if heal_amt > 0.0:
				p_stats.heal(heal_amt)
			var gained: float = p_stats.health - before_hp
			if gained >= 0.5:
				parts.append("+%d HP" % int(round(gained)))
			if needs_bleed:
				p_stats.stop_bleeding()
				parts.append("Sangrado detenido")
			if needs_leg:
				p_stats.leg_slow_timer = 0.0
				parts.append("Pierna recuperada")
			applied = true
		"armor":
			var amt: float = float(def.get("armor_amount"))
			if p_stats.armor >= PlayerStats.MAX_ARMOR - 0.05:
				_rpc_consumable_result.rpc_id(sender_id, false, item_id, dname, "Chaleco al máximo", {}, 0.2)
				return
			var before_a: float = p_stats.armor
			p_stats.equip_armor(minf(before_a + amt, PlayerStats.MAX_ARMOR))
			parts.append("+%d ARM" % int(round(p_stats.armor - before_a)))
			applied = true
		"helmet":
			var amt: float = float(def.get("helmet_amount"))
			if p_stats.helmet >= PlayerStats.MAX_HELMET - 0.05:
				_rpc_consumable_result.rpc_id(sender_id, false, item_id, dname, "Casco al máximo", {}, 0.2)
				return
			var before_h: float = p_stats.helmet
			p_stats.equip_helmet(minf(before_h + amt, PlayerStats.MAX_HELMET))
			parts.append("+%d CAS" % int(round(p_stats.helmet - before_h)))
			applied = true
		"ammo":
			if _auth_net == null:
				return
			var mags := maxi(1, int(def.get("ammo_mags")))
			var total_added := _server_add_loadout_ammo(sender_id, p.get_team_id(), mags, ammo_updates)
			if total_added <= 0:
				_rpc_consumable_result.rpc_id(sender_id, false, item_id, dname, "Munición al máximo", {}, 0.2)
				return
			parts.append("+%d balas" % total_added)
			applied = true

	if not applied:
		_rpc_consumable_result.rpc_id(sender_id, false, item_id, dname, "Sin efecto", {}, 0.2)
		return

	bag[item_id] = have - 1
	_peer_consumables[sender_id] = bag
	var cd := maxf(float(def.get("use_cooldown")), 0.15)
	_peer_consumable_cd[sender_id] = now_sec + cd
	_rpc_consumable_result.rpc_id(sender_id, true, item_id, dname, " · ".join(parts), ammo_updates, cd)


@rpc("any_peer", "call_remote", "reliable")
func _rpc_request_supply_station(station_pos: Vector3) -> void:
	if not multiplayer.is_server() or not station_pos.is_finite():
		return
	var sender_id := multiplayer.get_remote_sender_id()
	var p := players_root.get_node_or_null(str(sender_id)) as CharacterBody3D
	if p == null or p.stats == null or p.stats.is_dead:
		return

	var station: SupplyPickupTrigger = null
	var best_d := 2.5
	for node in get_tree().get_nodes_in_group("supply_stations"):
		if node is SupplyPickupTrigger:
			var st := node as SupplyPickupTrigger
			var d := st.global_position.distance_to(station_pos)
			if d < best_d:
				best_d = d
				station = st
	if station == null:
		return
	if p.global_position.distance_to(station.global_position) > SUPPLY_INTERACT_MAX_DIST:
		return
	if not station.is_ready():
		_rpc_supply_result.rpc_id(sender_id, false, station.global_position, station.get_cooldown_left(), "En enfriamiento", {}, 0)
		return

	var parts: Array[String] = []
	var did_anything := false
	var s_stats: PlayerStats = p.get_node_or_null("PlayerStats") as PlayerStats
	if s_stats == null:
		return
	if s_stats.health < s_stats.max_health - 0.5 or s_stats.is_bleeding() or s_stats.is_leg_slowed():
		var before_hp: float = s_stats.health
		s_stats.heal(45.0)
		s_stats.stop_bleeding()
		s_stats.leg_slow_timer = 0.0
		var diff: int = int(round(s_stats.health - before_hp))
		parts.append("+%d HP" % diff if diff > 0 else "Curado")
		did_anything = true
	if s_stats.armor < PlayerStats.MAX_ARMOR - 0.5:
		var before_a: float = s_stats.armor
		s_stats.equip_armor(minf(before_a + 50.0, PlayerStats.MAX_ARMOR))
		parts.append("+%d ARM" % int(round(s_stats.armor - before_a)))
		did_anything = true
	if s_stats.helmet < PlayerStats.MAX_HELMET - 0.5:
		var before_h: float = s_stats.helmet
		s_stats.equip_helmet(PlayerStats.MAX_HELMET)
		parts.append("+%d CAS" % int(round(s_stats.helmet - before_h)))
		did_anything = true

	var ammo_updates: Dictionary = {}
	var added_ammo := _server_add_loadout_ammo(sender_id, p.get_team_id(), 3, ammo_updates)
	if added_ammo > 0:
		parts.append("+%d balas" % added_ammo)
		did_anything = true

	var added_bandages := 0
	var bag: Dictionary = _peer_consumables.get(sender_id, {})
	var cur_b := int(bag.get("core/bandage", 0))
	if cur_b < 3:
		bag["core/bandage"] = cur_b + 1
		_peer_consumables[sender_id] = bag
		added_bandages = 1
		parts.append("+1 Vendaje")
		did_anything = true

	if not did_anything:
		_rpc_supply_result.rpc_id(sender_id, false, station.global_position, 0.0, "Ya tienes salud, blindaje y munición al máximo.", {}, 0)
		return

	station._cooldown_left = station.cooldown_seconds
	_rpc_supply_result.rpc_id(sender_id, true, station.global_position, station.cooldown_seconds, " · ".join(parts), ammo_updates, added_bandages)


func _server_add_loadout_ammo(peer_id: int, team_id: int, mags: int, out_reserves: Dictionary) -> int:
	if _auth_net == null:
		return 0
	var reg := get_node_or_null("/root/ObjectRegistry")
	if reg == null:
		return 0
	var wids := ["core/ak47_rifle" if team_id == 2 else "core/m16_rifle", "core/m9_pistol"]
	var seen_cals: Dictionary = {}
	var total := 0
	for wid in wids:
		var wdef: ObjectDefinition = reg.get_by_id(wid)
		if not (wdef is WeaponConfig):
			continue
		var w := wdef as WeaponConfig
		if seen_cals.has(w.ammo_caliber):
			continue
		seen_cals[w.ammo_caliber] = true
		var added := int(_auth_net.call("add_peer_caliber_ammo", peer_id, w.ammo_caliber, w.clip_size * mags))
		total += added
		out_reserves[w.ammo_caliber] = int(_auth_net.call("get_peer_caliber_reserve", peer_id, w.ammo_caliber))
	return total


func _record_all_poses_for_lag_comp() -> void:
	if _auth_net == null or players_root == null:
		return
	for child in players_root.get_children():
		if child is CharacterBody3D:
			var p := child as CharacterBody3D
			_auth_net.call(
				"record_player_pose",
				p.get_multiplayer_authority(),
				_server_tick,
				p.global_position,
				p.rotation.y,
				p.is_crouching(),
				p.is_dead()
			)


func _broadcast_world_snapshot() -> void:
	if _auth_net == null or match_mode == null or _peer_roster.is_empty():
		return
	var flags_arr: Array = match_mode.get("flags")
	var fdata := PackedFloat32Array()
	fdata.resize(flags_arr.size() * 3)
	for i in flags_arr.size():
		var f: Dictionary = flags_arr[i]
		fdata[i * 3] = float(f["owner"])
		fdata[i * 3 + 1] = float(f["progress"])
		fdata[i * 3 + 2] = 1.0 if bool(f["contested"]) else 0.0

	var pdata: Array[Dictionary] = []
	for child in players_root.get_children():
		if child is CharacterBody3D:
			var p := child as CharacterBody3D
			var st: Dictionary = p.get_network_state()
			if p._has_remote_state:
				st["weapon_id"] = str(p._remote_state.get("weapon_id", ""))
				st["is_aiming"] = bool(p._remote_state.get("is_aiming", false))
				st["is_firing"] = bool(p._remote_state.get("is_firing", false))
				st["is_reloading"] = bool(p._remote_state.get("is_reloading", false))
				st["vel"] = p._remote_state.get("vel", Vector3.ZERO)
				st["posture"] = int(p._remote_state.get("posture", 0))
			pdata.append(st)

	var bytes: PackedByteArray = _auth_net.call(
		"pack_world_snapshot",
		_server_tick,
		int(match_mode.get("tickets_alpha")),
		int(match_mode.get("tickets_bravo")),
		bool(match_mode.get("is_round_over")),
		int(match_mode.get("winner_team")),
		fdata,
		pdata
	)
	_rpc_world_snapshot.rpc(bytes)


func _pack_scores_array() -> Array:
	var out: Array = []
	if match_mode == null:
		return out
	var sc: Dictionary = match_mode.get("scores")
	for raw in sc.values():
		var row: Dictionary = raw
		out.append({
			"peer_id": int(row.get("peer_id", 0)),
			"name": str(row.get("name", "Soldado")),
			"team": int(row.get("team", 1)),
			"kills": int(row.get("kills", 0)),
			"deaths": int(row.get("deaths", 0)),
			"captures": int(row.get("captures", 0)),
		})
	return out


func _broadcast_match_meta() -> void:
	if not _is_dedicated_server or match_mode == null or not multiplayer.has_multiplayer_peer():
		return
	var tc := _get_team_counts()
	_rpc_match_meta.rpc(
		float(match_mode.get("round_elapsed")),
		float(match_mode.get("restart_timer")),
		tc.x,
		tc.y,
		_pack_scores_array()
	)


func _send_match_meta_to(peer_id: int) -> void:
	if not _is_dedicated_server or match_mode == null:
		return
	var tc := _get_team_counts()
	_rpc_match_meta.rpc_id(
		peer_id,
		float(match_mode.get("round_elapsed")),
		float(match_mode.get("restart_timer")),
		tc.x,
		tc.y,
		_pack_scores_array()
	)


func _on_server_hit_confirmed(attacker_peer_id: int, zone: int, hp_dmg: float, armor_hit: bool, is_lethal: bool, hit_pos: Vector3) -> void:
	if not multiplayer.is_server() or attacker_peer_id <= 1:
		return
	_rpc_hit_confirm.rpc_id(attacker_peer_id, zone, hp_dmg, armor_hit, is_lethal, hit_pos)


func _on_server_player_damaged(
	hp_dmg: float,
	arm_dmg: float,
	hlm_dmg: float,
	zone: int,
	attacker_id: int,
	weapon_id: String,
	hit_pos: Vector3,
	victim_pid: int
) -> void:
	if not multiplayer.is_server() or victim_pid <= 1:
		return
	_rpc_local_damaged.rpc_id(victim_pid, hp_dmg, arm_dmg, hlm_dmg, zone, attacker_id, weapon_id, hit_pos)


# =============================================================================
# Cliente Multijugador
# =============================================================================

func _start_net_client() -> void:
	var nm := get_node_or_null("/root/NetworkManager")
	var addr := str(server_info.get("address", "127.0.0.1"))
	var port := int(server_info.get("port", NetworkManager.PORT))

	if not multiplayer.connected_to_server.is_connected(_on_client_connected):
		multiplayer.connected_to_server.connect(_on_client_connected)
	if not multiplayer.connection_failed.is_connected(_on_client_conn_failed):
		multiplayer.connection_failed.connect(_on_client_conn_failed)

	if nm != null:
		nm.join_game(addr, port)

	if match_hud != null:
		match_hud.call("show_toast", "Conectando a %s:%d..." % [addr, port], Color(0.76, 0.88, 1.0), 4.0)


func _on_client_connected() -> void:
	if _is_headless:
		var nm := get_node_or_null("/root/NetworkManager")
		var pname: String = nm.get_player_name() if nm != null else "Bot"
		var tid: int = int(nm.preferred_team) if nm != null else 1
		_rpc_request_join.rpc_id(1, pname, tid)
	else:
		_open_team_selector()


func _on_client_conn_failed() -> void:
	if match_hud != null:
		match_hud.call("show_toast", "No se pudo conectar al servidor", Color(1.0, 0.35, 0.32), 5.0)


func send_fire_intent_to_server(weapon_id: String, origin: Vector3, dir: Vector3, spread_deg: float = 0.0) -> void:
	if multiplayer.has_multiplayer_peer() and not multiplayer.is_server():
		_rpc_submit_fire_intent.rpc_id(1, weapon_id, origin, dir, spread_deg, _server_tick)


func send_reload_begin_to_server(weapon_id: String) -> void:
	if multiplayer.has_multiplayer_peer() and not multiplayer.is_server():
		_rpc_begin_reload.rpc_id(1, weapon_id)


func send_reload_cancel_to_server() -> void:
	if multiplayer.has_multiplayer_peer() and not multiplayer.is_server():
		_rpc_cancel_reload.rpc_id(1)


func send_reload_complete_to_server(weapon_id: String) -> void:
	if multiplayer.has_multiplayer_peer() and not multiplayer.is_server():
		_rpc_complete_reload.rpc_id(1, weapon_id)


func send_use_consumable_to_server(item_id: String) -> void:
	if multiplayer.has_multiplayer_peer() and not multiplayer.is_server():
		_rpc_request_use_consumable.rpc_id(1, item_id)


func send_use_supply_station_to_server(_station_label: String, station_pos: Vector3) -> void:
	if multiplayer.has_multiplayer_peer() and not multiplayer.is_server():
		_rpc_request_supply_station.rpc_id(1, station_pos)


@rpc("authority", "call_remote", "reliable")
func _rpc_spawn_peer_player(peer_id: int, p_name: String, team_id: int, pos: Vector3, yaw: float) -> void:
	if players_root == null:
		return
	_peer_roster[peer_id] = {"name": p_name, "team_id": team_id}
	if is_instance_valid(team_overlay):
		var tc := _get_team_counts()
		team_overlay.call("update_team_counts", tc.x, tc.y)
	if match_mode != null:
		match_mode.call("register_player", peer_id, p_name, team_id)
	var existing := players_root.get_node_or_null(str(peer_id))
	if existing != null:
		return
	var p := _spawn_network_player_node(peer_id, p_name, team_id, pos, yaw)
	if peer_id == multiplayer.get_unique_id():
		local_player = p
		if is_instance_valid(_lobby_camera):
			_lobby_camera.current = false
			_lobby_camera.queue_free()
			_lobby_camera = null
		if p.camera != null:
			p.camera.make_current()
		_apply_starting_loadout(p, team_id)
		if match_hud != null:
			match_hud.call("bind_local_player", p)
	elif is_instance_valid(local_player) and local_player.camera != null and not local_player.camera.current:
		local_player.camera.make_current()


@rpc("authority", "call_remote", "reliable")
func _rpc_despawn_peer_player(peer_id: int) -> void:
	_peer_roster.erase(peer_id)
	if is_instance_valid(team_overlay):
		var tc := _get_team_counts()
		team_overlay.call("update_team_counts", tc.x, tc.y)
	if match_mode != null:
		match_mode.call("unregister_player", peer_id)
	var p := players_root.get_node_or_null(str(peer_id)) if players_root != null else null
	if p != null:
		p.queue_free()


@rpc("authority", "call_remote", "unreliable_ordered")
func _rpc_world_snapshot(bytes: PackedByteArray) -> void:
	if multiplayer.is_server() or _auth_net == null:
		return
	var snap: Dictionary = _auth_net.call("unpack_world_snapshot", bytes)
	if snap.is_empty():
		return
	_server_tick = int(snap.get("server_tick", _server_tick))
	if match_mode != null:
		match_mode.set("tickets_alpha", int(snap.get("tickets_alpha", 250)))
		match_mode.set("tickets_bravo", int(snap.get("tickets_bravo", 250)))
		match_mode.set("is_round_over", bool(snap.get("is_round_over", false)))
		match_mode.set("winner_team", int(snap.get("winner_team", 0)))
		var m_flags: Array = match_mode.get("flags")
		var s_flags: Array = snap.get("flags", [])
		for i in mini(m_flags.size(), s_flags.size()):
			var mf: Dictionary = m_flags[i]
			var sf: Dictionary = s_flags[i]
			mf["owner"] = int(sf["owner"])
			mf["progress"] = float(sf["progress"])
			mf["contested"] = bool(sf["contested"])

	var my_pid := multiplayer.get_unique_id()
	var s_players: Array = snap.get("players", [])
	for pd_raw in s_players:
		var pd: Dictionary = pd_raw
		var pid := int(pd["peer_id"])
		var p := players_root.get_node_or_null(str(pid)) as CharacterBody3D
		if p == null:
			continue
		if pid == my_pid:
			if p.stats != null:
				var srv_hp := float(pd.get("hp", p.stats.health))
				var srv_arm := float(pd.get("armor", p.stats.armor))
				var srv_hlm := float(pd.get("helmet", p.stats.helmet))
				var srv_dead := bool(pd.get("is_dead", false))
				p.stats.health = srv_hp
				p.stats.armor = srv_arm
				p.stats.helmet = srv_hlm
				if not bool(pd.get("is_bleeding", false)):
					p.stats.bleeding_timer = 0.0
					p.stats.bleeding_dps = 0.0
				elif not p.stats.is_bleeding():
					p.stats.bleeding_timer = 1.0
					p.stats.bleeding_dps = PlayerStats.BLEED_DPS
				if not bool(pd.get("is_leg_slowed", false)):
					p.stats.leg_slow_timer = 0.0
				elif not p.stats.is_leg_slowed():
					p.stats.leg_slow_timer = 0.5
				if not bool(pd.get("has_spawn_prot", false)):
					p.stats.spawn_protection_timer = 0.0
				# Fallback de seguridad si se perdió algún RPC reliable (p. ej. reconexión)
				if srv_dead and not p.stats.is_dead:
					p.stats.health = 0.0
					p.stats.is_dead = true
					p.stats.died.emit(p.stats.last_attacker_id, p.stats.last_weapon_id, p.stats.last_hit_zone)
				elif not srv_dead and p.stats.is_dead:
					p.respawn(pd["pos"] as Vector3)
		else:
			p.apply_network_state(pd, false)


@rpc("authority", "call_remote", "unreliable_ordered")
func _rpc_match_meta(round_elapsed: float, restart_timer: float, alpha_cnt: int, bravo_cnt: int, scores_arr: Array) -> void:
	if multiplayer.is_server():
		return
	if match_mode != null:
		match_mode.set("round_elapsed", round_elapsed)
		match_mode.set("restart_timer", restart_timer)
		var sc: Dictionary = {}
		for raw in scores_arr:
			if raw is Dictionary:
				var row := (raw as Dictionary).duplicate()
				sc[int(row.get("peer_id", 0))] = row
		match_mode.set("scores", sc)
	if is_instance_valid(team_overlay):
		team_overlay.call("update_team_counts", alpha_cnt, bravo_cnt)


@rpc("authority", "call_remote", "reliable")
func _rpc_correct_position(valid_pos: Vector3) -> void:
	if is_instance_valid(local_player) and valid_pos.is_finite():
		local_player.global_position = valid_pos
		local_player.velocity = Vector3.ZERO


@rpc("authority", "call_remote", "reliable")
func _rpc_sync_ammo(weapon_id: String, in_clip: int, caliber: String, reserve: int) -> void:
	if not is_instance_valid(local_player) or local_player.weapon_controller == null:
		return
	if local_player.weapon_controller.has_method("sync_authoritative_ammo"):
		local_player.weapon_controller.call("sync_authoritative_ammo", weapon_id, in_clip, caliber, reserve)


@rpc("authority", "call_remote", "reliable")
func _rpc_local_damaged(
	hp_dmg: float,
	arm_dmg: float,
	hlm_dmg: float,
	zone: int,
	attacker_id: int,
	weapon_id: String,
	hit_pos: Vector3
) -> void:
	if not is_instance_valid(local_player) or local_player.stats == null:
		return
	local_player.stats.last_attacker_id = attacker_id
	local_player.stats.last_weapon_id = weapon_id
	local_player.stats.last_hit_zone = zone
	local_player.stats.damaged.emit(hp_dmg, arm_dmg, hlm_dmg, zone, attacker_id, weapon_id, hit_pos)
	var punch := clampf(hp_dmg * (0.09 if zone == PlayerStats.HitZone.ARM else 0.05), 0.4, 4.2)
	local_player.apply_aim_punch(punch)


@rpc("authority", "call_remote", "reliable")
func _rpc_player_died(victim_pid: int, attacker_id: int, weapon_id: String, zone: int, respawn_delay: float) -> void:
	if multiplayer.is_server() or players_root == null:
		return
	var my_pid := multiplayer.get_unique_id()
	if match_hud != null and attacker_id == my_pid and victim_pid != my_pid:
		var zname := PlayerStats.zone_name(zone)
		match_hud.call("show_toast", "BAJA CONFIRMADA (%s)" % zname.to_upper(), Color(1.0, 0.42, 0.34), 2.2)
	var vp := players_root.get_node_or_null(str(victim_pid)) as CharacterBody3D
	if vp != null and vp.stats != null:
		vp.stats.last_attacker_id = attacker_id
		vp.stats.last_weapon_id = weapon_id
		vp.stats.last_hit_zone = zone
		vp.stats.respawn_delay = respawn_delay
		if not vp.stats.is_dead:
			vp.stats.health = 0.0
			vp.stats.is_dead = true
			vp.stats.died.emit(attacker_id, weapon_id, zone)


@rpc("authority", "call_remote", "reliable")
func _rpc_player_respawned(peer_id: int, pos: Vector3, yaw: float) -> void:
	if multiplayer.is_server() or players_root == null:
		return
	var p := players_root.get_node_or_null(str(peer_id)) as CharacterBody3D
	if p == null:
		return
	p.set_spawn_position(pos)
	p.respawn(pos)
	p.rotation.y = yaw
	if p == local_player:
		_apply_starting_loadout(p, p.get_team_id())
	elif p.third_person != null:
		p.apply_network_state({
			"pos": pos, "yaw": yaw, "pitch": 0.0, "vel": Vector3.ZERO,
			"posture": 0, "weapon_id": p.third_person.equipped_weapon_id,
			"is_aiming": false, "is_firing": false, "is_reloading": false,
			"is_dead": false, "team_id": p.get_team_id(),
		}, true)


@rpc("authority", "call_remote", "reliable")
func _rpc_consumable_result(
	ok: bool,
	item_id: String,
	display_name: String,
	summary_or_reason: String,
	ammo_updates: Dictionary,
	cooldown: float
) -> void:
	if not is_instance_valid(local_player):
		return
	var cc: Node = local_player.get("consumable_controller") as Node
	if ok:
		var inv := local_player.get_node_or_null("Inventory") as Inventory
		if inv != null:
			_consume_inventory_item_by_id(inv, item_id, 1)
		if local_player.weapon_controller != null:
			for cal in ammo_updates.keys():
				local_player.weapon_controller.call("sync_authoritative_ammo", "", -1, str(cal), int(ammo_updates[cal]))
		if cc != null:
			cc._cooldown = maxf(cooldown, 0.15)
			cc.consumable_used.emit(display_name, summary_or_reason)
	else:
		if cc != null:
			cc._cooldown = maxf(cooldown, 0.15)
			cc.consumable_rejected.emit(summary_or_reason)


@rpc("authority", "call_remote", "reliable")
func _rpc_supply_result(
	ok: bool,
	station_pos: Vector3,
	cooldown_left: float,
	summary_or_reason: String,
	ammo_updates: Dictionary,
	added_bandages: int
) -> void:
	for node in get_tree().get_nodes_in_group("supply_stations"):
		if node is SupplyPickupTrigger:
			var st := node as SupplyPickupTrigger
			if st.global_position.distance_to(station_pos) < 2.5:
				st._cooldown_left = cooldown_left
				if ok and is_instance_valid(local_player):
					st.resupplied.emit(local_player, summary_or_reason)
				break

	var chat := get_node_or_null("/root/Chat")
	if not ok:
		if chat != null and chat.has_method("log_message"):
			chat.log_message("[color=#a0b4c8]%s[/color]" % summary_or_reason)
		return

	if is_instance_valid(local_player):
		if local_player.weapon_controller != null:
			for cal in ammo_updates.keys():
				local_player.weapon_controller.call("sync_authoritative_ammo", "", -1, str(cal), int(ammo_updates[cal]))
		if added_bandages > 0:
			var inv := local_player.get_node_or_null("Inventory") as Inventory
			var reg := get_node_or_null("/root/ObjectRegistry")
			if inv != null and reg != null:
				var bdef: ObjectDefinition = reg.get_by_id("core/bandage")
				if bdef != null:
					inv.add_item(bdef, added_bandages)
	if chat != null and chat.has_method("log_message"):
		chat.log_message("[color=#66ee88][Suministros][/color] %s" % summary_or_reason)


@rpc("authority", "call_remote", "reliable")
func _rpc_flag_captured(flag_id: String, flag_name: String, new_owner: int) -> void:
	_show_flag_captured_feedback(flag_id, flag_name, new_owner)


@rpc("authority", "call_remote", "reliable")
func _rpc_round_ended(winner: int) -> void:
	_show_round_ended_feedback(winner)


@rpc("authority", "call_remote", "reliable")
func _rpc_round_restarted(spawns_by_peer: Dictionary) -> void:
	if multiplayer.is_server():
		return
	var my_pid := multiplayer.get_unique_id()
	for pid_raw in spawns_by_peer.keys():
		var pid := int(pid_raw)
		var p := players_root.get_node_or_null(str(pid)) as CharacterBody3D if players_root != null else null
		if p == null:
			continue
		var sp_data: Dictionary = spawns_by_peer[pid_raw]
		var sp: Vector3 = sp_data.get("pos", p.global_position) as Vector3
		var yaw := float(sp_data.get("yaw", 0.0))
		p.set_spawn_position(sp)
		p.respawn(sp)
		p.rotation.y = yaw
		if pid == my_pid and p == local_player:
			_apply_starting_loadout(p, p.get_team_id())
		elif p.third_person != null:
			p.apply_network_state({
				"pos": sp, "yaw": yaw, "pitch": 0.0, "vel": Vector3.ZERO,
				"posture": 0, "weapon_id": p.third_person.equipped_weapon_id,
				"is_aiming": false, "is_firing": false, "is_reloading": false,
				"is_dead": false, "team_id": p.get_team_id(),
			}, true)
	if match_hud != null:
		match_hud.call("show_toast", "NUEVA RONDA INICIADA", Color(0.88, 0.96, 0.66), 2.5)


@rpc("authority", "call_remote", "unreliable")
func _rpc_spawn_remote_tracer(shooter_id: int, weapon_id: String, origin: Vector3, dir: Vector3) -> void:
	var bm := get_node_or_null("/root/BallisticsManager")
	var reg := get_node_or_null("/root/ObjectRegistry")
	if bm == null or reg == null:
		return
	if not origin.is_finite() or not dir.is_finite():
		return
	var wdef: ObjectDefinition = reg.get_by_id(weapon_id)
	if wdef is WeaponConfig:
		var shooter := players_root.get_node_or_null(str(shooter_id)) as CharacterBody3D
		var ex := shooter.get_rid() if shooter != null else RID()
		bm.fire_weapon(wdef as WeaponConfig, origin, dir, 0.0, shooter_id, origin, ex, shooter.get_team_id() if shooter != null else 0)


@rpc("authority", "call_remote", "unreliable")
func _rpc_hit_confirm(zone: int, hp_dmg: float, armor_hit: bool, is_lethal: bool, hit_pos: Vector3) -> void:
	var bm := get_node_or_null("/root/BallisticsManager")
	if bm != null:
		bm.hit_confirmed.emit(multiplayer.get_unique_id(), zone, hp_dmg, armor_hit, is_lethal, hit_pos)


func _spawn_network_player_node(peer_id: int, _p_name: String, team_id: int, pos: Vector3, yaw: float) -> CharacterBody3D:
	var p := PLAYER_SCENE.instantiate() as CharacterBody3D
	p.name = str(peer_id)
	p.set_multiplayer_authority(peer_id)
	p.auto_respawn = _is_dedicated_server
	p.use_legacy_peer_sync = false
	players_root.add_child(p)
	p.global_position = pos
	p.rotation.y = yaw
	p.set_spawn_position(pos)
	p.set_team_id(team_id)
	if p.stats != null:
		p.stats.survival_drain_enabled = false
		p.stats.activate_spawn_protection()
		if _is_dedicated_server:
			p.stats.damaged.connect(_on_server_player_damaged.bind(peer_id))
	if _is_dedicated_server:
		p.player_died.connect(_on_player_died.bind(p))
		p.player_respawned.connect(_on_player_respawned.bind(p))
		if _auth_net != null:
			_auth_net.call("reset_peer_position", peer_id, pos, Time.get_ticks_msec() / 1000.0)
	if p.third_person != null or _is_dedicated_server:
		p.apply_network_state({
			"pos": pos, "yaw": yaw, "pitch": 0.0, "vel": Vector3.ZERO,
			"posture": 0, "weapon_id": "core/ak47_rifle" if team_id == 2 else "core/m16_rifle",
			"is_aiming": false, "is_firing": false, "is_reloading": false,
			"is_dead": false, "team_id": team_id,
		}, true)
	return p


static func _consume_inventory_item_by_id(inv: Inventory, item_id: String, count: int) -> void:
	var remaining := count
	for i in inv.slots.size():
		if remaining <= 0:
			break
		var slot: Dictionary = inv.slots[i]
		var def = slot.get("definition", null)
		if def is ObjectDefinition and (def as ObjectDefinition).id == item_id:
			var have := int(slot.get("count", 0))
			var take := mini(have, remaining)
			var left := have - take
			remaining -= take
			if left <= 0:
				inv.slots[i] = {"definition": null, "count": 0}
			else:
				slot["count"] = left
	inv.inventory_changed.emit()


# =============================================================================
# Selector de Equipo + Modo Solo + Utilidades Compartidas
# =============================================================================

func _open_team_selector() -> void:
	if _pending_team_select:
		return
	_pending_team_select = true
	var nm := get_node_or_null("/root/NetworkManager")
	var def_name: String = nm.get_player_name() if nm != null else "Soldado"
	var tc := _get_team_counts()
	team_overlay = TEAM_SELECT_SCRIPT.new()
	team_overlay.name = "TeamSelectOverlay"
	add_child(team_overlay)
	team_overlay.call("setup", str(server_info.get("name", "prueba")), str(server_info.get("map_name", "Frontera del Río")), def_name, tc.x, tc.y)
	team_overlay.connect("team_selected", _on_team_selected)


func _on_team_selected(pname: String, team_id: int) -> void:
	_pending_team_select = false
	var nm := get_node_or_null("/root/NetworkManager")
	if nm != null and nm.has_method("set_player_name"):
		nm.call("set_player_name", pname)
		nm.preferred_team = team_id
	if _is_net_client:
		_rpc_request_join.rpc_id(1, pname, team_id)
	else:
		_spawn_local_solo_player(pname, team_id)


func _setup_environment() -> void:
	var env := Environment.new()
	var sky := Sky.new()
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.28, 0.48, 0.74)
	sky_mat.sky_horizon_color = Color(0.68, 0.78, 0.87)
	sky_mat.ground_bottom_color = Color(0.20, 0.24, 0.18)
	sky_mat.ground_horizon_color = Color(0.52, 0.57, 0.49)
	sky.sky_material = sky_mat
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 0.62
	env.fog_enabled = true
	env.fog_light_color = Color(0.66, 0.75, 0.84)
	env.fog_density = 0.00068
	var we := WorldEnvironment.new()
	we.name = "WorldEnvironment"
	we.environment = env
	add_child(we)

	var sun := DirectionalLight3D.new()
	sun.name = "Sun"
	sun.rotation_degrees = Vector3(-40.0, 35.0, 0.0)
	sun.light_energy = 1.25
	sun.shadow_enabled = false
	add_child(sun)

	# Cámara panorámica activa mientras conecta / se elige equipo (evita pantalla gris sin cámara)
	_lobby_camera = Camera3D.new()
	_lobby_camera.name = "LobbyOverviewCamera"
	_lobby_camera.far = 1600.0
	add_child(_lobby_camera)
	_lobby_camera.global_position = Vector3(-120.0, 74.0, 165.0)
	_lobby_camera.look_at(Vector3(0.0, 8.0, 0.0), Vector3.UP)
	_lobby_camera.current = true


func _spawn_local_solo_player(pname: String = "Tú (Alfa)", team_id: int = 1) -> void:
	var spawn_pos: Vector3 = match_mode.call("pick_spawn_position", team_id)
	var p := PLAYER_SCENE.instantiate() as CharacterBody3D
	p.name = "1"
	p.set_multiplayer_authority(1)
	p.auto_respawn = true
	p.use_legacy_peer_sync = false
	players_root.add_child(p)
	p.global_position = spawn_pos
	p.set_spawn_position(spawn_pos)
	p.set_team_id(team_id)

	var look_dir := Vector3(0.0, spawn_pos.y, 0.0) - spawn_pos
	if look_dir.length_squared() > 1.0:
		p.rotation.y = atan2(-look_dir.x, -look_dir.z)

	p.stats.survival_drain_enabled = false
	p.stats.activate_spawn_protection()
	_apply_starting_loadout(p, team_id)

	p.player_died.connect(_on_player_died.bind(p))
	p.player_respawned.connect(_on_player_respawned.bind(p))
	local_player = p
	if is_instance_valid(_lobby_camera):
		_lobby_camera.current = false
		_lobby_camera.queue_free()
		_lobby_camera = null
	if p.camera != null:
		p.camera.make_current()

	match_mode.call("register_player", 1, pname, team_id)
	if match_hud != null:
		match_hud.call("bind_local_player", p)

	var chat := get_node_or_null("/root/Chat")
	if chat != null and chat.has_method("log_message"):
		chat.log_message("[color=#66ee88][b]Servidor '%s'[/b][/color] — %s (%s)." % [
			str(server_info.get("name", "prueba")),
			str(server_info.get("map_name", "Frontera del Río")),
			"ALFA" if team_id == 1 else "BRAVO"
		])
		chat.log_message("[color=#b8d8f0]Atajos: [color=#ffee55][TAB][/color] Marcador · [color=#ffee55][E][/color] Suministros · [color=#ffee55][B][/color] AUTO/SEMI · [color=#ffee55]/dummy[/color] soldado 3P · [color=#ffee55]/tp B[/color] ir a bandera.[/color]")


func _apply_starting_loadout(player: Node, team_id: int) -> void:
	var reg := get_node_or_null("/root/ObjectRegistry")
	var inv := player.get_node_or_null("Inventory") as Inventory
	if reg == null or inv == null:
		return
	var primary_q := "ak47" if team_id == 2 else "m16"
	var primary: ObjectDefinition = reg.find(primary_q)
	var pistol: ObjectDefinition = reg.find("m9")
	var bandage: ObjectDefinition = reg.get_by_id("core/bandage")
	var medkit: ObjectDefinition = reg.get_by_id("core/medkit")
	var armor: ObjectDefinition = reg.get_by_id("core/armor_plate")
	var helmet: ObjectDefinition = reg.get_by_id("core/helmet_item")
	var ammo: ObjectDefinition = reg.get_by_id("core/ammo_box")

	if primary != null: inv.set_slot(0, primary, 1)
	if pistol != null: inv.set_slot(1, pistol, 1)
	if bandage != null: inv.set_slot(2, bandage, 3)
	if medkit != null: inv.set_slot(3, medkit, 1)
	if armor != null: inv.set_slot(4, armor, 1)
	if helmet != null: inv.set_slot(5, helmet, 1)
	if ammo != null: inv.set_slot(6, ammo, 1)
	inv.select_hotbar_slot(0)


func resolve_named_point(token: String) -> Vector3:
	if match_mode != null and match_mode.has_method("resolve_named_point"):
		return match_mode.call("resolve_named_point", token)
	return Vector3.INF


func on_player_team_changed(player: Node, new_team: int) -> void:
	if match_mode != null:
		match_mode.call("set_player_team", player.get_multiplayer_authority(), new_team)
		var sp: Vector3 = match_mode.call("pick_spawn_position", new_team)
		if player.has_method("set_spawn_position"):
			player.call("set_spawn_position", sp)


func respawn_player(player: CharacterBody3D) -> void:
	if player == null or match_mode == null:
		return
	var tid: int = player.stats.team_id if player.stats != null else 1
	var sp: Vector3 = match_mode.call("pick_spawn_position", tid)
	player.set_spawn_position(sp)
	player.respawn(sp)


## Invoca un soldado 3P remoto de prueba frente al jugador local (`/dummy [equipo] [arma]`).
func spawn_dummy_player(team_id: int = 2, weapon_query: String = "ak47", equip_vest: float = 50.0, equip_helm: float = 25.0) -> CharacterBody3D:
	if players_root == null or map == null:
		return null
	var pid := _dummy_next_id
	_dummy_next_id += 1

	var spawn_pos := Vector3(0.0, map.get_height_at(0.0, 0.0) + 0.1, 0.0)
	var yaw := 0.0
	if is_instance_valid(local_player):
		var fwd := -local_player.global_transform.basis.z
		fwd.y = 0.0
		fwd = fwd.normalized() if fwd.length_squared() > 0.01 else Vector3.FORWARD
		var p := local_player.global_position + fwd * 11.0
		spawn_pos = Vector3(p.x, map.get_height_at(p.x, p.z) + 0.05, p.z)
		var to_player := local_player.global_position - spawn_pos
		yaw = atan2(-to_player.x, -to_player.z)

	var d := PLAYER_SCENE.instantiate() as CharacterBody3D
	d.name = "Dummy_%d" % pid
	d.set_multiplayer_authority(pid)
	d.auto_respawn = true
	d.use_legacy_peer_sync = false
	players_root.add_child(d)
	d.global_position = spawn_pos
	d.set_spawn_position(spawn_pos)
	d.set_team_id(team_id)
	d.stats.survival_drain_enabled = false
	d.stats.equip_armor(equip_vest)
	d.stats.equip_helmet(equip_helm)

	var wid := ""
	var reg := get_node_or_null("/root/ObjectRegistry")
	if reg != null:
		var wdef = reg.find(weapon_query)
		if wdef is WeaponConfig:
			wid = (wdef as WeaponConfig).id

	d.apply_network_state({
		"pos": spawn_pos,
		"yaw": yaw,
		"pitch": 0.0,
		"vel": Vector3.ZERO,
		"posture": 0,
		"weapon_id": wid,
		"is_aiming": true,
		"is_firing": false,
		"is_reloading": false,
		"is_dead": false,
		"team_id": team_id,
	}, true)

	d.player_died.connect(_on_player_died.bind(d))
	d.player_respawned.connect(_on_player_respawned.bind(d))
	match_mode.call("register_player", pid, "Dummy #%d" % (pid - 9000), team_id)
	return d


func _on_player_died(attacker_id: int, weapon_id: String, zone: int, victim: CharacterBody3D) -> void:
	if match_mode == null or victim == null:
		return
	var v_pid := victim.get_multiplayer_authority()
	var v_team: int = victim.stats.team_id if victim.stats != null else 0
	var delay: float = victim.stats.respawn_delay if victim.stats != null else 4.0
	match_mode.call("record_player_death", v_pid, v_team, attacker_id, weapon_id, zone)

	if _is_dedicated_server:
		if _auth_net != null:
			_auth_net.call("cancel_peer_reload", v_pid)
		_rpc_player_died.rpc(v_pid, attacker_id, weapon_id, zone, delay)
		_broadcast_match_meta()
	elif match_hud != null and is_instance_valid(local_player):
		var my_pid := local_player.get_multiplayer_authority()
		if attacker_id == my_pid and v_pid != my_pid:
			var zname := PlayerStats.zone_name(zone)
			match_hud.call("show_toast", "BAJA CONFIRMADA (%s)" % zname.to_upper(), Color(1.0, 0.42, 0.34), 2.2)

	if not victim.is_multiplayer_authority() and victim.auto_respawn:
		var tw := create_tween()
		tw.tween_interval(delay)
		tw.tween_callback(func() -> void:
			if is_instance_valid(victim) and victim.is_dead():
				var tid: int = victim.stats.team_id if victim.stats != null else 1
				var new_sp: Vector3 = match_mode.call("pick_spawn_position", tid) if _is_dedicated_server else victim._spawn_position
				var look_d := Vector3(0.0, new_sp.y, 0.0) - new_sp
				var new_yaw := atan2(-look_d.x, -look_d.z) if look_d.length_squared() > 1.0 else victim.rotation.y
				var now_sec := Time.get_ticks_msec() / 1000.0
				victim.set_spawn_position(new_sp)
				victim.respawn(new_sp)
				victim.rotation.y = new_yaw
				if _is_dedicated_server:
					if _auth_net != null:
						_auth_net.call("reset_peer_position", v_pid, new_sp, now_sec)
						_auth_net.call("refill_peer_loadout", v_pid)
					_reset_server_consumables(v_pid)
					_peer_fall[v_pid] = {"last_y": new_sp.y, "last_t": now_sec, "peak_down": 0.0}
					_rpc_player_respawned.rpc(v_pid, new_sp, new_yaw)
				else:
					victim.stats.equip_armor(50.0)
					victim.stats.equip_helmet(25.0)
				if victim.third_person != null or _is_dedicated_server:
					var wid: String = str(victim.third_person.equipped_weapon_id) if victim.third_person != null else ("core/ak47_rifle" if tid == 2 else "core/m16_rifle")
					victim.apply_network_state({
						"pos": victim.global_position,
						"yaw": victim.rotation.y,
						"pitch": 0.0,
						"vel": Vector3.ZERO,
						"posture": 0,
						"weapon_id": wid,
						"is_aiming": not _is_dedicated_server,
						"is_firing": false,
						"is_reloading": false,
						"is_dead": false,
						"team_id": victim.stats.team_id,
					}, true)
		)


func _on_player_respawned(_pos: Vector3, player: CharacterBody3D) -> void:
	if player == local_player and not _is_net_client:
		var tid: int = player.stats.team_id if player.stats != null else 1
		var next_sp: Vector3 = match_mode.call("pick_spawn_position", tid)
		player.set_spawn_position(next_sp)


func _on_flag_captured(flag_id: String, flag_name: String, new_owner: int) -> void:
	if _is_dedicated_server:
		_rpc_flag_captured.rpc(flag_id, flag_name, new_owner)
		_broadcast_match_meta()
		return
	_show_flag_captured_feedback(flag_id, flag_name, new_owner)


func _show_flag_captured_feedback(flag_id: String, flag_name: String, new_owner: int) -> void:
	var tname := "ALFA" if new_owner == 1 else "BRAVO"
	var col := Color(0.42, 0.78, 1.0) if new_owner == 1 else Color(1.0, 0.44, 0.38)
	if match_hud != null:
		match_hud.call("show_toast", "Bandera %s (%s) capturada por %s" % [flag_id, flag_name, tname], col, 3.0)
	var chat := get_node_or_null("/root/Chat")
	if chat != null and chat.has_method("log_message"):
		chat.log_message("[color=#ffee77][Conquista][/color] Bandera [b]%s — %s[/b] capturada por [b]%s[/b]." % [flag_id, flag_name, tname])


func _on_round_ended(winner: int) -> void:
	if _is_dedicated_server:
		_rpc_round_ended.rpc(winner)
		_broadcast_match_meta()
		return
	_show_round_ended_feedback(winner)


func _show_round_ended_feedback(winner: int) -> void:
	var tname := "ALFA" if winner == 1 else ("BRAVO" if winner == 2 else "EMPATE")
	var chat := get_node_or_null("/root/Chat")
	if chat != null and chat.has_method("log_message"):
		chat.log_message("[color=#66ee88][b]Fin de ronda — %s[/b][/color]" % tname)


func _on_round_restarted() -> void:
	if _is_dedicated_server:
		var spawns: Dictionary = {}
		var now_sec := Time.get_ticks_msec() / 1000.0
		for pid_raw in _peer_roster.keys():
			var pid := int(pid_raw)
			var p := players_root.get_node_or_null(str(pid)) as CharacterBody3D
			if p == null:
				continue
			var tid: int = p.stats.team_id if p.stats != null else int((_peer_roster[pid] as Dictionary).get("team_id", 1))
			var sp: Vector3 = match_mode.call("pick_spawn_position", tid)
			var look_d := Vector3(0.0, sp.y, 0.0) - sp
			var yaw := atan2(-look_d.x, -look_d.z) if look_d.length_squared() > 1.0 else 0.0
			p.set_spawn_position(sp)
			p.respawn(sp)
			p.rotation.y = yaw
			p.apply_network_state({
				"pos": sp, "yaw": yaw, "pitch": 0.0, "vel": Vector3.ZERO,
				"posture": 0, "weapon_id": "core/ak47_rifle" if tid == 2 else "core/m16_rifle",
				"is_aiming": false, "is_firing": false, "is_reloading": false,
				"is_dead": false, "team_id": tid,
			}, true)
			if _auth_net != null:
				_auth_net.call("reset_peer_position", pid, sp, now_sec)
				_auth_net.call("refill_peer_loadout", pid)
			_reset_server_consumables(pid)
			_peer_fall[pid] = {"last_y": sp.y, "last_t": now_sec, "peak_down": 0.0}
			spawns[pid] = {"pos": sp, "yaw": yaw}
		_rpc_round_restarted.rpc(spawns)
		_broadcast_match_meta()
		return

	if is_instance_valid(local_player):
		respawn_player(local_player)
		_apply_starting_loadout(local_player, local_player.stats.team_id)
	if match_hud != null:
		match_hud.call("show_toast", "NUEVA RONDA INICIADA", Color(0.88, 0.96, 0.66), 2.5)
