"""
Generador procedural del modelo PSX Low-Poly de Rata a partir del atlas y las
5 vistas ortogonales/perspectiva de la referencia.

Características principales:
- Silueta fiel a la referencia: lomo arqueado/encorvado, grupa ancha en forma de pera
  (vista trasera), hocico cónico afilado con nariz rosada, 3 bigotes finos por lado
  (prismas triangulares sin culling invertido), grandes orejas redondeadas rosas y
  cola rosada larga y cónica con leve caída en la punta.
- 4 patas agachadas integradas al torso y pies planos rosados extendidos hacia adelante
  apoyados sobre z = 0.0.
- Ojos planos 2D negros sin huesos propios (pesados a Head), con esquina superior izquierda
  4x2 reservada en el atlas para el parpadeo en fauna_vat.gdshader.
- Esqueleto completo (18 huesos) + 7 acciones NLA en 24 FPS:
  idle, walk, run, eat, squeak, hurt, death.
"""

import math
import os
import bpy
import bmesh
import numpy as np
from mathutils import Vector, Euler

REF_IMAGE_PATH = r"C:\Users\Eduardo Contreras\.gemini\antigravity\brain\670b1bf9-0fb1-4f5a-824d-9c81d34530a6/.user_uploaded/media_1796278125858_34d09439.jpg"
PROJECT_DIR = r"C:\Users\Eduardo Contreras\Documents\play-sector-x"
OUT_DIR = os.path.join(PROJECT_DIR, "assets", "fauna", "rat")
OUT_PNG = os.path.join(OUT_DIR, "psx_rat_albedo.png")
OUT_GLB = os.path.join(OUT_DIR, "psx_rat.glb")

os.makedirs(OUT_DIR, exist_ok=True)


def extract_clean_atlas(ref_path: str, out_png: str) -> str:
    img = bpy.data.images.load(ref_path)
    w, h = img.size
    px = np.array(img.pixels[:], dtype=np.float32).reshape((h, w, 4))[::-1]

    # Cuadrado inferior derecho del atlas de la rata
    x0, x1 = 731, 1008
    y0, y1 = 344, 633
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

    # Suavizar bordes exteriores para evitar sangrado negro de JPG
    out[0, :, :3] = out[1, :, :3]
    out[-1, :, :3] = out[-2, :, :3]
    out[:, 0, :3] = out[:, 1, :3]
    out[:, -1, :3] = out[:, -2, :3]

    # Limpiar los dos ojos pintados originales en la zona facial superior izquierda
    # Reemplazar píxeles muy oscuros dentro de r=8..16, c=2..22 por el pelaje adyacente
    fur_sample = np.median(out[10:15, 22:27, :3], axis=(0, 1))
    for r in range(7, 17):
        for c in range(1, 24):
            pix = out[r, c, :3]
            if float(pix.mean()) < 0.24:
                out[r, c, :3] = fur_sample

    # Esquina superior izquierda 4x2 reservada para los ojos planos 2D + parpadeo en shader:
    # - c=0..1: negro ojo plano 2D
    # - c=2..3: pelaje gris-pardo de párpado (muestreado en vec2(0.047, 0.015) por el shader)
    out[0:2, 0:2, :3] = np.array([0.07, 0.06, 0.06], dtype=np.float32)
    out[0:2, 2:4, :3] = fur_sample

    out_img = bpy.data.images.new("psx_rat_albedo", width=size, height=size, alpha=True)
    out_img.pixels = out[::-1].flatten().tolist()
    out_img.filepath_raw = out_png
    out_img.file_format = 'PNG'
    out_img.save()
    print(f"[rat] Atlas 64x64 guardado en {out_png} (fur_eyelid={fur_sample.round(3).tolist()})")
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


