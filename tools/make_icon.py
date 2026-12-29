import os
from PIL import Image,ImageDraw,ImageFilter
S=2048;im=Image.new("RGB",(S,S));d=ImageDraw.Draw(im)
for y in range(S):
    k=y/S;d.line([(0,y),(S,y)],fill=tuple(int(a+(b-a)*k) for a,b in zip((38,54,74),(14,21,31))))
def soft(box,fill,blur):
    m=Image.new("L",(S,S));ImageDraw.Draw(m).ellipse(box,fill=fill[3]);im.paste(Image.new("RGB",(S,S),fill[:3]),mask=m.filter(ImageFilter.GaussianBlur(blur)))
cx,cy,r=1024,1190,600
soft((cx-820,cy-820,cx+820,cy+820),(255,190,96,190),150)
def bar(w,h,y,rad):
    g=Image.new("RGB",(S,S));q=ImageDraw.Draw(g)
    for x in range(cx-w,cx+w+1):
        t=abs((x-cx+w*.25)/w);v=int(250-150*min(1,t));q.line([(x,0),(x,S)],fill=(v,v,min(255,v+4)))
    m=Image.new("L",(S,S));ImageDraw.Draw(m).rounded_rectangle((cx-w,y,cx+w,y+h),rad,fill=255);im.paste(g,mask=m)
bar(105,70,205,30)
for i in range(3):bar(205,72,286+i*88,36)
bar(290,240,545,90)
soft((cx-r,cy-r+60,cx+r,cy+r+60),(0,0,0,120),60)
g=Image.new("RGB",(512,512));p=g.load()
for y in range(512):
    for x in range(512):
        t=min(1,(((x-185)**2+(y-140)**2)**.5)/430);v=int(255-88*t**1.6);p[x,y]=(v,v,min(255,v+5))
m=Image.new("L",(S,S));ImageDraw.Draw(m).ellipse((cx-r,cy-r,cx+r,cy+r),fill=255);l=Image.new("RGB",(S,S));l.paste(g.resize((2*r,2*r),Image.BICUBIC),(cx-r,cy-r));im.paste(l,mask=m)
import math
d=ImageDraw.Draw(im);c=lambda R,f,x=cx,y=cy:d.ellipse((x-R,y-R,x+R,y+R),fill=f)
c(384,(18,20,25))
for i in range(8):a=i*math.pi/4;c(33,(255,199,107),cx+math.cos(a)*292,cy+math.sin(a)*292)
c(196,(78,84,94));c(180,(24,27,34));c(122,(22,38,66));c(88,(42,70,116));c(26,(240,246,255),cx-42,cy-46)
o=os.path.join(os.path.dirname(os.path.abspath(__file__)),"..","App","Assets.xcassets");os.makedirs(o+"/AppIcon.appiconset",exist_ok=True);os.makedirs(o+"/Launch.colorset",exist_ok=True)
im.resize((1024,1024),Image.LANCZOS).save(o+"/AppIcon.appiconset/icon.png")
W=lambda f,t:open(o+f,"w").write(t);I='"info":{"author":"xcode","version":1}'
W("/Contents.json","{"+I+"}");W("/AppIcon.appiconset/Contents.json",'{"images":[{"filename":"icon.png","idiom":"universal","platform":"ios","size":"1024x1024"}],'+I+"}")
C=lambda r,g,b:'"color":{"color-space":"srgb","components":{"red":"%s","green":"%s","blue":"%s","alpha":"1"}}'%(r,g,b)
W("/Launch.colorset/Contents.json",'{"colors":[{"idiom":"universal",%s},{"idiom":"universal","appearances":[{"appearance":"luminosity","value":"dark"}],%s}],%s}'%(C(.914,.925,.933),C(.063,.082,.106),I))
