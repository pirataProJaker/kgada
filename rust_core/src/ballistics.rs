use godot::classes::{MultiMesh, Node};
use godot::prelude::*;

/// Gravedad estándar (m/s^2) para simulación balística realista.
pub const BALLISTIC_GRAVITY: f32 = 9.81;
/// Duración (s) de convergencia visual de la trazadora desde el cañón (`Muzzle`)
/// hacia la trayectoria física real de cámara (como en Battlefield 3/4).
const TRACER_CONVERGE_TIME: f32 = 0.065;

/// Proyectil balístico compacto en memoria contigua (cero heap por bala).
#[derive(Clone, Copy, Debug)]
struct Projectile {
    id: u64,
    owner_peer_id: i32,
    pos: Vector3,
    prev_pos: Vector3,
    vel: Vector3,
    muzzle_offset: Vector3, // tracer_origin - origin al disparar
    base_damage: f32,
    muzzle_speed: f32,
    drag_coeff: f32,
    gravity_scale: f32,
    dropoff_start: f32,
    dropoff_end: f32,
    min_damage_ratio: f32,
    headshot_mult: f32,
    penetration_power: f32,
    traveled: f32,
    max_range: f32,
    age: f32,
    ttl: f32,
    alive: bool,
}

/// Motor de balística, dispersión, bloom y retroceso en Rust (`GDExtension`).
///
/// Escalable a cientos/miles de proyectiles simultáneos:
/// - Almacenamiento contiguo `Vec<Projectile>` con `swap_remove` O(1).
/// - Un solo cruce Rust <-> Godot por tick (`step_and_pack_segments`).
/// - Actualización directa del `MultiMesh` de trazadoras desde Rust (+0 draw calls por bala).
/// - Matemática determinista compartible entre cliente y servidor autoritativo (Fase 2).
#[derive(GodotClass)]
#[class(base=Node)]
pub struct BallisticsEngine {
    base: Base<Node>,
    projectiles: Vec<Projectile>,
    max_projectiles: usize,
    next_id: u64,
    rng_state: u64,
}

#[godot_api]
impl INode for BallisticsEngine {
    fn init(base: Base<Node>) -> Self {
        Self {
            base,
            projectiles: Vec::with_capacity(256),
            max_projectiles: 4096,
            next_id: 1,
            rng_state: 0x9E37_79B9_7F4A_7C15,
        }
    }
}

#[godot_api]
impl BallisticsEngine {
    /// Fija la semilla determinista (xorshift64*) para sincronizar cliente/servidor.
    #[func]
    pub fn set_seed(&mut self, seed: i64) {
        self.rng_state = (seed as u64) | 1;
    }

    /// Define el tope máximo de proyectiles simultáneos en memoria.
    #[func]
    pub fn set_max_projectiles(&mut self, limit: i32) {
        self.max_projectiles = limit.clamp(32, 65536) as usize;
    }

    /// Elimina todos los proyectiles activos (ej. al cambiar de mapa o reiniciar partida).
    #[func]
    pub fn clear(&mut self) {
        self.projectiles.clear();
    }

