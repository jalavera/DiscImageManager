//++++++++++++++++++ Floppy image containers +++++++++++++++++++++++++++++++++++

{
ImageDisk (.IMD), Teledisk (.TD0) and FDCOPY (.CFI) images hold the sectors of
a floppy disc. They are turned into a raw image (as a .img would be) when they
are opened, so the filing system on them is read as usual. The tracks and
sectors (IDs, sizes, deleted and error marks) are kept, so that an IMD can be
written back as it was.

- IMD: Dave Dunfield's ImageDisk format (documented with ImageDisk).
- TD0: Sydex Teledisk. There is no official documentation: this follows the
  notes published by Dave Dunfield (and the readers in other tools), and
  includes the 'advanced' (LZHUF) compression. Read only.
- CFI: Amstrad's FDCOPY compressed image: the tracks of a DOS disc, each
  with its length and run length compressed blocks.
}

{-------------------------------------------------------------------------------
Forget any container
-------------------------------------------------------------------------------}
procedure TDiscImage.CtClear;
begin
 FCtKind    :=0;
 FCtTracks  :=nil;
 FCtComment :='';
 FCtRawLen  :=0;
 FCtTrackLen:=0;
 FCtUnknown :=False;
 FCtDamaged :=False;
end;

{-------------------------------------------------------------------------------
The image was not recognised: is it a floppy disc we can still show?
(anything from a container, or a raw image of a usual floppy size)
-------------------------------------------------------------------------------}
procedure TDiscImage.CtCheckUnknown;
var
 tracks: TCtTrackList=nil;
 tl    : Cardinal=0;
begin
 FCtUnknown:=False;
 if GetDataLength=0 then exit;
 if FCtKind>0 then FCtUnknown:=Length(FCtTracks)>0
 else
  if CtGeometry(tracks,tl) then
  begin
   //A raw image: its tracks are worked out from the size
   FCtTracks  :=tracks;
   FCtTrackLen:=tl;
   FCtRawLen  :=GetDataLength;
   FCtUnknown :=True;
  end;
end;

{-------------------------------------------------------------------------------
The contents of a sector of the container (track t, sector s)
-------------------------------------------------------------------------------}
function TDiscImage.CtSectorData(t,s: Integer): TDIByteArray;
var
 x: Integer;
begin
 Result:=nil;
 if(t<0)or(t>=Length(FCtTracks))then exit;
 if(s<0)or(s>=Length(FCtTracks[t].secs))then exit;
 with FCtTracks[t].secs[s] do
  if ofs>=0 then
  begin
   SetLength(Result,size);
   for x:=0 to size-1 do
    if ofs+x<GetDataLength then Result[x]:=ReadByte(ofs+x) else Result[x]:=0;
  end
  else Result:=Copy(data,0,Length(data));
end;

{-------------------------------------------------------------------------------
A short description of the disc's layout (e.g. '40 cylinders, 2 sides, ...')
-------------------------------------------------------------------------------}
function TDiscImage.CtSummary: String;
var
 t,s,cyls,sides,secs,odd: Integer;
begin
 cyls:=0;
 sides:=1;
 secs:=0;
 odd:=0;
 for t:=0 to Length(FCtTracks)-1 do
 begin
  if FCtTracks[t].cyl+1>cyls then cyls:=FCtTracks[t].cyl+1;
  if FCtTracks[t].head+1>sides then sides:=FCtTracks[t].head+1;
  for s:=0 to Length(FCtTracks[t].secs)-1 do
  begin
   inc(secs);
   if(FCtTracks[t].secs[s].ofs<0)or((FCtTracks[t].secs[s].flags AND 7)<>0)then
    inc(odd);
  end;
 end;
 Result:=IntToStr(cyls)+' cylinders, '+IntToStr(sides)+' side(s), '
        +IntToStr(secs)+' sectors';
 if odd>0 then Result:=Result+' ('+IntToStr(odd)+' unusual)';
end;

{-------------------------------------------------------------------------------
Is the data (FData) one of the containers? If so, turn it into a raw image
-------------------------------------------------------------------------------}
function TDiscImage.CtDecode(filename: String): Boolean;
var
 ext: String='';
begin
 Result:=False;
 CtClear;
 if GetDataLength<16 then exit;
 ext:=LowerCase(ExtractFileExt(filename));
 //ImageDisk: starts "IMD "
 if(ReadByte(0)=Ord('I'))and(ReadByte(1)=Ord('M'))and(ReadByte(2)=Ord('D'))
 and(ReadByte(3)=$20)then Result:=CtDecodeIMD
 else
 //Teledisk: starts "TD" or "td" (advanced compression)
 if((ReadByte(0)=Ord('T'))and(ReadByte(1)=Ord('D')))
 or((ReadByte(0)=Ord('t'))and(ReadByte(1)=Ord('d')))then Result:=CtDecodeTD0
 else
 //CFI has no signature: only by its extension, as FDCOPY does
 if ext='.cfi' then Result:=CtDecodeCFI;
end;

{-------------------------------------------------------------------------------
Teledisk CRC (polynomial $A097)
-------------------------------------------------------------------------------}
function TeleCRC(const b: TDIByteArray;start,len: Integer): Word;
var
 i  : Integer=0;
 j  : Integer=0;
 crc: Word=0;
