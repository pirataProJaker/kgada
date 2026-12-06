extends Control
## Navegador de servidores multijugador estilo Half-Life / Source (`Play Sector X`).
## Lista en tabla ordenable: Servidor | Mapa | Modo | Jugadores | Ping | Tipo.
## Incluye por defecto el servidor local `"prueba"` (`caspian_frontier_1km`) para
## entrar y jugar solo al instante. Listo para conectarse al Master Server Rust (Fase 3).

const MATCH_SCENE_PATH := "res://scenes/sector_match.tscn"
const MAIN_MENU_PATH := "res://ui/main_menu.tscn"

const COL_NAME := 0
const COL_MAP := 1
const COL_MODE := 2
const COL_PLAYERS := 3
const COL_PING := 4
const COL_TYPE := 5

var _servers: Array[Dictionary] = []
var _sort_column: int = COL_PING
var _sort_ascending: bool = true

var _tree: Tree
var _search_input: LineEdit
var _hide_full_chk: CheckBox
var _direct_ip_input: LineEdit
var _direct_port_input: LineEdit
var _master_url_input: LineEdit
var _btn_join: Button
var _btn_refresh: Button
var _btn_connect_ip: Button
var _btn_apply_master: Button
var _btn_back: Button
var _lbl_status: Label
var _lbl_count: Label
var _http_req: HTTPRequest
var _ping_udp: PacketPeerUDP
var _ping_sent_ms: Dictionary = {}


func _ready() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_build_ui()
	_http_req = HTTPRequest.new()
	_http_req.timeout = 3.5
	_http_req.request_completed.connect(_on_master_response)
	add_child(_http_req)
	_ping_udp = PacketPeerUDP.new()
	refresh_servers()


func _exit_tree() -> void:
	if _ping_udp != null:
		_ping_udp.close()
		_ping_udp = null


func _process(_delta: float) -> void:
	if _ping_udp == null:
		return
	while _ping_udp.get_available_packet_count() > 0:
		var pkt := _ping_udp.get_packet().get_string_from_utf8()
		if pkt.begins_with("PING:"):
			var parts := pkt.split(":", false)
			if parts.size() >= 3:
				var sid := parts[1]
				var echoed_ms := parts[2].to_int()
				var expected_ms := int(_ping_sent_ms.get(sid, -1))
				if expected_ms > 0 and echoed_ms == expected_ms:
					var rtt := clampi(int(Time.get_ticks_msec()) - expected_ms, 1, 9999)
					_ping_sent_ms.erase(sid)
					_update_server_ping(sid, rtt)


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_ESCAPE:
		_on_back_pressed()
		get_viewport().set_input_as_handled()


