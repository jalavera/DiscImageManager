unit XZ;

{
XZ compression (the .xz format of XZ Utils, with LZMA2), to read and write the
sound of tapes as .wav.xz and .flac.xz. Written for Disc Image Manager from the
.xz and LZMA specifications; nothing else is needed on any system.

 XZDecompress: a whole .xz file (one or more streams; LZMA2 only, which is what
               xz itself writes; CRC32, CRC64 and SHA-256 checks, the first two
               are verified)
 XZCompress  : as much as this encoder gets out of it (a hash chain match finder
               and LZMA's way of choosing between matches, with the whole file as
               its dictionary; matches up to 16 MB back), with a CRC64 check as xz does

Copyright (c) the Disc Image Manager contributors. GPL v3, as the rest of DIM.
}

{$mode objfpc}{$H+}

interface

uses SysUtils;

function IsXZ(const b: TBytes): Boolean;
function XZDecompress(const inp: TBytes;var outp: TBytes;var err: String): Boolean;
function XZCompress(const inp: TBytes;var outp: TBytes): Boolean;

implementation

const
 XZMagic: array[0..5] of Byte=($FD,$37,$7A,$58,$5A,$00);

 //LZMA
 kNumStates       = 12;
 kNumPosStatesMax = 16;
 kNumLenToPosStates = 4;
 kNumAlignBits    = 4;
 kStartPosModelIndex = 4;
 kEndPosModelIndex = 14;
 kNumFullDistances = 128;
 kMatchMinLen     = 2;
 kMatchMaxLen     = 273;
 kNumMoveBits     = 5;
 kBitModelTotal   = 2048;
 kTopValue        = 1 shl 24;

{-------------------------------------------------------------------------------
 Checks
-------------------------------------------------------------------------------}
var
 CRC32Tab: array[0..255] of Cardinal;
 CRC64Tab: array[0..255] of QWord;
 TabsMade: Boolean=False;

procedure MakeTabs;
var i,j: Integer; c: Cardinal; q: QWord;
begin
 if TabsMade then exit;
 for i:=0 to 255 do
 begin
  c:=i;
  q:=i;
  for j:=0 to 7 do
  begin
   if(c and 1)<>0 then c:=(c shr 1)xor $EDB88320 else c:=c shr 1;
   if(q and 1)<>0 then q:=(q shr 1)xor QWord($C96C5795D7870F42) else q:=q shr 1;
  end;
  CRC32Tab[i]:=c;
  CRC64Tab[i]:=q;
 end;
 TabsMade:=True;
end;

function CRC32Of(const b: TBytes;from,len: SizeInt): Cardinal;
var i: SizeInt;
begin
 MakeTabs;
 Result:=$FFFFFFFF;
 for i:=from to from+len-1 do Result:=CRC32Tab[(Result xor b[i])and $FF]xor(Result shr 8);
 Result:=not Result;
end;

function CRC64Of(const b: TBytes;from,len: SizeInt): QWord;
var i: SizeInt;
begin
 MakeTabs;
 Result:=QWord($FFFFFFFFFFFFFFFF);
 for i:=from to from+len-1 do Result:=CRC64Tab[(Result xor b[i])and $FF]xor(Result shr 8);
 Result:=not Result;
end;

function IsXZ(const b: TBytes): Boolean;
var i: Integer;
begin
 Result:=Length(b)>=32;
 if Result then for i:=0 to 5 do if b[i]<>XZMagic[i] then exit(False);
end;

{-------------------------------------------------------------------------------
 A growing byte buffer
-------------------------------------------------------------------------------}
type
 TBuf = record
  B: TBytes;
  N: SizeInt;
 end;

procedure BufPut(var O: TBuf;v: Byte); inline;
begin
 if O.N>=Length(O.B) then SetLength(O.B,Length(O.B)*2+65536);
 O.B[O.N]:=v;
 inc(O.N);
end;

procedure BufPutLE32(var O: TBuf;v: Cardinal);
var i: Integer;
begin
 for i:=0 to 3 do BufPut(O,(v shr(i*8))and $FF);
end;

procedure BufPutVarInt(var O: TBuf;v: QWord);
begin
 while v>=$80 do
 begin
  BufPut(O,(v and $7F)or $80);
  v:=v shr 7;
 end;
 BufPut(O,v);
end;

{-------------------------------------------------------------------------------
 The LZMA model (the same for the encoder and the decoder)
-------------------------------------------------------------------------------}
type
 TProb = Word;
 TLenModel = record
  Choice,Choice2: TProb;
  Low : array[0..kNumPosStatesMax-1,0..7] of TProb;
  Mid : array[0..kNumPosStatesMax-1,0..7] of TProb;
  High: array[0..255] of TProb;
 end;
 TLZMAModel = record
  lc,lp,pb: Integer;
  State: Integer;
  Rep: array[0..3] of Cardinal;
  IsMatch   : array[0..kNumStates-1,0..kNumPosStatesMax-1] of TProb;
  IsRep,IsRepG0,IsRepG1,IsRepG2: array[0..kNumStates-1] of TProb;
  IsRep0Long: array[0..kNumStates-1,0..kNumPosStatesMax-1] of TProb;
  PosSlot   : array[0..kNumLenToPosStates-1,0..63] of TProb;
  PosSpecial: array[0..kNumFullDistances-kEndPosModelIndex-1] of TProb;
  Align     : array[0..15] of TProb;
  LenM,RepLenM: TLenModel;
  Literal   : array of TProb;
 end;

procedure ResetLen(var L: TLenModel);
var i,j: Integer;
begin
 L.Choice:=1024; L.Choice2:=1024;
 for i:=0 to kNumPosStatesMax-1 do
  for j:=0 to 7 do begin L.Low[i,j]:=1024; L.Mid[i,j]:=1024; end;
 for i:=0 to 255 do L.High[i]:=1024;
end;

procedure ResetModel(var M: TLZMAModel);
var i,j: Integer;
begin
 M.State:=0;
 for i:=0 to 3 do M.Rep[i]:=0;
 for i:=0 to kNumStates-1 do
 begin
  for j:=0 to kNumPosStatesMax-1 do begin M.IsMatch[i,j]:=1024; M.IsRep0Long[i,j]:=1024; end;
  M.IsRep[i]:=1024; M.IsRepG0[i]:=1024; M.IsRepG1[i]:=1024; M.IsRepG2[i]:=1024;
 end;
 for i:=0 to kNumLenToPosStates-1 do for j:=0 to 63 do M.PosSlot[i,j]:=1024;
 for i:=0 to High(M.PosSpecial) do M.PosSpecial[i]:=1024;
 for i:=0 to 15 do M.Align[i]:=1024;
 ResetLen(M.LenM);
 ResetLen(M.RepLenM);
 SetLength(M.Literal,$300 shl(M.lc+M.lp));
 for i:=0 to High(M.Literal) do M.Literal[i]:=1024;
end;

function NextStateLit(s: Integer): Integer; inline;
begin
 if s<4 then Result:=0 else if s<10 then Result:=s-3 else Result:=s-6;
end;

function GetPosSlot(dist: Cardinal): Integer;
var n: Integer;
begin
 if dist<4 then exit(dist);
 n:=BsrDWord(dist);
 Result:=n*2+Integer((dist shr(n-1))and 1);
end;

{===============================================================================
 Decoder
===============================================================================}
type
 TRangeDec = record
  Range,Code: Cardinal;
  P,E: SizeInt; //Position in the input, and where this chunk ends
  Bad: Boolean;
 end;

function RDByte(var R: TRangeDec;const b: TBytes): Byte; inline;
begin
 if R.P<R.E then begin Result:=b[R.P]; inc(R.P); end
 else begin Result:=0; R.Bad:=True; end;
end;

procedure RDInit(var R: TRangeDec;const b: TBytes);
var i: Integer;
begin
 R.Bad:=RDByte(R,b)<>0;
 R.Range:=$FFFFFFFF;
 R.Code:=0;
 for i:=1 to 4 do R.Code:=(R.Code shl 8)or RDByte(R,b);
end;

