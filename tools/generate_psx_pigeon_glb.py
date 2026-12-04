"""
Reconstrucción fiel (v3) de la Paloma PSX (assets/fauna/pigeon/psx_pigeon.glb + psx_pigeon_albedo.png)
para el Motor de Fauna VAT (FaunaEngine), calibrada píxel a píxel contra las 5 vistas y el atlas:

- Silueta rechoncha y bajita fiel a la referencia: panza baja (z ~ 0.078), pecho redondo gris
  medio-azulado (sin costuras ni rayas falsas), patas cortas rojo-coral (~4.4 cm) con dedos largos.
- Cabeza limpia gris-azulada con ojos planos 2D expresivos visibles en perfil, 3/4 y frente
  (parpadeo automático en shader), pico pequeño cerrado con cera blanca triangular en la base
  y cuello corto grueso iridiscente verde esmeralda -> morado.
- Proyección UV ortogonal a las 2 barras negras del cuadrante superior derecho del atlas tanto en
  las alas plegadas como en el lomo dorsal: genera las DOS franjas negras paralelas nítidas en
  perfil/3/4, el doble chevron en vista trasera/superior, y se conservan al volar/planear.
- 9 animaciones en NLA tracks a 24 FPS:
  idle, walk (con cabeceo de paloma), run, eat, coo, hurt, death, fly y glide.
"""

import math
import os
import bpy
import bmesh
import numpy as np
from mathutils import Vector, Euler

REF_IMAGE_PATH = r"C:\Users\Eduardo Contreras\.gemini\antigravity\brain\ece418a1-829b-4e5d-b73e-95a37691e52c\.user_uploaded\media_1796355575215_4c58a9ce.jpg"
PROJECT_DIR = r"C:\Users\Eduardo Contreras\Documents\play-sector-x"
OUT_DIR = os.path.join(PROJECT_DIR, "assets", "fauna", "pigeon")
OUT_PNG = os.path.join(OUT_DIR, "psx_pigeon_albedo.png")
OUT_GLB = os.path.join(OUT_DIR, "psx_pigeon.glb")

os.makedirs(OUT_DIR, exist_ok=True)


def extract_clean_atlas(ref_path: str, out_png: str) -> str:
    img = bpy.data.images.load(ref_path)
    w, h = img.size
    px = np.array(img.pixels[:], dtype=np.float32).reshape((h, w, 4))[::-1]

    # Cuadrado inferior derecho del atlas de la paloma en la lámina de referencia
    x0, x1 = 739, 1007
    y0, y1 = 345, 652
    crop = px[y0:y1, x0:x1, :3]
    ch, cw, _ = crop.shape

    size = 64
    out = np.ones((size, size, 4), dtype=np.float32)
    for r in range(size):
        yc = (r + 0.5) * ch / size
        ry0 = max(0, int(yc - 0.8))
        ry1 = min(ch, int(yc + 0.9) + 1)
        for c in range(size):
            xc = (c + 0.5) * cw / size
            cx0 = max(0, int(xc - 0.8))
            cx1 = min(cw, int(xc + 0.9) + 1)
            out[r, c, :3] = np.median(crop[ry0:ry1, cx0:cx1, :], axis=(0, 1))

    # Evitar sangrado negro en bordes exteriores
    out[0, :, :3] = out[1, :, :3]
    out[-1, :, :3] = out[-2, :, :3]
    out[:, 0, :3] = out[:, 1, :3]
    out[:, -1, :3] = out[:, -2, :3]

    # Calibrar levemente el tono general para evitar que el gris paloma se queme a blanco bajo luz solar
    out[:, :, :3] = np.clip(out[:, :, :3] * 0.84, 0.0, 1.0)
    # Restaurar brillo limpio en la cera blanca del pico (r=8..11, c=0..6)
    out[8:12, 0:6, :3] = np.clip(out[8:12, 0:6, :3] * 1.25, 0.0, 0.92)

    # Muestrear tono gris-azulado limpio de la cabeza (r=2..5, c=4..10)
    head_gray = np.median(out[2:6, 4:10, :3], axis=(0, 1))

    # Limpiar completamente el ojo pintado original y su halo oscuro en la cabeza (r=4..12, c=6..18)
    for r in range(4, 13):
        for c in range(6, 19):
            pix = out[r, c, :3]
            if float(pix.mean()) < 0.30:
                out[r, c, :3] = head_gray

    # Esquina superior izquierda 4x2 reservada para los ojos planos 2D + parpadeo en shader:
    # - c=0..1, r=0..1: negro ojo plano 2D (UV.x < 0.032, UV.y < 0.032)
    # - c=2..3, r=0..1: gris-azulado de párpado (muestreado en vec2(0.047, 0.015))
    out[0:2, 0:2, :3] = np.array([0.035, 0.035, 0.045], dtype=np.float32)
    out[0:2, 2:4, :3] = head_gray

    out_img = bpy.data.images.new("psx_pigeon_albedo", width=size, height=size, alpha=True)
    out_img.pixels = out[::-1].flatten().tolist()
    out_img.filepath_raw = out_png
    out_img.file_format = 'PNG'
    out_img.save()
    print(f"[pigeon] Atlas 64x64 v3 guardado en {out_png} (head_gray={head_gray.round(3).tolist()})")
    return out_png