func _build_ui() -> void:
	# Fondo oscuro estilo consola táctica / Steam clásico
	var bg := ColorRect.new()
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bg.color = Color(0.08, 0.10, 0.11, 1.0)
	add_child(bg)

	# Banda superior sutil de acento
	var top_bar_bg := ColorRect.new()
	top_bar_bg.anchor_left = 0.0
	top_bar_bg.anchor_right = 1.0
	top_bar_bg.anchor_top = 0.0
	top_bar_bg.anchor_bottom = 0.0
	top_bar_bg.offset_bottom = 4
	top_bar_bg.color = Color(0.36, 0.62, 0.42, 1.0)
	add_child(top_bar_bg)

	# Ventana principal centrada con márgenes cómodos
	var frame := PanelContainer.new()
	frame.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	frame.offset_left = 36
	frame.offset_top = 28
	frame.offset_right = -36
	frame.offset_bottom = -28
	var frame_sb := StyleBoxFlat.new()
	frame_sb.bg_color = Color(0.13, 0.15, 0.16, 0.96)
	frame_sb.border_color = Color(0.30, 0.35, 0.36, 0.9)
	frame_sb.set_border_width_all(1)
	frame_sb.set_corner_radius_all(4)
	frame_sb.set_content_margin_all(16)
	frame.add_theme_stylebox_override("panel", frame_sb)
	add_child(frame)

	var root_box := VBoxContainer.new()
	root_box.add_theme_constant_override("separation", 10)
	frame.add_child(root_box)

	# Encabezado
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 12)
	root_box.add_child(header)

	var title := Label.new()
	title.text = "SERVIDORES — PLAY SECTOR X"
	title.add_theme_font_size_override("font_size", 22)
	title.add_theme_color_override("font_color", Color(0.88, 0.94, 0.86))
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(title)

	_lbl_count = Label.new()
	_lbl_count.text = "1 servidor"
	_lbl_count.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_lbl_count.add_theme_font_size_override("font_size", 13)
	_lbl_count.add_theme_color_override("font_color", Color(0.68, 0.74, 0.72))
	header.add_child(_lbl_count)

	# Barra de filtros (estilo Half-Life Server Browser)
	var filter_row := HBoxContainer.new()
	filter_row.add_theme_constant_override("separation", 10)
	root_box.add_child(filter_row)

	var lbl_f := Label.new()
	lbl_f.text = "Filtro:"
	lbl_f.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	lbl_f.add_theme_font_size_override("font_size", 13)
	lbl_f.add_theme_color_override("font_color", Color(0.76, 0.80, 0.78))
	filter_row.add_child(lbl_f)

	_search_input = LineEdit.new()
	_search_input.placeholder_text = "Buscar por nombre o mapa..."
	_search_input.custom_minimum_size = Vector2(280, 30)
	_search_input.text_changed.connect(func(_t: String) -> void: _rebuild_rows())
	filter_row.add_child(_search_input)

	_hide_full_chk = CheckBox.new()
	_hide_full_chk.text = "Ocultar llenos"
	_hide_full_chk.toggled.connect(func(_on: bool) -> void: _rebuild_rows())
	filter_row.add_child(_hide_full_chk)

	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	filter_row.add_child(spacer)

	var hint_lbl := Label.new()
	hint_lbl.text = "Doble clic en una fila para entrar"
	hint_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	hint_lbl.add_theme_font_size_override("font_size", 12)
	hint_lbl.add_theme_color_override("font_color", Color(0.58, 0.64, 0.62))
	filter_row.add_child(hint_lbl)

	# Tabla principal (`Tree` con encabezados ordenables)
	var table_wrap := PanelContainer.new()
	table_wrap.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var t_sb := StyleBoxFlat.new()
	t_sb.bg_color = Color(0.09, 0.105, 0.115, 1.0)
	t_sb.border_color = Color(0.24, 0.28, 0.30, 1.0)
	t_sb.set_border_width_all(1)
	table_wrap.add_theme_stylebox_override("panel", t_sb)
	root_box.add_child(table_wrap)

	_tree = Tree.new()
	_tree.name = "ServerListTree"
	_tree.columns = 6
	_tree.hide_root = true
	_tree.column_titles_visible = true
	_tree.select_mode = Tree.SELECT_ROW
	_tree.allow_reselect = true
	_tree.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_tree.set_column_title(COL_NAME, "Servidor")
	_tree.set_column_title(COL_MAP, "Mapa")
	_tree.set_column_title(COL_MODE, "Modo")
	_tree.set_column_title(COL_PLAYERS, "Jugadores")
	_tree.set_column_title(COL_PING, "Ping")
	_tree.set_column_title(COL_TYPE, "Tipo")
	_tree.set_column_expand(COL_NAME, true)
	_tree.set_column_expand_ratio(COL_NAME, 3)
	_tree.set_column_expand(COL_MAP, true)
	_tree.set_column_expand_ratio(COL_MAP, 3)
	_tree.set_column_expand(COL_MODE, true)
	_tree.set_column_expand_ratio(COL_MODE, 1)
	_tree.set_column_expand(COL_PLAYERS, false)
	_tree.set_column_custom_minimum_width(COL_PLAYERS, 108)
	_tree.set_column_expand(COL_PING, false)
	_tree.set_column_custom_minimum_width(COL_PING, 84)
	_tree.set_column_expand(COL_TYPE, false)
	_tree.set_column_custom_minimum_width(COL_TYPE, 96)
	_tree.set_column_title_alignment(COL_NAME, HORIZONTAL_ALIGNMENT_LEFT)
	_tree.set_column_title_alignment(COL_MAP, HORIZONTAL_ALIGNMENT_LEFT)
	_tree.set_column_title_alignment(COL_MODE, HORIZONTAL_ALIGNMENT_LEFT)
	_tree.set_column_title_alignment(COL_PLAYERS, HORIZONTAL_ALIGNMENT_CENTER)
	_tree.set_column_title_alignment(COL_PING, HORIZONTAL_ALIGNMENT_RIGHT)
	_tree.set_column_title_alignment(COL_TYPE, HORIZONTAL_ALIGNMENT_CENTER)
	_tree.add_theme_font_size_override("font_size", 14)
	_tree.add_theme_font_size_override("title_button_font_size", 13)
	_tree.add_theme_constant_override("v_separation", 8)
	_tree.add_theme_color_override("font_color", Color(0.90, 0.93, 0.90))
	var sel_sb := StyleBoxFlat.new()
	sel_sb.bg_color = Color(0.24, 0.42, 0.29, 0.92)
	_tree.add_theme_stylebox_override("selected", sel_sb)
	_tree.add_theme_stylebox_override("selected_focus", sel_sb)

	_tree.item_selected.connect(_update_buttons)
	_tree.item_activated.connect(_on_join_pressed)
	_tree.column_title_clicked.connect(_on_column_clicked)
	table_wrap.add_child(_tree)

	# Barra de conexión directa (IP : Puerto) para pruebas LAN / Fase 3 Rust server
	var direct_row := HBoxContainer.new()
	direct_row.add_theme_constant_override("separation", 8)
	root_box.add_child(direct_row)

	var lbl_ip := Label.new()
	lbl_ip.text = "Conexión directa:"
	lbl_ip.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	lbl_ip.add_theme_font_size_override("font_size", 13)
	lbl_ip.add_theme_color_override("font_color", Color(0.76, 0.80, 0.78))
	direct_row.add_child(lbl_ip)

	_direct_ip_input = LineEdit.new()
	_direct_ip_input.text = "127.0.0.1"
	_direct_ip_input.placeholder_text = "IP o dominio"
	_direct_ip_input.custom_minimum_size = Vector2(180, 30)
	direct_row.add_child(_direct_ip_input)

	var lbl_colon := Label.new()
	lbl_colon.text = ":"
	lbl_colon.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	direct_row.add_child(lbl_colon)

	_direct_port_input = LineEdit.new()
	_direct_port_input.text = str(NetworkManager.PORT)
	_direct_port_input.custom_minimum_size = Vector2(72, 30)
	direct_row.add_child(_direct_port_input)

	_btn_connect_ip = Button.new()
	_btn_connect_ip.text = "Conectar IP"
	_btn_connect_ip.custom_minimum_size = Vector2(118, 30)
	_btn_connect_ip.pressed.connect(_on_direct_connect_pressed)
	direct_row.add_child(_btn_connect_ip)

	var sp2 := Control.new()
	sp2.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	direct_row.add_child(sp2)

	var lbl_master := Label.new()
	lbl_master.text = "Master (AWS/LAN):"
	lbl_master.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	lbl_master.add_theme_font_size_override("font_size", 13)
	lbl_master.add_theme_color_override("font_color", Color(0.76, 0.80, 0.78))
	direct_row.add_child(lbl_master)

	var nm_ui := get_node_or_null("/root/NetworkManager")
	_master_url_input = LineEdit.new()
	_master_url_input.text = str(nm_ui.master_server_url) if nm_ui != null else "http://127.0.0.1:8787"
	_master_url_input.placeholder_text = "http://IP_AWS:8787"
	_master_url_input.custom_minimum_size = Vector2(215, 30)
	_master_url_input.text_submitted.connect(func(_t: String) -> void: _on_apply_master_pressed())
	direct_row.add_child(_master_url_input)

	_btn_apply_master = Button.new()
	_btn_apply_master.text = "Aplicar"
	_btn_apply_master.custom_minimum_size = Vector2(78, 30)
	_btn_apply_master.pressed.connect(_on_apply_master_pressed)
	direct_row.add_child(_btn_apply_master)

	# Botones principales inferiores
	var bottom_row := HBoxContainer.new()
	bottom_row.add_theme_constant_override("separation", 10)
	root_box.add_child(bottom_row)

	_btn_back = Button.new()
	_btn_back.text = "Volver"
	_btn_back.custom_minimum_size = Vector2(120, 38)
	_btn_back.pressed.connect(_on_back_pressed)
	bottom_row.add_child(_btn_back)

	_lbl_status = Label.new()
	_lbl_status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_lbl_status.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_lbl_status.add_theme_font_size_override("font_size", 12)
	_lbl_status.add_theme_color_override("font_color", Color(0.68, 0.78, 0.72))
	bottom_row.add_child(_lbl_status)

	_btn_refresh = Button.new()
	_btn_refresh.text = "Actualizar lista"
	_btn_refresh.custom_minimum_size = Vector2(146, 38)
	_btn_refresh.pressed.connect(refresh_servers)
	bottom_row.add_child(_btn_refresh)

	_btn_join = Button.new()
	_btn_join.text = "Unirse al servidor"
	_btn_join.custom_minimum_size = Vector2(180, 38)
	var join_sb := StyleBoxFlat.new()
	join_sb.bg_color = Color(0.24, 0.50, 0.31, 1.0)
	join_sb.set_corner_radius_all(3)
	_btn_join.add_theme_stylebox_override("normal", join_sb)
	var join_hb := StyleBoxFlat.new()
	join_hb.bg_color = Color(0.30, 0.60, 0.38, 1.0)
	join_hb.set_corner_radius_all(3)
	_btn_join.add_theme_stylebox_override("hover", join_hb)
	_btn_join.pressed.connect(_on_join_pressed)
	bottom_row.add_child(_btn_join)


