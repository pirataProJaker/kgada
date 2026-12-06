use godot::builtin::VarDictionary;
use godot::prelude::*;
use std::collections::{HashMap, HashSet, VecDeque};

/// Número máximo de ticks que el servidor retrocede para *lag compensation* (~400 ms a 60 Hz).
const MAX_LAG_COMP_TICKS: u32 = 24;
const POSE_HISTORY_CAP: usize = 64;

/// Presupuesto de jitter horizontal/vertical (token bucket) para evitar speedhack por spam de paquetes.
const HORIZ_JITTER_INIT_M: f32 = 0.65;
const HORIZ_JITTER_MAX_M: f32 = 0.90;
const VERT_JITTER_INIT_M: f32 = 1.20;
const VERT_JITTER_MAX_M: f32 = 1.50;
const MAX_CLIMB_SPEED_MPS: f32 = 10.5;
const MAX_FALL_SPEED_MPS: f32 = 34.0;
const RELOAD_GRACE_SEC: f64 = 0.08;

/// Tabla fija de las 12 armas clásicas para empaquetar `weapon_id` en 1 byte dentro de snapshots.
const WEAPON_TABLE: [&str; 12] = [
    "core/ak47_rifle",
    "core/m16_rifle",
    "core/scar_rifle",
    "core/m14_rifle",
    "core/honey_badger_rifle",
    "core/mp5sd_smg",
    "core/ump9_smg",
    "core/mac10_smg",
    "core/python_revolver",
    "core/socom_pistol",
    "core/m9_pistol",
    "core/p226_pistol",
];

#[derive(Clone, Copy, Debug)]
struct PoseSample {
    tick: u32,
    pos: Vector3,
    yaw: f32,
    crouched: bool,
    dead: bool,
}

#[derive(Clone, Debug)]
struct WeaponSpec {
    cooldown: f32,
    clip_size: i32,
    reload_duration: f32,
    reload_empty_duration: f32,
    caliber: String,
    starting_reserve: i32,
    max_reserve: i32,
}

impl WeaponSpec {
    fn default_for(weapon_id: &str, cooldown: f32, clip_size: i32) -> Self {
        let clip = clip_size.max(1);
        Self {
            cooldown: cooldown.max(0.03),
            clip_size: clip,
            reload_duration: 1.8,
            reload_empty_duration: 2.2,
            caliber: format!("cal_{weapon_id}"),
            starting_reserve: clip * 4,
            max_reserve: clip * 8,
        }
    }
}

#[derive(Clone, Debug)]
struct PeerAuthState {
    last_pos: Vector3,
    last_move_time: f64,
    horiz_jitter_budget: f32,
    vert_jitter_budget: f32,
    violations: u32,
    next_fire_time: f64,
    owned_weapons: HashSet<String>,
    ammo_by_weapon: HashMap<String, i32>,
    reserve_by_caliber: HashMap<String, i32>,
    max_reserve_by_caliber: HashMap<String, i32>,
    reloading_weapon: Option<String>,
    reload_ready_time: f64,
    poses: VecDeque<PoseSample>,
}

impl PeerAuthState {
    fn new(spawn_pos: Vector3, now_sec: f64) -> Self {
        let safe_pos = if vec3_is_finite(spawn_pos) {
            spawn_pos
        } else {
            Vector3::ZERO
        };
        let safe_now = if now_sec.is_finite() { now_sec } else { 0.0 };
        Self {
            last_pos: safe_pos,
            last_move_time: safe_now,
            horiz_jitter_budget: HORIZ_JITTER_INIT_M,
            vert_jitter_budget: VERT_JITTER_INIT_M,
            violations: 0,
            next_fire_time: 0.0,
            owned_weapons: HashSet::new(),
            ammo_by_weapon: HashMap::new(),
            reserve_by_caliber: HashMap::new(),
            max_reserve_by_caliber: HashMap::new(),
            reloading_weapon: None,
            reload_ready_time: 0.0,
            poses: VecDeque::with_capacity(POSE_HISTORY_CAP),
        }
    }

    fn clear_reload(&mut self) {
        self.reloading_weapon = None;
        self.reload_ready_time = 0.0;
    }
}

/// Motor de red autoritativo en Rust (`AuthoritativeNetEngine`):
///   - Empaquetado/desempaquetado binario de snapshots (`PackedByteArray`: 11 B header + 3 B/bandera + 32 B/jugador).
///   - Historial circular de poses por jugador para *lag compensation* (con wrap de ángulo más corto y postura/muerte).
///   - Validación anti-cheat de movimiento con *token bucket* (bloquea speedhack por spam de paquetes, fly-hack y `NaN`/`Inf`).
///   - Propiedad estricta de armas, cadencia real, bloqueo/temporizador de recarga y reserva por calibre.
///   - Filtro de relevancia espacial por distancia para escalar a decenas de jugadores.
#[derive(GodotClass)]
#[class(init, base=Node)]
pub struct AuthoritativeNetEngine {
    base: Base<Node>,
    peers: HashMap<i32, PeerAuthState>,
    weapon_specs: HashMap<String, WeaponSpec>,
}

#[godot_api]
impl AuthoritativeNetEngine {
    /// Registra o reinicia un peer en el servidor autoritativo.
    #[func]
    pub fn register_peer(&mut self, peer_id: i32, spawn_pos: Vector3, now_sec: f64) {
        self.peers
            .insert(peer_id, PeerAuthState::new(spawn_pos, now_sec));
    }