function RDBit(var R: TRangeDec;const b: TBytes;var prob: TProb): Integer; inline;
var bound: Cardinal;
begin
 bound:=(R.Range shr 11)*prob;
 if R.Code<bound then
 begin
  R.Range:=bound;
  inc(prob,(kBitModelTotal-prob)shr kNumMoveBits);
  Result:=0;
 end
 else
 begin
  dec(R.Range,bound);
  dec(R.Code,bound);
  dec(prob,prob shr kNumMoveBits);
  Result:=1;
 end;
 if R.Range<kTopValue then
 begin
  R.Range:=R.Range shl 8;
  R.Code:=(R.Code shl 8)or RDByte(R,b);
 end;
end;

function RDDirect(var R: TRangeDec;const b: TBytes;n: Integer): Cardinal;
var i: Integer;
begin
 Result:=0;
 for i:=1 to n do
 begin
  R.Range:=R.Range shr 1;
  if R.Code>=R.Range then
  begin
   dec(R.Code,R.Range);
   Result:=(Result shl 1)or 1;
  end
  else Result:=Result shl 1;
  if R.Range<kTopValue then
  begin
   R.Range:=R.Range shl 8;
   R.Code:=(R.Code shl 8)or RDByte(R,b);
  end;
 end;
end;

function RDTree(var R: TRangeDec;const b: TBytes;probs: PWord;bits: Integer): Cardinal;
var m,i: Cardinal;
begin
 m:=1;
 for i:=1 to bits do m:=(m shl 1)or Cardinal(RDBit(R,b,probs[m]));
 Result:=m-(1 shl bits);
end;

function RDRevTree(var R: TRangeDec;const b: TBytes;probs: PWord;bits: Integer): Cardinal;
var m,i,bit: Cardinal;
begin
 m:=1;
 Result:=0;
 for i:=0 to bits-1 do
 begin
  bit:=RDBit(R,b,probs[m]);
  m:=(m shl 1)or bit;
  Result:=Result or(bit shl i);
 end;
end;

function RDLen(var R: TRangeDec;const b: TBytes;var L: TLenModel;posState: Integer): Cardinal;
begin
 if RDBit(R,b,L.Choice)=0 then Result:=RDTree(R,b,@L.Low[posState,0],3)
 else if RDBit(R,b,L.Choice2)=0 then Result:=8+RDTree(R,b,@L.Mid[posState,0],3)
 else Result:=16+RDTree(R,b,@L.High[0],8);
end;

type
 TLZMA2Dec = record
  M: TLZMAModel;
  O: TBuf;          //All the output: the dictionary as well
  DictStart: SizeInt;
  PendLen: Cardinal; //A match not finished at the end of a chunk
 end;

//Decodes one LZMA chunk: 'unpacked' bytes from b[from..from+packedsz-1]
function LZMAChunk(var D: TLZMA2Dec;const b: TBytes;from,packedsz: SizeInt;
                   unpacked: SizeInt): Boolean;
var R: TRangeDec; stop,pos: SizeInt; posState,s,lenState,slot,bits: Integer;
    len,dist,base: Cardinal; prev,match: Byte; probs: PWord; sym,offs,mbit,bit: Cardinal;
 procedure Copy(n: Cardinal);
 var src: SizeInt;
 begin
  src:=D.O.N-SizeInt(D.M.Rep[0])-1;
  while(n>0)and(D.O.N<stop)do
  begin
   BufPut(D.O,D.O.B[src]);
   inc(src);
   dec(n);
  end;
  D.PendLen:=n;
 end;
begin
 Result:=False;
 R.P:=from; R.E:=from+packedsz;
 RDInit(R,b);
 if R.Bad then exit;
 stop:=D.O.N+unpacked;
 //A match left over from the chunk before
 if D.PendLen>0 then Copy(D.PendLen);
 with D.M do
 while D.O.N<stop do
 begin
  pos:=D.O.N;
  posState:=pos and((1 shl pb)-1);
  s:=State;
  if RDBit(R,b,IsMatch[s,posState])=0 then
  begin
   //A literal
   if pos>D.DictStart then prev:=D.O.B[pos-1] else prev:=0;
   probs:=@Literal[$300*(((pos and((1 shl lp)-1))shl lc)+(prev shr(8-lc)))];
   sym:=1;
   if s>=7 then
   begin
    if pos-SizeInt(Rep[0])-1<D.DictStart then exit;
    match:=D.O.B[pos-SizeInt(Rep[0])-1];
    offs:=$100;
    repeat
     mbit:=(match shl 1)and offs;
     match:=(match shl 1)and $FF;
     bit:=RDBit(R,b,probs[offs+mbit+sym]);
     sym:=(sym shl 1)or bit;
     if bit<>0 then offs:=offs and mbit else offs:=offs and not mbit;
    until sym>=$100;
   end
   else
    repeat sym:=(sym shl 1)or Cardinal(RDBit(R,b,probs[sym])); until sym>=$100;
   BufPut(D.O,sym and $FF);
   State:=NextStateLit(s);
  end
  else
  begin
   if RDBit(R,b,IsRep[s])<>0 then
   begin
    if pos=D.DictStart then exit;
    if RDBit(R,b,IsRepG0[s])=0 then
    begin
     if RDBit(R,b,IsRep0Long[s,posState])=0 then
     begin
      //A short rep: one byte
      if s<7 then State:=9 else State:=11;
      if pos-SizeInt(Rep[0])-1<D.DictStart then exit;
      BufPut(D.O,D.O.B[pos-SizeInt(Rep[0])-1]);
      continue;
     end;
    end
    else
    begin
     if RDBit(R,b,IsRepG1[s])=0 then dist:=Rep[1]
     else
     begin
      if RDBit(R,b,IsRepG2[s])=0 then dist:=Rep[2]
      else begin dist:=Rep[3]; Rep[3]:=Rep[2]; end;
      Rep[2]:=Rep[1];
     end;
     Rep[1]:=Rep[0];
     Rep[0]:=dist;
    end;
    len:=RDLen(R,b,RepLenM,posState);
    if s<7 then State:=8 else State:=11;
   end
   else
   begin
    Rep[3]:=Rep[2]; Rep[2]:=Rep[1]; Rep[1]:=Rep[0];
    len:=RDLen(R,b,LenM,posState);
    if s<7 then State:=7 else State:=10;
    lenState:=len; if lenState>kNumLenToPosStates-1 then lenState:=kNumLenToPosStates-1;
    slot:=RDTree(R,b,@PosSlot[lenState,0],6);
    if slot<4 then dist:=slot
    else
    begin
     bits:=(slot shr 1)-1;
     base:=(2 or(slot and 1))shl bits;
     if slot<kEndPosModelIndex then
      dist:=base+RDRevTree(R,b,PWord(@PosSpecial[0])+(Integer(base)-slot-1),bits)
     else
     begin
      dist:=base+(RDDirect(R,b,bits-kNumAlignBits)shl kNumAlignBits);
      dist:=dist+RDRevTree(R,b,@Align[0],kNumAlignBits);
     end;
    end;
    if dist=$FFFFFFFF then exit; //An end marker: not allowed in LZMA2
    Rep[0]:=dist;
   end;
   len:=len+kMatchMinLen;
   if pos-SizeInt(Rep[0])-1<D.DictStart then exit;
   Copy(len);
  end;
  if R.Bad then exit;
 end;
 Result:=not R.Bad;
end;

//Decodes LZMA2 data from b[p..]; p is left after its end
function LZMA2Decode(var D: TLZMA2Dec;const b: TBytes;var p: SizeInt;
                     dictsize: Cardinal;var err: String): Boolean;
