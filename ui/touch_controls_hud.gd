extends CanvasLayer
class_name TouchControlsHud
## Overlay táctil completo para Android/móvil + Panel rápido (⚙ arriba-izq) + Editor drag & drop.
##
## Características:
##   - 16 controles vectoriales dibujados con `_draw()` (nítidos en cualquier DPI, sin emojis rotos).
##   - Multi-touch real por `event.index` (+ soporte mouse al forzar modo táctil en PC / editor).
##   - Joystick dinámico o fijo con **auto-sprint** al empujar arriba y **sprint-lock**.
##   - Botón `fire_right` inteligente (DISPARAR / USAR / PONER / GOLPE) + **girar cámara al disparar**.
##   - Botón `fire_left` secundario (ideal 2–4 dedos), `quick_heal` (+), `weapon_swap` (⇄),
##     `interact` contextual `[E]`, `reload` con arco de progreso, `fire_mode` AUTO/SEMI.
##   - Botón pequeño `⚙` arriba a la izquierda -> menú rápido de asistencias + **Editor de Layout**.

const ConsumableConfigScript = preload("res://content/consumable_config.gd")
const MOUSE_FINGER_ID := -99
const BASE_JOYSTICK_RADIUS := 64.0
const SPRINT_THRESHOLD_Y := -0.84
const SPRINT_LOCK_RATIO := 1.28

const BASE_RADII := {
	"settings": 22.0,
	"share_logs": 20.0,
	"chat": 20.0,
	"scoreboard": 20.0,
	"pause": 22.0,
	"joystick": BASE_JOYSTICK_RADIUS,
	"fire_right": 42.0,
	"fire_left": 33.0,
	"ads": 33.0,
	"jump": 30.0,
	"crouch": 28.0,
	"reload": 28.0,
	"fire_mode": 23.0,
	"interact": 31.0,
	"quick_heal": 27.0,
	"weapon_swap": 26.0,
	"inventory": 24.0,
}

const CONTROL_DRAW_ORDER: Array[String] = [
	"joystick", "fire_left", "inventory", "quick_heal",
	"fire_right", "ads", "jump", "crouch", "reload", "fire_mode",
	"interact", "weapon_swap", "settings", "share_logs", "chat", "scoreboard", "pause",
]

var _canvas: Control = null
var _quick_panel_wrap: Control = null
var _quick_scroll_vbox: VBoxContainer = null
var _editor_bar: PanelContainer = null
var _editor_lbl_sel: Label = null
var _editor_scale_slider: HSlider = null
var _editor_scale_val: Label = null
var _editor_opacity_slider: HSlider = null
var _editor_opacity_val: Label = null
var _editor_vis_chk: CheckButton = null
var _editor_snap_chk: CheckButton = null
var _editor_bar_at_top: bool = true
var _respawn_btn: Button = null

var _layout: Dictionary = {}
var _editor_draft: Dictionary = {}
var _editor_active: bool = false
var _editor_selected_id: String = "fire_right"
var _editor_drag_finger: int = -1000
var _editor_drag_offset: Vector2 = Vector2.ZERO
var _editor_snap_grid: bool = false
var _quick_open: bool = false
var _scoreboard_toggled: bool = false

# Tracking multi-touch: finger_id -> {kind, id, last_pos, start_pos}
var _fingers: Dictionary = {}
var _pressed_controls: Dictionary = {} # control_id -> int (conteo de dedos)
var _joy_finger: int = -1000
var _joy_origin: Vector2 = Vector2.ZERO
var _joy_current: Vector2 = Vector2.ZERO
var _sprint_locked: bool = false

# Referencias cacheadas al jugador local
var _player: Node3D = null
var _stats: PlayerStats = null
var _wc: WeaponController = null
var _inv: Inventory = null
var _ic: Node = null
var _cc: Node = null
var _mc: Node = null
var _pc: Node = null
var _match_hud: Node = null
var _interact_prompt: String = ""
var _prompt_timer: float = 0.0
var _pulse_time: float = 0.0
var _standalone_editor_mode: bool = false


func _ready() -> void:
	layer = 15
	process_mode = Node.PROCESS_MODE_ALWAYS
	_build_canvas()
	_build_respawn_button()
	_build_quick_settings_panel()
	_build_editor_bar()
	_reload_layout()

	var im := get_node_or_null("/root/InputManager")
	if im != null:
		im.has_active_touch_hud = true
		if im.has_signal("input_mode_changed"):
			im.connect("input_mode_changed", _on_input_mode_changed)

	var sm := get_node_or_null("/root/SettingsManager")
	if sm != null:
		if sm.has_signal("touch_layout_changed"):
			sm.connect("touch_layout_changed", _reload_layout)
		if sm.has_signal("mobile_settings_changed"):
			sm.connect("mobile_settings_changed", _on_mobile_settings_changed)
		if sm.has_signal("touch_editor_requested"):
			sm.connect("touch_editor_requested", open_layout_editor)

	_update_visibility()


func _exit_tree() -> void:
	var im := get_node_or_null("/root/InputManager")
	if im != null:
		im.has_active_touch_hud = false
		im.is_touch_layout_editing = false
		im.is_touch_quick_menu_open = false


func _on_input_mode_changed(_is_touch: bool) -> void:
	_clear_all_fingers()
	if not _is_touch and _quick_open:
		_close_quick_settings()
	_update_visibility()


func _on_mobile_settings_changed() -> void:
	_reload_layout()
	if _canvas != null:
		_canvas.queue_redraw()
	_update_visibility()


func _reload_layout() -> void:
	var sm := get_node_or_null("/root/SettingsManager")
	if sm != null and sm.has_method("get_all_touch_layouts"):
		_layout = sm.call("get_all_touch_layouts")
	if _canvas != null:
		_canvas.queue_redraw()


func _build_canvas() -> void:
	_canvas = Control.new()
	_canvas.name = "TouchCanvas"
	_canvas.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_canvas.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_canvas.grow_vertical = Control.GROW_DIRECTION_BOTH
	_canvas.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_canvas.draw.connect(_on_canvas_draw)
	add_child(_canvas)


func _build_respawn_button() -> void:
	_respawn_btn = Button.new()
	_respawn_btn.name = "TouchRespawnButton"
	_respawn_btn.text = "REAPARECER"
	_respawn_btn.anchor_left = 0.5
	_respawn_btn.anchor_right = 0.5
	_respawn_btn.anchor_top = 0.68
	_respawn_btn.anchor_bottom = 0.68
	_respawn_btn.offset_left = -120
	_respawn_btn.offset_right = 120
	_respawn_btn.offset_top = -28
	_respawn_btn.offset_bottom = 28
	_respawn_btn.add_theme_font_size_override("font_size", 18)
	var sb := _make_sb(Color(0.20, 0.58, 0.30, 0.94), Color(0.55, 0.96, 0.65, 1.0), 2, 8)
	_respawn_btn.add_theme_stylebox_override("normal", sb)
	_respawn_btn.add_theme_stylebox_override("hover", _make_sb(Color(0.26, 0.68, 0.36, 0.98), Color(0.72, 1.0, 0.80, 1.0), 2, 8))
	_respawn_btn.pressed.connect(func() -> void:
		var im := get_node_or_null("/root/InputManager")
		if im != null:
			im.touch_respawn_just_pressed = true
	)
	_respawn_btn.visible = false
	add_child(_respawn_btn)


func _process(delta: float) -> void:
	_pulse_time += delta
	_bind_local_player_if_needed()
	_update_visibility()

	if not visible:
		return

	if _editor_active:
		_canvas.queue_redraw()
		return

	# Actualizar prompt interactuable cada ~0.12 s para ahorrar raycasts en móvil
	_prompt_timer -= delta
	if _prompt_timer <= 0.0:
		_prompt_timer = 0.12
		_interact_prompt = ""
		if is_instance_valid(_ic) and _ic.has_method("get_current_interactable_prompt"):
			_interact_prompt = str(_ic.call("get_current_interactable_prompt"))

	# Mostrar botón grande REAPARECER si está muerto y listo para respawn manual
	if _respawn_btn != null:
		var show_respawn := false
		if is_instance_valid(_player) and _stats != null and _stats.is_dead and not _quick_open:
			var auto_r := bool(_player.get("auto_respawn"))
			var t_left: float = float(_player.call("get_respawn_time_left")) if _player.has_method("get_respawn_time_left") else 1.0
			show_respawn = auto_r and t_left <= 0.05
		_respawn_btn.visible = show_respawn

	# Mantener movimiento de sprint-lock si está activado
	var im := get_node_or_null("/root/InputManager")
	if im != null and _joy_finger == -1000 and _sprint_locked:
		if _stats != null and _stats.is_dead:
			_sprint_locked = false
			im.call("set_touch_move_vector", Vector2.ZERO, false)
		else:
			im.call("set_touch_move_vector", Vector2(0.0, -1.0), true)

	_canvas.queue_redraw()


func _bind_local_player_if_needed() -> void:
	if is_instance_valid(_player):
		return
	_player = null
	_stats = null
	_wc = null
	_inv = null
	_ic = null
	_cc = null
	_mc = null
	_pc = null
	_match_hud = null
	_scoreboard_toggled = false
	_sprint_locked = false
	var list := get_tree().get_nodes_in_group("local_player")
	if list.is_empty():
		return
	_player = list[0] as Node3D
	if _player == null:
		return
	_stats = _player.get_node_or_null("PlayerStats") as PlayerStats
	_wc = _player.get_node_or_null("WeaponController") as WeaponController
	_inv = _player.get_node_or_null("Inventory") as Inventory
	_ic = _player.get_node_or_null("InteractController")
	_cc = _player.get_node_or_null("ConsumableController")
	_mc = _player.get_node_or_null("MeleeController")
	_pc = _player.get_node_or_null("PlacementController")
	var smatch := get_tree().get_first_node_in_group("sector_match")
	if smatch != null:
		_match_hud = smatch.get("match_hud") as Node


