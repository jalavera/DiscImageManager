import re,sys,struct
import os
src=open(os.path.join(os.path.dirname(os.path.abspath(__file__)),'..','LazarusSource','BasicListing.pas')).read()
def table(name):
    m=re.search(name+r": array\[\$?(\w+)\.\.\$?(\w+)\] of String=\((.*?)\);",src,re.S)
    lo=m.group(1); base=int(lo,16) if m.group(0).find('$'+lo)>=0 else int(lo)
    items=[x[1:-1].replace("''","'") for x in re.findall(r"'(?:[^']|'')*'",m.group(3))]
    return {k:base+i for i,k in enumerate(items) if k}
def tokenize(text,cmds,fns,fnprefix,special):
    order=sorted(list(cmds)+list(fns),key=len,reverse=True)
    out=bytearray(); i=0; q=False; rem=False
    while i<len(text):
        c=text[i]
        if rem: out.append(ord(c)); i+=1; continue
        if c=='"': q=not q; out.append(34); i+=1; continue
        if q: out.append(ord(c)); i+=1; continue
        hit=None
        for k in order:
            if text.startswith(k,i): hit=k; break
        if hit:
            r=special(out,hit,text,i)
            if r is not None: out+=r[0]; i+=len(hit); rem=r[1]; continue
            if hit in cmds: out.append(cmds[hit])
            else: out+=bytes([fnprefix,fns[hit]])
            i+=len(hit); continue
        out.append(ord(c)); i+=1
    return bytes(out)
kind=sys.argv[1]; lines=[l.rstrip('\n') for l in open(sys.argv[2]) if l.strip()]
if kind=='msx':
    cmds=table('MSXTok'); fns=table('MSXFF')
    def sp(out,k,t,i):
        if k=="'": return (b':\x8f\xe6',True)
        if k=='ELSE': return (b':\xa1',False)
        if k=='REM': return (b'\x8f',True)
        return None
    prog=b'\xff'; addr=0x8001
    for l in lines:
        n,t=l.split(' ',1); body=tokenize(t,cmds,fns,0xFF,sp)+b'\0'
        addr+=4+len(body); prog+=struct.pack('<HH',addr,int(n))+body
    prog+=b'\0\0'
elif kind=='cpc':
    cmds=table('CPCTok'); fns=table('CPCFF')
    def sp(out,k,t,i):
        if k=="'": return (b'\x01\xc0',True)
        if k=='ELSE': return (b'\x01\x97',False)
        if k=='REM': return (b'\xc5',True)
        if k==':': return (b'\x01',False)
        return None
    cmds[':']=1
    prog=b''
    for l in lines:
        n,t=l.split(' ',1)
        body=tokenize(t,cmds,fns,0xFF,sp)+b'\0'
        prog+=struct.pack('<HH',len(body)+4,int(n))+body
    prog+=b'\0\0'
else:
    cmds=table('DgCmd' if kind=='dragon' else 'CoCmd'); fns=table('DgFn' if kind=='dragon' else 'CoFn')
    cmds={k:v+0x80 for k,v in cmds.items()}; fns={k:v+0x80 for k,v in fns.items()}
    def sp(out,k,t,i):
        if k=="'": return (b':'+bytes([cmds["'"]]),True)
        if k=='ELSE': return (b':'+bytes([cmds['ELSE']]),False)
        if k=='REM': return (bytes([cmds['REM']]),True)
        return None
    prog=b''; addr=0x1E01
    for l in lines:
        n,t=l.split(' ',1); body=tokenize(t,cmds,fns,0xFF,sp)+b'\0'
        addr+=4+len(body); prog+=struct.pack('>HH',addr,int(n))+body
    prog+=b'\0\0'
open(sys.argv[3],'wb').write(prog)
