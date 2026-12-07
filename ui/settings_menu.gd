extends Control
## Menu de configuracion: dos pestañas - "Controles" (reconfigurar teclas) y
## "Graficos" (chunks renderizados, modo ventana, vsync). Usa el mismo estilo
## de panel semi transparente que el selector de mundos.

@onready var controls_tab: Button = $Panel/VBox/Tabs/ControlsTab
@onready var graphics_tab: Button = $Panel/VBox/Tabs/GraphicsTab
@onready var controls_panel: Control = $Panel/VBox/Content/ControlsPanel
@onready var graphics_panel: Control = $Panel/VBox/Content/GraphicsPanel
@onready var back_button: Button = $Panel/VBox/Buttons/BackButton

# Controles
@onready var key_buttons: Dictionary = {
	"move_forward": $Panel/VBox/Content/ControlsPanel/ForwardRow/KeyButton,
	"move_back": $Panel/VBox/Content/ControlsPanel/BackRow/KeyButton,
	"move_left": $Panel/VBox/Content/ControlsPanel/LeftRow/KeyButton,
	"move_right": $Panel/VBox/Content/ControlsPanel/RightRow/KeyButton,
	"jump": $Panel/VBox/Content/ControlsPanel/JumpRow/KeyButton,
	"interact": $Panel/VBox/Content/ControlsPanel/InteractRow/KeyButton,
	"toggle_inventory": $Panel/VBox/Content/ControlsPanel/InventoryRow/KeyButton,
}

# Graficos
@onready var chunks_label: Label = $Panel/VBox/Content/GraphicsPanel/ChunksRow/ChunksLabel
@onready var chunks_spin: SpinBox = $Panel/VBox/Content/GraphicsPanel/ChunksRow/ChunksSpin
@onready var window_option: OptionButton = $Panel/VBox/Content/GraphicsPanel/WindowRow/WindowOption
@onready var vsync_check: CheckButton = $Panel/VBox/Content/GraphicsPanel/VsyncRow/VsyncCheck
@onready var shadows_option: OptionButton = $Panel/VBox/Content/GraphicsPanel/ShadowsRow/ShadowsOption

const TouchControlsHudScript = preload("res://ui/touch_controls_hud.gd")

var _awaiting_key: String = ""
var _mobile_tab: Button = null
var _mobile_panel: VBoxContainer = null
var _mobile_scroll_vbox: VBoxContainer = null


func _ready() -> void:
	controls_tab.pressed.connect(func(): _show_tab_id("controls"))
	graphics_tab.pressed.connect(func(): _show_tab_id("graphics"))
	back_button.pressed.connect(_on_back_pressed)
	_build_mobile_tab()

	# Conectar botones de teclas
	for action in key_buttons.keys():
		key_buttons[action].pressed.connect(_on_key_button_pressed.bind(action))

	# Conectar graficos
	chunks_spin.value_changed.connect(_on_chunks_changed)
	window_option.item_selected.connect(_on_window_changed)
	vsync_check.toggled.connect(_on_vsync_changed)
	shadows_option.item_selected.connect(_on_shadows_changed)

	# Opciones del modo ventana
	window_option.add_item("Ventana")
	window_option.add_item("Pantalla completa")
	window_option.add_item("Sin bordes")

	# Opciones de sombras
	shadows_option.add_item("Sombras detalladas")
	shadows_option.add_item("Sombras simples")

	_refresh_controls()
	_refresh_graphics()
	_refresh_mobile()
	_show_tab_id("mobile" if InputManager.is_touch_mode else "controls")


