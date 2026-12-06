"""
Normaliza `assets/guns/OldDacuiriGuns/Python.fbx` + `Textures/T_Python.png` en un GLB listo para Godot:
  `assets/guns/OldDacuiriGuns/python.glb`

Convenciones estándar de arma para `PSX_Human_Rig` (`WeaponSocket.R`) y vista primera persona (`FirstPersonArms`):
- Escala realista de revólver Colt Python 6" para humano de 1.80 m: 0.80 (~0.302 m de largo total).
- Orientación nativa: cañón hacia +Y en Blender (= -Z frente en Godot), miras/martillo hacia +Z (= +Y arriba en Godot).
- Origen (0, 0, 0) ubicado exactamente en el centro de la empuñadura de madera (pistol grip), de modo que
  al adjuntar `python.glb` a un `BoneAttachment3D` en `WeaponSocket.R` con `Transform3D.IDENTITY`,
  el revólver queda instantáneamente empuñado en la mano derecha.
- Incluye nodo Empty `Muzzle` en la boca exacta del cañón para trazado / fogonazo / raycasts.
"""

import math
import os
import bpy
from mathutils import Vector, Matrix

PROJECT_DIR = r"C:\Users\Eduardo Contreras\Documents\play-sector-x"
GUNS_DIR = os.path.join(PROJECT_DIR, "assets", "guns", "OldDacuiriGuns")
SRC_FBX = os.path.join(GUNS_DIR, "Python.fbx")
SRC_TEX = os.path.join(GUNS_DIR, "Textures", "T_Python.png")
OUT_GLB = os.path.join(GUNS_DIR, "python.glb")

PYTHON_SCALE = 0.80
# Centro exacto de la empuñadura de madera en espacio volteado (+Y frente) a escala 0.80:
PISTOL_GRIP_OFFSET = Vector((0.0, -0.075, -0.042))
# Puntos locales de referencia relativos a la empuñadura (0, 0, 0):
GRIP_BASE_LOCAL = Vector((0.0, -0.108, -0.092)) - PISTOL_GRIP_OFFSET  # (0.0, -0.033, -0.050)
CYLINDER_LOCAL  = Vector((0.0, +0.025, +0.036)) - PISTOL_GRIP_OFFSET  # (0.0, +0.100, +0.078)
MUZZLE_LOCAL    = Vector((0.0, +0.1605, +0.0533)) - PISTOL_GRIP_OFFSET  # (0.0, +0.2355, +0.0953)


def main():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.fbx(filepath=SRC_FBX)

    gun_obj = bpy.data.objects["Python"]
    bpy.ops.object.select_all(action='DESELECT')
    gun_obj.select_set(True)
    bpy.context.view_layer.objects.active = gun_obj

    # Congelar transformación original del FBX en la geometría
    bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)

    # Voltear 180° en Z (para que el cañón apunte a +Y en Blender = -Z en Godot), escalar 0.80
    # y trasladar de modo que el centro de la empuñadura quede en (0, 0, 0).
    xform = (
        Matrix.Translation(-PISTOL_GRIP_OFFSET)
        @ Matrix.Scale(PYTHON_SCALE, 4)
        @ Matrix.Rotation(math.pi, 4, 'Z')
    )
    gun_obj.data.transform(xform)
    gun_obj.data.update()

    # Vincular textura PSX `T_Python.png` con filtrado Nearest ('Closest') y acabado metálico-mate limpio
    gun_obj.data.materials.clear()
    img = bpy.data.images.load(SRC_TEX)
    mat = bpy.data.materials.new(name="Python_PSX_Mat")
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()
    out_n = nt.nodes.new("ShaderNodeOutputMaterial")
    bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
    bsdf.inputs["Roughness"].default_value = 0.65
    if "Specular IOR Level" in bsdf.inputs:
        bsdf.inputs["Specular IOR Level"].default_value = 0.35
    tex_n = nt.nodes.new("ShaderNodeTexImage")
    tex_n.image = img
    tex_n.interpolation = 'Closest'
    nt.links.new(tex_n.outputs["Color"], bsdf.inputs["Base Color"])
    nt.links.new(bsdf.outputs["BSDF"], out_n.inputs["Surface"])
    gun_obj.data.materials.append(mat)

    # Añadir nodo Empty `Muzzle` como hijo de Python en la boca exacta del cañón
    muzzle = bpy.data.objects.new("Muzzle", None)
    bpy.context.collection.objects.link(muzzle)
    muzzle.parent = gun_obj
    muzzle.location = MUZZLE_LOCAL

    xs = [v.co.x for v in gun_obj.data.vertices]
    ys = [v.co.y for v in gun_obj.data.vertices]
    zs = [v.co.z for v in gun_obj.data.vertices]
    print(f"[python] Normalizado ({len(gun_obj.data.vertices)} verts, {len(gun_obj.data.polygons)} tris)")
    print(f"[python] Bounds locales (grip en 0,0,0): X=[{min(xs):.3f}..{max(xs):.3f}] Y=[{min(ys):.3f}..{max(ys):.3f}] Z=[{min(zs):.3f}..{max(zs):.3f}]")
    print(f"[python] Grip base local: {tuple(round(c, 4) for c in GRIP_BASE_LOCAL)}")
    print(f"[python] Cylinder local:  {tuple(round(c, 4) for c in CYLINDER_LOCAL)}")
    print(f"[python] Muzzle local:    {tuple(round(c, 4) for c in MUZZLE_LOCAL)}")

    bpy.ops.object.select_all(action='DESELECT')
    gun_obj.select_set(True)
    muzzle.select_set(True)
    bpy.context.view_layer.objects.active = gun_obj

    bpy.ops.export_scene.gltf(
        filepath=OUT_GLB,
        export_format='GLB',
        use_selection=True,
        export_yup=True,
        export_texcoords=True,
        export_normals=True,
        export_materials='EXPORT',
        export_image_format='AUTO',
    )
    print(f">>> PYTHON GLB EXPORTADO EN: {OUT_GLB} <<<")


if __name__ == "__main__":
    main()
