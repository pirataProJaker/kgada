"""
Jabalí PSX basado exactamente en el modelo 3D y esqueleto del Cerdo PSX:
- Toma la misma topología, proporciones, patas traseras anguladas, hocico compacto,
  ojos planos 2D con parpadeo GPU, 19 huesos y 7 animaciones NLA del cerdo.
- Recolorea el atlas 64x64 a tonos pelaje café / marrón terroso moteado (inspirado
  en la paleta de referencia + pezuñas oscuras + hocico taupe-rosado + colmillos marfil).
- Añade colmillos curvos low-poly saliendo de las comisuras de la boca hacia arriba.
"""

import math
import os
import bpy
import bmesh
import numpy as np
from mathutils import Vector, Euler

PIG_REF_IMAGE_PATH = r"C:\Users\Eduardo Contreras\.gemini\antigravity\brain\670b1bf9-0fb1-4f5a-824d-9c81d34530a6\.user_uploaded\media_1796263595127_bed49498.jpg"
PROJECT_DIR = r"C:\Users\Eduardo Contreras\Documents\play-sector-x"
OUT_DIR = os.path.join(PROJECT_DIR, "assets", "fauna", "boar")
OUT_PNG = os.path.join(OUT_DIR, "psx_boar_albedo.png")
OUT_GLB = os.path.join(OUT_DIR, "psx_boar.glb")

os.makedirs(OUT_DIR, exist_ok=True)


# =========================================================================
# 1. ATLAS PIXEL-ART 64x64 CAFÉ PARA JABALÍ (MISMO LAYOUT UV DEL CERDO)
# =========================================================================
def extract_boar_atlas(pig_ref_path: str, out_png: str) -> str:
    img = bpy.data.images.load(pig_ref_path)
    w, h = img.size
    px = np.array(img.pixels[:], dtype=np.float32).reshape((h, w, 4))[::-1]

    # Recuadro interior del atlas del cerdo para conservar exactamente su moteado pixel-art
    x0, x1 = 731, 1003
    y0, y1 = 341, 626
    crop = px[y0:y1, x0:x1, :3]
    ch, cw, _ = crop.shape

    size = 64
    pig_src = np.ones((size, size, 3), dtype=np.float32)
    for r in range(size):
        yc = (r + 0.5) * ch / size
        ry0 = max(0, int(yc - 0.8))
        ry1 = min(ch, int(yc + 0.9) + 1)
        for c in range(size):
            xc = (c + 0.5) * cw / size
            cx0 = max(0, int(xc - 0.8))
            cx1 = min(cw, int(xc + 0.9) + 1)
            pig_src[r, c] = np.median(crop[ry0:ry1, cx0:cx1, :], axis=(0, 1))

    # Evitar píxeles negros residuales del recorte en bordes exteriores
    pig_src[0, :] = pig_src[1, :]
    pig_src[:, 0] = pig_src[:, 1]
    pig_src[:, -1] = pig_src[:, -2]

    # Borrar los ojos viejos del atlas base usando piel limpia adyacente antes de teñir
    for r in range(10, 17):
        pink_l = pig_src[r, 11].copy()
        pink_r = pig_src[r, 19].copy()
        pig_src[r, 4:11] = pink_l
        pig_src[r, 20:27] = pink_r

    # Transformar pelaje rosa -> pelaje CAFÉ moteado conservando contraste y textura original
    out = np.ones((size, size, 4), dtype=np.float32)
    coffee_dark = np.array([0.165, 0.112, 0.082], dtype=np.float32)
    coffee_mid  = np.array([0.335, 0.228, 0.158], dtype=np.float32)
    coffee_warm = np.array([0.465, 0.330, 0.225], dtype=np.float32)
    snout_taupe = np.array([0.465, 0.325, 0.275], dtype=np.float32)

    for r in range(size):
        for c in range(size):
            rgb = pig_src[r, c]
            lum = float(0.299 * rgb[0] + 0.587 * rgb[1] + 0.114 * rgb[2])
            # Pezuñas inferiores ya oscuras (r >= 56, columnas de patas c < 50)
            if r >= 56 and c < 50:
                hoof_lum = max(0.35, min(1.0, lum * 1.45))
                col = np.array([0.16, 0.135, 0.125], dtype=np.float32) * hoof_lum
            else:
                # Normalizar luminancia original del moteado del cerdo (~0.25..0.68) a [0..1]
                t = max(0.0, min(1.0, (lum - 0.26) / 0.42))
                if t < 0.50:
                    k = t / 0.50
                    col = coffee_dark * (1.0 - k) + coffee_mid * k
                else:
                    k = (t - 0.50) / 0.50
                    col = coffee_mid * (1.0 - k) + coffee_warm * k

                # Zona delantera del disco del hocico (r=17..26, c=9..21): matiz pardo-rosado terroso
                if 17 <= r <= 26 and 9 <= c <= 21:
                    col = col * 0.45 + snout_taupe * 0.55

                # Oscurecer sutilmente parte baja de las patas justo arriba de la pezuña
                if 48 <= r <= 55 and c < 50:
                    col = col * 0.78

            out[r, c, :3] = np.clip(col, 0.04, 0.94)

    # Reservar esquina superior izquierda 4x2 para ojos planos 2D + parpadeo en shader:
    # - c=0..1, r=0..1: negro ojo 2D
    # - c=2..3, r=0..1: pelaje café de párpado (muestreado en vec2(0.047, 0.015))
    out[0:2, 0:2, :3] = np.array([0.08, 0.065, 0.06], dtype=np.float32)
    out[0:2, 2:4, :3] = coffee_mid

    # Nitidez a los dos puntitos de las fosas nasales
    nostril_col = np.array([0.11, 0.075, 0.070], dtype=np.float32)
    out[22:24, 12:14, :3] = nostril_col
    out[22:24, 17:19, :3] = nostril_col

    # Franja exclusiva para COLMILLOS de marfil (zona sin uso entre Ear.R y Ear.L: c=38..42, r=3..7)
    ivory_base = np.array([0.74, 0.68, 0.55], dtype=np.float32)
    ivory_tip  = np.array([0.92, 0.88, 0.76], dtype=np.float32)
    for r in range(3, 8):
        yn = (7 - r) / 4.0  # punta más clara arriba
        out[r, 38:43, :3] = ivory_base * (1.0 - yn) + ivory_tip * yn

    out_img = bpy.data.images.new("psx_boar_albedo", width=size, height=size, alpha=True)
    out_img.pixels = out[::-1].flatten().tolist()
    out_img.filepath_raw = out_png
    out_img.file_format = 'PNG'
    out_img.save()
    print(f"[boar] Atlas 64x64 café guardado en {out_png}")
    return out_png