var c,props: Byte; unpacked,packedsz: SizeInt; first: Boolean;
begin
 Result:=False;
 first:=True;
 D.DictStart:=D.O.N;
 D.PendLen:=0;
 while True do
 begin
  if p>=Length(b) then begin err:='the LZMA2 data is cut short'; exit; end;
  c:=b[p]; inc(p);
  if c=0 then break;
  if c<$80 then
  begin
   //Uncompressed
   if(c>2)or(p+2>Length(b))then begin err:='bad LZMA2 data'; exit; end;
   if c=1 then D.DictStart:=D.O.N
   else if first then begin err:='bad LZMA2 data'; exit; end;
   unpacked:=(b[p]shl 8 or b[p+1])+1;
   inc(p,2);
   if p+unpacked>Length(b) then begin err:='the LZMA2 data is cut short'; exit; end;
   while unpacked>0 do begin BufPut(D.O,b[p]); inc(p); dec(unpacked); end;
   D.PendLen:=0;
  end
  else
  begin
   if p+4>Length(b) then begin err:='the LZMA2 data is cut short'; exit; end;
   unpacked:=((c and $1F)shl 16 or b[p]shl 8 or b[p+1])+1;
   packedsz:=(b[p+2]shl 8 or b[p+3])+1;
   inc(p,4);
   if(c shr 5)and 3=3 then D.DictStart:=D.O.N
   else if first then begin err:='bad LZMA2 data'; exit; end;
   if(c shr 5)and 3>=2 then
   begin
    if p>=Length(b) then begin err:='the LZMA2 data is cut short'; exit; end;
    props:=b[p]; inc(p);
    if props>=9*5*5 then begin err:='bad LZMA2 data'; exit; end;
    D.M.lc:=props mod 9; props:=props div 9;
    D.M.lp:=props mod 5; D.M.pb:=props div 5;
    if D.M.lc+D.M.lp>4 then begin err:='bad LZMA2 data'; exit; end;
   end
   else if first then begin err:='bad LZMA2 data'; exit; end;
   if(c shr 5)and 3>=1 then
   begin
    ResetModel(D.M);
    D.PendLen:=0;
   end;
   if p+packedsz>Length(b) then begin err:='the LZMA2 data is cut short'; exit; end;
   if not LZMAChunk(D,b,p,packedsz,unpacked) then begin err:='the LZMA2 data is damaged'; exit; end;
   inc(p,packedsz);
  end;
  first:=False;
 end;
 Result:=True;
end;

function GetVarInt(const b: TBytes;var p: SizeInt;lim: SizeInt;var v: QWord): Boolean;
var sh: Integer;
begin
 v:=0; sh:=0;
 Result:=False;
 repeat
  if(p>=lim)or(sh>56)then exit;
  v:=v or(QWord(b[p]and $7F)shl sh);
  inc(sh,7);
  inc(p);
 until b[p-1]<$80;
 Result:=True;
end;

function RdLE32(const b: TBytes;p: SizeInt): Cardinal;
begin
 Result:=b[p]or(b[p+1]shl 8)or(b[p+2]shl 16)or(Cardinal(b[p+3])shl 24);
end;

function XZDecompress(const inp: TBytes;var outp: TBytes;var err: String): Boolean;
var D: TLZMA2Dec; p,hs,he,q,start: SizeInt; check,flags,nf,i,k: Integer; v,id,psize: QWord;
    dictsize: Cardinal; csize: Integer; ok: Boolean; c64: QWord;
begin
 Result:=False;
 err:='';
 outp:=nil;
 D.O.B:=nil; D.O.N:=0;
 SetLength(D.O.B,Length(inp)*4+65536);
 p:=0;
 while p<Length(inp) do
 begin
  //Stream padding between streams (zeros, in fours)
  if(p>0)and(inp[p]=0)then begin inc(p); continue; end;
  if(p+12>Length(inp))then begin err:='not an xz file'; exit; end;
  for i:=0 to 5 do if inp[p+i]<>XZMagic[i] then begin err:='not an xz file'; exit; end;
  if(inp[p+6]<>0)or(inp[p+7]>$0F)
  or(CRC32Of(inp,p+6,2)<>RdLE32(inp,p+8))then begin err:='bad xz stream header'; exit; end;
  check:=inp[p+7];
  case check of
   0: csize:=0; 1: csize:=4; 4: csize:=8; 10: csize:=32;
  else csize:=4 shl((check-1)div 3);
  end;
  inc(p,12);
  //Blocks, until the index
  while True do
  begin
   if p>=Length(inp) then begin err:='the xz file is cut short'; exit; end;
   if inp[p]=0 then break; //The index
   hs:=p;
   he:=p+(inp[p]+1)*4;
   if(he>Length(inp))or(CRC32Of(inp,hs,he-hs-4)<>RdLE32(inp,he-4))then
   begin err:='bad xz block header'; exit; end;
   flags:=inp[p+1];
   q:=p+2;
   if(flags and $3C)<>0 then begin err:='unsupported xz block'; exit; end;
   if(flags and $40)<>0 then if not GetVarInt(inp,q,he-4,v) then begin err:='bad xz block header'; exit; end;
   if(flags and $80)<>0 then if not GetVarInt(inp,q,he-4,v) then begin err:='bad xz block header'; exit; end;
   nf:=(flags and 3)+1;
   dictsize:=0;
   for k:=1 to nf do
   begin
    if not GetVarInt(inp,q,he-4,id) then begin err:='bad xz block header'; exit; end;
    if not GetVarInt(inp,q,he-4,psize) then begin err:='bad xz block header'; exit; end;
    if(id<>$21)or(nf<>1)or(psize<>1)then
    begin err:='this xz file uses filters other than LZMA2'; exit; end;
    if inp[q]>40 then begin err:='bad xz block header'; exit; end;
    dictsize:=(2 or(inp[q]and 1))shl(inp[q]div 2+11);
    inc(q,psize);
   end;
   p:=he;
   start:=D.O.N;
   if not LZMA2Decode(D,inp,p,dictsize,err) then exit;
   //Block padding
   while(p-hs)mod 4<>0 do
   begin
    if(p>=Length(inp))or(inp[p]<>0)then begin err:='bad xz block'; exit; end;
    inc(p);
   end;
   if p+csize>Length(inp) then begin err:='the xz file is cut short'; exit; end;
   ok:=True;
   if check=1 then ok:=CRC32Of(D.O.B,start,D.O.N-start)=RdLE32(inp,p);
   if check=4 then
   begin
    c64:=CRC64Of(D.O.B,start,D.O.N-start);
    ok:=(Cardinal(c64)=RdLE32(inp,p))and(Cardinal(c64 shr 32)=RdLE32(inp,p+4));
   end;
   if not ok then begin err:='the xz check does not match: the file is damaged'; exit; end;
   inc(p,csize);
  end;
  //The index and the footer: skipped over (their checks are verified)
  q:=p;
  inc(p);
  if not GetVarInt(inp,p,Length(inp),v) then begin err:='bad xz index'; exit; end;
  for i:=1 to v do
  begin
   if not GetVarInt(inp,p,Length(inp),id) then begin err:='bad xz index'; exit; end;
   if not GetVarInt(inp,p,Length(inp),id) then begin err:='bad xz index'; exit; end;
  end;
  while(p-q)mod 4<>0 do inc(p);
  if(p+4+12>Length(inp))or(CRC32Of(inp,q,p-q)<>RdLE32(inp,p))then begin err:='bad xz index'; exit; end;
  inc(p,4);
  if(inp[p+10]<>$59)or(inp[p+11]<>$5A)then begin err:='bad xz stream footer'; exit; end;
  inc(p,12);
 end;
 SetLength(D.O.B,D.O.N);
 outp:=D.O.B;
 Result:=True;
end;

{===============================================================================
 Encoder
===============================================================================}
type
 TRangeEnc = record
  Low: QWord;
  Range: Cardinal;
  Cache: Byte;
  CacheSize: Int64;
  O: TBuf;
 end;

procedure REInit(var R: TRangeEnc);
begin
 R.Low:=0;
 R.Range:=$FFFFFFFF;
 R.Cache:=0;
 R.CacheSize:=1;
 R.O.N:=0;
 if Length(R.O.B)<70000 then SetLength(R.O.B,70000);
end;

procedure REShiftLow(var R: TRangeEnc);
var t: Byte;
begin
 if(Cardinal(R.Low)<$FF000000)or((R.Low shr 32)<>0)then
 begin
  t:=R.Cache;
  repeat
   BufPut(R.O,Byte(t+Byte(R.Low shr 32)));
   t:=$FF;
   dec(R.CacheSize);
  until R.CacheSize=0;
  R.Cache:=Byte(Cardinal(R.Low)shr 24);
 end;
 inc(R.CacheSize);
 R.Low:=QWord(Cardinal(R.Low)and $00FFFFFF)shl 8;
end;

