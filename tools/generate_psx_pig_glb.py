"""
Reconstrucción fiel del Cerdo PSX a partir de las medidas ortogonales exactas
(lateral, frontal, trasera y superior) y proyección UV directa sobre el atlas original.

Características clave de fidelidad al original:
- Malla continua (manifold): las 4 patas nacen extruidas directamente de los
  cuadrantes inferiores de hombros y caderas (al ras del costado exterior, cero
  bloques clavados o patas zambas).
- Proporciones exactas medidas de la referencia (H=0.50m, L=0.935m, W=0.36m,
  altura de panza=0.158m = 31.6% de H).
- Proyección UV frontal directa en cabeza/cara/ojos/hocico sobre el cuadrante
  superior izquierdo del atlas (ojos pequeños de 2px y hocico compacto en su sitio real).
- Mandíbula inferior articulada integrada dentro del corte inferior del propio hocico
  (invisible en reposo, se abre limpiamente en oink/eat/hurt).
- Normales suavizadas (smooth shading) estilo PSX + 19 huesos + 7 animaciones NLA.
"""

import math
import os
import bpy
import bmesh
import numpy as np
from mathutils import Vector, Euler

REF_IMAGE_PATH = r"C:\Users\Eduardo Contreras\.gemini\antigravity\brain\670b1bf9-0fb1-4f5a-824d-9c81d34530a6\.user_uploaded\media_1796263595127_bed49498.jpg"
PROJECT_DIR = r"C:\Users\Eduardo Contreras\Documents\play-sector-x"
OUT_DIR = os.path.join(PROJECT_DIR, "assets", "fauna", "pig")
OUT_PNG = os.path.join(OUT_DIR, "psx_pig_albedo.png")
OUT_GLB = os.path.join(OUT_DIR, "psx_pig.glb")

os.makedirs(OUT_DIR, exist_ok=True)


# =========================================================================
# 1. EXTRACCIÓN FIEL DEL ATLAS PIXEL-ART 64x64 ORIGINAL
# =========================================================================
def extract_clean_atlas(ref_path: str, out_png: str) -> str:
    img = bpy.data.images.load(ref_path)
    w, h = img.size
    px = np.array(img.pixels[:], dtype=np.float32).reshape((h, w, 4))[::-1]

    # Recuadro interior exacto del atlas en la imagen (sin márgenes negros)
    x0, x1 = 731, 1003
    y0, y1 = 341, 626
    crop = px[y0:y1, x0:x1, :3]
    ch, cw, _ = crop.shape

    size = 64
    out = np.ones((size, size, 4), dtype=np.float32)
    for r in range(size):
        # Muestreo centrado en cada celda del pixel-art para conservar bordes nítidos
        yc = (r + 0.5) * ch / size
        ry0 = max(0, int(yc - 0.8))
        ry1 = min(ch, int(yc + 0.9) + 1)
        for c in range(size):
            xc = (c + 0.5) * cw / size
            cx0 = max(0, int(xc - 0.8))
            cx1 = min(cw, int(xc + 0.9) + 1)
            out[r, c, :3] = np.median(crop[ry0:ry1, cx0:cx1, :], axis=(0, 1))

    # Evitar píxeles negros residuales del recorte en bordes exteriores
    out[0, :, :3] = out[1, :, :3]
    out[:, 0, :3] = out[:, 1, :3]
    out[:, -1, :3] = out[:, -2, :3]

    # Borrar los ojos viejos de la textura rellenando con piel rosa adyacente limpia
    # (los ojos ahora son planos 2D independientes sin estiramiento UV)
    for r in range(10, 17):
        pink_l = out[r, 11, :3].copy()
        pink_r = out[r, 19, :3].copy()
        out[r, 4:11, :3] = pink_l
        out[r, 20:27, :3] = pink_r

    # Reservar esquina superior izquierda 2x2 (u < 0.03125, v_top < 0.03125)
    # como texel negro sólido exclusivo para los planos 2D de los ojos
    out[0:2, 0:2, :3] = np.array([0.09, 0.07, 0.07], dtype=np.float32)

    # Dar nitidez sutil a los dos puntitos 2x2 de las fosas nasales en el atlas 64x64
    nostril_col = np.array([0.16, 0.09, 0.09], dtype=np.float32)
    out[22:24, 12:14, :3] = np.minimum(out[22:24, 12:14, :3], nostril_col)
    out[22:24, 17:19, :3] = np.minimum(out[22:24, 17:19, :3], nostril_col)

    out_img = bpy.data.images.new("psx_pig_albedo", width=size, height=size, alpha=True)
    out_img.pixels = out[::-1].flatten().tolist()
    out_img.filepath_raw = out_png
    out_img.file_format = 'PNG'
    out_img.save()
    print(f"[pig] Atlas 64x64 fiel guardado en {out_png}")
    return out_png


