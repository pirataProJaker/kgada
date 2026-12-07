shader_type spatial;
render_mode cull_disabled, depth_draw_opaque;

// Variante móvil del shader del Motor de Objetos (+0 Draw Calls):
// Empaqueta las capas en un único atlas 2D (sampler2D estándar) para compatibilidad
// total con GPUs móviles Vulkan (PowerVR BXM-8-256, Mali, Adreno) y bajo uso de VRAM.

uniform sampler2D atlas_texture : source_color, filter_nearest;
uniform float uv_scale : hint_range(0.1, 10.0) = 1.0;
uniform float atlas_cols = 16.0;
uniform float atlas_rows = 16.0;
uniform float tile_px = 128.0;
uniform float default_roughness : hint_range(0.0, 1.0) = 0.75;
uniform float default_metallic : hint_range(0.0, 1.0) = 0.0;

varying float v_layer_f;
varying float v_roughness;
varying float v_metallic;
varying vec4 v_uv_rect;

void vertex() {
	v_layer_f = float(int(round(COLOR.r * 255.0)) + int(round(COLOR.a * 255.0)) * 256);
	v_roughness = COLOR.g > 0.001 ? COLOR.g : default_roughness;
	v_metallic = COLOR.b;

	if (INSTANCE_CUSTOM.z > 0.0001 && INSTANCE_CUSTOM.w > 0.0001) {
		v_uv_rect = INSTANCE_CUSTOM;
	} else {
		v_uv_rect = vec4(0.0, 0.0, 1.0, 1.0);
	}
}

void fragment() {
	float layer_idx = floor(v_layer_f + 0.5);
	float col = mod(layer_idx, max(atlas_cols, 1.0));
	float row = floor(layer_idx / max(atlas_cols, 1.0));
	vec2 tile_size = vec2(1.0 / max(atlas_cols, 1.0), 1.0 / max(atlas_rows, 1.0));
	vec2 tile_min = vec2(col, row) * tile_size;

	float half_px = 0.5 / max(tile_px, 16.0);
	vec2 local_uv;
	if (v_uv_rect.z < 0.9999 || v_uv_rect.w < 0.9999) {
		vec2 u = clamp(UV, vec2(0.0), vec2(1.0));
		vec2 u_min = v_uv_rect.xy + vec2(half_px);
		vec2 u_max = v_uv_rect.xy + v_uv_rect.zw - vec2(half_px);
		local_uv = clamp(v_uv_rect.xy + u * v_uv_rect.zw, u_min, u_max);
	} else {
		vec2 u = fract(UV * v_uv_rect.zw * uv_scale);
		local_uv = clamp(u, vec2(half_px), vec2(1.0 - half_px));
	}

	vec2 atlas_uv = tile_min + local_uv * tile_size;
	ALBEDO = texture(atlas_texture, atlas_uv).rgb;
	ROUGHNESS = v_roughness;
	METALLIC = v_metallic;
	SPECULAR = mix(0.05, 0.35, clamp(1.0 - v_roughness, 0.0, 1.0));
}
