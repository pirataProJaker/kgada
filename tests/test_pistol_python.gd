extends SceneTree

const PYTHON_GLB := "res://assets/guns/OldDacuiriGuns/python.glb"
const HUMAN_GLB := "res://assets/characters/human/psx_human.glb"
const PYTHON_DEF_PATH := "res://content/objects/python_revolver.tres"


func _check(cond: bool, msg: String) -> bool:
	if not cond:
		printerr("✗ FAIL: ", msg)
		quit(1)
		return false
	return true


func _initialize() -> void:
	await process_frame
	print("=== TEST PISTOLA PYTHON (MODELO + 1P + 3P ANIMACIONES) ===")

	var python_def := load(PYTHON_DEF_PATH)
	if not _check(python_def != null, "python_revolver.tres debe cargar"):
		return

	# 1. Verificar modelo python.glb normalizado
	var gun_scn := load(PYTHON_GLB) as PackedScene
	if not _check(gun_scn != null, "python.glb debe cargar como PackedScene"):
		return
	var gun_inst := gun_scn.instantiate() as Node3D
	var muzzle := gun_inst.find_child("Muzzle", true, false) as Node3D
	if not _check(muzzle != null, "python.glb debe contener nodo Muzzle"):
		gun_inst.free()
		return
	gun_inst.free()
	print("✓ python.glb cargado y nodo Muzzle presente")

	# 2. Verificar registro de item (/give python, /give piton, /give revolver)
	var obj_reg := root.get_node_or_null("ObjectRegistry")
	if not _check(obj_reg != null, "ObjectRegistry autoload debe existir"):
		return
	if obj_reg.get_all().is_empty():
		obj_reg.refresh()
	if not _check(obj_reg.find("python") == python_def, "ObjectRegistry.find('python') debe encontrar Pistola Python"):
		return
	if not _check(obj_reg.find("piton") == python_def, "ObjectRegistry.find('piton') debe encontrar Pistola Python"):
		return
	if not _check(obj_reg.find("revolver") == python_def, "ObjectRegistry.find('revolver') debe encontrar Pistola Python"):
		return
	print("✓ ObjectRegistry resuelve python / piton / revolver -> Pistola Python")

	# 3. Verificar animaciones de pistola en psx_human.glb (3ra persona)
	var human_scn := load(HUMAN_GLB) as PackedScene
	if not _check(human_scn != null, "psx_human.glb debe cargar"):
		return
	var human_inst := human_scn.instantiate() as Node3D
	var h_ap := human_inst.find_child("AnimationPlayer", true, false) as AnimationPlayer
	var h_skel := human_inst.find_child("Skeleton3D", true, false) as Skeleton3D
	if not _check(h_ap != null and h_skel != null, "psx_human.glb requiere AnimationPlayer y Skeleton3D"):
		human_inst.free()
		return
	if not _check(h_skel.find_bone("WeaponSocket.R") != -1, "psx_human.glb debe tener hueso WeaponSocket.R"):
		human_inst.free()
		return
	for anim_name in ["idle", "walk", "rifle_aim", "pistol_idle", "pistol_aim", "pistol_walk", "pistol_fire", "pistol_walk_fire", "pistol_reload"]:
		if not _check(h_ap.has_animation(anim_name), "Falta animacion '%s' en psx_human.glb" % anim_name):
			human_inst.free()
			return
	human_inst.free()
	print("✓ psx_human.glb incluye todas las animaciones pistol_* + WeaponSocket.R")

	# 4. Verificar Player en primera persona (viewmodel de solo arma + ocultado de brazos)
	var player_scn := load("res://player/player.tscn") as PackedScene
	var player := player_scn.instantiate() as CharacterBody3D
	player.set_multiplayer_authority(1)
	root.add_child(player)
	await process_frame

	var inv := player.get_node("Inventory")
	var arms := player.get_node("Head/Camera3D/FirstPersonArms")
	var wc := player.get_node("WeaponController")
	var held := player.get_node("Head/Camera3D/HeldItemView")
	var place := player.get_node("PlacementController")

	if not _check(arms._anim_player != null, "FirstPersonArms debe tener AnimationPlayer para manos vacias"):
		return

	inv.set_slot(0, python_def, 1)
	inv.select_hotbar_slot(0)
	await process_frame
	await process_frame

	if not _check(wc._equipped_weapon == python_def, "WeaponController debe equipar Pistola Python al seleccionarla"):
		return
	if not _check(arms.has_weapon_equipped(), "FirstPersonArms debe montar python.glb en WeaponViewmodelPivot"):
		return
	if not _check(not arms._arms_model.visible, "Los brazos 1P deben ocultarse al equipar un arma"):
		return
	if not _check(held._current_model == null, "HeldItemView no debe duplicar un arma equipada"):
		return
	if not _check(place._ghost == null, "PlacementController no debe crear fantasma de colocacion para un arma"):
		return
	print("✓ 1P viewmodel muestra solo la pistola, oculta brazos y evita duplicado en HeldItemView/Placement")

	if not _check(wc.get_ammo() == 6, "Python debe iniciar con 6 balas"):
		return
	wc._try_fire()
	if not _check(wc.get_ammo() == 5, "Disparar debe descontar 1 bala (6 -> 5)"):
		return
	wc._cooldown = 0.0
	wc._try_reload()
	if not _check(wc._is_reloading, "Recargar debe activar estado _is_reloading"):
		return
	wc._finish_reload()
	if not _check(wc.get_ammo() == 6 and not wc._is_reloading, "Al terminar recarga debe volver a 6 balas"):
		return
	print("✓ WeaponController dispara (6 -> 5) y recarga (5 -> 6) correctamente")

	# Al cambiar a slot vacio, muestra brazos 1P de nuevo y desmonta la pistola
	inv.select_hotbar_slot(1)
	await process_frame
	if not _check(arms._arms_model.visible, "Slot vacio debe volver a mostrar los brazos 1P"):
		return
	if not _check(not arms.has_weapon_equipped(), "Slot vacio debe desmontar python.glb"):
		return
	print("✓ Desequipar restaura los brazos 1P y desmonta la pistola")

	player.queue_free()
	await process_frame
	print("=== TODAS LAS PRUEBAS DE LA PISTOLA PYTHON PASARON ===")
	quit(0)
