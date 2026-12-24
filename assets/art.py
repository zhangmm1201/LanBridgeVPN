from PIL import Image,ImageDraw,ImageFilter
import numpy as np,random,math
from pathlib import Path
w=Path(__file__).resolve().parent
S=4;W=560*S;H=146*S
def color(h):return np.array(bytes.fromhex(h).hex() and list(bytes.fromhex(h)),dtype=float)
def land(night):
 rng=random.Random(370);a=np.random.default_rng(1)
 y,x=np.mgrid[:H,:W];x=x/S;y=y/S
 def c(day,n):return color(n if night else day)
 def lin(start,end,k):return start+(end-start)*k[:,:,None]
 sky=lin(c('badfdc','122638'),c('fff3d8','467989'),(y/H*S)**.85)
 glow=np.exp(-((x-427)**2+(y-67)**2)/6300)
 sky=lin(sky,c('ffdea6','70a1aa'),.69*glow)
 sky=lin(sky,c('eff6f2','152a36'),np.clip((330-x)/255,0,1)**1.3)
 im=Image.fromarray(sky.astype('uint8'));d=ImageDraw.Draw(im)
 def fill(s):return '#'+s
 def pts(ps):return [(int(x*S),int(y*S)) for x,y in ps]
 d.ellipse(pts([(412,38),(450,76)]),fill=fill('fcf8d9' if night else 'fffbee'))
 if night:
  for i in range(62):
   xx=rng.uniform(180,560);yy=rng.uniform(4,76);sz=rng.uniform(.2,.85);d.ellipse(pts([(xx-sz,yy-sz),(xx+sz,yy+sz)]),fill='#bedcdb')
 def ridge(xs,col,dark,fog):
  nonlocal im
  t=np.arange(W)/S
  ys=np.interp(t,*zip(*xs))
  for size,amp in [(15,3.8),(6,1.65),(2,.92),(.5,.47)]:
   spl=np.arange(0,561,size);ys+=np.interp(t,spl,a.normal(0,amp,len(spl)))
  shade=lin(c(col,dark),c('e3f1e8','487587'),np.clip((y-ys[None,:])/48,0,1)*fog)
  alpha=np.clip(y-ys[None,:],0,1)*np.clip((x-70)/210,0,1)**1.4
  im=Image.fromarray(lin(np.asarray(im,dtype=float),shade,alpha).astype('uint8'));return ys
 ridge([(0,155),(236,102),(278,79),(294,83),(323,65),(360,82),(392,73),(417,84),(472,54),(490,60),(523,46),(560,67)],'adcac1','396171',.91)
 ridge([(0,156),(195,132),(251,90),(304,106),(350,85),(378,79),(421,103),(462,77),(491,85),(538,66),(560,68)],'79aba7','294e61',.84)
 ridge([(0,169),(190,132),(238,110),(274,99),(311,105),(370,127),(425,106),(470,98),(532,71),(555,57),(560,54)],'478a89','1d4051',.82)
 ridge([(0,178),(165,140),(213,125),(262,115),(296,124),(353,136),(416,148),(503,114),(551,82),(560,79)],'2e7277','112e40',.35)
 ys=ridge([(0,200),(325,170),(413,142),(455,131),(508,116),(560,85)],'13535d','0c2330',.03)
 d=ImageDraw.Draw(im)
 for i in range(390):
  xx=rng.uniform(420,563);yy=ys[min(int(xx*S),W-1)]+2;h=rng.uniform(1,5+(xx-420)*.088)
  for k in range(4):
   r=(k+1)*h*.036;top=yy-h+k*h*.16;d.polygon(pts([(xx-r,top+.49*h),(xx,top),(xx+r,top+.49*h)]),fill=fill('0c2330' if night else '13535d'))
 for x0,y0,f in [(355,47,1),(368,40,.65),(346,38,.57),(388,54,.7)]:
  d.line(pts([(x0+u*f,y0+v*f) for u,v in [(-5,-1.7),(-2,-1),(0,1),(1,-1),(4,-3)]]),fill=fill('cee1de' if night else '335e60'),width=3,joint='curve')
 pix=np.array(im,dtype=float)+a.normal(0,2.8,(H,W,1));im=Image.fromarray(np.clip(pix,0,255).astype('uint8'))
 im.resize((W//2,H//2),Image.Resampling.LANCZOS).save(w/('Dusk.png' if night else 'Dawn.png'))
land(False);land(True)
size=1536
im=Image.new('RGBA',(size,size));m=Image.new('L',im.size,0);d=ImageDraw.Draw(m);d.rounded_rectangle((135,135,1401,1401),radius=290,fill=255)
shadow=Image.new('L',im.size);shadow.paste(m,(0,16));im.paste((0,31,52,52),mask=shadow.filter(ImageFilter.GaussianBlur(19)).point(lambda p:int(.28*p)))
Y,X=np.mgrid[:size,:size]/size
rgb=color('133f51')+(color('24b5a6')-color('133f51'))*np.clip(.92-.7*X-.62*Y+.19,0,1)[:,:,None]
im.paste(Image.fromarray(rgb.astype('uint8')),(0,0),m);d=ImageDraw.Draw(im)
d.ellipse((835,403,1011,579),fill='#ffdf9d')
for xx,yy,hw,hh,clr in [(930,710,274,309,'#8de7d1'),(623,520,290,493,'#f5fff9')]:
 line=[(xx+hw*u,yy+hh*(math.sqrt(u*u+.022)-.148)) for u in np.linspace(-1,1,224)];d.line(line,fill=clr,width=106,joint='curve')
 for x,y in [line[0],line[-1]]:d.ellipse((x-53,y-53,x+53,y+53),fill=clr)
im.resize((1024,1024),Image.Resampling.LANCZOS).save(w/'LanBridge.icns',format='ICNS')
