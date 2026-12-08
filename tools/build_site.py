"""把 GitHub Pages 站点拼到 build/site/（推到 gh-pages 分支的就是这个目录的内容）。

  build/site/index.html   落地页（web/index.html）
  build/site/play/        网页版游戏（先用 Godot 导出 Web 预设到 build/web/play/）
  build/site/media/       宣传视频 trailer-zh.mp4 / trailer-en.mp4（体积大，不进 main 分支）
  build/site/og.png       分享卡片图（1200×630）

python tools/build_site.py --media <放 trailer-zh.mp4、trailer-en.mp4、og.png 的目录>
"""
import argparse
import os
import shutil
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--media', required=True)
    a = ap.parse_args()
    play = os.path.join(ROOT, 'build', 'web', 'play')
    if not os.path.exists(os.path.join(play, 'index.html')):
        sys.exit('build_site: build/web/play/index.html missing; export the "Web" preset first')
    site = os.path.join(ROOT, 'build', 'site')
    if os.path.exists(site):
        shutil.rmtree(site)
    os.makedirs(os.path.join(site, 'media'))
    shutil.copy(os.path.join(ROOT, 'web', 'index.html'), os.path.join(site, 'index.html'))
    shutil.copytree(play, os.path.join(site, 'play'))
    for name in ('trailer-zh.mp4', 'trailer-en.mp4'):
        src = os.path.join(a.media, name)
        if os.path.exists(src):
            shutil.copy(src, os.path.join(site, 'media', name))
        else:
            print(f'build_site: warning: {name} not found in {a.media}')
    og = os.path.join(a.media, 'og.png')
    if os.path.exists(og):
        shutil.copy(og, os.path.join(site, 'og.png'))
    else:
        print('build_site: warning: og.png not found')
    open(os.path.join(site, '.nojekyll'), 'w').close()
    total = 0
    for dp, _, fs in os.walk(site):
        for f in fs:
            total += os.path.getsize(os.path.join(dp, f))
    print(f'build_site: {site} ({total / 1e6:.1f} MB)')


if __name__ == '__main__':
    main()
