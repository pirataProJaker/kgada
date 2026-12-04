"""
Generación fiel de la Vaca PSX (Holstein blanco y negro) a partir de las medidas
ortogonales exactas (lateral, frontal, trasera y superior) y el atlas de la referencia.

Características:
- Proporciones bovinas PSX medidas: altura lomo ~0.98m (cuernos 1.06m), largo ~1.66m,
  ancho ~0.50m, patas largas y esbeltas (~41% de altura) extruidas continuamente.
- Piernas traseras con pared trasera vertical recta hasta el corvejón y ligera inclinación
  hacia adelante hasta la pezuña, con muslo ancho conectado suave a la panza.
- Ubre rosada con 4 pequeños pezones bajo el vientre trasero.
- Cola colgante larga con mechón oscuro al final (Tail_Base -> Tail_Tip).
- Cabeza alta con mancha blanca frontal, 2 parches negros oculares, ojos planos 2D
  (con parpadeo barato en shader), 2 cuernos cortos, orejas anchas y hocico rosado
  con mandíbula inferior articulada (Jaw).
- 19 huesos + 7 animaciones NLA: idle, walk, run, eat, moo, hurt, death.
"""

import math
import os
import bpy
import bmesh
import numpy as np
from mathutils import Vector, Euler

REF_IMAGE_PATH = r"C:\Users\Eduardo Contreras\.gemini\antigravity\brain\670b1bf9-0fb1-4f5a-824d-9c81d34530a6\.user_uploaded\media_1796275999794_96a365f9.jpg"
PROJECT_DIR = r"C:\Users\Eduardo Contreras\Documents\play-sector-x"
OUT_DIR = os.path.join(PROJECT_DIR, "assets", "fauna", "cow")
OUT_PNG = os.path.join(OUT_DIR, "psx_cow_albedo.png")
OUT_GLB = os.path.join(OUT_DIR, "psx_cow.glb")

os.makedirs(OUT_DIR, exist_ok=True)


# =========================================================================
# 1. EXTRACCIÓN Y LIMPIEZA DEL ATLAS PIXEL-ART 64x64 DE LA VACA
# =========================================================================
def extract_clean_atlas(ref_path: str, out_png: str) -> str:
    img = bpy.data.images.load(ref_path)
    w, h = img.size
    px = np.array(img.pixels[:], dtype=np.float32).reshape((h, w, 4))[::-1]

    x0, x1 = 735, 1005
    y0, y1 = 348, 642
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

    # Evitar bordes negros residuales
    out[0, :, :3] = out[1, :, :3]
    out[:, 0, :3] = out[:, 1, :3]
    out[:, -1, :3] = out[:, -2, :3]

    # Limpiar los ojos originales estirados en los parches oscuros de la cara
    # (rellenando con el tono negro/carbón del propio parche facial)
    patch_dark = np.array([0.13, 0.12, 0.12], dtype=np.float32)
    out[10:15, 5:10, :3] = np.minimum(out[10:15, 5:10, :3], patch_dark)
    out[10:15, 19:24, :3] = np.minimum(out[10:15, 19:24, :3], patch_dark)

    # Esquina superior izquierda 2x2 reservada para los planos 2D de los ojos:
    # - c=0..1, r=0..1: negro sólido del ojo
    # - c=2..3, r=0..1: párpado carbón oscuro (vec2(0.047, 0.015) en shader)
    out[0:2, 0:2, :3] = np.array([0.07, 0.06, 0.06], dtype=np.float32)
    out[0:2, 2:4, :3] = np.array([0.17, 0.15, 0.15], dtype=np.float32)

    # Reforzar ligeramente los 2 puntitos de fosas nasales en el hocico rosado (rows 20..22)
    nostril_col = np.array([0.22, 0.12, 0.12], dtype=np.float32)
    out[20:22, 11:13, :3] = np.minimum(out[20:22, 11:13, :3], nostril_col)
    out[20:22, 16:18, :3] = np.minimum(out[20:22, 16:18, :3], nostril_col)

    out_img = bpy.data.images.new("psx_cow_albedo", width=size, height=size, alpha=True)
    out_img.pixels = out[::-1].flatten().tolist()
    out_img.filepath_raw = out_png
    out_img.file_format = 'PNG'
    out_img.save()
    print(f"[cow] Atlas 64x64 guardado en {out_png}")
    return out_png


# =========================================================================
# 2. UTILIDADES UV
# =========================================================================
def uv_tb(u: float, v_top: float, allow_eye_corner: bool = False) -> tuple[float, float]:
    if allow_eye_corner:
        u_c = max(0.002, min(0.992, u))
        v_c = max(0.002, min(0.992, v_top))
    else:
        # Evitar la esquina 4x2 reservada (u < 0.065, v_top < 0.035)
        u_c = max(0.008, min(0.992, u))
        v_c = max(0.036, min(0.992, v_top))
    return (u_c, 1.0 - v_c)


def uv_rect_lerp(un: float, vn: float, u0: float, u1: float, vt0: float, vt1: float) -> tuple[float, float]:
    u = u0 + max(0.0, min(1.0, un)) * (u1 - u0)
    vt = vt0 + max(0.0, min(1.0, vn)) * (vt1 - vt0)
    return uv_tb(u, vt)