procedure REBit(var R: TRangeEnc;var prob: TProb;bit: Integer); inline;
var bound: Cardinal;
begin
 bound:=(R.Range shr 11)*prob;
 if bit=0 then
 begin
  R.Range:=bound;
  inc(prob,(kBitModelTotal-prob)shr kNumMoveBits);
 end
 else
 begin
  inc(R.Low,bound);
  dec(R.Range,bound);
  dec(prob,prob shr kNumMoveBits);
 end;
 while R.Range<kTopValue do
 begin
  R.Range:=R.Range shl 8;
  REShiftLow(R);
 end;
end;

procedure REDirect(var R: TRangeEnc;v: Cardinal;n: Integer);
var i: Integer;
begin
 for i:=n-1 downto 0 do
 begin
  R.Range:=R.Range shr 1;
  if((v shr i)and 1)<>0 then inc(R.Low,R.Range);
  while R.Range<kTopValue do
  begin
   R.Range:=R.Range shl 8;
   REShiftLow(R);
  end;
 end;
end;

procedure REFlush(var R: TRangeEnc);
var i: Integer;
begin
 for i:=1 to 5 do REShiftLow(R);
end;

//The bytes the chunk will take, as it is now (with the flush)
function RESize(const R: TRangeEnc): Int64; inline;
begin
 Result:=R.O.N+R.CacheSize+5;
end;

procedure RETree(var R: TRangeEnc;probs: PWord;bits: Integer;sym: Cardinal);
var m: Cardinal; i,bit: Integer;
begin
 m:=1;
 for i:=bits-1 downto 0 do
 begin
  bit:=(sym shr i)and 1;
  REBit(R,probs[m],bit);
  m:=(m shl 1)or Cardinal(bit);
 end;
end;

procedure RERevTree(var R: TRangeEnc;probs: PWord;bits: Integer;sym: Cardinal);
var m: Cardinal; i,bit: Integer;
begin
 m:=1;
 for i:=0 to bits-1 do
 begin
  bit:=sym and 1;
  REBit(R,probs[m],bit);
  m:=(m shl 1)or Cardinal(bit);
  sym:=sym shr 1;
 end;
end;

procedure RELen(var R: TRangeEnc;var L: TLenModel;len: Cardinal;posState: Integer);
begin
 if len<8 then
 begin
  REBit(R,L.Choice,0);
  RETree(R,@L.Low[posState,0],3,len);
 end
 else
 begin
  REBit(R,L.Choice,1);
  if len<16 then
  begin
   REBit(R,L.Choice2,0);
   RETree(R,@L.Mid[posState,0],3,len-8);
  end
  else
  begin
   REBit(R,L.Choice2,1);
   RETree(R,@L.High[0],8,len-16);
  end;
 end;
end;

type
 TLenPrices = array[0..kNumPosStatesMax-1,0..kMatchMaxLen-kMatchMinLen] of Cardinal;
 TOptNode = record
  Price: Cardinal;
  PosPrev,Kind,Len,Len2,State: Integer;
  //Kind: 0 literal, 1 match, 2 rep (Dist is the index), 3 short rep; and two
  //steps of three: 4 literal + rep 0 (Len2), 5 rep + literal + rep 0,
  //6 match + literal + rep 0
  Dist: Cardinal;
  Reps: array[0..3] of Cardinal;
 end;
 TOp = record
  Kind,Len: Integer; //Kind: 0 literal, 1 match, 2 rep (Dist is the index), 3 short rep
  Dist: Cardinal;
 end;
 TLZMAEnc = record
  M: TLZMAModel;
  //The matches found at a position
  NumPairs: Integer;
  PairLen : array[0..kMatchMaxLen] of Integer;
  PairDist: array[0..kMatchMaxLen] of Cardinal;
  NiceLen : Integer;
  //Prices
  LenP,RepLenP: TLenPrices;
  SlotP: array[0..kNumLenToPosStates-1,0..63] of Cardinal;
  DistP: array[0..kNumLenToPosStates-1,0..kNumFullDistances-1] of Cardinal;
  AlignP: array[0..15] of Cardinal;
  SincePrices: SizeInt;
  //The cheapest way through the next bytes
  Opt: array of TOptNode;
  Ops: array of TOp;
  NumOps: Integer;
  R: TRangeEnc;
  Data: TBytes;
  N: SizeInt;
  //Match finder: binary trees (as xz's bt4) over a window of the dictionary's
  //size; the matches of each position are kept for a while, as the choice of
  //what to code goes over the same positions again
  Head4,Head3,Head2: array of Cardinal;
  Son  : array of Cardinal;
  WinMask: SizeInt;
  Cut  : Integer;
  Done : SizeInt; //Positions up to here are in the trees
  CacheN   : array of Integer;
  CacheLen : array of Word;
  CacheDist: array of Cardinal;
 end;

const
 Hash4Bits = 20;
 Hash3Bits = 16;
 CacheSize = 8192; //Positions whose matches are kept (more than kNumOpts+273)
 CacheMax  = 32;   //Matches kept for each (the longest)

function HashOf(const E: TLZMAEnc;p: SizeInt;n,bits: Integer): Cardinal; inline;
var v: Cardinal; i: Integer;
begin
 v:=0;
 for i:=0 to n-1 do v:=(v shl 8)or E.Data[p+i];
 Result:=Cardinal((QWord(v)*2654435761)and $FFFFFFFF)shr(32-bits);
end;

//Puts position q in the trees, and keeps its matches
procedure InsertFind(var E: TLZMAEnc;q: SizeInt);
var lim,len,len0,len1,maxlen,cut,n: Integer; cur,cm,delta,c3,win: Cardinal;
    cyc,ptr0,ptr1,pair,slot: SizeInt; pb: SizeInt;
 procedure Add(l: Integer;d: Cardinal);
 var j: Integer;
 begin
  if n=CacheMax then
  begin
   //(only the longest are kept)
   for j:=0 to CacheMax-2 do
   begin
    E.CacheLen[slot+j]:=E.CacheLen[slot+j+1];
    E.CacheDist[slot+j]:=E.CacheDist[slot+j+1];
   end;
   dec(n);
  end;
  E.CacheLen[slot+n]:=l;
  E.CacheDist[slot+n]:=d;
  inc(n);
 end;
begin
 n:=0;
 slot:=(q mod CacheSize)*CacheMax;
 lim:=E.N-q;
 if lim>kMatchMaxLen then lim:=kMatchMaxLen;
 if lim>=4 then
 begin
  win:=E.WinMask+1;
  cur:=q+1; //(0 is no position)
  maxlen:=2;
  //The nearest with the same 2 bytes, and with the same 3
  c3:=E.Head2[E.Data[q]or(Cardinal(E.Data[q+1])shl 8)];
  E.Head2[E.Data[q]or(Cardinal(E.Data[q+1])shl 8)]:=cur;
  if(c3<>0)and(cur-c3<win)then
  begin
   pb:=q-SizeInt(cur-c3);
   len:=0;
   while(len<lim)and(E.Data[pb+len]=E.Data[q+len])do inc(len);
   if len>=2 then begin Add(len,cur-c3-1); maxlen:=len; end;
  end;
  c3:=E.Head3[HashOf(E,q,3,Hash3Bits)];
  E.Head3[HashOf(E,q,3,Hash3Bits)]:=cur;
  if(c3<>0)and(cur-c3<win)then
  begin
   pb:=q-SizeInt(cur-c3);
   len:=0;
   while(len<lim)and(E.Data[pb+len]=E.Data[q+len])do inc(len);
   if len>maxlen then begin Add(len,cur-c3-1); maxlen:=len; end;
  end;
  //The tree of those with the same 4 bytes
  cm:=E.Head4[HashOf(E,q,4,Hash4Bits)];
  E.Head4[HashOf(E,q,4,Hash4Bits)]:=cur;
  cyc:=q and E.WinMask;
  ptr0:=cyc*2+1;
  ptr1:=cyc*2;
  len0:=0; len1:=0;
  cut:=E.Cut;
  while True do
  begin
   delta:=cur-cm;
   if(cm=0)or(cut=0)or(delta>=win)then
   begin
    E.Son[ptr0]:=0; E.Son[ptr1]:=0;
    break;
   end;
   dec(cut);
   pair:=((cyc-SizeInt(delta))and E.WinMask)*2;
   pb:=q-SizeInt(delta);
   if len0<len1 then len:=len0 else len:=len1;
   while(len<lim)and(E.Data[pb+len]=E.Data[q+len])do inc(len);
   if len>maxlen then begin maxlen:=len; Add(len,delta-1); end;
   if len>=lim then
   begin
    E.Son[ptr1]:=E.Son[pair];
    E.Son[ptr0]:=E.Son[pair+1];
    break;
   end;
   if E.Data[pb+len]<E.Data[q+len] then
   begin
    E.Son[ptr1]:=cm;
    ptr1:=pair+1;
    cm:=E.Son[ptr1];
    len1:=len;
   end
   else
   begin
    E.Son[ptr0]:=cm;
    ptr0:=pair;
    cm:=E.Son[ptr0];
    len0:=len;
   end;
  end;
 end;
 E.CacheN[q mod CacheSize]:=n;