# =========================================================================
# 2. UTILIDADES UV (Top-Down [0..1] -> Blender UV)
# =========================================================================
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
# 3. CONSTRUCCIÓN DE LA MALLA CONTINUA FIEL A LAS 4 VISTAS ORTOGONALES
# =========================================================================
def build_pig_mesh(tex_img) -> bpy.types.Object:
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
    # SECCIÓN TRANSVERSAL DE 9 VÉRTICES DEL CUERPO:
    #   0: lomo centro (0, z_top)
    #   1: lomo-costado L (-w_up, z_up)
    #   2: flanco medio L (-w_mid, z_mid)
    #   3: borde inf exterior L (-w_out, z_side)  <-- pared exterior de las patas!
    #   4: borde panza interior L (-w_in, z_bot)  <-- pared interior de las patas!
    #   5: borde panza interior R (+w_in, z_bot)  <-- pared interior de las patas!
    #   6: borde inf exterior R (+w_out, z_side)  <-- pared exterior de las patas!
    #   7: flanco medio R (+w_mid, z_mid)
    #   8: lomo-costado R (+w_up, z_up)
    #
    # Nota de orientación: +Y en Blender -> -Z en Godot (hocico hacia adelante),
    # +Z en Blender -> +Y en Godot (altura sobre el suelo z=0.0).
    # ---------------------------------------------------------------------
    body_stations = [
        # idx, y_bl,  z_top, z_up,  z_mid, z_side, z_bot, w_up,  w_mid, w_out, w_in,  u_tex, weights
        # 0: Pared trasera vertical recta desde base de cola hasta corvejón (igual al zoom de referencia!)
        (-0.378, 0.422, 0.395, 0.320, 0.195, 0.175, 0.075, 0.125, 0.105, 0.048, 0.77, {"Hips": 1.0}),
        # 1: Borde trasero del muslo / cadera (misma pared vertical recta y=-0.374!)
        (-0.374, 0.452, 0.422, 0.335, 0.178, 0.168, 0.112, 0.168, 0.146, 0.068, 0.72, {"Hips": 1.0}),
        # 2: Borde delantero del muslo / ingle (muslo ancho arriba hacia adelante y=-0.220)
        (-0.220, 0.486, 0.452, 0.340, 0.192, 0.172, 0.122, 0.180, 0.152, 0.070, 0.56, {"Hips": 0.75, "Spine": 0.25}),
        # 3: Panza media (barriga redonda, se curva suavemente hacia adentro abajo)
        (-0.075, 0.494, 0.460, 0.340, 0.192, 0.160, 0.128, 0.186, 0.152, 0.072, 0.42, {"Spine": 0.80, "Chest": 0.20}),
        # 4: Borde trasero de pata delantera / hombro post (front leg back = +0.075)
        ( 0.075, 0.498, 0.462, 0.342, 0.190, 0.158, 0.126, 0.184, 0.152, 0.072, 0.28, {"Chest": 0.85, "Spine": 0.15}),
        # 5: Cumbre de los hombros / borde delantero pata delantera (front leg front = +0.182)
        ( 0.182, 0.500, 0.462, 0.345, 0.196, 0.166, 0.120, 0.176, 0.146, 0.070, 0.16, {"Chest": 0.90, "Neck": 0.10}),
        # 6: Cuello / nacimiento de la cabeza (y = +0.265)
        ( 0.265, 0.448, 0.418, 0.325, 0.220, 0.188, 0.096, 0.144, 0.114, 0.050, 0.06, {"Neck": 0.65, "Head": 0.35}),
    ]

    rings = []
    for (y_bl, z_top, z_up, z_mid, z_side, z_bot, w_up, w_mid, w_out, w_in, _ut, wts) in body_stations:
        # Para los anillos de nacimiento de patas (1,2 y 4,5), damos mezcla suave con el hueso superior de la pata
        wts_l_low = dict(wts)
        wts_r_low = dict(wts)
        if abs(y_bl - (-0.374)) < 0.01 or abs(y_bl - (-0.220)) < 0.01:
            wts_l_low = {"Hips": 0.55, "LegBL_Upper": 0.45}
            wts_r_low = {"Hips": 0.55, "LegBR_Upper": 0.45}
        elif abs(y_bl - 0.075) < 0.01 or abs(y_bl - 0.182) < 0.01:
            wts_l_low = {"Chest": 0.55, "LegFL_Upper": 0.45}
            wts_r_low = {"Chest": 0.55, "LegFR_Upper": 0.45}

        pts = [
            add_v((0.0,    y_bl, z_top),  wts),       # 0
            add_v((-w_up,  y_bl, z_up),   wts),       # 1
            add_v((-w_mid, y_bl, z_mid),  wts),       # 2
            add_v((-w_out, y_bl, z_side), wts_l_low), # 3
            add_v((-w_in,  y_bl, z_bot),  wts_l_low), # 4
            add_v(( w_in,  y_bl, z_bot),  wts_r_low), # 5
            add_v(( w_out, y_bl, z_side), wts_r_low), # 6
            add_v(( w_mid, y_bl, z_mid),  wts),       # 7
            add_v(( w_up,  y_bl, z_up),   wts),       # 8
        ]
        rings.append(pts)

    # Coordenada vertical en la región de piel del cuerpo del atlas (v_top = 0.44 .. 0.765)
    # 0 (lomo) -> 0.445, costados -> 0.52..0.68, panza (4,5) -> 0.760 (sombra oscura ventral del atlas!)
    ring_vt = [0.445, 0.505, 0.605, 0.715, 0.760, 0.760, 0.715, 0.605, 0.505]

    # Huecos donde nacen las 4 patas: entre estación 1..2 (traseras) y 4..5 (delanteras)
    # k=3 es el quad (3->4) izquierdo; k=5 es el quad (5->6) derecho.
    leg_socket_intervals = {1, 4}

    for r in range(len(rings) - 1):
        r0 = rings[r]
        r1 = rings[r + 1]
        u0 = body_stations[r][10]
        u1 = body_stations[r + 1][10]
        for k in range(9):
            kn = (k + 1) % 9
            # Omitir el quad inferior donde extruiremos las patas continuamente!
            if r in leg_socket_intervals and k in (3, 5):
                continue
            vt_a = ring_vt[k]
            vt_b = ring_vt[kn]
            uvs = [
                uv_tb(u0, vt_a),
                uv_tb(u1, vt_a),
                uv_tb(u1, vt_b),
                uv_tb(u0, vt_b),
            ]
            add_f([r0[k], r1[k], r1[kn], r0[kn]], uvs, smooth=True)

    # Cerrar tapa trasera del trasero con el mismo tono de piel del cuerpo (sin círculo claro)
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

    # ---------------------------------------------------------------------
    # 4 PATAS EXTRUIDAS CONTINUAMENTE DESDE LOS HOMBROS Y MUSLOS
    # ---------------------------------------------------------------------
    # Cada hueco de pata tiene 4 vértices superiores existentes en el cuerpo:
    #   Lado Izquierdo (-X): [v_back_out=rA[3], v_front_out=rB[3], v_front_in=rB[4], v_back_in=rA[4]]
    #   Lado Derecho   (+X): [v_back_in=rA[5],  v_front_in=rB[5],  v_front_out=rB[6], v_back_out=rA[6]]
    # Comprobación de winding visto desde afuera:
    #   Para cualquier anillo de 4 puntos [p0(-x,-y), p1(-x,+y), p2(+x,+y), p3(+x,-y)] visto desde +Z es horario,
    #   por lo que al bajar de top -> bot, la cara [top[s], bot[s], bot[sn], top[sn]] tiene normal hacia AFUERA!
    LEG_UV_BOUNDS = {
        "FL": (0.045, 0.148),
        "FR": (0.228, 0.332),
        "BL": (0.418, 0.525),
        "BR": (0.608, 0.735),
    }

    def extrude_continuous_leg(
        leg_key: str,
        top_quad: list,
        x_sign: float,
        levels_y: list, # [(z, y_back, y_front, weights, vt, smooth_wall), ...]
        upper_bone: str,
        lower_bone: str,
    ):
        u0, u1 = LEG_UV_BOUNDS[leg_key]
        x_profiles = [
            (0.144, 0.078), # nivel 0: rodilla/corvejón
            (0.141, 0.081), # nivel 1: tope pezuña
            (0.141, 0.081), # nivel 2: borde nítido pezuña
            (0.142, 0.080), # nivel 3: suela z=0
        ]

        rings_leg = [top_quad]
        vts_leg = [0.800]
        smooth_flags = []

        for idx_lv, (z_lv, y_back, y_front, wts, vt, sm) in enumerate(levels_y):
            x_out, x_in = x_profiles[idx_lv]
            if x_sign < 0:
                x_min, x_max = -x_out, -x_in
            else:
                x_min, x_max = x_in, x_out

            ring_pts = [
                add_v((x_min, y_back,  z_lv), wts), # 0: (-x_local, back)
                add_v((x_min, y_front, z_lv), wts), # 1: (-x_local, front)
                add_v((x_max, y_front, z_lv), wts), # 2: (+x_local, front)
                add_v((x_max, y_back,  z_lv), wts), # 3: (+x_local, back)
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
                add_f(
                    [ra[s], rb[s], rb[sn], ra[sn]],
                    [uv_tb(ua, vta), uv_tb(ua, vtb), uv_tb(ub, vtb), uv_tb(ub, vta)],
                    smooth=sm,
                )

        # Suela plana de la pezuña en z=0.0
        bot = rings_leg[-1]
        um = 0.5 * (u0 + u1)
        add_f([bot[3], bot[2], bot[1], bot[0]], [uv_tb(um, 0.975)] * 4, smooth=False)

    # Extraer los 4 huecos en orden [p0(x_min, y_back), p1(x_min, y_front), p2(x_max, y_front), p3(x_max, y_back)]
    r_hb, r_hf = rings[1], rings[2] # Hind: y_back = -0.374 (recta vertical!), y_front = -0.220
    r_fb, r_ff = rings[4], rings[5] # Front: y_back = +0.075, y_front = +0.182

    # Patas delanteras: caen limpias con leve inclinación frontal en la pezuña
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
    # Patas traseras EXACTAS a los 2 zooms del usuario:
    # - Pared trasera VERTICAL RECTA (|) desde cadera (-0.374) hasta corvejón (z=0.118, y_back=-0.374)
    # - Del corvejón hacia abajo, borde trasero en diagonal HACIA ADELANTE (/) hasta la pezuña (y_back=-0.320)
    # - Borde delantero en diagonal HACIA ATRÁS (\) desde panza (-0.220) hasta rodilla (-0.278, z=0.118),
    #   y de ahí baja recto/levemente adelante a la punta de la pezuña (-0.248)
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

    extrude_continuous_leg("FL", [r_fb[3], r_ff[3], r_ff[4], r_fb[4]], -1.0, front_lv_l, "LegFL_Upper", "LegFL_Lower")
    extrude_continuous_leg("FR", [r_fb[5], r_ff[5], r_ff[6], r_fb[6]],  1.0, front_lv_r, "LegFR_Upper", "LegFR_Lower")
    extrude_continuous_leg("BL", [r_hb[3], r_hf[3], r_hf[4], r_hb[4]], -1.0, hind_lv_l,  "LegBL_Upper", "LegBL_Lower")
    extrude_continuous_leg("BR", [r_hb[5], r_hf[5], r_hf[6], r_hb[6]],  1.0, hind_lv_r,  "LegBR_Upper", "LegBR_Lower")

    # ---------------------------------------------------------------------
    # CABEZA EN CUÑA + PROYECCIÓN UV FRONTAL DIRECTA + HOCICO Y QUIJADA AL RAS
    # ---------------------------------------------------------------------
    # Conecta directamente desde rings[6] (cuello, y=+0.265) hacia:
    # - brow_ring (y=+0.362, donde están los ojos en z~0.308, x~±0.074)
    # - snout_base (y=+0.422, nacimiento del hocico compacto)
    # - snout_tip (y=+0.470, frente plano del hocico con las 2 fosas nasales)
    #
    # Proyección UV frontal directa medida del atlas:
    #   x in [-0.132 .. +0.132] -> u in [0.448 .. 0.022]
    #   z in [0.195  ..  0.420] -> v_top in [0.402 .. 0.032]
    # Verificación exacta:
    #   Ojos en x=±0.074, z=0.308 -> u = 0.235 ∓ 0.119 = (0.116, 0.354), v_top = 0.216 (centro exacto de ojos del atlas!)
    #   Hocico en x=[-0.054..+0.054], z=[0.198..0.262] -> u=[0.148..0.322], v_top=[0.292..0.398] (centro exacto del hocico!)
    # Proyección UV frontal calibrada para:
    # 1) Ojos más pequeños y tiernos (~2cm, igual que el original)
    # 2) Cero invasión de la caja café del hocico (vt <= 0.268) en las mejillas!
    def front_face_uv(x: float, z: float) -> tuple[float, float]:
        un = (0.118 - x) / 0.236
        u = 0.022 + max(0.0, min(1.0, un)) * (0.448 - 0.022)
        vn = (0.415 - z) / (0.415 - 0.235)
        vt = 0.035 + max(0.0, min(1.0, vn)) * (0.268 - 0.035)
        return uv_tb(u, vt)

    neck_ring = rings[6] # 9 vértices

    # Anillo de frente/ojos/mejillas (y = +0.362, cachetes redondeados abajo, no cuadrados)
    brow_coords = [
        ( 0.000, 0.360, 0.388), # 0 frente centro
        (-0.062, 0.358, 0.368), # 1 sien L
        (-0.094, 0.356, 0.308), # 2 pómulo/ojo ext L
        (-0.068, 0.355, 0.236), # 3 mejilla baja redondeada L
        (-0.034, 0.352, 0.198), # 4 quijada inf L
        ( 0.034, 0.352, 0.198), # 5 quijada inf R
        ( 0.068, 0.355, 0.236), # 6 mejilla baja redondeada R
        ( 0.094, 0.356, 0.308), # 7 pómulo/ojo ext R
        ( 0.062, 0.358, 0.368), # 8 sien R
    ]
    brow_ring = [add_v(p, {"Head": 0.90, "Neck": 0.10}) for p in brow_coords]

    # Conectar neck_ring -> brow_ring:
    # Costados superiores/frente usan mapeo lateral/frontal limpio en piel rosa de cabeza
    for k in range(9):
        kn = (k + 1) % 9
        pa = neck_ring[k].co
        pb = brow_ring[k].co
        pc = brow_ring[kn].co
        pd = neck_ring[kn].co
        # Cráneo posterior: piel rosa limpia (u=0.04..0.44, vt=0.03..0.16) evitando ojos
        def skull_uv(pt):
            un = (0.150 - pt.x) / 0.300
            u = 0.04 + max(0.0, min(1.0, un)) * 0.38
            vt = 0.04 + max(0.0, min(1.0, (0.45 - pt.z) / 0.28)) * 0.12
            return uv_tb(u, vt)
        add_f([neck_ring[k], brow_ring[k], brow_ring[kn], neck_ring[kn]],
              [skull_uv(pa), skull_uv(pb), skull_uv(pc), skull_uv(pd)], smooth=True)

    # Anillo base del hocico (y = +0.425): aquí los pómulos convergen al hocico,
    # por lo que la cara brow_ring -> snout_base mira hacia adelante+afuera y recibe
    # la PROYECCIÓN FRONTAL DIRECTA (mostrando los ojitos de 2 píxeles en su tamaño exacto!)
    snout_base_coords = [
        ( 0.000, 0.422, 0.302), # 0 puente nariz
        (-0.042, 0.422, 0.292), # 1 esquina sup-int ojo/hocico L
        (-0.056, 0.424, 0.258), # 2 costado hocico medio L
        (-0.052, 0.425, 0.226), # 3 comisura labio sup L
        (-0.032, 0.420, 0.204), # 4 barbilla base L (bajo el corte bucal)
        ( 0.032, 0.420, 0.204), # 5 barbilla base R
        ( 0.052, 0.425, 0.226), # 6 comisura labio sup R
        ( 0.056, 0.424, 0.258), # 7 costado hocico medio R
        ( 0.042, 0.422, 0.292), # 8 esquina sup-int ojo/hocico R
    ]
    # Los vértices 4 y 5 pertenecen a la mandíbula inferior integrada (Jaw)
    snout_base = []
    for idx_s, p in enumerate(snout_base_coords):
        w = {"Jaw": 0.85, "Head": 0.15} if idx_s in (4, 5) else {"Head": 1.0}
        snout_base.append(add_v(p, w))

    for k in range(9):
        kn = (k + 1) % 9
        pa = brow_ring[k].co
        pb = snout_base[k].co
        pc = snout_base[kn].co
        pd = brow_ring[kn].co
        if k in (2, 3, 4, 5, 6):
            # Cachetes inferiores y garganta: piel rosa limpia (cero rayas oscuras junto al hocico!)
            if k in (2, 6):
                # Transición suave del pómulo bajo a piel rosa de mejilla
                u_cheek = 0.39 if k == 2 else 0.07
                uvs = [uv_tb(u_cheek, 0.22), uv_tb(u_cheek, 0.26), uv_tb(u_cheek, 0.32), uv_tb(u_cheek, 0.26)]
            else:
                uvs = [uv_tb(0.06, 0.32), uv_tb(0.10, 0.37), uv_tb(0.12, 0.37), uv_tb(0.08, 0.32)]
        else:
            # Frente y zona ocular (k = 0, 1, 7, 8) con los 2 ojitos exactos del atlas!
            uvs = [
                front_face_uv(pa.x, pa.z),
                front_face_uv(pb.x, pb.z),
                front_face_uv(pc.x, pc.z),
                front_face_uv(pd.x, pd.z),
            ]
        add_f([brow_ring[k], snout_base[k], snout_base[kn], brow_ring[kn]], uvs, smooth=True)

    # ---------------------------------------------------------------------
    # HOCICO COMPACTO DIVIDIDO EN MITAD SUPERIOR (Head) Y LABIO INFERIOR (Jaw)
    # ---------------------------------------------------------------------
    # Cerrado: forma UNA SOLA CUÑA COMPACTA idéntica al original (z=0.200..0.282 en y=+0.470).
    # Abierto (Jaw rota hacia abajo): se separa limpiamente por z=0.224 mostrando boca rosada oscura.
    REG_SNOUT_SIDE = (0.035, 0.105, 0.285, 0.395) # piel rosa lateral del hocico
    REG_MOUTH = (0.485, 0.565, 0.065, 0.165)      # interior oscuro de boca

    # Parte superior del hocico (Head): conecta snout_base [0,1,2,3, 6,7,8] hacia adelante
    up_tip_coords = [
        ( 0.000, 0.468, 0.280), # 0 top center
        (-0.038, 0.468, 0.274), # 1 top L
        (-0.050, 0.470, 0.250), # 2 mid L
        (-0.046, 0.468, 0.224), # 3 lip L
        ( 0.046, 0.468, 0.224), # 4 lip R
        ( 0.050, 0.470, 0.250), # 5 mid R
        ( 0.038, 0.468, 0.274), # 6 top R
    ]
    up_tip = [add_v(p, {"Head": 1.0}) for p in up_tip_coords]
    up_base = [snout_base[0], snout_base[1], snout_base[2], snout_base[3], snout_base[6], snout_base[7], snout_base[8]]

    # Paredes exteriores del tubo corto del hocico superior
    for s in range(len(up_tip)):
        sn = (s + 1) % len(up_tip)
        if s == 3:
            # Paladar superior interno (mira hacia abajo dentro de la boca)
            add_f(
                [up_base[3], up_tip[3], up_tip[4], up_base[4]],
                [
                    uv_rect_lerp(0.1, 0.1, *REG_MOUTH),
                    uv_rect_lerp(0.1, 0.9, *REG_MOUTH),
                    uv_rect_lerp(0.9, 0.9, *REG_MOUTH),
                    uv_rect_lerp(0.9, 0.1, *REG_MOUTH),
                ],
                smooth=False,
            )
        else:
            add_f(
                [up_base[s], up_tip[s], up_tip[sn], up_base[sn]],
                [
                    uv_rect_lerp(0.1, 0.2, *REG_SNOUT_SIDE),
                    uv_rect_lerp(0.9, 0.2, *REG_SNOUT_SIDE),
                    uv_rect_lerp(0.9, 0.8, *REG_SNOUT_SIDE),
                    uv_rect_lerp(0.1, 0.8, *REG_SNOUT_SIDE),
                ],
                smooth=True,
            )

    # Disco plano delantero del hocico superior (con las 2 fosas nasales chiquitas!)
    # Mapeamos z=[0.224..0.280], x=[-0.050..+0.050] al recuadro exacto de nariz del atlas:
    # u=[0.145..0.335], v_top=[0.300..0.388]
    def snout_disk_uv(x: float, z: float) -> tuple[float, float]:
        un = (0.052 - x) / 0.104
        vn = (0.282 - z) / (0.282 - 0.202)
        return uv_rect_lerp(un, vn, 0.142, 0.338, 0.298, 0.400)

    snout_c = add_v((0.0, 0.471, 0.250), {"Head": 1.0})
    for s in range(len(up_tip)):
        sn = (s + 1) % len(up_tip)
        pa = up_tip[s].co
        pb = up_tip[sn].co
        add_f(
            [snout_c, up_tip[s], up_tip[sn]],
            [snout_disk_uv(0.0, 0.250), snout_disk_uv(pa.x, pa.z), snout_disk_uv(pb.x, pb.z)],
            smooth=False,
        )

    # Labio / Mandíbula inferior integrada (Jaw): ocupa z=[0.202..0.224] justo debajo del corte bucal!
    # Cuando Jaw está en 0°, completa la parte baja del disco del hocico sin sobresalir nada!
    jaw_base_top_l = add_v((-0.044, 0.418, 0.224), {"Jaw": 1.0})
    jaw_base_top_r = add_v(( 0.044, 0.418, 0.224), {"Jaw": 1.0})
    jaw_base_bot_l = snout_base[4]
    jaw_base_bot_r = snout_base[5]

    jaw_tip_top_l = add_v((-0.044, 0.466, 0.224), {"Jaw": 1.0})
    jaw_tip_top_r = add_v(( 0.044, 0.466, 0.224), {"Jaw": 1.0})
    jaw_tip_bot_l = add_v((-0.034, 0.460, 0.204), {"Jaw": 1.0})
    jaw_tip_bot_r = add_v(( 0.034, 0.460, 0.204), {"Jaw": 1.0})

    # Lengua / interior inferior de la boca (mira hacia arriba)
    add_f(
        [jaw_base_top_l, jaw_base_top_r, jaw_tip_top_r, jaw_tip_top_l],
        [
            uv_rect_lerp(0.1, 0.1, *REG_MOUTH),
            uv_rect_lerp(0.9, 0.1, *REG_MOUTH),
            uv_rect_lerp(0.9, 0.9, *REG_MOUTH),
            uv_rect_lerp(0.1, 0.9, *REG_MOUTH),
        ],
        smooth=False,
    )
    # Frente del labio inferior (completa la franja inferior del hocico!)
    add_f(
        [jaw_tip_top_l, jaw_tip_bot_l, jaw_tip_bot_r, jaw_tip_top_r],
        [
            snout_disk_uv(-0.044, 0.224),
            snout_disk_uv(-0.034, 0.204),
            snout_disk_uv( 0.034, 0.204),
            snout_disk_uv( 0.044, 0.224),
        ],
        smooth=False,
    )
    # Barbilla inferior y costados del labio inferior
    side_uvs = [
        uv_rect_lerp(0.1, 0.2, *REG_SNOUT_SIDE),
        uv_rect_lerp(0.9, 0.2, *REG_SNOUT_SIDE),
        uv_rect_lerp(0.9, 0.8, *REG_SNOUT_SIDE),
        uv_rect_lerp(0.1, 0.8, *REG_SNOUT_SIDE),
    ]
    add_f([jaw_base_bot_l, jaw_tip_bot_l, jaw_tip_top_l, jaw_base_top_l], side_uvs, smooth=True)
    add_f([jaw_base_top_r, jaw_tip_top_r, jaw_tip_bot_r, jaw_base_bot_r], side_uvs, smooth=True)
    add_f([jaw_base_bot_r, jaw_tip_bot_r, jaw_tip_bot_l, jaw_base_bot_l], side_uvs, smooth=True)

    # ---------------------------------------------------------------------
    # OJOS PLANOS 2D (1 quad = 2 triángulos por ojo, 0 huesos extra, 100% Head)
    # ---------------------------------------------------------------------
    # Mapeados a la esquina 2x2 reservada (u in [0.002..0.028], v_top in [0.002..0.028])
    # para que el fragment shader anime el parpadeo sin costo de CPU ni huesos.
    for sx in (-1.0, 1.0):
        # Superficie inclinada de la mejilla (~3mm por fuera para cero clipping con la cara)
        cx = sx * 0.079
        cy = 0.383
        cz = 0.312
        hw = 0.0125 # ancho 2.5 cm
        hh = 0.0125 # alto 2.5 cm
        # Vector tangente horizontal siguiendo el ángulo del pómulo
        tx = sx * 0.62
        ty = -0.78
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
    # OREJAS FIELES A LAS 4 VISTAS (triángulos anchos y planos sobre los ojos)
    # ---------------------------------------------------------------------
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
            # Cara superior/trasera (rosa claro)
            add_f([eb_top_back, eb_top_front, em_front, em_back], [uv_o[0], uv_o[2], uv_o[1], uv_o[0]], smooth=False)
            add_f([em_back, em_front, e_tip], uv_o, smooth=False)
            # Cara inferior/frontal cóncava (marrón rosado oscuro interior de oreja)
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

    # ---------------------------------------------------------------------
    # COLITA RIZADA CORTA (fiel a la vista lateral y trasera)
    # ---------------------------------------------------------------------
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
        ra = t_rings[ti]
        rb = t_rings[ti + 1]
        vta = tail_pts_spec[ti][3]
        vtb = tail_pts_spec[ti + 1][3]
        for s in range(4):
            sn = (s + 1) % 4
            add_f(
                [ra[s], rb[s], rb[sn], ra[sn]],
                [uv_tb(0.88, vta), uv_tb(0.88, vtb), uv_tb(0.94, vtb), uv_tb(0.94, vta)],
                smooth=True,
            )
    te = t_rings[-1]
    add_f([te[0], te[1], te[2], te[3]], [uv_tb(0.91, 0.96)] * 4, smooth=False)

    # Recalcular todas las normales de forma consistente hacia afuera
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)

    mesh_data = bpy.data.meshes.new("PigMesh")
    bm.to_mesh(mesh_data)
    bm.free()

    mesh_obj = bpy.data.objects.new("PigMesh", mesh_data)
    bpy.context.collection.objects.link(mesh_obj)

    for bname in bone_names:
        mesh_obj.vertex_groups.new(name=bname)

    mat = bpy.data.materials.new("PigPSXMat")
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

    print(f"[pig] Malla reconstruida: {len(mesh_data.vertices)} vértices, {len(mesh_data.polygons)} polígonos")
    return mesh_obj