def uv_tb(u: float, v_top: float, allow_eye_corner: bool = False) -> tuple[float, float]:
    u_min = 0.002 if allow_eye_corner else 0.036
    v_min = 0.002 if allow_eye_corner else 0.036
    u_c = max(u_min, min(0.992, u))
    v_c = max(v_min, min(0.992, v_top))
    return (u_c, 1.0 - v_c)


def uv_rect_lerp(un: float, vn: float, u0: float, u1: float, vt0: float, vt1: float) -> tuple[float, float]:
    u = u0 + max(0.0, min(1.0, un)) * (u1 - u0)
    vt = vt0 + max(0.0, min(1.0, vn)) * (vt1 - vt0)
    return uv_tb(u, vt)


# =========================================================================
# 2. MALLA EXACTA DEL CERDO + COLMILLOS CURVOS DE JABALÍ
# =========================================================================
def build_boar_mesh(tex_img) -> bpy.types.Object:
    bm = bmesh.new()
    uv_layer = bm.loops.layers.uv.new("UVMap")
    dvert_layer = bm.verts.layers.deform.new()

    bone_names = [
        "Root", "Hips", "Spine", "Chest", "Neck", "Head", "Jaw",
        "Ear.L", "Ear.R", "Tail_Base", "Tail_Tip",
        "LegFL_Upper", "LegFL_Lower",
        "LegFR_Upper", "LegFR_Lower",
        "LegBL_Upper", "LegBL_Lower",
        "LegBR_Upper", "LegBR_Lower",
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

    body_stations = [
        (-0.378, 0.422, 0.395, 0.320, 0.195, 0.175, 0.075, 0.125, 0.105, 0.048, 0.77, {"Hips": 1.0}),
        (-0.374, 0.452, 0.422, 0.335, 0.178, 0.168, 0.112, 0.168, 0.146, 0.068, 0.72, {"Hips": 1.0}),
        (-0.220, 0.486, 0.452, 0.340, 0.192, 0.172, 0.122, 0.180, 0.152, 0.070, 0.56, {"Hips": 0.75, "Spine": 0.25}),
        (-0.075, 0.494, 0.460, 0.340, 0.192, 0.160, 0.128, 0.186, 0.152, 0.072, 0.42, {"Spine": 0.80, "Chest": 0.20}),
        ( 0.075, 0.498, 0.462, 0.342, 0.190, 0.158, 0.126, 0.184, 0.152, 0.072, 0.28, {"Chest": 0.85, "Spine": 0.15}),
        ( 0.182, 0.500, 0.462, 0.345, 0.196, 0.166, 0.120, 0.176, 0.146, 0.070, 0.16, {"Chest": 0.90, "Neck": 0.10}),
        ( 0.265, 0.448, 0.418, 0.325, 0.220, 0.188, 0.096, 0.144, 0.114, 0.050, 0.06, {"Neck": 0.65, "Head": 0.35}),
    ]

    rings = []
    for (y_bl, z_top, z_up, z_mid, z_side, z_bot, w_up, w_mid, w_out, w_in, _ut, wts) in body_stations:
        wts_l_low = dict(wts)
        wts_r_low = dict(wts)
        if abs(y_bl - (-0.374)) < 0.01 or abs(y_bl - (-0.220)) < 0.01:
            wts_l_low = {"Hips": 0.55, "LegBL_Upper": 0.45}
            wts_r_low = {"Hips": 0.55, "LegBR_Upper": 0.45}
        elif abs(y_bl - 0.075) < 0.01 or abs(y_bl - 0.182) < 0.01:
            wts_l_low = {"Chest": 0.55, "LegFL_Upper": 0.45}
            wts_r_low = {"Chest": 0.55, "LegFR_Upper": 0.45}

        pts = [
            add_v((0.0,    y_bl, z_top),  wts),
            add_v((-w_up,  y_bl, z_up),   wts),
            add_v((-w_mid, y_bl, z_mid),  wts),
            add_v((-w_out, y_bl, z_side), wts_l_low),
            add_v((-w_in,  y_bl, z_bot),  wts_l_low),
            add_v(( w_in,  y_bl, z_bot),  wts_r_low),
            add_v(( w_out, y_bl, z_side), wts_r_low),
            add_v(( w_mid, y_bl, z_mid),  wts),
            add_v(( w_up,  y_bl, z_up),   wts),
        ]
        rings.append(pts)

    ring_vt = [0.445, 0.505, 0.605, 0.715, 0.760, 0.760, 0.715, 0.605, 0.505]
    leg_socket_intervals = {1, 4}

    for r in range(len(rings) - 1):
        r0 = rings[r]
        r1 = rings[r + 1]
        u0 = body_stations[r][10]
        u1 = body_stations[r + 1][10]
        for k in range(9):
            kn = (k + 1) % 9
            if r in leg_socket_intervals and k in (3, 5):
                continue
            vt_a = ring_vt[k]
            vt_b = ring_vt[kn]
            uvs = [uv_tb(u0, vt_a), uv_tb(u1, vt_a), uv_tb(u1, vt_b), uv_tb(u0, vt_b)]
            add_f([r0[k], r1[k], r1[kn], r0[kn]], uvs, smooth=True)

    rump_tip = add_v((0.0, -0.382, 0.305), {"Hips": 1.0})
    r_back = rings[0]
    for k in range(9):
        kn = (k + 1) % 9
        p_a = r_back[k].co
        p_b = r_back[kn].co
        uv_c = uv_tb(0.68, 0.58)
        uv_a = uv_tb(0.68 + p_a.x * 0.55, 0.58 - (p_a.z - 0.305) * 0.85)
        uv_b = uv_tb(0.68 + p_b.x * 0.55, 0.58 - (p_b.z - 0.305) * 0.85)
        add_f([rump_tip, r_back[kn], r_back[k]], [uv_c, uv_b, uv_a], smooth=True)

    LEG_UV_BOUNDS = {
        "FL": (0.045, 0.148),
        "FR": (0.228, 0.332),
        "BL": (0.418, 0.525),
        "BR": (0.608, 0.735),
    }

    def extrude_continuous_leg(leg_key: str, top_quad: list, x_sign: float, levels_y: list):
        u0, u1 = LEG_UV_BOUNDS[leg_key]
        x_profiles = [
            (0.144, 0.078),
            (0.141, 0.081),
            (0.141, 0.081),
            (0.142, 0.080),
        ]
        rings_leg = [top_quad]
        vts_leg = [0.800]
        smooth_flags = []

        for idx_lv, (z_lv, y_back, y_front, wts, vt, sm) in enumerate(levels_y):
            x_out, x_in = x_profiles[idx_lv]
            x_min, x_max = (-x_out, -x_in) if x_sign < 0 else (x_in, x_out)
            ring_pts = [
                add_v((x_min, y_back,  z_lv), wts),
                add_v((x_min, y_front, z_lv), wts),
                add_v((x_max, y_front, z_lv), wts),
                add_v((x_max, y_back,  z_lv), wts),
            ]
            rings_leg.append(ring_pts)
            vts_leg.append(vt)
            smooth_flags.append(sm)

        u_steps = [0.06, 0.36, 0.66, 0.94]
        for li in range(len(rings_leg) - 1):
            ra = rings_leg[li]
            rb = rings_leg[li + 1]
            vta = vts_leg[li]
            vtb = vts_leg[li + 1]
            sm = smooth_flags[li]
            for s in range(4):
                sn = (s + 1) % 4
                ua = u0 + u_steps[s] * (u1 - u0)
                ub = u0 + (u_steps[sn] if sn > s else 0.98) * (u1 - u0)
                add_f([ra[s], rb[s], rb[sn], ra[sn]], [uv_tb(ua, vta), uv_tb(ua, vtb), uv_tb(ub, vtb), uv_tb(ub, vta)], smooth=sm)

        bot = rings_leg[-1]
        um = 0.5 * (u0 + u1)
        add_f([bot[3], bot[2], bot[1], bot[0]], [uv_tb(um, 0.975)] * 4, smooth=False)

    r_hb, r_hf = rings[1], rings[2]
    r_fb, r_ff = rings[4], rings[5]

    front_lv_l = [
        (0.092, 0.094, 0.178, {"LegFL_Upper": 0.55, "LegFL_Lower": 0.45}, 0.855, True),
        (0.048, 0.112, 0.182, {"LegFL_Lower": 1.0}, 0.912, True),
        (0.044, 0.112, 0.182, {"LegFL_Lower": 1.0}, 0.935, False),
        (0.000, 0.112, 0.184, {"LegFL_Lower": 1.0}, 0.988, False),
    ]
    front_lv_r = [
        (0.092, 0.094, 0.178, {"LegFR_Upper": 0.55, "LegFR_Lower": 0.45}, 0.855, True),
        (0.048, 0.112, 0.182, {"LegFR_Lower": 1.0}, 0.912, True),
        (0.044, 0.112, 0.182, {"LegFR_Lower": 1.0}, 0.935, False),
        (0.000, 0.112, 0.184, {"LegFR_Lower": 1.0}, 0.988, False),
    ]
    hind_lv_l = [
        (0.118, -0.374, -0.278, {"LegBL_Upper": 0.55, "LegBL_Lower": 0.45}, 0.848, True),
        (0.048, -0.334, -0.260, {"LegBL_Lower": 1.0}, 0.912, True),
        (0.044, -0.332, -0.258, {"LegBL_Lower": 1.0}, 0.935, False),
        (0.000, -0.320, -0.248, {"LegBL_Lower": 1.0}, 0.988, False),
    ]
    hind_lv_r = [
        (0.118, -0.374, -0.278, {"LegBR_Upper": 0.55, "LegBR_Lower": 0.45}, 0.848, True),
        (0.048, -0.334, -0.260, {"LegBR_Lower": 1.0}, 0.912, True),
        (0.044, -0.332, -0.258, {"LegBR_Lower": 1.0}, 0.935, False),
        (0.000, -0.320, -0.248, {"LegBR_Lower": 1.0}, 0.988, False),
    ]

    extrude_continuous_leg("FL", [r_fb[3], r_ff[3], r_ff[4], r_fb[4]], -1.0, front_lv_l)
    extrude_continuous_leg("FR", [r_fb[5], r_ff[5], r_ff[6], r_fb[6]],  1.0, front_lv_r)
    extrude_continuous_leg("BL", [r_hb[3], r_hf[3], r_hf[4], r_hb[4]], -1.0, hind_lv_l)
    extrude_continuous_leg("BR", [r_hb[5], r_hf[5], r_hf[6], r_hb[6]],  1.0, hind_lv_r)

    def front_face_uv(x: float, z: float) -> tuple[float, float]:
        un = (0.118 - x) / 0.236
        u = 0.022 + max(0.0, min(1.0, un)) * (0.448 - 0.022)
        vn = (0.415 - z) / (0.415 - 0.235)
        vt = 0.035 + max(0.0, min(1.0, vn)) * (0.268 - 0.035)
        return uv_tb(u, vt)

    neck_ring = rings[6]
    brow_coords = [
        ( 0.000, 0.360, 0.388),
        (-0.062, 0.358, 0.368),
        (-0.094, 0.356, 0.308),
        (-0.068, 0.355, 0.236),
        (-0.034, 0.352, 0.198),
        ( 0.034, 0.352, 0.198),
        ( 0.068, 0.355, 0.236),
        ( 0.094, 0.356, 0.308),
        ( 0.062, 0.358, 0.368),
    ]
    brow_ring = [add_v(p, {"Head": 0.90, "Neck": 0.10}) for p in brow_coords]

    for k in range(9):
        kn = (k + 1) % 9
        pa, pb, pc, pd = neck_ring[k].co, brow_ring[k].co, brow_ring[kn].co, neck_ring[kn].co
        def skull_uv(pt):
            un = (0.150 - pt.x) / 0.300
            u = 0.04 + max(0.0, min(1.0, un)) * 0.38
            vt = 0.04 + max(0.0, min(1.0, (0.45 - pt.z) / 0.28)) * 0.12
            return uv_tb(u, vt)
        add_f([neck_ring[k], brow_ring[k], brow_ring[kn], neck_ring[kn]], [skull_uv(pa), skull_uv(pb), skull_uv(pc), skull_uv(pd)], smooth=True)

    snout_base_coords = [
        ( 0.000, 0.422, 0.302),
        (-0.042, 0.422, 0.292),
        (-0.056, 0.424, 0.258),
        (-0.052, 0.425, 0.226),
        (-0.032, 0.420, 0.204),
        ( 0.032, 0.420, 0.204),
        ( 0.052, 0.425, 0.226),
        ( 0.056, 0.424, 0.258),
        ( 0.042, 0.422, 0.292),
    ]
    snout_base = []
    for idx_s, p in enumerate(snout_base_coords):
        w = {"Jaw": 0.85, "Head": 0.15} if idx_s in (4, 5) else {"Head": 1.0}
        snout_base.append(add_v(p, w))

    for k in range(9):
        kn = (k + 1) % 9
        pa, pb, pc, pd = brow_ring[k].co, snout_base[k].co, snout_base[kn].co, brow_ring[kn].co
        if k in (2, 3, 4, 5, 6):
            if k in (2, 6):
                u_cheek = 0.39 if k == 2 else 0.07
                uvs = [uv_tb(u_cheek, 0.22), uv_tb(u_cheek, 0.26), uv_tb(u_cheek, 0.32), uv_tb(u_cheek, 0.26)]
            else:
                uvs = [uv_tb(0.06, 0.32), uv_tb(0.10, 0.37), uv_tb(0.12, 0.37), uv_tb(0.08, 0.32)]
        else:
            uvs = [front_face_uv(pa.x, pa.z), front_face_uv(pb.x, pb.z), front_face_uv(pc.x, pc.z), front_face_uv(pd.x, pd.z)]
        add_f([brow_ring[k], snout_base[k], snout_base[kn], brow_ring[kn]], uvs, smooth=True)

    REG_SNOUT_SIDE = (0.035, 0.105, 0.285, 0.395)
    REG_MOUTH = (0.485, 0.565, 0.065, 0.165)

    up_tip_coords = [
        ( 0.000, 0.468, 0.280),
        (-0.038, 0.468, 0.274),
        (-0.050, 0.470, 0.250),
        (-0.046, 0.468, 0.224),
        ( 0.046, 0.468, 0.224),
        ( 0.050, 0.470, 0.250),
        ( 0.038, 0.468, 0.274),
    ]
    up_tip = [add_v(p, {"Head": 1.0}) for p in up_tip_coords]
    up_base = [snout_base[0], snout_base[1], snout_base[2], snout_base[3], snout_base[6], snout_base[7], snout_base[8]]

    for s in range(len(up_tip)):
        sn = (s + 1) % len(up_tip)
        if s == 3:
            add_f([up_base[3], up_tip[3], up_tip[4], up_base[4]], [uv_rect_lerp(0.1, 0.1, *REG_MOUTH), uv_rect_lerp(0.1, 0.9, *REG_MOUTH), uv_rect_lerp(0.9, 0.9, *REG_MOUTH), uv_rect_lerp(0.9, 0.1, *REG_MOUTH)], smooth=False)
        else:
            add_f([up_base[s], up_tip[s], up_tip[sn], up_base[sn]], [uv_rect_lerp(0.1, 0.2, *REG_SNOUT_SIDE), uv_rect_lerp(0.9, 0.2, *REG_SNOUT_SIDE), uv_rect_lerp(0.9, 0.8, *REG_SNOUT_SIDE), uv_rect_lerp(0.1, 0.8, *REG_SNOUT_SIDE)], smooth=True)

    def snout_disk_uv(x: float, z: float) -> tuple[float, float]:
        un = (0.052 - x) / 0.104
        vn = (0.282 - z) / (0.282 - 0.202)
        return uv_rect_lerp(un, vn, 0.142, 0.338, 0.298, 0.400)

    snout_c = add_v((0.0, 0.471, 0.250), {"Head": 1.0})
    for s in range(len(up_tip)):
        sn = (s + 1) % len(up_tip)
        pa, pb = up_tip[s].co, up_tip[sn].co
        add_f([snout_c, up_tip[s], up_tip[sn]], [snout_disk_uv(0.0, 0.250), snout_disk_uv(pa.x, pa.z), snout_disk_uv(pb.x, pb.z)], smooth=False)

    jaw_base_top_l = add_v((-0.044, 0.418, 0.224), {"Jaw": 1.0})
    jaw_base_top_r = add_v(( 0.044, 0.418, 0.224), {"Jaw": 1.0})
    jaw_base_bot_l = snout_base[4]
    jaw_base_bot_r = snout_base[5]
    jaw_tip_top_l = add_v((-0.044, 0.466, 0.224), {"Jaw": 1.0})
    jaw_tip_top_r = add_v(( 0.044, 0.466, 0.224), {"Jaw": 1.0})
    jaw_tip_bot_l = add_v((-0.034, 0.460, 0.204), {"Jaw": 1.0})
    jaw_tip_bot_r = add_v(( 0.034, 0.460, 0.204), {"Jaw": 1.0})

    add_f([jaw_base_top_l, jaw_base_top_r, jaw_tip_top_r, jaw_tip_top_l], [uv_rect_lerp(0.1, 0.1, *REG_MOUTH), uv_rect_lerp(0.9, 0.1, *REG_MOUTH), uv_rect_lerp(0.9, 0.9, *REG_MOUTH), uv_rect_lerp(0.1, 0.9, *REG_MOUTH)], smooth=False)
    add_f([jaw_tip_top_l, jaw_tip_bot_l, jaw_tip_bot_r, jaw_tip_top_r], [snout_disk_uv(-0.044, 0.224), snout_disk_uv(-0.034, 0.204), snout_disk_uv(0.034, 0.204), snout_disk_uv(0.044, 0.224)], smooth=False)
    side_uvs = [uv_rect_lerp(0.1, 0.2, *REG_SNOUT_SIDE), uv_rect_lerp(0.9, 0.2, *REG_SNOUT_SIDE), uv_rect_lerp(0.9, 0.8, *REG_SNOUT_SIDE), uv_rect_lerp(0.1, 0.8, *REG_SNOUT_SIDE)]
    add_f([jaw_base_bot_l, jaw_tip_bot_l, jaw_tip_top_l, jaw_base_top_l], side_uvs, smooth=True)
    add_f([jaw_base_top_r, jaw_tip_top_r, jaw_tip_bot_r, jaw_base_bot_r], side_uvs, smooth=True)
    add_f([jaw_base_bot_r, jaw_tip_bot_r, jaw_tip_bot_l, jaw_base_bot_l], side_uvs, smooth=True)

    # ---------------------------------------------------------------------
    # COLMILLOS CURVOS DE MARFIL DEL JABALÍ (3 segmentos + punta afilada por lado)
    # ---------------------------------------------------------------------
    for sx in (-1.0, 1.0):
        tusk_specs = [
            # (centro(x,y,z), rx, ry, vt_marfil)
            (Vector((sx * 0.038, 0.444, 0.218)), 0.0105, 0.0115, 0.105), # raíz en comisura bucal
            (Vector((sx * 0.066, 0.464, 0.236)), 0.0082, 0.0090, 0.082), # curva exterior
            (Vector((sx * 0.074, 0.466, 0.268)), 0.0052, 0.0058, 0.062), # tramo ascendente
        ]
        tusk_rings = []
        for pos, rx, ry, _vt in tusk_specs:
            tusk_rings.append([
                add_v((pos.x,      pos.y + ry, pos.z), {"Jaw": 0.65, "Head": 0.35} if pos.z < 0.22 else {"Head": 0.55, "Jaw": 0.45}),
                add_v((pos.x + rx, pos.y,      pos.z), {"Jaw": 0.65, "Head": 0.35} if pos.z < 0.22 else {"Head": 0.55, "Jaw": 0.45}),
                add_v((pos.x,      pos.y - ry, pos.z), {"Jaw": 0.65, "Head": 0.35} if pos.z < 0.22 else {"Head": 0.55, "Jaw": 0.45}),
                add_v((pos.x - rx, pos.y,      pos.z), {"Jaw": 0.65, "Head": 0.35} if pos.z < 0.22 else {"Head": 0.55, "Jaw": 0.45}),
            ])
        for ri in range(len(tusk_rings) - 1):
            vta, vtb = tusk_specs[ri][3], tusk_specs[ri + 1][3]
            for s in range(4):
                sn = (s + 1) % 4
                ua = 0.600 + 0.012 * s
                ub = 0.600 + 0.012 * ((s + 1) % 4)
                add_f([tusk_rings[ri][s], tusk_rings[ri + 1][s], tusk_rings[ri + 1][sn], tusk_rings[ri][sn]], [uv_tb(ua, vta), uv_tb(ua, vtb), uv_tb(ub, vtb), uv_tb(ub, vta)], smooth=True)

        tusk_tip_v = add_v((sx * 0.065, 0.457, 0.296), {"Head": 0.55, "Jaw": 0.45})
        uv_t_tip = uv_tb(0.625, 0.052)
        last_tr = tusk_rings[-1]
        for s in range(4):
            sn = (s + 1) % 4
            add_f([last_tr[s], tusk_tip_v, last_tr[sn]], [uv_tb(0.61, 0.062), uv_t_tip, uv_tb(0.635, 0.062)], smooth=True)

    # ---------------------------------------------------------------------
    # OJOS PLANOS 2D (1 quad por ojo, 0 huesos extra, parpadeo GPU)
    # ---------------------------------------------------------------------
    for sx in (-1.0, 1.0):
        cx, cy, cz = sx * 0.079, 0.383, 0.312
        hw, hh = 0.0125, 0.0125
        tx, ty = sx * 0.62, -0.78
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

    # Orejas idénticas al cerdo
    for sx, ear_bone, ear_u_in in [(-1.0, "Ear.L", (0.675, 0.775)), (1.0, "Ear.R", (0.480, 0.580))]:
        eb_top_back  = add_v((sx * 0.072, 0.280, 0.412), {ear_bone: 0.80, "Head": 0.20})
        eb_top_front = add_v((sx * 0.068, 0.352, 0.388), {ear_bone: 0.80, "Head": 0.20})
        eb_bot       = add_v((sx * 0.088, 0.312, 0.352), {ear_bone: 0.80, "Head": 0.20})
        em_front     = add_v((sx * 0.148, 0.382, 0.402), {ear_bone: 1.0})
        em_back      = add_v((sx * 0.142, 0.285, 0.420), {ear_bone: 1.0})
        e_tip        = add_v((sx * 0.194, 0.362, 0.422), {ear_bone: 1.0})

        uv_o = [uv_tb(0.83, 0.16), uv_tb(0.89, 0.06), uv_tb(0.95, 0.16)]
        uv_i = [uv_tb(ear_u_in[0], 0.165), uv_tb(0.5 * (ear_u_in[0] + ear_u_in[1]), 0.045), uv_tb(ear_u_in[1], 0.165)]

        if sx < 0:
            add_f([eb_top_back, eb_top_front, em_front, em_back], [uv_o[0], uv_o[2], uv_o[1], uv_o[0]], smooth=False)
            add_f([em_back, em_front, e_tip], uv_o, smooth=False)
            add_f([eb_bot, em_back, e_tip], uv_i, smooth=False)
            add_f([eb_bot, e_tip, em_front], uv_i, smooth=False)
            add_f([eb_bot, em_front, eb_top_front], uv_o, smooth=False)
            add_f([eb_bot, eb_top_back, em_back], uv_o, smooth=False)
        else:
            add_f([eb_top_front, eb_top_back, em_back, em_front], [uv_o[0], uv_o[2], uv_o[1], uv_o[0]], smooth=False)
            add_f([em_front, em_back, e_tip], uv_o, smooth=False)
            add_f([eb_bot, e_tip, em_back], uv_i, smooth=False)
            add_f([eb_bot, em_front, e_tip], uv_i, smooth=False)
            add_f([eb_bot, eb_top_front, em_front], uv_o, smooth=False)
            add_f([eb_bot, em_back, eb_top_back], uv_o, smooth=False)

    # Colita rizada idéntica al cerdo
    tail_pts_spec = [
        (( 0.000, -0.372, 0.405), 0.015, {"Tail_Base": 0.75, "Hips": 0.25}, 0.80),
        (( 0.006, -0.412, 0.448), 0.013, {"Tail_Base": 1.0},                0.86),
        ((-0.010, -0.435, 0.456), 0.011, {"Tail_Tip":  0.85, "Tail_Base": 0.15}, 0.92),
        (( 0.008, -0.446, 0.415), 0.008, {"Tail_Tip":  1.0},                0.97),
    ]
    t_rings = []
    for (tx, ty, tz), rad, wts, _vt in tail_pts_spec:
        t_rings.append([
            add_v((tx,       ty, tz + rad), wts),
            add_v((tx - rad, ty, tz),       wts),
            add_v((tx,       ty, tz - rad), wts),
            add_v((tx + rad, ty, tz),       wts),
        ])
    for ti in range(len(t_rings) - 1):
        ra, rb = t_rings[ti], t_rings[ti + 1]
        vta, vtb = tail_pts_spec[ti][3], tail_pts_spec[ti + 1][3]
        for s in range(4):
            sn = (s + 1) % 4
            add_f([ra[s], rb[s], rb[sn], ra[sn]], [uv_tb(0.88, vta), uv_tb(0.88, vtb), uv_tb(0.94, vtb), uv_tb(0.94, vta)], smooth=True)
    te = t_rings[-1]
    add_f([te[0], te[1], te[2], te[3]], [uv_tb(0.91, 0.96)] * 4, smooth=False)

    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)

    mesh_data = bpy.data.meshes.new("BoarMesh")
    bm.to_mesh(mesh_data)
    bm.free()

    mesh_obj = bpy.data.objects.new("BoarMesh", mesh_data)
    bpy.context.collection.objects.link(mesh_obj)

    for bname in bone_names:
        mesh_obj.vertex_groups.new(name=bname)

    mat = bpy.data.materials.new("BoarPSXMat")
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

    print(f"[boar] Malla generada: {len(mesh_data.vertices)} vértices, {len(mesh_data.polygons)} polígonos")
    return mesh_obj


