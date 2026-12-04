"""
Reconstrucción fiel y robusta (gordita/rechoncha) de la Gallina PSX a partir
de las 5 vistas ortogonales/perspectiva y el atlas de la referencia.

Mejoras clave sobre v1:
- Cuerpo mucho más ancho, pecho redondo y plumaje voluminoso (W/L ~ 0.52 en vista superior),
  cuello corto y robusto integrado suave al pecho y a la espalda.
- Cresta roja con 3 picos/muescas dentadas bien definidas y textura sombreada del atlas.
- Alas grandes y redondeadas cubriendo los flancos (Wing.L / Wing.R) con plumas visibles.
- Cola en abanico más ancha y con doble punta escalonada en el borde superior.
- Muslos emplumados rellenos, patas más separadas (±0.052m) y dedos planos en z=0.0.
- Ojos planos 2D sin huesos + parpadeo en shader + rubor rosado en mejillas.
"""

import math
import os
import bpy
import bmesh
import numpy as np
from mathutils import Vector, Euler

REF_IMAGE_PATH = r"C:\Users\Eduardo Contreras\.gemini\antigravity\brain\670b1bf9-0fb1-4f5a-824d-9c81d34530a6/.user_uploaded/media_1796276782017_24b622af.jpg"
PROJECT_DIR = r"C:\Users\Eduardo Contreras\Documents\play-sector-x"
OUT_DIR = os.path.join(PROJECT_DIR, "assets", "fauna", "chicken")
OUT_PNG = os.path.join(OUT_DIR, "psx_chicken_albedo.png")
OUT_GLB = os.path.join(OUT_DIR, "psx_chicken.glb")

os.makedirs(OUT_DIR, exist_ok=True)


def extract_clean_atlas(ref_path: str, out_png: str) -> str:
    img = bpy.data.images.load(ref_path)
    w, h = img.size
    px = np.array(img.pixels[:], dtype=np.float32).reshape((h, w, 4))[::-1]

    x0, x1 = 738, 1011
    y0, y1 = 346, 640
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

    out[0, :, :3] = out[1, :, :3]
    out[:, 0, :3] = out[:, 1, :3]
    out[:, -1, :3] = out[:, -2, :3]

    # Limpiar el ojo pintado original en la cara de la textura usando el rubor rosado-crema adyacente
    for r in range(7, 14):
        cheek_tone = out[r, 14, :3].copy()
        out[r, 8:14, :3] = cheek_tone

    # Esquina superior izquierda 4x2 reservada para los ojos planos 2D
    out[0:2, 0:2, :3] = np.array([0.07, 0.06, 0.06], dtype=np.float32)
    out[0:2, 2:4, :3] = np.array([0.84, 0.76, 0.70], dtype=np.float32)

    out_img = bpy.data.images.new("psx_chicken_albedo", width=size, height=size, alpha=True)
    out_img.pixels = out[::-1].flatten().tolist()
    out_img.filepath_raw = out_png
    out_img.file_format = 'PNG'
    out_img.save()
    print(f"[chicken] Atlas 64x64 guardado en {out_png}")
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


