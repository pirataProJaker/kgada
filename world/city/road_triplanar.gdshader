shader_type spatial;
render_mode cull_disabled;

// Shader Triplanar Universal para Redes Viales Procedurales con GPU Instancing
// Diseñado para renderizar texturas de píxel retro auténtico PSX en MultiMeshInstance3D.
// Garantiza coordenadas de mundo continuas (sin distorsión ni costuras en intersecciones).

uniform sampler2D albedo_texture : filter_nearest, source_color;
uniform vec4 albedo_tint : source_color = vec4(1.0, 1.0, 1.0, 1.0);
uniform float uv_scale = 0.25; // Escala en metros
uniform float roughness : hint_range(0.0, 1.0) = 0.88;
uniform float triplanar_sharpness = 16.0;
uniform bool is_directional_along_road = false; // Si es true, usa las coordenadas UV orientadas del tramo (across, along)
uniform bool use_vertex_color_tint = false;    // Si es true, aplica tinte de pintura por vértice (ej. guarniciones pintadas)

varying vec3 v_world_pos;
varying vec3 v_world_normal;
varying vec4 v_vertex_color;

void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_world_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	v_vertex_color = COLOR;
}

void fragment() {
	vec3 blend = abs(v_world_normal);
	blend = pow(blend, vec3(triplanar_sharpness));
	blend /= (blend.x + blend.y + blend.z + 0.00001);

	// Proyección de UVs:
	// - Si is_directional_along_road && v_vertex_color.a > 0.5: tramos rectos con juntas que inician/terminan exacto en esquinas (UV.y en losas enteras)
	// - Si is_directional_along_road && v_vertex_color.a <= 0.5: losas de esquina sin líneas diagonales (solo textura de concreto 1:1)
	// - Si !is_directional_along_road: triplanar estándar en coordenadas de mundo (asfalto, guarniciones)
	vec2 uv_top;
	if (is_directional_along_road) {
		if (v_vertex_color.a > 0.5) {
			uv_top = vec2(UV.x * uv_scale, UV.y);
		} else {
			vec2 corner_uv = v_world_pos.xz * uv_scale;
			// Plegar V en onda triangular dentro de [0.08, 0.92] para omitir la franja de junta sin costuras ni estiramiento
			float tri_v = abs(fract(corner_uv.y * 0.5) * 2.0 - 1.0);
			uv_top = vec2(corner_uv.x, 0.08 + tri_v * 0.84);
		}
	} else {
		uv_top = v_world_pos.xz * uv_scale;
	}

	vec2 uv_side_x = v_world_pos.zy * uv_scale;
	vec2 uv_side_z = v_world_pos.xy * uv_scale;

	vec4 col_top = texture(albedo_texture, uv_top);
	vec4 col_x = texture(albedo_texture, uv_side_x);
	vec4 col_z = texture(albedo_texture, uv_side_z);

	vec4 blended_col = col_top * blend.y + col_x * blend.x + col_z * blend.z;

	vec3 base_albedo = blended_col.rgb * albedo_tint.rgb;
	if (use_vertex_color_tint && v_vertex_color.a > 0.01) {
		float concrete_luma = dot(blended_col.rgb, vec3(0.299, 0.587, 0.114));
		float grain = mix(0.82, 1.12, concrete_luma);
		vec3 painted_col = v_vertex_color.rgb * grain;
		base_albedo = mix(base_albedo, painted_col, clamp(v_vertex_color.a, 0.0, 1.0));
	}

	ALBEDO = base_albedo;
	ROUGHNESS = roughness;
	SPECULAR = 0.05;
}

