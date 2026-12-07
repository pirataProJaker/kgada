extends Node
## Autoload singleton ("SettingsManager"): guarda y recupera la configuracion
## del jugador (controles PC, graficos, controles Android/tactiles y layout HUD)
## en user://settings.cfg (formato ConfigFile).

const SETTINGS_PATH := "user://settings.cfg"

# Acciones configurables (tecla fisica por defecto en PC)
const DEFAULT_KEYS := {
	"move_forward": KEY_W,
	"move_back": KEY_S,
	"move_left": KEY_A,
	"move_right": KEY_D,
	"jump": KEY_SPACE,
	"interact": KEY_E,
	"toggle_inventory": KEY_V,
}

signal shadow_settings_changed(mode: int)
signal view_distance_changed(view_distance: int)
signal mobile_settings_changed()
signal touch_layout_changed()
signal touch_editor_requested()

# Configuracion de graficos por defecto
const DEFAULT_GRAPHICS := {
	"view_distance_chunks": 1,   # radio en chunks (1 = 3x3 = 9 chunks)
	"window_mode": 0,            # 0 = ventana, 1 = pantalla completa, 2 = sin bordes
	"vsync": true,
	"low_spec_foliage": false,   # follaje detallado completo (STANDARD) por defecto
	"shadow_mode": 0,            # 0 = Sombras detalladas, 1 = Sombras simples (icosaedro GPU proxy)
}

# Configuracion inteligente de controles Android / tactiles por defecto
#   input_mode:     0 = Auto (PC <-> Celular), 1 = Siempre tactil, 2 = Solo PC
#   auto_fire_mode: 0 = Desactivado, 1 = Solo al apuntar (ADS), 2 = Siempre al mirar enemigo
#   ads_mode:       0 = Toggle (tocar), 1 = Mantener (Hold)
#   gyro_mode:      0 = Desactivado, 1 = Solo ADS, 2 = Siempre
const DEFAULT_MOBILE := {
	"input_mode": 0,
	"touch_sensitivity": 1.0,
	"ads_sensitivity_mult": 0.62,
	"global_opacity": 0.80,
	"dynamic_joystick": true,
	"auto_sprint": true,
	"aim_while_firing": true,
	"ads_mode": 0,
	"one_tap_ads_fire": false,
	"auto_fire_mode": 2,
	"auto_fire_delay_ms": 130,
	"auto_reload": true,
	"aim_assist_enabled": true,
	"aim_assist_strength": 0.55,
	"gyro_mode": 0,
	"gyro_sensitivity": 1.0,
	"show_left_fire": true,
	"invert_y": false,
	"haptic_feedback": true,
}

# Nombres legibles para el editor de layout tactil
const TOUCH_CONTROL_LABELS := {
	"settings": "Configuracion (⚙)",
	"share_logs": "Enviar Logs (!)",
	"chat": "Chat",
	"scoreboard": "Marcador",
	"pause": "Pausa",
	"joystick": "Joystick",
	"fire_right": "Disparo Der.",
	"fire_left": "Disparo Izq.",
	"ads": "Apuntar (ADS)",
	"jump": "Saltar",
	"crouch": "Agacharse",
	"reload": "Recargar",
	"fire_mode": "AUTO / SEMI",
	"interact": "Interactuar [E]",
	"quick_heal": "Curacion Rapida",
	"weapon_swap": "Cambiar Arma",
	"inventory": "Mochila",
}

# Controles obligatorios que no se pueden ocultar completamente
const TOUCH_LOCKED_VISIBLE: Array[String] = ["settings", "joystick", "fire_right"]