func _is_overlay_blocking_gameplay() -> bool:
	if get_tree().paused:
		return true
	var chat := get_node_or_null("/root/Chat")
	if chat != null and chat.has_method("is_open") and bool(chat.call("is_open")):
		return true
	var hud := get_node_or_null("/root/Hud")
	if hud != null and hud.has_method("is_inventory_open") and bool(hud.call("is_inventory_open")):
		return true
	var smatch := get_tree().get_first_node_in_group("sector_match")
	if smatch != null and bool(smatch.get("_pending_team_select")):
		return true
	return false


func _update_visibility() -> void:
	if _editor_active:
		layer = 40
		visible = true
		_canvas.visible = true
		_editor_bar.visible = true
		_quick_panel_wrap.visible = false
		return

	if _quick_open:
		layer = 40
		visible = true
		_canvas.visible = true
		_editor_bar.visible = false
		_quick_panel_wrap.visible = true
		return

	layer = 15

	var im := get_node_or_null("/root/InputManager")
	var touch_on := im != null and bool(im.is_touch_mode)
	var has_player := is_instance_valid(_player)
	var blocked := _is_overlay_blocking_gameplay()
	var should_show := touch_on and has_player and not blocked

	if not should_show and not _fingers.is_empty():
		_clear_all_fingers()
	visible = should_show
	if _canvas != null:
		_canvas.visible = should_show
	if _editor_bar != null:
		_editor_bar.visible = false
	if _quick_panel_wrap != null:
		_quick_panel_wrap.visible = false


# =============================================================================
# Entrada Multi-Touch + Soporte Mouse para Editor / Vista Previa en PC
# =============================================================================

func _input(event: InputEvent) -> void:
	if not visible:
		return
	if _quick_open:
		if event is InputEventKey and event.pressed and (event as InputEventKey).keycode == KEY_ESCAPE:
			_close_quick_settings()
			get_viewport().set_input_as_handled()
		return

	if _editor_active:
		_handle_editor_input(event)
		return

	var im := get_node_or_null("/root/InputManager")
	if im == null or not im.is_touch_mode:
		return

	if event is InputEventScreenTouch:
		var st := event as InputEventScreenTouch
		if st.pressed:
			if _on_pointer_down(st.index, st.position):
				get_viewport().set_input_as_handled()
		else:
			if _on_pointer_up(st.index):
				get_viewport().set_input_as_handled()
	elif event is InputEventScreenDrag:
		var sd := event as InputEventScreenDrag
		if _on_pointer_move(sd.index, sd.position):
			get_viewport().set_input_as_handled()
	elif im.call("is_touch_mouse_preview_enabled"):
		if event is InputEventMouseButton:
			var mb := event as InputEventMouseButton
			if mb.button_index == MOUSE_BUTTON_LEFT:
				if mb.pressed:
					if _on_pointer_down(MOUSE_FINGER_ID, mb.position):
						get_viewport().set_input_as_handled()
				else:
					if _on_pointer_up(MOUSE_FINGER_ID):
						get_viewport().set_input_as_handled()
		elif event is InputEventMouseMotion:
			if _fingers.has(MOUSE_FINGER_ID):
				if _on_pointer_move(MOUSE_FINGER_ID, (event as InputEventMouseMotion).position):
					get_viewport().set_input_as_handled()


func _is_point_over_hotbar(pos: Vector2) -> bool:
	var hud := get_node_or_null("/root/Hud")
	if hud == null:
		return false
	var hb := hud.get_node_or_null("Hotbar") as Control
	if hb == null or not hb.visible:
		return false
	return hb.get_global_rect().grow(4.0).has_point(pos)


func _is_point_over_respawn(pos: Vector2) -> bool:
	return _respawn_btn != null and _respawn_btn.visible and _respawn_btn.get_global_rect().has_point(pos)


func _on_pointer_down(finger_id: int, pos: Vector2) -> bool:
	if _is_point_over_hotbar(pos) or _is_point_over_respawn(pos):
		return false

	# 1. Revisar botones en orden inverso al dibujo (los de arriba primero)
	var hit_id := _hit_test_control(pos, _layout, false)
	if not hit_id.is_empty():
		if hit_id == "joystick":
			_begin_joystick(finger_id, pos, false)
			return true
		_fingers[finger_id] = {"kind": "control", "id": hit_id, "last_pos": pos, "start_pos": pos}
		_pressed_controls[hit_id] = int(_pressed_controls.get(hit_id, 0)) + 1
		_on_control_pressed(hit_id)
		return true

	# 2. Área abierta: mitad izquierda = joystick dinámico (si está activo), derecha = rotar cámara
	var vp_size := _get_vp_size()
	var sm := get_node_or_null("/root/SettingsManager")
	var dyn_joy := bool(sm.call("get_mobile_setting", "dynamic_joystick", true)) if sm != null else true
	if pos.x < vp_size.x * 0.44 and pos.y > vp_size.y * 0.22 and dyn_joy and _joy_finger == -1000:
		_begin_joystick(finger_id, pos, true)
		return true

	# Rotar cámara (también permite girar desde la izquierda si ya hay un dedo en el joystick)
	_fingers[finger_id] = {"kind": "look", "id": "", "last_pos": pos, "start_pos": pos}
	return true


func _on_pointer_move(finger_id: int, pos: Vector2) -> bool:
	if not _fingers.has(finger_id):
		return false
	var f: Dictionary = _fingers[finger_id]
	var kind := str(f["kind"])
	var prev: Vector2 = f["last_pos"] as Vector2
	var delta := pos - prev
	f["last_pos"] = pos
	_fingers[finger_id] = f

	if kind == "joystick":
		_joy_current = pos
		_update_joystick_output()
		return true
	elif kind == "look":
		var im := get_node_or_null("/root/InputManager")
		if im != null:
			var is_ads := _wc != null and _wc.is_aiming()
			im.call("emit_touch_look", delta, is_ads)
		return true
	elif kind == "control":
		var cid := str(f["id"])
		# Permitir girar la cámara mientras mantienes el botón de disparo derecho o ADS
		if cid == "fire_right" or cid == "ads":
			var sm := get_node_or_null("/root/SettingsManager")
			var allow_drag := bool(sm.call("get_mobile_setting", "aim_while_firing", true)) if sm != null else true
			if allow_drag and delta.length_squared() > 0.0:
				var im := get_node_or_null("/root/InputManager")
				if im != null:
					var is_ads := _wc != null and _wc.is_aiming()
					im.call("emit_touch_look", delta, is_ads)
		return true
	return false


func _on_pointer_up(finger_id: int) -> bool:
	if not _fingers.has(finger_id):
		return false
	var f: Dictionary = _fingers[finger_id]
	_fingers.erase(finger_id)
	var kind := str(f["kind"])
	if kind == "joystick":
		_end_joystick()
		return true
	elif kind == "control":
		var cid := str(f["id"])
		var next_cnt := maxi(int(_pressed_controls.get(cid, 1)) - 1, 0)
		_pressed_controls[cid] = next_cnt
		if next_cnt == 0:
			_on_control_released(cid)
		return true
	return true


func _begin_joystick(finger_id: int, pos: Vector2, dynamic_origin: bool) -> void:
	_joy_finger = finger_id
	_sprint_locked = false
	if dynamic_origin:
		_joy_origin = pos
	else:
		_joy_origin = _get_control_center("joystick", _layout)
	_joy_current = pos
	_fingers[finger_id] = {"kind": "joystick", "id": "joystick", "last_pos": pos, "start_pos": pos}
	_update_joystick_output()


func _update_joystick_output() -> void:
	var radius := _get_control_radius("joystick", _layout)
	var offset := _joy_current - _joy_origin
	var norm := offset.limit_length(radius) / maxf(radius, 1.0)
	if norm.length() < 0.08:
		norm = Vector2.ZERO
	var sm := get_node_or_null("/root/SettingsManager")
	var auto_sprint := bool(sm.call("get_mobile_setting", "auto_sprint", true)) if sm != null else true
	var want_sprint := auto_sprint and norm.y <= SPRINT_THRESHOLD_Y
	var im := get_node_or_null("/root/InputManager")
	if im != null:
		im.call("set_touch_move_vector", norm, want_sprint)


func _end_joystick() -> void:
	var radius := _get_control_radius("joystick", _layout)
	var offset := _joy_current - _joy_origin
	var sm := get_node_or_null("/root/SettingsManager")
	var auto_sprint := bool(sm.call("get_mobile_setting", "auto_sprint", true)) if sm != null else true
	# Si soltó muy arriba del anillo, activar sprint-lock cómodo para recorrer mapas grandes (1 km²)
	if auto_sprint and offset.y < -radius * SPRINT_LOCK_RATIO and absf(offset.x) < radius * 0.55:
		_sprint_locked = true
		_joy_finger = -1000
		var im_l := get_node_or_null("/root/InputManager")
		if im_l != null:
			im_l.call("set_touch_move_vector", Vector2(0.0, -1.0), true)
		return

	_joy_finger = -1000
	_sprint_locked = false
	var im := get_node_or_null("/root/InputManager")
	if im != null:
		im.call("set_touch_move_vector", Vector2.ZERO, false)


func _clear_all_fingers() -> void:
	_fingers.clear()
	_pressed_controls.clear()
	_joy_finger = -1000
	_sprint_locked = false
	var im := get_node_or_null("/root/InputManager")
	if im != null:
		im.call("clear_touch_inputs")