    /// Genera un proyectil físico aplicando dispersión cónica con sesgo al centro.
    /// - `origin`: origen exacto de mira (cámara); `tracer_origin`: nodo `Muzzle` del arma.
    /// - `ballistics`: `Vector4(muzzle_speed, drag_coeff, gravity_scale, spread_deg)`
    /// - `damage_cfg`: `Vector3(base_damage, headshot_mult, penetration_power)`
    /// - `dropoff`: `Vector4(dropoff_start_m, dropoff_end_m, min_damage_ratio, max_range_m)`
    /// Retorna el índice de ranura (`slot`).
    #[func]
    pub fn spawn_projectile(
        &mut self,
        owner_peer_id: i32,
        origin: Vector3,
        dir: Vector3,
        tracer_origin: Vector3,
        ballistics: Vector4,
        damage_cfg: Vector3,
        dropoff: Vector4,
    ) -> i32 {
        let muzzle_speed = ballistics.x;
        let drag_coeff = ballistics.y;
        let gravity_scale = ballistics.z;
        let spread_deg = ballistics.w;
        let base_damage = damage_cfg.x;
        let headshot_mult = damage_cfg.y;
        let penetration_power = damage_cfg.z;
        let dropoff_start = dropoff.x;
        let dropoff_end = dropoff.y;
        let min_damage_ratio = dropoff.z;
        let max_range = dropoff.w;
        if self.projectiles.len() >= self.max_projectiles {
            self.compact_dead();
            if self.projectiles.len() >= self.max_projectiles {
                // Reciclar el proyectil más viejo (índice 0) para mantener techo de RAM fijo
                self.projectiles.swap_remove(0);
            }
        }

        let forward = if dir.length_squared() > 1e-6 {
            dir.normalized()
        } else {
            Vector3::FORWARD
        };
        let shot_dir = apply_cone_spread(&mut self.rng_state, forward, spread_deg);
        let speed = muzzle_speed.max(10.0);
        let range = max_range.max(5.0);
        let ttl = (range / speed) * 2.8 + 0.6;
        let muzzle_offset = tracer_origin - origin;

        let id = self.next_id;
        self.next_id = self.next_id.wrapping_add(1).max(1);

        let proj = Projectile {
            id,
            owner_peer_id,
            pos: origin,
            prev_pos: origin,
            vel: shot_dir * speed,
            muzzle_offset: if muzzle_offset.length_squared() < 9.0 {
                muzzle_offset
            } else {
                Vector3::ZERO
            },
            base_damage: base_damage.max(0.0),
            muzzle_speed: speed,
            drag_coeff: drag_coeff.max(0.0),
            gravity_scale: gravity_scale.max(0.0),
            dropoff_start: dropoff_start.max(0.0),
            dropoff_end: dropoff_end.max(dropoff_start + 0.1),
            min_damage_ratio: min_damage_ratio.clamp(0.05, 1.0),
            headshot_mult: headshot_mult.max(1.0),
            penetration_power: penetration_power.max(0.0),
            traveled: 0.0,
            max_range: range,
            age: 0.0,
            ttl,
            alive: true,
        };

        self.projectiles.push(proj);
        (self.projectiles.len() - 1) as i32
    }

    /// Compacta proyectiles muertos del tick previo, integra gravedad + arrastre cuadrático
    /// en todos los activos y devuelve `[prev_0, pos_0, prev_1, pos_1, ...]` para raycasts en Godot.
    #[func]
    pub fn step_and_pack_segments(&mut self, delta: f32) -> PackedVector3Array {
        self.compact_dead();
        let dt = delta.clamp(0.0, 0.05);
        let mut out = PackedVector3Array::new();
        if dt <= 0.0 || self.projectiles.is_empty() {
            return out;
        }

        out.resize(self.projectiles.len() * 2);
        let slice = out.as_mut_slice();
        for (idx, p) in self.projectiles.iter_mut().enumerate() {
            step_projectile_once(p, dt);
            slice[idx * 2] = p.prev_pos;
            slice[idx * 2 + 1] = p.pos;
        }
        out
    }

    /// Avanza únicamente el proyectil en `slot` por `delta` segundos sin compactar ni adelantar
    /// el resto de proyectiles activos (usado por el servidor para *lag compensation* por disparo).
    /// Devuelve `[prev_pos, pos]` o un array vacío si el slot es inválido o está muerto.
    #[func]
    pub fn step_single_projectile(&mut self, slot: i32, delta: f32) -> PackedVector3Array {
        let mut out = PackedVector3Array::new();
        let dt = delta.clamp(0.0, 0.05);
        if dt <= 0.0 || slot < 0 {
            return out;
        }
        let Some(p) = self.projectiles.get_mut(slot as usize) else {
            return out;
        };
        if !p.alive {
            return out;
        }
        step_projectile_once(p, dt);
        out.push(p.prev_pos);
        out.push(p.pos);
        out
    }

    /// Número de ranuras actuales en el buffer (válidas durante el tick tras `step_and_pack_segments`).
    #[func]
    pub fn get_active_count(&self) -> i32 {
        self.projectiles.len() as i32
    }

    /// Número de proyectiles todavía vivos (excluye los impactados/expirados en este tick).
    #[func]
    pub fn get_alive_count(&self) -> i32 {
        self.projectiles.iter().filter(|p| p.alive).count() as i32
    }

    #[func]
    pub fn get_projectile_id(&self, slot: i32) -> i64 {
        self.projectiles
            .get(slot as usize)
            .map(|p| p.id as i64)
            .unwrap_or(0)
    }

