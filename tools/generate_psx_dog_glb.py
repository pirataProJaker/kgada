"""
Generador fiel v2 del Perro Pastor Alemán PSX (`assets/fauna/dog/psx_dog.glb` + `psx_dog_albedo.png`)
para el Motor de Fauna VAT (`FaunaEngine`):

- Textura PSX auténtica 64x64 extraída directamente del atlas original de la referencia
  (c=732..1011, r=342..647 en media_1796350418549_4cedfec5.jpg), con limpieza limpia de los ojos
  pintados y esquina superior izquierda 4x2 reservada para los ojos planos 2D con parpadeo GPU
  automático en `fauna_vat.gdshader` (abrir y cerrar ojos sin píxeles fijos en la cara).
- Malla continua (manifold) inspirada en la topología de `psx_pig` y `psx_cow`:
  * Las 4 patas nacen extruidas directamente desde hombros y muslos (cero bloques pegados o costuras).
  * Cabeza en cuña con mejillas anchas en rombo (vista superior), frente marcada, hocico
    oscuro con trufa negra, y mandíbula inferior (`Jaw`) articulada e integrada al ras.
  * 2 ojos planos 2D sobre los biseles oculares a 45° (`uv_tb(..., allow_eye_corner=True)`).
  * Orejas anchas triangulares erguidas con cavidad interior rosado-tan y dorso oscuro.
  * Cola articulada de 2 huesos (`Tail_Base` -> `Tail_Tip`) extendida atrás-arriba (~16°).
- 19 huesos + 7 animaciones NLA a 24 FPS: `idle`, `walk`, `run`, `eat`, `bark`, `hurt`, `death`.
"""

import math
import os
import bpy
import bmesh
import numpy as np
from mathutils import Vector, Euler

REF_IMAGE_PATH = r"C:\Users\Eduardo Contreras\.gemini\antigravity\brain\670b1bf9-0fb1-4f5a-824d-9c81d34530a6\.user_uploaded\media_1796350418549_4cedfec5.jpg"
PROJECT_DIR = r"C:\Users\Eduardo Contreras\Documents\play-sector-x"
OUT_DIR = os.path.join(PROJECT_DIR, "assets", "fauna", "dog")
OUT_PNG = os.path.join(OUT_DIR, "psx_dog_albedo.png")
OUT_GLB = os.path.join(OUT_DIR, "psx_dog.glb")

os.makedirs(OUT_DIR, exist_ok=True)


# =============================================================================
# 1. EXTRACCIÓN FIEL DEL ATLAS PIXEL-ART 64x64 DESDE LA REFERENCIA
# =============================================================================
def extract_clean_dog_atlas(ref_path: str, out_png_path: str) -> bpy.types.Image:
    img = bpy.data.images.load(ref_path)
    w, h = img.size
    px = np.array(img.pixels[:], dtype=np.float32).reshape((h, w, 4))[::-1, :, :3]

    # Caja exacta medida del atlas cuadrado inferior derecho (sin bordes negros)
    x0, x1 = 732, 1011
    y0, y1 = 342, 647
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

    # Evitar bordes oscuros residuales en límites extremos del atlas
    out[0, :, :3] = out[1, :, :3]
    out[-1, :, :3] = out[-2, :, :3]
    out[:, 0, :3] = out[:, 1, :3]
    out[:, -1, :3] = out[:, -2, :3]

    # Limpiar los dos ojos pintados en la zona facial superior izquierda (r=11..15, c=4..9 y c=17..22)
    # reemplazándolos suavemente con pelaje tan limpio adyacente de las mismas filas
    for r in range(11, 16):
        fur_l_out = out[r, 3, :3].copy()
        fur_l_in  = out[r, 11, :3].copy()
        for idx_c, c in enumerate(range(4, 10)):
            t = (idx_c + 1) / 7.0
            # Conservar leve grano pixel-art mezclando con la fila limpia superior r=9
            grain = (out[9, c, :3] - np.median(out[9, 4:10, :3], axis=0)) * 0.55
            out[r, c, :3] = np.clip(fur_l_out * (1.0 - t) + fur_l_in * t + grain, 0.05, 0.92)

        fur_r_in  = out[r, 15, :3].copy()
        fur_r_out = out[r, 23, :3].copy()
        for idx_c, c in enumerate(range(17, 23)):
            t = (idx_c + 1) / 7.0
            grain = (out[9, c, :3] - np.median(out[9, 17:23, :3], axis=0)) * 0.55
            out[r, c, :3] = np.clip(fur_r_in * (1.0 - t) + fur_r_out * t + grain, 0.05, 0.92)

    # Reservar esquina superior izquierda 4x2 (u < 0.0625, vt < 0.03125) para parpadeo GPU en fauna_vat.gdshader:
    # - c=0..1, r=0..1 -> UV.x < 0.032 && UV.y < 0.032: negro ojo 2D
    # - c=2..3, r=0..1 -> vec2(0.047, 0.015): pelaje dorado-tan de párpado (muestreado de la mejilla)
    eyelid_fur = np.median(out[10:15, 11:16, :3], axis=(0, 1))
    out[0:2, 0:2, :3] = np.array([0.075, 0.062, 0.058], dtype=np.float32)
    out[0:2, 2:4, :3] = eyelid_fur

    out_img = bpy.data.images.new("psx_dog_albedo", width=size, height=size, alpha=True)
    out_img.pixels = out[::-1].flatten().tolist()
    out_img.filepath_raw = out_png_path
    out_img.file_format = 'PNG'
    out_img.save()
    print(f"[dog] Atlas PSX 64x64 extraído y limpiado en: {out_png_path} (párpado={eyelid_fur.round(3).tolist()})")
    return out_img


# =============================================================================
# 2. UTILIDADES UV (Top-Down [0..1] -> Blender UV, protegiendo esquina parpadeo)
# =============================================================================
def uv_tb(u: float, v_top: float, allow_eye_corner: bool = False) -> tuple[float, float]:
    if allow_eye_corner:
        u_c = max(0.002, min(0.992, u))
        v_c = max(0.002, min(0.992, v_top))
    else:
        u_c = max(0.010, min(0.990, u))
        v_c = max(0.010, min(0.990, v_top))
        # Evitar la esquina superior izquierda 4x2 reservada para los ojos (u < 0.068, vt < 0.038)
        if u_c < 0.068 and v_c < 0.038:
            v_c = 0.038
    return (u_c, 1.0 - v_c)


def uv_rect_lerp(un: float, vn: float, u0: float, u1: float, vt0: float, vt1: float) -> tuple[float, float]:
    u = u0 + max(0.0, min(1.0, un)) * (u1 - u0)
    vt = vt0 + max(0.0, min(1.0, vn)) * (vt1 - vt0)
    return uv_tb(u, vt)


