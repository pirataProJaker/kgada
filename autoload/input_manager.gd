extends Node
## Autoload singleton ("InputManager"): abstrae entrada entre PC (teclado/ratón/gamepad)
## y móvil/Android (controles táctiles) con detección inteligente automática.
##
## Detección inteligente (`input_mode = 0 / Auto`):
##   - En Android/iOS arranca directamente en modo táctil (`is_touch_mode = true`).
##   - En PC/laptop arranca en modo PC (`false`) aunque la laptop tenga pantalla táctil.
##   - Si tocas una pantalla real (`InputEventScreenTouch` no emulado), cambia a móvil.
##   - Si usas teclas de juego (`WASD`/espacio) o ratón físico real (`device != -1`),
##     cambia a PC (útil en tablets/Android con teclado+ratón OTG o laptops 2-en-1).
##   - El usuario puede forzar `Siempre táctil` (`1`) o `Solo PC` (`2`) en Configuración.

signal look_input(delta: Vector2)
signal input_mode_changed(is_touch: bool)

const TOUCH_JOYSTICK_MAX_RADIUS := 80.0
const MOUSE_LOOK_SENSITIVITY := 0.005
const BASE_TOUCH_LOOK_SENSITIVITY := 0.0068
const AUTO_SWITCH_COOLDOWN_SEC := 0.85

const MODE_AUTO := 0
const MODE_FORCE_TOUCH := 1
const MODE_FORCE_PC := 2

var is_touch_mode: bool = false
var has_active_touch_hud: bool = false
var is_touch_layout_editing: bool = false
var is_touch_quick_menu_open: bool = false

# Estado virtual táctil escrito por `TouchControlsHud`
var _touch_move_vec: Vector2 = Vector2.ZERO
var touch_sprint_requested: bool = false
var touch_fire_held: bool = false
var touch_ads_fire_held: bool = false
var touch_fire_just_pressed: bool = false
var touch_ads_active: bool = false
var touch_jump_held: bool = false
var touch_jump_just_pressed: bool = false
var touch_crouch_active: bool = false
var touch_reload_just_pressed: bool = false
var touch_fire_mode_just_pressed: bool = false
var touch_interact_just_pressed: bool = false
var touch_respawn_just_pressed: bool = false
var touch_last_look_time_sec: float = -10.0

# Estado publicado por `MobileAimAssist` para `CombatHud` y `TouchControlsHud`
var assist_target_locked: bool = false
var assist_target_is_head: bool = false
var assist_auto_firing: bool = false
var assist_slowdown_mult: float = 1.0

# Fallback táctil crudo (solo si no existe `TouchControlsHud`)
var _movement_touch_index: int = -1
var _movement_touch_origin: Vector2 = Vector2.ZERO
var _movement_touch_current: Vector2 = Vector2.ZERO
var _look_touch_index: int = -1
var _look_touch_last: Vector2 = Vector2.ZERO

var _last_touch_event_sec: float = -10.0
var _last_pc_event_sec: float = -10.0
var _is_native_mobile_os: bool = false


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_is_native_mobile_os = is_native_mobile_platform()
	is_touch_mode = _detect_initial_touch_mode()
	call_deferred("_bind_settings")


func _bind_settings() -> void:
	var sm := get_node_or_null("/root/SettingsManager")
	if sm != null:
		if sm.has_signal("mobile_settings_changed") and not sm.is_connected("mobile_settings_changed", _on_mobile_settings_changed):
			sm.connect("mobile_settings_changed", _on_mobile_settings_changed)
		_apply_configured_input_mode()


func _on_mobile_settings_changed() -> void:
	_apply_configured_input_mode()


static func is_native_mobile_platform() -> bool:
	return OS.has_feature("android") or OS.has_feature("ios") or OS.has_feature("mobile")


