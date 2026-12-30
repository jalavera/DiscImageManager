import sys,re
T="""SPECTRUM PLAY RND INKEY$ PI FN POINT SCREEN$ ATTR AT TAB VAL$ CODE VAL LEN SIN COS TAN ASN ACS ATN LN EXP INT SQR SGN ABS PEEK IN USR STR$ CHR$ NOT BIN OR AND <= >= <> LINE THEN TO STEP DEF_FN CAT FORMAT MOVE ERASE OPEN_# CLOSE_# MERGE VERIFY BEEP CIRCLE INK PAPER FLASH BRIGHT INVERSE OVER OUT LPRINT LLIST STOP READ DATA RESTORE NEW BORDER CONTINUE DIM REM FOR GO_TO GO_SUB INPUT LOAD LIST LET PAUSE NEXT POKE PRINT PLOT RUN SAVE RANDOMIZE IF CLS DRAW CLEAR RETURN COPY""".split()
toks={k.replace('_',' '):0xA3+i for i,k in enumerate(T)}
order=sorted(toks,key=len,reverse=True)
def line(num,text):
    out=bytearray(); i=0; q=False
    while i<len(text):
        c=text[i]
        if c=='"': q=not q; out.append(34); i+=1; continue
        if not q:
            for k in order:
                if text.startswith(k,i) and (not k[0].isalpha() or not (i>0 and text[i-1].isalpha())):
                    out.append(toks[k]); i+=len(k)
                    if toks[k]==0xEA:  # REM
                        out+=text[i:].encode(); i=len(text)
                    break
            else:
                m=re.match(r'\d+(\.\d+)?',text[i:]) if not text[i-1:i].isalpha() else None
                if m:
                    out+=m.group(0).encode(); out.append(0x0E); out+=bytes(5); i+=len(m.group(0))
                else:
                    out.append(ord(c)); i+=1
            continue
        out.append(ord(c)); i+=1
    out.append(13)
    return num.to_bytes(2,'big')+len(out).to_bytes(2,'little')+out
src=[l.rstrip('\n') for l in open(sys.argv[1]) if l.strip()]
prog=b''.join(line(int(l.split(' ',1)[0]),l.split(' ',1)[1]) for l in src)
open(sys.argv[2],'wb').write(prog)
# a .tap: header block and data block
def blk(flag,data):
    b=bytes([flag])+data; x=0
    for c in b: x^=c
    b+=bytes([x]); return len(b).to_bytes(2,'little')+b
hdr=bytes([0])+b'prog      '+len(prog).to_bytes(2,'little')+(10).to_bytes(2,'little')+len(prog).to_bytes(2,'little')
open(sys.argv[3],'wb').write(blk(0,hdr)+blk(0xFF,prog))
