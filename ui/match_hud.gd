extends CanvasLayer
class_name MatchHud
## HUD táctico de partida Conquista (`SectorForge`):
##   - Barra superior compacta: `ALFA 250 | [A][B][C][D][E][F][G] | 250 BRAVO` + reloj
##   - Indicador contextual de captura al entrar en una bandera
##   - Aviso contextual `[E] Reabastecer` junto a estaciones de suministros + toast de consumibles
##   - Marcador compacto con tecla `TAB`
##   - Banner de fin de ronda con cuenta regresiva

var _mode: Node = null
var _local_player: Node3D = null
var _server_name: String = "prueba"
var _map_name: String = "Frontera del Río"

var _lbl_alpha: Label
var _lbl_bravo: Label
var _lbl_timer: Label
var _flag_boxes: Array[Dictionary] = [] # {id, panel, label, sb}

var _cap_panel: PanelContainer
var _lbl_cap: Label
var _cap_fill: ColorRect

var _prompt_panel: PanelContainer
var _lbl_prompt: Label

var _toast_label: Label
var _toast_timer: float = 0.0

var _score_panel: PanelContainer
var _score_tree: Tree
var _lbl_score_header: Label
var _force_scoreboard: bool = false

var _end_panel: PanelContainer
var _lbl_end_title: Label
var _lbl_end_sub: Label


func _ready() -> void:
	layer = 5
	_build_ui()


func setup(mode_node: Node, server_name: String, map_name: String) -> void:
	_mode = mode_node
	_server_name = server_name
	_map_name = map_name
	_rebuild_flag_pills()
	if _lbl_score_header != null:
		_lbl_score_header.text = "%s  ·  %s  ·  CONQUISTA" % [_server_name.to_upper(), _map_name]


func bind_local_player(player: Node3D) -> void:
	_local_player = player
	var cc := player.get_node_or_null("ConsumableController")
	if cc != null:
		if cc.has_signal("consumable_used") and not cc.is_connected("consumable_used", _on_consumable_used):
			cc.connect("consumable_used", _on_consumable_used)
		if cc.has_signal("consumable_rejected") and not cc.is_connected("consumable_rejected", _on_consumable_rejected):
			cc.connect("consumable_rejected", _on_consumable_rejected)


func show_toast(text: String, color: Color = Color(0.55, 0.96, 0.68), duration: float = 2.4) -> void:
	if _toast_label == null:
		return
	_toast_label.text = text
	_toast_label.add_theme_color_override("font_color", color)
	_toast_label.visible = true
	_toast_timer = duration


func set_scoreboard_forced(visible_override: bool) -> void:
	_force_scoreboard = visible_override


func _on_consumable_used(dname: String, summary: String) -> void:
	show_toast("%s: %s" % [dname, summary], Color(0.52, 0.96, 0.65), 2.3)


func _on_consumable_rejected(reason: String) -> void:
	show_toast(reason, Color(1.0, 0.78, 0.34), 1.5)