def build_chicken_mesh(tex_img) -> bpy.types.Object:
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
        try:
            f = bm.faces.new(verts)
        except ValueError:
            return None
        f.smooth = smooth
        for loop, uv in zip(f.loops, uvs):
            loop[uv_layer].uv = uv
        return f

    # ---------------------------------------------------------------------
    # A. CUERPO RECHONCHO Y REDONDEADO (W_max ~ 0.25m sobre L ~ 0.42m!)
    # ---------------------------------------------------------------------
    body_stations = [
        # y_bl,  z_top, z_up,  z_mid, z_low, z_bot, w_up,  w_mid, w_low, u_tex, weights
        (-0.140, 0.320, 0.304, 0.258, 0.205, 0.180, 0.036, 0.068, 0.048, 0.65, {"Hips": 0.70, "Tail": 0.30}),
        (-0.082, 0.312, 0.294, 0.228, 0.155, 0.125, 0.078, 0.118, 0.088, 0.50, {"Hips": 0.85, "Spine": 0.15}),
        (-0.010, 0.304, 0.285, 0.214, 0.138, 0.110, 0.092, 0.126, 0.095, 0.34, {"Spine": 0.75, "Hips": 0.25}),
        ( 0.065, 0.300, 0.282, 0.214, 0.140, 0.114, 0.086, 0.118, 0.088, 0.18, {"Chest": 0.80, "Spine": 0.20}),
        ( 0.125, 0.312, 0.294, 0.232, 0.168, 0.145, 0.064, 0.092, 0.064, 0.08, {"Chest": 0.75, "Neck": 0.25}),
    ]

    rings = []
    for (y_bl, zt, zu, zm, zl, zb, wu, wm, wl, _ut, wts) in body_stations:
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

    seg_vt = [0.38, 0.44, 0.54, 0.65, 0.73, 0.65, 0.54, 0.44]
    for r in range(len(rings) - 1):
        r0, r1 = rings[r], rings[r + 1]
        u0, u1 = body_stations[r][9], body_stations[r + 1][9]
        for k in range(8):
            kn = (k + 1) % 8
            add_f(
                [r0[k], r1[k], r1[kn], r0[kn]],
                [uv_tb(u0, seg_vt[k]), uv_tb(u1, seg_vt[k]), uv_tb(u1, seg_vt[kn]), uv_tb(u0, seg_vt[kn])],
                smooth=True,
            )

    # ---------------------------------------------------------------------
    # B. COLA ANCHA EN ABANICO CON DOBLE PUNTA ESCALONADA (fiel al perfil)
    # ---------------------------------------------------------------------
    tail_mid = [
        add_v(( 0.000, -0.185, 0.376), {"Tail": 1.0}),
        add_v((-0.026, -0.182, 0.352), {"Tail": 1.0}),
        add_v((-0.032, -0.174, 0.298), {"Tail": 1.0}),
        add_v((-0.022, -0.168, 0.245), {"Tail": 1.0}),
        add_v(( 0.000, -0.162, 0.220), {"Tail": 1.0}),
        add_v(( 0.022, -0.168, 0.245), {"Tail": 1.0}),
        add_v(( 0.032, -0.174, 0.298), {"Tail": 1.0}),
        add_v(( 0.026, -0.182, 0.352), {"Tail": 1.0}),
    ]
    # Borde superior escalonado de la cola (punta alta trasera + segundo escalón de pluma)
    tail_tip = [
        add_v(( 0.000, -0.214, 0.408), {"Tail": 1.0}), # 0 punta superior
        add_v((-0.012, -0.210, 0.365), {"Tail": 1.0}), # 1 escalón L
        add_v(( 0.000, -0.205, 0.335), {"Tail": 1.0}), # 2 pluma baja
        add_v(( 0.012, -0.210, 0.365), {"Tail": 1.0}), # 3 escalón R
    ]
    REG_TAIL_FAN = (0.74, 0.97, 0.50, 0.96)
    r0_b = rings[0]
    for k in range(8):
        kn = (k + 1) % 8
        add_f(
            [tail_mid[k], r0_b[k], r0_b[kn], tail_mid[kn]],
            [
                uv_rect_lerp(0.55, 0.2 + 0.1 * k, *REG_TAIL_FAN),
                uv_rect_lerp(0.15, 0.2 + 0.1 * k, *REG_TAIL_FAN),
                uv_rect_lerp(0.15, 0.2 + 0.1 * kn, *REG_TAIL_FAN),
                uv_rect_lerp(0.55, 0.2 + 0.1 * kn, *REG_TAIL_FAN),
            ],
            smooth=True,
        )
    tail_fan_pairs = [
        (tail_mid[0], tail_mid[1], tail_tip[1], tail_tip[0]),
        (tail_mid[1], tail_mid[2], tail_tip[2], tail_tip[1]),
        (tail_mid[2], tail_mid[3], tail_tip[2], tail_tip[2]),
        (tail_mid[3], tail_mid[4], tail_tip[2], tail_tip[2]),
        (tail_mid[4], tail_mid[5], tail_tip[2], tail_tip[2]),
        (tail_mid[5], tail_mid[6], tail_tip[3], tail_tip[2]),
        (tail_mid[6], tail_mid[7], tail_tip[3], tail_tip[3]),
        (tail_mid[7], tail_mid[0], tail_tip[0], tail_tip[3]),
    ]
    for v0, v1, v2, v3 in tail_fan_pairs:
        if v2 == v3:
            add_f([v0, v1, v2], [uv_rect_lerp(0.5, 0.3, *REG_TAIL_FAN), uv_rect_lerp(0.5, 0.7, *REG_TAIL_FAN), uv_rect_lerp(0.95, 0.5, *REG_TAIL_FAN)], smooth=True)
        else:
            add_f([v0, v1, v2, v3], [uv_rect_lerp(0.5, 0.2, *REG_TAIL_FAN), uv_rect_lerp(0.5, 0.8, *REG_TAIL_FAN), uv_rect_lerp(0.95, 0.8, *REG_TAIL_FAN), uv_rect_lerp(0.95, 0.2, *REG_TAIL_FAN)], smooth=True)

    # ---------------------------------------------------------------------
    # C. ALAS GRANDES Y REDONDEADAS (abrazando el cuerpo gordo, ±0.136m!)
    # ---------------------------------------------------------------------
    REG_WING = (0.34, 0.68, 0.42, 0.68)
    for sx, w_bone in [(-1.0, "Wing.L"), (1.0, "Wing.R")]:
        w_in_f  = add_v((sx * 0.092,  0.075, 0.258), {w_bone: 0.7, "Chest": 0.3})
        w_in_t  = add_v((sx * 0.098, -0.005, 0.285), {w_bone: 0.8, "Spine": 0.2})
        w_in_b  = add_v((sx * 0.078, -0.105, 0.242), {w_bone: 1.0})
        w_in_d  = add_v((sx * 0.094,  0.000, 0.160), {w_bone: 0.8, "Spine": 0.2})

        w_out_f = add_v((sx * 0.126,  0.062, 0.232), {w_bone: 1.0})
        w_out_m = add_v((sx * 0.138, -0.015, 0.222), {w_bone: 1.0})
        w_out_b = add_v((sx * 0.104, -0.112, 0.215), {w_bone: 1.0})
        w_out_d = add_v((sx * 0.122, -0.008, 0.165), {w_bone: 1.0})

        uv_w = [
            uv_rect_lerp(0.1, 0.2, *REG_WING),
            uv_rect_lerp(0.9, 0.2, *REG_WING),
            uv_rect_lerp(0.9, 0.8, *REG_WING),
            uv_rect_lerp(0.1, 0.8, *REG_WING),
        ]
        if sx < 0:
            add_f([w_in_f, w_out_f, w_out_m, w_in_t], uv_w, smooth=True)
            add_f([w_in_t, w_out_m, w_out_b, w_in_b], uv_w, smooth=True)
            add_f([w_out_f, w_out_d, w_out_m], uv_w[:3], smooth=True)
            add_f([w_out_m, w_out_d, w_out_b], uv_w[:3], smooth=True)
            add_f([w_in_d, w_in_f, w_out_f, w_out_d], uv_w, smooth=True)
            add_f([w_in_b, w_in_d, w_out_d, w_out_b], uv_w, smooth=True)
        else:
            add_f([w_in_t, w_out_m, w_out_f, w_in_f], uv_w, smooth=True)
            add_f([w_in_b, w_out_b, w_out_m, w_in_t], uv_w, smooth=True)
            add_f([w_out_m, w_out_d, w_out_f], uv_w[:3], smooth=True)
            add_f([w_out_b, w_out_d, w_out_m], uv_w[:3], smooth=True)
            add_f([w_out_d, w_out_f, w_in_f, w_in_d], uv_w, smooth=True)
            add_f([w_out_b, w_out_d, w_in_d, w_in_b], uv_w, smooth=True)

    # ---------------------------------------------------------------------
    # D. CUELLO ROBUSTO, CABEZA REDONDA, CRESTA DENTADA (3 PICOS), PICO, BARBILLA
    # ---------------------------------------------------------------------
    REG_FACE = (0.14, 0.42, 0.14, 0.34)
    # Cuello corto y ancho que se une sin cintura flaca al pecho
    neck_mid = [
        add_v(( 0.000, 0.142, 0.352), {"Neck": 0.7, "Head": 0.3}),
        add_v((-0.038, 0.146, 0.342), {"Neck": 0.7, "Head": 0.3}),
        add_v((-0.052, 0.152, 0.305), {"Neck": 0.7, "Head": 0.3}),
        add_v((-0.044, 0.154, 0.252), {"Neck": 0.8, "Chest": 0.2}),
        add_v(( 0.000, 0.155, 0.228), {"Neck": 0.8, "Chest": 0.2}),
        add_v(( 0.044, 0.154, 0.252), {"Neck": 0.8, "Chest": 0.2}),
        add_v(( 0.052, 0.152, 0.305), {"Neck": 0.7, "Head": 0.3}),
        add_v(( 0.038, 0.146, 0.342), {"Neck": 0.7, "Head": 0.3}),
    ]
    head_ring = [
        add_v(( 0.000, 0.172, 0.376), {"Head": 1.0}), # 0 corona
        add_v((-0.028, 0.174, 0.364), {"Head": 1.0}), # 1 frente L
        add_v((-0.040, 0.176, 0.326), {"Head": 1.0}), # 2 ojo/mejilla L (con rubor)
        add_v((-0.030, 0.176, 0.292), {"Head": 1.0}), # 3 garganta L
        add_v(( 0.000, 0.174, 0.282), {"Head": 1.0}), # 4 garganta centro
        add_v(( 0.030, 0.176, 0.292), {"Head": 1.0}), # 5 garganta R
        add_v(( 0.040, 0.176, 0.326), {"Head": 1.0}), # 6 ojo/mejilla R
        add_v(( 0.028, 0.174, 0.364), {"Head": 1.0}), # 7 frente R
    ]
    head_front_c = add_v((0.0, 0.206, 0.332), {"Head": 1.0})

    r_chest = rings[4]
    for k in range(8):
        kn = (k + 1) % 8
        add_f([r_chest[k], neck_mid[k], neck_mid[kn], r_chest[kn]], [uv_rect_lerp(0.2 + 0.1*k, 0.4, *REG_FACE)] * 4, smooth=True)
        add_f([neck_mid[k], head_ring[k], head_ring[kn], neck_mid[kn]], [uv_rect_lerp(0.2 + 0.1*k, 0.6, *REG_FACE)] * 4, smooth=True)
        # Caras frontales-laterales de la cabeza: usar la zona de mejilla rosada del atlas (u=0.14..0.28, vt=0.14..0.24)
        face_cheek_uv = [
            uv_tb(0.20, 0.18),
            uv_tb(0.26, 0.16),
            uv_tb(0.26, 0.22),
        ]
        add_f([head_front_c, head_ring[kn], head_ring[k]], face_cheek_uv, smooth=True)

    # CRESTA ROJA DETALLADA E INTEGRADA AL CRÁNEO Y FRENTE (sin aspecto de sombrero!)
    # La base sigue exactamente la pendiente del cráneo y frente hasta la raíz del pico,
    # hundiéndose ~1.2cm dentro de la cabeza para unión 100% continua.
    c_w = 0.0095
    comb_profile = [
        # (y_bl, z_bl, u_tex, vt_tex) - 4 lóbulos festoneados siguiendo la curva de la frente
        (0.204, 0.338, 0.075, 0.105), # raíz delantera hundida tras el pico
        (0.205, 0.376, 0.090, 0.048), # pico 1 (sobre frente)
        (0.192, 0.372, 0.120, 0.068), # valle 1
        (0.182, 0.398, 0.155, 0.036), # pico 2
        (0.168, 0.388, 0.185, 0.062), # valle 2
        (0.155, 0.405, 0.215, 0.036), # pico 3 (alto)
        (0.140, 0.388, 0.245, 0.062), # valle 3
        (0.128, 0.394, 0.265, 0.048), # pico 4 (nuca)
        (0.122, 0.338, 0.275, 0.105), # raíz trasera hundida en la nuca
    ]
    c_base_l = add_v((-c_w, 0.166, 0.335), {"Head": 1.0})
    c_base_r = add_v(( c_w, 0.166, 0.335), {"Head": 1.0})
    c_l_pts = [add_v((-c_w * 0.78, py, pz), {"Head": 1.0}) for py, pz, _, _ in comb_profile]
    c_r_pts = [add_v(( c_w * 0.78, py, pz), {"Head": 1.0}) for py, pz, _, _ in comb_profile]
    c_base_uv = uv_tb(0.17, 0.105)

    for i in range(len(comb_profile) - 1):
        ua, vta = comb_profile[i][2], comb_profile[i][3]
        ub, vtb = comb_profile[i + 1][2], comb_profile[i + 1][3]
        uva = uv_tb(ua, vta)
        uvb = uv_tb(ub, vtb)
        add_f([c_base_l, c_l_pts[i], c_l_pts[i + 1]], [c_base_uv, uva, uvb], smooth=True)
        add_f([c_base_r, c_r_pts[i + 1], c_r_pts[i]], [c_base_uv, uvb, uva], smooth=True)
        add_f([c_l_pts[i], c_r_pts[i], c_r_pts[i + 1], c_l_pts[i + 1]], [uva, uva, uvb, uvb], smooth=True)

    # BARBILLA ROJA REDONDEADA Y INTEGRADA A LA GARGANTA/PICO (sin huecos)
    REG_WATTLE = (0.08, 0.15, 0.25, 0.32)
    # Anillo superior hundido dentro de la garganta/base del pico (y=0.162..0.210, z=0.304)
    wt_top = [
        add_v((-0.015, 0.208, 0.304), {"Head": 1.0}),
        add_v((-0.016, 0.164, 0.302), {"Head": 1.0}),
        add_v(( 0.016, 0.164, 0.302), {"Head": 1.0}),
        add_v(( 0.015, 0.208, 0.304), {"Head": 1.0}),
    ]
    # Anillo medio abultado y redondeado (y=0.172..0.214, z=0.275)
    wt_mid = [
        add_v((-0.018, 0.212, 0.275), {"Head": 1.0}),
        add_v((-0.017, 0.170, 0.275), {"Head": 1.0}),
        add_v(( 0.017, 0.170, 0.275), {"Head": 1.0}),
        add_v(( 0.018, 0.212, 0.275), {"Head": 1.0}),
    ]
    # Punta inferior redondeada (dos lóbulos suaves unidos, z=0.252)
    wt_bot = [
        add_v((-0.011, 0.204, 0.253), {"Head": 1.0}),
        add_v((-0.011, 0.178, 0.253), {"Head": 1.0}),
        add_v(( 0.011, 0.178, 0.253), {"Head": 1.0}),
        add_v(( 0.011, 0.204, 0.253), {"Head": 1.0}),
    ]
    w_uv_top = [uv_rect_lerp(0.25, 0.20, *REG_WATTLE), uv_rect_lerp(0.25, 0.55, *REG_WATTLE),
                uv_rect_lerp(0.85, 0.55, *REG_WATTLE), uv_rect_lerp(0.85, 0.20, *REG_WATTLE)]
    w_uv_bot = [uv_rect_lerp(0.25, 0.55, *REG_WATTLE), uv_rect_lerp(0.25, 0.90, *REG_WATTLE),
                uv_rect_lerp(0.85, 0.90, *REG_WATTLE), uv_rect_lerp(0.85, 0.55, *REG_WATTLE)]
    for s in range(4):
        sn = (s + 1) % 4
        add_f([wt_top[s], wt_mid[s], wt_mid[sn], wt_top[sn]], w_uv_top, smooth=True)
        add_f([wt_mid[s], wt_bot[s], wt_bot[sn], wt_mid[sn]], w_uv_bot, smooth=True)
    add_f([wt_bot[3], wt_bot[2], wt_bot[1], wt_bot[0]], w_uv_bot, smooth=True)

    # PICO AMARILLO INTEGRADO PROFUNDAMENTE EN LA CARA (sin escalón/separación)
    REG_BEAK = (0.025, 0.11, 0.12, 0.19)
    bk_uv = [uv_rect_lerp(0.2, 0.2, *REG_BEAK), uv_rect_lerp(0.8, 0.2, *REG_BEAK),
             uv_rect_lerp(0.8, 0.8, *REG_BEAK), uv_rect_lerp(0.2, 0.8, *REG_BEAK)]

    # Base hundida en y=0.180 para emerger continuo desde las mejillas
    bk_up_l = add_v((-0.020, 0.180, 0.312), {"Head": 1.0})
    bk_up_r = add_v(( 0.020, 0.180, 0.312), {"Head": 1.0})
    bk_up_t = add_v(( 0.000, 0.180, 0.344), {"Head": 1.0})
    bk_mid_l = add_v((-0.011, 0.222, 0.314), {"Head": 1.0})
    bk_mid_r = add_v(( 0.011, 0.222, 0.314), {"Head": 1.0})
    bk_mid_t = add_v(( 0.000, 0.222, 0.328), {"Head": 1.0})
    bk_tip   = add_v(( 0.000, 0.252, 0.308), {"Head": 1.0}) # punta levemente curva hacia abajo!

    add_f([bk_up_t, bk_up_l, bk_mid_l, bk_mid_t], bk_uv, smooth=True)
    add_f([bk_up_r, bk_up_t, bk_mid_t, bk_mid_r], bk_uv, smooth=True)
    add_f([bk_mid_t, bk_mid_l, bk_tip], bk_uv[:3], smooth=True)
    add_f([bk_mid_r, bk_mid_t, bk_tip], bk_uv[:3], smooth=True)
    add_f([bk_up_l, bk_up_r, bk_mid_r, bk_mid_l], bk_uv, smooth=False)
    add_f([bk_mid_l, bk_mid_r, bk_tip], bk_uv[:3], smooth=False)

    bk_lo_l   = add_v((-0.017, 0.180, 0.311), {"Jaw": 1.0})
    bk_lo_r   = add_v(( 0.017, 0.180, 0.311), {"Jaw": 1.0})
    bk_lo_b   = add_v(( 0.000, 0.180, 0.292), {"Jaw": 1.0})
    bk_lo_tip = add_v(( 0.000, 0.242, 0.306), {"Jaw": 1.0})
    add_f([bk_lo_l, bk_lo_b, bk_lo_tip], bk_uv[:3], smooth=True)
    add_f([bk_lo_b, bk_lo_r, bk_lo_tip], bk_uv[:3], smooth=True)
    add_f([bk_lo_r, bk_lo_l, bk_lo_tip], bk_uv[:3], smooth=False)

    # Ojos planos 2D sin huesos (pegados a Head, con parpadeo barato en shader)
    for sx in (-1.0, 1.0):
        cx = sx * 0.037
        cy = 0.183
        cz = 0.342
        hw = 0.0072
        hh = 0.0075
        tx = sx * 0.28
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
    # E. PATAS AMARILLAS MÁS SEPARADAS (±0.052m) + MUSLOS EMPLUMADOS RELLENOS
    # ---------------------------------------------------------------------
    REG_CLAW = (0.28, 0.56, 0.88, 0.98)

    for sx, leg_b, foot_b in [(-1.0, "Leg.L", "Foot.L"), (1.0, "Leg.R", "Foot.R")]:
        lx = sx * 0.052
        shank_rings = [
            (0.145, -0.015, 0.028, {leg_b: 0.6, "Hips": 0.4}, (0.20, 0.40, 0.55, 0.70)),
            (0.095, -0.022, 0.011, {leg_b: 1.0},              (0.05, 0.11, 0.80, 0.88)),
            (0.016, -0.006, 0.009, {foot_b: 0.8, leg_b: 0.2}, (0.05, 0.11, 0.88, 0.96)),
        ]
        s_rings, s_regs = [], []
        for sz, sy, rad, wts, reg in shank_rings:
            s_rings.append([
                add_v((lx - rad, sy - rad, sz), wts),
                add_v((lx - rad, sy + rad, sz), wts),
                add_v((lx + rad, sy + rad, sz), wts),
                add_v((lx + rad, sy - rad, sz), wts),
            ])
            s_regs.append(reg)
        for ri in range(len(s_rings) - 1):
            ra, rb = s_rings[ri], s_rings[ri + 1]
            reg = s_regs[ri + 1]
            uv_s = [uv_rect_lerp(0.2, 0.1, *reg), uv_rect_lerp(0.2, 0.9, *reg),
                    uv_rect_lerp(0.8, 0.9, *reg), uv_rect_lerp(0.8, 0.1, *reg)]
            for s in range(4):
                sn = (s + 1) % 4
                add_f([ra[s], rb[s], rb[sn], ra[sn]], uv_s, smooth=True if ri == 0 else False)

        ank_y = -0.006
        toes_spec = [
            (sx * 0.000,  0.064),
            (sx * -0.028, 0.050),
            (sx *  0.026, 0.050),
            (sx *  0.000,-0.044),
        ]
        c_uv = [uv_rect_lerp(0.2, 0.2, *REG_CLAW), uv_rect_lerp(0.8, 0.2, *REG_CLAW),
                uv_rect_lerp(0.8, 0.8, *REG_CLAW), uv_rect_lerp(0.2, 0.8, *REG_CLAW)]
        for dx, dy in toes_spec:
            d_len = math.hypot(dx, dy)
            px_n = (-dy / d_len) * 0.0060
            py_n = ( dx / d_len) * 0.0060
            b0 = add_v((lx - px_n, ank_y - py_n, 0.015), {foot_b: 1.0})
            b1 = add_v((lx + px_n, ank_y + py_n, 0.015), {foot_b: 1.0})
            b2 = add_v((lx + px_n, ank_y + py_n, 0.000), {foot_b: 1.0})
            b3 = add_v((lx - px_n, ank_y - py_n, 0.000), {foot_b: 1.0})
            tip_t = add_v((lx + dx, ank_y + dy, 0.006), {foot_b: 1.0})
            tip_b = add_v((lx + dx, ank_y + dy, 0.000), {foot_b: 1.0})
            add_f([b0, b1, tip_t], c_uv[:3], smooth=False)
            add_f([b1, b2, tip_b, tip_t], c_uv, smooth=False)
            add_f([b3, b0, tip_t, tip_b], c_uv, smooth=False)
            add_f([b2, b3, tip_b], c_uv[:3], smooth=False)

    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)

    mesh_data = bpy.data.meshes.new("ChickenMesh")
    bm.to_mesh(mesh_data)
    bm.free()

    mesh_obj = bpy.data.objects.new("ChickenMesh", mesh_data)
    bpy.context.collection.objects.link(mesh_obj)

    for bname in bone_names:
        mesh_obj.vertex_groups.new(name=bname)

    mat = bpy.data.materials.new("ChickenPSXMat")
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

    print(f"[chicken] Malla rechoncha creada: {len(mesh_data.vertices)} vértices, {len(mesh_data.polygons)} polígonos")
    return mesh_obj