    #[func]
    pub fn unregister_peer(&mut self, peer_id: i32) {
        self.peers.remove(&peer_id);
    }

    /// Devuelve cuántas infracciones anti-cheat acumula `peer_id` (0 si no existe).
    #[func]
    pub fn get_peer_violations(&self, peer_id: i32) -> i32 {
        self.peers
            .get(&peer_id)
            .map(|p| p.violations as i32)
            .unwrap_or(0)
    }

    /// Registra especificaciones básicas de cadencia/cargador de un arma (compatibilidad).
    #[func]
    pub fn register_weapon_spec(&mut self, weapon_id: String, fire_cooldown: f32, clip_size: i32) {
        let spec = WeaponSpec::default_for(&weapon_id, fire_cooldown, clip_size);
        self.weapon_specs.insert(weapon_id, spec);
    }

    /// Registra especificaciones completas (cadencia, cargador, tiempos de recarga y calibre/reservas).
    #[func]
    #[allow(clippy::too_many_arguments)]
    pub fn register_weapon_spec_full(
        &mut self,
        weapon_id: String,
        fire_cooldown: f32,
        clip_size: i32,
        reload_duration: f32,
        reload_empty_duration: f32,
        caliber: String,
        starting_reserve: i32,
        max_reserve: i32,
    ) {
        let clip = clip_size.max(1);
        let cal = if caliber.is_empty() {
            format!("cal_{weapon_id}")
        } else {
            caliber
        };
        let max_res = max_reserve.max(clip);
        let start_res = starting_reserve.clamp(0, max_res);
        let r_tac = reload_duration.max(0.25);
        let r_emp = reload_empty_duration.max(r_tac);
        self.weapon_specs.insert(
            weapon_id,
            WeaponSpec {
                cooldown: fire_cooldown.max(0.03),
                clip_size: clip,
                reload_duration: r_tac,
                reload_empty_duration: r_emp,
                caliber: cal,
                starting_reserve: start_res,
                max_reserve: max_res,
            },
        );
    }

    /// Limpia armas, cargadores y reservas autoritativas de `peer_id`.
    #[func]
    pub fn clear_peer_weapons(&mut self, peer_id: i32) {
        if let Some(p) = self.peers.get_mut(&peer_id) {
            p.owned_weapons.clear();
            p.ammo_by_weapon.clear();
            p.reserve_by_caliber.clear();
            p.max_reserve_by_caliber.clear();
            p.clear_reload();
        }
    }

    /// Otorga un arma al loadout autoritativo del peer e inicializa cargador y reserva de su calibre.
    #[func]
    pub fn grant_peer_weapon(&mut self, peer_id: i32, weapon_id: String) {
        let Some(spec) = self.weapon_specs.get(&weapon_id).cloned() else {
            return;
        };
        let Some(p) = self.peers.get_mut(&peer_id) else {
            return;
        };
        p.owned_weapons.insert(weapon_id.clone());
        p.ammo_by_weapon.insert(weapon_id, spec.clip_size);
        let cur_max = p
            .max_reserve_by_caliber
            .get(&spec.caliber)
            .copied()
            .unwrap_or(0);
        let next_max = cur_max.max(spec.max_reserve);
        p.max_reserve_by_caliber
            .insert(spec.caliber.clone(), next_max);
        p.reserve_by_caliber
            .entry(spec.caliber)
            .or_insert_with(|| spec.starting_reserve.min(next_max));
    }

    /// Restaura cargadores llenos y reservas iniciales para todas las armas que posee `peer_id` (respawn/ronda).
    #[func]
    pub fn refill_peer_loadout(&mut self, peer_id: i32) {
        let Some(p) = self.peers.get_mut(&peer_id) else {
            return;
        };
        p.ammo_by_weapon.clear();
        p.reserve_by_caliber.clear();
        p.max_reserve_by_caliber.clear();
        p.clear_reload();
        p.next_fire_time = 0.0;
        let owned: Vec<String> = p.owned_weapons.iter().cloned().collect();
        for wid in owned {
            if let Some(spec) = self.weapon_specs.get(&wid) {
                p.ammo_by_weapon.insert(wid, spec.clip_size);
                let cur_max = p
                    .max_reserve_by_caliber
                    .get(&spec.caliber)
                    .copied()
                    .unwrap_or(0);
                let next_max = cur_max.max(spec.max_reserve);
                p.max_reserve_by_caliber
                    .insert(spec.caliber.clone(), next_max);
                p.reserve_by_caliber
                    .entry(spec.caliber.clone())
                    .or_insert_with(|| spec.starting_reserve.min(next_max));
            }
        }
    }

    /// Indica si `peer_id` posee `weapon_id` en su loadout autoritativo.
    #[func]
    pub fn peer_owns_weapon(&self, peer_id: i32, weapon_id: String) -> bool {
        self.peers
            .get(&peer_id)
            .map(|p| p.owned_weapons.contains(&weapon_id))
            .unwrap_or(false)
    }

