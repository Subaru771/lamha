"""A pretend camera on this computer. Speaks the real camera's language and shows the drawn room.
Use: fake_camera.py [log file or -] [port] [asleep | nocard]"""
import base64,datetime,hashlib,hmac,json,os,socket,struct,sys,time
HERE=os.path.dirname(os.path.abspath(__file__));KEY=b"TESTKEY";PW=b"demopassword123";DID=b"TNPTEST\0"+struct.pack(">I",123456)+b"ABCDE\0\0\0"
arg=sys.argv[1:]+["-","32108",""][len(sys.argv)-1:]
LOG=arg[0] if arg[0]!="-" else None;PORT=int(arg[1]);MODE=arg[2]
sha=lambda k,d:hmac.new(k,d,hashlib.sha1).digest();msg=lambda t,b=b"":struct.pack(">BBH",0xF1,t,len(b))+b
raw=open(os.path.join(HERE,"..","Tests","room","room.bin"),"rb").read();V=[];A=[];o=0
while o<len(raw):
    c,n=struct.unpack_from(">BI",raw,o);(A if c==1 else V).append((c,raw[o+5:o+5+n]));o+=5+n
info=bytearray(344)
for k,v in {0:9,8:253,9:1,10:1,11:1,15:1,16:80,20:20,21:1,22:1,25:1,26:1,53:1,56:3,60:1,61:2,62:3,70:1,75:10,79:10,85:1,86:81,87:128,88:1,89:80}.items():info[k]=v
info[40:48]=struct.pack(">II",30436,18220)
if MODE=="nocard":info[2]=5;info[40:48]=bytes(8);info[56]=0;info[60:63]=bytes(3)
if MODE=="asleep":info[48]=1
u=lambda t:datetime.datetime.fromtimestamp(t,datetime.timezone.utc)
stamp=lambda t:struct.pack(">H6B",u(t).year,u(t).month,u(t).day,u(t).isoweekday()%7,u(t).hour,u(t).minute,u(t).second)
def clips():
    now=int(time.time())//60*60;out=[]
    for d in range(3):
        for back,n in((40,14),(95,6),(170,31),(260,9),(415,18),(600,4),(760,22)):
            t=now-d*86400-(back+d*7)*60;out+=[(t+k*60,60) for k in range(n)]
    return sorted(out)
CLIPS=[] if MODE=="nocard" else clips()
s=socket.socket(socket.AF_INET,socket.SOCK_DGRAM);s.setsockopt(socket.SOL_SOCKET,socket.SO_SNDBUF,1<<20);s.bind(("127.0.0.1",PORT));s.settimeout(.004)
peer=None;live=False;replay=0;use=1;seen=[];idx={};done=set();drop=True;t0=n=an=0;voice=0
def note(x):
    seen.append(x)
    if LOG:open(LOG,"w").write(json.dumps(seen))
def put(ch,body):
    d=struct.pack(">BBHI",1,{0:3,1:2}.get(ch,1),0,len(body))+body;ps=[]
    for k in range(0,len(d),1024):
        i=idx.get(ch,0);idx[ch]=(i+1)&65535;ps.append(msg(0xD0,struct.pack(">BBH",0xD1,ch,i)+d[k:k+1024]))
    if len(ps)>2:ps[0],ps[1]=ps[1],ps[0]
    for j,p in enumerate(ps):
        s.sendto(p,peer)
        if j%8==7:time.sleep(.0005)
def reply(code,num,data):put(0,struct.pack(">HHHH",code,num,0,min(len(data),65535))+bytes(32)+data)
# setting: (reply, byte in the answer, number the byte takes)
SET={0x1335:(0x1336,11),0x133F:(0x1340,15),0x133B:(0x133C,16),0x1304:(0x130C,48),0x1305:(0x130D,49),0x130A:(0x130B,52),0x131F:(0x1320,54),0x1321:(0x1322,10),0x136B:(0x136C,88),0x135D:(0x135E,89),0x132D:(0x132E,90),0x1380:(0x1381,91),0x1382:(0x1383,92)}
KEEP=bytearray([0,0,0,1])
def places():
    v=[b for b in info[60:68] if b];info[56]=len(v);return bytes([len(v),0,0,0])+bytes(info[60:68])