begin
 crc:=0;
 for i:=start to start+len-1 do
 begin
  crc:=crc XOR(b[i]shl 8);
  for j:=0 to 7 do
   if(crc AND $8000)<>0 then crc:=Word((crc shl 1)XOR $A097)
                        else crc:=Word(crc shl 1);
 end;
 Result:=crc;
end;

{-------------------------------------------------------------------------------
LZHUF decompression (as used by Teledisk 'advanced' compression): LZSS with
a 4096 byte window, and adaptive Huffman coding (Okumura & Yoshizaki).
-------------------------------------------------------------------------------}
function TeleLZHUF(const src: TDIByteArray;start: Integer): TDIByteArray;
const
 N         = 4096;
 F         = 60;
 THRESHOLD = 2;
 NCHAR     = 256-THRESHOLD+F;
 T         = NCHAR*2-1;
 R         = T-1;
 MAX_FREQ  = $8000;
var
 freq   : array[0..T] of Cardinal;
 prnt   : array[0..T+NCHAR-1] of Integer;
 son    : array[0..T-1] of Integer;
 dcode  : array[0..255] of Byte;
 dlen   : array[0..255] of Byte;
 text   : array[0..N-1] of Byte;
 getbuf : Word=0;
 getlen : Integer=0;
 inpos  : Integer=0;
 eof    : Boolean=False;
 outlen : Integer=0;
 i,j,k  : Integer;
 c,pos  : Integer;
 rr     : Integer=0;
 procedure Fill;
 begin
  while getlen<=8 do
  begin
   if inpos>=Length(src) then begin eof:=True; exit; end;
   getbuf:=getbuf OR Word(src[inpos]shl(8-getlen));
   inc(inpos);
   inc(getlen,8);
  end;
 end;
 function GetBit: Integer;
 begin
  Fill;
  if eof and(getlen<1)then begin Result:=-1; exit; end;
  Result:=(getbuf shr 15)AND 1;
  getbuf:=Word(getbuf shl 1);
  dec(getlen);
 end;
 function GetByte: Integer;
 begin
  Fill;
  if eof and(getlen<8)then begin Result:=-1; exit; end;
  Result:=getbuf shr 8;
  getbuf:=Word(getbuf shl 8);
  dec(getlen,8);
 end;
 procedure StartHuff;
 var a,b: Integer;
 begin
  for a:=0 to NCHAR-1 do
  begin
   freq[a]:=1;
   son[a]:=a+T;
   prnt[a+T]:=a;
  end;
  a:=0;
  b:=NCHAR;
  while b<=R do
  begin
   freq[b]:=freq[a]+freq[a+1];
   son[b]:=a;
   prnt[a]:=b;
   prnt[a+1]:=b;
   inc(a,2);
   inc(b);
  end;
  freq[T]:=$FFFF;
  prnt[R]:=0;
 end;
 procedure Reconst;
 var a,b,m,l: Integer; fr: Cardinal;
 begin
  b:=0;
  for a:=0 to T-1 do
   if son[a]>=T then
   begin
    freq[b]:=(freq[a]+1)div 2;
    son[b]:=son[a];
    inc(b);
   end;
  a:=0;
  b:=NCHAR;
  while b<T do
  begin
   m:=a+1;
   fr:=freq[a]+freq[m];
   freq[b]:=fr;
   m:=b-1;
   while fr<freq[m] do dec(m);
   inc(m);
   for l:=b downto m+1 do
   begin
    freq[l]:=freq[l-1];
    son[l] :=son[l-1];
   end;
   freq[m]:=fr;
   son[m]:=a;
   inc(a,2);
   inc(b);
  end;
  for a:=0 to T-1 do
  begin
   m:=son[a];
   if m>=T then prnt[m]:=a
   else
   begin
    prnt[m]:=a;
    prnt[m+1]:=a;
   end;
  end;
 end;
 procedure Update(cc: Integer);
 var a,b,l,kk: Integer;
 begin
  if freq[R]=MAX_FREQ then Reconst;
  cc:=prnt[cc+T];
  repeat
   inc(freq[cc]);
   kk:=freq[cc];
   l:=cc+1;
   if Cardinal(kk)>freq[l] then
   begin
    while Cardinal(kk)>freq[l+1] do inc(l);
    freq[cc]:=freq[l];
    freq[l]:=kk;
    a:=son[cc];
    prnt[a]:=l;
    if a<T then prnt[a+1]:=l;
    b:=son[l];
    son[l]:=a;
    prnt[b]:=cc;
    if b<T then prnt[b+1]:=cc;
    son[cc]:=b;
    cc:=l;
   end;
   cc:=prnt[cc];
  until cc=0;
 end;
 function DecodeChar: Integer;
 var cc,b: Integer;
 begin
  cc:=son[R];
  while cc<T do
  begin
   b:=GetBit;
   if b<0 then begin Result:=-1; exit; end;
   cc:=son[cc+b];
  end;
  cc:=cc-T;
  Update(cc);
  Result:=cc;
 end;
 function DecodePosition: Integer;
 var a,b,cc,l: Integer;
 begin
  a:=GetByte;
  if a<0 then begin Result:=-1; exit; end;
  cc:=dcode[a]shl 6;
  l:=dlen[a]-2;
  while l>0 do
  begin
   b:=GetBit;
   if b<0 then begin Result:=-1; exit; end;
   a:=(a shl 1)+b;
   dec(l);
  end;
  Result:=cc OR(a AND $3F);
 end;
 procedure Put(b: Byte);
 begin
  if outlen>=Length(Result) then SetLength(Result,outlen+65536);
  Result[outlen]:=b;
  inc(outlen);
  text[rr]:=b;
  rr:=(rr+1)AND(N-1);
 end;