# Preset ergonomico por defecto: 2 dedos (pulgares), posiciones normalizadas (0..1)
const PRESET_TWO_THUMB := {
	"settings":    {"x": 0.036, "y": 0.068, "scale": 0.86, "opacity": 0.92, "visible": true},
	"share_logs":  {"x": 0.090, "y": 0.068, "scale": 0.78, "opacity": 0.88, "visible": true},
	"chat":        {"x": 0.146, "y": 0.068, "scale": 0.80, "opacity": 0.80, "visible": true},
	"scoreboard":  {"x": 0.204, "y": 0.068, "scale": 0.80, "opacity": 0.80, "visible": true},
	"pause":       {"x": 0.960, "y": 0.068, "scale": 0.84, "opacity": 0.88, "visible": true},
	"joystick":    {"x": 0.145, "y": 0.720, "scale": 1.00, "opacity": 0.85, "visible": true},
	"fire_left":   {"x": 0.110, "y": 0.435, "scale": 0.92, "opacity": 0.85, "visible": true},
	"inventory":   {"x": 0.275, "y": 0.650, "scale": 0.78, "opacity": 0.78, "visible": true},
	"quick_heal":  {"x": 0.275, "y": 0.790, "scale": 0.86, "opacity": 0.88, "visible": true},
	"fire_right":  {"x": 0.865, "y": 0.665, "scale": 1.16, "opacity": 0.92, "visible": true},
	"ads":         {"x": 0.748, "y": 0.560, "scale": 1.00, "opacity": 0.88, "visible": true},
	"jump":        {"x": 0.918, "y": 0.465, "scale": 0.94, "opacity": 0.86, "visible": true},
	"crouch":      {"x": 0.782, "y": 0.800, "scale": 0.90, "opacity": 0.85, "visible": true},
	"reload":      {"x": 0.680, "y": 0.765, "scale": 0.88, "opacity": 0.86, "visible": true},
	"fire_mode":   {"x": 0.680, "y": 0.625, "scale": 0.76, "opacity": 0.80, "visible": true},
	"interact":    {"x": 0.595, "y": 0.515, "scale": 0.96, "opacity": 0.92, "visible": true},
	"weapon_swap": {"x": 0.918, "y": 0.335, "scale": 0.84, "opacity": 0.84, "visible": true},
}

# Preset avanzado: 4 dedos (garra / claw)
const PRESET_FOUR_FINGER := {
	"settings":    {"x": 0.036, "y": 0.068, "scale": 0.82, "opacity": 0.90, "visible": true},
	"share_logs":  {"x": 0.090, "y": 0.068, "scale": 0.76, "opacity": 0.88, "visible": true},
	"chat":        {"x": 0.255, "y": 0.068, "scale": 0.76, "opacity": 0.78, "visible": true},
	"scoreboard":  {"x": 0.315, "y": 0.068, "scale": 0.76, "opacity": 0.78, "visible": true},
	"pause":       {"x": 0.960, "y": 0.068, "scale": 0.82, "opacity": 0.88, "visible": true},
	"joystick":    {"x": 0.145, "y": 0.735, "scale": 1.00, "opacity": 0.82, "visible": true},
	"fire_left":   {"x": 0.125, "y": 0.240, "scale": 1.18, "opacity": 0.92, "visible": true},
	"inventory":   {"x": 0.270, "y": 0.665, "scale": 0.78, "opacity": 0.76, "visible": true},
	"quick_heal":  {"x": 0.270, "y": 0.800, "scale": 0.86, "opacity": 0.86, "visible": true},
	"fire_right":  {"x": 0.885, "y": 0.755, "scale": 0.92, "opacity": 0.72, "visible": true},
	"ads":         {"x": 0.865, "y": 0.235, "scale": 1.12, "opacity": 0.92, "visible": true},
	"jump":        {"x": 0.760, "y": 0.220, "scale": 0.96, "opacity": 0.88, "visible": true},
	"crouch":      {"x": 0.760, "y": 0.365, "scale": 0.92, "opacity": 0.86, "visible": true},
	"reload":      {"x": 0.775, "y": 0.775, "scale": 0.88, "opacity": 0.86, "visible": true},
	"fire_mode":   {"x": 0.690, "y": 0.660, "scale": 0.76, "opacity": 0.80, "visible": true},
	"interact":    {"x": 0.600, "y": 0.520, "scale": 0.96, "opacity": 0.92, "visible": true},
	"weapon_swap": {"x": 0.915, "y": 0.455, "scale": 0.84, "opacity": 0.84, "visible": true},
}

