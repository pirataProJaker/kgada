extends Node
class_name PlayerStats
## Estadísticas normalizadas de combate y supervivencia del jugador (Play Sector X).
##
## Valores base (escala Battlefield / táctica):
##   - Salud (`health`):    0..100  (regeneración pasiva solo tras 6 s sin daño)
##   - Chaleco (`armor`):   0..100  (cubre pecho y abdomen; absorción según penetración en Rust)
##   - Casco (`helmet`):    0..50   (cubre cabeza; mitiga headshots y se rompe al agotarse)
##   - Estamina (`stamina`): 0..100 (sprint y salto; delay de recuperación 0.85 s)
##   - Hambre / Agua:       0..100  (desactivables con `survival_drain_enabled = false` en PvP)
##   - Estados de combate:  muerte/respawn, protección de spawn, sangrado leve y cojera por pierna.

enum HitZone {
	HEAD = 0,
	CHEST = 1,
	STOMACH = 2,
	ARM = 3,
	LEG = 4,
}

signal damaged(
	hp_damage: float,
	armor_damage: float,
	helmet_damage: float,
	zone: int,
	attacker_id: int,
	weapon_id: String,
	hit_pos: Vector3
)
signal died(attacker_id: int, weapon_id: String, last_zone: int)
signal respawned()
signal armor_broken(is_helmet: bool)
signal hit_blocked_by_spawn_protection()

const MAX_VALUE := 100.0
const MAX_ARMOR := 100.0
const MAX_HELMET := 50.0
const MAX_STAMINA := 100.0

const STAMINA_REGEN_PER_SEC := 24.0
const STAMINA_REGEN_DELAY := 0.85
const STAMINA_EXHAUSTED_RECOVER_THRESHOLD := 18.0
const LEG_SLOW_DURATION := 1.6
const BLEED_THRESHOLD_HP := 28.0
const BLEED_DPS := 2.0
const BLEED_DURATION := 6.5

@export_group("Combate")
@export var max_health: float = MAX_VALUE
@export var starting_armor: float = 0.0
@export var starting_helmet: float = 0.0
@export var combat_regen_delay: float = 6.0
@export var regen_per_second: float = 2.5
@export var respawn_delay: float = 4.0
@export var spawn_protection_duration: float = 2.0
@export var enable_bleeding: bool = true
@export var team_id: int = 0 # 0 = sin equipo / FFA, 1 = Alfa, 2 = Bravo

@export_group("Supervivencia")
@export var survival_drain_enabled: bool = true
@export var hunger_drain_per_second: float = MAX_VALUE / 300.0
@export var water_drain_per_second: float = MAX_VALUE / 240.0
@export var starvation_damage_per_second: float = 1.0
@export var dehydration_damage_per_second: float = 1.5
@export var regen_min_stat_threshold: float = 50.0

var health: float = MAX_VALUE
var armor: float = 0.0
var helmet: float = 0.0
var stamina: float = MAX_STAMINA
var stamina_exhausted: bool = false
var hunger: float = MAX_VALUE
var water: float = MAX_VALUE

var is_dead: bool = false
var time_since_last_hit: float = 999.0
var spawn_protection_timer: float = 0.0
var leg_slow_timer: float = 0.0
var bleeding_dps: float = 0.0
var bleeding_timer: float = 0.0

var last_attacker_id: int = 0
var last_weapon_id: String = ""
var last_hit_zone: int = HitZone.CHEST

var _stamina_regen_wait: float = 0.0


static func zone_name(zone: int) -> String:
	match zone:
		HitZone.HEAD: return "cabeza"
		HitZone.CHEST: return "pecho"
		HitZone.STOMACH: return "abdomen"
		HitZone.ARM: return "brazo"
		HitZone.LEG: return "pierna"
		_: return "cuerpo"


func _ready() -> void:
	health = max_health
	armor = clampf(starting_armor, 0.0, MAX_ARMOR)
	helmet = clampf(starting_helmet, 0.0, MAX_HELMET)
	stamina = MAX_STAMINA
	var p := get_parent()
	if p != null and p.is_multiplayer_authority():
		add_to_group("local_player_stats")


func is_alive() -> bool:
	return not is_dead


func is_leg_slowed() -> bool:
	return leg_slow_timer > 0.0


func is_bleeding() -> bool:
	return bleeding_timer > 0.0 and bleeding_dps > 0.0


func has_spawn_protection() -> bool:
	return spawn_protection_timer > 0.0


func activate_spawn_protection(duration: float = -1.0) -> void:
	spawn_protection_timer = spawn_protection_duration if duration < 0.0 else maxf(duration, 0.0)


func cancel_spawn_protection() -> void:
	spawn_protection_timer = 0.0


