// ==============================================================================
// SHADER PRINCIPAL DE TERRENO Y SUELOS DEL MUNDO (WORLD GROUND / PIXEL TERRAIN)
// ==============================================================================
// Este es el shader del terreno oficial del mundo ('world'). Genera proceduralmente
// las "texturas" retro PSX de ruido de pixel verde (pasto: grass_g1 a grass_g5)
// y marrón (tierra/mantillo: dirt_d1 a dirt_d5) por GPU sin requerir archivos PNG.
// Usado en:
// - Chunks del mundo (world/chunk_manager.gd)
// - Camellones, jardineras y bulevares (world/city/procedural_road_materials.gd)
// ==============================================================================

shader_type spatial;
render_mode diffuse_lambert, specular_disabled, vertex_lighting, cull_disabled;

// PSX-style vertex snapping ("geometry wobble"). Emulates the original
// PlayStation's lack of sub-pixel vertex precision (no floating point
// transforms in hardware). As a side effect, UVs attached to the snapped
// vertices "swim" every frame, which approximates the classic PS1 texture
// warping look.
//
// Note: true affine texture mapping (disabling perspective-correct UV
// interpolation per-pixel) is NOT possible in Godot's shading language -
// it only exposes `flat` / `smooth` (default) interpolation qualifiers for
// varyings, not `noperspective` like raw GLSL/HLSL. This vertex snap is the
// closest authentic-feeling approximation without a much more complex
// manual barycentric UV hack.
uniform int grid_precision = 40; // lower = more wobble/jitter, higher = smoother
uniform vec4 albedo_color : source_color = vec4(0.8, 0.8, 0.85, 1.0);

// Optional texture, triplanar-mapped (no UVs needed - works for Marching
// Cubes terrain too). Defaults to plain white (hint_default_white), so if
// nothing is assigned the result is just `albedo_color` as a solid color -
// drop a texture onto this parameter later and it multiplies in on top.
uniform sampler2D albedo_texture : source_color, hint_default_white, filter_nearest, repeat_enable;
uniform float texture_scale : hint_range(0.01, 4.0) = 0.25;
uniform sampler2D grass_texture : source_color, hint_default_white, filter_nearest, repeat_enable;
uniform bool use_grass_texture = false;
uniform float grass_texture_scale : hint_range(0.05, 4.0) = 0.35;

// Gradiente de color por altura (opcional, apagado por defecto para no
// afectar materiales existentes como las cajas). El terreno lo activa para
// pintar llanuras de verde, roca de montana en gris, y picos nevados en
// blanco - una progresion de 3 tonos en vez de un mezcla directa de 2.
uniform bool use_height_gradient = false;
uniform vec4 low_color : source_color = vec4(0.3, 0.5, 0.25, 1.0);
uniform vec4 mid_color : source_color = vec4(0.45, 0.43, 0.4, 1.0);
uniform vec4 high_color : source_color = vec4(0.92, 0.94, 0.97, 1.0);
uniform float gradient_low_height = 14.0;
uniform float gradient_mid_height = 24.0;
uniform float gradient_high_height = 32.0;

// Modo terreno con pixeles más pequeños y pasto estrictamente verde estilo PSX
uniform bool use_pixel_terrain = false;
uniform float pixel_size : hint_range(0.02, 0.5) = 0.08; // 0.08m = ~12.5 px/metro
uniform vec4 grass_g1 : source_color = vec4(0.10, 0.24, 0.08, 1.0); // Verde sombra denso
uniform vec4 grass_g2 : source_color = vec4(0.14, 0.32, 0.11, 1.0); // Verde césped medio-oscuro
uniform vec4 grass_g3 : source_color = vec4(0.19, 0.42, 0.14, 1.0); // Verde pradera estándar
uniform vec4 grass_g4 : source_color = vec4(0.25, 0.52, 0.18, 1.0); // Verde fresco vivo
uniform vec4 grass_g5 : source_color = vec4(0.32, 0.62, 0.22, 1.0); // Verde sol brillante
uniform float slope_cliff_threshold : hint_range(0.3, 0.9) = 0.65;    // Umbral de pendiente para roca
uniform bool use_psx_color_depth = true;                              // Cuantizacion 15-bit (RGB555 de PS1)

