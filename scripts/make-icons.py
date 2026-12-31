# Draws the app icon and the menu bar icon. Needs Pillow: pip install pillow
import os
from PIL import Image,ImageDraw,ImageFilter
K=100  # units: 18x18 point grid
def mask():
    m=Image.new('L',(18*K,18*K),0);d=ImageDraw.Draw(m)
    c=lambda x,y,r,f:d.ellipse([(x-r)*K,(y-r)*K,(x+r)*K,(y+r)*K],fill=f)
    c(6.95,10.6,6.9,255);c(10.75,6.6,6.7,0)
    def z(x,y,w,h,t):
        P=lambda *p:[(a*K,b*K) for a,b in p]
        d.polygon(P((x,y),(x+w,y),(x+w,y+t),(x+t*1.45,y+h-t),(x+w,y+h-t),(x+w,y+h),(x,y+h),(x,y+h-t),(x+w-t*1.45,y+t),(x,y+t)),fill=255)
    z(5.5,1.2,5.2,5.5,1.35)      # top left Z
    z(8.4,9.05,2.3,2.4,0.74)      # smallest Z
    # music note on the right
    # music note, scaled around the centre of its bulb so the bulb stays level with the gap
    G=1.1;X=lambda x:(13.21+(x-13.21)*G)*K;Y=lambda y:(7.95+(y-7.95)*G)*K
    e=Image.new('L',(18*K,18*K),0);q=ImageDraw.Draw(e)
    q.ellipse([X(11.61),Y(6.7),X(14.81),Y(9.2)],fill=255)
    e=e.rotate(18,center=(X(13.21),Y(7.95)))
    n=Image.new('L',(18*K,19*K),0);n.paste(m,(0,int(.27*K)));m=n
    n=Image.new('L',(18*K,19*K),0);n.paste(e,(0,int(.27*K)));m.paste(255,(0,0),n)
    d=ImageDraw.Draw(m);S=.27*K
    d.rectangle([X(13.66),Y(1.2)+S,X(14.76),Y(7.9)+S],fill=255)
    d.polygon([(X(x),Y(y)+S) for x,y in((13.66,.5),(14.76,.9),(17.51,2.8),(17.41,5.7),(16.31,4.2),(14.76,3.6),(13.66,3.3))],fill=255)
    m=m.crop((0,0,18*K,18*K))
    return m
m=mask();out=os.path.join(os.path.dirname(os.path.abspath(__file__)),'..','Resources','')
for n,s in(('MenuIcon.png',18),('MenuIcon@2x.png',36)):
    a=m.resize((s,s),Image.LANCZOS);i=Image.new('RGBA',(s,s),(0,0,0,0));i.putalpha(a);i.save(out+n)
S=1024;bg=Image.new('RGB',(1,S))
for y in range(S):
    t=y/S;bg.putpixel((0,y),(int(38+t*14),int(44-t*10),int(92-t*40)))
bg=bg.resize((S,S)).convert('RGBA')
f=Image.new('L',(S,S),0);f.paste(m.resize((600,600),Image.LANCZOS),(215,215))
col=Image.new('RGBA',(S,S),(247,226,170,255))
bg.paste(col,(0,0),f.filter(ImageFilter.GaussianBlur(36)).point(lambda v:v//3));bg.paste(col,(0,0),f)
r=Image.new('L',(S*2,S*2),0);ImageDraw.Draw(r).rounded_rectangle((200,200,1848,1848),370,fill=255);r=r.resize((S,S),Image.LANCZOS)
o=Image.new('RGBA',(S,S),(0,0,0,0));o.paste(bg,(0,0),r);o.save(out+'Icon.icns')