begin
 Result:=nil;
 //The position tables
 k:=0;
 for i:=0 to 63 do
 begin
  case i of
   0      : j:=32;
   1..3   : j:=16;
   4..11  : j:=8;
   12..23 : j:=4;
   24..47 : j:=2;
  else      j:=1;
  end;
  for c:=1 to j do
  begin
   dcode[k]:=i;
   case i of
    0      : dlen[k]:=3;
    1..3   : dlen[k]:=4;
    4..11  : dlen[k]:=5;
    12..23 : dlen[k]:=6;
    24..47 : dlen[k]:=7;
   else      dlen[k]:=8;
   end;
   inc(k);
  end;
 end;
 StartHuff;
 for i:=0 to N-F-1 do text[i]:=$20;
 rr:=N-F;
 inpos:=start;
 while True do
 begin
  c:=DecodeChar;
  if c<0 then break;
  if c<256 then Put(c)
  else
  begin
   pos:=DecodePosition;
   if pos<0 then break;
   i:=(rr-pos-1)AND(N-1);
   j:=c-255+THRESHOLD;
   for k:=0 to j-1 do Put(text[(i+k)AND(N-1)]);
  end;
 end;
 SetLength(Result,outlen);
end;

{-------------------------------------------------------------------------------
Make the raw image from the tracks read (FCtTracks), with each sector's data
in its 'data'. If the disc is regular (sectors all the same size, numbered
from the same first number) each sector goes where it would be on a raw
image, with any missing ones left blank. Otherwise they are put one after the
other, track by track, in sector number order.
-------------------------------------------------------------------------------}
procedure TDiscImage.CtAssemble;
var
 t,s,k,n   : Integer;
 maxcyl    : Integer=0;
 nheads     : Integer=1;
 base      : Integer=255;
 spt       : Integer=0;
 ssize   : Cardinal=0;
 regular   : Boolean=True;
 counts    : array of Integer=nil;
 sizes     : array of Cardinal=nil;
 ofs       : Int64=0;
 total     : Int64=0;
 order     : array of Integer=nil;
 used      : array of Boolean=nil;
 vbase,vspt: array[0..256] of Integer;
 present   : array[0..255] of Boolean;
 procedure PutSector(var S: TCtSector;where: Int64);
 var x: Integer;
 begin
  S.ofs:=where;
  //A sector that is not in the file (not read, or not used, as Teledisk
  //leaves out) is left as a freshly formatted one: $F6
  for x:=0 to S.size-1 do
   if x<Length(S.data) then WriteByte(S.data[x],where+x) else WriteByte($F6,where+x);
  S.data:=nil; //Now in the raw image
 end;