func _build_ui() -> void:
	var root_ctrl := Control.new()
	root_ctrl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root_ctrl.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root_ctrl.grow_horizontal = Control.GROW_DIRECTION_BOTH
	root_ctrl.grow_vertical = Control.GROW_DIRECTION_BOTH
	add_child(root_ctrl)

	# 1. Barra superior compacta de tickets y banderas
	var top_panel := PanelContainer.new()
	top_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top_panel.anchor_left = 0.5
	top_panel.anchor_right = 0.5
	top_panel.anchor_top = 0.0
	top_panel.anchor_bottom = 0.0
	top_panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	top_panel.offset_top = 12
	var top_sb := StyleBoxFlat.new()
	top_sb.bg_color = Color(0.05, 0.07, 0.10, 0.78)
	top_sb.border_color = Color(0.82, 0.88, 0.94, 0.20)
	top_sb.set_border_width_all(1)
	top_sb.set_corner_radius_all(5)
	top_sb.set_content_margin_all(7)
	top_sb.content_margin_left = 14
	top_sb.content_margin_right = 14
	top_panel.add_theme_stylebox_override("panel", top_sb)
	root_ctrl.add_child(top_panel)

	var hbox := HBoxContainer.new()
	hbox.name = "TopRow"
	hbox.add_theme_constant_override("separation", 10)
	hbox.alignment = BoxContainer.ALIGNMENT_CENTER
	top_panel.add_child(hbox)

	_lbl_alpha = Label.new()
	_lbl_alpha.text = "ALFA 250"
	_lbl_alpha.add_theme_font_size_override("font_size", 15)
	_lbl_alpha.add_theme_color_override("font_color", Color(0.40, 0.76, 1.0))
	hbox.add_child(_lbl_alpha)

	var flags_row := HBoxContainer.new()
	flags_row.name = "FlagsRow"
	flags_row.add_theme_constant_override("separation", 5)
	hbox.add_child(flags_row)

	_lbl_bravo = Label.new()
	_lbl_bravo.text = "250 BRAVO"
	_lbl_bravo.add_theme_font_size_override("font_size", 15)
	_lbl_bravo.add_theme_color_override("font_color", Color(1.0, 0.44, 0.38))
	hbox.add_child(_lbl_bravo)

	_lbl_timer = Label.new()
	_lbl_timer.text = "00:00"
	_lbl_timer.add_theme_font_size_override("font_size", 12)
	_lbl_timer.add_theme_color_override("font_color", Color(0.76, 0.82, 0.86))
	hbox.add_child(_lbl_timer)

	# 2. Barra de captura de bandera (justo debajo de la barra superior)
	_cap_panel = PanelContainer.new()
	_cap_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_cap_panel.anchor_left = 0.5
	_cap_panel.anchor_right = 0.5
	_cap_panel.anchor_top = 0.0
	_cap_panel.anchor_bottom = 0.0
	_cap_panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_cap_panel.offset_top = 58
	_cap_panel.add_theme_stylebox_override("panel", top_sb)
	_cap_panel.visible = false
	root_ctrl.add_child(_cap_panel)

	var cv := VBoxContainer.new()
	cv.add_theme_constant_override("separation", 4)
	_cap_panel.add_child(cv)

	_lbl_cap = Label.new()
	_lbl_cap.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_lbl_cap.add_theme_font_size_override("font_size", 13)
	cv.add_child(_lbl_cap)

	var cbg := ColorRect.new()
	cbg.custom_minimum_size = Vector2(240, 8)
	cbg.color = Color(0.14, 0.16, 0.20, 0.95)
	cv.add_child(cbg)
	_cap_fill = ColorRect.new()
	_cap_fill.anchor_bottom = 1.0
	_cap_fill.anchor_right = 0.0
	_cap_fill.color = Color(0.36, 0.74, 1.0)
	cbg.add_child(_cap_fill)

	# 3. Prompt contextual `[E] Reabastecer` (centro-bajo, sobre el hotbar)
	_prompt_panel = PanelContainer.new()
	_prompt_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_prompt_panel.anchor_left = 0.5
	_prompt_panel.anchor_right = 0.5
	_prompt_panel.anchor_top = 1.0
	_prompt_panel.anchor_bottom = 1.0
	_prompt_panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_prompt_panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_prompt_panel.offset_bottom = -96
	_prompt_panel.add_theme_stylebox_override("panel", top_sb)
	_prompt_panel.visible = false
	root_ctrl.add_child(_prompt_panel)

	_lbl_prompt = Label.new()
	_lbl_prompt.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_lbl_prompt.add_theme_font_size_override("font_size", 14)
	_lbl_prompt.add_theme_color_override("font_color", Color(0.98, 0.92, 0.58))
	_prompt_panel.add_child(_lbl_prompt)

	# 4. Toast de acción (consumible usado / bandera capturada)
	_toast_label = Label.new()
	_toast_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_toast_label.anchor_left = 0.5
	_toast_label.anchor_right = 0.5
	_toast_label.anchor_top = 1.0
	_toast_label.anchor_bottom = 1.0
	_toast_label.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_toast_label.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_toast_label.offset_bottom = -134
	_toast_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_toast_label.add_theme_font_size_override("font_size", 15)
	_toast_label.add_theme_color_override("font_outline_color", Color(0.0, 0.0, 0.0, 0.85))
	_toast_label.add_theme_constant_override("outline_size", 3)
	_toast_label.visible = false
	root_ctrl.add_child(_toast_label)

	# 5. Marcador TAB
	_score_panel = PanelContainer.new()
	_score_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_score_panel.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	_score_panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_score_panel.grow_vertical = Control.GROW_DIRECTION_BOTH
	_score_panel.offset_left = -310
	_score_panel.offset_right = 310
	_score_panel.offset_top = -195
	_score_panel.offset_bottom = 135
	var s_sb := StyleBoxFlat.new()
	s_sb.bg_color = Color(0.06, 0.08, 0.10, 0.90)
	s_sb.border_color = Color(0.42, 0.56, 0.48, 0.85)
	s_sb.set_border_width_all(1)
	s_sb.set_corner_radius_all(5)
	s_sb.set_content_margin_all(14)
	_score_panel.add_theme_stylebox_override("panel", s_sb)
	_score_panel.visible = false
	root_ctrl.add_child(_score_panel)

	var sv := VBoxContainer.new()
	sv.add_theme_constant_override("separation", 8)
	_score_panel.add_child(sv)

	_lbl_score_header = Label.new()
	_lbl_score_header.text = "PRUEBA  ·  CONQUISTA"
	_lbl_score_header.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_lbl_score_header.add_theme_font_size_override("font_size", 16)
	_lbl_score_header.add_theme_color_override("font_color", Color(0.88, 0.95, 0.88))
	sv.add_child(_lbl_score_header)

	_score_tree = Tree.new()
	_score_tree.columns = 5
	_score_tree.hide_root = true
	_score_tree.column_titles_visible = true
	_score_tree.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_score_tree.set_column_title(0, "Jugador")
	_score_tree.set_column_title(1, "Equipo")
	_score_tree.set_column_title(2, "Bajas")
	_score_tree.set_column_title(3, "Muertes")
	_score_tree.set_column_title(4, "Capturas")
	_score_tree.set_column_expand(0, true)
	_score_tree.set_column_expand_ratio(0, 3)
	for ci in [1, 2, 3, 4]:
		_score_tree.set_column_expand(ci, false)
		_score_tree.set_column_custom_minimum_width(ci, 84)
		_score_tree.set_column_title_alignment(ci, HORIZONTAL_ALIGNMENT_CENTER)
	_score_tree.add_theme_font_size_override("font_size", 13)
	sv.add_child(_score_tree)

	var shint := Label.new()
	shint.text = "Mantén [TAB] para ver marcador  ·  [T] Chat / [/help] Comandos  ·  [ESC] Pausa"
	shint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	shint.add_theme_font_size_override("font_size", 11)
	shint.add_theme_color_override("font_color", Color(0.65, 0.72, 0.75))
	sv.add_child(shint)

	# 6. Banner fin de ronda
	_end_panel = PanelContainer.new()
	_end_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_end_panel.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	_end_panel.offset_left = -260
	_end_panel.offset_right = 260
	_end_panel.offset_top = -70
	_end_panel.offset_bottom = 70
	_end_panel.add_theme_stylebox_override("panel", s_sb)
	_end_panel.visible = false
	root_ctrl.add_child(_end_panel)

	var ev := VBoxContainer.new()
	ev.alignment = BoxContainer.ALIGNMENT_CENTER
	_end_panel.add_child(ev)
	_lbl_end_title = Label.new()
	_lbl_end_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_lbl_end_title.add_theme_font_size_override("font_size", 30)
	ev.add_child(_lbl_end_title)
	_lbl_end_sub = Label.new()
	_lbl_end_sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_lbl_end_sub.add_theme_font_size_override("font_size", 14)
	ev.add_child(_lbl_end_sub)


