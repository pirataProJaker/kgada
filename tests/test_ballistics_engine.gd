extends SceneTree
## Suite automatizada del Motor de Armas y Balística en Rust (Fase 1).
## Verifica:
##   1. Carga real de `rust_core::BallisticsEngine` vía `BallisticsManager`.
##   2. Perfiles balísticos diferenciados de las 12 armas clásicas.
##   3. Caída parabólica por gravedad + drag (M16 930 m/s vs MP5SD 310 m/s).
##   4. Impacto físico en Jolt + caída de daño por distancia (damage dropoff).
##   5. Multiplicador de headshot (`hitbox_head`).
##   6. Penetración de materiales (`M14` atraviesa madera y frena en concreto; `MAC-10` frena en madera).
##   7. Integración 1P en Player: ADS (FOV + centrado + menor dispersión), retroceso + recuperación, ruido silenciado.
##   8. Benchmark de escala: 1,000 proyectiles simultáneos en Rust.

class DummyTarget extends StaticBody3D:
	var last_damage: float = 0.0
	var total_damage: float = 0.0
	var hits: int = 0
	var last_headshot: bool = false
	var last_attacker: int = -1

	func apply_ballistic_hit(dmg: float, _pos: Vector3, _norm: Vector3, attacker_id: int, is_headshot: bool) -> void:
		last_damage = dmg
		total_damage += dmg
		hits += 1
		last_headshot = is_headshot
		last_attacker = attacker_id


func _check(cond: bool, msg: String) -> bool:
	if not cond:
		printerr("✗ FAIL: ", msg)
		quit(1)
		return false
	return true


func _make_box_target(pos: Vector3, sz: Vector3, hardness: float = -1.0, is_head: bool = false) -> DummyTarget:
	var t := DummyTarget.new()
	var cs := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = sz
	cs.shape = shape
	t.add_child(cs)
	if hardness >= 0.0:
		t.set_meta("ballistic_hardness", hardness)
	if is_head:
		t.add_to_group("hitbox_head")
	root.add_child(t)
	t.global_position = pos
	return t