begin
 //The most common sector size
 for t:=0 to Length(FCtTracks)-1 do
  for s:=0 to Length(FCtTracks[t].secs)-1 do
  begin
   k:=-1;
   for n:=0 to Length(sizes)-1 do
    if sizes[n]=FCtTracks[t].secs[s].size then k:=n;
   if k<0 then
   begin
    k:=Length(sizes);
    SetLength(sizes,k+1);
    SetLength(counts,k+1);
    sizes[k]:=FCtTracks[t].secs[s].size;
    counts[k]:=0;
   end;
   inc(counts[k]);
  end;
 k:=0;
 for n:=1 to Length(sizes)-1 do if counts[n]>counts[k] then k:=n;
 if Length(sizes)>0 then ssize:=sizes[k];
 //The geometry. Copy protected discs often have an odd track or sector
 //(other size, number out of range, a far cylinder): the layout follows the
 //tracks most of the disc has, and anything that does not fit stays aside
 //(kept in FCtTracks, and saved again to ImageDisk)
 for n:=0 to 256 do begin vbase[n]:=0; vspt[n]:=0; end;
 for t:=0 to Length(FCtTracks)-1 do
 begin
  if FCtTracks[t].head+1>nheads then nheads:=FCtTracks[t].head+1;
  //Lowest sector number and number of sectors of the usual size
  //(the sectors per track are those numbered one after the other from the
  //lowest: an extra sector, e.g. number 109 for protection, does not count)
  for n:=0 to 255 do present[n]:=False;
  k:=255;
  n:=0;
  for s:=0 to Length(FCtTracks[t].secs)-1 do
   if FCtTracks[t].secs[s].size=ssize then
   begin
    present[FCtTracks[t].secs[s].id AND$FF]:=True;
    if FCtTracks[t].secs[s].id<k then k:=FCtTracks[t].secs[s].id;
   end;
  if k<255 then
   while(k+n<=255)and(present[k+n])do inc(n);
  if n>0 then
  begin
   inc(vbase[k]);        //Votes for the first sector number
   inc(vspt[n AND$FF]);  //Votes for the sectors per track
  end;
 end;
 base:=0;
 spt :=0;
 for n:=1 to 255 do
 begin
  if vbase[n]>vbase[base] then base:=n;
  if vspt[n]>vspt[spt] then spt:=n;
 end;
 //Cylinders: those with sectors that fit
 n:=0;
 k:=0;
 for t:=0 to Length(FCtTracks)-1 do
  for s:=0 to Length(FCtTracks[t].secs)-1 do
  begin
   inc(k);
   if(FCtTracks[t].secs[s].size=ssize)
   and(FCtTracks[t].secs[s].id>=base)and(FCtTracks[t].secs[s].id<base+spt)then
   begin
    inc(n);
    if FCtTracks[t].cyl>maxcyl then maxcyl:=FCtTracks[t].cyl;
   end;
  end;
 //Empty or odd tracks at the end still count (unformatted, or protection),
 //so that the image keeps the size of the disc
 for t:=0 to Length(FCtTracks)-1 do
  if(FCtTracks[t].cyl>maxcyl)and(FCtTracks[t].cyl<=85)then
   maxcyl:=FCtTracks[t].cyl;
 //Most of the disc has to fit, otherwise one after the other
 if(n*2<k)or(spt=0)or(spt>64)or(nheads>2)or(ssize=0)then regular:=False;
 if regular then
 begin
  //Each sector at its place
  total:=Int64(maxcyl+1)*nheads*spt*ssize;
  SetDataLength(total);
  ofs:=0;  //(Int64 can not be a loop counter on 32 bit)
  while ofs<total do begin WriteByte($F6,ofs); inc(ofs); end;
  SetLength(used,(maxcyl+1)*nheads*spt);
  for t:=0 to Length(FCtTracks)-1 do
   for s:=0 to Length(FCtTracks[t].secs)-1 do
   begin
    n:=-1;
    if(FCtTracks[t].secs[s].size=ssize)and(FCtTracks[t].cyl<=maxcyl)
    and(FCtTracks[t].secs[s].id>=base)and(FCtTracks[t].secs[s].id<base+spt)then
     n:=(FCtTracks[t].cyl*nheads+FCtTracks[t].head)*spt
       +FCtTracks[t].secs[s].id-base;
    if n>=0 then if used[n] then n:=-1; //A second sector with the same number
    if n>=0 then                        //stays aside, as any that does not fit
    begin
     used[n]:=True;
     PutSector(FCtTracks[t].secs[s],Int64(n)*ssize);
    end
    else FCtTracks[t].secs[s].ofs:=-1;
   end;
  FCtTrackLen:=spt*ssize;
 end
 else
 begin
  //One after the other: tracks by cylinder and head, sectors by number
  total:=0;
  for t:=0 to Length(FCtTracks)-1 do
   for s:=0 to Length(FCtTracks[t].secs)-1 do
    inc(total,FCtTracks[t].secs[s].size);
  SetDataLength(total);
  SetLength(order,Length(FCtTracks));
  for t:=0 to Length(order)-1 do order[t]:=t;
  for t:=1 to Length(order)-1 do
  begin
   k:=order[t];
   n:=t-1;
   while(n>=0)and(FCtTracks[order[n]].cyl*2+FCtTracks[order[n]].head
                 >FCtTracks[k].cyl*2+FCtTracks[k].head)do
   begin
    order[n+1]:=order[n];
    dec(n);
   end;
   order[n+1]:=k;
  end;
  ofs:=0;
  for t:=0 to Length(order)-1 do
   for k:=0 to 255 do
    for s:=0 to Length(FCtTracks[order[t]].secs)-1 do
     if(FCtTracks[order[t]].secs[s].id=k)
     and((FCtTracks[order[t]].secs[s].flags AND $80)=0)then
     begin
      PutSector(FCtTracks[order[t]].secs[s],ofs);
      inc(ofs,FCtTracks[order[t]].secs[s].size);
      FCtTracks[order[t]].secs[s].flags:=FCtTracks[order[t]].secs[s].flags OR $80;
     end;
  //Clear the 'placed' mark
  for t:=0 to Length(FCtTracks)-1 do
   for s:=0 to Length(FCtTracks[t].secs)-1 do
    FCtTracks[t].secs[s].flags:=FCtTracks[t].secs[s].flags AND $7F;
  FCtTrackLen:=0;
 end;
 FCtRawLen:=GetDataLength;
end;

{-------------------------------------------------------------------------------
Read an ImageDisk file
-------------------------------------------------------------------------------}
function TDiscImage.CtDecodeIMD: Boolean;
var
 src   : TDIByteArray=nil;
 p     : Integer=0;
 i,j   : Integer;
 n     : Integer=0;
 hd    : Byte=0;
 scode : Byte=0;
 typ   : Byte=0;
 smap,cmap,hmap: TDIByteArray;
 szs   : array of Cardinal=nil;
 T     : TCtTrack;
