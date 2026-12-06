extends CanvasLayer
class_name TeamSelectOverlay
## Ventana previa de selección de equipo y apodo al entrar a una sala (`SectorMatch`).
## Permite elegir **Equipo ALFA (Azul)** o **Equipo BRAVO (Rojo)** y confirmar apodo
## antes de spawnear en el campo de batalla.

signal team_selected(player_name: String, team_id: int)

var _chosen_team: int = 1
var _name_input: LineEdit
var _btn_alpha: Button
var _btn_bravo: Button
var _btn_deploy: Button
var _lbl_counts: Label
var _lbl_map: Label

var _sb_alpha_normal: StyleBoxFlat
var _sb_alpha_active: StyleBoxFlat
var _sb_bravo_normal: StyleBoxFlat
var _sb_bravo_active: StyleBoxFlat


func _ready() -> void:
	layer = 20
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_build_ui()
	_select_team(1)


func setup(server_name: String, map_name: String, default_name: String, alpha_count: int = 0, bravo_count: int = 0) -> void:
	if _lbl_map != null:
		_lbl_map.text = "Servidor: %s  ·  Mapa: %s  ·  Modo: Conquista" % [server_name, map_name]
	if _name_input != null and not default_name.is_empty():
		_name_input.text = default_name
	update_team_counts(alpha_count, bravo_count)


func update_team_counts(alpha_count: int, bravo_count: int) -> void:
	if _btn_alpha != null:
		_btn_alpha.text = "EQUIPO ALFA (AZUL)\n%d jugadores · M16 / Beretta M9" % alpha_count
	if _btn_bravo != null:
		_btn_bravo.text = "EQUIPO BRAVO (ROJO)\n%d jugadores · AK-47 / Beretta M9" % bravo_count
	if _lbl_counts != null:
		_lbl_counts.text = "Elige tu bando antes de desplegar"


func _build_ui() -> void:
	var dim := ColorRect.new()
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.color = Color(0.03, 0.05, 0.07, 0.72)
	add_child(dim)

	var panel := PanelContainer.new()
	panel.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	panel.grow_vertical = Control.GROW_DIRECTION_BOTH
	panel.offset_left = -280
	panel.offset_right = 280
	panel.offset_top = -195
	panel.offset_bottom = 195
	var psb := StyleBoxFlat.new()
	psb.bg_color = Color(0.09, 0.11, 0.13, 0.97)
	psb.border_color = Color(0.35, 0.56, 0.44, 0.90)
	psb.set_border_width_all(2)
	psb.set_corner_radius_all(6)
	psb.set_content_margin_all(20)
	panel.add_theme_stylebox_override("panel", psb)
	add_child(panel)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 12)
	panel.add_child(vbox)

	var title := Label.new()
	title.text = "DESPLIEGUE TÁCTICO"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 22)
	title.add_theme_color_override("font_color", Color(0.90, 0.96, 0.88))
	vbox.add_child(title)

	_lbl_map = Label.new()
	_lbl_map.text = "Servidor: prueba  ·  Mapa: Frontera del Río"
	_lbl_map.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_lbl_map.add_theme_font_size_override("font_size", 12)
	_lbl_map.add_theme_color_override("font_color", Color(0.68, 0.76, 0.78))
	vbox.add_child(_lbl_map)

	var name_row := HBoxContainer.new()
	name_row.add_theme_constant_override("separation", 10)
	vbox.add_child(name_row)

	var lbl_n := Label.new()
	lbl_n.text = "Apodo:"
	lbl_n.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	lbl_n.add_theme_font_size_override("font_size", 14)
	name_row.add_child(lbl_n)

	_name_input = LineEdit.new()
	_name_input.text = "Soldado"
	_name_input.max_length = 20
	_name_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_name_input.custom_minimum_size = Vector2(0, 34)
	name_row.add_child(_name_input)

	_lbl_counts = Label.new()
	_lbl_counts.text = "Elige tu bando antes de desplegar"
	_lbl_counts.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_lbl_counts.add_theme_font_size_override("font_size", 13)
	_lbl_counts.add_theme_color_override("font_color", Color(0.78, 0.84, 0.86))
	vbox.add_child(_lbl_counts)

	var teams_row := HBoxContainer.new()
	teams_row.add_theme_constant_override("separation", 12)
	vbox.add_child(teams_row)

	_sb_alpha_normal = _make_card_sb(Color(0.10, 0.20, 0.34, 0.85), Color(0.24, 0.48, 0.78, 0.65), 1)
	_sb_alpha_active = _make_card_sb(Color(0.15, 0.34, 0.60, 0.98), Color(0.45, 0.80, 1.0, 1.0), 3)
	_sb_bravo_normal = _make_card_sb(Color(0.32, 0.11, 0.11, 0.85), Color(0.76, 0.28, 0.26, 0.65), 1)
	_sb_bravo_active = _make_card_sb(Color(0.56, 0.17, 0.16, 0.98), Color(1.0, 0.48, 0.42, 1.0), 3)

	_btn_alpha = Button.new()
	_btn_alpha.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_btn_alpha.custom_minimum_size = Vector2(240, 88)
	_btn_alpha.add_theme_font_size_override("font_size", 13)
	_btn_alpha.pressed.connect(func() -> void: _select_team(1))
	teams_row.add_child(_btn_alpha)

	_btn_bravo = Button.new()
	_btn_bravo.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_btn_bravo.custom_minimum_size = Vector2(240, 88)
	_btn_bravo.add_theme_font_size_override("font_size", 13)
	_btn_bravo.pressed.connect(func() -> void: _select_team(2))
	teams_row.add_child(_btn_bravo)

	_btn_deploy = Button.new()
	_btn_deploy.text = "DESPLEGAR"
	_btn_deploy.custom_minimum_size = Vector2(0, 44)
	_btn_deploy.add_theme_font_size_override("font_size", 16)
	var dep_sb := _make_card_sb(Color(0.22, 0.52, 0.30, 1.0), Color(0.52, 0.90, 0.60, 1.0), 1)
	_btn_deploy.add_theme_stylebox_override("normal", dep_sb)
	_btn_deploy.add_theme_stylebox_override("hover", _make_card_sb(Color(0.28, 0.62, 0.36, 1.0), Color(0.65, 1.0, 0.72, 1.0), 1))
	_btn_deploy.pressed.connect(_on_deploy_pressed)
	vbox.add_child(_btn_deploy)


func _select_team(team_id: int) -> void:
	_chosen_team = team_id
	_btn_alpha.add_theme_stylebox_override("normal", _sb_alpha_active if team_id == 1 else _sb_alpha_normal)
	_btn_alpha.add_theme_stylebox_override("hover", _sb_alpha_active)
	_btn_bravo.add_theme_stylebox_override("normal", _sb_bravo_active if team_id == 2 else _sb_bravo_normal)
	_btn_bravo.add_theme_stylebox_override("hover", _sb_bravo_active)


func _on_deploy_pressed() -> void:
	var pname := _name_input.text.strip_edges() if _name_input != null else "Soldado"
	if pname.is_empty():
		pname = "Soldado"
	team_selected.emit(pname, _chosen_team)
	queue_free()


static func _make_card_sb(bg: Color, border: Color, bw: int) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(bw)
	sb.set_corner_radius_all(4)
	sb.set_content_margin_all(10)
	return sb
