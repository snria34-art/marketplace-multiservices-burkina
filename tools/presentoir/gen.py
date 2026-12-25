import sys, os
sys.path.insert(0, sys.argv[1])
import gen_images
from gen_images import make, emoji_img, gradient
from PIL import Image, ImageDraw
OUT = sys.argv[2]; os.makedirs(OUT, exist_ok=True)
ITEMS = [
 ('f01','Menu poulet croustillant','🍗',['🍟','🥤'],'6 morceaux, frites, boisson'),
 ('f02','Seau de poulet 10 morceaux','🍗',['🍟','🍗'],'À partager'),
 ('f03','Burger maison','🍔',['🍟','🥤'],'Bœuf, salade, tomate'),
 ('f04','Double burger fromage','🍔',['🧀','🧅'],'Deux steaks, fromage'),
 ('f05','Frites maison','🍟',['🧂','🥫'],'Grande portion'),
 ('f06','Jus de bissap glacé','🧃',['🌺','🧊'],'50 cl'),
 ('p01','Pizza reine','🍕',['🍄','🧀'],'Jambon, champignons'),
 ('p02','Pizza trois fromages','🍕',['🧀','🧀'],'Mozzarella, chèvre, bleu'),
 ('p03','Pizza poulet barbecue','🍕',['🍗','🌶️'],'Sauce barbecue'),
 ('p04','Pain à l’ail','🥖',['🧄','🧈'],'6 morceaux'),
 ('p05','Ailes de poulet épicées','🍗',['🌶️','🔥'],'8 ailes'),
 ('p06','Soda 33 cl','🥤',['🧊','🫧'],'Bien frais'),
 ('b01','Faux-filet de bœuf','🥩',['🌿','🔥'],'Découpé à la demande'),
 ('b02','Viande hachée de bœuf','🥩',['🍔','🧂'],'Hachée le jour même'),
 ('b03','Côtelettes de mouton','🍖',['🌿','🔥'],'Pour la grillade'),
 ('b04','Brochettes de bœuf','🍢',['🔥','🌶️'],'Prêtes à griller'),
 ('b05','Poulet bicyclette entier','🍗',['🇧🇫','🔥'],'Poulet local'),
 ('b06','Foie de bœuf','🥩',['🧅','🍳'],'Frais du jour'),
]
gen_images.OUT = OUT
for c,n,m,e,s in ITEMS: make(f'{c}.jpg', n, m, e, s)
for code, ch, col in [('logo-fast','🍔',(206,17,38)),('logo-pizza','🍕',(26,26,26)),('logo-boucherie','🥩',(165,14,31))]:
    im = Image.new('RGB',(256,256),col)
    e = emoji_img(ch, 170)
    im.paste(e, ((256-e.width)//2,(256-e.height)//2), e)
    im.save(os.path.join(OUT, code + '.jpg'), 'JPEG', quality=88)
print('ok')
