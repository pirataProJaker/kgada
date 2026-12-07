extends Control
class_name CombatHud
## Overlay ligero de combate (Play Sector X):
##   - Retícula dinámica sincronizada con la dispersión real en Rust (oculta en ADS)
##   - Hitmarker codificado por color (blanco=cuerpo, cian=chaleco, dorado=headshot, rojo=baja)
##   - Flash rojo perimetral al recibir daño + etiquetas de estado (sangrado/cojera/inmune)
##   - Barras compactas de Salud, Chaleco, Casco y Estamina (esquina inferior izquierda)
##   - Contador de arma, modo (AUTO/SEMI), calibre y munición `30 / 120` (esquina inferior derecha)
##   - Pantalla de muerte con causa y cuenta regresiva de respawn

const ConsumableConfigScript = preload("res://content/consumable_config.gd")

var _player: Node = null
var _stats: PlayerStats = null
var _wc: WeaponController = null
var _inv: Inventory = null
var _bm: Node = null

var _hitmarker_timer := 0.0
var _hitmarker_color := Color.WHITE
var _hitmarker_scale := 1.0
var _damage_flash := 0.0
var _dry_fire_timer := 0.0

var _lbl_vitals: Label
var _lbl_status: Label
var _bar_hp: ColorRect
var _bar_armor: ColorRect
var _bar_stamina: ColorRect
var _vitals_panel: PanelContainer

var _weapon_panel: PanelContainer
var _lbl_weapon: Label
var _lbl_ammo: Label
var _lbl_mode: Label
var _reload_bar_bg: ColorRect
var _reload_bar_fill: ColorRect

var _death_overlay: ColorRect
var _lbl_death_title: Label
var _lbl_death_info: Label


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	grow_horizontal = Control.GROW_DIRECTION_BOTH
	grow_vertical = Control.GROW_DIRECTION_BOTH
	_build_ui()
	_bm = get_node_or_null("/root/BallisticsManager")
	if _bm != null and _bm.has_signal("hit_confirmed"):
		_bm.hit_confirmed.connect(_on_hit_confirmed)
	var im := get_node_or_null("/root/InputManager")
	if im != null:
		if im.has_signal("input_mode_changed"):
			im.connect("input_mode_changed", _apply_panel_layout)
		_apply_panel_layout(bool(im.is_touch_mode))


func _apply_panel_layout(is_touch: bool) -> void:
	if _vitals_panel == null or _weapon_panel == null:
		return
	if is_touch:
		# En Android colocamos vida y munición en la parte superior para no chocar con joystick ni disparo
		_vitals_panel.anchor_left = 0.0
		_vitals_panel.anchor_right = 0.0
		_vitals_panel.anchor_top = 0.0
		_vitals_panel.anchor_bottom = 0.0
		_vitals_panel.grow_horizontal = Control.GROW_DIRECTION_END
		_vitals_panel.grow_vertical = Control.GROW_DIRECTION_END
		_vitals_panel.offset_left = 12
		_vitals_panel.offset_top = 86
		_vitals_panel.offset_right = 216
		_vitals_panel.offset_bottom = 162

		_weapon_panel.anchor_left = 1.0
		_weapon_panel.anchor_right = 1.0
		_weapon_panel.anchor_top = 0.0
		_weapon_panel.anchor_bottom = 0.0
		_weapon_panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
		_weapon_panel.grow_vertical = Control.GROW_DIRECTION_END
		_weapon_panel.offset_left = -224
		_weapon_panel.offset_top = 86
		_weapon_panel.offset_right = -12
		_weapon_panel.offset_bottom = 162
	else:
		_vitals_panel.anchor_left = 0.0
		_vitals_panel.anchor_right = 0.0
		_vitals_panel.anchor_top = 1.0
		_vitals_panel.anchor_bottom = 1.0
		_vitals_panel.grow_horizontal = Control.GROW_DIRECTION_END
		_vitals_panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
		_vitals_panel.offset_left = 18
		_vitals_panel.offset_top = -102
		_vitals_panel.offset_right = 246
		_vitals_panel.offset_bottom = -16

		_weapon_panel.anchor_left = 1.0
		_weapon_panel.anchor_right = 1.0
		_weapon_panel.anchor_top = 1.0
		_weapon_panel.anchor_bottom = 1.0
		_weapon_panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
		_weapon_panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
		_weapon_panel.offset_left = -256
		_weapon_panel.offset_top = -102
		_weapon_panel.offset_right = -18
		_weapon_panel.offset_bottom = -16


