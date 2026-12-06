extends SceneTree
## Hornea todas las animaciones de un .glb con esqueleto en una textura VAT
## (Vertex Animation Texture) + FaunaSpeciesData (.res) listo para FaunaEngine.
##
## Uso:
##   Godot_v4.7.2-stable_win64_console.exe --headless --path . -s res://tools/bake_fauna_vat.gd

const FaunaSpeciesDataScript = preload("res://world/fauna_engine/fauna_species_data.gd")

const SPECIES_CONFIGS := {
	"pig": {
		"glb": "res://assets/fauna/pig/psx_pig.glb",
		"albedo": "res://assets/fauna/pig/psx_pig_albedo.png",
		"out": "res://assets/fauna/pig/pig_species.res",
		"display_name": "Cerdo PSX",
		"vocal": "oink",
	},
	"cow": {
		"glb": "res://assets/fauna/cow/psx_cow.glb",
		"albedo": "res://assets/fauna/cow/psx_cow_albedo.png",
		"out": "res://assets/fauna/cow/cow_species.res",
		"display_name": "Vaca PSX",
		"vocal": "moo",
	},
	"chicken": {
		"glb": "res://assets/fauna/chicken/psx_chicken.glb",
		"albedo": "res://assets/fauna/chicken/psx_chicken_albedo.png",
		"out": "res://assets/fauna/chicken/chicken_species.res",
		"display_name": "Gallina PSX",
		"vocal": "cluck",
	},
	"rat": {
		"glb": "res://assets/fauna/rat/psx_rat.glb",
		"albedo": "res://assets/fauna/rat/psx_rat_albedo.png",
		"out": "res://assets/fauna/rat/rat_species.res",
		"display_name": "Rata PSX",
		"vocal": "squeak",
	},
	"bear": {
		"glb": "res://assets/fauna/bear/psx_bear.glb",
		"albedo": "res://assets/fauna/bear/psx_bear_albedo.png",
		"out": "res://assets/fauna/bear/bear_species.res",
		"display_name": "Oso PSX",
		"vocal": "roar",
	},
	"boar": {
		"glb": "res://assets/fauna/boar/psx_boar.glb",
		"albedo": "res://assets/fauna/boar/psx_boar_albedo.png",
		"out": "res://assets/fauna/boar/boar_species.res",
		"display_name": "Jabalí PSX",
		"vocal": "oink",
	},
	"dog": {
		"glb": "res://assets/fauna/dog/psx_dog.glb",
		"albedo": "res://assets/fauna/dog/psx_dog_albedo.png",
		"out": "res://assets/fauna/dog/dog_species.res",
		"display_name": "Perro Pastor Alemán PSX",
		"vocal": "bark",
	},
	"vulture": {
		"glb": "res://assets/fauna/vulture/psx_vulture.glb",
		"albedo": "res://assets/fauna/vulture/psx_vulture_albedo.png",
		"out": "res://assets/fauna/vulture/vulture_species.res",
		"display_name": "Zopilote PSX",
		"vocal": "squawk",
		"extra_anims": [
			{"name": "fly",   "fps": 24.0, "loop": true},
			{"name": "glide", "fps": 14.0, "loop": true},
		],
	},
	"crow": {
		"glb": "res://assets/fauna/crow/psx_crow.glb",
		"albedo": "res://assets/fauna/crow/psx_crow_albedo.png",
		"out": "res://assets/fauna/crow/crow_species.res",
		"display_name": "Cuervo PSX",
		"vocal": "caw",
		"extra_anims": [
			{"name": "fly",   "fps": 26.0, "loop": true},
			{"name": "glide", "fps": 14.0, "loop": true},
		],
	},
	"pigeon": {
		"glb": "res://assets/fauna/pigeon/psx_pigeon.glb",
		"albedo": "res://assets/fauna/pigeon/psx_pigeon_albedo.png",
		"out": "res://assets/fauna/pigeon/pigeon_species.res",
		"display_name": "Paloma PSX",
		"vocal": "coo",
		"extra_anims": [
			{"name": "fly",   "fps": 28.0, "loop": true},
			{"name": "glide", "fps": 14.0, "loop": true},
		],
	},
	"owl": {
		"glb": "res://assets/fauna/owl/psx_owl.glb",
		"albedo": "res://assets/fauna/owl/psx_owl_albedo.png",
		"out": "res://assets/fauna/owl/owl_species.res",
		"display_name": "Búho PSX",
		"vocal": "hoot",
		"extra_anims": [
			{"name": "fly",   "fps": 24.0, "loop": true},
			{"name": "glide", "fps": 14.0, "loop": true},
		],
	},
}


