extends Node
## Multijugador basico (Fase 2): host/join por ENet. El terreno NO se manda
## por red - cada peer lo genera localmente desde el mismo seed (ver
## chunk_manager.gd), asi que solo hace falta sincronizar jugadores.
##
## Limitaciones conocidas (a proposito, para no sobre-construir en un primer
## paso): la sincronizacion de posicion es "teleport" via RPC periodico, sin
## interpolacion ni prediccion. Esto NO se ha probado con dos instancias
## reales de Godot corriendo a la vez - falta esa validacion.

signal connection_status_changed(status: String)

const PORT := 8910
const DEFAULT_MASTER_PORT := 8787
const DEFAULT_MASTER_URL := "http://18.189.138.83:8787"
const NET_CONFIG_PATH := "user://network.cfg"
const MAX_PLAYERS := 16
const PLAYER_SCENE := preload("res://player/player.tscn")

# El nodo (en la escena actual) donde se agregan/quitan los jugadores.
# Lo asigna la escena principal (ver tests/world_test.gd).
var players_container: Node = null

# Servidor seleccionado en el navegador multijugador (leído por `scenes/sector_match.tscn`).
var selected_server_info: Dictionary = {}
var _master_servers: Array[Dictionary] = []
var player_name: String = "Soldado"
var preferred_team: int = 1
var master_server_url: String = DEFAULT_MASTER_URL

var _spawned_peer_ids: Array[int] = []


func _ready() -> void:
	_load_network_config()


func _load_network_config() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(NET_CONFIG_PATH) == OK:
		var saved_url := str(cfg.get_value("network", "master_server_url", "")).strip_edges()
		if not saved_url.is_empty():
			var norm_saved := normalize_master_url(saved_url)
			if norm_saved != "http://3.141.202.41:8787":
				master_server_url = norm_saved
		var saved_name := str(cfg.get_value("network", "player_name", "")).strip_edges()
		if not saved_name.is_empty():
			player_name = saved_name.substr(0, 20)

	var env_url := OS.get_environment("PLAY_SECTOR_X_MASTER_URL").strip_edges()
	if not env_url.is_empty():
		master_server_url = normalize_master_url(env_url)

	for a in OS.get_cmdline_user_args():
		if a.begins_with("--master-url="):
			var cli_url := a.substr(13).strip_edges()
			if not cli_url.is_empty():
				master_server_url = normalize_master_url(cli_url)


static func normalize_master_url(raw: String) -> String:
	var s := raw.strip_edges().rstrip("/")
	if s.is_empty():
		return DEFAULT_MASTER_URL
	if not s.begins_with("http://") and not s.begins_with("https://"):
		s = "http://" + s
	var scheme_end := s.find("://")
	var host_part := s.substr(scheme_end + 3) if scheme_end >= 0 else s
	var slash_pos := host_part.find("/")
	var authority := host_part.substr(0, slash_pos) if slash_pos >= 0 else host_part
	if not authority.contains(":") and s.begins_with("http://"):
		var suffix := host_part.substr(slash_pos) if slash_pos >= 0 else ""
		s = "http://%s:%d%s" % [authority, DEFAULT_MASTER_PORT, suffix]
	return s


func set_master_server_url(raw_url: String, persist: bool = true) -> String:
	master_server_url = normalize_master_url(raw_url)
	if persist:
		var cfg := ConfigFile.new()
		cfg.load(NET_CONFIG_PATH)
		cfg.set_value("network", "master_server_url", master_server_url)
		cfg.set_value("network", "player_name", player_name)
		cfg.save(NET_CONFIG_PATH)
	return master_server_url


func clear_master_server_list() -> void:
	_master_servers.clear()


## Devuelve la lista de servidores para el menú multijugador estilo Half-Life.
## Siempre incluye por defecto el servidor local `"prueba"` para jugar solo al instante;
## en Fase 3 el Master Server Rust inyectará salas remotas vía `set_master_server_list()`.
func get_server_list() -> Array[Dictionary]:
	var list: Array[Dictionary] = [
		{
			"id": "local_prueba",
			"name": "prueba",
			"map_id": "caspian_frontier_1km",
			"map_name": "Frontera del Río (1 km²)",
			"map_path": "res://world/sector_forge/maps/caspian_frontier_1km.json",
			"mode": "Conquista",
			"players": 0,
			"max_players": 32,
			"ping_ms": 0,
			"address": "127.0.0.1",
			"port": PORT,
			"is_local_solo": true,
			"protected": false,
		}
	]
	for srv in _master_servers:
		list.append(srv.duplicate())
	return list