    #[func]
    pub fn get_projectile_owner(&self, slot: i32) -> i32 {
        self.projectiles
            .get(slot as usize)
            .map(|p| p.owner_peer_id)
            .unwrap_or(0)
    }

    #[func]
    pub fn get_projectile_pos(&self, slot: i32) -> Vector3 {
        self.projectiles
            .get(slot as usize)
            .map(|p| p.pos)
            .unwrap_or(Vector3::ZERO)
    }

    #[func]
    pub fn get_projectile_vel(&self, slot: i32) -> Vector3 {
        self.projectiles
            .get(slot as usize)
            .map(|p| p.vel)
            .unwrap_or(Vector3::ZERO)
    }

    #[func]
    pub fn get_projectile_traveled(&self, slot: i32) -> f32 {
        self.projectiles
            .get(slot as usize)
            .map(|p| p.traveled)
            .unwrap_or(0.0)
    }

    #[func]
    pub fn get_projectile_headshot_mult(&self, slot: i32) -> f32 {
        self.projectiles
            .get(slot as usize)
            .map(|p| p.headshot_mult)
            .unwrap_or(1.5)
    }

    #[func]
    pub fn get_projectile_penetration(&self, slot: i32) -> f32 {
        self.projectiles
            .get(slot as usize)
            .map(|p| p.penetration_power)
            .unwrap_or(0.0)
    }

    /// Calcula el daño efectivo actual considerando caída por distancia y pérdida de velocidad.
    #[func]
    pub fn get_effective_damage(&self, slot: i32) -> f32 {
        let Some(p) = self.projectiles.get(slot as usize) else {
            return 0.0;
        };
        compute_effective_damage(
            p.base_damage,
            p.traveled,
            p.dropoff_start,
            p.dropoff_end,
            p.min_damage_ratio,
            p.vel.length(),
            p.muzzle_speed,
        )
    }

    /// Procesa un impacto del proyectil `slot`.
    /// Si `penetration_power > material_hardness + 0.05` (y `material_hardness >= 0`),
    /// atraviesa perdiendo energía/daño y devuelve `true` (sigue vivo).
    /// De lo contrario marca la bala como muerta y devuelve `false`.
    #[func]
    pub fn consume_impact(
        &mut self,
        slot: i32,
        hit_pos: Vector3,
        _hit_normal: Vector3,
        material_hardness: f32,
    ) -> bool {
        let Some(p) = self.projectiles.get_mut(slot as usize) else {
            return false;
        };
        resolve_penetration(p, hit_pos, material_hardness)
    }

    /// Actualiza directamente el `MultiMesh` de trazadoras desde Rust (1 llamada, +0 DC por bala).
    /// Devuelve cuántas trazadoras quedaron visibles.
    #[func]
    pub fn sync_tracer_multimesh(&self, mut multimesh: Gd<MultiMesh>) -> i32 {
        let alive_count = self.projectiles.iter().filter(|p| p.alive).count() as i32;
        if multimesh.get_instance_count() < alive_count {
            let next_cap = (alive_count as usize).next_power_of_two().max(64) as i32;
            multimesh.set_instance_count(next_cap);
        }
        multimesh.set_visible_instance_count(alive_count);

        let mut vis_idx: i32 = 0;
        for p in &self.projectiles {
            if !p.alive {
                continue;
            }
            let speed = p.vel.length();
            let dir = if speed > 0.1 {
                p.vel / speed
            } else {
                Vector3::FORWARD
            };
            let up_ref = if dir.y.abs() < 0.96 {
                Vector3::UP
            } else {
                Vector3::RIGHT
            };
            let right = up_ref.cross(dir).normalized();
            let up = dir.cross(right).normalized();

            // Convergencia suave desde el cañón (`Muzzle`) hacia la trayectoria física real
            let offset_w = (1.0 - (p.age / TRACER_CONVERGE_TIME)).clamp(0.0, 1.0);
            let visual_head = p.pos + p.muzzle_offset * (offset_w * offset_w);

            // Largo de estela proporcional a la velocidad (acotado al recorrido real al salir del cañón)
            let desired_len = (speed * 0.016).clamp(0.55, 3.6);
            let tracer_len = desired_len.min(p.traveled.max(0.35));
            let basis = Basis::from_cols(right, up, dir * tracer_len);
            let center = visual_head - dir * (tracer_len * 0.5);
            multimesh.set_instance_transform(vis_idx, Transform3D::new(basis, center));
            vis_idx += 1;
        }
        vis_idx
    }