def uv_tb(u: float, v_top: float, allow_eye_corner: bool = False) -> tuple[float, float]:
    if allow_eye_corner:
        u_c = max(0.002, min(0.992, u))
        v_c = max(0.002, min(0.992, v_top))
    else:
        u_c = max(0.008, min(0.992, u))
        v_c = max(0.036, min(0.992, v_top))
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

    # Regiones UV limpias y sin contaminación de otros cuadrantes
    REG_HEAD     = (0.08, 0.34, 0.05, 0.16)   # Cabeza gris-azulada limpia
    REG_NECK     = (0.14, 0.42, 0.17, 0.41)   # Cuello iridiscente: verde arriba -> morado abajo
    REG_CERE     = (0.01, 0.09, 0.12, 0.17)   # Cera blanca triangular en la base del pico
    REG_BEAK_TIP = (0.01, 0.09, 0.19, 0.25)   # Punta gris oscura del pico
    REG_BELLY    = (0.25, 0.42, 0.76, 0.89)   # Pecho y panza gris paloma sombreado (0 píxeles rojos!)
    REG_TAIL     = (0.76, 0.96, 0.56, 0.70)   # Cola gris oscura con banda terminal
    REG_LEG      = (0.85, 0.91, 0.76, 0.96)   # Patas y dedos rojo-coral

    # Proyección UV calibrada exactamente perpendicular a las DOS barras negras del cuadrante
    # superior derecho del atlas (u: 0.54..0.97, vt: 0.08..0.45):
    # - Barra 1 cruza en t_bar ~ 0.48 (mitad del ala/espalda)
    # - Banda gris claro en medio en t_bar ~ 0.64
    # - Barra 2 cruza en t_bar ~ 0.80 (tercio trasero)
    # - Punta oscura en t_bar ~ 0.96
    # El término de z inclina las barras ligeramente hacia atrás-abajo (\ en perfil) y
    # forma el doble chevron en V en vista trasera y superior.
    def wing_bar_uv(y_bl: float, z_bl: float) -> tuple[float, float]:
        t_bar = (0.052 - y_bl - 0.24 * (z_bl - 0.145)) / 0.245
        t_bar = max(0.0, min(1.0, t_bar))
        # Pequeño desplazamiento ortogonal para muestrear textura orgánica sin estirar 1 píxel
        t_orth = max(-1.0, min(1.0, (z_bl - 0.155) / 0.075))
        u = 0.54 + t_bar * 0.43 + t_orth * 0.035
        vt = 0.08 + t_bar * 0.37 - t_orth * 0.020
        return uv_tb(u, vt)

    # ---------------------------------------------------------------------
    # A. CUERPO RECHONCHO Y BAJITO + CUELLO GRUESO + CABEZA REDONDEADA (h ~ 0.275m)
    # ---------------------------------------------------------------------
    body_stations = [
        # y_bl,   z_top, z_up,  z_mid, z_low, z_bot, w_up,  w_mid, w_low, mode, weights
        (-0.148,  0.142, 0.136, 0.118, 0.102, 0.094, 0.022, 0.035, 0.024, "back", {"Hips": 0.65, "Tail": 0.35}),
        (-0.084,  0.178, 0.168, 0.134, 0.098, 0.084, 0.046, 0.066, 0.048, "back", {"Hips": 0.75, "Spine": 0.25}),
        (-0.015,  0.204, 0.192, 0.144, 0.094, 0.076, 0.055, 0.076, 0.056, "back", {"Spine": 0.55, "Chest": 0.45}),
        ( 0.048,  0.218, 0.206, 0.156, 0.106, 0.090, 0.050, 0.072, 0.052, "chest", {"Chest": 0.80, "Spine": 0.20}),
        ( 0.084,  0.232, 0.222, 0.184, 0.144, 0.128, 0.038, 0.050, 0.038, "neck_lo", {"Chest": 0.45, "Neck": 0.55}),
        ( 0.098,  0.264, 0.256, 0.228, 0.198, 0.188, 0.030, 0.038, 0.030, "neck_hi", {"Neck": 0.65, "Head": 0.35}),
        ( 0.112,  0.278, 0.270, 0.246, 0.220, 0.212, 0.025, 0.034, 0.026, "head", {"Head": 1.0}),
        ( 0.136,  0.260, 0.254, 0.240, 0.224, 0.218, 0.017, 0.024, 0.018, "head", {"Head": 1.0}),
    ]

    rings = []
    ring_coords = []
    for (y_bl, zt, zu, zm, zl, zb, wu, wm, wl, _mode, wts) in body_stations:
        coords = [
            ( 0.0, y_bl, zt), # 0 top
            (-wu,  y_bl, zu), # 1 up L
            (-wm,  y_bl, zm), # 2 mid L
            (-wl,  y_bl, zl), # 3 low L
            ( 0.0, y_bl, zb), # 4 bottom
            ( wl,  y_bl, zl), # 5 low R
            ( wm,  y_bl, zm), # 6 mid R
            ( wu,  y_bl, zu), # 7 up R
        ]
        rings.append([add_v(c, wts) for c in coords])
        ring_coords.append(coords)

    seg_vn = [0.10, 0.24, 0.48, 0.74, 0.90, 0.74, 0.48, 0.24]
    for r in range(len(rings) - 1):
        r0, r1 = rings[r], rings[r + 1]
        c0, c1 = ring_coords[r], ring_coords[r + 1]
        m0 = body_stations[r][9]
        m1 = body_stations[r + 1][9]
        for k in range(8):
            kn = (k + 1) % 8
            if m0 == "neck_lo" and m1 == "neck_hi":
                # Cuello iridiscente (100% dentro de REG_NECK -> cero bandas falsas!)
                # Morado en la base (vn=0.92), verde esmeralda arriba (vn=0.14)
                uvs = [
                    uv_rect_lerp(0.18 + 0.09 * k, 0.92, *REG_NECK),
                    uv_rect_lerp(0.18 + 0.09 * k, 0.14, *REG_NECK),
                    uv_rect_lerp(0.18 + 0.09 * kn, 0.14, *REG_NECK),
                    uv_rect_lerp(0.18 + 0.09 * kn, 0.92, *REG_NECK),
                ]
            elif m0 == "chest" and m1 == "neck_lo":
                # Pecho frontal limpio gris paloma (sin saltar entre cuadrantes!)
                # Solo la parte alta/dorsal (k=0,7) entra suave en el tono morado del cuello
                if k in (0, 7):
                    uvs = [
                        uv_rect_lerp(0.30, 0.95, *REG_NECK),
                        uv_rect_lerp(0.30, 0.76, *REG_NECK),
                        uv_rect_lerp(0.45, 0.76, *REG_NECK),
                        uv_rect_lerp(0.45, 0.95, *REG_NECK),
                    ]
                else:
                    uvs = [
                        uv_rect_lerp(0.30, seg_vn[k], *REG_BELLY),
                        uv_rect_lerp(0.12, seg_vn[k], *REG_BELLY),
                        uv_rect_lerp(0.12, seg_vn[kn], *REG_BELLY),
                        uv_rect_lerp(0.30, seg_vn[kn], *REG_BELLY),
                    ]
            elif m1 == "head":
                un0 = 0.85 if r == 5 else 0.45
                un1 = 0.45 if r == 5 else 0.12
                uvs = [
                    uv_rect_lerp(un0, seg_vn[k], *REG_HEAD),
                    uv_rect_lerp(un1, seg_vn[k], *REG_HEAD),
                    uv_rect_lerp(un1, seg_vn[kn], *REG_HEAD),
                    uv_rect_lerp(un0, seg_vn[kn], *REG_HEAD),
                ]
            elif r <= 2 and k in (0, 1, 6, 7):
                # Lomo y flancos altos con proyección wing_bar_uv -> doble chevron negro continuo con las alas
                uvs = [
                    wing_bar_uv(c0[k][1], c0[k][2]),
                    wing_bar_uv(c1[k][1], c1[k][2]),
                    wing_bar_uv(c1[kn][1], c1[kn][2]),
                    wing_bar_uv(c0[kn][1], c0[kn][2]),
                ]
            else:
                # Pecho y panza gris paloma sombreado limpio
                un0 = 0.88 - 0.22 * r
                un1 = 0.88 - 0.22 * (r + 1)
                uvs = [
                    uv_rect_lerp(un0, seg_vn[k], *REG_BELLY),
                    uv_rect_lerp(un1, seg_vn[k], *REG_BELLY),
                    uv_rect_lerp(un1, seg_vn[kn], *REG_BELLY),
                    uv_rect_lerp(un0, seg_vn[kn], *REG_BELLY),
                ]
            add_f([r0[k], r1[k], r1[kn], r0[kn]], uvs, smooth=True)

    # Cierre frontal suave de la frente/cara detrás del pico
    face_c = add_v((0.0, 0.146, 0.240), {"Head": 1.0})
    r_front = rings[-1]
    for k in range(8):
        kn = (k + 1) % 8
        add_f([face_c, r_front[kn], r_front[k]], [uv_rect_lerp(0.25, 0.45, *REG_HEAD)] * 3, smooth=True)

    # ---------------------------------------------------------------------
    # B. PICO PEQUEÑO CERRADO CON CERA BLANCA TRIANGULAR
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
    bk0_t = add_v(( 0.000, 0.128, 0.254), {"Head": 1.0})
    bk0_l = add_v((-0.012, 0.128, 0.238), {"Head": 1.0})
    bk0_b = add_v(( 0.000, 0.128, 0.232), {"Head": 1.0})
    bk0_r = add_v(( 0.012, 0.128, 0.238), {"Head": 1.0})

    bk1_t = add_v(( 0.000, 0.148, 0.246), {"Head": 1.0})
    bk1_l = add_v((-0.008, 0.148, 0.235), {"Head": 1.0})
    bk1_b = add_v(( 0.000, 0.148, 0.231), {"Head": 1.0})
    bk1_r = add_v(( 0.008, 0.148, 0.235), {"Head": 1.0})

    bk_tip = add_v((0.000, 0.172, 0.226), {"Head": 1.0})

    bk_r0 = [bk0_t, bk0_l, bk0_b, bk0_r]
    bk_r1 = [bk1_t, bk1_l, bk1_b, bk1_r]
    for s in range(4):
        sn = (s + 1) % 4
        uv_base = cere_uv if s in (0, 3) else tip_uv
        add_f([bk_r0[s], bk_r1[s], bk_r1[sn], bk_r0[sn]], uv_base, smooth=True)
        add_f([bk_r1[s], bk_tip, bk_r1[sn]], tip_uv[:3], smooth=True)

    jw_l   = add_v((-0.009, 0.128, 0.235), {"Jaw": 1.0})
    jw_r   = add_v(( 0.009, 0.128, 0.235), {"Jaw": 1.0})
    jw_b   = add_v(( 0.000, 0.128, 0.225), {"Jaw": 1.0})
    jw_tip = add_v(( 0.000, 0.166, 0.227), {"Jaw": 1.0})
    add_f([jw_l, jw_b, jw_tip], tip_uv[:3], smooth=True)
    add_f([jw_b, jw_r, jw_tip], tip_uv[:3], smooth=True)
    add_f([jw_r, jw_l, jw_tip], tip_uv[:3], smooth=False)

    # Ojos planos 2D grandes y bien visibles en perfil, 3/4 y vista frontal
    for sx in (-1.0, 1.0):
        cx = sx * 0.0315
        cy = 0.118
        cz = 0.252
        hw = 0.0070
        hh = 0.0070
        tx = sx * 0.42
        ty = -0.91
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
    # C. COLA COMPACTA GRIS OSCURA (se asoma bajo las puntas de las alas)
    # ---------------------------------------------------------------------
    tail_mid = [
        add_v(( 0.000, -0.194, 0.114), {"Tail": 1.0}),
        add_v((-0.018, -0.194, 0.112), {"Tail": 1.0}),
        add_v((-0.028, -0.192, 0.102), {"Tail": 1.0}),
        add_v((-0.018, -0.190, 0.094), {"Tail": 1.0}),
        add_v(( 0.000, -0.190, 0.092), {"Tail": 1.0}),
        add_v(( 0.018, -0.190, 0.094), {"Tail": 1.0}),
        add_v(( 0.028, -0.192, 0.102), {"Tail": 1.0}),
        add_v(( 0.018, -0.194, 0.112), {"Tail": 1.0}),
    ]
    tail_tip = [
        add_v(( 0.000, -0.244, 0.092), {"Tail": 1.0}),
        add_v((-0.020, -0.238, 0.092), {"Tail": 1.0}),
        add_v((-0.032, -0.230, 0.086), {"Tail": 1.0}),
        add_v((-0.018, -0.236, 0.080), {"Tail": 1.0}),
        add_v(( 0.000, -0.242, 0.080), {"Tail": 1.0}),
        add_v(( 0.018, -0.236, 0.080), {"Tail": 1.0}),
        add_v(( 0.032, -0.230, 0.086), {"Tail": 1.0}),
        add_v(( 0.020, -0.238, 0.092), {"Tail": 1.0}),
    ]
    r0_b = rings[0]
    for k in range(8):
        kn = (k + 1) % 8
        add_f(
            [tail_mid[k], r0_b[k], r0_b[kn], tail_mid[kn]],
            [
                uv_rect_lerp(0.15 + 0.08 * k, 0.45, *REG_TAIL),
                uv_rect_lerp(0.15 + 0.08 * k, 0.12, *REG_TAIL),
                uv_rect_lerp(0.15 + 0.08 * kn, 0.12, *REG_TAIL),
                uv_rect_lerp(0.15 + 0.08 * kn, 0.45, *REG_TAIL),
            ],
            smooth=True,
        )
        add_f(
            [tail_tip[k], tail_mid[k], tail_mid[kn], tail_tip[kn]],
            [
                uv_rect_lerp(0.15 + 0.08 * k, 0.92, *REG_TAIL),
                uv_rect_lerp(0.15 + 0.08 * k, 0.45, *REG_TAIL),
                uv_rect_lerp(0.15 + 0.08 * kn, 0.45, *REG_TAIL),
                uv_rect_lerp(0.15 + 0.08 * kn, 0.92, *REG_TAIL),
            ],
            smooth=True,
        )
    tail_end_c = add_v((0.0, -0.242, 0.086), {"Tail": 1.0})
    for k in range(8):
        kn = (k + 1) % 8
        add_f([tail_end_c, tail_tip[k], tail_tip[kn]], [uv_rect_lerp(0.5, 0.95, *REG_TAIL)] * 3, smooth=False)

    # ---------------------------------------------------------------------
    # D. ALAS PLEGADAS SUAVES EN FORMA DE GOTA + DOBLE BARRA NEGRA NÍTIDA
    # ---------------------------------------------------------------------
    for sx, w_bone in [(-1.0, "Wing.L"), (1.0, "Wing.R")]:
        w_sh = {w_bone: 0.72, "Chest": 0.28}
        w_fl = {w_bone: 1.0}

        # 6 estaciones a lo largo del ala para que la doble barra negra no se deforme por baja subdivisión
        # y el contorno trasero se pegue en gota suave al cuerpo (sin esquinas cuadradas en Back View!)
        w_spec = [
            # (y_off, x_in,  x_out, z_top, z_out_hi, z_out_lo, z_in_lo, wts)
            ( 0.050, 0.044, 0.072, 0.208, 0.184,    0.130,    0.126,   w_sh),
            (-0.005, 0.050, 0.084, 0.198, 0.168,    0.104,    0.114,   w_fl),
            (-0.058, 0.044, 0.078, 0.182, 0.154,    0.098,    0.110,   w_fl),
            (-0.108, 0.034, 0.064, 0.162, 0.140,    0.102,    0.112,   w_fl),
            (-0.156, 0.022, 0.044, 0.144, 0.132,    0.110,    0.118,   w_fl),
            (-0.190, 0.014, 0.028, 0.132, 0.126,    0.116,    0.120,   w_fl),
        ]
        w_rings = []
        w_coords = []
        for (wy, xin, xout, zt, zoh, zol, zil, wts) in w_spec:
            coords = [
                (sx * xin,  wy, zt),
                (sx * xout, wy, zoh),
                (sx * xout, wy, zol),
                (sx * xin,  wy, zil),
            ]
            w_rings.append([add_v(c, wts) for c in coords])
            w_coords.append(coords)

        w_tip_co = (sx * 0.018, -0.218, 0.126)
        w_tip = add_v(w_tip_co, w_fl)

        for ri in range(len(w_rings) - 1):
            ra, rb = w_rings[ri], w_rings[ri + 1]
            ca, cb = w_coords[ri], w_coords[ri + 1]
            for k in range(4):
                kn = (k + 1) % 4
                uvs = [
                    wing_bar_uv(ca[k][1], ca[k][2]),
                    wing_bar_uv(cb[k][1], cb[k][2]),
                    wing_bar_uv(cb[kn][1], cb[kn][2]),
                    wing_bar_uv(ca[kn][1], ca[kn][2]),
                ]
                if sx < 0:
                    add_f([ra[k], rb[k], rb[kn], ra[kn]], uvs, smooth=True)
                else:
                    add_f([ra[kn], rb[kn], rb[k], ra[k]], [uvs[3], uvs[2], uvs[1], uvs[0]], smooth=True)

        uv_cap = [wing_bar_uv(w_coords[0][k][1], w_coords[0][k][2]) for k in range(4)]
        if sx < 0:
            add_f([w_rings[0][3], w_rings[0][2], w_rings[0][1], w_rings[0][0]], [uv_cap[3], uv_cap[2], uv_cap[1], uv_cap[0]], smooth=True)
        else:
            add_f([w_rings[0][0], w_rings[0][1], w_rings[0][2], w_rings[0][3]], uv_cap, smooth=True)

        uv_tip = wing_bar_uv(w_tip_co[1], w_tip_co[2])
        for k in range(4):
            kn = (k + 1) % 4
            uva = wing_bar_uv(w_coords[-1][k][1], w_coords[-1][k][2])
            uvb = wing_bar_uv(w_coords[-1][kn][1], w_coords[-1][kn][2])
            if sx < 0:
                add_f([w_rings[-1][k], w_tip, w_rings[-1][kn]], [uva, uv_tip, uvb], smooth=True)
            else:
                add_f([w_rings[-1][kn], w_tip, w_rings[-1][k]], [uvb, uv_tip, uva], smooth=True)

    # ---------------------------------------------------------------------
    # E. PATAS CORTAS Y FIRMES ROJO-CORAL (4.4 cm) + MUSLOS CORTOS INTEGRADOS
    # ---------------------------------------------------------------------
    for sx, leg_b, foot_b in [(-1.0, "Leg.L", "Foot.L"), (1.0, "Leg.R", "Foot.R")]:
        lx = sx * 0.036
        shank_rings = [
            (0.094, -0.016, 0.024, {leg_b: 0.60, "Hips": 0.40}, REG_BELLY),
            (0.056, -0.024, 0.011, {leg_b: 0.92, "Hips": 0.08}, REG_BELLY),
            (0.053, -0.024, 0.008, {leg_b: 1.0},                REG_LEG),
            (0.032, -0.016, 0.0075,{leg_b: 0.85, foot_b: 0.15}, REG_LEG),
            (0.011, -0.006, 0.0075,{foot_b: 0.80, leg_b: 0.20}, REG_LEG),
        ]
        s_rings = []
        for sz, sy, rad, wts, _reg in shank_rings:
            s_rings.append([
                add_v((lx - rad, sy - rad, sz), wts),
                add_v((lx - rad, sy + rad, sz), wts),
                add_v((lx + rad, sy + rad, sz), wts),
                add_v((lx + rad, sy - rad, sz), wts),
            ])
        for ri in range(len(s_rings) - 1):
            ra, rb = s_rings[ri], s_rings[ri + 1]
            reg = shank_rings[ri + 1][4]
            uv_s = [
                uv_rect_lerp(0.25, 0.15, *reg),
                uv_rect_lerp(0.25, 0.85, *reg),
                uv_rect_lerp(0.75, 0.85, *reg),
                uv_rect_lerp(0.75, 0.15, *reg),
            ]
            for s in range(4):
                sn = (s + 1) % 4
                add_f([ra[s], rb[s], rb[sn], ra[sn]], uv_s, smooth=(ri < 2))

        ank_y = -0.006
        toes_spec = [
            (sx * 0.000,  0.054),
            (sx * -0.026, 0.040),
            (sx *  0.026, 0.040),
            (sx *  0.000,-0.038),
        ]
        for dx, dy in toes_spec:
            d_len = math.hypot(dx, dy)
            px_n = (-dy / d_len) * 0.0054
            py_n = ( dx / d_len) * 0.0054
            b0 = add_v((lx - px_n, ank_y - py_n, 0.011), {foot_b: 1.0})
            b1 = add_v((lx + px_n, ank_y + py_n, 0.011), {foot_b: 1.0})
            b2 = add_v((lx + px_n, ank_y + py_n, 0.000), {foot_b: 1.0})
            b3 = add_v((lx - px_n, ank_y - py_n, 0.000), {foot_b: 1.0})
            tip_t = add_v((lx + dx, ank_y + dy, 0.004), {foot_b: 1.0})
            tip_b = add_v((lx + dx, ank_y + dy, 0.000), {foot_b: 1.0})

            c_uv_quad = [
                uv_rect_lerp(0.2, 0.2, *REG_LEG),
                uv_rect_lerp(0.8, 0.2, *REG_LEG),
                uv_rect_lerp(0.8, 0.9, *REG_LEG),
                uv_rect_lerp(0.2, 0.9, *REG_LEG),
            ]
            c_uv_tri = [
                uv_rect_lerp(0.2, 0.2, *REG_LEG),
                uv_rect_lerp(0.8, 0.2, *REG_LEG),
                uv_rect_lerp(0.5, 0.9, *REG_LEG),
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

    print(f"[pigeon] Malla PSX v3 creada: {len(mesh_data.vertices)} vértices, {len(mesh_data.polygons)} triángulos")
    return mesh_obj


def build_armature(mesh_obj: bpy.types.Object) -> bpy.types.Object:
    arm_data = bpy.data.armatures.new("PigeonArmature")
    arm_obj = bpy.data.objects.new("PigeonArmature", arm_data)
    bpy.context.collection.objects.link(arm_obj)
    bpy.context.view_layer.objects.active = arm_obj
    bpy.ops.object.mode_set(mode='EDIT')
    eb = arm_data.edit_bones

    bones_def = {
        "Root":   (Vector((0.0, 0.0, 0.0)),         Vector((0.0, 0.09, 0.0)),         None),
        "Hips":   (Vector((0.0, -0.05, 0.130)),     Vector((0.0, 0.00, 0.145)),       "Root"),
        "Spine":  (Vector((0.0, 0.00, 0.145)),      Vector((0.0, 0.04, 0.165)),       "Hips"),
        "Chest":  (Vector((0.0, 0.04, 0.165)),      Vector((0.0, 0.08, 0.195)),       "Spine"),
        "Neck":   (Vector((0.0, 0.08, 0.195)),      Vector((0.0, 0.10, 0.238)),       "Chest"),
        "Head":   (Vector((0.0, 0.10, 0.238)),      Vector((0.0, 0.16, 0.235)),       "Neck"),
        "Jaw":    (Vector((0.0, 0.13, 0.232)),      Vector((0.0, 0.165, 0.228)),      "Head"),
        "Tail":   (Vector((0.0, -0.14, 0.120)),     Vector((0.0, -0.24, 0.088)),      "Hips"),
        "Wing.L": (Vector((-0.052, 0.025, 0.180)),  Vector((-0.052, -0.145, 0.132)),  "Chest"),
        "Wing.R": (Vector(( 0.052, 0.025, 0.180)),  Vector(( 0.052, -0.145, 0.132)),  "Chest"),
        "Leg.L":  (Vector((-0.036, -0.018, 0.088)), Vector((-0.036, -0.006, 0.011)),  "Hips"),
        "Foot.L": (Vector((-0.036, -0.006, 0.011)), Vector((-0.036,  0.044, 0.004)),  "Leg.L"),
        "Leg.R":  (Vector(( 0.036, -0.018, 0.088)), Vector(( 0.036, -0.006, 0.011)),  "Hips"),
        "Foot.R": (Vector(( 0.036, -0.006, 0.011)), Vector(( 0.036,  0.044, 0.004)),  "Leg.R"),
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
            bob_z = abs(math.sin(p)) * 0.008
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
        keys = [
            (0,  -22.0, -28.0, -20.0,   0.0),
            (4,  -42.0, -52.0, -34.0, -18.0),
            (8,  -24.0, -30.0, -20.0,   0.0),
            (13, -44.0, -54.0, -34.0, -20.0),
            (18, -22.0, -28.0, -18.0,   0.0),
            (23, -40.0, -48.0, -30.0, -16.0),
            (30, -22.0, -28.0, -20.0,   0.0),
        ]
        for f, chest_p, neck_p, head_p, jaw_p in keys:
            reset_pose(arm)
            set_bone_pose(arm, "Chest", f, rot_deg=(chest_p, 0.0, 0.0))
            set_bone_pose(arm, "Neck", f, rot_deg=(neck_p, 0.0, 0.0))
            set_bone_pose(arm, "Head", f, rot_deg=(head_p, 0.0, 0.0))
            set_bone_pose(arm, "Jaw", f, rot_deg=(jaw_p, 0.0, 0.0))
            set_bone_pose(arm, "Tail", f, rot_deg=(16.0, 0.0, 0.0))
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
    extract_clean_atlas(REF_IMAGE_PATH, OUT_PNG)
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
    print(f">>> GLB DE LA PALOMA PSX v3 EXPORTADO EN: {OUT_GLB} <<<")


if __name__ == "__main__":
    main()
