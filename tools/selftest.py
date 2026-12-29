import struct,socket,threading,time
import yicam as y
ok=0
def check(n,c):
    global ok
    print(("pass " if c else "FAIL ")+n);ok+=not c
check("AES matches the published example",y.AES128(bytes(range(16))).block(bytes.fromhex("69c4e0d86a7b0430d8cdb78070b4c55a")).hex()=="00112233445566778899aabbccddeeff")
KEY=b"TESTKEY";PW="abcdefghijklmno";DID=b"TNPTEST\0"+struct.pack(">I",123456)+b"ABCDE\0\0\0"
srv=socket.socket(socket.AF_INET,socket.SOCK_DGRAM);srv.bind(("127.0.0.1",0));seen={}
def fake():
    b=DID+b"\1\2\3\0"+struct.pack(">I",1700000000);dropped=False;start=False
    def frame(ch,seq,i):
        body=struct.pack(">HBBHH",78,0,0,0,seq)+bytes(16)+b"\0\0\0\1"+bytes([ch])*3000
        raw=struct.pack(">BBHI",1,1,0,len(body))+body
        return [y.msg(0xD0,struct.pack(">BBH",0xD1,ch,i+n)+raw[k:k+1024]) for n,k in enumerate(range(0,len(raw),1024))]
    while True:
        d,a=srv.recvfrom(4096);t=d[1]
        if t==0x30:srv.sendto(y.msg(0x41,b+y.sha(KEY,b)[:16]),a)
        elif t==0x42:
            seen["rdy"]=len(d)==44 and d[4:24]==DID and y.sha(KEY,d[4:28])[:16]==d[28:44];srv.sendto(y.msg(0x42,d[4:]),a)
        elif t==0xD0:
            if not dropped:dropped=True;continue
            srv.sendto(y.msg(0xD1,struct.pack(">BBH",0xD1,0,1)+d[6:8]),a)
            c=struct.unpack(">H",d[16:18])[0]
            if c==9029 and not start:
                start=True;au=d[24:56].rstrip(b"\0").decode();n,s=au.split(",")
                import base64;seen["auth"]=s==base64.b64encode(y.sha(PW.encode(),("user=xiaoyiuser&nonce="+n).encode())).decode()[:15]
                ps=frame(2,65535,0)+frame(3,0,0)
                for p in reversed(ps):srv.sendto(p,a)
        elif t==0xF0:return
threading.Thread(target=fake,daemon=True).start()
f=y.find("127.0.0.1",port=srv.getsockname()[1]);check("greeting answered",bool(f))
s=y.Session(*f,KEY,PW);check("key accepted",s.key_ok);check("wrong key noticed",not y.Session(*f,b"no",PW).key_ok)
check("connected",s.handshake());check("signed reply correct",seen.get("rdy"))
v=y.record(s,1,5);check("two frames in order after shuffled and lost packets",[x[0] for x in v]==[65535,0]);check("frames whole",len(v)==2 and all(len(x[3])==3004 for x in v))
check("sign-in proof correct",seen.get("auth"));s.close()
raise SystemExit(ok)