begin
 Result:=False;
 SetLength(src,GetDataLength);
 for i:=0 to Length(src)-1 do src[i]:=ReadByte(i);
 //The header and comment, up to $1A
 p:=0;
 while(p<Length(src))and(src[p]<>$1A)do inc(p);
 if p>=Length(src) then exit;
 FCtComment:='';
 for i:=0 to p-1 do FCtComment:=FCtComment+Chr(src[i]);
 inc(p);
 FCtTracks:=nil;
 while p+5<=Length(src) do
 begin
  T.cyl :=src[p+1];
  hd    :=src[p+2];
  T.head:=hd AND $3F;
  T.mode:=src[p];
  n     :=src[p+3];
  scode :=src[p+4];
  inc(p,5);
  if p+n>Length(src) then exit;
  smap:=Copy(src,p,n); inc(p,n);
  cmap:=nil; hmap:=nil; szs:=nil;
  if(hd AND $80)<>0 then begin cmap:=Copy(src,p,n); inc(p,n); end;
  if(hd AND $40)<>0 then begin hmap:=Copy(src,p,n); inc(p,n); end;
  SetLength(szs,n);
  for i:=0 to n-1 do
   if scode=$FF then
   begin
    if p+1>=Length(src) then exit;
    szs[i]:=src[p]+src[p+1]*$100;
    inc(p,2);
   end
   else
    if scode<=6 then szs[i]:=128 shl scode else exit;
  T.secs:=nil;
  SetLength(T.secs,n);
  for i:=0 to n-1 do
  begin
   T.secs[i].id  :=smap[i];
   if cmap<>nil then T.secs[i].cyl :=cmap[i] else T.secs[i].cyl :=T.cyl;
   if hmap<>nil then T.secs[i].head:=hmap[i] else T.secs[i].head:=T.head;
   T.secs[i].size:=szs[i];
   T.secs[i].ofs :=0;
   T.secs[i].data:=nil;
   if p>=Length(src) then exit;
   typ:=src[p];
   inc(p);
   T.secs[i].flags:=0;
   if typ in[3,4,7,8] then T.secs[i].flags:=T.secs[i].flags OR 1; //Deleted
   if typ in[5,6,7,8] then T.secs[i].flags:=T.secs[i].flags OR 2; //Error
   case typ of
    0: T.secs[i].flags:=T.secs[i].flags OR 4; //Not read
    1,3,5,7:
    begin
     if p+Integer(szs[i])>Length(src) then exit;
     T.secs[i].data:=Copy(src,p,szs[i]);
     inc(p,szs[i]);
    end;
    2,4,6,8:
    begin
     if p>=Length(src) then exit;
     SetLength(T.secs[i].data,szs[i]);
     for j:=0 to szs[i]-1 do T.secs[i].data[j]:=src[p];
     inc(p);
    end;
   else exit;
   end;
  end;
  SetLength(FCtTracks,Length(FCtTracks)+1);
  FCtTracks[Length(FCtTracks)-1]:=T;
 end;
 if Length(FCtTracks)=0 then exit;
 FCtKind:=1;
 CtAssemble;
 Result:=True;
end;

{-------------------------------------------------------------------------------
Read a Teledisk file
-------------------------------------------------------------------------------}
function TDiscImage.CtDecodeTD0: Boolean;
var
 src   : TDIByteArray=nil;
 body  : TDIByteArray=nil;
 p     : Integer=0;
 i,j,k : Integer;
 n     : Integer=0;
 rate  : Byte=0;
 fm    : Boolean=False;
 syn   : Byte=0;
 dlen  : Integer=0;
 enc   : Byte=0;
 cnt   : Integer=0;
 ptype : Integer=0;
 plen  : Integer=0;
 pat   : TDIByteArray=nil;
 q     : Integer=0;
 S     : TCtSector;
 T     : TCtTrack;
 bad   : Boolean=False;
