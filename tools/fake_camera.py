"""A pretend camera on this computer. Speaks the real camera's language and shows the drawn room."""
import base64,hashlib,hmac,json,os,socket,struct,sys,time
HERE=os.path.dirname(os.path.abspath(__file__));KEY=b"TESTKEY";PW=b"demopassword123";DID=b"TNPTEST\0"+struct.pack(">I",123456)+b"ABCDE\0\0\0"
LOG=sys.argv[1] if len(sys.argv)>1 else None
sha=lambda k,d:hmac.new(k,d,hashlib.sha1).digest();msg=lambda t,b=b"":struct.pack(">BBH",0xF1,t,len(b))+b
raw=open(os.path.join(HERE,"..","Tests","room","room.bin"),"rb").read();V=[];A=[];o=0
while o<len(raw):
    c,n=struct.unpack_from(">BI",raw,o);(A if c==1 else V).append((c,raw[o+5:o+5+n]));o+=5+n
s=socket.socket(socket.AF_INET,socket.SOCK_DGRAM);s.setsockopt(socket.SOL_SOCKET,socket.SO_SNDBUF,1<<20);s.bind(("127.0.0.1",32108));s.settimeout(.004)
peer=None;live=False;seen=[];idx={};done=set();drop=True;t0=n=an=0;buf={}
def note(x):
    seen.append(x)
    if LOG:open(LOG,"w").write(json.dumps(seen))
def put(ch,body):
    d=struct.pack(">BBHI",1,1,0,len(body))+body;ps=[]
    for k in range(0,len(d),1024):
        i=idx.get(ch,0);idx[ch]=(i+1)&65535;ps.append(msg(0xD0,struct.pack(">BBH",0xD1,ch,i)+d[k:k+1024]))
    if len(ps)>2:ps[0],ps[1]=ps[1],ps[0]
    for j,p in enumerate(ps):
        s.sendto(p,peer)
        if j%8==7:time.sleep(.0005)
while True:
    try:d,a=s.recvfrom(4096)
    except (TimeoutError,ConnectionError):d=None
    if d:
        t=d[1]
        if t==0x30:b=DID+b"\1\2\3\0"+struct.pack(">I",1700000000);s.sendto(msg(0x41,b+sha(KEY,b)[:16]),a)
        elif t==0x41 and len(d)==48 and sha(KEY,d[4:32])[:16]==d[32:48]:
            if peer!=a:peer=a;live=False;idx={};done=set();drop=True;note("punch ok")
            s.sendto(msg(0x42,d[4:24]),a)
        elif t==0xD0 and a==peer:
            if drop:drop=False;continue
            i=struct.unpack(">H",d[6:8])[0];s.sendto(msg(0xD1,struct.pack(">BBHH",0xD1,0,1,i)),a)
            if i in done:continue
            done.add(i);c=struct.unpack(">H",d[16:18])[0];x,y=d[24:56].rstrip(b"\0").split(b",")
            ok=y==base64.b64encode(sha(PW,b"user=xiaoyiuser&nonce="+x))[:15];note([c,ok,d[56:].hex()])
            if not ok:put(0,struct.pack(">HHHHi",4882,0,0,4,1))
            elif c==9029 and not live:live=True;t0=time.time();n=an=0
            elif c==767:live=False
        elif t==0xF0:live=False;peer=None;note("closed")
    if live:
        e=time.time()-t0
        while live and n<e*15:
            c,m=V[n%len(V)];m=bytearray(m);m[6:8]=struct.pack(">H",(n+65500)&65535);put(c,bytes(m));n+=1
        while live and an<e*15.625:put(1,A[an%len(A)][1]);an+=1