# =========================================================================
# 4. ESQUELETO ALINEADO A LOS NUEVOS PIVOTES NATURALES + 7 ANIMACIONES
# =========================================================================
def build_armature(mesh_obj: bpy.types.Object) -> bpy.types.Object:
    arm_data = bpy.data.armatures.new("PigArmature")
    arm_obj = bpy.data.objects.new("PigArmature", arm_data)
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
        print(f"[pig] Acción '{name}' creada (frames 0..{frame_end})")

    # 1. IDLE (frame 0 = pose neutra exacta de referencia para capturas estáticas!)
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

    # 2. WALK (0..24, loop) - trote corto y tierno acorde a patitas cortas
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

    # 3. RUN (0..16, loop)
    def anim_run(arm, end_f):
        frames = list(range(0, end_f, 2)) + [end_f]
        for f in frames:
            p = (f / float(end_f)) * math.tau
            sf = math.sin(p)
            sb = math.sin(p + 1.8)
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

    # 4. EAT (0..36, loop) - hoza el suelo abriendo el labio inferior integrado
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

    # 5. OINK (0..19, one-shot)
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

    # 6. HURT (0..13, one-shot)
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

    # 7. DEATH (0..23, one-shot)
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
    extract_clean_atlas(REF_IMAGE_PATH, OUT_PNG)
    tex_img = bpy.data.images.load(OUT_PNG)

    mesh_obj = build_pig_mesh(tex_img)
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
    print(f">>> GLB DEL CERDO PSX FIEL EXPORTADO EN: {OUT_GLB} <<<")


if __name__ == "__main__":
    main()