# =============================================================================
# 3. MALLA CONTINUA MANIFOLD FIEL A LA REFERENCIA (TORSO + PATAS EXTRUIDAS + OJOS 2D)
# =============================================================================
def build_dog_mesh(tex_img: bpy.types.Image) -> bpy.types.Object:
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
        for bn, w in weights.items():
            if w > 0.0 and tot > 0.0:
                dv[bone_idx[bn]] = w / tot
        return v

    def add_f(verts: list, uvs: list[tuple[float, float]], smooth: bool = True):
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

    # -------------------------------------------------------------------------
    # A) TORSO CANINO CONTINUO DE 9 VÉRTICES POR SECCIÓN (malla manifold sin costuras)
    #    Orientación Blender: +Y = nariz, -Y = cola, +Z = arriba, pies en z=0.0
    # -------------------------------------------------------------------------
    # Estaciones medidas 1:1 en las vistas Side / Front / Back / Top:
    # (y_bl, z_top, z_up, z_mid, z_side, z_bot, w_up, w_mid, w_out, w_in, u_flank, weights)
    # Nota sobre atlas del cuerpo [u: 0.02..0.72, vt: 0.465..0.775]:
    #   En el atlas, u=0.04 es pecho/cuello delantero tan, u=0.25..0.60 tiene la montura carbón,
    #   u=0.70 es la grupa tan trasera.
    body_stations = [
        # 0: Grupa trasera (-0.345)
        (-0.345, 0.448, 0.422, 0.340, 0.270, 0.252, 0.068, 0.112, 0.095, 0.042, 0.72, {"Hips": 1.0}),
        # 1: Borde trasero muslo / cadera (-0.320, nacimiento posterior patas traseras)
        (-0.320, 0.478, 0.448, 0.352, 0.252, 0.242, 0.092, 0.132, 0.118, 0.054, 0.65, {"Hips": 1.0}),
        # 2: Borde delantero muslo / ingle (-0.175, nacimiento anterior patas traseras)
        (-0.175, 0.486, 0.456, 0.358, 0.268, 0.255, 0.098, 0.142, 0.118, 0.052, 0.48, {"Hips": 0.72, "Spine": 0.28}),
        # 3: Cintura / abdomen recogido (-0.020)
        (-0.020, 0.482, 0.450, 0.355, 0.282, 0.268, 0.092, 0.130, 0.106, 0.048, 0.32, {"Spine": 0.75, "Chest": 0.25}),
        # 4: Borde trasero pata delantera / caja torácica profunda (+0.110)
        ( 0.110, 0.484, 0.452, 0.342, 0.242, 0.224, 0.096, 0.138, 0.120, 0.054, 0.12, {"Chest": 0.88, "Spine": 0.12}),
        # 5: Hombros / pecho frontal ancho (+0.228, nacimiento anterior patas delanteras)
        ( 0.228, 0.488, 0.454, 0.345, 0.248, 0.234, 0.088, 0.128, 0.116, 0.052, 0.04, {"Chest": 0.90, "Neck": 0.10}),
        # 6: Cuello firme erguido hacia la base del cráneo (+0.315)
        ( 0.315, 0.525, 0.492, 0.422, 0.352, 0.336, 0.070, 0.102, 0.082, 0.040, 0.02, {"Neck": 0.65, "Head": 0.35}),
    ]

    rings = []
    for (y_bl, z_top, z_up, z_mid, z_side, z_bot, w_up, w_mid, w_out, w_in, _ut, wts) in body_stations:
        wts_l_low = dict(wts)
        wts_r_low = dict(wts)
        if abs(y_bl - (-0.320)) < 0.01 or abs(y_bl - (-0.175)) < 0.01:
            wts_l_low = {"Hips": 0.55, "LegBL_Upper": 0.45}
            wts_r_low = {"Hips": 0.55, "LegBR_Upper": 0.45}
        elif abs(y_bl - 0.110) < 0.01 or abs(y_bl - 0.228) < 0.01:
            wts_l_low = {"Chest": 0.55, "LegFL_Upper": 0.45}
            wts_r_low = {"Chest": 0.55, "LegFR_Upper": 0.45}

        pts = [
            add_v((0.0,    y_bl, z_top),  wts),       # 0: espina dorsal
            add_v((-w_up,  y_bl, z_up),   wts),       # 1: hombro/lomo L
            add_v((-w_mid, y_bl, z_mid),  wts),       # 2: flanco medio L
            add_v((-w_out, y_bl, z_side), wts_l_low), # 3: borde ext inf L (pared exterior pata!)
            add_v((-w_in,  y_bl, z_bot),  wts_l_low), # 4: borde int panza L (pared interior pata!)
            add_v(( w_in,  y_bl, z_bot),  wts_r_low), # 5: borde int panza R
            add_v(( w_out, y_bl, z_side), wts_r_low), # 6: borde ext inf R
            add_v(( w_mid, y_bl, z_mid),  wts),       # 7: flanco medio R
            add_v(( w_up,  y_bl, z_up),   wts),       # 8: hombro/lomo R
        ]
        rings.append(pts)

    # Región flanco del atlas [u: 0.02..0.72, vt: 0.468..0.768]
    # 0 (lomo carbón) -> vt=0.468, flancos -> 0.53..0.67, vientre tan -> 0.768
    ring_vt = [0.468, 0.520, 0.610, 0.715, 0.768, 0.768, 0.715, 0.610, 0.520]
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
            if k in (4, 5) and r in (0, 5):
                # Pecho/garganta frente y vientre limpio tan (zona tan cálida del atlas [0.78..0.95, 0.28..0.44])
                if r == 5:
                    uvs = [uv_tb(0.84, 0.34), uv_tb(0.90, 0.30), uv_tb(0.94, 0.34), uv_tb(0.84, 0.40)]
                else:
                    uvs = [uv_tb(0.68, 0.74), uv_tb(0.60, 0.75), uv_tb(0.60, 0.76), uv_tb(0.68, 0.76)]
            else:
                uvs = [uv_tb(u0, vta), uv_tb(u1, vta), uv_tb(u1, vtb), uv_tb(u0, vtb)]
            add_f([r0[k], r1[k], r1[kn], r0[kn]], uvs, smooth=True)

    # Cerrar tapa trasera de la grupa (degradado carbón arriba -> tan en muslos como vista BACK!)
    rump_c = add_v((0.0, -0.356, 0.352), {"Hips": 1.0})
    r_back = rings[0]
    def rump_uv(pt: Vector) -> tuple[float, float]:
        # Usar parte derecha del flanco/corona para que el lomo sea oscuro y muslos tan
        un = 0.55 + abs(pt.x) * 1.1
        vn = 0.48 + max(0.0, min(1.0, (0.455 - pt.z) / 0.21)) * 0.28
        return uv_tb(un, vn)

    for k in range(9):
        kn = (k + 1) % 9
        pa, pb = r_back[k].co, r_back[kn].co
        add_f([rump_c, r_back[kn], r_back[k]], [rump_uv(rump_c.co), rump_uv(pb), rump_uv(pa)], smooth=True)

    # -------------------------------------------------------------------------
    # B) 4 PATAS CANINAS EXTRUIDAS CONTINUAMENTE (CERO COSTURAS NI CAJAS SUELTAS)
    # -------------------------------------------------------------------------
    # Región de patas delanteras en atlas [u: 0.03..0.38, vt: 0.805..0.985] (2 patas con rayas de dedos abajo!)
    # Región de pata trasera angulada en atlas [u: 0.77..0.97, vt: 0.52..0.97]
    LEG_UV_SPEC = {
        "FL": (0.040, 0.155, 0.822, 0.985),
        "FR": (0.215, 0.345, 0.822, 0.985),
        "BL": (0.768, 0.875, 0.560, 0.975),
        "BR": (0.875, 0.978, 0.560, 0.975),
    }

    def extrude_dog_leg(leg_key: str, top_quad: list, x_sign: float, levels_y: list):
        u0, u1, vt_top, vt_bot = LEG_UV_SPEC[leg_key]
        # Ancho en X progresivo de arriba hacia el pie en z=0
        x_profiles = [
            (0.114, 0.056), # nivel 0: codo / corvejón
            (0.110, 0.056), # nivel 1: tobillo / metacarpo
            (0.112, 0.054), # nivel 2: empeine superior
            (0.114, 0.052), # nivel 3: planta pie z=0.0
        ]

        rings_leg = [top_quad]
        # El anillo superior conectado al cuerpo empieza suavemente dentro de la parte tan (vt_top - 0.02 o transición limpia)
        vts_leg = [vt_top]
        smooth_flags = []

        for idx_lv, (z_lv, y_back, y_front, wts, vt_frac, sm) in enumerate(levels_y):
            x_out, x_in = x_profiles[idx_lv]
            x_min, x_max = (-x_out, -x_in) if x_sign < 0 else (x_in, x_out)
            ring_pts = [
                add_v((x_min, y_back,  z_lv), wts), # 0: (-x_local, back)
                add_v((x_min, y_front, z_lv), wts), # 1: (-x_local, front)
                add_v((x_max, y_front, z_lv), wts), # 2: (+x_local, front)
                add_v((x_max, y_back,  z_lv), wts), # 3: (+x_local, back)
            ]
            rings_leg.append(ring_pts)
            vts_leg.append(vt_top + vt_frac * (vt_bot - vt_top))
            smooth_flags.append(sm)

        u_steps = [0.10, 0.38, 0.70, 0.94]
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

        # Planta plana del pie en z=0.0 (con sombra cálida tan)
        bot = rings_leg[-1]
        um = 0.5 * (u0 + u1)
        add_f([bot[3], bot[2], bot[1], bot[0]], [uv_tb(um, vt_bot)] * 4, smooth=False)

    r_hb, r_hf = rings[1], rings[2] # Muslos: y_back=-0.320, y_front=-0.175
    r_fb, r_ff = rings[4], rings[5] # Hombros: y_back=+0.110, y_front=+0.228

    # Patas delanteras robustas con pies suavemente adelantados
    for side, l_key, top_q, ub, lb in [
        (-1.0, "FL", [r_fb[3], r_ff[3], r_ff[4], r_fb[4]], "LegFL_Upper", "LegFL_Lower"),
        ( 1.0, "FR", [r_fb[5], r_ff[5], r_ff[6], r_fb[6]], "LegFR_Upper", "LegFR_Lower"),
    ]:
        front_lv = [
            (0.145, 0.118, 0.214, {ub: 0.65, lb: 0.35}, 0.38, True),
            (0.058, 0.124, 0.212, {lb: 1.0},            0.70, True),
            (0.028, 0.128, 0.236, {lb: 1.0},            0.86, False),
            (0.000, 0.132, 0.246, {lb: 1.0},            0.99, False),
        ]
        extrude_dog_leg(l_key, top_q, side, front_lv)

    # Patas traseras con corvejón angulado (exacto al perfil Side de la referencia!)
    for side, l_key, top_q, ub, lb in [
        (-1.0, "BL", [r_hb[3], r_hf[3], r_hf[4], r_hb[4]], "LegBL_Upper", "LegBL_Lower"),
        ( 1.0, "BR", [r_hb[5], r_hf[5], r_hf[6], r_hb[6]], "LegBR_Upper", "LegBR_Lower"),
    ]:
        hind_lv = [
            (0.162, -0.358, -0.245, {ub: 0.65, lb: 0.35}, 0.42, True),
            (0.058, -0.325, -0.242, {lb: 1.0},            0.72, True),
            (0.028, -0.318, -0.218, {lb: 1.0},            0.88, False),
            (0.000, -0.312, -0.208, {lb: 1.0},            0.99, False),
        ]
        extrude_dog_leg(l_key, top_q, side, hind_lv)

    # -------------------------------------------------------------------------
    # C) CABEZA EN CUÑA + MEJILLAS ANCHAS EN ROMBO + HOCICO Y MANDÍBULA AL RAS
    # -------------------------------------------------------------------------
    # Proyección UV facial directa calibrada sobre el cuadrante superior izquierdo LIMPIO:
    #   x in [-0.118 .. +0.118] -> u in [0.025 .. 0.405] (simétrico en u ~ 0.215!)
    #   z in [0.375  ..  0.575] -> vt in [0.045 .. 0.425]
    # Note: el hocico va mapeado a la zona oscura/negra del centro del cuadrante
    #   u=[0.14..0.29], vt=[0.28..0.41], mientras las mejillas usan tan limpio [0.03..0.11] / [0.32..0.40]!
    def front_face_uv(x: float, z: float) -> tuple[float, float]:
        un = (0.122 - x) / 0.244
        u = 0.028 + max(0.0, min(1.0, un)) * (0.402 - 0.028)
        vn = (0.578 - z) / (0.578 - 0.378)
        vt = 0.042 + max(0.0, min(1.0, vn)) * (0.280 - 0.042)
        return uv_tb(u, vt)

    neck_ring = rings[6]

    # Anillo de frente/ojos/mejillas anchas (y = +0.395, forma romboidal vista Top/Front!)
    brow_coords = [
        ( 0.000, 0.392, 0.562), # 0 frente centro
        (-0.068, 0.395, 0.542), # 1 sien L
        (-0.116, 0.395, 0.468), # 2 mejilla / pómulo ancho L
        (-0.082, 0.392, 0.405), # 3 cachete bajo L
        (-0.036, 0.388, 0.378), # 4 garganta/quijada inf L
        ( 0.036, 0.388, 0.378), # 5 garganta/quijada inf R
        ( 0.082, 0.392, 0.405), # 6 cachete bajo R
        ( 0.116, 0.395, 0.468), # 7 mejilla / pómulo ancho R
        ( 0.068, 0.395, 0.542), # 8 sien R
    ]
    brow_ring = [add_v(p, {"Head": 0.90, "Neck": 0.10}) for p in brow_coords]

    # Nuca / cráneo / garganta (neck_ring -> brow_ring) usando el panel Corona/Nuca [0.48..0.72, 0.04..0.42] arriba!
    def skull_back_uv(pt: Vector) -> tuple[float, float]:
        un = (0.12 - pt.x) / 0.24
        u = 0.49 + max(0.0, min(1.0, un)) * 0.22
        vn = max(0.0, min(1.0, (0.57 - pt.z) / 0.22))
        vt = 0.05 + vn * 0.36
        return uv_tb(u, vt)

    for k in range(9):
        kn = (k + 1) % 9
        pa, pb, pc, pd = neck_ring[k].co, brow_ring[k].co, brow_ring[kn].co, neck_ring[kn].co
        if k in (0, 8):
            # Lomo / coronilla oscura únicamente en parte superior
            uvs = [skull_back_uv(pa), skull_back_uv(pb), skull_back_uv(pc), skull_back_uv(pd)]
        elif k in (1, 7):
            # Sienes: transición limpia dorado-tan desde nuca a mejilla
            uvs = [uv_tb(0.84, 0.28), uv_tb(0.88, 0.32), uv_tb(0.84, 0.34), uv_tb(0.80, 0.30)]
        else:
            # Costados de cuello, mejillas y garganta en dorado-tan cálido sin banda oscura
            uvs = [uv_tb(0.84, 0.35), uv_tb(0.89, 0.34), uv_tb(0.93, 0.36), uv_tb(0.87, 0.38)]
        add_f([neck_ring[k], brow_ring[k], brow_ring[kn], neck_ring[kn]], uvs, smooth=True)

    # Anillo base del hocico (y = +0.465, plano biselado donde van los ojos 2D y converge al hocico!)
    snout_base_coords = [
        ( 0.000, 0.464, 0.506), # 0 puente nariz
        (-0.042, 0.465, 0.494), # 1 esquina ojo/puente L
        (-0.054, 0.466, 0.454), # 2 costado hocico L
        (-0.048, 0.466, 0.418), # 3 comisura labio sup L
        (-0.032, 0.460, 0.394), # 4 barbilla base L (Jaw)
        ( 0.032, 0.460, 0.394), # 5 barbilla base R (Jaw)
        ( 0.048, 0.466, 0.418), # 6 comisura labio sup R
        ( 0.054, 0.466, 0.454), # 7 costado hocico R
        ( 0.042, 0.465, 0.494), # 8 esquina ojo/puente R
    ]
    snout_base = []
    for idx_s, p in enumerate(snout_base_coords):
        w = {"Jaw": 0.85, "Head": 0.15} if idx_s in (4, 5) else {"Head": 1.0}
        snout_base.append(add_v(p, w))

    for k in range(9):
        kn = (k + 1) % 9
        pa, pb, pc, pd = brow_ring[k].co, snout_base[k].co, snout_base[kn].co, brow_ring[kn].co
        if k in (2, 3, 4, 5, 6):
            # Cachetes inferiores / mejillas tan limpias
            u_ch = 0.055 if k in (2, 3) else (0.375 if k in (5, 6) else 0.34)
            uvs = [uv_tb(u_ch, 0.24), uv_tb(u_ch, 0.28), uv_tb(u_ch, 0.32), uv_tb(u_ch, 0.26)]
        else:
            # Frente y biseles oculares con textura facial tan auténtica (ojos viejos ya limpiados!)
            uvs = [
                front_face_uv(pa.x, pa.z),
                front_face_uv(pb.x, pb.z),
                front_face_uv(pc.x, pc.z),
                front_face_uv(pd.x, pd.z),
            ]
        add_f([brow_ring[k], snout_base[k], snout_base[kn], brow_ring[kn]], uvs, smooth=True)

    # Hocico afilado dividido en mitad superior (Head) y mandíbula inferior integrada (Jaw)
    # En reposo forma una sola cuña canina sólida (punta y = +0.578, z = 0.416..0.472)
    REG_MOUTH = (0.54, 0.62, 0.10, 0.22)  # interior oscuro boca
    up_tip_coords = [
        ( 0.000, 0.578, 0.470), # 0 puente tip
        (-0.030, 0.576, 0.464), # 1 top L
        (-0.040, 0.578, 0.442), # 2 mid L
        (-0.036, 0.575, 0.422), # 3 lip L
        ( 0.036, 0.575, 0.422), # 4 lip R
        ( 0.040, 0.578, 0.442), # 5 mid R
        ( 0.030, 0.576, 0.464), # 6 top R
    ]
    up_tip = [add_v(p, {"Head": 1.0}) for p in up_tip_coords]
    up_base = [snout_base[0], snout_base[1], snout_base[2], snout_base[3], snout_base[6], snout_base[7], snout_base[8]]

    # Mapeo del tubo del hocico: puente/punta en zona carbón-trufa [0.14..0.28, 0.28..0.41], costados tan sombreados [0.09..0.14]
    def muzzle_side_uv(y_pos: float, s_ring: int) -> tuple[float, float]:
        t = max(0.0, min(1.0, (y_pos - 0.464) / (0.578 - 0.464)))
        # Degradado de tan (base y=0.464) a oscuro (punta y=0.578) igual que la referencia!
        if s_ring in (0, 1, 5, 6):
            # Puente superior oscuro del hocico
            vt = 0.27 + t * 0.12
            u = 0.215 if s_ring == 0 else (0.175 if s_ring < 3 else 0.255)
        else:
            # Costados del hocico: tan sombreado hacia máscara negra en la punta
            vt = 0.30 + t * 0.11
            u = 0.09 + t * 0.06
        return uv_tb(u, vt)

    for s in range(len(up_tip)):
        sn = (s + 1) % len(up_tip)
        if s == 3:
            add_f(
                [up_base[3], up_tip[3], up_tip[4], up_base[4]],
                [uv_rect_lerp(0.2, 0.2, *REG_MOUTH)] * 4,
                smooth=False,
            )
        else:
            pa, pb, pc, pd = up_base[s].co, up_tip[s].co, up_tip[sn].co, up_base[sn].co
            add_f(
                [up_base[s], up_tip[s], up_tip[sn], up_base[sn]],
                [muzzle_side_uv(pa.y, s), muzzle_side_uv(pb.y, s), muzzle_side_uv(pc.y, sn), muzzle_side_uv(pd.y, sn)],
                smooth=True,
            )

    # Tapa frontal plana de la nariz (trufa negra exacta del atlas: u=[0.16..0.27], vt=[0.33..0.40])
    def nose_tip_uv(x: float, z: float) -> tuple[float, float]:
        un = (0.042 - x) / 0.084
        vn = (0.472 - z) / (0.472 - 0.404)
        return uv_rect_lerp(un, vn, 0.165, 0.268, 0.325, 0.402)

    nose_c = add_v((0.0, 0.580, 0.445), {"Head": 1.0})
    for s in range(len(up_tip)):
        sn = (s + 1) % len(up_tip)
        pa, pb = up_tip[s].co, up_tip[sn].co
        add_f(
            [nose_c, up_tip[s], up_tip[sn]],
            [nose_tip_uv(0.0, 0.445), nose_tip_uv(pa.x, pa.z), nose_tip_uv(pb.x, pb.z)],
            smooth=False,
        )

    # Mandíbula inferior integrada (Jaw) al ras bajo el labio superior (cerrada sin rendija!)
    jaw_btl = add_v((-0.044, 0.462, 0.422), {"Jaw": 1.0})
    jaw_btr = add_v(( 0.044, 0.462, 0.422), {"Jaw": 1.0})
    jaw_bbl = snout_base[4]
    jaw_bbr = snout_base[5]
    jaw_ttl = add_v((-0.035, 0.576, 0.423), {"Jaw": 1.0})
    jaw_ttr = add_v(( 0.035, 0.576, 0.423), {"Jaw": 1.0})
    jaw_tbl = add_v((-0.025, 0.562, 0.406), {"Jaw": 1.0})
    jaw_tbr = add_v(( 0.025, 0.562, 0.406), {"Jaw": 1.0})

    add_f([jaw_btl, jaw_btr, jaw_ttr, jaw_ttl], [uv_rect_lerp(0.5, 0.5, *REG_MOUTH)] * 4, smooth=False)
    # Frente de la barbilla: tono marrón-tan oscuro armonizado con el hocico
    add_f(
        [jaw_ttl, jaw_tbl, jaw_tbr, jaw_ttr],
        [uv_tb(0.14, 0.400), uv_tb(0.15, 0.408), uv_tb(0.26, 0.408), uv_tb(0.27, 0.400)],
        smooth=False,
    )
    chin_uv = [uv_tb(0.08, 0.39), uv_tb(0.12, 0.40), uv_tb(0.12, 0.39), uv_tb(0.08, 0.38)]
    add_f([jaw_bbl, jaw_tbl, jaw_ttl, jaw_btl], chin_uv, smooth=True)
    add_f([jaw_btr, jaw_ttr, jaw_tbr, jaw_bbr], chin_uv, smooth=True)
    add_f([jaw_bbr, jaw_tbr, jaw_tbl, jaw_bbl], [uv_tb(0.09, 0.405)] * 4, smooth=True)

    # -------------------------------------------------------------------------
    # D) OJOS PLANOS 2D CUADRADOS CON PARPADEO GPU (POSICIONADOS EXACTOS SOBRE BISEL!)
    # -------------------------------------------------------------------------
    eye_uvs = [
        uv_tb(0.004, 0.004, allow_eye_corner=True),
        uv_tb(0.026, 0.004, allow_eye_corner=True),
        uv_tb(0.026, 0.026, allow_eye_corner=True),
        uv_tb(0.004, 0.026, allow_eye_corner=True),
    ]
    for side in (-1.0, 1.0):
        # Calcular normal y centro exactos del bisel superior-lateral ocular [brow_1, brow_2, snout_2, snout_1]
        i1, i2 = (1, 2) if side < 0 else (7, 8)
        p_a = brow_ring[1 if side < 0 else 8].co
        p_b = brow_ring[2 if side < 0 else 7].co
        p_c = snout_base[2 if side < 0 else 7].co
        p_d = snout_base[1 if side < 0 else 8].co
        face_center = (p_a + p_b + p_c + p_d) * 0.25
        v_u = (p_b - p_a) + (p_c - p_d)
        v_v = (p_d - p_a) + (p_c - p_b)
        raw_n = v_u.cross(v_v).normalized()
        if raw_n.x * side < 0.0:
            raw_n = -raw_n
        # Exacto al ras (+4.6mm) y 2.5cm x 2.5cm: cuadro perfecto sin recortes y sin sobresalir del perfil
        center = face_center.lerp((p_a + p_b) * 0.5, 0.12) + raw_n * 0.0046
        normal = raw_n.lerp(Vector((side * 0.52, 0.78, 0.26)).normalized(), 0.25).normalized()
        up_axis = Vector((0.0, 0.0, 1.0))
        fwd_axis = normal.cross(up_axis).normalized()
        if fwd_axis.y < 0.0:
            fwd_axis = -fwd_axis
        true_up = fwd_axis.cross(normal).normalized()
        if true_up.z < 0.0:
            true_up = -true_up
        hw = 0.0125
        hh = 0.0125
        c_pts = [
            center - fwd_axis * hw + true_up * hh,
            center + fwd_axis * hw + true_up * hh,
            center + fwd_axis * hw - true_up * hh,
            center - fwd_axis * hw - true_up * hh,
        ]
        ev = [add_v((p.x, p.y, p.z), {"Head": 1.0}) for p in c_pts]
        e1 = c_pts[1] - c_pts[0]
        e2 = c_pts[2] - c_pts[0]
        if e1.cross(e2).dot(normal) < 0.0:
            ev = [ev[0], ev[3], ev[2], ev[1]]
        add_f(ev, eye_uvs, smooth=False)

    # -------------------------------------------------------------------------
    # E) OREJAS TRIANGULARES ANCHAS ERGUIDAS (BASE HUNDIDA EN CRÁNEO = 0 HUECO!)
    # -------------------------------------------------------------------------
    for side in (-1.0, 1.0):
        ebone = "Ear.L" if side < 0 else "Ear.R"
        ew_r = {"Head": 0.45, ebone: 0.55}
        ew_t = {ebone: 1.0}

        # Bases firmemente embutidas dentro del cráneo (brow_ring -> neck_ring) para cero ranuras!
        p_in  = (side * 0.032, 0.376, 0.528)
        p_out = (side * 0.098, 0.368, 0.488)
        p_bck = (side * 0.064, 0.320, 0.506)
        p_tip = (side * 0.090, 0.382, 0.642)

        vi = add_v(p_in, ew_r)
        vo = add_v(p_out, ew_r)
        vb = add_v(p_bck, ew_r)
        vt = add_v(p_tip, ew_t)

        # Panel Oreja Interior real en atlas: [c=53..62, r=0..18] -> u=[0.83..0.96], vt=[0.04..0.24]
        uv_in_l = uv_tb(0.84, 0.22)
        uv_in_r = uv_tb(0.95, 0.22)
        uv_in_t = uv_tb(0.895, 0.04)
        # Exterior oscuro de oreja: [c=50..53, r=1..12] -> u=[0.785..0.825], vt=[0.04..0.18]
        uv_ext_1 = uv_tb(0.79, 0.16)
        uv_ext_2 = uv_tb(0.82, 0.16)
        uv_ext_t = uv_tb(0.80, 0.04)

        if side > 0:
            add_f([vi, vo, vt], [uv_in_l, uv_in_r, uv_in_t], smooth=False)
            add_f([vo, vb, vt], [uv_ext_1, uv_ext_2, uv_ext_t], smooth=False)
            add_f([vb, vi, vt], [uv_ext_2, uv_ext_1, uv_ext_t], smooth=False)
            add_f([vi, vb, vo], [uv_ext_1, uv_ext_2, uv_ext_1], smooth=False)
        else:
            add_f([vo, vi, vt], [uv_in_r, uv_in_l, uv_in_t], smooth=False)
            add_f([vb, vo, vt], [uv_ext_2, uv_ext_1, uv_ext_t], smooth=False)
            add_f([vi, vb, vt], [uv_ext_1, uv_ext_2, uv_ext_t], smooth=False)
            add_f([vb, vi, vo], [uv_ext_2, uv_ext_1, uv_ext_2], smooth=False)

    # -------------------------------------------------------------------------
    # F) COLA ARTICULADA DE 2 HUESOS EN LANZA (Tail_Base -> Tail_Tip, ~16° arriba)
    # -------------------------------------------------------------------------
    tail_specs = [
        ((0.0, -0.335, 0.415), 0.032, {"Hips": 0.45, "Tail_Base": 0.55}),
        ((0.0, -0.435, 0.444), 0.036, {"Tail_Base": 0.85, "Tail_Tip": 0.15}),
        ((0.0, -0.525, 0.470), 0.022, {"Tail_Tip": 1.0}),
    ]
    t_rings = []
    for (tx, ty, tz), rad, wts in tail_specs:
        t_rings.append([
            add_v((tx,       ty, tz + rad), wts),
            add_v((tx + rad, ty, tz),       wts),
            add_v((tx,       ty, tz - rad), wts),
            add_v((tx - rad, ty, tz),       wts),
        ])
    tail_tip = add_v((0.0, -0.600, 0.495), {"Tail_Tip": 1.0})

    # Arriba oscuro (u=0.79, vt=0.08..0.20), lados/abajo tan cálido (u=0.90, vt=0.36..0.44)
    tail_u_ring = [uv_tb(0.80, 0.10), uv_tb(0.86, 0.36), uv_tb(0.92, 0.42), uv_tb(0.86, 0.36)]
    for ti in range(len(t_rings) - 1):
        ra, rb = t_rings[ti], t_rings[ti + 1]
        for s in range(4):
            sn = (s + 1) % 4
            add_f([ra[s], rb[s], rb[sn], ra[sn]], [tail_u_ring[s], tail_u_ring[s], tail_u_ring[sn], tail_u_ring[sn]], smooth=False)
    tl = t_rings[-1]
    for s in range(4):
        sn = (s + 1) % 4
        add_f([tl[s], tail_tip, tl[sn]], [tail_u_ring[s], uv_tb(0.88, 0.38), tail_u_ring[sn]], smooth=False)

    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bmesh.ops.triangulate(bm, faces=bm.faces[:])

    mesh_data = bpy.data.meshes.new("PSX_Dog_Mesh")
    bm.to_mesh(mesh_data)
    bm.free()

    mesh_obj = bpy.data.objects.new("PSX_Dog", mesh_data)
    bpy.context.collection.objects.link(mesh_obj)

    for bn in bone_names:
        mesh_obj.vertex_groups.new(name=bn)

    mat = bpy.data.materials.new(name="PSX_Dog_Mat")
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()
    out_n = nt.nodes.new("ShaderNodeOutputMaterial")
    bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
    bsdf.inputs["Roughness"].default_value = 0.94
    tex_n = nt.nodes.new("ShaderNodeTexImage")
    tex_n.image = tex_img
    tex_n.interpolation = 'Closest'
    nt.links.new(tex_n.outputs["Color"], bsdf.inputs["Base Color"])
    nt.links.new(bsdf.outputs["BSDF"], out_n.inputs["Surface"])
    mesh_data.materials.append(mat)
    mesh_data.update()

    print(f"[dog] Malla continua manifold generada: {len(mesh_data.vertices)} verts, {len(mesh_data.polygons)} tris")
    return mesh_obj


