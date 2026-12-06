"""
Normaliza y exporta en lote las armas clásicas de `assets/guns/OldDacuiriGuns/`
a GLBs listos para Godot (`WeaponSocket.R` en 3P + `WeaponViewmodelPivot` en 1P):
  - Rifles / SMGs (`rifle_*`): m16.glb, scar.glb, m14.glb, mp5sd.glb, ump9.glb, honey_badger.glb
  - Pistolas / Compacta (`pistol_*`): m9.glb, p226.glb, socom.glb, mac10.glb

Convenciones estándar compartidas con `ak47.glb` y `python.glb`:
  - Cañón hacia +Y en Blender (= -Z frente en Godot), miras hacia +Z (= +Y arriba en Godot).
  - Origen (0, 0, 0) exactamente en el centro de la empuñadura (pistol grip) para acoplarse
    sin correcciones extra al hueso `WeaponSocket.R` de `psx_human.glb`.
  - Material PSX con textura Nearest (`Closest`) y nodo Empty `Muzzle` en la boca del cañón.
"""

import math
import os
import bpy
from mathutils import Vector, Matrix

PROJECT_DIR = r"C:\Users\Eduardo Contreras\Documents\play-sector-x"
GUNS_DIR = os.path.join(PROJECT_DIR, "assets", "guns", "OldDacuiriGuns")
TEX_DIR = os.path.join(GUNS_DIR, "Textures")

# Cada entrada define:
#   fbx, tex, emissive (opcional), out_glb, scale,
#   grip_raw (centro de empuñadura en espacio RotZ180 sin escalar),
#   muzzle_raw (punta del cañón en espacio RotZ180 sin escalar),
#   roughness
WEAPONS = [
    # --- Rifles & SMGs (usan animaciones rifle_*) ---
    {
        "name": "M16",
        "fbx": "M16.fbx",
        "tex": "M16_128.png",
        "out_glb": "m16.glb",
        "scale": 0.92,
        "grip_raw": Vector((0.0, -0.122, -0.082)),
        "muzzle_raw": Vector((0.0, +0.622, +0.015)),
        "roughness": 0.68,
    },
    {
        "name": "SCAR",
        "fbx": "Scar.fbx",
        "tex": "T_Scar.png",
        "out_glb": "scar.glb",
        "scale": 0.90,
        "grip_raw": Vector((0.0, -0.135, -0.078)),
        "muzzle_raw": Vector((0.0, +0.556, +0.021)),
        "roughness": 0.72,
    },
    {
        "name": "M14",
        "fbx": "M14.fbx",
        "tex": "T_M14.png",
        "out_glb": "m14.glb",
        "scale": 0.92,
        "grip_raw": Vector((0.0, -0.092, -0.066)),
        "muzzle_raw": Vector((0.0, +0.739, +0.042)),
        "roughness": 0.76,
    },
    {
        "name": "MP5SD",
        "fbx": "MP5SD.fbx",
        "tex": "T_MP5SD.png",
        "out_glb": "mp5sd.glb",
        "scale": 0.92,
        "grip_raw": Vector((0.0, -0.132, -0.078)),
        "muzzle_raw": Vector((0.0, +0.459, +0.018)),
        "roughness": 0.68,
    },
    {
        "name": "UMP9",
        "fbx": "UMP9.fbx",
        "tex": "UMP_128.png",
        "out_glb": "ump9.glb",
        "scale": 0.94,
        "grip_raw": Vector((0.0, -0.112, -0.084)),
        "muzzle_raw": Vector((0.0, +0.322, +0.027)),
        "roughness": 0.72,
    },
    {
        "name": "HoneyBadger",
        "fbx": "HoneyBadger.fbx",
        "tex": "T_HoneyBadger.png",
        "out_glb": "honey_badger.glb",
        "scale": 0.88,
        "grip_raw": Vector((0.0, -0.145, -0.078)),
        "muzzle_raw": Vector((0.0, +0.456, +0.013)),
        "roughness": 0.70,
    },
    # --- Pistolas & Compacta (usan animaciones pistol_*) ---
    {
        "name": "M9",
        "fbx": "M9.fbx",
        "tex": "T_M9.png",
        "out_glb": "m9.glb",
        "scale": 0.80,
        "grip_raw": Vector((0.0, -0.116, -0.064)),
        "muzzle_raw": Vector((0.0, +0.145, +0.042)),
        "roughness": 0.62,
    },
    {
        "name": "P226",
        "fbx": "P226.fbx",
        "tex": "T_P226.png",
        "out_glb": "p226.glb",
        "scale": 0.82,
        "grip_raw": Vector((0.0, -0.122, -0.066)),
        "muzzle_raw": Vector((0.0, +0.119, +0.042)),
        "roughness": 0.62,
    },
    {
        "name": "SOCOM",
        "fbx": "SOCOM.fbx",
        "tex": "T_SOCOM.png",
        "emissive": "T_SOCOM_Emmisive.png",
        "out_glb": "socom.glb",
        "scale": 0.78,
        "grip_raw": Vector((0.0, -0.132, -0.068)),
        "muzzle_raw": Vector((0.0, +0.426, +0.046)),
        "roughness": 0.65,
    },
    {
        "name": "Mac10",
        "fbx": "Mac10.fbx",
        "tex": "T_Mac10.png",
        "out_glb": "mac10.glb",
        "scale": 0.82,
        "grip_raw": Vector((0.0, -0.110, -0.052)),
        "muzzle_raw": Vector((0.0, +0.126, +0.045)),
        "roughness": 0.70,
    },
]


