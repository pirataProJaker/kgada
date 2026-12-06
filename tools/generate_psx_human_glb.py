"""
Copia literal mejorada de `assets/characters/psx_humanoid.glb` -> `assets/characters/human/psx_human.glb`:
- Conserva EXACTAMENTE la silueta (`1.800 m`), proporciones y esqueleto base (`PSX_Human_Rig`, 15 huesos originales
  + `WeaponSocket.R` en la palma derecha con orientación identidad en Godot para montar `ak47.glb` a `Transform3D.IDENTITY`).
- Elimina `Icosphere`, normaliza orientación nativa (-Z frente en Godot / +Y en Blender, pies en z = 0.0)
  y BORRA todas las 13 animaciones viejas del archivo original.
- Suelda los 93 vértices divididos de costuras UV (cero grietas al inflar BlendShapes) y agrega cortes
  limpios sobre la superficie en cuello, cintura, manga corta, muñeca, rodilla y tobillo (289 verts / 574 tris).
- 7 superficies modulares + 6 Shape Keys suaves sin doble abultamiento en costuras compartidas + 2 peinados (`Hair_Short`, `Hair_Medium`).
- 12 animaciones limpias a 24 FPS auto-aterrizadas (min_z = 0.000 m):
  `idle`, `walk`, `rifle_aim`, `rifle_walk`, `rifle_fire`, `rifle_walk_fire`, `rifle_idle`, `rifle_reload`,
  `pistol_idle`, `pistol_aim`, `pistol_walk`, `pistol_fire`, `pistol_walk_fire`, `pistol_reload`
  (con IK analítico de 2 huesos bloqueando ambas manos sobre `ak47.glb` o `python.glb` en `WeaponSocket.R`).
"""

import math
import os
import bpy
import bmesh
import numpy as np
from mathutils import Vector, Euler, Matrix

PROJECT_DIR = r"C:\Users\Eduardo Contreras\Documents\play-sector-x"
SRC_GLB = os.path.join(PROJECT_DIR, "assets", "characters", "psx_humanoid.glb")
OUT_DIR = os.path.join(PROJECT_DIR, "assets", "characters", "human")
OUT_GLB = os.path.join(OUT_DIR, "psx_human.glb")

TEX_SKIN   = os.path.join(OUT_DIR, "psx_human_skin.png")
TEX_FACE   = os.path.join(OUT_DIR, "psx_human_face_sample.png")
TEX_OUTFIT = os.path.join(OUT_DIR, "psx_human_outfit.png")
TEX_HAIR   = os.path.join(OUT_DIR, "psx_human_hair.png")

os.makedirs(OUT_DIR, exist_ok=True)

MAT_SKIN    = 0
MAT_FACE    = 1
MAT_TORSO   = 2
MAT_SLEEVES = 3
MAT_LOWER   = 4
MAT_LEGS    = 5
MAT_BOOTS   = 6


