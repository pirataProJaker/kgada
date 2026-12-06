# Plan Maestro — Motor de Armas en Rust + Servidor Autoritativo (`Play Sector X`)

Arquitectura diseñada para ejecutarse **paso a paso**: primero se construyó el **Motor de Armas** completo, realista y optimizado en `rust_core`, y a continuación se detallan la **red autoritativa**, el **servidor dedicado** y el **lanzador 100 % Rust**.

```mermaid
flowchart LR
    F1["Fase 1: Motor de Armas (Rust + Godot) [COMPLETADA]"] --> F2["Fase 2: Red Autoritativa y Snapshots (Rust)"]
    F2 --> F3["Fase 3: Server Headless + Lanzador 100% Rust"]
```

---

## Fase 1 — Motor de Armas y Balística Real (`rust_core` + Godot) *[Completada]*

Objetivo: reemplazar el hitscan instantáneo por balística física real, retroceso, dispersión y estadísticas únicas para las 12 armas, manteniendo **0 GC** y **1 solo Draw Call** para todas las trazadoras.

- **Paso 1.1 — Núcleo `BallisticsEngine` en `rust_core`**
  - `rust_core/src/ballistics.rs` con almacenamiento plano en `Vec<Projectile>` y eliminación `O(1)` (`swap_remove`).
  - Simulación por lote: velocidad inicial, gravedad, arrastre cuadrático del aire (`drag`), caída de daño por distancia/velocidad (*damage dropoff*) y penetración por dureza de material.
  - Solucionador determinista en Rust de **dispersión cónica** (`compute_spread_deg`), **retroceso con recuperación exponencial** (`sample_recoil_kick`, `step_recoil`), **resolución de zonas anatómicas / blindaje / *aim punch*** (`resolve_hit_damage`) y **daño por caída** (`compute_fall_damage`).
  - Actualización directa del `MultiMesh` de trazadoras desde Rust (`sync_tracer_multimesh`).
  - Pruebas unitarias nativas con `cargo test --lib` + compilación `cargo build --release`.

- **Paso 1.2 — Estadísticas Balísticas en `WeaponConfig` y las 12 Armas**
  - Ampliación de [weapon_config.gd](../content/weapon_config.gd) con parámetros reales: `muzzle_velocity`, `gravity_scale`, `drag_coeff`, `dropoff_start_m`, `dropoff_end_m`, `min_damage_ratio`, `headshot_multiplier`, `penetration_power`, `pellets`, `recoil_pitch_deg`, `recoil_yaw_deg`, `recoil_recovery_speed`, `hip_spread_deg`, `ads_spread_deg`, `move_spread_deg`, `ads_fov`, `select_fire`, `ammo_caliber`, `starting_reserve_mags`, `max_reserve_ammo`, `reload_empty_duration`, `movement_speed_mult`.
  - Calibración de los 12 `.tres` de `content/objects/` según su calibre real (`M14`, `SCAR`, `AK-47`, `M16`, `Honey Badger`, `MP5SD`, `UMP-9`, `MAC-10`, `Colt Python`, `MK23 SOCOM`, `M9`, `SIG P226`).

- **Paso 1.3 — `BallisticsManager` y Trazadoras (+0 Draw Calls extra por bala)**
  - [ballistics_manager.gd](../autoload/ballistics_manager.gd) conectado a `BallisticsEngine` y a un único `MultiMeshInstance3D` de trazadoras PSX.
  - En `_physics_process`: avanzar proyectiles en lote en Rust, ejecutar `intersect_ray` solo en los segmentos activos, refinar contra `PlayerHitboxes` (capa 8) y resolver penetración en lámina/madera.

- **Paso 1.4 — Integración en `Player`, `WeaponController` y `FirstPersonArms`**
  - **Apuntado (ADS)** con clic derecho: zoom suave de cámara (`ads_fov`), centrado táctico del arma y reducción de dispersión.
  - **Retroceso físico de cámara + *aim punch*** sumados limpiamente al control de ratón en [player.gd](../player/player.gd) con recuperación automática.
  - Disparo desde [weapon_controller.gd](../player/weapon_controller.gd) conectado a `BallisticsManager`.

- **Paso 1.5 — Verificación Automatizada y Visual**
  - Suites [test_ballistics_engine.gd](../tests/test_ballistics_engine.gd), [test_combat_normalization.gd](../tests/test_combat_normalization.gd) y [test_classic_weapons.gd](../tests/test_classic_weapons.gd).

---

## Fase 2 — Simulación Autoritativa y Red Optimizada (`rust_core`) *[Siguiente]*

Objetivo: pasar de RPCs de posición por nodo a una arquitectura **anti-cheat ("Never trust the client")** con mínimo ancho de banda.

- **Paso 2.1 — Validación de Armas y *Lag Compensation* en Rust**
  - El cliente envía solo intención de disparo (`weapon_id`, `origin`, `dir`, `client_tick`).
  - `rust_core` mantiene un historial circular ligero (`~0.5–1.0 s`) de hitboxes para retroceder al tick del disparo (con tope anti-abuso de ping) y validar cadencia, munición y línea de tiro real en el servidor.

- **Paso 2.2 — Snapshots Binarios y Relevancia Espacial**
  - Empaquetado binario en `rust_core` (`PackedByteArray`) con cuantización de posiciones/ángulos y filtro por distancia/zona: no se envían actualizaciones frecuentes de jugadores o IAs lejanas detrás de montañas.

- **Paso 2.3 — Predicción Local, Reconciliación e Interpolación**
  - El jugador local predice su movimiento para 0 lag; el servidor valida contra colisiones de `SectorForge` y corrige desvíos (*speedhack / noclip*).
  - Jugadores remotos e IAs (`mob_ai.rs` / `zombie_population.rs`) se interpolan suavemente en cliente a partir de snapshots de `20–30 Hz`.

---

## Fase 3 — Servidor Dedicado Headless + Lanzador 100 % Rust *[Al final]*

Objetivo: infraestructura lista para alojar partidas reales con bajo consumo de RAM/CPU.

- **Paso 3.1 — Modo Servidor Dedicado (`godot --headless --server`)**
  - Arranque sin ventana ni GPU construyendo el mapa `SectorForge` desde el mismo JSON/seed y ejecutando `rust_core` + `ENetMultiplayerPeer`.

- **Paso 3.2 — Lanzador / Master Server (Binario 100 % Rust puro)**
  - Servicio independiente en Rust (sin Godot) para registro/listado de salas, ping, autenticación básica, versiones y arranque/cierre de instancias `--headless --server` bajo demanda, consumido por el navegador de servidores ([multiplayer_menu.gd](../ui/multiplayer_menu.gd)).

- **Paso 3.3 — Pruebas Multi-Instancia Reales**
  - Validación con servidor dedicado + 2 clientes conectados: combate, sincronización de trazadoras, latencia simulada y bloqueo de intentos de trampa.
