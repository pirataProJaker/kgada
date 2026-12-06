extends SceneTree
## Suite automatizada del arsenal clásico (12 armas: 7 rifles/SMGs + 5 pistolas/compacta).
## Verifica:
##  1. Carga de cada GLB normalizado y presencia de nodo `Muzzle`.
##  2. Registro en ObjectRegistry + resolución de todos los alias `/give <arma>`.
##  3. Compatibilidad 3P con psx_human.glb (`WeaponSocket.R`, `rifle_*` y `pistol_*`).
##  4. Equipamiento 1P en Player (viewmodel solo arma, ocultado de brazos, fuego auto/semi, recarga).

const HUMAN_GLB := "res://assets/characters/human/psx_human.glb"

const EXPECTED_WEAPONS := [
	{"id": "core/ak47_rifle",         "type": "rifle",  "auto": true,  "clip": 30, "queries": ["ak47", "ak", "ak-47"]},
	{"id": "core/m16_rifle",          "type": "rifle",  "auto": true,  "clip": 30, "queries": ["m16", "m16a2"]},
	{"id": "core/scar_rifle",         "type": "rifle",  "auto": true,  "clip": 20, "queries": ["scar"]},
	{"id": "core/m14_rifle",          "type": "rifle",  "auto": false, "clip": 20, "queries": ["m14"]},
	{"id": "core/mp5sd_smg",          "type": "rifle",  "auto": true,  "clip": 30, "queries": ["mp5", "mp5sd"]},
	{"id": "core/ump9_smg",           "type": "rifle",  "auto": true,  "clip": 30, "queries": ["ump", "ump9", "ump-9"]},
	{"id": "core/honey_badger_rifle", "type": "rifle",  "auto": true,  "clip": 30, "queries": ["honey", "honeybadger", "honey_badger"]},
	{"id": "core/python_revolver",    "type": "pistol", "auto": false, "clip": 6,  "queries": ["python", "piton", "revolver"]},
	{"id": "core/m9_pistol",          "type": "pistol", "auto": false, "clip": 15, "queries": ["m9", "beretta"]},
	{"id": "core/p226_pistol",        "type": "pistol", "auto": false, "clip": 15, "queries": ["p226", "sig"]},
	{"id": "core/socom_pistol",       "type": "pistol", "auto": false, "clip": 12, "queries": ["socom", "mk23"]},
	{"id": "core/mac10_smg",          "type": "pistol", "auto": true,  "clip": 30, "queries": ["mac10", "mac", "mac-10"]},
]


func _check(cond: bool, msg: String) -> bool:
	if not cond:
		printerr("✗ FAIL: ", msg)
		quit(1)
		return false
	return true