func _on_control_pressed(cid: String) -> void:
	var im := get_node_or_null("/root/InputManager")
	var sm := get_node_or_null("/root/SettingsManager")
	if im != null:
		im.call("trigger_haptic", 12, 0.25)

	match cid:
		"settings":
			_open_quick_settings()
		"share_logs":
			_share_game_logs()
		"pause":
			_trigger_pause()
		"chat":
			var chat := get_node_or_null("/root/Chat")
			if chat != null and chat.has_method("_open"):
				chat.call_deferred("_open", "")
		"scoreboard":
			_scoreboard_toggled = not _scoreboard_toggled
			if is_instance_valid(_match_hud) and _match_hud.has_method("set_scoreboard_forced"):
				_match_hud.call("set_scoreboard_forced", _scoreboard_toggled)
		"inventory":
			var hud := get_node_or_null("/root/Hud")
			if hud != null and hud.has_method("toggle_inventory_from_touch"):
				hud.call("toggle_inventory_from_touch")
		"fire_right":
			var mode := _get_primary_action_kind()
			if mode == "consumable":
				if is_instance_valid(_cc) and _cc.has_method("try_use_selected"):
					_cc.call("try_use_selected")
			elif mode == "placeable":
				if is_instance_valid(_pc) and _pc.has_method("try_place_from_touch"):
					_pc.call("try_place_from_touch")
			elif mode == "melee":
				if is_instance_valid(_mc) and _mc.has_method("try_attack_from_touch"):
					_mc.call("try_attack_from_touch")
			else:
				var one_tap := bool(sm.call("get_mobile_setting", "one_tap_ads_fire", false)) if sm != null else false
				if im != null:
					im.touch_fire_held = true
					im.touch_fire_just_pressed = true
					if one_tap:
						im.touch_ads_fire_held = true
		"fire_left":
			if im != null:
				im.touch_fire_held = true
				im.touch_fire_just_pressed = true
		"ads":
			if im != null:
				var ads_mode := int(sm.call("get_mobile_setting", "ads_mode", 0)) if sm != null else 0
				if ads_mode == 1: # Hold
					im.touch_ads_active = true
				else: # Toggle
					im.touch_ads_active = not im.touch_ads_active
		"jump":
			if im != null:
				im.touch_jump_held = true
				im.touch_jump_just_pressed = true
				if im.touch_crouch_active:
					im.touch_crouch_active = false
		"crouch":
			if im != null:
				im.touch_crouch_active = not im.touch_crouch_active
				if im.touch_crouch_active:
					_sprint_locked = false
		"reload":
			if im != null:
				im.touch_reload_just_pressed = true
		"fire_mode":
			if im != null:
				im.touch_fire_mode_just_pressed = true
		"interact":
			if im != null:
				im.touch_interact_just_pressed = true
		"quick_heal":
			_trigger_quick_heal()
		"weapon_swap":
			_trigger_weapon_swap()


func _on_control_released(cid: String) -> void:
	var im := get_node_or_null("/root/InputManager")
	var sm := get_node_or_null("/root/SettingsManager")
	if im == null:
		return
	match cid:
		"fire_right":
			im.touch_ads_fire_held = false
			if int(_pressed_controls.get("fire_left", 0)) == 0:
				im.touch_fire_held = false
		"fire_left":
			if int(_pressed_controls.get("fire_right", 0)) == 0:
				im.touch_fire_held = false
		"ads":
			var ads_mode := int(sm.call("get_mobile_setting", "ads_mode", 0)) if sm != null else 0
			if ads_mode == 1:
				im.touch_ads_active = false
		"jump":
			im.touch_jump_held = false


func _trigger_pause() -> void:
	var cur := get_tree().current_scene
	if cur != null:
		var pm := cur.get_node_or_null("PauseMenu")
		if pm != null and pm.has_method("pause_game"):
			pm.call("pause_game")
			return
	_open_quick_settings()


## Usa automáticamente botiquín (si falta bastante vida) o vendaje con 1 toque sin perder tu arma.
func _trigger_quick_heal() -> void:
	if not is_instance_valid(_inv) or not is_instance_valid(_cc) or _stats == null or _stats.is_dead:
		return
	var prefer_medkit := (_stats.max_health - _stats.health) >= 42.0 and not _stats.is_bleeding()
	var order: Array[String] = ["core/medkit", "core/bandage"] if prefer_medkit else ["core/bandage", "core/medkit"]
	var found_slot := -1
	for item_id in order:
		for i in _inv.hotbar_size:
			var sl: Dictionary = _inv.get_slot(i)
			var def = sl.get("definition", null)
			if def is ObjectDefinition and (def as ObjectDefinition).id == item_id and int(sl.get("count", 0)) > 0:
				found_slot = i
				break
		if found_slot >= 0:
			break
	if found_slot < 0:
		if is_instance_valid(_match_hud) and _match_hud.has_method("show_toast"):
			_match_hud.call("show_toast", "Sin vendajes ni botiquín", Color(1.0, 0.72, 0.34), 1.4)
		return
	var prev_slot := _inv.selected_index
	_inv.select_hotbar_slot(found_slot)
	_cc.call("try_use_selected")
	_inv.select_hotbar_slot(prev_slot)


## Alterna al instante entre las armas presentes en el hotbar (ej. M16 <-> Beretta M9).
func _trigger_weapon_swap() -> void:
	if not is_instance_valid(_inv):
		return
	var weapon_slots: Array[int] = []
	for i in _inv.hotbar_size:
		var sl: Dictionary = _inv.get_slot(i)
		if sl.get("definition", null) is WeaponConfig:
			weapon_slots.append(i)
	if weapon_slots.is_empty():
		return
	var pos_in := weapon_slots.find(_inv.selected_index)
	var next_idx := weapon_slots[0] if pos_in < 0 else weapon_slots[(pos_in + 1) % weapon_slots.size()]
	_inv.select_hotbar_slot(next_idx)


func _get_primary_action_kind() -> String:
	if not is_instance_valid(_inv):
		return "weapon"
	var def := _inv.get_selected_definition()
	if def == null:
		return "melee"
	if def is WeaponConfig:
		return "weapon"
	if def is ConsumableConfigScript:
		return "consumable"
	return "placeable"


func _count_heal_items() -> int:
	if not is_instance_valid(_inv):
		return 0
	var total := 0
	for i in _inv.hotbar_size:
		var sl: Dictionary = _inv.get_slot(i)
		var def = sl.get("definition", null)
		if def is ObjectDefinition:
			var did := (def as ObjectDefinition).id
			if did == "core/bandage" or did == "core/medkit":
				total += int(sl.get("count", 0))
	return total


# =============================================================================
# Geometría y Hit-Test
# =============================================================================

func _get_vp_size() -> Vector2:
	if _canvas != null and _canvas.size.x > 10.0 and _canvas.size.y > 10.0:
		return _canvas.size
	var vp := get_viewport()
	return vp.get_visible_rect().size if vp != null else Vector2(1280.0, 720.0)


func _get_ui_scale_factor() -> float:
	var s := _get_vp_size()
	return clampf(minf(s.x / 1280.0, s.y / 720.0), 0.72, 1.35)


func _get_control_center(cid: String, layout_dict: Dictionary) -> Vector2:
	var e: Dictionary = layout_dict.get(cid, {"x": 0.5, "y": 0.5})
	var vp := _get_vp_size()
	return Vector2(float(e.get("x", 0.5)) * vp.x, float(e.get("y", 0.5)) * vp.y)


func _get_control_radius(cid: String, layout_dict: Dictionary) -> float:
	var e: Dictionary = layout_dict.get(cid, {"scale": 1.0})
	var base_r := float(BASE_RADII.get(cid, 28.0))
	return base_r * float(e.get("scale", 1.0)) * _get_ui_scale_factor()


func _is_control_shown(cid: String, layout_dict: Dictionary, in_editor: bool) -> bool:
	var e: Dictionary = layout_dict.get(cid, {"visible": true})
	if in_editor:
		return true # en el editor se ven todos (los ocultos salen atenuados/tachados)
	if not bool(e.get("visible", true)):
		return false
	if cid == "scoreboard" and not is_instance_valid(_match_hud):
		return false
	if cid == "fire_mode":
		var eq: WeaponConfig = _wc.get_equipped_weapon() if is_instance_valid(_wc) else null
		return eq != null and eq.select_fire
	return true


func _hit_test_control(pos: Vector2, layout_dict: Dictionary, in_editor: bool) -> String:
	for i in range(CONTROL_DRAW_ORDER.size() - 1, -1, -1):
		var cid := CONTROL_DRAW_ORDER[i]
		if not _is_control_shown(cid, layout_dict, in_editor):
			continue
		var c := _get_control_center(cid, layout_dict)
		var r := _get_control_radius(cid, layout_dict) * (1.14 if not in_editor else 1.18)
		if pos.distance_squared_to(c) <= r * r:
			return cid
	return ""


# =============================================================================
# Dibujo Vectorial (_draw)
# =============================================================================