# =============================================================================
# 1. TEXTURAS MODULARES PSX 64x64 (PIEL NEUTRAL, CARA FOTO, ROPA, CABELLO)
# =============================================================================
def generate_modular_textures() -> dict[str, bpy.types.Image]:
    rng = np.random.default_rng(1337)
    size = 64

    def save_png(name: str, path: str, arr_rgba: np.ndarray) -> bpy.types.Image:
        img = bpy.data.images.new(name, width=size, height=size, alpha=True)
        img.pixels = arr_rgba[::-1].flatten().tolist()
        img.filepath_raw = path
        img.file_format = 'PNG'
        img.save()
        return img

    # 1) Piel base neutral (grises cálidos claros 0.72..0.94 para multiplicar por cualquier skin_tint)
    skin_arr = np.ones((size, size, 4), dtype=np.float32)
    n_lo = rng.normal(0.0, 0.015, (16, 16))
    n_hi = rng.normal(0.0, 0.012, (size, size))
    for r in range(size):
        yn = r / 63.0
        for c in range(size):
            base_l = 0.89 - 0.10 * yn + float(n_lo[r // 4, c // 4] + n_hi[r, c])
            skin_arr[r, c, :3] = np.clip(np.array([base_l, base_l * 0.99, base_l * 0.98]), 0.65, 0.96)
    img_skin = save_png("psx_human_skin", TEX_SKIN, skin_arr)

    # 2) Cara frontal ortogonal de muestra estilo PSX (UV [0..1]x[0..1], lista para intercambiar por foto)
    face_arr = np.ones((size, size, 4), dtype=np.float32)
    base_skin = np.array([0.88, 0.86, 0.84], dtype=np.float32)
    for r in range(size):
        vn = r / 63.0
        for c in range(size):
            un = c / 63.0
            col = base_skin.copy()
            d_el = math.sqrt(((un - 0.34) / 0.11) ** 2 + ((vn - 0.43) / 0.08) ** 2)
            d_er = math.sqrt(((un - 0.66) / 0.11) ** 2 + ((vn - 0.43) / 0.08) ** 2)
            if d_el < 1.0:
                col *= 0.87 + 0.13 * d_el
            if d_er < 1.0:
                col *= 0.87 + 0.13 * d_er
            if abs(un - 0.50) < 0.065 and 0.40 <= vn <= 0.60:
                col *= 1.05 - 0.16 * max(0.0, (vn - 0.52) / 0.08)
            if 0.33 <= vn <= 0.365 and ((0.24 <= un <= 0.41) or (0.59 <= un <= 0.76)):
                col = np.array([0.22, 0.18, 0.16], dtype=np.float32)
            if 0.40 <= vn <= 0.46:
                if 0.27 <= un <= 0.39 or 0.61 <= un <= 0.73:
                    col = np.array([0.93, 0.92, 0.90], dtype=np.float32)
                if 0.31 <= un <= 0.36 or 0.64 <= un <= 0.69:
                    col = np.array([0.14, 0.13, 0.13], dtype=np.float32)
            if 0.70 <= vn <= 0.75 and 0.40 <= un <= 0.60:
                col = np.array([0.56, 0.42, 0.40], dtype=np.float32)
            if 0.72 <= vn <= 0.735 and 0.42 <= un <= 0.58:
                col = np.array([0.24, 0.18, 0.17], dtype=np.float32)
            edge = max(abs(un - 0.50), abs(vn - 0.50)) * 2.0
            if edge > 0.78:
                k = min(1.0, (edge - 0.78) / 0.22)
                col = col * (1.0 - k) + skin_arr[r, c, :3] * k
            face_arr[r, c, :3] = np.clip(col + float(n_hi[r, c]) * 0.5, 0.05, 0.96)
    img_face = save_png("psx_human_face_sample", TEX_FACE, face_arr)

    # 3) Tela / Ropa neutral PSX orgánica (pliegues suaves + grano sutil, sin cuadrícula regular)
    outfit_arr = np.ones((size, size, 4), dtype=np.float32)
    n_med = rng.normal(0.0, 0.024, (16, 16))
    n_fine = rng.normal(0.0, 0.016, (size, size))
    for r in range(size):
        yn = r / 63.0
        for c in range(size):
            xn = c / 63.0
            soft_fold = 0.025 * math.sin((xn + yn * 0.35) * math.tau)
            l = 0.84 - 0.14 * yn + soft_fold + float(n_med[r // 4, c // 4]) + float(n_fine[r, c])
            outfit_arr[r, c, :3] = np.clip(np.array([l, l * 0.995, l * 0.99]), 0.48, 0.96)
    img_outfit = save_png("psx_human_outfit", TEX_OUTFIT, outfit_arr)

    # 4) Cabello neutral por mechones PSX (tinteable con hair_tint)
    hair_arr = np.ones((size, size, 4), dtype=np.float32)
    strand_noise = rng.normal(0.0, 0.07, (size, 32))
    for r in range(size):
        yn = r / 63.0
        for c in range(size):
            st = float(strand_noise[r // 2, c // 2])
            sheen = 0.12 * math.exp(-((yn - 0.35) ** 2) / 0.05)
            l = 0.68 - 0.18 * yn + st + sheen
            hair_arr[r, c, :3] = np.clip(np.array([l, l * 0.99, l * 0.97]), 0.28, 0.96)
    img_hair = save_png("psx_human_hair", TEX_HAIR, hair_arr)

    print("[human] 4 texturas modulares PSX 64x64 generadas.")
    return {"skin": img_skin, "face": img_face, "outfit": img_outfit, "hair": img_hair}


def make_psx_material(name: str, img: bpy.types.Image, tint=(1.0, 1.0, 1.0, 1.0), rough: float = 0.90) -> bpy.types.Material:
    mat = bpy.data.materials.new(name=name)
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()
    out_n = nt.nodes.new("ShaderNodeOutputMaterial")
    bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
    bsdf.inputs["Roughness"].default_value = rough
    if "Specular IOR Level" in bsdf.inputs:
        bsdf.inputs["Specular IOR Level"].default_value = 0.0

    tex_n = nt.nodes.new("ShaderNodeTexImage")
    tex_n.image = img
    tex_n.interpolation = 'Closest'

    if tint != (1.0, 1.0, 1.0, 1.0):
        mix_n = nt.nodes.new("ShaderNodeMix")
        mix_n.data_type = 'RGBA'
        mix_n.blend_type = 'MULTIPLY'
        mix_n.inputs["Factor"].default_value = 1.0
        mix_n.inputs[7].default_value = tint
        nt.links.new(tex_n.outputs["Color"], mix_n.inputs[6])
        nt.links.new(mix_n.outputs[2], bsdf.inputs["Base Color"])
    else:
        nt.links.new(tex_n.outputs["Color"], bsdf.inputs["Base Color"])

    nt.links.new(bsdf.outputs["BSDF"], out_n.inputs["Surface"])
    return mat


# =============================================================================
# 2. IMPORTAR Y LIMPIAR COPIA LITERAL DE `psx_humanoid.glb` + `WeaponSocket.R`
# =============================================================================
def import_and_clean_base_humanoid() -> tuple[bpy.types.Object, bpy.types.Object]:
    bpy.ops.import_scene.gltf(filepath=SRC_GLB)

    for obj in list(bpy.data.objects):
        if obj.name not in ("HumanoidArmature", "HumanoidBase_NotOverlapping"):
            bpy.data.objects.remove(obj, do_unlink=True)

    arm_obj = bpy.data.objects["HumanoidArmature"]
    mesh_obj = bpy.data.objects["HumanoidBase_NotOverlapping"]
    mesh_obj.name = "PSX_Human_Body"
    arm_obj.name = "PSX_Human_Rig"

    # BORRAR TODAS LAS ANIMACIONES VIEJAS
    if arm_obj.animation_data:
        arm_obj.animation_data.action = None
        for tr in list(arm_obj.animation_data.nla_tracks):
            arm_obj.animation_data.nla_tracks.remove(tr)
        arm_obj.animation_data_clear()
    for act in list(bpy.data.actions):
        bpy.data.actions.remove(act)

    mesh_obj.data.materials.clear()
    for m in list(bpy.data.materials):
        bpy.data.materials.remove(m)

    # Desvincular temporalmente y normalizar transformaciones por separado
    bpy.ops.object.select_all(action='DESELECT')
    mesh_obj.select_set(True)
    bpy.context.view_layer.objects.active = mesh_obj
    bpy.ops.object.parent_clear(type='CLEAR_KEEP_TRANSFORM')

    for obj in (arm_obj, mesh_obj):
        bpy.ops.object.select_all(action='DESELECT')
        obj.select_set(True)
        bpy.context.view_layer.objects.active = obj
        bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)

    # Garantizar frente hacia +Y en Blender (= -Z en Godot), Foot.L en -X y toes en +Y
    if arm_obj.data.bones["Foot.L"].tail_local.y < 0.0:
        for obj in (arm_obj, mesh_obj):
            bpy.ops.object.select_all(action='DESELECT')
            obj.select_set(True)
            bpy.context.view_layer.objects.active = obj
            obj.rotation_mode = 'XYZ'
            obj.rotation_euler = Euler((0.0, 0.0, math.pi), 'XYZ')
            bpy.ops.object.transform_apply(location=False, rotation=True, scale=False)

    assert arm_obj.data.bones["Foot.L"].tail_local.y > 0.0, (
        f"ERROR: Foot.L apunta atrás! tail={arm_obj.data.bones['Foot.L'].tail_local}"
    )

    # Re-emparentar malla al armature con inversa identidad
    mesh_obj.parent = arm_obj
    mesh_obj.matrix_parent_inverse = Matrix.Identity(4)
    has_arm_mod = False
    for mod in mesh_obj.modifiers:
        if mod.type == 'ARMATURE':
            mod.object = arm_obj
            has_arm_mod = True
    if not has_arm_mod:
        mod = mesh_obj.modifiers.new(name="Armature", type='ARMATURE')
        mod.object = arm_obj

    # Asegurar que el punto más bajo de los pies quede exactamente en z = 0.0
    min_z = min(v.co.z for v in mesh_obj.data.vertices)
    if abs(min_z) > 1e-5:
        for v in mesh_obj.data.vertices:
            v.co.z -= min_z
        bpy.context.view_layer.objects.active = arm_obj
        bpy.ops.object.mode_set(mode='EDIT')
        for eb in arm_obj.data.edit_bones:
            eb.head.z -= min_z
            eb.tail.z -= min_z
        bpy.ops.object.mode_set(mode='OBJECT')

    # Añadir huesos articulados de muñeca (`Hand.L/R`), dedos (`Fingers.L/R`) y anclaje (`WeaponSocket.R`):
    # - `Forearm.L/R` termina en la muñeca (x=±0.655, z=1.145)
    # - `Hand.L/R` va de muñeca a nudillos (x=±0.730, z=1.088), permitiendo girar la muñeca independiente del antebrazo
    # - `Fingers.L/R` va de nudillos a puntas de los 4 dedos (x=±0.800, z=1.028) mientras el pulgar (y>+0.029) queda en `Hand.L/R`
    # - `WeaponSocket.R` cuelga de `Hand.R` en la palma derecha apuntando a +Z (roll=0 -> Basis.IDENTITY en Godot!)
    bpy.context.view_layer.objects.active = arm_obj
    bpy.ops.object.mode_set(mode='EDIT')
    for side, sfx in ((-1.0, "L"), (1.0, "R")):
        ua = arm_obj.data.edit_bones[f"UpperArm.{sfx}"]
        fa = arm_obj.data.edit_bones[f"Forearm.{sfx}"]
        elbow_pt   = Vector((side * 0.425, -0.020, 1.290))
        wrist_pt   = Vector((side * 0.655, -0.020, 1.145))
        knuckle_pt = Vector((side * 0.730, -0.020, 1.088))
        tip_pt     = Vector((side * 0.800, -0.020, 1.028))

        # Mover el pivote del codo al anillo anatómico real de la malla (x=±0.425, z=1.290)
        ua.tail = elbow_pt
        fa.head = elbow_pt
        fa.tail = wrist_pt

        hb = arm_obj.data.edit_bones.new(f"Hand.{sfx}")
        hb.parent = fa
        hb.use_connect = True
        hb.head = wrist_pt
        hb.tail = knuckle_pt
        hb.roll = fa.roll

        fb = arm_obj.data.edit_bones.new(f"Fingers.{sfx}")
        fb.parent = hb
        fb.use_connect = True
        fb.head = knuckle_pt
        fb.tail = tip_pt
        fb.roll = hb.roll

    hand_r = arm_obj.data.edit_bones["Hand.R"]
    ws = arm_obj.data.edit_bones.new("WeaponSocket.R")
    ws.parent = hand_r
    ws.use_connect = False
    ws.head = hand_r.head.lerp(hand_r.tail, 0.55)
    ws.tail = ws.head + Vector((0.0, 0.0, 0.14))
    ws.roll = 0.0
    bpy.ops.object.mode_set(mode='OBJECT')

    ws_b = arm_obj.data.bones["WeaponSocket.R"]
    ws_m = ws_b.matrix_local.to_3x3()
    assert ws_m.col[0].dot(Vector((1, 0, 0))) > 0.99 and ws_m.col[1].dot(Vector((0, 0, 1))) > 0.99, (
        f"WeaponSocket.R orientación inesperada: {ws_m}"
    )

    mesh_obj.data.update()
    xs = [v.co.x for v in mesh_obj.data.vertices]
    ys = [v.co.y for v in mesh_obj.data.vertices]
    zs = [v.co.z for v in mesh_obj.data.vertices]
    foot_l = arm_obj.data.bones["Foot.L"]
    head_b = arm_obj.data.bones["Head"]
    print(f"[human] Copia literal limpia: {len(mesh_obj.data.vertices)} verts, {len(mesh_obj.data.polygons)} polis, 0 acciones viejas.")
    print(f"[human] Bounds: X=[{min(xs):.3f}..{max(xs):.3f}] Y=[{min(ys):.3f}..{max(ys):.3f}] Z=[{min(zs):.3f}..{max(zs):.3f}]")
    print(f"[human] Bones check: total={len(arm_obj.data.bones)}, Foot.L tail=({foot_l.tail_local.x:.3f},{foot_l.tail_local.y:.3f},{foot_l.tail_local.z:.3f}), WeaponSocket.R head=({ws_b.head_local.x:.3f},{ws_b.head_local.y:.3f},{ws_b.head_local.z:.3f})")
    return arm_obj, mesh_obj


# =============================================================================
# 3. SUPERFICIES MODULARES, UV DE CARA FOTO Y SHAPE KEYS DE ROPA (0 GRIETAS)
# =============================================================================
def setup_surfaces_uvs_and_clothing_shapekeys(mesh_obj: bpy.types.Object, imgs: dict[str, bpy.types.Image], arm_obj: bpy.types.Object) -> None:
    me = mesh_obj.data

    # Soldar costuras UV duplicadas (93 posiciones -> malla estanca 0 grietas) + cortes limpios de bastilla
    bm = bmesh.new()
    bm.from_mesh(me)
    bmesh.ops.remove_doubles(bm, verts=bm.verts[:], dist=0.0005)
    bm.normal_update()

    def clean_bisect_subset(face_pred, plane_co: Vector, plane_no: Vector):
        target_faces = [f for f in bm.faces if face_pred(f)]
        if not target_faces:
            return
        edges = list({e for f in target_faces for e in f.edges})
        verts = list({v for f in target_faces for v in f.verts})
        bmesh.ops.bisect_plane(
            bm,
            geom=target_faces + edges + verts,
            dist=0.0005,
            plane_co=plane_co,
            plane_no=plane_no.normalized(),
            use_snap_center=False,
            clear_inner=False,
            clear_outer=False,
        )

    # 1) Borde horizontal limpio de botas (z = 0.165) SOLO en piernas
    clean_bisect_subset(
        lambda f: max(v.co.z for v in f.verts) < 0.65 and min(v.co.z for v in f.verts) < 0.165 < max(v.co.z for v in f.verts),
        Vector((0.0, 0.0, 0.165)),
        Vector((0.0, 0.0, 1.0)),
    )
    # 2) Borde horizontal limpio de short arriba de rodilla (z = 0.535) SOLO en piernas
    clean_bisect_subset(
        lambda f: max(v.co.z for v in f.verts) < 0.96 and min(v.co.z for v in f.verts) < 0.535 < max(v.co.z for v in f.verts),
        Vector((0.0, 0.0, 0.535)),
        Vector((0.0, 0.0, 1.0)),
    )
    # 3) Borde horizontal limpio de cintura / bastilla de playera (z = 1.00) SOLO en torso
    clean_bisect_subset(
        lambda f: max(abs(v.co.x) for v in f.verts) < 0.24 and min(v.co.z for v in f.verts) < 1.00 < max(v.co.z for v in f.verts),
        Vector((0.0, 0.0, 1.00)),
        Vector((0.0, 0.0, 1.0)),
    )
    # 4) Borde limpio de manga corta (perpendicular a UpperArm.L y UpperArm.R a 72% -> x=±0.36, sobre el bíceps)
    for side, bname in ((-1.0, "UpperArm.L"), (1.0, "UpperArm.R")):
        b = arm_obj.data.bones[bname]
        axis = (b.tail_local - b.head_local).normalized()
        cut_pt = b.head_local.lerp(b.tail_local, 0.72)
        clean_bisect_subset(
            lambda f, s=side, pt=cut_pt, ax=axis: (
                (sum(v.co.x for v in f.verts) / len(f.verts)) * s > 0.22
                and min((v.co - pt).dot(ax) for v in f.verts) < 0.0 < max((v.co - pt).dot(ax) for v in f.verts)
            ),
            cut_pt,
            axis,
        )
    # 5) Borde limpio de puño / muñeca (perpendicular a Forearm.L y Forearm.R a 85% -> x=±0.62)
    for side, bname in ((-1.0, "Forearm.L"), (1.0, "Forearm.R")):
        b = arm_obj.data.bones[bname]
        axis = (b.tail_local - b.head_local).normalized()
        cut_pt = b.head_local.lerp(b.tail_local, 0.85)
        clean_bisect_subset(
            lambda f, s=side, pt=cut_pt, ax=axis: (
                (sum(v.co.x for v in f.verts) / len(f.verts)) * s > 0.48
                and min((v.co - pt).dot(ax) for v in f.verts) < 0.0 < max((v.co - pt).dot(ax) for v in f.verts)
            ),
            cut_pt,
            axis,
        )
    # 6) 2 anillos de soporte alrededor del codo REAL (x=±0.425, ±2.6 cm del pivote) para punta/volumen limpio al doblar!
    for side, ua_n, fa_n in ((-1.0, "UpperArm.L", "Forearm.L"), (1.0, "UpperArm.R", "Forearm.R")):
        ua = arm_obj.data.bones[ua_n]
        fa = arm_obj.data.bones[fa_n]
        ua_ax = (ua.tail_local - ua.head_local).normalized()
        fa_ax = (fa.tail_local - fa.head_local).normalized()
        pt_pre  = ua.tail_local - ua_ax * 0.026
        pt_post = fa.head_local + fa_ax * 0.026
        for pt, ax in ((pt_pre, ua_ax), (pt_post, fa_ax)):
            clean_bisect_subset(
                lambda f, s=side, p=pt, a=ax: (
                    0.30 < (sum(v.co.x for v in f.verts) / len(f.verts)) * s < 0.56
                    and min((v.co - p).dot(a) for v in f.verts) < 0.0 < max((v.co - p).dot(a) for v in f.verts)
                ),
                pt,
                ax,
            )

    bmesh.ops.remove_doubles(bm, verts=bm.verts[:], dist=0.004)
    bmesh.ops.triangulate(bm, faces=bm.faces[:])
    bm.normal_update()
    bm.to_mesh(me)
    bm.free()
    me.update()

    # Re-pesar limpiamente codo (conservando volumen en ±2.6 cm del pivote real) + muñeca/mano/dedos!
    for side, sfx in ((-1.0, "L"), (1.0, "R")):
        ua_vg = mesh_obj.vertex_groups[f"UpperArm.{sfx}"]
        fa_vg = mesh_obj.vertex_groups[f"Forearm.{sfx}"]
        hd_vg = mesh_obj.vertex_groups.get(f"Hand.{sfx}") or mesh_obj.vertex_groups.new(name=f"Hand.{sfx}")
        fg_vg = mesh_obj.vertex_groups.get(f"Fingers.{sfx}") or mesh_obj.vertex_groups.new(name=f"Fingers.{sfx}")

        elbow_pt = arm_obj.data.bones[f"Forearm.{sfx}"].head_local.copy()
        elbow_ax = ((arm_obj.data.bones[f"UpperArm.{sfx}"].tail_local - arm_obj.data.bones[f"UpperArm.{sfx}"].head_local).normalized()
                    + (arm_obj.data.bones[f"Forearm.{sfx}"].tail_local - arm_obj.data.bones[f"Forearm.{sfx}"].head_local).normalized()).normalized()
        wrist_pt = Vector((side * 0.655, -0.020, 1.145))
        arm_axis = Vector((side * 0.80, 0.0, -0.60)).normalized()

        # 1) Pesos nítidos en codo (±2.6 cm alrededor de x=±0.425) para que bíceps y antebrazo no se aplasten
        for v in me.vertices:
            if not (0.28 < v.co.x * side < 0.625) or v.co.z < 0.90:
                continue
            ua_w = 0.0
            fa_w = 0.0
            for g in v.groups:
                if g.group == ua_vg.index:
                    ua_w = g.weight
                elif g.group == fa_vg.index:
                    fa_w = g.weight
            arm_tot = ua_w + fa_w
            if arm_tot < 0.5:
                continue
            se = (v.co - elbow_pt).dot(elbow_ax)
            if se <= -0.026:
                ua_vg.add([v.index], arm_tot, 'REPLACE')
                if fa_w > 0.0:
                    fa_vg.remove([v.index])
            elif se >= +0.026:
                fa_vg.add([v.index], arm_tot, 'REPLACE')
                if ua_w > 0.0:
                    ua_vg.remove([v.index])
            else:
                u = (se + 0.026) / 0.052
                t = u * u * (3.0 - 2.0 * u)
                ua_vg.add([v.index], arm_tot * (1.0 - t), 'REPLACE')
                fa_vg.add([v.index], arm_tot * t, 'REPLACE')

        # 2) Pesos suaves en muñeca (6 cm), palma+pulgar (`Hand`) y bloque de 4 dedos (`Fingers`)
        for v in me.vertices:
            if v.co.x * side < 0.625 or v.co.z < 0.90:
                continue
            s = (v.co - wrist_pt).dot(arm_axis)
            if s <= -0.028:
                continue
            # Transferir el peso que tenía en Forearm hacia Forearm/Hand/Fingers con transición ancha y suave en muñeca
            fa_w = 0.0
            for g in v.groups:
                if g.group == fa_vg.index:
                    fa_w = g.weight
                    break
            if fa_w < 1e-4:
                continue

            if s < 0.032:
                # Transición suave de 6 cm en la muñeca para cero quiebres bruscos
                u = (s + 0.028) / 0.060
                t = u * u * (3.0 - 2.0 * u)
                fa_vg.add([v.index], fa_w * (1.0 - t), 'REPLACE')
                hd_vg.add([v.index], fa_w * t, 'REPLACE')
            else:
                fa_vg.remove([v.index])
                # Pulgar (y > +0.029) permanece 100% en Hand para oponerse a los 4 dedos al empuñar el arma!
                if v.co.y > 0.029 or s <= 0.074:
                    hd_vg.add([v.index], fa_w, 'REPLACE')
                elif s < 0.108:
                    # Bisagra suave en los nudillos
                    u = (s - 0.074) / 0.034
                    t = u * u * (3.0 - 2.0 * u)
                    hd_vg.add([v.index], fa_w * (1.0 - t), 'REPLACE')
                    fg_vg.add([v.index], fa_w * t, 'REPLACE')
                else:
                    # Bloque de los 4 dedos 100% en Fingers
                    fg_vg.add([v.index], fa_w, 'REPLACE')

    arm_cuts = {}
    for side, ua_n, fa_n in ((-1.0, "UpperArm.L", "Forearm.L"), (1.0, "UpperArm.R", "Forearm.R")):
        ua = arm_obj.data.bones[ua_n]
        fa = arm_obj.data.bones[fa_n]
        arm_cuts[side] = (
            ua.head_local.lerp(ua.tail_local, 0.72), (ua.tail_local - ua.head_local).normalized(),
            fa.head_local.lerp(fa.tail_local, 0.85), (fa.tail_local - fa.head_local).normalized(),
        )

    me.materials.append(make_psx_material("Skin_Exposed",   imgs["skin"],   (0.92, 0.74, 0.62, 1.0), 0.88))
    me.materials.append(make_psx_material("Face_Photo",     imgs["face"],   (1.00, 1.00, 1.00, 1.0), 0.88))
    me.materials.append(make_psx_material("Outfit_Torso",   imgs["outfit"], (0.32, 0.45, 0.62, 1.0), 0.92))
    me.materials.append(make_psx_material("Outfit_Sleeves", imgs["outfit"], (0.32, 0.45, 0.62, 1.0), 0.92))
    me.materials.append(make_psx_material("Outfit_Lower",   imgs["outfit"], (0.24, 0.28, 0.36, 1.0), 0.92))
    me.materials.append(make_psx_material("Outfit_Legs",    imgs["outfit"], (0.24, 0.28, 0.36, 1.0), 0.92))
    me.materials.append(make_psx_material("Outfit_Boots",   imgs["outfit"], (0.18, 0.14, 0.12, 1.0), 0.90))

    if not me.uv_layers:
        me.uv_layers.new(name="UVMap")
    uv_data = me.uv_layers.active.data

    # Función auxiliar de UV lineal suave SIN mesetas de clamp (evita triángulos UV de área 0 -> tangentes NaN blancas en D3D12!)
    def safe_uv(u_raw: float, v_raw: float) -> tuple[float, float]:
        return (0.5 + 0.42 * math.tanh(u_raw), 0.5 + 0.42 * math.tanh(v_raw))

    face_count = 0
    for poly in me.polygons:
        poly.use_smooth = True
        vcos = [me.vertices[vi].co for vi in poly.vertices]
        c = sum(vcos, Vector((0.0, 0.0, 0.0))) / len(vcos)
        cx, cy, cz = c.x, c.y, c.z
        max_abs_x = max(abs(p.x) for p in vcos)
        min_z = min(p.z for p in vcos)
        n = poly.normal

        if min_z >= 1.500 and max_abs_x <= 0.095:
            if cz >= 1.555 and cy > 0.035 and n.y > 0.30:
                poly.material_index = MAT_FACE
                face_count += 1
                for li in poly.loop_indices:
                    p = me.vertices[me.loops[li].vertex_index].co
                    u = (0.082 - p.x) / 0.164
                    vt = (1.785 - p.z) / 0.235
                    uv_data[li].uv = (max(0.01, min(0.99, u)), 1.0 - max(0.01, min(0.99, vt)))
            else:
                poly.material_index = MAT_SKIN
                for li in poly.loop_indices:
                    p = me.vertices[me.loops[li].vertex_index].co
                    ang = math.atan2(p.x, -p.y) / math.pi
                    uv_data[li].uv = safe_uv(ang * 1.4, (p.z - 1.64) * 5.0)
            continue

        if abs(cx) > 0.24 and cz > 0.95:
            side = -1.0 if cx < 0.0 else 1.0
            sh_pt, sh_ax, wr_pt, wr_ax = arm_cuts[side]
            d_wrist = (c - wr_pt).dot(wr_ax)
            d_short = (c - sh_pt).dot(sh_ax)
            # Coordenada cilíndrica alrededor del eje del brazo -> NUNCA colapsa dos vértices al mismo UV!
            if d_wrist > 0.0:
                poly.material_index = MAT_SKIN
                for li in poly.loop_indices:
                    p = me.vertices[me.loops[li].vertex_index].co
                    uv_data[li].uv = safe_uv((abs(p.x) - 0.71) * 7.0, (p.y + 0.02) * 8.0 + (p.z - 1.08) * 3.0)
            elif d_short > 0.0:
                poly.material_index = MAT_SLEEVES
                for li in poly.loop_indices:
                    p = me.vertices[me.loops[li].vertex_index].co
                    uv_data[li].uv = safe_uv((p.y + 0.02) * 7.0 + (p.z - 1.22) * 2.5, (abs(p.x) - 0.50) * 5.0)
            else:
                poly.material_index = MAT_TORSO
                for li in poly.loop_indices:
                    p = me.vertices[me.loops[li].vertex_index].co
                    uv_data[li].uv = safe_uv((p.y + 0.02) * 7.0 + (p.z - 1.38) * 2.5, (abs(p.x) - 0.28) * 5.5)
            continue

        if cz >= 1.00:
            poly.material_index = MAT_TORSO
            for li in poly.loop_indices:
                p = me.vertices[me.loops[li].vertex_index].co
                uv_data[li].uv = safe_uv(p.x * 3.2 + p.y * 1.2, (p.z - 1.25) * 3.2)
            continue

        if cz < 0.165:
            poly.material_index = MAT_BOOTS
            for li in poly.loop_indices:
                p = me.vertices[me.loops[li].vertex_index].co
                uv_data[li].uv = safe_uv(p.y * 4.5 + p.x * 2.0, (p.z - 0.08) * 8.0)
            continue

        if cz < 0.535:
            poly.material_index = MAT_LEGS
            for li in poly.loop_indices:
                p = me.vertices[me.loops[li].vertex_index].co
                uv_data[li].uv = safe_uv(p.y * 6.0 + p.x * 2.5, (p.z - 0.35) * 4.5)
            continue

        poly.material_index = MAT_LOWER
        for li in poly.loop_indices:
            p = me.vertices[me.loops[li].vertex_index].co
            uv_data[li].uv = safe_uv(p.x * 3.8 + p.y * 1.8, (p.z - 0.76) * 4.0)

    print(f"[human] Malla soldada ({len(me.vertices)} verts, {len(me.polygons)} tris) + 7 superficies limpias (Face_Photo={face_count}).")

    # Shape Keys suaves sin doble abultamiento en costuras compartidas
    v_normals = [Vector((0.0, 0.0, 0.0)) for _ in me.vertices]
    for poly in me.polygons:
        for vi in poly.vertices:
            v_normals[vi] += poly.normal
    for vi in range(len(v_normals)):
        if v_normals[vi].length > 1e-6:
            v_normals[vi].normalize()

    v_mats: list[set[int]] = [set() for _ in me.vertices]
    for poly in me.polygons:
        for vi in poly.vertices:
            v_mats[vi].add(poly.material_index)

    mesh_obj.shape_key_add(name="Basis", from_mix=False)

    def add_clothing_sk(name: str, target_mats: set[int], amount: float, z_min: float = -1.0, z_max: float = 3.0,
                        exclude_mats: set[int] = None, exclude_factor: float = 0.25,
                        skip_mats: set[int] = None, keep_floor_z: bool = False, extra_z: float = 0.0):
        kb = mesh_obj.shape_key_add(name=name, from_mix=False)
        for vi, v in enumerate(me.vertices):
            mats = v_mats[vi]
            if not (mats & target_mats):
                continue
            if skip_mats and (mats & skip_mats):
                continue
            factor = exclude_factor if (exclude_mats and (mats & exclude_mats)) else 1.0
            if v.co.z < z_min or v.co.z > z_max:
                continue
            n = v_normals[vi].copy()
            if keep_floor_z and v.co.z < 0.015:
                n.z = max(0.0, n.z)
            delta = n * (amount * factor) + Vector((0.0, 0.0, extra_z * factor))
            if keep_floor_z and (v.co.z + delta.z) < 0.0:
                delta.z = -v.co.z
            kb.data[vi].co = v.co + delta

    add_clothing_sk("Outfit_Shirt",       {MAT_TORSO},              0.009, z_min=0.98, z_max=1.55, exclude_mats={MAT_SKIN},  exclude_factor=0.25)
    add_clothing_sk("Outfit_LongSleeves", {MAT_SLEEVES},            0.009, z_min=0.98, z_max=1.50, exclude_mats={MAT_SKIN},  exclude_factor=0.25, skip_mats={MAT_TORSO})
    add_clothing_sk("Outfit_Jacket",      {MAT_TORSO, MAT_SLEEVES}, 0.013, z_min=0.98, z_max=1.55, exclude_mats={MAT_SKIN},  exclude_factor=0.25, extra_z=-0.003)
    add_clothing_sk("Outfit_Shorts",      {MAT_LOWER},              0.010, z_min=0.52, z_max=1.02, exclude_mats={MAT_TORSO}, exclude_factor=0.35)
    add_clothing_sk("Outfit_LongPants",   {MAT_LEGS},               0.010, z_min=0.15, z_max=0.55, exclude_mats={MAT_BOOTS}, exclude_factor=0.35, skip_mats={MAT_LOWER})
    add_clothing_sk("Outfit_Boots",       {MAT_BOOTS},              0.009, z_min=0.00, z_max=0.18, exclude_mats={MAT_LEGS},  exclude_factor=0.75, keep_floor_z=True)

    me.update()
    print("[human] 6 Shape Keys de ropa suave añadidos sobre malla soldada (0 grietas).")


# =============================================================================
# 4. DOS PEINADOS AJUSTADOS AL CRÁNEO REAL (`Hair_Short`, `Hair_Medium`)
# =============================================================================
def build_conformed_hairstyle(
    style_name: str,
    body_obj: bpy.types.Object,
    hair_img: bpy.types.Image,
    hair_tint=(0.24, 0.17, 0.13, 1.0),
) -> bpy.types.Object:
    head_pts = [v.co for v in body_obj.data.vertices if v.co.z > 1.56]
    cx = 0.5 * (min(p.x for p in head_pts) + max(p.x for p in head_pts))
    cy = 0.5 * (min(p.y for p in head_pts) + max(p.y for p in head_pts))
    rx_head = 0.5 * (max(p.x for p in head_pts) - min(p.x for p in head_pts))
    ry_head = 0.5 * (max(p.y for p in head_pts) - min(p.y for p in head_pts))
    z_top = max(p.z for p in head_pts)

    bm = bmesh.new()
    uv_layer = bm.loops.layers.uv.new("UVMap")
    dvert_layer = bm.verts.layers.deform.new()

    mesh_data = bpy.data.meshes.new(f"{style_name}_Mesh")
    obj = bpy.data.objects.new(style_name, mesh_data)
    bpy.context.collection.objects.link(obj)
    head_vg = obj.vertex_groups.new(name="Head").index

    def hv(co: tuple[float, float, float]):
        v = bm.verts.new(Vector(co))
        v[dvert_layer][head_vg] = 1.0
        return v

    def hf(vs, uvs, smooth=True):
        if len(set(vs)) < 3:
            return None
        try:
            f = bm.faces.new(vs)
        except ValueError:
            return None
        f.smooth = smooth
        for l, uv in zip(f.loops, uvs):
            l[uv_layer].uv = uv
        return f

    ang8 = [math.radians(a) for a in (0, 45, 90, 135, 180, 225, 270, 315)]

    if style_name == "Hair_Short":
        rows = [
            (z_top - 0.112, rx_head + 0.012, ry_head + 0.011, [0.068, 0.050, -0.022, -0.052, -0.065, -0.052, -0.022, 0.050], [0.008, 0.004, 0.0, -0.005, -0.008, -0.005, 0.0, 0.004]),
            (z_top - 0.038, rx_head + 0.015, ry_head + 0.014, [0.008, 0.004,  0.000, -0.004, -0.006, -0.004,  0.000, 0.004], [0.008, 0.004, 0.0,  0.000, -0.002,  0.000, 0.0, 0.004]),
            (z_top + 0.008, rx_head * 0.72,  ry_head * 0.72,  [0.004, 0.002,  0.000,  0.000,  0.000,  0.000,  0.000, 0.002], [0.002, 0.000, 0.0,  0.000,  0.000,  0.000, 0.0, 0.000]),
        ]
        rings = []
        for zb, rx, ry, dzs, dys in rows:
            ring = []
            for ai, ang in enumerate(ang8):
                nx = -math.sin(ang)
                ny =  math.cos(ang)
                ring.append(hv((cx + nx * rx, cy + ny * ry + dys[ai], zb + dzs[ai])))
            rings.append(ring)

        for ri in range(len(rings) - 1):
            for ai in range(8):
                an = (ai + 1) % 8
                u0, u1 = ai / 8.0, (ai + 1) / 8.0
                v0, v1 = 0.15 + 0.35 * ri, 0.15 + 0.35 * (ri + 1)
                hf([rings[ri][ai], rings[ri + 1][ai], rings[ri + 1][an], rings[ri][an]], [(u0, v0), (u0, v1), (u1, v1), (u1, v0)], smooth=True)
        top_v = hv((cx, cy - 0.004, z_top + 0.022))
        for ai in range(8):
            an = (ai + 1) % 8
            hf([top_v, rings[-1][an], rings[-1][ai]], [(0.5, 0.92), (0.6, 0.85), (0.4, 0.85)], smooth=True)
        inner_c = hv((cx, cy, z_top - 0.05))
        for ai in range(8):
            an = (ai + 1) % 8
            hf([inner_c, rings[0][ai], rings[0][an]], [(0.5, 0.10), (0.4, 0.18), (0.6, 0.18)], smooth=False)
    else:
        rows = [
            (z_top - 0.135, rx_head + 0.018, ry_head + 0.016, [0.068, 0.048, -0.015, -0.055, -0.070, -0.055, -0.015, 0.082], [0.012, 0.008, 0.0, -0.008, -0.014, -0.008, 0.0, 0.010]),
            (z_top - 0.052, rx_head + 0.018, ry_head + 0.018, [0.006, 0.002,  0.000,  0.000,  0.000,  0.000,  0.000, 0.008], [0.010, 0.006, 0.0,  0.000,  0.000,  0.000, 0.0, 0.008]),
            (z_top + 0.006, rx_head * 0.78,  ry_head * 0.78,  [0.004, 0.002,  0.000,  0.000,  0.000,  0.000,  0.000, 0.004], [0.002, 0.000, 0.0,  0.000,  0.000,  0.000, 0.0, 0.000]),
        ]
        rings = []
        for zb, rx, ry, dzs, dys in rows:
            ring = []
            for ai, ang in enumerate(ang8):
                nx = -math.sin(ang)
                ny =  math.cos(ang)
                ring.append(hv((cx + nx * rx, cy + ny * ry + dys[ai], zb + dzs[ai])))
            rings.append(ring)

        for ri in range(len(rings) - 1):
            for ai in range(8):
                an = (ai + 1) % 8
                u0, u1 = ai / 8.0, (ai + 1) / 8.0
                v0, v1 = 0.15 + 0.35 * ri, 0.15 + 0.35 * (ri + 1)
                hf([rings[ri][ai], rings[ri + 1][ai], rings[ri + 1][an], rings[ri][an]], [(u0, v0), (u0, v1), (u1, v1), (u1, v0)], smooth=True)
        top_v = hv((cx, cy - 0.006, z_top + 0.026))
        for ai in range(8):
            an = (ai + 1) % 8
            hf([top_v, rings[-1][an], rings[-1][ai]], [(0.5, 0.92), (0.6, 0.85), (0.4, 0.85)], smooth=True)
        for ai in (0, 1, 3, 4, 5, 7):
            an = (ai + 1) % 8
            pa, pb = rings[0][ai].co, rings[0][an].co
            mid = (pa + pb) * 0.5
            tip = hv((cx + (mid.x - cx) * 1.04, mid.y + (0.006 if mid.y > cy else -0.008), mid.z - 0.036))
            hf([rings[0][ai], tip, rings[0][an]], [(0.2, 0.78), (0.5, 0.96), (0.8, 0.78)], smooth=False)
            hf([rings[0][an], tip, rings[0][ai]], [(0.8, 0.78), (0.5, 0.96), (0.2, 0.78)], smooth=False)

    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bmesh.ops.triangulate(bm, faces=bm.faces[:])
    bm.to_mesh(mesh_data)
    bm.free()

    mesh_data.materials.append(make_psx_material(f"{style_name}_Mat", hair_img, hair_tint, 0.88))
    mesh_data.update()
    print(f"[human] Peinado ajustado '{style_name}': {len(mesh_data.vertices)} verts, {len(mesh_data.polygons)} tris")
    return obj


# =============================================================================
# 5. 6 ANIMACIONES LIMPIAS A 24 FPS (`idle`, `walk`, + 4 AK-47 CON IK 2-BONE)
# =============================================================================
def create_clean_human_animations(arm_obj: bpy.types.Object, body_obj: bpy.types.Object) -> None:
    if not arm_obj.animation_data:
        arm_obj.animation_data_create()

    def reset_pose():
        for pb in arm_obj.pose.bones:
            pb.rotation_mode = 'XYZ'
            pb.rotation_euler = Euler((0.0, 0.0, 0.0), 'XYZ')
            pb.location = Vector((0.0, 0.0, 0.0))

    def key_arm_pose(bname: str, frame: int, world_deg=(0.0, 0.0, 0.0), world_loc=(0.0, 0.0, 0.0)):
        pb = arm_obj.pose.bones[bname]
        pb.rotation_mode = 'XYZ'
        rot_arm = Euler((math.radians(world_deg[0]), math.radians(world_deg[1]), math.radians(world_deg[2])), 'XYZ').to_matrix()
        bm_rot = pb.bone.matrix_local.to_3x3()
        local_rot = bm_rot.inverted() @ rot_arm @ bm_rot
        pb.rotation_euler = local_rot.to_euler('XYZ')
        pb.location = bm_rot.inverted() @ Vector(world_loc)
        pb.keyframe_insert(data_path="rotation_euler", frame=frame)
        pb.keyframe_insert(data_path="location", frame=frame)

    def key_arm_limb(bname: str, frame: int, swing_x_deg: float, drop_y_deg: float, twist_z_deg: float = 0.0):
        pb = arm_obj.pose.bones[bname]
        pb.rotation_mode = 'XYZ'
        m_drop  = Matrix.Rotation(math.radians(drop_y_deg), 3, 'Y')
        m_swing = Matrix.Rotation(math.radians(swing_x_deg), 3, 'X')
        m_twist = Matrix.Rotation(math.radians(twist_z_deg), 3, 'Z')
        rot_arm = m_swing @ m_twist @ m_drop
        bm_rot = pb.bone.matrix_local.to_3x3()
        pb.rotation_euler = (bm_rot.inverted() @ rot_arm @ bm_rot).to_euler('XYZ')
        pb.location = Vector((0.0, 0.0, 0.0))
        pb.keyframe_insert(data_path="rotation_euler", frame=frame)
        pb.keyframe_insert(data_path="location", frame=frame)

    def key_forearm_flex(bname: str, frame: int, flex_x_deg: float, parent_drop_y_deg: float, tuck_y_deg: float = 0.0):
        pb = arm_obj.pose.bones[bname]
        pb.rotation_mode = 'XYZ'
        m_drop = Matrix.Rotation(math.radians(parent_drop_y_deg), 3, 'Y')
        m_flex = Matrix.Rotation(math.radians(flex_x_deg), 3, 'X')
        m_tuck = Matrix.Rotation(math.radians(tuck_y_deg), 3, 'Y')
        rot_arm = m_drop.inverted() @ (m_flex @ m_tuck) @ m_drop
        bm_rot = pb.bone.matrix_local.to_3x3()
        pb.rotation_euler = (bm_rot.inverted() @ rot_arm @ bm_rot).to_euler('XYZ')
        pb.location = Vector((0.0, 0.0, 0.0))
        pb.keyframe_insert(data_path="rotation_euler", frame=frame)
        pb.keyframe_insert(data_path="location", frame=frame)

    def key_fingers_curl(side: float, frame: int, curl_deg: float):
        """Dobla el bloque de 4 dedos (`Fingers.L/R`) hacia la palma alrededor del eje de nudillos."""
        sfx = "R" if side > 0 else "L"
        bname = f"Fingers.{sfx}"
        pb = arm_obj.pose.bones[bname]
        pb.rotation_mode = 'XYZ'
        b = pb.bone
        f_axis_rest = (b.tail_local - b.head_local).normalized()
        palm_rest = Vector((-0.60 * side, 0.0, -0.80)).normalized()
        palm_rest = (palm_rest - f_axis_rest * palm_rest.dot(f_axis_rest)).normalized()
        # axis = f_axis x palm -> rotar +curl_deg mueve f_axis exactamente hacia +palm_rest para ambos lados!
        hinge_rest = f_axis_rest.cross(palm_rest).normalized()
        rot_arm = Matrix.Rotation(math.radians(curl_deg), 3, hinge_rest)
        bm_rot = b.matrix_local.to_3x3()
        pb.rotation_euler = (bm_rot.inverted() @ rot_arm @ bm_rot).to_euler('XYZ')
        pb.location = Vector((0.0, 0.0, 0.0))
        pb.keyframe_insert(data_path="rotation_euler", frame=frame)
        pb.keyframe_insert(data_path="location", frame=frame)

    def key_hand_neutral(sfx: str, frame: int):
        pb = arm_obj.pose.bones[f"Hand.{sfx}"]
        pb.rotation_mode = 'XYZ'
        pb.rotation_euler = Euler((0.0, 0.0, 0.0), 'XYZ')
        pb.location = Vector((0.0, 0.0, 0.0))
        pb.keyframe_insert(data_path="rotation_euler", frame=frame)
        pb.keyframe_insert(data_path="location", frame=frame)

    def eval_min_z_at_current_pose() -> float:
        deps = bpy.context.evaluated_depsgraph_get()
        deps.update()
        ev_obj = body_obj.evaluated_get(deps)
        ev_me = ev_obj.to_mesh()
        mz = min((ev_obj.matrix_world @ v.co).z for v in ev_me.vertices)
        ev_obj.to_mesh_clear()
        return mz

    def auto_ground_hips(frame: int, target_min_z: float = 0.0) -> float:
        bpy.context.scene.frame_set(frame)
        mz = eval_min_z_at_current_pose()
        corr_z = target_min_z - mz
        if abs(corr_z) > 1e-4:
            pb = arm_obj.pose.bones["Hips"]
            bm_rot = pb.bone.matrix_local.to_3x3()
            pb.location = pb.location + (bm_rot.inverted() @ Vector((0.0, 0.0, corr_z)))
            pb.keyframe_insert(data_path="location", frame=frame)
        return eval_min_z_at_current_pose()

    def build_action(name: str, frame_end: int, fn):
        act = bpy.data.actions.new(name=name)
        arm_obj.animation_data.action = act
        reset_pose()
        fn(frame_end)
        if hasattr(act, "fcurves"):
            for fc in act.fcurves:
                for kp in fc.keyframe_points:
                    kp.interpolation = 'BEZIER'
                    kp.handle_left_type = 'AUTO_CLAMPED'
                    kp.handle_right_type = 'AUTO_CLAMPED'
        track = arm_obj.animation_data.nla_tracks.new()
        track.name = name
        track.strips.new(name, 0, act)
        arm_obj.animation_data.action = None
        print(f"[human] Acción limpia '{name}' creada (frames 0..{frame_end})")

    # 1. IDLE (0..32 @ 24 FPS)
    def anim_idle(end_f: int):
        frames = list(range(0, end_f, 4)) + [end_f]
        for f in frames:
            t = (f / float(end_f)) * math.tau
            br = math.sin(t)
            reset_pose()
            key_arm_pose("Hips",  f, world_deg=(0.0, br * 0.6, br * 1.0), world_loc=(0.0, 0.0, 0.0))
            key_arm_pose("Chest", f, world_deg=(-1.0 - br * 1.2, -br * 0.6, -br * 1.0))
            key_arm_pose("Head",  f, world_deg=(1.0 + math.sin(t * 2.0) * 1.2, 0.0, br * 3.5))
            key_arm_pose("Thigh.L", f, world_deg=(2.0, -4.5, 0.0))
            key_arm_pose("Shin.L",  f, world_deg=(-4.0, 2.0, 0.0))
            key_arm_pose("Foot.L",  f, world_deg=(2.0, 2.5, 0.0))
            key_arm_pose("Thigh.R", f, world_deg=(2.0,  4.5, 0.0))
            key_arm_pose("Shin.R",  f, world_deg=(-4.0,-2.0, 0.0))
            key_arm_pose("Foot.R",  f, world_deg=(2.0, -2.5, 0.0))
            key_arm_limb("Clavicle.L", f, 0.0, -4.0 - br * 0.8)
            key_arm_limb("UpperArm.L", f, 2.0 + br * 1.0, -47.0, 3.0)
            key_forearm_flex("Forearm.L", f, 12.0 + br * 2.0, -47.0, -2.0)
            key_hand_neutral("L", f)
            key_fingers_curl(-1.0, f, 22.0 + br * 3.0)
            key_arm_limb("Clavicle.R", f, 0.0,  4.0 + br * 0.8)
            key_arm_limb("UpperArm.R", f, 2.0 + br * 1.0,  47.0, -3.0)
            key_forearm_flex("Forearm.R", f, 12.0 + br * 2.0,  47.0,  2.0)
            key_hand_neutral("R", f)
            key_fingers_curl(+1.0, f, 22.0 + br * 3.0)
            key_arm_pose("WeaponSocket.R", f, world_deg=(0.0, 0.0, 0.0), world_loc=(0.0, 0.0, 0.0))
            auto_ground_hips(f, 0.0)
    build_action("idle", 32, anim_idle)

    # 2. WALK (0..24 @ 24 FPS)
    def anim_walk(end_f: int):
        walk_keys = [
            (0,  -0.008, -7.0,  2.2,  9.5,  +27.0,  -5.0, +13.0,  -21.0, -15.0, -18.0,  -22.0, 12.0,  +26.0, 32.0),
            (3,  -0.020, -4.0,  3.5,  5.5,  +16.0, -17.0,  +1.0,  -12.0, -44.0, -14.0,  -14.0, 15.0,  +18.0, 26.0),
            (6,  -0.024,  0.0,  2.8,  0.0,   +1.0,  -4.0,  +2.0,  +14.0, -52.0,  -5.0,   -1.0, 18.0,   +2.0, 18.0),
            (9,  -0.010, +5.0,  0.5, -6.5,  -14.0,  -6.0, -12.0,  +28.0, -14.0,  +7.0,  +16.0, 24.0,  -15.0, 12.0),
            (12, +0.008, +7.0, -2.2, -9.5,  -21.0, -15.0, -18.0,  +27.0,  -5.0, +13.0,  +26.0, 32.0,  -22.0, 12.0),
            (15, +0.020, +4.0, -3.5, -5.5,  -12.0, -44.0, -14.0,  +16.0, -17.0,  +1.0,  +18.0, 26.0,  -14.0, 15.0),
            (18, +0.024,  0.0, -2.8,  0.0,  +14.0, -52.0,  -5.0,   +1.0,  -4.0,  +2.0,   +2.0, 18.0,   -1.0, 18.0),
            (21, +0.010, -5.0, -0.5, +6.5,  +28.0, -14.0,  +7.0,  -14.0,  -6.0, -12.0,  -15.0, 12.0,  +16.0, 24.0),
            (24, -0.008, -7.0,  2.2,  9.5,  +27.0,  -5.0, +13.0,  -21.0, -15.0, -18.0,  -22.0, 12.0,  +26.0, 32.0),
        ]
        min_zs = []
        for (f, hx, hyaw, hroll, cyaw, th_l, sh_l, ft_l, th_r, sh_r, ft_r, ua_l, fa_l, ua_r, fa_r) in walk_keys:
            reset_pose()
            key_arm_pose("Hips", f, world_deg=(-2.0, hroll, hyaw), world_loc=(hx, 0.0, 0.0))
            key_arm_pose("Chest", f, world_deg=(-2.0, -hroll * 1.1, cyaw))
            key_arm_pose("Head", f, world_deg=(4.0, hroll * 0.3, -cyaw * 0.75))

            key_arm_pose("Thigh.L", f, world_deg=(th_l, -3.0, 0.0))
            key_arm_pose("Shin.L",  f, world_deg=(sh_l,  1.5, 0.0))
            key_arm_pose("Foot.L",  f, world_deg=(ft_l,  1.5, 0.0))

            key_arm_pose("Thigh.R", f, world_deg=(th_r,  3.0, 0.0))
            key_arm_pose("Shin.R",  f, world_deg=(sh_r, -1.5, 0.0))
            key_arm_pose("Foot.R",  f, world_deg=(ft_r, -1.5, 0.0))

            key_arm_limb("Clavicle.L", f, 0.0, -4.0,  cyaw * 0.25)
            key_arm_limb("UpperArm.L", f, ua_l, -48.0, 3.0)
            key_forearm_flex("Forearm.L", f, fa_l, -48.0, -2.0)
            key_hand_neutral("L", f)
            key_fingers_curl(-1.0, f, 24.0)

            key_arm_limb("Clavicle.R", f, 0.0,  4.0,  cyaw * 0.25)
            key_arm_limb("UpperArm.R", f, ua_r,  48.0, -3.0)
            key_forearm_flex("Forearm.R", f, fa_r,  48.0,  2.0)
            key_hand_neutral("R", f)
            key_fingers_curl(+1.0, f, 24.0)
            key_arm_pose("WeaponSocket.R", f, world_deg=(0.0, 0.0, 0.0), world_loc=(0.0, 0.0, 0.0))

            mz_after = auto_ground_hips(f, 0.0)
            min_zs.append((f, round(mz_after, 4)))
        print(f"[human] Walk auto-grounded min_z por keyframe: {min_zs}")
    build_action("walk", 24, anim_walk)

    # =========================================================================
    # ANIMACIONES DE AK-47 CON IK ANATÓMICO SIN DISLOCACIÓN NI TORSIÓN DE MUÑECA
    # =========================================================================
    # Objetivos exactos en el AK-47 (relativos al pistol grip 0,0,0):
    # - Guardamano de madera ADELANTE del cargador curvo (y=0.340), acunado por debajo (z=0.016) sin asomar dedos arriba!
    AK47_HANDGUARD_LOCAL = Vector((-0.024, 0.340, 0.016))
    AK47_RHAND_OFFSET    = Vector((+0.016, -0.020, -0.032))
    PALM_DIST_FROM_WRIST = 0.052

    def clamp_dir_cone(vec: Vector, ref_dir: Vector, max_deg: float) -> Vector:
        """Limita `vec` para que nunca se desvíe más de `max_deg` respecto a `ref_dir` (evita muñecas dislocadas!)."""
        v = vec.normalized()
        r = ref_dir.normalized()
        dot = max(-1.0, min(1.0, r.dot(v)))
        ang = math.acos(dot)
        max_rad = math.radians(max_deg)
        if ang <= max_rad or ang < 1e-5:
            return v
        axis = r.cross(v)
        if axis.length < 1e-6:
            return r
        return (Matrix.Rotation(max_rad, 3, axis.normalized()) @ r).normalized()

    def slerp_unit_around_axis(v0: Vector, v1: Vector, axis: Vector, frac: float, max_deg: float = 65.0) -> Vector:
        """Interpola `v0 -> v1` alrededor de `axis` limitando el giro anatómico máximo a `max_deg`."""
        a = axis.normalized()
        p0 = (v0 - a * v0.dot(a)).normalized()
        p1 = (v1 - a * v1.dot(a))
        if p1.length < 1e-5:
            return p0
        p1.normalize()
        # Ángulo con signo de p0 a p1 alrededor de `a`
        sin_t = a.dot(p0.cross(p1))
        cos_t = max(-1.0, min(1.0, p0.dot(p1)))
        ang = math.atan2(sin_t, cos_t)
        max_rad = math.radians(max_deg)
        ang_clamped = max(-max_rad, min(max_rad, ang))
        return (Matrix.Rotation(ang_clamped * frac, 3, a) @ p0).normalized(), (Matrix.Rotation(ang_clamped, 3, a) @ p0).normalized()

    def set_bone_world_matrix(bname: str, frame: int, desired_world_rot3: Matrix, desired_head_world: Vector = None):
        bpy.context.view_layer.update()
        pb = arm_obj.pose.bones[bname]
        pb.rotation_mode = 'XYZ'
        if pb.parent is not None:
            m_parent_delta = pb.parent.matrix.to_3x3() @ pb.parent.bone.matrix_local.to_3x3().inverted()
            m_rest_under_parent = m_parent_delta @ pb.bone.matrix_local.to_3x3()
        else:
            m_rest_under_parent = pb.bone.matrix_local.to_3x3()
        r_local = m_rest_under_parent.inverted() @ desired_world_rot3
        pb.rotation_euler = r_local.to_euler('XYZ')
        if desired_head_world is not None:
            pb.location = Vector((0.0, 0.0, 0.0))
            bpy.context.view_layer.update()
            err_world = desired_head_world - pb.head
            pb.location = m_rest_under_parent.inverted() @ err_world
        else:
            pb.location = Vector((0.0, 0.0, 0.0))
        pb.keyframe_insert(data_path="rotation_euler", frame=frame)
        pb.keyframe_insert(data_path="location", frame=frame)

    def solve_arm_ik_to_target(
        side: float,
        frame: int,
        target_palm: Vector,
        pole_hint: Vector,
        hand_fwd_hint: Vector,
        hand_palm_normal: Vector,
        finger_curl_deg: float = 70.0,
    ):
        """
        IK anatómico acoplado (UpperArm -> Forearm -> Hand -> Fingers):
        1. `Hand` se limita a <= 14° de desviación respecto a `Forearm` -> CERO muñecas quebradas/dislocadas!
        2. La pronación/supinación se calcula con el MISMO marco de palma (`palm_rest`) para ambos lados
           y se reparte suavemente 65% en `Forearm` + 35% en `Hand` (tope anatómico 62°) -> CERO torsión!
        """
        sfx = "R" if side > 0 else "L"
        ua_name = f"UpperArm.{sfx}"
        fa_name = f"Forearm.{sfx}"
        hd_name = f"Hand.{sfx}"

        bpy.context.view_layer.update()
        pb_ua = arm_obj.pose.bones[ua_name]
        pb_fa = arm_obj.pose.bones[fa_name]
        b_ua = pb_ua.bone
        b_fa = pb_fa.bone
        b_hd = arm_obj.data.bones[hd_name]

        shoulder = pb_ua.head.copy()
        l1 = (b_ua.tail_local - b_ua.head_local).length
        l2 = (b_fa.tail_local - b_fa.head_local).length

        # Estimación inicial de muñeca usando hand_fwd_hint suave, luego refinamos para que muñeca quede casi recta
        h_init = hand_fwd_hint.normalized()
        for _pass in range(2):
            target_wrist = target_palm - h_init * PALM_DIST_FROM_WRIST
            d_vec = target_wrist - shoulder
            d = max(abs(l1 - l2) + 0.020, min(l1 + l2 - 0.006, d_vec.length))
            dir_st = d_vec.normalized()

            cos_a = max(-1.0, min(1.0, (l1 * l1 + d * d - l2 * l2) / (2.0 * l1 * d)))
            sin_a = math.sqrt(max(0.0, 1.0 - cos_a * cos_a))
            perp = pole_hint - dir_st * pole_hint.dot(dir_st)
            if perp.length < 1e-5:
                perp = Vector((0.0, 0.0, -1.0)) - dir_st * (-dir_st.z)
            perp.normalize()

            elbow = shoulder + dir_st * (l1 * cos_a) + perp * (l1 * sin_a)
            u1 = (elbow - shoulder).normalized()
            u2 = (target_wrist - elbow).normalized()
            # Limitar desviación de muñeca a máximo 14° respecto al antebrazo real `u2`!
            h_init = clamp_dir_cone(hand_fwd_hint, u2, 14.0)

        h_fwd = h_init

        # 1) UpperArm: pliegue interno del codo alineado exactamente al plano de flexión (0 torsión de hombro/codo)
        crease_rest = Vector((0.0, 1.0, 0.0))
        ua_axis_rest = (b_ua.tail_local - b_ua.head_local).normalized()
        ua_c_rest = (crease_rest - ua_axis_rest * crease_rest.dot(ua_axis_rest)).normalized()
        b_ua_rest = Matrix((ua_axis_rest, ua_c_rest, ua_axis_rest.cross(ua_c_rest))).transposed()

        ua_c_ik = u2 - u1 * u2.dot(u1)
        if ua_c_ik.length < 1e-4:
            ua_c_ik = -perp
        ua_c_ik.normalize()
        b_ua_ik = Matrix((u1, ua_c_ik, u1.cross(ua_c_ik))).transposed()
        r_ua_delta = b_ua_ik @ b_ua_rest.inverted()
        set_bone_world_matrix(ua_name, frame, r_ua_delta @ b_ua.matrix_local.to_3x3())

        # 2) Forearm + Hand: marco unificado de palma `palm_rest = (-0.60*side, 0, -0.80)` (cero error de signo L/R!)
        fa_axis_rest = (b_fa.tail_local - b_fa.head_local).normalized()
        fa_palm_rest = Vector((-0.60 * side, 0.0, -0.80)).normalized()
        fa_palm_rest = (fa_palm_rest - fa_axis_rest * fa_palm_rest.dot(fa_axis_rest)).normalized()
        b_fa_rest = Matrix((fa_axis_rest, fa_palm_rest, fa_axis_rest.cross(fa_palm_rest))).transposed()

        # Normal de palma con 0° de torsión en el codo: exactamente `(-side) * (u2 x fa_c_zero)`
        fa_c_zero = (-u1) - u2 * (-u1).dot(u2)
        if fa_c_zero.length < 1e-4:
            fa_c_zero = ua_c_ik
        fa_c_zero.normalize()
        n_fa_zero = ((-side) * u2.cross(fa_c_zero)).normalized()

        # Repartir supinación/pronación suavemente:
        # En brazo izq (soporte) 65% en antebrazo + 35% en muñeca; en brazo der (gatillo) 25% para 0 pellizco en codo!
        fa_frac = 0.65 if side < 0 else 0.25
        fa_palm_ik, hd_palm_clamped_on_u2 = slerp_unit_around_axis(n_fa_zero, hand_palm_normal, u2, frac=fa_frac, max_deg=62.0)
        b_fa_ik = Matrix((u2, fa_palm_ik, u2.cross(fa_palm_ik))).transposed()
        r_fa_delta = b_fa_ik @ b_fa_rest.inverted()
        set_bone_world_matrix(fa_name, frame, r_fa_delta @ b_fa.matrix_local.to_3x3())

        # 3) Hand: continúa la línea natural de Forearm (<= 14°) y completa el 35% restante del giro de palma
        hd_axis_rest = (b_hd.tail_local - b_hd.head_local).normalized()
        hd_palm_rest = Vector((-0.60 * side, 0.0, -0.80)).normalized()
        hd_palm_rest = (hd_palm_rest - hd_axis_rest * hd_palm_rest.dot(hd_axis_rest)).normalized()
        b_hd_rest = Matrix((hd_axis_rest, hd_palm_rest, hd_axis_rest.cross(hd_palm_rest))).transposed()

        # Transportar `hd_palm_clamped_on_u2` del eje `u2` al eje cercano `h_fwd` (<=14°) sin introducir giro extra
        q_bend = u2.rotation_difference(h_fwd).to_matrix()
        p_n = (q_bend @ hd_palm_clamped_on_u2)
        p_n = (p_n - h_fwd * p_n.dot(h_fwd)).normalized()
        b_hd_ik = Matrix((h_fwd, p_n, h_fwd.cross(p_n))).transposed()
        r_hd_delta = b_hd_ik @ b_hd_rest.inverted()
        set_bone_world_matrix(hd_name, frame, r_hd_delta @ b_hd.matrix_local.to_3x3())

        # 4) Flexión articulada de los 4 dedos (`Fingers.L/R`) envolviendo el arma
        key_fingers_curl(side, frame, finger_curl_deg)

    def pose_ak47_upper_body_and_hands(
        frame: int,
        gun_offset_from_r_shoulder: Vector,
        gun_rot_deg: tuple[float, float, float],
        chest_deg: tuple[float, float, float],
        head_deg: tuple[float, float, float],
        clav_l_deg: tuple[float, float, float] = (0.0, -3.0, +10.0),
        clav_r_deg: tuple[float, float, float] = (0.0, +3.0, -4.0),
        left_target_world: Vector = None,
        left_pole_hint: Vector = None,
        left_roll_deg: float = 0.0,
        right_pole_hint: Vector = None,
        left_hand_fwd_world: Vector = None,
        left_palm_normal_world: Vector = None,
        left_curl_deg: float = 82.0,
        right_curl_deg: float = 76.0,
    ):
        key_arm_pose("Chest", frame, world_deg=chest_deg)
        key_arm_pose("Head", frame, world_deg=head_deg)
        key_arm_pose("Clavicle.L", frame, world_deg=clav_l_deg)
        key_arm_pose("Clavicle.R", frame, world_deg=clav_r_deg)
        bpy.context.view_layer.update()

        s_r = arm_obj.pose.bones["UpperArm.R"].head.copy()
        r_gun = Euler(
            (math.radians(gun_rot_deg[0]), math.radians(gun_rot_deg[1]), math.radians(gun_rot_deg[2])),
            'XYZ',
        ).to_matrix()

        p_grip = s_r + gun_offset_from_r_shoulder
        p_rhand = p_grip + (r_gun @ AK47_RHAND_OFFSET)
        p_left = left_target_world if left_target_world is not None else (p_grip + (r_gun @ AK47_HANDGUARD_LOCAL))

        # Mano derecha: sigue naturalmente la subida del antebrazo hacia el pistol grip (codo natural ~95°, muñeca recta!)
        r_hand_fwd = r_gun @ Vector((-0.16, +0.86, +0.48)).normalized()
        r_palm_n   = r_gun @ Vector((-0.96, +0.10, +0.25)).normalized()
        solve_arm_ik_to_target(
            side=+1.0,
            frame=frame,
            target_palm=p_rhand,
            pole_hint=right_pole_hint if right_pole_hint is not None else Vector((+0.56, -0.22, -0.80)),
            hand_fwd_hint=r_hand_fwd,
            hand_palm_normal=r_palm_n,
            finger_curl_deg=right_curl_deg,
        )

        # Mano izquierda: adelante del cargador, acunando directamente debajo de la madera del guardamano!
        l_hand_fwd = left_hand_fwd_world if left_hand_fwd_world is not None else (r_gun @ Vector((+0.44, +0.88, +0.16)).normalized())
        l_palm_n   = left_palm_normal_world if left_palm_normal_world is not None else (r_gun @ Vector((+0.62, -0.12, +0.78)).normalized())
        solve_arm_ik_to_target(
            side=-1.0,
            frame=frame,
            target_palm=p_left,
            pole_hint=left_pole_hint if left_pole_hint is not None else Vector((-0.42, -0.10, -0.90)),
            hand_fwd_hint=l_hand_fwd,
            hand_palm_normal=l_palm_n,
            finger_curl_deg=left_curl_deg,
        )
        ws_rest_rot = arm_obj.data.bones["WeaponSocket.R"].matrix_local.to_3x3()
        set_bone_world_matrix("WeaponSocket.R", frame, r_gun @ ws_rest_rot, desired_head_world=p_grip)
        return s_r, p_grip, r_gun

    # Culata apoyada firme en el hombro derecho con ángulo natural de codo (~95°, sin aplastar el antebrazo)
    AK_BASE_OFFSET = Vector((-0.056, +0.360, -0.072))

    # 3. RIFLE_AIM (0..24 @ 24 FPS)
    def anim_rifle_aim(end_f: int):
        for f in range(0, end_f + 1, 4):
            t = (f / float(end_f)) * math.tau
            br = math.sin(t)
            reset_pose()
            key_arm_pose("Hips", f, world_deg=(-2.0, 0.0, -14.0), world_loc=(0.0, 0.0, 0.0))
            key_arm_pose("Thigh.L", f, world_deg=(+15.0, -3.5, +6.0))
            key_arm_pose("Shin.L",  f, world_deg=(-18.0,  1.5,  0.0))
            key_arm_pose("Foot.L",  f, world_deg=( +3.0,  2.0,  0.0))

            key_arm_pose("Thigh.R", f, world_deg=(-13.0,  4.0, -8.0))
            key_arm_pose("Shin.R",  f, world_deg=(-14.0, -2.0,  0.0))
            key_arm_pose("Foot.R",  f, world_deg=(+27.0, -2.0,  0.0))

            pose_ak47_upper_body_and_hands(
                frame=f,
                gun_offset_from_r_shoulder=AK_BASE_OFFSET + Vector((0.0, 0.0, br * 0.004)),
                gun_rot_deg=(br * 0.45, 0.0, 0.0),
                chest_deg=(-5.0 - br * 0.7, 0.0, -14.0),
                # Cabeza ligeramente inclinada hacia la culata (-3° pitch, +8° roll hacia derecha, +26° yaw al frente)
                head_deg=(-3.0 + br * 0.5, +8.0, +26.0),
            )
            auto_ground_hips(f, 0.0)
    build_action("rifle_aim", 24, anim_rifle_aim)

    def eval_tactical_walk_legs(phase_rad: float):
        s = math.sin(phase_rad)
        c = math.cos(phase_rad)
        s2 = math.sin(2.0 * phase_rad)
        c2 = math.cos(2.0 * phase_rad)

        def leg_angles(p: float):
            th = +22.0 * math.cos(p) + 4.0 * math.sin(p) + 3.0
            swing_bump = max(0.0, math.sin(p - 0.85 * math.pi)) ** 1.6
            stance_abs = max(0.0, math.sin(p + 0.15 * math.pi)) ** 2.0
            sh = -8.0 - 44.0 * swing_bump - 14.0 * stance_abs
            ft = +11.0 * math.cos(p + 0.15) - 12.0 * max(0.0, -math.cos(p - 0.25))
            return th, sh, ft

        th_l, sh_l, ft_l = leg_angles(phase_rad)
        th_r, sh_r, ft_r = leg_angles(phase_rad + math.pi)
        hx = -0.018 * s
        hroll = +2.2 * s
        hyaw = -10.0 - 5.0 * c
        bob_z = 0.008 * (-c2)
        sway_yaw = 1.1 * s
        return hx, hroll, hyaw, bob_z, sway_yaw, (th_l, sh_l, ft_l), (th_r, sh_r, ft_r), s2

    # 4. RIFLE_WALK (0..24 @ 24 FPS)
    def anim_rifle_walk(end_f: int):
        min_zs = []
        for f in range(0, end_f + 1, 2):
            phase = (f / float(end_f)) * math.tau
            hx, hroll, hyaw, bob_z, sway_yaw, leg_l, leg_r, s2 = eval_tactical_walk_legs(phase)
            reset_pose()

            key_arm_pose("Hips", f, world_deg=(-3.0, hroll, hyaw), world_loc=(hx, 0.0, 0.0))
            key_arm_pose("Thigh.L", f, world_deg=(leg_l[0], -3.0, 0.0))
            key_arm_pose("Shin.L",  f, world_deg=(leg_l[1],  1.5, 0.0))
            key_arm_pose("Foot.L",  f, world_deg=(leg_l[2],  1.5, 0.0))

            key_arm_pose("Thigh.R", f, world_deg=(leg_r[0],  3.0, 0.0))
            key_arm_pose("Shin.R",  f, world_deg=(leg_r[1], -1.5, 0.0))
            key_arm_pose("Foot.R",  f, world_deg=(leg_r[2], -1.5, 0.0))

            chest_yaw = -26.0 - hyaw
            pose_ak47_upper_body_and_hands(
                frame=f,
                gun_offset_from_r_shoulder=AK_BASE_OFFSET + Vector((0.0, 0.0, bob_z)),
                gun_rot_deg=(0.8 * s2, -hroll * 0.35, sway_yaw),
                chest_deg=(-5.0, -hroll * 1.0, chest_yaw),
                head_deg=(-2.5, +7.5 + hroll * 0.25, +24.5),
            )
            mz = auto_ground_hips(f, 0.0)
            min_zs.append((f, round(mz, 4)))
        print(f"[human] Rifle_Walk auto-grounded min_z: {min_zs[:5]}...")
    build_action("rifle_walk", 24, anim_rifle_walk)

    RECOIL_ENV = [
        ( 0.000,  0.000,   0.0,  0.0,  0.0),
        (-0.048, +0.017, +10.5, -1.5, +4.4),
        (-0.038, +0.013,  +8.0, -1.1, +3.4),
        (-0.022, +0.006,  +4.2, -0.5, +1.8),
        (-0.009, +0.002,  +1.4, -0.2, +0.6),
        (-0.003, -0.001,  -0.7, +0.1, -0.3),
        (-0.001,  0.000,  -0.2,  0.0, -0.1),
        ( 0.000,  0.000,   0.0,  0.0,  0.0),
        ( 0.000,  0.000,   0.0,  0.0,  0.0),
    ]

    # 5. RIFLE_FIRE (0..8 @ 24 FPS)
    def anim_rifle_fire(end_f: int):
        for f in range(0, end_f + 1):
            ky, kz, kp, kyw, cp = RECOIL_ENV[f]
            reset_pose()
            key_arm_pose("Hips", f, world_deg=(-2.0 + cp * 0.25, 0.0, -14.0), world_loc=(0.0, ky * 0.25, 0.0))
            key_arm_pose("Thigh.L", f, world_deg=(+15.0, -3.5, +6.0))
            key_arm_pose("Shin.L",  f, world_deg=(-18.0,  1.5,  0.0))
            key_arm_pose("Foot.L",  f, world_deg=( +3.0,  2.0,  0.0))

            key_arm_pose("Thigh.R", f, world_deg=(-13.0,  4.0, -8.0))
            key_arm_pose("Shin.R",  f, world_deg=(-14.0, -2.0,  0.0))
            key_arm_pose("Foot.R",  f, world_deg=(+27.0, -2.0,  0.0))

            pose_ak47_upper_body_and_hands(
                frame=f,
                gun_offset_from_r_shoulder=AK_BASE_OFFSET + Vector((0.0, ky, kz)),
                gun_rot_deg=(kp, kp * 0.12, kyw),
                chest_deg=(-5.0 + cp, 0.0, -14.0 + kyw * 0.8),
                head_deg=(-3.0 + cp * 0.35, +8.0, +26.0 - kyw * 0.5),
            )
            auto_ground_hips(f, 0.0)
    build_action("rifle_fire", 8, anim_rifle_fire)

    # 6. RIFLE_WALK_FIRE (0..24 @ 24 FPS)
    def anim_rifle_walk_fire(end_f: int):
        for f in range(0, end_f + 1):
            phase = (f / float(end_f)) * math.tau
            hx, hroll, hyaw, bob_z, sway_yaw, leg_l, leg_r, s2 = eval_tactical_walk_legs(phase)
            ky, kz, kp, kyw, cp = RECOIL_ENV[f % 8]
            reset_pose()

            key_arm_pose("Hips", f, world_deg=(-3.0 + cp * 0.20, hroll, hyaw), world_loc=(hx, ky * 0.20, 0.0))
            key_arm_pose("Thigh.L", f, world_deg=(leg_l[0], -3.0, 0.0))
            key_arm_pose("Shin.L",  f, world_deg=(leg_l[1],  1.5, 0.0))
            key_arm_pose("Foot.L",  f, world_deg=(leg_l[2],  1.5, 0.0))

            key_arm_pose("Thigh.R", f, world_deg=(leg_r[0],  3.0, 0.0))
            key_arm_pose("Shin.R",  f, world_deg=(leg_r[1], -1.5, 0.0))
            key_arm_pose("Foot.R",  f, world_deg=(leg_r[2], -1.5, 0.0))

            chest_yaw = -26.0 - hyaw + kyw * 0.7
            pose_ak47_upper_body_and_hands(
                frame=f,
                gun_offset_from_r_shoulder=AK_BASE_OFFSET + Vector((0.0, ky * 0.90, bob_z + kz * 0.90)),
                gun_rot_deg=(0.8 * s2 + kp * 0.90, -hroll * 0.35 + kp * 0.10, sway_yaw + kyw),
                chest_deg=(-5.0 + cp * 0.85, -hroll * 1.0, chest_yaw),
                head_deg=(-2.5 + cp * 0.30, +7.5 + hroll * 0.25, +24.5 - kyw * 0.4),
            )
            auto_ground_hips(f, 0.0)
    build_action("rifle_walk_fire", 24, anim_rifle_walk_fire)

    # 7. RIFLE_IDLE (0..32 @ 24 FPS = 1.33 s): postura de reposo / patrulla (low-ready), arma cruzada abajo
    def anim_rifle_idle(end_f: int):
        idle_gun_offset = Vector((-0.020, +0.250, -0.245))
        for f in range(0, end_f + 1, 4):
            t = (f / float(end_f)) * math.tau
            br = math.sin(t)
            scan = math.sin(t * 0.5)
            reset_pose()
            key_arm_pose("Hips", f, world_deg=(-1.0, br * 0.5, -8.0), world_loc=(0.0, 0.0, 0.0))
            key_arm_pose("Thigh.L", f, world_deg=( +6.0, -3.5, +3.0))
            key_arm_pose("Shin.L",  f, world_deg=( -8.0,  1.5,  0.0))
            key_arm_pose("Foot.L",  f, world_deg=( +2.0,  2.0,  0.0))

            key_arm_pose("Thigh.R", f, world_deg=( -6.0,  3.5, -4.0))
            key_arm_pose("Shin.R",  f, world_deg=( -6.0, -1.5,  0.0))
            key_arm_pose("Foot.R",  f, world_deg=(+12.0, -2.0,  0.0))

            pose_ak47_upper_body_and_hands(
                frame=f,
                gun_offset_from_r_shoulder=idle_gun_offset + Vector((0.0, 0.0, br * 0.008)),
                gun_rot_deg=(-25.0 + br * 1.2, -12.0, +36.0 + br * 0.8),
                chest_deg=(-2.0 - br * 1.2, -br * 0.5, -8.0),
                head_deg=(+1.0 + br * 1.0, 0.0, +15.0 + scan * 3.5),
                clav_l_deg=(0.0, -4.0 - br * 0.6, +4.0),
                clav_r_deg=(0.0, +4.0 + br * 0.6, -2.0),
                right_pole_hint=Vector((+0.68, -0.35, -0.65)),
                left_pole_hint=Vector((-0.65, -0.15, -0.75)),
                left_roll_deg=+22.0,
            )
            auto_ground_hips(f, 0.0)
    build_action("rifle_idle", 32, anim_rifle_idle)

    # 8. RIFLE_RELOAD (0..44 @ 24 FPS = 1.83 s): recarga táctica completa de AK-47 en 5 tiempos
    # (0: aim -> 8: mano izq al cargador -> 16: baja al cinturón -> 24: inserta cargador nuevo
    #  -> 30..34: jala palanca de cerrojo -> 44: vuelve al guardamano y recupera puntería)
    def anim_rifle_reload(end_f: int):
        def smoothstep(a: float, b: float, x: float) -> float:
            if b <= a:
                return 1.0 if x >= b else 0.0
            u = max(0.0, min(1.0, (x - a) / (b - a)))
            return u * u * (3.0 - 2.0 * u)

        def lerp_v(va: Vector, vb: Vector, k: float) -> Vector:
            return va.lerp(vb, k)

        def lerp_t3(ta, tb, k: float):
            return (ta[0] + (tb[0] - ta[0]) * k, ta[1] + (tb[1] - ta[1]) * k, ta[2] + (tb[2] - ta[2]) * k)

        # Puntos locales clave en el AK-47 (relativos al pistol grip 0,0,0)
        mag_well_local = Vector((-0.005, +0.205, -0.085))
        mag_out_local  = Vector((-0.025, +0.235, -0.215))
        bolt_fwd_local = Vector((+0.032, +0.135, +0.095))
        bolt_aft_local = Vector((+0.032, +0.020, +0.095))

        # Keyframes de postura del arma, pecho y cabeza (interpolados suavemente frame a frame)
        # (frame, gun_off_delta, gun_rot_deg, chest_deg, head_deg)
        gun_keys = [
            (0,  Vector((0.0,    0.0,    0.0)),    (  0.0,   0.0,  0.0), (-5.0,  0.0, -14.0), (-3.0, +8.0, +26.0)),
            (8,  Vector((-0.025,-0.020, -0.020)),  (+18.0, -24.0, +16.0), (-6.0, +2.0, -10.0), (-12.0,+5.0, +18.0)),
            (16, Vector((-0.020,-0.025, -0.035)),  (+22.0, -20.0, +18.0), (-7.0, +4.0,  -8.0), (-14.0,+4.0, +14.0)),
            (22, Vector((-0.025,-0.020, -0.025)),  (+18.0, -24.0, +16.0), (-6.0, +2.0, -10.0), (-12.0,+5.0, +18.0)),
            (25, Vector((-0.022,-0.015, +0.005)),  (+22.0, -22.0, +15.0), (-5.0, +1.0, -11.0), (-10.0,+5.0, +19.0)),
            (30, Vector((-0.030,-0.015, -0.010)),  (+14.0, -32.0, +12.0), (-6.0, +1.0, -12.0), ( -9.0,+6.0, +21.0)),
            (34, Vector((-0.025,-0.045, -0.005)),  (+17.0, -34.0, +10.0), (-4.0, -1.0, -13.0), ( -8.0,+6.0, +22.0)),
            (38, Vector((-0.012,-0.012, -0.008)),  ( +6.0, -10.0,  +5.0), (-5.0,  0.0, -14.0), ( -5.0,+7.0, +25.0)),
            (44, Vector((0.0,    0.0,    0.0)),    (  0.0,   0.0,  0.0), (-5.0,  0.0, -14.0), (-3.0, +8.0, +26.0)),
        ]

        def sample_gun_state(f_val: float):
            for idx in range(len(gun_keys) - 1):
                f0, o0, r0, c0, h0 = gun_keys[idx]
                f1, o1, r1, c1, h1 = gun_keys[idx + 1]
                if f0 <= f_val <= f1:
                    k = smoothstep(f0, f1, f_val)
                    return lerp_v(o0, o1, k), lerp_t3(r0, r1, k), lerp_t3(c0, c1, k), lerp_t3(h0, h1, k)
            _, o, r, c, h = gun_keys[-1]
            return o, r, c, h

        for f in range(0, end_f + 1, 2):
            reset_pose()
            key_arm_pose("Hips", f, world_deg=(-2.0, 0.0, -14.0), world_loc=(0.0, 0.0, 0.0))
            key_arm_pose("Thigh.L", f, world_deg=(+15.0, -3.5, +6.0))
            key_arm_pose("Shin.L",  f, world_deg=(-18.0,  1.5,  0.0))
            key_arm_pose("Foot.L",  f, world_deg=( +3.0,  2.0,  0.0))
            key_arm_pose("Thigh.R", f, world_deg=(-13.0,  4.0, -8.0))
            key_arm_pose("Shin.R",  f, world_deg=(-14.0, -2.0,  0.0))
            key_arm_pose("Foot.R",  f, world_deg=(+27.0, -2.0,  0.0))

            g_delta, g_rot, c_deg, h_deg = sample_gun_state(float(f))

            # Posicionar primero torso/clavículas para medir s_r y calcular p_grip y objetivos exactos de la mano izq
            key_arm_pose("Chest", f, world_deg=c_deg)
            key_arm_pose("Head", f, world_deg=h_deg)
            key_arm_pose("Clavicle.L", f, world_deg=(0.0, -3.0, +10.0))
            key_arm_pose("Clavicle.R", f, world_deg=(0.0, +3.0, -4.0))
            bpy.context.view_layer.update()

            s_r = arm_obj.pose.bones["UpperArm.R"].head.copy()
            r_gun = Euler((math.radians(g_rot[0]), math.radians(g_rot[1]), math.radians(g_rot[2])), 'XYZ').to_matrix()
            p_grip = s_r + AK_BASE_OFFSET + g_delta

            p_hg      = p_grip + (r_gun @ AK47_HANDGUARD_LOCAL)
            p_mag     = p_grip + (r_gun @ mag_well_local)
            p_mag_out = p_grip + (r_gun @ mag_out_local)
            p_pouch   = s_r + Vector((-0.34, +0.10, -0.44))  # cartuchera en cintura izquierda
            p_bolt_f  = p_grip + (r_gun @ bolt_fwd_local)
            p_bolt_a  = p_grip + (r_gun @ bolt_aft_local)

            # Trayectoria de mano izquierda + apertura/cierre de dedos en 5 tiempos
            l_pole = Vector((-0.55, -0.05, -0.83))
            l_roll = +24.0
            l_curl = 64.0
            if f <= 8:
                p_left = lerp_v(p_hg, p_mag, smoothstep(0.0, 8.0, f))
                l_curl = 64.0 + 10.0 * smoothstep(0.0, 8.0, f)
            elif f <= 12:
                p_left = lerp_v(p_mag, p_mag_out, smoothstep(8.0, 12.0, f))
                l_roll = +12.0
                l_curl = 74.0
            elif f <= 16:
                p_left = lerp_v(p_mag_out, p_pouch, smoothstep(12.0, 16.0, f))
                l_pole = Vector((-0.78, -0.30, -0.55))
                l_roll = 0.0
                l_curl = 38.0
            elif f <= 22:
                p_left = lerp_v(p_pouch, p_mag_out, smoothstep(16.0, 22.0, f))
                l_pole = Vector((-0.65, -0.15, -0.74))
                l_roll = +15.0
                l_curl = 76.0
            elif f <= 26:
                p_left = lerp_v(p_mag_out, p_mag, smoothstep(22.0, 26.0, f))
                l_roll = +20.0
                l_curl = 76.0
            elif f <= 30:
                p_left = lerp_v(p_mag, p_bolt_f, smoothstep(26.0, 30.0, f))
                l_pole = Vector((-0.72, +0.08, -0.68))
                l_roll = -15.0
                l_curl = 54.0
            elif f <= 34:
                p_left = lerp_v(p_bolt_f, p_bolt_a, smoothstep(30.0, 34.0, f))
                l_pole = Vector((-0.72, +0.08, -0.68))
                l_roll = -15.0
                l_curl = 58.0
            else:
                p_left = lerp_v(p_bolt_a, p_hg, smoothstep(34.0, 44.0, f))
                l_roll = +24.0 * smoothstep(34.0, 44.0, f)
                l_curl = 58.0 + 6.0 * smoothstep(34.0, 44.0, f)

            pose_ak47_upper_body_and_hands(
                frame=f,
                gun_offset_from_r_shoulder=AK_BASE_OFFSET + g_delta,
                gun_rot_deg=g_rot,
                chest_deg=c_deg,
                head_deg=h_deg,
                left_target_world=p_left,
                left_pole_hint=l_pole,
                left_roll_deg=l_roll,
                left_curl_deg=l_curl,
            )
            auto_ground_hips(f, 0.0)
    build_action("rifle_reload", 44, anim_rifle_reload)

    # =========================================================================
    # ANIMACIONES DE PISTOLA / REVÓLVER PYTHON CON IK ANATÓMICO (SIN CLIPPING)
    # =========================================================================
    # En python.glb la empuñadura está en (0,0,0), base del mango en (0, -0.033, -0.050) y cilindro en (0, +0.100, +0.078).
    # Postura táctica de videojuego (Weaver / Isósceles): manos extendidas al frente a altura de mira en aim,
    # y guardia baja ("low-ready") a dos manos frente al esternón en idle.
    PISTOL_RHAND_OFFSET     = Vector((+0.008, -0.015, -0.008))
    PISTOL_SUPPORT_OFFSET   = Vector((-0.026, -0.014, -0.024))
    PISTOL_AIM_OFFSET       = Vector((-0.110, +0.555, +0.028))  # brazos firmes al frente, miras a altura de ojos
    PISTOL_LOW_READY_OFFSET = Vector((-0.062, +0.465, -0.215))  # guardia baja táctica (low-ready) visible incluso OTS

    def pose_pistol_upper_body_and_hands(
        frame: int,
        gun_offset_from_r_shoulder: Vector,
        gun_rot_deg: tuple[float, float, float],
        chest_deg: tuple[float, float, float],
        head_deg: tuple[float, float, float],
        clav_l_deg: tuple[float, float, float] = (0.0, -3.0, +16.0),
        clav_r_deg: tuple[float, float, float] = (0.0, +3.0, -12.0),
        left_target_world: Vector = None,
        left_pole_hint: Vector = None,
        right_pole_hint: Vector = None,
        left_hand_fwd_world: Vector = None,
        left_palm_normal_world: Vector = None,
        left_curl_deg: float = 68.0,
        right_curl_deg: float = 78.0,
    ):
        key_arm_pose("Chest", frame, world_deg=chest_deg)
        key_arm_pose("Head", frame, world_deg=head_deg)
        key_arm_pose("Clavicle.L", frame, world_deg=clav_l_deg)
        key_arm_pose("Clavicle.R", frame, world_deg=clav_r_deg)
        bpy.context.view_layer.update()

        s_r = arm_obj.pose.bones["UpperArm.R"].head.copy()
        r_gun = Euler(
            (math.radians(gun_rot_deg[0]), math.radians(gun_rot_deg[1]), math.radians(gun_rot_deg[2])),
            'XYZ',
        ).to_matrix()

        p_grip = s_r + gun_offset_from_r_shoulder
        p_rhand = p_grip + (r_gun @ PISTOL_RHAND_OFFSET)
        p_left = left_target_world if left_target_world is not None else (p_grip + (r_gun @ PISTOL_SUPPORT_OFFSET))

        # Mano derecha empuñando el revólver apuntando al frente
        r_hand_fwd = r_gun @ Vector((-0.14, +0.88, +0.44)).normalized()
        r_palm_n   = r_gun @ Vector((-0.96, +0.08, +0.26)).normalized()
        solve_arm_ik_to_target(
            side=+1.0,
            frame=frame,
            target_palm=p_rhand,
            pole_hint=right_pole_hint if right_pole_hint is not None else Vector((+0.55, -0.15, -0.82)),
            hand_fwd_hint=r_hand_fwd,
            hand_palm_normal=r_palm_n,
            finger_curl_deg=right_curl_deg,
        )

        # Mano izquierda envolviendo por fuera/abajo la mano derecha y la base de la empuñadura (agarre isósceles)
        l_hand_fwd = left_hand_fwd_world if left_hand_fwd_world is not None else (r_gun @ Vector((+0.42, +0.86, +0.28)).normalized())
        l_palm_n   = left_palm_normal_world if left_palm_normal_world is not None else (r_gun @ Vector((+0.92, -0.18, +0.34)).normalized())
        solve_arm_ik_to_target(
            side=-1.0,
            frame=frame,
            target_palm=p_left,
            pole_hint=left_pole_hint if left_pole_hint is not None else Vector((-0.55, -0.15, -0.82)),
            hand_fwd_hint=l_hand_fwd,
            hand_palm_normal=l_palm_n,
            finger_curl_deg=left_curl_deg,
        )
        ws_rest_rot = arm_obj.data.bones["WeaponSocket.R"].matrix_local.to_3x3()
        set_bone_world_matrix("WeaponSocket.R", frame, r_gun @ ws_rest_rot, desired_head_world=p_grip)
        return s_r, p_grip, r_gun

    # 9. PISTOL_IDLE (0..32 @ 24 FPS): postura táctica clásica de videojuego (low-ready a dos manos)
    def anim_pistol_idle(end_f: int):
        for f in range(0, end_f + 1, 4):
            t = (f / float(end_f)) * math.tau
            br = math.sin(t)
            scan = math.sin(t * 0.5)
            reset_pose()
            # Postura atlética con piernas escalonadas y rodillas ligeramente flexionadas
            key_arm_pose("Hips", f, world_deg=(-2.5, br * 0.4, -10.0), world_loc=(0.0, 0.0, 0.0))
            key_arm_pose("Thigh.L", f, world_deg=(+12.0, -4.5, +5.0))
            key_arm_pose("Shin.L",  f, world_deg=(-16.0, +2.0,  0.0))
            key_arm_pose("Foot.L",  f, world_deg=( +4.0, +2.5,  0.0))

            key_arm_pose("Thigh.R", f, world_deg=(-10.0, +5.0, -6.0))
            key_arm_pose("Shin.R",  f, world_deg=(-13.0, -2.0,  0.0))
            key_arm_pose("Foot.R",  f, world_deg=(+23.0, -2.5,  0.0))

            pose_pistol_upper_body_and_hands(
                frame=f,
                gun_offset_from_r_shoulder=PISTOL_LOW_READY_OFFSET + Vector((0.0, 0.0, br * 0.006)),
                gun_rot_deg=(-28.0 + br * 1.1, -2.0, +3.0),
                chest_deg=(-5.0 - br * 1.1, -br * 0.4, -7.0),
                head_deg=(+3.5 + br * 0.8, 0.0, +17.0 + scan * 4.5),
                clav_l_deg=(0.0, -3.5 - br * 0.5, +12.0),
                clav_r_deg=(0.0, +3.5 + br * 0.5, -10.0),
                left_pole_hint=Vector((-0.68, -0.28, -0.68)),
                right_pole_hint=Vector((+0.68, -0.28, -0.68)),
                left_curl_deg=66.0,
                right_curl_deg=76.0,
            )
            auto_ground_hips(f, 0.0)
    build_action("pistol_idle", 32, anim_pistol_idle)

    # 10. PISTOL_AIM (0..24 @ 24 FPS): puntería táctica de videojuego (Weaver/Isósceles extendida al frente)
    def anim_pistol_aim(end_f: int):
        for f in range(0, end_f + 1, 4):
            t = (f / float(end_f)) * math.tau
            br = math.sin(t)
            reset_pose()
            key_arm_pose("Hips", f, world_deg=(-4.0, 0.0, -12.0), world_loc=(0.0, 0.0, 0.0))
            key_arm_pose("Thigh.L", f, world_deg=(+18.0, -5.0, +6.0))
            key_arm_pose("Shin.L",  f, world_deg=(-24.0, +2.0,  0.0))
            key_arm_pose("Foot.L",  f, world_deg=( +6.0, +3.0,  0.0))

            key_arm_pose("Thigh.R", f, world_deg=(-14.0, +5.5, -8.0))
            key_arm_pose("Shin.R",  f, world_deg=(-18.0, -2.0,  0.0))
            key_arm_pose("Foot.R",  f, world_deg=(+32.0, -3.0,  0.0))

            pose_pistol_upper_body_and_hands(
                frame=f,
                gun_offset_from_r_shoulder=PISTOL_AIM_OFFSET + Vector((0.0, 0.0, br * 0.004)),
                gun_rot_deg=(br * 0.45, 0.0, 0.0),
                chest_deg=(-8.0 - br * 0.6, 0.0, -8.0),
                head_deg=(+5.0 + br * 0.4, +5.0, +20.0),
            )
            auto_ground_hips(f, 0.0)
    build_action("pistol_aim", 24, anim_pistol_aim)

    # 11. PISTOL_WALK (0..24 @ 24 FPS): caminata táctica apuntando la Python al frente
    def anim_pistol_walk(end_f: int):
        for f in range(0, end_f + 1, 2):
            phase = (f / float(end_f)) * math.tau
            hx, hroll, hyaw, bob_z, sway_yaw, leg_l, leg_r, s2 = eval_tactical_walk_legs(phase)
            reset_pose()
            key_arm_pose("Hips", f, world_deg=(-4.5, hroll, hyaw * 0.7), world_loc=(hx, 0.0, 0.0))
            key_arm_pose("Thigh.L", f, world_deg=(leg_l[0], -3.5, 0.0))
            key_arm_pose("Shin.L",  f, world_deg=(leg_l[1], +1.5, 0.0))
            key_arm_pose("Foot.L",  f, world_deg=(leg_l[2], +1.5, 0.0))

            key_arm_pose("Thigh.R", f, world_deg=(leg_r[0], +3.5, 0.0))
            key_arm_pose("Shin.R",  f, world_deg=(leg_r[1], -1.5, 0.0))
            key_arm_pose("Foot.R",  f, world_deg=(leg_r[2], -1.5, 0.0))

            chest_yaw = -20.0 - hyaw * 0.7
            pose_pistol_upper_body_and_hands(
                frame=f,
                gun_offset_from_r_shoulder=PISTOL_AIM_OFFSET + Vector((0.0, 0.0, bob_z * 1.0)),
                gun_rot_deg=(0.8 * s2, -hroll * 0.3, sway_yaw * 0.8),
                chest_deg=(-8.0, -hroll * 0.9, chest_yaw),
                head_deg=(+4.5, +4.5 + hroll * 0.25, +20.0),
            )
            auto_ground_hips(f, 0.0)
    build_action("pistol_walk", 24, anim_pistol_walk)

    PISTOL_RECOIL_ENV = [
        ( 0.000,  0.000,   0.0, 0.0,  0.0),
        (-0.042, +0.028, +16.5, 1.5, +2.8),
        (-0.036, +0.022, +13.0, 1.2, +2.1),
        (-0.022, +0.012,  +7.2, 0.6, +1.1),
        (-0.010, +0.004,  +2.8, 0.2, +0.4),
        (-0.003, -0.001,  -1.0, 0.0, -0.2),
        ( 0.000,  0.000,   0.0, 0.0,  0.0),
        ( 0.000,  0.000,   0.0, 0.0,  0.0),
        ( 0.000,  0.000,   0.0, 0.0,  0.0),
        ( 0.000,  0.000,   0.0, 0.0,  0.0),
        ( 0.000,  0.000,   0.0, 0.0,  0.0),
    ]

    # 12. PISTOL_FIRE (0..10 @ 24 FPS): disparo de revólver con retroceso marcado hacia arriba
    def anim_pistol_fire(end_f: int):
        for f in range(0, end_f + 1):
            ky, kz, kp, kyw, cp = PISTOL_RECOIL_ENV[f]
            reset_pose()
            key_arm_pose("Hips", f, world_deg=(-4.0 + cp * 0.25, 0.0, -12.0), world_loc=(0.0, ky * 0.2, 0.0))
            key_arm_pose("Thigh.L", f, world_deg=(+18.0, -5.0, +6.0))
            key_arm_pose("Shin.L",  f, world_deg=(-24.0, +2.0,  0.0))
            key_arm_pose("Foot.L",  f, world_deg=( +6.0, +3.0,  0.0))

            key_arm_pose("Thigh.R", f, world_deg=(-14.0, +5.5, -8.0))
            key_arm_pose("Shin.R",  f, world_deg=(-18.0, -2.0,  0.0))
            key_arm_pose("Foot.R",  f, world_deg=(+32.0, -3.0,  0.0))

            pose_pistol_upper_body_and_hands(
                frame=f,
                gun_offset_from_r_shoulder=PISTOL_AIM_OFFSET + Vector((0.0, ky, kz)),
                gun_rot_deg=(kp, -kp * 0.14, kyw),
                chest_deg=(-8.0 + cp, 0.0, -8.0 + kyw * 0.6),
                head_deg=(+5.0 + cp * 0.3, +5.0, +20.0 - kyw * 0.4),
            )
            auto_ground_hips(f, 0.0)
    build_action("pistol_fire", 10, anim_pistol_fire)

    # 13. PISTOL_WALK_FIRE (0..24 @ 24 FPS): caminata táctica disparando revólver
    def anim_pistol_walk_fire(end_f: int):
        for f in range(0, end_f + 1):
            phase = (f / float(end_f)) * math.tau
            hx, hroll, hyaw, bob_z, sway_yaw, leg_l, leg_r, s2 = eval_tactical_walk_legs(phase)
            ky, kz, kp, kyw, cp = PISTOL_RECOIL_ENV[f % 10]
            reset_pose()
            key_arm_pose("Hips", f, world_deg=(-4.5 + cp * 0.2, hroll, hyaw * 0.7), world_loc=(hx, ky * 0.2, 0.0))
            key_arm_pose("Thigh.L", f, world_deg=(leg_l[0], -3.5, 0.0))
            key_arm_pose("Shin.L",  f, world_deg=(leg_l[1], +1.5, 0.0))
            key_arm_pose("Foot.L",  f, world_deg=(leg_l[2], +1.5, 0.0))

            key_arm_pose("Thigh.R", f, world_deg=(leg_r[0], +3.5, 0.0))
            key_arm_pose("Shin.R",  f, world_deg=(leg_r[1], -1.5, 0.0))
            key_arm_pose("Foot.R",  f, world_deg=(leg_r[2], -1.5, 0.0))

            chest_yaw = -20.0 - hyaw * 0.7
            pose_pistol_upper_body_and_hands(
                frame=f,
                gun_offset_from_r_shoulder=PISTOL_AIM_OFFSET + Vector((0.0, ky * 0.9, bob_z + kz * 0.9)),
                gun_rot_deg=(0.8 * s2 + kp * 0.9, -hroll * 0.3 - kp * 0.12, sway_yaw * 0.8 + kyw),
                chest_deg=(-8.0 + cp * 0.8, -hroll * 0.9, chest_yaw + kyw * 0.6),
                head_deg=(+4.5 + cp * 0.25, +4.5 + hroll * 0.25, +20.0 - kyw * 0.3),
            )
            auto_ground_hips(f, 0.0)
    build_action("pistol_walk_fire", 24, anim_pistol_walk_fire)

    # 14. PISTOL_RELOAD (0..40 @ 24 FPS = 1.67 s): recarga de tambor Colt Python (5 tiempos)
    def anim_pistol_reload(end_f: int):
        def sm(a: float, b: float, x: float) -> float:
            if b <= a:
                return 1.0 if x >= b else 0.0
            u = max(0.0, min(1.0, (x - a) / (b - a)))
            return u * u * (3.0 - 2.0 * u)

        def lv(va: Vector, vb: Vector, k: float) -> Vector:
            return va.lerp(vb, k)

        def lt3(ta, tb, k: float):
            return (ta[0] + (tb[0] - ta[0]) * k, ta[1] + (tb[1] - ta[1]) * k, ta[2] + (tb[2] - ta[2]) * k)

        # Desplazamientos de PALMA izquierda (no punta de dedos!) hacia el costado izq del cilindro abierto
        cyl_latch_local = Vector((-0.088, +0.028, +0.030))
        cyl_feed_local  = Vector((-0.095, +0.036, +0.052))

        gun_keys = [
            (0,  Vector(( 0.000,  0.000,  0.000)), (  0.0,   0.0,   0.0), (-8.0,  0.0,  -8.0), ( +5.0, +5.0, +20.0)),
            (7,  Vector((-0.025, -0.140, -0.095)), (+14.0, -24.0, +22.0), (-9.0, +1.0, -10.0), ( -6.0, +4.0, +18.0)),
            (15, Vector((+0.030, -0.120, -0.090)), (+24.0, -14.0, +12.0), (-9.5, +1.5,  -9.0), ( -7.0, +4.0, +16.0)),
            (23, Vector((-0.030, -0.145, -0.100)), (-10.0, -26.0, +24.0), (-9.0, +1.0, -10.0), ( -7.0, +4.0, +18.0)),
            (31, Vector((-0.020, -0.110, -0.065)), ( +4.0, -10.0, +12.0), (-8.5,  0.0,  -9.0), ( -2.0, +4.5, +19.0)),
            (40, Vector(( 0.000,  0.000,  0.000)), (  0.0,   0.0,   0.0), (-8.0,  0.0,  -8.0), ( +5.0, +5.0, +20.0)),
        ]

        def sample_gun(fv: float):
            for idx in range(len(gun_keys) - 1):
                f0, o0, r0, c0, h0 = gun_keys[idx]
                f1, o1, r1, c1, h1 = gun_keys[idx + 1]
                if f0 <= fv <= f1:
                    k = sm(f0, f1, fv)
                    return lv(o0, o1, k), lt3(r0, r1, k), lt3(c0, c1, k), lt3(h0, h1, k)
            _, o, r, c, h = gun_keys[-1]
            return o, r, c, h

        for f in range(0, end_f + 1, 2):
            reset_pose()
            key_arm_pose("Hips", f, world_deg=(-4.0, 0.0, -12.0), world_loc=(0.0, 0.0, 0.0))
            key_arm_pose("Thigh.L", f, world_deg=(+18.0, -5.0, +6.0))
            key_arm_pose("Shin.L",  f, world_deg=(-24.0, +2.0,  0.0))
            key_arm_pose("Foot.L",  f, world_deg=( +6.0, +3.0,  0.0))
            key_arm_pose("Thigh.R", f, world_deg=(-14.0, +5.5, -8.0))
            key_arm_pose("Shin.R",  f, world_deg=(-18.0, -2.0,  0.0))
            key_arm_pose("Foot.R",  f, world_deg=(+32.0, -3.0,  0.0))

            gd, gr, cd, hd = sample_gun(float(f))
            key_arm_pose("Chest", f, world_deg=cd)
            key_arm_pose("Head", f, world_deg=hd)
            key_arm_pose("Clavicle.L", f, world_deg=(0.0, -3.0, +16.0))
            key_arm_pose("Clavicle.R", f, world_deg=(0.0, +3.0, -12.0))
            bpy.context.view_layer.update()

            s_r = arm_obj.pose.bones["UpperArm.R"].head.copy()
            s_l = arm_obj.pose.bones["UpperArm.L"].head.copy()
            r_gun = Euler((math.radians(gr[0]), math.radians(gr[1]), math.radians(gr[2])), 'XYZ').to_matrix()
            p_grip  = s_r + PISTOL_AIM_OFFSET + gd
            p_supp  = p_grip + (r_gun @ PISTOL_SUPPORT_OFFSET)
            p_latch = p_grip + (r_gun @ cyl_latch_local)
            p_feed  = p_grip + (r_gun @ cyl_feed_local)
            p_pouch = s_l + Vector((-0.03, +0.08, -0.40))

            fwd_supp  = (r_gun @ Vector((+0.42, +0.86, +0.28))).normalized()
            palm_supp = (r_gun @ Vector((+0.92, -0.18, +0.34))).normalized()
            fwd_cyl   = (r_gun @ Vector((+0.78, +0.36, -0.50))).normalized()
            palm_cyl  = (r_gun @ Vector((+0.40, -0.22, -0.89))).normalized()
            fwd_pouch = Vector((+0.12, +0.32, -0.94)).normalized()
            palm_pouch = Vector((+0.94, +0.18, +0.28)).normalized()

            l_pole = Vector((-0.62, -0.18, -0.76))
            l_curl = 68.0
            if f <= 7:
                k = sm(0.0, 7.0, f)
                p_left = lv(p_supp, p_latch, k)
                l_fwd = lv(fwd_supp, fwd_cyl, k).normalized()
                l_palm = lv(palm_supp, palm_cyl, k).normalized()
                l_curl = 58.0
            elif f <= 15:
                k = sm(7.0, 15.0, f)
                p_left = lv(p_latch, p_pouch, k)
                l_fwd = lv(fwd_cyl, fwd_pouch, k).normalized()
                l_palm = lv(palm_cyl, palm_pouch, k).normalized()
                l_pole = Vector((-0.78, -0.34, -0.52))
                l_curl = 42.0
            elif f <= 23:
                k = sm(15.0, 23.0, f)
                p_left = lv(p_pouch, p_feed, k)
                l_fwd = lv(fwd_pouch, fwd_cyl, k).normalized()
                l_palm = lv(palm_pouch, palm_cyl, k).normalized()
                l_pole = Vector((-0.66, -0.20, -0.72))
                l_curl = 68.0
            elif f <= 31:
                k = sm(23.0, 31.0, f)
                p_left = lv(p_feed, p_latch, k)
                l_fwd = fwd_cyl
                l_palm = palm_cyl
                l_curl = 60.0
            else:
                k = sm(31.0, 40.0, f)
                p_left = lv(p_latch, p_supp, k)
                l_fwd = lv(fwd_cyl, fwd_supp, k).normalized()
                l_palm = lv(palm_cyl, palm_supp, k).normalized()
                l_curl = 68.0

            pose_pistol_upper_body_and_hands(
                frame=f,
                gun_offset_from_r_shoulder=PISTOL_AIM_OFFSET + gd,
                gun_rot_deg=gr,
                chest_deg=cd,
                head_deg=hd,
                left_target_world=p_left,
                left_pole_hint=l_pole,
                left_hand_fwd_world=l_fwd,
                left_palm_normal_world=l_palm,
                left_curl_deg=l_curl,
            )
            auto_ground_hips(f, 0.0)
    build_action("pistol_reload", 40, anim_pistol_reload)


def main():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    imgs = generate_modular_textures()

    arm_obj, body_obj = import_and_clean_base_humanoid()
    setup_surfaces_uvs_and_clothing_shapekeys(body_obj, imgs, arm_obj)

    hair1_obj = build_conformed_hairstyle("Hair_Short",  body_obj, imgs["hair"], (0.24, 0.17, 0.13, 1.0))
    hair2_obj = build_conformed_hairstyle("Hair_Medium", body_obj, imgs["hair"], (0.28, 0.20, 0.14, 1.0))

    for h_obj in (hair1_obj, hair2_obj):
        mod = h_obj.modifiers.new(name="Armature", type='ARMATURE')
        mod.object = arm_obj
        h_obj.parent = arm_obj

    create_clean_human_animations(arm_obj, body_obj)

    bpy.ops.object.select_all(action='DESELECT')
    arm_obj.select_set(True)
    body_obj.select_set(True)
    hair1_obj.select_set(True)
    hair2_obj.select_set(True)
    bpy.context.view_layer.objects.active = arm_obj

    bpy.ops.export_scene.gltf(
        filepath=OUT_GLB,
        export_format='GLB',
        use_selection=True,
        export_animations=True,
        export_animation_mode='NLA_TRACKS',
        export_nla_strips=True,
        export_def_bones=False,
        export_morph=True,
        export_morph_normal=False,
        export_current_frame=False,
        export_yup=True,
        export_texcoords=True,
        export_normals=True,
        export_materials='EXPORT',
        export_image_format='AUTO',
    )
    print(f">>> GLB HUMANO + AK-47 ANIMACIONES EXPORTADO EN: {OUT_GLB} <<<")


if __name__ == "__main__":
    main()