end;

//The length of the match at p with the data dist+1 bytes back
function MatchLen(const E: TLZMAEnc;p: SizeInt;dist: Cardinal;maxlen: Integer): Integer; inline;
var q: SizeInt;
begin
 Result:=0;
 q:=p-SizeInt(dist)-1;
 if q<0 then exit;
 while(Result<maxlen)and(E.Data[p+Result]=E.Data[q+Result])do inc(Result);
end;

//The matches at p: for each longer length found, the nearest distance (so the
//lengths go up)
procedure FindPairs(var E: TLZMAEnc;p: SizeInt);
var j,slot: Integer;
begin
 while E.Done<=p do
 begin
  InsertFind(E,E.Done);
  inc(E.Done);
 end;
 E.NumPairs:=E.CacheN[p mod CacheSize];
 slot:=(p mod CacheSize)*CacheMax;
 for j:=0 to E.NumPairs-1 do
 begin
  E.PairLen[j]:=E.CacheLen[slot+j];
  E.PairDist[j]:=E.CacheDist[slot+j];
 end;
end;

procedure EncLiteral(var E: TLZMAEnc;p: SizeInt);
var probs: PWord; sym,offs,match: Cardinal; prev: Byte; posState: Integer;
begin
 with E.M do
 begin
  posState:=p and((1 shl pb)-1);
  REBit(E.R,IsMatch[State,posState],0);
  if p>0 then prev:=E.Data[p-1] else prev:=0;
  probs:=@Literal[$300*(((p and((1 shl lp)-1))shl lc)+(prev shr(8-lc)))];
  sym:=E.Data[p]or $100;
  if State>=7 then
  begin
   match:=E.Data[p-SizeInt(Rep[0])-1];
   offs:=$100;
   repeat
    match:=match shl 1;
    REBit(E.R,probs[offs+(match and offs)+(sym shr 8)],(sym shr 7)and 1);
    sym:=sym shl 1;
    offs:=offs and not(match xor sym);
   until sym>=$10000;
  end
  else
   repeat
    REBit(E.R,probs[sym shr 8],(sym shr 7)and 1);
    sym:=sym shl 1;
   until sym>=$10000;
  State:=NextStateLit(State);
 end;
end;

procedure EncMatch(var E: TLZMAEnc;p: SizeInt;len: Integer;dist: Cardinal);
var posState,lenState,slot,bits: Integer; base: Cardinal;
begin
 with E.M do
 begin
  posState:=p and((1 shl pb)-1);
  REBit(E.R,IsMatch[State,posState],1);
  REBit(E.R,IsRep[State],0);
  RELen(E.R,LenM,len-kMatchMinLen,posState);
  lenState:=len-kMatchMinLen; if lenState>kNumLenToPosStates-1 then lenState:=kNumLenToPosStates-1;
  slot:=GetPosSlot(dist);
  RETree(E.R,@PosSlot[lenState,0],6,slot);
  if slot>=kStartPosModelIndex then
  begin
   bits:=(slot shr 1)-1;
   base:=(2 or(slot and 1))shl bits;
   if slot<kEndPosModelIndex then
    RERevTree(E.R,PWord(@PosSpecial[0])+(Integer(base)-slot-1),bits,dist-base)
   else
   begin
    REDirect(E.R,(dist-base)shr kNumAlignBits,bits-kNumAlignBits);
    RERevTree(E.R,@Align[0],kNumAlignBits,(dist-base)and 15);
   end;
  end;
  Rep[3]:=Rep[2]; Rep[2]:=Rep[1]; Rep[1]:=Rep[0]; Rep[0]:=dist;
  if State<7 then State:=7 else State:=10;
 end;
end;

procedure EncRep(var E: TLZMAEnc;p: SizeInt;len,idx: Integer);
var posState: Integer; d: Cardinal;
begin
 with E.M do
 begin
  posState:=p and((1 shl pb)-1);
  REBit(E.R,IsMatch[State,posState],1);
  REBit(E.R,IsRep[State],1);
  if idx=0 then
  begin
   REBit(E.R,IsRepG0[State],0);
   if len=1 then
   begin
    REBit(E.R,IsRep0Long[State,posState],0);
    if State<7 then State:=9 else State:=11;
    exit;
   end;
   REBit(E.R,IsRep0Long[State,posState],1);
  end
  else
  begin
   REBit(E.R,IsRepG0[State],1);
   d:=Rep[idx];
   if idx=1 then REBit(E.R,IsRepG1[State],0)
   else
   begin
    REBit(E.R,IsRepG1[State],1);
    REBit(E.R,IsRepG2[State],idx-2);
    if idx=3 then Rep[3]:=Rep[2];
    Rep[2]:=Rep[1];
   end;
   Rep[1]:=Rep[0];
   Rep[0]:=d;
  end;
  RELen(E.R,RepLenM,len-kMatchMinLen,posState);
  if State<7 then State:=8 else State:=11;
 end;
end;

{-------------------------------------------------------------------------------
 Prices (in 1/16 bit), to choose the cheapest way to code the next bytes
-------------------------------------------------------------------------------}
var
 ProbPrices: array[0..(kBitModelTotal shr 4)-1] of Cardinal;
 PricesMade: Boolean=False;

procedure MakePrices;
var i: Integer;
begin
 if PricesMade then exit;
 for i:=0 to High(ProbPrices) do
  ProbPrices[i]:=Round(-Ln((i*16+8)/kBitModelTotal)/Ln(2)*16);
 PricesMade:=True;
end;

function Pr0(prob: TProb): Cardinal; inline;
begin
 Result:=ProbPrices[prob shr 4];
end;

function Pr1(prob: TProb): Cardinal; inline;
begin
 Result:=ProbPrices[(kBitModelTotal-prob)shr 4];
end;

function PBit(prob: TProb;bit: Integer): Cardinal; inline;
begin
 if bit=0 then Result:=ProbPrices[prob shr 4]
 else Result:=ProbPrices[(kBitModelTotal-prob)shr 4];
end;

function TreePrice(probs: PWord;bits: Integer;sym: Cardinal): Cardinal;
var m: Cardinal; i,bit: Integer;
begin
 Result:=0;
 m:=1;
 for i:=bits-1 downto 0 do
 begin
  bit:=(sym shr i)and 1;
  inc(Result,PBit(probs[m],bit));
  m:=(m shl 1)or Cardinal(bit);
 end;
end;

function RevTreePrice(probs: PWord;bits: Integer;sym: Cardinal): Cardinal;
var m: Cardinal; i,bit: Integer;
begin
 Result:=0;
 m:=1;
 for i:=0 to bits-1 do
 begin
  bit:=sym and 1;
  inc(Result,PBit(probs[m],bit));
  m:=(m shl 1)or Cardinal(bit);
  sym:=sym shr 1;
 end;
end;

procedure LenPrices(const L: TLenModel;posStates: Integer;var T: TLenPrices);
var ps,i: Integer; a0,a1,b0,b1: Cardinal;
begin
 a0:=Pr0(L.Choice); a1:=Pr1(L.Choice);
 b0:=a1+Pr0(L.Choice2); b1:=a1+Pr1(L.Choice2);
 for ps:=0 to posStates-1 do
  for i:=0 to kMatchMaxLen-kMatchMinLen do
   if i<8 then T[ps,i]:=a0+TreePrice(@L.Low[ps,0],3,i)
   else if i<16 then T[ps,i]:=b0+TreePrice(@L.Mid[ps,0],3,i-8)
   else T[ps,i]:=b1+TreePrice(@L.High[0],8,i-16);