    /// Genera una patada de retroceso determinista `Vector2(pitch_deg, yaw_deg)`.
    #[func]
    pub fn sample_recoil_kick(
        &mut self,
        recoil_pitch_deg: f32,
        recoil_yaw_deg: f32,
        is_ads: bool,
    ) -> Vector2 {
        sample_recoil_kick_pure(&mut self.rng_state, recoil_pitch_deg, recoil_yaw_deg, is_ads)
    }

    /// Recupera suavemente el retroceso acumulado con decaimiento exponencial independiente del FPS.
    #[func]
    pub fn step_recoil(&self, current_recoil: Vector2, recovery_speed: f32, delta: f32) -> Vector2 {
        step_recoil_pure(current_recoil, recovery_speed, delta)
    }

    /// Calcula la dispersión angular total (grados) combinando postura, movimiento y bloom por ráfaga.
    #[func]
    pub fn compute_spread_deg(
        &self,
        hip_spread_deg: f32,
        ads_spread_deg: f32,
        move_spread_deg: f32,
        is_ads: bool,
        move_ratio: f32,
        bloom_deg: f32,
    ) -> f32 {
        compute_spread_deg_pure(
            hip_spread_deg,
            ads_spread_deg,
            move_spread_deg,
            is_ads,
            move_ratio,
            bloom_deg,
        )
    }

    /// Reduce progresivamente el bloom acumulado tras dejar de disparar.
    #[func]
    pub fn step_bloom(&self, current_bloom_deg: f32, decay_per_sec: f32, delta: f32) -> f32 {
        (current_bloom_deg - decay_per_sec.max(0.1) * delta.max(0.0)).max(0.0)
    }

    /// Evalúa una curva balística completa (útil para pruebas, calibración de miras e IA futura).
    #[func]
    pub fn eval_ballistic_curve(
        &self,
        origin: Vector3,
        dir: Vector3,
        muzzle_speed: f32,
        drag_coeff: f32,
        gravity_scale: f32,
        max_time: f32,
        step_dt: f32,
    ) -> PackedVector3Array {
        let dt = step_dt.clamp(0.002, 0.1);
        let steps = ((max_time.clamp(dt, 10.0) / dt).ceil() as usize).min(2000);
        let forward = if dir.length_squared() > 1e-6 {
            dir.normalized()
        } else {
            Vector3::FORWARD
        };
        let mut p = Projectile {
            id: 0,
            owner_peer_id: 0,
            pos: origin,
            prev_pos: origin,
            vel: forward * muzzle_speed.max(10.0),
            muzzle_offset: Vector3::ZERO,
            base_damage: 1.0,
            muzzle_speed: muzzle_speed.max(10.0),
            drag_coeff: drag_coeff.max(0.0),
            gravity_scale: gravity_scale.max(0.0),
            dropoff_start: 10.0,
            dropoff_end: 100.0,
            min_damage_ratio: 0.5,
            headshot_mult: 1.0,
            penetration_power: 0.0,
            traveled: 0.0,
            max_range: 1e6,
            age: 0.0,
            ttl: 1e6,
            alive: true,
        };
        let mut pts = PackedVector3Array::new();
        pts.resize(steps + 1);
        let s = pts.as_mut_slice();
        s[0] = origin;
        for i in 1..=steps {
            step_projectile_once(&mut p, dt);
            s[i] = p.pos;
        }
        pts
    }

    /// Devuelve el multiplicador anatómico para una zona de impacto:
    /// `0=HEAD, 1=CHEST, 2=STOMACH, 3=ARM, 4=LEG`.
    #[func]
    pub fn get_zone_multiplier(&self, zone: i32, headshot_mult: f32) -> f32 {
        zone_multiplier_pure(zone, headshot_mult)
    }

