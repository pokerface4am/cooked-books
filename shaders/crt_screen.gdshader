// 桌上 CRT 的屏幕面：把 2D 游戏（SubViewport 贴图）按宽度塞进屏幕（比例不同时上下留黑边），
// 轻微桶形畸变 + 边缘压暗；颜色走 EMISSION 发光，ALBEDO 只留一点让台灯能在玻璃上打出高光。
// content_on = 0：屏幕只剩暗玻璃（坐下后 2D 层盖在上面，3D 屏幕不再显示内容，避免双重显示）。
// flatten = 1：「拉平」——不畸变、不压暗边缘、不闪烁、不偏色，贴图原样平铺到四角。坐下镜头推进时由
// OfficeView 从 0 补间到 1，推到位时 3D 屏幕上的画面与随后淡入的 2D 层逐像素对齐，切换看不出来；起身反向。
shader_type spatial;
render_mode cull_back;

uniform sampler2D screen_tex : source_color, filter_linear;
uniform float brightness = 1.0;
uniform float content_aspect = 1.7778;
uniform float quad_aspect = 1.3103;
uniform float curvature = 0.08;
uniform vec3 tint : source_color = vec3(0.9, 1.0, 0.92);
uniform float content_on : hint_range(0.0, 1.0) = 1.0;
uniform float flatten : hint_range(0.0, 1.0) = 0.0;
// 拉平后的发光增益：3D 画面经 ACES tonemap + glow 后比 2D 层亮，flatten = 1 时乘上它，使推到位时两层平均亮度一致
// （用 capture.gd 的「交接对比」标定）。
uniform float flat_gain : hint_range(0.3, 1.0) = 0.87;

void fragment() {
	vec2 cc = UV - 0.5;
	cc *= 1.0 + curvature * (1.0 - flatten) * dot(cc, cc);
	vec2 uv = cc + 0.5;
	float h = quad_aspect / content_aspect;
	vec2 tuv = vec2(uv.x, (uv.y - 0.5) / h + 0.5);
	vec3 col = vec3(0.01, 0.025, 0.015);
	if (tuv.x >= 0.0 && tuv.x <= 1.0 && tuv.y >= 0.0 && tuv.y <= 1.0) {
		col = mix(col, texture(screen_tex, tuv).rgb, content_on);
	}
	float edge = smoothstep(0.0, 0.07, uv.x) * smoothstep(0.0, 0.07, 1.0 - uv.x)
		* smoothstep(0.0, 0.07, uv.y) * smoothstep(0.0, 0.07, 1.0 - uv.y);
	edge = mix(edge, 1.0, flatten);
	float flick = 0.97 + 0.03 * sin(TIME * 37.0) + 0.02 * sin(TIME * 3.1);
	flick = mix(flick, 1.0, flatten);
	vec3 tn = mix(tint, vec3(1.0), flatten);
	ALBEDO = col * 0.05;
	ROUGHNESS = 0.55;
	SPECULAR = 0.15;
	EMISSION = col * tn * brightness * edge * flick * mix(1.0, flat_gain, flatten);
}