end;

procedure RefreshPrices(var E: TLZMAEnc);
var ls,slot,bits,i: Integer; base: Cardinal;
begin
 with E.M do
 begin
  LenPrices(LenM,1 shl pb,E.LenP);
  LenPrices(RepLenM,1 shl pb,E.RepLenP);
  for ls:=0 to kNumLenToPosStates-1 do
  begin
   for slot:=0 to 63 do
   begin
    E.SlotP[ls,slot]:=TreePrice(@PosSlot[ls,0],6,slot);
    if slot>=kEndPosModelIndex then
     inc(E.SlotP[ls,slot],(((slot shr 1)-1)-kNumAlignBits)shl 4);
   end;
   for i:=0 to kNumFullDistances-1 do
   begin
    slot:=GetPosSlot(i);
    E.DistP[ls,i]:=E.SlotP[ls,slot];
    if slot>=kStartPosModelIndex then
    begin
     bits:=(slot shr 1)-1;
     base:=(2 or(slot and 1))shl bits;
     inc(E.DistP[ls,i],RevTreePrice(PWord(@PosSpecial[0])+(Integer(base)-slot-1),bits,i-base));
    end;
   end;
  end;
  for i:=0 to 15 do E.AlignP[i]:=RevTreePrice(@Align[0],kNumAlignBits,i);
 end;
 E.SincePrices:=0;
end;

function LitPrice(var E: TLZMAEnc;p: SizeInt;state: Integer;rep0: Cardinal): Cardinal;
var probs: PWord; sym,offs,match: Cardinal; prev: Byte;
begin
 Result:=0;
 with E.M do
 begin
  if p>0 then prev:=E.Data[p-1] else prev:=0;
  probs:=@Literal[$300*(((p and((1 shl lp)-1))shl lc)+(prev shr(8-lc)))];
  sym:=E.Data[p]or $100;
  if(state>=7)and(p-SizeInt(rep0)-1>=0)then
  begin
   match:=E.Data[p-SizeInt(rep0)-1];
   offs:=$100;
   repeat
    match:=match shl 1;
    inc(Result,PBit(probs[offs+(match and offs)+(sym shr 8)],(sym shr 7)and 1));
    sym:=sym shl 1;
    offs:=offs and not(match xor sym);
   until sym>=$10000;
  end
  else
   repeat
    inc(Result,PBit(probs[sym shr 8],(sym shr 7)and 1));
    sym:=sym shl 1;
   until sym>=$10000;
 end;
end;

function DistPrice(var E: TLZMAEnc;len: Integer;dist: Cardinal): Cardinal; inline;
var ls: Integer;
begin
 ls:=len-kMatchMinLen; if ls>kNumLenToPosStates-1 then ls:=kNumLenToPosStates-1;
 if dist<kNumFullDistances then Result:=E.DistP[ls,dist]
 else Result:=E.SlotP[ls,GetPosSlot(dist)]+E.AlignP[dist and 15];
end;

//The price of a rep (not a short one), without its length
function RepPrice(var E: TLZMAEnc;idx,state,posState: Integer): Cardinal; inline;
begin
 with E.M do
  if idx=0 then Result:=Pr0(IsRepG0[state])+Pr1(IsRep0Long[state,posState])
  else
  begin
   Result:=Pr1(IsRepG0[state]);
   if idx=1 then inc(Result,Pr0(IsRepG1[state]))
   else inc(Result,Pr1(IsRepG1[state])+PBit(IsRepG2[state],idx-2));
  end;
end;

{-------------------------------------------------------------------------------
 The choice of what to code: the cheapest way through the next bytes (up to
 4096 of them), as LZMA's own encoder does at its best
-------------------------------------------------------------------------------}
const
 kNumOpts  = 4096;
 kInfinity = $3FFFFFFF;

function StateAfter(s,kind: Integer): Integer; inline;
begin
 case kind of
  0: Result:=NextStateLit(s);                          //Literal
  1: if s<7 then Result:=7 else Result:=10;            //Match
  2: if s<7 then Result:=8 else Result:=11;            //Rep
 else if s<7 then Result:=9 else Result:=11;           //Short rep
 end;
end;

//The steps to code from p0 (in E.Ops, E.NumOps)
procedure Optimum(var E: TLZMAEnc;p0: SizeInt);
var cur,lenEnd,i,l,len,maxlen,posState,s,k,newLen,numAvail,startLen: Integer;
    price,curPrice,matchBase,repBase,litp: Cardinal; pos: SizeInt; d: Cardinal;
    repLen: array[0..3] of Integer; reps: array[0..3] of Cardinal;
 procedure Relax(at,kind,olen: Integer;odist: Cardinal;pr: Cardinal;olen2: Integer=0); inline;
 begin
  //(the nodes up to it, reached now)
  while lenEnd<at do
  begin
   inc(lenEnd);
   E.Opt[lenEnd].Price:=kInfinity;
  end;
  if pr<E.Opt[at].Price then
  begin
   E.Opt[at].Price:=pr;
   E.Opt[at].PosPrev:=cur;
   E.Opt[at].Kind:=kind;
   E.Opt[at].Len:=olen;
   E.Opt[at].Len2:=olen2;
   E.Opt[at].Dist:=odist;
  end;
 end;
 //Two steps more after a match or rep that ends at 'at': a literal and a rep 0
 procedure LitRep0(at: SizeInt;st: Integer;r0: Cardinal;pr: Cardinal;lim: Integer;
                   kind,olen: Integer;odist: Cardinal);
 var l2,s2,ps: Integer;
 begin
  if(lim<3)or(at-SizeInt(r0)-1<0)then exit;
  l2:=MatchLen(E,at+1,r0,lim-1);
  if l2<2 then exit;
  ps:=at and((1 shl E.M.pb)-1);
  inc(pr,Pr0(E.M.IsMatch[st,ps])+LitPrice(E,at,st,r0));
  s2:=NextStateLit(st);
  ps:=(at+1)and((1 shl E.M.pb)-1);
  inc(pr,Pr1(E.M.IsMatch[s2,ps])+Pr1(E.M.IsRep[s2])+RepPrice(E,0,s2,ps)
         +E.RepLenP[ps,l2-kMatchMinLen]);
  Relax(Integer(at-p0)+1+l2,kind,olen,odist,pr,l2);
 end;
 procedure Push(kind,olen: Integer;odist: Cardinal);
 begin
  E.Ops[E.NumOps].Kind:=kind; E.Ops[E.NumOps].Len:=olen; E.Ops[E.NumOps].Dist:=odist;
  inc(E.NumOps);
 end;
 procedure Single(kind,olen: Integer;odist: Cardinal);
 begin
  E.NumOps:=1;
  E.Ops[0].Kind:=kind; E.Ops[0].Len:=olen; E.Ops[0].Dist:=odist;
 end;
 //The rep lengths at a position, for the reps given
 procedure RepLens(at: SizeInt;const r: array of Cardinal;lim: Integer);
 var j: Integer;
 begin
  for j:=0 to 3 do
   if at-SizeInt(r[j])-1>=0 then repLen[j]:=MatchLen(E,at,r[j],lim) else repLen[j]:=0;
 end;
 //The state and reps of a node, from the one before it and the step to it
 procedure NodeState(at: Integer);
 var pr,j,st: Integer; r: array[0..3] of Cardinal; dd: Cardinal;
 begin
  pr:=E.Opt[at].PosPrev;
  for j:=0 to 3 do r[j]:=E.Opt[pr].Reps[j];
  st:=E.Opt[pr].State;
  case E.Opt[at].Kind of
   1,6: begin //Match
         r[3]:=r[2]; r[2]:=r[1]; r[1]:=r[0]; r[0]:=E.Opt[at].Dist;
        end;
   2,5: begin //Rep (Dist is its index)
         dd:=r[E.Opt[at].Dist];
         for j:=E.Opt[at].Dist downto 1 do r[j]:=r[j-1];
         r[0]:=dd;
        end;
  end;
  case E.Opt[at].Kind of
   4  : st:=StateAfter(StateAfter(st,0),2);
   5  : st:=StateAfter(StateAfter(StateAfter(st,2),0),2);
   6  : st:=StateAfter(StateAfter(StateAfter(st,1),0),2);
  else st:=StateAfter(st,E.Opt[at].Kind);
  end;
  E.Opt[at].State:=st;
  for j:=0 to 3 do E.Opt[at].Reps[j]:=r[j];
 end;