def export_one(cfg: dict) -> None:
    bpy.ops.wm.read_factory_settings(use_empty=True)
    src_fbx = os.path.join(GUNS_DIR, cfg["fbx"])
    src_tex = os.path.join(TEX_DIR, cfg["tex"])
    out_glb = os.path.join(GUNS_DIR, cfg["out_glb"])

    bpy.ops.import_scene.fbx(filepath=src_fbx)
    meshes = [o for o in bpy.data.objects if o.type == 'MESH']
    if not meshes:
        raise RuntimeError(f"No se encontró malla en {src_fbx}")

    bpy.ops.object.select_all(action='DESELECT')
    for m in meshes:
        m.select_set(True)
    bpy.context.view_layer.objects.active = meshes[0]
    if len(meshes) > 1:
        bpy.ops.object.join()
    gun_obj = bpy.context.view_layer.objects.active
    gun_obj.name = cfg["name"]

    bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)

    scale = cfg["scale"]
    grip_scaled = cfg["grip_raw"] * scale
    muzzle_local = (cfg["muzzle_raw"] - cfg["grip_raw"]) * scale

    xform = (
        Matrix.Translation(-grip_scaled)
        @ Matrix.Scale(scale, 4)
        @ Matrix.Rotation(math.pi, 4, 'Z')
    )
    gun_obj.data.transform(xform)
    gun_obj.data.update()

    # Material PSX con filtrado Closest (Nearest)
    gun_obj.data.materials.clear()
    img = bpy.data.images.load(src_tex)
    mat = bpy.data.materials.new(name=f"{cfg['name']}_PSX_Mat")
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()
    out_n = nt.nodes.new("ShaderNodeOutputMaterial")
    bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
    bsdf.inputs["Roughness"].default_value = cfg["roughness"]
    tex_n = nt.nodes.new("ShaderNodeTexImage")
    tex_n.image = img
    tex_n.interpolation = 'Closest'
    nt.links.new(tex_n.outputs["Color"], bsdf.inputs["Base Color"])

    if cfg.get("emissive"):
        em_path = os.path.join(TEX_DIR, cfg["emissive"])
        if os.path.exists(em_path):
            em_img = bpy.data.images.load(em_path)
            em_n = nt.nodes.new("ShaderNodeTexImage")
            em_n.image = em_img
            em_n.interpolation = 'Closest'
            if "Emission Color" in bsdf.inputs:
                nt.links.new(em_n.outputs["Color"], bsdf.inputs["Emission Color"])
                bsdf.inputs["Emission Strength"].default_value = 1.2

    nt.links.new(bsdf.outputs["BSDF"], out_n.inputs["Surface"])
    gun_obj.data.materials.append(mat)

    muzzle = bpy.data.objects.new("Muzzle", None)
    bpy.context.collection.objects.link(muzzle)
    muzzle.parent = gun_obj
    muzzle.location = muzzle_local

    xs = [v.co.x for v in gun_obj.data.vertices]
    ys = [v.co.y for v in gun_obj.data.vertices]
    zs = [v.co.z for v in gun_obj.data.vertices]
    print(
        f"[{cfg['name']}] {len(gun_obj.data.vertices)} verts, {len(gun_obj.data.polygons)} polis | "
        f"len={max(ys) - min(ys):.3f}m | "
        f"X=[{min(xs):.3f}..{max(xs):.3f}] Y=[{min(ys):.3f}..{max(ys):.3f}] Z=[{min(zs):.3f}..{max(zs):.3f}] | "
        f"Muzzle={tuple(round(c, 3) for c in muzzle_local)}"
    )

    bpy.ops.object.select_all(action='DESELECT')
    gun_obj.select_set(True)
    muzzle.select_set(True)
    bpy.context.view_layer.objects.active = gun_obj

    bpy.ops.export_scene.gltf(
        filepath=out_glb,
        export_format='GLB',
        use_selection=True,
        export_yup=True,
        export_texcoords=True,
        export_normals=True,
        export_materials='EXPORT',
        export_image_format='AUTO',
    )


def main():
    for cfg in WEAPONS:
        export_one(cfg)
    print(f">>> {len(WEAPONS)} ARMAS CLÁSICAS EXPORTADAS CORRECTAMENTE <<<")


if __name__ == "__main__":
    main()
