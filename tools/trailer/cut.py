"""宣传片后期第一步：删掉幕布帧、剪好音频。

trailer.gd 在准备和切场时全屏铺品红（255, 0, 255）。这里逐帧检查五个采样点，整帧品红的帧连同
它那段音频一起删掉；剩下的帧写进 keep.txt（按顺序的文件名），音频拼成 cut.wav。
拼接点两侧各做 5 ms 淡出 / 淡入避免爆音；开头 0.15 秒淡入、结尾 0.8 秒淡出。

python tools/trailer/cut.py <Movie Maker 输出目录（f00000000.png… + f.wav）> <输出目录> [--fps 30]
"""
import argparse
import array
import glob
import os
import sys
import wave

from PIL import Image

CURTAIN = (255, 0, 255)


def is_curtain(path):
    im = Image.open(path).convert('RGB')
    w, h = im.size
    pts = [(4, 4), (w - 5, 4), (w // 2, h // 2), (4, h - 5), (w - 5, h - 5)]
    for p in pts:
        px = im.getpixel(p)
        if any(abs(a - b) > 3 for a, b in zip(px, CURTAIN)):
            return False
    return True


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('src')
    ap.add_argument('out')
    ap.add_argument('--fps', type=int, default=30)
    a = ap.parse_args()
    frames = sorted(glob.glob(os.path.join(a.src, 'f*.png')))
    wav_path = os.path.join(a.src, 'f.wav')
    if not frames or not os.path.exists(wav_path):
        sys.exit('cut.py: no frames or f.wav in ' + a.src)
    keep = [i for i, f in enumerate(frames) if not is_curtain(f)]
    print(f'[cut] {len(frames)} frames, {len(frames) - len(keep)} curtain frames dropped, {len(keep)} kept '
          f'({len(keep) / a.fps:.2f} s)')

    with wave.open(wav_path, 'rb') as w:
        ch, sw, rate, n = w.getnchannels(), w.getsampwidth(), w.getframerate(), w.getnframes()
        raw = w.readframes(n)
    if sw not in (2, 4):
        sys.exit(f'cut.py: expected 16- or 32-bit PCM WAV, got {sw * 8}-bit')
    spf = rate // a.fps
    if spf * a.fps != rate:
        sys.exit(f'cut.py: sample rate {rate} is not a multiple of {a.fps} fps')
    src = array.array('h' if sw == 2 else 'i')
    src.frombytes(raw)
    # 统一成 16 位（Movie Maker 写的是 32 位整数 PCM）
    pcm = src if sw == 2 else array.array('h', (v >> 16 for v in src))

    # 连续保留的帧合成段，每段取对应音频
    segs = []
    start = prev = None
    for i in keep:
        if start is None:
            start = prev = i
        elif i == prev + 1:
            prev = i
        else:
            segs.append((start, prev))
            start = prev = i
    if start is not None:
        segs.append((start, prev))
    out = array.array('h')
    edge = int(rate * 0.005)   # 每个拼接点两侧各 5 ms 淡出 / 淡入，长度不变，避免爆音
    for si, (s0, s1) in enumerate(segs):
        need = (s1 - s0 + 1) * spf * ch
        seg = pcm[s0 * spf * ch:(s1 + 1) * spf * ch]
        seg.extend([0] * max(0, need - len(seg)))
        nf = len(seg) // ch
        for k in range(min(edge, nf)):
            g = k / edge
            for c in range(ch):
                if si > 0:
                    seg[k * ch + c] = int(seg[k * ch + c] * g)
                if si < len(segs) - 1:
                    j = (nf - 1 - k) * ch + c
                    seg[j] = int(seg[j] * g)
        out.extend(seg)
    total = len(keep) * spf * ch
    out = out[:total]
    fade_in, fade_out = int(rate * 0.15), int(rate * 0.8)
    nframes = len(out) // ch
    for k in range(min(fade_in, nframes)):
        g = k / fade_in
        for c in range(ch):
            out[k * ch + c] = int(out[k * ch + c] * g)
    for k in range(min(fade_out, nframes)):
        g = k / fade_out
        idx = (nframes - 1 - k) * ch
        for c in range(ch):
            out[idx + c] = int(out[idx + c] * g)

    # 峰值统一拉到 -1 dBFS（录制时游戏主音量放在 50，留了余量）
    peak = max((abs(v) for v in out), default=0)
    if peak > 0:
        k = 0.891 * 32767 / peak
        out = array.array('h', (max(-32768, min(32767, int(v * k))) for v in out))
    os.makedirs(a.out, exist_ok=True)
    with open(os.path.join(a.out, 'keep.txt'), 'w', encoding='utf-8') as f:
        f.write('\n'.join(os.path.abspath(frames[i]) for i in keep) + '\n')
    with wave.open(os.path.join(a.out, 'cut.wav'), 'wb') as w:
        w.setnchannels(ch)
        w.setsampwidth(2)
        w.setframerate(rate)
        w.writeframes(out.tobytes())
    peak = max((abs(v) for v in out), default=0)
    print(f'[cut] audio {rate} Hz x {ch} ch, {nframes / rate:.2f} s, peak {peak} ({peak / 32767 * 100:.0f}% FS), '
          f'{len(segs)} segments -> {a.out}')


if __name__ == '__main__':
    main()