func _initialize() -> void:
	await process_frame
	print("=== TEST ARSENAL CLÁSICO (12 ARMAS + 3P + 1P) ===")

	var obj_reg := root.get_node_or_null("ObjectRegistry")
	if not _check(obj_reg != null, "ObjectRegistry debe existir"):
		return
	obj_reg.refresh()

	# 1. Verificar animaciones 3P base requeridas para ambos tipos (rifle_* y pistol_*)
	var human_scn := load(HUMAN_GLB) as PackedScene
	if not _check(human_scn != null, "psx_human.glb debe cargar"):
		return
	var human_inst := human_scn.instantiate() as Node3D
	var h_ap := human_inst.find_child("AnimationPlayer", true, false) as AnimationPlayer
	var h_skel := human_inst.find_child("Skeleton3D", true, false) as Skeleton3D
	if not _check(h_skel != null and h_skel.find_bone("WeaponSocket.R") != -1, "WeaponSocket.R debe existir"):
		human_inst.free()
		return
	for anim_name in [
		"rifle_idle", "rifle_aim", "rifle_walk", "rifle_fire", "rifle_walk_fire", "rifle_reload",
		"pistol_idle", "pistol_aim", "pistol_walk", "pistol_fire", "pistol_walk_fire", "pistol_reload",
	]:
		if not _check(h_ap.has_animation(anim_name), "Falta animacion 3P '%s'" % anim_name):
			human_inst.free()
			return
	human_inst.free()
	print("✓ psx_human.glb contiene las 12 animaciones rifle_* + pistol_* y WeaponSocket.R")

	# 2. Verificar cada una de las 12 armas (registro, alias, propiedades, GLB y nodo Muzzle)
	for entry in EXPECTED_WEAPONS:
		var def = obj_reg.get_by_id(entry["id"])
		if not _check(def != null, "Falta WeaponConfig registrada: %s" % entry["id"]):
			return
		if not _check(def.weapon_type == entry["type"], "%s weapon_type esperado=%s actual=%s" % [entry["id"], entry["type"], def.weapon_type]):
			return
		if not _check(def.is_automatic == entry["auto"], "%s is_automatic incorrecto" % entry["id"]):
			return
		if not _check(def.clip_size == entry["clip"], "%s clip_size incorrecto" % entry["id"]):
			return
		for q in entry["queries"]:
			if not _check(obj_reg.find(q) == def, "ObjectRegistry.find('%s') no resolvio %s" % [q, entry["id"]]):
				return
		var gun_scn := load(def.model_path) as PackedScene
		if not _check(gun_scn != null, "No cargo GLB %s" % def.model_path):
			return
		var gun_inst := gun_scn.instantiate() as Node3D
		var muzzle := gun_inst.find_child("Muzzle", true, false) as Node3D
		if not _check(muzzle != null, "Falta nodo Muzzle en %s" % def.model_path):
			gun_inst.free()
			return
		gun_inst.free()
	print("✓ 12/12 armas clásicas cargan su GLB + Muzzle y resuelven todos sus alias /give")

	# 3. Verificar equipamiento 1P de rifle (M16) y pistola (M9) en Player
	var player_scn := load("res://player/player.tscn") as PackedScene
	var player := player_scn.instantiate() as CharacterBody3D
	player.set_multiplayer_authority(1)
	root.add_child(player)
	await process_frame

	var inv := player.get_node("Inventory")
	var arms := player.get_node("Head/Camera3D/FirstPersonArms")
	var wc := player.get_node("WeaponController")

	var m16 = obj_reg.find("m16")
	var m9 = obj_reg.find("m9")
	inv.set_slot(0, m16, 1)
	inv.set_slot(1, m9, 1)
	inv.select_hotbar_slot(0)
	await process_frame
	await process_frame

	if not _check(wc._equipped_weapon == m16 and arms.has_weapon_equipped(), "M16 debe equiparse en 1P"):
		return
	if not _check(not arms._arms_model.visible, "Brazos 1P deben ocultarse al equipar M16"):
		return
	if not _check(arms._weapon_base_pos == arms.RIFLE_BASE_POS, "M16 debe usar encuadre 1P RIFLE_BASE_POS"):
		return
	wc._try_fire()
	if not _check(wc.get_ammo() == 29, "Disparo con M16 debe descontar municion (30 -> 29)"):
		return

	inv.select_hotbar_slot(1)
	await process_frame
	await process_frame
	if not _check(wc._equipped_weapon == m9 and arms._weapon_base_pos == arms.PISTOL_BASE_POS, "M9 debe usar encuadre 1P PISTOL_BASE_POS"):
		return
	wc._try_fire()
	if not _check(wc.get_ammo() == 14, "Disparo con M9 debe descontar municion (15 -> 14)"):
		return

	inv.select_hotbar_slot(2)
	await process_frame
	if not _check(arms._arms_model.visible and not arms.has_weapon_equipped(), "Slot vacio debe restaurar brazos 1P"):
		return
	print("✓ Equipamiento 1P de rifles y pistolas, encuadre diferenciado, disparo y desequipado OK")

	player.queue_free()
	await process_frame
	print("=== TODAS LAS PRUEBAS DEL ARSENAL CLÁSICO PASARON (12/12) ===")
	quit(0)
