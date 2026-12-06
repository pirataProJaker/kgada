shader_type spatial;
render_mode diffuse_lambert, specular_disabled;

// Shader de terreno PSX optimizado para SectorForge:
// - Pesos de splat pre-horneados en COLOR (R=pasto/bosque, G=tierra/grava, B=roca, A=pad/concreto)
// - UV2.x = oclusión de cavidad/relieve pre-horneada (cero costo SSAO en móvil)
// - UV2.y = máscara de suelo de bosque pre-horneada bajo `forest_zones`
// - Proyección triplanar suave con salto de ejes despreciables (<=0.03) en roca:
//   elimina el estiramiento UV, las franjas horizontales y las costuras a 45° en montañas
// - Ruido macro barato (sin lecturas de textura extra) para romper el tileo en mapas de 1 km²

uniform sampler2D tex_grass        : source_color, filter_nearest_mipmap, repeat_enable;
uniform sampler2D tex_grass_alt    : source_color, filter_nearest_mipmap, repeat_enable;
uniform sampler2D tex_forest_floor : source_color, filter_nearest_mipmap, repeat_enable;
uniform sampler2D tex_dirt         : source_color, filter_nearest_mipmap, repeat_enable;
uniform sampler2D tex_gravel       : source_color, filter_nearest_mipmap, repeat_enable;
uniform sampler2D tex_rock         : source_color, filter_nearest_mipmap, repeat_enable;
uniform sampler2D tex_pad          : source_color, filter_nearest_mipmap, repeat_enable;
uniform sampler2D tex_wear         : filter_linear_mipmap, repeat_disable;

uniform float has_wear_map = 0.0;

uniform float uv_scale = 0.14;
uniform float forest_uv_scale = 0.16;
uniform float gravel_uv_scale = 0.24;
uniform float rock_uv_scale = 0.085;
uniform float pad_uv_scale = 0.12;
uniform float vertex_snap_precision = 0.0;

uniform float has_water = 0.0;
uniform float water_level = -1.5;
uniform float shore_band = 2.6;

uniform vec3 grass_tint  : source_color = vec3(0.84, 0.89, 0.77);
uniform vec3 forest_tint : source_color = vec3(0.90, 0.89, 0.82);
uniform vec3 dirt_tint   : source_color = vec3(0.88, 0.84, 0.78);
uniform vec3 gravel_tint : source_color = vec3(0.76, 0.77, 0.75);
uniform vec3 rock_tint   : source_color = vec3(0.82, 0.84, 0.85);
uniform vec3 pad_tint    : source_color = vec3(0.86, 0.86, 0.84);
uniform vec3 wear_dirt_tint : source_color = vec3(0.85, 0.78, 0.67);
uniform vec3 wear_rut_tint  : source_color = vec3(0.54, 0.45, 0.36);

varying vec3 v_world_pos;
varying vec3 v_world_normal;
varying vec4 v_splat;
varying float v_cavity;
varying float v_forest;

// Ruido de valor 2D barato para variar parches de pasto y romper tileo de roca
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

