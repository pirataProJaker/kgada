"""
Generador procedural del Búho / Lechuza PSX (assets/fauna/owl/psx_owl.glb + psx_owl_albedo.png)
para el Motor de Fauna VAT (FaunaEngine), reconstruido fielmente a partir de las 5 vistas
y el atlas de la referencia.

Características principales (v2 pulida):
- Silueta de lechuza / búho PSX (h ~ 0.38 m, largo ~ 0.50 m): cuerpo erguido oblicuo (~40°),
  cabeza redondeada en domo con disco facial acorazonado blanco-crema enmarcado en café dorado,
  ojos frontales oscuros 2D con parpadeo automático en shader y pico corto ganchudo crema-naranja.
- Pecho crema salpicado de motas marrones, espalda y alas moteadas en ocre/café oscuro con
  puntas afiladas convergiendo sobre la cola clara, muslos cónicos crema integrados sin escalón
  y tarsos angulados con 4 garras planas apoyadas en z = 0.0.
- 9 animaciones en NLA tracks a 24 FPS:
  idle (con giro/ladeo característico de búho), walk, run, eat, hoot, hurt, death, fly y glide.
"""

import math
import os
import bpy
import bmesh
import numpy as np
from mathutils import Vector, Euler

REF_IMAGE_PATH = r"C:\Users\Eduardo Contreras\.gemini\antigravity\brain\cf2404bb-d66d-470f-8758-b9c2201e350a\.user_uploaded\media_1796355985486_b3afd85b.png"
PROJECT_DIR = r"C:\Users\Eduardo Contreras\Documents\play-sector-x"
OUT_DIR = os.path.join(PROJECT_DIR, "assets", "fauna", "owl")
OUT_PNG = os.path.join(OUT_DIR, "psx_owl_albedo.png")
OUT_GLB = os.path.join(OUT_DIR, "psx_owl.glb")

os.makedirs(OUT_DIR, exist_ok=True)


def extract_clean_atlas(ref_path: str, out_png: str) -> str:
    if not os.path.exists(ref_path) and os.path.exists(out_png):
        print(f"[owl] Reutilizando atlas existente en {out_png}")
        return out_png

    img = bpy.data.images.load(ref_path)
    w, h = img.size
    px = np.array(img.pixels[:], dtype=np.float32).reshape((h, w, 4))[::-1]

    # Cuadrado inferior derecho del atlas del búho en la lámina de referencia
    x0, x1 = 741, 1013
    y0, y1 = 342, 654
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

    # Muestrear tono crema del disco facial y sombra suave de cuenca ocular
    face_cream = np.median(out[10:15, 15:18, :3], axis=(0, 1))
    socket_taupe = np.median(out[9:13, 5:7, :3], axis=(0, 1))

    # Limpiar solo el núcleo negro puro de los ojos pintados en el disco facial
    for r in range(7, 15):
        for c in range(5, 28):
            pix = out[r, c, :3]
            if float(pix.mean()) < 0.17:
                out[r, c, :3] = socket_taupe

    # Realce fiel de motas PSX en plumaje de alas, espalda y pecho (manteniendo el disco facial intacto)
    for r in range(2, size):
        for c in range(size):
            if r < 24 and c < 32:
                continue  # Mantener disco facial intacto
            pix = out[r, c, :3]
            lum = float(pix.mean())
            if r >= 48 and 12 <= c <= 26:
                # Pecho crema con motas cafés suaves
                out[r, c, :3] = np.clip(0.71 + (pix - 0.71) * 1.45, 0.08, 0.90)
            elif lum < 0.54 and float(pix[0] - pix[2]) > 0.05:
                # Tono cálido café-dorado natural de lechuza sin saturar naranja en exceso
                toned = np.clip(0.32 + (pix - 0.34) * 1.18, 0.06, 0.72)
                toned[0] *= 0.94
                toned[1] *= 0.95
                out[r, c, :3] = np.clip(toned, 0.05, 0.75)

    # Estampar patrón moteado orgánico estilo PSX (manchas chocolate con halo dorado)
    # en triángulo de alas (r=26..45, c=6..36) y dorso superior derecho (r=4..22, c=44..62)
    def stamp_spot(cr: int, cc: int, dark_rgb, halo_rgb):
        for dr in range(-1, 2):
            for dc in range(-1, 2):
                rr, cc2 = cr + dr, cc + dc
                if 2 <= rr < size - 1 and 1 <= cc2 < size - 1:
                    if dr == 0 and dc == 0:
                        out[rr, cc2, :3] = out[rr, cc2, :3] * 0.15 + dark_rgb * 0.85
                    elif abs(dr) + abs(dc) == 1:
                        out[rr, cc2, :3] = out[rr, cc2, :3] * 0.42 + halo_rgb * 0.58

    dark_spot = np.array([0.14, 0.09, 0.06], dtype=np.float32)
    halo_spot = np.array([0.27, 0.19, 0.13], dtype=np.float32)
    wing_spots = [
        (29, 27), (32, 22), (34, 30), (35, 25), (37, 19), (38, 28),
        (40, 14), (40, 23), (42, 29), (38, 11), (42, 9),  (32, 16), (30, 33),
    ]
    for sr, sc in wing_spots:
        stamp_spot(sr, sc, dark_spot, halo_spot)

    back_spots = [
        (6, 51), (9, 56), (12, 49), (14, 58), (17, 52), (19, 57), (8, 60), (15, 45),
    ]
    for sr, sc in back_spots:
        stamp_spot(sr, sc, dark_spot, halo_spot)

    # Pequeñas motas sutiles en pecho crema (r=50..60, c=15..23)
    chest_speck = np.array([0.42, 0.31, 0.24], dtype=np.float32)
    for sr, sc in [(50, 17), (52, 20), (54, 16), (55, 22), (57, 19), (59, 17), (53, 18)]:
        out[sr, sc, :3] = out[sr, sc, :3] * 0.40 + chest_speck * 0.60

    # Esquina superior izquierda 4x2 reservada para los ojos planos 2D + parpadeo en shader:
    # - c=0..1, r=0..1: negro brillante ojo plano 2D (UV.x < 0.032, UV.y < 0.032)
    # - c=2..3, r=0..1: párpado crema del disco facial (muestreado en vec2(0.047, 0.015))
    out[0:2, 0:2, :3] = np.array([0.025, 0.022, 0.025], dtype=np.float32)
    out[0:2, 2:4, :3] = face_cream

    out_img = bpy.data.images.new("psx_owl_albedo", width=size, height=size, alpha=True)
    out_img.pixels = out[::-1].flatten().tolist()
    out_img.filepath_raw = out_png
    out_img.file_format = 'PNG'
    out_img.save()
    print(f"[owl] Atlas 64x64 guardado en {out_png} (face_cream={face_cream.round(3).tolist()})")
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