// Paleta de tierra / mantillo forestal y caminos
uniform vec4 dirt_d1 : source_color = vec4(0.15, 0.10, 0.06, 1.0); // Tierra profunda / mantillo oscuro bajo árboles
uniform vec4 dirt_d2 : source_color = vec4(0.22, 0.15, 0.09, 1.0); // Tierra marrón fértil húmeda
uniform vec4 dirt_d3 : source_color = vec4(0.30, 0.21, 0.13, 1.0); // Tierra media de sendero
uniform vec4 dirt_d4 : source_color = vec4(0.38, 0.28, 0.17, 1.0); // Tierra ocre iluminada
uniform vec4 dirt_d5 : source_color = vec4(0.47, 0.35, 0.22, 1.0); // Tierra seca / calva clara

uniform bool force_dirt = false;                                      // Si es true, renderiza 100% tierra con ruido de píxel
uniform bool force_grass = false;                                     // Si es true, renderiza 100% pasto con ruido de píxel
uniform bool use_vertex_dirt = false;                                // Si es true, lee COLOR.r (usado en showcase)
uniform bool use_procedural_biomes = true;                            // Si es true y use_vertex_dirt es false, calcula biomas por coordenadas de mundo

// Hash entero de 32 bits determinista y libre de artefactos de precision de GPU (AMD/NVIDIA/Intel).
// Evita bandas, diagonales y moiré que produce sin() en hardware AMD y con coordenadas grandes.
float hash_cell_2d(vec2 p) {
	ivec2 ip = ivec2(floor(p));
	uvec2 u = uvec2(uint(ip.x), uint(ip.y));
	u = u * uvec2(0x1f1f1f1fu, 0x5b5b5b5bu);
	u.x ^= (u.y * 0x85ebca6bu);
	u.y ^= (u.x * 0xc2b2ae35u);
	uint n = u.x * 0x27d4eb2du + u.y * 0x165667b1u;
	n ^= (n >> 15u);
	n *= 0x27d4eb2du;
	n ^= (n >> 15u);
	return float(n & 0x00ffffffu) * (1.0 / 16777216.0);
}

varying vec3 world_position;
varying vec3 world_normal;
varying vec4 vertex_color;

void vertex() {
	vec4 clip_position = PROJECTION_MATRIX * MODELVIEW_MATRIX * vec4(VERTEX, 1.0);

	// Snap to a low-resolution grid in normalized device coordinates.
	float grid = float(max(grid_precision, 1));
	clip_position.xyz /= clip_position.w;
	clip_position.xy = floor(clip_position.xy * grid) / grid;
	clip_position.xyz *= clip_position.w;

	POSITION = clip_position;

	world_position = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	vertex_color = COLOR;
}

