import sys
d=open(sys.argv[1],'rb').read()
def off(t,s): return ((t-1)*40+s)*256
errors=[]
def bam_free(sys_t,t,s):
    b=off(sys_t,1 if t<=40 else 2)+0x10+((t-1)%40)*6
    return (d[b+1+s//8]>>(s%8))&1==1, d[b]
def check_dir(sys_t, lo, hi, path, files):
    used=set()
    used.update({(sys_t,0),(sys_t,1),(sys_t,2)})
    t,s=d[off(sys_t,0)],d[off(sys_t,0)+1]
    seen=set()
    while t:
        if (t,s) in seen: errors.append(path+': bucle al directori'); break
        seen.add((t,s)); used.add((t,s))
        o=off(t,s)
        for i in range(8):
            e=d[o+i*32:o+i*32+32]
            if e[2]==0: continue
            name=e[5:21].split(b'\xa0')[0].decode('latin1')
            ft,fs=e[3],e[4]; blocks=e[30]|e[31]<<8
            if e[2]&7==5:
                n=blocks//40
                for tt in range(ft,ft+n):
                    for ss in range(40): used.add((tt,ss))
                if not(lo<=ft and ft+n-1<=hi): errors.append(f'{path}{name}: particio fora de lloc')
                check_dir(ft, ft, ft+n-1, path+name+'/', files)
            else:
                data=b''; ct,cs=ft,fs; c=0
                while True:
                    if not(lo<=ct<=hi) or ct==sys_t: errors.append(f'{path}{name}: bloc {ct}/{cs} fora de la particio')
                    if (ct,cs) in used: errors.append(f'{path}{name}: bloc {ct}/{cs} compartit')
                    used.add((ct,cs)); c+=1
                    bo=off(ct,cs)
                    if d[bo]==0: data+=d[bo+2:bo+d[bo+1]+1]; break
                    data+=d[bo+2:bo+256]; ct,cs=d[bo],d[bo+1]
                if c!=blocks: errors.append(f'{path}{name}: {blocks} blocs al directori, {c} a la cadena')
                files[path+name]=data
        t,s=d[o],d[o+1]
    # BAM of this dir must match
    for tt in range(1,81):
        cnt_bits=0
        for ss in range(40):
            free,cnt=bam_free(sys_t,tt,ss)
            if free: cnt_bits+=1
            inside = lo<=tt<=hi and not (sys_t==40 and tt==40 and ss>3) 
            if not inside:
                if free and not(sys_t==40): errors.append(f'{path}: pista {tt} lliure fora de la particio')
                continue
            if sys_t==40 and tt==40: continue
            if free == ((tt,ss) in used): errors.append(f'{path}: BAM {tt}/{ss} {"lliure" if free else "ocupat"} però {"usat" if (tt,ss) in used else "no usat"}')
        if cnt!=cnt_bits: errors.append(f'{path}: comptador pista {tt} = {cnt}, bits = {cnt_bits}')
files={}
check_dir(40,1,80,'/',files)
for k,v in files.items(): print(f'{k:24} {len(v)} bytes')
print('ERRORS:',len(errors)); [print(' ',e) for e in errors[:20]]
for spec in sys.argv[2:]:
    k,f=spec.split('=')
    print(k, 'IGUAL' if files.get(k)==open(f,'rb').read() else 'DIFERENT')