func _on_canvas_draw() -> void:
	var vp := _get_vp_size()
	var active_layout := _editor_draft if _editor_active else _layout
	var sm := get_node_or_null("/root/SettingsManager")
	var global_op := float(sm.call("get_mobile_setting", "global_opacity", 0.80)) if sm != null else 0.80
	var font := ThemeDB.fallback_font

	if _editor_active:
		# Fondo tenue si se abrió desde el menú principal (sin jugador en mundo)
		var bg_alpha := 0.78 if _standalone_editor_mode else 0.36
		_canvas.draw_rect(Rect2(Vector2.ZERO, vp), Color(0.04, 0.06, 0.08, bg_alpha))
		# Cuadrícula táctica de referencia
		var step_x := vp.x * 0.04
		var step_y := vp.y * 0.04
		var gc := Color(0.55, 0.85, 0.72, 0.14 if _editor_snap_grid else 0.07)
		var gx := step_x
		while gx < vp.x:
			_canvas.draw_line(Vector2(gx, 0), Vector2(gx, vp.y), gc, 1.0)
			gx += step_x
		var gy := step_y
		while gy < vp.y:
			_canvas.draw_line(Vector2(0, gy), Vector2(vp.x, gy), gc, 1.0)
			gy += step_y
		# Mira central de referencia
		var ctr := vp * 0.5
		_canvas.draw_circle(ctr, 3.0, Color(0.85, 0.95, 0.90, 0.35))
		_canvas.draw_arc(ctr, 18.0, 0.0, TAU, 24, Color(0.85, 0.95, 0.90, 0.22), 1.2)
		if _standalone_editor_mode:
			# Silueta de referencia del Hotbar inferior (solo cuando no hay hotbar real en pantalla)
			var hb_rect := Rect2(vp.x * 0.5 - 220.0, vp.y - 60.0, 440.0, 48.0)
			_canvas.draw_rect(hb_rect, Color(0.3, 0.4, 0.45, 0.16))
			_canvas.draw_rect(hb_rect, Color(0.6, 0.75, 0.80, 0.28), false, 1.2)
			_canvas.draw_string(font, Vector2(vp.x * 0.5 - 52.0, vp.y - 32.0), "HOTBAR (1-9)", HORIZONTAL_ALIGNMENT_CENTER, -1, 12, Color(0.8, 0.9, 0.92, 0.45))

	# Dibujar indicador sutil de Auto-Disparo durante partida
	if not _editor_active and sm != null:
		var af_mode := int(sm.call("get_mobile_setting", "auto_fire_mode", 2))
		if af_mode > 0:
			var im := get_node_or_null("/root/InputManager")
			var locked := im != null and bool(im.assist_target_locked)
			var firing := im != null and bool(im.assist_auto_firing)
			var tag := "AUTO-FIRE: ON" if af_mode == 2 else "AUTO-FIRE: ADS"
			if firing:
				tag = "AUTO-DISPARANDO"
			var col_bg := Color(0.68, 0.14, 0.10, 0.72) if firing else (Color(0.60, 0.34, 0.08, 0.62) if locked else Color(0.06, 0.10, 0.12, 0.48))
			var col_txt := Color(1.0, 0.90, 0.85, 0.95) if (firing or locked) else Color(0.62, 0.88, 0.72, 0.76)
			var pr := Rect2(vp.x * 0.5 - 64.0, 62.0 if is_instance_valid(_match_hud) else 14.0, 128.0, 20.0)
			_canvas.draw_rect(pr, col_bg)
			_canvas.draw_string(font, Vector2(pr.position.x + 6.0, pr.position.y + 14.0), tag, HORIZONTAL_ALIGNMENT_CENTER, pr.size.x - 12.0, 10, col_txt)

	# Dibujar todos los controles
	for cid in CONTROL_DRAW_ORDER:
		if not _is_control_shown(cid, active_layout, _editor_active):
			continue
		var entry: Dictionary = active_layout.get(cid, {})
		var is_vis := bool(entry.get("visible", true))
		var base_op := float(entry.get("opacity", 0.85))
		var alpha := (base_op * global_op) if not _editor_active else (base_op if is_vis else 0.24)
		var r := _get_control_radius(cid, active_layout)
		var center := _get_control_center(cid, active_layout)

		if cid == "joystick":
			_draw_joystick(center, r, alpha, font)
		else:
			_draw_action_button(cid, center, r, alpha, font)

		if _editor_active:
			var is_sel := (cid == _editor_selected_id)
			var ring_col := Color(0.32, 0.98, 0.56, 0.98) if is_sel else Color(0.86, 0.92, 0.96, 0.42)
			_canvas.draw_arc(center, r + (5.0 if is_sel else 2.0), 0.0, TAU, 36, ring_col, 2.6 if is_sel else 1.2)
			if not is_vis:
				_canvas.draw_line(center - Vector2(r * 0.6, r * 0.6), center + Vector2(r * 0.6, r * 0.6), Color(1.0, 0.35, 0.32, 0.85), 2.5)
				_canvas.draw_line(center + Vector2(-r * 0.6, r * 0.6), center + Vector2(r * 0.6, -r * 0.6), Color(1.0, 0.35, 0.32, 0.85), 2.5)


func _draw_joystick(rest_center: Vector2, r: float, alpha: float, font: Font) -> void:
	var active := (_joy_finger != -1000) and not _editor_active
	var origin := _joy_origin if active else rest_center
	var knob := origin
	var sprint_active := _sprint_locked and not _editor_active
	if active:
		var off := _joy_current - _joy_origin
		knob = origin + off.limit_length(r * 0.82)
		if off.y < -r * 0.84:
			sprint_active = true
	elif sprint_active:
		knob = origin + Vector2(0.0, -r * 0.82)

	var bg := Color(0.06, 0.09, 0.11, 0.34 * alpha)
	var ring := Color(0.35, 0.94, 0.58, 0.88 * alpha) if sprint_active else Color(0.88, 0.94, 0.96, (0.58 if active else 0.36) * alpha)
	_canvas.draw_circle(origin, r, bg)
	_canvas.draw_arc(origin, r, 0.0, TAU, 44, ring, 2.4)
	_canvas.draw_arc(origin, r * 0.42, 0.0, TAU, 28, Color(1, 1, 1, 0.14 * alpha), 1.0)

	# Marcas direccionales sutiles
	for d: Vector2 in [Vector2.UP, Vector2.DOWN, Vector2.LEFT, Vector2.RIGHT]:
		var p0: Vector2 = origin + d * (r * 0.78)
		var p1: Vector2 = origin + d * (r * 0.90)
		_canvas.draw_line(p0, p1, Color(1, 1, 1, 0.25 * alpha), 1.6)

	# Indicador superior de Auto-Sprint / Sprint-Lock
	var sm := get_node_or_null("/root/SettingsManager")
	var auto_sp := bool(sm.call("get_mobile_setting", "auto_sprint", true)) if sm != null else true
	if auto_sp and (active or sprint_active or _editor_active):
		var sp_pos := origin + Vector2(0.0, -r * 1.24)
		var sp_col := Color(0.28, 0.95, 0.52, 0.92 * alpha) if sprint_active else Color(0.75, 0.85, 0.88, 0.46 * alpha)
		_canvas.draw_arc(sp_pos, 11.0, 0.0, TAU, 20, sp_col, 1.8)
		_canvas.draw_line(sp_pos + Vector2(-4, 2), sp_pos + Vector2(0, -4), sp_col, 2.0)
		_canvas.draw_line(sp_pos + Vector2(0, -4), sp_pos + Vector2(4, 2), sp_col, 2.0)
		if sprint_active:
			_canvas.draw_string(font, sp_pos + Vector2(-26, -15), "SPRINT", HORIZONTAL_ALIGNMENT_CENTER, 52.0, 10, sp_col)

	# Perilla interior
	var kr := r * 0.39
	_canvas.draw_circle(knob, kr, Color(0.26, 0.78, 0.46, 0.62 * alpha) if sprint_active else Color(0.86, 0.92, 0.95, (0.58 if active else 0.40) * alpha))
	_canvas.draw_arc(knob, kr, 0.0, TAU, 28, Color(1, 1, 1, 0.82 * alpha), 2.0)