var keys: Dictionary = {}
var graphics: Dictionary = {}
var mobile: Dictionary = {}
var touch_layout: Dictionary = {}


func _ready() -> void:
	load_settings()


## Carga la configuracion desde user://settings.cfg (o usa los valores por defecto).
func load_settings() -> void:
	keys = DEFAULT_KEYS.duplicate()
	graphics = DEFAULT_GRAPHICS.duplicate()
	mobile = DEFAULT_MOBILE.duplicate()
	touch_layout = _clone_layout(PRESET_TWO_THUMB)

	var config := ConfigFile.new()
	var err := config.load(SETTINGS_PATH)
	if err != OK:
		return

	for action in DEFAULT_KEYS.keys():
		if config.has_section_key("controls", action):
			keys[action] = config.get_value("controls", action, DEFAULT_KEYS[action])

	for setting in DEFAULT_GRAPHICS.keys():
		if config.has_section_key("graphics", setting):
			graphics[setting] = config.get_value("graphics", setting, DEFAULT_GRAPHICS[setting])

	for mkey in DEFAULT_MOBILE.keys():
		if config.has_section_key("mobile", mkey):
			mobile[mkey] = config.get_value("mobile", mkey, DEFAULT_MOBILE[mkey])

	for cid in PRESET_TWO_THUMB.keys():
		var def_entry: Dictionary = PRESET_TWO_THUMB[cid]
		var entry: Dictionary = def_entry.duplicate()
		if config.has_section_key("touch_layout", cid + "_x"):
			entry["x"] = clampf(float(config.get_value("touch_layout", cid + "_x", def_entry["x"])), 0.02, 0.98)
		if config.has_section_key("touch_layout", cid + "_y"):
			entry["y"] = clampf(float(config.get_value("touch_layout", cid + "_y", def_entry["y"])), 0.04, 0.96)
		if config.has_section_key("touch_layout", cid + "_scale"):
			entry["scale"] = clampf(float(config.get_value("touch_layout", cid + "_scale", def_entry["scale"])), 0.55, 1.80)
		if config.has_section_key("touch_layout", cid + "_opacity"):
			entry["opacity"] = clampf(float(config.get_value("touch_layout", cid + "_opacity", def_entry["opacity"])), 0.20, 1.0)
		if config.has_section_key("touch_layout", cid + "_visible"):
			var vis := bool(config.get_value("touch_layout", cid + "_visible", def_entry["visible"]))
			entry["visible"] = true if TOUCH_LOCKED_VISIBLE.has(cid) else vis
		touch_layout[cid] = entry


## Guarda toda la configuracion actual en user://settings.cfg.
func save_settings() -> void:
	var config := ConfigFile.new()
	for action in keys.keys():
		config.set_value("controls", action, keys[action])
	for setting in graphics.keys():
		config.set_value("graphics", setting, graphics[setting])
	for mkey in mobile.keys():
		config.set_value("mobile", mkey, mobile[mkey])
	for cid in touch_layout.keys():
		var e: Dictionary = touch_layout[cid]
		config.set_value("touch_layout", cid + "_x", float(e.get("x", 0.5)))
		config.set_value("touch_layout", cid + "_y", float(e.get("y", 0.5)))
		config.set_value("touch_layout", cid + "_scale", float(e.get("scale", 1.0)))
		config.set_value("touch_layout", cid + "_opacity", float(e.get("opacity", 0.85)))
		config.set_value("touch_layout", cid + "_visible", bool(e.get("visible", true)))
	config.save(SETTINGS_PATH)


## --- Teclas PC ---

func get_key(action: String) -> int:
	return keys.get(action, DEFAULT_KEYS.get(action, KEY_UNKNOWN))


func set_key(action: String, keycode: int) -> void:
	keys[action] = keycode
	save_settings()


static func key_name(keycode: int) -> String:
	return OS.get_keycode_string(keycode)


## --- Graficos ---