begin
 Result:=False;
 SetLength(src,GetDataLength);
 for i:=0 to Length(src)-1 do src[i]:=ReadByte(i);
 if Length(src)<12 then exit;
 //Header, with its CRC
 if TeleCRC(src,0,10)<>src[10]+src[11]*$100 then exit;
 //Advanced (LZHUF) compression of everything after the header
 if src[0]=Ord('t') then body:=TeleLZHUF(src,12)
                    else body:=Copy(src,12,Length(src)-12);
 rate:=src[5];
 p:=0;
 //Comment
 FCtComment:='';
 if(src[7]AND $80)<>0 then
 begin
  if p+10>Length(body) then exit;
  n:=body[p+2]+body[p+3]*$100;
  inc(p,10);
  for i:=0 to n-1 do
   if p+i<Length(body) then
    if body[p+i]=0 then FCtComment:=FCtComment+LineEnding
    else FCtComment:=FCtComment+Chr(body[p+i]);
  inc(p,n);
 end;
 FCtTracks:=nil;
 while p+4<=Length(body) do
 begin
  n:=body[p];
  if n=$FF then break; //End of the image
  T.cyl :=body[p+1];
  T.head:=body[p+2]AND $7F;
  fm:=((rate AND $80)<>0)or((body[p+2]AND $80)<>0);
  //As an ImageDisk mode
  case rate AND $7F of
   1: if fm then T.mode:=1 else T.mode:=4; //300 kbps
   2: if fm then T.mode:=0 else T.mode:=3; //500 kbps
  else if fm then T.mode:=2 else T.mode:=5; //250 kbps
  end;
  inc(p,4);
  T.secs:=nil;
  SetLength(T.secs,n);
  for i:=0 to n-1 do
  begin
   if p+6>Length(body) then begin bad:=True; break; end;
   S.cyl  :=body[p];
   S.head :=body[p+1];
   S.id   :=body[p+2];
   S.size :=128 shl(body[p+3]AND 7);
   syn    :=body[p+4];
   S.flags:=0;
   S.ofs  :=0;
   S.data :=nil;
   if(syn AND $02)<>0 then S.flags:=S.flags OR 2; //Data error
   if(syn AND $04)<>0 then S.flags:=S.flags OR 1; //Deleted data
   inc(p,6);
   if(syn AND $30)<>0 then S.flags:=S.flags OR 4 //No data
   else
   begin
    if p+3>Length(body) then begin bad:=True; break; end;
    dlen:=body[p]+body[p+1]*$100;
    enc :=body[p+2];
    inc(p,3);
    SetLength(S.data,S.size);
    for k:=0 to S.size-1 do S.data[k]:=0;
    case enc of
     0: //Raw
      for k:=0 to dlen-2 do
       if(k<Integer(S.size))and(p+k<Length(body))then S.data[k]:=body[p+k];
     1: //A two byte pattern, repeated
      if p+3<Length(body) then
      begin
       cnt:=body[p]+body[p+1]*$100;
       for k:=0 to cnt-1 do
        if k*2+1<Integer(S.size) then
        begin
         S.data[k*2]  :=body[p+2];
         S.data[k*2+1]:=body[p+3];
        end;
      end;
     2: //Blocks: literal, or a pattern repeated
     begin
      j:=p;
      k:=0;
      while(k<Integer(S.size))and(j+1<p+dlen-1)and(j+1<Length(body))do
      begin
       ptype:=body[j];
       plen :=body[j+1];
       inc(j,2);
       if ptype=0 then
       begin
        for cnt:=0 to plen-1 do
         if(k<Integer(S.size))and(j+cnt<Length(body))then
         begin
          S.data[k]:=body[j+cnt];
          inc(k);
         end;
        inc(j,plen);
       end
       else
       begin
        pat:=Copy(body,j,1 shl ptype);
        inc(j,1 shl ptype);
        for cnt:=1 to plen do
         for q:=0 to Length(pat)-1 do
          if k<Integer(S.size) then
          begin
           S.data[k]:=pat[q];
           inc(k);
          end;
       end;
      end;
     end;
    else begin bad:=True; break; end; //Unknown encoding
    end;
    inc(p,dlen-1);
   end;
   T.secs[i]:=S;
  end;
  //A file that ends early (or is damaged): keep what could be read
  if bad then
  begin
   SetLength(T.secs,i);
   if i>0 then
   begin
    SetLength(FCtTracks,Length(FCtTracks)+1);
    FCtTracks[Length(FCtTracks)-1]:=T;
   end;
   FCtDamaged:=True;
   break;
  end;
  SetLength(FCtTracks,Length(FCtTracks)+1);
  FCtTracks[Length(FCtTracks)-1]:=T;
 end;
 //The file has to end with the end marker
 if(p>=Length(body))or(body[p]<>$FF)then FCtDamaged:=True;
 if Length(FCtTracks)=0 then exit;
 FCtKind:=2;
 CtAssemble;
 Result:=True;
end;

{-------------------------------------------------------------------------------
Read an FDCOPY CFI file: tracks, each a length and run length blocks
-------------------------------------------------------------------------------}
function TDiscImage.CtDecodeCFI: Boolean;
var
 src : TDIByteArray=nil;
 raw : TDIByteArray=nil;
 p   : Integer=0;
 q   : Integer=0;
 tl  : Integer=0;
 bl  : Integer=0;
 i   : Integer=0;
 n   : Int64=0;
 first: Boolean=True;
 procedure Out(b: Byte);
 begin
  if n>=Length(raw) then SetLength(raw,n+262144);
  raw[n]:=b;
  inc(n);
 end;
begin
 Result:=False;
 SetLength(src,GetDataLength);
 for i:=0 to Length(src)-1 do src[i]:=ReadByte(i);
 p:=0;
 while p<Length(src) do
 begin
  if p+2>Length(src) then exit;
  tl:=src[p]+src[p+1]*$100;
  inc(p,2);
  if(tl<3)or(p+tl>Length(src))then exit;
  q:=p;
  while q<p+tl do
  begin
   if q+2>p+tl then exit;
   bl:=src[q]+src[q+1]*$100;
   inc(q,2);
   if(bl AND $8000)<>0 then
   begin
    if q>=p+tl then exit;
    for i:=1 to bl AND $7FFF do Out(src[q]);
    inc(q);
   end
   else
   begin
    if(bl=0)or(q+bl>p+tl)then exit;
    for i:=0 to bl-1 do Out(src[q+i]);
    inc(q,bl);
   end;
  end;
  if first then FCtTrackLen:=n;
  first:=False;
  p:=q;
 end;
 if n=0 then exit;
 SetDataLength(n);
 for i:=0 to n-1 do WriteByte(raw[i],i);
 FCtKind:=3;
 FCtRawLen:=n;
 Result:=True;
end;

{-------------------------------------------------------------------------------
Tracks and sectors for a raw image with no container details: from the DOS
boot sector (a floppy, with its BIOS Parameter Block)
-------------------------------------------------------------------------------}
function TDiscImage.CtGeometry(var tracks: TCtTrackList;var tracklen: Cardinal): Boolean;
var
 bps,spt,nheads: Cardinal;
 total,cyls   : Cardinal;
 c,h,s        : Cardinal;
 mode         : Byte=5;
 i            : Integer;
const
 //Usual PC floppy sizes: size, sectors per track, sides
 STD: array[0..8,0..2] of Cardinal=((163840,8,1),(184320,9,1),(327680,8,2),
       (368640,9,2),(655360,8,2),(737280,9,2),(1228800,15,2),(1474560,18,2),
       (2949120,36,2));