func set_master_server_list(servers: Array) -> void:
	_master_servers.clear()
	for s in servers:
		if s is Dictionary:
			_master_servers.append((s as Dictionary).duplicate())


func select_server(info: Dictionary) -> void:
	selected_server_info = info.duplicate()


func get_active_server_info() -> Dictionary:
	if not selected_server_info.is_empty():
		return selected_server_info
	return get_server_list()[0]


func set_player_name(new_name: String) -> void:
	var clean := new_name.strip_edges()
	player_name = clean.substr(0, 20) if not clean.is_empty() else "Soldado"
	var cfg := ConfigFile.new()
	cfg.load(NET_CONFIG_PATH)
	cfg.set_value("network", "player_name", player_name)
	cfg.save(NET_CONFIG_PATH)


func get_player_name() -> String:
	return player_name


func disconnect_session() -> void:
	if multiplayer.has_multiplayer_peer():
		multiplayer.multiplayer_peer.close()
		multiplayer.multiplayer_peer = null
	_spawned_peer_ids.clear()


func host_game() -> void:
	var peer := ENetMultiplayerPeer.new()
	var error := peer.create_server(PORT, MAX_PLAYERS)
	if error != OK:
		connection_status_changed.emit("Error al crear el servidor: %s" % error)
		return

	multiplayer.multiplayer_peer = peer
	multiplayer.peer_connected.connect(_on_peer_connected)
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)

	connection_status_changed.emit("Alojando partida en el puerto %d..." % PORT)
	_on_peer_connected(multiplayer.get_unique_id())


func join_game(address: String, port: int = PORT) -> void:
	_clear_all_players()

	var peer := ENetMultiplayerPeer.new()
	var error := peer.create_client(address, port)
	if error != OK:
		connection_status_changed.emit("Error al conectar: %s" % error)
		return

	multiplayer.multiplayer_peer = peer
	if not multiplayer.connected_to_server.is_connected(_on_connected_to_server):
		multiplayer.connected_to_server.connect(_on_connected_to_server)
	if not multiplayer.connection_failed.is_connected(_on_connection_failed):
		multiplayer.connection_failed.connect(_on_connection_failed)
	if not multiplayer.server_disconnected.is_connected(_on_server_disconnected):
		multiplayer.server_disconnected.connect(_on_server_disconnected)
	connection_status_changed.emit("Conectando a %s:%d..." % [address, port])


func _on_connected_to_server() -> void:
	connection_status_changed.emit("Conectado al servidor.")


func _on_connection_failed() -> void:
	connection_status_changed.emit("No se pudo conectar al servidor.")


func _on_server_disconnected() -> void:
	connection_status_changed.emit("El servidor se desconectó.")


## Para el modo solo (sin host/join): asegura que exista el jugador local sin
## pasar por RPC, ya que todavia no hay ningun peer conectado.
func ensure_local_player() -> void:
	if players_container != null and not players_container.has_node("1"):
		_spawn_player(1)


func _on_peer_connected(peer_id: int) -> void:
	if not multiplayer.is_server():
		return

	# Al que se acaba de unir, le mandamos spawn de todos los que ya estaban -
	# si no, alguien que se une tarde nunca veria a los jugadores previos.
	for existing_id in _spawned_peer_ids:
		if existing_id != peer_id:
			_spawn_player.rpc_id(peer_id, existing_id)

	if not _spawned_peer_ids.has(peer_id):
		_spawned_peer_ids.append(peer_id)
	_spawn_player.rpc(peer_id)


func _on_peer_disconnected(peer_id: int) -> void:
	_spawned_peer_ids.erase(peer_id)
	_despawn_player.rpc(peer_id)


func _clear_all_players() -> void:
	if players_container == null:
		return
	for child in players_container.get_children():
		if child.name.is_valid_int():
			child.queue_free()


@rpc("authority", "call_local", "reliable")
func _spawn_player(peer_id: int) -> void:
	if players_container == null or players_container.has_node(str(peer_id)):
		return

	var player := PLAYER_SCENE.instantiate()
	player.name = str(peer_id)
	# Importante: la autoridad se fija ANTES de add_child, para que el propio
	# _ready() del jugador (que revisa is_multiplayer_authority) ya vea el
	# valor correcto desde el primer frame.
	player.set_multiplayer_authority(peer_id)
	players_container.add_child(player)


@rpc("authority", "call_local", "reliable")
func _despawn_player(peer_id: int) -> void:
	if players_container == null:
		return
	var node := players_container.get_node_or_null(str(peer_id))
	if node:
		node.queue_free()
