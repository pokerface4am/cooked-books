"""宣传片后期第二步：cut.py 的 keep.txt（帧）+ cut.wav（音频）→ H.264 + AAC 的 mp4。
用 Blender 的序列编辑器合成，不需要单独装 ffmpeg。

blender -b --factory-startup --python tools/trailer/encode.py -- <keep.txt> <cut.wav> <out.mp4>
"""
import os
import sys

import bpy

keep_path, wav, out = sys.argv[sys.argv.index('--') + 1:][:3]
with open(keep_path, encoding='utf-8') as f:
    files = [l.strip() for l in f if l.strip()]
assert files, 'empty keep list'
folder = os.path.dirname(files[0])
assert all(os.path.dirname(p) == folder for p in files), 'all frames must be in one folder'
bpy.ops.wm.read_factory_settings(use_empty=True)
sc = bpy.context.scene
se = sc.sequence_editor_create()
strips = se.strips if hasattr(se, 'strips') else se.sequences
img = strips.new_image(name='video', filepath=files[0], channel=1, frame_start=0)
for p in files[1:]:
    img.elements.append(os.path.basename(p))
strips.new_sound(name='audio', filepath=os.path.abspath(wav), channel=2, frame_start=0)
w, h = bpy.data.images.load(files[0]).size
r = sc.render
r.resolution_x, r.resolution_y, r.resolution_percentage = w, h, 100
r.fps = 30
sc.frame_start, sc.frame_end = 0, len(files) - 1
sc.view_settings.view_transform = 'Standard'
r.use_sequencer = True
if hasattr(r.image_settings, 'media_type'):
    r.image_settings.media_type = 'VIDEO'
r.image_settings.file_format = 'FFMPEG'
ff = r.ffmpeg
ff.format = 'MPEG4'
ff.codec = 'H264'
ff.constant_rate_factor = 'HIGH'
ff.ffmpeg_preset = 'GOOD'
ff.gopsize = 30
ff.audio_codec = 'AAC'
ff.audio_bitrate = 192
ff.audio_mixrate = 48000
r.use_file_extension = False
r.filepath = os.path.abspath(out)
bpy.ops.render.render(animation=True)
print(f'[encode] {len(files)} frames {w}x{h} -> {out} ({os.path.getsize(out) / 1e6:.1f} MB)')
