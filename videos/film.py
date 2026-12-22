import base64, subprocess, sys, os
from playwright.sync_api import sync_playwright
FPS = 30; OUT = '/home/claude/video/out'; os.makedirs(OUT, exist_ok=True)
mode = sys.argv[1]; V = sys.argv[2]; only = [int(a) for a in sys.argv[3:]] or None
OUT = OUT + '/' + V; os.makedirs(OUT, exist_ok=True)
with sync_playwright() as p:
    b = p.chromium.launch(); pg = b.new_page(viewport={'width': 1280, 'height': 720})
    pg.goto(f'file:///home/claude/video/szene.html?v={V}'); pg.wait_for_function('window.SCENES && (!window.NEED_READY || window.READY)'); pg.evaluate('document.fonts.ready')
    scenes = pg.evaluate('window.SCENES')
    if mode == 'stills':
        for i in range(1, len(scenes) - 1):
            t = scenes[i] - 1.0
            open(f'{OUT}/still_{i}.jpg', 'wb').write(base64.b64decode(pg.evaluate(f'draw({i},{t})').split(',')[1]))
    else:
        for i, d in enumerate(scenes):
            if only and i not in only: continue
            n = round(d * FPS); tmp = f'{OUT}/s{i}.tmp.mp4'
            ff = subprocess.Popen(['ffmpeg', '-y', '-loglevel', 'error', '-f', 'image2pipe', '-framerate', str(FPS), '-c:v', 'mjpeg', '-i', '-',
                                   '-c:v', 'libx264', '-preset', 'veryfast', '-crf', '20', '-pix_fmt', 'yuv420p', '-r', str(FPS), tmp], stdin=subprocess.PIPE)
            for k in range(n):
                ff.stdin.write(base64.b64decode(pg.evaluate(f'draw({i},{k / FPS})').split(',')[1]))
            ff.stdin.close()
            if ff.wait() == 0: os.replace(tmp, f'{OUT}/s{i}.mp4')
            print('Szene', i, 'fertig', flush=True)
    b.close()
