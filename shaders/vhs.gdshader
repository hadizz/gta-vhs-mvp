// Full-screen VHS post-process. Lives on a ColorRect in a CanvasLayer (layer 100)
// and reads everything drawn below it through the screen texture.
// Offsets are in "virtual tape pixels" (640x480 grid), so the look is the same
// at any window size and on Retina / HiDPI displays.
shader_type canvas_item;
render_mode unshaded;

uniform sampler2D screen_tex : hint_screen_texture, filter_linear, repeat_disable;

group_uniforms master;
uniform float effect_mix : hint_range(0.0, 1.0) = 1.0;

group_uniforms chromatic_aberration;
uniform float chroma_offset : hint_range(0.0, 8.0) = 1.6;
uniform float chroma_edge_boost : hint_range(0.0, 6.0) = 2.5;

group_uniforms wobble_jitter;
uniform float wobble_amount : hint_range(0.0, 4.0) = 0.9;
uniform float wobble_freq : hint_range(0.0, 20.0) = 2.5;
uniform float jitter_amount : hint_range(0.0, 4.0) = 0.7;
uniform float glitch_chance : hint_range(0.0, 1.0) = 0.12;
uniform float glitch_rate : hint_range(0.5, 10.0) = 3.0;
uniform float glitch_strength : hint_range(0.0, 40.0) = 14.0;

group_uniforms tracking_bar;
uniform float bar_strength : hint_range(0.0, 1.0) = 0.55;
uniform float bar_speed : hint_range(-0.5, 0.5) = 0.06;
uniform float bar_height : hint_range(0.01, 0.4) = 0.08;
uniform float bar_shift : hint_range(0.0, 40.0) = 9.0;

group_uniforms scanlines;
uniform float scanline_intensity : hint_range(0.0, 1.0) = 0.22;
uniform float scanline_count : hint_range(100.0, 1080.0) = 400.0;

group_uniforms color_bleed;
uniform float bleed_amount : hint_range(0.0, 12.0) = 4.0;
uniform float luma_soften : hint_range(0.0, 1.0) = 0.4;

group_uniforms noise;
uniform float noise_amount : hint_range(0.0, 0.5) = 0.09;
uniform float dropout_amount : hint_range(0.0, 1.0) = 0.12;

group_uniforms color_grade;
uniform float black_lift : hint_range(0.0, 0.3) = 0.07;
uniform float contrast : hint_range(0.5, 1.5) = 0.92;
uniform float saturation : hint_range(0.0, 2.0) = 0.78;
uniform float tint_shift : hint_range(0.0, 1.0) = 0.45;
uniform float bloom_amount : hint_range(0.0, 2.0) = 0.6;
uniform float bloom_threshold : hint_range(0.0, 1.0) = 0.62;

group_uniforms vignette_crt;
uniform float vignette_amount : hint_range(0.0, 1.5) = 0.55;
uniform bool crt_curvature = true;
uniform float curvature : hint_range(0.0, 0.3) = 0.05;
group_uniforms;

const vec2 VPX = vec2(1.0 / 640.0, 1.0 / 480.0);
const float TAPE_LINES = 480.0;

float hash12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

float vnoise(float x) {
	float i = floor(x);
	float f = fract(x);
	float u = f * f * (3.0 - 2.0 * f);
	return mix(hash12(vec2(i, 0.0)), hash12(vec2(i + 1.0, 0.0)), u);
}

vec3 rgb2yiq(vec3 c) {
	return vec3(
		dot(c, vec3(0.299, 0.587, 0.114)),
		dot(c, vec3(0.596, -0.274, -0.322)),
		dot(c, vec3(0.211, -0.523, 0.312)));
}

vec3 yiq2rgb(vec3 c) {
	return vec3(
		c.x + 0.956 * c.y + 0.621 * c.z,
		c.x - 0.272 * c.y - 0.647 * c.z,
		c.x - 1.106 * c.y + 1.703 * c.z);
}

// One screen read with red pushed right and blue pushed left.
vec3 tap_ca(vec2 uv, float ca) {
	float r = texture(screen_tex, uv + vec2(ca, 0.0)).r;
	float g = texture(screen_tex, uv).g;
	float b = texture(screen_tex, uv - vec2(ca, 0.0)).b;
	return vec3(r, g, b);
}

