import os
import sys, os
from PIL import Image, ImageDraw, ImageFont
sys.path.insert(0, os.path.dirname(__file__))
from gen_images import emoji_img, gradient, BOLD, REG
OUT = sys.argv[1]; os.makedirs(OUT, exist_ok=True)
def banner(fname, title, sub, top, bottom, emojis):
    W, H = 1280, 400
    img = gradient(W, H, top, bottom).convert('RGBA')
    x = W - 60
    for e in reversed(emojis):
        im = emoji_img(e, 210)
        x -= im.width
        img.alpha_composite(im, (x, (H - im.height)//2)); x -= 20
    d = ImageDraw.Draw(img)
    f1 = ImageFont.truetype(BOLD, 54); f2 = ImageFont.truetype(REG, 34)
    d.text((64, 110), title, font=f1, fill=(255,255,255))
    d.text((66, 200), sub, font=f2, fill=(255,255,255))
    d.rounded_rectangle((64, 270, 64+300, 330), radius=30, fill=(255,255,255))
    d.text((64+150, 300), 'Découvrir ›', font=ImageFont.truetype(BOLD, 30), fill=top, anchor='mm')
    img.convert('RGB').save(os.path.join(OUT, fname), 'JPEG', quality=86, optimize=True)
banner('b1.jpg', 'Marketplace Burkina', 'Achetez local, payez à la livraison', (229,50,45), (255,122,69), ['🛍️','🇧🇫'])
banner('b2.jpg', 'Produits du Faso', 'Riz de Bagré, karité, Faso Dan Fani…', (26,154,60), (120,200,80), ['🌾','🧵'])
banner('b3.jpg', 'Kits solaires', 'Énergie pour la maison et la boutique', (245,140,20), (255,200,60), ['☀️','🔋'])
print('ok')