    /// Resuelve daño real en Rust combinando zona anatómica, penetración del calibre,
    /// chaleco (`vest_armor`) y casco (`helmet_armor`).
    /// Retorna `Vector4(hp_damage, vest_damage, helmet_damage, aim_punch_deg)`.
    #[func]
    pub fn resolve_hit_damage(
        &self,
        raw_damage: f32,
        zone: i32,
        headshot_mult: f32,
        penetration: f32,
        vest_armor: f32,
        helmet_armor: f32,
    ) -> Vector4 {
        resolve_hit_damage_pure(
            raw_damage,
            zone,
            headshot_mult,
            penetration,
            vest_armor,
            helmet_armor,
        )
    }

    /// Calcula daño por caída a partir de la velocidad vertical de impacto (m/s, positiva).
    /// Seguro hasta 12.5 m/s (~4 m); letal (>= 100) a partir de ~26.5 m/s (~18 m).
    #[func]
    pub fn compute_fall_damage(&self, impact_speed_mps: f32) -> f32 {
        compute_fall_damage_pure(impact_speed_mps)
    }
}

impl BallisticsEngine {
    fn compact_dead(&mut self) {
        let mut i = 0;
        while i < self.projectiles.len() {
            if !self.projectiles[i].alive {
                self.projectiles.swap_remove(i);
            } else {
                i += 1;
            }
        }
    }
}

#[inline]
fn next_u64(state: &mut u64) -> u64 {
    let mut x = *state;
    x ^= x >> 12;
    x ^= x << 25;
    x ^= x >> 27;
    *state = x;
    x.wrapping_mul(0x2545_F491_4F6C_DD1D)
}

#[inline]
fn next_f32(state: &mut u64) -> f32 {
    ((next_u64(state) >> 40) as f32) / ((1u64 << 24) as f32)
}

fn apply_cone_spread(rng_state: &mut u64, forward: Vector3, spread_deg: f32) -> Vector3 {
    if spread_deg <= 0.001 {
        return forward;
    }
    let max_rad = spread_deg.to_radians();
    // Distribución triangular (sesgo natural hacia el centro del retículo)
    let r = 0.5 * (next_f32(rng_state) + next_f32(rng_state)) * max_rad;
    let theta = next_f32(rng_state) * std::f32::consts::TAU;

    let up_ref = if forward.y.abs() < 0.96 {
        Vector3::UP
    } else {
        Vector3::RIGHT
    };
    let right = up_ref.cross(forward).normalized();
    let up = forward.cross(right).normalized();

    let offset = right * (r.sin() * theta.cos()) + up * (r.sin() * theta.sin());
    (forward * r.cos() + offset).normalized()
}

#[inline]
fn step_projectile_once(p: &mut Projectile, dt: f32) {
    p.prev_pos = p.pos;
    p.age += dt;

    let speed = p.vel.length();
    let drag_acc = if speed > 0.01 && p.drag_coeff > 0.0 {
        -p.vel * (p.drag_coeff * speed)
    } else {
        Vector3::ZERO
    };
    let grav_acc = Vector3::new(0.0, -BALLISTIC_GRAVITY * p.gravity_scale, 0.0);

    // Integración semi-implícita (estable, rápida y conserva curvatura parabólica real)
    p.vel += (drag_acc + grav_acc) * dt;
    let step_vec = p.vel * dt;
    p.pos += step_vec;
    p.traveled += step_vec.length();

    if p.age >= p.ttl || p.traveled >= p.max_range {
        p.alive = false;
    }
}

#[inline]
fn compute_effective_damage(
    base_damage: f32,
    traveled: f32,
    dropoff_start: f32,
    dropoff_end: f32,
    min_damage_ratio: f32,
    cur_speed: f32,
    muzzle_speed: f32,
) -> f32 {
    let t = if traveled <= dropoff_start {
        0.0
    } else if traveled >= dropoff_end {
        1.0
    } else {
        (traveled - dropoff_start) / (dropoff_end - dropoff_start).max(0.1)
    };
    let dist_factor = 1.0 - t * (1.0 - min_damage_ratio);
    let vel_ratio = (cur_speed / muzzle_speed.max(1.0)).clamp(0.45, 1.0);
    base_damage * dist_factor * (0.40 + 0.60 * vel_ratio)
}