func _rebuild_flag_pills() -> void:
	var flags_row := find_child("FlagsRow", true, false) as HBoxContainer
	if flags_row == null:
		return
	for c in flags_row.get_children():
		c.queue_free()
	_flag_boxes.clear()
	if _mode == null:
		return
	var flags_arr: Array = _mode.get("flags")
	for f_raw in flags_arr:
		var f: Dictionary = f_raw
		var p := PanelContainer.new()
		p.custom_minimum_size = Vector2(26, 24)
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(0.26, 0.28, 0.30, 0.9)
		sb.set_corner_radius_all(3)
		p.add_theme_stylebox_override("panel", sb)
		var lbl := Label.new()
		lbl.text = str(f["id"])
		lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		lbl.add_theme_font_size_override("font_size", 12)
		p.add_child(lbl)
		flags_row.add_child(p)
		_flag_boxes.append({"id": str(f["id"]), "panel": p, "label": lbl, "sb": sb})


func _process(delta: float) -> void:
	if _toast_timer > 0.0:
		_toast_timer = maxf(_toast_timer - delta, 0.0)
		if _toast_timer <= 0.0:
			_toast_label.visible = false

	if _mode == null:
		return

	_lbl_alpha.text = "ALFA %d" % int(_mode.get("tickets_alpha"))
	_lbl_bravo.text = "%d BRAVO" % int(_mode.get("tickets_bravo"))
	var sec := int(_mode.get("round_elapsed"))
	_lbl_timer.text = "%02d:%02d" % [sec / 60, sec % 60]

	var flags_arr: Array = _mode.get("flags")
	for i in mini(flags_arr.size(), _flag_boxes.size()):
		var f: Dictionary = flags_arr[i]
		var box: Dictionary = _flag_boxes[i]
		var sb: StyleBoxFlat = box["sb"] as StyleBoxFlat
		var owner_t := int(f["owner"])
		var contested := bool(f["contested"])
		if contested:
			sb.bg_color = Color(0.86, 0.66, 0.16, 0.95)
		elif owner_t == 1:
			sb.bg_color = Color(0.18, 0.48, 0.86, 0.95)
		elif owner_t == 2:
			sb.bg_color = Color(0.80, 0.24, 0.22, 0.95)
		else:
			sb.bg_color = Color(0.28, 0.30, 0.32, 0.85)

	# Indicador de captura si el jugador está dentro de una bandera
	if is_instance_valid(_local_player):
		var cur_flag: Dictionary = _mode.call("get_flag_at_position", _local_player.global_position)
		if cur_flag.is_empty():
			_cap_panel.visible = false
		else:
			_cap_panel.visible = true
			var prog := float(cur_flag["progress"])
			var pct := int(round(absf(prog) * 100.0))
			var state_txt := "DISPUTADA" if bool(cur_flag["contested"]) else ("ALFA" if prog > 0.05 else ("BRAVO" if prog < -0.05 else "NEUTRAL"))
			_lbl_cap.text = "Bandera %s — %s  (%s %d%%)" % [str(cur_flag["id"]), str(cur_flag["name"]), state_txt, pct]
			_cap_fill.anchor_right = clampf(absf(prog), 0.0, 1.0)
			_cap_fill.color = Color(0.92, 0.72, 0.20) if bool(cur_flag["contested"]) else (Color(0.32, 0.72, 1.0) if prog >= 0.0 else Color(0.96, 0.36, 0.32))
		_update_supply_prompt()
	else:
		_cap_panel.visible = false
		_prompt_panel.visible = false

	# Marcador TAB
	var chat_open := Chat != null and Chat.has_method("is_open") and bool(Chat.is_open())
	var want_tab := _force_scoreboard or (not chat_open and not get_tree().paused and Input.is_physical_key_pressed(KEY_TAB))
	_score_panel.visible = want_tab
	_toast_label.visible = _toast_timer > 0.0 and not want_tab
	if want_tab:
		_refresh_scoreboard()

	# Fin de ronda
	var over := bool(_mode.get("is_round_over"))
	_end_panel.visible = over
	if over:
		var w := int(_mode.get("winner_team"))
		_lbl_end_title.text = "VICTORIA ALFA" if w == 1 else ("VICTORIA BRAVO" if w == 2 else "EMPATE")
		_lbl_end_title.add_theme_color_override("font_color", Color(0.40, 0.78, 1.0) if w == 1 else (Color(1.0, 0.42, 0.36) if w == 2 else Color(0.95, 0.88, 0.55)))
		_lbl_end_sub.text = "Nueva ronda en %.1f s..." % float(_mode.get("restart_timer"))


