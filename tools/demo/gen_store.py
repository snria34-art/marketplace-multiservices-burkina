"""Visuels Google Play : icône 512×512 et bannière 1024×500."""
import os, sys
from PIL import Image, ImageDraw, ImageFont
sys.path.insert(0, os.path.dirname(__file__))
from gen_images import emoji_img, gradient, BOLD, REG
OUT = sys.argv[1]; os.makedirs(OUT, exist_ok=True)
RED, ORANGE = (229, 50, 45), (255, 122, 69)

icon = gradient(512, 512, RED, ORANGE).convert('RGBA')
bag = emoji_img('🛍️', 300)
icon.alpha_composite(bag, ((512 - bag.width) // 2, 70))
d = ImageDraw.Draw(icon)
d.text((256, 430), 'MARKETPLACE', font=ImageFont.truetype(BOLD, 52), fill='white', anchor='mm')
icon.convert('RGB').save(os.path.join(OUT, 'icone-512.png'))

fg = gradient(1024, 500, RED, ORANGE).convert('RGBA')
x = 1024 - 40
for e in ['🛵', '🛍️']:
    im = emoji_img(e, 150); x -= im.width
    fg.alpha_composite(im, (x, 290)); x -= 10
d = ImageDraw.Draw(fg)
d.text((56, 120), 'Marketplace', font=ImageFont.truetype(BOLD, 64), fill='white')
d.text((56, 195), 'Multiservices Burkina', font=ImageFont.truetype(BOLD, 52), fill='white')
d.text((58, 290), 'Achetez local · Achat groupé', font=ImageFont.truetype(REG, 34), fill='white')
d.text((58, 335), 'Restaurants · Livraison au Burkina', font=ImageFont.truetype(REG, 34), fill='white')
fg.convert('RGB').save(os.path.join(OUT, 'banniere-1024x500.png'))
print('ok')
