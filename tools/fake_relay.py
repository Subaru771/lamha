"""A pretend YI connection server (UDP 32100) and relay (45000), leading to the pretend camera on 32108.
It is as strict about signatures as the real one."""
import hashlib,hmac,random,select,socket,struct,time
KEY=b"TESTKEY";NAME=b"TNPTEST-123456-ABCDE";DID=b"TNPTEST\0"+struct.pack(">I",123456)+b"ABCDE\0\0\0";ME="127.0.0.1";CAMERA=(ME,32108)
sha=lambda d:hmac.new(KEY,d,hashlib.sha1);msg=lambda t,b=b"":struct.pack(">BBH",0xF1,t,len(b))+b
def udp(p):s=socket.socket(socket.AF_INET,socket.SOCK_DGRAM);s.bind((ME,p));return s
gate,relay,door,far=udp(32100),udp(45000),udp(45001),udp(0);guest=None;ready=False;magic=random.getrandbits(32);when=1700000000
back=lambda ip,port:b"\0\2"+struct.pack("<H",port)+socket.inet_aton(ip)[::-1]+bytes(8)
entry=lambda port,mode:b"\0\2"+struct.pack(">H",port)+socket.inet_aton(ME)+bytes(8)+bytes([mode,0,0,0])
def signed(t,b):return msg(t,b+sha(b).digest()[:16])
def meet():
    """The relay's side of the camera's own handshake."""
    global ready
    ready=False;far.settimeout(.5)
    for _ in range(12):
        far.sendto(signed(0x41,DID+bytes([1,0,0,0])+struct.pack(">I",when)),CAMERA)
        try:d,a=far.recvfrom(4096)
        except OSError:continue
        if d[1]==0x42:ready=True;return
while True:
    for s in select.select([gate,relay,door,far],[],[],1)[0]:
        try:d,a=s.recvfrom(65535)
        except OSError:continue
        if len(d)<4 or d[0]!=0xF1:continue
        t,b=d[1],d[4:]
        if s is gate and b[:20]==DID:
            if t==0x87:gate.sendto(msg(0x87,bytes([2,0,0,0])+entry(45000,0)+entry(9,1)),a)
            elif t==0x80 and b[20:]==back(ME,45001)+struct.pack(">I",magic):
                gate.sendto(msg(0x81,bytes(4)),a);b=back(ME,45001)+struct.pack(">I",magic);gate.sendto(signed(0x82,b),a)
        elif s is relay:
            if t==0x70:relay.sendto(msg(0x71),a)
            elif t==0x74:
                ok=b[:20]==DID and b[52:84]==sha(b[20:52]+b":"+NAME).hexdigest().upper()[:32].encode()
                relay.sendto(msg(0x75,struct.pack(">IHBB",magic,45001 if ok else 0,0 if ok else 251,0)),a)
        elif s is door:
            if t==0x83 and b[:24]==struct.pack(">I",magic)+DID:
                if a!=guest:guest=a;meet()
                if ready:door.sendto(signed(0x84,DID+struct.pack(">I",when)),a)
            elif a==guest and t>=0xD0:far.sendto(d,CAMERA)
        elif s is far and guest and t>=0xD0:door.sendto(d,guest)