    /// Establece la munición autoritativa de un arma (también la marca como poseída).
    #[func]
    pub fn set_peer_weapon_ammo(&mut self, peer_id: i32, weapon_id: String, ammo: i32) {
        let spec_opt = self.weapon_specs.get(&weapon_id).cloned();
        let Some(p) = self.peers.get_mut(&peer_id) else {
            return;
        };
        let clamped = if let Some(spec) = spec_opt {
            let cur_max = p
                .max_reserve_by_caliber
                .get(&spec.caliber)
                .copied()
                .unwrap_or(0);
            let next_max = cur_max.max(spec.max_reserve);
            p.max_reserve_by_caliber
                .insert(spec.caliber.clone(), next_max);
            p.reserve_by_caliber
                .entry(spec.caliber)
                .or_insert_with(|| spec.starting_reserve.min(next_max));
            ammo.clamp(0, spec.clip_size)
        } else {
            ammo.max(0)
        };
        p.owned_weapons.insert(weapon_id.clone());
        p.ammo_by_weapon.insert(weapon_id, clamped);
    }

    /// Fija la reserva autoritativa de un calibre para `peer_id`.
    #[func]
    pub fn set_peer_caliber_reserve(&mut self, peer_id: i32, caliber: String, amount: i32) {
        if let Some(p) = self.peers.get_mut(&peer_id) {
            let cap = p
                .max_reserve_by_caliber
                .get(&caliber)
                .copied()
                .unwrap_or(240)
                .max(amount.max(0));
            p.reserve_by_caliber.insert(caliber, amount.clamp(0, cap));
        }
    }

    /// Suma balas a la reserva de `caliber` respetando el tope máximo. Devuelve balas añadidas.
    #[func]
    pub fn add_peer_caliber_ammo(&mut self, peer_id: i32, caliber: String, amount: i32) -> i32 {
        if amount <= 0 || caliber.is_empty() {
            return 0;
        }
        let Some(p) = self.peers.get_mut(&peer_id) else {
            return 0;
        };
        let cur = p.reserve_by_caliber.get(&caliber).copied().unwrap_or(0);
        let cap = p
            .max_reserve_by_caliber
            .get(&caliber)
            .copied()
            .unwrap_or(240);
        let next = (cur + amount).min(cap);
        p.reserve_by_caliber.insert(caliber, next);
        (next - cur).max(0)
    }

    #[func]
    pub fn get_peer_weapon_ammo(&self, peer_id: i32, weapon_id: String) -> i32 {
        self.peers
            .get(&peer_id)
            .and_then(|p| p.ammo_by_weapon.get(&weapon_id).copied())
            .unwrap_or(0)
    }

    #[func]
    pub fn get_peer_caliber_reserve(&self, peer_id: i32, caliber: String) -> i32 {
        self.peers
            .get(&peer_id)
            .and_then(|p| p.reserve_by_caliber.get(&caliber).copied())
            .unwrap_or(0)
    }

    /// Inicia una recarga autoritativa. Devuelve duración en segundos o `-1.0` si es inválida.
    #[func]
    pub fn begin_peer_reload(&mut self, peer_id: i32, weapon_id: String, now_sec: f64) -> f32 {
        if !now_sec.is_finite() {
            return -1.0;
        }
        let Some(spec) = self.weapon_specs.get(&weapon_id).cloned() else {
            return -1.0;
        };
        let Some(p) = self.peers.get_mut(&peer_id) else {
            return -1.0;
        };
        if !p.owned_weapons.contains(&weapon_id) {
            p.violations += 1;
            return -1.0;
        }
        if let Some(ref active) = p.reloading_weapon {
            if active == &weapon_id && now_sec < p.reload_ready_time {
                return (p.reload_ready_time - now_sec).max(0.0) as f32;
            }
        }
        let cur_clip = p.ammo_by_weapon.get(&weapon_id).copied().unwrap_or(0);
        if cur_clip >= spec.clip_size {
            return -1.0;
        }
        let avail = p
            .reserve_by_caliber
            .get(&spec.caliber)
            .copied()
            .unwrap_or(0);
        if avail <= 0 {
            return -1.0;
        }
        let duration = if cur_clip == 0 {
            spec.reload_empty_duration
        } else {
            spec.reload_duration
        };
        p.reloading_weapon = Some(weapon_id);
        p.reload_ready_time = now_sec + duration as f64;
        duration
    }

    /// Cancela cualquier recarga en curso (ej. cambio de arma o muerte).
    #[func]
    pub fn cancel_peer_reload(&mut self, peer_id: i32) {
        if let Some(p) = self.peers.get_mut(&peer_id) {
            p.clear_reload();
        }
    }

    /// Completa una recarga autoritativa si ya se cumplió su duración real.
    /// Devuelve `Vector2i(new_clip, new_reserve)` o `Vector2i(-1, -1)` si aún no toca / es inválida.
    #[func]
    pub fn complete_peer_reload(
        &mut self,
        peer_id: i32,
        weapon_id: String,
        now_sec: f64,
    ) -> Vector2i {
        if !now_sec.is_finite() {
            return Vector2i::new(-1, -1);
        }
        let Some(spec) = self.weapon_specs.get(&weapon_id).cloned() else {
            return Vector2i::new(-1, -1);
        };
        let Some(p) = self.peers.get_mut(&peer_id) else {
            return Vector2i::new(-1, -1);
        };
        let matches_active = p
            .reloading_weapon
            .as_deref()
            .map(|w| w == weapon_id)
            .unwrap_or(false);
        if !matches_active {
            p.violations += 1;
            return Vector2i::new(-1, -1);
        }
        if now_sec + RELOAD_GRACE_SEC < p.reload_ready_time {
            p.violations += 1;
            return Vector2i::new(-1, -1);
        }
        let res = finish_reload_inner(p, &weapon_id, &spec);
        Vector2i::new(res.0, res.1)
    }