func _build_mobile_tab() -> void:
	var tabs := get_node_or_null("Panel/VBox/Tabs") as HBoxContainer
	var content := get_node_or_null("Panel/VBox/Content") as Control
	if tabs == null or content == null:
		return

	_mobile_tab = Button.new()
	_mobile_tab.name = "MobileTab"
	_mobile_tab.toggle_mode = true
	_mobile_tab.text = "Movil / Tactil"
	_mobile_tab.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_mobile_tab.pressed.connect(func(): _show_tab_id("mobile"))
	tabs.add_child(_mobile_tab)

	_mobile_panel = VBoxContainer.new()
	_mobile_panel.name = "MobilePanel"
	_mobile_panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_mobile_panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_mobile_panel.grow_vertical = Control.GROW_DIRECTION_BOTH
	_mobile_panel.add_theme_constant_override("separation", 8)
	_mobile_panel.visible = false
	content.add_child(_mobile_panel)

	var top_btns := HBoxContainer.new()
	top_btns.add_theme_constant_override("separation", 8)
	_mobile_panel.add_child(top_btns)

	var btn_edit := Button.new()
	btn_edit.text = "Mover / Editar botones táctiles"
	btn_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	btn_edit.custom_minimum_size = Vector2(0, 38)
	var esb := StyleBoxFlat.new()
	esb.bg_color = Color(0.18, 0.52, 0.30, 1.0)
	esb.border_color = Color(0.50, 0.96, 0.64, 1.0)
	esb.set_border_width_all(1)
	esb.set_corner_radius_all(5)
	btn_edit.add_theme_stylebox_override("normal", esb)
	btn_edit.pressed.connect(func() -> void:
		SettingsManager.request_touch_editor()
	)
	top_btns.add_child(btn_edit)

	var btn_rst := Button.new()
	btn_rst.text = "Restablecer"
	btn_rst.custom_minimum_size = Vector2(115, 38)
	btn_rst.pressed.connect(func() -> void:
		SettingsManager.reset_mobile_settings()
		_refresh_mobile()
	)
	top_btns.add_child(btn_rst)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_mobile_panel.add_child(scroll)

	_mobile_scroll_vbox = VBoxContainer.new()
	_mobile_scroll_vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_mobile_scroll_vbox.add_theme_constant_override("separation", 7)
	scroll.add_child(_mobile_scroll_vbox)


func _refresh_mobile() -> void:
	if _mobile_scroll_vbox != null:
		TouchControlsHudScript.build_mobile_settings_controls(_mobile_scroll_vbox, true)


func _unhandled_input(event: InputEvent) -> void:
	if _awaiting_key.is_empty():
		return
	if event is InputEventKey and event.pressed:
		var keycode: int = (event as InputEventKey).physical_keycode
		if keycode != KEY_ESCAPE:
			SettingsManager.set_key(_awaiting_key, keycode)
		_awaiting_key = ""
		_refresh_controls()
		get_viewport().set_input_as_handled()


## Muestra la pestaña indicada: "controls", "graphics" o "mobile".
func _show_tab_id(tab_id: String) -> void:
	var is_ctrl := (tab_id == "controls")
	var is_gfx := (tab_id == "graphics")
	var is_mob := (tab_id == "mobile")
	controls_panel.visible = is_ctrl
	graphics_panel.visible = is_gfx
	if _mobile_panel != null:
		_mobile_panel.visible = is_mob
	controls_tab.button_pressed = is_ctrl
	graphics_tab.button_pressed = is_gfx
	if _mobile_tab != null:
		_mobile_tab.button_pressed = is_mob
	if is_mob:
		_refresh_mobile()


func _show_tab(show_controls: bool) -> void:
	_show_tab_id("controls" if show_controls else "graphics")


## Refresca los botones de teclas con la configuracion actual.
func _refresh_controls() -> void:
	for action in key_buttons.keys():
		var btn: Button = key_buttons[action]
		btn.text = SettingsManager.key_name(SettingsManager.get_key(action))


## Refresca los controles de graficos con la configuracion actual.
func _refresh_graphics() -> void:
	var dist := SettingsManager.get_view_distance()
	chunks_spin.set_value_no_signal(dist)
	_update_chunks_label(dist)
	window_option.selected = SettingsManager.graphics.get("window_mode", 0)
	vsync_check.button_pressed = SettingsManager.graphics.get("vsync", true)
	shadows_option.selected = SettingsManager.get_shadow_mode()


func _update_chunks_label(dist: int) -> void:
	if chunks_label == null:
		return
	var side := dist * 2 + 1
	chunks_label.text = "Distancia de chunks (%dx%d = %d)" % [side, side, side * side]


func _on_key_button_pressed(action: String) -> void:
	_awaiting_key = action
	for btn in key_buttons.values():
		btn.text = "..." if btn == key_buttons[action] else SettingsManager.key_name(SettingsManager.get_key(action))


func _on_chunks_changed(value: float) -> void:
	var dist := int(value)
	_update_chunks_label(dist)
	SettingsManager.set_view_distance(dist)


func _on_window_changed(index: int) -> void:
	SettingsManager.graphics["window_mode"] = index
	SettingsManager.save_settings()
	SettingsManager.apply_graphics()


func _on_vsync_changed(enabled: bool) -> void:
	SettingsManager.graphics["vsync"] = enabled
	SettingsManager.save_settings()
	SettingsManager.apply_graphics()


func _on_shadows_changed(index: int) -> void:
	SettingsManager.set_shadow_mode(index)


signal back_requested

func _on_back_pressed() -> void:
	if chunks_spin != null:
		chunks_spin.apply()
	if back_requested.get_connections().size() > 0:
		back_requested.emit()
	else:
		get_tree().change_scene_to_file("res://ui/main_menu.tscn")