func _update_supply_prompt() -> void:
	var best_text := ""
	var best_d2 := 3.6 * 3.6
	for s_raw in get_tree().get_nodes_in_group("supply_stations"):
		if not (s_raw is Node3D):
			continue
		var sn := s_raw as Node3D
		var d2 := _local_player.global_position.distance_squared_to(sn.global_position)
		if d2 <= best_d2:
			best_d2 = d2
			best_text = str(sn.call("get_prompt_text")) if sn.has_method("get_prompt_text") else "[E] Suministros"
	_prompt_panel.visible = not best_text.is_empty()
	if _prompt_panel.visible:
		_lbl_prompt.text = best_text


func _refresh_scoreboard() -> void:
	_score_tree.clear()
	var root_it := _score_tree.create_item()
	var rows: Array = _mode.call("get_sorted_scoreboard")
	for r_raw in rows:
		var r: Dictionary = r_raw
		var it := _score_tree.create_item(root_it)
		var tid := int(r["team"])
		it.set_text(0, str(r["name"]))
		it.set_text(1, "ALFA" if tid == 1 else ("BRAVO" if tid == 2 else "FFA"))
		it.set_text(2, str(int(r["kills"])))
		it.set_text(3, str(int(r["deaths"])))
		it.set_text(4, str(int(r["captures"])))
		for ci in [1, 2, 3, 4]:
			it.set_text_alignment(ci, HORIZONTAL_ALIGNMENT_CENTER)
		var col := Color(0.48, 0.80, 1.0) if tid == 1 else (Color(1.0, 0.50, 0.44) if tid == 2 else Color(0.9, 0.9, 0.9))
		it.set_custom_color(1, col)
