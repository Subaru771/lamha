"""YI camera local connection: greeting, handshake, reliable channels, video. No YI library is used."""
import base64,hashlib,hmac,random,socket,string,struct,time

def _xt(a): return ((a<<1)^0x1b)&255 if a&128 else a<<1
def _mul(a,b):
    r=0
    while b:
        if b&1:r^=a
        a=_xt(a);b>>=1
    return r
def _sbox():
    s=[0x63]*256;p=q=1
    while True:
        p=p^_xt(p)
        q^=q<<1;q^=q<<2;q^=q<<4;q&=255
        if q&128:q^=9
        x=q
        for n in range(1,5): x^=((q<<n)|(q>>(8-n)))&255
        s[p]=x^0x63
        if p==1:return s
S=_sbox();INV=[0]*256
for _i,_v in enumerate(S):INV[_v]=_i
M9,M11,M13,M14=([_mul(i,k) for i in range(256)] for k in (9,11,13,14))

class AES128:
    """Decrypt only, ECB."""
    def __init__(self,key):
        if len(key)!=16: raise ValueError("AES key must be 16 bytes")
        w=[list(key[i:i+4]) for i in range(0,16,4)];rc=1
        for i in range(4,44):
            t=w[i-1][:]
            if i%4==0:
                t=[S[b] for b in t[1:]+t[:1]];t[0]^=rc;rc=_xt(rc)
            w.append([a^b for a,b in zip(w[i-4],t)])
        self.k=[sum(w[i:i+4],[]) for i in range(0,44,4)]
    def block(self,b):
        s=[x^y for x,y in zip(b,self.k[10])]
        for r in range(9,-1,-1):
            s=[INV[s[(4*((c-n)%4))+n]] for c in range(4) for n in range(4)]
            s=[x^y for x,y in zip(s,self.k[r])]
            if r:
                o=[]
                for c in range(0,16,4):
                    a,b_,c_,d=s[c:c+4]
                    o+=[M14[a]^M11[b_]^M13[c_]^M9[d],M9[a]^M14[b_]^M11[c_]^M13[d],
                        M13[a]^M9[b_]^M14[c_]^M11[d],M11[a]^M13[b_]^M9[c_]^M14[d]]
                s=o
        return bytes(s)

def camera_password(uid,hexpw):
    a=AES128(uid[:16].encode());d=bytes.fromhex(hexpw)
    p=b"".join(a.block(d[i:i+16]) for i in range(0,len(d),16))
    if not p or not 1<=p[-1]<=16: raise ValueError("camera password did not decode")
    return p[:-p[-1]].decode()

def sha(key,data): return hmac.new(key,data,hashlib.sha1).digest()
def msg(t,body=b""): return struct.pack(">BBH",0xF1,t,len(body))+body
def rdy_ex(did,when,key):
    b=did+struct.pack(">I",when);return msg(0x42,b+sha(key,b)[:16])
def punch_ex(did,when,key):
    b=did+bytes([1,0,0,0])+struct.pack(">I",when);return msg(0x41,b+sha(key,b)[:16])
def did_text(d): return "%s-%06d-%s"%(d[:8].rstrip(b"\0").decode("ascii","replace"),struct.unpack(">I",d[8:12])[0],d[12:20].rstrip(b"\0").decode("ascii","replace"))

def find(ip,tries=6,port=32108):
    s=socket.socket(socket.AF_INET,socket.SOCK_DGRAM);s.settimeout(.7)
    for _ in range(tries):
        s.sendto(msg(0x30),(ip,port))
        end=time.time()+1
        while time.time()<end:
            try:d,a=s.recvfrom(2048)
            except OSError:break
            if len(d)>=24 and d[:2]==b"\xf1\x41": return s,a,d
    s.close();return None

