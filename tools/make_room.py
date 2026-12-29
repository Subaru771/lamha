"""Draws a made-up living room and packs it like the camera's own messages, for tests and screenshots."""
import math,os,struct,subprocess,sys
from PIL import Image,ImageDraw,ImageFilter
OUT=sys.argv[1];TMP=sys.argv[2];W,H=1440,810
def room():
    im=Image.new("RGB",(W,H),(196,190,176));d=ImageDraw.Draw(im)
    for y in range(560):
        k=y/560;d.line([(0,y),(W,y)],fill=tuple(int(a+(b-a)*k) for a,b in zip((158,160,152),(206,198,180))))
    for y in range(560,H):
        k=(y-560)/250;d.line([(0,y),(W,y)],fill=tuple(int(a+(b-a)*k) for a,b in zip((128,96,70),(92,66,48))))
    for i in range(-10,30):d.line([(720+(i-10)*70,560),(720+(i-10)*190,H)],fill=(104,76,56),width=2)
    d.rectangle((0,548,W,562),fill=(226,220,206))
    d.rectangle((170,90,520,430),fill=(232,226,212));d.rectangle((186,106,504,414),fill=(128,172,196))
    d.polygon([(186,330),(270,262),(350,318),(430,250),(504,300),(504,414),(186,414)],fill=(96,128,112))
    d.line([(345,106),(345,414)],fill=(232,226,212),width=10);d.line([(186,250),(504,250)],fill=(232,226,212),width=8)
    for x0,s in((110,1),(520,-1)):
        for i in range(6):d.rectangle((x0+i*11,70,x0+i*11+10,540),fill=(64+6*(i%2),92+6*(i%2),104+6*(i%2)))
    d.ellipse((480,640,1240,800),fill=(150,72,58));d.ellipse((520,652,1200,788),outline=(214,176,120),width=6);d.ellipse((620,676,1100,764),outline=(214,176,120),width=4)
    d.rounded_rectangle((620,400,1160,560),40,fill=(74,98,108));d.rounded_rectangle((600,490,1180,640),34,fill=(88,114,124))
    d.rounded_rectangle((640,470,888,560),22,fill=(104,132,142));d.rounded_rectangle((892,470,1140,560),22,fill=(104,132,142))
    d.polygon([(680,420),(770,404),(786,492),(696,506)],fill=(214,152,72));d.rectangle((640,638,664,670),fill=(58,42,32));d.rectangle((1116,638,1140,670),fill=(58,42,32))
    d.rectangle((1262,250,1272,650),fill=(58,48,42));d.ellipse((1222,642,1312,668),fill=(58,48,42));d.polygon([(1220,170),(1314,170),(1344,260),(1190,260)],fill=(250,222,164))
    d.rectangle((700,130,860,250),fill=(70,54,44));d.rectangle((712,142,848,238),fill=(222,206,176));d.ellipse((752,158,808,214),fill=(178,84,60))
    d.rectangle((900,150,1010,290),fill=(70,54,44));d.rectangle((912,162,998,278),fill=(60,96,110))
    d.polygon([(560,560),(590,470),(640,470),(610,560)],fill=(60,60,58)) if 0 else None
    d.rectangle((540,520,590,600),fill=(172,104,74))
    for a in range(-70,80,20):
        x=565+math.sin(math.radians(a))*90;y=520-math.cos(math.radians(a))*120
        d.line([(565,520),(x,y)],fill=(58,94,62),width=7);d.ellipse((x-22,y-14,x+22,y+14),fill=(70,116,76))
    g=Image.new("RGB",(W,H));ImageDraw.Draw(g).ellipse((1040,60,1500,560),fill=(110,78,30));g=g.filter(ImageFilter.GaussianBlur(90))
    from PIL import ImageChops
    return ImageChops.add(im,g).filter(ImageFilter.GaussianBlur(1.1))
def cat(im,x,t):
    d=ImageDraw.Draw(im);y=690;c=(44,40,42)
    d.ellipse((x,y-46,x+110,y+8),fill=c);d.ellipse((x+88,y-78,x+140,y-28),fill=c);d.polygon([(x+94,y-66),(x+98,y-92),(x+112,y-74)],fill=c);d.polygon([(x+118,y-74),(x+132,y-92),(x+136,y-64)],fill=c)
    for i,l in enumerate((14,34,76,94)):s=math.sin(t*9+i*1.7)*9;d.line([(x+l,y-4),(x+l+s,y+36)],fill=c,width=9)
    d.line([(x+6,y-30),(x-22,y-58),(x-16-8*math.sin(t*4),y-92)],fill=c,width=8,joint="curve")
os.makedirs(TMP,exist_ok=True);base=room();N=60
for f in range(N):
    im=base.copy();cat(im,330+f*7,f/15);p=int(80+70*math.sin(f/N*2*math.pi));im.crop((p,45,p+1280,765)).save(f"{TMP}/{f:03}.png")
run=lambda *a:subprocess.run(["ffmpeg","-y","-v","error",*a],check=True)
run("-framerate","15","-i",f"{TMP}/%03d.png","-c:v","libx264","-profile:v","main","-pix_fmt","yuv420p","-bf","0","-g","60","-sc_threshold","0","-crf","25","-x264-params","slices=1:aud=1",f"{TMP}/v.h264")
run("-f","lavfi","-i","sine=frequency=330:sample_rate=16000:duration=4","-af","volume=0.1","-ac","1","-c:a","aac","-b:a","32k",f"{TMP}/a.aac")
v=open(f"{TMP}/v.h264","rb").read();parts=[b"\0\0\0\1\x09"+x for x in v.split(b"\0\0\0\1\x09")[1:]];assert len(parts)==N
def lock(b):return subprocess.run(["openssl","enc","-aes-128-ecb","-nopad","-K",b"demopassword1230".hex()],input=b,capture_output=True,check=True).stdout
with open(OUT,"wb") as o:
    for i,p in enumerate(parts):
        key=i==0;h=struct.pack(">HBBHH",78,int(key),0,0,0)+bytes(16);m=bytearray(h+p)
        if key:m[28:60]=lock(bytes(m[28:60]))
        o.write(struct.pack(">BI",2 if key else 3,len(m))+m)
    a=open(f"{TMP}/a.aac","rb").read();k=0
    while k+7<=len(a):
        n=(a[k+3]&3)<<11|a[k+4]<<3|a[k+5]>>5;m=bytes([0,138,0x1b,0])+bytes(20)+a[k:k+n];o.write(struct.pack(">BI",1,len(m))+m);k+=n
print("room",os.path.getsize(OUT),"bytes,",len(parts),"frames")