begin
 Result:=False;
 tracks:=nil;
 tracklen:=0;
 if GetDataLength<512 then exit;
 bps  :=ReadByte(11)+ReadByte(12)*$100;
 spt  :=ReadByte(24)+ReadByte(25)*$100;
 nheads:=ReadByte(26)+ReadByte(27)*$100;
 total:=ReadByte(19)+ReadByte(20)*$100;
 if total=0 then total:=ReadByte(32)+ReadByte(33)shl 8+ReadByte(34)shl 16+ReadByte(35)shl 24;
 //No (good) BPB, as on discs that boot their own system: go by the size
 //(only when nothing else was recognised: other systems have other layouts)
 if(FFormat=diInvalidImg)and(FCtKind=0)then
 if((bps<>128)and(bps<>256)and(bps<>512)and(bps<>1024))or(spt=0)or(spt>63)
 or(nheads=0)or(nheads>2)or(total*bps<>GetDataLength)then
  for i:=0 to High(STD) do
   if GetDataLength=STD[i,0] then
   begin
    bps   :=512;
    spt   :=STD[i,1];
    nheads:=STD[i,2];
    total :=STD[i,0]div 512;
   end;
 //Only floppy disc sized: 128 to 1024 bytes a sector, up to 63 a track
 if((bps<>128)and(bps<>256)and(bps<>512)and(bps<>1024))or(spt=0)or(spt>63)or(nheads=0)or(nheads>2)then exit;
 if total*bps<>GetDataLength then exit;
 if total mod(spt*nheads)<>0 then exit;
 cyls:=total div(spt*nheads);
 if cyls>90 then exit;
 if spt>=15 then mode:=3; //High density: 500 kbps MFM, else 250 kbps MFM
 SetLength(tracks,cyls*nheads);
 for c:=0 to cyls-1 do
  for h:=0 to nheads-1 do
  begin
   tracks[c*nheads+h].cyl :=c;
   tracks[c*nheads+h].head:=h;
   tracks[c*nheads+h].mode:=mode;
   SetLength(tracks[c*nheads+h].secs,spt);
   for s:=0 to spt-1 do
   begin
    tracks[c*nheads+h].secs[s].id   :=s+1;
    tracks[c*nheads+h].secs[s].cyl  :=c;
    tracks[c*nheads+h].secs[s].head :=h;
    tracks[c*nheads+h].secs[s].size :=bps;
    tracks[c*nheads+h].secs[s].flags:=0;
    tracks[c*nheads+h].secs[s].ofs  :=(Int64(c*nheads+h)*spt+s)*bps;
    tracks[c*nheads+h].secs[s].data :=nil;
   end;
  end;
 tracklen:=spt*bps;
 Result:=True;
end;

{-------------------------------------------------------------------------------
Can the image be saved as an ImageDisk file?
-------------------------------------------------------------------------------}
function TDiscImage.CanSaveIMD: Boolean;
var
 tracks: TCtTrackList=nil;
 tl    : Cardinal=0;
begin
 Result:=((FCtKind in[1,2])and(GetDataLength=FCtRawLen))
       or CtGeometry(tracks,tl);
end;

{-------------------------------------------------------------------------------
Can the image be saved as a CFI file? (a DOS disc, with tracks all alike)
-------------------------------------------------------------------------------}
function TDiscImage.CanSaveCFI: Boolean;
var
 tracks: TCtTrackList=nil;
 tl    : Cardinal=0;
begin
 Result:=CtGeometry(tracks,tl)
       or((FCtTrackLen>0)and(GetDataLength=FCtRawLen)and(FCtRawLen mod FCtTrackLen=0));
end;

{-------------------------------------------------------------------------------
Extension to save as, for an image that came from a container (or '')
-------------------------------------------------------------------------------}
function TDiscImage.ContainerExt: String;
begin
 case FCtKind of
  1,2: Result:='imd'; //A Teledisk image is saved as ImageDisk
  3  : Result:='cfi';
 else  Result:='';
 end;
end;

{-------------------------------------------------------------------------------
Write the image as an ImageDisk file
-------------------------------------------------------------------------------}
function TDiscImage.CtEncodeIMD: TDIByteArray;
var
 tracks: TCtTrackList=nil;
 tl    : Cardinal=0;
 n     : Integer=0;
 t,s,k : Integer;
 hd    : Byte=0;
 scode : Byte=0;
 same  : Boolean;
 sec   : TDIByteArray=nil;
 txt   : String='';
 typ   : Byte=0;
 procedure Put(b: Byte);
 begin
  if n>=Length(Result) then SetLength(Result,n+65536);
  Result[n]:=b;
  inc(n);
 end;
