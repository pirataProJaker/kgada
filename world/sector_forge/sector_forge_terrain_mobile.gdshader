shader_type spatial;
render_mode depth_draw_opaque;

// Shader de terreno PSX optimizado para GPUs móviles Vulkan (PowerVR / Mali / Adreno):
// Solo 2 samplers 2D (atlas 4x2 de 7 tiles + máscara RGBA8 de desgaste/huellas),
// sin POSITION personalizado ni ramas complejas sobre texturas con mipmaps.

uniform sampler2D tex_atlas : source_color, filter_nearest;
uniform sampler2D tex_wear  : filter_linear;

uniform float has_wear_map = 0.0;

uniform float uv_scale = 0.14;
uniform float forest_uv_scale = 0.16;
uniform float gravel_uv_scale = 0.24;
uniform float rock_uv_scale = 0.085;
uniform float pad_uv_scale = 0.12;

uniform float has_water = 0.0;
uniform float water_level = -1.5;
uniform float shore_band = 2.6;

uniform vec3 grass_tint     : source_color = vec3(0.84, 0.89, 0.77);
uniform vec3 forest_tint    : source_color = vec3(0.90, 0.89, 0.82);
uniform vec3 dirt_tint      : source_color = vec3(0.88, 0.84, 0.78);
uniform vec3 gravel_tint    : source_color = vec3(0.76, 0.77, 0.75);
uniform vec3 rock_tint      : source_color = vec3(0.82, 0.84, 0.85);
uniform vec3 pad_tint       : source_color = vec3(0.86, 0.86, 0.84);
uniform vec3 wear_dirt_tint : source_color = vec3(0.85, 0.78, 0.67);
uniform vec3 wear_rut_tint  : source_color = vec3(0.54, 0.45, 0.36);

varying vec3 v_world_pos;
varying vec3 v_world_normal;
varying vec4 v_splat;
varying float v_cavity;
varying float v_forest;

float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float vnoise2(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float a = hash21(i);
	float b = hash21(i + vec2(1.0, 0.0));
	float c = hash21(i + vec2(0.0, 1.0));
	float d = hash21(i + vec2(1.0, 1.0));
	return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

vec3 sample_tile(float idx, vec2 world_uv) {
	float col = mod(idx, 4.0);
	float row = floor(idx * 0.25);
	vec2 u = clamp(fract(world_uv), vec2(0.004), vec2(0.996));
	vec2 tile_min = vec2(col * 0.25, row * 0.5);
	return texture(tex_atlas, tile_min + u * vec2(0.25, 0.5)).rgb;
}

void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_world_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	v_splat = COLOR;
	v_cavity = clamp(UV2.x, 0.72, 1.12);
	v_forest = clamp(UV2.y, 0.0, 1.0);
}

