"""
Generador procedural del Zopilote PSX (assets/fauna/vulture/psx_vulture.glb + psx_vulture_albedo.png)
para el Motor de Fauna VAT (FaunaEngine), reconstruido fielmente a partir de las 5 vistas
y el atlas de la referencia.

Características principales (v2 pulida):
- Postura encorvada fiel al perfil de referencia: cuello rojo corto proyectado hacia adelante,
  corona de cabeza apenas por encima de la joroba dorsal, y ojos planos 2D con parpadeo en shader.
- Pico ganchudo crema-beige robusto y cerrado en reposo, con mandíbula inferior articulada (Jaw).
- Collarín blanco-crema esponjoso completamente sellado alrededor de la base del cuello (sin huecos).
- Alas plegadas a los flancos (Wing.L / Wing.R) con UVs limpias del plumaje oscuro, muslos cónicos
  sin escalón y tarsos rosa-grisáceo anillados con 4 dedos planos en z = 0.0.
- 7 animaciones en NLA tracks a 24 FPS: idle, walk, run, eat, squawk, hurt, death.
"""

import math
import os
import bpy
import bmesh
import numpy as np
from mathutils import Vector, Euler

REF_IMAGE_PATH = r"C:\Users\Eduardo Contreras\.gemini\antigravity\brain\ece418a1-829b-4e5d-b73e-95a37691e52c\.user_uploaded\media_1796349973067_d1eb07ca.jpg"
PROJECT_DIR = r"C:\Users\Eduardo Contreras\Documents\play-sector-x"
OUT_DIR = os.path.join(PROJECT_DIR, "assets", "fauna", "vulture")
OUT_PNG = os.path.join(OUT_DIR, "psx_vulture_albedo.png")
OUT_GLB = os.path.join(OUT_DIR, "psx_vulture.glb")

os.makedirs(OUT_DIR, exist_ok=True)


def extract_clean_atlas(ref_path: str, out_png: str) -> str:
    img = bpy.data.images.load(ref_path)
    w, h = img.size
    px = np.array(img.pixels[:], dtype=np.float32).reshape((h, w, 4))[::-1]

    x0, x1 = 745, 1007
    y0, y1 = 351, 645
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

    # Muestrear tono rojo limpio de la cabeza (r=3..7, c=9..14)
    head_skin = np.median(out[3:8, 9:15, :3], axis=(0, 1))

    # Limpiar completamente el ojo pintado original en la zona roja de la cabeza (r=3..7, c=4..9)
    for r in range(3, 8):
        for c in range(4, 10):
            pix = out[r, c, :3]
            if float(pix[0]) < 0.44 or float(pix.mean()) < 0.28:
                out[r, c, :3] = head_skin

    # Esquina superior izquierda 4x2 reservada para los ojos planos 2D + parpadeo en shader:
    # - c=0..1, r=0..1: negro ojo plano 2D (UV.x < 0.032, UV.y < 0.032)
    # - c=2..3, r=0..1: piel roja de párpado (muestreado en vec2(0.047, 0.015) por fauna_vat.gdshader)
    out[0:2, 0:2, :3] = np.array([0.05, 0.04, 0.04], dtype=np.float32)
    out[0:2, 2:4, :3] = head_skin

    out_img = bpy.data.images.new("psx_vulture_albedo", width=size, height=size, alpha=True)
    out_img.pixels = out[::-1].flatten().tolist()
    out_img.filepath_raw = out_png
    out_img.file_format = 'PNG'
    out_img.save()
    print(f"[vulture] Atlas 64x64 guardado en {out_png} (head_skin={head_skin.round(3).tolist()})")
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


