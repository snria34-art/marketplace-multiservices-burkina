import sys, os, hashlib
from PIL import Image, ImageDraw, ImageFont, ImageFilter

OUT = sys.argv[1] if len(sys.argv) > 1 else "."
os.makedirs(OUT, exist_ok=True)
EMOJI = ImageFont.truetype('/usr/share/fonts/truetype/noto/NotoColorEmoji.ttf', 109)
BOLD = '/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf'
REG = '/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf'

PALETTE = [((255,241,230),(255,205,170)), ((232,245,233),(180,224,184)), ((227,242,253),(170,210,250)),
           ((255,248,225),(255,214,110)), ((252,228,236),(245,180,205)), ((237,231,246),(200,185,235)),
           ((224,247,250),(160,230,240))]

def emoji_img(ch, size):
    im = Image.new('RGBA', (160, 160), (0,0,0,0))
    ImageDraw.Draw(im).text((10, 10), ch, font=EMOJI, embedded_color=True)
    bbox = im.getbbox()
    im = im.crop(bbox)
    scale = size / max(im.size)
    return im.resize((int(im.width*scale), int(im.height*scale)), Image.LANCZOS)

def gradient(w, h, top, bottom):
    g = Image.new('RGB', (w, h))
    d = ImageDraw.Draw(g)
    for y in range(h):
        t = y / h
        d.line([(0,y),(w,y)], fill=tuple(int(top[i]*(1-t)+bottom[i]*t) for i in range(3)))
    return g

def wrap(draw, text, font, width):
    words, lines, cur = text.split(), [], ''
    for w in words:
        test = (cur + ' ' + w).strip()
        if draw.textlength(test, font=font) <= width: cur = test
        else: lines.append(cur); cur = w
    if cur: lines.append(cur)
    return lines[:2]

def make(fname, name, main, extras, subtitle):
    W = H = 800
    h = int(hashlib.md5(name.encode()).hexdigest(), 16)
    top, bottom = PALETTE[h % len(PALETTE)]
    img = gradient(W, H, top, bottom).convert('RGBA')
    d = ImageDraw.Draw(img)
    # halo + ombre au sol
    halo = Image.new('RGBA', (W, H), (0,0,0,0))
    ImageDraw.Draw(halo).ellipse((170, 90, 630, 550), fill=(255,255,255,120))
    img = Image.alpha_composite(img, halo.filter(ImageFilter.GaussianBlur(30)))
    sh = Image.new('RGBA', (W, H), (0,0,0,0))
    ImageDraw.Draw(sh).ellipse((230, 520, 570, 575), fill=(0,0,0,70))
    img = Image.alpha_composite(img, sh.filter(ImageFilter.GaussianBlur(14)))
    e = emoji_img(main, 400)
    img.alpha_composite(e, ((W - e.width)//2, 545 - e.height))
    for i, ex in enumerate(extras[:2]):
        s = emoji_img(ex, 140)
        img.alpha_composite(s, (70 if i == 0 else W - 70 - s.width, 380))
    d = ImageDraw.Draw(img)
    # bandeau bas
    d.rounded_rectangle((40, 600, W-40, 770), radius=26, fill=(255,255,255,235))
    f1 = ImageFont.truetype(BOLD, 40)
    f2 = ImageFont.truetype(REG, 28)
    y = 618
    for line in wrap(d, name, f1, W-120):
        d.text((W//2, y), line, font=f1, fill=(34,34,34), anchor='ma'); y += 48
    d.text((W//2, y + 4), subtitle, font=f2, fill=(229,50,45), anchor='ma')
    # étiquette « Photo d'exemple »
    f3 = ImageFont.truetype(BOLD, 24)
    label = "Photo d'exemple"
    tw = d.textlength(label, font=f3)
    # en haut au centre : les coins restent libres pour les boutons de l'App
    # (retour à gauche, favori et partage à droite).
    x0 = (W - tw - 28) // 2
    d.rounded_rectangle((x0, 24, x0+tw+28, 66), radius=20, fill=(0,0,0,140))
    d.text((x0+14, 31), label, font=f3, fill=(255,255,255))
    img.convert('RGB').save(os.path.join(OUT, fname), 'JPEG', quality=86, optimize=True)

PRODUCTS = [
 ('01','Riz parfumé 25 kg','🍚',['🌾','🛍️'],'Sac de 25 kg'),
 ('02','Riz local de Bagré 50 kg','🍚',['🌾','🇧🇫'],'Produit du Burkina'),
 ('03','Huile végétale 20 L','🫗',['🌻','🛢️'],'Bidon de 20 L'),
 ('04','Farine de blé 50 kg','🌾',['🍞','🥖'],'Sac de 50 kg'),
 ('05','Mil local 10 kg','🌾',['🥣','🇧🇫'],'Produit du Burkina'),
 ('06','Soumbala en boule (lot de 10)','🫘',['🍲','🇧🇫'],'Lot de 10 boules'),
 ('07','Jus de bissap 1 L (carton de 12)','🧃',['🌺','🧊'],'Carton de 12'),
 ('08','Pagne Faso Dan Fani 2 m','🧵',['👗','🇧🇫'],'Tissé au Burkina'),
 ('09','Wax hollandais 6 yards','🧵',['👘','✂️'],'6 yards'),
 ('10','Sandales en cuir artisanales','🩴',['🧑‍🎨','🇧🇫'],'Fait main'),
 ('11','Sac en cuir de Ouaga','👜',['🧵','🇧🇫'],'Cuir artisanal'),
 ('12','Savon au karité (lot de 6)','🧼',['🌰','🫧'],'Lot de 6'),
 ('13','Beurre de karité pur 500 g','🧴',['🌰','🇧🇫'],'Pot de 500 g'),
 ('14','Smartphone Android 6,5" 128 Go','📱',['🔋','📶'],'128 Go'),
 ('15','Téléphone simple double SIM','📱',['🔋','📞'],'Double SIM'),
 ('16','Chargeur rapide USB-C 25 W','🔌',['⚡','🔋'],'25 W'),
 ('17','Écouteurs sans fil','🎧',['🎵','🔋'],'Bluetooth'),
 ('18','Ventilateur sur pied 18"','🌀',['💨','🏠'],'18 pouces'),
 ('19','Mixeur 1,5 L','🥤',['🍓','🍌'],'Bol de 1,5 L'),
 ('20','Kit solaire 100 W','☀️',['🔋','💡'],'100 W'),
 ('21','Lampe solaire rechargeable','🔦',['☀️','🌙'],'Rechargeable'),
 ('22','Rallonge multiprise 5 prises','🔌',['⚡','🏠'],'5 prises'),
 ('23','Marmite en aluminium 10 L','🍲',['🔥','🥄'],'10 litres'),
 ('24','Concentré de tomate (carton de 50)','🍅',['🥫','🍲'],'Carton de 50'),
 ('25','Robe longue en Faso Dan Fani','👗',['🧵','🇧🇫'],'Tissée au Burkina'),
 ('26','Robe évasée en wax','👗',['🌺','✂️'],'Coupe évasée'),
 ('27','Robe de soirée en bazin brodé','👗',['✨','💃'],'Brodée main'),
 ('28',"Robe d'été en coton",'👗',['☀️','🌿'],'Coton léger'),
]
if __name__ == "__main__":
  only = set(sys.argv[2:])
  for code, name, main, extras, sub in PRODUCTS:
      if only and code not in only: continue
      make(f"p{code}.jpg", name, main, extras, sub)
  print("ok", len(PRODUCTS))