func can_sprint() -> bool:
	return not is_dead and not stamina_exhausted and stamina > 1.0


func consume_stamina(amount: float) -> bool:
	if amount <= 0.0:
		return true
	stamina = maxf(stamina - amount, 0.0)
	_stamina_regen_wait = STAMINA_REGEN_DELAY
	if stamina <= 0.01:
		stamina_exhausted = true
		return false
	return true


## Avanza estadísticas `delta` segundos. Llamado por `player.gd`.
func tick(delta: float) -> void:
	if is_dead:
		return

	time_since_last_hit += delta
	if spawn_protection_timer > 0.0:
		spawn_protection_timer = maxf(spawn_protection_timer - delta, 0.0)
	if leg_slow_timer > 0.0:
		leg_slow_timer = maxf(leg_slow_timer - delta, 0.0)

	# Regeneración de estamina tras pausa breve
	if _stamina_regen_wait > 0.0:
		_stamina_regen_wait = maxf(_stamina_regen_wait - delta, 0.0)
	elif stamina < MAX_STAMINA:
		stamina = minf(stamina + STAMINA_REGEN_PER_SEC * delta, MAX_STAMINA)
		if stamina_exhausted and stamina >= STAMINA_EXHAUSTED_RECOVER_THRESHOLD:
			stamina_exhausted = false

	# Sangrado leve (por disparo fuerte sin chaleco)
	if bleeding_timer > 0.0 and bleeding_dps > 0.0:
		bleeding_timer = maxf(bleeding_timer - delta, 0.0)
		var b_dmg := bleeding_dps * delta
		health = maxf(health - b_dmg, 0.0)
		time_since_last_hit = 0.0
		if bleeding_timer <= 0.0:
			bleeding_dps = 0.0
		if health <= 0.0:
			_trigger_death(last_attacker_id, last_weapon_id, last_hit_zone)
			return

	# Supervivencia (hambre/agua)
	var env_damage := 0.0
	if survival_drain_enabled:
		hunger = maxf(hunger - hunger_drain_per_second * delta, 0.0)
		water = maxf(water - water_drain_per_second * delta, 0.0)
		if hunger <= 0.0:
			env_damage += starvation_damage_per_second * delta
		if water <= 0.0:
			env_damage += dehydration_damage_per_second * delta

	if env_damage > 0.0:
		health = maxf(health - env_damage, 0.0)
		if health <= 0.0:
			_trigger_death(0, "survival", HitZone.STOMACH)
	elif time_since_last_hit >= combat_regen_delay and health < max_health:
		var fed_ok := (not survival_drain_enabled) or (hunger >= regen_min_stat_threshold and water >= regen_min_stat_threshold)
		if fed_ok:
			health = minf(health + regen_per_second * delta, max_health)


## Daño directo a salud (caídas, supervivencia, pruebas o daño que ignora armadura).
func take_damage(amount: float, attacker_id: int = 0, weapon_id: String = "generic", zone: int = HitZone.CHEST) -> void:
	if is_dead or amount <= 0.0:
		return
	if spawn_protection_timer > 0.0:
		hit_blocked_by_spawn_protection.emit()
		return
	var hp_dmg := minf(amount, health)
	health = maxf(health - amount, 0.0)
	time_since_last_hit = 0.0
	last_attacker_id = attacker_id
	last_weapon_id = weapon_id
	last_hit_zone = zone
	damaged.emit(hp_dmg, 0.0, 0.0, zone, attacker_id, weapon_id, Vector3.ZERO)
	if health <= 0.0:
		_trigger_death(attacker_id, weapon_id, zone)