func _draw_action_button(cid: String, c: Vector2, r: float, alpha: float, font: Font) -> void:
	var pressed := int(_pressed_controls.get(cid, 0)) > 0 and not _editor_active
	var im := get_node_or_null("/root/InputManager")

	var bg_col := Color(0.07, 0.10, 0.13, (0.76 if pressed else 0.46) * alpha)
	var border_col := Color(0.86, 0.92, 0.96, (0.95 if pressed else 0.50) * alpha)
	var icon_col := Color(0.95, 0.98, 0.99, 0.94 * alpha)
	var label := ""
	var sub_badge := ""

	match cid:
		"fire_right":
			var kind := _get_primary_action_kind()
			if kind == "consumable":
				bg_col = Color(0.14, 0.52, 0.26, (0.86 if pressed else 0.62) * alpha)
				border_col = Color(0.45, 0.98, 0.62, 0.92 * alpha)
				label = "USAR"
			elif kind == "placeable":
				bg_col = Color(0.14, 0.42, 0.62, (0.86 if pressed else 0.62) * alpha)
				border_col = Color(0.45, 0.85, 1.0, 0.92 * alpha)
				label = "PONER"
			elif kind == "melee":
				bg_col = Color(0.58, 0.34, 0.12, (0.86 if pressed else 0.60) * alpha)
				border_col = Color(1.0, 0.76, 0.38, 0.92 * alpha)
				label = "GOLPE"
			else:
				var af := im != null and bool(im.assist_auto_firing)
				bg_col = Color(0.76, 0.20, 0.14, (0.88 if (pressed or af) else 0.58) * alpha)
				border_col = Color(1.0, 0.56, 0.36, 0.95 * alpha)
				label = "FIRE"
		"fire_left":
			bg_col = Color(0.68, 0.22, 0.15, (0.85 if pressed else 0.48) * alpha)
			border_col = Color(1.0, 0.58, 0.40, 0.88 * alpha)
		"ads":
			var aiming := is_instance_valid(_wc) and _wc.is_aiming() and not _editor_active
			if aiming:
				bg_col = Color(0.14, 0.46, 0.66, 0.78 * alpha)
				border_col = Color(0.42, 0.88, 1.0, 0.98 * alpha)
			label = "ADS"
		"crouch":
			var cr := im != null and bool(im.touch_crouch_active) and not _editor_active
			if cr:
				bg_col = Color(0.20, 0.50, 0.32, 0.76 * alpha)
				border_col = Color(0.48, 0.96, 0.66, 0.96 * alpha)
		"reload":
			if is_instance_valid(_wc) and not _editor_active:
				var eq: WeaponConfig = _wc.get_equipped_weapon()
				if eq != null and _wc.get_ammo() <= maxi(1, int(eq.clip_size * 0.25)) and not _wc.is_reloading():
					var p := 0.5 + 0.5 * sin(_pulse_time * 7.0)
					border_col = Color(1.0, 0.78, 0.24, lerpf(0.55, 1.0, p) * alpha)
		"fire_mode":
			var is_auto := is_instance_valid(_wc) and _wc.is_auto_mode()
			label = "AUTO" if is_auto else "SEMI"
			if is_auto:
				border_col = Color(0.96, 0.82, 0.32, 0.85 * alpha)
		"interact":
			if not _interact_prompt.is_empty() and not _editor_active:
				var p := 0.5 + 0.5 * sin(_pulse_time * 6.0)
				bg_col = Color(0.16, 0.58, 0.30, lerpf(0.68, 0.90, p) * alpha)
				border_col = Color(0.52, 1.0, 0.68, 0.98 * alpha)
				label = "E"
			else:
				bg_col.a *= 0.55 if not _editor_active else 1.0
				border_col.a *= 0.55 if not _editor_active else 1.0
				icon_col.a *= 0.60 if not _editor_active else 1.0
				label = "E"
		"quick_heal":
			var hcnt := _count_heal_items()
			sub_badge = "x%d" % hcnt if hcnt > 0 else "0"
			if hcnt > 0 and _stats != null and (_stats.health < 62.0 or _stats.is_bleeding()) and not _editor_active:
				var p := 0.5 + 0.5 * sin(_pulse_time * 6.5)
				bg_col = Color(0.16, 0.54, 0.28, lerpf(0.55, 0.86, p) * alpha)
				border_col = Color(0.45, 1.0, 0.60, 0.98 * alpha)
			elif hcnt == 0 and not _editor_active:
				icon_col.a *= 0.40
		"scoreboard":
			if _scoreboard_toggled and not _editor_active:
				bg_col = Color(0.20, 0.45, 0.62, 0.78 * alpha)
				border_col = Color(0.50, 0.88, 1.0, 0.96 * alpha)
		"settings":
			bg_col = Color(0.08, 0.12, 0.16, (0.85 if pressed else 0.62) * alpha)
			border_col = Color(0.56, 0.84, 0.70, 0.82 * alpha)
		"share_logs":
			bg_col = Color(0.18, 0.14, 0.06, (0.88 if pressed else 0.68) * alpha)
			border_col = Color(0.98, 0.78, 0.28, 0.90 * alpha)

	var draw_r := r * (0.93 if pressed else 1.0)
	_canvas.draw_circle(c, draw_r, bg_col)
	_canvas.draw_arc(c, draw_r, 0.0, TAU, 34, border_col, 2.2 if pressed else 1.8)

	# Iconos vectoriales limpios
	match cid:
		"settings":
			var ir := draw_r * 0.46
			_canvas.draw_arc(c, ir * 0.56, 0.0, TAU, 16, icon_col, 2.0)
			for i in range(8):
				var ang := float(i) * (TAU / 8.0)
				var d := Vector2(cos(ang), sin(ang))
				_canvas.draw_line(c + d * (ir * 0.72), c + d * (ir * 1.18), icon_col, 2.4)
		"share_logs":
			var ex_col := Color(1.0, 0.86, 0.36, icon_col.a)
			_canvas.draw_line(c + Vector2(0.0, -draw_r * 0.46), c + Vector2(0.0, draw_r * 0.14), ex_col, 3.0)
			_canvas.draw_circle(c + Vector2(0.0, draw_r * 0.38), 2.1, ex_col)
		"pause":
			var h := draw_r * 0.42
			var w := draw_r * 0.22
			_canvas.draw_line(c + Vector2(-w, -h), c + Vector2(-w, h), icon_col, 3.0)
			_canvas.draw_line(c + Vector2(w, -h), c + Vector2(w, h), icon_col, 3.0)
		"chat":
			var bw := draw_r * 0.52
			var bh := draw_r * 0.36
			_canvas.draw_rect(Rect2(c.x - bw, c.y - bh, bw * 2.0, bh * 1.75), icon_col, false, 1.8)
			_canvas.draw_line(c + Vector2(-bw * 0.4, bh * 0.75), c + Vector2(-bw * 0.75, bh * 1.25), icon_col, 1.8)
		"scoreboard":
			var sw := draw_r * 0.46
			for row: int in [-1, 0, 1]:
				var yy := c.y + float(row) * draw_r * 0.28
				_canvas.draw_line(Vector2(c.x - sw, yy), Vector2(c.x + sw, yy), icon_col, 2.0)
		"fire_right", "fire_left":
			# Silueta de bala estilizada
			var bh := draw_r * 0.34
			var bw := draw_r * 0.14
			_canvas.draw_rect(Rect2(c.x - bw, c.y - bh * 0.35, bw * 2.0, bh * 1.25), icon_col)
			_canvas.draw_colored_polygon(PackedVector2Array([
				Vector2(c.x - bw, c.y - bh * 0.35),
				Vector2(c.x + bw, c.y - bh * 0.35),
				Vector2(c.x, c.y - bh * 1.15),
			]), icon_col)
			if cid == "fire_right":
				_canvas.draw_arc(c, draw_r * 0.76, 0.0, TAU, 28, Color(1, 1, 1, 0.24 * alpha), 1.2)
		"ads":
			var mr := draw_r * 0.42
			_canvas.draw_arc(c, mr, 0.0, TAU, 24, icon_col, 1.9)
			_canvas.draw_circle(c, 2.2, icon_col)
			for d: Vector2 in [Vector2.UP, Vector2.DOWN, Vector2.LEFT, Vector2.RIGHT]:
				_canvas.draw_line(c + d * (mr * 0.58), c + d * (mr * 1.38), icon_col, 1.8)
		"jump":
			var s := draw_r * 0.36
			_canvas.draw_line(c + Vector2(-s, s * 0.25), c + Vector2(0, -s * 0.75), icon_col, 2.6)
			_canvas.draw_line(c + Vector2(0, -s * 0.75), c + Vector2(s, s * 0.25), icon_col, 2.6)
			_canvas.draw_line(c + Vector2(-s * 0.65, s * 0.82), c + Vector2(s * 0.65, s * 0.82), icon_col, 2.0)
		"crouch":
			var s := draw_r * 0.34
			_canvas.draw_line(c + Vector2(-s, -s * 0.55), c + Vector2(0, s * 0.15), icon_col, 2.4)
			_canvas.draw_line(c + Vector2(0, s * 0.15), c + Vector2(s, -s * 0.55), icon_col, 2.4)
			_canvas.draw_line(c + Vector2(-s, s * 0.25), c + Vector2(0, s * 0.90), icon_col, 2.4)
			_canvas.draw_line(c + Vector2(0, s * 0.90), c + Vector2(s, s * 0.25), icon_col, 2.4)
		"reload":
			var rr := draw_r * 0.40
			_canvas.draw_arc(c, rr, 0.45, TAU - 0.55, 22, icon_col, 2.2)
			var tip := c + Vector2(cos(-0.45), sin(-0.45)) * rr
			_canvas.draw_line(tip, tip + Vector2(-6.0, -3.5), icon_col, 2.2)
			_canvas.draw_line(tip, tip + Vector2(-1.5, -7.0), icon_col, 2.2)
			if is_instance_valid(_wc) and _wc.is_reloading() and not _editor_active:
				var prog := _wc.get_reload_progress()
				_canvas.draw_arc(c, draw_r - 3.0, -PI * 0.5, -PI * 0.5 + TAU * prog, 30, Color(1.0, 0.84, 0.26, 0.98), 3.4)
		"quick_heal":
			var hs := draw_r * 0.40
			var ht := draw_r * 0.15
			var hc := Color(0.44, 0.98, 0.58, icon_col.a)
			_canvas.draw_rect(Rect2(c.x - ht, c.y - hs, ht * 2.0, hs * 2.0), hc)
			_canvas.draw_rect(Rect2(c.x - hs, c.y - ht, hs * 2.0, ht * 2.0), hc)
		"weapon_swap":
			var ws := draw_r * 0.40
			_canvas.draw_line(c + Vector2(-ws, -ws * 0.35), c + Vector2(ws, -ws * 0.35), icon_col, 2.1)
			_canvas.draw_line(c + Vector2(ws * 0.45, -ws * 0.80), c + Vector2(ws, -ws * 0.35), icon_col, 2.1)
			_canvas.draw_line(c + Vector2(ws, ws * 0.35), c + Vector2(-ws, ws * 0.35), icon_col, 2.1)
			_canvas.draw_line(c + Vector2(-ws * 0.45, ws * 0.80), c + Vector2(-ws, ws * 0.35), icon_col, 2.1)
		"inventory":
			var iw := draw_r * 0.42
			var ih := draw_r * 0.38
			_canvas.draw_rect(Rect2(c.x - iw, c.y - ih * 0.65, iw * 2.0, ih * 1.6), icon_col, false, 1.9)
			_canvas.draw_arc(c + Vector2(0, -ih * 0.65), iw * 0.5, PI, TAU, 12, icon_col, 1.9)

	if not label.is_empty():
		var fsize := clampi(int(draw_r * 0.34), 9, 14)
		var y_off := draw_r * 0.72 if (cid == "fire_right" or cid == "ads") else fsize * 0.36
		_canvas.draw_string(font, Vector2(c.x - draw_r, c.y + y_off), label, HORIZONTAL_ALIGNMENT_CENTER, draw_r * 2.0, fsize, icon_col)

	if not sub_badge.is_empty():
		_canvas.draw_string(font, Vector2(c.x + draw_r * 0.10, c.y + draw_r * 0.82), sub_badge, HORIZONTAL_ALIGNMENT_CENTER, draw_r * 0.9, 10, Color(0.95, 0.98, 0.90, alpha))

	# Texto flotante sobre el botón [E] cuando hay un objeto interactuable
	if cid == "interact" and not _interact_prompt.is_empty() and not _editor_active:
		var clean_p := _interact_prompt.replace("[E] ", "").substr(0, 26)
		var tw := maxf(108.0, float(clean_p.length()) * 6.8 + 14.0)
		var pr := Rect2(c.x - tw * 0.5, c.y - draw_r - 24.0, tw, 19.0)
		_canvas.draw_rect(pr, Color(0.05, 0.14, 0.09, 0.84))
		_canvas.draw_string(font, Vector2(pr.position.x + 4.0, pr.position.y + 13.5), clean_p, HORIZONTAL_ALIGNMENT_CENTER, tw - 8.0, 11, Color(0.62, 1.0, 0.74, 0.98))


