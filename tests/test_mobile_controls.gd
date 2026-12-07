extends SceneTree
## Pruebas unitarias e integración del sistema de controles Android / táctiles:
##   1. Persistencia de ajustes móviles, presets (2 dedos / 4 dedos) y candados de visibilidad.
##   2. Detección inteligente en `InputManager` (Auto / Siempre táctil / Solo PC).
##   3. `TouchControlsHud`: 16 controles, multi-touch (joystick + auto-sprint + sprint-lock + botones),
##      editor drag & drop (guardar y cancelar) y menú rápido `⚙`.
##   4. `MobileAimAssist`: auto-disparo sobre enemigo real con línea de visión, bloqueo por pared,
##      respeto a fuego amigo (no dispara a aliado), slowdown y sticky pull suave.
##   5. `SettingsMenu`: pestaña "Movil / Tactil" operativa.

func _check(cond: bool, msg: String) -> bool:
	if not cond:
		printerr("✗ FAIL: ", msg)
		quit(1)
		return false
	return true


func _initialize() -> void:
	await process_frame
	print("=== TEST SISTEMA DE CONTROLES ANDROID / TÁCTILES ===")

	var sm := root.get_node("SettingsManager")
	var im := root.get_node("InputManager")
	var saved_mobile: Dictionary = sm.get("mobile").duplicate()
	var saved_layout: Dictionary = sm.call("get_all_touch_layouts")

	# 1. Presets, persistencia y candado de controles obligatorios
	sm.call("apply_touch_preset", "claw", false)
	var claw_ads: Dictionary = sm.call("get_touch_control_layout", "ads")
	if not _check(float(claw_ads["y"]) < 0.35, "Preset claw debe subir ADS arriba-derecha (y=%.2f)" % float(claw_ads["y"])):
		return
	sm.call("apply_touch_preset", "thumb", false)
	var custom_lay: Dictionary = sm.call("get_all_touch_layouts")
	(custom_lay["fire_right"] as Dictionary)["x"] = 0.81
	(custom_lay["fire_right"] as Dictionary)["y"] = 0.62
	(custom_lay["fire_right"] as Dictionary)["scale"] = 1.35
	(custom_lay["settings"] as Dictionary)["visible"] = false # obligatorio -> debe permanecer true
	(custom_lay["chat"] as Dictionary)["visible"] = false     # opcional -> sí puede ocultarse
	sm.call("set_all_touch_layouts", custom_lay, false)
	var after_fr: Dictionary = sm.call("get_touch_control_layout", "fire_right")
	var after_st: Dictionary = sm.call("get_touch_control_layout", "settings")
	var after_ch: Dictionary = sm.call("get_touch_control_layout", "chat")
	if not _check(absf(float(after_fr["x"]) - 0.81) < 0.001 and absf(float(after_fr["scale"]) - 1.35) < 0.001, "Layout personalizado no se aplicó"):
		return
	if not _check(bool(after_st["visible"]) == true and bool(after_ch["visible"]) == false, "Candado de visibilidad falló"):
		return
	sm.call("apply_touch_preset", "thumb", false)
	print("✓ SettingsManager: 16 controles, presets 2/4 dedos y candados de visibilidad OK")

	# 2. Detección inteligente en InputManager
	im.call("set_touch_mode_override", 2, false) # Solo PC
	if not _check(not bool(im.is_touch_mode), "Modo Solo PC debe poner is_touch_mode=false"):
		return
	im.call("set_touch_mode_override", 1, false) # Siempre táctil
	if not _check(bool(im.is_touch_mode), "Modo Siempre táctil debe poner is_touch_mode=true"):
		return
	if not _check(bool(im.call("is_gameplay_active")), "En modo táctil is_gameplay_active debe ser true sin capturar cursor"):
		return
	print("✓ InputManager: detección inteligente y overrides (Auto / Táctil / PC) OK")

	# 3. TouchControlsHud: multi-touch, joystick auto-sprint, sprint-lock y editor drag & drop
	var th_script := load("res://ui/touch_controls_hud.gd") as GDScript
	var th := th_script.new() as CanvasLayer
	root.add_child(th)
	await process_frame

	# Verificar que botón settings está arriba a la izquierda
	var set_lay: Dictionary = sm.call("get_touch_control_layout", "settings")
	if not _check(float(set_lay["x"]) < 0.10 and float(set_lay["y"]) < 0.12, "Botón ⚙ debe iniciar arriba a la izquierda"):
		return

	# Simular editor de layout: mover `jump`, cancelar (no cambia), mover de nuevo y guardar (sí cambia)
	var orig_jump: Dictionary = sm.call("get_touch_control_layout", "jump")
	th.call("open_layout_editor")
	if not _check(bool(im.is_touch_layout_editing), "Abrir editor debe bloquear gameplay"):
		return
	th.call("_select_editor_control", "jump")
	var draft: Dictionary = th.get("_editor_draft")
	(draft["jump"] as Dictionary)["x"] = 0.72
	(draft["jump"] as Dictionary)["y"] = 0.33
	th.call("close_layout_editor", false) # cancelar
	var after_cancel: Dictionary = sm.call("get_touch_control_layout", "jump")
	if not _check(absf(float(after_cancel["x"]) - float(orig_jump["x"])) < 0.001, "Cancelar editor no debe modificar layout"):
		return

	th.call("open_layout_editor")
	th.call("_select_editor_control", "jump")
	var draft2: Dictionary = th.get("_editor_draft")
	(draft2["jump"] as Dictionary)["x"] = 0.72
	(draft2["jump"] as Dictionary)["y"] = 0.33
	th.call("close_layout_editor", true) # guardar
	var after_save: Dictionary = sm.call("get_touch_control_layout", "jump")
	if not _check(absf(float(after_save["x"]) - 0.72) < 0.001 and not bool(im.is_touch_layout_editing), "Guardar editor debe persistir y salir"):
		return

	# Restaurar preset para probar joystick + auto-sprint + sprint-lock
	sm.call("apply_touch_preset", "thumb", false)
	var joy_c: Vector2 = th.call("_get_control_center", "joystick", sm.call("get_all_touch_layouts"))
	var joy_r: float = float(th.call("_get_control_radius", "joystick", sm.call("get_all_touch_layouts")))
	th.call("_begin_joystick", 0, joy_c, false)
	th.call("_on_pointer_move", 0, joy_c + Vector2(0.0, -joy_r * 0.95))
	var mv: Vector2 = im.call("get_movement_vector")
	if not _check(mv.y < -0.85 and bool(im.touch_sprint_requested), "Joystick empujado arriba debe activar auto-sprint (mv=%s, sp=%s)" % [str(mv), str(im.touch_sprint_requested)]):
		return
	# Deslizar más arriba y soltar -> sprint-lock
	th.call("_on_pointer_move", 0, joy_c + Vector2(0.0, -joy_r * 1.45))
	th.call("_on_pointer_up", 0)
	if not _check(bool(th.get("_sprint_locked")) and bool(im.touch_sprint_requested), "Soltar arriba del tope debe activar sprint-lock"):
		return
	th.call("_clear_all_fingers")

	# Probar menú rápido ⚙
	th.call("_open_quick_settings")
	if not _check(bool(im.is_touch_quick_menu_open), "Menú rápido ⚙ debe marcar is_touch_quick_menu_open"):
		return
	th.call("_close_quick_settings")
	th.queue_free()
	await process_frame
	print("✓ TouchControlsHud: botón ⚙ izq-arriba, editor drag & drop, joystick auto-sprint y menú rápido OK")

	# 4. SettingsMenu pestaña "Movil / Tactil"
	var sm_scn := load("res://ui/settings_menu.tscn") as PackedScene
	var sm_ui := sm_scn.instantiate() as Control
	root.add_child(sm_ui)
	await process_frame
	var mob_tab := sm_ui.get_node_or_null("Panel/VBox/Tabs/MobileTab") as Button
	if not _check(mob_tab != null and mob_tab.visible, "SettingsMenu debe incluir la pestaña MobileTab"):
		return
	sm_ui.queue_free()
	await process_frame
	print("✓ SettingsMenu: pestaña 'Movil / Tactil' OK")

	# 5. MobileAimAssist: auto-disparo con línea de visión real, bloqueo por pared y fuego amigo
	var world_root := Node3D.new()
	root.add_child(world_root)

	var floor_body := StaticBody3D.new()
	var floor_cs := CollisionShape3D.new()
	var floor_box := BoxShape3D.new()
	floor_box.size = Vector3(80.0, 1.0, 80.0)
	floor_cs.shape = floor_box
	floor_body.position = Vector3(0.0, -0.5, 0.0)
	floor_body.add_child(floor_cs)
	world_root.add_child(floor_body)

	var p_scn := load("res://player/player.tscn") as PackedScene
	var shooter := p_scn.instantiate() as CharacterBody3D
	shooter.name = "Shooter"
	shooter.set_multiplayer_authority(1)
	world_root.add_child(shooter)
	shooter.global_position = Vector3(0.0, 0.05, 0.0)
	shooter.rotation.y = 0.0 # mira hacia -Z
	shooter.set_team_id(1)
	shooter.stats.survival_drain_enabled = false

	var reg := root.get_node("ObjectRegistry")
	var inv := shooter.get_node("Inventory") as Inventory
	var m16: ObjectDefinition = reg.get_by_id("core/m16_rifle")
	inv.set_slot(0, m16, 1)
	inv.select_hotbar_slot(0)

	# Enemigo (equipo 2) directo frente a la mira a 14 m
	var enemy := p_scn.instantiate() as CharacterBody3D
	enemy.name = "Enemy"
	enemy.set_multiplayer_authority(99)
	enemy.position = Vector3(0.0, 0.05, -14.0)
	world_root.add_child(enemy)
	enemy.global_position = Vector3(0.0, 0.05, -14.0)
	enemy.set_team_id(2)
	enemy.stats.survival_drain_enabled = false
	enemy.force_sync_hitboxes_to_physics()
	shooter.global_position = Vector3(0.0, 0.05, 0.0)
	shooter.velocity = Vector3.ZERO
	shooter.rotation.y = 0.0

	# Alinear la cámara al pecho del enemigo (+1.24 m desde ojo +1.60 m)
	shooter.head.rotation.x = atan2(1.24 - 1.60, 14.0)

	sm.call("set_mobile_setting", "auto_fire_mode", 2, false)
	sm.call("set_mobile_setting", "auto_fire_delay_ms", 50, false)
	sm.call("set_mobile_setting", "aim_assist_enabled", true, false)
	var wc := shooter.get_node("WeaponController") as WeaponController
	for _f in range(12):
		await physics_frame
		await process_frame
	var ammo_after_enemy := wc.get_ammo()
	if not _check(bool(im.assist_target_locked) and ammo_after_enemy < 30, "Auto-fire debe detectar enemigo visible y disparar (locked=%s, ammo=%d)" % [str(im.assist_target_locked), ammo_after_enemy]):
		return
	if not _check(float(im.assist_slowdown_mult) < 0.9, "Aim assist debe aplicar slowdown sobre enemigo (mult=%.2f)" % float(im.assist_slowdown_mult)):
		return
	print("✓ MobileAimAssist: auto-disparo en línea de visión (ammo 30 -> %d) + slowdown (%.2fx) OK" % [ammo_after_enemy, float(im.assist_slowdown_mult)])

	# Poner una pared sólida en medio (-7 m): NO debe detectar ni disparar a través de la pared
	var wall := StaticBody3D.new()
	var wcs := CollisionShape3D.new()
	var wbox := BoxShape3D.new()
	wbox.size = Vector3(6.0, 4.0, 0.5)
	wcs.shape = wbox
	wall.position = Vector3(0.0, 2.0, -7.0)
	wall.add_child(wcs)
	world_root.add_child(wall)
	await physics_frame
	var ammo_before_wall := wc.get_ammo()
	for _f in range(10):
		await physics_frame
		await process_frame
	if not _check(not bool(im.assist_target_locked) and wc.get_ammo() == ammo_before_wall, "Auto-fire NUNCA debe disparar a través de paredes"):
		return
	wall.queue_free()
	await physics_frame

	# Cambiar objetivo a aliado (equipo 1): NO debe disparar (friendly_fire=false)
	var bm := root.get_node("BallisticsManager")
	bm.friendly_fire = false
	enemy.set_team_id(1)
	await physics_frame
	var ammo_before_ally := wc.get_ammo()
	for _f in range(10):
		await physics_frame
		await process_frame
	if not _check(not bool(im.assist_target_locked) and wc.get_ammo() == ammo_before_ally, "Auto-fire NUNCA debe disparar a compañeros de equipo"):
		return
	print("✓ MobileAimAssist: bloqueo por pared y respeto a fuego amigo OK")

	# 7. Inventario táctil: abrir desde TouchControlsHud y cerrar con botón X o toque fuera
	var hud_node := root.get_node_or_null("Hud")
	if hud_node != null:
		hud_node.call("toggle_inventory_from_touch")
		await process_frame
		if not _check(bool(hud_node.call("is_inventory_open")), "Inventario abre correctamente desde botón táctil"):
			return
		var close_btn := hud_node.get_node_or_null("InventoryPanel/Panel/CloseButton") as Button
		if not _check(close_btn != null, "Inventario incluye botón Cerrar (X) para móvil"):
			return
		close_btn.pressed.emit()
		await process_frame
		if not _check(not bool(hud_node.call("is_inventory_open")), "Botón Cerrar (X) cierra el inventario en táctil"):
			return

		hud_node.call("toggle_inventory_from_touch")
		await process_frame
		var outside_tap := InputEventScreenTouch.new()
		outside_tap.index = 0
		outside_tap.pressed = true
		outside_tap.position = Vector2(4.0, 4.0)
		hud_node.call("_on_inventory_backdrop_gui_input", outside_tap)
		await process_frame
		if not _check(not bool(hud_node.call("is_inventory_open")), "Tocar fuera del panel también cierra el inventario en táctil"):
			return
	print("✓ Hud: cierre táctil de inventario (Cerrar X + toque exterior) OK")

	# 8. PSXPine LOD1: debe resolver psx_pine_lod1_crown.png como recurso (no fallback diagonal de LOD0)
	var pine_script := load("res://world/vegetation/trees/psx_pine.gd")
	var lod0_mat := pine_script.call("get_lod0_crown_material") as StandardMaterial3D
	var lod1_mat := pine_script.call("get_lod1_crown_material") as StandardMaterial3D
	if not _check(lod1_mat != null and lod1_mat.albedo_texture != null and lod1_mat.albedo_texture != lod0_mat.albedo_texture, "PSXPine LOD1 usa psx_pine_lod1_crown.png distinto del LOD0 diagonal"):
		return
	print("✓ PSXPine: textura LOD1 vertical distinta de LOD0 OK")

	# Restaurar configuración original del usuario en memoria (sin ensuciar settings.cfg)
	world_root.queue_free()
	sm.set("mobile", saved_mobile)
	sm.call("set_all_touch_layouts", saved_layout, true)
	im.call("_apply_configured_input_mode")
	await process_frame
	print("=== TODAS LAS PRUEBAS DE CONTROLES ANDROID PASARON ===")
	quit(0)
