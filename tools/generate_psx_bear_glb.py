"""
Reconstrucción v3 (alta fidelidad visual y UVs sin costuras) del Oso Pardo PSX
a partir de media_1796280723655_7ccddc72.jpg:
- Atlas 128x128 100% libre de bordes blancos/negros (fondo relleno en pelaje base):
  - Pelaje dorsal/lateral/patas extraído ÚNICAMENTE de zonas interiores limpias del lomo
    y costado en la referencia (cero bordes negros recortados).
  - Hocico tan puro muestreado del puente nasal limpio (sin orificios ni líneas negras pegadas).
  - Nariz húmeda oscura, oreja rosada-beige, garras pizarra e interior bucal oscuro.
  - Esquina superior izquierda 8x5 reservada para ojos planos 2D con parpadeo GPU.
- Anatomía grizzly corregida:
  - Hocico más corto, ancho y alto (±0.088m, y=+0.895) con marcado brow stop bajo la frente.
  - Mandíbula (Jaw) embutida al ras dentro del mentón pardo (sin hueco/pico tan al frente).
  - Transición suave de cráneo -> cuello -> joroba dorsal grizzly sin anillo ni corte de UV.
"""

import math
import os
import bpy
import bmesh
import numpy as np
from mathutils import Vector, Euler

REF_IMAGE_PATH = r"C:\Users\Eduardo Contreras\.gemini\antigravity\brain\670b1bf9-0fb1-4f5a-824d-9c81d34530a6/.user_uploaded/media_1796280723655_7ccddc72.jpg"
PROJECT_DIR = r"C:\Users\Eduardo Contreras\Documents\play-sector-x"
OUT_DIR = os.path.join(PROJECT_DIR, "assets", "fauna", "bear")
OUT_PNG = os.path.join(OUT_DIR, "psx_bear_albedo.png")
OUT_GLB = os.path.join(OUT_DIR, "psx_bear.glb")

os.makedirs(OUT_DIR, exist_ok=True)