func _detect_initial_touch_mode() -> bool:
	if DisplayServer.get_name() == "headless":
		return false
	if _is_native_mobile_os:
		return true
	# En navegadores móviles web sí arrancamos táctil
	if OS.has_feature("web_android") or OS.has_feature("web_ios"):
		return true
	# En PC/laptop desktop empezamos en PC aunque haya pantalla táctil; al tocar cambia solo
	return false


func get_configured_input_mode() -> int:
	var sm := get_node_or_null("/root/SettingsManager")
	if sm != null and sm.has_method("get_mobile_setting"):
		return clampi(int(sm.call("get_mobile_setting", "input_mode", MODE_AUTO)), 0, 2)
	return MODE_AUTO


func _apply_configured_input_mode() -> void:
	var mode := get_configured_input_mode()
	match mode:
		MODE_FORCE_TOUCH:
			_set_touch_mode(true)
		MODE_FORCE_PC:
			_set_touch_mode(false)
		_:
			# En Auto respetamos el dispositivo nativo o la última entrada física reciente
			if _last_touch_event_sec > _last_pc_event_sec and _last_touch_event_sec > 0.0:
				_set_touch_mode(true)
			elif _last_pc_event_sec > _last_touch_event_sec and _last_pc_event_sec > 0.0:
				_set_touch_mode(false)
			else:
				_set_touch_mode(_detect_initial_touch_mode())


func _set_touch_mode(enabled: bool) -> void:
	if is_touch_mode == enabled:
		return
	is_touch_mode = enabled
	clear_touch_inputs()
	if not enabled:
		assist_target_locked = false
		assist_target_is_head = false
		assist_auto_firing = false
		assist_slowdown_mult = 1.0
		is_touch_quick_menu_open = false
	elif DisplayServer.get_name() != "headless":
		# En modo táctil nunca mantenemos el cursor atrapado
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	input_mode_changed.emit(is_touch_mode)


## Utilidad para pruebas automatizadas o toggles rápidos.
func set_touch_mode_override(mode: int, persist: bool = true) -> void:
	var sm := get_node_or_null("/root/SettingsManager")
	if sm != null and sm.has_method("set_mobile_setting"):
		sm.call("set_mobile_setting", "input_mode", clampi(mode, 0, 2), persist)
	else:
		_set_touch_mode(mode == MODE_FORCE_TOUCH)


func is_touch_mouse_preview_enabled() -> bool:
	return is_touch_mode and not _is_native_mobile_os


func clear_touch_inputs() -> void:
	_touch_move_vec = Vector2.ZERO
	touch_sprint_requested = false
	touch_fire_held = false
	touch_ads_fire_held = false
	touch_fire_just_pressed = false
	touch_ads_active = false
	touch_jump_held = false
	touch_jump_just_pressed = false
	touch_reload_just_pressed = false
	touch_fire_mode_just_pressed = false
	touch_interact_just_pressed = false
	touch_respawn_just_pressed = false
	_movement_touch_index = -1
	_look_touch_index = -1


## Devuelve `true` cuando el jugador puede moverse/disparar/interactuar en partida.
## En PC exige cursor capturado; en móvil permite cursor visible si no hay overlays/menús abiertos.
func is_gameplay_active() -> bool:
	if get_tree() == null or get_tree().paused:
		return false
	if is_touch_layout_editing or is_touch_quick_menu_open:
		return false
	var chat := get_node_or_null("/root/Chat")
	if chat != null and chat.has_method("is_open") and bool(chat.call("is_open")):
		return false
	if is_touch_mode:
		var hud := get_node_or_null("/root/Hud")
		if hud != null and hud.has_method("is_inventory_open") and bool(hud.call("is_inventory_open")):
			return false
		var smatch := get_tree().get_first_node_in_group("sector_match")
		if smatch != null and bool(smatch.get("_pending_team_select")):
			return false
		return true
	return Input.mouse_mode == Input.MOUSE_MODE_CAPTURED


