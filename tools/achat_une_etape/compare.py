"""Assemble les captures avant | après côte à côte."""
import sys, glob, os
from PIL import Image, ImageDraw, ImageFont
src, dst = sys.argv[1], sys.argv[2]
os.makedirs(dst, exist_ok=True)
BOLD = '/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf'
f = ImageFont.truetype(BOLD, 36)
for a in sorted(glob.glob(f'{src}/avant-*.png')):
    name = os.path.basename(a)[len('avant-'):]
    b = f'{src}/apres-{name}'
    if not os.path.exists(b):
        continue
    ia, ib = Image.open(a).convert('RGB'), Image.open(b).convert('RGB')
    w, h = ia.width + ib.width + 40, max(ia.height, ib.height) + 80
    out = Image.new('RGB', (w, h), 'white')
    out.paste(ia, (0, 80)); out.paste(ib, (ia.width + 40, 80))
    d = ImageDraw.Draw(out)
    d.text((ia.width // 2, 20), 'Avant', font=f, fill=(90, 90, 90), anchor='ma')
    d.text((ia.width + 40 + ib.width // 2, 20), 'Après', font=f, fill=(206, 17, 38), anchor='ma')
    out.save(f'{dst}/{name}')
    print(name)