    /// Restablece la posición aceptada tras un respawn o teletransporte legítimo del servidor.
    #[func]
    pub fn reset_peer_position(&mut self, peer_id: i32, pos: Vector3, now_sec: f64) {
        if !vec3_is_finite(pos) {
            return;
        }
        if let Some(p) = self.peers.get_mut(&peer_id) {
            p.last_pos = pos;
            if now_sec.is_finite() {
                p.last_move_time = now_sec;
            }
            p.horiz_jitter_budget = HORIZ_JITTER_INIT_M;
            p.vert_jitter_budget = VERT_JITTER_INIT_M;
            p.poses.clear();
        }
    }

    /// Valida un movimiento enviado por un cliente usando *token bucket* (anti-speedhack por spam,
    /// anti-teleport, anti-fly y rechazo de `NaN`/`Inf`).
    /// Retorna `Vector4(x, y, z, rejected_flag)`.
    #[func]
    pub fn validate_player_move(
        &mut self,
        peer_id: i32,
        claimed_pos: Vector3,
        now_sec: f64,
        max_speed_mps: f32,
    ) -> Vector4 {
        let Some(p) = self.peers.get_mut(&peer_id) else {
            if vec3_is_finite(claimed_pos) {
                return Vector4::new(claimed_pos.x, claimed_pos.y, claimed_pos.z, 0.0);
            }
            return Vector4::new(0.0, 0.0, 0.0, 1.0);
        };
        if !vec3_is_finite(claimed_pos) || !now_sec.is_finite() || !max_speed_mps.is_finite() {
            p.violations += 1;
            return Vector4::new(p.last_pos.x, p.last_pos.y, p.last_pos.z, 1.0);
        }

        let raw_dt = now_sec - p.last_move_time;
        let dt = raw_dt.clamp(0.0, 0.5) as f32;
        let dx = claimed_pos.x - p.last_pos.x;
        let dz = claimed_pos.z - p.last_pos.z;
        let horiz_dist = (dx * dx + dz * dz).sqrt();
        let dy = claimed_pos.y - p.last_pos.y;

        let base_horiz = max_speed_mps.clamp(4.0, 12.0) * dt * 1.25;
        let excess_horiz = horiz_dist - base_horiz;

        let base_vert = if dy >= 0.0 {
            MAX_CLIMB_SPEED_MPS * dt
        } else {
            MAX_FALL_SPEED_MPS * dt
        };
        let excess_vert = dy.abs() - base_vert;

        let horiz_ok = excess_horiz <= p.horiz_jitter_budget;
        let vert_ok = excess_vert <= p.vert_jitter_budget;

        if !horiz_ok || !vert_ok {
            p.violations += 1;
            if raw_dt > 0.0 {
                p.last_move_time = now_sec;
            }
            return Vector4::new(p.last_pos.x, p.last_pos.y, p.last_pos.z, 1.0);
        }

        // Actualizar token buckets: gastar en picos de jitter, recuperar con movimiento normal
        if excess_horiz > 0.0 {
            p.horiz_jitter_budget = (p.horiz_jitter_budget - excess_horiz).max(0.0);
        } else {
            let recover = (-excess_horiz).min(dt * 2.5);
            p.horiz_jitter_budget = (p.horiz_jitter_budget + recover).min(HORIZ_JITTER_MAX_M);
        }

        if excess_vert > 0.0 {
            p.vert_jitter_budget = (p.vert_jitter_budget - excess_vert).max(0.0);
        } else {
            let recover = (-excess_vert).min(dt * 3.0);
            p.vert_jitter_budget = (p.vert_jitter_budget + recover).min(VERT_JITTER_MAX_M);
        }

        p.last_pos = claimed_pos;
        if raw_dt > 0.0 {
            p.last_move_time = now_sec;
        }
        Vector4::new(claimed_pos.x, claimed_pos.y, claimed_pos.z, 0.0)
    }

    /// Valida intención de disparo: propiedad del arma, no estar recargando, cadencia y cargador.
    #[func]
    pub fn validate_fire_intent(&mut self, peer_id: i32, weapon_id: String, now_sec: f64) -> bool {
        if !now_sec.is_finite() {
            return false;
        }
        let Some(spec) = self.weapon_specs.get(&weapon_id).cloned() else {
            return false;
        };
        let Some(p) = self.peers.get_mut(&peer_id) else {
            return false;
        };
        if !p.owned_weapons.contains(&weapon_id) {
            p.violations += 1;
            return false;
        }

        // Si había una recarga en curso: bloquear hasta cumplir su tiempo; si ya venció, finalizarla
        if let Some(active_w) = p.reloading_weapon.clone() {
            if active_w == weapon_id {
                if now_sec + RELOAD_GRACE_SEC < p.reload_ready_time {
                    p.violations += 1;
                    return false;
                }
                finish_reload_inner(p, &weapon_id, &spec);
            } else {
                // Cambió de arma: cancela la recarga anterior
                p.clear_reload();
            }
        }

        if now_sec + 0.015 < p.next_fire_time {
            p.violations += 1;
            return false;
        }
        let ammo_entry = match p.ammo_by_weapon.get_mut(&weapon_id) {
            Some(a) => a,
            None => return false,
        };
        if *ammo_entry <= 0 {
            return false;
        }
        *ammo_entry -= 1;
        p.next_fire_time = now_sec + (spec.cooldown as f64) * 0.90;
        true
    }