func apply_graphics() -> void:
	if OS.has_feature("android") or OS.has_feature("ios"):
		return
	var mode: int = graphics.get("window_mode", 0)
	match mode:
		0:
			DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
		1:
			DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)
		2:
			DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)
			DisplayServer.window_set_flag(DisplayServer.WINDOW_FLAG_BORDERLESS, true)
	DisplayServer.window_set_vsync_mode(
		DisplayServer.VSYNC_ENABLED if graphics.get("vsync", true) else DisplayServer.VSYNC_DISABLED
	)


func get_view_distance() -> int:
	return clampi(int(graphics.get("view_distance_chunks", 1)), 1, 8)


func set_view_distance(value: int) -> void:
	var clamped := clampi(value, 1, 8)
	graphics["view_distance_chunks"] = clamped
	save_settings()
	view_distance_changed.emit(clamped)


func is_low_spec_foliage() -> bool:
	return bool(graphics.get("low_spec_foliage", false))


func get_shadow_mode() -> int:
	return int(graphics.get("shadow_mode", 0))


func set_shadow_mode(mode: int) -> void:
	graphics["shadow_mode"] = mode
	save_settings()
	shadow_settings_changed.emit(mode)


## --- Controles Android / Tactiles ---

func get_mobile_setting(key: String, fallback: Variant = null) -> Variant:
	if mobile.has(key):
		return mobile[key]
	if DEFAULT_MOBILE.has(key):
		return DEFAULT_MOBILE[key]
	return fallback


func set_mobile_setting(key: String, value: Variant, persist: bool = true) -> void:
	mobile[key] = value
	if key == "show_left_fire" and touch_layout.has("fire_left"):
		(touch_layout["fire_left"] as Dictionary)["visible"] = bool(value)
		touch_layout_changed.emit()
	if persist:
		save_settings()
	mobile_settings_changed.emit()


func reset_mobile_settings() -> void:
	mobile = DEFAULT_MOBILE.duplicate()
	save_settings()
	mobile_settings_changed.emit()


func get_touch_control_layout(control_id: String) -> Dictionary:
	if touch_layout.has(control_id):
		return (touch_layout[control_id] as Dictionary).duplicate()
	if PRESET_TWO_THUMB.has(control_id):
		return (PRESET_TWO_THUMB[control_id] as Dictionary).duplicate()
	return {"x": 0.5, "y": 0.5, "scale": 1.0, "opacity": 0.85, "visible": true}


func get_all_touch_layouts() -> Dictionary:
	return _clone_layout(touch_layout)


func set_all_touch_layouts(new_layout: Dictionary, persist: bool = true) -> void:
	var clean := _clone_layout(PRESET_TWO_THUMB)
	for cid in clean.keys():
		if new_layout.has(cid) and new_layout[cid] is Dictionary:
			var src: Dictionary = new_layout[cid]
			var dst: Dictionary = clean[cid]
			dst["x"] = clampf(float(src.get("x", dst["x"])), 0.02, 0.98)
			dst["y"] = clampf(float(src.get("y", dst["y"])), 0.04, 0.96)
			dst["scale"] = clampf(float(src.get("scale", dst["scale"])), 0.55, 1.80)
			dst["opacity"] = clampf(float(src.get("opacity", dst["opacity"])), 0.20, 1.0)
			dst["visible"] = true if TOUCH_LOCKED_VISIBLE.has(cid) else bool(src.get("visible", dst["visible"]))
	touch_layout = clean
	if touch_layout.has("fire_left"):
		mobile["show_left_fire"] = bool((touch_layout["fire_left"] as Dictionary).get("visible", true))
	if persist:
		save_settings()
	touch_layout_changed.emit()
	mobile_settings_changed.emit()


func apply_touch_preset(preset_id: String, persist: bool = true) -> void:
	var src := PRESET_FOUR_FINGER if preset_id == "claw" else PRESET_TWO_THUMB
	set_all_touch_layouts(src, persist)


func request_touch_editor() -> void:
	touch_editor_requested.emit()


static func _clone_layout(src: Dictionary) -> Dictionary:
	var out: Dictionary = {}
	for k in src.keys():
		if src[k] is Dictionary:
			out[k] = (src[k] as Dictionary).duplicate()
	return out
