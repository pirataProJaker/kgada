shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_disabled, diffuse_lambert, specular_disabled;

// =========================================================================
// SHADER VAT (VERTEX ANIMATION TEXTURE) - MOTOR DE FAUNA (PLAY SECTOR X)
// =========================================================================
// Renderiza cientos/miles de animales animados en 1 solo Draw Call:
// - UV   : Coordenadas del atlas pixel-art difuso.
// - UV2.x: Centro horizontal exacto del vértice en la textura VAT.
// - vat_position_tex: RGBA8 sin source_color, 16-bit hi/lo en filas (frame*2, frame*2+1).
// - vat_normal_tex  : RGBA8 sin source_color, normales XYZ [0..255] en fila (frame).
// - INSTANCE_CUSTOM :
//     x = start_frame
//     y = signed_frame_count (>0 loop, <0 one-shot; 0 = fallback idle)
//     z = effective_fps
//     w = anim_time_offset (local_elapsed = max(engine_time - w, 0.0))
// - COLOR           : rgb = tinte sutil por individuo, a = hurt flash (>0.95)

uniform sampler2D albedo_tex : source_color, filter_nearest, repeat_disable;
uniform sampler2D vat_position_tex : filter_nearest, repeat_disable;
uniform sampler2D vat_normal_tex : filter_nearest, repeat_disable;

uniform vec3 vat_bounds_min = vec3(-1.0, -0.5, -1.0);
uniform vec3 vat_bounds_max = vec3(1.0, 1.5, 1.0);
uniform float engine_time = 0.0;

uniform float psx_snap_strength : hint_range(0.0, 1.0) = 0.0;
uniform vec2 psx_snap_res = vec2(320.0, 240.0);

varying vec3 v_tint;
varying float v_hurt_flash;
varying float v_blink_seed;

vec3 decode_vat_position(float u_vert, int frame_row, float pos_tex_h) {
	float v_hi = (float(frame_row * 2) + 0.5) / pos_tex_h;
	float v_lo = (float(frame_row * 2 + 1) + 0.5) / pos_tex_h;
	vec3 hi = textureLod(vat_position_tex, vec2(u_vert, v_hi), 0.0).rgb;
	vec3 lo = textureLod(vat_position_tex, vec2(u_vert, v_lo), 0.0).rgb;
	vec3 q = round(hi * 255.0) * 256.0 + round(lo * 255.0);
	vec3 norm_pos = q / 65535.0;
	return mix(vat_bounds_min, vat_bounds_max, norm_pos);
}

vec3 decode_vat_normal(float u_vert, int frame_row, float nrm_tex_h) {
	float v = (float(frame_row) + 0.5) / nrm_tex_h;
	vec3 enc = textureLod(vat_normal_tex, vec2(u_vert, v), 0.0).rgb;
	vec3 n = enc * 2.0 - 1.0;
	float len = length(n);
	return len > 0.0001 ? (n / len) : vec3(0.0, 1.0, 0.0);
}

void vertex() {
	float u_vert = UV2.x;
	float pos_tex_h = max(float(textureSize(vat_position_tex, 0).y), 2.0);
	float nrm_tex_h = max(float(textureSize(vat_normal_tex, 0).y), 1.0);

	v_tint = COLOR.rgb;
	v_hurt_flash = COLOR.a > 0.95 ? 1.0 : 0.0;
	v_blink_seed = INSTANCE_CUSTOM.w + MODEL_MATRIX[3].x * 0.37 + MODEL_MATRIX[3].z * 0.61;

	float start_f = INSTANCE_CUSTOM.x;
	float signed_cnt = INSTANCE_CUSTOM.y;
	float fps = INSTANCE_CUSTOM.z;
	float time_offset = INSTANCE_CUSTOM.w;

	// Fallback seguro si se dibuja en MeshInstance3D sin INSTANCE_CUSTOM
	if (abs(signed_cnt) < 0.5) {
		start_f = 0.0;
		signed_cnt = 14.0;
		fps = 12.0;
		time_offset = 0.0;
	}

	bool is_loop = signed_cnt > 0.0;
	float count_f = max(abs(signed_cnt), 1.0);
	float local_elapsed = max(engine_time - time_offset, 0.0);
	float raw_f = local_elapsed * max(fps, 0.01);

	float f0;
	float f1;
	float frac_t;

	if (is_loop) {
		float wrapped = mod(raw_f, count_f);
		f0 = floor(wrapped);
		f1 = mod(f0 + 1.0, count_f);
		frac_t = wrapped - f0;
	} else {
		float clamped = clamp(raw_f, 0.0, count_f - 1.0);
		f0 = floor(clamped);
		f1 = min(f0 + 1.0, count_f - 1.0);
		frac_t = clamped - f0;
	}

	int row0 = int(start_f + f0);
	int row1 = int(start_f + f1);

	vec3 p0 = decode_vat_position(u_vert, row0, pos_tex_h);
	vec3 p1 = decode_vat_position(u_vert, row1, pos_tex_h);
	VERTEX = mix(p0, p1, frac_t);

	vec3 n0 = decode_vat_normal(u_vert, row0, nrm_tex_h);
	vec3 n1 = decode_vat_normal(u_vert, row1, nrm_tex_h);
	vec3 nm = mix(n0, n1, frac_t);
	float nlen = length(nm);
	NORMAL = nlen > 0.0001 ? (nm / nlen) : vec3(0.0, 1.0, 0.0);

	vec4 clip_pos = PROJECTION_MATRIX * MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	if (psx_snap_strength > 0.001 && clip_pos.w > 0.0) {
		vec2 snapped = round((clip_pos.xy / clip_pos.w) * psx_snap_res) / psx_snap_res;
		clip_pos.xy = mix(clip_pos.xy, snapped * clip_pos.w, psx_snap_strength);
	}
	POSITION = clip_pos;
}

void fragment() {
	vec3 tex_col = texture(albedo_tex, UV).rgb;

	// Parpadeo barato en GPU para planos 2D de ojos (UV en esquina reservada 2x2: u<0.032, v<0.032)
	// Sin huesos ni CPU; cada animal parpadea en su propio ciclo cada ~3.2s..5.8s durante 0.14s
	if (UV.x < 0.032 && UV.y < 0.032) {
		float period = 3.2 + fract(abs(v_blink_seed) * 1.37) * 2.6;
		float phase = mod(engine_time + abs(v_blink_seed) * 5.13, period);
		float blink_start = period - 0.14;
		if (phase > blink_start) {
			// Barrido rápido de párpado de arriba hacia abajo (0 -> 1 -> 0)
			float close_amt = 1.0 - abs(((phase - blink_start) / 0.14) * 2.0 - 1.0);
			float local_v = clamp(UV.y / 0.030, 0.0, 1.0);
			if (local_v < close_amt * 1.15) {
				tex_col = texture(albedo_tex, vec2(0.047, 0.015)).rgb;
			}
		}
	}

	tex_col *= v_tint;
	vec3 final_col = mix(tex_col, vec3(1.0, 0.30, 0.25), v_hurt_flash * 0.72);
	ALBEDO = final_col;
	ROUGHNESS = 0.92;
	METALLIC = 0.0;
}

void light() {
	// Sombreado suave Half-Lambert estilo PS1 para respetar las sombras pintadas en el pixel-art
	float ndl = dot(NORMAL, LIGHT) * 0.35 + 0.65;
	DIFFUSE_LIGHT += clamp(ndl, 0.0, 1.0) * mix(0.55, 1.0, ATTENUATION) * LIGHT_COLOR / PI;
}