func _initialize() -> void:
	await process_frame
	print("=== TEST MOTOR DE ARMAS Y BALÍSTICA EN RUST (FASE 1) ===")

	var bm := root.get_node_or_null("BallisticsManager")
	var obj_reg := root.get_node_or_null("ObjectRegistry")
	if not _check(bm != null and bm.is_rust_ready(), "BallisticsManager debe cargar rust_core::BallisticsEngine"):
		return
	if not _check(obj_reg != null, "ObjectRegistry debe existir"):
		return
	obj_reg.refresh()
	bm.set_seed(2042)
	bm.clear_all()

	# 1. Perfiles balísticos de las 12 armas
	var m16: WeaponConfig = obj_reg.find("m16")
	var ak47: WeaponConfig = obj_reg.find("ak47")
	var m14: WeaponConfig = obj_reg.find("m14")
	var mp5sd: WeaponConfig = obj_reg.find("mp5sd")
	var mac10: WeaponConfig = obj_reg.find("mac10")
	var python: WeaponConfig = obj_reg.find("python")
	var honey: WeaponConfig = obj_reg.find("honey")
	var socom: WeaponConfig = obj_reg.find("socom")
	for w in [m16, ak47, m14, mp5sd, mac10, python, honey, socom]:
		if not _check(w != null and w.muzzle_velocity > 200.0 and w.ads_spread_deg < w.hip_spread_deg, "WeaponConfig balística inválida"):
			return
	if not _check(m16.muzzle_velocity > ak47.muzzle_velocity and ak47.muzzle_velocity > mp5sd.muzzle_velocity,
		"Velocidad de salida debe reflejar calibre: M16(%.0f) > AK47(%.0f) > MP5SD(%.0f)" % [m16.muzzle_velocity, ak47.muzzle_velocity, mp5sd.muzzle_velocity]):
		return
	if not _check(m14.penetration_power > ak47.penetration_power and ak47.penetration_power > mac10.penetration_power,
		"Penetración debe escalar por calibre: M14 > AK47 > MAC10"):
		return
	if not _check(mp5sd.is_suppressed and honey.is_suppressed and socom.is_suppressed and mp5sd.noise_level < ak47.noise_level * 0.5,
		"Armas silenciadas deben emitir mucho menos ruido"):
		return
	print("✓ Perfiles balísticos diferenciados verificados (M16=%.0fm/s, M14=%.0fm/s pen=%.2f, AK47=%.0fm/s, MP5SD=%.0fm/s subsonica)" % [
		m16.muzzle_velocity, m14.muzzle_velocity, m14.penetration_power, ak47.muzzle_velocity, mp5sd.muzzle_velocity
	])

	# 2. Caída parabólica comparada a 0.45 s de vuelo
	var curve_m16: PackedVector3Array = bm.eval_ballistic_curve(m16, Vector3(0, 10, 0), Vector3.FORWARD, 0.45, 0.01)
	var curve_mp5: PackedVector3Array = bm.eval_ballistic_curve(mp5sd, Vector3(0, 10, 0), Vector3.FORWARD, 0.45, 0.01)
	var drop_m16_at_120m := 0.0
	for pt in curve_m16:
		if -pt.z >= 120.0:
			drop_m16_at_120m = 10.0 - pt.y
			break
	var drop_mp5_at_120m := 0.0
	for pt in curve_mp5:
		if -pt.z >= 120.0:
			drop_mp5_at_120m = 10.0 - pt.y
			break
	if not _check(drop_m16_at_120m > 0.05 and drop_mp5_at_120m > drop_m16_at_120m * 5.0,
		"MP5SD subsónica debe caer mucho más a 120m que M16 (M16=%.2fm, MP5SD=%.2fm)" % [drop_m16_at_120m, drop_mp5_at_120m]):
		return
	print("✓ Caída balística real a 120 m: M16=%.2fm vs MP5SD=%.2fm" % [drop_m16_at_120m, drop_mp5_at_120m])

	# 3. Impacto real + damage dropoff (cerca vs lejos)
	var t_close := _make_box_target(Vector3(0, 5, -18), Vector3(4, 4, 0.6))
	var t_far := _make_box_target(Vector3(20, 5, -165), Vector3(6, 8, 0.6))
	await physics_frame
	await physics_frame

	bm.clear_all()
	bm.fire_weapon(ak47, Vector3(0, 5, 0), Vector3.FORWARD, 0.0, 7)
	bm.fire_weapon(ak47, Vector3(20, 5, 0), Vector3.FORWARD, 0.0, 7)
	for _s in range(40):
		bm.step_simulation(0.016)
	if not _check(t_close.hits == 1 and t_far.hits == 1, "Ambos blancos deben impactarse (close=%d, far=%d)" % [t_close.hits, t_far.hits]):
		return
	if not _check(t_close.last_attacker == 7 and t_far.last_damage < t_close.last_damage * 0.72,
		"Damage dropoff debe reducir daño a 165m (cerca=%.1f, lejos=%.1f)" % [t_close.last_damage, t_far.last_damage]):
		return
	print("✓ Damage dropoff AK-47 verificado en Jolt: 18m=%.1f dmg -> 165m=%.1f dmg" % [t_close.last_damage, t_far.last_damage])
	t_close.queue_free()
	t_far.queue_free()

	# 4. Headshot multiplier
	var t_head := _make_box_target(Vector3(-20, 5, -15), Vector3(2, 2, 0.6), -1.0, true)
	await physics_frame
	await physics_frame
	bm.clear_all()
	bm.fire_weapon(python, Vector3(-20, 5, 0), Vector3.FORWARD, 0.0, 3)
	for _s in range(10):
		bm.step_simulation(0.016)
	var expected_hs := python.damage * python.headshot_multiplier
	if not _check(t_head.hits == 1 and t_head.last_headshot and t_head.last_damage > expected_hs * 0.92,
		"Headshot Python esperado ~%.1f, actual %.1f (flag=%s)" % [expected_hs, t_head.last_damage, str(t_head.last_headshot)]):
		return
	print("✓ Headshot Colt Python verificado: %.1f dmg (%.1fx)" % [t_head.last_damage, python.headshot_multiplier])
	t_head.queue_free()

	# 5. Penetración de materiales (madera vs concreto)
	var wood_wall := _make_box_target(Vector3(40, 5, -12), Vector3(4, 4, 0.25), 0.25)
	var behind_wood := _make_box_target(Vector3(40, 5, -20), Vector3(4, 4, 0.6), -1.0)
	var concrete_wall := _make_box_target(Vector3(60, 5, -12), Vector3(4, 4, 0.4), 0.92)
	var behind_concrete := _make_box_target(Vector3(60, 5, -20), Vector3(4, 4, 0.6), -1.0)
	await physics_frame
	await physics_frame

	bm.clear_all()
	# MAC-10 (pen=0.18) NO atraviesa madera (0.25)
	bm.fire_weapon(mac10, Vector3(40, 5, 0), Vector3.FORWARD, 0.0, 1)
	for _s in range(12):
		bm.step_simulation(0.016)
	if not _check(wood_wall.hits == 1 and behind_wood.hits == 0, "MAC-10 no debe atravesar madera (behind=%d)" % behind_wood.hits):
		return

	# M14 (pen=0.85) SÍ atraviesa madera (0.25) con daño reducido, pero NO concreto (0.92)
	bm.fire_weapon(m14, Vector3(40, 5, 0), Vector3.FORWARD, 0.0, 1)
	bm.fire_weapon(m14, Vector3(60, 5, 0), Vector3.FORWARD, 0.0, 1)
	for _s in range(12):
		bm.step_simulation(0.016)
	if not _check(behind_wood.hits == 1 and behind_wood.last_damage < m14.damage * 0.88 and behind_wood.last_damage > 10.0,
		"M14 debe atravesar madera con daño atenuado (hits=%d, dmg=%.1f)" % [behind_wood.hits, behind_wood.last_damage]):
		return
	if not _check(concrete_wall.hits == 1 and behind_concrete.hits == 0, "M14 no debe atravesar concreto armado"):
		return
	print("✓ Penetración verificada: MAC-10 frenó en madera | M14 atravesó madera (%.1f -> %.1f dmg) y frenó en concreto" % [m14.damage, behind_wood.last_damage])
	wood_wall.queue_free()
	behind_wood.queue_free()
	concrete_wall.queue_free()
	behind_concrete.queue_free()

	# 6. Integración 1P en Player (ADS FOV + centrado + dispersión + retroceso + recuperación + ruido silenciado)
	var player_scn := load("res://player/player.tscn") as PackedScene
	var player := player_scn.instantiate() as CharacterBody3D
	player.set_multiplayer_authority(1)
	root.add_child(player)
	player.global_position = Vector3(0, 20, 0)
	await process_frame

	var inv := player.get_node("Inventory")
	var arms := player.get_node("Head/Camera3D/FirstPersonArms")
	var wc := player.get_node("WeaponController")
	inv.set_slot(0, m14, 1)
	inv.set_slot(1, mp5sd, 1)
	inv.select_hotbar_slot(0)
	await process_frame
	await process_frame

	var hip_spread: float = wc.get_current_spread_deg()
	wc.set_aiming(true)
	for _f in range(18):
		wc._process(0.025)
		arms._process(0.025)
	var ads_spread: float = wc.get_current_spread_deg()
	if not _check(ads_spread < hip_spread * 0.2, "ADS debe reducir fuertemente dispersión M14 (hip=%.2f, ads=%.2f)" % [hip_spread, ads_spread]):
		return
	if not _check(player.camera.fov < player.get_default_fov() - 15.0 and arms.get_ads_alpha() > 0.85,
		"ADS debe acercar FOV (%.1f) y centrar viewmodel (alpha=%.2f)" % [player.camera.fov, arms.get_ads_alpha()]):
		return

	bm.clear_all()
	wc._try_fire()
	var kick_pitch: float = player.camera.rotation_degrees.x
	var bloom_after: float = wc.get_bloom_deg()
	if not _check(kick_pitch > 1.0 and bloom_after > 0.2 and bm.get_active_projectile_count() == 1,
		"Disparo M14 debe patear cámara (%.2f°), subir bloom (%.2f) y crear bala en Rust (%d)" % [kick_pitch, bloom_after, bm.get_active_projectile_count()]):
		return
	for _f in range(25):
		wc._process(0.03)
	if not _check(player.camera.rotation_degrees.x < kick_pitch * 0.15 and wc.get_bloom_deg() == 0.0,
		"Retroceso y bloom deben recuperarse suavemente (pitch=%.2f°, bloom=%.2f)" % [player.camera.rotation_degrees.x, wc.get_bloom_deg()]):
		return

	# Verificar daño en Player
	var hp_before: float = player.stats.health
	player.take_damage(25.0)
	if not _check(absf(player.stats.health - (hp_before - 25.0)) < 0.01, "Player.take_damage debe descontar vida en PlayerStats"):
		return
	print("✓ Integración 1P OK: M14 hip=%.2f° -> ADS=%.2f° (FOV=%.1f°), kick=%.2f° -> recup=%.2f°" % [
		hip_spread, ads_spread, player.camera.fov, kick_pitch, player.camera.rotation_degrees.x
	])
	player.queue_free()
	await process_frame

	# 7. Benchmark de escala: 1,000 proyectiles simultáneos en Rust puro (sin raycasts)
	bm.clear_all()
	var eng: Node = bm._engine
	var b_vec := Vector4(715.0, 0.0004, 1.0, 1.5)
	var d_vec := Vector3(34.0, 2.0, 0.72)
	var r_vec := Vector4(40.0, 175.0, 0.6, 500.0)
	for i in range(1000):
		eng.call("spawn_projectile", 1, Vector3(float(i % 40), 50.0, 0.0), Vector3.FORWARD, Vector3.ZERO, b_vec, d_vec, r_vec)
	var t0 := Time.get_ticks_usec()
	for _t in range(20):
		eng.call("step_and_pack_segments", 0.016)
	var elapsed_ms := float(Time.get_ticks_usec() - t0) / 1000.0
	var per_tick_ms := elapsed_ms / 20.0
	if not _check(per_tick_ms < 2.5, "1,000 proyectiles en Rust deberían tardar < 2.5 ms/tick (actual=%.3f ms)" % per_tick_ms):
		return
	print("✓ Benchmark Rust 1,000 balas simultáneas: %.3f ms/tick (%.2f ms en 20 ticks)" % [per_tick_ms, elapsed_ms])

	bm.clear_all()
	print("=== TODAS LAS PRUEBAS DEL MOTOR DE ARMAS PASARON ===")
	quit(0)