    /// Registra una pose histórica para *lag compensation*.
    #[func]
    pub fn record_player_pose(
        &mut self,
        peer_id: i32,
        tick: i64,
        pos: Vector3,
        yaw: f32,
        crouched: bool,
        dead: bool,
    ) {
        if !vec3_is_finite(pos) || !yaw.is_finite() {
            return;
        }
        let p = self
            .peers
            .entry(peer_id)
            .or_insert_with(|| PeerAuthState::new(pos, 0.0));
        if p.poses.len() >= POSE_HISTORY_CAP {
            p.poses.pop_front();
        }
        p.poses.push_back(PoseSample {
            tick: tick.max(0) as u32,
            pos,
            yaw,
            crouched,
            dead,
        });
    }

    /// Calcula la pose histórica interpolada (con wrap de yaw más corto) en `client_tick`.
    /// Retorna `Vector4(x, y, z, yaw)`.
    #[func]
    pub fn rewind_player_pose(
        &self,
        peer_id: i32,
        client_tick: i64,
        current_tick: i64,
        fallback_pos: Vector3,
        fallback_yaw: f32,
    ) -> Vector4 {
        let s = self.sample_rewound_pose(peer_id, client_tick, current_tick, fallback_pos, fallback_yaw, false, false);
        Vector4::new(s.pos.x, s.pos.y, s.pos.z, s.yaw)
    }

    /// Versión extendida de `rewind_player_pose` que incluye `crouched` y `dead` históricos.
    #[func]
    pub fn rewind_player_pose_full(
        &self,
        peer_id: i32,
        client_tick: i64,
        current_tick: i64,
        fallback_pos: Vector3,
        fallback_yaw: f32,
        fallback_crouched: bool,
        fallback_dead: bool,
    ) -> VarDictionary {
        let s = self.sample_rewound_pose(
            peer_id,
            client_tick,
            current_tick,
            fallback_pos,
            fallback_yaw,
            fallback_crouched,
            fallback_dead,
        );
        let mut out = VarDictionary::new();
        let _ = out.insert("pos", s.pos);
        let _ = out.insert("yaw", s.yaw);
        let _ = out.insert("crouched", s.crouched);
        let _ = out.insert("dead", s.dead);
        out
    }

    /// Filtro de relevancia espacial: devuelve los índices de `positions` dentro de `max_dist`.
    #[func]
    pub fn filter_relevant_indices(
        &self,
        observer_pos: Vector3,
        positions: PackedVector3Array,
        max_dist: f32,
    ) -> PackedInt32Array {
        let r = max_dist.max(10.0);
        let r2 = r * r;
        let mut out = PackedInt32Array::new();
        if !vec3_is_finite(observer_pos) || !r2.is_finite() {
            return out;
        }
        for (i, pos) in positions.as_slice().iter().enumerate() {
            if !vec3_is_finite(*pos) {
                continue;
            }
            let d = *pos - observer_pos;
            if d.length_squared() <= r2 {
                out.push(i as i32);
            }
        }
        out
    }