## Detección inteligente en caliente (solo en `MODE_AUTO`).
func _input(event: InputEvent) -> void:
	if DisplayServer.get_name() == "headless":
		return
	if get_configured_input_mode() != MODE_AUTO:
		return
	if is_touch_layout_editing:
		return

	var now_sec := Time.get_ticks_msec() / 1000.0
	if event is InputEventScreenTouch or event is InputEventScreenDrag:
		# Ignorar eventos sintéticos emulados por ratón (`device == -1`)
		if event.device != InputEvent.DEVICE_ID_EMULATION:
			_last_touch_event_sec = now_sec
			if not is_touch_mode:
				_set_touch_mode(true)
		return

	if now_sec - _last_touch_event_sec < AUTO_SWITCH_COOLDOWN_SEC:
		return

	if event is InputEventKey and event.pressed and not event.echo:
		var kc := (event as InputEventKey).physical_keycode
		if kc in [KEY_W, KEY_A, KEY_S, KEY_D, KEY_SPACE, KEY_SHIFT, KEY_CTRL, KEY_R, KEY_E, KEY_B, KEY_V, KEY_TAB]:
			# Ignorar si el chat u otro LineEdit tiene foco (teclado virtual Android)
			var vp := get_viewport()
			var focus_owner := vp.gui_get_focus_owner() if vp != null else null
			if focus_owner is LineEdit or focus_owner is TextEdit:
				return
			_last_pc_event_sec = now_sec
			if is_touch_mode:
				_set_touch_mode(false)
	elif event is InputEventMouseMotion:
		var mm := event as InputEventMouseMotion
		# En Android los toques emulan mouse con device == -1; solo un ratón físico real cambia a PC
		if mm.device != InputEvent.DEVICE_ID_EMULATION and mm.relative.length_squared() >= 16.0:
			if not _is_native_mobile_os or Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
				_last_pc_event_sec = now_sec
				if is_touch_mode:
					_set_touch_mode(false)


func _unhandled_input(event: InputEvent) -> void:
	if not is_touch_mode or has_active_touch_hud or is_touch_layout_editing:
		return
	if event is InputEventScreenTouch:
		_handle_screen_touch(event)
	elif event is InputEventScreenDrag:
		_handle_screen_drag(event)


func _handle_screen_touch(event: InputEventScreenTouch) -> void:
	var is_left_half := event.position.x < get_viewport().get_visible_rect().size.x * 0.5
	if event.pressed:
		if is_left_half and _movement_touch_index == -1:
			_movement_touch_index = event.index
			_movement_touch_origin = event.position
			_movement_touch_current = event.position
		elif not is_left_half and _look_touch_index == -1:
			_look_touch_index = event.index
			_look_touch_last = event.position
	else:
		if event.index == _movement_touch_index:
			_movement_touch_index = -1
			_movement_touch_current = _movement_touch_origin
		elif event.index == _look_touch_index:
			_look_touch_index = -1


func _handle_screen_drag(event: InputEventScreenDrag) -> void:
	if event.index == _movement_touch_index:
		_movement_touch_current = event.position
	elif event.index == _look_touch_index:
		var raw := event.position - _look_touch_last
		_look_touch_last = event.position
		emit_touch_look(raw, touch_ads_active)


## Actualizado por `TouchControlsHud` desde el joystick virtual.
func set_touch_move_vector(vec: Vector2, want_sprint: bool = false) -> void:
	_touch_move_vec = vec.limit_length(1.0)
	touch_sprint_requested = want_sprint