func _build_ui() -> void:
	# Panel inferior izquierdo: Salud / Chaleco / Casco / Estamina
	_vitals_panel = PanelContainer.new()
	_vitals_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_vitals_panel.anchor_left = 0.0
	_vitals_panel.anchor_top = 1.0
	_vitals_panel.anchor_right = 0.0
	_vitals_panel.anchor_bottom = 1.0
	_vitals_panel.grow_horizontal = Control.GROW_DIRECTION_END
	_vitals_panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_vitals_panel.offset_left = 18
	_vitals_panel.offset_top = -102
	_vitals_panel.offset_right = 246
	_vitals_panel.offset_bottom = -16
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.05, 0.07, 0.10, 0.78)
	sb.border_color = Color(0.82, 0.88, 0.94, 0.18)
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(5)
	sb.set_content_margin_all(10)
	_vitals_panel.add_theme_stylebox_override("panel", sb)
	add_child(_vitals_panel)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 4)
	_vitals_panel.add_child(vbox)

	_lbl_vitals = Label.new()
	_lbl_vitals.add_theme_font_size_override("font_size", 13)
	vbox.add_child(_lbl_vitals)

	var hp_bg := ColorRect.new()
	hp_bg.custom_minimum_size = Vector2(200, 10)
	hp_bg.color = Color(0.18, 0.08, 0.08, 0.9)
	vbox.add_child(hp_bg)
	_bar_hp = ColorRect.new()
	_bar_hp.anchor_bottom = 1.0
	_bar_hp.anchor_right = 1.0
	_bar_hp.color = Color(0.24, 0.80, 0.36, 1.0)
	hp_bg.add_child(_bar_hp)

	var arm_bg := ColorRect.new()
	arm_bg.custom_minimum_size = Vector2(200, 7)
	arm_bg.color = Color(0.08, 0.12, 0.18, 0.9)
	vbox.add_child(arm_bg)
	_bar_armor = ColorRect.new()
	_bar_armor.anchor_bottom = 1.0
	_bar_armor.anchor_right = 0.0
	_bar_armor.color = Color(0.28, 0.68, 0.96, 1.0)
	arm_bg.add_child(_bar_armor)

	var sta_bg := ColorRect.new()
	sta_bg.custom_minimum_size = Vector2(200, 5)
	sta_bg.color = Color(0.14, 0.14, 0.10, 0.85)
	vbox.add_child(sta_bg)
	_bar_stamina = ColorRect.new()
	_bar_stamina.anchor_bottom = 1.0
	_bar_stamina.anchor_right = 1.0
	_bar_stamina.color = Color(0.92, 0.78, 0.24, 1.0)
	sta_bg.add_child(_bar_stamina)

	_lbl_status = Label.new()
	_lbl_status.add_theme_font_size_override("font_size", 11)
	_lbl_status.add_theme_color_override("font_color", Color(1.0, 0.55, 0.45))
	vbox.add_child(_lbl_status)

	# Panel inferior derecho: Arma / Modo / Munición
	_weapon_panel = PanelContainer.new()
	_weapon_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_weapon_panel.anchor_left = 1.0
	_weapon_panel.anchor_top = 1.0
	_weapon_panel.anchor_right = 1.0
	_weapon_panel.anchor_bottom = 1.0
	_weapon_panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_weapon_panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_weapon_panel.offset_left = -256
	_weapon_panel.offset_top = -102
	_weapon_panel.offset_right = -18
	_weapon_panel.offset_bottom = -16
	_weapon_panel.add_theme_stylebox_override("panel", sb)
	add_child(_weapon_panel)

	var wbox := VBoxContainer.new()
	wbox.add_theme_constant_override("separation", 2)
	_weapon_panel.add_child(wbox)

	_lbl_weapon = Label.new()
	_lbl_weapon.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_lbl_weapon.add_theme_font_size_override("font_size", 13)
	wbox.add_child(_lbl_weapon)

	_lbl_ammo = Label.new()
	_lbl_ammo.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_lbl_ammo.add_theme_font_size_override("font_size", 24)
	wbox.add_child(_lbl_ammo)

	_lbl_mode = Label.new()
	_lbl_mode.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_lbl_mode.add_theme_font_size_override("font_size", 11)
	_lbl_mode.add_theme_color_override("font_color", Color(0.78, 0.84, 0.90))
	wbox.add_child(_lbl_mode)

	_reload_bar_bg = ColorRect.new()
	_reload_bar_bg.custom_minimum_size = Vector2(208, 4)
	_reload_bar_bg.color = Color(0.18, 0.18, 0.20, 0.9)
	_reload_bar_bg.visible = false
	wbox.add_child(_reload_bar_bg)
	_reload_bar_fill = ColorRect.new()
	_reload_bar_fill.anchor_bottom = 1.0
	_reload_bar_fill.anchor_right = 0.0
	_reload_bar_fill.color = Color(1.0, 0.82, 0.28, 1.0)
	_reload_bar_bg.add_child(_reload_bar_fill)

	# Pantalla de muerte / respawn
	_death_overlay = ColorRect.new()
	_death_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_death_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_death_overlay.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_death_overlay.grow_vertical = Control.GROW_DIRECTION_BOTH
	_death_overlay.color = Color(0.28, 0.02, 0.02, 0.56)
	_death_overlay.visible = false
	add_child(_death_overlay)

	var dbox := VBoxContainer.new()
	dbox.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	dbox.grow_horizontal = Control.GROW_DIRECTION_BOTH
	dbox.grow_vertical = Control.GROW_DIRECTION_BOTH
	dbox.offset_left = -300
	dbox.offset_right = 300
	dbox.offset_top = -60
	dbox.offset_bottom = 60
	dbox.alignment = BoxContainer.ALIGNMENT_CENTER
	_death_overlay.add_child(dbox)

	_lbl_death_title = Label.new()
	_lbl_death_title.text = "HAS CAÍDO"
	_lbl_death_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_lbl_death_title.add_theme_font_size_override("font_size", 36)
	_lbl_death_title.add_theme_color_override("font_color", Color(1.0, 0.28, 0.24))
	dbox.add_child(_lbl_death_title)

	_lbl_death_info = Label.new()
	_lbl_death_info.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_lbl_death_info.add_theme_font_size_override("font_size", 16)
	dbox.add_child(_lbl_death_info)

	_vitals_panel.visible = false
	_weapon_panel.visible = false