# =============================================================================
# 4. ESQUELETO DE 19 HUESOS + 7 ANIMACIONES NLA A 24 FPS
# =============================================================================
def build_armature(mesh_obj: bpy.types.Object) -> bpy.types.Object:
    arm_data = bpy.data.armatures.new("PSX_Dog_Armature")
    arm_obj = bpy.data.objects.new("PSX_Dog_Rig", arm_data)
    bpy.context.collection.objects.link(arm_obj)
    bpy.context.view_layer.objects.active = arm_obj
    bpy.ops.object.mode_set(mode='EDIT')

    bones_def = {
        "Root":        ((0.0,  0.00, 0.00), (0.0,  0.14, 0.00), None),
        "Hips":        ((0.0, -0.25, 0.36), (0.0, -0.06, 0.36), "Root"),
        "Spine":       ((0.0, -0.06, 0.36), (0.0,  0.08, 0.36), "Hips"),
        "Chest":       ((0.0,  0.08, 0.36), (0.0,  0.22, 0.36), "Spine"),
        "Neck":        ((0.0,  0.22, 0.36), (0.0,  0.31, 0.43), "Chest"),
        "Head":        ((0.0,  0.31, 0.43), (0.0,  0.55, 0.44), "Neck"),
        "Jaw":         ((0.0,  0.46, 0.41), (0.0,  0.56, 0.41), "Head"),

        "Ear.L":       ((-0.070, 0.36, 0.54), (-0.092, 0.376, 0.648), "Head"),
        "Ear.R":       (( 0.070, 0.36, 0.54), ( 0.092, 0.376, 0.648), "Head"),

        "Tail_Base":   ((0.0, -0.335, 0.415), (0.0, -0.435, 0.444), "Hips"),
        "Tail_Tip":    ((0.0, -0.435, 0.444), (0.0, -0.600, 0.495), "Tail_Base"),

        "LegFL_Upper": ((-0.086, 0.168, 0.242), (-0.086, 0.166, 0.145), "Chest"),
        "LegFL_Lower": ((-0.086, 0.166, 0.145), (-0.086, 0.185, 0.000), "LegFL_Upper"),
        "LegFR_Upper": (( 0.086, 0.168, 0.242), ( 0.086, 0.166, 0.145), "Chest"),
        "LegFR_Lower": (( 0.086, 0.166, 0.145), ( 0.086, 0.185, 0.000), "LegFR_Upper"),

        "LegBL_Upper": ((-0.086, -0.248, 0.252), (-0.086, -0.300, 0.162), "Hips"),
        "LegBL_Lower": ((-0.086, -0.300, 0.162), (-0.086, -0.265, 0.000), "LegBL_Upper"),
        "LegBR_Upper": (( 0.086, -0.248, 0.252), ( 0.086, -0.300, 0.162), "Hips"),
        "LegBR_Lower": (( 0.086, -0.300, 0.162), ( 0.086, -0.265, 0.000), "LegBR_Upper"),
    }

    eb = arm_data.edit_bones
    for bname, (head, tail, _) in bones_def.items():
        b = eb.new(bname)
        b.head = Vector(head)
        b.tail = Vector(tail)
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
        print(f"[dog] Acción '{name}' creada (frames 0..{frame_end})")

    # 1. IDLE (respiración tranquila, atento con ligero meneo de cola)
    def anim_idle(arm, end_f):
        for f in list(range(0, end_f, 4)) + [end_f]:
            t = (f / float(end_f)) * math.tau
            reset_pose(arm)
            set_bone_pose(arm, "Chest", f, rot_deg=(math.sin(t) * 1.4, 0.0, 0.0), loc=(0.0, 0.0, math.sin(t) * 0.006))
            set_bone_pose(arm, "Head", f, rot_deg=(math.sin(t * 2.0) * 2.5, math.sin(t) * 6.0, 0.0))
            set_bone_pose(arm, "Ear.L", f, rot_deg=(math.sin(t * 2.0) * 3.0, 0.0, 0.0))
            set_bone_pose(arm, "Ear.R", f, rot_deg=(math.cos(t * 2.0) * 3.0, 0.0, 0.0))
            set_bone_pose(arm, "Tail_Base", f, rot_deg=(math.sin(t) * 3.0, 0.0, math.sin(t * 2.0) * 10.0))
            set_bone_pose(arm, "Tail_Tip", f, rot_deg=(0.0, 0.0, math.sin(t * 2.0 - 0.5) * 14.0))
    build_action("idle", 32, anim_idle)

    # 2. WALK (trote natural de perro)
    def anim_walk(arm, end_f):
        for f in list(range(0, end_f, 2)) + [end_f]:
            p = (f / float(end_f)) * math.tau
            sa, sb = math.sin(p), math.sin(p + math.pi)
            bob = abs(math.sin(p)) * 0.015
            reset_pose(arm)
            set_bone_pose(arm, "Hips", f, rot_deg=(math.sin(p * 2.0) * 2.2, math.sin(p) * 3.0, math.sin(p) * 2.5), loc=(0.0, 0.0, bob))
            set_bone_pose(arm, "Chest", f, rot_deg=(-math.sin(p * 2.0) * 2.2, math.cos(p) * 2.5, -math.sin(p) * 2.5))
            set_bone_pose(arm, "Head", f, rot_deg=(math.sin(p * 2.0) * 3.0, -math.sin(p) * 2.0, 0.0))
            set_bone_pose(arm, "LegFL_Upper", f, rot_deg=(sa * 25.0, 0.0, 0.0))
            set_bone_pose(arm, "LegFL_Lower", f, rot_deg=(max(0.0, -sa) * 24.0, 0.0, 0.0))
            set_bone_pose(arm, "LegBR_Upper", f, rot_deg=(sa * 23.0, 0.0, 0.0))
            set_bone_pose(arm, "LegBR_Lower", f, rot_deg=(max(0.0, sa) * 22.0, 0.0, 0.0))
            set_bone_pose(arm, "LegFR_Upper", f, rot_deg=(sb * 25.0, 0.0, 0.0))
            set_bone_pose(arm, "LegFR_Lower", f, rot_deg=(max(0.0, -sb) * 24.0, 0.0, 0.0))
            set_bone_pose(arm, "LegBL_Upper", f, rot_deg=(sb * 23.0, 0.0, 0.0))
            set_bone_pose(arm, "LegBL_Lower", f, rot_deg=(max(0.0, sb) * 22.0, 0.0, 0.0))
            set_bone_pose(arm, "Tail_Base", f, rot_deg=(4.0, 0.0, math.sin(p) * 12.0))
            set_bone_pose(arm, "Tail_Tip", f, rot_deg=(0.0, 0.0, math.sin(p - 0.6) * 14.0))
    build_action("walk", 24, anim_walk)

    # 3. RUN (galope canino)
    def anim_run(arm, end_f):
        for f in list(range(0, end_f, 2)) + [end_f]:
            p = (f / float(end_f)) * math.tau
            sf = math.sin(p)
            sb = math.sin(p + math.pi * 0.85)
            bob = max(0.0, math.sin(p * 2.0)) * 0.036
            reset_pose(arm)
            set_bone_pose(arm, "Hips", f, rot_deg=(math.sin(p) * 10.0, 0.0, 0.0), loc=(0.0, 0.0, bob))
            set_bone_pose(arm, "Chest", f, rot_deg=(-math.sin(p) * 12.0, 0.0, 0.0))
            set_bone_pose(arm, "Neck", f, rot_deg=(math.sin(p) * 6.0, 0.0, 0.0))
            set_bone_pose(arm, "Head", f, rot_deg=(-math.sin(p) * 5.0, 0.0, 0.0))
            set_bone_pose(arm, "Ear.L", f, rot_deg=(-12.0, 0.0, 0.0))
            set_bone_pose(arm, "Ear.R", f, rot_deg=(-12.0, 0.0, 0.0))
            set_bone_pose(arm, "LegFL_Upper", f, rot_deg=(sf * 40.0, 0.0, 0.0))
            set_bone_pose(arm, "LegFL_Lower", f, rot_deg=(max(0.0, -sf) * 32.0, 0.0, 0.0))
            set_bone_pose(arm, "LegFR_Upper", f, rot_deg=(math.sin(p + 0.35) * 40.0, 0.0, 0.0))
            set_bone_pose(arm, "LegFR_Lower", f, rot_deg=(max(0.0, -math.sin(p + 0.35)) * 32.0, 0.0, 0.0))
            set_bone_pose(arm, "LegBL_Upper", f, rot_deg=(sb * 38.0, 0.0, 0.0))
            set_bone_pose(arm, "LegBL_Lower", f, rot_deg=(max(0.0, sb) * 30.0, 0.0, 0.0))
            set_bone_pose(arm, "LegBR_Upper", f, rot_deg=(math.sin(p + math.pi * 0.85 + 0.35) * 38.0, 0.0, 0.0))
            set_bone_pose(arm, "LegBR_Lower", f, rot_deg=(max(0.0, math.sin(p + math.pi * 0.85 + 0.35)) * 30.0, 0.0, 0.0))
            set_bone_pose(arm, "Tail_Base", f, rot_deg=(-math.sin(p) * 10.0, 0.0, 0.0))
    build_action("run", 16, anim_run)

    # 4. EAT (olfatear y mordisquear del suelo)
    def anim_eat(arm, end_f):
        for f in range(0, end_f + 1, 3):
            u = f / float(end_f)
            dip = math.sin(min(1.0, u / 0.25) * math.pi * 0.5) if u < 0.25 else (
                math.sin(max(0.0, (1.0 - u) / 0.25) * math.pi * 0.5) if u > 0.75 else 1.0
            )
            chew = math.sin(u * math.tau * 4.0) * dip
            reset_pose(arm)
            set_bone_pose(arm, "Chest", f, rot_deg=(-12.0 * dip, 0.0, 0.0), loc=(0.0, 0.0, -0.022 * dip))
            set_bone_pose(arm, "Neck", f, rot_deg=(-36.0 * dip, 0.0, 0.0))
            set_bone_pose(arm, "Head", f, rot_deg=(-14.0 * dip + chew * 6.0, chew * 4.0, 0.0))
            set_bone_pose(arm, "Jaw", f, rot_deg=(-abs(chew) * 14.0, 0.0, 0.0))
            set_bone_pose(arm, "Tail_Base", f, rot_deg=(6.0 * dip, 0.0, math.sin(u * math.tau * 3.0) * 14.0))
            set_bone_pose(arm, "Tail_Tip", f, rot_deg=(0.0, 0.0, math.sin(u * math.tau * 3.0 - 0.5) * 16.0))
    build_action("eat", 36, anim_eat)

    # 5. BARK (doble ladrido con apertura de mandíbula y orejas arriba)
    def anim_bark(arm, end_f):
        for f in range(0, end_f + 1, 2):
            u = f / float(end_f)
            b1 = math.exp(-((u - 0.32) / 0.11) ** 2)
            b2 = math.exp(-((u - 0.68) / 0.11) ** 2)
            imp = max(b1, b2)
            reset_pose(arm)
            set_bone_pose(arm, "Chest", f, rot_deg=(7.0 * imp, 0.0, 0.0), loc=(0.0, 0.014 * imp, 0.008 * imp))
            set_bone_pose(arm, "Neck", f, rot_deg=(12.0 * imp, 0.0, 0.0))
            set_bone_pose(arm, "Head", f, rot_deg=(14.0 * imp, 0.0, 0.0))
            set_bone_pose(arm, "Jaw", f, rot_deg=(-22.0 * imp, 0.0, 0.0))
            set_bone_pose(arm, "Ear.L", f, rot_deg=(10.0 * imp, 0.0, 0.0))
            set_bone_pose(arm, "Ear.R", f, rot_deg=(10.0 * imp, 0.0, 0.0))
            set_bone_pose(arm, "Tail_Base", f, rot_deg=(12.0 * imp, 0.0, math.sin(u * math.tau * 3.0) * 12.0))
    build_action("bark", 20, anim_bark)

    # 6. HURT (retroceso con orejas hacia atrás)
    def anim_hurt(arm, end_f):
        for f in range(0, end_f + 1, 2):
            u = f / float(end_f)
            imp = math.sin(u * math.pi)
            reset_pose(arm)
            set_bone_pose(arm, "Hips", f, rot_deg=(-10.0 * imp, 8.0 * imp, 0.0), loc=(0.0, -0.05 * imp, -0.025 * imp))
            set_bone_pose(arm, "Chest", f, rot_deg=(12.0 * imp, -10.0 * imp, 0.0))
            set_bone_pose(arm, "Head", f, rot_deg=(-14.0 * imp, -12.0 * imp, 0.0))
            set_bone_pose(arm, "Jaw", f, rot_deg=(-18.0 * imp, 0.0, 0.0))
            set_bone_pose(arm, "Ear.L", f, rot_deg=(-26.0 * imp, 0.0, 0.0))
            set_bone_pose(arm, "Ear.R", f, rot_deg=(-26.0 * imp, 0.0, 0.0))
            set_bone_pose(arm, "Tail_Base", f, rot_deg=(-24.0 * imp, 0.0, 0.0))
    build_action("hurt", 14, anim_hurt)

    # 7. DEATH (caída lateral al suelo)
    def anim_death(arm, end_f):
        for f in range(0, end_f + 1, 2):
            u = min(1.0, f / float(end_f))
            e = u * u * (3.0 - 2.0 * u)
            reset_pose(arm)
            set_bone_pose(arm, "Root", f, rot_deg=(0.0, 88.0 * e, 0.0), loc=(0.14 * e, 0.0, -0.20 * e))
            set_bone_pose(arm, "Neck", f, rot_deg=(-18.0 * e, 0.0, 0.0))
            set_bone_pose(arm, "Head", f, rot_deg=(-12.0 * e, 0.0, 0.0))
            set_bone_pose(arm, "LegFL_Upper", f, rot_deg=(28.0 * e, 0.0, 12.0 * e))
            set_bone_pose(arm, "LegFR_Upper", f, rot_deg=(-22.0 * e, 0.0, -10.0 * e))
            set_bone_pose(arm, "LegBL_Upper", f, rot_deg=(24.0 * e, 0.0, 10.0 * e))
            set_bone_pose(arm, "LegBR_Upper", f, rot_deg=(-24.0 * e, 0.0, -10.0 * e))
            set_bone_pose(arm, "Tail_Base", f, rot_deg=(-18.0 * e, 0.0, 0.0))
    build_action("death", 24, anim_death)


def main():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.context.scene.render.fps = 24

    tex_img = extract_clean_dog_atlas(REF_IMAGE_PATH, OUT_PNG)
    mesh_obj = build_dog_mesh(tex_img)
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
        export_yup=True,
        export_animations=True,
        export_nla_strips=True,
        export_skins=True,
        export_image_format='AUTO',
    )
    print(f"\n>>> GLB FIEL DEL PERRO PSX EXPORTADO EN: {OUT_GLB} <<<")


if __name__ == "__main__":
    main()
