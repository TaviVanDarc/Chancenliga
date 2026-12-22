import sys, glob
from PIL import Image
fs = sorted(glob.glob(f'out/{sys.argv[1]}/still_*.jpg'))
g = Image.new('RGB', (1280, 360 * ((len(fs) + 1) // 2)), 'white')
for k, f in enumerate(fs): g.paste(Image.open(f).resize((640, 360)), ((k % 2) * 640, (k // 2) * 360))
g.save(f'/tmp/sheet_{sys.argv[1]}.jpg', quality=80)
