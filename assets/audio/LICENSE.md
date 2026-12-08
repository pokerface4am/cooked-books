# assets/audio 许可说明

本目录下全部音频（`sfx/*.wav`、`ambience_office.wav`、`ambience_hall.wav`、`music_night.wav`）
**由 `tools/gen_sfx.gd` 程序合成**（方波 / 三角波 / 锯齿波 / 正弦 + 包络 + 一阶滤波噪声，见 `src/audio/sfx_synth.gd`），
**无任何第三方素材、采样或录音**。重新生成：`tools\gen_sfx.cmd`（固定随机种子，结果逐字节相同）。

本项目作者放弃这些合成音频的一切权利，等同 CC0 1.0 公共领域贡献：可自由复制、修改、商用，无需署名。

M7 若替换为外部音乐 / 音效，须在此逐个登记来源与许可证。
