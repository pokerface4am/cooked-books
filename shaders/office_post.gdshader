// 办公室 3D 画面的后处理：低分辨率像素网格上的 Bayer 4×4 有序抖动 + 色阶量化 + 暗角 + 细颗粒。
// 刻意没有扫描线（用户反馈样机的扫描线叠低分辨率有「条纹拼接感」）。
// 挂在显示 3D SubViewport 的 TextureRect 上；TEXTURE 即 3D 画面。两档（office.gd 的 set_lowres 切换）：
//   默认   960×540、smooth_sample（线性拉伸到窗口）、抖动幅度减半、色阶更细——只留一点颗粒感；
//   低清   480×270、按像素中心采样（nearest 方块像素）、原强度抖动。
shader_type canvas_item;

uniform vec2 src_size = vec2(480.0, 270.0);
uniform float levels : hint_range(2.0, 64.0) = 22.0;
uniform float dither_amount : hint_range(0.0, 2.0) = 1.0;
uniform float vignette_strength : hint_range(0.0, 1.0) = 0.65;
uniform float vignette_inner : hint_range(0.0, 1.5) = 0.45;
uniform float vignette_outer : hint_range(0.0, 1.5) = 1.05;
uniform float grain_amount : hint_range(0.0, 0.2) = 0.018;
uniform float fade : hint_range(0.0, 1.0) = 0.0;
uniform bool smooth_sample = false;

const float BAYER[16] = float[16](
	0.0, 8.0, 2.0, 10.0,
	12.0, 4.0, 14.0, 6.0,
	3.0, 11.0, 1.0, 9.0,
	15.0, 7.0, 13.0, 5.0);

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453);
}

void fragment() {
	vec2 px = floor(UV * src_size);
	vec3 c = smooth_sample ? texture(TEXTURE, UV).rgb : texture(TEXTURE, (px + 0.5) / src_size).rgb;

	float aspect = src_size.x / src_size.y;
	vec2 d = (UV - 0.5) * vec2(aspect, 1.0);
	float r = length(d) / length(vec2(aspect, 1.0) * 0.5);
	c *= 1.0 - vignette_strength * smoothstep(vignette_inner, vignette_outer, r);

	// 颗粒按 12 fps 换一次，避免每帧闪成白噪
	float g = hash(px + floor(TIME * 12.0) * vec2(17.0, 31.0)) - 0.5;
	c += g * grain_amount;

	int idx = int(mod(px.y, 4.0)) * 4 + int(mod(px.x, 4.0));
	float b = (BAYER[idx] + 0.5) / 16.0 - 0.5;
	c = floor(c * levels + 0.5 + b * dither_amount) / levels;

	c *= 1.0 - fade;
	COLOR = vec4(clamp(c, 0.0, 1.0), 1.0);
}