def build_vulture_mesh(tex_img) -> bpy.types.Object:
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

    # Regiones UV del atlas 64x64 del zopilote (sin bordes claros ni zona de patas)
    REG_BEAK = (0.014, 0.066, 0.145, 0.212)   # Pico crema-beige
    REG_HEAD = (0.085, 0.185, 0.062, 0.195)   # Piel roja pura cabeza/cuello (sin borde blanco del collarín)
    REG_RUFF = (0.265, 0.370, 0.070, 0.255)   # Collarín blanco-crema
    REG_BODY = (0.520, 0.940, 0.060, 0.280)   # Plumaje oscuro torso/espalda (evita la línea gris en vt=0.36)
    REG_WING = (0.060, 0.460, 0.430, 0.900)   # Plumaje diagonal de alas
    REG_TAIL = (0.140, 0.440, 0.440, 0.850)   # Plumas de cola oscuras
    REG_LEG  = (0.742, 0.785, 0.460, 0.860)   # Tarsos rosa-grisáceo
    REG_CLAW = (0.742, 0.785, 0.780, 0.950)   # Dedos pálidos hacia punta oscura

    # ---------------------------------------------------------------------
    # A. CUERPO ENCORVADO Y ROBUSTO (hombros altos z=0.43, pecho diagonal)
    # ---------------------------------------------------------------------
    body_stations = [
        # y_bl,  z_top, z_up,  z_mid, z_low, z_bot, w_up,  w_mid, w_low, u_tex, weights
        (-0.185, 0.286, 0.272, 0.230, 0.188, 0.170, 0.040, 0.064, 0.042, 0.92, {"Hips": 0.70, "Tail": 0.30}),
        (-0.100, 0.354, 0.335, 0.264, 0.194, 0.164, 0.078, 0.110, 0.076, 0.80, {"Hips": 0.78, "Spine": 0.22}),
        (-0.005, 0.422, 0.398, 0.304, 0.205, 0.166, 0.094, 0.124, 0.086, 0.68, {"Spine": 0.70, "Chest": 0.30}),
        ( 0.088, 0.416, 0.394, 0.310, 0.232, 0.198, 0.088, 0.116, 0.080, 0.58, {"Chest": 0.85, "Spine": 0.15}),
        ( 0.158, 0.392, 0.372, 0.312, 0.262, 0.238, 0.064, 0.086, 0.056, 0.52, {"Chest": 0.75, "Neck": 0.25}),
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

    seg_vt_body = [0.06, 0.10, 0.16, 0.22, 0.28, 0.22, 0.16, 0.10]
    for r in range(len(rings) - 1):
        r0, r1 = rings[r], rings[r + 1]
        u0, u1 = body_stations[r][9], body_stations[r + 1][9]
        for k in range(8):
            kn = (k + 1) % 8
            add_f(
                [r0[k], r1[k], r1[kn], r0[kn]],
                [uv_tb(u0, seg_vt_body[k]), uv_tb(u1, seg_vt_body[k]), uv_tb(u1, seg_vt_body[kn]), uv_tb(u0, seg_vt_body[kn])],
                smooth=True,
            )

    # ---------------------------------------------------------------------
    # B. COLA ANCHA EN ABANICO OSCURO
    # ---------------------------------------------------------------------
    tail_mid = [
        add_v(( 0.000, -0.275, 0.236), {"Tail": 1.0}),
        add_v((-0.034, -0.275, 0.230), {"Tail": 1.0}),
        add_v((-0.052, -0.272, 0.208), {"Tail": 1.0}),
        add_v((-0.036, -0.270, 0.188), {"Tail": 1.0}),
        add_v(( 0.000, -0.270, 0.184), {"Tail": 1.0}),
        add_v(( 0.036, -0.270, 0.188), {"Tail": 1.0}),
        add_v(( 0.052, -0.272, 0.208), {"Tail": 1.0}),
        add_v(( 0.034, -0.275, 0.230), {"Tail": 1.0}),
    ]
    tail_tip = [
        add_v(( 0.000, -0.382, 0.192), {"Tail": 1.0}),
        add_v((-0.036, -0.376, 0.194), {"Tail": 1.0}),
        add_v((-0.058, -0.365, 0.180), {"Tail": 1.0}),
        add_v((-0.034, -0.372, 0.168), {"Tail": 1.0}),
        add_v(( 0.000, -0.378, 0.168), {"Tail": 1.0}),
        add_v(( 0.034, -0.372, 0.168), {"Tail": 1.0}),
        add_v(( 0.058, -0.365, 0.180), {"Tail": 1.0}),
        add_v(( 0.036, -0.376, 0.194), {"Tail": 1.0}),
    ]
    r0_b = rings[0]
    for k in range(8):
        kn = (k + 1) % 8
        add_f(
            [tail_mid[k], r0_b[k], r0_b[kn], tail_mid[kn]],
            [
                uv_rect_lerp(0.50, 0.15 + 0.08 * k, *REG_TAIL),
                uv_rect_lerp(0.15, 0.15 + 0.08 * k, *REG_TAIL),
                uv_rect_lerp(0.15, 0.15 + 0.08 * kn, *REG_TAIL),
                uv_rect_lerp(0.50, 0.15 + 0.08 * kn, *REG_TAIL),
            ],
            smooth=True,
        )
        add_f(
            [tail_tip[k], tail_mid[k], tail_mid[kn], tail_tip[kn]],
            [
                uv_rect_lerp(0.92, 0.15 + 0.08 * k, *REG_TAIL),
                uv_rect_lerp(0.50, 0.15 + 0.08 * k, *REG_TAIL),
                uv_rect_lerp(0.50, 0.15 + 0.08 * kn, *REG_TAIL),
                uv_rect_lerp(0.92, 0.15 + 0.08 * kn, *REG_TAIL),
            ],
            smooth=True,
        )
    tail_end_c = add_v((0.0, -0.382, 0.180), {"Tail": 1.0})
    for k in range(8):
        kn = (k + 1) % 8
        add_f([tail_end_c, tail_tip[k], tail_tip[kn]], [uv_rect_lerp(0.95, 0.5, *REG_TAIL)] * 3, smooth=False)

    # ---------------------------------------------------------------------
    # C. ALAS GRANDES PLEGADAS (silueta elegante en flancos, puntas laterales
    #    visibles en vista frontal sin invadir el pecho, diamante dorsal atrás)
    # ---------------------------------------------------------------------
    for sx, w_bone in [(-1.0, "Wing.L"), (1.0, "Wing.R")]:
        w_sh = {w_bone: 0.72, "Chest": 0.28}
        w_fl = {w_bone: 1.0}

        # Anillo 0: hombro delantero pegado al costado (y=+0.082)
        w0 = [
            add_v((sx * 0.078,  0.082, 0.392), w_sh),
            add_v((sx * 0.124,  0.072, 0.348), w_sh),
            add_v((sx * 0.128,  0.068, 0.258), w_sh),
            add_v((sx * 0.084,  0.078, 0.242), w_sh),
        ]
        # Anillo 1: cresta angular del hombro/codo (y=-0.018)
        w1 = [
            add_v((sx * 0.084, -0.018, 0.416), w_fl),
            add_v((sx * 0.158, -0.025, 0.342), w_fl),
            add_v((sx * 0.156, -0.032, 0.175), w_fl), # cuelga lateralmente como punta en vista frontal
            add_v((sx * 0.098, -0.025, 0.205), w_fl),
        ]
        # Anillo 2: remiges medias (y=-0.165)
        w2 = [
            add_v((sx * 0.058, -0.165, 0.330), w_fl),
            add_v((sx * 0.128, -0.172, 0.270), w_fl),
            add_v((sx * 0.126, -0.180, 0.156), w_fl),
            add_v((sx * 0.074, -0.170, 0.188), w_fl),
        ]
        # Anillo 3: remiges traseras afilándose hacia punta (y=-0.275)
        w3 = [
            add_v((sx * 0.048, -0.275, 0.246), w_fl),
            add_v((sx * 0.092, -0.280, 0.220), w_fl),
            add_v((sx * 0.088, -0.285, 0.168), w_fl),
            add_v((sx * 0.054, -0.278, 0.184), w_fl),
        ]
        w_tip = add_v((sx * 0.068, -0.358, 0.192), w_fl)

        w_rings = [w0, w1, w2, w3]
        for ri in range(len(w_rings) - 1):
            ra, rb = w_rings[ri], w_rings[ri + 1]
            un0 = ri / 3.2
            un1 = (ri + 1) / 3.2
            for k in range(4):
                kn = (k + 1) % 4
                vn0 = 0.15 + 0.22 * k
                vn1 = 0.15 + 0.22 * kn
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
                uv_rect_lerp(0.85, 0.3, *REG_WING),
                uv_rect_lerp(0.85, 0.6, *REG_WING),
                uv_rect_lerp(0.98, 0.8, *REG_WING),
            ]
            if sx < 0:
                add_f([w3[k], w_tip, w3[kn]], [uv_t[0], uv_t[2], uv_t[1]], smooth=True)
            else:
                add_f([w3[kn], w_tip, w3[k]], [uv_t[1], uv_t[2], uv_t[0]], smooth=True)

    # ---------------------------------------------------------------------
    # D. COLLARÍN ESPONJOSO BLANCO-CREMA (sellado 100% dentro del cuello rojo)
    # ---------------------------------------------------------------------
    w_ruff_base = {"Chest": 0.65, "Neck": 0.35}
    w_ruff_mid  = {"Chest": 0.45, "Neck": 0.55}
    w_ruff_top  = {"Neck": 0.85, "Chest": 0.15}

    ruff_base = [
        add_v(( 0.000, 0.095, 0.408), w_ruff_base), # 0 nuca baja
        add_v((-0.070, 0.122, 0.388), w_ruff_base), # 1 hombro L
        add_v((-0.090, 0.158, 0.330), w_ruff_base), # 2 costado L
        add_v((-0.058, 0.180, 0.282), w_ruff_base), # 3 pecho V L
        add_v(( 0.000, 0.192, 0.254), w_ruff_base), # 4 punta V frontal en pecho
        add_v(( 0.058, 0.180, 0.282), w_ruff_base), # 5 pecho V R
        add_v(( 0.090, 0.158, 0.330), w_ruff_base), # 6 costado R
        add_v(( 0.070, 0.122, 0.388), w_ruff_base), # 7 hombro R
    ]
    ruff_mid = [
        add_v(( 0.000, 0.102, 0.442), w_ruff_mid),  # 0 cresta nuca (visible atrás y arriba)
        add_v((-0.074, 0.136, 0.422), w_ruff_mid),  # 1 sup L
        add_v((-0.096, 0.174, 0.356), w_ruff_mid),  # 2 mid L
        add_v((-0.064, 0.196, 0.308), w_ruff_mid),  # 3 low L
        add_v(( 0.000, 0.208, 0.280), w_ruff_mid),  # 4 frente V abultado
        add_v(( 0.064, 0.196, 0.308), w_ruff_mid),  # 5 low R
        add_v(( 0.096, 0.174, 0.356), w_ruff_mid),  # 6 mid R
        add_v(( 0.074, 0.136, 0.422), w_ruff_mid),  # 7 sup R
    ]
    # Anillo interior del collarín metido DENTRO del cuello (y=+0.15..+0.20, rx <= 0.032) para cero huecos
    ruff_top = [
        add_v(( 0.000, 0.148, 0.416), w_ruff_top),  # 0 interior nuca
        add_v((-0.026, 0.158, 0.408), w_ruff_top),  # 1 int L
        add_v((-0.030, 0.176, 0.380), w_ruff_top),  # 2 mid L
        add_v((-0.024, 0.190, 0.352), w_ruff_top),  # 3 low L
        add_v(( 0.000, 0.198, 0.326), w_ruff_top),  # 4 garganta V
        add_v(( 0.024, 0.190, 0.352), w_ruff_top),  # 5 low R
        add_v(( 0.030, 0.176, 0.380), w_ruff_top),  # 6 mid R
        add_v(( 0.026, 0.158, 0.408), w_ruff_top),  # 7 int R
    ]

    for k in range(8):
        kn = (k + 1) % 8
        add_f(
            [ruff_base[k], ruff_mid[k], ruff_mid[kn], ruff_base[kn]],
            [
                uv_rect_lerp(0.85, 0.1 + 0.1 * k, *REG_RUFF),
                uv_rect_lerp(0.45, 0.1 + 0.1 * k, *REG_RUFF),
                uv_rect_lerp(0.45, 0.1 + 0.1 * kn, *REG_RUFF),
                uv_rect_lerp(0.85, 0.1 + 0.1 * kn, *REG_RUFF),
            ],
            smooth=True,
        )
        add_f(
            [ruff_mid[k], ruff_top[k], ruff_top[kn], ruff_mid[kn]],
            [
                uv_rect_lerp(0.45, 0.1 + 0.1 * k, *REG_RUFF),
                uv_rect_lerp(0.15, 0.1 + 0.1 * k, *REG_RUFF),
                uv_rect_lerp(0.15, 0.1 + 0.1 * kn, *REG_RUFF),
                uv_rect_lerp(0.45, 0.1 + 0.1 * kn, *REG_RUFF),
            ],
            smooth=True,
        )

    # ---------------------------------------------------------------------
    # E. CUELLO CORTO ENCORVADO Y CABEZA ROJA PROYECTADA ADELANTE (z_top ~ 0.476)
    # ---------------------------------------------------------------------
    neck_low = [
        add_v(( 0.000, 0.145, 0.418), {"Neck": 0.90, "Chest": 0.10}),
        add_v((-0.028, 0.156, 0.410), {"Neck": 0.90, "Chest": 0.10}),
        add_v((-0.036, 0.174, 0.382), {"Neck": 0.90, "Chest": 0.10}),
        add_v((-0.026, 0.192, 0.348), {"Neck": 0.90, "Chest": 0.10}),
        add_v(( 0.000, 0.200, 0.326), {"Neck": 0.90, "Chest": 0.10}),
        add_v(( 0.026, 0.192, 0.348), {"Neck": 0.90, "Chest": 0.10}),
        add_v(( 0.036, 0.174, 0.382), {"Neck": 0.90, "Chest": 0.10}),
        add_v(( 0.028, 0.156, 0.410), {"Neck": 0.90, "Chest": 0.10}),
    ]
    neck_mid = [
        add_v(( 0.000, 0.184, 0.448), {"Neck": 0.65, "Head": 0.35}),
        add_v((-0.026, 0.194, 0.440), {"Neck": 0.65, "Head": 0.35}),
        add_v((-0.034, 0.208, 0.414), {"Neck": 0.65, "Head": 0.35}),
        add_v((-0.024, 0.220, 0.388), {"Neck": 0.65, "Head": 0.35}),
        add_v(( 0.000, 0.226, 0.376), {"Neck": 0.65, "Head": 0.35}),
        add_v(( 0.024, 0.220, 0.388), {"Neck": 0.65, "Head": 0.35}),
        add_v(( 0.034, 0.208, 0.414), {"Neck": 0.65, "Head": 0.35}),
        add_v(( 0.026, 0.194, 0.440), {"Neck": 0.65, "Head": 0.35}),
    ]
    head_crown = [
        add_v(( 0.000, 0.232, 0.478), {"Head": 1.0}), # 0 corona (apenas más alta que la espalda!)
        add_v((-0.030, 0.236, 0.468), {"Head": 1.0}), # 1 sien L
        add_v((-0.042, 0.240, 0.436), {"Head": 1.0}), # 2 mejilla/pómulo L
        add_v((-0.028, 0.242, 0.404), {"Head": 1.0}), # 3 mandíbula L
        add_v(( 0.000, 0.242, 0.392), {"Head": 1.0}), # 4 garganta sup
        add_v(( 0.028, 0.242, 0.404), {"Head": 1.0}), # 5 mandíbula R
        add_v(( 0.042, 0.240, 0.436), {"Head": 1.0}), # 6 mejilla/pómulo R
        add_v(( 0.030, 0.236, 0.468), {"Head": 1.0}), # 7 sien R
    ]
    head_brow = [
        add_v(( 0.000, 0.286, 0.462), {"Head": 1.0}), # 0 frente
        add_v((-0.022, 0.284, 0.452), {"Head": 1.0}), # 1 ceja L
        add_v((-0.030, 0.282, 0.432), {"Head": 1.0}), # 2 ojo/frente L
        add_v((-0.020, 0.282, 0.410), {"Head": 1.0}), # 3 comisura L
        add_v(( 0.000, 0.284, 0.402), {"Head": 1.0}), # 4 barbilla
        add_v(( 0.020, 0.282, 0.410), {"Head": 1.0}), # 5 comisura R
        add_v(( 0.030, 0.282, 0.432), {"Head": 1.0}), # 6 ojo/frente R
        add_v(( 0.022, 0.284, 0.452), {"Head": 1.0}), # 7 ceja R
    ]
    head_face_c = add_v((0.0, 0.298, 0.432), {"Head": 1.0})

    for k in range(8):
        kn = (k + 1) % 8
        uv_neck_a = [
            uv_rect_lerp(0.25, 0.25 + 0.08 * k, *REG_HEAD),
            uv_rect_lerp(0.55, 0.25 + 0.08 * k, *REG_HEAD),
            uv_rect_lerp(0.55, 0.25 + 0.08 * kn, *REG_HEAD),
            uv_rect_lerp(0.25, 0.25 + 0.08 * kn, *REG_HEAD),
        ]
        add_f([neck_low[k], neck_mid[k], neck_mid[kn], neck_low[kn]], uv_neck_a, smooth=True)
        add_f([neck_mid[k], head_crown[k], head_crown[kn], neck_mid[kn]], uv_neck_a, smooth=True)
        add_f([head_crown[k], head_brow[k], head_brow[kn], head_crown[kn]], uv_neck_a, smooth=True)
        add_f([head_face_c, head_brow[kn], head_brow[k]], uv_neck_a[:3], smooth=True)

    # PICO GANCHUDO ROBUSTO Y CERRADO EN REPOSO
    bk_uv = [
        uv_rect_lerp(0.15, 0.15, *REG_BEAK),
        uv_rect_lerp(0.85, 0.15, *REG_BEAK),
        uv_rect_lerp(0.85, 0.85, *REG_BEAK),
        uv_rect_lerp(0.15, 0.85, *REG_BEAK),
    ]
    bk0_t = add_v(( 0.000, 0.282, 0.456), {"Head": 1.0})
    bk0_l = add_v((-0.019, 0.282, 0.432), {"Head": 1.0})
    bk0_b = add_v(( 0.000, 0.282, 0.418), {"Head": 1.0})
    bk0_r = add_v(( 0.019, 0.282, 0.432), {"Head": 1.0})

    bk1_t = add_v(( 0.000, 0.326, 0.444), {"Head": 1.0})
    bk1_l = add_v((-0.013, 0.326, 0.422), {"Head": 1.0})
    bk1_b = add_v(( 0.000, 0.322, 0.412), {"Head": 1.0})
    bk1_r = add_v(( 0.013, 0.326, 0.422), {"Head": 1.0})

    bk2_t = add_v(( 0.000, 0.352, 0.416), {"Head": 1.0})
    bk2_l = add_v((-0.007, 0.346, 0.398), {"Head": 1.0})
    bk2_b = add_v(( 0.000, 0.340, 0.396), {"Head": 1.0})
    bk2_r = add_v(( 0.007, 0.346, 0.398), {"Head": 1.0})

    bk_tip = add_v((0.000, 0.352, 0.374), {"Head": 1.0})

    bk_r0 = [bk0_t, bk0_l, bk0_b, bk0_r]
    bk_r1 = [bk1_t, bk1_l, bk1_b, bk1_r]
    bk_r2 = [bk2_t, bk2_l, bk2_b, bk2_r]
    for s in range(4):
        sn = (s + 1) % 4
        add_f([bk_r0[s], bk_r1[s], bk_r1[sn], bk_r0[sn]], bk_uv, smooth=True)
        add_f([bk_r1[s], bk_r2[s], bk_r2[sn], bk_r1[sn]], bk_uv, smooth=True)
        add_f([bk_r2[s], bk_tip, bk_r2[sn]], bk_uv[:3], smooth=True)

    # Mandíbula inferior encajada limpiamente bajo el pico superior
    jw_l   = add_v((-0.015, 0.282, 0.424), {"Jaw": 1.0})
    jw_r   = add_v(( 0.015, 0.282, 0.424), {"Jaw": 1.0})
    jw_b   = add_v(( 0.000, 0.282, 0.408), {"Jaw": 1.0})
    jw_tip = add_v(( 0.000, 0.336, 0.406), {"Jaw": 1.0})
    add_f([jw_l, jw_b, jw_tip], bk_uv[:3], smooth=True)
    add_f([jw_b, jw_r, jw_tip], bk_uv[:3], smooth=True)
    add_f([jw_r, jw_l, jw_tip], bk_uv[:3], smooth=False)

    # Ojos planos 2D sin huesos (pegados a Head, esquina 2x2 reservada para parpadeo GPU)
    for sx in (-1.0, 1.0):
        cx = sx * 0.037
        cy = 0.264
        cz = 0.446
        hw = 0.0066
        hh = 0.0068
        tx = sx * 0.24
        ty = -0.97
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
    # F. MUSLOS CÓNICOS EMPLUMADOS + PATAS ROSA-GRISÁCEO + 4 DEDOS EN z=0.0
    # ---------------------------------------------------------------------
    for sx, leg_b, foot_b in [(-1.0, "Leg.L", "Foot.L"), (1.0, "Leg.R", "Foot.R")]:
        lx = sx * 0.056
        shank_rings = [
            # z,     y_off, rad,   weights,                       reg,      vt_pair
            (0.195, -0.020, 0.040, {leg_b: 0.60, "Hips": 0.40}, REG_BODY, (0.10, 0.24)), # muslo cónico sup
            (0.114, -0.024, 0.017, {leg_b: 0.92, "Hips": 0.08}, REG_BODY, (0.24, 0.35)), # muslo cónico inf (sin escalón!)
            (0.108, -0.024, 0.015, {leg_b: 1.0},                REG_LEG,  (0.46, 0.56)), # tope tarso
            (0.064, -0.022, 0.014, {leg_b: 0.85, foot_b: 0.15}, REG_LEG,  (0.56, 0.72)), # tarso medio
            (0.018, -0.018, 0.013, {foot_b: 0.80, leg_b: 0.20}, REG_LEG,  (0.72, 0.86)), # tobillo
        ]
        s_rings = []
        for sz, sy, rad, wts, _reg, _vp in shank_rings:
            s_rings.append([
                add_v((lx - rad, sy - rad, sz), wts),
                add_v((lx - rad, sy + rad, sz), wts),
                add_v((lx + rad, sy + rad, sz), wts),
                add_v((lx + rad, sy - rad, sz), wts),
            ])
        for ri in range(len(s_rings) - 1):
            ra, rb = s_rings[ri], s_rings[ri + 1]
            reg = shank_rings[ri + 1][4]
            vt0, vt1 = shank_rings[ri + 1][5]
            uv_s = [
                uv_tb(reg[0] + 0.008, vt0),
                uv_tb(reg[0] + 0.008, vt1),
                uv_tb(reg[1] - 0.008, vt1),
                uv_tb(reg[1] - 0.008, vt0),
            ]
            for s in range(4):
                sn = (s + 1) % 4
                add_f([ra[s], rb[s], rb[sn], ra[sn]], uv_s, smooth=(ri < 2))

        ank_y = -0.018
        toes_spec = [
            (sx * 0.000,  0.080), # dedo central largo
            (sx * -0.038, 0.062), # dedo interno
            (sx *  0.040, 0.060), # dedo externo
            (sx *  0.000,-0.052), # espolón trasero
        ]
        for dx, dy in toes_spec:
            d_len = math.hypot(dx, dy)
            px_n = (-dy / d_len) * 0.0078
            py_n = ( dx / d_len) * 0.0078
            b0 = add_v((lx - px_n, ank_y - py_n, 0.017), {foot_b: 1.0})
            b1 = add_v((lx + px_n, ank_y + py_n, 0.017), {foot_b: 1.0})
            b2 = add_v((lx + px_n, ank_y + py_n, 0.000), {foot_b: 1.0})
            b3 = add_v((lx - px_n, ank_y - py_n, 0.000), {foot_b: 1.0})
            tip_t = add_v((lx + dx, ank_y + dy, 0.006), {foot_b: 1.0})
            tip_b = add_v((lx + dx, ank_y + dy, 0.000), {foot_b: 1.0})

            c_uv_quad = [
                uv_rect_lerp(0.2, 0.1, *REG_CLAW),
                uv_rect_lerp(0.8, 0.1, *REG_CLAW),
                uv_rect_lerp(0.8, 0.95, *REG_CLAW),
                uv_rect_lerp(0.2, 0.95, *REG_CLAW),
            ]
            c_uv_tri = [
                uv_rect_lerp(0.2, 0.1, *REG_CLAW),
                uv_rect_lerp(0.8, 0.1, *REG_CLAW),
                uv_rect_lerp(0.5, 0.95, *REG_CLAW),
            ]
            add_f([b0, b1, tip_t], c_uv_tri, smooth=False)
            add_f([b1, b2, tip_b, tip_t], c_uv_quad, smooth=False)
            add_f([b3, b0, tip_t, tip_b], c_uv_quad, smooth=False)
            add_f([b2, b3, tip_b], c_uv_tri, smooth=False)

    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bmesh.ops.triangulate(bm, faces=bm.faces[:])

    mesh_data = bpy.data.meshes.new("VultureMesh")
    bm.to_mesh(mesh_data)
    bm.free()

    mesh_obj = bpy.data.objects.new("VultureMesh", mesh_data)
    bpy.context.collection.objects.link(mesh_obj)

    for bname in bone_names:
        mesh_obj.vertex_groups.new(name=bname)

    mat = bpy.data.materials.new("VulturePSXMat")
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

    print(f"[vulture] Malla PSX creada: {len(mesh_data.vertices)} vértices, {len(mesh_data.polygons)} triángulos")
    return mesh_obj