fn resolve_penetration(p: &mut Projectile, hit_pos: Vector3, material_hardness: f32) -> bool {
    if !p.alive {
        return false;
    }
    if material_hardness >= 0.0 && p.penetration_power > material_hardness + 0.05 {
        let remaining_ratio =
            ((p.penetration_power - material_hardness) / p.penetration_power.max(0.01))
                .clamp(0.22, 0.85);
        p.penetration_power = (p.penetration_power - material_hardness - 0.14).max(0.0);
        p.base_damage *= remaining_ratio;
        p.vel *= 0.52 + 0.36 * remaining_ratio;
        let dir = if p.vel.length_squared() > 1e-4 {
            p.vel.normalized()
        } else {
            Vector3::FORWARD
        };
        p.pos = hit_pos + dir * 0.22;
        p.prev_pos = p.pos;
        return true;
    }
    p.alive = false;
    false
}

#[inline]
fn sample_recoil_kick_pure(
    rng_state: &mut u64,
    recoil_pitch_deg: f32,
    recoil_yaw_deg: f32,
    is_ads: bool,
) -> Vector2 {
    let ads_scale = if is_ads { 0.72 } else { 1.0 };
    let pitch_jit = 0.86 + next_f32(rng_state) * 0.28;
    let yaw_jit = (next_f32(rng_state) * 2.0 - 1.0) * recoil_yaw_deg;
    Vector2::new(recoil_pitch_deg * pitch_jit * ads_scale, yaw_jit * ads_scale)
}

#[inline]
fn step_recoil_pure(current_recoil: Vector2, recovery_speed: f32, delta: f32) -> Vector2 {
    let factor = (-recovery_speed.max(1.0) * delta.max(0.0)).exp();
    let next = current_recoil * factor;
    if next.length_squared() < 1e-6 {
        Vector2::ZERO
    } else {
        next
    }
}