func refresh_servers() -> void:
	var nm := get_node_or_null("/root/NetworkManager")
	if nm != null and nm.has_method("get_server_list"):
		_servers = nm.call("get_server_list")
	else:
		_servers = []
	_rebuild_rows()

	if _http_req != null and nm != null:
		if _http_req.get_http_client_status() == HTTPClient.STATUS_DISCONNECTED:
			var url := str(nm.master_server_url).rstrip("/") + "/api/servers"
			var err := _http_req.request(url)
			if err == OK:
				_lbl_status.text = "Consultando Master Server Rust (%s)..." % str(nm.master_server_url)
				return
	_lbl_status.text = "Lista actualizada — servidor local 'prueba' disponible."


func _on_apply_master_pressed() -> void:
	var nm := get_node_or_null("/root/NetworkManager")
	if nm != null and _master_url_input != null and nm.has_method("set_master_server_url"):
		var normalized := str(nm.call("set_master_server_url", _master_url_input.text, true))
		_master_url_input.text = normalized
	refresh_servers()


func _on_master_response(result: int, response_code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	var nm := get_node_or_null("/root/NetworkManager")
	if result != HTTPRequest.RESULT_SUCCESS or response_code != 200:
		if nm != null:
			if nm.has_method("clear_master_server_list"):
				nm.call("clear_master_server_list")
			_servers = nm.call("get_server_list")
			_rebuild_rows()
		_lbl_status.text = "Master Server Rust offline — servidor local 'prueba' disponible (o usa IP directa)."
		return

	var parsed = JSON.parse_string(body.get_string_from_utf8())
	if not (parsed is Dictionary):
		return
	var srv_arr = (parsed as Dictionary).get("servers", [])
	if nm != null and srv_arr is Array:
		nm.call("set_master_server_list", srv_arr)
		_servers = nm.call("get_server_list")
		_rebuild_rows()
		_send_udp_pings(srv_arr)
		_lbl_status.text = "Conectado al Master Server Rust — %d sala(s) online + 'prueba'." % (srv_arr as Array).size()


func _send_udp_pings(srv_arr: Array) -> void:
	if _ping_udp == null:
		return
	_ping_sent_ms.clear()
	for s_raw in srv_arr:
		if not (s_raw is Dictionary):
			continue
		var s := s_raw as Dictionary
		var sid := str(s.get("id", ""))
		if sid.is_empty():
			continue
		var addr := str(s.get("address", "127.0.0.1"))
		var pport := int(s.get("ping_port", 8788))
		if _ping_udp.set_dest_address(addr, pport) == OK:
			var now_ms := int(Time.get_ticks_msec())
			_ping_sent_ms[sid] = now_ms
			var msg := "PING:%s:%d" % [sid, now_ms]
			_ping_udp.put_packet(msg.to_utf8_buffer())


func _update_server_ping(sid: String, rtt_ms: int) -> void:
	var changed := false
	for s in _servers:
		if str(s.get("id", "")) == sid:
			s["ping_ms"] = rtt_ms
			changed = true
	if changed:
		_rebuild_rows()


func _on_column_clicked(column: int, _mouse_btn: int) -> void:
	if _sort_column == column:
		_sort_ascending = not _sort_ascending
	else:
		_sort_column = column
		_sort_ascending = true
	_rebuild_rows()


func _rebuild_rows() -> void:
	_tree.clear()
	var root_item := _tree.create_item()

	var q := _search_input.text.strip_edges().to_lower() if _search_input != null else ""
	var hide_full := _hide_full_chk != null and _hide_full_chk.button_pressed

	var filtered: Array[Dictionary] = []
	for s in _servers:
		var sname := str(s.get("name", ""))
		var mname := str(s.get("map_name", s.get("map_id", "")))
		var cur := int(s.get("players", 0))
		var mx := int(s.get("max_players", 32))
		if hide_full and cur >= mx:
			continue
		if not q.is_empty() and not sname.to_lower().contains(q) and not mname.to_lower().contains(q):
			continue
		filtered.append(s)

	filtered.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var less := false
		match _sort_column:
			COL_NAME:
				less = str(a.get("name", "")).naturalnocasecmp_to(str(b.get("name", ""))) < 0
			COL_MAP:
				less = str(a.get("map_name", "")).naturalnocasecmp_to(str(b.get("map_name", ""))) < 0
			COL_MODE:
				less = str(a.get("mode", "")).naturalnocasecmp_to(str(b.get("mode", ""))) < 0
			COL_PLAYERS:
				less = int(a.get("players", 0)) < int(b.get("players", 0))
			COL_TYPE:
				less = bool(a.get("is_local_solo", false)) and not bool(b.get("is_local_solo", false))
			_:
				less = int(a.get("ping_ms", 999)) < int(b.get("ping_ms", 999))
		return less if _sort_ascending else not less
	)

	var first_item: TreeItem = null
	for s in filtered:
		var item := _tree.create_item(root_item)
		var is_local := bool(s.get("is_local_solo", false))
		var cur := int(s.get("players", 0))
		var mx := int(s.get("max_players", 32))
		var ping := int(s.get("ping_ms", 0))

		item.set_text(COL_NAME, str(s.get("name", "Sin nombre")))
		item.set_text(COL_MAP, str(s.get("map_name", s.get("map_id", "desconocido"))))
		item.set_text(COL_MODE, str(s.get("mode", "Conquista")))
		item.set_text(COL_PLAYERS, "%d / %d" % [cur, mx])
		item.set_text(COL_PING, "%d ms" % ping)
		item.set_text(COL_TYPE, "LOCAL" if is_local else "ONLINE")

		item.set_text_alignment(COL_PLAYERS, HORIZONTAL_ALIGNMENT_CENTER)
		item.set_text_alignment(COL_PING, HORIZONTAL_ALIGNMENT_RIGHT)
		item.set_text_alignment(COL_TYPE, HORIZONTAL_ALIGNMENT_CENTER)

		var ping_col := Color(0.45, 0.90, 0.50) if ping < 60 else (Color(0.95, 0.80, 0.30) if ping < 130 else Color(0.95, 0.38, 0.34))
		item.set_custom_color(COL_PING, ping_col)
		item.set_custom_color(COL_TYPE, Color(0.55, 0.86, 0.96) if is_local else Color(0.86, 0.88, 0.72))
		item.set_metadata(COL_NAME, s)
		if first_item == null:
			first_item = item

	if first_item != null:
		first_item.select(COL_NAME)

	var total_players := 0
	for s in filtered:
		total_players += int(s.get("players", 0))
	var plural := "servidor" if filtered.size() == 1 else "servidores"
	_lbl_count.text = "%d %s  ·  %d jugadores" % [filtered.size(), plural, total_players]
	_update_buttons()


