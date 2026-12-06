extends Node
class_name SectorMatchMode
## Bucle mínimo autoritativo de partida tipo Conquista (`Play Sector X`).
## 100% libre de nodos visuales para correr igual en cliente solo (`"prueba"`)
## y en el futuro servidor dedicado `--headless --server` (Fase 2/3 Rust).
##
## Reglas:
##   - Equipos: Alfa (`1`, azul) vs Bravo (`2`, rojo) con `starting_tickets` (250).
##   - Banderas `A..G` leídas del blueprint `SectorForgeMap`:
##       progress ∈ [-1.0 (Bravo), +1.0 (Alfa)], captura por presencia en `radius`.
##   - Drenaje (*bleed*): cada bandera neta extra sobre el rival resta 1 ticket cada `bleed_interval_sec`.
##   - Cada baja resta 1 ticket al equipo eliminado y suma stats al marcador.
##   - Al llegar un equipo a `0` tickets, declara victoria y reinicia tras `round_restart_delay`.

const TEAM_NEUTRAL := 0
const TEAM_ALPHA := 1
const TEAM_BRAVO := 2

signal flag_captured(flag_id: String, flag_name: String, new_owner: int)
signal kill_recorded(attacker_id: int, victim_id: int, weapon_id: String, zone: int)
signal round_ended(winner_team: int)
signal round_restarted()

@export var starting_tickets: int = 250
@export var capture_rate_per_player: float = 0.22 # ~4.5 s de neutral -> capturada con 1 jugador
@export var max_capture_rate: float = 0.60
@export var bleed_interval_sec: float = 3.0
@export var round_restart_delay: float = 8.0

var tickets_alpha: int = 250
var tickets_bravo: int = 250
var round_elapsed: float = 0.0
var is_round_over: bool = false
var winner_team: int = TEAM_NEUTRAL
var restart_timer: float = 0.0

var hq_alpha_pos: Vector3 = Vector3.ZERO
var hq_bravo_pos: Vector3 = Vector3.ZERO
# Array de Dictionaries: {id, name, pos, radius, owner, progress, contested, active_team}
var flags: Array[Dictionary] = []
# peer_id (int) -> {peer_id, name, team, kills, deaths, captures}
var scores: Dictionary = {}

var _map: SectorForgeMap = null
var _bleed_accum: float = 0.0
var _spawn_seq: int = 0


func configure_from_map(map: SectorForgeMap) -> void:
	_map = map
	flags.clear()
	if map == null or map.blueprint == null:
		return

	var gp := map.blueprint.gameplay
	var ha = gp.get("hq_alpha", null)
	if ha is Dictionary:
		var ax := float((ha as Dictionary).get("x", 0.0))
		var az := float((ha as Dictionary).get("z", 0.0))
		hq_alpha_pos = Vector3(ax, map.get_height_at(ax, az), az)
	var hb = gp.get("hq_bravo", null)
	if hb is Dictionary:
		var bx := float((hb as Dictionary).get("x", 0.0))
		var bz := float((hb as Dictionary).get("z", 0.0))
		hq_bravo_pos = Vector3(bx, map.get_height_at(bx, bz), bz)

	var cps = gp.get("capture_points", [])
	if cps is Array:
		for raw in cps:
			if not (raw is Dictionary):
				continue
			var cd := raw as Dictionary
			var fx := float(cd.get("x", 0.0))
			var fz := float(cd.get("z", 0.0))
			flags.append({
				"id": str(cd.get("id", "X")),
				"name": str(cd.get("name", "Sector")),
				"pos": Vector3(fx, map.get_height_at(fx, fz), fz),
				"radius": maxf(float(cd.get("radius", 24.0)), 6.0),
				"owner": TEAM_NEUTRAL,
				"progress": 0.0,
				"contested": false,
				"active_team": TEAM_NEUTRAL,
			})
	reset_round(false)


func reset_round(emit_sig: bool = true) -> void:
	tickets_alpha = starting_tickets
	tickets_bravo = starting_tickets
	round_elapsed = 0.0
	is_round_over = false
	winner_team = TEAM_NEUTRAL
	restart_timer = 0.0
	_bleed_accum = 0.0
	for f in flags:
		f["owner"] = TEAM_NEUTRAL
		f["progress"] = 0.0
		f["contested"] = false
		f["active_team"] = TEAM_NEUTRAL
	for pid in scores.keys():
		var row: Dictionary = scores[pid]
		row["kills"] = 0
		row["deaths"] = 0
		row["captures"] = 0
	if emit_sig:
		round_restarted.emit()


