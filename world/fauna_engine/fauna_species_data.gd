class_name FaunaSpeciesData
extends Resource
## Contenedor de datos pre-horneados (VAT + Mesh + Textura) para una especie
## del Motor de Fauna Ultra-Optimizado.
##
## Permite renderizar cientos o miles de animales animados en 1 solo Draw Call
## vía MultiMeshInstance3D sin Skeleton3D ni AnimationPlayer por entidad.

const MAX_ANIMATIONS := 16

@export var species_id: String = ""
@export var display_name: String = ""
@export var vat_mesh: ArrayMesh = null
@export var albedo_texture: Texture2D = null
@export var vat_position_texture: Texture2D = null
@export var vat_normal_texture: Texture2D = null
@export var vat_bounds_min: Vector3 = Vector3(-1.0, -0.5, -1.0)
@export var vat_bounds_max: Vector3 = Vector3(1.0, 1.5, 1.0)
@export var vertex_count: int = 0
@export var total_frames: int = 0
## Mapa: anim_name (String) -> {"id": int, "start_frame": int, "frame_count": int, "fps": float, "loop": bool}
@export var animations: Dictionary = {}


func has_animation(anim_name: String) -> bool:
	return animations.has(anim_name)


func get_anim_id(anim_name: String) -> int:
	if animations.has(anim_name):
		return int(animations[anim_name].get("id", 0))
	return 0


func get_anim_info(anim_name: String) -> Dictionary:
	if animations.has(anim_name):
		return animations[anim_name]
	if animations.has("idle"):
		return animations["idle"]
	return {}


func is_anim_looping(anim_id: int) -> bool:
	for info in animations.values():
		if int(info.get("id", -1)) == anim_id:
			return bool(info.get("loop", true))
	return true


func get_anim_duration(anim_name: String) -> float:
	var info := get_anim_info(anim_name)
	if info.is_empty():
		return 0.5
	var frame_count := maxi(1, int(info.get("frame_count", 1)))
	var fps := maxf(1.0, float(info.get("fps", 24.0)))
	return float(frame_count) / fps


## Construye el arreglo fijo de 16 vec4(start_frame, frame_count, fps, loop_flag)
## listo para subir como uniform `anim_meta[16]` al shader VAT.
func build_anim_meta_array() -> PackedVector4Array:
	var arr := PackedVector4Array()
	arr.resize(MAX_ANIMATIONS)
	for i in range(MAX_ANIMATIONS):
		arr[i] = Vector4(0.0, 1.0, 24.0, 1.0)

	for anim_name in animations:
		var info: Dictionary = animations[anim_name]
		var idx := clampi(int(info.get("id", 0)), 0, MAX_ANIMATIONS - 1)
		var start_f := float(info.get("start_frame", 0))
		var count_f := float(maxi(1, int(info.get("frame_count", 1))))
		var fps := maxf(0.1, float(info.get("fps", 24.0)))
		var loop_f := 1.0 if bool(info.get("loop", true)) else 0.0
		arr[idx] = Vector4(start_f, count_f, fps, loop_f)

	return arr