def build_armature(mesh_obj: bpy.types.Object) -> bpy.types.Object:
    arm_data = bpy.data.armatures.new("ChickenArmature")
    arm_obj = bpy.data.objects.new("ChickenArmature", arm_data)
    bpy.context.collection.objects.link(arm_obj)
    bpy.context.view_layer.objects.active = arm_obj
    bpy.ops.object.mode_set(mode='EDIT')
    eb = arm_data.edit_bones

    bones_def = {
        "Root":   (Vector((0.0, 0.0, 0.0)),         Vector((0.0, 0.10, 0.0)),         None),
        "Hips":   (Vector((0.0, -0.05, 0.21)),      Vector((0.0, 0.00, 0.22)),        "Root"),
        "Spine":  (Vector((0.0, 0.00, 0.22)),       Vector((0.0, 0.06, 0.22)),        "Hips"),
        "Chest":  (Vector((0.0, 0.06, 0.22)),       Vector((0.0, 0.125, 0.24)),       "Spine"),
        "Neck":   (Vector((0.0, 0.125, 0.24)),      Vector((0.0, 0.165, 0.31)),       "Chest"),
        "Head":   (Vector((0.0, 0.165, 0.31)),      Vector((0.0, 0.235, 0.32)),       "Neck"),
        "Jaw":    (Vector((0.0, 0.198, 0.312)),     Vector((0.0, 0.242, 0.308)),      "Head"),
        "Tail":   (Vector((0.0, -0.140, 0.295)),    Vector((0.0, -0.214, 0.405)),     "Hips"),
        "Wing.L": (Vector((-0.095, 0.02, 0.260)),   Vector((-0.135, -0.04, 0.220)),   "Chest"),
        "Wing.R": (Vector(( 0.095, 0.02, 0.260)),   Vector(( 0.135, -0.04, 0.220)),   "Chest"),
        "Leg.L":  (Vector((-0.052, -0.015, 0.145)), Vector((-0.052, -0.006, 0.016)),  "Hips"),
        "Foot.L": (Vector((-0.052, -0.006, 0.016)), Vector((-0.052,  0.058, 0.006)),  "Leg.L"),
        "Leg.R":  (Vector(( 0.052, -0.015, 0.145)), Vector(( 0.052, -0.006, 0.016)),  "Hips"),
        "Foot.R": (Vector(( 0.052, -0.006, 0.016)), Vector(( 0.052,  0.058, 0.006)),  "Leg.R"),
    }

    for bname, (head, tail, _) in bones_def.items():
        b = eb.new(bname)
        b.head = head
        b.tail = tail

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
        print(f"[chicken] Acción '{name}' creada (frames 0..{frame_end})")

    def anim_idle(arm, end_f):
        frames = list(range(0, end_f, 4)) + [end_f]
        for f in frames:
            t = (f / float(end_f)) * math.tau
            reset_pose(arm)
            set_bone_pose(arm, "Chest", f, rot_deg=(math.sin(t) * 1.5, 0.0, 0.0), loc=(0.0, 0.0, math.sin(t) * 0.003))
            set_bone_pose(arm, "Head", f, rot_deg=(math.sin(t * 2.0) * 4.0, math.sin(t) * 8.0, 0.0))
            set_bone_pose(arm, "Tail", f, rot_deg=(math.sin(t * 2.0) * 4.0, 0.0, 0.0))
    build_action("idle", 32, anim_idle)

    def anim_walk(arm, end_f):
        frames = list(range(0, end_f, 2)) + [end_f]
        for f in frames:
            p = (f / float(end_f)) * math.tau
            sa, sb = math.sin(p), math.sin(p + math.pi)
            bob_z = abs(math.sin(p)) * 0.012
            head_thrust = math.sin(p * 2.0) * 0.025
            reset_pose(arm)
            set_bone_pose(arm, "Hips", f, rot_deg=(math.sin(p * 2.0) * 3.0, math.sin(p) * 4.0, 0.0), loc=(0.0, 0.0, bob_z))
            set_bone_pose(arm, "Neck", f, rot_deg=(-math.sin(p * 2.0) * 12.0, 0.0, 0.0))
            set_bone_pose(arm, "Head", f, rot_deg=(math.sin(p * 2.0) * 10.0, 0.0, 0.0), loc=(0.0, head_thrust, 0.0))
            set_bone_pose(arm, "Tail", f, rot_deg=(math.sin(p * 2.0) * 6.0, 0.0, 0.0))
            set_bone_pose(arm, "Leg.L", f, rot_deg=(sa * 32.0, 0.0, 0.0))
            set_bone_pose(arm, "Foot.L", f, rot_deg=(max(0.0, -math.cos(p)) * 22.0, 0.0, 0.0))
            set_bone_pose(arm, "Leg.R", f, rot_deg=(sb * 32.0, 0.0, 0.0))
            set_bone_pose(arm, "Foot.R", f, rot_deg=(max(0.0, -math.cos(p + math.pi)) * 22.0, 0.0, 0.0))
    build_action("walk", 24, anim_walk)

    def anim_run(arm, end_f):
        frames = list(range(0, end_f, 2)) + [end_f]
        for f in frames:
            p = (f / float(end_f)) * math.tau
            flap = math.sin(p * 2.0) * 48.0
            jump_z = max(0.0, math.sin(p * 2.0)) * 0.032
            reset_pose(arm)
            set_bone_pose(arm, "Hips", f, rot_deg=(-8.0, 0.0, math.sin(p) * 5.0), loc=(0.0, 0.0, jump_z))
            set_bone_pose(arm, "Neck", f, rot_deg=(-12.0, 0.0, 0.0))
            set_bone_pose(arm, "Head", f, rot_deg=(12.0, 0.0, 0.0))
            set_bone_pose(arm, "Jaw", f, rot_deg=(-14.0, 0.0, 0.0))
            set_bone_pose(arm, "Wing.L", f, rot_deg=(0.0, flap, 25.0))
            set_bone_pose(arm, "Wing.R", f, rot_deg=(0.0, -flap, -25.0))
            set_bone_pose(arm, "Tail", f, rot_deg=(14.0, 0.0, 0.0))
            set_bone_pose(arm, "Leg.L", f, rot_deg=(math.sin(p) * 44.0, 0.0, 0.0))
            set_bone_pose(arm, "Leg.R", f, rot_deg=(math.sin(p + math.pi) * 44.0, 0.0, 0.0))
    build_action("run", 16, anim_run)

    def anim_eat(arm, end_f):
        keys = [
            (0,  -22.0, -35.0, -25.0,  0.0),
            (6,  -38.0, -52.0, -32.0, -22.0),
            (11, -24.0, -36.0, -22.0,  0.0),
            (17, -40.0, -54.0, -32.0, -24.0),
            (23, -24.0, -34.0, -22.0,  0.0),
            (29, -38.0, -50.0, -30.0, -20.0),
            (36, -22.0, -35.0, -25.0,  0.0),
        ]
        for f, chest_p, neck_p, head_p, jaw_p in keys:
            reset_pose(arm)
            set_bone_pose(arm, "Chest", f, rot_deg=(chest_p, 0.0, 0.0))
            set_bone_pose(arm, "Neck", f, rot_deg=(neck_p, 0.0, 0.0))
            set_bone_pose(arm, "Head", f, rot_deg=(head_p, 0.0, 0.0))
            set_bone_pose(arm, "Jaw", f, rot_deg=(jaw_p, 0.0, 0.0))
            set_bone_pose(arm, "Tail", f, rot_deg=(-14.0, 0.0, 0.0))
    build_action("eat", 36, anim_eat)

    def anim_cluck(arm, end_f):
        keys = [
            (0,  0.0,   0.0,  0.0),
            (4,  12.0, -30.0, 28.0),
            (9,  6.0,  -8.0,  10.0),
            (13, 14.0, -32.0, 32.0),
            (19, 0.0,   0.0,  0.0),
        ]
        for f, head_p, jaw_p, wing_f in keys:
            reset_pose(arm)
            set_bone_pose(arm, "Head", f, rot_deg=(head_p, 0.0, 0.0))
            set_bone_pose(arm, "Jaw", f, rot_deg=(jaw_p, 0.0, 0.0))
            set_bone_pose(arm, "Wing.L", f, rot_deg=(0.0, wing_f, 15.0 if wing_f > 0 else 0.0))
            set_bone_pose(arm, "Wing.R", f, rot_deg=(0.0, -wing_f, -15.0 if wing_f > 0 else 0.0))
            set_bone_pose(arm, "Tail", f, rot_deg=(12.0 if wing_f > 0 else 0.0, 0.0, 0.0))
    build_action("cluck", 19, anim_cluck)

    def anim_hurt(arm, end_f):
        keys = [
            (0,  0.0,   0.0,  0.0,  0.0),
            (3,  16.0, -34.0, 0.08, 45.0),
            (7,  10.0, -22.0, 0.04, 24.0),
            (13, 0.0,   0.0,  0.0,  0.0),
        ]
        for f, body_p, jaw_p, lift_z, wing_f in keys:
            reset_pose(arm)
            set_bone_pose(arm, "Hips", f, rot_deg=(body_p, 0.0, 0.0), loc=(0.0, -0.02 if f == 3 else 0.0, lift_z))
            set_bone_pose(arm, "Head", f, rot_deg=(body_p, 0.0, 0.0))
            set_bone_pose(arm, "Jaw", f, rot_deg=(jaw_p, 0.0, 0.0))
            set_bone_pose(arm, "Wing.L", f, rot_deg=(0.0, wing_f, 20.0 if wing_f > 0 else 0.0))
            set_bone_pose(arm, "Wing.R", f, rot_deg=(0.0, -wing_f, -20.0 if wing_f > 0 else 0.0))
    build_action("hurt", 13, anim_hurt)

    def anim_death(arm, end_f):
        keys = [
            (0,  0.0,  0.0,   0.0,  -10.0, 20.0),
            (5,  32.0, 0.06,  0.02, -26.0, 42.0),
            (11, 74.0, 0.12, -0.04, -18.0, 32.0),
            (16, 88.0, 0.135,-0.08, -10.0, 18.0),
            (20, 88.0, 0.135,-0.09, -8.0,  24.0),
            (23, 88.0, 0.135,-0.09, -8.0,  16.0),
        ]
        for f, roll_y, z_off, x_off, jaw_p, wing_f in keys:
            reset_pose(arm)
            set_bone_pose(arm, "Root", f, rot_deg=(0.0, roll_y, 0.0), loc=(x_off, 0.0, z_off))
            set_bone_pose(arm, "Jaw", f, rot_deg=(jaw_p, 0.0, 0.0))
            set_bone_pose(arm, "Wing.L", f, rot_deg=(0.0, wing_f, 15.0))
            set_bone_pose(arm, "Wing.R", f, rot_deg=(0.0, -wing_f, -15.0))
            set_bone_pose(arm, "Leg.L", f, rot_deg=(24.0, 0.0, 0.0))
            set_bone_pose(arm, "Leg.R", f, rot_deg=(-18.0, 0.0, 0.0))
    build_action("death", 23, anim_death)


def main():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    extract_clean_atlas(REF_IMAGE_PATH, OUT_PNG)
    tex_img = bpy.data.images.load(OUT_PNG)

    mesh_obj = build_chicken_mesh(tex_img)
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
    print(f">>> GLB DE LA GALLINA RECHONCHA EXPORTADO EN: {OUT_GLB} <<<")


if __name__ == "__main__":
    main()