# =========================================================================
# 3. CONSTRUCCIÓN DE LA MALLA CONTINUA DE LA VACA PSX
# =========================================================================
def build_cow_mesh(tex_img) -> bpy.types.Object:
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

    # ---------------------------------------------------------------------
    # A. TORSO BOVINO (9 vértices por sección, proporciones exactas de vaca)
    # ---------------------------------------------------------------------
    # Largo torso (cadera a pecho): y = -0.60 .. +0.34, lomo recto ~0.96..0.98m
    # Panza plana y alta en z = 0.38m (patas ~41% de altura total!)
    body_stations = [
        # y_bl,   z_top, z_up,  z_mid, z_side, z_bot, w_up,  w_mid, w_out, w_in,  u_tex, weights
        # 0: Pared trasera vertical del trasero (rump back, y=-0.60)
        (-0.600, 0.935, 0.905, 0.720, 0.440, 0.415, 0.110, 0.185, 0.155, 0.080, 0.94, {"Hips": 1.0}),
        # 1: Borde trasero del muslo / cadera (hind leg back = -0.592)
        (-0.592, 0.975, 0.940, 0.730, 0.418, 0.398, 0.155, 0.242, 0.205, 0.112, 0.88, {"Hips": 1.0}),
        # 2: Borde delantero del muslo / ingle (hind leg front = -0.395)
        (-0.395, 0.978, 0.942, 0.730, 0.412, 0.385, 0.165, 0.256, 0.212, 0.114, 0.70, {"Hips": 0.75, "Spine": 0.25}),
        # 3: Barriga media (costado con manchas clásicas Holstein)
        (-0.120, 0.970, 0.934, 0.715, 0.415, 0.385, 0.168, 0.258, 0.214, 0.114, 0.48, {"Spine": 0.80, "Chest": 0.20}),
        # 4: Borde trasero de pata delantera (front leg back = +0.160)
        ( 0.160, 0.966, 0.928, 0.712, 0.422, 0.395, 0.162, 0.244, 0.202, 0.110, 0.28, {"Chest": 0.85, "Spine": 0.15}),
        # 5: Hombros / borde delantero de pata delantera (front leg front = +0.320)
        ( 0.320, 0.964, 0.922, 0.718, 0.450, 0.425, 0.145, 0.220, 0.188, 0.104, 0.14, {"Chest": 0.90, "Neck": 0.10}),
        # 6: Cuello base (inclinado hacia arriba-adelante para sostener la cabeza alta)
        ( 0.450, 0.942, 0.895, 0.745, 0.560, 0.530, 0.108, 0.165, 0.132, 0.068, 0.04, {"Neck": 0.70, "Head": 0.30}),
    ]

    rings = []
    for (y_bl, z_top, z_up, z_mid, z_side, z_bot, w_up, w_mid, w_out, w_in, _ut, wts) in body_stations:
        wts_l_low = dict(wts)
        wts_r_low = dict(wts)
        if abs(y_bl - (-0.592)) < 0.01 or abs(y_bl - (-0.395)) < 0.01:
            wts_l_low = {"Hips": 0.55, "LegBL_Upper": 0.45}
            wts_r_low = {"Hips": 0.55, "LegBR_Upper": 0.45}
        elif abs(y_bl - 0.160) < 0.01 or abs(y_bl - 0.320) < 0.01:
            wts_l_low = {"Chest": 0.55, "LegFL_Upper": 0.45}
            wts_r_low = {"Chest": 0.55, "LegFR_Upper": 0.45}

        pts = [
            add_v((0.0,    y_bl, z_top),  wts),       # 0 lomo centro
            add_v((-w_up,  y_bl, z_up),   wts),       # 1 lomo L
            add_v((-w_mid, y_bl, z_mid),  wts),       # 2 flanco L
            add_v((-w_out, y_bl, z_side), wts_l_low), # 3 exterior inf L
            add_v((-w_in,  y_bl, z_bot),  wts_l_low), # 4 interior panza L
            add_v(( w_in,  y_bl, z_bot),  wts_r_low), # 5 interior panza R
            add_v(( w_out, y_bl, z_side), wts_r_low), # 6 exterior inf R
            add_v(( w_mid, y_bl, z_mid),  wts),       # 7 flanco R
            add_v(( w_up,  y_bl, z_up),   wts),       # 8 lomo R
        ]
        rings.append(pts)

    # Región del torso en el atlas (v_top = 0.42 .. 0.75)
    # 0 (lomo): 0.425, flancos: 0.52..0.68, panza: 0.745
    ring_vt = [0.425, 0.485, 0.590, 0.695, 0.745, 0.745, 0.695, 0.590, 0.485]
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
            vta = ring_vt[k]
            vtb = ring_vt[kn]
            # Lado derecho usa parte trasera-derecha del patrón de manchas para asimetría natural
            if k in (5, 6, 7, 8):
                u0_s = 0.96 - u0 * 0.85
                u1_s = 0.96 - u1 * 0.85
            else:
                u0_s = u0
                u1_s = u1
            add_f(
                [r0[k], r1[k], r1[kn], r0[kn]],
                [uv_tb(u0_s, vta), uv_tb(u1_s, vta), uv_tb(u1_s, vtb), uv_tb(u0_s, vtb)],
                smooth=True,
            )

    # Tapa trasera plana-redondeada del trasero (con mancha oscura arriba y blanco abajo como en BACK view)
    rump_c = add_v((0.0, -0.606, 0.700), {"Hips": 1.0})
    r_back = rings[0]
    for k in range(9):
        kn = (k + 1) % 9
        pa = r_back[k].co
        pb = r_back[kn].co
        # Proyección trasera directa en zona manchas (u=0.06..0.44, vt=0.42..0.72)
        def rump_uv(pt):
            un = (pt.x + 0.22) / 0.44
            vn = (0.95 - pt.z) / 0.55
            return uv_rect_lerp(un, vn, 0.06, 0.42, 0.43, 0.72)
        add_f([rump_c, r_back[kn], r_back[k]], [rump_uv(rump_c.co), rump_uv(pb), rump_uv(pa)], smooth=True)

    # ---------------------------------------------------------------------
    # B. UBRE ROSADA CON 4 PEZONES BAJO EL VIENTRE TRASERO (y = -0.40 .. -0.18)
    # ---------------------------------------------------------------------
    REG_UDDER = (0.41, 0.56, 0.77, 0.90)
    ud_top = [
        add_v((-0.092, -0.390, 0.392), {"Hips": 0.7, "Spine": 0.3}),
        add_v((-0.092, -0.175, 0.392), {"Hips": 0.7, "Spine": 0.3}),
        add_v(( 0.092, -0.175, 0.392), {"Hips": 0.7, "Spine": 0.3}),
        add_v(( 0.092, -0.390, 0.392), {"Hips": 0.7, "Spine": 0.3}),
    ]
    ud_bot = [
        add_v((-0.072, -0.365, 0.312), {"Hips": 0.7, "Spine": 0.3}),
        add_v((-0.072, -0.200, 0.312), {"Hips": 0.7, "Spine": 0.3}),
        add_v(( 0.072, -0.200, 0.312), {"Hips": 0.7, "Spine": 0.3}),
        add_v(( 0.072, -0.365, 0.312), {"Hips": 0.7, "Spine": 0.3}),
    ]
    for s in range(4):
        sn = (s + 1) % 4
        add_f(
            [ud_top[s], ud_bot[s], ud_bot[sn], ud_top[sn]],
            [
                uv_rect_lerp(0.15, 0.15, *REG_UDDER),
                uv_rect_lerp(0.15, 0.85, *REG_UDDER),
                uv_rect_lerp(0.85, 0.85, *REG_UDDER),
                uv_rect_lerp(0.85, 0.15, *REG_UDDER),
            ],
            smooth=True,
        )
    add_f(
        [ud_bot[3], ud_bot[2], ud_bot[1], ud_bot[0]],
        [uv_rect_lerp(0.5, 0.6, *REG_UDDER)] * 4,
        smooth=True,
    )
    # 4 pequeños pezones low-poly
    for tx_off, ty_off in [(-0.040, -0.320), (0.040, -0.320), (-0.040, -0.245), (0.040, -0.245)]:
        tt = add_v((tx_off, ty_off, 0.275), {"Hips": 0.7, "Spine": 0.3})
        tr = [
            add_v((tx_off - 0.014, ty_off - 0.014, 0.314), {"Hips": 0.7, "Spine": 0.3}),
            add_v((tx_off - 0.014, ty_off + 0.014, 0.314), {"Hips": 0.7, "Spine": 0.3}),
            add_v((tx_off + 0.014, ty_off + 0.014, 0.314), {"Hips": 0.7, "Spine": 0.3}),
            add_v((tx_off + 0.014, ty_off - 0.014, 0.314), {"Hips": 0.7, "Spine": 0.3}),
        ]
        t_uv = [uv_rect_lerp(0.5, 0.92, *REG_UDDER)] * 3
        for s in range(4):
            sn = (s + 1) % 4
            add_f([tr[s], tt, tr[sn]], t_uv, smooth=True)

    # ---------------------------------------------------------------------
    # C. 4 PATAS BOVINAS ESBELTAS CON PEZUÑAS OSCURAS (extrusion continua)
    # ---------------------------------------------------------------------
    LEG_UV_BOUNDS = {
        "FL": (0.042, 0.135),
        "FR": (0.205, 0.295),
        "BL": (0.665, 0.780),
        "BR": (0.205, 0.295),
    }

    def extrude_cow_leg(leg_key: str, top_quad: list, x_sign: float, levels_y: list):
        u0, u1 = LEG_UV_BOUNDS[leg_key]
        x_profiles = [
            (0.184, 0.114), # rodilla/corvejón
            (0.172, 0.118), # tope pezuña
            (0.172, 0.118), # transición nítida blanco -> pezuña negra
            (0.184, 0.112), # suela ligeramente acampanada z=0
        ]

        rings_leg = [top_quad]
        vts_leg = [0.785]
        smooth_flags = []

        for idx_lv, (z_lv, y_back, y_front, wts, vt, sm) in enumerate(levels_y):
            x_out, x_in = x_profiles[idx_lv]
            if x_sign < 0:
                x_min, x_max = -x_out, -x_in
            else:
                x_min, x_max = x_in, x_out

            ring_pts = [
                add_v((x_min, y_back,  z_lv), wts),
                add_v((x_min, y_front, z_lv), wts),
                add_v((x_max, y_front, z_lv), wts),
                add_v((x_max, y_back,  z_lv), wts),
            ]
            rings_leg.append(ring_pts)
            vts_leg.append(vt)
            smooth_flags.append(sm)

        u_steps = [0.08, 0.36, 0.66, 0.92]
        for li in range(len(rings_leg) - 1):
            ra = rings_leg[li]
            rb = rings_leg[li + 1]
            vta = vts_leg[li]
            vtb = vts_leg[li + 1]
            sm = smooth_flags[li]
            for s in range(4):
                sn = (s + 1) % 4
                ua = u0 + u_steps[s] * (u1 - u0)
                ub = u0 + (u_steps[sn] if sn > s else 0.96) * (u1 - u0)
                add_f(
                    [ra[s], rb[s], rb[sn], ra[sn]],
                    [uv_tb(ua, vta), uv_tb(ua, vtb), uv_tb(ub, vtb), uv_tb(ub, vta)],
                    smooth=sm,
                )

        bot = rings_leg[-1]
        um = 0.5 * (u0 + u1)
        add_f([bot[3], bot[2], bot[1], bot[0]], [uv_tb(um, 0.975)] * 4, smooth=False)

    r_hb, r_hf = rings[1], rings[2] # Hind: y_back = -0.592, y_front = -0.395
    r_fb, r_ff = rings[4], rings[5] # Front: y_back = +0.160, y_front = +0.320

    front_lv_l = [
        (0.215, 0.198, 0.300, {"LegFL_Upper": 0.55, "LegFL_Lower": 0.45}, 0.855, True),
        (0.085, 0.218, 0.298, {"LegFL_Lower": 1.0}, 0.915, True),
        (0.075, 0.218, 0.300, {"LegFL_Lower": 1.0}, 0.935, False),
        (0.000, 0.214, 0.312, {"LegFL_Lower": 1.0}, 0.988, False),
    ]
    front_lv_r = [
        (0.215, 0.198, 0.300, {"LegFR_Upper": 0.55, "LegFR_Lower": 0.45}, 0.855, True),
        (0.085, 0.218, 0.298, {"LegFR_Lower": 1.0}, 0.915, True),
        (0.075, 0.218, 0.300, {"LegFR_Lower": 1.0}, 0.935, False),
        (0.000, 0.214, 0.312, {"LegFR_Lower": 1.0}, 0.988, False),
    ]
    # Patas traseras: pared trasera vertical hasta el corvejón y luego adelante a la pezuña!
    hind_lv_l = [
        (0.245, -0.590, -0.470, {"LegBL_Upper": 0.55, "LegBL_Lower": 0.45}, 0.850, True),
        (0.085, -0.535, -0.450, {"LegBL_Lower": 1.0}, 0.915, True),
        (0.075, -0.533, -0.448, {"LegBL_Lower": 1.0}, 0.935, False),
        (0.000, -0.525, -0.432, {"LegBL_Lower": 1.0}, 0.988, False),
    ]
    hind_lv_r = [
        (0.245, -0.590, -0.470, {"LegBR_Upper": 0.55, "LegBR_Lower": 0.45}, 0.850, True),
        (0.085, -0.535, -0.450, {"LegBR_Lower": 1.0}, 0.915, True),
        (0.075, -0.533, -0.448, {"LegBR_Lower": 1.0}, 0.935, False),
        (0.000, -0.525, -0.432, {"LegBR_Lower": 1.0}, 0.988, False),
    ]

    extrude_cow_leg("FL", [r_fb[3], r_ff[3], r_ff[4], r_fb[4]], -1.0, front_lv_l)
    extrude_cow_leg("FR", [r_fb[5], r_ff[5], r_ff[6], r_fb[6]],  1.0, front_lv_r)
    extrude_cow_leg("BL", [r_hb[3], r_hf[3], r_hf[4], r_hb[4]], -1.0, hind_lv_l)
    extrude_cow_leg("BR", [r_hb[5], r_hf[5], r_hf[6], r_hb[6]],  1.0, hind_lv_r)

    # ---------------------------------------------------------------------
    # D. CABEZA BOVINA + MANCHA BLANCA + PARCHES NEGROS + HOCICO ROSADO + QUIJADA
    # ---------------------------------------------------------------------
    # Proyección frontal directa del atlas superior izquierdo de la vaca:
    # u in [0.025 .. 0.445] (centro = 0.235 = franja blanca), v_top in [0.038 .. 0.390]
    def cow_face_uv(x: float, z: float) -> tuple[float, float]:
        un = (0.145 - x) / 0.290
        u = 0.030 + max(0.0, min(1.0, un)) * (0.435 - 0.030)
        vn = (0.985 - z) / (0.985 - 0.575)
        vt = 0.042 + max(0.0, min(1.0, vn)) * (0.285 - 0.042)
        return uv_tb(u, vt)

    neck_ring = rings[6]

    # Anillo cráneo/frente/pómulos (y = +0.625, alto z=0.58..0.95)
    brow_coords = [
        ( 0.000, 0.620, 0.948), # 0 frente alta (blanca)
        (-0.088, 0.618, 0.920), # 1 sien L (negra)
        (-0.132, 0.615, 0.805), # 2 pómulo L (parche negro ocular)
        (-0.106, 0.612, 0.665), # 3 mejilla baja L
        (-0.048, 0.608, 0.575), # 4 garganta/quijada L
        ( 0.048, 0.608, 0.575), # 5 garganta/quijada R
        ( 0.106, 0.612, 0.665), # 6 mejilla baja R
        ( 0.132, 0.615, 0.805), # 7 pómulo R
        ( 0.088, 0.618, 0.920), # 8 sien R
    ]
    brow_ring = [add_v(p, {"Head": 0.90, "Neck": 0.10}) for p in brow_coords]

    # Conectar cuello -> frente/pómulos (lados del cuello con blanco/manchas negras)
    for k in range(9):
        kn = (k + 1) % 9
        pa, pb, pc, pd = neck_ring[k].co, brow_ring[k].co, brow_ring[kn].co, neck_ring[kn].co
        if k in (0, 8):
            uvs = [uv_tb(0.24, 0.06), uv_tb(0.24, 0.10), uv_tb(0.24, 0.10), uv_tb(0.24, 0.06)]
        elif k in (3, 4, 5):
            # Pecho/papada blanca limpia (u~0.68, vt~0.34)
            uvs = [uv_tb(0.68, 0.34)] * 4
        else:
            # Parches negros laterales del cuello (u=0.06..0.16, vt=0.14..0.24)
            uvs = [cow_face_uv(pa.x, pa.z), cow_face_uv(pb.x, pb.z), cow_face_uv(pc.x, pc.z), cow_face_uv(pd.x, pd.z)]
        add_f([neck_ring[k], brow_ring[k], brow_ring[kn], neck_ring[kn]], uvs, smooth=True)

    # Anillo base del hocico (y = +0.765, baja en cuña bovina clásica)
    snout_base_coords = [
        ( 0.000, 0.762, 0.785), # 0 puente nasal (blanco)
        (-0.056, 0.762, 0.770), # 1 puente L
        (-0.078, 0.764, 0.722), # 2 costado hocico L
        (-0.070, 0.764, 0.668), # 3 comisura labio sup L
        (-0.044, 0.758, 0.615), # 4 barbilla base L (Jaw)
        ( 0.044, 0.758, 0.615), # 5 barbilla base R (Jaw)
        ( 0.070, 0.764, 0.668), # 6 comisura labio sup R
        ( 0.078, 0.764, 0.722), # 7 costado hocico R
        ( 0.056, 0.762, 0.770), # 8 puente R
    ]
    snout_base = []
    for idx_s, p in enumerate(snout_base_coords):
        w = {"Jaw": 0.85, "Head": 0.15} if idx_s in (4, 5) else {"Head": 1.0}
        snout_base.append(add_v(p, w))

    for k in range(9):
        kn = (k + 1) % 9
        pa, pb, pc, pd = brow_ring[k].co, snout_base[k].co, snout_base[kn].co, brow_ring[kn].co
        if k in (3, 4, 5):
            # Papada / quijada inferior oscura bajo el hocico rosado (como en FRONT de referencia!)
            uvs = [uv_tb(0.08, 0.30)] * 4
        else:
            uvs = [cow_face_uv(pa.x, pa.z), cow_face_uv(pb.x, pb.z), cow_face_uv(pc.x, pc.z), cow_face_uv(pd.x, pd.z)]
        add_f([brow_ring[k], snout_base[k], snout_base[kn], brow_ring[kn]], uvs, smooth=True)

    # Hocico rosado de vaca dividido en labio superior (Head) y labio inferior (Jaw)
    REG_COW_SNOUT_SIDE = (0.145, 0.310, 0.295, 0.375)
    REG_COW_MOUTH = (0.280, 0.330, 0.340, 0.380)

    up_tip_coords = [
        ( 0.000, 0.855, 0.752), # 0 top center
        (-0.052, 0.855, 0.742), # 1 top L
        (-0.068, 0.858, 0.708), # 2 mid L
        (-0.064, 0.855, 0.672), # 3 lip L
        ( 0.064, 0.855, 0.672), # 4 lip R
        ( 0.068, 0.858, 0.708), # 5 mid R
        ( 0.052, 0.855, 0.742), # 6 top R
    ]
    up_tip = [add_v(p, {"Head": 1.0}) for p in up_tip_coords]
    up_base = [snout_base[0], snout_base[1], snout_base[2], snout_base[3], snout_base[6], snout_base[7], snout_base[8]]

    for s in range(len(up_tip)):
        sn = (s + 1) % len(up_tip)
        if s == 3:
            add_f(
                [up_base[3], up_tip[3], up_tip[4], up_base[4]],
                [uv_rect_lerp(0.2, 0.2, *REG_COW_MOUTH), uv_rect_lerp(0.2, 0.8, *REG_COW_MOUTH),
                 uv_rect_lerp(0.8, 0.8, *REG_COW_MOUTH), uv_rect_lerp(0.8, 0.2, *REG_COW_MOUTH)],
                smooth=False,
            )
        else:
            add_f(
                [up_base[s], up_tip[s], up_tip[sn], up_base[sn]],
                [uv_rect_lerp(0.15, 0.2, *REG_COW_SNOUT_SIDE), uv_rect_lerp(0.85, 0.2, *REG_COW_SNOUT_SIDE),
                 uv_rect_lerp(0.85, 0.8, *REG_COW_SNOUT_SIDE), uv_rect_lerp(0.15, 0.8, *REG_COW_SNOUT_SIDE)],
                smooth=True,
            )

    def cow_snout_disk_uv(x: float, z: float) -> tuple[float, float]:
        un = (0.070 - x) / 0.140
        vn = (0.755 - z) / (0.755 - 0.640)
        return uv_rect_lerp(un, vn, 0.145, 0.312, 0.295, 0.382)

    snout_c = add_v((0.0, 0.860, 0.708), {"Head": 1.0})
    for s in range(len(up_tip)):
        sn = (s + 1) % len(up_tip)
        pa, pb = up_tip[s].co, up_tip[sn].co
        add_f(
            [snout_c, up_tip[s], up_tip[sn]],
            [cow_snout_disk_uv(0.0, 0.708), cow_snout_disk_uv(pa.x, pa.z), cow_snout_disk_uv(pb.x, pb.z)],
            smooth=False,
        )

    # Labio / Mandíbula inferior integrada (Jaw)
    jaw_btl = add_v((-0.060, 0.758, 0.670), {"Jaw": 1.0})
    jaw_btr = add_v(( 0.060, 0.758, 0.670), {"Jaw": 1.0})
    jaw_bbl = snout_base[4]
    jaw_bbr = snout_base[5]
    jaw_ttl = add_v((-0.060, 0.852, 0.670), {"Jaw": 1.0})
    jaw_ttr = add_v(( 0.060, 0.852, 0.670), {"Jaw": 1.0})
    jaw_tbl = add_v((-0.044, 0.844, 0.638), {"Jaw": 1.0})
    jaw_tbr = add_v(( 0.044, 0.844, 0.638), {"Jaw": 1.0})

    add_f(
        [jaw_btl, jaw_btr, jaw_ttr, jaw_ttl],
        [uv_rect_lerp(0.2, 0.2, *REG_COW_MOUTH)] * 4,
        smooth=False,
    )
    add_f(
        [jaw_ttl, jaw_tbl, jaw_tbr, jaw_ttr],
        [cow_snout_disk_uv(-0.060, 0.670), cow_snout_disk_uv(-0.044, 0.638),
         cow_snout_disk_uv( 0.044, 0.638), cow_snout_disk_uv( 0.060, 0.670)],
        smooth=False,
    )
    j_side_uv = [uv_rect_lerp(0.2, 0.2, *REG_COW_SNOUT_SIDE)] * 4
    add_f([jaw_bbl, jaw_tbl, jaw_ttl, jaw_btl], j_side_uv, smooth=True)
    add_f([jaw_btr, jaw_ttr, jaw_tbr, jaw_bbr], j_side_uv, smooth=True)
    add_f([jaw_bbr, jaw_tbr, jaw_tbl, jaw_bbl], [uv_tb(0.08, 0.30)] * 4, smooth=True)

    # ---------------------------------------------------------------------
    # E. OJOS PLANOS 2D SIN HUESOS (1 quad negro por ojo, parpadeo en shader)
    # ---------------------------------------------------------------------
    for sx in (-1.0, 1.0):
        cx = sx * 0.112
        cy = 0.680
        cz = 0.788
        hw = 0.0155
        hh = 0.0165
        tx = sx * 0.42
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
    # F. CUERNOS CORTOS GRISES/CREMA (Head) + OREJAS ANCHAS (Ear.L / Ear.R)
    # ---------------------------------------------------------------------
    REG_HORN = (0.72, 0.78, 0.05, 0.14) # tono gris-crema cálido del atlas
    for sx in (-1.0, 1.0):
        hb = [
            add_v((sx * 0.068, 0.560, 0.925), {"Head": 1.0}),
            add_v((sx * 0.068, 0.615, 0.925), {"Head": 1.0}),
            add_v((sx * 0.105, 0.615, 0.918), {"Head": 1.0}),
            add_v((sx * 0.105, 0.560, 0.918), {"Head": 1.0}),
        ]
        h_tip = [
            add_v((sx * 0.098, 0.618, 1.028), {"Head": 1.0}),
            add_v((sx * 0.098, 0.642, 1.028), {"Head": 1.0}),
            add_v((sx * 0.122, 0.642, 1.024), {"Head": 1.0}),
            add_v((sx * 0.122, 0.618, 1.024), {"Head": 1.0}),
        ]
        h_uv = [uv_rect_lerp(0.2, 0.2, *REG_HORN), uv_rect_lerp(0.2, 0.8, *REG_HORN),
                uv_rect_lerp(0.8, 0.8, *REG_HORN), uv_rect_lerp(0.8, 0.2, *REG_HORN)]
        for s in range(4):
            sn = (s + 1) % 4
            if sx < 0:
                add_f([hb[s], h_tip[s], h_tip[sn], hb[sn]], h_uv, smooth=True)
            else:
                add_f([hb[sn], h_tip[sn], h_tip[s], hb[s]], h_uv, smooth=True)
        add_f([h_tip[0], h_tip[1], h_tip[2], h_tip[3]], h_uv, smooth=False)

    # Orejas negras/oscuras anchas laterales bajo los cuernos
    for sx, ear_bone in [(-1.0, "Ear.L"), (1.0, "Ear.R")]:
        eb_tb = add_v((sx * 0.108, 0.545, 0.885), {ear_bone: 0.8, "Head": 0.2})
        eb_tf = add_v((sx * 0.105, 0.625, 0.875), {ear_bone: 0.8, "Head": 0.2})
        eb_b  = add_v((sx * 0.116, 0.585, 0.818), {ear_bone: 0.8, "Head": 0.2})
        em_f  = add_v((sx * 0.228, 0.645, 0.875), {ear_bone: 1.0})
        em_b  = add_v((sx * 0.218, 0.545, 0.892), {ear_bone: 1.0})
        e_tip = add_v((sx * 0.295, 0.605, 0.872), {ear_bone: 1.0})

        uv_dark = [uv_tb(0.88, 0.08), uv_tb(0.94, 0.08), uv_tb(0.91, 0.16)]
        uv_in   = [uv_tb(0.80, 0.06), uv_tb(0.85, 0.04), uv_tb(0.83, 0.10)]
        if sx < 0:
            add_f([eb_tb, eb_tf, em_f, em_b], [uv_dark[0], uv_dark[1], uv_dark[2], uv_dark[0]], smooth=False)
            add_f([em_b, em_f, e_tip], uv_dark, smooth=False)
            add_f([eb_b, em_b, e_tip], uv_in, smooth=False)
            add_f([eb_b, e_tip, em_f], uv_in, smooth=False)
            add_f([eb_b, em_f, eb_tf], uv_dark, smooth=False)
            add_f([eb_b, eb_tb, em_b], uv_dark, smooth=False)
        else:
            add_f([eb_tf, eb_tb, em_b, em_f], [uv_dark[0], uv_dark[1], uv_dark[2], uv_dark[0]], smooth=False)
            add_f([em_f, em_b, e_tip], uv_dark, smooth=False)
            add_f([eb_b, e_tip, em_b], uv_in, smooth=False)
            add_f([eb_b, em_f, e_tip], uv_in, smooth=False)
            add_f([eb_b, eb_tf, em_f], uv_dark, smooth=False)
            add_f([eb_b, em_b, eb_tb], uv_dark, smooth=False)

    # ---------------------------------------------------------------------
    # G. COLA LARGA COLGANTE CON MECHÓN OSCURO (Tail_Base -> Tail_Tip)
    # ---------------------------------------------------------------------
    tail_nodes = [
        ((0.0, -0.598, 0.900), 0.020, {"Tail_Base": 0.70, "Hips": 0.30}, 0.79),
        ((0.0, -0.628, 0.720), 0.018, {"Tail_Base": 1.0},                0.85),
        ((0.0, -0.638, 0.540), 0.022, {"Tail_Tip":  0.85, "Tail_Base": 0.15}, 0.92),
        ((0.0, -0.642, 0.425), 0.012, {"Tail_Tip":  1.0},                0.98),
    ]
    t_rings = []
    for (tx, ty, tz), rad, wts, _vt in tail_nodes:
        t_rings.append([
            add_v((tx,       ty - rad, tz), wts),
            add_v((tx - rad, ty,       tz), wts),
            add_v((tx,       ty + rad, tz), wts),
            add_v((tx + rad, ty,       tz), wts),
        ])
    for ti in range(len(t_rings) - 1):
        ra, rb = t_rings[ti], t_rings[ti + 1]
        vta, vtb = tail_nodes[ti][3], tail_nodes[ti + 1][3]
        for s in range(4):
            sn = (s + 1) % 4
            add_f(
                [ra[s], rb[s], rb[sn], ra[sn]],
                [uv_tb(0.90, vta), uv_tb(0.90, vtb), uv_tb(0.95, vtb), uv_tb(0.95, vta)],
                smooth=True,
            )
    te = t_rings[-1]
    add_f([te[0], te[1], te[2], te[3]], [uv_tb(0.93, 0.97)] * 4, smooth=False)

    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)

    mesh_data = bpy.data.meshes.new("CowMesh")
    bm.to_mesh(mesh_data)
    bm.free()

    mesh_obj = bpy.data.objects.new("CowMesh", mesh_data)
    bpy.context.collection.objects.link(mesh_obj)

    for bname in bone_names:
        mesh_obj.vertex_groups.new(name=bname)

    mat = bpy.data.materials.new("CowPSXMat")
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

    print(f"[cow] Malla creada: {len(mesh_data.vertices)} vértices, {len(mesh_data.polygons)} polígonos")
    return mesh_obj