def extract_bear_atlas_from_ref(ref_path: str, out_png: str) -> str:
    """Construye un atlas 128x128 limpio sin costuras ni bordes blancos/negros."""
    img = bpy.data.images.load(ref_path)
    w, h = img.size
    px = np.array(img.pixels[:], dtype=np.float32).reshape((h, w, 4))[::-1, :, :3]
    # Umbral alto para garantizar cero píxeles de fondo oscuro / antialiasing en muestreos
    mask = px.max(axis=2) > 0.14

    def sample_pure_patch(ya: int, yb: int, xa: int, xb: int, tw: int, th: int, boost: float = 1.0) -> np.ndarray:
        sub = px[ya:yb, xa:xb].copy()
        sub_m = mask[ya:yb, xa:xb]
        valid = sub[sub_m]
        fill_col = np.median(valid, axis=0) if len(valid) > 0 else np.array([0.30, 0.20, 0.14], dtype=np.float32)
        for ch_i in range(3):
            channel = sub[:, :, ch_i]
            channel[~sub_m] = fill_col[ch_i]
        sh, sw, _ = sub.shape
        out_p = np.zeros((th, tw, 3), dtype=np.float32)
        for r in range(th):
            yc = max(0, min(sh - 1, int((r + 0.5) * sh / th)))
            for c in range(tw):
                xc = max(0, min(sw - 1, int((c + 0.5) * sw / tw)))
                out_p[r, c] = sub[yc, xc]
        if boost != 1.0:
            out_p = np.clip(out_p * boost, 0.05, 0.94)
        return out_p

    # 1. Pelaje base real extraído estrictamente del interior del lomo (Top) y costado (Side)
    top_fur  = sample_pure_patch(435, 600, 565, 645, 64, 64, boost=1.18)
    side_fur = sample_pure_patch(75,  195, 695, 905, 64, 64, boost=1.16)
    main_fur = 0.55 * top_fur + 0.45 * side_fur
    fur_mid  = np.median(main_fur, axis=(0, 1)).astype(np.float32)

    size = 128
    # Fondo completo inicializado en fur_mid (JAMAIS en blanco 1.0!) para 0 costuras blancas
    out = np.ones((size, size, 4), dtype=np.float32)
    out[:, :, :3] = fur_mid

    # Panel 1 (col 0..66, row 6..72): Pelaje continuo cuerpo/cráneo/cuello/hombros/grupa
    for r in range(66):
        ry = min(63, r)
        belly_shade = 1.0 - 0.22 * max(0.0, (ry - 44) / 19.0)
        for c in range(66):
            cx = min(63, c)
            col_c = (main_fur[ry, cx] * 0.72 + main_fur[ry, 63 - cx] * 0.28) * belly_shade
            out[6 + r, c, :3] = np.clip(col_c, 0.05, 0.92)

    # Panel 2 (col 0..66, row 72..128): Pelaje patas y vientre (derivado directo de main_fur
    # con sombreado progresivo limpio — cero contornos negros de silueta!)
    for r in range(56):
        yn = r / 55.0
        ry = min(63, r + 6)
        shade = 0.96 - 0.28 * yn
        for c in range(66):
            cx = min(63, c)
            col_c = (main_fur[ry, cx] * 0.72 + main_fur[ry, 63 - cx] * 0.28) * shade
            out[72 + r, c, :3] = np.clip(col_c, 0.04, 0.88)

    # Panel 3 (col 66..128, row 6..62): Hocico tan limpio (muestreado de la mejilla clara tan)
    # y transición radial suave hacia fur_mid en los bordes
    muzzle_tile = sample_pure_patch(114, 134, 514, 536, 48, 48, boost=1.10)
    muzzle_tile = np.concatenate([muzzle_tile, muzzle_tile[:, ::-1, :]], axis=1)[:, :48, :]
    muzzle_med = np.median(muzzle_tile, axis=(0, 1))
    # Mezclamos microvariación sutil de textura para que no se vea plástico
    rng = np.random.default_rng(77)
    for r in range(56):
        for c in range(62):
            dx = (c - 30.5) / 29.0
            dy = (r - 27.5) / 26.0
            d = math.sqrt(dx * dx + dy * dy)
            blend = max(0.0, min(1.0, (1.10 - d) * 1.4))
            sample_c = muzzle_tile[min(47, (r * 48) // 56), min(47, (c * 48) // 62)]
            col = fur_mid * (1.0 - blend) + sample_c * blend
            # Sombreado suave hacia mentón inferior
            if r > 40:
                col *= 1.0 - 0.20 * ((r - 40) / 15.0)
            noise = float(rng.normal(0.0, 0.010))
            out[6 + r, 66 + c, :3] = np.clip(col + noise, 0.04, 0.94)

    # Panel 4 (col 66..96, row 62..94): Nariz húmeda oscura + 2 orificios nasales limpios
    nose_hi  = np.array([0.23, 0.21, 0.21], dtype=np.float32)
    nose_mid = np.array([0.125, 0.115, 0.115], dtype=np.float32)
    nostril  = np.array([0.050, 0.048, 0.048], dtype=np.float32)
    for r in range(32):
        yn = r / 31.0
        for c in range(30):
            col = nose_hi * (1.0 - yn * 0.78) + nose_mid * (yn * 0.78)
            if 13 <= r <= 19 and c in (7, 8, 9, 10, 19, 20, 21, 22):
                col = nostril
            out[62 + r, 66 + c, :3] = col

    # Panel 5 (col 96..128, row 62..94): Oreja interna rosada-beige + aro pardo
    ear_pink = np.array([0.55, 0.37, 0.32], dtype=np.float32)
    ear_rim  = np.array([0.21, 0.14, 0.095], dtype=np.float32)
    for r in range(32):
        for c in range(32):
            d = math.sqrt(((c - 15.5) / 10.5) ** 2 + ((r - 15.5) / 10.5) ** 2)
            out[62 + r, 96 + c, :3] = ear_pink if d < 0.76 else (ear_rim if d < 1.10 else fur_mid)

    # Panel 6 (col 66..96, row 94..128): Garras oscuras pizarra
    claw_dark = np.array([0.11, 0.105, 0.105], dtype=np.float32)
    claw_tip  = np.array([0.22, 0.21, 0.20], dtype=np.float32)
    for r in range(34):
        yn = r / 33.0
        out[94 + r, 66:96, :3] = claw_dark * (1.0 - yn * 0.50) + claw_tip * (yn * 0.50)

    # Panel 7 (col 96..128, row 94..128): Interior oscuro bucal (para roar / eat)
    out[94:128, 96:128, :3] = np.array([0.22, 0.11, 0.10], dtype=np.float32)

    # Esquina superior izquierda 8x5 reservada para los ojos planos 2D + parpadeo GPU:
    # - c=0..3, r=0..4 -> UV (u < 0.032, v < 0.032): negro ojo 2D
    # - c=4..9, r=0..4 -> vec2(0.047, 0.015): pelaje pardo de párpado
    out[0:5, 0:4, :3] = np.array([0.05, 0.045, 0.045], dtype=np.float32)
    out[0:5, 4:10, :3] = fur_mid

    out_img = bpy.data.images.new("psx_bear_albedo", width=size, height=size, alpha=True)
    out_img.pixels = out[::-1].flatten().tolist()
    out_img.filepath_raw = out_png
    out_img.file_format = 'PNG'
    out_img.save()
    print(f"[bear] Atlas 128x128 v3 sin costuras guardado en {out_png}")
    return out_png


def uv_tb(u: float, v_top: float, allow_eye_corner: bool = False) -> tuple[float, float]:
    if allow_eye_corner:
        u_c = max(0.002, min(0.992, u))
        v_c = max(0.002, min(0.992, v_top))
    else:
        u_c = max(0.008, min(0.992, u))
        v_c = max(0.055, min(0.992, v_top))
    return (u_c, 1.0 - v_c)


def uv_rect_lerp(un: float, vn: float, u0: float, u1: float, vt0: float, vt1: float) -> tuple[float, float]:
    u = u0 + max(0.0, min(1.0, un)) * (u1 - u0)
    vt = vt0 + max(0.0, min(1.0, vn)) * (vt1 - vt0)
    return uv_tb(u, vt)


def build_loft(
    add_v, add_face_uv,
    sections: list[tuple],
    n_sides: int,
    angles: list[float],
    uv_fn,
    close_front: tuple = None,
    close_back: tuple = None,
):
    rings = []
    for s_idx, (yp, zc, rxu, rxl, rzt, rzb, pinch_x, weights, mode) in enumerate(sections):
        ring_v = []
        for ai, ang in enumerate(angles):
            ca = math.cos(ang)  # +1 arriba, -1 abajo
            sa = math.sin(ang)  # +derecha, -izquierda
            rx = rxu if ca >= 0.0 else rxl
            rz = rzt if ca >= 0.0 else rzb
            x = sa * rx
            if abs(sa) > 0.25 and abs(ca) < 0.45:
                x += math.copysign(pinch_x * (1.0 - abs(ca)), sa)
            z = zc + ca * rz
            v = add_v((x, yp, z), weights)
            ring_v.append((v, ai, mode))
        rings.append(ring_v)

    for s_idx in range(len(rings) - 1):
        r0 = rings[s_idx]
        r1 = rings[s_idx + 1]
        m0 = r0[0][2]
        m1 = r1[0][2]
        for ai in range(n_sides):
            an = (ai + 1) % n_sides
            add_face_uv([
                (r0[ai][0], uv_fn(s_idx, ai, m0)),
                (r0[an][0], uv_fn(s_idx, an, m0)),
                (r1[an][0], uv_fn(s_idx + 1, an, m1)),
                (r1[ai][0], uv_fn(s_idx + 1, ai, m1)),
            ])

    if close_front is not None:
        co, weights, tip_uv = close_front
        vc = add_v(co, weights)
        m0 = rings[0][0][2]
        for ai in range(n_sides):
            an = (ai + 1) % n_sides
            add_face_uv([(vc, tip_uv), (rings[0][an][0], uv_fn(0, an, m0)), (rings[0][ai][0], uv_fn(0, ai, m0))])

    if close_back is not None:
        co, weights, tip_uv = close_back
        vc = add_v(co, weights)
        li = len(rings) - 1
        ml = rings[li][0][2]
        for ai in range(n_sides):
            an = (ai + 1) % n_sides
            add_face_uv([(vc, tip_uv), (rings[li][ai][0], uv_fn(li, ai, ml)), (rings[li][an][0], uv_fn(li, an, ml))])


def build_bear_mesh(tex_img) -> bpy.types.Object:
    bm = bmesh.new()
    uv_layer = bm.loops.layers.uv.new("UVMap")
    dvert_layer = bm.verts.layers.deform.new()

    mesh_data = bpy.data.meshes.new("PSX_Bear_Mesh")
    mesh_obj = bpy.data.objects.new("PSX_Bear", mesh_data)
    bpy.context.collection.objects.link(mesh_obj)

    bone_names = [
        "Root", "Hips", "Chest", "Neck", "Head", "Jaw",
        "Ear.L", "Ear.R",
        "LegFL", "PawFL", "LegFR", "PawFR",
        "LegBL", "PawBL", "LegBR", "PawBR",
        "Tail",
    ]
    vg_idx = {b: mesh_obj.vertex_groups.new(name=b).index for b in bone_names}

    def add_v(co: tuple[float, float, float], weights: dict[str, float]):
        v = bm.verts.new(Vector(co))
        dw = v[dvert_layer]
        total = sum(weights.values())
        inv = 1.0 / total if total > 1e-6 else 1.0
        for bn, wval in weights.items():
            if wval > 1e-5:
                dw[vg_idx[bn]] = wval * inv
        return v

    def add_face_uv(verts_uvs: list[tuple]):
        verts = [item[0] for item in verts_uvs]
        if len(set(verts)) < 3:
            return None
        try:
            f = bm.faces.new(verts)
        except ValueError:
            return None
        for loop, (_, uv) in zip(f.loops, verts_uvs):
            loop[uv_layer].uv = uv
        return f

    n_sides = 12
    angles = [math.radians(a) for a in range(0, 360, 30)]

    # =========================================================================
    # 1. CUERPO PRINCIPAL + CUELLO + CRÁNEO ANCHO (SIN SALTOS NI ANILLOS DE UV)
    #    Todos los anillos usan el mismo espacio pelaje continuo [0.03..0.48, 0.07..0.52]
    # =========================================================================
    torso_sections = [
        # Frente facial redondeada-cuadrada (+0.76) con mejillas rellenas
        ( 0.760, 0.735, 0.145, 0.165, 0.145, 0.148, 0.006, {"Head": 1.0},                "head"),
        # Cráneo / mejillas esponjosas (+0.62)
        ( 0.620, 0.765, 0.218, 0.248, 0.188, 0.198, 0.012, {"Head": 1.0},                "head"),
        # Nuca / base de orejas (+0.48)
        ( 0.485, 0.770, 0.232, 0.252, 0.198, 0.215, 0.006, {"Head": 0.70, "Neck": 0.30}, "fur"),
        # Cuello musculoso (+0.36)
        ( 0.360, 0.762, 0.242, 0.265, 0.215, 0.245, 0.000, {"Neck": 0.60, "Chest": 0.40},"fur"),
        # Hombros frontales ANCHOS + joroba dorsal grizzly (+0.15, Z top ~ 1.075, ancho ±0.365m)
        ( 0.150, 0.720, 0.335, 0.360, 0.355, 0.365, 0.012, {"Chest": 0.94, "Neck": 0.06},"fur"),
        # Costillas medias (-0.15, ligera cintura)
        (-0.150, 0.695, 0.305, 0.325, 0.338, 0.348, 0.000, {"Chest": 0.45, "Hips": 0.55},"fur"),
        # Cuartos traseros anchos (-0.43, Z top ~ 1.055)
        (-0.430, 0.705, 0.335, 0.360, 0.350, 0.345, 0.010, {"Hips": 0.92, "Chest": 0.08},"fur"),
        # Caderas posteriores (-0.65)
        (-0.650, 0.680, 0.280, 0.305, 0.305, 0.275, 0.000, {"Hips": 1.0},                "fur"),
        # Grupa redondeada suave (-0.78)
        (-0.780, 0.655, 0.185, 0.200, 0.200, 0.185, 0.000, {"Hips": 0.96, "Tail": 0.04},"fur"),
    ]

    def torso_uv(s_idx: int, ai: int, mode: str) -> tuple[float, float]:
        # Mapeo único sin cortes en los 9 anillos:
        # U avanza desde la frente (s=0 -> 0.03) hasta la grupa (s=8 -> 0.48)
        # V baja desde el lomo/frente (ai=0 -> 0.07) hasta el vientre/mentón (ai=6 -> 0.52)
        y_norm = s_idx / 8.0
        v_arc = abs(ai - 6) / 6.0  # 1.0 dorsal -> 0.0 vientre
        return uv_rect_lerp(y_norm, 1.0 - v_arc, 0.03, 0.48, 0.07, 0.52)

    build_loft(
        add_v, add_face_uv, torso_sections, n_sides, angles, torso_uv,
        close_front=((0.0, 0.785, 0.735), {"Head": 1.0}, uv_tb(0.05, 0.25)),
        close_back=((0.0, -0.825, 0.640), {"Hips": 0.95, "Tail": 0.05}, uv_tb(0.46, 0.25)),
    )

    # =========================================================================
    # 2. HOCICO TAN ROBUSTO Y CORTO (y=+0.72..+0.895, integrado al centro facial)
    # =========================================================================
    muzzle_sections = [
        # Punta roma y ancha del hocico (+0.895)
        (0.895, 0.692, 0.074, 0.068, 0.058, 0.045, 0.000, {"Head": 1.0}, "muzzle"),
        (0.845, 0.698, 0.090, 0.086, 0.068, 0.052, 0.000, {"Head": 1.0}, "muzzle"),
        (0.790, 0.706, 0.106, 0.104, 0.078, 0.060, 0.000, {"Head": 1.0}, "muzzle"),
        # Base dentro del cráneo (borde pardo del parche suaviza la transición)
        (0.715, 0.712, 0.125, 0.125, 0.092, 0.072, 0.000, {"Head": 1.0}, "muzzle"),
    ]
    def muzzle_uv(s_idx: int, ai: int, mode: str) -> tuple[float, float]:
        # El centro del parche tan cálido está en [0.58..0.90, 0.12..0.38] y los bordes
        # en s_idx=3 mezclan suavemente hacia pelaje pardo fur_mid alrededor de [0.54..0.94, 0.07..0.44]
        depth_t = s_idx / 3.0  # 0=punta tan clara, 1=raíz facial parda
        ang = angles[ai]
        un = 0.5 + (0.30 + 0.16 * depth_t) * math.sin(ang)
        vn = 0.48 - (0.30 + 0.16 * depth_t) * math.cos(ang)
        return uv_rect_lerp(un, vn, 0.54, 0.94, 0.07, 0.44)

    build_loft(
        add_v, add_face_uv, muzzle_sections, n_sides, angles, muzzle_uv,
        close_front=((0.0, 0.905, 0.692), {"Head": 1.0}, uv_tb(0.75, 0.25)),
        close_back=((0.0, 0.695, 0.708), {"Head": 1.0}, uv_tb(0.55, 0.25)),
    )

    # Nariz húmeda oscura encajada en el extremo superior del hocico (+0.908)
    nose_box = {
        "btl": (-0.044, 0.852, 0.756), "btr": ( 0.044, 0.852, 0.756),
        "bbl": (-0.048, 0.852, 0.714), "bbr": ( 0.048, 0.852, 0.714),
        "ftl": (-0.036, 0.912, 0.746), "ftr": ( 0.036, 0.912, 0.746),
        "fbl": (-0.042, 0.918, 0.704), "fbr": ( 0.042, 0.918, 0.704),
    }
    nv = {k: add_v(co, {"Head": 1.0}) for k, co in nose_box.items()}
    u_nl, u_nr = 0.53, 0.73
    vt_nt, vt_nb = 0.50, 0.71
    for q in [
        [("ftl", u_nl, vt_nt), ("fbl", u_nl, vt_nb), ("fbr", u_nr, vt_nb), ("ftr", u_nr, vt_nt)],
        [("btl", u_nl, vt_nt), ("ftl", u_nl, vt_nt), ("ftr", u_nr, vt_nt), ("btr", u_nr, vt_nt)],
        [("bbl", u_nl, vt_nb), ("bbr", u_nr, vt_nb), ("fbr", u_nr, vt_nb), ("fbl", u_nl, vt_nb)],
        [("btl", u_nl, vt_nt), ("bbl", u_nl, vt_nb), ("fbl", u_nl, vt_nb), ("ftl", u_nl, vt_nt)],
        [("ftr", u_nr, vt_nt), ("fbr", u_nr, vt_nb), ("bbr", u_nr, vt_nb), ("btr", u_nr, vt_nt)],
        [("btr", u_nr, vt_nt), ("bbr", u_nr, vt_nb), ("bbl", u_nl, vt_nb), ("btl", u_nl, vt_nt)],
    ]:
        add_face_uv([(nv[k], uv_tb(u, vt)) for k, u, vt in q])

    # =========================================================================
    # 3. MANDÍBULA INFERIOR EMBUTIDA EN MENTÓN PARDO (Jaw articulada)
    # =========================================================================
    # En reposo queda ligeramente recogida detrás/bajo el labio superior (y=+0.865),
    # con pelaje pardo en mentón/costados y boca oscura en cara superior interna.
    jaw_pts = {
        "b_l": (-0.068, 0.720, 0.654), "b_r": ( 0.068, 0.720, 0.654),
        "b_bl": (-0.062, 0.720, 0.608), "b_br": ( 0.062, 0.720, 0.608),
        "f_l": (-0.044, 0.862, 0.658), "f_r": ( 0.044, 0.862, 0.658),
        "f_bl": (-0.038, 0.852, 0.618), "f_br": ( 0.038, 0.852, 0.618),
    }
    jv = {k: add_v(co, {"Jaw": 1.0}) for k, co in jaw_pts.items()}
    uv_mouth_in = uv_tb(0.86, 0.86)  # interior bucal rojo oscuro
    uv_chin_fur = uv_tb(0.20, 0.42)  # pelaje pardo oscuro mentón
    uv_lip_tan  = uv_tb(0.75, 0.36)  # borde labio inferior tan sombreado
    for q in [
        [("f_l", uv_mouth_in), ("f_r", uv_mouth_in), ("b_r", uv_mouth_in), ("b_l", uv_mouth_in)],
        [("b_bl", uv_chin_fur), ("b_br", uv_chin_fur), ("f_br", uv_chin_fur), ("f_bl", uv_chin_fur)],
        [("f_l", uv_lip_tan), ("f_bl", uv_chin_fur), ("f_br", uv_chin_fur), ("f_r", uv_lip_tan)],
        [("b_l", uv_chin_fur), ("b_bl", uv_chin_fur), ("f_bl", uv_chin_fur), ("f_l", uv_lip_tan)],
        [("f_r", uv_lip_tan), ("f_br", uv_chin_fur), ("b_br", uv_chin_fur), ("b_r", uv_chin_fur)],
        [("b_r", uv_chin_fur), ("b_br", uv_chin_fur), ("b_bl", uv_chin_fur), ("b_l", uv_chin_fur)],
    ]:
        add_face_uv([(jv[k], uv) for k, uv in q])

    # =========================================================================
    # 4. OJOS PLANOS 2D NEGROS CON PARPADEO (ubicados justo sobre esquinas del hocico)
    # =========================================================================
    eye_uvs = [
        uv_tb(0.005, 0.005, allow_eye_corner=True),
        uv_tb(0.025, 0.005, allow_eye_corner=True),
        uv_tb(0.025, 0.025, allow_eye_corner=True),
        uv_tb(0.005, 0.025, allow_eye_corner=True),
    ]
    for side in (-1.0, 1.0):
        # Justo encima del brow stop sobre los costados del puente nasal: (±0.088, 0.772, 0.808)
        center = Vector((side * 0.088, 0.772, 0.808))
        normal = Vector((side * 0.35, 0.89, 0.28)).normalized()
        up_axis = Vector((0.0, 0.0, 1.0))
        fwd_axis = normal.cross(up_axis).normalized()
        if fwd_axis.y < 0.0:
            fwd_axis = -fwd_axis
        true_up = fwd_axis.cross(normal).normalized()
        if true_up.z < 0.0:
            true_up = -true_up
        hw = 0.0145
        hh = 0.0145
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
        add_face_uv(list(zip(ev, eye_uvs)))

    # =========================================================================
    # 5. OREJAS REDONDEADAS Y ESPONJOSAS DE OSO (Ear.L / Ear.R)
    # =========================================================================
    for side in (-1.0, 1.0):
        ebone = "Ear.L" if side < 0 else "Ear.R"
        ew_root = {"Head": 0.45, ebone: 0.55}
        ew_tip = {ebone: 1.0}
        pivot = Vector((side * 0.155, 0.575, 0.880))
        rot = Euler((math.radians(-6.0), math.radians(side * 24.0), math.radians(side * -18.0)), 'XYZ').to_matrix()

        outline_local = [
            Vector((0.0,           0.0, -0.018)),
            Vector((side * 0.048,  0.004, -0.004)),
            Vector((side * 0.072,  0.002,  0.036)),
            Vector((side * 0.062, -0.002,  0.086)),
            Vector((side * 0.014, -0.004,  0.104)),
            Vector((side * -0.034,-0.002,  0.080)),
            Vector((side * -0.042, 0.000,  0.025)),
        ]
        front_ring, back_ring = [], []
        thick = 0.052
        for i, lp in enumerate(outline_local):
            w_d = ew_root if i in (0, 6) else ew_tip
            p_f = pivot + rot @ (lp + Vector((0.0,  thick * 0.5, 0.0)))
            p_b = pivot + rot @ (lp + Vector((0.0, -thick * 0.5, 0.0)))
            front_ring.append(add_v((p_f.x, p_f.y, p_f.z), w_d))
            back_ring.append(add_v((p_b.x, p_b.y, p_b.z), w_d))

        fc_pos = pivot + rot @ Vector((side * 0.015,  thick * 0.35, 0.044))
        bc_pos = pivot + rot @ Vector((side * 0.015, -thick * 0.65, 0.044))
        fc_v = add_v((fc_pos.x, fc_pos.y, fc_pos.z), ew_tip)
        bc_v = add_v((bc_pos.x, bc_pos.y, bc_pos.z), ew_tip)

        # Panel 5 oreja [0.76..0.98, 0.49..0.72] (fondo relleno en pelaje pardo, cero blanco!)
        ear_uv_center = uv_tb(0.87, 0.60)
        ear_fur_uv = uv_tb(0.24, 0.24)
        ear_rim_uv = uv_tb(0.87, 0.50)
        ring_uvs = []
        for lp in outline_local:
            un = 0.5 + (lp.x * side) / 0.14
            vn = 1.0 - (lp.z + 0.02) / 0.14
            ring_uvs.append(uv_rect_lerp(un, vn, 0.77, 0.97, 0.50, 0.70))

        n_pts = len(outline_local)
        for i in range(n_pts):
            ni = (i + 1) % n_pts
            if side > 0:
                add_face_uv([(fc_v, ear_uv_center), (front_ring[i], ring_uvs[i]), (front_ring[ni], ring_uvs[ni])])
                add_face_uv([(bc_v, ear_fur_uv), (back_ring[ni], ear_fur_uv), (back_ring[i], ear_fur_uv)])
                add_face_uv([(front_ring[i], ear_rim_uv), (back_ring[i], ear_fur_uv), (back_ring[ni], ear_fur_uv), (front_ring[ni], ear_rim_uv)])
            else:
                add_face_uv([(fc_v, ear_uv_center), (front_ring[ni], ring_uvs[ni]), (front_ring[i], ring_uvs[i])])
                add_face_uv([(bc_v, ear_fur_uv), (back_ring[i], ear_fur_uv), (back_ring[ni], ear_fur_uv)])
                add_face_uv([(front_ring[ni], ear_rim_uv), (back_ring[ni], ear_fur_uv), (back_ring[i], ear_fur_uv), (front_ring[i], ear_rim_uv)])

    # =========================================================================
    # 6. COLA CORTA REDONDEADA TRASERA (Tail)
    # =========================================================================
    tail_sections = [
        (-0.74, 0.710, 0.072, 0.072, 0.078, 0.078, 0.0, {"Hips": 0.45, "Tail": 0.55}, "tail"),
        (-0.80, 0.650, 0.064, 0.064, 0.068, 0.068, 0.0, {"Tail": 1.0}, "tail"),
        (-0.84, 0.580, 0.048, 0.048, 0.052, 0.052, 0.0, {"Tail": 1.0}, "tail"),
    ]
    def tail_uv(s_idx: int, ai: int, mode: str) -> tuple[float, float]:
        return uv_tb(0.22 + 0.04 * (ai % 4), 0.16 + 0.08 * s_idx)

    build_loft(
        add_v, add_face_uv, tail_sections, 8, [math.radians(a) for a in range(0, 360, 45)], tail_uv,
        close_back=((0.0, -0.845, 0.555), {"Tail": 1.0}, uv_tb(0.24, 0.25)),
    )

    # Helper garras oscuras curvas siguiendo el arco delantero ovalado de cada pata
    def add_claws(cx: float, cy_center: float, rx_paw: float, ry_front: float, pbone: str, num_claws: int = 4):
        uv_claw = uv_tb(0.60, 0.80)
        uv_claw_tip = uv_tb(0.64, 0.92)
        angs = np.linspace(-0.46, 0.46, num_claws)
        for ang in angs:
            bx = cx + math.sin(float(ang)) * (rx_paw * 0.82)
            by = cy_center + math.cos(float(ang)) * (ry_front * 0.92)
            dir_x = math.sin(float(ang)) * 0.25
            dir_y = math.cos(float(ang))
            w = 0.011
            c_l  = add_v((bx - w, by - 0.006, 0.0),   {pbone: 1.0})
            c_r  = add_v((bx + w, by - 0.006, 0.0),   {pbone: 1.0})
            c_t  = add_v((bx,     by - 0.006, 0.030), {pbone: 1.0})
            c_tp = add_v((bx + dir_x * 0.052, by + dir_y * 0.052, 0.003), {pbone: 1.0})
            add_face_uv([(c_l, uv_claw), (c_r, uv_claw), (c_tp, uv_claw_tip)])
            add_face_uv([(c_l, uv_claw), (c_tp, uv_claw_tip), (c_t, uv_claw)])
            add_face_uv([(c_r, uv_claw), (c_t, uv_claw), (c_tp, uv_claw_tip)])
            add_face_uv([(c_l, uv_claw), (c_t, uv_claw), (c_r, uv_claw)])

    def build_smooth_limb_with_paw(limb_rings_spec: list[tuple], cx: float, cy_paw: float, rx_paw: float, ry_front_paw: float, pbone: str):
        leg_angles = [math.radians(a) for a in range(0, 360, 45)]
        rings = []
        for pos, rx, ry_fwd, ry_back, w_d in limb_rings_spec:
            ring = []
            for ang in leg_angles:
                ca = math.cos(ang)  # +1 derecha, -1 izquierda
                sa = math.sin(ang)  # +1 adelante (dedos), -1 atrás (talón)
                ry = ry_fwd if sa >= 0.0 else ry_back
                v = add_v((pos.x + ca * rx, pos.y + sa * ry, pos.z), w_d)
                ring.append(v)
            rings.append(ring)

        n_r = len(rings)
        for r_i in range(n_r - 1):
            vt0 = 0.58 + 0.36 * (r_i / float(n_r - 1))
            vt1 = 0.58 + 0.36 * ((r_i + 1) / float(n_r - 1))
            for ai in range(8):
                an = (ai + 1) % 8
                u0 = 0.05 + 0.40 * (abs(ai - 4) / 4.0)
                u1 = 0.05 + 0.40 * (abs(an - 4) / 4.0)
                add_face_uv([
                    (rings[r_i][ai],     uv_tb(u0, vt0)),
                    (rings[r_i][an],     uv_tb(u1, vt0)),
                    (rings[r_i + 1][an], uv_tb(u1, vt1)),
                    (rings[r_i + 1][ai], uv_tb(u0, vt1)),
                ])

        # Suela plana octogonal sobre z = 0.0 (sin esquinas cuadradas!)
        sole_c = add_v((cx, cy_paw + (ry_front_paw - limb_rings_spec[-1][3]) * 0.25, 0.0), {pbone: 1.0})
        uv_sole = uv_tb(0.22, 0.94)
        for ai in range(8):
            an = (ai + 1) % 8
            add_face_uv([(sole_c, uv_sole), (rings[-1][an], uv_sole), (rings[-1][ai], uv_sole)])

        add_claws(cx, cy_paw, rx_paw, ry_front_paw, pbone, 4)

    # =========================================================================
    # 7. PATAS DELANTERAS ORGÁNICAS + PIES OCTOGONALES BISELADOS (LegFL/FR)
    # =========================================================================
    for side in (-1.0, 1.0):
        lbone = "LegFL" if side < 0 else "LegFR"
        pbone = "PawFL" if side < 0 else "PawFR"
        fx = side * 0.235
        front_spec = [
            (Vector((fx * 0.80, 0.22, 0.67)), 0.145, 0.175, 0.175, {"Chest": 0.65, lbone: 0.35}),
            (Vector((fx * 1.02, 0.16, 0.44)), 0.125, 0.140, 0.140, {lbone: 1.0}),
            (Vector((fx * 1.02, 0.19, 0.24)), 0.104, 0.114, 0.114, {lbone: 1.0}),
            (Vector((fx * 1.00, 0.22, 0.11)), 0.092, 0.104, 0.096, {lbone: 0.55, pbone: 0.45}),
            (Vector((fx * 1.00, 0.22, 0.052)), 0.098, 0.155, 0.094, {lbone: 0.15, pbone: 0.85}),
            (Vector((fx * 1.00, 0.22, 0.000)), 0.102, 0.178, 0.088, {pbone: 1.0}),
        ]
        build_smooth_limb_with_paw(front_spec, fx * 1.00, 0.22, 0.102, 0.178, pbone)

    # =========================================================================
    # 8. PATAS TRASERAS ORGÁNICAS + PIES PLANTÍGRADOS BISELADOS (LegBL/BR)
    # =========================================================================
    for side in (-1.0, 1.0):
        lbone = "LegBL" if side < 0 else "LegBR"
        pbone = "PawBL" if side < 0 else "PawBR"
        bx = side * 0.230
        hind_spec = [
            (Vector((bx * 0.82, -0.44, 0.64)), 0.150, 0.195, 0.195, {"Hips": 0.65, lbone: 0.35}),
            (Vector((bx * 1.02, -0.40, 0.40)), 0.132, 0.162, 0.162, {lbone: 1.0}),
            (Vector((bx * 1.02, -0.53, 0.22)), 0.106, 0.122, 0.122, {lbone: 1.0}),
            (Vector((bx * 1.00, -0.54, 0.11)), 0.092, 0.108, 0.096, {lbone: 0.55, pbone: 0.45}),
            (Vector((bx * 1.00, -0.54, 0.052)), 0.096, 0.180, 0.092, {lbone: 0.15, pbone: 0.85}),
            (Vector((bx * 1.00, -0.54, 0.000)), 0.100, 0.202, 0.086, {pbone: 1.0}),
        ]
        build_smooth_limb_with_paw(hind_spec, bx * 1.00, -0.54, 0.100, 0.202, pbone)

    # Cierre del bmesh y triangulación limpia
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bmesh.ops.triangulate(bm, faces=bm.faces[:])
    bm.to_mesh(mesh_data)
    bm.free()

    mat = bpy.data.materials.new(name="PSX_Bear_Mat")
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()
    out_n = nt.nodes.new("ShaderNodeOutputMaterial")
    bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
    bsdf.inputs["Roughness"].default_value = 0.95
    tex_n = nt.nodes.new("ShaderNodeTexImage")
    tex_n.image = tex_img
    tex_n.interpolation = 'Closest'
    nt.links.new(tex_n.outputs["Color"], bsdf.inputs["Base Color"])
    nt.links.new(bsdf.outputs["BSDF"], out_n.inputs["Surface"])
    mesh_data.materials.append(mat)

    mesh_data.update()
    print(f"[bear] Malla PSX v3 generada: {len(mesh_data.vertices)} verts, {len(mesh_data.polygons)} tris")
    return mesh_obj


def build_armature(mesh_obj: bpy.types.Object) -> bpy.types.Object:
    arm_data = bpy.data.armatures.new("PSX_Bear_Armature")
    arm_obj = bpy.data.objects.new("PSX_Bear_Rig", arm_data)
    bpy.context.collection.objects.link(arm_obj)
    bpy.context.view_layer.objects.active = arm_obj
    bpy.ops.object.mode_set(mode='EDIT')

    bones_def = {
        "Root":   ((0.0,  0.00, 0.00), (0.0,  0.20, 0.00), None),
        "Hips":   ((0.0, -0.42, 0.68), (0.0, -0.10, 0.70), "Root"),
        "Chest":  ((0.0, -0.05, 0.70), (0.0,  0.32, 0.75), "Hips"),
        "Neck":   ((0.0,  0.34, 0.75), (0.0,  0.54, 0.77), "Chest"),
        "Head":   ((0.0,  0.54, 0.77), (0.0,  0.88, 0.70), "Neck"),
        "Jaw":    ((0.0,  0.72, 0.63), (0.0,  0.86, 0.64), "Head"),

        "Ear.L":  ((-0.155, 0.575, 0.880), (-0.175, 0.585, 0.980), "Head"),
        "Ear.R":  (( 0.155, 0.575, 0.880), ( 0.175, 0.585, 0.980), "Head"),

        "LegFL":  ((-0.235, 0.22, 0.62), (-0.235, 0.23, 0.10), "Chest"),
        "PawFL":  ((-0.235, 0.23, 0.08), (-0.235, 0.39, 0.02), "LegFL"),
        "LegFR":  (( 0.235, 0.22, 0.62), ( 0.235, 0.23, 0.10), "Chest"),
        "PawFR":  (( 0.235, 0.23, 0.08), ( 0.235, 0.39, 0.02), "LegFR"),

        "LegBL":  ((-0.230, -0.44, 0.62), (-0.230, -0.56, 0.10), "Hips"),
        "PawBL":  ((-0.230, -0.56, 0.08), (-0.230, -0.35, 0.02), "LegBL"),
        "LegBR":  (( 0.230, -0.44, 0.62), ( 0.230, -0.56, 0.10), "Hips"),
        "PawBR":  (( 0.230, -0.56, 0.08), ( 0.230, -0.35, 0.02), "LegBR"),

        "Tail":   ((0.0, -0.74, 0.70), (0.0, -0.84, 0.56), "Hips"),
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
        print(f"[bear] Acción '{name}' creada (frames 0..{frame_end})")

    def anim_idle(arm, end_f):
        frames = list(range(0, end_f, 4)) + [end_f]
        for f in frames:
            t = (f / float(end_f)) * math.tau
            reset_pose(arm)
            set_bone_pose(arm, "Chest", f, rot_deg=(math.sin(t) * 1.8, 0.0, 0.0), loc=(0.0, 0.0, math.sin(t) * 0.012))
            set_bone_pose(arm, "Head", f, rot_deg=(math.sin(t * 2.0) * 3.5, math.sin(t) * 7.5, 0.0))
            set_bone_pose(arm, "Ear.L", f, rot_deg=(math.sin(t * 2.0) * 3.0, 0.0, 0.0))
            set_bone_pose(arm, "Ear.R", f, rot_deg=(math.cos(t * 2.0) * 3.0, 0.0, 0.0))
            set_bone_pose(arm, "Tail", f, rot_deg=(0.0, 0.0, math.sin(t) * 6.0))
    build_action("idle", 32, anim_idle)

    def anim_walk(arm, end_f):
        frames = list(range(0, end_f, 2)) + [end_f]
        for f in frames:
            p = (f / float(end_f)) * math.tau
            sa, sb = math.sin(p), math.sin(p + math.pi)
            bob = abs(math.sin(p)) * 0.025
            reset_pose(arm)
            set_bone_pose(arm, "Hips", f, rot_deg=(math.sin(p * 2.0) * 2.5, math.sin(p) * 4.5, math.sin(p) * 3.5), loc=(0.0, 0.0, bob))
            set_bone_pose(arm, "Chest", f, rot_deg=(-math.sin(p * 2.0) * 2.5, math.cos(p) * 3.0, -math.sin(p) * 4.0))
            set_bone_pose(arm, "Head", f, rot_deg=(math.sin(p * 2.0) * 4.0, -math.sin(p) * 3.0, 0.0))
            set_bone_pose(arm, "LegFL", f, rot_deg=(sa * 26.0, 0.0, 0.0))
            set_bone_pose(arm, "PawFL", f, rot_deg=(-sa * 14.0, 0.0, 0.0))
            set_bone_pose(arm, "LegBR", f, rot_deg=(sa * 24.0, 0.0, 0.0))
            set_bone_pose(arm, "PawBR", f, rot_deg=(-sa * 12.0, 0.0, 0.0))
            set_bone_pose(arm, "LegFR", f, rot_deg=(sb * 26.0, 0.0, 0.0))
            set_bone_pose(arm, "PawFR", f, rot_deg=(-sb * 14.0, 0.0, 0.0))
            set_bone_pose(arm, "LegBL", f, rot_deg=(sb * 24.0, 0.0, 0.0))
            set_bone_pose(arm, "PawBL", f, rot_deg=(-sb * 12.0, 0.0, 0.0))
            set_bone_pose(arm, "Tail", f, rot_deg=(0.0, 0.0, sa * 8.0))
    build_action("walk", 28, anim_walk)

    def anim_run(arm, end_f):
        frames = list(range(0, end_f, 2)) + [end_f]
        for f in frames:
            p = (f / float(end_f)) * math.tau
            gal_a = math.sin(p)
            gal_b = math.sin(p + 0.35)
            lift = max(0.0, math.sin(p)) * 0.070
            reset_pose(arm)
            set_bone_pose(arm, "Hips", f, rot_deg=(math.cos(p) * 12.0, 0.0, 0.0), loc=(0.0, 0.0, lift))
            set_bone_pose(arm, "Chest", f, rot_deg=(-math.cos(p) * 14.0, 0.0, 0.0))
            set_bone_pose(arm, "Head", f, rot_deg=(6.0, 0.0, 0.0))
            set_bone_pose(arm, "Jaw", f, rot_deg=(-12.0, 0.0, 0.0))
            set_bone_pose(arm, "LegFL", f, rot_deg=(gal_a * 42.0, 0.0, 0.0))
            set_bone_pose(arm, "PawFL", f, rot_deg=(-gal_a * 22.0, 0.0, 0.0))
            set_bone_pose(arm, "LegFR", f, rot_deg=(gal_b * 42.0, 0.0, 0.0))
            set_bone_pose(arm, "PawFR", f, rot_deg=(-gal_b * 22.0, 0.0, 0.0))
            set_bone_pose(arm, "LegBL", f, rot_deg=(-gal_a * 38.0, 0.0, 0.0))
            set_bone_pose(arm, "LegBR", f, rot_deg=(-gal_b * 38.0, 0.0, 0.0))
            set_bone_pose(arm, "Tail", f, rot_deg=(14.0, 0.0, 0.0))
    build_action("run", 16, anim_run)

    def anim_eat(arm, end_f):
        keys = [
            (0,  -14.0, -22.0, -14.0,   0.0),
            (7,  -20.0, -30.0, -20.0, -20.0),
            (13, -15.0, -24.0, -14.0,  -3.0),
            (20, -21.0, -32.0, -22.0, -22.0),
            (27, -16.0, -25.0, -15.0,  -4.0),
            (36, -14.0, -22.0, -14.0,   0.0),
        ]
        for f, chest_p, neck_p, head_p, jaw_p in keys:
            reset_pose(arm)
            set_bone_pose(arm, "Chest", f, rot_deg=(chest_p, 0.0, 0.0))
            set_bone_pose(arm, "Neck", f, rot_deg=(neck_p, 0.0, 0.0))
            set_bone_pose(arm, "Head", f, rot_deg=(head_p, 0.0, 0.0))
            set_bone_pose(arm, "Jaw", f, rot_deg=(jaw_p, 0.0, 0.0))
            set_bone_pose(arm, "Tail", f, rot_deg=(-6.0, 0.0, 0.0))
    build_action("eat", 36, anim_eat)

    def anim_roar(arm, end_f):
        keys = [
            (0,   0.0,  0.0,   0.0,  0.0),
            (5,  10.0, 16.0, -36.0, -12.0),
            (11, 14.0, 20.0, -40.0, -16.0),
            (16,  8.0, 12.0, -24.0, -10.0),
            (22,  0.0,  0.0,   0.0,   0.0),
        ]
        for f, chest_p, head_p, jaw_p, ear_p in keys:
            reset_pose(arm)
            set_bone_pose(arm, "Chest", f, rot_deg=(chest_p, 0.0, 0.0))
            set_bone_pose(arm, "Neck", f, rot_deg=(chest_p * 0.5, 0.0, 0.0))
            set_bone_pose(arm, "Head", f, rot_deg=(head_p, 0.0, 0.0))
            set_bone_pose(arm, "Jaw", f, rot_deg=(jaw_p, 0.0, 0.0))
            set_bone_pose(arm, "Ear.L", f, rot_deg=(ear_p, 0.0, 0.0))
            set_bone_pose(arm, "Ear.R", f, rot_deg=(ear_p, 0.0, 0.0))
    build_action("roar", 22, anim_roar)

    def anim_hurt(arm, end_f):
        keys = [
            (0,  0.0,   0.0, 0.0,  0.0),
            (4, 15.0, -28.0, 0.08, 12.0),
            (9,  8.0, -16.0, 0.04,  6.0),
            (14, 0.0,   0.0, 0.0,  0.0),
        ]
        for f, body_p, jaw_p, lift_z, yaw_p in keys:
            reset_pose(arm)
            set_bone_pose(arm, "Hips", f, rot_deg=(body_p, yaw_p, 0.0), loc=(0.0, -0.04 if f == 4 else 0.0, lift_z))
            set_bone_pose(arm, "Head", f, rot_deg=(body_p, -yaw_p, 0.0))
            set_bone_pose(arm, "Jaw", f, rot_deg=(jaw_p, 0.0, 0.0))
            set_bone_pose(arm, "Ear.L", f, rot_deg=(-18.0 if lift_z > 0 else 0.0, 0.0, 0.0))
            set_bone_pose(arm, "Ear.R", f, rot_deg=(-18.0 if lift_z > 0 else 0.0, 0.0, 0.0))
    build_action("hurt", 14, anim_hurt)

    def anim_death(arm, end_f):
        keys = [
            (0,  0.0, 0.00,  0.00, -6.0),
            (6,  34.0, 0.16,  0.05, -22.0),
            (13, 72.0, 0.30, -0.08, -18.0),
            (18, 86.0, 0.36, -0.14, -12.0),
            (24, 86.0, 0.36, -0.14, -12.0),
        ]
        for f, roll_y, z_off, x_off, jaw_p in keys:
            reset_pose(arm)
            set_bone_pose(arm, "Root", f, rot_deg=(0.0, roll_y, 0.0), loc=(x_off, 0.0, z_off))
            set_bone_pose(arm, "Jaw", f, rot_deg=(jaw_p, 0.0, 0.0))
            set_bone_pose(arm, "LegFL", f, rot_deg=(24.0, 0.0, 0.0))
            set_bone_pose(arm, "LegFR", f, rot_deg=(-16.0, 0.0, 0.0))
            set_bone_pose(arm, "LegBL", f, rot_deg=(22.0, 0.0, 0.0))
            set_bone_pose(arm, "LegBR", f, rot_deg=(-20.0, 0.0, 0.0))
    build_action("death", 24, anim_death)


def main():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    extract_bear_atlas_from_ref(REF_IMAGE_PATH, OUT_PNG)
    tex_img = bpy.data.images.load(OUT_PNG)

    mesh_obj = build_bear_mesh(tex_img)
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
    print(f">>> GLB DEL OSO PSX v3 EXPORTADO EN: {OUT_GLB} <<<")


if __name__ == "__main__":
    main()