func register_player(peer_id: int, player_name: String, team_id: int) -> void:
	if scores.has(peer_id):
		var row: Dictionary = scores[peer_id]
		row["name"] = player_name
		row["team"] = team_id
		return
	scores[peer_id] = {
		"peer_id": peer_id,
		"name": player_name,
		"team": team_id,
		"kills": 0,
		"deaths": 0,
		"captures": 0,
	}


func unregister_player(peer_id: int) -> void:
	scores.erase(peer_id)


func set_player_team(peer_id: int, team_id: int) -> void:
	if scores.has(peer_id):
		(scores[peer_id] as Dictionary)["team"] = team_id


func count_flags_for_team(team_id: int) -> int:
	var n := 0
	for f in flags:
		if int(f["owner"]) == team_id:
			n += 1
	return n


## Resuelve una posición de spawn segura (sobre terreno, desplazada del asta y sin apilar).
func pick_spawn_position(team_id: int, preferred_flag_id: String = "") -> Vector3:
	var anchor := hq_bravo_pos if team_id == TEAM_BRAVO else hq_alpha_pos
	if not preferred_flag_id.is_empty():
		var up := preferred_flag_id.to_upper()
		for f in flags:
			if str(f["id"]).to_upper() == up and int(f["owner"]) == team_id:
				anchor = f["pos"] as Vector3
				break

	_spawn_seq += 1
	var angle := float(_spawn_seq % 8) * (TAU / 8.0) + (0.65 if team_id == TEAM_ALPHA else -0.65)
	var dist := 7.2 + float(_spawn_seq % 3) * 2.2
	var wx := anchor.x + cos(angle) * dist
	var wz := anchor.z + sin(angle) * dist
	var wy := _map.get_height_at(wx, wz) if _map != null else anchor.y
	return Vector3(wx, wy + 0.15, wz)


## Resuelve `/tp A..G`, `/tp alpha`, `/tp bravo`.
func resolve_named_point(token: String) -> Vector3:
	var key := token.strip_edges().to_lower()
	if key == "alpha" or key == "alfa" or key == "hq_a" or key == "hqa":
		return Vector3(hq_alpha_pos.x + 8.0, hq_alpha_pos.y + 0.4, hq_alpha_pos.z - 6.0)
	if key == "bravo" or key == "hq_b" or key == "hqb":
		return Vector3(hq_bravo_pos.x - 8.0, hq_bravo_pos.y + 0.4, hq_bravo_pos.z + 6.0)
	for f in flags:
		var fid := str(f["id"]).to_lower()
		var fname := str(f["name"]).to_lower()
		if key == fid or fname.contains(key):
			var p: Vector3 = f["pos"] as Vector3
			return Vector3(p.x + 6.0, p.y + 0.4, p.z + 6.0)
	return Vector3.INF


