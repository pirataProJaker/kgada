shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_disabled, diffuse_burley, specular_schlick_ggx;

// Shader Universal de Planos 2D con Atlas Inteligente (Play Sector X)
// Indexa dinámicamente cualquier alfombra, póster, cuadro o plano 2D desde Texture2DArray.
uniform sampler2DArray planar_textures : source_color, filter_linear_mipmap, repeat_disable;
uniform float default_roughness : hint_range(0.0, 1.0) = 0.90;
uniform float default_metallic : hint_range(0.0, 1.0) = 0.0;

void fragment() {
	int layer_idx = int(round(COLOR.r * 255.0));
	float rough = COLOR.g > 0.01 ? COLOR.g : default_roughness;
	float metal = COLOR.b > 0.005 ? COLOR.b : default_metallic;
	vec3 tex_col = texture(planar_textures, vec3(clamp(UV, 0.0, 1.0), float(layer_idx))).rgb;
	ALBEDO = tex_col;
	ROUGHNESS = rough;
	METALLIC = metal;
	SPECULAR = 0.25;
}