void fragment() {
	vec4 w = max(v_splat, vec4(0.0));
	float w_sum = max(w.r + w.g + w.b + w.a, 0.0001);
	w /= w_sum;

	vec2 wp_xz = v_world_pos.xz;
	vec2 uv_top = wp_xz * uv_scale;
	float macro = vnoise2(wp_xz * 0.022);
	float detail_n = vnoise2(wp_xz * 0.075 + vec2(17.3, 9.1));
	vec3 col = vec3(0.0);

	// 1. Pasto + suelo de bosque (tiles 0, 1, 2)
	if (w.r > 0.01) {
		float f_w = smoothstep(0.18, 0.78, v_forest + (detail_n - 0.5) * 0.34);
		float alt_w = smoothstep(0.42, 0.74, macro * 0.72 + detail_n * 0.28);
		vec3 meadow = mix(sample_tile(0.0, uv_top), sample_tile(1.0, uv_top * 1.12), alt_w);
		vec3 g_col = mix(meadow * grass_tint, sample_tile(2.0, wp_xz * forest_uv_scale) * forest_tint, f_w);
		float g_var = 0.91 + macro * 0.14 + (detail_n - 0.5) * 0.05;
		col += g_col * g_var * w.r;
	}

	// 2. Tierra seca + grava de orilla/pie de risco (tiles 3, 4)
	if (w.g > 0.01) {
		float shore_g = 0.0;
		if (has_water > 0.5) {
			float h_rel = v_world_pos.y - water_level;
			shore_g = 1.0 - smoothstep(0.35, max(shore_band + 0.8, 1.2), h_rel + (detail_n - 0.5) * 0.9);
		}
		float scree_g = smoothstep(0.10, 0.48, w.b + (detail_n - 0.5) * 0.16) * 0.72;
		float gr_w = clamp(max(shore_g, scree_g), 0.0, 1.0);
		vec3 d_col = mix(sample_tile(3.0, uv_top * 1.08) * dirt_tint, sample_tile(4.0, wp_xz * gravel_uv_scale) * gravel_tint, gr_w);
		float d_var = 0.92 + detail_n * 0.14;
		col += d_col * d_var * w.g;
	}

	// 3. Roca triplanar (tile 5)
	if (w.b > 0.01) {
		vec3 bn = pow(max(abs(v_world_normal), vec3(0.0001)), vec3(4.5));
		bn /= max(bn.x + bn.y + bn.z, 0.0001);
		vec3 r_col =
			sample_tile(5.0, vec2(-v_world_pos.z, v_world_pos.y) * rock_uv_scale + vec2(0.37, 0.61)) * bn.x +
			sample_tile(5.0, vec2(v_world_pos.x, v_world_pos.y) * rock_uv_scale) * bn.z +
			sample_tile(5.0, wp_xz * rock_uv_scale + vec2(0.19, 0.73)) * bn.y;
		float rn_a = vnoise2(vec2(v_world_pos.x * 0.029 - v_world_pos.y * 0.041, v_world_pos.z * 0.029 + v_world_pos.y * 0.033));
		float rn_b = vnoise2(vec2((v_world_pos.x + v_world_pos.z) * 0.068, v_world_pos.y * 0.082) + vec2(31.7, 12.4));
		float r_shade = 0.80 + rn_a * 0.24 + (rn_b - 0.5) * 0.14;
		vec3 r_tint_var = rock_tint * mix(vec3(0.95, 0.97, 1.02), vec3(1.04, 1.00, 0.93), rn_a);
		col += r_col * r_tint_var * r_shade * w.b;
	}

	// 4. Plataformas / pads (tile 6)
	if (w.a > 0.01) {
		vec3 p_col = sample_tile(6.0, wp_xz * pad_uv_scale) * pad_tint;
		float p_var = 0.95 + macro * 0.08;
		col += p_col * p_var * w.a;
	}

	// 5. Máscara de desgaste / huellas (tile 3 = tierra)
	if (has_wear_map > 0.5) {
		vec2 wear_rg = texture(tex_wear, UV).rg;
		if (wear_rg.r > 0.015 || wear_rg.g > 0.015) {
			float mask_ok = 1.0 - smoothstep(0.28, 0.68, w.b);
			if (has_water > 0.5) {
				mask_ok *= smoothstep(-0.30, 0.65, v_world_pos.y - water_level);
			}
			float n_fine = vnoise2(wp_xz * 0.42 + vec2(5.9, 23.4));
			float n_tuft = vnoise2(wp_xz * 1.15 + vec2(41.2, 13.7));
			float breakup = (n_fine - 0.5) * 0.24 + (n_tuft - 0.5) * 0.12 + (detail_n - 0.5) * 0.08;
			float dw = (wear_rg.r > 0.015) ? smoothstep(0.06, 0.84, (wear_rg.r + breakup) * mask_ok) : 0.0;
			float rw = (wear_rg.g > 0.015) ? smoothstep(0.10, 0.82, (wear_rg.g + (n_fine - 0.5) * 0.14) * mask_ok) : 0.0;

			if (dw > 0.005) {
				vec3 foot_dirt = sample_tile(3.0, wp_xz * (uv_scale * 1.18)) * wear_dirt_tint * (0.91 + n_fine * 0.14);
				col = mix(col, foot_dirt, dw);
			}
			if (rw > 0.005) {
				vec3 rut_dirt = sample_tile(3.0, wp_xz * (uv_scale * 1.55) + vec2(0.31, 0.47)) * wear_rut_tint * (0.86 + n_tuft * 0.16);
				col = mix(col, rut_dirt, rw * 0.94);
				col *= (1.0 - rw * 0.10);
			}
		}
	}

	float wet = 1.0;
	if (has_water > 0.5) {
		float h_w = v_world_pos.y - water_level;
		wet = mix(0.68, 1.0, smoothstep(-0.25, 0.72, h_w));
	}

	ALBEDO = col * v_cavity * wet;
	ROUGHNESS = mix(0.92, 0.58, 1.0 - wet);
	SPECULAR = 0.0;
}
