"""
Reconstrucción fiel (v4) de la Paloma PSX (assets/fauna/pigeon/psx_pigeon.glb + psx_pigeon_albedo.png)
para el Motor de Fauna VAT (FaunaEngine), calibrada píxel a píxel contra las 5 vistas de referencia:

- Atlas 64x64 pixel-art PSX dedicado (sin costuras ni sangrado de cuadrantes) cuya paleta exacta
  se calibra directamente contra la referencia:
    * Esquina 4x2 (u<0.032, v<0.032): ojo plano 2D negro + párpado gris-azulado para parpadeo GPU.
    * Isla continua Cabeza -> Cuello verde esmeralda -> Cuello morado -> Pecho gris paloma -> Panza
      sombreada: 0 rayas falsas, 0 cuadros planos en la nuca, transición orgánica pixelada PSX.
    * Isla 31x30 de Alas y Lomo: grano moteado gris paloma 2D (píxeles cuadrados 1:1, sin bandas
      estiradas), DOS barras negras gruesas y nítidas inclinadas exactamente `/` en perfil/3/4 y
      formando doble arco/chevron en espalda y vista superior, seguidas de puntas primarias oscuras.
    * Isla pura de Patas rojo-coral (cero píxeles grises cerca) + Cola gris carbón + Cera blanca/pico.
- Silueta fiel a las 5 vistas (relación largo/alto ~1.66): pecho redondo y orgulloso hacia adelante,
  lomo en diagonal continua hasta puntas de alas separadas en `<` sobre la cola oscura inclinada,
  alas plegadas redondeadas hacia adentro en vista trasera (sin falda cuadrada), muslos recogidos
  y patas cortas (~3.8 cm) rojo-coral con dedos firmes.
- 9 animaciones en NLA tracks a 24 FPS:
  idle, walk (con cabeceo típico de paloma), run, eat, coo, hurt, death, fly y glide.
"""

import math
import os
import bpy
import bmesh
import numpy as np
from mathutils import Vector, Euler

PROJECT_DIR = r"C:\Users\Eduardo Contreras\Documents\play-sector-x"
OUT_DIR = os.path.join(PROJECT_DIR, "assets", "fauna", "pigeon")
OUT_PNG = os.path.join(OUT_DIR, "psx_pigeon_albedo.png")
OUT_GLB = os.path.join(OUT_DIR, "psx_pigeon.glb")

os.makedirs(OUT_DIR, exist_ok=True)