begin
 maxlen:=E.N-p0;
 if maxlen>kMatchMaxLen then maxlen:=kMatchMaxLen;
 s:=E.M.State;
 posState:=p0 and((1 shl E.M.pb)-1);
 for i:=0 to 3 do reps[i]:=E.M.Rep[i];
 RepLens(p0,reps,maxlen);
 FindPairs(E,p0);
 //A long one: taken at once
 k:=0;
 for i:=1 to 3 do if repLen[i]>repLen[k] then k:=i;
 if repLen[k]>=E.NiceLen then begin Single(2,repLen[k],k); exit; end;
 if(E.NumPairs>0)and(E.PairLen[E.NumPairs-1]>=E.NiceLen)then
 begin
  Single(1,E.PairLen[E.NumPairs-1],E.PairDist[E.NumPairs-1]);
  exit;
 end;
 if(maxlen<2)or((E.NumPairs=0)and(repLen[k]<2)
   and((p0-SizeInt(reps[0])-1<0)or(E.Data[p0]<>E.Data[p0-SizeInt(reps[0])-1])))then
 begin
  Single(0,1,0); //A literal: nothing else to choose
  exit;
 end;
 //Position 0: as the encoder is now
 cur:=0;
 E.Opt[0].Price:=0;
 E.Opt[0].State:=s;
 for i:=0 to 3 do E.Opt[0].Reps[i]:=reps[i];
 lenEnd:=0;
 //Literal, short rep (and a literal, then rep 0)
 litp:=Pr0(E.M.IsMatch[s,posState])+LitPrice(E,p0,s,reps[0]);
 Relax(1,0,1,0,litp);
 if(p0-SizeInt(reps[0])-1>=0)and(E.Data[p0]<>E.Data[p0-SizeInt(reps[0])-1])and(maxlen>=3)then
 begin
  k:=MatchLen(E,p0+1,reps[0],maxlen-1);
  if k>=2 then
  begin
   i:=NextStateLit(s);
   l:=(p0+1)and((1 shl E.M.pb)-1);
   Relax(1+k,4,1,0,litp+Pr1(E.M.IsMatch[i,l])+Pr1(E.M.IsRep[i])
                   +RepPrice(E,0,i,l)+E.RepLenP[l,k-kMatchMinLen],k);
  end;
 end;
 if(p0-SizeInt(reps[0])-1>=0)and(E.Data[p0]=E.Data[p0-SizeInt(reps[0])-1])then
  Relax(1,3,1,0,Pr1(E.M.IsMatch[s,posState])+Pr1(E.M.IsRep[s])
                +Pr0(E.M.IsRepG0[s])+Pr0(E.M.IsRep0Long[s,posState]));
 //Reps
 repBase:=Pr1(E.M.IsMatch[s,posState])+Pr1(E.M.IsRep[s]);
 for i:=0 to 3 do
  if repLen[i]>=2 then
  begin
   price:=repBase+RepPrice(E,i,s,posState);
   for l:=2 to repLen[i] do Relax(l,2,l,i,price+E.RepLenP[posState,l-kMatchMinLen]);
   LitRep0(p0+repLen[i],StateAfter(s,2),reps[i],price+E.RepLenP[posState,repLen[i]-kMatchMinLen],
           maxlen-repLen[i],5,repLen[i],i);
  end;
 //Matches
 matchBase:=Pr1(E.M.IsMatch[s,posState])+Pr0(E.M.IsRep[s]);
 l:=2;
 for k:=0 to E.NumPairs-1 do
 begin
  d:=E.PairDist[k];
  while l<=E.PairLen[k] do
  begin
   Relax(l,1,l,d,matchBase+E.LenP[posState,l-kMatchMinLen]+DistPrice(E,l,d));
   inc(l);
  end;
  LitRep0(p0+E.PairLen[k],StateAfter(s,1),d,
          matchBase+E.LenP[posState,E.PairLen[k]-kMatchMinLen]+DistPrice(E,E.PairLen[k],d),
          maxlen-E.PairLen[k],6,E.PairLen[k],d);
 end;
 //Onwards, through the positions reached
 cur:=1;
 while cur<lenEnd do
 begin
  NodeState(cur);
  pos:=p0+cur;
  s:=E.Opt[cur].State;
  for i:=0 to 3 do reps[i]:=E.Opt[cur].Reps[i];
  posState:=pos and((1 shl E.M.pb)-1);
  curPrice:=E.Opt[cur].Price;
  FindPairs(E,pos);
  if E.NumPairs>0 then newLen:=E.PairLen[E.NumPairs-1] else newLen:=0;
  //A long match from here: stop here, it begins the next lot
  if newLen>=E.NiceLen then break;
  numAvail:=E.N-pos;
  if numAvail>kNumOpts-1-cur then numAvail:=kNumOpts-1-cur;
  if numAvail>kMatchMaxLen then numAvail:=kMatchMaxLen;
  if numAvail<1 then break;
  //Literal and short rep (and a literal, then rep 0)
  litp:=curPrice+Pr0(E.M.IsMatch[s,posState])+LitPrice(E,pos,s,reps[0]);
  Relax(cur+1,0,1,0,litp);
  if(pos-SizeInt(reps[0])-1>=0)and(E.Data[pos]<>E.Data[pos-SizeInt(reps[0])-1])
  and(numAvail>=3)then
  begin
   k:=MatchLen(E,pos+1,reps[0],numAvail-1);
   if k>=2 then
   begin
    i:=NextStateLit(s);
    l:=(pos+1)and((1 shl E.M.pb)-1);
    Relax(cur+1+k,4,1,0,litp+Pr1(E.M.IsMatch[i,l])+Pr1(E.M.IsRep[i])
                        +RepPrice(E,0,i,l)+E.RepLenP[l,k-kMatchMinLen],k);
   end;
  end;
  if(pos-SizeInt(reps[0])-1>=0)and(E.Data[pos]=E.Data[pos-SizeInt(reps[0])-1])then
   Relax(cur+1,3,1,0,curPrice+Pr1(E.M.IsMatch[s,posState])+Pr1(E.M.IsRep[s])
                     +Pr0(E.M.IsRepG0[s])+Pr0(E.M.IsRep0Long[s,posState]));
  if numAvail>=2 then
  begin
   //Reps
   RepLens(pos,reps,numAvail);
   repBase:=curPrice+Pr1(E.M.IsMatch[s,posState])+Pr1(E.M.IsRep[s]);
   startLen:=2;
   for i:=0 to 3 do
    if repLen[i]>=2 then
    begin
     price:=repBase+RepPrice(E,i,s,posState);
     for l:=2 to repLen[i] do Relax(cur+l,2,l,i,price+E.RepLenP[posState,l-kMatchMinLen]);
     LitRep0(pos+repLen[i],StateAfter(s,2),reps[i],price+E.RepLenP[posState,repLen[i]-kMatchMinLen],
             numAvail-repLen[i],5,repLen[i],i);
     if i=0 then startLen:=repLen[0]+1;
    end;
   //Matches (none shorter than the rep 0, which is cheaper)
   if newLen>numAvail then
   begin
    newLen:=numAvail;
    k:=0;
    while(k<E.NumPairs)and(E.PairLen[k]<newLen)do inc(k);
    if k<E.NumPairs then begin E.PairLen[k]:=newLen; E.NumPairs:=k+1; end;
   end;
   if newLen>=startLen then
   begin
    matchBase:=curPrice+Pr1(E.M.IsMatch[s,posState])+Pr0(E.M.IsRep[s]);
    l:=startLen;
    for k:=0 to E.NumPairs-1 do
    begin
     d:=E.PairDist[k];
     while l<=E.PairLen[k] do
     begin
      Relax(cur+l,1,l,d,matchBase+E.LenP[posState,l-kMatchMinLen]+DistPrice(E,l,d));
      inc(l);
     end;
     //(the longest with this distance, then a literal and rep 0)
     if E.PairLen[k]>=startLen then
      LitRep0(pos+E.PairLen[k],StateAfter(s,1),d,
              matchBase+E.LenP[posState,E.PairLen[k]-kMatchMinLen]+DistPrice(E,E.PairLen[k],d),
              numAvail-E.PairLen[k],6,E.PairLen[k],d);
    end;
   end;
  end;
  inc(cur);
 end;
 //Only nodes that were reached
 while(cur>1)and(E.Opt[cur].Price>=kInfinity)do dec(cur);
 //Back from where it got to
 E.NumOps:=0;
 len:=cur;
 while len>0 do
 begin
  k:=E.Opt[len].Kind;
  if k>=4 then
  begin
   //(the steps of three, backwards: rep 0, literal, and the first)
   Push(2,E.Opt[len].Len2,0);
   Push(0,1,0);
   if k=5 then Push(2,E.Opt[len].Len,E.Opt[len].Dist)
   else if k=6 then Push(1,E.Opt[len].Len,E.Opt[len].Dist);
  end
  else Push(k,E.Opt[len].Len,E.Opt[len].Dist);
  len:=E.Opt[len].PosPrev;
 end;
 //(in the order they go)
 for i:=0 to E.NumOps div 2-1 do
 begin
  E.Ops[kNumOpts*3+1]:=E.Ops[i];
  E.Ops[i]:=E.Ops[E.NumOps-1-i];
  E.Ops[E.NumOps-1-i]:=E.Ops[kNumOpts*3+1];
 end;