def build_owl_mesh(tex_img) -> bpy.types.Object:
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

    # Regiones UV limpias del atlas 64x64 de la lechuza / búho
    REG_CROWN      = (0.76, 0.96, 0.05, 0.34)   # Corona y nuca café-dorado moteado
    REG_BACK_MOTT  = (0.18, 0.48, 0.48, 0.68)   # Manto dorsal ricamente moteado (café + dorado)
    REG_TAWNY_SIDE = (0.51, 0.63, 0.06, 0.21)   # Flancos altos ocre-dorado puro (sin mancha crema)
    REG_THIGH      = (0.24, 0.34, 0.80, 0.94)   # Muslos emplumados crema puro (sin bordes oscuros)
    REG_TAIL_TIP   = (0.765, 0.812, 0.40, 0.56)   # Cola pálida crema-ante en punta y vientre
    REG_BEAK       = (0.240, 0.275, 0.272, 0.338)  # Pico corto crema-naranja
    REG_LEG        = (0.788, 0.818, 0.78, 0.96) # Tarsos crema-grisáceos limpios
    REG_CLAW       = (0.755, 0.812, 0.90, 0.96) # Dedos pálidos hacia garras oscuras

    # Proyección UV frontal para el disco facial acorazonado (cuadrante sup-izq: u 0.015..0.485, vt 0.040..0.365)
    def face_disc_uv(x_bl: float, z_bl: float) -> tuple[float, float]:
        u = 0.250 + (x_bl / 0.063) * 0.232
        vt = 0.042 + ((0.376 - z_bl) / 0.132) * 0.322
        return uv_tb(u, vt)

    # Proyección UV paramétrica dentro del triángulo del ala pintado en el atlas (u 0.48 -> 0.10)
    def wing_uv(along_t: float, vert_s: float) -> tuple[float, float]:
        t = max(0.0, min(1.0, along_t))
        s = max(0.0, min(1.0, vert_s))
        u = 0.48 - t * 0.37
        vt_top = 0.43 + t * 0.19
        vt_bot = 0.70 - t * 0.02
        vt = vt_top + s * (vt_bot - vt_top)
        return uv_tb(u, vt)

    # ---------------------------------------------------------------------
    # A. CUERPO ERGUIDO + CUELLO CORTO + CABEZA EN DOMO + DISCO FACIAL
    #    Orientación Blender: +Y adelante, -Y atrás, +Z arriba, suelo z = 0.0
    #    Altura H = 0.380 m, Largo L ~ 0.504 m
    # ---------------------------------------------------------------------
    body_stations = [
        # y_bl,   z_top, z_up,  z_mid, z_low, z_bot, w_up,  w_mid, w_low, weights
        (-0.175,  0.196, 0.184, 0.154, 0.124, 0.112, 0.034, 0.052, 0.036, {"Hips": 0.65, "Tail": 0.35}),
        (-0.095,  0.254, 0.236, 0.184, 0.130, 0.112, 0.056, 0.082, 0.058, {"Hips": 0.78, "Spine": 0.22}),
        (-0.015,  0.290, 0.268, 0.204, 0.140, 0.118, 0.060, 0.088, 0.064, {"Spine": 0.60, "Chest": 0.40}),
        ( 0.055,  0.334, 0.314, 0.252, 0.192, 0.168, 0.052, 0.076, 0.056, {"Chest": 0.75, "Neck": 0.25}),
        ( 0.095,  0.378, 0.364, 0.312, 0.258, 0.238, 0.044, 0.064, 0.044, {"Neck": 0.55, "Head": 0.45}),
        ( 0.132,  0.372, 0.358, 0.312, 0.264, 0.246, 0.036, 0.058, 0.040, {"Head": 1.0}),
        ( 0.158,  0.362, 0.352, 0.314, 0.272, 0.254, 0.026, 0.042, 0.028, {"Head": 1.0}),
    ]

    rings = []
    ring_coords = []
    for (y_bl, zt, zu, zm, zl, zb, wu, wm, wl, wts) in body_stations:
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

    # Pecho crema moteado (centro u=0.28, flancos u=0.20..0.36) para mostrar motas cafés en pecho
    belly_u = [0.28, 0.21, 0.20, 0.23, 0.28, 0.33, 0.36, 0.35]
    for r in range(len(rings) - 1):
        r0, r1 = rings[r], rings[r + 1]
        c0, c1 = ring_coords[r], ring_coords[r + 1]
        for k in range(8):
            kn = (k + 1) % 8
            if r == 5:
                # Borde biselado frontal del disco facial acorazonado (Ring 5 -> Ring 6),
                # manteniendo la corona superior (k=7,0) en plumaje café visto desde arriba
                if k in (7, 0):
                    uvs = [
                        uv_rect_lerp(0.30 if k == 7 else 0.55, 0.40, *REG_CROWN),
                        uv_rect_lerp(0.30 if k == 7 else 0.55, 0.15, *REG_CROWN),
                        uv_rect_lerp(0.55 if k == 7 else 0.80, 0.15, *REG_CROWN),
                        uv_rect_lerp(0.55 if k == 7 else 0.80, 0.40, *REG_CROWN),
                    ]
                else:
                    uvs = [
                        face_disc_uv(c0[k][0], c0[k][2]),
                        face_disc_uv(c1[k][0], c1[k][2]),
                        face_disc_uv(c1[kn][0], c1[kn][2]),
                        face_disc_uv(c0[kn][0], c0[kn][2]),
                    ]
            elif r == 4:
                # Corona y nuca redondeada de la cabeza (Ring 4 -> Ring 5)
                if k in (7, 0, 1, 6):
                    un_a = 0.20 + 0.10 * ((k + 1) % 8)
                    un_b = 0.20 + 0.10 * ((kn + 1) % 8)
                    uvs = [
                        uv_rect_lerp(un_a, 0.85, *REG_CROWN),
                        uv_rect_lerp(un_a, 0.15, *REG_CROWN),
                        uv_rect_lerp(un_b, 0.15, *REG_CROWN),
                        uv_rect_lerp(un_b, 0.85, *REG_CROWN),
                    ]
                elif k in (2, 5):
                    uvs = [
                        uv_rect_lerp(0.25, 0.25, *REG_TAWNY_SIDE),
                        uv_rect_lerp(0.25, 0.85, *REG_TAWNY_SIDE),
                        uv_rect_lerp(0.75, 0.85, *REG_TAWNY_SIDE),
                        uv_rect_lerp(0.75, 0.25, *REG_TAWNY_SIDE),
                    ]
                else:
                    # Garganta bajo el mentón -> crema limpia pecho
                    uvs = [
                        uv_rect_lerp(0.25, 0.18, *REG_THIGH),
                        uv_rect_lerp(0.25, 0.05, *REG_THIGH),
                        uv_rect_lerp(0.75, 0.05, *REG_THIGH),
                        uv_rect_lerp(0.75, 0.18, *REG_THIGH),
                    ]
            else:
                # Torso (r = 0..3): dorso moteado arriba/costados altos, pecho/vientre crema moteado abajo
                vt0 = 0.96 - r * 0.055
                vt1 = 0.96 - (r + 1) * 0.055
                if k in (7, 0):
                    un0 = 0.12 + r * 0.24
                    un1 = 0.12 + (r + 1) * 0.24
                    vn_a = 0.14 if k == 7 else 0.50
                    vn_b = 0.50 if k == 7 else 0.86
                    reg_d = REG_CROWN if r == 3 else REG_BACK_MOTT
                    uvs = [
                        uv_rect_lerp(un0, vn_a, *reg_d),
                        uv_rect_lerp(un1, vn_a, *reg_d),
                        uv_rect_lerp(un1, vn_b, *reg_d),
                        uv_rect_lerp(un0, vn_b, *reg_d),
                    ]
                elif k in (1, 6):
                    un0 = 0.85 - r * 0.20
                    un1 = 0.85 - (r + 1) * 0.20
                    uvs = [
                        uv_rect_lerp(un0, 0.20, *REG_TAWNY_SIDE),
                        uv_rect_lerp(un1, 0.20, *REG_TAWNY_SIDE),
                        uv_rect_lerp(un1, 0.85, *REG_TAWNY_SIDE),
                        uv_rect_lerp(un0, 0.85, *REG_TAWNY_SIDE),
                    ]
                else:
                    uvs = [
                        uv_tb(belly_u[k], vt0),
                        uv_tb(belly_u[k], vt1),
                        uv_tb(belly_u[kn], vt1),
                        uv_tb(belly_u[kn], vt0),
                    ]
            add_f([r0[k], r1[k], r1[kn], r0[kn]], uvs, smooth=True)

    # Centro frontal del disco facial acorazonado
    face_center_co = (0.0, 0.168, 0.315)
    face_c = add_v(face_center_co, {"Head": 1.0})
    r_front = rings[-1]
    c_front = ring_coords[-1]
    uv_fc = face_disc_uv(face_center_co[0], face_center_co[2])
    for k in range(8):
        kn = (k + 1) % 8
        add_f(
            [face_c, r_front[kn], r_front[k]],
            [uv_fc, face_disc_uv(c_front[kn][0], c_front[kn][2]), face_disc_uv(c_front[k][0], c_front[k][2])],
            smooth=True,
        )

    # ---------------------------------------------------------------------
    # B. PICO CORTO GANCHUDO + MANDÍBULA INFERIOR (Jaw)
    # ---------------------------------------------------------------------
    bk_uv_top = [
        uv_rect_lerp(0.15, 0.10, *REG_BEAK),
        uv_rect_lerp(0.85, 0.10, *REG_BEAK),
        uv_rect_lerp(0.85, 0.55, *REG_BEAK),
        uv_rect_lerp(0.15, 0.55, *REG_BEAK),
    ]
    bk_uv_tip = [
        uv_rect_lerp(0.15, 0.55, *REG_BEAK),
        uv_rect_lerp(0.85, 0.55, *REG_BEAK),
        uv_rect_lerp(0.50, 0.92, *REG_BEAK),
    ]
    bk0_t = add_v(( 0.000, 0.163, 0.310), {"Head": 1.0})
    bk0_l = add_v((-0.0085, 0.160, 0.294), {"Head": 1.0})
    bk0_b = add_v(( 0.000, 0.159, 0.286), {"Head": 1.0})
    bk0_r = add_v(( 0.0085, 0.160, 0.294), {"Head": 1.0})

    bk1_t = add_v(( 0.000, 0.178, 0.302), {"Head": 1.0})
    bk1_l = add_v((-0.0055, 0.176, 0.290), {"Head": 1.0})
    bk1_b = add_v(( 0.000, 0.174, 0.285), {"Head": 1.0})
    bk1_r = add_v(( 0.0055, 0.176, 0.290), {"Head": 1.0})

    bk_tip = add_v((0.000, 0.183, 0.273), {"Head": 1.0})

    bk_r0 = [bk0_t, bk0_l, bk0_b, bk0_r]
    bk_r1 = [bk1_t, bk1_l, bk1_b, bk1_r]
    for s in range(4):
        sn = (s + 1) % 4
        add_f([bk_r0[s], bk_r1[s], bk_r1[sn], bk_r0[sn]], bk_uv_top, smooth=True)
        add_f([bk_r1[s], bk_tip, bk_r1[sn]], bk_uv_tip, smooth=True)

    # Mandíbula inferior articulada (Jaw) encajada limpiamente bajo el pico
    jw_l   = add_v((-0.0055, 0.161, 0.290), {"Jaw": 1.0})
    jw_r   = add_v(( 0.0055, 0.161, 0.290), {"Jaw": 1.0})
    jw_b   = add_v(( 0.000,  0.160, 0.282), {"Jaw": 1.0})
    jw_tip = add_v(( 0.000,  0.177, 0.279), {"Jaw": 1.0})
    add_f([jw_l, jw_b, jw_tip], bk_uv_tip, smooth=True)
    add_f([jw_b, jw_r, jw_tip], bk_uv_tip, smooth=True)
    add_f([jw_r, jw_l, jw_tip], bk_uv_tip, smooth=False)

    # Ojos frontales-oblicuos planos 2D (esquina 2x2 reservada para parpadeo automático en GPU)
    eye_uvs = [
        uv_tb(0.004, 0.004, allow_eye_corner=True),
        uv_tb(0.026, 0.004, allow_eye_corner=True),
        uv_tb(0.026, 0.026, allow_eye_corner=True),
        uv_tb(0.004, 0.026, allow_eye_corner=True),
    ]
    for sx in (-1.0, 1.0):
        x_in, y_in = sx * 0.0195, 0.1684
        x_out, y_out = sx * 0.0355, 0.1624
        z_top, z_bot = 0.330, 0.312
        v_ti = add_v((x_in,  y_in,  z_top), {"Head": 1.0})
        v_to = add_v((x_out, y_out, z_top), {"Head": 1.0})
        v_bo = add_v((x_out, y_out, z_bot), {"Head": 1.0})
        v_bi = add_v((x_in,  y_in,  z_bot), {"Head": 1.0})
        if sx < 0:
            add_f([v_to, v_ti, v_bi, v_bo], eye_uvs, smooth=False)
        else:
            add_f([v_ti, v_to, v_bo, v_bi], eye_uvs, smooth=False)

    # ---------------------------------------------------------------------
    # C. COLA COMPACTA (dorso moteado -> punta y vientre crema-ante pálido)
    # ---------------------------------------------------------------------
    tail_mid = [
        add_v(( 0.000, -0.246, 0.130), {"Tail": 1.0}),
        add_v((-0.024, -0.246, 0.126), {"Tail": 1.0}),
        add_v((-0.038, -0.244, 0.108), {"Tail": 1.0}),
        add_v((-0.024, -0.242, 0.090), {"Tail": 1.0}),
        add_v(( 0.000, -0.242, 0.086), {"Tail": 1.0}),
        add_v(( 0.024, -0.242, 0.090), {"Tail": 1.0}),
        add_v(( 0.038, -0.244, 0.108), {"Tail": 1.0}),
        add_v(( 0.024, -0.246, 0.126), {"Tail": 1.0}),
    ]
    tail_tip = [
        add_v(( 0.000, -0.312, 0.088), {"Tail": 1.0}),
        add_v((-0.024, -0.308, 0.086), {"Tail": 1.0}),
        add_v((-0.036, -0.302, 0.076), {"Tail": 1.0}),
        add_v((-0.022, -0.305, 0.066), {"Tail": 1.0}),
        add_v(( 0.000, -0.310, 0.064), {"Tail": 1.0}),
        add_v(( 0.022, -0.305, 0.066), {"Tail": 1.0}),
        add_v(( 0.036, -0.302, 0.076), {"Tail": 1.0}),
        add_v(( 0.024, -0.308, 0.086), {"Tail": 1.0}),
    ]
    r0_b = rings[0]
    for k in range(8):
        kn = (k + 1) % 8
        is_dorsal = k in (7, 0)
        is_ventral = k in (3, 4)
        if not is_ventral:
            uv_a = [
                uv_rect_lerp(0.55, 0.18 + 0.08 * k, *REG_BACK_MOTT),
                uv_rect_lerp(0.20, 0.18 + 0.08 * k, *REG_BACK_MOTT),
                uv_rect_lerp(0.20, 0.18 + 0.08 * kn, *REG_BACK_MOTT),
                uv_rect_lerp(0.55, 0.18 + 0.08 * kn, *REG_BACK_MOTT),
            ]
        else:
            uv_a = [
                uv_rect_lerp(0.30, 0.55, *REG_TAIL_TIP),
                uv_rect_lerp(0.30, 0.25, *REG_TAIL_TIP),
                uv_rect_lerp(0.70, 0.25, *REG_TAIL_TIP),
                uv_rect_lerp(0.70, 0.55, *REG_TAIL_TIP),
            ]
        if is_dorsal:
            uv_b = [
                uv_rect_lerp(0.45, 0.72, *REG_TAIL_TIP),
                uv_rect_lerp(0.55, 0.18 + 0.08 * k, *REG_BACK_MOTT),
                uv_rect_lerp(0.55, 0.18 + 0.08 * kn, *REG_BACK_MOTT),
                uv_rect_lerp(0.65, 0.72, *REG_TAIL_TIP),
            ]
        elif k in (1, 6):
            uv_b = [
                uv_rect_lerp(0.35, 0.75, *REG_TAIL_TIP),
                uv_rect_lerp(0.55, 0.18 + 0.08 * k, *REG_BACK_MOTT),
                uv_rect_lerp(0.55, 0.18 + 0.08 * kn, *REG_BACK_MOTT),
                uv_rect_lerp(0.65, 0.75, *REG_TAIL_TIP),
            ]
        else:
            uv_b = [
                uv_rect_lerp(0.30, 0.78, *REG_TAIL_TIP),
                uv_rect_lerp(0.30, 0.35, *REG_TAIL_TIP),
                uv_rect_lerp(0.70, 0.35, *REG_TAIL_TIP),
                uv_rect_lerp(0.70, 0.78, *REG_TAIL_TIP),
            ]
        add_f([tail_mid[k], r0_b[k], r0_b[kn], tail_mid[kn]], uv_a, smooth=True)
        add_f([tail_tip[k], tail_mid[k], tail_mid[kn], tail_tip[kn]], uv_b, smooth=True)

    tail_end_c = add_v((0.0, -0.320, 0.072), {"Tail": 1.0})
    for k in range(8):
        kn = (k + 1) % 8
        add_f([tail_end_c, tail_tip[k], tail_tip[kn]], [uv_rect_lerp(0.45, 0.55, *REG_TAIL_TIP)] * 3, smooth=False)

    # ---------------------------------------------------------------------
    # D. ALAS LARGAS PLEGADAS (Wing.L / Wing.R) CON CONTORNO AHUSADO EN VISTA
    #    TRASERA, BORDE INFERIOR DIAGONAL EN PERFIL Y V MOTEADA DORSAL
    # ---------------------------------------------------------------------
    for sx, w_bone in [(-1.0, "Wing.L"), (1.0, "Wing.R")]:
        w_sh = {w_bone: 0.72, "Chest": 0.28}
        w_fl = {w_bone: 1.0}

        # (y_off, x_in, x_out, z_top, z_out_hi, z_out_lo, z_in_lo, along_t, wts)
        w_spec = [
            ( 0.052, 0.044, 0.078, 0.296, 0.264, 0.198, 0.202, 0.00, w_sh), # hombro delantero
            (-0.025, 0.026, 0.096, 0.262, 0.220, 0.134, 0.152, 0.22, w_fl), # ancho máx & borde colgante
            (-0.108, 0.015, 0.088, 0.226, 0.188, 0.114, 0.130, 0.48, w_fl), # cierre V dorsal + colgante frontal
            (-0.188, 0.024, 0.068, 0.172, 0.150, 0.098, 0.112, 0.72, w_fl), # primarias medias
            (-0.242, 0.028, 0.050, 0.136, 0.122, 0.088, 0.102, 0.88, w_fl), # pre-punta convergente
        ]
        w_rings = []
        for (wy, xin, xout, zt, zoh, zol, zil, _at, wts) in w_spec:
            coords = [
                (sx * xin,  wy, zt),
                (sx * xout, wy, zoh),
                (sx * xout, wy, zol),
                (sx * xin,  wy, zil),
            ]
            w_rings.append([add_v(c, wts) for c in coords])

        w_tip = add_v((sx * 0.040, -0.286, 0.084), w_fl)

        s_ring = [0.08, 0.35, 0.72, 0.92]
        for ri in range(len(w_rings) - 1):
            ra, rb = w_rings[ri], w_rings[ri + 1]
            at0 = w_spec[ri][7]
            at1 = w_spec[ri + 1][7]
            for k in range(4):
                kn = (k + 1) % 4
                uvs = [
                    wing_uv(at0, s_ring[k]),
                    wing_uv(at1, s_ring[k]),
                    wing_uv(at1, s_ring[kn]),
                    wing_uv(at0, s_ring[kn]),
                ]
                if sx < 0:
                    add_f([ra[k], rb[k], rb[kn], ra[kn]], uvs, smooth=True)
                else:
                    add_f([ra[kn], rb[kn], rb[k], ra[k]], [uvs[3], uvs[2], uvs[1], uvs[0]], smooth=True)

        uv_cap = [wing_uv(0.0, s_ring[k]) for k in range(4)]
        if sx < 0:
            add_f([w_rings[0][3], w_rings[0][2], w_rings[0][1], w_rings[0][0]],
                  [uv_cap[3], uv_cap[2], uv_cap[1], uv_cap[0]], smooth=True)
        else:
            add_f([w_rings[0][0], w_rings[0][1], w_rings[0][2], w_rings[0][3]], uv_cap, smooth=True)

        uv_tip_pt = wing_uv(1.0, 0.55)
        for k in range(4):
            kn = (k + 1) % 4
            uva = wing_uv(w_spec[-1][7], s_ring[k])
            uvb = wing_uv(w_spec[-1][7], s_ring[kn])
            if sx < 0:
                add_f([w_rings[-1][k], w_tip, w_rings[-1][kn]], [uva, uv_tip_pt, uvb], smooth=True)
            else:
                add_f([w_rings[-1][kn], w_tip, w_rings[-1][k]], [uvb, uv_tip_pt, uva], smooth=True)

    # ---------------------------------------------------------------------
    # E. MUSLOS CÓNICOS EMPLUMADOS INTEGRADOS + TARSOS ANGULADOS + 4 GARRAS
    # ---------------------------------------------------------------------
    for sx, leg_b, foot_b in [(-1.0, "Leg.L", "Foot.L"), (1.0, "Leg.R", "Foot.R")]:
        lx = sx * 0.044
        shank_rings = [
            # z,     y_off, rad,   weights,                       reg,       vt_pair
            (0.150, -0.018, 0.022, {leg_b: 0.50, "Hips": 0.50}, REG_THIGH, (0.80, 0.88)), # anclado dentro del vientre!
            (0.102, -0.036, 0.018, {leg_b: 0.85, "Hips": 0.15}, REG_THIGH, (0.85, 0.94)), # muslo cónico crema
            (0.068, -0.050, 0.012, {leg_b: 0.96, "Hips": 0.04}, REG_LEG,   (0.78, 0.85)), # corvejón atrás
            (0.040, -0.026, 0.010, {leg_b: 0.85, foot_b: 0.15}, REG_LEG,   (0.85, 0.91)), # tarso inclinado adelante
            (0.013, -0.004, 0.0095,{foot_b: 0.80, leg_b: 0.20}, REG_LEG,   (0.91, 0.96)), # tobillo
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
            u0 = reg[0] + 0.004
            u1 = reg[1] - 0.004
            uv_s = [
                uv_tb(u0, vt0),
                uv_tb(u0, vt1),
                uv_tb(u1, vt1),
                uv_tb(u1, vt0),
            ]
            for s in range(4):
                sn = (s + 1) % 4
                add_f([ra[s], rb[s], rb[sn], ra[sn]], uv_s, smooth=(ri < 2))

        ank_y = -0.004
        toes_spec = [
            (sx *  0.000,  0.058), # dedo central delantero
            (sx * -0.027,  0.045), # dedo interno abierto
            (sx *  0.032,  0.042), # dedo externo abierto
            (sx *  0.006, -0.044), # espolón / garra trasera
        ]
        for dx, dy in toes_spec:
            d_len = math.hypot(dx, dy)
            px_n = (-dy / d_len) * 0.0062
            py_n = ( dx / d_len) * 0.0062
            b0 = add_v((lx - px_n, ank_y - py_n, 0.013), {foot_b: 1.0})
            b1 = add_v((lx + px_n, ank_y + py_n, 0.013), {foot_b: 1.0})
            b2 = add_v((lx + px_n, ank_y + py_n, 0.000), {foot_b: 1.0})
            b3 = add_v((lx - px_n, ank_y - py_n, 0.000), {foot_b: 1.0})
            tip_t = add_v((lx + dx, ank_y + dy, 0.0035), {foot_b: 1.0})
            tip_b = add_v((lx + dx, ank_y + dy, 0.000),  {foot_b: 1.0})

            c_uv_quad = [
                uv_rect_lerp(0.85, 0.15, *REG_CLAW),
                uv_rect_lerp(0.85, 0.85, *REG_CLAW),
                uv_rect_lerp(0.15, 0.90, *REG_CLAW),
                uv_rect_lerp(0.15, 0.20, *REG_CLAW),
            ]
            c_uv_tri = [
                uv_rect_lerp(0.85, 0.15, *REG_CLAW),
                uv_rect_lerp(0.85, 0.85, *REG_CLAW),
                uv_rect_lerp(0.12, 0.80, *REG_CLAW),
            ]
            add_f([b0, b1, tip_t], c_uv_tri, smooth=False)
            add_f([b1, b2, tip_b, tip_t], c_uv_quad, smooth=False)
            add_f([b3, b0, tip_t, tip_b], c_uv_quad, smooth=False)
            add_f([b2, b3, tip_b], c_uv_tri, smooth=False)

    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bmesh.ops.triangulate(bm, faces=bm.faces[:])

    mesh_data = bpy.data.meshes.new("OwlMesh")
    bm.to_mesh(mesh_data)
    bm.free()

    mesh_obj = bpy.data.objects.new("OwlMesh", mesh_data)
    bpy.context.collection.objects.link(mesh_obj)

    for bname in bone_names:
        mesh_obj.vertex_groups.new(name=bname)

    mat = bpy.data.materials.new("OwlPSXMat")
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

    print(f"[owl] Malla PSX v2 creada: {len(mesh_data.vertices)} vértices, {len(mesh_data.polygons)} triángulos")
    return mesh_obj


def build_armature(mesh_obj: bpy.types.Object) -> bpy.types.Object:
    arm_data = bpy.data.armatures.new("OwlArmature")
    arm_obj = bpy.data.objects.new("OwlArmature", arm_data)
    bpy.context.collection.objects.link(arm_obj)
    bpy.context.view_layer.objects.active = arm_obj
    bpy.ops.object.mode_set(mode='EDIT')
    eb = arm_data.edit_bones

    bones_def = {
        "Root":   (Vector((0.0, 0.0, 0.0)),         Vector((0.0, 0.10, 0.0)),          None),
        "Hips":   (Vector((0.0, -0.08, 0.18)),      Vector((0.0, -0.02, 0.20)),        "Root"),
        "Spine":  (Vector((0.0, -0.02, 0.20)),      Vector((0.0, 0.04, 0.24)),         "Hips"),
        "Chest":  (Vector((0.0, 0.04, 0.24)),       Vector((0.0, 0.08, 0.29)),         "Spine"),
        "Neck":   (Vector((0.0, 0.08, 0.29)),       Vector((0.0, 0.115, 0.32)),        "Chest"),
        "Head":   (Vector((0.0, 0.115, 0.32)),      Vector((0.0, 0.165, 0.315)),       "Neck"),
        "Jaw":    (Vector((0.0, 0.158, 0.290)),     Vector((0.0, 0.180, 0.282)),       "Head"),
        "Tail":   (Vector((0.0, -0.17, 0.15)),      Vector((0.0, -0.31, 0.072)),       "Hips"),
        "Wing.L": (Vector((-0.064, 0.035, 0.27)),   Vector((-0.064, -0.18, 0.155)),    "Chest"),
        "Wing.R": (Vector(( 0.064, 0.035, 0.27)),   Vector(( 0.064, -0.18, 0.155)),    "Chest"),
        "Leg.L":  (Vector((-0.044, -0.034, 0.12)),  Vector((-0.044, -0.004, 0.013)),   "Hips"),
        "Foot.L": (Vector((-0.044, -0.004, 0.013)), Vector((-0.044,  0.050, 0.003)),   "Leg.L"),
        "Leg.R":  (Vector(( 0.044, -0.034, 0.12)),  Vector(( 0.044, -0.004, 0.013)),   "Hips"),
        "Foot.R": (Vector(( 0.044, -0.004, 0.013)), Vector(( 0.044,  0.050, 0.003)),   "Leg.R"),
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
        print(f"[owl] Acción '{name}' creada (frames 0..{frame_end})")

    def wing_yxz_to_xyz_deg(rx_deg: float, ry_deg: float, rz_deg: float, prev_eul=None):
        q = Euler((math.radians(rx_deg), math.radians(ry_deg), math.radians(rz_deg)), 'YXZ').to_quaternion()
        eul = q.to_euler('XYZ', prev_eul) if prev_eul is not None else q.to_euler('XYZ')
        return eul, (math.degrees(eul.x), math.degrees(eul.y), math.degrees(eul.z))

    # 1. IDLE: respiración serena + giro y ladeo curioso de cabeza de búho
    def anim_idle(arm, end_f):
        frames = list(range(0, end_f, 4)) + [end_f]
        for f in frames:
            t = (f / float(end_f)) * math.tau
            reset_pose(arm)
            set_bone_pose(arm, "Chest", f, rot_deg=(math.sin(t) * 1.5, 0.0, 0.0), loc=(0.0, 0.0, math.sin(t) * 0.0025))
            set_bone_pose(arm, "Neck", f, rot_deg=(math.sin(t * 2.0) * 1.5, math.sin(t) * 6.0, math.sin(t) * 4.0))
            set_bone_pose(arm, "Head", f, rot_deg=(math.sin(t * 2.0) * 3.5, math.sin(t) * 16.0, math.sin(t) * 8.0))
            set_bone_pose(arm, "Tail", f, rot_deg=(math.sin(t * 2.0) * 2.5, 0.0, 0.0))
    build_action("idle", 36, anim_idle)

    # 2. WALK: caminata erguida balanceada con pasos cortos y cabeza estabilizada
    def anim_walk(arm, end_f):
        frames = list(range(0, end_f, 2)) + [end_f]
        for f in frames:
            p = (f / float(end_f)) * math.tau
            sa, sb = math.sin(p), math.sin(p + math.pi)
            bob_z = abs(math.sin(p)) * 0.015
            reset_pose(arm)
            set_bone_pose(arm, "Hips", f, rot_deg=(math.sin(p * 2.0) * 3.5, math.sin(p) * 5.0, math.sin(p) * 4.0), loc=(0.0, 0.0, bob_z))
            set_bone_pose(arm, "Neck", f, rot_deg=(-math.sin(p * 2.0) * 8.0, 0.0, 0.0))
            set_bone_pose(arm, "Head", f, rot_deg=(math.sin(p * 2.0) * 8.0, -math.sin(p) * 4.0, 0.0))
            set_bone_pose(arm, "Tail", f, rot_deg=(math.sin(p * 2.0) * 6.0, 0.0, 0.0))
            set_bone_pose(arm, "Leg.L", f, rot_deg=(sa * 30.0, 0.0, 0.0))
            set_bone_pose(arm, "Foot.L", f, rot_deg=(max(0.0, -math.cos(p)) * 22.0, 0.0, 0.0))
            set_bone_pose(arm, "Leg.R", f, rot_deg=(sb * 30.0, 0.0, 0.0))
            set_bone_pose(arm, "Foot.R", f, rot_deg=(max(0.0, -math.cos(p + math.pi)) * 22.0, 0.0, 0.0))
    build_action("walk", 22, anim_walk)

    # 3. RUN: saltos rápidos de huida con alas desplegándose para equilibrarse
    def anim_run(arm, end_f):
        frames = list(range(0, end_f, 2)) + [end_f]
        prev_el, prev_er = None, None
        for f in frames:
            p = (f / float(end_f)) * math.tau
            flap_rx = math.sin(p * 2.0) * 30.0 + 10.0
            jump_z = max(0.0, math.sin(p * 2.0)) * 0.048
            prev_el, wl_deg = wing_yxz_to_xyz_deg(flap_rx,  96.0, -68.0, prev_el)
            prev_er, wr_deg = wing_yxz_to_xyz_deg(flap_rx, -96.0,  68.0, prev_er)
            reset_pose(arm)
            set_bone_pose(arm, "Hips", f, rot_deg=(-12.0, 0.0, math.sin(p) * 4.0), loc=(0.0, 0.0, jump_z))
            set_bone_pose(arm, "Head", f, rot_deg=(12.0, 0.0, 0.0))
            set_bone_pose(arm, "Jaw", f, rot_deg=(-12.0, 0.0, 0.0))
            set_bone_pose(arm, "Wing.L", f, rot_deg=wl_deg)
            set_bone_pose(arm, "Wing.R", f, rot_deg=wr_deg)
            set_bone_pose(arm, "Tail", f, rot_deg=(16.0, 0.0, 0.0))
            set_bone_pose(arm, "Leg.L", f, rot_deg=(math.sin(p) * 40.0, 0.0, 0.0))
            set_bone_pose(arm, "Leg.R", f, rot_deg=(math.sin(p + math.pi) * 40.0, 0.0, 0.0))
    build_action("run", 16, anim_run)

    # 4. EAT: inclinación profunda para picotear / desgarrar presa en el suelo
    def anim_eat(arm, end_f):
        keys = [
            (0,  -22.0, -26.0, -20.0,   0.0),
            (5,  -42.0, -44.0, -30.0, -22.0),
            (11, -24.0, -26.0, -18.0,   0.0),
            (17, -44.0, -46.0, -32.0, -24.0),
            (23, -22.0, -24.0, -16.0,   0.0),
            (29, -40.0, -42.0, -28.0, -20.0),
            (34, -22.0, -26.0, -20.0,   0.0),
        ]
        for f, chest_p, neck_p, head_p, jaw_p in keys:
            reset_pose(arm)
            set_bone_pose(arm, "Chest", f, rot_deg=(chest_p, 0.0, 0.0))
            set_bone_pose(arm, "Neck", f, rot_deg=(neck_p, 0.0, 0.0))
            set_bone_pose(arm, "Head", f, rot_deg=(head_p, 0.0, 0.0))
            set_bone_pose(arm, "Jaw", f, rot_deg=(jaw_p, 0.0, 0.0))
            set_bone_pose(arm, "Tail", f, rot_deg=(18.0, 0.0, 0.0))
    build_action("eat", 34, anim_eat)

    # 5. HOOT: ulular característico (hincha pecho, estira cabeza arriba/adelante, abre pico)
    def anim_hoot(arm, end_f):
        keys = [
            (0,   0.0,  0.0,   0.0,  0.0,  0.0),
            (5,   8.0, 12.0,  16.0, -32.0, -24.0),
            (11,  4.0,  6.0,   8.0, -12.0, -10.0),
            (16, 10.0, 14.0,  18.0, -34.0, -28.0),
            (24,  0.0,  0.0,   0.0,   0.0,   0.0),
        ]
        for f, chest_p, neck_p, head_p, jaw_p, wing_sp in keys:
            reset_pose(arm)
            set_bone_pose(arm, "Chest", f, rot_deg=(chest_p, 0.0, 0.0))
            set_bone_pose(arm, "Neck", f, rot_deg=(neck_p, 0.0, 0.0))
            set_bone_pose(arm, "Head", f, rot_deg=(head_p, 0.0, 0.0))
            set_bone_pose(arm, "Jaw", f, rot_deg=(jaw_p, 0.0, 0.0))
            set_bone_pose(arm, "Wing.L", f, rot_deg=(14.0 if wing_sp < 0 else 0.0, 0.0, wing_sp))
            set_bone_pose(arm, "Wing.R", f, rot_deg=(14.0 if wing_sp < 0 else 0.0, 0.0, -wing_sp))
            set_bone_pose(arm, "Tail", f, rot_deg=(-12.0 if wing_sp < 0 else 0.0, 0.0, 0.0))
    build_action("hoot", 24, anim_hoot)

    # 6. HURT: sobresalto defensivo abriendo alas
    def anim_hurt(arm, end_f):
        keys = [
            (0,  0.0,   0.0, 0.00,   0.0),
            (3, 18.0, -32.0, 0.075,-54.0),
            (8, 10.0, -16.0, 0.03, -24.0),
            (13, 0.0,   0.0, 0.00,   0.0),
        ]
        for f, body_p, jaw_p, lift_z, wing_sp in keys:
            reset_pose(arm)
            set_bone_pose(arm, "Hips", f, rot_deg=(body_p, 0.0, 0.0), loc=(0.0, -0.02 if f == 3 else 0.0, lift_z))
            set_bone_pose(arm, "Head", f, rot_deg=(body_p, 0.0, 0.0))
            set_bone_pose(arm, "Jaw", f, rot_deg=(jaw_p, 0.0, 0.0))
            set_bone_pose(arm, "Wing.L", f, rot_deg=(26.0 if wing_sp < 0 else 0.0, 0.0, wing_sp))
            set_bone_pose(arm, "Wing.R", f, rot_deg=(26.0 if wing_sp < 0 else 0.0, 0.0, -wing_sp))
    build_action("hurt", 13, anim_hurt)

    # 7. DEATH: caída lateral con alas entreabiertas
    def anim_death(arm, end_f):
        keys = [
            (0,  0.0,  0.00,  0.00,  -6.0, -14.0),
            (6,  36.0, 0.06,  0.02, -20.0, -40.0),
            (12, 74.0, 0.11, -0.04, -12.0, -32.0),
            (18, 86.0, 0.125,-0.07,  -8.0, -24.0),
            (22, 86.0, 0.125,-0.07,  -6.0, -20.0),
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

    # 8. FLY: vuelo silencioso con batida amplia y rítmica de búho
    def anim_fly(arm, end_f):
        frames = list(range(0, end_f, 2)) + [end_f]
        prev_el, prev_er = None, None
        for f in frames:
            p = (f / float(end_f)) * math.tau
            flap_rx = math.sin(p) * 36.0 + 4.0
            spread_rz = 78.0 - math.sin(p) * 5.0
            roll_ry = 104.0 - math.cos(p) * 10.0
            bob_z = -math.sin(p) * 0.020
            pitch_body = -34.0 + math.cos(p) * 3.5
            prev_el, wl_deg = wing_yxz_to_xyz_deg(flap_rx,  roll_ry, -spread_rz, prev_el)
            prev_er, wr_deg = wing_yxz_to_xyz_deg(flap_rx, -roll_ry,  spread_rz, prev_er)
            reset_pose(arm)
            set_bone_pose(arm, "Hips", f, rot_deg=(pitch_body, 0.0, 0.0), loc=(0.0, 0.0, 0.07 + bob_z))
            set_bone_pose(arm, "Chest", f, rot_deg=(-6.0, 0.0, 0.0))
            set_bone_pose(arm, "Neck", f, rot_deg=(20.0, 0.0, 0.0))
            set_bone_pose(arm, "Head", f, rot_deg=(18.0, 0.0, 0.0))
            set_bone_pose(arm, "Wing.L", f, rot_deg=wl_deg)
            set_bone_pose(arm, "Wing.R", f, rot_deg=wr_deg)
            set_bone_pose(arm, "Tail", f, rot_deg=(22.0 - math.sin(p) * 5.0, 0.0, 0.0))
            set_bone_pose(arm, "Leg.L", f, rot_deg=(-66.0, 0.0, 0.0))
            set_bone_pose(arm, "Foot.L", f, rot_deg=(-35.0, 0.0, 0.0))
            set_bone_pose(arm, "Leg.R", f, rot_deg=(-66.0, 0.0, 0.0))
            set_bone_pose(arm, "Foot.R", f, rot_deg=(-35.0, 0.0, 0.0))
    build_action("fly", 18, anim_fly)

    # 9. GLIDE: planeo silencioso con alas anchas en diedro suave y escaneo de cabeza
    def anim_glide(arm, end_f):
        frames = list(range(0, end_f, 4)) + [end_f]
        prev_el, prev_er = None, None
        for f in frames:
            p = (f / float(end_f)) * math.tau
            sway_roll = math.sin(p) * 4.0
            dihedral_rx = 12.0 + math.sin(p * 2.0) * 2.0
            float_z = math.sin(p) * 0.010
            prev_el, wl_deg = wing_yxz_to_xyz_deg(dihedral_rx,  104.0, -78.0, prev_el)
            prev_er, wr_deg = wing_yxz_to_xyz_deg(dihedral_rx, -104.0,  78.0, prev_er)
            reset_pose(arm)
            set_bone_pose(arm, "Hips", f, rot_deg=(-32.0 + math.cos(p) * 2.0, sway_roll, 0.0), loc=(0.0, 0.0, 0.07 + float_z))
            set_bone_pose(arm, "Chest", f, rot_deg=(-6.0, 0.0, 0.0))
            set_bone_pose(arm, "Neck", f, rot_deg=(18.0, math.sin(p) * 6.0, 0.0))
            set_bone_pose(arm, "Head", f, rot_deg=(18.0, math.sin(p) * 14.0, 0.0))
            set_bone_pose(arm, "Wing.L", f, rot_deg=wl_deg)
            set_bone_pose(arm, "Wing.R", f, rot_deg=wr_deg)
            set_bone_pose(arm, "Tail", f, rot_deg=(20.0, 0.0, 0.0))
            set_bone_pose(arm, "Leg.L", f, rot_deg=(-68.0, 0.0, 0.0))
            set_bone_pose(arm, "Foot.L", f, rot_deg=(-38.0, 0.0, 0.0))
            set_bone_pose(arm, "Leg.R", f, rot_deg=(-68.0, 0.0, 0.0))
            set_bone_pose(arm, "Foot.R", f, rot_deg=(-38.0, 0.0, 0.0))
    build_action("glide", 32, anim_glide)


def main():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    extract_clean_atlas(REF_IMAGE_PATH, OUT_PNG)
    tex_img = bpy.data.images.load(OUT_PNG)

    mesh_obj = build_owl_mesh(tex_img)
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
    print(f">>> GLB DEL BÚHO PSX EXPORTADO EN: {OUT_GLB} <<<")


if __name__ == "__main__":
    main()