void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_world_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	v_splat = COLOR;
	v_cavity = clamp(UV2.x, 0.72, 1.12);
	v_forest = clamp(UV2.y, 0.0, 1.0);

	vec4 clip = PROJECTION_MATRIX * MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	if (vertex_snap_precision > 1.0) {
		clip.xy = floor((clip.xy / clip.w) * vertex_snap_precision + 0.5) / vertex_snap_precision * clip.w;
	}
	POSITION = clip;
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

	// 1. Pasto de pradera + parches de pasto silvestre + suelo de bosque bajo arboledas
	if (w.r > 0.01) {
		float f_w = smoothstep(0.18, 0.78, v_forest + (detail_n - 0.5) * 0.34);
		vec3 g_col = vec3(0.0);
		if (f_w < 0.98) {
			float alt_w = smoothstep(0.42, 0.74, macro * 0.72 + detail_n * 0.28);
			vec3 meadow = vec3(0.0);
			if (alt_w < 0.98) {
				meadow += texture(tex_grass, uv_top).rgb * (1.0 - alt_w);
			}
			if (alt_w > 0.02) {
				meadow += texture(tex_grass_alt, uv_top * 1.12).rgb * alt_w;
			}
			g_col += meadow * grass_tint * (1.0 - f_w);
		}
		if (f_w > 0.02) {
			g_col += texture(tex_forest_floor, wp_xz * forest_uv_scale).rgb * forest_tint * f_w;
		}
		float g_var = 0.91 + macro * 0.14 + (detail_n - 0.5) * 0.05;
		col += g_col * g_var * w.r;
	}

	// 2. Tierra seca (caminos / medias laderas) + grava natural en orillas de río y pie de acantilado
	if (w.g > 0.01) {
		float shore_g = 0.0;
		if (has_water > 0.5) {
			float h_rel = v_world_pos.y - water_level;
			shore_g = 1.0 - smoothstep(0.35, max(shore_band + 0.8, 1.2), h_rel + (detail_n - 0.5) * 0.9);
		}
		float scree_g = smoothstep(0.10, 0.48, w.b + (detail_n - 0.5) * 0.16) * 0.72;
		float gr_w = clamp(max(shore_g, scree_g), 0.0, 1.0);

		vec3 d_col = vec3(0.0);
		if (gr_w < 0.98) {
			d_col += texture(tex_dirt, uv_top * 1.08).rgb * dirt_tint * (1.0 - gr_w);
		}
		if (gr_w > 0.02) {
			d_col += texture(tex_gravel, wp_xz * gravel_uv_scale).rgb * gravel_tint * gr_w;
		}
		float d_var = 0.92 + detail_n * 0.14;
		col += d_col * d_var * w.g;
	}

	// 3. Roca de montaña con proyección triplanar suave (sin costuras a 45° ni estiramiento vertical)
	if (w.b > 0.01) {
		vec3 bn = pow(max(abs(v_world_normal), vec3(0.0001)), vec3(4.5));
		bn /= max(bn.x + bn.y + bn.z, 0.0001);

		vec3 r_col = vec3(0.0);
		if (bn.x > 0.03) {
			r_col += texture(tex_rock, vec2(-v_world_pos.z, v_world_pos.y) * rock_uv_scale + vec2(0.37, 0.61)).rgb * bn.x;
		}
		if (bn.z > 0.03) {
			r_col += texture(tex_rock, vec2(v_world_pos.x, v_world_pos.y) * rock_uv_scale).rgb * bn.z;
		}
		if (bn.y > 0.03) {
			r_col += texture(tex_rock, wp_xz * rock_uv_scale + vec2(0.19, 0.73)).rgb * bn.y;
		}

		// Variación macro orgánica no-horizontal (evita patrón repetitivo en muros de 60+ m)
		float rn_a = vnoise2(vec2(v_world_pos.x * 0.029 - v_world_pos.y * 0.041, v_world_pos.z * 0.029 + v_world_pos.y * 0.033));
		float rn_b = vnoise2(vec2((v_world_pos.x + v_world_pos.z) * 0.068, v_world_pos.y * 0.082) + vec2(31.7, 12.4));
		float r_shade = 0.80 + rn_a * 0.24 + (rn_b - 0.5) * 0.14;
		// Sutil tinte musgo/tierra en salientes rocosos mirando un poco hacia arriba
		vec3 r_tint_var = rock_tint * mix(vec3(0.95, 0.97, 1.02), vec3(1.04, 1.00, 0.93), rn_a);
		col += r_col * r_tint_var * r_shade * w.b;
	}

	// 4. Plataformas / plazas aplanadas (concreto / patio militar, solo si el mapa usa SurfaceId.PAD)
	if (w.a > 0.01) {
		vec3 p_col = texture(tex_pad, wp_xz * pad_uv_scale).rgb * pad_tint;
		float p_var = 0.95 + macro * 0.08;
		col += p_col * p_var * w.a;
	}

	// 5. Máscara de desgaste de alta resolución (senderos peatonales, patios de tierra y huellas dobles de autos)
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
				vec3 foot_dirt = texture(tex_dirt, wp_xz * (uv_scale * 1.18)).rgb * wear_dirt_tint * (0.91 + n_fine * 0.14);
				col = mix(col, foot_dirt, dw);
			}
			if (rw > 0.005) {
				vec3 rut_dirt = texture(tex_dirt, wp_xz * (uv_scale * 1.55) + vec2(0.31, 0.47)).rgb * wear_rut_tint * (0.86 + n_tuft * 0.16);
				col = mix(col, rut_dirt, rw * 0.94);
				// Sutil oclusión de surco pisado por llantas
				col *= (1.0 - rw * 0.10);
			}
		}
	}

	// Orilla húmeda sutil justo al nivel del agua
	float wet = 1.0;
	if (has_water > 0.5) {
		float h_w = v_world_pos.y - water_level;
		wet = mix(0.68, 1.0, smoothstep(-0.25, 0.72, h_w));
	}

	ALBEDO = col * v_cavity * wet;
	ROUGHNESS = mix(0.92, 0.58, 1.0 - wet);
}