    /// Empaqueta el snapshot completo de partida + jugadores en bytes compactos
    /// (`11 B` cabecera + `3 B/bandera` + `32 B/jugador`).
    /// `flags_data`: `[owner0, prog0, cont0, owner1, prog1, cont1, ...]` (3 floats por bandera).
    /// `players_data`: `Array` de `Dictionary` con claves de `Player.get_network_state()`.
    #[func]
    #[allow(clippy::too_many_arguments)]
    pub fn pack_world_snapshot(
        &self,
        server_tick: i64,
        tickets_alpha: i32,
        tickets_bravo: i32,
        is_round_over: bool,
        winner_team: i32,
        flags_data: PackedFloat32Array,
        players_data: Array<VarDictionary>,
    ) -> PackedByteArray {
        let flag_count = (flags_data.len() / 3).min(32);
        let player_count = players_data.len().min(64);
        let mut buf = Vec::with_capacity(11 + flag_count * 3 + player_count * 32);

        buf.extend_from_slice(&(server_tick.max(0) as u32).to_le_bytes());
        buf.extend_from_slice(&(tickets_alpha.clamp(0, 65535) as u16).to_le_bytes());
        buf.extend_from_slice(&(tickets_bravo.clamp(0, 65535) as u16).to_le_bytes());
        let round_byte =
            ((winner_team.clamp(0, 3) as u8) << 1) | (if is_round_over { 1 } else { 0 });
        buf.push(round_byte);
        buf.push(flag_count as u8);
        buf.push(player_count as u8);

        let fs = flags_data.as_slice();
        for i in 0..flag_count {
            let base = i * 3;
            let owner = (fs[base] as i32).clamp(0, 3) as u8;
            let prog_f = if fs[base + 1].is_finite() {
                fs[base + 1]
            } else {
                0.0
            };
            let prog_i8 = (prog_f.clamp(-1.0, 1.0) * 127.0).round() as i8;
            let cont = if fs[base + 2] > 0.5 { 1u8 } else { 0u8 };
            buf.push(owner);
            buf.push(prog_i8 as u8);
            buf.push(cont);
        }

        for i in 0..player_count {
            let d = players_data.at(i);
            let peer_id = dict_i32(&d, "peer_id", 0);
            let raw_pos = dict_vec3(&d, "pos");
            let pos = if vec3_is_finite(raw_pos) {
                raw_pos
            } else {
                Vector3::ZERO
            };
            let yaw = finite_or(dict_f32(&d, "yaw", 0.0), 0.0);
            let pitch = finite_or(dict_f32(&d, "pitch", 0.0), 0.0);
            let raw_vel = dict_vec3(&d, "vel");
            let vel = if vec3_is_finite(raw_vel) {
                raw_vel
            } else {
                Vector3::ZERO
            };
            let posture = dict_i32(&d, "posture", 0).clamp(0, 255) as u8;
            let is_dead = dict_bool(&d, "is_dead");
            let mut flags_u8: u8 = 0;
            if dict_bool(&d, "is_aiming") {
                flags_u8 |= 1;
            }
            if dict_bool(&d, "is_firing") {
                flags_u8 |= 2;
            }
            if dict_bool(&d, "is_reloading") {
                flags_u8 |= 4;
            }
            if is_dead {
                flags_u8 |= 8;
            }
            if dict_bool(&d, "is_bleeding") {
                flags_u8 |= 16;
            }
            if dict_bool(&d, "is_leg_slowed") {
                flags_u8 |= 32;
            }
            if dict_bool(&d, "has_spawn_prot") {
                flags_u8 |= 64;
            }
            let team = dict_i32(&d, "team_id", 0).clamp(0, 255) as u8;
            let hp_f = finite_or(dict_f32(&d, "hp", 100.0), 0.0).clamp(0.0, 255.0);
            // Evitar que un jugador vivo con 0.1..0.49 HP aparezca con 0 HP en HUD
            let hp = if is_dead || hp_f <= 0.0 {
                0u8
            } else {
                (hp_f.round() as u8).max(1)
            };
            let armor = finite_or(dict_f32(&d, "armor", 0.0), 0.0)
                .clamp(0.0, 255.0)
                .round() as u8;
            let helmet = finite_or(dict_f32(&d, "helmet", 0.0), 0.0)
                .clamp(0.0, 255.0)
                .round() as u8;
            let wid = dict_str(&d, "weapon_id");
            let widx = weapon_to_index(&wid);

            buf.extend_from_slice(&peer_id.to_le_bytes());
            buf.extend_from_slice(&pos.x.to_le_bytes());
            buf.extend_from_slice(&pos.y.to_le_bytes());
            buf.extend_from_slice(&pos.z.to_le_bytes());
            buf.extend_from_slice(&quantize_angle_i16(yaw).to_le_bytes());
            buf.extend_from_slice(&quantize_angle_i16(pitch).to_le_bytes());
            buf.extend_from_slice(&quantize_vel_i16(vel.x).to_le_bytes());
            buf.extend_from_slice(&quantize_vel_i16(vel.z).to_le_bytes());
            buf.push(posture);
            buf.push(flags_u8);
            buf.push(team);
            buf.push(hp);
            buf.push(armor);
            buf.push(helmet);
            buf.push(widx);
            buf.push(0); // 32 bytes exactos por jugador
        }

        PackedByteArray::from(buf.as_slice())
    }

    /// Desempaqueta el `PackedByteArray` en un `Dictionary` listo para aplicar en el cliente.
    #[func]
    pub fn unpack_world_snapshot(&self, bytes: PackedByteArray) -> VarDictionary {
        let mut out = VarDictionary::new();
        let b = bytes.as_slice();
        if b.len() < 11 {
            return out;
        }
        let server_tick = u32::from_le_bytes([b[0], b[1], b[2], b[3]]) as i64;
        let tickets_alpha = u16::from_le_bytes([b[4], b[5]]) as i32;
        let tickets_bravo = u16::from_le_bytes([b[6], b[7]]) as i32;
        let round_byte = b[8];
        let is_round_over = (round_byte & 1) != 0;
        let winner_team = ((round_byte >> 1) & 0x03) as i32;
        let flag_count = b[9] as usize;
        let player_count = b[10] as usize;

        let mut cursor = 11usize;
        let mut flags_arr = Array::<VarDictionary>::new();
        for _ in 0..flag_count {
            if cursor + 3 > b.len() {
                break;
            }
            let mut fd = VarDictionary::new();
            let _ = fd.insert("owner", b[cursor] as i32);
            let prog = ((b[cursor + 1] as i8) as f32) / 127.0;
            let _ = fd.insert("progress", prog);
            let _ = fd.insert("contested", b[cursor + 2] != 0);
            flags_arr.push(&fd);
            cursor += 3;
        }

        let mut players_arr = Array::<VarDictionary>::new();
        for _ in 0..player_count {
            if cursor + 32 > b.len() {
                break;
            }
            let p = &b[cursor..cursor + 32];
            cursor += 32;
            let peer_id = i32::from_le_bytes([p[0], p[1], p[2], p[3]]);
            let px = f32::from_le_bytes([p[4], p[5], p[6], p[7]]);
            let py = f32::from_le_bytes([p[8], p[9], p[10], p[11]]);
            let pz = f32::from_le_bytes([p[12], p[13], p[14], p[15]]);
            let pos = Vector3::new(
                finite_or(px, 0.0),
                finite_or(py, 0.0),
                finite_or(pz, 0.0),
            );
            let yaw = dequantize_angle_i16(i16::from_le_bytes([p[16], p[17]]));
            let pitch = dequantize_angle_i16(i16::from_le_bytes([p[18], p[19]]));
            let vx = dequantize_vel_i16(i16::from_le_bytes([p[20], p[21]]));
            let vz = dequantize_vel_i16(i16::from_le_bytes([p[22], p[23]]));
            let posture = p[24] as i32;
            let f8 = p[25];
            let team_id = p[26] as i32;
            let hp = p[27] as f32;
            let armor = p[28] as f32;
            let helmet = p[29] as f32;
            let wid = index_to_weapon(p[30]);

            let mut pd = VarDictionary::new();
            let _ = pd.insert("peer_id", peer_id);
            let _ = pd.insert("pos", pos);
            let _ = pd.insert("yaw", yaw);
            let _ = pd.insert("pitch", pitch);
            let _ = pd.insert("vel", Vector3::new(vx, 0.0, vz));
            let _ = pd.insert("posture", posture);
            let _ = pd.insert("is_aiming", (f8 & 1) != 0);
            let _ = pd.insert("is_firing", (f8 & 2) != 0);
            let _ = pd.insert("is_reloading", (f8 & 4) != 0);
            let _ = pd.insert("is_dead", (f8 & 8) != 0);
            let _ = pd.insert("is_bleeding", (f8 & 16) != 0);
            let _ = pd.insert("is_leg_slowed", (f8 & 32) != 0);
            let _ = pd.insert("has_spawn_prot", (f8 & 64) != 0);
            let _ = pd.insert("team_id", team_id);
            let _ = pd.insert("hp", hp);
            let _ = pd.insert("armor", armor);
            let _ = pd.insert("helmet", helmet);
            let _ = pd.insert("weapon_id", wid);
            players_arr.push(&pd);
        }

        let _ = out.insert("server_tick", server_tick);
        let _ = out.insert("tickets_alpha", tickets_alpha);
        let _ = out.insert("tickets_bravo", tickets_bravo);
        let _ = out.insert("is_round_over", is_round_over);
        let _ = out.insert("winner_team", winner_team);
        let _ = out.insert("flags", flags_arr);
        let _ = out.insert("players", players_arr);
        out
    }
}