func _process(delta: float) -> void:
	if not is_instance_valid(_player):
		_try_bind_local_player()
	if not is_instance_valid(_player) or _stats == null:
		_vitals_panel.visible = false
		_weapon_panel.visible = false
		_death_overlay.visible = false
		return

	_hitmarker_timer = maxf(_hitmarker_timer - delta, 0.0)
	_damage_flash = maxf(_damage_flash - delta * 2.4, 0.0)
	_dry_fire_timer = maxf(_dry_fire_timer - delta, 0.0)

	_update_vitals_ui()
	_update_weapon_ui()
	_update_death_ui()
	queue_redraw()


func _try_bind_local_player() -> void:
	var ps := get_tree().get_nodes_in_group("local_player")
	if ps.is_empty():
		return
	_player = ps[0]
	_stats = _player.get_node_or_null("PlayerStats") as PlayerStats
	_wc = _player.get_node_or_null("WeaponController") as WeaponController
	_inv = _player.get_node_or_null("Inventory") as Inventory
	if _stats != null and not _stats.damaged.is_connected(_on_local_damaged):
		_stats.damaged.connect(_on_local_damaged)
	if _wc != null and not _wc.dry_fire.is_connected(_on_dry_fire):
		_wc.dry_fire.connect(_on_dry_fire)


func _on_local_damaged(hp_dmg: float, armor_dmg: float, helm_dmg: float, _zone: int, _attacker: int, _wid: String, _pos: Vector3) -> void:
	var total := hp_dmg + (armor_dmg + helm_dmg) * 0.4
	_damage_flash = clampf(_damage_flash + clampf(total / 45.0, 0.22, 0.78), 0.0, 0.85)


func _on_dry_fire(_weapon_id: String) -> void:
	_dry_fire_timer = 0.85


func _on_hit_confirmed(attacker_peer_id: int, zone: int, _hp_dmg: float, armor_hit: bool, is_lethal: bool, _hit_pos: Vector3) -> void:
	if not is_instance_valid(_player) or attacker_peer_id != _player.get_multiplayer_authority():
		return
	_hitmarker_timer = 0.22 if is_lethal else 0.14
	if is_lethal:
		_hitmarker_color = Color(1.0, 0.22, 0.20, 1.0)
		_hitmarker_scale = 1.45
	elif zone == PlayerStats.HitZone.HEAD:
		_hitmarker_color = Color(1.0, 0.82, 0.20, 1.0)
		_hitmarker_scale = 1.25
	elif armor_hit:
		_hitmarker_color = Color(0.35, 0.78, 1.0, 1.0)
		_hitmarker_scale = 1.05
	else:
		_hitmarker_color = Color(0.96, 0.96, 0.96, 0.95)
		_hitmarker_scale = 1.0