func get_selected_server() -> Dictionary:
	if _tree == null:
		return {}
	var sel := _tree.get_selected()
	if sel == null:
		return {}
	var meta = sel.get_metadata(COL_NAME)
	return meta as Dictionary if meta is Dictionary else {}


func get_visible_server_count() -> int:
	if _tree == null or _tree.get_root() == null:
		return 0
	return _tree.get_root().get_child_count()


func _update_buttons() -> void:
	if _btn_join != null:
		_btn_join.disabled = get_selected_server().is_empty()


func _on_join_pressed() -> void:
	var srv := get_selected_server()
	if srv.is_empty():
		return
	var nm := get_node_or_null("/root/NetworkManager")
	if nm != null and nm.has_method("select_server"):
		nm.call("select_server", srv)
	_lbl_status.text = "Cargando '%s' (%s)..." % [str(srv.get("name", "")), str(srv.get("map_name", ""))]
	get_tree().change_scene_to_file(MATCH_SCENE_PATH)


func _on_direct_connect_pressed() -> void:
	var ip := _direct_ip_input.text.strip_edges()
	var port := _direct_port_input.text.strip_edges().to_int()
	if ip.is_empty():
		_lbl_status.text = "Introduce una IP válida."
		return
	if port <= 0 or port > 65535:
		port = NetworkManager.PORT
	var custom := {
		"id": "direct_%s_%d" % [ip, port],
		"name": "%s:%d" % [ip, port],
		"map_id": "caspian_frontier_1km",
		"map_name": "Frontera del Río (1 km²)",
		"map_path": "res://world/sector_forge/maps/caspian_frontier_1km.json",
		"mode": "Conquista",
		"players": 0,
		"max_players": 32,
		"ping_ms": 0,
		"address": ip,
		"port": port,
		"is_local_solo": false,
		"protected": false,
	}
	NetworkManager.select_server(custom)
	_lbl_status.text = "Conectando a %s:%d..." % [ip, port]
	get_tree().change_scene_to_file(MATCH_SCENE_PATH)


func _on_back_pressed() -> void:
	get_tree().change_scene_to_file(MAIN_MENU_PATH)