## Aplica daño balístico normalizado (zona anatómica + chaleco + casco + penetración en Rust).
func apply_combat_damage(
	raw_damage: float,
	zone: int = HitZone.CHEST,
	headshot_mult: float = 2.0,
	penetration: float = 0.3,
	attacker_id: int = 0,
	weapon_id: String = "",
	hit_pos: Vector3 = Vector3.ZERO
) -> Dictionary:
	if is_dead or raw_damage <= 0.0:
		return {"applied": false, "blocked": false, "hp_damage": 0.0, "armor_damage": 0.0, "helmet_damage": 0.0, "aim_punch_deg": 0.0, "is_lethal": false}
	if spawn_protection_timer > 0.0:
		hit_blocked_by_spawn_protection.emit()
		return {"applied": false, "blocked": true, "hp_damage": 0.0, "armor_damage": 0.0, "helmet_damage": 0.0, "aim_punch_deg": 0.0, "is_lethal": false}

	var res := _resolve_damage_vec(raw_damage, zone, headshot_mult, penetration, armor, helmet)
	var hp_dmg: float = res.x
	var vest_dmg: float = res.y
	var helm_dmg: float = res.z
	var aim_punch: float = res.w

	var had_vest := armor > 0.0
	var had_helm := helmet > 0.0
	armor = maxf(armor - vest_dmg, 0.0)
	helmet = maxf(helmet - helm_dmg, 0.0)
	if had_vest and armor <= 0.0:
		armor_broken.emit(false)
	if had_helm and helmet <= 0.0:
		armor_broken.emit(true)

	health = maxf(health - hp_dmg, 0.0)
	time_since_last_hit = 0.0
	last_attacker_id = attacker_id
	last_weapon_id = weapon_id
	last_hit_zone = zone

	# Efecto táctico: disparo en pierna ralentiza brevemente
	if zone == HitZone.LEG and hp_dmg >= 8.0:
		leg_slow_timer = maxf(leg_slow_timer, LEG_SLOW_DURATION)

	# Efecto táctico: disparo fuerte sin protección de chaleco provoca sangrado leve
	if enable_bleeding and hp_dmg >= BLEED_THRESHOLD_HP and vest_dmg <= 0.1 and helm_dmg <= 0.1 and health > 0.0:
		bleeding_dps = maxf(bleeding_dps, BLEED_DPS)
		bleeding_timer = maxf(bleeding_timer, BLEED_DURATION)

	damaged.emit(hp_dmg, vest_dmg, helm_dmg, zone, attacker_id, weapon_id, hit_pos)

	var lethal := health <= 0.0
	if lethal:
		_trigger_death(attacker_id, weapon_id, zone)

	return {
		"applied": true,
		"blocked": false,
		"hp_damage": hp_dmg,
		"armor_damage": vest_dmg,
		"helmet_damage": helm_dmg,
		"armor_hit": (vest_dmg > 0.05 or helm_dmg > 0.05),
		"aim_punch_deg": aim_punch,
		"zone": zone,
		"is_headshot": zone == HitZone.HEAD,
		"is_lethal": lethal,
	}


func equip_armor(amount: float) -> void:
	armor = clampf(amount, 0.0, MAX_ARMOR)


func add_armor(amount: float) -> void:
	armor = clampf(armor + maxf(amount, 0.0), 0.0, MAX_ARMOR)


func equip_helmet(amount: float = MAX_HELMET) -> void:
	helmet = clampf(amount, 0.0, MAX_HELMET)


func stop_bleeding() -> void:
	bleeding_dps = 0.0
	bleeding_timer = 0.0


func heal(amount: float) -> void:
	if is_dead:
		return
	health = minf(health + maxf(amount, 0.0), max_health)
	if amount >= 15.0:
		stop_bleeding()


func feed(amount: float) -> void:
	hunger = minf(hunger + maxf(amount, 0.0), MAX_VALUE)


func drink(amount: float) -> void:
	water = minf(water + maxf(amount, 0.0), MAX_VALUE)


func reset_full(with_spawn_protection: bool = false) -> void:
	is_dead = false
	health = max_health
	armor = clampf(starting_armor, 0.0, MAX_ARMOR)
	helmet = clampf(starting_helmet, 0.0, MAX_HELMET)
	stamina = MAX_STAMINA
	stamina_exhausted = false
	_stamina_regen_wait = 0.0
	hunger = MAX_VALUE
	water = MAX_VALUE
	time_since_last_hit = 999.0
	leg_slow_timer = 0.0
	bleeding_dps = 0.0
	bleeding_timer = 0.0
	last_attacker_id = 0
	last_weapon_id = ""
	last_hit_zone = HitZone.CHEST
	spawn_protection_timer = spawn_protection_duration if with_spawn_protection else 0.0
	respawned.emit()


func _trigger_death(attacker_id: int, weapon_id: String, zone: int) -> void:
	if is_dead:
		return
	is_dead = true
	health = 0.0
	bleeding_dps = 0.0
	bleeding_timer = 0.0
	leg_slow_timer = 0.0
	spawn_protection_timer = 0.0
	died.emit(attacker_id, weapon_id, zone)


func _resolve_damage_vec(raw_damage: float, zone: int, headshot_mult: float, penetration: float, cur_vest: float, cur_helm: float) -> Vector4:
	if is_inside_tree():
		var bm := get_node_or_null("/root/BallisticsManager")
		if bm != null and bm.has_method("resolve_hit_damage"):
			return bm.resolve_hit_damage(raw_damage, zone, headshot_mult, penetration, cur_vest, cur_helm)
	# Respaldo idéntico si el nodo se evalúa aislado fuera del árbol
	var mult := headshot_mult if zone == HitZone.HEAD else (1.05 if zone == HitZone.CHEST else (0.95 if zone == HitZone.STOMACH else (0.72 if zone == HitZone.ARM else 0.68)))
	return Vector4(raw_damage * mult, 0.0, 0.0, 1.2)