void fragment() {
	vec2 uv = SCREEN_UV;
	vec3 original = texture(screen_tex, uv).rgb;

	// Optional CRT barrel curvature.
	vec2 cuv = uv;
	if (crt_curvature) {
		vec2 c = uv * 2.0 - 1.0;
		c += c * (c.yx * c.yx) * curvature;
		cuv = c * 0.5 + 0.5;
	}

	float t = TIME;
	float vline = floor(cuv.y * TAPE_LINES);

	// Horizontal wobble (slow sine + smooth noise) and per-line jitter.
	float xoff = sin(cuv.y * wobble_freq * 6.2831 + t * 1.7) * wobble_amount * VPX.x;
	xoff += (vnoise(cuv.y * 30.0 + t * 5.0) - 0.5) * wobble_amount * VPX.x;
	xoff += (hash12(vec2(vline, floor(t * 60.0))) - 0.5) * jitter_amount * VPX.x;

	// Occasional tracking glitch: a band of lines shoved sideways.
	float slot = floor(t * glitch_rate);
	float burst = step(1.0 - glitch_chance, hash12(vec2(slot, 7.13)));
	float band_y = hash12(vec2(slot, 1.31));
	float band_h = mix(0.01, 0.07, hash12(vec2(slot, 4.77)));
	float in_band = burst * (1.0 - smoothstep(band_h * 0.4, band_h, abs(cuv.y - band_y)));
	xoff += in_band * (0.4 + hash12(vec2(vline, slot))) * glitch_strength * VPX.x;

	// Rolling tracking bar (wraps around the screen).
	float bar_center = fract(1.0 - t * bar_speed);
	float bd = abs(cuv.y - bar_center);
	bd = min(bd, 1.0 - bd);
	float bar = (1.0 - smoothstep(0.0, bar_height, bd)) * bar_strength;
	float bar_noise = hash12(vec2(vline, floor(t * 30.0)));
	xoff += bar * (bar_noise - 0.25) * bar_shift * VPX.x;

	vec2 suv = vec2(cuv.x + xoff, cuv.y);

	// Chromatic aberration, stronger toward the edges.
	vec2 fc = cuv - 0.5;
	float edge = dot(fc, fc) * 4.0;
	float ca = chroma_offset * VPX.x * (1.0 + chroma_edge_boost * edge);

	// Color bleed: chroma smeared horizontally (trailing right), luma slightly softened.
	vec3 yiq = rgb2yiq(tap_ca(suv, ca));
	vec3 acc = vec3(0.0);
	float wsum = 0.0;
	for (int i = -2; i <= 2; i++) {
		float fi = float(i);
		vec2 o = vec2((fi - 1.0) * bleed_amount * 0.5 * VPX.x, 0.0);
		float w = 1.0 - abs(fi) * 0.2;
		acc += rgb2yiq(tap_ca(suv + o, ca)) * w;
		wsum += w;
	}
	acc /= wsum;
	yiq.x = mix(yiq.x, acc.x, luma_soften);
	yiq.yz = acc.yz;
	vec3 col = yiq2rgb(yiq);

	// Highlight bloom from the blurred luma.
	float hl = max(acc.x - bloom_threshold, 0.0) / max(1.0 - bloom_threshold, 0.001);
	col += hl * bloom_amount * vec3(1.0, 0.9, 0.85) * 0.5;

	// Tracking bar: brighter, with white streaks.
	float streak = step(0.93, hash12(vec2(floor(cuv.x * 90.0 + bar_noise * 40.0), vline)));
	col += bar * (0.06 + streak * 0.5);

	// Color grade: contrast, desaturate, magenta shadows / cyan highlights, lifted blacks.
	col = (col - 0.5) * contrast + 0.5;
	float l = dot(col, vec3(0.299, 0.587, 0.114));
	col = mix(vec3(l), col, saturation);
	col += tint_shift * (vec3(0.06, -0.02, 0.05) * (1.0 - l) + vec3(-0.03, 0.02, 0.03) * l);
	col = col * (1.0 - black_lift) + black_lift * vec3(0.95, 0.85, 1.0);

	// Scanlines: capped at half the real pixel rows so they never alias (HiDPI-safe).
	float rows = 1.0 / SCREEN_PIXEL_SIZE.y;
	float count = min(scanline_count, rows * 0.5);
	float sl = 0.5 + 0.5 * cos(cuv.y * count * 6.2831);
	col *= 1.0 - scanline_intensity * sl;

	// Grain on a fixed virtual grid + rare white dropout specks.
	vec2 grid = floor(cuv * vec2(960.0, 540.0));
	float tf = floor(t * 24.0);
	col += (hash12(grid + tf * 17.0) - 0.5) * noise_amount;
	float drop = step(1.0 - dropout_amount * 0.004, hash12(vec2(floor(cuv.x * 160.0), vline + tf * 3.0)));
	col += drop * 0.6;

	// Vignette.
	vec2 vv = cuv * (1.0 - cuv);
	float vig = pow(max(vv.x * vv.y * 16.0, 0.0), 0.3);
	col *= mix(1.0, vig, vignette_amount);

	// Black outside the curved tube.
	if (cuv.x < 0.0 || cuv.x > 1.0 || cuv.y < 0.0 || cuv.y > 1.0) {
		col = vec3(0.0);
	}

	COLOR = vec4(mix(original, clamp(col, 0.0, 1.0), effect_mix), 1.0);
}