def build_psx_pigeon_atlas(out_png: str) -> str:
    """
    Genera el atlas 64x64 pixel-art PSX dedicado de la paloma con la paleta exacta muestreada
    de la referencia (grano moteado de plumas, AO horneado estilo PSX y cero sangrado entre islas).
    """
    rng = np.random.default_rng(20260409)
    size = 64
    img = np.zeros((size, size, 4), dtype=np.float32)
    img[:, :, 3] = 1.0

    # Paleta calibrada exactamente contra los swatches de la referencia (sRGB [0..1])
    HEAD_BASE   = np.array([0.365, 0.358, 0.418], dtype=np.float32)
    NECK_GREEN  = np.array([0.195, 0.310, 0.298], dtype=np.float32)
    NECK_PURPLE = np.array([0.315, 0.215, 0.342], dtype=np.float32)
    CHEST_LIGHT = np.array([0.430, 0.418, 0.468], dtype=np.float32)
    BELLY_DARK  = np.array([0.265, 0.256, 0.310], dtype=np.float32)

    WING_LIGHT  = np.array([0.505, 0.482, 0.515], dtype=np.float32)
    WING_MID    = np.array([0.425, 0.405, 0.442], dtype=np.float32)
    WING_BAR    = np.array([0.105, 0.100, 0.132], dtype=np.float32)
    WING_TIP    = np.array([0.165, 0.158, 0.198], dtype=np.float32)

    TAIL_BASE   = np.array([0.285, 0.275, 0.325], dtype=np.float32)
    TAIL_DARK   = np.array([0.138, 0.132, 0.170], dtype=np.float32)

    CERE_WHITE  = np.array([0.675, 0.650, 0.665], dtype=np.float32)
    BEAK_DARK   = np.array([0.180, 0.172, 0.210], dtype=np.float32)

    LEG_RED     = np.array([0.505, 0.272, 0.288], dtype=np.float32)
    LEG_DARK    = np.array([0.340, 0.182, 0.198], dtype=np.float32)

    # Fondo base neutro gris medio para evitar halos negros en cualquier borde
    img[:, :, :3] = HEAD_BASE

    # Ruido PSX de 2 frecuencias (píxel fino + pincelada 2x2 de pluma)
    n_fine = rng.uniform(-1.0, 1.0, (size, size)).astype(np.float32)
    n_coarse_small = rng.uniform(-1.0, 1.0, (size // 2, size // 2)).astype(np.float32)
    n_coarse = np.repeat(np.repeat(n_coarse_small, 2, axis=0), 2, axis=1)
    mottle = n_fine * 0.55 + n_coarse * 0.45

    def lerp(a, b, t: float):
        tc = max(0.0, min(1.0, t))
        return a * (1.0 - tc) + b * tc

    # -----------------------------------------------------------------
    # 1) ISLA CONTINUA: CABEZA -> CUELLO IRIDISCENTE -> PECHO -> PANZA
    #    r = 2..31, c = 0..31 (c=16 es línea frontal pecho/garganta; c=0/31 es nuca dorsal)
    # -----------------------------------------------------------------
    for r in range(2, 32):
        for c in range(0, 32):
            # frontness: 1.0 en el centro frontal/costados (c=8..24), menor en la nuca dorsal (c=0..4, 28..31)
            dist_front = abs(c - 15.5) / 15.5  # 0 en frente, 1 en nuca trasera
            frontness = max(0.0, min(1.0, 1.25 - 0.85 * dist_front))
            jit = float(mottle[r, c])

            if r < 8:
                # Cabeza gris-azulada con leve brillo en coronilla (r=3..5) y sombra suave en mejilla
                shade = 1.05 - 0.025 * (r - 3) + 0.07 * jit
                col = HEAD_BASE * shade
            elif r < 12:
                # Collar superior moteado: verde esmeralda iridiscente mezclado orgánicamente
                # con plumas gris pizarra (sin parecer una franja pintada recta!)
                feather_edge = 1.15 * float(n_coarse[r, c]) + 0.55 * float(n_fine[r, c])
                t_in = max(0.0, min(1.0, (r - 7.4 + feather_edge) / 2.2))
                # Más brillo iridiscente en los costados del cuello, más gris en la nuca trasera
                side_sheen = 0.72 + 0.36 * math.sin(dist_front * math.pi)
                dapple = 0.55 + 0.45 * max(0.0, min(1.0, 0.55 + 0.75 * float(mottle[r, c])))
                g_col = NECK_GREEN * (side_sheen + 0.14 * jit)
                mix_w = t_in * dapple * (0.28 + 0.68 * frontness)
                col = lerp(HEAD_BASE * (0.94 + 0.08 * jit), g_col, mix_w)
            elif r < 17:
                # Collar inferior / babero: morado ciruela moteado con borde emplumado irregular
                # que se funde de forma natural con el pecho gris paloma (sin línea recta de suéter!)
                feather_edge = 1.35 * float(n_coarse[r, c]) + 0.65 * float(n_fine[r, c])
                purple_end = 13.4 + 2.6 * frontness + feather_edge
                if r < purple_end:
                    t_gp = max(0.0, min(1.0, (r - 11.0 + 0.8 * float(n_coarse[r, c])) / 2.4))
                    dapple = 0.50 + 0.50 * max(0.0, min(1.0, 0.55 + 0.70 * float(mottle[r, c])))
                    p_col = NECK_PURPLE * (0.92 + 0.16 * jit)
                    g_col = NECK_GREEN * (0.90 + 0.12 * jit)
                    base_irid = lerp(g_col, p_col, t_gp)
                    gray_base = lerp(HEAD_BASE, CHEST_LIGHT, t_gp * 0.65) * (0.94 + 0.08 * jit)
                    col = lerp(gray_base, base_irid, dapple * (0.25 + 0.70 * frontness))
                else:
                    t_ch = max(0.0, min(1.0, (r - purple_end) / 2.2))
                    col = lerp(NECK_PURPLE * 0.84, CHEST_LIGHT * (0.96 + 0.09 * jit), t_ch)
            elif r < 25:
                # Pecho redondo amplio gris paloma con textura moteada de plumas 2D
                t_v = (r - 17.0) / 8.0
                col = lerp(CHEST_LIGHT, BELLY_DARK * 1.18, t_v * 0.60)
                col = col * (0.93 + 0.09 * frontness + 0.09 * jit)
            else:
                # Panza inferior y muslos recogidos con AO PSX sombreado
                t_v = (r - 25.0) / 6.0
                col = lerp(BELLY_DARK * 1.10, BELLY_DARK * 0.78, t_v)
                col = col * (0.95 + 0.09 * jit)

            img[r, c, :3] = np.clip(col, 0.0, 1.0)

    # -----------------------------------------------------------------
    # 2) ISLA DE ALAS Y LOMO (31x30 px): r = 2..31, c = 33..63
    #    c=33..46: gris paloma moteado claro (hombro/coberteras)
    #    c=47..50: BARRA NEGRA #1 (4 px gruesa y nítida)
    #    c=51..53: franja gris claro entre barras (3 px)
    #    c=54..57: BARRA NEGRA #2 (4 px gruesa y nítida)
    #    c=58..59: borde gris estrecho (2 px)
    #    c=60..63: puntas primarias gris carbón oscuro (4 px)
    #    r=2..31 : eje vertical (r=3 lomo/borde superior claro -> r=30 borde inferior sombreado)
    # -----------------------------------------------------------------
    for r in range(2, 32):
        # Sombreado suave vertical tipo AO PSX + pincelada de plumas en diagonal
        t_h = (r - 3.0) / 27.0  # 0 arriba (lomo), 1 abajo (borde ventral del ala)
        for c in range(33, 64):
            # Pincelada diagonal orgánica de plumas (sin bandas uniformes)
            feather_stroke = 0.04 * math.sin((c * 0.9 - r * 0.65)) + 0.085 * float(mottle[r, c])
            # Bordes nítidos y limpios en las 2 barras negras (sin dientes de sierra)
            cf = float(c)

            # Gris base del ala con ligero degradado de luz superior -> sombra ventral
            base_gray = lerp(WING_LIGHT, WING_MID * 0.86, max(0.0, min(1.0, t_h * 0.88)))
            base_gray = base_gray * (1.0 + feather_stroke)

            if cf < 45.0:
                # Hombro y coberteras gris paloma (ligeramente más oscuro justo en el borde delantero c=33..34)
                front_ao = 0.92 if c <= 34 else 1.0
                col = base_gray * front_ao
            elif cf < 49.0:
                # BARRA NEGRA #1 (4 px gruesa, carbón profundo con micro-textura PSX)
                col = WING_BAR * (0.94 + 0.16 * float(mottle[r, c]))
            elif cf < 52.0:
                # Franja gris paloma limpia entre las dos barras (3 px)
                col = base_gray * (0.98 + 0.04 * float(n_fine[r, c]))
            elif cf < 56.0:
                # BARRA NEGRA #2 (4 px paralela, gruesa y nítida)
                col = WING_BAR * (0.94 + 0.16 * float(mottle[r, c]))
            elif cf < 58.0:
                # Filo gris claro estrecho antes de las primarias oscuras (2 px)
                col = base_gray * 0.85
            else:
                # Puntas primarias gris carbón oscuro (rematan el ala sobre la cola)
                t_tip = max(0.0, min(1.0, (cf - 58.0) / 5.0))
                col = lerp(WING_TIP * 1.10, WING_BAR * 1.06, t_tip) * (0.96 + 0.12 * float(mottle[r, c]))

            img[r, c, :3] = np.clip(col, 0.0, 1.0)

    # -----------------------------------------------------------------
    # 3) ISLA DE COLA OSCURA (r = 34..62, c = 1..29)
    #    Plumas rectrices con rayado longitudinal sutil y banda terminal carbón
    # -----------------------------------------------------------------
    for r in range(33, 64):
        t_len = max(0.0, min(1.0, (r - 34.0) / 27.0))  # 0 base de cola -> 1 punta oscura
        for c in range(0, 31):
            shaft = 0.045 * math.sin(c * 1.65) + 0.075 * float(mottle[r, c])
            if t_len < 0.58:
                col = lerp(TAIL_BASE, TAIL_DARK * 1.15, t_len / 0.58)
            else:
                col = lerp(TAIL_DARK * 1.05, TAIL_DARK * 0.82, (t_len - 0.58) / 0.42)
            img[r, c, :3] = np.clip(col * (1.0 + shaft), 0.0, 1.0)

    # -----------------------------------------------------------------
    # 4) ISLA DE CERA BLANCA Y PICO OSCURO (r = 33..48, c = 33..48)
    # -----------------------------------------------------------------
    for r in range(33, 49):
        for c in range(32, 49):
            jit = float(mottle[r, c])
            if r <= 40:
                # Cera blanca carnosa suave con sombreado muy sutil en el borde inferior
                shade = 1.02 - 0.03 * max(0, r - 37) + 0.05 * jit
                col = CERE_WHITE * shade
            else:
                # Pico gris carbón oscuro (más oscuro hacia la punta)
                t_tip = (r - 41.0) / 7.0
                col = lerp(BEAK_DARK * 1.18, BEAK_DARK * 0.72, t_tip) * (1.0 + 0.08 * jit)
            img[r, c, :3] = np.clip(col, 0.0, 1.0)

    # -----------------------------------------------------------------
    # 5) ISLA PURA DE PATAS Y DEDOS ROJO-CORAL (r = 49..63, c = 32..63)
    #    100% libre de píxeles grises; escamas horizontales sutiles + luz/sombra coral
    # -----------------------------------------------------------------
    for r in range(49, 64):
        for c in range(32, 64):
            t_side = abs(c - 47.5) / 15.5  # 0 centro iluminado -> 1 bordes sombreados
            scale_band = 0.055 * math.sin(r * 2.4) + 0.07 * float(mottle[r, c])
            col = lerp(LEG_RED, LEG_DARK, t_side * 0.68) * (1.0 + scale_band)
            img[r, c, :3] = np.clip(col, 0.0, 1.0)

    # -----------------------------------------------------------------
    # 6) ESQUINA SUPERIOR IZQUIERDA 4x2 RESERVADA PARA OJOS 2D + PARPADEO GPU
    #    - c=0..1, r=0..1: negro ojo plano 2D (UV.x < 0.032, UV.y < 0.032)
    #    - c=2..3, r=0..1: gris-azulado de párpado (muestreado en vec2(0.047, 0.015))
    # -----------------------------------------------------------------
    img[0:2, 0:2, :3] = np.array([0.030, 0.030, 0.040], dtype=np.float32)
    img[0:2, 2:4, :3] = HEAD_BASE
    img[0:2, 4:32, :3] = HEAD_BASE
    img[0:2, 32:64, :3] = WING_LIGHT

    out_img = bpy.data.images.new("psx_pigeon_albedo", width=size, height=size, alpha=True)
    out_img.pixels = img[::-1].flatten().tolist()
    out_img.filepath_raw = out_png
    out_img.file_format = 'PNG'
    out_img.save()
    print(f"[pigeon] Atlas 64x64 PSX v4 guardado en {out_png}")
    return out_png


def uv_tb(u: float, v_top: float, allow_eye_corner: bool = False) -> tuple[float, float]:
    if allow_eye_corner:
        u_c = max(0.002, min(0.992, u))
        v_c = max(0.002, min(0.992, v_top))
    else:
        u_c = max(0.008, min(0.992, u))
        v_c = max(0.038, min(0.992, v_top))
    return (u_c, 1.0 - v_c)


def uv_rect_lerp(un: float, vn: float, u0: float, u1: float, vt0: float, vt1: float) -> tuple[float, float]:
    u = u0 + max(0.0, min(1.0, un)) * (u1 - u0)
    vt = vt0 + max(0.0, min(1.0, vn)) * (vt1 - vt0)
    return uv_tb(u, vt)


def build_pigeon_mesh(tex_img) -> bpy.types.Object:
    bm = bmesh.new()
    uv_layer = bm.loops.layers.uv.new("UVMap")
    dvert_layer = bm.verts.layers.deform.new()

    bone_names = [
        "Root", "Hips", "Spine", "Chest", "Neck", "Head", "Jaw",
        "Tail", "Wing.L", "Wing.R", "Leg.L", "Foot.L", "Leg.R", "Foot.R",
    ]
    bone_idx = {n: i for i, n in enumerate(bone_names)}

    def add_v(co: tuple[float, float, float], weights: dict[str, float]):
        v = bm.verts.new(co)
        dv = v[dvert_layer]
        tot = sum(weights.values())
        for bname, w in weights.items():
            if w > 0.0 and tot > 0.0:
                dv[bone_idx[bname]] = w / tot
        return v

    def add_f(verts, uvs, smooth: bool = True):
        if len(set(verts)) < 3:
            return None
        try:
            f = bm.faces.new(verts)
        except ValueError:
            return None
        f.smooth = smooth
        for loop, uv in zip(f.loops, uvs):
            loop[uv_layer].uv = uv
        return f

    # Regiones UV exactas de nuestro atlas dedicado 64x64 (con margen de seguridad de 1 px)
    REG_BODY_CONTINUOUS = (0.015, 0.485, 0.045, 0.485)  # r=3..31, c=1..31 (cabeza->verde->morado->pecho->panza)
    REG_TAIL            = (0.030, 0.440, 0.545, 0.960)  # r=35..61, c=2..28
    REG_CERE            = (0.530, 0.735, 0.530, 0.625)  # r=34..40, c=34..47
    REG_BEAK_TIP        = (0.530, 0.735, 0.655, 0.750)  # r=42..48, c=34..47
    REG_LEG             = (0.540, 0.950, 0.790, 0.965)  # r=50..62, c=34..61

    # Proyección UV 2D cuadrada (1:1 texel density) sobre la isla de Alas & Lomo (c=33..63, r=2..31):
    # - u (0.525..0.985) avanza a lo largo del ala/lomo con pendiente `/` exacta de la referencia:
    #   s = (0.056 - y_bl - 0.50 * (z_bl - 0.148)) / 0.285
    #   -> Hombro gris paloma (s=0.00..0.44), Barra negra #1 (0.45..0.58), Gris medio (0.58..0.68),
    #      Barra negra #2 (0.68..0.81), Borde claro (0.81..0.87), Punta primaria oscura (0.87..1.00).
    # - vt (0.055..0.475) usa TODO el rango vertical de 27 píxeles (sin aplastar ni estirar!)
    def wing_uv(y_bl: float, z_bl: float, v_norm: float) -> tuple[float, float]:
        s = (0.068 - y_bl - 0.48 * (z_bl - 0.148)) / 0.278
        s = max(0.0, min(1.0, s))
        u = 0.525 + s * 0.460
        vt = 0.055 + max(0.0, min(1.0, v_norm)) * 0.415
        return uv_tb(u, vt)

    # ---------------------------------------------------------------------
    # A. CUERPO RECHONCHO Y ORGULLOSO + CUELLO SUAVE + CABEZA COMPACTA
    #    Relación largo/alto ~1.66 (beak y=+0.184 .. tail y=-0.268, crown z=0.272)
    # ---------------------------------------------------------------------
    # Flancos medios ligeramente recogidos bajo las alas plegadas para 0 clipping lateral,
    # cuello corto, grueso y cónico integrado al pecho redondo (sin tubo vertical raro!).
    body_stations = [
        # (y_top, y_bot, z_top, z_up,  z_mid, z_low, z_bot, w_up,  w_mid, w_low, v_body, is_dorsal_bar, weights)
        (-0.162, -0.156, 0.130, 0.124, 0.108, 0.094, 0.088, 0.018, 0.028, 0.020, 0.96, True,  {"Hips": 0.65, "Tail": 0.35}),
        (-0.102, -0.095, 0.162, 0.154, 0.124, 0.094, 0.084, 0.036, 0.048, 0.038, 0.92, True,  {"Hips": 0.72, "Spine": 0.28}),
        (-0.032, -0.024, 0.188, 0.178, 0.136, 0.092, 0.078, 0.042, 0.058, 0.044, 0.86, True,  {"Spine": 0.55, "Chest": 0.45}),
        ( 0.036,  0.050, 0.205, 0.195, 0.148, 0.100, 0.084, 0.042, 0.059, 0.046, 0.76, True,  {"Chest": 0.82, "Spine": 0.18}),
        ( 0.074,  0.108, 0.214, 0.204, 0.164, 0.126, 0.112, 0.040, 0.056, 0.044, 0.62, False, {"Chest": 0.65, "Neck": 0.35}),
        ( 0.092,  0.116, 0.228, 0.220, 0.192, 0.168, 0.158, 0.035, 0.046, 0.038, 0.42, False, {"Neck": 0.75, "Chest": 0.25}),
        ( 0.104,  0.120, 0.244, 0.236, 0.214, 0.196, 0.188, 0.029, 0.037, 0.030, 0.26, False, {"Neck": 0.45, "Head": 0.55}),
        ( 0.118,  0.124, 0.258, 0.250, 0.232, 0.212, 0.204, 0.023, 0.032, 0.024, 0.11, False, {"Head": 1.0}),
        ( 0.142,  0.138, 0.242, 0.237, 0.226, 0.213, 0.208, 0.015, 0.022, 0.016, 0.05, False, {"Head": 1.0}),
    ]

    # Coordenada horizontal dentro de REG_BODY_CONTINUOUS para cada uno de los 8 vértices del anillo:
    # k=4 (pecho/garganta frontal) cae en un=0.50 (centro), costados en 0.25/0.75, lomo/nuca en 0.05/0.95.
    ring_un_left  = [0.04, 0.18, 0.30, 0.42, 0.50, 0.58, 0.70, 0.82]
    ring_un_right = [0.96, 0.18, 0.30, 0.42, 0.50, 0.58, 0.70, 0.82]

    rings = []
    ring_coords = []
    for (yt, yb, zt, zu, zm, zl, zb, wu, wm, wl, _vb, _bar, wts) in body_stations:
        y_u = yt * 0.85 + yb * 0.15
        y_m = yt * 0.45 + yb * 0.55
        y_l = yt * 0.12 + yb * 0.88
        coords = [
            ( 0.0, yt,  zt), # 0 top / dorsal
            (-wu,  y_u, zu), # 1 up L
            (-wm,  y_m, zm), # 2 mid L
            (-wl,  y_l, zl), # 3 low L
            ( 0.0, yb,  zb), # 4 bottom / front chest
            ( wl,  y_l, zl), # 5 low R
            ( wm,  y_m, zm), # 6 mid R
            ( wu,  y_u, zu), # 7 up R
        ]
        rings.append([add_v(c, wts) for c in coords])
        ring_coords.append(coords)

    for r in range(len(rings) - 1):
        r0, r1 = rings[r], rings[r + 1]
        c0, c1 = ring_coords[r], ring_coords[r + 1]
        vb0 = body_stations[r][10]
        vb1 = body_stations[r + 1][10]
        bar0 = body_stations[r][11]
        bar1 = body_stations[r + 1][11]

        for k in range(8):
            kn = (k + 1) % 8
            # Lomo dorsal (r=0..2, caras superiores k=0,1,6,7): usa la misma isla wing_uv
            # que las alas plegadas para que las DOS barras negras crucen espalda y alas sin cortes!
            if bar0 and bar1 and k in (0, 1, 6, 7):
                # v_norm mapea del centro de la espalda (0.04) hacia los flancos altos (0.38)
                v_map = [0.04, 0.22, 0.44, 0.70, 0.90, 0.70, 0.44, 0.22]
                uvs = [
                    wing_uv(c0[k][1],  c0[k][2],  v_map[k]),
                    wing_uv(c1[k][1],  c1[k][2],  v_map[k]),
                    wing_uv(c1[kn][1], c1[kn][2], v_map[kn]),
                    wing_uv(c0[kn][1], c0[kn][2], v_map[kn]),
                ]
            else:
                # Todo el resto del cuerpo (cabeza -> verde -> morado -> pecho -> panza)
                # vive 100% dentro de la isla continua REG_BODY_CONTINUOUS -> CERO costuras ni rayas falsas!
                un_a = ring_un_left[k] if k != 7 else ring_un_right[7]
                un_b = ring_un_right[0] if (k == 7 and kn == 0) else ring_un_left[kn]
                # En el pecho/panza bajo (r <= 3), el vértice inferior (k=4) es ligeramente más bajo en la panza
                # que los costados para conservar el sombreado AO ventral natural.
                v_off_k  = 0.05 * (1.0 - abs(k - 4) / 4.0) if r <= 3 else 0.0
                v_off_kn = 0.05 * (1.0 - abs(kn - 4) / 4.0) if r <= 3 else 0.0
                uvs = [
                    uv_rect_lerp(un_a, min(1.0, vb0 + v_off_k),  *REG_BODY_CONTINUOUS),
                    uv_rect_lerp(un_a, min(1.0, vb1 + v_off_k),  *REG_BODY_CONTINUOUS),
                    uv_rect_lerp(un_b, min(1.0, vb1 + v_off_kn), *REG_BODY_CONTINUOUS),
                    uv_rect_lerp(un_b, min(1.0, vb0 + v_off_kn), *REG_BODY_CONTINUOUS),
                ]
            add_f([r0[k], r1[k], r1[kn], r0[kn]], uvs, smooth=True)

    # Cierre frontal limpio de la cara detrás del pico
    face_c = add_v((0.0, 0.148, 0.226), {"Head": 1.0})
    r_front = rings[-1]
    for k in range(8):
        kn = (k + 1) % 8
        add_f(
            [face_c, r_front[kn], r_front[k]],
            [
                uv_rect_lerp(0.50, 0.04, *REG_BODY_CONTINUOUS),
                uv_rect_lerp(0.42, 0.08, *REG_BODY_CONTINUOUS),
                uv_rect_lerp(0.58, 0.08, *REG_BODY_CONTINUOUS),
            ],
            smooth=True,
        )

    # ---------------------------------------------------------------------
    # B. PICO CERRADO CON CERA BLANCA CARNOSA BIEN VISIBLE + OJOS PLANOS 2D
    # ---------------------------------------------------------------------
    cere_uv = [
        uv_rect_lerp(0.15, 0.15, *REG_CERE),
        uv_rect_lerp(0.85, 0.15, *REG_CERE),
        uv_rect_lerp(0.85, 0.85, *REG_CERE),
        uv_rect_lerp(0.15, 0.85, *REG_CERE),
    ]
    tip_uv = [
        uv_rect_lerp(0.15, 0.15, *REG_BEAK_TIP),
        uv_rect_lerp(0.85, 0.15, *REG_BEAK_TIP),
        uv_rect_lerp(0.85, 0.85, *REG_BEAK_TIP),
        uv_rect_lerp(0.15, 0.85, *REG_BEAK_TIP),
    ]
    # Base del pico con cera blanca abultada (claramente legible en frente, 3/4 y perfil)
    bk0_t = add_v(( 0.000, 0.137, 0.240), {"Head": 1.0})
    bk0_l = add_v((-0.0120, 0.137, 0.224), {"Head": 1.0})
    bk0_b = add_v(( 0.000, 0.137, 0.217), {"Head": 1.0})
    bk0_r = add_v(( 0.0120, 0.137, 0.224), {"Head": 1.0})

    # Cresta delantera redondeada de la cera blanca + caída frontal hacia el pico oscuro
    bk1_t = add_v(( 0.000, 0.155, 0.236), {"Head": 1.0})
    bk1_l = add_v((-0.0100, 0.155, 0.224), {"Head": 1.0})
    bk1_b = add_v(( 0.000, 0.155, 0.217), {"Head": 1.0})
    bk1_r = add_v(( 0.0100, 0.155, 0.224), {"Head": 1.0})

    bk2_t = add_v(( 0.000, 0.161, 0.228), {"Head": 1.0})
    bk2_l = add_v((-0.0080, 0.161, 0.221), {"Head": 1.0})
    bk2_b = add_v(( 0.000, 0.161, 0.216), {"Head": 1.0})
    bk2_r = add_v(( 0.0080, 0.161, 0.221), {"Head": 1.0})

    bk_tip = add_v((0.000, 0.180, 0.213), {"Head": 1.0})

    bk_r0 = [bk0_t, bk0_l, bk0_b, bk0_r]
    bk_r1 = [bk1_t, bk1_l, bk1_b, bk1_r]
    bk_r2 = [bk2_t, bk2_l, bk2_b, bk2_r]
    for s in range(4):
        sn = (s + 1) % 4
        uv_base = cere_uv if s in (0, 3) else tip_uv
        add_f([bk_r0[s], bk_r1[s], bk_r1[sn], bk_r0[sn]], uv_base, smooth=False)
        # Bisel frontal de la cera blanca -> se lee perfecto desde Front View!
        add_f([bk_r1[s], bk_r2[s], bk_r2[sn], bk_r1[sn]], uv_base, smooth=False)
        add_f([bk_r2[s], bk_tip, bk_r2[sn]], tip_uv[:3], smooth=False)

    # Mandíbula inferior (Jaw) cerrada al ras para animaciones de arrullo y picoteo
    jw_l   = add_v((-0.0085, 0.138, 0.220), {"Jaw": 1.0})
    jw_r   = add_v(( 0.0085, 0.138, 0.220), {"Jaw": 1.0})
    jw_b   = add_v(( 0.000,  0.138, 0.211), {"Jaw": 1.0})
    jw_tip = add_v(( 0.000,  0.174, 0.213), {"Jaw": 1.0})
    add_f([jw_l, jw_b, jw_tip], tip_uv[:3], smooth=False)
    add_f([jw_b, jw_r, jw_tip], tip_uv[:3], smooth=False)
    add_f([jw_r, jw_l, jw_tip], tip_uv[:3], smooth=False)

    # Ojos planos 2D cuadrados nítidos (1:1) y bien visibles en perfil, 3/4 y vista frontal
    for sx in (-1.0, 1.0):
        cx = sx * 0.0306
        cy = 0.125
        cz = 0.236
        hw = 0.0068
        hh = 0.0072
        tx = sx * 0.44
        ty = -0.90
        p_tl = add_v((cx - tx * hw, cy - ty * hw, cz + hh), {"Head": 1.0})
        p_tr = add_v((cx + tx * hw, cy + ty * hw, cz + hh), {"Head": 1.0})
        p_br = add_v((cx + tx * hw, cy + ty * hw, cz - hh), {"Head": 1.0})
        p_bl = add_v((cx - tx * hw, cy - ty * hw, cz - hh), {"Head": 1.0})
        eye_uvs = [
            uv_tb(0.004, 0.004, allow_eye_corner=True),
            uv_tb(0.026, 0.004, allow_eye_corner=True),
            uv_tb(0.026, 0.026, allow_eye_corner=True),
            uv_tb(0.004, 0.026, allow_eye_corner=True),
        ]
        if sx < 0:
            add_f([p_tl, p_bl, p_br, p_tr], [eye_uvs[0], eye_uvs[3], eye_uvs[2], eye_uvs[1]], smooth=False)
        else:
            add_f([p_tl, p_tr, p_br, p_bl], eye_uvs, smooth=False)

    # ---------------------------------------------------------------------
    # C. COLA ESTILIZADA GRIS OSCURA (desciende en `<` bajo las puntas de las alas)
    # ---------------------------------------------------------------------
    tail_mid = [
        add_v(( 0.000, -0.214, 0.106), {"Tail": 1.0}),
        add_v((-0.017, -0.214, 0.104), {"Tail": 1.0}),
        add_v((-0.027, -0.212, 0.095), {"Tail": 1.0}),
        add_v((-0.017, -0.210, 0.088), {"Tail": 1.0}),
        add_v(( 0.000, -0.210, 0.086), {"Tail": 1.0}),
        add_v(( 0.017, -0.210, 0.088), {"Tail": 1.0}),
        add_v(( 0.027, -0.212, 0.095), {"Tail": 1.0}),
        add_v(( 0.017, -0.214, 0.104), {"Tail": 1.0}),
    ]
    tail_tip = [
        add_v(( 0.000, -0.268, 0.082), {"Tail": 1.0}),
        add_v((-0.018, -0.262, 0.081), {"Tail": 1.0}),
        add_v((-0.028, -0.254, 0.076), {"Tail": 1.0}),
        add_v((-0.017, -0.258, 0.072), {"Tail": 1.0}),
        add_v(( 0.000, -0.264, 0.072), {"Tail": 1.0}),
        add_v(( 0.017, -0.258, 0.072), {"Tail": 1.0}),
        add_v(( 0.028, -0.254, 0.076), {"Tail": 1.0}),
        add_v(( 0.018, -0.262, 0.081), {"Tail": 1.0}),
    ]
    r0_b = rings[0]
    for k in range(8):
        kn = (k + 1) % 8
        un0 = 0.08 + 0.11 * k
        un1 = 0.08 + 0.11 * kn
        add_f(
            [tail_mid[k], r0_b[k], r0_b[kn], tail_mid[kn]],
            [
                uv_rect_lerp(un0, 0.48, *REG_TAIL),
                uv_rect_lerp(un0, 0.06, *REG_TAIL),
                uv_rect_lerp(un1, 0.06, *REG_TAIL),
                uv_rect_lerp(un1, 0.48, *REG_TAIL),
            ],
            smooth=True,
        )
        add_f(
            [tail_tip[k], tail_mid[k], tail_mid[kn], tail_tip[kn]],
            [
                uv_rect_lerp(un0, 0.96, *REG_TAIL),
                uv_rect_lerp(un0, 0.48, *REG_TAIL),
                uv_rect_lerp(un1, 0.48, *REG_TAIL),
                uv_rect_lerp(un1, 0.96, *REG_TAIL),
            ],
            smooth=True,
        )
    tail_end_c = add_v((0.0, -0.266, 0.077), {"Tail": 1.0})
    for k in range(8):
        kn = (k + 1) % 8
        add_f([tail_end_c, tail_tip[k], tail_tip[kn]], [uv_rect_lerp(0.50, 0.96, *REG_TAIL)] * 3, smooth=False)

    # ---------------------------------------------------------------------
    # D. ALAS PLEGADAS AERODINÁMICAS EN GOTA REDONDEADA + DOBLE BARRA NEGRA `/`
    #    El borde inferior se mete hacia adentro (x_out_lo < x_out_mid) para eliminar
    #    la falda cuadrada en Back View y abrazar suavemente la silueta de huevo de la referencia.
    # ---------------------------------------------------------------------
    for sx, w_bone in [(-1.0, "Wing.L"), (1.0, "Wing.R")]:
        w_sh = {w_bone: 0.72, "Chest": 0.28}
        w_fl = {w_bone: 1.0}

        w_spec = [
            # (y_off, x_in_t, x_out_m, x_out_l, x_in_l, z_top, z_mid, z_lo,  z_in_l, wts)
            # Raíz delantera suavizada para que en Top View los hombros fluyan sin escalón
            ( 0.068,  0.036,  0.056,   0.048,   0.036,  0.208, 0.180, 0.136, 0.138,  w_sh),
            ( 0.044,  0.038,  0.072,   0.058,   0.038,  0.203, 0.170, 0.118, 0.124,  w_sh),
            (-0.012,  0.040,  0.080,   0.060,   0.038,  0.190, 0.155, 0.102, 0.112,  w_fl),
            (-0.070,  0.034,  0.073,   0.050,   0.032,  0.173, 0.143, 0.102, 0.112,  w_fl),
            (-0.128,  0.025,  0.058,   0.036,   0.024,  0.155, 0.135, 0.108, 0.114,  w_fl),
            (-0.182,  0.016,  0.040,   0.026,   0.016,  0.140, 0.128, 0.114, 0.118,  w_fl),
            (-0.214,  0.011,  0.026,   0.018,   0.011,  0.131, 0.124, 0.117, 0.120,  w_fl),
        ]
        # v_norm de los 4 vértices del perfil del ala:
        # 0 (lomo superior)=0.08, 1 (flanco medio)=0.46, 2 (borde ventral)=0.92, 3 (cara interna)=0.68
        w_vnorm = [0.08, 0.46, 0.92, 0.68]

        w_rings = []
        w_coords = []
        for (wy, xit, xom, xol, xil, zt, zm, zl, zil, wts) in w_spec:
            coords = [
                (sx * xit, wy, zt),
                (sx * xom, wy, zm),
                (sx * xol, wy, zl),
                (sx * xil, wy, zil),
            ]
            w_rings.append([add_v(c, wts) for c in coords])
            w_coords.append(coords)

        # Punta primaria afilada gris carbón oscuro por encima de la cola (crea el corte `<` clásico!)
        w_tip_co = (sx * 0.014, -0.242, 0.122)
        w_tip = add_v(w_tip_co, w_fl)

        for ri in range(len(w_rings) - 1):
            ra, rb = w_rings[ri], w_rings[ri + 1]
            ca, cb = w_coords[ri], w_coords[ri + 1]
            for k in range(4):
                kn = (k + 1) % 4
                uvs = [
                    wing_uv(ca[k][1],  ca[k][2],  w_vnorm[k]),
                    wing_uv(cb[k][1],  cb[k][2],  w_vnorm[k]),
                    wing_uv(cb[kn][1], cb[kn][2], w_vnorm[kn]),
                    wing_uv(ca[kn][1], ca[kn][2], w_vnorm[kn]),
                ]
                if sx < 0:
                    add_f([ra[k], rb[k], rb[kn], ra[kn]], uvs, smooth=True)
                else:
                    add_f([ra[kn], rb[kn], rb[k], ra[k]], [uvs[3], uvs[2], uvs[1], uvs[0]], smooth=True)

        # Tapa delantera del hombro
        uv_cap = [wing_uv(w_coords[0][k][1], w_coords[0][k][2], w_vnorm[k]) for k in range(4)]
        if sx < 0:
            add_f([w_rings[0][3], w_rings[0][2], w_rings[0][1], w_rings[0][0]], [uv_cap[3], uv_cap[2], uv_cap[1], uv_cap[0]], smooth=True)
        else:
            add_f([w_rings[0][0], w_rings[0][1], w_rings[0][2], w_rings[0][3]], uv_cap, smooth=True)

        # Punta afilada oscura
        uv_tip = wing_uv(w_tip_co[1], w_tip_co[2], 0.45)
        for k in range(4):
            kn = (k + 1) % 4
            uva = wing_uv(w_coords[-1][k][1],  w_coords[-1][k][2],  w_vnorm[k])
            uvb = wing_uv(w_coords[-1][kn][1], w_coords[-1][kn][2], w_vnorm[kn])
            if sx < 0:
                add_f([w_rings[-1][k], w_tip, w_rings[-1][kn]], [uva, uv_tip, uvb], smooth=False)
            else:
                add_f([w_rings[-1][kn], w_tip, w_rings[-1][k]], [uvb, uv_tip, uva], smooth=False)

    # ---------------------------------------------------------------------
    # E. MUSLOS RECOGIDOS SUAVES + PATAS CORTAS (~3.8 cm) Y FIRMES ROJO-CORAL
    # ---------------------------------------------------------------------
    for sx, leg_b, foot_b in [(-1.0, "Leg.L", "Foot.L"), (1.0, "Leg.R", "Foot.R")]:
        lx = sx * 0.034
        # Muslo integrado estrecho que nace dentro de la panza (sin "shorts" cuadrados en Front View!)
        shank_rings = [
            (0.088, -0.022, 0.0155, {leg_b: 0.55, "Hips": 0.45}, False),
            (0.054, -0.028, 0.0082, {leg_b: 0.92, "Hips": 0.08}, False),
            (0.051, -0.028, 0.0068, {leg_b: 1.0},                True),
            (0.030, -0.018, 0.0066, {leg_b: 0.85, foot_b: 0.15}, True),
            (0.011, -0.008, 0.0070, {foot_b: 0.80, leg_b: 0.20}, True),
        ]
        s_rings = []
        for sz, sy, rad, wts, _is_red in shank_rings:
            s_rings.append([
                add_v((lx - rad, sy - rad, sz), wts),
                add_v((lx - rad, sy + rad, sz), wts),
                add_v((lx + rad, sy + rad, sz), wts),
                add_v((lx + rad, sy - rad, sz), wts),
            ])
        for ri in range(len(s_rings) - 1):
            ra, rb = s_rings[ri], s_rings[ri + 1]
            is_red = shank_rings[ri + 1][4]
            if is_red:
                uv_s = [
                    uv_rect_lerp(0.20, 0.12, *REG_LEG),
                    uv_rect_lerp(0.20, 0.88, *REG_LEG),
                    uv_rect_lerp(0.80, 0.88, *REG_LEG),
                    uv_rect_lerp(0.80, 0.12, *REG_LEG),
                ]
            else:
                # Muslo emplumado gris panza sombreada
                uv_s = [
                    uv_rect_lerp(0.28, 0.86, *REG_BODY_CONTINUOUS),
                    uv_rect_lerp(0.28, 0.98, *REG_BODY_CONTINUOUS),
                    uv_rect_lerp(0.72, 0.98, *REG_BODY_CONTINUOUS),
                    uv_rect_lerp(0.72, 0.86, *REG_BODY_CONTINUOUS),
                ]
            for s in range(4):
                sn = (s + 1) % 4
                add_f([ra[s], rb[s], rb[sn], ra[sn]], uv_s, smooth=(ri < 2))

        ank_y = -0.008
        toes_spec = [
            (sx *  0.000,  0.056),  # dedo central largo
            (sx * -0.027,  0.042),  # dedo lateral interno
            (sx *  0.027,  0.042),  # dedo lateral externo
            (sx *  0.000, -0.038),  # espolón trasero firme
        ]
        for dx, dy in toes_spec:
            d_len = math.hypot(dx, dy)
            px_n = (-dy / d_len) * 0.0060
            py_n = ( dx / d_len) * 0.0060
            b0 = add_v((lx - px_n, ank_y - py_n, 0.011), {foot_b: 1.0})
            b1 = add_v((lx + px_n, ank_y + py_n, 0.011), {foot_b: 1.0})
            b2 = add_v((lx + px_n, ank_y + py_n, 0.000), {foot_b: 1.0})
            b3 = add_v((lx - px_n, ank_y - py_n, 0.000), {foot_b: 1.0})
            tip_t = add_v((lx + dx, ank_y + dy, 0.0042), {foot_b: 1.0})
            tip_b = add_v((lx + dx, ank_y + dy, 0.0000), {foot_b: 1.0})

            c_uv_quad = [
                uv_rect_lerp(0.18, 0.15, *REG_LEG),
                uv_rect_lerp(0.82, 0.15, *REG_LEG),
                uv_rect_lerp(0.82, 0.88, *REG_LEG),
                uv_rect_lerp(0.18, 0.88, *REG_LEG),
            ]
            c_uv_tri = [
                uv_rect_lerp(0.20, 0.18, *REG_LEG),
                uv_rect_lerp(0.80, 0.18, *REG_LEG),
                uv_rect_lerp(0.50, 0.88, *REG_LEG),
            ]
            add_f([b0, b1, tip_t], c_uv_tri, smooth=False)
            add_f([b1, b2, tip_b, tip_t], c_uv_quad, smooth=False)
            add_f([b3, b0, tip_t, tip_b], c_uv_quad, smooth=False)
            add_f([b2, b3, tip_b], c_uv_tri, smooth=False)

    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bmesh.ops.triangulate(bm, faces=bm.faces[:])

    mesh_data = bpy.data.meshes.new("PigeonMesh")
    bm.to_mesh(mesh_data)
    bm.free()

    mesh_obj = bpy.data.objects.new("PigeonMesh", mesh_data)
    bpy.context.collection.objects.link(mesh_obj)

    for bname in bone_names:
        mesh_obj.vertex_groups.new(name=bname)

    mat = bpy.data.materials.new("PigeonPSXMat")
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()
    bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
    bsdf.inputs["Roughness"].default_value = 0.92
    tex_node = nt.nodes.new("ShaderNodeTexImage")
    tex_node.image = tex_img
    tex_node.interpolation = 'Closest'
    out_node = nt.nodes.new("ShaderNodeOutputMaterial")
    nt.links.new(tex_node.outputs["Color"], bsdf.inputs["Base Color"])
    nt.links.new(bsdf.outputs["BSDF"], out_node.inputs["Surface"])
    mesh_obj.data.materials.append(mat)

    print(f"[pigeon] Malla PSX v4 creada: {len(mesh_data.vertices)} vértices, {len(mesh_data.polygons)} triángulos")
    return mesh_obj


def build_armature(mesh_obj: bpy.types.Object) -> bpy.types.Object:
    arm_data = bpy.data.armatures.new("PigeonArmature")
    arm_obj = bpy.data.objects.new("PigeonArmature", arm_data)
    bpy.context.collection.objects.link(arm_obj)
    bpy.context.view_layer.objects.active = arm_obj
    bpy.ops.object.mode_set(mode='EDIT')
    eb = arm_data.edit_bones

    bones_def = {
        "Root":   (Vector((0.0,  0.00, 0.000)),     Vector((0.0,  0.09, 0.000)),      None),
        "Hips":   (Vector((0.0, -0.06, 0.125)),     Vector((0.0,  0.00, 0.142)),      "Root"),
        "Spine":  (Vector((0.0,  0.00, 0.142)),     Vector((0.0,  0.05, 0.162)),      "Hips"),
        "Chest":  (Vector((0.0,  0.05, 0.160)),     Vector((0.0,  0.09, 0.188)),      "Spine"),
        "Neck":   (Vector((0.0,  0.09, 0.188)),     Vector((0.0,  0.112, 0.224)),     "Chest"),
        "Head":   (Vector((0.0,  0.112, 0.224)),    Vector((0.0,  0.170, 0.220)),     "Neck"),
        "Jaw":    (Vector((0.0,  0.138, 0.217)),    Vector((0.0,  0.174, 0.213)),     "Head"),
        "Tail":   (Vector((0.0, -0.155, 0.112)),    Vector((0.0, -0.266, 0.077)),     "Hips"),
        "Wing.L": (Vector((-0.050, 0.032, 0.174)),  Vector((-0.050, -0.170, 0.128)),  "Chest"),
        "Wing.R": (Vector(( 0.050, 0.032, 0.174)),  Vector(( 0.050, -0.170, 0.128)),  "Chest"),
        "Leg.L":  (Vector((-0.034, -0.024, 0.086)), Vector((-0.034, -0.008, 0.011)),  "Hips"),
        "Foot.L": (Vector((-0.034, -0.008, 0.011)), Vector((-0.034,  0.046, 0.004)),  "Leg.L"),
        "Leg.R":  (Vector(( 0.034, -0.024, 0.086)), Vector(( 0.034, -0.008, 0.011)),  "Hips"),
        "Foot.R": (Vector(( 0.034, -0.008, 0.011)), Vector(( 0.034,  0.046, 0.004)),  "Leg.R"),
    }

    for bname, (head, tail, _) in bones_def.items():
        b = eb.new(bname)
        b.head = head
        b.tail = tail
        if bname in ("Wing.L", "Wing.R"):
            b.align_roll(Vector((0.0, 0.0, 1.0)))
        elif bname in ("Leg.L", "Leg.R"):
            b.align_roll(Vector((0.0, 1.0, 0.0)))

    for bname, (_, _, parent) in bones_def.items():
        if parent:
            eb[bname].parent = eb[parent]

    bpy.ops.object.mode_set(mode='OBJECT')

    mod = mesh_obj.modifiers.new(name="Armature", type='ARMATURE')
    mod.object = arm_obj
    mesh_obj.parent = arm_obj
    return arm_obj


def set_bone_pose(arm_obj, bname: str, frame: int, rot_deg=(0.0, 0.0, 0.0), loc=(0.0, 0.0, 0.0)):
    pb = arm_obj.pose.bones[bname]
    pb.rotation_mode = 'XYZ'
    pb.rotation_euler = Euler((math.radians(rot_deg[0]), math.radians(rot_deg[1]), math.radians(rot_deg[2])), 'XYZ')
    pb.location = Vector(loc)
    pb.keyframe_insert(data_path="rotation_euler", frame=frame)
    pb.keyframe_insert(data_path="location", frame=frame)


def reset_pose(arm_obj):
    for pb in arm_obj.pose.bones:
        pb.rotation_mode = 'XYZ'
        pb.rotation_euler = Euler((0.0, 0.0, 0.0), 'XYZ')
        pb.location = Vector((0.0, 0.0, 0.0))


def create_actions_and_nla(arm_obj: bpy.types.Object):
    if not arm_obj.animation_data:
        arm_obj.animation_data_create()

    def build_action(name: str, frame_end: int, fn):
        act = bpy.data.actions.new(name=name)
        arm_obj.animation_data.action = act
        reset_pose(arm_obj)
        fn(arm_obj, frame_end)
        track = arm_obj.animation_data.nla_tracks.new()
        track.name = name
        track.strips.new(name, 0, act)
        arm_obj.animation_data.action = None
        print(f"[pigeon] Acción '{name}' creada (frames 0..{frame_end})")

    def wing_yxz_to_xyz_deg(rx_deg: float, ry_deg: float, rz_deg: float, prev_eul=None):
        q = Euler((math.radians(rx_deg), math.radians(ry_deg), math.radians(rz_deg)), 'YXZ').to_quaternion()
        eul = q.to_euler('XYZ', prev_eul) if prev_eul is not None else q.to_euler('XYZ')
        return eul, (math.degrees(eul.x), math.degrees(eul.y), math.degrees(eul.z))

    def anim_idle(arm, end_f):
        frames = list(range(0, end_f, 4)) + [end_f]
        for f in frames:
            t = (f / float(end_f)) * math.tau
            reset_pose(arm)
            set_bone_pose(arm, "Chest", f, rot_deg=(math.sin(t) * 1.5, 0.0, 0.0), loc=(0.0, 0.0, math.sin(t) * 0.002))
            set_bone_pose(arm, "Head", f, rot_deg=(math.sin(t * 2.0) * 4.0, math.sin(t) * 16.0, 0.0))
            set_bone_pose(arm, "Tail", f, rot_deg=(math.sin(t * 2.0) * 3.5, 0.0, 0.0))
    build_action("idle", 32, anim_idle)

    def anim_walk(arm, end_f):
        frames = list(range(0, end_f, 2)) + [end_f]
        for f in frames:
            p = (f / float(end_f)) * math.tau
            sa, sb = math.sin(p), math.sin(p + math.pi)
            bob_z = abs(math.sin(p)) * 0.007
            head_bob = math.sin(p * 2.0) * 0.020
            reset_pose(arm)
            set_bone_pose(arm, "Hips", f, rot_deg=(math.sin(p * 2.0) * 2.5, math.sin(p) * 3.5, math.sin(p) * 2.5), loc=(0.0, 0.0, bob_z))
            set_bone_pose(arm, "Neck", f, rot_deg=(-math.sin(p * 2.0) * 16.0, 0.0, 0.0))
            set_bone_pose(arm, "Head", f, rot_deg=(math.sin(p * 2.0) * 14.0, 0.0, 0.0), loc=(0.0, head_bob, 0.0))
            set_bone_pose(arm, "Tail", f, rot_deg=(math.sin(p * 2.0) * 5.0, 0.0, 0.0))
            set_bone_pose(arm, "Leg.L", f, rot_deg=(sa * 32.0, 0.0, 0.0))
            set_bone_pose(arm, "Foot.L", f, rot_deg=(max(0.0, -math.cos(p)) * 20.0, 0.0, 0.0))
            set_bone_pose(arm, "Leg.R", f, rot_deg=(sb * 32.0, 0.0, 0.0))
            set_bone_pose(arm, "Foot.R", f, rot_deg=(max(0.0, -math.cos(p + math.pi)) * 20.0, 0.0, 0.0))
    build_action("walk", 20, anim_walk)

    def anim_run(arm, end_f):
        frames = list(range(0, end_f, 2)) + [end_f]
        prev_el, prev_er = None, None
        for f in frames:
            p = (f / float(end_f)) * math.tau
            flap_rx = math.sin(p * 2.0) * 32.0 + 12.0
            jump_z = max(0.0, math.sin(p * 2.0)) * 0.036
            prev_el, wl_deg = wing_yxz_to_xyz_deg(flap_rx,  96.0, -68.0, prev_el)
            prev_er, wr_deg = wing_yxz_to_xyz_deg(flap_rx, -96.0,  68.0, prev_er)
            reset_pose(arm)
            set_bone_pose(arm, "Hips", f, rot_deg=(-10.0, 0.0, math.sin(p) * 3.5), loc=(0.0, 0.0, jump_z))
            set_bone_pose(arm, "Head", f, rot_deg=(10.0, 0.0, 0.0))
            set_bone_pose(arm, "Wing.L", f, rot_deg=wl_deg)
            set_bone_pose(arm, "Wing.R", f, rot_deg=wr_deg)
            set_bone_pose(arm, "Tail", f, rot_deg=(14.0, 0.0, 0.0))
            set_bone_pose(arm, "Leg.L", f, rot_deg=(math.sin(p) * 40.0, 0.0, 0.0))
            set_bone_pose(arm, "Leg.R", f, rot_deg=(math.sin(p + math.pi) * 40.0, 0.0, 0.0))
    build_action("run", 16, anim_run)

    def anim_eat(arm, end_f):
        # Picoteo natural de paloma: todo el cuerpo pivota hacia adelante como balancín desde Hips
        # (con patas contra-rotadas para mantenerse firmes en el suelo y alas pegadas al lomo),
        # bajando el pico hasta tocar el suelo (z ~ 0.004) en picotazos rápidos y levantando entre pausas.
        # (frame, hips_p, chest_p, neck_p, head_p, jaw_p, hips_z, hips_y)
        keys = [
            (0,  -22.0, -3.0,  -8.0,  -6.0,   0.0, -0.010, 0.010),
            (4,  -46.0, -5.0, -18.0, -14.0, -12.0, -0.028, 0.022),  # picotazo 1 al ras del suelo
            (8,  -28.0, -3.0, -10.0,  -6.0,   0.0, -0.014, 0.012),
            (12, -47.0, -5.0, -18.0, -14.0, -14.0, -0.029, 0.023),  # picotazo 2 rápido
            (17,  -6.0, -1.0,  -2.0,   2.0,   0.0, -0.002, 0.002),  # levanta bien la cabeza para tragar/mirar
            (22, -45.0, -5.0, -17.0, -13.0, -10.0, -0.027, 0.021),  # picotazo 3 al suelo
            (30, -22.0, -3.0,  -8.0,  -6.0,   0.0, -0.010, 0.010),
        ]
        for f, hips_p, chest_p, neck_p, head_p, jaw_p, hz, hy in keys:
            reset_pose(arm)
            set_bone_pose(arm, "Hips", f, rot_deg=(hips_p, 0.0, 0.0), loc=(0.0, hy, hz))
            set_bone_pose(arm, "Spine", f, rot_deg=(-3.0 if hips_p < -35.0 else -1.0, 0.0, 0.0))
            set_bone_pose(arm, "Chest", f, rot_deg=(chest_p, 0.0, 0.0))
            set_bone_pose(arm, "Neck", f, rot_deg=(neck_p, 0.0, 0.0))
            set_bone_pose(arm, "Head", f, rot_deg=(head_p, 0.0, 0.0))
            set_bone_pose(arm, "Jaw", f, rot_deg=(jaw_p, 0.0, 0.0))
            set_bone_pose(arm, "Tail", f, rot_deg=(-4.0 if hips_p < -35.0 else 0.0, 0.0, 0.0))
            # Contra-rotar las patas exactamente igual que Hips para que los dedos queden plantados en el piso
            set_bone_pose(arm, "Leg.L", f, rot_deg=(-hips_p, 0.0, 0.0))
            set_bone_pose(arm, "Leg.R", f, rot_deg=(-hips_p, 0.0, 0.0))
    build_action("eat", 30, anim_eat)

    def anim_coo(arm, end_f):
        keys = [
            (0,   0.0,  0.0,  0.0,   0.0),
            (6,  10.0, -18.0, -14.0, -10.0),
            (12,  6.0,  -8.0,  -6.0,  -4.0),
            (18, 12.0, -20.0, -16.0, -12.0),
            (24,  0.0,  0.0,  0.0,   0.0),
        ]
        for f, chest_p, neck_p, head_p, jaw_p in keys:
            reset_pose(arm)
            set_bone_pose(arm, "Chest", f, rot_deg=(chest_p, 0.0, 0.0))
            set_bone_pose(arm, "Neck", f, rot_deg=(neck_p, 0.0, 0.0))
            set_bone_pose(arm, "Head", f, rot_deg=(head_p, 0.0, 0.0))
            set_bone_pose(arm, "Jaw", f, rot_deg=(jaw_p, 0.0, 0.0))
            set_bone_pose(arm, "Tail", f, rot_deg=(-12.0 if chest_p > 0 else 0.0, 0.0, 0.0))
    build_action("coo", 24, anim_coo)

    def anim_hurt(arm, end_f):
        keys = [
            (0,  0.0,   0.0, 0.00,   0.0),
            (3, 18.0, -28.0, 0.06, -50.0),
            (8, 10.0, -14.0, 0.02, -22.0),
            (13, 0.0,   0.0, 0.00,   0.0),
        ]
        for f, body_p, jaw_p, lift_z, wing_sp in keys:
            reset_pose(arm)
            set_bone_pose(arm, "Hips", f, rot_deg=(body_p, 0.0, 0.0), loc=(0.0, -0.015 if f == 3 else 0.0, lift_z))
            set_bone_pose(arm, "Head", f, rot_deg=(body_p, 0.0, 0.0))
            set_bone_pose(arm, "Jaw", f, rot_deg=(jaw_p, 0.0, 0.0))
            set_bone_pose(arm, "Wing.L", f, rot_deg=(24.0 if wing_sp < 0 else 0.0, 0.0, wing_sp))
            set_bone_pose(arm, "Wing.R", f, rot_deg=(24.0 if wing_sp < 0 else 0.0, 0.0, -wing_sp))
    build_action("hurt", 13, anim_hurt)

    def anim_death(arm, end_f):
        keys = [
            (0,  0.0,  0.00,  0.00,  -4.0, -12.0),
            (6,  36.0, 0.05,  0.01, -18.0, -36.0),
            (12, 74.0, 0.08, -0.03, -10.0, -28.0),
            (18, 86.0, 0.095,-0.05,  -6.0, -20.0),
            (22, 86.0, 0.095,-0.05,  -4.0, -16.0),
        ]
        for f, roll_y, z_off, x_off, jaw_p, wing_sp in keys:
            reset_pose(arm)
            set_bone_pose(arm, "Root", f, rot_deg=(0.0, roll_y, 0.0), loc=(x_off, 0.0, z_off))
            set_bone_pose(arm, "Jaw", f, rot_deg=(jaw_p, 0.0, 0.0))
            set_bone_pose(arm, "Wing.L", f, rot_deg=(12.0, 0.0, wing_sp))
            set_bone_pose(arm, "Wing.R", f, rot_deg=(-8.0, 0.0, -wing_sp * 0.6))
            set_bone_pose(arm, "Leg.L", f, rot_deg=(22.0, 0.0, 0.0))
            set_bone_pose(arm, "Leg.R", f, rot_deg=(-16.0, 0.0, 0.0))
    build_action("death", 22, anim_death)

    def anim_fly(arm, end_f):
        frames = list(range(0, end_f, 2)) + [end_f]
        prev_el, prev_er = None, None
        for f in frames:
            p = (f / float(end_f)) * math.tau
            flap_rx = math.sin(p) * 40.0 + 4.0
            spread_rz = 78.0 - math.sin(p) * 6.0
            roll_ry = 102.0 - math.cos(p) * 12.0
            bob_z = -math.sin(p) * 0.015
            pitch_body = -24.0 + math.cos(p) * 4.0
            prev_el, wl_deg = wing_yxz_to_xyz_deg(flap_rx,  roll_ry, -spread_rz, prev_el)
            prev_er, wr_deg = wing_yxz_to_xyz_deg(flap_rx, -roll_ry,  spread_rz, prev_er)
            reset_pose(arm)
            set_bone_pose(arm, "Hips", f, rot_deg=(pitch_body, 0.0, 0.0), loc=(0.0, 0.0, 0.05 + bob_z))
            set_bone_pose(arm, "Chest", f, rot_deg=(-6.0, 0.0, 0.0))
            set_bone_pose(arm, "Neck", f, rot_deg=(16.0, 0.0, 0.0))
            set_bone_pose(arm, "Head", f, rot_deg=(12.0, 0.0, 0.0))
            set_bone_pose(arm, "Wing.L", f, rot_deg=wl_deg)
            set_bone_pose(arm, "Wing.R", f, rot_deg=wr_deg)
            set_bone_pose(arm, "Tail", f, rot_deg=(16.0 - math.sin(p) * 4.0, 0.0, 0.0))
            set_bone_pose(arm, "Leg.L", f, rot_deg=(-72.0, 0.0, 0.0))
            set_bone_pose(arm, "Foot.L", f, rot_deg=(-35.0, 0.0, 0.0))
            set_bone_pose(arm, "Leg.R", f, rot_deg=(-72.0, 0.0, 0.0))
            set_bone_pose(arm, "Foot.R", f, rot_deg=(-35.0, 0.0, 0.0))
    build_action("fly", 14, anim_fly)

    def anim_glide(arm, end_f):
        frames = list(range(0, end_f, 4)) + [end_f]
        prev_el, prev_er = None, None
        for f in frames:
            p = (f / float(end_f)) * math.tau
            sway_roll = math.sin(p) * 4.0
            dihedral_rx = 14.0 + math.sin(p * 2.0) * 2.0
            float_z = math.sin(p) * 0.008
            prev_el, wl_deg = wing_yxz_to_xyz_deg(dihedral_rx,  102.0, -78.0, prev_el)
            prev_er, wr_deg = wing_yxz_to_xyz_deg(dihedral_rx, -102.0,  78.0, prev_er)
            reset_pose(arm)
            set_bone_pose(arm, "Hips", f, rot_deg=(-22.0 + math.cos(p) * 2.0, sway_roll, 0.0), loc=(0.0, 0.0, 0.05 + float_z))
            set_bone_pose(arm, "Chest", f, rot_deg=(-6.0, 0.0, 0.0))
            set_bone_pose(arm, "Neck", f, rot_deg=(14.0, math.sin(p) * 4.0, 0.0))
            set_bone_pose(arm, "Head", f, rot_deg=(12.0, math.sin(p) * 6.0, 0.0))
            set_bone_pose(arm, "Wing.L", f, rot_deg=wl_deg)
            set_bone_pose(arm, "Wing.R", f, rot_deg=wr_deg)
            set_bone_pose(arm, "Tail", f, rot_deg=(14.0, 0.0, 0.0))
            set_bone_pose(arm, "Leg.L", f, rot_deg=(-74.0, 0.0, 0.0))
            set_bone_pose(arm, "Foot.L", f, rot_deg=(-38.0, 0.0, 0.0))
            set_bone_pose(arm, "Leg.R", f, rot_deg=(-74.0, 0.0, 0.0))
            set_bone_pose(arm, "Foot.R", f, rot_deg=(-38.0, 0.0, 0.0))
    build_action("glide", 28, anim_glide)


def main():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    build_psx_pigeon_atlas(OUT_PNG)
    tex_img = bpy.data.images.load(OUT_PNG)

    mesh_obj = build_pigeon_mesh(tex_img)
    arm_obj = build_armature(mesh_obj)
    create_actions_and_nla(arm_obj)

    bpy.ops.object.select_all(action='DESELECT')
    arm_obj.select_set(True)
    mesh_obj.select_set(True)
    bpy.context.view_layer.objects.active = arm_obj

    bpy.ops.export_scene.gltf(
        filepath=OUT_GLB,
        export_format='GLB',
        use_selection=True,
        export_animations=True,
        export_animation_mode='NLA_TRACKS',
        export_nla_strips=True,
        export_def_bones=False,
        export_current_frame=False,
        export_yup=True,
        export_texcoords=True,
        export_normals=True,
        export_materials='EXPORT',
        export_image_format='AUTO',
    )
    print(f">>> GLB DE LA PALOMA PSX v4 EXPORTADO EN: {OUT_GLB} <<<")


if __name__ == "__main__":
    main()
