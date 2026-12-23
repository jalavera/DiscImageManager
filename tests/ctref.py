"""Independent reference writers/readers for IMD, CFI and TD0 (incl. LZHUF), to test DIM."""
import struct, random

# ---------------- IMD ----------------
def imd_write(tracks, comment='IMD 1.18: 01/01/2026 00:00:00\r\ntest\r\n'):
    """tracks: list of dict(mode,cyl,head,secs=[dict(id,cyl,head,size,type,data)])"""
    out=bytearray(comment.encode('latin1'))+b'\x1a'
    for t in tracks:
        secs=t['secs']; hd=t['head']
        if any(s['cyl']!=t['cyl'] for s in secs): hd|=0x80
        if any(s['head']!=t['head'] for s in secs): hd|=0x40
        sizes={s['size'] for s in secs}
        code=0xFF
        if len(sizes)==1:
            sz=sizes.pop()
            code=[128<<k for k in range(7)].index(sz) if sz in [128<<k for k in range(7)] else 0xFF
        out+=bytes([t['mode'],t['cyl'],hd,len(secs),code])
        out+=bytes(s['id'] for s in secs)
        if hd&0x80: out+=bytes(s['cyl'] for s in secs)
        if hd&0x40: out+=bytes(s['head'] for s in secs)
        if code==0xFF: out+=b''.join(struct.pack('<H',s['size']) for s in secs)
        for s in secs:
            ty=s['type']; d=s.get('data',b'')
            out.append(ty)
            if ty in (1,3,5,7): out+=d
            elif ty in (2,4,6,8): out.append(d[0])
    return bytes(out)

def imd_read(b):
    p=b.index(0x1a)+1; tracks=[]
    while p<len(b):
        mode,cyl,hd,n,code=b[p:p+5]; p+=5
        ids=b[p:p+n]; p+=n
        cm=hm=None
        if hd&0x80: cm=b[p:p+n]; p+=n
        if hd&0x40: hm=b[p:p+n]; p+=n
        if code==0xFF:
            sizes=[struct.unpack('<H',b[p+2*i:p+2*i+2])[0] for i in range(n)]; p+=2*n
        else: sizes=[128<<code]*n
        secs=[]
        for i in range(n):
            ty=b[p]; p+=1
            if ty in (1,3,5,7): d=b[p:p+sizes[i]]; p+=sizes[i]
            elif ty in (2,4,6,8): d=bytes([b[p]])*sizes[i]; p+=1
            else: d=None
            secs.append(dict(id=ids[i],cyl=cm[i] if cm else cyl,head=hm[i] if hm else hd&0x3f,size=sizes[i],type=ty,data=d))
        tracks.append(dict(mode=mode,cyl=cyl,head=hd&0x3f,secs=secs))
    return tracks

def raw_from_tracks(tracks, spt, size, base=1):
    heads=max(t['head'] for t in tracks)+1; cyls=max(t['cyl'] for t in tracks)+1
    raw=bytearray(cyls*heads*spt*size)
    for t in tracks:
        for s in t['secs']:
            if s['data'] is None: continue
            o=((t['cyl']*heads+t['head'])*spt+s['id']-base)*size
            raw[o:o+size]=s['data']
    return bytes(raw)

# ---------------- CFI ----------------
def cfi_write(raw, tracklen):
    out=bytearray()
    for t in range(0,len(raw),tracklen):
        tr=raw[t:t+tracklen]; body=bytearray(); i=0; lit=bytearray()
        def flush():
            nonlocal lit
            while lit:
                c=lit[:0x2400]; body.extend(struct.pack('<H',len(c))+c); lit=lit[len(c):]
        while i<len(tr):
            j=i
            while j<len(tr) and tr[j]==tr[i] and j-i<0x7fff: j+=1
            if j-i>=5:
                flush(); body.extend(struct.pack('<H',(j-i)|0x8000)+bytes([tr[i]])); i=j
            else:
                lit.extend(tr[i:j]); i=j
        flush()
        out+=struct.pack('<H',len(body))+body
    return bytes(out)

def cfi_read(b):
    p=0; raw=bytearray()
    while p<len(b):
        tl=struct.unpack('<H',b[p:p+2])[0]; p+=2; e=p+tl
        while p<e:
            bl=struct.unpack('<H',b[p:p+2])[0]; p+=2
            if bl&0x8000: raw+=bytes([b[p]])*(bl&0x7fff); p+=1
            else: raw+=b[p:p+bl]; p+=bl
    return bytes(raw)

# ---------------- TD0 ----------------
def tdcrc(b):
    c=0
    for x in b:
        c^=x<<8
        for _ in range(8): c=((c<<1)^0xA097)&0xffff if c&0x8000 else (c<<1)&0xffff
    return c