def build_armature(mesh_obj: bpy.types.Object) -> bpy.types.Object:
    arm_data = bpy.data.armatures.new("VultureArmature")
    arm_obj = bpy.data.objects.new("VultureArmature", arm_data)
    bpy.context.collection.objects.link(arm_obj)
    bpy.context.view_layer.objects.active = arm_obj
    bpy.ops.object.mode_set(mode='EDIT')
    eb = arm_data.edit_bones

    bones_def = {
        "Root":   (Vector((0.0, 0.0, 0.0)),         Vector((0.0, 0.14, 0.0)),         None),
        "Hips":   (Vector((0.0, -0.08, 0.24)),      Vector((0.0, 0.00, 0.26)),        "Root"),
        "Spine":  (Vector((0.0, 0.00, 0.26)),       Vector((0.0, 0.08, 0.30)),        "Hips"),
        "Chest":  (Vector((0.0, 0.08, 0.30)),       Vector((0.0, 0.15, 0.34)),        "Spine"),
        "Neck":   (Vector((0.0, 0.15, 0.34)),       Vector((0.0, 0.21, 0.41)),        "Chest"),
        "Head":   (Vector((0.0, 0.21, 0.41)),       Vector((0.0, 0.29, 0.44)),        "Neck"),
        "Jaw":    (Vector((0.0, 0.28, 0.41)),       Vector((0.0, 0.34, 0.40)),        "Head"),
        "Tail":   (Vector((0.0, -0.18, 0.24)),      Vector((0.0, -0.37, 0.18)),       "Hips"),
        # Alas alineadas hacia atrás (-Y) con Z arriba para apertura limpia en Z y aleteo vertical en X
        "Wing.L": (Vector((-0.095, 0.04, 0.34)),    Vector((-0.095, -0.22, 0.27)),    "Chest"),
        "Wing.R": (Vector(( 0.095, 0.04, 0.34)),    Vector(( 0.095, -0.22, 0.27)),    "Chest"),
        "Leg.L":  (Vector((-0.056, -0.024, 0.17)),  Vector((-0.056, -0.018, 0.018)), "Hips"),
        "Foot.L": (Vector((-0.056, -0.018, 0.018)), Vector((-0.056,  0.060, 0.004)), "Leg.L"),
        "Leg.R":  (Vector(( 0.056, -0.024, 0.17)),  Vector(( 0.056, -0.018, 0.018)), "Hips"),
        "Foot.R": (Vector(( 0.056, -0.018, 0.018)), Vector(( 0.056,  0.060, 0.004)), "Leg.R"),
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
        print(f"[vulture] Acción '{name}' creada (frames 0..{frame_end})")

    # 1. IDLE
    def anim_idle(arm, end_f):
        frames = list(range(0, end_f, 4)) + [end_f]
        for f in frames:
            t = (f / float(end_f)) * math.tau
            reset_pose(arm)
            set_bone_pose(arm, "Chest", f, rot_deg=(math.sin(t) * 1.8, 0.0, 0.0), loc=(0.0, 0.0, math.sin(t) * 0.004))
            set_bone_pose(arm, "Neck", f, rot_deg=(math.sin(t) * 2.5, math.sin(t) * 5.0, 0.0))
            set_bone_pose(arm, "Head", f, rot_deg=(math.sin(t * 2.0) * 4.0, math.sin(t) * 14.0, math.sin(t) * 3.0))
            set_bone_pose(arm, "Tail", f, rot_deg=(math.sin(t * 2.0) * 3.0, 0.0, 0.0))
    build_action("idle", 36, anim_idle)

    # 2. WALK
    def anim_walk(arm, end_f):
        frames = list(range(0, end_f, 2)) + [end_f]
        for f in frames:
            p = (f / float(end_f)) * math.tau
            sa, sb = math.sin(p), math.sin(p + math.pi)
            bob_z = abs(math.sin(p)) * 0.015
            reset_pose(arm)
            set_bone_pose(arm, "Hips", f, rot_deg=(math.sin(p * 2.0) * 3.0, math.sin(p) * 5.0, math.sin(p) * 3.5), loc=(0.0, 0.0, bob_z))
            set_bone_pose(arm, "Neck", f, rot_deg=(-math.sin(p * 2.0) * 10.0, 0.0, 0.0))
            set_bone_pose(arm, "Head", f, rot_deg=(math.sin(p * 2.0) * 8.0, -math.sin(p) * 4.0, 0.0))
            set_bone_pose(arm, "Wing.L", f, rot_deg=(math.sin(p) * 4.0, 0.0, -5.0))
            set_bone_pose(arm, "Wing.R", f, rot_deg=(-math.sin(p) * 4.0, 0.0, 5.0))
            set_bone_pose(arm, "Tail", f, rot_deg=(math.sin(p * 2.0) * 5.0, 0.0, 0.0))
            set_bone_pose(arm, "Leg.L", f, rot_deg=(sa * 28.0, 0.0, 0.0))
            set_bone_pose(arm, "Foot.L", f, rot_deg=(max(0.0, -math.cos(p)) * 22.0, 0.0, 0.0))
            set_bone_pose(arm, "Leg.R", f, rot_deg=(sb * 28.0, 0.0, 0.0))
            set_bone_pose(arm, "Foot.R", f, rot_deg=(max(0.0, -math.cos(p + math.pi)) * 22.0, 0.0, 0.0))
    build_action("walk", 24, anim_walk)

    # 3. RUN: saltos rápidos con alas abiertas (-Z/+Z) y aleteo vertical (+X/-X)
    def anim_run(arm, end_f):
        frames = list(range(0, end_f, 2)) + [end_f]
        for f in frames:
            p = (f / float(end_f)) * math.tau
            flap = math.sin(p * 2.0) * 36.0
            jump_z = max(0.0, math.sin(p * 2.0)) * 0.060
            reset_pose(arm)
            set_bone_pose(arm, "Hips", f, rot_deg=(-12.0, 0.0, math.sin(p) * 4.0), loc=(0.0, 0.0, jump_z))
            set_bone_pose(arm, "Chest", f, rot_deg=(-8.0, 0.0, 0.0))
            set_bone_pose(arm, "Neck", f, rot_deg=(-8.0, 0.0, 0.0))
            set_bone_pose(arm, "Head", f, rot_deg=(14.0, 0.0, 0.0))
            set_bone_pose(arm, "Jaw", f, rot_deg=(-16.0, 0.0, 0.0))
            set_bone_pose(arm, "Wing.L", f, rot_deg=(12.0 + flap, 0.0, -64.0))
            set_bone_pose(arm, "Wing.R", f, rot_deg=(12.0 + flap, 0.0,  64.0))
            set_bone_pose(arm, "Tail", f, rot_deg=(16.0, 0.0, 0.0))
            set_bone_pose(arm, "Leg.L", f, rot_deg=(math.sin(p) * 42.0, 0.0, 0.0))
            set_bone_pose(arm, "Leg.R", f, rot_deg=(math.sin(p + math.pi) * 42.0, 0.0, 0.0))
    build_action("run", 16, anim_run)

    # 4. EAT: picotazos hacia el suelo abriendo la mandíbula
    def anim_eat(arm, end_f):
        keys = [
            (0,  -20.0, -32.0, -22.0,   0.0, -14.0),
            (6,  -34.0, -48.0, -30.0, -24.0, -22.0),
            (12, -16.0, -20.0, -10.0,  -2.0, -10.0),
            (18, -36.0, -50.0, -30.0, -26.0, -24.0),
            (24, -18.0, -24.0, -12.0,  -2.0, -10.0),
            (30, -34.0, -46.0, -28.0, -22.0, -20.0),
            (36, -20.0, -32.0, -22.0,   0.0, -14.0),
        ]
        for f, chest_p, neck_p, head_p, jaw_p, wing_sp in keys:
            reset_pose(arm)
            set_bone_pose(arm, "Chest", f, rot_deg=(chest_p, 0.0, 0.0))
            set_bone_pose(arm, "Neck", f, rot_deg=(neck_p, 0.0, 0.0))
            set_bone_pose(arm, "Head", f, rot_deg=(head_p, 0.0, 0.0))
            set_bone_pose(arm, "Jaw", f, rot_deg=(jaw_p, 0.0, 0.0))
            set_bone_pose(arm, "Wing.L", f, rot_deg=(14.0, 0.0, wing_sp))
            set_bone_pose(arm, "Wing.R", f, rot_deg=(14.0, 0.0, -wing_sp))
            set_bone_pose(arm, "Tail", f, rot_deg=(18.0, 0.0, 0.0))
    build_action("eat", 36, anim_eat)

    # 5. SQUAWK: graznido abriendo pico y desplegando alas amenazantes
    def anim_squawk(arm, end_f):
        keys = [
            (0,   0.0,  0.0,   0.0,   0.0),
            (5,  10.0, 18.0, -34.0, -48.0),
            (10,  4.0,  8.0, -12.0, -22.0),
            (15, 12.0, 20.0, -36.0, -52.0),
            (22,  0.0,  0.0,   0.0,   0.0),
        ]
        for f, neck_p, head_p, jaw_p, wing_sp in keys:
            reset_pose(arm)
            set_bone_pose(arm, "Neck", f, rot_deg=(neck_p, 0.0, 0.0))
            set_bone_pose(arm, "Head", f, rot_deg=(head_p, 0.0, 0.0))
            set_bone_pose(arm, "Jaw", f, rot_deg=(jaw_p, 0.0, 0.0))
            set_bone_pose(arm, "Wing.L", f, rot_deg=(24.0 if wing_sp < 0 else 0.0, 0.0, wing_sp))
            set_bone_pose(arm, "Wing.R", f, rot_deg=(24.0 if wing_sp < 0 else 0.0, 0.0, -wing_sp))
            set_bone_pose(arm, "Tail", f, rot_deg=(14.0 if wing_sp < 0 else 0.0, 0.0, 0.0))
    build_action("squawk", 22, anim_squawk)

    # 6. HURT
    def anim_hurt(arm, end_f):
        keys = [
            (0,  0.0,   0.0, 0.00,   0.0),
            (3, 18.0, -34.0, 0.09, -58.0),
            (8, 10.0, -18.0, 0.04, -26.0),
            (14, 0.0,   0.0, 0.00,   0.0),
        ]
        for f, body_p, jaw_p, lift_z, wing_sp in keys:
            reset_pose(arm)
            set_bone_pose(arm, "Hips", f, rot_deg=(body_p, 0.0, 0.0), loc=(0.0, -0.025 if f == 3 else 0.0, lift_z))
            set_bone_pose(arm, "Head", f, rot_deg=(body_p, 0.0, 0.0))
            set_bone_pose(arm, "Jaw", f, rot_deg=(jaw_p, 0.0, 0.0))
            set_bone_pose(arm, "Wing.L", f, rot_deg=(28.0 if wing_sp < 0 else 0.0, 0.0, wing_sp))
            set_bone_pose(arm, "Wing.R", f, rot_deg=(28.0 if wing_sp < 0 else 0.0, 0.0, -wing_sp))
    build_action("hurt", 14, anim_hurt)

    # 7. DEATH
    def anim_death(arm, end_f):
        keys = [
            (0,  0.0,  0.00,  0.00,  -6.0, -14.0),
            (6,  34.0, 0.08,  0.02, -22.0, -45.0),
            (13, 72.0, 0.14, -0.05, -14.0, -36.0),
            (19, 86.0, 0.165,-0.09,  -8.0, -28.0),
            (24, 86.0, 0.165,-0.09,  -6.0, -24.0),
        ]
        for f, roll_y, z_off, x_off, jaw_p, wing_sp in keys:
            reset_pose(arm)
            set_bone_pose(arm, "Root", f, rot_deg=(0.0, roll_y, 0.0), loc=(x_off, 0.0, z_off))
            set_bone_pose(arm, "Neck", f, rot_deg=(-18.0 if roll_y > 50 else 0.0, 0.0, 0.0))
            set_bone_pose(arm, "Jaw", f, rot_deg=(jaw_p, 0.0, 0.0))
            set_bone_pose(arm, "Wing.L", f, rot_deg=(14.0, 0.0, wing_sp))
            set_bone_pose(arm, "Wing.R", f, rot_deg=(-10.0, 0.0, -wing_sp * 0.6))
            set_bone_pose(arm, "Leg.L", f, rot_deg=(26.0, 0.0, 0.0))
            set_bone_pose(arm, "Leg.R", f, rot_deg=(-18.0, 0.0, 0.0))
    build_action("death", 24, anim_death)

    # 8. FLY: vuelo con aleteo amplio y rítmico; rotación YXZ para desplegar el ala horizontal
    #    (borde de ataque al frente, borde de fuga atrás, cara ancha horizontal)
    def wing_yxz_to_xyz_deg(rx_deg: float, ry_deg: float, rz_deg: float, prev_eul=None):
        q = Euler((math.radians(rx_deg), math.radians(ry_deg), math.radians(rz_deg)), 'YXZ').to_quaternion()
        eul = q.to_euler('XYZ', prev_eul) if prev_eul is not None else q.to_euler('XYZ')
        return eul, (math.degrees(eul.x), math.degrees(eul.y), math.degrees(eul.z))

    def anim_fly(arm, end_f):
        frames = list(range(0, end_f, 2)) + [end_f]
        prev_el, prev_er = None, None
        for f in frames:
            p = (f / float(end_f)) * math.tau
            flap_rx = math.sin(p) * 36.0 + 4.0
            spread_rz = 78.0 - math.sin(p) * 6.0
            roll_ry = 104.0 - math.cos(p) * 12.0
            bob_z = -math.sin(p) * 0.024
            pitch_body = -26.0 + math.cos(p) * 4.0
            prev_el, wl_deg = wing_yxz_to_xyz_deg(flap_rx,  roll_ry, -spread_rz, prev_el)
            prev_er, wr_deg = wing_yxz_to_xyz_deg(flap_rx, -roll_ry,  spread_rz, prev_er)
            reset_pose(arm)
            set_bone_pose(arm, "Hips", f, rot_deg=(pitch_body, 0.0, 0.0), loc=(0.0, 0.0, 0.08 + bob_z))
            set_bone_pose(arm, "Chest", f, rot_deg=(-8.0, 0.0, 0.0))
            set_bone_pose(arm, "Neck", f, rot_deg=(18.0, 0.0, 0.0))
            set_bone_pose(arm, "Head", f, rot_deg=(14.0, 0.0, 0.0))
            set_bone_pose(arm, "Wing.L", f, rot_deg=wl_deg)
            set_bone_pose(arm, "Wing.R", f, rot_deg=wr_deg)
            set_bone_pose(arm, "Tail", f, rot_deg=(16.0 - math.sin(p) * 5.0, 0.0, 0.0))
            set_bone_pose(arm, "Leg.L", f, rot_deg=(-68.0, 0.0, 0.0))
            set_bone_pose(arm, "Foot.L", f, rot_deg=(-35.0, 0.0, 0.0))
            set_bone_pose(arm, "Leg.R", f, rot_deg=(-68.0, 0.0, 0.0))
            set_bone_pose(arm, "Foot.R", f, rot_deg=(-35.0, 0.0, 0.0))
    build_action("fly", 20, anim_fly)

    # 9. GLIDE: planeo característico de zopilote con alas horizontales en V suave (dihedral)
    def anim_glide(arm, end_f):
        frames = list(range(0, end_f, 4)) + [end_f]
        prev_el, prev_er = None, None
        for f in frames:
            p = (f / float(end_f)) * math.tau
            sway_roll = math.sin(p) * 4.5
            dihedral_rx = 16.0 + math.sin(p * 2.0) * 2.5
            float_z = math.sin(p) * 0.012
            prev_el, wl_deg = wing_yxz_to_xyz_deg(dihedral_rx,  104.0, -78.0, prev_el)
            prev_er, wr_deg = wing_yxz_to_xyz_deg(dihedral_rx, -104.0,  78.0, prev_er)
            reset_pose(arm)
            set_bone_pose(arm, "Hips", f, rot_deg=(-24.0 + math.cos(p) * 2.0, sway_roll, 0.0), loc=(0.0, 0.0, 0.08 + float_z))
            set_bone_pose(arm, "Chest", f, rot_deg=(-6.0, 0.0, 0.0))
            set_bone_pose(arm, "Neck", f, rot_deg=(16.0, math.sin(p) * 4.0, 0.0))
            set_bone_pose(arm, "Head", f, rot_deg=(14.0, math.sin(p) * 8.0, 0.0))
            set_bone_pose(arm, "Wing.L", f, rot_deg=wl_deg)
            set_bone_pose(arm, "Wing.R", f, rot_deg=wr_deg)
            set_bone_pose(arm, "Tail", f, rot_deg=(14.0, 0.0, 0.0))
            set_bone_pose(arm, "Leg.L", f, rot_deg=(-72.0, 0.0, 0.0))
            set_bone_pose(arm, "Foot.L", f, rot_deg=(-38.0, 0.0, 0.0))
            set_bone_pose(arm, "Leg.R", f, rot_deg=(-72.0, 0.0, 0.0))
            set_bone_pose(arm, "Foot.R", f, rot_deg=(-38.0, 0.0, 0.0))
    build_action("glide", 32, anim_glide)


def main():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    extract_clean_atlas(REF_IMAGE_PATH, OUT_PNG)
    tex_img = bpy.data.images.load(OUT_PNG)

    mesh_obj = build_vulture_mesh(tex_img)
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
    print(f">>> GLB DEL ZOPILOTE PSX EXPORTADO EN: {OUT_GLB} <<<")


if __name__ == "__main__":
    main()