def handle(c,num,p):
    global live,replay,use,t0,n,an
    v=struct.unpack(">I",p[:4])[0] if len(p)>=4 else 0
    if c==0x330:reply(0x331,num,bytes(info))
    elif c in SET:r,k=SET[c];info[k]=v&255;reply(r,num,bytes(info))
    elif c==0x1311:use=p[7];reply(0x1312,num,struct.pack(">II",v,use))
    elif c==0x2345:use=p[0];live=True;replay=0;t0=time.time();n=an=0
    elif c==0x2346:
        y,mo,d,_,h,mi,se=struct.unpack(">H6B",p[4:12]);t=datetime.datetime(y,mo,d,h,mi,se,tzinfo=datetime.timezone.utc).timestamp()
        use=p[0];near=[a for a,l in CLIPS if a+l>t]
        live=bool(near);replay=max(t,near[0]) if near else 0;t0=time.time();n=an=0
    elif c==0x2347:
        if MODE!="nocard":reply(0x2348,num,struct.pack(">H10x",len(CLIPS))+b"".join(stamp(a)+struct.pack(">I",l) for a,l in CLIPS))
    elif c==0x4000:
        free=[k for k in range(8) if not info[60+k]]
        if free:info[60+free[0]]=free[0]+1
        reply(0x4001,num,struct.pack(">HH",bool(free),free[0]+1 if free else 0)+places())
    elif c==0x4002:info[59+v]=0;reply(0x4003,num,struct.pack(">HH",1,v)+places())
    elif c==0x4007:info[70]=v;k=76 if v else 72;info[k:k+4]=p[4:8];reply(0x4008,num,b"")
    elif c==0x400B:info[68]=v;reply(0x400C,num,b"")
    elif c==0x4010:info[69]=v;reply(0x4011,num,b"")
    elif c==0x1375:KEEP[:]=p[:4];reply(0x1376,num,bytes(info))
    elif c==0x1379:reply(0x137A,num,bytes(KEEP)+bytes(36))
    elif c==0x139A:reply(0x139B,num,struct.pack(">I",1))
    elif c==0x1300:reply(0x1301,num,b"6.0.24.10_202607130958\0\0")
    elif c==0x1404:reply(0x1405,num,bytes(4))
    elif c==767:live=False
def heard(m):
    global voice
    size=struct.unpack(">I",m[4:8])[0];a=m[32:]
    ok=m[0]==1 and m[1]==2 and size==len(m)-8 and 24<size<1024 and any(m[20:24]) and m[8:10]==b"\0\x8a" and a[:2]==b"\xff\xf1" and ((a[3]&3)<<11|a[4]<<3|a[5]>>5)==len(a)
    voice+=1
    if not ok:note(["voice",False,m[:40].hex()])
    elif voice in(1,20):note(["voice",True,voice])
while True:
    try:d,a=s.recvfrom(4096)
    except (TimeoutError,ConnectionError):d=None
    if d:
        t=d[1]
        if t==0x30:b=DID+b"\1\2\3\0"+struct.pack(">I",1700000000);s.sendto(msg(0x41,b+sha(KEY,b)[:16]),a)
        elif t==0x41 and len(d)==48 and sha(KEY,d[4:32])[:16]==d[32:48]:
            if peer!=a:peer=a;live=False;idx={};done=set();drop=True;voice=0;note("punch ok")
            s.sendto(msg(0x42,d[4:24]),a)
        elif t==0xD0 and a==peer:
            if drop:drop=False;continue
            ch=d[5];i=struct.unpack(">H",d[6:8])[0];s.sendto(msg(0xD1,struct.pack(">BBHH",0xD1,ch,1,i)),a)
            if (ch,i) in done:continue
            done.add((ch,i))
            if ch==1:heard(d[8:]);continue
            c,num=struct.unpack(">HH",d[16:20]);x,y=d[24:56].rstrip(b"\0").split(b",")
            ok=y==base64.b64encode(sha(PW,b"user=xiaoyiuser&nonce="+x))[:15];note([c,ok,d[56:].hex()])
            if not ok:put(0,struct.pack(">HHHHi",4882,0,0,4,1))
            else:handle(c,num,d[56:])
        elif t==0xF0:live=False;peer=None;note("closed")
    if live and not info[48]:
        e=time.time()-t0
        while live and n<e*15:
            c,m=V[n%len(V)];m=bytearray(m);m[5]=use;m[6:8]=struct.pack(">H",(n+65500)&65535);m[12:16]=struct.pack(">I",int((replay or time.time())+(n/15 if replay else 0)));put(c+2 if replay else c,bytes(m));n+=1
        while live and an<e*15.625:put(1,A[an%len(A)][1]);an+=1
    elif info[48]:t0=time.time();n=an=0