def build_armature(mesh_obj: bpy.types.Object) -> bpy.types.Object:
    arm_data = bpy.data.armatures.new("BoarArmature")
    arm_obj = bpy.data.objects.new("BoarArmature", arm_data)
    bpy.context.collection.objects.link(arm_obj)
    bpy.context.view_layer.objects.active = arm_obj
    bpy.ops.object.mode_set(mode='EDIT')
    eb = arm_data.edit_bones

    bones_def = {
        "Root":        (Vector((0.0, 0.0, 0.0)),        Vector((0.0, 0.12, 0.0)),       None),
        "Hips":        (Vector((0.0, -0.26, 0.31)),     Vector((0.0, -0.10, 0.32)),     "Root"),
        "Spine":       (Vector((0.0, -0.10, 0.32)),     Vector((0.0, 0.06, 0.33)),      "Hips"),
        "Chest":       (Vector((0.0, 0.06, 0.33)),      Vector((0.0, 0.20, 0.33)),      "Spine"),
        "Neck":        (Vector((0.0, 0.20, 0.33)),      Vector((0.0, 0.28, 0.31)),      "Chest"),
        "Head":        (Vector((0.0, 0.28, 0.31)),      Vector((0.0, 0.46, 0.26)),      "Neck"),
        "Jaw":         (Vector((0.0, 0.39, 0.224)),     Vector((0.0, 0.465, 0.214)),    "Head"),
        "Ear.L":       (Vector((-0.075, 0.315, 0.395)), Vector((-0.185, 0.350, 0.432)), "Head"),
        "Ear.R":       (Vector(( 0.075, 0.315, 0.395)), Vector(( 0.185, 0.350, 0.432)), "Head"),
        "Tail_Base":   (Vector((0.0, -0.372, 0.405)),   Vector((0.0, -0.415, 0.448)),   "Hips"),
        "Tail_Tip":    (Vector((0.0, -0.415, 0.448)),   Vector((0.0, -0.446, 0.415)),   "Tail_Base"),
        "LegFL_Upper": (Vector((-0.114, 0.130, 0.168)), Vector((-0.114, 0.136, 0.092)), "Chest"),
        "LegFL_Lower": (Vector((-0.114, 0.136, 0.092)), Vector((-0.114, 0.148, 0.0)),   "LegFL_Upper"),
        "LegFR_Upper": (Vector(( 0.114, 0.130, 0.168)), Vector(( 0.114, 0.136, 0.092)), "Chest"),
        "LegFR_Lower": (Vector(( 0.114, 0.136, 0.092)), Vector(( 0.114, 0.148, 0.0)),   "LegFR_Upper"),
        "LegBL_Upper": (Vector((-0.114, -0.310, 0.172)),Vector((-0.114, -0.326, 0.118)),"Hips"),
        "LegBL_Lower": (Vector((-0.114, -0.326, 0.118)),Vector((-0.114, -0.284, 0.0)),  "LegBL_Upper"),
        "LegBR_Upper": (Vector(( 0.114, -0.310, 0.172)),Vector(( 0.114, -0.326, 0.118)),"Hips"),
        "LegBR_Lower": (Vector(( 0.114, -0.326, 0.118)),Vector(( 0.114, -0.284, 0.0)),  "LegBR_Upper"),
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
        print(f"[boar] Acción '{name}' creada (frames 0..{frame_end})")

    def anim_idle(arm, end_f):
        frames = list(range(0, end_f, 4)) + [end_f]
        for f in frames:
            t = (f / float(end_f)) * math.tau
            breath = math.sin(t)
            tail_w = math.sin(t * 2.0)
            ear_w = math.sin(t) * 4.5
            reset_pose(arm)
            set_bone_pose(arm, "Chest", f, rot_deg=(breath * 1.2, 0.0, 0.0), loc=(0.0, 0.0, breath * 0.003))
            set_bone_pose(arm, "Head", f, rot_deg=(math.sin(t * 2.0) * 2.5, math.sin(t) * 3.0, 0.0))
            set_bone_pose(arm, "Ear.L", f, rot_deg=(0.0, 0.0, ear_w))
            set_bone_pose(arm, "Ear.R", f, rot_deg=(0.0, 0.0, -ear_w))
            set_bone_pose(arm, "Tail_Base", f, rot_deg=(breath * 3.0, 0.0, tail_w * 12.0))
            set_bone_pose(arm, "Tail_Tip", f, rot_deg=(0.0, 0.0, tail_w * 16.0))
    build_action("idle", 32, anim_idle)

    def anim_walk(arm, end_f):
        frames = list(range(0, end_f, 2)) + [end_f]
        for f in frames:
            p = (f / float(end_f)) * math.tau
            sa, ca = math.sin(p), math.cos(p)
            sb, cb = math.sin(p + math.pi), math.cos(p + math.pi)
            bob = abs(math.sin(p)) * 0.010
            reset_pose(arm)
            set_bone_pose(arm, "Hips", f, rot_deg=(math.sin(p * 2.0) * 1.5, math.sin(p) * 2.5, 0.0), loc=(0.0, 0.0, bob))
            set_bone_pose(arm, "Chest", f, rot_deg=(math.cos(p * 2.0) * 1.5, -math.sin(p) * 2.5, 0.0))
            set_bone_pose(arm, "Head", f, rot_deg=(math.sin(p * 2.0) * 3.5, math.sin(p) * 2.0, 0.0))
            set_bone_pose(arm, "Ear.L", f, rot_deg=(0.0, math.sin(p * 2.0) * 5.0, 4.0))
            set_bone_pose(arm, "Ear.R", f, rot_deg=(0.0, math.sin(p * 2.0) * 5.0, -4.0))
            set_bone_pose(arm, "Tail_Base", f, rot_deg=(0.0, 0.0, math.sin(p) * 16.0))
            set_bone_pose(arm, "LegFL_Upper", f, rot_deg=(sa * 24.0, 0.0, 0.0))
            set_bone_pose(arm, "LegFL_Lower", f, rot_deg=(max(0.0, -ca) * 26.0, 0.0, 0.0))
            set_bone_pose(arm, "LegBR_Upper", f, rot_deg=(sa * 22.0, 0.0, 0.0))
            set_bone_pose(arm, "LegBR_Lower", f, rot_deg=(max(0.0, ca) * 22.0, 0.0, 0.0))
            set_bone_pose(arm, "LegFR_Upper", f, rot_deg=(sb * 24.0, 0.0, 0.0))
            set_bone_pose(arm, "LegFR_Lower", f, rot_deg=(max(0.0, -cb) * 26.0, 0.0, 0.0))
            set_bone_pose(arm, "LegBL_Upper", f, rot_deg=(sb * 22.0, 0.0, 0.0))
            set_bone_pose(arm, "LegBL_Lower", f, rot_deg=(max(0.0, cb) * 22.0, 0.0, 0.0))
    build_action("walk", 24, anim_walk)

    def anim_run(arm, end_f):
        frames = list(range(0, end_f, 2)) + [end_f]
        for f in frames:
            p = (f / float(end_f)) * math.tau
            sf, sb = math.sin(p), math.sin(p + 1.8)
            jump_z = max(0.0, math.sin(p + 0.5)) * 0.042
            reset_pose(arm)
            set_bone_pose(arm, "Hips", f, rot_deg=(math.cos(p) * 7.0, 0.0, 0.0), loc=(0.0, 0.0, jump_z))
            set_bone_pose(arm, "Spine", f, rot_deg=(-math.cos(p) * 5.0, 0.0, 0.0))
            set_bone_pose(arm, "Head", f, rot_deg=(6.0 + math.sin(p) * 4.0, 0.0, 0.0))
            set_bone_pose(arm, "Ear.L", f, rot_deg=(0.0, -18.0, 8.0))
            set_bone_pose(arm, "Ear.R", f, rot_deg=(0.0, 18.0, -8.0))
            set_bone_pose(arm, "Tail_Base", f, rot_deg=(10.0, 0.0, math.sin(p * 2.0) * 22.0))
            set_bone_pose(arm, "LegFL_Upper", f, rot_deg=(sf * 36.0, 0.0, 0.0))
            set_bone_pose(arm, "LegFL_Lower", f, rot_deg=(max(0.0, -math.cos(p)) * 34.0, 0.0, 0.0))
            set_bone_pose(arm, "LegFR_Upper", f, rot_deg=(math.sin(p + 0.4) * 36.0, 0.0, 0.0))
            set_bone_pose(arm, "LegFR_Lower", f, rot_deg=(max(0.0, -math.cos(p + 0.4)) * 34.0, 0.0, 0.0))
            set_bone_pose(arm, "LegBL_Upper", f, rot_deg=(sb * 38.0, 0.0, 0.0))
            set_bone_pose(arm, "LegBL_Lower", f, rot_deg=(max(0.0, math.cos(p + 1.8)) * 30.0, 0.0, 0.0))
            set_bone_pose(arm, "LegBR_Upper", f, rot_deg=(math.sin(p + 2.2) * 38.0, 0.0, 0.0))
            set_bone_pose(arm, "LegBR_Lower", f, rot_deg=(max(0.0, math.cos(p + 2.2)) * 30.0, 0.0, 0.0))
    build_action("run", 16, anim_run)

    def anim_eat(arm, end_f):
        frames = list(range(0, end_f, 3)) + [end_f]
        for f in frames:
            p = (f / float(end_f)) * math.tau
            chew = max(0.0, math.sin(p * 3.0)) * 26.0
            nudge = math.sin(p * 2.0) * 5.0
            reset_pose(arm)
            set_bone_pose(arm, "Chest", f, rot_deg=(-8.0, 0.0, 0.0))
            set_bone_pose(arm, "Neck", f, rot_deg=(-20.0, 0.0, 0.0))
            set_bone_pose(arm, "Head", f, rot_deg=(-15.0 + math.sin(p * 2.0) * 4.0, nudge, 0.0))
            set_bone_pose(arm, "Jaw", f, rot_deg=(-chew, 0.0, 0.0))
            set_bone_pose(arm, "Ear.L", f, rot_deg=(0.0, 5.0, 10.0))
            set_bone_pose(arm, "Ear.R", f, rot_deg=(0.0, -5.0, -10.0))
            set_bone_pose(arm, "Tail_Base", f, rot_deg=(0.0, 0.0, math.sin(p * 2.0) * 14.0))
    build_action("eat", 36, anim_eat)

    def anim_oink(arm, end_f):
        keys = [
            (0,  0.0,   0.0,  0.0),
            (4,  10.0, -28.0, 12.0),
            (8,  5.0,  -6.0,  5.0),
            (13, 12.0, -32.0, 14.0),
            (19, 0.0,   0.0,  0.0),
        ]
        for f, head_p, jaw_p, ear_p in keys:
            reset_pose(arm)
            set_bone_pose(arm, "Neck", f, rot_deg=(head_p * 0.4, 0.0, 0.0))
            set_bone_pose(arm, "Head", f, rot_deg=(head_p, 0.0, 0.0))
            set_bone_pose(arm, "Jaw", f, rot_deg=(jaw_p, 0.0, 0.0))
            set_bone_pose(arm, "Ear.L", f, rot_deg=(0.0, 0.0, ear_p))
            set_bone_pose(arm, "Ear.R", f, rot_deg=(0.0, 0.0, -ear_p))
            set_bone_pose(arm, "Tail_Base", f, rot_deg=(10.0, 0.0, ear_p))
    build_action("oink", 19, anim_oink)

    def anim_hurt(arm, end_f):
        keys = [
            (0,  0.0,   0.0,  0.0,   0.0),
            (3,  14.0, -32.0, 0.04,  24.0),
            (7,  8.0,  -20.0, 0.02,  14.0),
            (13, 0.0,   0.0,  0.0,   0.0),
        ]
        for f, body_p, jaw_p, lift_z, leg_p in keys:
            reset_pose(arm)
            set_bone_pose(arm, "Hips", f, rot_deg=(body_p, 0.0, 8.0 if f == 3 else 0.0), loc=(0.0, -0.03 if f == 3 else 0.0, lift_z))
            set_bone_pose(arm, "Head", f, rot_deg=(body_p, 0.0, 0.0))
            set_bone_pose(arm, "Jaw", f, rot_deg=(jaw_p, 0.0, 0.0))
            set_bone_pose(arm, "LegFL_Upper", f, rot_deg=(leg_p, 0.0, 0.0))
            set_bone_pose(arm, "LegFR_Upper", f, rot_deg=(leg_p, 0.0, 0.0))
    build_action("hurt", 13, anim_hurt)

    def anim_death(arm, end_f):
        keys = [
            (0,  0.0,  0.0,   0.0,  -10.0, 0.0),
            (5,  28.0, 0.08,  0.03, -28.0, 18.0),
            (11, 72.0, 0.16, -0.05, -20.0, 26.0),
            (16, 88.0, 0.185,-0.12, -14.0, 14.0),
            (20, 88.0, 0.185,-0.14, -10.0, 20.0),
            (23, 88.0, 0.185,-0.14, -10.0, 16.0),
        ]
        for f, roll_y, z_off, x_off, jaw_p, leg_spasm in keys:
            reset_pose(arm)
            set_bone_pose(arm, "Root", f, rot_deg=(0.0, roll_y, 0.0), loc=(x_off, 0.0, z_off))
            set_bone_pose(arm, "Head", f, rot_deg=(-6.0, 0.0, 6.0 if f >= 11 else 0.0))
            set_bone_pose(arm, "Jaw", f, rot_deg=(jaw_p, 0.0, 0.0))
            set_bone_pose(arm, "LegFL_Upper", f, rot_deg=(leg_spasm, 0.0, 0.0))
            set_bone_pose(arm, "LegFR_Upper", f, rot_deg=(-leg_spasm * 0.6, 0.0, 0.0))
            set_bone_pose(arm, "LegBL_Upper", f, rot_deg=(leg_spasm * 0.8, 0.0, 0.0))
            set_bone_pose(arm, "LegBR_Upper", f, rot_deg=(-leg_spasm * 0.5, 0.0, 0.0))
    build_action("death", 23, anim_death)


def main():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    extract_boar_atlas(PIG_REF_IMAGE_PATH, OUT_PNG)
    tex_img = bpy.data.images.load(OUT_PNG)

    mesh_obj = build_boar_mesh(tex_img)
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
    print(f">>> GLB DEL JABALÍ PSX EXPORTADO EN: {OUT_GLB} <<<")


if __name__ == "__main__":
    main()
