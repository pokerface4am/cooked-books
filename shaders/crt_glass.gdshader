// 坐下视角里 2D 界面外圈的 CRT 玻璃边缘（GameRoot 的 GameLayer/Glass，全屏 ColorRect，盖在 2D 界面之上）：
//   · 屏幕矩形外侧一圈由黑渐隐的暗边，盖住 2D 区域与 3D 前框之间对不齐的缝；
//   · 圆角：矩形四角圆角以外按「外侧」处理（压黑），像显像管玻璃的圆角；
//   · 矩形内侧几像素的轻微内阴影 + 左上一道很淡的斜向反光（alpha 很低，不影响读字）。
// 坐标单位是 ColorRect 本地像素（= 960×540 基准坐标），rect 由 GameRoot 每次排版时写入。
shader_type canvas_item;

uniform vec2 canvas_size = vec2(960.0, 540.0);
uniform vec4 rect = vec4(96.0, 54.0, 768.0, 432.0);   // x, y, w, h
uniform float radius = 10.0;
uniform float outer_band = 16.0;
uniform float inner_band = 5.0;
uniform float inner_strength = 0.35;
uniform float glare = 0.035;
uniform vec3 edge_color : source_color = vec3(0.012, 0.016, 0.014);

float sd_round_box(vec2 p, vec2 half_size, float r) {
	vec2 q = abs(p) - half_size + r;
	return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
}

void fragment() {
	vec2 p = UV * canvas_size;
	vec2 c = rect.xy + rect.zw * 0.5;
	float d = sd_round_box(p - c, rect.zw * 0.5, radius);
	float dark = 0.0;
	if (d > 0.0) {
		dark = 1.0 - smoothstep(0.0, outer_band, d) * 0.999;
		dark = max(dark, 0.0);
		dark = dark * dark * 0.95 + (d < 1.5 ? 0.05 : 0.0);
	} else {
		dark = (1.0 - smoothstep(0.0, inner_band, -d)) * inner_strength;
	}
	float light = 0.0;
	if (d < 0.0) {
		vec2 uv = (p - rect.xy) / rect.zw;
		float band = uv.x * 0.55 + uv.y;
		light = glare * smoothstep(0.10, 0.22, band) * (1.0 - smoothstep(0.22, 0.40, band));
	}
	float a = max(dark, light);
	vec3 col = a > 0.0 ? mix(edge_color, vec3(1.0), light / max(dark + light, 1e-4)) : edge_color;
	COLOR = vec4(col, a);
}