func _get_target_species() -> String:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--species="):
			return arg.trim_prefix("--species=").strip_edges().to_lower()
	return "pig"


func _initialize() -> void:
	var species_id := _get_target_species()
	if not SPECIES_CONFIGS.has(species_id):
		push_error("[bake_vat] Especie desconocida: %s" % species_id)
		quit(1)
		return
	var cfg: Dictionary = SPECIES_CONFIGS[species_id]
	var src_glb: String = cfg["glb"]
	var src_albedo: String = cfg["albedo"]
	var out_res: String = cfg["out"]
	var display_name: String = cfg["display_name"]
	var vocal_anim: String = cfg["vocal"]

	var anim_specs := [
		{"name": "idle",     "fps": 12.0, "loop": true},
		{"name": "walk",     "fps": 24.0, "loop": true},
		{"name": "run",      "fps": 26.0, "loop": true},
		{"name": "eat",      "fps": 18.0, "loop": true},
		{"name": vocal_anim, "fps": 24.0, "loop": false},
		{"name": "hurt",     "fps": 24.0, "loop": false},
		{"name": "death",    "fps": 20.0, "loop": false},
	]
	if cfg.has("extra_anims"):
		for extra in cfg["extra_anims"]:
			anim_specs.append(extra)

	print("=== VAT BAKER (%s): %s ===" % [species_id, src_glb])
	var packed: PackedScene = load(src_glb) as PackedScene
	if packed == null:
		push_error("[bake_vat] No se pudo cargar %s" % src_glb)
		quit(1)
		return

	var instance: Node3D = packed.instantiate() as Node3D
	if instance == null:
		push_error("[bake_vat] La raíz de %s no es Node3D" % src_glb)
		quit(1)
		return

	root.add_child(instance)
	await process_frame

	var skel: Skeleton3D = _find_node_of_type(instance, "Skeleton3D") as Skeleton3D
	var mesh_inst: MeshInstance3D = _find_node_of_type(instance, "MeshInstance3D") as MeshInstance3D
	var anim_player: AnimationPlayer = _find_node_of_type(instance, "AnimationPlayer") as AnimationPlayer

	if skel == null or mesh_inst == null or anim_player == null:
		push_error("[bake_vat] Faltan nodos requeridos: skel=%s mesh=%s anim=%s" % [skel, mesh_inst, anim_player])
		quit(1)
		return

	var src_mesh: Mesh = mesh_inst.mesh
	if src_mesh == null or src_mesh.get_surface_count() == 0:
		push_error("[bake_vat] MeshInstance3D sin superficies")
		quit(1)
		return

	var arrays := src_mesh.surface_get_arrays(0)
	var base_verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var base_normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var base_uvs: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var bones_arr: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
	var weights_arr: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]

	var vert_count := base_verts.size()
	var influences_per_vert := bones_arr.size() / maxi(1, vert_count)
	var skin: Skin = mesh_inst.skin

	print("[bake_vat] Vértices=%d, Triángulos=%d, Influencias/vértice=%d, Huesos=%d" % [
		vert_count, indices.size() / 3, influences_per_vert, skel.get_bone_count()
	])
	print("[bake_vat] Animaciones detectadas en GLB: %s" % [anim_player.get_animation_list()])

	# Transformaciones relativas entre malla, esqueleto y raíz del modelo
	var inv_root := instance.global_transform.affine_inverse()
	var skel_to_root := inv_root * skel.global_transform
	var mesh_to_root := inv_root * mesh_inst.global_transform

	# -----------------------------------------------------------------
	# AUTO-VERIFICACIÓN 1: Pose de descanso debe coincidir con malla base
	# -----------------------------------------------------------------
	skel.reset_bone_poses()
	var rest_test := _eval_skinned_frame(
		skel, skin, skel_to_root, base_verts, base_normals, bones_arr, weights_arr, influences_per_vert
	)
	var rest_positions: PackedVector3Array = rest_test["positions"]
	var max_rest_err := 0.0
	var rest_min_y := INF
	var rest_min_z := INF
	var rest_max_z := -INF
	for vi in range(vert_count):
		var expected_pos := mesh_to_root * base_verts[vi]
		var err := rest_positions[vi].distance_to(expected_pos)
		max_rest_err = maxf(max_rest_err, err)
		rest_min_y = minf(rest_min_y, rest_positions[vi].y)
		rest_min_z = minf(rest_min_z, rest_positions[vi].z)
		rest_max_z = maxf(rest_max_z, rest_positions[vi].z)

	print("[bake_vat] Self-Check #1 (Rest Pose): max_err=%.6f m | min_y=%.4f | z=[%.4f, %.4f]" % [
		max_rest_err, rest_min_y, rest_min_z, rest_max_z
	])
	if max_rest_err > 0.002:
		push_error("[bake_vat] Error de skinning en pose de descanso: %.6f" % max_rest_err)
		quit(1)
		return

	# -----------------------------------------------------------------
	# MUESTREO DETERMINISTA DE TODAS LAS ANIMACIONES
	# -----------------------------------------------------------------
	anim_player.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
	var all_frames_pos: Array[PackedVector3Array] = []
	var all_frames_nrm: Array[PackedVector3Array] = []
	var anim_meta_dict: Dictionary = {}
	var anim_deltas: Dictionary = {}

	var frame_cursor := 0
	var b_min := Vector3(INF, INF, INF)
	var b_max := Vector3(-INF, -INF, -INF)

	for anim_id in range(anim_specs.size()):
		var spec: Dictionary = anim_specs[anim_id]
		var anim_name: String = str(spec["name"])
		var target_fps: float = float(spec["fps"])
		var is_loop: bool = bool(spec["loop"])

		var resolved_name := _resolve_anim_name(anim_player, anim_name)
		if resolved_name.is_empty():
			push_error("[bake_vat] No se encontró la animación '%s' en el GLB" % anim_name)
			quit(1)
			return

		var anim_res: Animation = anim_player.get_animation(resolved_name)
		var duration := maxf(0.05, anim_res.length)
		print("[bake_vat]   track_count(%s)=%d, dur=%.3f" % [resolved_name, anim_res.get_track_count(), duration])
		# Para loops, muestreamos N frames espaciados [0 .. duration) para evitar duplicar primer/último frame
		var frame_count := maxi(4, int(round(duration * target_fps)))
		var start_frame := frame_cursor

		anim_player.stop()
		anim_player.play(resolved_name)

		var first_frame_pos := PackedVector3Array()
		var max_anim_delta := 0.0

		for fi in range(frame_count):
			var t := 0.0
			if is_loop:
				t = (float(fi) / float(frame_count)) * duration
			else:
				t = (float(fi) / float(maxi(1, frame_count - 1))) * duration
			t = clampf(t, 0.0, duration)

			skel.reset_bone_poses()
			anim_player.seek(t, true)
			anim_player.advance(0.0)

			var sampled := _eval_skinned_frame(
				skel, skin, skel_to_root, base_verts, base_normals, bones_arr, weights_arr, influences_per_vert
			)
			var f_pos: PackedVector3Array = sampled["positions"]
			var f_nrm: PackedVector3Array = sampled["normals"]

			if fi == 0:
				first_frame_pos = f_pos
			else:
				for vi in range(vert_count):
					max_anim_delta = maxf(max_anim_delta, f_pos[vi].distance_to(first_frame_pos[vi]))

			for vi in range(vert_count):
				var p := f_pos[vi]
				b_min.x = minf(b_min.x, p.x)
				b_min.y = minf(b_min.y, p.y)
				b_min.z = minf(b_min.z, p.z)
				b_max.x = maxf(b_max.x, p.x)
				b_max.y = maxf(b_max.y, p.y)
				b_max.z = maxf(b_max.z, p.z)

			all_frames_pos.append(f_pos)
			all_frames_nrm.append(f_nrm)
			frame_cursor += 1

		anim_meta_dict[anim_name] = {
			"id": anim_id,
			"start_frame": start_frame,
			"frame_count": frame_count,
			"fps": target_fps,
			"loop": is_loop,
		}
		anim_deltas[anim_name] = max_anim_delta
		print("[bake_vat]   - %-6s: id=%d start=%3d frames=%2d dur=%.2fs delta_max=%.4f m" % [
			anim_name, anim_id, start_frame, frame_count, duration, max_anim_delta
		])

	# -----------------------------------------------------------------
	# AUTO-VERIFICACIÓN 2: Las animaciones realmente mueven los huesos
	# -----------------------------------------------------------------
	if float(anim_deltas.get("walk", 0.0)) < 0.05:
		push_error("[bake_vat] Self-Check #2 falló: 'walk' casi no movió vértices (%.4f)" % float(anim_deltas.get("walk", 0.0)))
		quit(1)
		return
	if float(anim_deltas.get(vocal_anim, 0.0)) < 0.02:
		push_error("[bake_vat] Self-Check #2 falló: '%s' casi no movió vértices (%.4f)" % [vocal_anim, float(anim_deltas.get(vocal_anim, 0.0))])
		quit(1)
		return
	if float(anim_deltas.get("death", 0.0)) < 0.12:
		push_error("[bake_vat] Self-Check #2 falló: 'death' casi no movió vértices (%.4f)" % float(anim_deltas.get("death", 0.0)))
		quit(1)
		return

	var total_frames := frame_cursor
	b_min -= Vector3(0.02, 0.02, 0.02)
	b_max += Vector3(0.02, 0.02, 0.02)
	var b_span := b_max - b_min
	b_span.x = maxf(b_span.x, 0.001)
	b_span.y = maxf(b_span.y, 0.001)
	b_span.z = maxf(b_span.z, 0.001)

	# -----------------------------------------------------------------
	# CODIFICAR TEXTURAS VAT (16-bit hi/lo RGBA8 + Normales RGBA8)
	# -----------------------------------------------------------------
	var pos_img := Image.create(vert_count, total_frames * 2, false, Image.FORMAT_RGBA8)
	var nrm_img := Image.create(vert_count, total_frames, false, Image.FORMAT_RGBA8)

	for f_idx in range(total_frames):
		var f_pos: PackedVector3Array = all_frames_pos[f_idx]
		var f_nrm: PackedVector3Array = all_frames_nrm[f_idx]
		for v_idx in range(vert_count):
			var p := f_pos[v_idx]
			var nx := clampf((p.x - b_min.x) / b_span.x, 0.0, 1.0)
			var ny := clampf((p.y - b_min.y) / b_span.y, 0.0, 1.0)
			var nz := clampf((p.z - b_min.z) / b_span.z, 0.0, 1.0)

			var qx := clampi(int(round(nx * 65535.0)), 0, 65535)
			var qy := clampi(int(round(ny * 65535.0)), 0, 65535)
			var qz := clampi(int(round(nz * 65535.0)), 0, 65535)

			pos_img.set_pixel(v_idx, f_idx * 2, Color8((qx >> 8) & 255, (qy >> 8) & 255, (qz >> 8) & 255, 255))
			pos_img.set_pixel(v_idx, f_idx * 2 + 1, Color8(qx & 255, qy & 255, qz & 255, 255))

			var n := f_nrm[v_idx].normalized()
			var r_u8 := clampi(int(round((n.x * 0.5 + 0.5) * 255.0)), 0, 255)
			var g_u8 := clampi(int(round((n.y * 0.5 + 0.5) * 255.0)), 0, 255)
			var b_u8 := clampi(int(round((n.z * 0.5 + 0.5) * 255.0)), 0, 255)
			nrm_img.set_pixel(v_idx, f_idx, Color8(r_u8, g_u8, b_u8, 255))

	var pos_tex := ImageTexture.create_from_image(pos_img)
	var nrm_tex := ImageTexture.create_from_image(nrm_img)

	# Cargar textura difusa pixel-art sin compresión con pérdida
	var albedo_abs := ProjectSettings.globalize_path(src_albedo)
	var albedo_img := Image.load_from_file(albedo_abs)
	if albedo_img == null or albedo_img.is_empty():
		push_error("[bake_vat] No se pudo cargar %s" % albedo_abs)
		quit(1)
		return
	var albedo_tex := ImageTexture.create_from_image(albedo_img)

	# -----------------------------------------------------------------
	# CONSTRUIR MALLA ESTÁTICA VAT (con UV2 = índice de vértice exacto)
	# -----------------------------------------------------------------
	var uv2s := PackedVector2Array()
	uv2s.resize(vert_count)
	for vi in range(vert_count):
		uv2s[vi] = Vector2((float(vi) + 0.5) / float(vert_count), 0.5)

	var out_arrays := []
	out_arrays.resize(Mesh.ARRAY_MAX)
	out_arrays[Mesh.ARRAY_VERTEX] = rest_positions
	out_arrays[Mesh.ARRAY_NORMAL] = rest_test["normals"]
	out_arrays[Mesh.ARRAY_TEX_UV] = base_uvs
	out_arrays[Mesh.ARRAY_TEX_UV2] = uv2s
	out_arrays[Mesh.ARRAY_INDEX] = indices

	var vat_mesh := ArrayMesh.new()
	vat_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, out_arrays)
	vat_mesh.custom_aabb = AABB(b_min - Vector3(0.2, 0.2, 0.2), (b_max - b_min) + Vector3(0.4, 0.4, 0.4))

	var species_res: FaunaSpeciesData = FaunaSpeciesDataScript.new()
	species_res.species_id = species_id
	species_res.display_name = display_name
	species_res.vat_mesh = vat_mesh
	species_res.albedo_texture = albedo_tex
	species_res.vat_position_texture = pos_tex
	species_res.vat_normal_texture = nrm_tex
	species_res.vat_bounds_min = b_min
	species_res.vat_bounds_max = b_max
	species_res.vertex_count = vert_count
	species_res.total_frames = total_frames
	species_res.animations = anim_meta_dict

	var save_err := ResourceSaver.save(species_res, out_res)
	if save_err != OK:
		push_error("[bake_vat] Error guardando %s: %d" % [out_res, save_err])
		quit(1)
		return

	print("=== VAT HORNEADO EXITOSAMENTE: %s (%d frames totales, bounds %s .. %s) ===" % [
		out_res, total_frames, b_min, b_max
	])
	quit(0)