def td0_sector_data(d, enc):
    if enc==0: body=bytes([0])+d
    elif enc==1:
        assert all(d[i:i+2]==d[0:2] for i in range(0,len(d),2))
        body=bytes([1])+struct.pack('<H',len(d)//2)+d[0:2]
    else:
        body=bytearray([2]); i=0
        while i<len(d):
            # repeated 2-byte pattern runs, else literal up to 255
            if i+4<=len(d) and d[i:i+2]==d[i+2:i+4]:
                j=i
                while j+2<=len(d) and d[j:j+2]==d[i:i+2] and (j-i)//2<255: j+=2
                body+=bytes([1,(j-i)//2])+d[i:i+2]; i=j
            else:
                j=i+1
                while j<len(d) and j-i<255 and not (j+4<=len(d) and d[j:j+2]==d[j+2:j+4]): j+=1
                body+=bytes([0,j-i])+d[i:j]; i=j
        body=bytes(body)
    return struct.pack('<H',len(body))+body

def td0_write(tracks, rate=0, advanced=False, comment=None, sides=2):
    hdr=bytearray(b'td' if advanced else b'TD')+bytes([0,0x1e,0x15,rate,0x03,0x80 if comment else 0,0,sides])
    hdr+=struct.pack('<H',tdcrc(hdr))
    body=bytearray()
    if comment is not None:
        c=comment.encode('latin1').replace(b'\r\n',b'\0')
        ch=bytearray(struct.pack('<H',len(c)))+bytes([126,0,1,12,0,0])
        body+=struct.pack('<H',tdcrc(ch+c)&0xffff)+ch+c
    for t in tracks:
        th=bytes([len(t['secs']),t['cyl'],t['head']])
        body+=th+bytes([tdcrc(th)&0xff])
        for s in t['secs']:
            szc=[128<<k for k in range(7)].index(s['size'])
            syn=s.get('syn',0)
            sh=bytes([s['cyl'],s['head'],s['id'],szc,syn])
            body+=sh+bytes([tdcrc(s['data'] or b'')&0xff])
            if not syn&0x30: body+=td0_sector_data(s['data'],s.get('enc',0))
    body+=bytes([0xFF,0,0,0])
    if advanced: body=lzhuf_encode(bytes(body))
    return bytes(hdr)+bytes(body)

# ---- LZHUF encoder (Okumura/Yoshizaki), independent of the Pascal decoder ----
N=4096; F=60; TH=2; NCHAR=256-TH+F; T=NCHAR*2-1; R=T-1; MAXF=0x8000
def lzhuf_encode(data):
    freq=[0]*(T+1); prnt=[0]*(T+NCHAR); son=[0]*T
    for i in range(NCHAR): freq[i]=1; son[i]=i+T; prnt[i+T]=i
    i=0; j=NCHAR
    while j<=R:
        freq[j]=freq[i]+freq[i+1]; son[j]=i; prnt[i]=prnt[i+1]=j; i+=2; j+=1
    freq[T]=0xffff; prnt[R]=0
    def reconst():
        j=0
        for i in range(T):
            if son[i]>=T: freq[j]=(freq[i]+1)//2; son[j]=son[i]; j+=1
        i=0; j=NCHAR
        while j<T:
            k=i+1; f=freq[i]+freq[k]; freq[j]=f
            k=j-1
            while f<freq[k]: k-=1
            k+=1
            freq[k+1:j+1]=freq[k:j]; freq[k]=f
            son[k+1:j+1]=son[k:j]; son[k]=i
            i+=2; j+=1
        for i in range(T):
            k=son[i]
            if k>=T: prnt[k]=i
            else: prnt[k]=prnt[k+1]=i
    def update(c):
        if freq[R]==MAXF: reconst()
        c=prnt[c+T]
        while True:
            freq[c]+=1; k=freq[c]; l=c+1
            if k>freq[l]:
                while k>freq[l+1]: l+=1
                freq[c]=freq[l]; freq[l]=k
                i=son[c]; prnt[i]=l
                if i<T: prnt[i+1]=l
                j=son[l]; son[l]=i
                prnt[j]=c
                if j<T: prnt[j+1]=c
                son[c]=j; c=l
            c=prnt[c]
            if c==0: break
    bits=[]
    def putbits(n,val):  # val: n bits MSB first
        for b in range(n-1,-1,-1): bits.append((val>>b)&1)
    def enc_char(c):
        code=[]; k=prnt[c+T]
        while True:
            code.append(k&1)
            k=prnt[k]
            if k==R: break
        for b in reversed(code): bits.append(b)
        update(c)
    # position tables
    groups=[(0,32,3)]+[(c,16,4) for c in (1,2,3)]+[(c,8,5) for c in range(4,12)]+[(c,4,6) for c in range(12,24)]+[(c,2,7) for c in range(24,48)]+[(c,1,8) for c in range(48,64)]
    pstart={}; plen={}; idx=0
    for v,cnt,l in groups: pstart[v]=idx; plen[v]=l; idx+=cnt
    def enc_pos(p):
        hi=p>>6
        putbits(plen[hi], pstart[hi]>>(8-plen[hi]))
        putbits(6, p&0x3f)
    # LZSS with a hash of 3 bytes
    table={}; i=0; n=len(data)
    while i<n:
        best=0; bestd=0
        if i+3<=n:
            for cand in reversed(table.get(data[i:i+3],[])[-64:]):
                d=i-cand
                if d>N-F-1: continue
                l=0
                while l<F and i+l<n and data[cand+l]==data[i+l]: l+=1
                if l>best: best=l; bestd=d
                if best==F: break
        if best>TH:
            enc_char(255-TH+best); enc_pos(bestd-1)
            for k in range(best):
                if i+k+3<=n: table.setdefault(data[i+k:i+k+3],[]).append(i+k)
            i+=best
        else:
            enc_char(data[i])
            if i+3<=n: table.setdefault(data[i:i+3],[]).append(i)
            i+=1
    while len(bits)%8: bits.append(0)
    out=bytearray()
    for k in range(0,len(bits),8):
        v=0
        for b in bits[k:k+8]: v=(v<<1)|b
        out.append(v)
    return bytes(out)
