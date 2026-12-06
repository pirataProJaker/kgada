extends ObjectDefinition
class_name WeaponConfig
## Configuracion de arma equipable con perfil balistico completo (Rust BallisticsEngine).
## Extiende ObjectDefinition para aparecer en ObjectRegistry, /give,
## el hotbar del inventario y el Editor de Contenido.

@export var weapon_type: String = "pistol"
@export var is_automatic: bool = false
@export var select_fire: bool = false
@export var is_suppressed: bool = false
@export_range(0.05, 1.0, 0.02) var noise_level: float = 0.85
@export_range(1.0, 200.0, 1.0) var damage: float = 38.0
@export var ammo_caliber: String = "9x19"
@export_range(1, 200, 1) var clip_size: int = 6
@export_range(1, 12, 1) var starting_reserve_mags: int = 4
@export_range(6, 1000, 1) var max_reserve_ammo: int = 120
@export_range(0.05, 5.0, 0.01) var fire_cooldown: float = 0.42
@export_range(5.0, 1200.0, 1.0) var range_meters: float = 200.0
@export_range(0.3, 5.0, 0.05) var reload_duration: float = 1.25
@export_range(0.3, 6.0, 0.05) var reload_empty_duration: float = 1.65
@export_range(0.7, 1.05, 0.01) var movement_speed_mult: float = 1.0
@export var grip_offset: Vector3 = Vector3.ZERO
@export var grip_rotation_deg: Vector3 = Vector3.ZERO

@export_group("Balistica (Rust BallisticsEngine)")
@export_range(80.0, 1400.0, 5.0) var muzzle_velocity: float = 380.0
@export_range(0.0, 3.0, 0.05) var gravity_scale: float = 1.0
@export_range(0.0, 0.01, 0.00002) var drag_coeff: float = 0.00055
@export_range(5.0, 400.0, 1.0) var dropoff_start_m: float = 25.0
@export_range(10.0, 800.0, 1.0) var dropoff_end_m: float = 95.0
@export_range(0.1, 1.0, 0.02) var min_damage_ratio: float = 0.52
@export_range(1.0, 4.0, 0.1) var headshot_multiplier: float = 2.0
@export_range(0.0, 2.0, 0.02) var penetration_power: float = 0.25
@export_range(1, 16, 1) var pellets: int = 1

@export_group("Retroceso, Dispersion y ADS")
@export_range(0.1, 12.0, 0.02) var recoil_pitch_deg: float = 1.8
@export_range(0.0, 6.0, 0.02) var recoil_yaw_deg: float = 0.55
@export_range(1.0, 25.0, 0.2) var recoil_recovery_speed: float = 10.5
@export_range(0.05, 10.0, 0.05) var hip_spread_deg: float = 2.0
@export_range(0.01, 5.0, 0.02) var ads_spread_deg: float = 0.26
@export_range(0.0, 6.0, 0.05) var move_spread_deg: float = 1.25
@export_range(0.0, 3.0, 0.02) var bloom_per_shot_deg: float = 0.28
@export_range(0.5, 15.0, 0.1) var bloom_max_deg: float = 3.2
@export_range(0.5, 20.0, 0.2) var bloom_decay_per_sec: float = 5.5
@export_range(28.0, 80.0, 1.0) var ads_fov: float = 56.0
@export var ads_offset: Vector3 = Vector3.ZERO
