import sys, os
sys.path.insert(0, sys.argv[1])
import gen_images
from gen_images import make, emoji_img
from PIL import Image
OUT = sys.argv[2]; os.makedirs(OUT, exist_ok=True)
gen_images.OUT = OUT
for c,n,m,e,s in [
 ('r01','Eau de parfum Rose ambrée','🌹',['🌸','✨'],'Notes florales'),
 ('r02','Eau de parfum Bois de cèdre','🪵',['🌿','✨'],'Notes boisées'),
 ('r03','Eau de toilette Agrumes','🍋',['🍊','✨'],'Notes fraîches'),
 ('r04','Brume parfumée Vanille','🍦',['🌼','✨'],'Notes douces'),
 ('g01','Coupe fraise et crème','🍨',['🍓','🫐'],'Glace maison'),
 ('g02','Cornet mangue','🍦',['🥭','🍋'],'Sorbet mangue'),
 ('g03','Coupe chocolat','🍨',['🍫','🌰'],'Chocolat intense'),
]: make(f'{c}.jpg', n, m, e, s)
for code, ch, col in [('logo-parfum','🌹',(122,14,31)),('logo-glace','🍦',(206,17,38))]:
    im = Image.new('RGB',(256,256),col); e = emoji_img(ch, 170)
    im.paste(e, ((256-e.width)//2,(256-e.height)//2), e); im.save(os.path.join(OUT, code+'.jpg'),'JPEG',quality=88)
print('ok')