def build_rat_mesh(tex_img) -> bpy.types.Object:
    bm = bmesh.new()
    uv_layer = bm.loops.layers.uv.new("UVMap")
    dvert_layer = bm.verts.layers.deform.new()

    mesh_data = bpy.data.meshes.new("PSX_Rat_Mesh")
    mesh_obj = bpy.data.objects.new("PSX_Rat", mesh_data)
    bpy.context.collection.objects.link(mesh_obj)

    bone_names = [
        "Root", "Hips", "Chest", "Neck", "Head", "Jaw",
        "Ear.L", "Ear.R",
        "LegFL", "PawFL", "LegFR", "PawFR",
        "LegBL", "PawBL", "LegBR", "PawBR",
        "Tail_Base", "Tail_Mid", "Tail_Tip",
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

    # =========================================================================
    # 1. CUERPO + CABEZA + HOCICO CONTINUO DE LA RATA
    # -------------------------------------------------------------------------
    # Orientación Blender: +Y adelante (nariz ~ +0.152), -Y atrás (grupa ~ -0.115),
    # +Z arriba (pico lomo encorvado ~ 0.138), patas apoyadas en z = 0.0.
    # Anillos octogonales de 8 vértices (ángulos en sentido horario visto desde +Y)
    # =========================================================================
    angles = [math.radians(a) for a in (0, 45, 90, 135, 180, 225, 270, 315)]

    # (y_pos, z_center, rx_upper, rx_lower, rz_top, rz_bot, side_pull_low, spine_weights, uv_rect_mode)
    sections = [
        # Punta rosada del hocico (solo el extremo frontal es rosado)
        ( 0.154, 0.047, 0.005, 0.005, 0.005, 0.004, 0.000, {"Head": 1.0},                        "nose"),
        ( 0.146, 0.048, 0.010, 0.009, 0.009, 0.007, 0.000, {"Head": 1.0},                        "nose"),
        # Puente nasal / bigotes (pelaje limpio sin rayas rosadas)
        ( 0.130, 0.050, 0.019, 0.018, 0.016, 0.013, 0.001, {"Head": 1.0},                        "head"),
        # Anillo facial (ojos)
        ( 0.104, 0.055, 0.029, 0.029, 0.025, 0.021, 0.002, {"Head": 1.0},                        "head"),
        # Frente / detrás de ojos / nuca
        ( 0.076, 0.061, 0.036, 0.036, 0.033, 0.027, 0.003, {"Head": 0.75, "Neck": 0.25},         "head"),
        # Cuello / base de orejas y hombros anteriores
        ( 0.050, 0.065, 0.040, 0.041, 0.039, 0.034, 0.003, {"Neck": 0.65, "Chest": 0.35},        "fur"),
        # Pecho / hombros
        ( 0.020, 0.068, 0.045, 0.048, 0.050, 0.043, 0.004, {"Chest": 0.90, "Neck": 0.10},        "fur"),
        # Costillas medias (curva dorsal redondeada, sin pico puntiagudo)
        (-0.015, 0.074, 0.050, 0.056, 0.060, 0.050, 0.006, {"Chest": 0.55, "Hips": 0.45},        "fur"),
        # Pico redondeado del lomo encorvado y caderas anchas en forma de pera
        (-0.052, 0.076, 0.048, 0.064, 0.062, 0.054, 0.007, {"Hips": 0.90, "Chest": 0.10},        "fur"),
        # Descenso trasero suave de grupa
        (-0.088, 0.067, 0.038, 0.052, 0.050, 0.042, 0.005, {"Hips": 1.0},                        "fur"),
        # Remate redondeado de grupa antes de la cola
        (-0.112, 0.054, 0.021, 0.027, 0.025, 0.019, 0.002, {"Hips": 0.92, "Tail_Base": 0.08},   "fur"),
    ]

    rings = []
    for idx, (yp, zc, rxu, rxl, rzt, rzb, pull_low, weights, mode) in enumerate(sections):
        ring_verts = []
        for ai, ang in enumerate(angles):
            ca = math.cos(ang)  # top = +1, bot = -1
            sa = math.sin(ang)  # +right, -left
            rx = rxu if ca >= 0.0 else rxl
            rz = rzt if ca >= 0.0 else rzb
            x = sa * rx
            if ca < 0.0 and abs(sa) > 0.3:
                x += math.copysign(pull_low * (-ca), sa)
            z = zc + ca * rz
            if ca < -0.5:
                z = max(0.020 if mode == "fur" else 0.026, z)
            v = add_v((x, yp, z), weights)
            ring_verts.append((v, ai, mode))
        rings.append(ring_verts)

    # Mapeo UV limpio sin cruces accidentales a zonas rosas del atlas:
    # - Punta rosada nariz:   u = [0.15..0.21], vt = [0.27..0.32]
    # - Cabeza/mejillas:      u = [0.05..0.14] o zona moteada limpia [0.34..0.68, 0.44..0.76]
    # - Pelaje lomo/costados: u = [0.34..0.68], vt = [0.44..0.78]
    def ring_uv(section_idx: int, ai: int, mode: str) -> tuple[float, float]:
        ang = angles[ai]
        un_lat = 0.5 + 0.45 * math.sin(ang)
        vn_vert = 0.5 - 0.45 * math.cos(ang)
        if mode == "nose":
            return uv_rect_lerp(un_lat, vn_vert, 0.15, 0.21, 0.27, 0.32)
        elif mode == "head":
            un_h = (section_idx - 2) / 3.0
            return uv_rect_lerp(un_lat * 0.45 + un_h * 0.55, vn_vert, 0.36, 0.66, 0.44, 0.68)
        else:
            y_norm = (section_idx - 5) / 5.0
            vt_pos = 0.44 + 0.34 * (0.35 * vn_vert + 0.65 * y_norm)
            u_pos = 0.34 + 0.34 * un_lat
            return uv_tb(u_pos, vt_pos)

    for s_idx in range(len(rings) - 1):
        r0 = rings[s_idx]
        r1 = rings[s_idx + 1]
        m0 = r0[0][2]
        m1 = r1[0][2]
        for ai in range(8):
            an = (ai + 1) % 8
            v00 = r0[ai][0]
            v01 = r0[an][0]
            v11 = r1[an][0]
            v10 = r1[ai][0]
            uv00 = ring_uv(s_idx, ai, m0)
            uv01 = ring_uv(s_idx, an, m0)
            uv11 = ring_uv(s_idx + 1, an, m1)
            uv10 = ring_uv(s_idx + 1, ai, m1)
            add_face_uv([(v00, uv00), (v01, uv01), (v11, uv11), (v10, uv10)])

    # Tapa frontal de la nariz (punta en +Y)
    nose_tip_v = add_v((0.0, 0.158, 0.047), {"Head": 1.0})
    nose_tip_uv = uv_tb(0.18, 0.295)
    for ai in range(8):
        an = (ai + 1) % 8
        add_face_uv([
            (nose_tip_v, nose_tip_uv),
            (rings[0][an][0], ring_uv(0, an, "nose")),
            (rings[0][ai][0], ring_uv(0, ai, "nose")),
        ])

    # Tapa trasera de la grupa (en -Y)
    rump_v = add_v((0.0, -0.118, 0.052), {"Hips": 0.90, "Tail_Base": 0.10})
    rump_uv = uv_tb(0.50, 0.70)
    last_i = len(rings) - 1
    for ai in range(8):
        an = (ai + 1) % 8
        add_face_uv([
            (rump_v, rump_uv),
            (rings[last_i][ai][0], ring_uv(last_i, ai, "fur")),
            (rings[last_i][an][0], ring_uv(last_i, an, "fur")),
        ])

    # =========================================================================
    # 2. MANDÍBULA INFERIOR INTEGRADA (Jaw embutida al ras del mentón)
    # =========================================================================
    jaw_pts = {
        "b_l": (-0.015, 0.088, 0.036),
        "b_r": ( 0.015, 0.088, 0.036),
        "b_bl": (-0.011, 0.088, 0.030),
        "b_br": ( 0.011, 0.088, 0.030),
        "f_l": (-0.006, 0.138, 0.042),
        "f_r": ( 0.006, 0.138, 0.042),
        "f_bl": (-0.004, 0.136, 0.038),
        "f_br": ( 0.004, 0.136, 0.038),
    }
    jv = {k: add_v(co, {"Jaw": 1.0}) for k, co in jaw_pts.items()}
    uv_j = uv_tb(0.50, 0.65)
    uv_jt = uv_tb(0.46, 0.60)
    jaw_faces = [
        [("f_l", uv_jt), ("f_r", uv_jt), ("b_r", uv_j), ("b_l", uv_j)],
        [("b_bl", uv_j), ("b_br", uv_j), ("f_br", uv_jt), ("f_bl", uv_jt)],
        [("f_l", uv_jt), ("f_bl", uv_jt), ("f_br", uv_jt), ("f_r", uv_jt)],
        [("b_l", uv_j), ("b_bl", uv_j), ("f_bl", uv_jt), ("f_l", uv_jt)],
        [("f_r", uv_jt), ("f_br", uv_jt), ("b_br", uv_j), ("b_r", uv_j)],
        [("b_r", uv_j), ("b_br", uv_j), ("b_bl", uv_j), ("b_l", uv_j)],
    ]
    for quad in jaw_faces:
        add_face_uv([(jv[k], uv) for k, uv in quad])

    # =========================================================================
    # 3. OJOS PLANOS 2D NEGROS CON PARPADEO (SIN HUESOS, pesados 1.0 a Head)
    # =========================================================================
    eye_uvs = [
        uv_tb(0.005, 0.005, allow_eye_corner=True),
        uv_tb(0.024, 0.005, allow_eye_corner=True),
        uv_tb(0.024, 0.024, allow_eye_corner=True),
        uv_tb(0.005, 0.024, allow_eye_corner=True),
    ]
    for side in (-1.0, 1.0):
        center = Vector((side * 0.0245, 0.106, 0.068))
        normal = Vector((side * 0.85, 0.35, 0.36)).normalized()
        up_axis = Vector((0.0, 0.0, 1.0))
        fwd_axis = normal.cross(up_axis).normalized()
        if fwd_axis.y < 0.0:
            fwd_axis = -fwd_axis
        true_up = fwd_axis.cross(normal).normalized()
        if true_up.z < 0.0:
            true_up = -true_up
        hw = 0.0052
        hh = 0.0052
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
    # 4. BIGOTES FINOS (3 por mejilla = 6 prismas triangulares visibles desde todos lados)
    # =========================================================================
    uv_whisker = uv_tb(0.30, 0.29)
    whisker_specs = [
        (0.135, 0.049, 0.068, 0.151, 0.062),
        (0.136, 0.046, 0.074, 0.138, 0.046),
        (0.134, 0.042, 0.067, 0.125, 0.030),
    ]
    for side in (-1.0, 1.0):
        for by, bz, tx, ty, tz in whisker_specs:
            base = Vector((side * 0.012, by, bz))
            tip = Vector((side * tx, ty, tz))
            r_w = 0.0012
            b0 = add_v((base.x, base.y + r_w, base.z), {"Head": 1.0})
            b1 = add_v((base.x, base.y - r_w * 0.5, base.z + r_w * 0.86), {"Head": 1.0})
            b2 = add_v((base.x, base.y - r_w * 0.5, base.z - r_w * 0.86), {"Head": 1.0})
            vt = add_v((tip.x, tip.y, tip.z), {"Head": 1.0})
            if side > 0:
                add_face_uv([(b0, uv_whisker), (b1, uv_whisker), (vt, uv_whisker)])
                add_face_uv([(b1, uv_whisker), (b2, uv_whisker), (vt, uv_whisker)])
                add_face_uv([(b2, uv_whisker), (b0, uv_whisker), (vt, uv_whisker)])
            else:
                add_face_uv([(b1, uv_whisker), (b0, uv_whisker), (vt, uv_whisker)])
                add_face_uv([(b2, uv_whisker), (b1, uv_whisker), (vt, uv_whisker)])
                add_face_uv([(b0, uv_whisker), (b2, uv_whisker), (vt, uv_whisker)])

    # =========================================================================
    # 5. OREJAS GRANDES REDONDEADAS ROSAS (Ear.L / Ear.R, inclinadas hacia lados/atrás)
    # =========================================================================
    for side in (-1.0, 1.0):
        ebone = "Ear.L" if side < 0 else "Ear.R"
        ew_root = {"Head": 0.45, ebone: 0.55}
        ew_tip = {ebone: 1.0}
        pivot = Vector((side * 0.026, 0.068, 0.085))
        # Rotación más abierta hacia los lados (yaw ±34°) y copa inclinada atrás (-18°)
        # para mostrar el contorno ancho y curvo tanto de lado como de frente/atrás
        rot = Euler((math.radians(-18.0), math.radians(side * 34.0), math.radians(side * -34.0)), 'XYZ').to_matrix()

        outline_local = [
            Vector((0.0,         0.0, -0.008)),
            Vector((side * 0.018, 0.004, 0.002)),
            Vector((side * 0.025, 0.002, 0.022)),
            Vector((side * 0.018, -0.002, 0.041)),
            Vector((side * 0.002, -0.004, 0.044)),
            Vector((side * -0.009, -0.002, 0.030)),
            Vector((side * -0.005, 0.000, 0.008)),
        ]
        front_ring = []
        back_ring = []
        thick = 0.0065
        for i, lp in enumerate(outline_local):
            w_d = ew_root if i in (0, 6) else ew_tip
            p_f = pivot + rot @ (lp + Vector((0.0,  thick * 0.5, 0.0)))
            p_b = pivot + rot @ (lp + Vector((0.0, -thick * 0.5, 0.0)))
            front_ring.append(add_v((p_f.x, p_f.y, p_f.z), w_d))
            back_ring.append(add_v((p_b.x, p_b.y, p_b.z), w_d))

        fc_pos = pivot + rot @ Vector((side * 0.008,  0.0005, 0.021))
        bc_pos = pivot + rot @ Vector((side * 0.008, -thick * 0.8, 0.021))
        fc_v = add_v((fc_pos.x, fc_pos.y, fc_pos.z), ew_tip)
        bc_v = add_v((bc_pos.x, bc_pos.y, bc_pos.z), ew_tip)

        # UVs de la oreja: rosa frontal [0.48..0.64, 0.06..0.22], trasero pelaje claro [0.45..0.55, 0.50..0.65]
        eu0, eu1 = (0.48, 0.64) if side < 0 else (0.78, 0.94)
        ear_uv_center = uv_tb((eu0 + eu1) * 0.5, 0.14)
        ear_fur_uv = uv_tb(0.50, 0.56)
        ear_rim_uv = uv_tb(0.56, 0.18)

        ring_uvs_pink = []
        for lp in outline_local:
            un = 0.5 + (lp.x * side) / 0.036
            vn = 1.0 - (lp.z + 0.008) / 0.054
            ring_uvs_pink.append(uv_rect_lerp(un, vn, eu0, eu1, 0.06, 0.22))

        n_pts = len(outline_local)
        for i in range(n_pts):
            ni = (i + 1) % n_pts
            if side > 0:
                add_face_uv([(fc_v, ear_uv_center), (front_ring[i], ring_uvs_pink[i]), (front_ring[ni], ring_uvs_pink[ni])])
                add_face_uv([(bc_v, ear_fur_uv), (back_ring[ni], ear_fur_uv), (back_ring[i], ear_fur_uv)])
                add_face_uv([(front_ring[i], ear_rim_uv), (back_ring[i], ear_fur_uv), (back_ring[ni], ear_fur_uv), (front_ring[ni], ear_rim_uv)])
            else:
                add_face_uv([(fc_v, ear_uv_center), (front_ring[ni], ring_uvs_pink[ni]), (front_ring[i], ring_uvs_pink[i])])
                add_face_uv([(bc_v, ear_fur_uv), (back_ring[i], ear_fur_uv), (back_ring[ni], ear_fur_uv)])
                add_face_uv([(front_ring[ni], ear_rim_uv), (back_ring[ni], ear_fur_uv), (back_ring[i], ear_fur_uv), (front_ring[i], ear_rim_uv)])

    # =========================================================================
    # 6. PATAS DELANTERAS AGACHADAS (PELAJE PURO) + PATITAS PLANAS ROSADAS (LegFL/FR + PawFL/FR)
    # =========================================================================
    for side in (-1.0, 1.0):
        lbone = "LegFL" if side < 0 else "LegFR"
        pbone = "PawFL" if side < 0 else "PawFR"
        sx = side * 0.036

        leg_rings_spec = [
            (Vector((sx * 0.90, 0.028, 0.056)), 0.017, 0.020, {"Chest": 0.65, lbone: 0.35}),
            (Vector((sx * 1.04, 0.034, 0.032)), 0.014, 0.016, {lbone: 1.0}),
            (Vector((sx * 1.06, 0.038, 0.013)), 0.010, 0.012, {lbone: 0.55, pbone: 0.45}),
        ]
        f_rings = []
        for pos, rx, ry, w_d in leg_rings_spec:
            r_vs = []
            for ai, ang in enumerate(angles):
                v = add_v((pos.x + math.cos(ang) * rx, pos.y + math.sin(ang) * ry, pos.z), w_d)
                r_vs.append(v)
            f_rings.append(r_vs)

        # Usar pelaje sólido limpio [0.38..0.56, 0.50..0.72] en toda la pata superior (sin rayas rosas)
        for r_i in range(len(f_rings) - 1):
            vt0 = 0.52 + 0.10 * r_i
            vt1 = 0.52 + 0.10 * (r_i + 1)
            for ai in range(8):
                an = (ai + 1) % 8
                u0 = 0.38 + 0.16 * (ai / 8.0)
                u1 = 0.38 + 0.16 * ((ai + 1) / 8.0)
                add_face_uv([
                    (f_rings[r_i][ai],     uv_tb(u0, vt0)),
                    (f_rings[r_i][an],     uv_tb(u1, vt0)),
                    (f_rings[r_i + 1][an], uv_tb(u1, vt1)),
                    (f_rings[r_i + 1][ai], uv_tb(u0, vt1)),
                ])

        px = sx * 1.06
        paw_heel = Vector((px, 0.028, 0.0))
        paw_mid  = Vector((px + side * 0.002, 0.052, 0.0))
        paw_tip  = Vector((px + side * 0.005, 0.074, 0.0))
        pw_d = {pbone: 1.0}
        pf_bot = [
            add_v((paw_heel.x - 0.009, paw_heel.y, 0.0), pw_d),
            add_v((paw_heel.x + 0.009, paw_heel.y, 0.0), pw_d),
            add_v((paw_mid.x  + 0.011, paw_mid.y,  0.0), pw_d),
            add_v((paw_tip.x  + 0.009, paw_tip.y,  0.0), pw_d),
            add_v((paw_tip.x  - 0.009, paw_tip.y,  0.0), pw_d),
            add_v((paw_mid.x  - 0.011, paw_mid.y,  0.0), pw_d),
        ]
        pf_top = [
            add_v((paw_heel.x - 0.008, paw_heel.y + 0.002, 0.013), {lbone: 0.4, pbone: 0.6}),
            add_v((paw_heel.x + 0.008, paw_heel.y + 0.002, 0.013), {lbone: 0.4, pbone: 0.6}),
            add_v((paw_mid.x  + 0.009, paw_mid.y,          0.009), pw_d),
            add_v((paw_tip.x  + 0.006, paw_tip.y - 0.002,  0.004), pw_d),
            add_v((paw_tip.x  - 0.006, paw_tip.y - 0.002,  0.004), pw_d),
            add_v((paw_mid.x  - 0.009, paw_mid.y,          0.009), pw_d),
        ]
        # Rosa limpio de la tira rosa derecha [0.80..0.85, 0.56]
        uv_pink = uv_tb(0.82, 0.56)
        uv_pink_d = uv_tb(0.80, 0.64)
        for i in range(6):
            ni = (i + 1) % 6
            add_face_uv([(pf_bot[i], uv_pink_d), (pf_top[i], uv_pink), (pf_top[ni], uv_pink), (pf_bot[ni], uv_pink_d)])
        add_face_uv([(v, uv_pink) for v in pf_top])
        add_face_uv([(v, uv_pink_d) for v in reversed(pf_bot)])

    # =========================================================================
    # 7. PATAS TRASERAS AGACHADAS (PELAJE PURO) + PIES LARGOS ROSADOS (LegBL/BR + PawBL/BR)
    # =========================================================================
    for side in (-1.0, 1.0):
        lbone = "LegBL" if side < 0 else "LegBR"
        pbone = "PawBL" if side < 0 else "PawBR"
        hx = side * 0.048

        hind_rings_spec = [
            (Vector((hx * 0.85, -0.056, 0.068)), 0.022, 0.028, {"Hips": 0.60, lbone: 0.40}),
            (Vector((hx * 1.06, -0.044, 0.036)), 0.018, 0.022, {lbone: 1.0}),
            (Vector((hx * 1.06, -0.068, 0.013)), 0.012, 0.014, {lbone: 0.55, pbone: 0.45}),
        ]
        b_rings = []
        for pos, rx, ry, w_d in hind_rings_spec:
            r_vs = []
            for ai, ang in enumerate(angles):
                v = add_v((pos.x + math.cos(ang) * rx, pos.y + math.sin(ang) * ry, pos.z), w_d)
                r_vs.append(v)
            b_rings.append(r_vs)

        for r_i in range(len(b_rings) - 1):
            vt0 = 0.52 + 0.12 * r_i
            vt1 = 0.52 + 0.12 * (r_i + 1)
            for ai in range(8):
                an = (ai + 1) % 8
                u0 = 0.40 + 0.18 * (ai / 8.0)
                u1 = 0.40 + 0.18 * ((ai + 1) / 8.0)
                add_face_uv([
                    (b_rings[r_i][ai],     uv_tb(u0, vt0)),
                    (b_rings[r_i][an],     uv_tb(u1, vt0)),
                    (b_rings[r_i + 1][an], uv_tb(u1, vt1)),
                    (b_rings[r_i + 1][ai], uv_tb(u0, vt1)),
                ])

        px = hx * 1.08
        paw_heel = Vector((px, -0.078, 0.0))
        paw_mid  = Vector((px + side * 0.004, -0.048, 0.0))
        paw_tip  = Vector((px + side * 0.008, -0.018, 0.0))
        pw_d = {pbone: 1.0}
        pb_bot = [
            add_v((paw_heel.x - 0.010, paw_heel.y, 0.0), pw_d),
            add_v((paw_heel.x + 0.010, paw_heel.y, 0.0), pw_d),
            add_v((paw_mid.x  + 0.013, paw_mid.y,  0.0), pw_d),
            add_v((paw_tip.x  + 0.010, paw_tip.y,  0.0), pw_d),
            add_v((paw_tip.x  - 0.010, paw_tip.y,  0.0), pw_d),
            add_v((paw_mid.x  - 0.013, paw_mid.y,  0.0), pw_d),
        ]
        pb_top = [
            add_v((paw_heel.x - 0.009, paw_heel.y + 0.003, 0.014), {lbone: 0.4, pbone: 0.6}),
            add_v((paw_heel.x + 0.009, paw_heel.y + 0.003, 0.014), {lbone: 0.4, pbone: 0.6}),
            add_v((paw_mid.x  + 0.010, paw_mid.y,          0.010), pw_d),
            add_v((paw_tip.x  + 0.007, paw_tip.y - 0.002,  0.004), pw_d),
            add_v((paw_tip.x  - 0.007, paw_tip.y - 0.002,  0.004), pw_d),
            add_v((paw_mid.x  - 0.010, paw_mid.y,          0.010), pw_d),
        ]
        uv_pink = uv_tb(0.83, 0.56)
        uv_pink_d = uv_tb(0.80, 0.64)
        for i in range(6):
            ni = (i + 1) % 6
            add_face_uv([(pb_bot[i], uv_pink_d), (pb_top[i], uv_pink), (pb_top[ni], uv_pink), (pb_bot[ni], uv_pink_d)])
        add_face_uv([(v, uv_pink) for v in pb_top])
        add_face_uv([(v, uv_pink_d) for v in reversed(pb_bot)])

    # =========================================================================
    # 8. COLA LARGA CÓNICA ROSADA (Tail_Base -> Tail_Mid -> Tail_Tip, rosa sólido)
    # =========================================================================
    tail_rings_spec = [
        (-0.098, 0.048, 0.014, 0.014, {"Hips": 0.45, "Tail_Base": 0.55}),
        (-0.135, 0.040, 0.012, 0.012, {"Tail_Base": 0.90, "Tail_Mid": 0.10}),
        (-0.180, 0.034, 0.009, 0.009, {"Tail_Base": 0.25, "Tail_Mid": 0.75}),
        (-0.225, 0.032, 0.007, 0.007, {"Tail_Mid": 0.65, "Tail_Tip": 0.35}),
        (-0.268, 0.030, 0.005, 0.005, {"Tail_Tip": 1.0}),
        (-0.295, 0.017, 0.0025, 0.0025, {"Tail_Tip": 1.0}),
    ]
    t_rings = []
    t_angles = [math.radians(a) for a in (0, 60, 120, 180, 240, 300)]
    for yp, zp, rx, rz, w_d in tail_rings_spec:
        ring = []
        for ang in t_angles:
            v = add_v((math.sin(ang) * rx, yp, zp + math.cos(ang) * rz), w_d)
            ring.append(v)
        t_rings.append(ring)

    # Mantener u dentro de la franja rosa de la cola [0.79..0.85] sin cruzar la costura marrón derecha
    for r_i in range(len(t_rings) - 1):
        vt0 = 0.48 + 0.44 * (r_i / float(len(t_rings) - 1))
        vt1 = 0.48 + 0.44 * ((r_i + 1) / float(len(t_rings) - 1))
        for ai in range(6):
            an = (ai + 1) % 6
            u0 = 0.79 + 0.05 * (0.5 + 0.5 * math.cos(t_angles[ai]))
            u1 = 0.79 + 0.05 * (0.5 + 0.5 * math.cos(t_angles[an]))
            add_face_uv([
                (t_rings[r_i][ai],     uv_tb(u0, vt0)),
                (t_rings[r_i][an],     uv_tb(u1, vt0)),
                (t_rings[r_i + 1][an], uv_tb(u1, vt1)),
                (t_rings[r_i + 1][ai], uv_tb(u0, vt1)),
            ])
    tail_tip_v = add_v((0.0, -0.305, 0.012), {"Tail_Tip": 1.0})
    uv_tail_tip = uv_tb(0.82, 0.88)
    last_tr = t_rings[-1]
    for ai in range(6):
        an = (ai + 1) % 6
        add_face_uv([(tail_tip_v, uv_tail_tip), (last_tr[an], uv_tail_tip), (last_tr[ai], uv_tail_tip)])

    # Cierre del bmesh y triangulación limpia
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bmesh.ops.triangulate(bm, faces=bm.faces[:])
    bm.to_mesh(mesh_data)
    bm.free()

    # Material PSX Unlit/Albedo limpio para exportación glTF + VAT
    mat = bpy.data.materials.new(name="PSX_Rat_Mat")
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
    print(f"[rat] Malla PSX generada: {len(mesh_data.vertices)} verts, {len(mesh_data.polygons)} tris")
    return mesh_obj


def build_armature(mesh_obj: bpy.types.Object) -> bpy.types.Object:
    arm_data = bpy.data.armatures.new("PSX_Rat_Armature")
    arm_obj = bpy.data.objects.new("PSX_Rat_Rig", arm_data)
    bpy.context.collection.objects.link(arm_obj)
    bpy.context.view_layer.objects.active = arm_obj
    bpy.ops.object.mode_set(mode='EDIT')

    bones_def = {
        "Root":      ((0.0,  0.000, 0.000), (0.0,  0.025, 0.000), None),
        "Hips":      ((0.0, -0.055, 0.068), (0.0, -0.015, 0.072), "Root"),
        "Chest":     ((0.0, -0.012, 0.070), (0.0,  0.042, 0.066), "Hips"),
        "Neck":      ((0.0,  0.045, 0.065), (0.0,  0.082, 0.062), "Chest"),
        "Head":      ((0.0,  0.082, 0.062), (0.0,  0.155, 0.052), "Neck"),
        "Jaw":       ((0.0,  0.095, 0.032), (0.0,  0.145, 0.038), "Head"),

        "Ear.L":     ((-0.025, 0.070, 0.088), (-0.045, 0.064, 0.132), "Head"),
        "Ear.R":     (( 0.025, 0.070, 0.088), ( 0.045, 0.064, 0.132), "Head"),

        "LegFL":     ((-0.036, 0.036, 0.050), (-0.038, 0.042, 0.014), "Chest"),
        "PawFL":     ((-0.038, 0.042, 0.010), (-0.040, 0.076, 0.004), "LegFL"),
        "LegFR":     (( 0.036, 0.036, 0.050), ( 0.038, 0.042, 0.014), "Chest"),
        "PawFR":     (( 0.038, 0.042, 0.010), ( 0.040, 0.076, 0.004), "LegFR"),

        "LegBL":     ((-0.046, -0.052, 0.058), (-0.050, -0.068, 0.014), "Hips"),
        "PawBL":     ((-0.050, -0.068, 0.010), (-0.056, -0.024, 0.004), "LegBL"),
        "LegBR":     (( 0.046, -0.052, 0.058), ( 0.050, -0.068, 0.014), "Hips"),
        "PawBR":     (( 0.050, -0.068, 0.010), ( 0.056, -0.024, 0.004), "LegBR"),

        "Tail_Base": ((0.0, -0.105, 0.046), (0.0, -0.170, 0.036), "Hips"),
        "Tail_Mid":  ((0.0, -0.170, 0.036), (0.0, -0.240, 0.031), "Tail_Base"),
        "Tail_Tip":  ((0.0, -0.240, 0.031), (0.0, -0.305, 0.014), "Tail_Mid"),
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
        print(f"[rat] Acción '{name}' creada (frames 0..{frame_end})")

    def anim_idle(arm, end_f):
        frames = list(range(0, end_f, 4)) + [end_f]
        for f in frames:
            t = (f / float(end_f)) * math.tau
            reset_pose(arm)
            set_bone_pose(arm, "Chest", f, rot_deg=(math.sin(t) * 1.5, 0.0, 0.0), loc=(0.0, 0.0, math.sin(t) * 0.002))
            # Olfateo curioso rápido
            sniff = math.sin(t * 3.0) * 5.0 + math.sin(t) * 4.0
            set_bone_pose(arm, "Head", f, rot_deg=(sniff, math.sin(t) * 9.0, 0.0))
            set_bone_pose(arm, "Ear.L", f, rot_deg=(math.sin(t * 2.0) * 4.0, 0.0, math.sin(t * 3.0) * 3.0))
            set_bone_pose(arm, "Ear.R", f, rot_deg=(math.cos(t * 2.0) * 4.0, 0.0, -math.cos(t * 3.0) * 3.0))
            set_bone_pose(arm, "Tail_Base", f, rot_deg=(0.0, 0.0, math.sin(t) * 8.0))
            set_bone_pose(arm, "Tail_Mid", f, rot_deg=(0.0, 0.0, math.sin(t - 0.7) * 12.0))
            set_bone_pose(arm, "Tail_Tip", f, rot_deg=(0.0, 0.0, math.sin(t - 1.4) * 14.0))
    build_action("idle", 32, anim_idle)

    def anim_walk(arm, end_f):
        frames = list(range(0, end_f, 2)) + [end_f]
        for f in frames:
            p = (f / float(end_f)) * math.tau
            sa, sb = math.sin(p), math.sin(p + math.pi)
            bob = abs(math.sin(p)) * 0.011
            reset_pose(arm)
            set_bone_pose(arm, "Hips", f, rot_deg=(math.sin(p * 2.0) * 5.0, math.sin(p) * 6.0, math.sin(p) * 6.0), loc=(0.0, 0.0, bob))
            set_bone_pose(arm, "Chest", f, rot_deg=(-math.sin(p * 2.0) * 5.0, 0.0, -math.sin(p) * 7.0))
            set_bone_pose(arm, "Head", f, rot_deg=(math.sin(p * 2.0) * 9.0, 0.0, 0.0))
            # Zancada diagonal rápida típica de roedor
            set_bone_pose(arm, "LegFL", f, rot_deg=(sa * 46.0, 0.0, 0.0))
            set_bone_pose(arm, "PawFL", f, rot_deg=(-sa * 26.0, 0.0, 0.0))
            set_bone_pose(arm, "LegBR", f, rot_deg=(sa * 44.0, 0.0, 0.0))
            set_bone_pose(arm, "PawBR", f, rot_deg=(-sa * 24.0, 0.0, 0.0))
            set_bone_pose(arm, "LegFR", f, rot_deg=(sb * 46.0, 0.0, 0.0))
            set_bone_pose(arm, "PawFR", f, rot_deg=(-sb * 26.0, 0.0, 0.0))
            set_bone_pose(arm, "LegBL", f, rot_deg=(sb * 44.0, 0.0, 0.0))
            set_bone_pose(arm, "PawBL", f, rot_deg=(-sb * 24.0, 0.0, 0.0))
            set_bone_pose(arm, "Tail_Base", f, rot_deg=(math.sin(p * 2.0) * 8.0, 0.0, sa * 22.0))
            set_bone_pose(arm, "Tail_Mid", f, rot_deg=(0.0, 0.0, -sa * 32.0))
            set_bone_pose(arm, "Tail_Tip", f, rot_deg=(0.0, 0.0, sa * 38.0))
    build_action("walk", 20, anim_walk)

    def anim_run(arm, end_f):
        frames = list(range(0, end_f, 2)) + [end_f]
        for f in frames:
            p = (f / float(end_f)) * math.tau
            gal_a = math.sin(p)
            gal_b = math.sin(p + 0.35)
            lift = max(0.0, math.sin(p)) * 0.018
            reset_pose(arm)
            set_bone_pose(arm, "Hips", f, rot_deg=(math.cos(p) * 14.0, 0.0, 0.0), loc=(0.0, 0.0, lift))
            set_bone_pose(arm, "Chest", f, rot_deg=(-math.cos(p) * 16.0, 0.0, 0.0))
            set_bone_pose(arm, "Neck", f, rot_deg=(6.0, 0.0, 0.0))
            set_bone_pose(arm, "Head", f, rot_deg=(6.0, 0.0, 0.0))
            set_bone_pose(arm, "Ear.L", f, rot_deg=(-14.0, 0.0, 0.0))
            set_bone_pose(arm, "Ear.R", f, rot_deg=(-14.0, 0.0, 0.0))
            set_bone_pose(arm, "LegFL", f, rot_deg=(gal_a * 42.0, 0.0, 0.0))
            set_bone_pose(arm, "LegFR", f, rot_deg=(gal_b * 42.0, 0.0, 0.0))
            set_bone_pose(arm, "LegBL", f, rot_deg=(-gal_a * 40.0, 0.0, 0.0))
            set_bone_pose(arm, "LegBR", f, rot_deg=(-gal_b * 40.0, 0.0, 0.0))
            set_bone_pose(arm, "Tail_Base", f, rot_deg=(8.0, 0.0, math.sin(p) * 12.0))
            set_bone_pose(arm, "Tail_Mid", f, rot_deg=(-6.0, 0.0, math.sin(p - 0.8) * 16.0))
            set_bone_pose(arm, "Tail_Tip", f, rot_deg=(4.0, 0.0, math.sin(p - 1.5) * 18.0))
    build_action("run", 14, anim_run)

    def anim_eat(arm, end_f):
        keys = [
            (0,  -12.0, -18.0, -14.0,   0.0),
            (6,  -18.0, -24.0, -22.0, -20.0),
            (11, -14.0, -18.0, -15.0,  -4.0),
            (17, -18.0, -25.0, -22.0, -22.0),
            (23, -14.0, -18.0, -14.0,  -2.0),
            (29, -18.0, -24.0, -20.0, -18.0),
            (36, -12.0, -18.0, -14.0,   0.0),
        ]
        for f, chest_p, neck_p, head_p, jaw_p in keys:
            reset_pose(arm)
            set_bone_pose(arm, "Chest", f, rot_deg=(chest_p, 0.0, 0.0))
            set_bone_pose(arm, "Neck", f, rot_deg=(neck_p, 0.0, 0.0))
            set_bone_pose(arm, "Head", f, rot_deg=(head_p, 0.0, 0.0))
            set_bone_pose(arm, "Jaw", f, rot_deg=(jaw_p, 0.0, 0.0))
            set_bone_pose(arm, "Tail_Base", f, rot_deg=(-6.0, 0.0, 0.0))
    build_action("eat", 36, anim_eat)

    def anim_squeak(arm, end_f):
        keys = [
            (0,  0.0,  0.0,   0.0,  0.0),
            (4,  10.0, 14.0, -28.0, 14.0),
            (9,  5.0,  6.0,  -8.0,  6.0),
            (13, 12.0, 16.0, -32.0, 16.0),
            (19, 0.0,  0.0,   0.0,  0.0),
        ]
        for f, chest_p, head_p, jaw_p, ear_p in keys:
            reset_pose(arm)
            set_bone_pose(arm, "Chest", f, rot_deg=(chest_p, 0.0, 0.0))
            set_bone_pose(arm, "Head", f, rot_deg=(head_p, 0.0, 0.0))
            set_bone_pose(arm, "Jaw", f, rot_deg=(jaw_p, 0.0, 0.0))
            set_bone_pose(arm, "Ear.L", f, rot_deg=(ear_p, 0.0, 0.0))
            set_bone_pose(arm, "Ear.R", f, rot_deg=(ear_p, 0.0, 0.0))
            set_bone_pose(arm, "Tail_Base", f, rot_deg=(12.0 if ear_p > 0 else 0.0, 0.0, 0.0))
    build_action("squeak", 19, anim_squeak)

    def anim_hurt(arm, end_f):
        keys = [
            (0,  0.0,   0.0,  0.0,   0.0),
            (3,  18.0, -30.0, 0.025, -24.0),
            (7,  10.0, -18.0, 0.012, -14.0),
            (13, 0.0,   0.0,  0.0,   0.0),
        ]
        for f, body_p, jaw_p, lift_z, ear_p in keys:
            reset_pose(arm)
            set_bone_pose(arm, "Hips", f, rot_deg=(body_p, 0.0, 0.0), loc=(0.0, -0.01 if f == 3 else 0.0, lift_z))
            set_bone_pose(arm, "Head", f, rot_deg=(body_p, 0.0, 0.0))
            set_bone_pose(arm, "Jaw", f, rot_deg=(jaw_p, 0.0, 0.0))
            set_bone_pose(arm, "Ear.L", f, rot_deg=(ear_p, 0.0, 0.0))
            set_bone_pose(arm, "Ear.R", f, rot_deg=(ear_p, 0.0, 0.0))
            set_bone_pose(arm, "Tail_Base", f, rot_deg=(18.0 if lift_z > 0 else 0.0, 0.0, 0.0))
    build_action("hurt", 13, anim_hurt)

    def anim_death(arm, end_f):
        keys = [
            (0,  0.0,  0.000,  0.000, -8.0),
            (5,  32.0, 0.032,  0.005, -22.0),
            (11, 70.0, 0.056, -0.015, -16.0),
            (16, 86.0, 0.064, -0.025, -10.0),
            (23, 86.0, 0.064, -0.025, -10.0),
        ]
        for f, roll_y, z_off, x_off, jaw_p in keys:
            reset_pose(arm)
            set_bone_pose(arm, "Root", f, rot_deg=(0.0, roll_y, 0.0), loc=(x_off, 0.0, z_off))
            set_bone_pose(arm, "Jaw", f, rot_deg=(jaw_p, 0.0, 0.0))
            set_bone_pose(arm, "LegFL", f, rot_deg=(28.0, 0.0, 0.0))
            set_bone_pose(arm, "LegFR", f, rot_deg=(-18.0, 0.0, 0.0))
            set_bone_pose(arm, "LegBL", f, rot_deg=(24.0, 0.0, 0.0))
            set_bone_pose(arm, "LegBR", f, rot_deg=(-22.0, 0.0, 0.0))
            set_bone_pose(arm, "Tail_Base", f, rot_deg=(-10.0, 0.0, 14.0))
            set_bone_pose(arm, "Tail_Mid", f, rot_deg=(0.0, 0.0, 18.0))
    build_action("death", 23, anim_death)


def main():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    extract_clean_atlas(REF_IMAGE_PATH, OUT_PNG)
    tex_img = bpy.data.images.load(OUT_PNG)

    mesh_obj = build_rat_mesh(tex_img)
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
    print(f">>> GLB DE LA RATA PSX EXPORTADO EN: {OUT_GLB} <<<")


if __name__ == "__main__":
    main()