impl AuthoritativeNetEngine {
    #[allow(clippy::too_many_arguments)]
    fn sample_rewound_pose(
        &self,
        peer_id: i32,
        client_tick: i64,
        current_tick: i64,
        fallback_pos: Vector3,
        fallback_yaw: f32,
        fallback_crouched: bool,
        fallback_dead: bool,
    ) -> PoseSample {
        let fb = PoseSample {
            tick: current_tick.max(0) as u32,
            pos: fallback_pos,
            yaw: fallback_yaw,
            crouched: fallback_crouched,
            dead: fallback_dead,
        };
        let Some(p) = self.peers.get(&peer_id) else {
            return fb;
        };
        rewind_pose_pure(
            &p.poses,
            client_tick.max(0) as u32,
            current_tick.max(0) as u32,
            fb,
        )
    }
}

fn finish_reload_inner(p: &mut PeerAuthState, weapon_id: &str, spec: &WeaponSpec) -> (i32, i32) {
    let cur = p.ammo_by_weapon.get(weapon_id).copied().unwrap_or(0);
    let needed = (spec.clip_size - cur).max(0);
    let avail = p
        .reserve_by_caliber
        .get(&spec.caliber)
        .copied()
        .unwrap_or(0);
    let taken = needed.min(avail);
    let new_clip = cur + taken;
    let new_reserve = avail - taken;
    p.ammo_by_weapon.insert(weapon_id.to_string(), new_clip);
    p.reserve_by_caliber
        .insert(spec.caliber.clone(), new_reserve);
    p.clear_reload();
    (new_clip, new_reserve)
}

#[inline]
fn vec3_is_finite(v: Vector3) -> bool {
    v.x.is_finite() && v.y.is_finite() && v.z.is_finite()
}

#[inline]
fn finite_or(v: f32, def: f32) -> f32 {
    if v.is_finite() {
        v
    } else {
        def
    }
}

#[inline]
fn lerp_angle_shortest(a: f32, b: f32, t: f32) -> f32 {
    let pi = std::f32::consts::PI;
    let tau = std::f32::consts::TAU;
    let diff = (b - a + pi).rem_euclid(tau) - pi;
    let res = a + diff * t;
    (res + pi).rem_euclid(tau) - pi
}

#[inline]
fn quantize_angle_i16(rad: f32) -> i16 {
    let wrapped =
        (rad + std::f32::consts::PI).rem_euclid(std::f32::consts::TAU) - std::f32::consts::PI;
    ((wrapped / std::f32::consts::PI) * 32767.0)
        .clamp(-32767.0, 32767.0)
        .round() as i16
}

#[inline]
fn dequantize_angle_i16(q: i16) -> f32 {
    (q as f32 / 32767.0) * std::f32::consts::PI
}

#[inline]
fn quantize_vel_i16(mps: f32) -> i16 {
    (mps * 100.0).clamp(-32767.0, 32767.0).round() as i16
}

#[inline]
fn dequantize_vel_i16(q: i16) -> f32 {
    (q as f32) / 100.0
}

#[inline]
fn weapon_to_index(wid: &str) -> u8 {
    for (i, w) in WEAPON_TABLE.iter().enumerate() {
        if *w == wid {
            return i as u8;
        }
    }
    255
}

