extends Node3D
## Escena jugable principal para mapas `SectorForge` (local `"prueba"` y multijugador).
## Carga el mismo mapa JSON en cliente y en futuro `--headless --server` (Fase 3),
## inicializa el modo Conquista (`SectorMatchMode`), spawns Alfa/Bravo, loadout inicial,
## estaciones de suministros ObjectEngine (+0 DC) y comando `/dummy` para probar 3P solo.

const DEFAULT_MAP_PATH := "res://world/sector_forge/maps/caspian_frontier_1km.json"
const PLAYER_SCENE := preload("res://player/player.tscn")
const PAUSE_MENU_SCENE := preload("res://ui/pause_menu.tscn")
const MATCH_MODE_SCRIPT := preload("res://world/sector_forge/sector_match_mode.gd")
const MATCH_HUD_SCRIPT := preload("res://ui/match_hud.gd")

var server_info: Dictionary = {}
var map: SectorForgeMap = null
var match_mode: Node = null
var match_hud: CanvasLayer = null
var players_root: Node3D = null
var local_player: CharacterBody3D = null
var _dummy_next_id: int = 9001


func _ready() -> void:
	add_to_group("sector_match")
	var nm := get_node_or_null("/root/NetworkManager")
	if nm != null and nm.has_method("get_active_server_info"):
		server_info = nm.call("get_active_server_info")
	else:
		server_info = {
			"name": "prueba",
			"map_name": "Frontera del Río (1 km²)",
			"map_path": DEFAULT_MAP_PATH,
			"is_local_solo": true,
		}

	var is_headless := DisplayServer.get_name() == "headless"
	if not is_headless:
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

	if not is_headless:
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

	var is_local := bool(server_info.get("is_local_solo", true))
	if is_local:
		_spawn_local_solo_player()
	elif nm != null:
		nm.players_container = players_root
		nm.join_game(str(server_info.get("address", "127.0.0.1")), int(server_info.get("port", NetworkManager.PORT)))


func _exit_tree() -> void:
	var bm := get_node_or_null("/root/BallisticsManager")
	if bm != null:
		bm.clear_all()
	var nm := get_node_or_null("/root/NetworkManager")
	if nm != null and nm.has_method("disconnect_session"):
		nm.call("disconnect_session")


func _physics_process(delta: float) -> void:
	if match_mode != null and players_root != null:
		match_mode.call("tick_match", delta, players_root.get_children())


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


func _spawn_local_solo_player() -> void:
	var team_id := 1 # Alfa por defecto
	var spawn_pos: Vector3 = match_mode.call("pick_spawn_position", team_id)
	var p := PLAYER_SCENE.instantiate() as CharacterBody3D
	p.name = "1"
	p.set_multiplayer_authority(1)
	p.auto_respawn = true
	players_root.add_child(p)
	p.global_position = spawn_pos
	p.set_spawn_position(spawn_pos)
	p.set_team_id(team_id)

	# Mirar hacia el centro del valle al nacer
	var look_dir := Vector3(0.0, spawn_pos.y, 0.0) - spawn_pos
	if look_dir.length_squared() > 1.0:
		p.rotation.y = atan2(-look_dir.x, -look_dir.z)

	p.stats.survival_drain_enabled = false # modo táctico PvP / Conquista
	p.stats.activate_spawn_protection()
	_apply_starting_loadout(p, team_id)

	p.player_died.connect(_on_player_died.bind(p))
	p.player_respawned.connect(_on_player_respawned.bind(p))
	local_player = p

	match_mode.call("register_player", 1, "Tú (Alfa)", team_id)
	if match_hud != null:
		match_hud.call("bind_local_player", p)

	var chat := get_node_or_null("/root/Chat")
	if chat != null and chat.has_method("log_message"):
		chat.log_message("[color=#66ee88][b]Servidor '%s'[/b][/color] — %s (Conquista, modo solo)." % [
			str(server_info.get("name", "prueba")),
			str(server_info.get("map_name", "Frontera del Río"))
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
		# Encarar hacia el jugador local
		var to_player := local_player.global_position - spawn_pos
		yaw = atan2(-to_player.x, -to_player.z)

	var d := PLAYER_SCENE.instantiate() as CharacterBody3D
	d.name = "Dummy_%d" % pid
	d.set_multiplayer_authority(pid)
	d.auto_respawn = true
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
	match_mode.call("record_player_death", v_pid, v_team, attacker_id, weapon_id, zone)
	if match_hud != null and attacker_id == 1 and v_pid != 1:
		var zname := PlayerStats.zone_name(zone)
		match_hud.call("show_toast", "BAJA CONFIRMADA (%s)" % zname.to_upper(), Color(1.0, 0.42, 0.34), 2.2)

	# Los dummies remotos no corren `_tick_dead_state`, así que los reaparecemos tras `respawn_delay`
	if not victim.is_multiplayer_authority() and victim.auto_respawn:
		var delay: float = victim.stats.respawn_delay if victim.stats != null else 4.0
		var tw := create_tween()
		tw.tween_interval(delay)
		tw.tween_callback(func() -> void:
			if is_instance_valid(victim) and victim.is_dead():
				victim.respawn()
				victim.stats.equip_armor(50.0)
				victim.stats.equip_helmet(25.0)
				if victim.third_person != null:
					victim.apply_network_state({
						"pos": victim.global_position,
						"yaw": victim.rotation.y,
						"pitch": 0.0,
						"vel": Vector3.ZERO,
						"posture": 0,
						"weapon_id": victim.third_person.equipped_weapon_id,
						"is_aiming": true,
						"is_firing": false,
						"is_reloading": false,
						"is_dead": false,
						"team_id": victim.stats.team_id,
					}, true)
		)


func _on_player_respawned(_pos: Vector3, player: CharacterBody3D) -> void:
	if player == local_player:
		var tid: int = player.stats.team_id if player.stats != null else 1
		var next_sp: Vector3 = match_mode.call("pick_spawn_position", tid)
		player.set_spawn_position(next_sp)


func _on_flag_captured(flag_id: String, flag_name: String, new_owner: int) -> void:
	var tname := "ALFA" if new_owner == 1 else "BRAVO"
	var col := Color(0.42, 0.78, 1.0) if new_owner == 1 else Color(1.0, 0.44, 0.38)
	if match_hud != null:
		match_hud.call("show_toast", "Bandera %s (%s) capturada por %s" % [flag_id, flag_name, tname], col, 3.0)
	var chat := get_node_or_null("/root/Chat")
	if chat != null and chat.has_method("log_message"):
		chat.log_message("[color=#ffee77][Conquista][/color] Bandera [b]%s — %s[/b] capturada por [b]%s[/b]." % [flag_id, flag_name, tname])


func _on_round_ended(winner: int) -> void:
	var tname := "ALFA" if winner == 1 else ("BRAVO" if winner == 2 else "EMPATE")
	var chat := get_node_or_null("/root/Chat")
	if chat != null and chat.has_method("log_message"):
		chat.log_message("[color=#66ee88][b]Fin de ronda — %s[/b][/color]" % tname)


func _on_round_restarted() -> void:
	if is_instance_valid(local_player):
		respawn_player(local_player)
		_apply_starting_loadout(local_player, local_player.stats.team_id)
	if match_hud != null:
		match_hud.call("show_toast", "NUEVA RONDA INICIADA", Color(0.88, 0.96, 0.66), 2.5)
