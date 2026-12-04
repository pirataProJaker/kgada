"""
Normaliza `assets/guns/OldDacuiriGuns/AK47.fbx` + `Textures/T_AK47.png` en un GLB listo para Godot:
  `assets/guns/OldDacuiriGuns/ak47.glb`

Convenciones estándar de arma para `PSX_Human_Rig` (`WeaponSocket.R`):
- Escala realista para humano de 1.80 m: 0.92 (~0.892 m de largo total).
- Orientación nativa: cañón hacia +Y en Blender (= -Z frente en Godot), miras hacia +Z (= +Y arriba en Godot).
- Origen (0, 0, 0) ubicado exactamente en el centro de la empuñadura (pistol grip), de modo que
  al adjuntar `ak47.glb` a un `BoneAttachment3D` en `WeaponSocket.R` con `Transform3D.IDENTITY`,
  el arma queda instantáneamente empuñada en la mano derecha!
- Incluye nodo Empty `Muzzle` en la punta del cañón para efectos de disparo / raycasts.
"""

import math
import os
import bpy
from mathutils import Vector, Matrix

PROJECT_DIR = r"C:\Users\Eduardo Contreras\Documents\play-sector-x"
GUNS_DIR = os.path.join(PROJECT_DIR, "assets", "guns", "OldDacuiriGuns")
SRC_FBX = os.path.join(GUNS_DIR, "AK47.fbx")
SRC_TEX = os.path.join(GUNS_DIR, "Textures", "T_AK47.png")
OUT_GLB = os.path.join(GUNS_DIR, "ak47.glb")

AK_SCALE = 0.92
# Centro exacto de la empuñadura (pistol grip) en espacio volteado (+Y frente) a escala 0.92:
PISTOL_GRIP_OFFSET = Vector((0.0, -0.112, -0.088))
# Guardamano de madera (objetivo de mano izquierda) y boca del cañón relativos al pistol grip:
HANDGUARD_LOCAL = Vector((0.0, +0.235, -0.014)) - PISTOL_GRIP_OFFSET   # (0.0, +0.347, +0.074)
MUZZLE_LOCAL    = Vector((0.0, +0.504, +0.008)) - PISTOL_GRIP_OFFSET   # (0.0, +0.616, +0.096)


def main():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.fbx(filepath=SRC_FBX)

    ak_obj = bpy.data.objects["AK47"]
    bpy.ops.object.select_all(action='DESELECT')
    ak_obj.select_set(True)
    bpy.context.view_layer.objects.active = ak_obj

    # Congelar transformación original del FBX en la geometría
    bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)

    # Voltear 180° en Z (para que el cañón apunte a +Y en Blender = -Z en Godot), escalar 0.92
    # y trasladar de modo que el centro de la empuñadura quede en (0, 0, 0).
    xform = (
        Matrix.Translation(-PISTOL_GRIP_OFFSET)
        @ Matrix.Scale(AK_SCALE, 4)
        @ Matrix.Rotation(math.pi, 4, 'Z')
    )
    ak_obj.data.transform(xform)
    ak_obj.data.update()

    # Vincular textura PSX `T_AK47.png` con filtrado Nearest ('Closest')
    ak_obj.data.materials.clear()
    img = bpy.data.images.load(SRC_TEX)
    mat = bpy.data.materials.new(name="AK47_PSX_Mat")
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()
    out_n = nt.nodes.new("ShaderNodeOutputMaterial")
    bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
    bsdf.inputs["Roughness"].default_value = 0.78
    tex_n = nt.nodes.new("ShaderNodeTexImage")
    tex_n.image = img
    tex_n.interpolation = 'Closest'
    nt.links.new(tex_n.outputs["Color"], bsdf.inputs["Base Color"])
    nt.links.new(bsdf.outputs["BSDF"], out_n.inputs["Surface"])
    ak_obj.data.materials.append(mat)

    # Añadir nodo Empty `Muzzle` como hijo de AK47 en la boca exacta del cañón
    muzzle = bpy.data.objects.new("Muzzle", None)
    bpy.context.collection.objects.link(muzzle)
    muzzle.parent = ak_obj
    muzzle.location = MUZZLE_LOCAL

    xs = [v.co.x for v in ak_obj.data.vertices]
    ys = [v.co.y for v in ak_obj.data.vertices]
    zs = [v.co.z for v in ak_obj.data.vertices]
    print(f"[ak47] Normalizado ({len(ak_obj.data.vertices)} verts, {len(ak_obj.data.polygons)} polis)")
    print(f"[ak47] Bounds locales (pistol grip en 0,0,0): X=[{min(xs):.3f}..{max(xs):.3f}] Y=[{min(ys):.3f}..{max(ys):.3f}] Z=[{min(zs):.3f}..{max(zs):.3f}]")
    print(f"[ak47] Handguard local (mano izq): {tuple(round(c, 3) for c in HANDGUARD_LOCAL)}")
    print(f"[ak47] Muzzle local: {tuple(round(c, 3) for c in MUZZLE_LOCAL)}")

    bpy.ops.object.select_all(action='DESELECT')
    ak_obj.select_set(True)
    muzzle.select_set(True)
    bpy.context.view_layer.objects.active = ak_obj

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
    print(f">>> AK47 GLB EXPORTADO EN: {OUT_GLB} <<<")


if __name__ == "__main__":
    main()
