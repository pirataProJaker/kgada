"""
Generador procedural del Cuervo PSX (assets/fauna/crow/psx_crow.glb + psx_crow_albedo.png)
para el Motor de Fauna VAT (FaunaEngine), reconstruido fielmente a partir de las 5 vistas
y el atlas de la referencia.

Características principales:
- Silueta estilizada de córvido PSX: plumaje negro-pizarra con reflejos azulados/grisáceos,
  cabeza compacta integrada al cuello/pecho, ojos planos 2D con parpadeo en shader, y pico
  cónico recto grisáceo con mandíbula inferior articulada (Jaw).
- Alas afiladas plegadas a los flancos (Wing.L / Wing.R) sobresaliendo sobre la base de la
  cola en abanico (Tail), y patas esbeltas anguladas gris-pizarra con 4 dedos planos en z = 0.0.
- 9 animaciones en NLA tracks a 24 FPS:
  idle, walk, run, eat, caw, hurt, death, fly (vuelo con aleteo horizontal) y glide (planeo).
"""

import math
import os
import bpy
import bmesh
import numpy as np
from mathutils import Vector, Euler

REF_IMAGE_PATH = r"C:\Users\Eduardo Contreras\.gemini\antigravity\brain\ece418a1-829b-4e5d-b73e-95a37691e52c\.user_uploaded\media_1796354244235_a582bd8a.jpg"
PROJECT_DIR = r"C:\Users\Eduardo Contreras\Documents\play-sector-x"
OUT_DIR = os.path.join(PROJECT_DIR, "assets", "fauna", "crow")
OUT_PNG = os.path.join(OUT_DIR, "psx_crow_albedo.png")
OUT_GLB = os.path.join(OUT_DIR, "psx_crow.glb")

os.makedirs(OUT_DIR, exist_ok=True)


def extract_clean_atlas(ref_path: str, out_png: str) -> str:
    img = bpy.data.images.load(ref_path)
    w, h = img.size
    px = np.array(img.pixels[:], dtype=np.float32).reshape((h, w, 4))[::-1]

    # Cuadrado inferior derecho del atlas del cuervo en la lámina de referencia
    x0, x1 = 753, 1007
    y0, y1 = 355, 650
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

    # Evitar sangrado negro en los bordes exteriores
    out[0, :, :3] = out[1, :, :3]
    out[-1, :, :3] = out[-2, :, :3]
    out[:, 0, :3] = out[:, 1, :3]
    out[:, -1, :3] = out[:, -2, :3]

    # Muestrear tono gris-pizarra oscuro de la cabeza para limpiar ojo pintado y párpado GPU
    head_plumage = np.median(out[2:6, 4:10, :3], axis=(0, 1))

    # Limpiar el ojo pintado original en la zona facial superior izquierda (r=4..11, c=11..20)
    for r in range(4, 12):
        for c in range(10, 21):
            pix = out[r, c, :3]
            if float(pix.mean()) < 0.11:
                out[r, c, :3] = head_plumage

    # Esquina superior izquierda 4x2 reservada para los ojos planos 2D + parpadeo en shader:
    # - c=0..1, r=0..1: negro brillante ojo plano 2D (UV.x < 0.032, UV.y < 0.032)
    # - c=2..3, r=0..1: plumaje pizarra de párpado (muestreado en vec2(0.047, 0.015))
    out[0:2, 0:2, :3] = np.array([0.025, 0.025, 0.03], dtype=np.float32)
    out[0:2, 2:4, :3] = head_plumage

    out_img = bpy.data.images.new("psx_crow_albedo", width=size, height=size, alpha=True)
    out_img.pixels = out[::-1].flatten().tolist()
    out_img.filepath_raw = out_png
    out_img.file_format = 'PNG'
    out_img.save()
    print(f"[crow] Atlas 64x64 guardado en {out_png} (head_plumage={head_plumage.round(3).tolist()})")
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


