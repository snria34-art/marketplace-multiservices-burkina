"""Met côte à côte les captures d'avant (main) et d'après (corrections)."""
import os
import sys

from PIL import Image, ImageDraw, ImageFont

AVANT, APRES, OUT = sys.argv[1], sys.argv[2], sys.argv[3]
os.makedirs(OUT, exist_ok=True)
try:
    FONT = ImageFont.truetype("/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf", 64)
except OSError:
    FONT = ImageFont.load_default()

names = sorted(set(os.listdir(AVANT)) | set(os.listdir(APRES)))
for name in names:
    if not name.endswith(".png"):
        continue
    imgs = []
    for d in (AVANT, APRES):
        path = os.path.join(d, name)
        imgs.append(Image.open(path).convert("RGB") if os.path.exists(path) else None)
    ref = next(i for i in imgs if i is not None)
    w, h = ref.size
    band, gap = 120, 40
    out = Image.new("RGB", (w * 2 + gap, h + band), "white")
    draw = ImageDraw.Draw(out)
    for k, (img, label, color) in enumerate(((imgs[0], "Avant", (206, 17, 38)), (imgs[1], "Après", (0, 132, 61)))):
        x = k * (w + gap)
        draw.rectangle([x, 0, x + w, band], fill=color)
        draw.text((x + 40, 25), label, fill="white", font=FONT)
        if img is not None:
            out.paste(img.resize((w, h)), (x, band))
        else:
            draw.text((x + 40, band + 60), "(pas de capture)", fill="black", font=FONT)
    out.save(os.path.join(OUT, name), optimize=True)
    print("assemblé", name)
