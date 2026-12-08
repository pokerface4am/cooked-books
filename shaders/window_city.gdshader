// 窗外的夜景远景板：冷蓝天光渐变 + 两层楼房剪影 + 零星亮着的窗。纯程序生成，没有贴图。
shader_type spatial;
render_mode unshaded, fog_disabled, cull_disabled;

uniform vec3 sky_top : source_color = vec3(0.012, 0.018, 0.04);
uniform vec3 sky_low : source_color = vec3(0.106, 0.227, 0.4);
uniform vec3 far_bld : source_color = vec3(0.035, 0.06, 0.11);
uniform vec3 near_bld : source_color = vec3(0.012, 0.016, 0.028);
uniform float sky_gain = 0.7;

float h1(float x) { return fract(sin(x * 127.1) * 43758.5453); }
float h2(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }

vec3 windows(vec2 uv, float ci, float cols, vec3 base, float density, float gain) {
	vec2 w = vec2(uv.x * cols * 5.0, uv.y * 70.0);
	vec2 wi = floor(w);
	vec2 wf = fract(w);
	float lit = step(density, h2(wi + ci * 7.0));
	float inside = step(0.2, wf.x) * step(wf.x, 0.8) * step(0.3, wf.y) * step(wf.y, 0.75);
	vec3 wc = mix(vec3(1.0, 0.78, 0.42), vec3(0.62, 0.8, 1.0), step(0.6, h2(wi * 1.37)));
	return base + wc * lit * inside * gain;
}

void fragment() {
	vec2 uv = vec2(UV.x, 1.0 - UV.y);
	vec3 col = mix(sky_low, sky_top, smoothstep(0.15, 0.85, uv.y)) * sky_gain;
	float fc = 11.0;
	float fi = floor(uv.x * fc);
	if (uv.y < 0.35 + 0.35 * h1(fi + 11.0)) {
		col = windows(uv, fi, fc, far_bld, 0.9, 0.25);
	}
	float nc = 6.0;
	float ni = floor(uv.x * nc + 0.37);
	if (uv.y < 0.18 + 0.3 * h1(ni + 3.0)) {
		col = windows(uv, ni + 50.0, nc, near_bld, 0.86, 0.55);
	}
	ALBEDO = col;
}