def build_crow_mesh(tex_img) -> bpy.types.Object:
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

    # Regiones UV del atlas 64x64 del cuervo (plumaje oscuro iridiscente uniforme)
    REG_HEAD = (0.04, 0.30, 0.12, 0.34)   # Cabeza y cuello pizarra-negro oscuro
    REG_BEAK = (0.38, 0.60, 0.11, 0.20)   # Pico grisáceo cónico limpio con luz dorsal
    REG_BODY = (0.08, 0.58, 0.44, 0.70)   # Pecho y dorso emplumado oscuro moteado (sin franja clara)
    REG_WING = (0.08, 0.68, 0.41, 0.72)   # Alas con plumas diagonales oscuras y reflejos pizarra
    REG_TAIL = (0.78, 0.96, 0.08, 0.66)   # Plumas de cola largas oscuras
    REG_LEG  = (0.44, 0.56, 0.79, 0.96)   # Patas y dedos gris-pizarra

    # ---------------------------------------------------------------------
    # A. CUERPO + CUELLO + CABEZA CONTINUOS (silueta ágil de córvido, h ~ 0.345m)
    #    Orientación Blender: +Y adelante, -Y atrás, +Z arriba, suelo z = 0.0
    # ---------------------------------------------------------------------
    body_stations = [
        # y_bl,   z_top, z_up,  z_mid, z_low, z_bot, w_up,  w_mid, w_low, un_tex, weights
        (-0.118,  0.206, 0.196, 0.168, 0.142, 0.132, 0.030, 0.046, 0.030, 0.95, {"Hips": 0.70, "Tail": 0.30}),
        (-0.055,  0.252, 0.238, 0.192, 0.144, 0.126, 0.056, 0.078, 0.054, 0.75, {"Hips": 0.75, "Spine": 0.25}),
        ( 0.022,  0.292, 0.276, 0.222, 0.158, 0.136, 0.064, 0.084, 0.060, 0.52, {"Spine": 0.55, "Chest": 0.45}),
        ( 0.082,  0.308, 0.294, 0.246, 0.196, 0.178, 0.052, 0.068, 0.048, 0.30, {"Chest": 0.70, "Neck": 0.30}),
        ( 0.114,  0.344, 0.334, 0.298, 0.256, 0.240, 0.034, 0.044, 0.034, 0.16, {"Neck": 0.35, "Head": 0.65}),
        ( 0.150,  0.334, 0.324, 0.298, 0.268, 0.256, 0.024, 0.034, 0.024, 0.05, {"Head": 1.0}),
    ]

    rings = []
    for (y_bl, zt, zu, zm, zl, zb, wu, wm, wl, _un, wts) in body_stations:
        pts = [
            add_v(( 0.0, y_bl, zt), wts), # 0 top
            add_v((-wu,  y_bl, zu), wts), # 1 up L
            add_v((-wm,  y_bl, zm), wts), # 2 mid L
            add_v((-wl,  y_bl, zl), wts), # 3 low L
            add_v(( 0.0, y_bl, zb), wts), # 4 bottom
            add_v(( wl,  y_bl, zl), wts), # 5 low R
            add_v(( wm,  y_bl, zm), wts), # 6 mid R
            add_v(( wu,  y_bl, zu), wts), # 7 up R
        ]
        rings.append(pts)

    seg_vn = [0.08, 0.22, 0.45, 0.72, 0.92, 0.72, 0.45, 0.22]
    for r in range(len(rings) - 1):
        r0, r1 = rings[r], rings[r + 1]
        un0, un1 = body_stations[r][9], body_stations[r + 1][9]
        reg = REG_HEAD if r >= 3 else REG_BODY
        for k in range(8):
            kn = (k + 1) % 8
            add_f(
                [r0[k], r1[k], r1[kn], r0[kn]],
                [
                    uv_rect_lerp(un0, seg_vn[k], *reg),
                    uv_rect_lerp(un1, seg_vn[k], *reg),
                    uv_rect_lerp(un1, seg_vn[kn], *reg),
                    uv_rect_lerp(un0, seg_vn[kn], *reg),
                ],
                smooth=True,
            )

    # Cierre frontal de la cara detrás del pico
    face_c = add_v((0.0, 0.172, 0.296), {"Head": 1.0})
    r_front = rings[-1]
    for k in range(8):
        kn = (k + 1) % 8
        add_f(
            [face_c, r_front[kn], r_front[k]],
            [uv_rect_lerp(0.25, 0.45, *REG_HEAD)] * 3,
            smooth=True,
        )

    # ---------------------------------------------------------------------
    # B. PICO CÓNICO RECTO GRISÁCEO (mandíbula superior + inferior Jaw)
    # ---------------------------------------------------------------------
    bk_uv_top = [
        uv_rect_lerp(0.10, 0.15, *REG_BEAK),
        uv_rect_lerp(0.90, 0.15, *REG_BEAK),
        uv_rect_lerp(0.90, 0.55, *REG_BEAK),
        uv_rect_lerp(0.10, 0.55, *REG_BEAK),
    ]
    bk_uv_bot = [
        uv_rect_lerp(0.10, 0.55, *REG_BEAK),
        uv_rect_lerp(0.90, 0.55, *REG_BEAK),
        uv_rect_lerp(0.90, 0.90, *REG_BEAK),
        uv_rect_lerp(0.10, 0.90, *REG_BEAK),
    ]
    # Raíz hundida en la cara (y=+0.156)
    bk0_t = add_v(( 0.000, 0.156, 0.322), {"Head": 1.0})
    bk0_l = add_v((-0.017, 0.156, 0.292), {"Head": 1.0})
    bk0_b = add_v(( 0.000, 0.156, 0.284), {"Head": 1.0})
    bk0_r = add_v(( 0.017, 0.156, 0.292), {"Head": 1.0})

    # Sección media del pico recto (y=+0.214)
    bk1_t = add_v(( 0.000, 0.214, 0.296), {"Head": 1.0})
    bk1_l = add_v((-0.009, 0.214, 0.278), {"Head": 1.0})
    bk1_b = add_v(( 0.000, 0.214, 0.274), {"Head": 1.0})
    bk1_r = add_v(( 0.009, 0.214, 0.278), {"Head": 1.0})

    # Punta afilada recta ligeramente descendente (y=+0.268, z=0.256)
    bk_tip = add_v((0.000, 0.268, 0.256), {"Head": 1.0})

    bk_r0 = [bk0_t, bk0_l, bk0_b, bk0_r]
    bk_r1 = [bk1_t, bk1_l, bk1_b, bk1_r]
    for s in range(4):
        sn = (s + 1) % 4
        add_f([bk_r0[s], bk_r1[s], bk_r1[sn], bk_r0[sn]], bk_uv_top, smooth=True)
        add_f([bk_r1[s], bk_tip, bk_r1[sn]], bk_uv_top[:3], smooth=True)

    # Mandíbula inferior articulada (Jaw) encajada limpia bajo el pico superior
    jw_l   = add_v((-0.014, 0.156, 0.288), {"Jaw": 1.0})
    jw_r   = add_v(( 0.014, 0.156, 0.288), {"Jaw": 1.0})
    jw_b   = add_v(( 0.000, 0.156, 0.268), {"Jaw": 1.0})
    jw_tip = add_v(( 0.000, 0.252, 0.259), {"Jaw": 1.0})
    add_f([jw_l, jw_b, jw_tip], bk_uv_bot[:3], smooth=True)
    add_f([jw_b, jw_r, jw_tip], bk_uv_bot[:3], smooth=True)
    add_f([jw_r, jw_l, jw_tip], bk_uv_bot[:3], smooth=False)

    # Ojos planos 2D sin huesos (esquina 2x2 reservada para parpadeo automático en GPU)
    for sx in (-1.0, 1.0):
        cx = sx * 0.036
        cy = 0.132
        cz = 0.310
        hw = 0.0062
        hh = 0.0062
        tx = sx * 0.26
        ty = -0.96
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
    # C. COLA EN ABANICO / CUÑA (extendida atrás-abajo bajo las puntas de alas)
    # ---------------------------------------------------------------------
    tail_mid = [
        add_v(( 0.000, -0.192, 0.166), {"Tail": 1.0}),
        add_v((-0.026, -0.192, 0.162), {"Tail": 1.0}),
        add_v((-0.040, -0.190, 0.146), {"Tail": 1.0}),
        add_v((-0.026, -0.188, 0.134), {"Tail": 1.0}),
        add_v(( 0.000, -0.188, 0.132), {"Tail": 1.0}),
        add_v(( 0.026, -0.188, 0.134), {"Tail": 1.0}),
        add_v(( 0.040, -0.190, 0.146), {"Tail": 1.0}),
        add_v(( 0.026, -0.192, 0.162), {"Tail": 1.0}),
    ]
    tail_tip = [
        add_v(( 0.000, -0.296, 0.102), {"Tail": 1.0}),
        add_v((-0.030, -0.288, 0.102), {"Tail": 1.0}),
        add_v((-0.052, -0.274, 0.094), {"Tail": 1.0}),
        add_v((-0.028, -0.282, 0.086), {"Tail": 1.0}),
        add_v(( 0.000, -0.292, 0.086), {"Tail": 1.0}),
        add_v(( 0.028, -0.282, 0.086), {"Tail": 1.0}),
        add_v(( 0.052, -0.274, 0.094), {"Tail": 1.0}),
        add_v(( 0.030, -0.288, 0.102), {"Tail": 1.0}),
    ]
    r0_b = rings[0]
    for k in range(8):
        kn = (k + 1) % 8
        add_f(
            [tail_mid[k], r0_b[k], r0_b[kn], tail_mid[kn]],
            [
                uv_rect_lerp(0.15 + 0.08 * k, 0.50, *REG_TAIL),
                uv_rect_lerp(0.15 + 0.08 * k, 0.12, *REG_TAIL),
                uv_rect_lerp(0.15 + 0.08 * kn, 0.12, *REG_TAIL),
                uv_rect_lerp(0.15 + 0.08 * kn, 0.50, *REG_TAIL),
            ],
            smooth=True,
        )
        add_f(
            [tail_tip[k], tail_mid[k], tail_mid[kn], tail_tip[kn]],
            [
                uv_rect_lerp(0.15 + 0.08 * k, 0.92, *REG_TAIL),
                uv_rect_lerp(0.15 + 0.08 * k, 0.50, *REG_TAIL),
                uv_rect_lerp(0.15 + 0.08 * kn, 0.50, *REG_TAIL),
                uv_rect_lerp(0.15 + 0.08 * kn, 0.92, *REG_TAIL),
            ],
            smooth=True,
        )
    tail_end_c = add_v((0.0, -0.276, 0.106), {"Tail": 1.0})
    for k in range(8):
        kn = (k + 1) % 8
        add_f([tail_end_c, tail_tip[k], tail_tip[kn]], [uv_rect_lerp(0.5, 0.95, *REG_TAIL)] * 3, smooth=False)

    # ---------------------------------------------------------------------
    # D. ALAS AFILADAS PLEGADAS (Wing.L / Wing.R) CON PERFIL LIMPIO PARA VUELO
    # ---------------------------------------------------------------------
    for sx, w_bone in [(-1.0, "Wing.L"), (1.0, "Wing.R")]:
        w_sh = {w_bone: 0.72, "Chest": 0.28}
        w_fl = {w_bone: 1.0}

        # Anillo 0: hombro delantero pegado al torso (y=+0.055)
        w0 = [
            add_v((sx * 0.052,  0.055, 0.278), w_sh),
            add_v((sx * 0.084,  0.048, 0.246), w_sh),
            add_v((sx * 0.086,  0.044, 0.188), w_sh),
            add_v((sx * 0.056,  0.050, 0.178), w_sh),
        ]
        # Anillo 1: cresta angular del hombro/codo (y=-0.025)
        w1 = [
            add_v((sx * 0.054, -0.025, 0.274), w_fl),
            add_v((sx * 0.106, -0.030, 0.228), w_fl),
            add_v((sx * 0.104, -0.036, 0.132), w_fl),
            add_v((sx * 0.064, -0.030, 0.152), w_fl),
        ]
        # Anillo 2: medias primarias (y=-0.120)
        w2 = [
            add_v((sx * 0.038, -0.120, 0.224), w_fl),
            add_v((sx * 0.086, -0.126, 0.188), w_fl),
            add_v((sx * 0.084, -0.132, 0.128), w_fl),
            add_v((sx * 0.048, -0.124, 0.146), w_fl),
        ]
        # Anillo 3: remiges afilándose hacia la punta (y=-0.185)
        w3 = [
            add_v((sx * 0.034, -0.185, 0.182), w_fl),
            add_v((sx * 0.062, -0.190, 0.168), w_fl),
            add_v((sx * 0.060, -0.194, 0.138), w_fl),
            add_v((sx * 0.038, -0.188, 0.148), w_fl),
        ]
        # Punta afilada sobre la cola (y=-0.242, z=0.146)
        w_tip = add_v((sx * 0.048, -0.242, 0.146), w_fl)

        w_rings = [w0, w1, w2, w3]
        for ri in range(len(w_rings) - 1):
            ra, rb = w_rings[ri], w_rings[ri + 1]
            un0 = ri / 3.2
            un1 = (ri + 1) / 3.2
            for k in range(4):
                kn = (k + 1) % 4
                vn0 = 0.12 + 0.24 * k
                vn1 = 0.12 + 0.24 * kn
                uvs = [
                    uv_rect_lerp(un0, vn0, *REG_WING),
                    uv_rect_lerp(un1, vn0, *REG_WING),
                    uv_rect_lerp(un1, vn1, *REG_WING),
                    uv_rect_lerp(un0, vn1, *REG_WING),
                ]
                if sx < 0:
                    add_f([ra[k], rb[k], rb[kn], ra[kn]], uvs, smooth=True)
                else:
                    add_f([ra[kn], rb[kn], rb[k], ra[k]], [uvs[3], uvs[2], uvs[1], uvs[0]], smooth=True)

        uv_cap = [uv_rect_lerp(0.15, 0.2, *REG_WING)] * 4
        if sx < 0:
            add_f([w0[3], w0[2], w0[1], w0[0]], uv_cap, smooth=True)
        else:
            add_f([w0[0], w0[1], w0[2], w0[3]], uv_cap, smooth=True)

        for k in range(4):
            kn = (k + 1) % 4
            uv_t = [
                uv_rect_lerp(0.82, 0.3, *REG_WING),
                uv_rect_lerp(0.82, 0.6, *REG_WING),
                uv_rect_lerp(0.98, 0.8, *REG_WING),
            ]
            if sx < 0:
                add_f([w3[k], w_tip, w3[kn]], [uv_t[0], uv_t[2], uv_t[1]], smooth=True)
            else:
                add_f([w3[kn], w_tip, w3[k]], [uv_t[1], uv_t[2], uv_t[0]], smooth=True)

    # ---------------------------------------------------------------------
    # E. PATAS ESBELTAS ANGULADAS DE CÓRVIDO + 4 DEDOS PLANOS EN z=0.0
    # ---------------------------------------------------------------------
    for sx, leg_b, foot_b in [(-1.0, "Leg.L", "Foot.L"), (1.0, "Leg.R", "Foot.R")]:
        lx = sx * 0.044
        shank_rings = [
            # z,     y_off, rad,   weights,                       reg
            (0.150, -0.010, 0.028, {leg_b: 0.60, "Hips": 0.40}, REG_BODY), # muslo emplumado sup
            (0.086, -0.028, 0.011, {leg_b: 0.92, "Hips": 0.08}, REG_BODY), # rodilla/corvejón atrás
            (0.082, -0.028, 0.009, {leg_b: 1.0},                REG_LEG),  # tope tarso desnudo
            (0.046, -0.014, 0.008, {leg_b: 0.85, foot_b: 0.15}, REG_LEG),  # tarso inclinado adelante
            (0.013,  0.002, 0.008, {foot_b: 0.80, leg_b: 0.20}, REG_LEG),  # tobillo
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
                uv_rect_lerp(0.2, 0.1, *reg),
                uv_rect_lerp(0.2, 0.9, *reg),
                uv_rect_lerp(0.8, 0.9, *reg),
                uv_rect_lerp(0.8, 0.1, *reg),
            ]
            for s in range(4):
                sn = (s + 1) % 4
                add_f([ra[s], rb[s], rb[sn], ra[sn]], uv_s, smooth=(ri < 2))

        ank_y = 0.002
        toes_spec = [
            (sx * 0.000,  0.058), # dedo central largo
            (sx * -0.028, 0.044), # dedo interno
            (sx *  0.028, 0.044), # dedo externo
            (sx *  0.000,-0.042), # espolón trasero largo
        ]
        for dx, dy in toes_spec:
            d_len = math.hypot(dx, dy)
            px_n = (-dy / d_len) * 0.0052
            py_n = ( dx / d_len) * 0.0052
            b0 = add_v((lx - px_n, ank_y - py_n, 0.012), {foot_b: 1.0})
            b1 = add_v((lx + px_n, ank_y + py_n, 0.012), {foot_b: 1.0})
            b2 = add_v((lx + px_n, ank_y + py_n, 0.000), {foot_b: 1.0})
            b3 = add_v((lx - px_n, ank_y - py_n, 0.000), {foot_b: 1.0})
            tip_t = add_v((lx + dx, ank_y + dy, 0.004), {foot_b: 1.0})
            tip_b = add_v((lx + dx, ank_y + dy, 0.000), {foot_b: 1.0})

            c_uv_quad = [
                uv_rect_lerp(0.2, 0.1, *REG_LEG),
                uv_rect_lerp(0.8, 0.1, *REG_LEG),
                uv_rect_lerp(0.8, 0.95, *REG_LEG),
                uv_rect_lerp(0.2, 0.95, *REG_LEG),
            ]
            c_uv_tri = [
                uv_rect_lerp(0.2, 0.1, *REG_LEG),
                uv_rect_lerp(0.8, 0.1, *REG_LEG),
                uv_rect_lerp(0.5, 0.95, *REG_LEG),
            ]
            add_f([b0, b1, tip_t], c_uv_tri, smooth=False)
            add_f([b1, b2, tip_b, tip_t], c_uv_quad, smooth=False)
            add_f([b3, b0, tip_t, tip_b], c_uv_quad, smooth=False)
            add_f([b2, b3, tip_b], c_uv_tri, smooth=False)

    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bmesh.ops.triangulate(bm, faces=bm.faces[:])

    mesh_data = bpy.data.meshes.new("CrowMesh")
    bm.to_mesh(mesh_data)
    bm.free()

    mesh_obj = bpy.data.objects.new("CrowMesh", mesh_data)
    bpy.context.collection.objects.link(mesh_obj)

    for bname in bone_names:
        mesh_obj.vertex_groups.new(name=bname)

    mat = bpy.data.materials.new("CrowPSXMat")
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()
    bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
    bsdf.inputs["Roughness"].default_value = 0.88
    tex_node = nt.nodes.new("ShaderNodeTexImage")
    tex_node.image = tex_img
    tex_node.interpolation = 'Closest'
    out_node = nt.nodes.new("ShaderNodeOutputMaterial")
    nt.links.new(tex_node.outputs["Color"], bsdf.inputs["Base Color"])
    nt.links.new(bsdf.outputs["BSDF"], out_node.inputs["Surface"])
    mesh_obj.data.materials.append(mat)

    print(f"[crow] Malla PSX creada: {len(mesh_data.vertices)} vértices, {len(mesh_data.polygons)} triángulos")
    return mesh_obj