func _eval_skinned_frame(
	skel: Skeleton3D,
	skin: Skin,
	skel_to_root: Transform3D,
	base_verts: PackedVector3Array,
	base_normals: PackedVector3Array,
	bones_arr: PackedInt32Array,
	weights_arr: PackedFloat32Array,
	influences: int
) -> Dictionary:
	var vert_count := base_verts.size()
	var bind_count := skin.get_bind_count() if skin != null else skel.get_bone_count()
	var bone_mats: Array[Transform3D] = []
	bone_mats.resize(bind_count)

	for bi in range(bind_count):
		var skel_b := bi
		var inv_bind := Transform3D.IDENTITY
		if skin != null:
			skel_b = skin.get_bind_bone(bi)
			if skel_b < 0:
				var bname := skin.get_bind_name(bi)
				if not bname.is_empty():
					skel_b = skel.find_bone(bname)
			inv_bind = skin.get_bind_pose(bi)
		else:
			inv_bind = skel.get_bone_global_rest(skel_b).affine_inverse()
		if skel_b < 0 or skel_b >= skel.get_bone_count():
			bone_mats[bi] = skel_to_root
			continue
		var pose_mat := skel.get_bone_global_pose(skel_b)
		bone_mats[bi] = skel_to_root * pose_mat * inv_bind

	var out_pos := PackedVector3Array()
	var out_nrm := PackedVector3Array()
	out_pos.resize(vert_count)
	out_nrm.resize(vert_count)

	for vi in range(vert_count):
		var v := base_verts[vi]
		var n := base_normals[vi]
		var acc_p := Vector3.ZERO
		var acc_n := Vector3.ZERO
		var total_w := 0.0
		var base_i := vi * influences

		for k in range(influences):
			var w := weights_arr[base_i + k]
			if w <= 0.00001:
				continue
			var b_idx := bones_arr[base_i + k]
			if b_idx < 0 or b_idx >= bind_count:
				continue
			var m := bone_mats[b_idx]
			acc_p += (m * v) * w
			acc_n += (m.basis * n) * w
			total_w += w

		if total_w > 0.00001:
			out_pos[vi] = acc_p / total_w
			var nlen := acc_n.length()
			out_nrm[vi] = (acc_n / nlen) if nlen > 0.0001 else Vector3.UP
		else:
			out_pos[vi] = skel_to_root * v
			out_nrm[vi] = (skel_to_root.basis * n).normalized()

	return {"positions": out_pos, "normals": out_nrm}


func _resolve_anim_name(ap: AnimationPlayer, target: String) -> String:
	if ap.has_animation(target):
		return target
	for candidate in ap.get_animation_list():
		if str(candidate).to_lower() == target.to_lower() or str(candidate).to_lower().ends_with("/" + target.to_lower()):
			return str(candidate)
	return ""


func _find_node_of_type(node: Node, type_name: String) -> Node:
	if node.get_class() == type_name:
		return node
	for child in node.get_children():
		var found := _find_node_of_type(child, type_name)
		if found != null:
			return found
	return null