void fragment() {
	// Rama de terreno retro PSX con pixeles pequeños y pasto exclusivamente verde
	if (use_pixel_terrain) {
		vec3 snapped_pos = world_position;
		vec2 pixel_cell = floor(world_position.xz / pixel_size);

		snapped_pos.x = (pixel_cell.x + 0.5) * pixel_size;
		snapped_pos.z = (pixel_cell.y + 0.5) * pixel_size;

		// 1. Variacion macro (grandes parches organicos de color que cambian a traves del mapa)
		float n1 = sin(snapped_pos.x * 0.035 + sin(snapped_pos.z * 0.02) * 2.0);
		float n2 = cos(snapped_pos.z * 0.04 + sin(snapped_pos.x * 0.025) * 2.0);
		float macro = (n1 + n2) * 0.5; // -1.0 a 1.0

		// 2. Micro-patrón de píxel: hash determinista entero por celda (sin bandas ni moiré)
		float h = hash_cell_2d(pixel_cell);

		// Combinación de macro + micro para seleccionar el tono de verde exacto
		float val = h * 0.70 + (macro * 0.5 + 0.5) * 0.30;

		// Selección de pasto: textura PSX real (`grass_texture`) o ruido procedural clásico (`grass_g1..g5`)
		vec3 pixel_green;
		if (use_grass_texture) {
			vec3 grass_sample = texture(grass_texture, world_position.xz * grass_texture_scale).rgb;
			// Variación macro orgánica muy sutil para evitar sensación de mosaico en praderas grandes
			float macro_tint = 0.94 + 0.08 * macro;
			pixel_green = grass_sample * macro_tint;
		} else {
			if (val < 0.20) {
				pixel_green = grass_g1.rgb;
			} else if (val < 0.45) {
				pixel_green = grass_g2.rgb;
			} else if (val < 0.72) {
				pixel_green = grass_g3.rgb;
			} else if (val < 0.90) {
				pixel_green = grass_g4.rgb;
			} else {
				pixel_green = grass_g5.rgb;
			}
		}

		// Selección discreta entre los 5 tonos de tierra / mantillo
		vec3 pixel_dirt;
		if (val < 0.20) {
			pixel_dirt = dirt_d1.rgb;
		} else if (val < 0.45) {
			pixel_dirt = dirt_d2.rgb;
		} else if (val < 0.72) {
			pixel_dirt = dirt_d3.rgb;
		} else if (val < 0.90) {
			pixel_dirt = dirt_d4.rgb;
		} else {
			pixel_dirt = dirt_d5.rgb;
		}

		// Transición de suelo (Césped vs Tierra) con dithering pixelado auténtico de PSX
		vec3 ground_color = pixel_green;
		if (force_dirt) {
			ground_color = pixel_dirt;
		} else if (force_grass) {
			ground_color = pixel_green;
		} else {
			float dirt_amount = 0.0;
			if (use_vertex_dirt) {
				dirt_amount = clamp(vertex_color.r, 0.0, 1.0);
			} else if (use_procedural_biomes) {
				// Escala macro regional (~2,000m por bioma extenso)
				float b1 = sin(snapped_pos.x * 0.0031 + sin(snapped_pos.z * 0.0023) * 1.25);
				float b2 = sin(snapped_pos.z * 0.0028 + sin(snapped_pos.x * 0.0021) * 1.25);
				float biome_n = (b1 + b2) * 0.5;
				dirt_amount = smoothstep(-0.05, 0.25, biome_n);
			}

			// El suelo es verde vivo y pastoso por defecto en todos los biomas.
			// La tierra marrón aparece con muy baja probabilidad (solo pequeñas calvas y parches orgánicos sutiles).
			if (dirt_amount > 0.001) {
				float patch_noise = sin(snapped_pos.x * 0.07 + sin(snapped_pos.z * 0.05) * 1.5) * 0.5 + 0.5;
				float dirt_chance = dirt_amount * 0.08 * patch_noise;
				if (h < dirt_chance) {
					ground_color = pixel_dirt;
				}
			}
		}

		// 3. Deteccion de pendiente para acantilados y paredes rocosas
		float slope = abs(world_normal.y);
		vec3 final_ground = ground_color;

		if (!force_dirt && !force_grass && slope < slope_cliff_threshold) {
			float cliff_t = smoothstep(slope_cliff_threshold * 0.7, slope_cliff_threshold, slope);
			vec2 side_cell = floor(snapped_pos.xy / pixel_size) + floor(snapped_pos.zy / pixel_size);
			float rock_rnd = hash_cell_2d(side_cell);
			vec3 cliff_rock = mid_color.rgb * (0.85 + rock_rnd * 0.28);
			final_ground = mix(cliff_rock, pixel_green, cliff_t);
		}

		// 4. Gradiente por altura (montañas y picos nevados)
		if (use_height_gradient && world_position.y > gradient_mid_height) {
			float t = smoothstep(gradient_mid_height, gradient_high_height, world_position.y);
			final_ground = mix(final_ground, high_color.rgb, t);
		}

		// 5. Cuantizacion de color PSX (15-bit RGB555: 32 niveles por canal)
		if (use_psx_color_depth) {
			final_ground = floor(final_ground * 32.0 + 0.5) / 32.0;
		}

		ALBEDO = final_ground;
		ROUGHNESS = 1.0;
	} else {
		// Triplanar blend: sample the texture from the 3 world axes and blend
		// by how much the surface normal faces each one. Avoids needing real
		// UV coordinates, which Marching Cubes meshes don't have.
		vec3 blend = abs(world_normal);
		blend /= (blend.x + blend.y + blend.z);

		vec3 sample_pos = world_position * texture_scale;
		vec4 tex_x = texture(albedo_texture, sample_pos.yz);
		vec4 tex_y = texture(albedo_texture, sample_pos.xz);
		vec4 tex_z = texture(albedo_texture, sample_pos.xy);
		vec4 tex_color = tex_x * blend.x + tex_y * blend.y + tex_z * blend.z;

		vec3 base_color = albedo_color.rgb;
		if (use_height_gradient) {
			if (world_position.y < gradient_mid_height) {
				float t = smoothstep(gradient_low_height, gradient_mid_height, world_position.y);
				base_color = mix(low_color.rgb, mid_color.rgb, t);
			} else {
				float t = smoothstep(gradient_mid_height, gradient_high_height, world_position.y);
				base_color = mix(mid_color.rgb, high_color.rgb, t);
			}
		}

		ALBEDO = tex_color.rgb * base_color;
		ROUGHNESS = 1.0;
	}
}