def build_armature(mesh_obj: bpy.types.Object) -> bpy.types.Object:
    arm_data = bpy.data.armatures.new("CrowArmature")
    arm_obj = bpy.data.objects.new("CrowArmature", arm_data)
    bpy.context.collection.objects.link(arm_obj)
    bpy.context.view_layer.objects.active = arm_obj
    bpy.ops.object.mode_set(mode='EDIT')
    eb = arm_data.edit_bones

    bones_def = {
        "Root":   (Vector((0.0, 0.0, 0.0)),         Vector((0.0, 0.10, 0.0)),         None),
        "Hips":   (Vector((0.0, -0.05, 0.18)),      Vector((0.0, 0.01, 0.20)),        "Root"),
        "Spine":  (Vector((0.0, 0.01, 0.20)),       Vector((0.0, 0.06, 0.23)),        "Hips"),
        "Chest":  (Vector((0.0, 0.06, 0.23)),       Vector((0.0, 0.10, 0.26)),        "Spine"),
        "Neck":   (Vector((0.0, 0.10, 0.26)),       Vector((0.0, 0.13, 0.30)),        "Chest"),
        "Head":   (Vector((0.0, 0.13, 0.30)),       Vector((0.0, 0.21, 0.29)),        "Neck"),
        "Jaw":    (Vector((0.0, 0.16, 0.28)),       Vector((0.0, 0.24, 0.26)),        "Head"),
        "Tail":   (Vector((0.0, -0.115, 0.17)),     Vector((0.0, -0.275, 0.11)),      "Hips"),
        "Wing.L": (Vector((-0.062, 0.025, 0.245)),  Vector((-0.062, -0.155, 0.185)),  "Chest"),
        "Wing.R": (Vector(( 0.062, 0.025, 0.245)),  Vector(( 0.062, -0.155, 0.185)),  "Chest"),
        "Leg.L":  (Vector((-0.044, -0.015, 0.135)), Vector((-0.044,  0.002, 0.013)),  "Hips"),
        "Foot.L": (Vector((-0.044,  0.002, 0.013)), Vector((-0.044,  0.056, 0.004)),  "Leg.L"),
        "Leg.R":  (Vector(( 0.044, -0.015, 0.135)), Vector(( 0.044,  0.002, 0.013)),  "Hips"),
        "Foot.R": (Vector(( 0.044,  0.002, 0.013)), Vector(( 0.044,  0.056, 0.004)),  "Leg.R"),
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
        print(f"[crow] Acción '{name}' creada (frames 0..{frame_end})")

    def wing_yxz_to_xyz_deg(rx_deg: float, ry_deg: float, rz_deg: float, prev_eul=None):
        q = Euler((math.radians(rx_deg), math.radians(ry_deg), math.radians(rz_deg)), 'YXZ').to_quaternion()
        eul = q.to_euler('XYZ', prev_eul) if prev_eul is not None else q.to_euler('XYZ')
        return eul, (math.degrees(eul.x), math.degrees(eul.y), math.degrees(eul.z))

    # 1. IDLE: atento, ladea la cabeza con curiosidad y balancea suavemente la cola
    def anim_idle(arm, end_f):
        frames = list(range(0, end_f, 4)) + [end_f]
        for f in frames:
            t = (f / float(end_f)) * math.tau
            reset_pose(arm)
            set_bone_pose(arm, "Chest", f, rot_deg=(math.sin(t) * 1.5, 0.0, 0.0), loc=(0.0, 0.0, math.sin(t) * 0.003))
            set_bone_pose(arm, "Head", f, rot_deg=(math.sin(t * 2.0) * 5.0, math.sin(t) * 18.0, math.sin(t) * 6.0))
            set_bone_pose(arm, "Tail", f, rot_deg=(math.sin(t * 2.0) * 5.0, 0.0, 0.0))
    build_action("idle", 32, anim_idle)

    # 2. WALK: caminado ágil con pequeños saltitos y empuje de cabeza
    def anim_walk(arm, end_f):
        frames = list(range(0, end_f, 2)) + [end_f]
        for f in frames:
            p = (f / float(end_f)) * math.tau
            sa, sb = math.sin(p), math.sin(p + math.pi)
            bob_z = abs(math.sin(p)) * 0.014
            reset_pose(arm)
            set_bone_pose(arm, "Hips", f, rot_deg=(math.sin(p * 2.0) * 3.5, math.sin(p) * 4.0, math.sin(p) * 3.0), loc=(0.0, 0.0, bob_z))
            set_bone_pose(arm, "Neck", f, rot_deg=(-math.sin(p * 2.0) * 10.0, 0.0, 0.0))
            set_bone_pose(arm, "Head", f, rot_deg=(math.sin(p * 2.0) * 10.0, 0.0, 0.0))
            set_bone_pose(arm, "Tail", f, rot_deg=(math.sin(p * 2.0) * 7.0, 0.0, 0.0))
            set_bone_pose(arm, "Leg.L", f, rot_deg=(sa * 32.0, 0.0, 0.0))
            set_bone_pose(arm, "Foot.L", f, rot_deg=(max(0.0, -math.cos(p)) * 22.0, 0.0, 0.0))
            set_bone_pose(arm, "Leg.R", f, rot_deg=(sb * 32.0, 0.0, 0.0))
            set_bone_pose(arm, "Foot.R", f, rot_deg=(max(0.0, -math.cos(p + math.pi)) * 22.0, 0.0, 0.0))
    build_action("walk", 20, anim_walk)

    # 3. RUN: saltos rápidos de huida con aleteo breve
    def anim_run(arm, end_f):
        frames = list(range(0, end_f, 2)) + [end_f]
        prev_el, prev_er = None, None
        for f in frames:
            p = (f / float(end_f)) * math.tau
            flap_rx = math.sin(p * 2.0) * 30.0 + 10.0
            jump_z = max(0.0, math.sin(p * 2.0)) * 0.045
            prev_el, wl_deg = wing_yxz_to_xyz_deg(flap_rx,  96.0, -68.0, prev_el)
            prev_er, wr_deg = wing_yxz_to_xyz_deg(flap_rx, -96.0,  68.0, prev_er)
            reset_pose(arm)
            set_bone_pose(arm, "Hips", f, rot_deg=(-12.0, 0.0, math.sin(p) * 4.0), loc=(0.0, 0.0, jump_z))
            set_bone_pose(arm, "Head", f, rot_deg=(12.0, 0.0, 0.0))
            set_bone_pose(arm, "Jaw", f, rot_deg=(-14.0, 0.0, 0.0))
            set_bone_pose(arm, "Wing.L", f, rot_deg=wl_deg)
            set_bone_pose(arm, "Wing.R", f, rot_deg=wr_deg)
            set_bone_pose(arm, "Tail", f, rot_deg=(16.0, 0.0, 0.0))
            set_bone_pose(arm, "Leg.L", f, rot_deg=(math.sin(p) * 42.0, 0.0, 0.0))
            set_bone_pose(arm, "Leg.R", f, rot_deg=(math.sin(p + math.pi) * 42.0, 0.0, 0.0))
    build_action("run", 16, anim_run)

    # 4. EAT: picotazos rápidos al suelo
    def anim_eat(arm, end_f):
        keys = [
            (0,  -22.0, -28.0, -22.0,   0.0),
            (5,  -40.0, -48.0, -34.0, -22.0),
            (10, -24.0, -28.0, -20.0,   0.0),
            (16, -42.0, -50.0, -34.0, -24.0),
            (22, -22.0, -26.0, -18.0,   0.0),
            (28, -38.0, -46.0, -30.0, -20.0),
            (34, -22.0, -28.0, -22.0,   0.0),
        ]
        for f, chest_p, neck_p, head_p, jaw_p in keys:
            reset_pose(arm)
            set_bone_pose(arm, "Chest", f, rot_deg=(chest_p, 0.0, 0.0))
            set_bone_pose(arm, "Neck", f, rot_deg=(neck_p, 0.0, 0.0))
            set_bone_pose(arm, "Head", f, rot_deg=(head_p, 0.0, 0.0))
            set_bone_pose(arm, "Jaw", f, rot_deg=(jaw_p, 0.0, 0.0))
            set_bone_pose(arm, "Tail", f, rot_deg=(18.0, 0.0, 0.0))
    build_action("eat", 34, anim_eat)

    # 5. CAW: graznido clásico de cuervo (estira cuello adelante, abre pico, baja cola y sacude alas)
    def anim_caw(arm, end_f):
        keys = [
            (0,   0.0,  0.0,   0.0,  0.0),
            (4,  10.0, 14.0, -34.0, -22.0),
            (9,   4.0,  6.0, -10.0,  -8.0),
            (13, 12.0, 16.0, -36.0, -26.0),
            (20,  0.0,  0.0,   0.0,   0.0),
        ]
        for f, neck_p, head_p, jaw_p, wing_sp in keys:
            reset_pose(arm)
            set_bone_pose(arm, "Neck", f, rot_deg=(neck_p, 0.0, 0.0))
            set_bone_pose(arm, "Head", f, rot_deg=(head_p, 0.0, 0.0))
            set_bone_pose(arm, "Jaw", f, rot_deg=(jaw_p, 0.0, 0.0))
            set_bone_pose(arm, "Wing.L", f, rot_deg=(14.0 if wing_sp < 0 else 0.0, 0.0, wing_sp))
            set_bone_pose(arm, "Wing.R", f, rot_deg=(14.0 if wing_sp < 0 else 0.0, 0.0, -wing_sp))
            set_bone_pose(arm, "Tail", f, rot_deg=(-14.0 if wing_sp < 0 else 0.0, 0.0, 0.0))
    build_action("caw", 20, anim_caw)

    # 6. HURT
    def anim_hurt(arm, end_f):
        keys = [
            (0,  0.0,   0.0, 0.00,   0.0),
            (3, 18.0, -34.0, 0.07, -52.0),
            (8, 10.0, -18.0, 0.03, -24.0),
            (13, 0.0,   0.0, 0.00,   0.0),
        ]
        for f, body_p, jaw_p, lift_z, wing_sp in keys:
            reset_pose(arm)
            set_bone_pose(arm, "Hips", f, rot_deg=(body_p, 0.0, 0.0), loc=(0.0, -0.02 if f == 3 else 0.0, lift_z))
            set_bone_pose(arm, "Head", f, rot_deg=(body_p, 0.0, 0.0))
            set_bone_pose(arm, "Jaw", f, rot_deg=(jaw_p, 0.0, 0.0))
            set_bone_pose(arm, "Wing.L", f, rot_deg=(24.0 if wing_sp < 0 else 0.0, 0.0, wing_sp))
            set_bone_pose(arm, "Wing.R", f, rot_deg=(24.0 if wing_sp < 0 else 0.0, 0.0, -wing_sp))
    build_action("hurt", 13, anim_hurt)

    # 7. DEATH
    def anim_death(arm, end_f):
        keys = [
            (0,  0.0,  0.00,  0.00,  -6.0, -14.0),
            (6,  36.0, 0.06,  0.02, -22.0, -40.0),
            (12, 74.0, 0.10, -0.04, -14.0, -32.0),
            (18, 86.0, 0.115,-0.06,  -8.0, -24.0),
            (22, 86.0, 0.115,-0.06,  -6.0, -20.0),
        ]
        for f, roll_y, z_off, x_off, jaw_p, wing_sp in keys:
            reset_pose(arm)
            set_bone_pose(arm, "Root", f, rot_deg=(0.0, roll_y, 0.0), loc=(x_off, 0.0, z_off))
            set_bone_pose(arm, "Jaw", f, rot_deg=(jaw_p, 0.0, 0.0))
            set_bone_pose(arm, "Wing.L", f, rot_deg=(12.0, 0.0, wing_sp))
            set_bone_pose(arm, "Wing.R", f, rot_deg=(-8.0, 0.0, -wing_sp * 0.6))
            set_bone_pose(arm, "Leg.L", f, rot_deg=(24.0, 0.0, 0.0))
            set_bone_pose(arm, "Leg.R", f, rot_deg=(-18.0, 0.0, 0.0))
    build_action("death", 22, anim_death)

    # 8. FLY: vuelo ágil con alas horizontales (YXZ) y batida rápida de cuervo
    def anim_fly(arm, end_f):
        frames = list(range(0, end_f, 2)) + [end_f]
        prev_el, prev_er = None, None
        for f in frames:
            p = (f / float(end_f)) * math.tau
            flap_rx = math.sin(p) * 38.0 + 4.0
            spread_rz = 78.0 - math.sin(p) * 6.0
            roll_ry = 102.0 - math.cos(p) * 12.0
            bob_z = -math.sin(p) * 0.018
            pitch_body = -28.0 + math.cos(p) * 4.0
            prev_el, wl_deg = wing_yxz_to_xyz_deg(flap_rx,  roll_ry, -spread_rz, prev_el)
            prev_er, wr_deg = wing_yxz_to_xyz_deg(flap_rx, -roll_ry,  spread_rz, prev_er)
            reset_pose(arm)
            set_bone_pose(arm, "Hips", f, rot_deg=(pitch_body, 0.0, 0.0), loc=(0.0, 0.0, 0.06 + bob_z))
            set_bone_pose(arm, "Chest", f, rot_deg=(-6.0, 0.0, 0.0))
            set_bone_pose(arm, "Neck", f, rot_deg=(18.0, 0.0, 0.0))
            set_bone_pose(arm, "Head", f, rot_deg=(14.0, 0.0, 0.0))
            set_bone_pose(arm, "Wing.L", f, rot_deg=wl_deg)
            set_bone_pose(arm, "Wing.R", f, rot_deg=wr_deg)
            set_bone_pose(arm, "Tail", f, rot_deg=(18.0 - math.sin(p) * 5.0, 0.0, 0.0))
            set_bone_pose(arm, "Leg.L", f, rot_deg=(-72.0, 0.0, 0.0))
            set_bone_pose(arm, "Foot.L", f, rot_deg=(-35.0, 0.0, 0.0))
            set_bone_pose(arm, "Leg.R", f, rot_deg=(-72.0, 0.0, 0.0))
            set_bone_pose(arm, "Foot.R", f, rot_deg=(-35.0, 0.0, 0.0))
    build_action("fly", 16, anim_fly)

    # 9. GLIDE: planeo horizontal estilizado con ligero diedro
    def anim_glide(arm, end_f):
        frames = list(range(0, end_f, 4)) + [end_f]
        prev_el, prev_er = None, None
        for f in frames:
            p = (f / float(end_f)) * math.tau
            sway_roll = math.sin(p) * 4.5
            dihedral_rx = 10.0 + math.sin(p * 2.0) * 2.5
            float_z = math.sin(p) * 0.010
            prev_el, wl_deg = wing_yxz_to_xyz_deg(dihedral_rx,  102.0, -78.0, prev_el)
            prev_er, wr_deg = wing_yxz_to_xyz_deg(dihedral_rx, -102.0,  78.0, prev_er)
            reset_pose(arm)
            set_bone_pose(arm, "Hips", f, rot_deg=(-26.0 + math.cos(p) * 2.0, sway_roll, 0.0), loc=(0.0, 0.0, 0.06 + float_z))
            set_bone_pose(arm, "Chest", f, rot_deg=(-6.0, 0.0, 0.0))
            set_bone_pose(arm, "Neck", f, rot_deg=(16.0, math.sin(p) * 4.0, 0.0))
            set_bone_pose(arm, "Head", f, rot_deg=(14.0, math.sin(p) * 8.0, 0.0))
            set_bone_pose(arm, "Wing.L", f, rot_deg=wl_deg)
            set_bone_pose(arm, "Wing.R", f, rot_deg=wr_deg)
            set_bone_pose(arm, "Tail", f, rot_deg=(16.0, 0.0, 0.0))
            set_bone_pose(arm, "Leg.L", f, rot_deg=(-74.0, 0.0, 0.0))
            set_bone_pose(arm, "Foot.L", f, rot_deg=(-38.0, 0.0, 0.0))
            set_bone_pose(arm, "Leg.R", f, rot_deg=(-74.0, 0.0, 0.0))
            set_bone_pose(arm, "Foot.R", f, rot_deg=(-38.0, 0.0, 0.0))
    build_action("glide", 32, anim_glide)


def main():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    extract_clean_atlas(REF_IMAGE_PATH, OUT_PNG)
    tex_img = bpy.data.images.load(OUT_PNG)

    mesh_obj = build_crow_mesh(tex_img)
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
    print(f">>> GLB DEL CUERVO PSX EXPORTADO EN: {OUT_GLB} <<<")


if __name__ == "__main__":
    main()