func _update_vitals_ui() -> void:
	_vitals_panel.visible = true
	var hp_ratio := clampf(_stats.health / maxf(_stats.max_health, 1.0), 0.0, 1.0)
	_bar_hp.anchor_right = hp_ratio
	_bar_hp.color = Color(0.24, 0.80, 0.36) if hp_ratio > 0.5 else (Color(0.92, 0.68, 0.18) if hp_ratio > 0.25 else Color(0.90, 0.22, 0.20))
	_bar_armor.anchor_right = clampf(_stats.armor / PlayerStats.MAX_ARMOR, 0.0, 1.0)
	_bar_stamina.anchor_right = clampf(_stats.stamina / PlayerStats.MAX_STAMINA, 0.0, 1.0)
	_bar_stamina.color = Color(0.92, 0.36, 0.24) if _stats.stamina_exhausted else Color(0.92, 0.78, 0.24)

	var helm_str := " · CAS %d" % int(ceil(_stats.helmet)) if _stats.helmet > 0.0 else ""
	_lbl_vitals.text = "HP %d  ·  ARM %d%s" % [int(ceil(_stats.health)), int(ceil(_stats.armor)), helm_str]

	var tags: Array[String] = []
	if _stats.has_spawn_protection():
		tags.append("INMUNE %.1fs" % _stats.spawn_protection_timer)
	if _stats.is_bleeding():
		tags.append("SANGRANDO")
	if _stats.is_leg_slowed():
		tags.append("PIERNA HERIDA")
	if _player.has_method("is_crouching") and _player.is_crouching():
		tags.append("AGACHADO")
	elif _player.has_method("is_sprinting") and _player.is_sprinting():
		tags.append("SPRINT")
	_lbl_status.text = " · ".join(tags)


func _update_weapon_ui() -> void:
	var eq: WeaponConfig = _wc.get_equipped_weapon() if _wc != null else null
	if eq == null:
		if _inv != null:
			var sel := _inv.get_selected_definition()
			if sel is ConsumableConfigScript:
				var slot: Dictionary = _inv.get_slot(_inv.selected_index)
				var cnt := int(slot.get("count", 0))
				_weapon_panel.visible = true
				_lbl_weapon.text = str(sel.display_name)
				_lbl_ammo.text = "x%d" % cnt
				_lbl_ammo.add_theme_color_override("font_color", Color(0.55, 0.94, 0.66))
				var im_c := get_node_or_null("/root/InputManager")
				var hint_prefix := "[BOTÓN USAR]" if (im_c != null and bool(im_c.is_touch_mode)) else "[CLIC IZQ]"
				_lbl_mode.text = "%s %s" % [hint_prefix, str(sel.get("use_label"))]
				_reload_bar_bg.visible = false
				return
		_weapon_panel.visible = false
		return
	_weapon_panel.visible = true
	_lbl_weapon.text = eq.display_name
	var in_clip := _wc.get_ammo()
	var res := _wc.get_reserve_ammo()
	_lbl_ammo.text = "%d / %d" % [in_clip, res]
	if in_clip == 0 and res == 0:
		_lbl_ammo.add_theme_color_override("font_color", Color(1.0, 0.28, 0.24))
	elif in_clip <= maxi(1, int(eq.clip_size * 0.25)):
		_lbl_ammo.add_theme_color_override("font_color", Color(1.0, 0.78, 0.24))
	else:
		_lbl_ammo.add_theme_color_override("font_color", Color(0.96, 0.97, 0.98))

	if _wc.is_reloading():
		_lbl_mode.text = "RECARGANDO... (%s)" % eq.ammo_caliber
		_reload_bar_bg.visible = true
		_reload_bar_fill.anchor_right = _wc.get_reload_progress()
	elif _dry_fire_timer > 0.0:
		_lbl_mode.text = "SIN MUNICIÓN (%s)" % eq.ammo_caliber
		_reload_bar_bg.visible = false
	else:
		var mode_str := "AUTO [B]" if (_wc.is_auto_mode() and eq.select_fire) else ("SEMI [B]" if eq.select_fire else "SEMI")
		var sup_str := " · SIL" if eq.is_suppressed else ""
		_lbl_mode.text = "%s · %s%s" % [mode_str, eq.ammo_caliber.to_upper(), sup_str]
		_reload_bar_bg.visible = false