## Avanza el estado de la partida (`delta` segundos) con la lista actual de nodos `Player`.
func tick_match(delta: float, players: Array) -> void:
	if is_round_over:
		restart_timer = maxf(restart_timer - delta, 0.0)
		if restart_timer <= 0.0:
			reset_round(true)
		return

	round_elapsed += delta

	# 1. Evaluar captura de banderas A..G
	for f in flags:
		var fpos: Vector3 = f["pos"] as Vector3
		var r2 := float(f["radius"]) * float(f["radius"])
		var cnt_a := 0
		var cnt_b := 0
		var peers_a: Array[int] = []
		var peers_b: Array[int] = []

		for p_raw in players:
			if not is_instance_valid(p_raw) or not (p_raw is Node3D):
				continue
			var p := p_raw as Node3D
			var st := p.get_node_or_null("PlayerStats") as PlayerStats
			if st == null or st.is_dead:
				continue
			var dx := p.global_position.x - fpos.x
			var dz := p.global_position.z - fpos.z
			if dx * dx + dz * dz > r2:
				continue
			var pid := p.get_multiplayer_authority()
			if st.team_id == TEAM_ALPHA:
				cnt_a += 1
				peers_a.append(pid)
			elif st.team_id == TEAM_BRAVO:
				cnt_b += 1
				peers_b.append(pid)

		var prev_owner := int(f["owner"])
		var prog := float(f["progress"])
		f["contested"] = (cnt_a > 0 and cnt_b > 0)
		f["active_team"] = TEAM_NEUTRAL

		if cnt_a != cnt_b:
			var diff := cnt_a - cnt_b
			var rate := minf(absf(float(diff)) * capture_rate_per_player, max_capture_rate)
			f["active_team"] = TEAM_ALPHA if diff > 0 else TEAM_BRAVO
			prog = clampf(prog + (rate if diff > 0 else -rate) * delta, -1.0, 1.0)
			f["progress"] = prog

			if prev_owner == TEAM_ALPHA and prog <= 0.0:
				f["owner"] = TEAM_NEUTRAL
			elif prev_owner == TEAM_BRAVO and prog >= 0.0:
				f["owner"] = TEAM_NEUTRAL

			if prog >= 0.999 and int(f["owner"]) != TEAM_ALPHA:
				f["owner"] = TEAM_ALPHA
				f["progress"] = 1.0
				for pid in peers_a:
					if scores.has(pid):
						(scores[pid] as Dictionary)["captures"] = int((scores[pid] as Dictionary)["captures"]) + 1
				flag_captured.emit(str(f["id"]), str(f["name"]), TEAM_ALPHA)
			elif prog <= -0.999 and int(f["owner"]) != TEAM_BRAVO:
				f["owner"] = TEAM_BRAVO
				f["progress"] = -1.0
				for pid in peers_b:
					if scores.has(pid):
						(scores[pid] as Dictionary)["captures"] = int((scores[pid] as Dictionary)["captures"]) + 1
				flag_captured.emit(str(f["id"]), str(f["name"]), TEAM_BRAVO)

	# 2. Drenaje de tickets (*bleed*) por control mayoritario de banderas
	var held_a := count_flags_for_team(TEAM_ALPHA)
	var held_b := count_flags_for_team(TEAM_BRAVO)
	if held_a != held_b and (held_a > 0 or held_b > 0):
		_bleed_accum += delta
		while _bleed_accum >= bleed_interval_sec:
			_bleed_accum -= bleed_interval_sec
			var net := absi(held_a - held_b)
			if held_a > held_b:
				tickets_bravo = maxi(tickets_bravo - net, 0)
			else:
				tickets_alpha = maxi(tickets_alpha - net, 0)
			if _check_victory():
				return
	else:
		_bleed_accum = 0.0


func record_player_death(victim_peer_id: int, victim_team: int, attacker_peer_id: int, weapon_id: String, zone: int) -> void:
	if is_round_over:
		return
	if scores.has(victim_peer_id):
		var vrow: Dictionary = scores[victim_peer_id]
		vrow["deaths"] = int(vrow["deaths"]) + 1
	if attacker_peer_id > 0 and attacker_peer_id != victim_peer_id and scores.has(attacker_peer_id):
		var arow: Dictionary = scores[attacker_peer_id]
		arow["kills"] = int(arow["kills"]) + 1

	if victim_team == TEAM_ALPHA:
		tickets_alpha = maxi(tickets_alpha - 1, 0)
	elif victim_team == TEAM_BRAVO:
		tickets_bravo = maxi(tickets_bravo - 1, 0)

	kill_recorded.emit(attacker_peer_id, victim_peer_id, weapon_id, zone)
	_check_victory()


func get_flag_at_position(world_pos: Vector3) -> Dictionary:
	for f in flags:
		var fp: Vector3 = f["pos"] as Vector3
		var r := float(f["radius"])
		var dx := world_pos.x - fp.x
		var dz := world_pos.z - fp.z
		if dx * dx + dz * dz <= r * r:
			return f
	return {}


func get_sorted_scoreboard() -> Array[Dictionary]:
	var rows: Array[Dictionary] = []
	for v in scores.values():
		rows.append((v as Dictionary).duplicate())
	rows.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var sa := int(a["kills"]) * 100 + int(a["captures"]) * 150
		var sb := int(b["kills"]) * 100 + int(b["captures"]) * 150
		if sa != sb:
			return sa > sb
		return int(a["deaths"]) < int(b["deaths"])
	)
	return rows


func _check_victory() -> bool:
	if tickets_alpha <= 0 and tickets_bravo <= 0:
		_finish_round(TEAM_NEUTRAL)
		return true
	if tickets_bravo <= 0:
		_finish_round(TEAM_ALPHA)
		return true
	if tickets_alpha <= 0:
		_finish_round(TEAM_BRAVO)
		return true
	return false


func _finish_round(winner: int) -> void:
	is_round_over = true
	winner_team = winner
	restart_timer = round_restart_delay
	round_ended.emit(winner)


static func team_name(team_id: int) -> String:
	match team_id:
		TEAM_ALPHA: return "ALFA"
		TEAM_BRAVO: return "BRAVO"
		_: return "LIBRE"
