import sys, os
sys.path.insert(0, os.path.dirname(__file__))
from gen_images import make
OUT = sys.argv[1]
import gen_images; gen_images.OUT = OUT; os.makedirs(OUT, exist_ok=True)
D = [('d01','Riz gras au poulet','🍛',['🍗','🌶️'],'Plat du midi'),
     ('d02','Poulet braisé','🍗',['🔥','🥗'],'Poulet entier ou demi'),
     ('d03','Tô sauce gombo','🥣',['🥬','🇧🇫'],'Spécialité du Faso'),
     ('d04','Attiéké poisson braisé','🐟',['🍚','🍋'],'Poisson du jour')]
for c,n,m,e,s in D: make(f'{c}.jpg', n, m, e, s)
print('ok')