#[inline]
fn compute_spread_deg_pure(
    hip_spread_deg: f32,
    ads_spread_deg: f32,
    move_spread_deg: f32,
    is_ads: bool,
    move_ratio: f32,
    bloom_deg: f32,
) -> f32 {
    let base = if is_ads { ads_spread_deg } else { hip_spread_deg };
    let move_pen = move_spread_deg * move_ratio.clamp(0.0, 1.5) * (if is_ads { 0.40 } else { 1.0 });
    let bloom_pen = bloom_deg.max(0.0) * (if is_ads { 0.55 } else { 1.0 });
    (base + move_pen + bloom_pen).max(0.02)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn make_test_proj(speed: f32, drag: f32, pen: f32) -> Projectile {
        Projectile {
            id: 1,
            owner_peer_id: 1,
            pos: Vector3::ZERO,
            prev_pos: Vector3::ZERO,
            vel: Vector3::new(0.0, 0.0, -speed),
            muzzle_offset: Vector3::ZERO,
            base_damage: 40.0,
            muzzle_speed: speed,
            drag_coeff: drag,
            gravity_scale: 1.0,
            dropoff_start: 30.0,
            dropoff_end: 120.0,
            min_damage_ratio: 0.5,
            headshot_mult: 2.0,
            penetration_power: pen,
            traveled: 0.0,
            max_range: 600.0,
            age: 0.0,
            ttl: 4.0,
            alive: true,
        }
    }

    #[test]
    fn gravity_and_drag_curve_matches_physics() {
        // Sin drag: tras 1.0s con dt=0.01s, caída ~ 0.5 * g * t^2 = 4.905 m
        let mut p_vac = make_test_proj(500.0, 0.0, 0.5);
        let mut p_air = make_test_proj(500.0, 0.0008, 0.5);
        for _ in 0..100 {
            step_projectile_once(&mut p_vac, 0.01);
            step_projectile_once(&mut p_air, 0.01);
        }
        assert!((p_vac.pos.y + 4.95).abs() < 0.15, "caida esperada ~-4.95m, actual {}", p_vac.pos.y);
        assert!(p_air.vel.length() < p_vac.vel.length(), "drag debe frenar la bala");
        assert!(p_air.traveled < p_vac.traveled, "drag debe acortar distancia recorrida");
    }

    #[test]
    fn damage_dropoff_scales_with_distance_and_speed() {
        let close = compute_effective_damage(40.0, 15.0, 30.0, 120.0, 0.5, 800.0, 800.0);
        let mid = compute_effective_damage(40.0, 75.0, 30.0, 120.0, 0.5, 700.0, 800.0);
        let far = compute_effective_damage(40.0, 140.0, 30.0, 120.0, 0.5, 520.0, 800.0);
        assert!((close - 40.0).abs() < 0.01);
        assert!(mid < close && mid > far);
        assert!(far < 20.0 && far > 12.0);
    }

    #[test]
    fn penetration_pierces_wood_and_stops_on_concrete() {
        let mut rifle_round = make_test_proj(800.0, 0.0003, 0.72);
        let hit_pos = Vector3::new(0.0, 1.5, -20.0);
        // Madera ligera (dureza 0.25) -> atraviesa perdiendo energía/daño
        assert!(resolve_penetration(&mut rifle_round, hit_pos, 0.25));
        assert!(rifle_round.alive);
        assert!(rifle_round.base_damage < 40.0);
        assert!(rifle_round.vel.length() < 800.0);
        // Concreto armado (dureza 0.90) -> se detiene
        assert!(!resolve_penetration(&mut rifle_round, Vector3::new(0.0, 1.5, -30.0), 0.90));
        assert!(!rifle_round.alive);
    }

    #[test]
    fn cone_spread_is_deterministic_and_bounded() {
        let mut s1 = 12345u64;
        let mut s2 = 12345u64;
        let max_deg = 3.0f32;
        for _ in 0..200 {
            let d1 = apply_cone_spread(&mut s1, Vector3::FORWARD, max_deg);
            let d2 = apply_cone_spread(&mut s2, Vector3::FORWARD, max_deg);
            assert_eq!(d1, d2);
            let ang_deg = d1.dot(Vector3::FORWARD).clamp(-1.0, 1.0).acos().to_degrees();
            assert!(ang_deg <= max_deg + 0.02, "spread excedio cono: {ang_deg} > {max_deg}");
        }
    }

    #[test]
    fn recoil_and_spread_ads_reduction() {
        let mut rng = 777u64;
        let kick_hip = sample_recoil_kick_pure(&mut rng, 2.0, 0.8, false);
        let mut rng2 = 777u64;
        let kick_ads = sample_recoil_kick_pure(&mut rng2, 2.0, 0.8, true);
        assert!(kick_ads.x < kick_hip.x);
        let recovered = step_recoil_pure(kick_hip, 10.0, 0.2);
        assert!(recovered.x < kick_hip.x * 0.25);

        let sp_hip = compute_spread_deg_pure(2.4, 0.3, 1.5, false, 1.0, 0.8);
        let sp_ads = compute_spread_deg_pure(2.4, 0.3, 1.5, true, 1.0, 0.8);
        assert!(sp_ads < sp_hip * 0.45);
    }

    #[test]
    fn hit_zones_and_armor_scale_with_penetration() {
        // Sin armadura: HEAD > CHEST > STOMACH > ARM > LEG
        let head = resolve_hit_damage_pure(34.0, 0, 2.0, 0.72, 0.0, 0.0);
        let chest = resolve_hit_damage_pure(34.0, 1, 2.0, 0.72, 0.0, 0.0);
        let stomach = resolve_hit_damage_pure(34.0, 2, 2.0, 0.72, 0.0, 0.0);
        let arm = resolve_hit_damage_pure(34.0, 3, 2.0, 0.72, 100.0, 0.0);
        let leg = resolve_hit_damage_pure(34.0, 4, 2.0, 0.72, 100.0, 0.0);
        assert!(head.x > chest.x && chest.x > stomach.x && stomach.x > arm.x && arm.x > leg.x);
        // Chaleco NO cubre brazos ni piernas
        assert_eq!(arm.y, 0.0);
        assert_eq!(leg.y, 0.0);

        // Con chaleco en pecho: rifle (pen=0.85) mete más daño a HP que 9mm (pen=0.22)
        let smg_vs_vest = resolve_hit_damage_pure(30.0, 1, 2.0, 0.22, 100.0, 0.0);
        let rifle_vs_vest = resolve_hit_damage_pure(30.0, 1, 2.0, 0.85, 100.0, 0.0);
        assert!(rifle_vs_vest.x > smg_vs_vest.x);
        assert!(smg_vs_vest.y > rifle_vs_vest.y);

        // Casco absorbe parte del headshot y se rompe si no alcanza
        let hs_helmet = resolve_hit_damage_pure(46.0, 0, 2.3, 0.85, 100.0, 15.0);
        assert!((hs_helmet.z - 15.0).abs() < 0.01);
        assert!(hs_helmet.x > 80.0);
        assert_eq!(hs_helmet.y, 0.0);
    }

    #[test]
    fn fall_damage_curve_is_safe_low_and_lethal_high() {
        assert_eq!(compute_fall_damage_pure(0.0), 0.0);
        assert_eq!(compute_fall_damage_pure(12.0), 0.0);
        let mid = compute_fall_damage_pure(18.0);
        assert!(mid > 10.0 && mid < 50.0, "caida media esperada 10..50, actual {mid}");
        assert!(compute_fall_damage_pure(27.0) >= 100.0);
    }
}