# =============================================================================
# Panel Rápido de Configuración Táctil (botón ⚙ arriba-izq)
# =============================================================================

func _build_quick_settings_panel() -> void:
	_quick_panel_wrap = Control.new()
	_quick_panel_wrap.name = "TouchQuickSettings"
	_quick_panel_wrap.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_quick_panel_wrap.visible = false
	add_child(_quick_panel_wrap)

	var dim := ColorRect.new()
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.color = Color(0.02, 0.04, 0.06, 0.70)
	_quick_panel_wrap.add_child(dim)

	var panel := PanelContainer.new()
	panel.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	panel.grow_vertical = Control.GROW_DIRECTION_BOTH
	panel.offset_left = -310
	panel.offset_right = 310
	panel.offset_top = -270
	panel.offset_bottom = 270
	panel.add_theme_stylebox_override("panel", _make_sb(Color(0.08, 0.11, 0.14, 0.97), Color(0.35, 0.65, 0.48, 0.90), 2, 8))
	_quick_panel_wrap.add_child(panel)

	var outer := VBoxContainer.new()
	outer.add_theme_constant_override("separation", 10)
	panel.add_child(outer)

	var title := Label.new()
	title.text = "CONTROLES ANDROID / TÁCTILES"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 19)
	title.add_theme_color_override("font_color", Color(0.88, 0.96, 0.90))
	outer.add_child(title)

	var btn_edit := Button.new()
	btn_edit.text = "MOVER / PERSONALIZAR BOTONES EN PANTALLA"
	btn_edit.custom_minimum_size = Vector2(0, 42)
	btn_edit.add_theme_font_size_override("font_size", 14)
	btn_edit.add_theme_stylebox_override("normal", _make_sb(Color(0.18, 0.52, 0.30, 1.0), Color(0.50, 0.96, 0.64, 1.0), 2, 6))
	btn_edit.add_theme_stylebox_override("hover", _make_sb(Color(0.24, 0.62, 0.36, 1.0), Color(0.66, 1.0, 0.76, 1.0), 2, 6))
	btn_edit.pressed.connect(func() -> void:
		_close_quick_settings()
		open_layout_editor()
	)
	outer.add_child(btn_edit)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	outer.add_child(scroll)

	_quick_scroll_vbox = VBoxContainer.new()
	_quick_scroll_vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_quick_scroll_vbox.add_theme_constant_override("separation", 8)
	scroll.add_child(_quick_scroll_vbox)

	var bottom := HBoxContainer.new()
	bottom.add_theme_constant_override("separation", 8)
	outer.add_child(bottom)

	var btn_reset := Button.new()
	btn_reset.text = "Restablecer"
	btn_reset.custom_minimum_size = Vector2(120, 38)
	btn_reset.pressed.connect(func() -> void:
		var sm := get_node_or_null("/root/SettingsManager")
		if sm != null:
			sm.call("reset_mobile_settings")
			_populate_quick_settings()
	)
	bottom.add_child(btn_reset)

	var btn_full := Button.new()
	btn_full.text = "Ajustes completos"
	btn_full.custom_minimum_size = Vector2(160, 38)
	btn_full.pressed.connect(func() -> void:
		_close_quick_settings()
		var cur := get_tree().current_scene
		if cur != null:
			var pm := cur.get_node_or_null("PauseMenu")
			if pm != null and pm.has_method("pause_game"):
				pm.call("pause_game")
				if pm.has_method("_open_settings"):
					pm.call("_open_settings")
	)
	bottom.add_child(btn_full)

	var sp := Control.new()
	sp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bottom.add_child(sp)

	var btn_close := Button.new()
	btn_close.text = "Cerrar"
	btn_close.custom_minimum_size = Vector2(130, 38)
	btn_close.add_theme_stylebox_override("normal", _make_sb(Color(0.22, 0.34, 0.44, 1.0), Color(0.55, 0.78, 0.92, 0.9), 1, 5))
	btn_close.pressed.connect(_close_quick_settings)
	bottom.add_child(btn_close)


func _open_quick_settings() -> void:
	_clear_all_fingers()
	_quick_open = true
	var im := get_node_or_null("/root/InputManager")
	if im != null:
		im.is_touch_quick_menu_open = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_populate_quick_settings()
	_update_visibility()


func _close_quick_settings() -> void:
	_quick_open = false
	var im := get_node_or_null("/root/InputManager")
	if im != null:
		im.is_touch_quick_menu_open = false
	_update_visibility()


func _populate_quick_settings() -> void:
	build_mobile_settings_controls(_quick_scroll_vbox, true)


## Constructor reutilizable de controles de ajustes móviles (usado tanto aquí como en `SettingsMenu`).
static func build_mobile_settings_controls(container: VBoxContainer, include_fps_toggle: bool = false) -> void:
	if container == null:
		return
	for ch in container.get_children():
		ch.queue_free()

	var sm := container.get_node_or_null("/root/SettingsManager")
	if sm == null:
		return

	_add_section_header(container, "DETECCIÓN DE DISPOSITIVO")
	_add_option_row(container, sm, "Modo de entrada", "input_mode", [
		"Auto (PC ↔ Celular)",
		"Siempre táctil (Android)",
		"Solo PC (Teclado/Ratón)",
	])

	_add_section_header(container, "ASISTENCIAS DE COMBATE (ANDROID)")
	_add_option_row(container, sm, "Auto-Disparo al apuntar enemigo", "auto_fire_mode", [
		"Desactivado (manual)",
		"Solo al apuntar (ADS)",
		"Siempre al mirar enemigo",
	])
	_add_slider_row(container, sm, "Retraso Auto-Disparo", "auto_fire_delay_ms", 40.0, 350.0, 10.0, "%d ms", true)
	_add_toggle_row(container, sm, "Aim Assist suave (lento + imán)", "aim_assist_enabled")
	_add_slider_row(container, sm, "Fuerza Aim Assist", "aim_assist_strength", 0.0, 1.0, 0.05, "%d%%", false, 100.0)
	_add_toggle_row(container, sm, "Auto-Sprint al empujar joystick", "auto_sprint")
	_add_toggle_row(container, sm, "Girar cámara al disparar (der.)", "aim_while_firing")
	_add_toggle_row(container, sm, "1-Tap ADS + Disparo (estilo CODM)", "one_tap_ads_fire")
	_add_option_row(container, sm, "Modo botón Apuntar (ADS)", "ads_mode", [
		"Tocar (Toggle)",
		"Mantener presionado (Hold)",
	])
	_add_toggle_row(container, sm, "Auto-Recarga al vaciar cargador", "auto_reload")
	_add_option_row(container, sm, "Giroscopio (si el cel tiene)", "gyro_mode", [
		"Desactivado",
		"Solo al apuntar (ADS)",
		"Siempre activo",
	])
	_add_slider_row(container, sm, "Sensibilidad giroscopio", "gyro_sensitivity", 0.2, 3.0, 0.1, "%.1fx")
	_add_toggle_row(container, sm, "Vibración háptica suave", "haptic_feedback")

	_add_section_header(container, "CÁMARA Y VISIBILIDAD HUD")
	_add_slider_row(container, sm, "Sensibilidad táctil", "touch_sensitivity", 0.3, 2.5, 0.05, "%.2fx")
	_add_slider_row(container, sm, "Sensibilidad al apuntar (ADS)", "ads_sensitivity_mult", 0.25, 1.2, 0.05, "%.2fx")
	_add_slider_row(container, sm, "Opacidad global de botones", "global_opacity", 0.25, 1.0, 0.05, "%d%%", false, 100.0)
	_add_toggle_row(container, sm, "Joystick dinámico (flotante)", "dynamic_joystick")
	_add_toggle_row(container, sm, "Mostrar botón disparo izquierdo", "show_left_fire")
	_add_toggle_row(container, sm, "Invertir eje Y táctil", "invert_y")

	if include_fps_toggle:
		var fps_ov := container.get_node_or_null("/root/FpsOverlay")
		if fps_ov != null:
			var row := HBoxContainer.new()
			var lbl := Label.new()
			lbl.text = "Mostrar contador de FPS"
			lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			lbl.add_theme_font_size_override("font_size", 13)
			row.add_child(lbl)
			var chk := CheckButton.new()
			chk.button_pressed = bool(fps_ov.get("enabled"))
			chk.toggled.connect(func(on: bool) -> void:
				fps_ov.set("enabled", on)
			)
			row.add_child(chk)
			container.add_child(row)