#[inline]
fn index_to_weapon(idx: u8) -> &'static str {
    WEAPON_TABLE.get(idx as usize).copied().unwrap_or("")
}

fn rewind_pose_pure(
    poses: &VecDeque<PoseSample>,
    client_tick: u32,
    current_tick: u32,
    fallback: PoseSample,
) -> PoseSample {
    if poses.is_empty() {
        return fallback;
    }
    let min_allowed = current_tick.saturating_sub(MAX_LAG_COMP_TICKS);
    let target = client_tick.clamp(min_allowed, current_tick);

    let mut prev: Option<PoseSample> = None;
    for &s in poses {
        if s.tick >= target {
            if let Some(p) = prev {
                let span = (s.tick - p.tick).max(1) as f32;
                let t = ((target - p.tick) as f32 / span).clamp(0.0, 1.0);
                let pos = p.pos.lerp(s.pos, t);
                let yaw = lerp_angle_shortest(p.yaw, s.yaw, t);
                return PoseSample {
                    tick: target,
                    pos,
                    yaw,
                    crouched: if t < 0.5 { p.crouched } else { s.crouched },
                    dead: p.dead && s.dead,
                };
            }
            return s;
        }
        prev = Some(s);
    }
    *poses.back().unwrap()
}

fn dict_i32(d: &VarDictionary, key: &str, def: i32) -> i32 {
    d.get(key)
        .and_then(|v| v.try_to::<i64>().ok())
        .map(|n| n as i32)
        .unwrap_or(def)
}

fn dict_f32(d: &VarDictionary, key: &str, def: f32) -> f32 {
    d.get(key)
        .and_then(|v| v.try_to::<f64>().ok())
        .map(|n| n as f32)
        .unwrap_or(def)
}

fn dict_bool(d: &VarDictionary, key: &str) -> bool {
    d.get(key)
        .and_then(|v| v.try_to::<bool>().ok())
        .unwrap_or(false)
}

fn dict_str(d: &VarDictionary, key: &str) -> String {
    d.get(key)
        .and_then(|v| v.try_to::<GString>().ok())
        .map(|s| s.to_string())
        .unwrap_or_default()
}

fn dict_vec3(d: &VarDictionary, key: &str) -> Vector3 {
    d.get(key)
        .and_then(|v| v.try_to::<Vector3>().ok())
        .unwrap_or(Vector3::ZERO)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn angle_and_velocity_quantization_roundtrip() {
        let a = 1.234f32;
        let aq = dequantize_angle_i16(quantize_angle_i16(a));
        assert!((a - aq).abs() < 0.001);

        let v = -6.85f32;
        let vq = dequantize_vel_i16(quantize_vel_i16(v));
        assert!((v - vq).abs() < 0.02);

        assert_eq!(
            index_to_weapon(weapon_to_index("core/ak47_rifle")),
            "core/ak47_rifle"
        );
        assert_eq!(index_to_weapon(255), "");
    }

    #[test]
    fn yaw_lerp_takes_shortest_path_across_pi() {
        let a = std::f32::consts::PI - 0.1;
        let b = -std::f32::consts::PI + 0.1;
        let mid = lerp_angle_shortest(a, b, 0.5);
        assert!(mid.abs() > 3.0, "expected angle near ±PI, got {mid}");
    }

    #[test]
    fn lag_comp_interpolates_and_clamps_abuse() {
        let mut poses = VecDeque::new();
        poses.push_back(PoseSample {
            tick: 100,
            pos: Vector3::new(0.0, 0.0, 0.0),
            yaw: 0.0,
            crouched: true,
            dead: false,
        });
        poses.push_back(PoseSample {
            tick: 110,
            pos: Vector3::new(10.0, 0.0, 0.0),
            yaw: 1.0,
            crouched: false,
            dead: false,
        });
        poses.push_back(PoseSample {
            tick: 130,
            pos: Vector3::new(30.0, 0.0, 0.0),
            yaw: 3.0,
            crouched: false,
            dead: false,
        });
        let fb = PoseSample {
            tick: 0,
            pos: Vector3::ZERO,
            yaw: 0.0,
            crouched: false,
            dead: false,
        };
        let mid = rewind_pose_pure(&poses, 105, 120, fb);
        assert!((mid.pos.x - 5.0).abs() < 0.01);
        assert!((mid.yaw - 0.5).abs() < 0.01);

        let early = rewind_pose_pure(&poses, 102, 120, fb);
        assert!(early.crouched);

        // Hacker pide tick=10 cuando current_tick=130 -> tope en 130-24 = 106
        let clamped = rewind_pose_pure(&poses, 10, 130, fb);
        assert!((clamped.pos.x - 6.0).abs() < 0.05);
    }

    #[test]
    fn reload_math_respects_reserve() {
        let mut st = PeerAuthState::new(Vector3::ZERO, 0.0);
        let spec = WeaponSpec {
            cooldown: 0.09,
            clip_size: 30,
            reload_duration: 1.8,
            reload_empty_duration: 2.3,
            caliber: "5.56x45".to_string(),
            starting_reserve: 120,
            max_reserve: 210,
        };
        st.ammo_by_weapon.insert("core/m16_rifle".to_string(), 10);
        st.reserve_by_caliber.insert("5.56x45".to_string(), 12);
        let (clip, res) = finish_reload_inner(&mut st, "core/m16_rifle", &spec);
        assert_eq!(clip, 22);
        assert_eq!(res, 0);
    }
}