## Emite rotación de cámara desde un arrastre táctil aplicando sensibilidad, ADS, invert_y y aim assist.
func emit_touch_look(raw_pixel_delta: Vector2, is_ads: bool = false) -> void:
	if raw_pixel_delta == Vector2.ZERO:
		return
	var sm := get_node_or_null("/root/SettingsManager")
	var sens := float(sm.call("get_mobile_setting", "touch_sensitivity", 1.0)) if sm != null else 1.0
	var ads_mult := float(sm.call("get_mobile_setting", "ads_sensitivity_mult", 0.62)) if sm != null else 0.62
	var invert_y := bool(sm.call("get_mobile_setting", "invert_y", false)) if sm != null else false

	# Normalizar sutilmente respecto al ancho de pantalla para sensación consistente en distintos celulares
	var vp_w := maxf(get_viewport().get_visible_rect().size.x, 640.0) if get_viewport() != null else 1280.0
	var dpi_norm := 1280.0 / vp_w
	var mult := BASE_TOUCH_LOOK_SENSITIVITY * sens * dpi_norm * assist_slowdown_mult
	if is_ads:
		mult *= ads_mult

	var out := raw_pixel_delta * mult
	if invert_y:
		out.y = -out.y
	touch_last_look_time_sec = Time.get_ticks_msec() / 1000.0
	look_input.emit(out)


## Emite rotación de cámara directa en radianes (usada por `MobileAimAssist` / giroscopio).
func emit_look_radians(delta_rad: Vector2) -> void:
	if delta_rad.length_squared() > 0.0:
		look_input.emit(delta_rad)


func consume_touch_fire_just_pressed() -> bool:
	var v := touch_fire_just_pressed
	touch_fire_just_pressed = false
	return v


func consume_touch_jump_just_pressed() -> bool:
	var v := touch_jump_just_pressed
	touch_jump_just_pressed = false
	return v


func consume_touch_reload_just_pressed() -> bool:
	var v := touch_reload_just_pressed
	touch_reload_just_pressed = false
	return v


func consume_touch_fire_mode_just_pressed() -> bool:
	var v := touch_fire_mode_just_pressed
	touch_fire_mode_just_pressed = false
	return v


func consume_touch_interact_just_pressed() -> bool:
	var v := touch_interact_just_pressed
	touch_interact_just_pressed = false
	return v


func consume_touch_respawn_just_pressed() -> bool:
	var v := touch_respawn_just_pressed
	touch_respawn_just_pressed = false
	return v


func trigger_haptic(duration_ms: int = 16, amplitude: float = 0.35) -> void:
	if not is_touch_mode or not _is_native_mobile_os:
		return
	var sm := get_node_or_null("/root/SettingsManager")
	if sm != null and not bool(sm.call("get_mobile_setting", "haptic_feedback", true)):
		return
	Input.vibrate_handheld(clampi(duration_ms, 5, 80), clampf(amplitude, 0.1, 1.0))


## Devuelve el vector de movimiento normalizado (x = strafe, y = adelante/atrás).
func get_movement_vector() -> Vector2:
	if is_touch_mode:
		if not is_gameplay_active():
			return Vector2.ZERO
		if has_active_touch_hud:
			return _touch_move_vec
		if _movement_touch_index == -1:
			return Vector2.ZERO
		var offset := _movement_touch_current - _movement_touch_origin
		return offset.limit_length(TOUCH_JOYSTICK_MAX_RADIUS) / TOUCH_JOYSTICK_MAX_RADIUS

	if Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
		return Vector2.ZERO

	var vec := Vector2.ZERO
	vec.x = float(Input.is_physical_key_pressed(KEY_D) or Input.is_action_pressed("ui_right")) \
		- float(Input.is_physical_key_pressed(KEY_A) or Input.is_action_pressed("ui_left"))
	vec.y = float(Input.is_physical_key_pressed(KEY_S) or Input.is_action_pressed("ui_down")) \
		- float(Input.is_physical_key_pressed(KEY_W) or Input.is_action_pressed("ui_up"))

	vec.x += Input.get_joy_axis(0, JOY_AXIS_LEFT_X)
	vec.y += Input.get_joy_axis(0, JOY_AXIS_LEFT_Y)
	return vec.limit_length(1.0)


## Devuelve deltas de ratón en PC (en móvil los deltas llegan por la señal `look_input`).
func get_mouse_look_delta(event: InputEvent) -> Vector2:
	if not is_touch_mode and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED and event is InputEventMouseMotion:
		return (event as InputEventMouseMotion).relative * MOUSE_LOOK_SENSITIVITY
	return Vector2.ZERO