static func _add_section_header(parent: VBoxContainer, text: String) -> void:
	var lbl := Label.new()
	lbl.text = text
	lbl.add_theme_font_size_override("font_size", 11)
	lbl.add_theme_color_override("font_color", Color(0.50, 0.88, 0.66))
	parent.add_child(lbl)


static func _add_toggle_row(parent: VBoxContainer, sm: Node, label_text: String, key: String) -> void:
	var row := HBoxContainer.new()
	var lbl := Label.new()
	lbl.text = label_text
	lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lbl.add_theme_font_size_override("font_size", 13)
	row.add_child(lbl)
	var chk := CheckButton.new()
	chk.button_pressed = bool(sm.call("get_mobile_setting", key, false))
	chk.toggled.connect(func(on: bool) -> void:
		sm.call("set_mobile_setting", key, on, true)
	)
	row.add_child(chk)
	parent.add_child(row)


static func _add_option_row(parent: VBoxContainer, sm: Node, label_text: String, key: String, items: Array[String]) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	var lbl := Label.new()
	lbl.text = label_text
	lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lbl.add_theme_font_size_override("font_size", 13)
	row.add_child(lbl)
	var opt := OptionButton.new()
	opt.custom_minimum_size = Vector2(215, 32)
	for it in items:
		opt.add_item(it)
	opt.selected = clampi(int(sm.call("get_mobile_setting", key, 0)), 0, items.size() - 1)
	opt.item_selected.connect(func(idx: int) -> void:
		sm.call("set_mobile_setting", key, idx, true)
	)
	row.add_child(opt)
	parent.add_child(row)


static func _add_slider_row(
	parent: VBoxContainer,
	sm: Node,
	label_text: String,
	key: String,
	min_v: float,
	max_v: float,
	step_v: float,
	fmt: String,
	as_int: bool = false,
	display_mult: float = 1.0
) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	var lbl := Label.new()
	lbl.text = label_text
	lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lbl.add_theme_font_size_override("font_size", 13)
	row.add_child(lbl)
	var sl := HSlider.new()
	sl.min_value = min_v
	sl.max_value = max_v
	sl.step = step_v
	sl.custom_minimum_size = Vector2(150, 26)
	var cur := float(sm.call("get_mobile_setting", key, min_v))
	sl.set_value_no_signal(cur)
	row.add_child(sl)
	var vlbl := Label.new()
	vlbl.custom_minimum_size = Vector2(56, 0)
	vlbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	vlbl.add_theme_font_size_override("font_size", 12)
	vlbl.text = fmt % (int(round(cur * display_mult)) if (as_int or display_mult == 100.0) else cur * display_mult)
	row.add_child(vlbl)
	sl.value_changed.connect(func(v: float) -> void:
		vlbl.text = fmt % (int(round(v * display_mult)) if (as_int or display_mult == 100.0) else v * display_mult)
		sm.call("set_mobile_setting", key, int(round(v)) if as_int else v, true)
	)
	parent.add_child(row)


# =============================================================================
# Editor Visual de Layout (Mover / Redimensionar / Opacidad / Presets)
# =============================================================================

func open_layout_editor() -> void:
	_clear_all_fingers()
	_quick_open = false
	_editor_active = true
	_standalone_editor_mode = not is_instance_valid(_player)
	var sm := get_node_or_null("/root/SettingsManager")
	if sm != null and sm.has_method("get_all_touch_layouts"):
		_editor_draft = sm.call("get_all_touch_layouts")
	var im := get_node_or_null("/root/InputManager")
	if im != null:
		im.is_touch_layout_editing = true
		im.is_touch_quick_menu_open = false
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_select_editor_control("fire_right")
	_update_visibility()


func close_layout_editor(save_changes: bool) -> void:
	if save_changes:
		var sm := get_node_or_null("/root/SettingsManager")
		if sm != null and sm.has_method("set_all_touch_layouts"):
			sm.call("set_all_touch_layouts", _editor_draft, true)
	_editor_active = false
	_editor_drag_finger = -1000
	var im := get_node_or_null("/root/InputManager")
	if im != null:
		im.is_touch_layout_editing = false
	_reload_layout()
	_update_visibility()


func _build_editor_bar() -> void:
	_editor_bar = PanelContainer.new()
	_editor_bar.name = "TouchLayoutEditorBar"
	_editor_bar.visible = false
	_editor_bar.add_theme_stylebox_override("panel", _make_sb(Color(0.06, 0.09, 0.12, 0.94), Color(0.36, 0.86, 0.56, 0.92), 2, 8))
	add_child(_editor_bar)
	_position_editor_bar(true)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 6)
	_editor_bar.add_child(vbox)

	# Fila 1: seleccionado + presets + mover barra + guardar/cancelar
	var r1 := HBoxContainer.new()
	r1.add_theme_constant_override("separation", 6)
	vbox.add_child(r1)

	_editor_lbl_sel = Label.new()
	_editor_lbl_sel.text = "Arrastra cualquier botón"
	_editor_lbl_sel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_editor_lbl_sel.add_theme_font_size_override("font_size", 13)
	_editor_lbl_sel.add_theme_color_override("font_color", Color(0.56, 0.98, 0.70))
	r1.add_child(_editor_lbl_sel)

	var btn_2f := Button.new()
	btn_2f.text = "2 Dedos"
	btn_2f.pressed.connect(func() -> void: _apply_draft_preset("thumb"))
	r1.add_child(btn_2f)

	var btn_4f := Button.new()
	btn_4f.text = "4 Dedos"
	btn_4f.pressed.connect(func() -> void: _apply_draft_preset("claw"))
	r1.add_child(btn_4f)

	var btn_flip := Button.new()
	btn_flip.text = "⇅ Barra"
	btn_flip.pressed.connect(func() -> void: _position_editor_bar(not _editor_bar_at_top))
	r1.add_child(btn_flip)

	var btn_cancel := Button.new()
	btn_cancel.text = "Cancelar"
	btn_cancel.pressed.connect(func() -> void: close_layout_editor(false))
	r1.add_child(btn_cancel)

	var btn_save := Button.new()
	btn_save.text = "Guardar"
	btn_save.add_theme_stylebox_override("normal", _make_sb(Color(0.18, 0.56, 0.32, 1.0), Color(0.52, 1.0, 0.68, 1.0), 1, 5))
	btn_save.pressed.connect(func() -> void: close_layout_editor(true))
	r1.add_child(btn_save)

	# Fila 2: Tamaño, Opacidad, Visible, Cuadrícula
	var r2 := HBoxContainer.new()
	r2.add_theme_constant_override("separation", 10)
	vbox.add_child(r2)

	var l_sz := Label.new()
	l_sz.text = "Tamaño:"
	l_sz.add_theme_font_size_override("font_size", 12)
	r2.add_child(l_sz)

	_editor_scale_slider = HSlider.new()
	_editor_scale_slider.min_value = 0.55
	_editor_scale_slider.max_value = 1.75
	_editor_scale_slider.step = 0.02
	_editor_scale_slider.custom_minimum_size = Vector2(115, 24)
	_editor_scale_slider.value_changed.connect(_on_editor_scale_changed)
	r2.add_child(_editor_scale_slider)

	_editor_scale_val = Label.new()
	_editor_scale_val.custom_minimum_size = Vector2(40, 0)
	_editor_scale_val.add_theme_font_size_override("font_size", 12)
	r2.add_child(_editor_scale_val)

	var l_op := Label.new()
	l_op.text = "Opacidad:"
	l_op.add_theme_font_size_override("font_size", 12)
	r2.add_child(l_op)

	_editor_opacity_slider = HSlider.new()
	_editor_opacity_slider.min_value = 0.25
	_editor_opacity_slider.max_value = 1.0
	_editor_opacity_slider.step = 0.05
	_editor_opacity_slider.custom_minimum_size = Vector2(95, 24)
	_editor_opacity_slider.value_changed.connect(_on_editor_opacity_changed)
	r2.add_child(_editor_opacity_slider)

	_editor_opacity_val = Label.new()
	_editor_opacity_val.custom_minimum_size = Vector2(38, 0)
	_editor_opacity_val.add_theme_font_size_override("font_size", 12)
	r2.add_child(_editor_opacity_val)

	_editor_vis_chk = CheckButton.new()
	_editor_vis_chk.text = "Visible"
	_editor_vis_chk.toggled.connect(_on_editor_vis_toggled)
	r2.add_child(_editor_vis_chk)

	_editor_snap_chk = CheckButton.new()
	_editor_snap_chk.text = "Rejilla"
	_editor_snap_chk.toggled.connect(func(on: bool) -> void: _editor_snap_grid = on)
	r2.add_child(_editor_snap_chk)


func _position_editor_bar(at_top: bool) -> void:
	_editor_bar_at_top = at_top
	_editor_bar.anchor_left = 0.5
	_editor_bar.anchor_right = 0.5
	_editor_bar.offset_left = -350
	_editor_bar.offset_right = 350
	if at_top:
		_editor_bar.anchor_top = 0.0
		_editor_bar.anchor_bottom = 0.0
		_editor_bar.offset_top = 10
		_editor_bar.offset_bottom = 92
	else:
		_editor_bar.anchor_top = 1.0
		_editor_bar.anchor_bottom = 1.0
		_editor_bar.offset_top = -96
		_editor_bar.offset_bottom = -14


func _apply_draft_preset(preset_id: String) -> void:
	var src: Dictionary = SettingsManager.PRESET_FOUR_FINGER if preset_id == "claw" else SettingsManager.PRESET_TWO_THUMB
	_editor_draft = {}
	for k in src.keys():
		_editor_draft[k] = (src[k] as Dictionary).duplicate()
	_select_editor_control(_editor_selected_id)