# =========================================================================
# 4. ESQUELETO (19 HUESOS) Y 7 ANIMACIONES BOVINAS
# =========================================================================
def build_armature(mesh_obj: bpy.types.Object) -> bpy.types.Object:
    arm_data = bpy.data.armatures.new("CowArmature")
    arm_obj = bpy.data.objects.new("CowArmature", arm_data)
    bpy.context.collection.objects.link(arm_obj)
    bpy.context.view_layer.objects.active = arm_obj
    bpy.ops.object.mode_set(mode='EDIT')
    eb = arm_data.edit_bones

    bones_def = {
        "Root":        (Vector((0.0, 0.0, 0.0)),         Vector((0.0, 0.20, 0.0)),        None),
        "Hips":        (Vector((0.0, -0.45, 0.68)),      Vector((0.0, -0.18, 0.69)),      "Root"),
        "Spine":       (Vector((0.0, -0.18, 0.69)),      Vector((0.0, 0.12, 0.69)),       "Hips"),
        "Chest":       (Vector((0.0, 0.12, 0.69)),       Vector((0.0, 0.38, 0.70)),       "Spine"),
        "Neck":        (Vector((0.0, 0.38, 0.70)),       Vector((0.0, 0.56, 0.75)),       "Chest"),
        "Head":        (Vector((0.0, 0.56, 0.75)),       Vector((0.0, 0.84, 0.71)),       "Neck"),
        "Jaw":         (Vector((0.0, 0.75, 0.670)),      Vector((0.0, 0.85, 0.655)),      "Head"),
        "Ear.L":       (Vector((-0.108, 0.585, 0.865)),  Vector((-0.285, 0.605, 0.872)),  "Head"),
        "Ear.R":       (Vector(( 0.108, 0.585, 0.865)),  Vector(( 0.285, 0.605, 0.872)),  "Head"),
        "Tail_Base":   (Vector((0.0, -0.60, 0.90)),      Vector((0.0, -0.63, 0.72)),      "Hips"),
        "Tail_Tip":    (Vector((0.0, -0.63, 0.72)),      Vector((0.0, -0.64, 0.43)),      "Tail_Base"),
        "LegFL_Upper": (Vector((-0.148, 0.240, 0.415)),  Vector((-0.148, 0.248, 0.215)),  "Chest"),
        "LegFL_Lower": (Vector((-0.148, 0.248, 0.215)),  Vector((-0.148, 0.262, 0.0)),    "LegFL_Upper"),
        "LegFR_Upper": (Vector(( 0.148, 0.240, 0.415)),  Vector(( 0.148, 0.248, 0.215)),  "Chest"),
        "LegFR_Lower": (Vector(( 0.148, 0.248, 0.215)),  Vector(( 0.148, 0.262, 0.0)),    "LegFR_Upper"),
        "LegBL_Upper": (Vector((-0.152, -0.500, 0.415)), Vector((-0.152, -0.530, 0.245)), "Hips"),
        "LegBL_Lower": (Vector((-0.152, -0.530, 0.245)), Vector((-0.152, -0.478, 0.0)),   "LegBL_Upper"),
        "LegBR_Upper": (Vector(( 0.152, -0.500, 0.415)), Vector(( 0.152, -0.530, 0.245)), "Hips"),
        "LegBR_Lower": (Vector(( 0.152, -0.530, 0.245)), Vector(( 0.152, -0.478, 0.0)),   "LegBR_Upper"),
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
        print(f"[cow] Acción '{name}' creada (frames 0..{frame_end})")

    # 1. IDLE (respiración tranquila, espantar moscas con orejas y cola)
    def anim_idle(arm, end_f):
        frames = list(range(0, end_f, 4)) + [end_f]
        for f in frames:
            t = (f / float(end_f)) * math.tau
            breath = math.sin(t)
            tail_s = math.sin(t * 2.0)
            chew = max(0.0, math.sin(t * 2.0)) * 5.0
            reset_pose(arm)
            set_bone_pose(arm, "Chest", f, rot_deg=(breath * 1.0, 0.0, 0.0), loc=(0.0, 0.0, breath * 0.005))
            set_bone_pose(arm, "Head", f, rot_deg=(math.sin(t) * 2.5, math.sin(t) * 3.5, 0.0))
            set_bone_pose(arm, "Jaw", f, rot_deg=(-chew, 0.0, 0.0))
            set_bone_pose(arm, "Ear.L", f, rot_deg=(0.0, 0.0, math.sin(t * 2.0) * 6.0))
            set_bone_pose(arm, "Ear.R", f, rot_deg=(0.0, 0.0, -math.cos(t * 2.0) * 6.0))
            set_bone_pose(arm, "Tail_Base", f, rot_deg=(0.0, 0.0, tail_s * 10.0))
            set_bone_pose(arm, "Tail_Tip", f, rot_deg=(0.0, 0.0, tail_s * 16.0))
    build_action("idle", 32, anim_idle)

    # 2. WALK (paso pausado bovino)
    def anim_walk(arm, end_f):
        frames = list(range(0, end_f, 2)) + [end_f]
        for f in frames:
            p = (f / float(end_f)) * math.tau
            sa, ca = math.sin(p), math.cos(p)
            sb, cb = math.sin(p + math.pi), math.cos(p + math.pi)
            bob = abs(math.sin(p)) * 0.018
            reset_pose(arm)
            set_bone_pose(arm, "Hips", f, rot_deg=(math.sin(p * 2.0) * 1.5, math.sin(p) * 2.5, 0.0), loc=(0.0, 0.0, bob))
            set_bone_pose(arm, "Chest", f, rot_deg=(math.cos(p * 2.0) * 1.5, -math.sin(p) * 2.5, 0.0))
            set_bone_pose(arm, "Head", f, rot_deg=(math.sin(p * 2.0) * 3.5, math.sin(p) * 2.0, 0.0))
            set_bone_pose(arm, "Tail_Base", f, rot_deg=(0.0, 0.0, math.sin(p) * 12.0))

            set_bone_pose(arm, "LegFL_Upper", f, rot_deg=(sa * 22.0, 0.0, 0.0))
            set_bone_pose(arm, "LegFL_Lower", f, rot_deg=(max(0.0, -ca) * 24.0, 0.0, 0.0))
            set_bone_pose(arm, "LegBR_Upper", f, rot_deg=(sa * 20.0, 0.0, 0.0))
            set_bone_pose(arm, "LegBR_Lower", f, rot_deg=(max(0.0, ca) * 20.0, 0.0, 0.0))

            set_bone_pose(arm, "LegFR_Upper", f, rot_deg=(sb * 22.0, 0.0, 0.0))
            set_bone_pose(arm, "LegFR_Lower", f, rot_deg=(max(0.0, -cb) * 24.0, 0.0, 0.0))
            set_bone_pose(arm, "LegBL_Upper", f, rot_deg=(sb * 20.0, 0.0, 0.0))
            set_bone_pose(arm, "LegBL_Lower", f, rot_deg=(max(0.0, cb) * 20.0, 0.0, 0.0))
    build_action("walk", 24, anim_walk)

    # 3. RUN (trote/galope pesado)
    def anim_run(arm, end_f):
        frames = list(range(0, end_f, 2)) + [end_f]
        for f in frames:
            p = (f / float(end_f)) * math.tau
            sf, sb = math.sin(p), math.sin(p + 1.8)
            jump_z = max(0.0, math.sin(p + 0.5)) * 0.075
            reset_pose(arm)
            set_bone_pose(arm, "Hips", f, rot_deg=(math.cos(p) * 6.0, 0.0, 0.0), loc=(0.0, 0.0, jump_z))
            set_bone_pose(arm, "Spine", f, rot_deg=(-math.cos(p) * 4.5, 0.0, 0.0))
            set_bone_pose(arm, "Head", f, rot_deg=(5.0 + math.sin(p) * 4.0, 0.0, 0.0))
            set_bone_pose(arm, "Ear.L", f, rot_deg=(0.0, -14.0, 6.0))
            set_bone_pose(arm, "Ear.R", f, rot_deg=(0.0, 14.0, -6.0))
            set_bone_pose(arm, "Tail_Base", f, rot_deg=(18.0, 0.0, math.sin(p * 2.0) * 18.0))

            set_bone_pose(arm, "LegFL_Upper", f, rot_deg=(sf * 34.0, 0.0, 0.0))
            set_bone_pose(arm, "LegFL_Lower", f, rot_deg=(max(0.0, -math.cos(p)) * 32.0, 0.0, 0.0))
            set_bone_pose(arm, "LegFR_Upper", f, rot_deg=(math.sin(p + 0.4) * 34.0, 0.0, 0.0))
            set_bone_pose(arm, "LegFR_Lower", f, rot_deg=(max(0.0, -math.cos(p + 0.4)) * 32.0, 0.0, 0.0))

            set_bone_pose(arm, "LegBL_Upper", f, rot_deg=(sb * 36.0, 0.0, 0.0))
            set_bone_pose(arm, "LegBL_Lower", f, rot_deg=(max(0.0, math.cos(p + 1.8)) * 28.0, 0.0, 0.0))
            set_bone_pose(arm, "LegBR_Upper", f, rot_deg=(math.sin(p + 2.2) * 36.0, 0.0, 0.0))
            set_bone_pose(arm, "LegBR_Lower", f, rot_deg=(max(0.0, math.cos(p + 2.2)) * 28.0, 0.0, 0.0))
    build_action("run", 16, anim_run)

    # 4. EAT (pastando bajo en el césped)
    def anim_eat(arm, end_f):
        frames = list(range(0, end_f, 3)) + [end_f]
        for f in frames:
            p = (f / float(end_f)) * math.tau
            chew = max(0.0, math.sin(p * 3.0)) * 24.0
            nudge = math.sin(p * 2.0) * 5.0
            reset_pose(arm)
            set_bone_pose(arm, "Chest", f, rot_deg=(-8.0, 0.0, 0.0))
            set_bone_pose(arm, "Neck", f, rot_deg=(-36.0, 0.0, 0.0))
            set_bone_pose(arm, "Head", f, rot_deg=(-14.0 + math.sin(p * 2.0) * 4.0, nudge, 0.0))
            set_bone_pose(arm, "Jaw", f, rot_deg=(-chew, 0.0, 0.0))
            set_bone_pose(arm, "Tail_Base", f, rot_deg=(0.0, 0.0, math.sin(p * 2.0) * 12.0))
    build_action("eat", 36, anim_eat)

    # 5. MOO (mugido: levanta la cabeza y abre el hocico)
    def anim_moo(arm, end_f):
        keys = [
            (0,  0.0,   0.0,  0.0),
            (5,  14.0, -30.0, 10.0),
            (13, 18.0, -32.0, 12.0),
            (19, 0.0,   0.0,  0.0),
        ]
        for f, head_p, jaw_p, ear_p in keys:
            reset_pose(arm)
            set_bone_pose(arm, "Neck", f, rot_deg=(head_p * 0.5, 0.0, 0.0))
            set_bone_pose(arm, "Head", f, rot_deg=(head_p, 0.0, 0.0))
            set_bone_pose(arm, "Jaw", f, rot_deg=(jaw_p, 0.0, 0.0))
            set_bone_pose(arm, "Ear.L", f, rot_deg=(0.0, 0.0, ear_p))
            set_bone_pose(arm, "Ear.R", f, rot_deg=(0.0, 0.0, -ear_p))
            set_bone_pose(arm, "Tail_Base", f, rot_deg=(8.0, 0.0, ear_p))
    build_action("moo", 19, anim_moo)

    # 6. HURT (retroceso por golpe)
    def anim_hurt(arm, end_f):
        keys = [
            (0,  0.0,   0.0,  0.0,   0.0),
            (3,  12.0, -30.0, 0.06,  20.0),
            (7,  7.0,  -18.0, 0.03,  12.0),
            (13, 0.0,   0.0,  0.0,   0.0),
        ]
        for f, body_p, jaw_p, lift_z, leg_p in keys:
            reset_pose(arm)
            set_bone_pose(arm, "Hips", f, rot_deg=(body_p, 0.0, 6.0 if f == 3 else 0.0), loc=(0.0, -0.05 if f == 3 else 0.0, lift_z))
            set_bone_pose(arm, "Head", f, rot_deg=(body_p, 0.0, 0.0))
            set_bone_pose(arm, "Jaw", f, rot_deg=(jaw_p, 0.0, 0.0))
            set_bone_pose(arm, "LegFL_Upper", f, rot_deg=(leg_p, 0.0, 0.0))
            set_bone_pose(arm, "LegFR_Upper", f, rot_deg=(leg_p, 0.0, 0.0))
    build_action("hurt", 13, anim_hurt)

    # 7. DEATH (cae de costado apoyada en el suelo z >= 0)
    def anim_death(arm, end_f):
        keys = [
            (0,  0.0,  0.0,   0.0,  -8.0,  0.0),
            (5,  28.0, 0.14,  0.05, -24.0, 16.0),
            (11, 72.0, 0.28, -0.10, -18.0, 22.0),
            (16, 88.0, 0.34, -0.22, -12.0, 12.0),
            (20, 88.0, 0.34, -0.24, -10.0, 18.0),
            (23, 88.0, 0.34, -0.24, -10.0, 14.0),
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
    extract_clean_atlas(REF_IMAGE_PATH, OUT_PNG)
    tex_img = bpy.data.images.load(OUT_PNG)

    mesh_obj = build_cow_mesh(tex_img)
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
    print(f">>> GLB DE LA VACA PSX EXPORTADO EN: {OUT_GLB} <<<")


if __name__ == "__main__":
    main()