func _update_death_ui() -> void:
	_death_overlay.visible = _stats.is_dead
	if not _stats.is_dead:
		return
	var zone_txt := PlayerStats.zone_name(_stats.last_hit_zone)
	var cause := "caída" if _stats.last_weapon_id == "fall" else ("impacto en %s" % zone_txt)
	var t_left: float = _player.get_respawn_time_left() if _player.has_method("get_respawn_time_left") else 0.0
	if t_left > 0.05:
		_lbl_death_info.text = "Eliminado por %s — Reapareciendo en %.1f s..." % [cause, t_left]
	else:
		var im_d := get_node_or_null("/root/InputManager")
		var resp_hint := "Toca REAPARECER" if (im_d != null and bool(im_d.is_touch_mode)) else "Pulsa ESPACIO o R para reaparecer"
		_lbl_death_info.text = "Eliminado por %s — %s" % [cause, resp_hint]


func _draw() -> void:
	if not is_instance_valid(_player) or _stats == null:
		return
	var center := size * 0.5

	# Borde rojo suave al recibir daño
	if _damage_flash > 0.01:
		var col := Color(0.92, 0.08, 0.06, _damage_flash * 0.45)
		var border := 22.0
		draw_rect(Rect2(0, 0, size.x, border), col)
		draw_rect(Rect2(0, size.y - border, size.x, border), col)
		draw_rect(Rect2(0, border, border, size.y - border * 2.0), col)
		draw_rect(Rect2(size.x - border, border, border, size.y - border * 2.0), col)

	# Retícula dinámica por dispersión (se tiñe al detectar enemigo con Aim Assist / Auto-Fire en móvil)
	var im_r := get_node_or_null("/root/InputManager")
	var touch_now := im_r != null and bool(im_r.is_touch_mode)
	var locked_enemy := touch_now and bool(im_r.assist_target_locked)
	var locked_head := locked_enemy and bool(im_r.assist_target_is_head)
	var auto_firing := touch_now and bool(im_r.assist_auto_firing)
	if not _stats.is_dead and _wc != null and _wc.get_equipped_weapon() != null:
		if not _wc.is_aiming():
			var spread := _wc.get_current_spread_deg()
			var gap := clampf(5.0 + spread * 9.5, 5.0, 56.0)
			var tick_len := 7.0
			var c := Color(1.0, 0.84, 0.22, 0.96) if locked_head else (Color(1.0, 0.34, 0.24, 0.95) if locked_enemy else Color(0.96, 0.98, 0.95, 0.85))
			draw_line(center + Vector2(-gap - tick_len, 0), center + Vector2(-gap, 0), c, 2.0 if locked_enemy else 1.8)
			draw_line(center + Vector2(gap, 0), center + Vector2(gap + tick_len, 0), c, 2.0 if locked_enemy else 1.8)
			draw_line(center + Vector2(0, -gap - tick_len), center + Vector2(0, -gap), c, 2.0 if locked_enemy else 1.8)
			draw_line(center + Vector2(0, gap), center + Vector2(0, gap + tick_len), c, 2.0 if locked_enemy else 1.8)
			draw_circle(center, 2.0 if locked_enemy else 1.4, c)
			if auto_firing:
				draw_arc(center, gap * 0.72, 0.0, TAU, 20, Color(1.0, 0.38, 0.24, 0.55), 1.4)
		elif locked_enemy:
			var ac := Color(1.0, 0.84, 0.22, 0.85) if locked_head else Color(1.0, 0.36, 0.26, 0.80)
			draw_circle(center, 2.2, ac)

	# Hitmarker en X
	if _hitmarker_timer > 0.0:
		var alpha := clampf(_hitmarker_timer / 0.14, 0.0, 1.0)
		var hc := Color(_hitmarker_color.r, _hitmarker_color.g, _hitmarker_color.b, alpha)
		var d0 := 5.0 * _hitmarker_scale
		var d1 := 12.0 * _hitmarker_scale
		for sx: float in [-1.0, 1.0]:
			for sy: float in [-1.0, 1.0]:
				draw_line(center + Vector2(sx * d0, sy * d0), center + Vector2(sx * d1, sy * d1), hc, 2.2)