class Session:
    def __init__(self,sock,addr,punch,key,password,encrypted=True,log=print):
        self.s,self.addr,self.key,self.pw,self.enc,self.log=sock,addr,key,password,encrypted,log
        self.did=punch[4:24];self.when=struct.unpack(">I",punch[28:32])[0] if len(punch)>=48 else int(time.time())
        self.signed=len(punch)>=48
        self.key_ok=(not self.signed) or sha(key,punch[4:32])[:15]==punch[32:47]
        self.out=0;self.wait={};self.next={};self.hold={};self.buf={};self.seq=0
        self.aes=AES128((password+"0").encode()) if encrypted and len(password)==15 else None
        self.types={};self.replies=[];self.open=False
    def send(self,b): self.s.sendto(b,self.addr)
    def auth(self):
        if not self.enc: a="admin,"+self.pw
        else:
            n="".join(random.SystemRandom().choice(string.ascii_letters+string.digits) for _ in range(15))
            a=n+","+base64.b64encode(sha(self.pw.encode(),("user=xiaoyiuser&nonce="+n).encode())).decode()[:15]
        return a.encode()[:32].ljust(32,b"\0")
    def command(self,cmd,payload=b""):
        self.seq+=1
        p=struct.pack(">BBHI",1,3,0,40+len(payload))+struct.pack(">HHHH",cmd,self.seq,0,len(payload))+self.auth()+payload
        i=self.out;self.out=(i+1)&65535
        m=msg(0xD0,struct.pack(">BBH",0xD1,0,i)+p);self.wait[i]=[m,time.time(),0];self.send(m)
    def handshake(self,seconds=8):
        end=time.time()+seconds;last=0
        while time.time()<end:
            if time.time()-last>.4:
                last=time.time();self.send(punch_ex(self.did,self.when,self.key) if self.signed else msg(0x41,self.did));self.send(rdy_ex(self.did,self.when,self.key) if self.signed else msg(0x42,self.did))
            self.pump(.2)
            if self.open: return True
        return False
    def pump(self,timeout=.05):
        """Handle one packet. Returns complete (channel, body) messages."""
        now=time.time()
        for i,w in list(self.wait.items()):
            if now-w[1]>.5:
                w[1]=now;w[2]+=1
                if w[2]>12: del self.wait[i]
                else: self.send(w[0])
        self.s.settimeout(timeout)
        try:d,a=self.s.recvfrom(65535)
        except OSError:return []
        if a[0]!=self.addr[0] or len(d)<4 or d[0]!=0xF1:return []
        t=d[1];self.types[t]=self.types.get(t,0)+1;b=d[4:]
        if t==0x41: self.addr=a
        elif t in(0x42,0x43):
            self.addr=a;self.open=True
            if t==0x42:self.send(msg(0x43))
        elif t==0xE0:self.send(msg(0xE1))
        elif t==0xF0:self.open=False
        elif t==0xD1 and len(b)>=4:
            for k in range(min(struct.unpack(">H",b[2:4])[0],(len(b)-4)//2)):
                self.wait.pop(struct.unpack_from(">H",b,4+2*k)[0],None)
        elif t==0xD0 and len(b)>=4:
            ch,i=b[1],struct.unpack(">H",b[2:4])[0]
            self.send(msg(0xD1,struct.pack(">BBHH",0xD1,ch,1,i)))
            n=self.next.get(ch,0)
            if (i-n)&65535<32768:
                self.hold.setdefault(ch,{})[i]=b[4:];h=self.hold[ch];buf=self.buf.setdefault(ch,bytearray())
                while n in h: buf+=h.pop(n);n=(n+1)&65535
                self.next[ch]=n;return self.split(ch,buf)
        return []
    def split(self,ch,buf):
        r=[]
        while len(buf)>=8:
            n=struct.unpack_from(">I",buf,4)[0]
            if n>4_000_000: raise RuntimeError("channel %d is out of step"%ch)
            if len(buf)<8+n:break
            m=bytes(buf[8:8+n]);del buf[:8+n];r.append((ch,m))
            if ch==0 and len(m)>=8:self.replies.append((struct.unpack(">H",m[:2])[0],struct.unpack(">i",m[8:12])[0] if len(m)>=12 else None))
        return r
    def frame(self,m):
        """Returns (sequence, codec, was encrypted, video bytes)."""
        d=bytearray(m);e=bool(d[2]&1)
        if e and self.aes:
            for o in(28,44):
                if len(d)>=o+16:d[o:o+16]=self.aes.block(d[o:o+16])
        return struct.unpack_from(">H",d,6)[0],struct.unpack_from(">H",d,0)[0],e,bytes(d[24:])
    def close(self):
        try:
            self.command(767,bytes(8))
            for _ in range(10):self.pump(.03)
            self.send(msg(0xF0))
        finally:self.s.close()

def record(ses,seconds=10,wait=20):
    """Asks for live video and returns frames in order, starting with a full picture."""
    ses.command(4881,struct.pack(">II",1,1));ses.command(9029,b"\1\1\1\0")
    got={};early=[];first=None;base=None;stop=time.time()+wait
    while time.time()<stop and ses.open:
        for ch,m in ses.pump():
            if ch in(2,3) and len(m)>24:
                f=ses.frame(m)
                if first is None:
                    if ch!=2:
                        early.append(f);continue
                    first=time.time();base=f[0];stop=first+seconds
                    for x in early[-30:]:got[(x[0]-base+32768)&65535]=x
                got[(f[0]-base+32768)&65535]=f
    return [got[k] for k in sorted(got) if k>=32768]