begin
 Result:=nil;
 if(FCtKind in[1,2])and(GetDataLength=FCtRawLen)then tracks:=FCtTracks
 else if not CtGeometry(tracks,tl) then exit;
 //Header
 if(FCtKind=1)and(Copy(FCtComment,1,4)='IMD ')then txt:=FCtComment
 else
 begin
  txt:='IMD 1.18: '+FormatDateTime('dd"/"mm"/"yyyy hh":"nn":"ss',Now)+#13#10
      +'Disc Image Manager';
  if FCtComment<>'' then txt:=txt+#13#10+FCtComment;
  txt:=txt+#13#10;
 end;
 for k:=1 to Length(txt) do Put(Ord(txt[k]));
 Put($1A);
 for t:=0 to Length(tracks)-1 do
 begin
  //Sector sizes: one size code, or a table
  scode:=$FF;
  if Length(tracks[t].secs)>0 then
   for k:=0 to 6 do
    if Cardinal(128 shl k)=tracks[t].secs[0].size then scode:=k;
  for s:=1 to Length(tracks[t].secs)-1 do
   if tracks[t].secs[s].size<>tracks[t].secs[0].size then scode:=$FF;
  hd:=tracks[t].head;
  for s:=0 to Length(tracks[t].secs)-1 do
  begin
   if tracks[t].secs[s].cyl <>tracks[t].cyl  then hd:=hd OR $80;
   if tracks[t].secs[s].head<>tracks[t].head then hd:=hd OR $40;
  end;
  Put(tracks[t].mode);
  Put(tracks[t].cyl);
  Put(hd);
  Put(Length(tracks[t].secs));
  Put(scode);
  for s:=0 to Length(tracks[t].secs)-1 do Put(tracks[t].secs[s].id);
  if(hd AND $80)<>0 then for s:=0 to Length(tracks[t].secs)-1 do Put(tracks[t].secs[s].cyl);
  if(hd AND $40)<>0 then for s:=0 to Length(tracks[t].secs)-1 do Put(tracks[t].secs[s].head);
  if scode=$FF then
   for s:=0 to Length(tracks[t].secs)-1 do
   begin
    Put(tracks[t].secs[s].size AND $FF);
    Put(tracks[t].secs[s].size shr 8);
   end;
  //The sectors
  for s:=0 to Length(tracks[t].secs)-1 do
  begin
   if tracks[t].secs[s].ofs>=0 then
   begin
    SetLength(sec,tracks[t].secs[s].size);
    for k:=0 to Length(sec)-1 do sec[k]:=ReadByte(tracks[t].secs[s].ofs+k);
   end
   else sec:=Copy(tracks[t].secs[s].data);
   if Length(sec)<>Integer(tracks[t].secs[s].size) then SetLength(sec,tracks[t].secs[s].size);
   same:=True;
   for k:=1 to Length(sec)-1 do if sec[k]<>sec[0] then same:=False;
   //A sector that could not be read stays so, if it is still blank
   if((tracks[t].secs[s].flags AND 4)<>0)and same
   and((Length(sec)=0)or(sec[0]=0)or(sec[0]=$F6))then
    Put(0)
   else
   begin
    typ:=1;
    if(tracks[t].secs[s].flags AND 1)<>0 then inc(typ,2); //Deleted
    if(tracks[t].secs[s].flags AND 2)<>0 then inc(typ,4); //Error
    if same and(Length(sec)>0)then
    begin
     Put(typ+1); //Compressed: all one byte
     Put(sec[0]);
    end
    else
    begin
     Put(typ);
     for k:=0 to Length(sec)-1 do Put(sec[k]);
    end;
   end;
  end;
 end;
 SetLength(Result,n);
end;

{-------------------------------------------------------------------------------
Write the image as an FDCOPY CFI file
-------------------------------------------------------------------------------}
function TDiscImage.CtEncodeCFI: TDIByteArray;
var
 tracks: TCtTrackList=nil;
 tl    : Cardinal=0;
 n     : Integer=0;
 start : Int64=0;
 p     : Int64=0;
 e     : Int64=0;
 run   : Int64=0;
 lit   : Int64=0;
 lenpos: Integer=0;
 k     : Integer;
 procedure Put(b: Byte);
 begin
  if n>=Length(Result) then SetLength(Result,n+65536);
  Result[n]:=b;
  inc(n);
 end;
 procedure Literal(from,count: Int64);
 var x: Int64; y: Integer;
 begin
  while count>0 do
  begin
   x:=count;
   if x>$2400 then x:=$2400; //As FDCOPY does
   Put(x AND $FF);
   Put(x shr 8);
   for y:=0 to x-1 do Put(ReadByte(from+y));
   inc(from,x);
   dec(count,x);
  end;
 end;
begin
 Result:=nil;
 if not CtGeometry(tracks,tl) then
  if(FCtTrackLen>0)and(GetDataLength=FCtRawLen)then tl:=FCtTrackLen else exit;
 start:=0;
 while start<GetDataLength do
 begin
  e:=start+tl;
  if e>GetDataLength then e:=GetDataLength;
  lenpos:=n;
  Put(0); Put(0); //Track length, filled in below
  p:=start;
  lit:=start;
  while p<e do
  begin
   //How many of this byte?
   run:=1;
   while(p+run<e)and(ReadByte(p+run)=ReadByte(p))and(run<$7FFF)do inc(run);
   if run>=5 then //A run of 5 or more is compressed, as FDCOPY does
   begin
    Literal(lit,p-lit);
    Put(run AND $FF);
    Put((run shr 8)OR $80);
    Put(ReadByte(p));
    inc(p,run);
    lit:=p;
   end
   else inc(p,run);
  end;
  Literal(lit,e-lit);
  Result[lenpos]  :=(n-lenpos-2)AND $FF;
  Result[lenpos+1]:=(n-lenpos-2)shr 8;
  start:=e;
 end;
 SetLength(Result,n);
end;