func _select_editor_control(cid: String) -> void:
	if not _editor_draft.has(cid):
		return
	_editor_selected_id = cid
	var e: Dictionary = _editor_draft[cid]
	var pretty := str(SettingsManager.TOUCH_CONTROL_LABELS.get(cid, cid))
	var px := int(round(float(e.get("x", 0.5)) * 100.0))
	var py := int(round(float(e.get("y", 0.5)) * 100.0))
	_editor_lbl_sel.text = "%s (%d%%, %d%%)" % [pretty, px, py]
	var sc := float(e.get("scale", 1.0))
	var op := float(e.get("opacity", 0.85))
	_editor_scale_slider.set_value_no_signal(sc)
	_editor_scale_val.text = "%.2fx" % sc
	_editor_opacity_slider.set_value_no_signal(op)
	_editor_opacity_val.text = "%d%%" % int(round(op * 100.0))
	var locked := SettingsManager.TOUCH_LOCKED_VISIBLE.has(cid)
	_editor_vis_chk.disabled = locked
	_editor_vis_chk.set_pressed_no_signal(true if locked else bool(e.get("visible", true)))
	# Mover barra al extremo opuesto si el botón está cerca de ella
	var cy := float(e.get("y", 0.5))
	if cy < 0.22 and _editor_bar_at_top:
		_position_editor_bar(false)
	elif cy > 0.78 and not _editor_bar_at_top:
		_position_editor_bar(true)


func _on_editor_scale_changed(v: float) -> void:
	if _editor_draft.has(_editor_selected_id):
		(_editor_draft[_editor_selected_id] as Dictionary)["scale"] = v
		_editor_scale_val.text = "%.2fx" % v


func _on_editor_opacity_changed(v: float) -> void:
	if _editor_draft.has(_editor_selected_id):
		(_editor_draft[_editor_selected_id] as Dictionary)["opacity"] = v
		_editor_opacity_val.text = "%d%%" % int(round(v * 100.0))


func _on_editor_vis_toggled(on: bool) -> void:
	if _editor_draft.has(_editor_selected_id) and not SettingsManager.TOUCH_LOCKED_VISIBLE.has(_editor_selected_id):
		(_editor_draft[_editor_selected_id] as Dictionary)["visible"] = on


func _handle_editor_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and (event as InputEventKey).keycode == KEY_ESCAPE:
		close_layout_editor(false)
		get_viewport().set_input_as_handled()
		return

	var bar_rect := _editor_bar.get_global_rect() if _editor_bar.visible else Rect2()
	if event is InputEventScreenTouch:
		var st := event as InputEventScreenTouch
		if st.pressed:
			if bar_rect.has_point(st.position):
				return
			_editor_pointer_down(st.index, st.position)
			get_viewport().set_input_as_handled()
		elif st.index == _editor_drag_finger:
			_editor_drag_finger = -1000
			get_viewport().set_input_as_handled()
	elif event is InputEventScreenDrag:
		var sd := event as InputEventScreenDrag
		if sd.index == _editor_drag_finger:
			_editor_pointer_move(sd.position)
			get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				if bar_rect.has_point(mb.position):
					return
				_editor_pointer_down(MOUSE_FINGER_ID, mb.position)
				get_viewport().set_input_as_handled()
			elif _editor_drag_finger == MOUSE_FINGER_ID:
				_editor_drag_finger = -1000
				get_viewport().set_input_as_handled()
	elif event is InputEventMouseMotion and _editor_drag_finger == MOUSE_FINGER_ID:
		_editor_pointer_move((event as InputEventMouseMotion).position)
		get_viewport().set_input_as_handled()


func _editor_pointer_down(fid: int, pos: Vector2) -> void:
	var hit := _hit_test_control(pos, _editor_draft, true)
	if hit.is_empty():
		return
	_select_editor_control(hit)
	_editor_drag_finger = fid
	_editor_drag_offset = _get_control_center(hit, _editor_draft) - pos


func _editor_pointer_move(pos: Vector2) -> void:
	if not _editor_draft.has(_editor_selected_id):
		return
	var vp := _get_vp_size()
	var target := pos + _editor_drag_offset
	var nx := clampf(target.x / maxf(vp.x, 1.0), 0.025, 0.975)
	var ny := clampf(target.y / maxf(vp.y, 1.0), 0.045, 0.955)
	if _editor_snap_grid:
		nx = snappedf(nx, 0.02)
		ny = snappedf(ny, 0.02)
	var e: Dictionary = _editor_draft[_editor_selected_id]
	e["x"] = nx
	e["y"] = ny
	var pretty := str(SettingsManager.TOUCH_CONTROL_LABELS.get(_editor_selected_id, _editor_selected_id))
	_editor_lbl_sel.text = "%s (%d%%, %d%%)" % [pretty, int(round(nx * 100.0)), int(round(ny * 100.0))]


static func _make_sb(bg: Color, border: Color, bw: int, radius: int) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(bw)
	sb.set_corner_radius_all(radius)
	sb.set_content_margin_all(8)
	return sb


func _share_game_logs() -> void:
	var lines := PackedStringArray()
	lines.append("=== PLAY SECTOR X DIAGNOSTIC LOG ===")
	lines.append("OS: %s %s | Model: %s" % [OS.get_name(), OS.get_version(), OS.get_model_name()])
	lines.append("GPU: %s | Vendor: %s | API: %s" % [
		RenderingServer.get_video_adapter_name(),
		RenderingServer.get_video_adapter_vendor(),
		RenderingServer.get_video_adapter_api_version()
	])
	lines.append("RendererMobile: %s | IsTouch: %s" % [
		str(ProjectSettings.get_setting("rendering/renderer/rendering_method.mobile", "")),
		str(InputManager.is_touch_mode)
	])
	var ftm := load("res://world/furniture/furniture_texture_manager.gd")
	if ftm != null:
		var a2d: Texture2D = ftm.call("get_atlas_2d_texture")
		var a2d_px := ""
		if a2d != null:
			var aimg := a2d.get_image()
			if aimg != null and not aimg.is_empty():
				a2d_px = str(aimg.get_pixel(8, 8))
		lines.append("FurnitureAtlas2D: active=%s tex=%s size=%s px(8,8)=%s" % [
			str(ftm.call("is_mobile_2d_atlas_active")),
			str(a2d != null),
			str(a2d.get_size() if a2d != null else Vector2.ZERO),
			a2d_px
		])
	var smatch := get_tree().get_first_node_in_group("sector_match")
	if smatch != null:
		var map_node := smatch.get("map") as Node
		if map_node != null:
			var tsec := map_node.get_node_or_null("TerrainSectors")
			if tsec != null and tsec.get_child_count() > 0:
				var mi := tsec.get_child(0) as MeshInstance3D
				var mat := mi.mesh.surface_get_material(0) as ShaderMaterial if mi != null and mi.mesh != null else null
				var ta := mat.get_shader_parameter("tex_atlas") as Texture2D if mat != null else null
				var tpx := ""
				if ta != null:
					var ti := ta.get_image()
					if ti != null and not ti.is_empty():
						tpx = str(ti.get_pixel(8, 8))
				lines.append("TerrainShader: %s tex_atlas=%s px=%s" % [
					mat.shader.resource_path if mat != null and mat.shader != null else "null",
					str(ta.get_size() if ta != null else Vector2.ZERO),
					tpx
				])

	var log_path := str(ProjectSettings.get_setting("debug/file_logging/log_path", "user://logs/godot.log"))
	lines.append("--- GODOT FILTERED LOG (%s) ---" % log_path)
	if FileAccess.file_exists(log_path):
		var f := FileAccess.open(log_path, FileAccess.READ)
		if f != null:
			var raw_lines := f.get_as_text().split("\n", false)
			f.close()
			var head_count := mini(raw_lines.size(), 30)
			for i in range(head_count):
				var l := raw_lines[i].strip_edges()
				if not l.contains("[TIRON") and not l.contains("[SALUD_FPS]"):
					lines.append(l)
			lines.append("--- ERRORS / WARNINGS / SHADERS ---")
			var seen_err: Dictionary = {}
			var err_lines: Array[String] = []
			for i in range(head_count, raw_lines.size()):
				var l := raw_lines[i].strip_edges()
				if l.is_empty() or l.contains("[TIRON") or l.contains("[SALUD_FPS]"):
					continue
				var low := l.to_lower()
				if low.contains("error") or low.contains("warn") or low.contains("shader") or low.contains("vulkan") or low.contains("spir") or low.contains("pipeline") or low.contains("script") or low.contains("rid") or low.contains("fail") or low.contains("atlas") or low.contains("at:"):
					if not seen_err.has(l):
						seen_err[l] = true
						err_lines.append(l)
						if err_lines.size() >= 120:
							break
			for el in err_lines:
				lines.append(el)
	else:
		lines.append("(godot.log no encontrado)")

	var report := "\n".join(lines)
	DisplayServer.clipboard_set(report)

	var saved_paths: PackedStringArray = []
	for p in [
		"user://play_sector_x_log.txt",
		OS.get_system_dir(OS.SYSTEM_DIR_DOWNLOADS).path_join("play_sector_x_log.txt")
	]:
		if p.is_empty():
			continue
		var out_f := FileAccess.open(p, FileAccess.WRITE)
		if out_f != null:
			out_f.store_string(report)
			out_f.close()
			saved_paths.append(p)

	var msg := "Log copiado al portapapeles (%d chars) — pégalo en WhatsApp" % report.length()
	if is_instance_valid(_match_hud) and _match_hud.has_method("show_toast"):
		_match_hud.call("show_toast", msg, Color(1.0, 0.88, 0.40), 4.0)
	var chat := get_node_or_null("/root/Chat")
	if chat != null and chat.has_method("log_message"):
		chat.log_message("[color=#ffdd66][Logs][/color] %s | Guardado: %s" % [msg, ", ".join(saved_paths)])