pub const ZONE_HEAD: i32 = 0;
pub const ZONE_CHEST: i32 = 1;
pub const ZONE_STOMACH: i32 = 2;
pub const ZONE_ARM: i32 = 3;
pub const ZONE_LEG: i32 = 4;

#[inline]
fn zone_multiplier_pure(zone: i32, headshot_mult: f32) -> f32 {
    match zone {
        ZONE_HEAD => headshot_mult.max(1.0),
        ZONE_CHEST => 1.05,
        ZONE_STOMACH => 0.95,
        ZONE_ARM => 0.72,
        ZONE_LEG => 0.68,
        _ => 1.0,
    }
}

fn resolve_hit_damage_pure(
    raw_damage: f32,
    zone: i32,
    headshot_mult: f32,
    penetration: f32,
    vest_armor: f32,
    helmet_armor: f32,
) -> Vector4 {
    let base = raw_damage.max(0.0);
    if base <= 0.0 {
        return Vector4::ZERO;
    }
    let scaled = base * zone_multiplier_pure(zone, headshot_mult);
    let pen = penetration.clamp(0.0, 1.0);

    let mut hp_dmg = scaled;
    let mut vest_dmg = 0.0f32;
    let mut helmet_dmg = 0.0f32;

    match zone {
        ZONE_HEAD if helmet_armor > 0.0 => {
            // Casco balístico: frena 52% de calibres bajos, 24% de rifles pesados
            let absorb_ratio = 0.52 - pen * 0.28;
            let wanted = scaled * absorb_ratio;
            helmet_dmg = wanted.min(helmet_armor);
            hp_dmg = (scaled - helmet_dmg).max(0.0);
        }
        ZONE_CHEST | ZONE_STOMACH if vest_armor > 0.0 => {
            // Chaleco balístico: frena ~68% de 9mm/.45, ~28% de 7.62 NATO
            let max_abs = if zone == ZONE_CHEST { 0.68 } else { 0.64 };
            let min_abs = if zone == ZONE_CHEST { 0.28 } else { 0.26 };
            let absorb_ratio = max_abs - pen * (max_abs - min_abs);
            let wanted = scaled * absorb_ratio;
            vest_dmg = wanted.min(vest_armor);
            hp_dmg = (scaled - vest_dmg).max(0.0);
        }
        _ => {}
    }

    // Estremecimiento de mira (aim punch en grados) proporcional al golpe
    let punch_base = match zone {
        ZONE_HEAD => 2.2 + hp_dmg * 0.055,
        ZONE_ARM => 1.1 + hp_dmg * 0.048,
        ZONE_CHEST | ZONE_STOMACH => 0.55 + hp_dmg * 0.036 + vest_dmg * 0.012,
        ZONE_LEG => 0.45 + hp_dmg * 0.030,
        _ => 0.5 + hp_dmg * 0.03,
    };
    let aim_punch = punch_base.clamp(0.0, 6.5);

    Vector4::new(hp_dmg, vest_dmg, helmet_dmg, aim_punch)
}

#[inline]
fn compute_fall_damage_pure(impact_speed_mps: f32) -> f32 {
    const SAFE_SPEED: f32 = 12.5;
    const LETHAL_SPEED: f32 = 26.5;
    if impact_speed_mps <= SAFE_SPEED {
        return 0.0;
    }
    let norm = (impact_speed_mps - SAFE_SPEED) / (LETHAL_SPEED - SAFE_SPEED);
    (norm.powf(1.65) * 100.0).min(250.0)
}