end;

function XZCompress(const inp: TBytes;var outp: TBytes): Boolean;
const
 ChunkMax  = 1 shl 21;     //Uncompressed bytes in an LZMA2 chunk
 PackedMax = 65536-64;     //And compressed (with room for one more symbol)
var E: TLZMAEnc; O: TBuf; p,cstart,blockstart,i,unpadded,idxstart: SizeInt;
    kind,len,dictbyte,first: Integer; dist,dictsize,win: Cardinal; c64: QWord;
    props: Byte; ctrl: Integer;
begin
 Result:=False;
 outp:=nil;
 MakeTabs;
 O.B:=nil; O.N:=0;
 SetLength(O.B,Length(inp)div 4+65536);
 //The dictionary: the whole file, up to 64 MB
 dictsize:=4096;
 dictbyte:=0;
 while(dictsize<Length(inp))and(dictbyte<30)do
 begin
  inc(dictbyte);
  dictsize:=(2 or(dictbyte and 1))shl(dictbyte div 2+11);
 end;
 //Stream header (with a CRC64 check)
 for i:=0 to 5 do BufPut(O,XZMagic[i]);
 BufPut(O,0); BufPut(O,4);
 BufPutLE32(O,CRC32Of(O.B,6,2));
 //Block header: no sizes, one filter (LZMA2, with the dictionary size)
 blockstart:=O.N;
 BufPut(O,2); BufPut(O,0); BufPut(O,$21); BufPut(O,1); BufPut(O,dictbyte);
 BufPut(O,0); BufPut(O,0); BufPut(O,0);
 BufPutLE32(O,CRC32Of(O.B,blockstart,8));
 //LZMA2 data
 E.Data:=inp;
 E.N:=Length(inp);
 E.M.lc:=3; E.M.lp:=0; E.M.pb:=2;
 props:=(E.M.pb*5+E.M.lp)*9+E.M.lc;
 ResetModel(E.M);
 SetLength(E.Head4,1 shl Hash4Bits);
 SetLength(E.Head3,1 shl Hash3Bits);
 for i:=0 to High(E.Head4) do E.Head4[i]:=0;
 for i:=0 to High(E.Head3) do E.Head3[i]:=0;
 SetLength(E.Head2,65536);
 for i:=0 to High(E.Head2) do E.Head2[i]:=0;
 win:=1;
 while(win<dictsize)and(win<(1 shl 24))do win:=win shl 1;
 E.WinMask:=win-1;
 SetLength(E.Son,win*2);
 SetLength(E.CacheN,CacheSize);
 SetLength(E.CacheLen,CacheSize*CacheMax);
 SetLength(E.CacheDist,CacheSize*CacheMax);
 E.Cut:=StrToIntDef(GetEnvironmentVariable('XZDEPTH'),128);
 E.NiceLen:=kMatchMaxLen;
 E.Done:=0;
 SetLength(E.Opt,kNumOpts+kMatchMaxLen+2);
 SetLength(E.Ops,kNumOpts*3+2);
 MakePrices;
 RefreshPrices(E);
 E.R.O.B:=nil;
 p:=0;
 first:=1;
 while p<E.N do
 begin
  REInit(E.R);
  cstart:=p;
  while(p<E.N)and(RESize(E.R)<PackedMax)and(p-cstart<ChunkMax)do
  begin
   //What to code next (several steps; any not coded here are worked out again)
   if E.SincePrices>=4096 then RefreshPrices(E);
   Optimum(E,p);
   for i:=0 to E.NumOps-1 do
   begin
    if(RESize(E.R)>=PackedMax)or(p-cstart>=ChunkMax)then break;
    kind:=E.Ops[i].Kind; len:=E.Ops[i].Len; dist:=E.Ops[i].Dist;
    if p-cstart+len>ChunkMax then
    begin
     //Only what fits in the chunk (one byte: a literal, or a short rep)
     len:=ChunkMax-(p-cstart);
     if len<2 then
     begin
      if(kind=3)or((kind=2)and(dist=0))then kind:=3 else kind:=0;
      len:=1;
     end;
    end;
    case kind of
     0: EncLiteral(E,p);
     1: EncMatch(E,p,len,dist);
     2: EncRep(E,p,len,dist);
     3: EncRep(E,p,1,0);
    end;
    inc(p,len);
    inc(E.SincePrices,len);
   end;
  end;
  REFlush(E.R);
  //Chunk header: the first resets the dictionary and sets the properties
  if first=1 then ctrl:=$E0 else ctrl:=$80;
  BufPut(O,ctrl or(((p-cstart-1)shr 16)and $1F));
  BufPut(O,((p-cstart-1)shr 8)and $FF);
  BufPut(O,(p-cstart-1)and $FF);
  BufPut(O,((E.R.O.N-1)shr 8)and $FF);
  BufPut(O,(E.R.O.N-1)and $FF);
  if first=1 then BufPut(O,props);
  for i:=0 to E.R.O.N-1 do BufPut(O,E.R.O.B[i]);
  first:=0;
 end;
 BufPut(O,0); //End of the LZMA2 data
 unpadded:=O.N-blockstart;
 while(O.N-blockstart)mod 4<>0 do BufPut(O,0);
 c64:=CRC64Of(inp,0,Length(inp));
 BufPutLE32(O,Cardinal(c64));
 BufPutLE32(O,Cardinal(c64 shr 32));
 inc(unpadded,8);
 //Index
 idxstart:=O.N;
 BufPut(O,0);
 BufPutVarInt(O,1);
 BufPutVarInt(O,unpadded);
 BufPutVarInt(O,Length(inp));
 while(O.N-idxstart)mod 4<>0 do BufPut(O,0);
 BufPutLE32(O,CRC32Of(O.B,idxstart,O.N-idxstart));
 //Stream footer
 i:=O.N;
 BufPutLE32(O,0); //(the CRC32, below)
 BufPutLE32(O,(O.N-4-idxstart)div 4-1);
 BufPut(O,0); BufPut(O,4);
 c64:=CRC32Of(O.B,i+4,6);
 O.B[i]:=c64 and $FF; O.B[i+1]:=(c64 shr 8)and $FF;
 O.B[i+2]:=(c64 shr 16)and $FF; O.B[i+3]:=(c64 shr 24)and $FF;
 BufPut(O,$59); BufPut(O,$5A);
 SetLength(O.B,O.N);
 outp:=O.B;
 Result:=True;
end;

end.
