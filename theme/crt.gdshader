// CRT overlay for skin A (Win95). Put it on a full-screen ColorRect on top of
// the UI (mouse_filter = IGNORE). It only darkens/tints what is underneath via
// alpha blending, so it needs no SCREEN_TEXTURE and works in gl_compatibility.
shader_type canvas_item;

// Darkening of every scanline: one 1-pixel dark line every `line_period` pixels.
// 默认 use_screen_pixels = true：按物理像素（FRAGCOORD）画线，每条线恰好 1 物理像素、粗细均匀。
// 设为 false 则按节点本地（逻辑）像素画：只有整数倍拉伸时才均匀；嵌在 GameRoot 里坐下时
// 2D 是 960×540 → 1536×864（1.6 倍，非整数），线会时粗时细、看起来是不均匀的横条纹。
uniform float line_strength : hint_range(0.0, 1.0) = 0.10;
uniform float line_period : hint_range(2.0, 8.0, 1.0) = 3.0;
uniform bool use_screen_pixels = true;
// Vignette: smoothstep(vignette_inner, vignette_outer, distance from center) * strength.
uniform float vignette_strength : hint_range(0.0, 1.0) = 0.25;
uniform float vignette_inner = 0.55;
uniform float vignette_outer = 0.95;
uniform vec3 vignette_color : source_color = vec3(0.0, 0.0, 0.157); // rgb(0,0,40)
// Very light green phosphor cast; 0 = off.
uniform float green_tint : hint_range(0.0, 0.3) = 0.0;
uniform vec3 tint_color : source_color = vec3(0.2, 1.0, 0.4);

// "Over" composite of a flat layer onto an accumulated premultiplied layer.
vec4 over(vec4 acc_premul, vec3 col, float a) {
	return vec4(col * a + acc_premul.rgb * (1.0 - a), a + acc_premul.a * (1.0 - a));
}

varying vec2 local_px;

void vertex() {
	local_px = VERTEX;
}

void fragment() {
	vec4 acc = vec4(0.0);
	acc = over(acc, tint_color, green_tint);

	float row = floor(use_screen_pixels ? FRAGCOORD.y : local_px.y);
	float is_line = 1.0 - step(0.5, mod(row, line_period));
	acc = over(acc, vec3(0.0), line_strength * is_line);

	float d = length(UV - vec2(0.5));
	float vig = smoothstep(vignette_inner, vignette_outer, d) * vignette_strength;
	acc = over(acc, vignette_color, vig);

	COLOR = vec4(acc.rgb / max(acc.a, 1e-5), acc.a);
}
