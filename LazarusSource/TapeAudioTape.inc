{===============================================================================
 Tapes into sound
===============================================================================}
type
 TSpanOut = record
  S: TTapeSpans;
  N: Integer;
 end;

procedure SPAdd(var O: TSpanOut;lvl: TTapeLevel;len: Double);
begin
 if len<=0 then exit;
 //Joined to the last one if it is the same level
 if(O.N>0)and(O.S[O.N-1].Level=lvl)then
 begin
  O.S[O.N-1].Len:=O.S[O.N-1].Len+len;
  exit;
 end;
 if O.N>=Length(O.S) then SetLength(O.S,O.N*2+65536);
 O.S[O.N].Level:=lvl;
 O.S[O.N].Len:=len;
 inc(O.N);
end;

//Machine clock of a Commodore .tap
function CBMClock(platform: Byte;ntsc: Boolean): Double;
begin
 case platform of
  1: if ntsc then Result:=1022727 else Result:=1108405;
  2: if ntsc then Result:=894886  else Result:=886724;
 else if ntsc then Result:=1022730 else Result:=985248;
 end;
end;

{-------------------------------------------------------------------------------
A Commodore .tap: each value is a whole wave (version 2: a half wave). Long
values (over 20 ms) are gaps: silence.
-------------------------------------------------------------------------------}
function TapeSpansCBM(const tap: TAudioBytes;var clock: Double): TTapeSpans;
var
 O   : TSpanOut;
 p   : Integer;
 v   : Byte;
 c   : Cardinal;
 gap : Double;
 half: Boolean=True;
 function One: Cardinal;
 begin
  Result:=tap[p];
  inc(p);
  if Result<>0 then Result:=Result*8
  else
   if(v>=1)and(p+3<=Length(tap))then
   begin
    Result:=tap[p]+tap[p+1]shl 8+tap[p+2]shl 16;
    inc(p,3);
   end
   else Result:=256*8;
 end;
begin
 O.S:=nil; O.N:=0;
 Result:=nil;
 clock:=985248;
 if Length(tap)<$14 then exit;
 v:=tap[$0C];
 clock:=CBMClock(tap[$0D],tap[$0E]in[1,2]);
 gap:=clock*0.02;
 p:=$14;
 while p<Length(tap) do
 begin
  c:=One;
  if c>gap then SPAdd(O,tlSilent,c)
  else
   if v=2 then
   begin
    if half then SPAdd(O,tlHigh,c) else SPAdd(O,tlLow,c);
    half:=not half;
   end
   else
   begin
    SPAdd(O,tlHigh,c div 2);
    SPAdd(O,tlLow,c-c div 2);
   end;
 end;
 SetLength(O.S,O.N);
 Result:=O.S;
end;

{-------------------------------------------------------------------------------
A TZX/CDT (or a Spectrum .tap): every block that makes a sound. Times are
T-states at 3.5 MHz.
-------------------------------------------------------------------------------}
function TapeSpansTZX(const tzx: TAudioBytes;spectrumtap: Boolean): TTapeSpans;
const
 Pilot=2168; Sync1=667; Sync2=735; Bit0=855; Bit1=1710;
var
 O       : TSpanOut;
 lvl     : Boolean=False;
 p,len,k,x,n,size: Integer;
 id      : Byte;
 starts  : array of Integer;
 nb      : Integer;
 loopat  : Integer=-1;
 loopn   : Integer=0;
 b       : Integer;
 function R16(o: Integer): Cardinal; begin Result:=RdLE(tzx,o,2); end;
 function R24(o: Integer): Cardinal; begin Result:=RdLE(tzx,o,3); end;
 function R32(o: Integer): Cardinal; begin Result:=RdLE(tzx,o,4); end;
 procedure Pulse(d: Double);
 begin
  lvl:=not lvl;
  if lvl then SPAdd(O,tlHigh,d) else SPAdd(O,tlLow,d);
 end;
 procedure Hold(d: Double);
 begin
  if lvl then SPAdd(O,tlHigh,d) else SPAdd(O,tlLow,d);
 end;
 procedure Pause(ms: Cardinal);
 begin
  if ms=0 then exit;
  SPAdd(O,tlSilent,ms*3500.0);
  lvl:=False;
 end;
 procedure DataBits(from,count: Integer;lastbits: Integer;b0,b1: Cardinal);
 var q,z,nbits: Integer;
 begin
  for q:=0 to count-1 do
  begin
   nbits:=8;
   if(q=count-1)and(lastbits in[1..7])then nbits:=lastbits;
   for z:=7 downto 8-nbits do
    if from+q<Length(tzx) then
     if((tzx[from+q]shr z)AND 1)=1 then begin Pulse(b1); Pulse(b1); end
     else begin Pulse(b0); Pulse(b0); end;
  end;
 end;
 procedure Standard(pilotlen,pilotn,s1,s2,b0,b1: Cardinal;from,count,lastbits: Integer;
                    pausems: Cardinal);
 var q: Cardinal;
 begin
  for q:=1 to pilotn do Pulse(pilotlen);
  if s1>0 then Pulse(s1);
  if s2>0 then Pulse(s2);
  DataBits(from,count,lastbits,b0,b1);
  Pause(pausems);
 end;
 //Block 0x15: the level of each sample
 procedure Direct(tps: Cardinal;from,count,lastbits: Integer;pausems: Cardinal);
 var q,z,nbits: Integer; run: Double; cur,bit: Boolean;
 begin
  run:=0;
  cur:=lvl;
  for q:=0 to count-1 do
  begin
   nbits:=8;
   if(q=count-1)and(lastbits in[1..7])then nbits:=lastbits;
   for z:=7 downto 8-nbits do
   begin
    bit:=((tzx[from+q]shr z)AND 1)=1;
    if bit<>cur then
    begin
     lvl:=cur; Hold(run);
     run:=0;
     cur:=bit;
    end;
    run:=run+tps;
   end;
  end;
  lvl:=cur; Hold(run);
  Pause(pausems);
 end;
 //Block 0x18: CSW, pulses in samples (RLE, or RLE packed with zlib)
 procedure CSW(from,blen: Integer);
 var
  rate,comp: Cardinal;
  pausems  : Cardinal;
  raw      : TAudioBytes;
  q        : Integer;
  v        : Cardinal;
  scale    : Double;
  src      : TMemoryStream;
  ds       : TDecompressionStream;
  buf      : array[0..65535] of Byte;
  got      : Integer;
 begin
  pausems:=R16(from);
  rate:=R24(from+2);
  comp:=tzx[from+5];
  if rate=0 then exit;
  scale:=3500000.0/rate;
  raw:=nil;
  if comp=2 then
  begin
   src:=TMemoryStream.Create;
   try
    src.WriteBuffer(tzx[from+10],blen-10);
    src.Position:=0;
    ds:=TDecompressionStream.Create(src);
    try
     repeat
      got:=ds.Read(buf,SizeOf(buf));
      if got>0 then
      begin
       SetLength(raw,Length(raw)+got);
       Move(buf[0],raw[Length(raw)-got],got);
      end;
     until got<=0;
    finally
     ds.Free;
    end;
   except
    raw:=nil;
   end;
   src.Free;
  end
  else
  begin
   SetLength(raw,blen-10);
   if Length(raw)>0 then Move(tzx[from+10],raw[0],Length(raw));
  end;
  q:=0;
  while q<Length(raw) do
  begin
   v:=raw[q]; inc(q);
   if v=0 then
   begin
    v:=RdLE(raw,q,4);
    inc(q,4);
   end;
   Pulse(v*scale);
  end;
  Pause(pausems);
 end;
 //Block 0x19: generalised data
 procedure General(from: Integer);
 var
  pausems,totp,totd: Cardinal;
  npp,asp,npd,asd,nbs,q,z,sym,rep,bitpos: Integer;
  ptab,dtab,stream: Integer;
  procedure Symbol(tab,np,s: Integer);
  var e,f,w: Integer; d: Cardinal;
  begin
   e:=tab+s*(1+2*np);
   f:=tzx[e]AND 3;
   for w:=0 to np-1 do
   begin
    d:=R16(e+1+w*2);
    if d=0 then break;
    if w=0 then
     case f of
      0: lvl:=not lvl;
      2: lvl:=False;
      3: lvl:=True;
     end
    else lvl:=not lvl;
    Hold(d);
   end;
  end;
 begin
  pausems:=R16(from);
  totp:=R32(from+2); npp:=tzx[from+6]; asp:=tzx[from+7]; if asp=0 then asp:=256;
  totd:=R32(from+8); npd:=tzx[from+12]; asd:=tzx[from+13]; if asd=0 then asd:=256;
  q:=from+14;
  if totp>0 then
  begin
   ptab:=q;
   inc(q,asp*(1+2*npp));
   for sym:=0 to Integer(totp)-1 do
   begin
    rep:=R16(q+sym*3+1);
    for z:=1 to rep do Symbol(ptab,npp,tzx[q+sym*3]);
   end;
   inc(q,Integer(totp)*3);
  end;
  if totd>0 then
  begin
   dtab:=q;
   inc(q,asd*(1+2*npd));
   stream:=q;
   nbs:=0;
   while(1 shl nbs)<asd do inc(nbs);
   if nbs=0 then nbs:=1;
   bitpos:=0;
   for sym:=0 to Integer(totd)-1 do
   begin
    rep:=0;
    for z:=1 to nbs do
    begin
     rep:=rep shl 1;
     if stream+(bitpos shr 3)<Length(tzx) then
      rep:=rep OR((tzx[stream+(bitpos shr 3)]shr(7-(bitpos AND 7)))AND 1);
     inc(bitpos);
    end;
    if rep<asd then Symbol(dtab,npd,rep);
   end;
  end;
  Pause(pausems);
 end;
 //The length of a block
 function BlockLen(at: Integer): Integer;
 begin
  case tzx[at] of
   $10: Result:=5+R16(at+3);
   $11: Result:=19+R24(at+16);
   $12: Result:=5;
   $13: Result:=2+tzx[at+1]*2;
   $14: Result:=11+R24(at+8);
   $15: Result:=9+R24(at+6);
   $18,$19,$2A,$2B: Result:=5+R32(at+1);
   $20: Result:=3;
   $21,$30: Result:=2+tzx[at+1];
   $22,$25,$27: Result:=1;
   $23,$24: Result:=3;
   $26: Result:=3+R16(at+1)*2;
   $28,$32: Result:=3+R16(at+1);
   $31: Result:=3+tzx[at+2];
   $33: Result:=2+tzx[at+1]*3;
   $35: Result:=21+R32(at+17);
   $5A: Result:=10;
  else Result:=5+R32(at+1);
  end;
 end;
begin
 O.S:=nil; O.N:=0;
 size:=Length(tzx);
 if spectrumtap then
 begin
  p:=0;
  while p+2<=size do
  begin
   len:=R16(p);
   if len=0 then begin inc(p,2); continue; end;
   if(len>0)and(tzx[p+2]<128)then n:=8063 else n:=3223;
   Standard(Pilot,n,Sync1,Sync2,Bit0,Bit1,p+2,Min(len,size-p-2),8,1000);
   inc(p,2+len);
  end;
  SetLength(O.S,O.N);
  exit(O.S);
 end;
 //Where each block starts (for loops)
 starts:=nil;
 nb:=0;
 p:=10;
 while p<size do
 begin
  SetLength(starts,nb+1);
  starts[nb]:=p;
  inc(nb);
  len:=BlockLen(p);
  if len<=0 then break;
  inc(p,len);
 end;
 b:=0;
 while b<nb do
 begin
  p:=starts[b];
  id:=tzx[p];
  len:=Min(BlockLen(p),size-p);
  case id of
   $10: begin
         x:=R16(p+3);
         if(x>0)and(p+5<size)and(tzx[p+5]<128)then n:=8063 else n:=3223;
         Standard(Pilot,n,Sync1,Sync2,Bit0,Bit1,p+5,Min(x,size-p-5),8,R16(p+1));
        end;
   $11: Standard(R16(p+1),R16(p+11),R16(p+3),R16(p+5),R16(p+7),R16(p+9),
                 p+19,Min(R24(p+16),size-p-19),tzx[p+13],R16(p+14));
   $12: for k:=1 to R16(p+3) do Pulse(R16(p+1));
   $13: for k:=0 to tzx[p+1]-1 do Pulse(R16(p+2+k*2));
   $14: begin
         DataBits(p+11,Min(R24(p+8),size-p-11),tzx[p+5],R16(p+1),R16(p+3));
         Pause(R16(p+6));
        end;
   $15: Direct(R16(p+1),p+9,Min(R24(p+6),size-p-9),tzx[p+5],R16(p+3));
   $18: CSW(p+5,len-5);
   $19: General(p+5);
   $20: Pause(R16(p+1));
   $24: begin loopat:=b; loopn:=R16(p+1); end;
   $25: if(loopat>=0)and(loopn>1)then
        begin
         dec(loopn);
         b:=loopat+1;
         continue;
        end
        else loopat:=-1;
   $2B: if len>=6 then lvl:=tzx[p+5]=1;
  end;
  inc(b);
 end;
 SetLength(O.S,O.N);
 Result:=O.S;
end;

{-------------------------------------------------------------------------------
The spans as samples. Each sample is the mean level over its time, so that the
edges fall between samples where they really are.
-------------------------------------------------------------------------------}
function SpansToAudio(const S: TTapeSpans;clock: Double;rate: Integer): TAudio;
const
 Amp=24000;
var
 total,dt,t,spanend,sampend,acc,take: Double;
 n,k,si: Integer;
 function Val(l: TTapeLevel): Double;
 begin
  case l of tlHigh: Result:=Amp; tlLow: Result:=-Amp; else Result:=0; end;
 end;
begin
 Result.Rate:=rate;
 Result.Samples:=nil;
 total:=0;
 for k:=0 to Length(S)-1 do total:=total+S[k].Len;
 dt:=clock/rate; //Clock cycles in a sample
 n:=Ceil(total/dt)+Round(rate*0.5); //(and half a second of silence at the end)
 SetLength(Result.Samples,n);
 si:=0;
 t:=0;
 if Length(S)>0 then spanend:=S[0].Len else spanend:=0;
 for k:=0 to n-1 do
 begin
  sampend:=(k+1)*dt;
  acc:=0;
  while(si<Length(S))and(t<sampend)do
  begin
   take:=Min(spanend,sampend)-t;
   acc:=acc+Val(S[si].Level)*take;
   t:=t+take;
   if t>=spanend then
   begin
    inc(si);
    if si<Length(S) then spanend:=spanend+S[si].Len;
   end;
  end;
  if t<sampend then t:=sampend; //(past the end: silence)
  Result.Samples[k]:=Clamp16(acc/dt);
 end;
end;

{===============================================================================
 Acorn tapes (BBC Micro, Electron): UEF
===============================================================================}

//A gzip file unpacked (UEF files are often packed)
function Gunzip(const b: TAudioBytes): TAudioBytes;
var
 p,flags,got: Integer;
 src: TMemoryStream;
 ds : TDecompressionStream;
 buf: array[0..65535] of Byte;
begin
 Result:=nil;
 if(Length(b)<18)or(b[0]<>$1F)or(b[1]<>$8B)or(b[2]<>8)then exit;
 flags:=b[3];
 p:=10;
 if(flags AND 4)<>0 then p:=p+2+b[p]+b[p+1]*256;            //Extra
 if(flags AND 8)<>0 then begin while(p<Length(b))and(b[p]<>0)do inc(p); inc(p); end; //Name
 if(flags AND 16)<>0 then begin while(p<Length(b))and(b[p]<>0)do inc(p); inc(p); end;//Comment
 if(flags AND 2)<>0 then inc(p,2);                         //Header CRC
 if p>=Length(b) then exit;
 src:=TMemoryStream.Create;
 try
  src.WriteBuffer(b[p],Length(b)-p);
  src.Position:=0;
  ds:=TDecompressionStream.Create(src,True); //(raw deflate)
  try
   repeat
    got:=ds.Read(buf,SizeOf(buf));
    if got>0 then
    begin
     SetLength(Result,Length(Result)+got);
     Move(buf[0],Result[Length(Result)-got],got);
    end;
   until got<=0;
  finally
   ds.Free;
  end;
 except
  Result:=nil;
 end;
 src.Free;
end;

function IsUEF(const b: TAudioBytes): Boolean;
begin
 Result:=(Length(b)>=12)and(b[0]=Ord('U'))and(b[1]=Ord('E'))and(b[2]=Ord('F'))
       and(b[3]=Ord(' '))and(b[4]=Ord('F'))and(b[8]=Ord('!'));
end;

function RdSingle(const b: TAudioBytes;p: Integer): Double;
var v: Cardinal; f: Single;
begin
 v:=RdLE(b,p,4);
 Move(v,f,4);
 Result:=f;
 if IsNan(Result) then Result:=0;
end;

{-------------------------------------------------------------------------------
A UEF as sound (times in microseconds): a 0 bit is a cycle at the base
frequency (1200 Hz), a 1 bit two cycles at twice that; at 300 baud four and
eight cycles. Bytes are a start bit, the bits (the lowest first), a stop bit.
-------------------------------------------------------------------------------}
function TapeSpansUEF(const u: TAudioBytes): TTapeSpans;
var
 O       : TSpanOut;
 p,id,len,k,z,n,nbits,stops,pad: Integer;
 base    : Double;
 slow    : Boolean;
 par     : Char;
 v       : Cardinal;
 procedure Cycle(freq: Double);
 begin
  SPAdd(O,tlHigh,500000/freq);
  SPAdd(O,tlLow,500000/freq);
 end;
 procedure Bit(one: Boolean);
 var c: Integer;
 begin
  if one then for c:=1 to IfThen(slow,8,2) do Cycle(base*2)
  else for c:=1 to IfThen(slow,4,1) do Cycle(base);
 end;
 procedure Frame(x: Cardinal;bits: Integer;parity: Char;nstop: Integer);
 var c,ones: Integer;
 begin
  Bit(False);
  ones:=0;
  for c:=0 to bits-1 do
  begin
   Bit(((x shr c)AND 1)=1);
   if((x shr c)AND 1)=1 then inc(ones);
  end;
  if parity='E' then Bit(Odd(ones));
  if parity='O' then Bit(not Odd(ones));
  for c:=1 to Abs(nstop) do Bit(True);
  if nstop<0 then SPAdd(O,tlHigh,500000/(base*2)); //An extra short wave
 end;
 procedure Gap(us: Double);
 begin
  SPAdd(O,tlSilent,us);
 end;
begin
 O.S:=nil; O.N:=0;
 base:=1200;
 slow:=False;
 p:=12;
 while p+6<=Length(u) do
 begin
  id:=RdLE(u,p,2);
  len:=RdLE(u,p+2,4);
  if(len<0)or(p+6+len>Length(u))then len:=Length(u)-p-6;
  k:=p+6;
  case id of
   $0100: for z:=0 to len-1 do Frame(u[k+z],8,'N',1);
   $0102: begin
           pad:=u[k];
           nbits:=(len-1)*8-pad;
           for z:=0 to nbits-1 do Bit(((u[k+1+z div 8]shr(z mod 8))AND 1)=1);
          end;
   $0104: begin
           nbits:=u[k]; par:=Chr(u[k+1]); stops:=ShortInt(u[k+2]);
           for z:=3 to len-1 do Frame(u[k+z],nbits,par,stops);
          end;
   $0110: for z:=1 to RdLE(u,k,2) do Cycle(base*2);
   $0111: begin
           for z:=1 to RdLE(u,k,2) do Cycle(base*2);
           Frame($AA,8,'N',1);
           for z:=1 to RdLE(u,k+2,2) do Cycle(base*2);
          end;
   $0112: Gap(RdLE(u,k,2)*1000000/(base*2));
   $0113: if RdSingle(u,k)>0 then base:=RdSingle(u,k);
   $0114: begin
           n:=RdLE(u,k,3);
           for z:=0 to n-1 do
            if((u[k+5+z div 8]shr(7-z mod 8))AND 1)=1 then Cycle(base*2) else Cycle(base);
          end;
   $0116: Gap(RdSingle(u,k)*1000000);
   $0117: slow:=RdLE(u,k,2)=300;
  end;
  if id=0 then; //(information chunks: nothing to hear)
  v:=0;
  p:=k+len;
 end;
 SetLength(O.S,O.N);
 Result:=O.S;
end;


function IsSpectrumTap(const b: TAudioBytes): Boolean;
var p,len: Integer;
begin
 Result:=False;
 p:=0;
 while p+2<=Length(b) do
 begin
  len:=b[p]+b[p+1]*256;
  if len=0 then exit;
  inc(p,2+len);
 end;
 Result:=(p=Length(b))and(p>0);
end;

{===============================================================================
 MSX and Dragon/CoCo tapes (.cas)
 MSX: 1200 baud, a 0 is a wave of 1200 Hz, a 1 two of 2400 Hz; each byte a start
 bit (0), 8 bits (lowest first) and 2 stop bits (1). Each block after a tone of
 2400 Hz: a long one (and a longer silence) before the header of a file.
 Dragon/CoCo: a 0 is a wave of 1200 Hz, a 1 one of 2400 Hz, lowest bit first,
 nothing between bytes; the .cas has the bytes as they are on the tape (leaders
 of 55, sync 3C, blocks). A silence is put before each long leader.
===============================================================================}
const
 MSXMarkA: array[0..7] of Byte=($1F,$A6,$DE,$BA,$CC,$13,$7D,$74);

function IsMSXCas(const b: TAudioBytes): Boolean;
var k: Integer;
begin
 Result:=Length(b)>=8;
 if Result then for k:=0 to 7 do if b[k]<>MSXMarkA[k] then exit(False);
end;

function IsDragonCas(const b: TAudioBytes): Boolean;
var p,k,sum: Integer;
begin
 Result:=False;
 p:=0;
 while(p<Length(b))and(p<4096)and(b[p]=$55)do inc(p);
 if(p<8)or(p+19>Length(b))or(b[p]<>$3C)or(b[p+1]<>0)or(b[p+2]<>15)then exit;
 sum:=15;
 for k:=0 to 14 do inc(sum,b[p+3+k]);
 Result:=(sum and $FF)=b[p+18];
end;

function TapeSpansMSX(const c: TAudioBytes): TTapeSpans;
var
 O     : TSpanOut;
 offs  : array of Integer=nil;
 i,k,j,e,n: Integer;
 hdr   : Boolean;
 procedure Cycle(freq: Double);
 begin
  SPAdd(O,tlHigh,500000/freq);
  SPAdd(O,tlLow,500000/freq);
 end;
 procedure Bit(one: Boolean);
 begin
  if one then begin Cycle(2400); Cycle(2400); end else Cycle(1200);
 end;
 procedure PutByte(v: Byte);
 var q: Integer;
 begin
  Bit(False);
  for q:=0 to 7 do Bit(((v shr q)and 1)=1);
  Bit(True); Bit(True);
 end;
begin
 O.S:=nil; O.N:=0;
 i:=0;
 while i+8<=Length(c) do
 begin
  if(c[i]=MSXMarkA[0])and(c[i+1]=MSXMarkA[1])and(c[i+2]=MSXMarkA[2])and(c[i+3]=MSXMarkA[3])
  and(c[i+4]=MSXMarkA[4])and(c[i+5]=MSXMarkA[5])and(c[i+6]=MSXMarkA[6])and(c[i+7]=MSXMarkA[7])then
  begin
   SetLength(offs,Length(offs)+1); offs[High(offs)]:=i; inc(i,8);
  end
  else inc(i);
 end;
 for k:=0 to High(offs) do
 begin
  j:=offs[k]+8;
  if k<High(offs) then e:=offs[k+1] else e:=Length(c);
  //A file header: ten bytes alike, of a known type
  hdr:=(e-j>=16)and(c[j]in[$D3,$EA,$D0]);
  if hdr then for n:=1 to 9 do if c[j+n]<>c[j] then hdr:=False;
  if hdr then
  begin
   SPAdd(O,tlSilent,2000000);
   for n:=1 to 16000 do Cycle(2400);
  end
  else
  begin
   SPAdd(O,tlSilent,1000000);
   for n:=1 to 4000 do Cycle(2400);
  end;
  for n:=j to e-1 do PutByte(c[n]);
 end;
 SPAdd(O,tlSilent,1000000);
 SetLength(O.S,O.N);
 Result:=O.S;
end;

function TapeSpansDragon(const c: TAudioBytes): TTapeSpans;
var
 O   : TSpanOut;
 i,q,run: Integer;
 procedure Cycle(freq: Double);
 begin
  SPAdd(O,tlHigh,500000/freq);
  SPAdd(O,tlLow,500000/freq);
 end;
begin
 O.S:=nil; O.N:=0;
 SPAdd(O,tlSilent,500000);
 i:=0;
 while i<Length(c) do
 begin
  for q:=0 to 7 do
   if((c[i]shr q)and 1)=1 then Cycle(2400) else Cycle(1200);
  //A long leader: half a second of silence before it (the motor starts),
  //after the 55 that ends the block before
  if(c[i]=$55)and(i>0)and(c[i-1]<>$55)then
  begin
   run:=0;
   while(i+run<Length(c))and(c[i+run]=$55)do inc(run);
   if run>=64 then SPAdd(O,tlSilent,500000);
  end;
  inc(i);
 end;
 SPAdd(O,tlSilent,500000);
 SetLength(O.S,O.N);
 Result:=O.S;
end;

function TapeToAudio(const tape: TAudioBytes;rate: Integer;var A: TAudio): Boolean;
var
 sig  : String='';
 i    : Integer;
 clock: Double;
 S    : TTapeSpans;
begin
 Result:=False;
 A.Samples:=nil;
 for i:=0 to Min(11,Length(tape)-1) do sig:=sig+Chr(tape[i]);
 if(sig='C64-TAPE-RAW')or(sig='C16-TAPE-RAW')then
 begin
  S:=TapeSpansCBM(tape,clock);
 end
 else
 if Copy(sig,1,7)='ZXTape!' then
 begin
  clock:=3500000;
  S:=TapeSpansTZX(tape,False);
 end
 else
 if IsUEF(tape) then
 begin
  clock:=1000000;
  S:=TapeSpansUEF(tape);
 end
 else
 if(Length(tape)>2)and(tape[0]=$1F)and(tape[1]=$8B)and IsUEF(Gunzip(tape))then
 begin
  clock:=1000000;
  S:=TapeSpansUEF(Gunzip(tape));
 end
 else
 if IsSpectrumTap(tape) then
 begin
  clock:=3500000;
  S:=TapeSpansTZX(tape,True);
 end
 else
 if IsMSXCas(tape) then
 begin
  clock:=1000000;
  S:=TapeSpansMSX(tape);
 end
 else
 if IsDragonCas(tape) then
 begin
  clock:=1000000;
  S:=TapeSpansDragon(tape);
 end
 else exit;
 if Length(S)=0 then exit;
 A:=SpansToAudio(S,clock,rate);
 Result:=Length(A.Samples)>0;
end;

{===============================================================================
 Sound into tapes
===============================================================================}
type
 TEdge = record
  T   : Double;   //Time, in samples (between samples, where it crossed)
  Up  : Boolean;  //Rising?
 end;
 TEdges = array of TEdge;

{-------------------------------------------------------------------------------
The edges of the signal: the DC is taken away, then a Schmitt trigger whose
levels are a part of the recent loudness (never below a part of the loudness
of the whole recording, so that the hiss of the silences gives no edges).
-------------------------------------------------------------------------------}
function FindEdges(const A: TAudio): TEdges;
var
 n,k,ne : Integer;
 y,yprev: Double;
 x,xprev: Double;
 hpa,env,rel,h,floor: Double;
 hist   : array[0..32768] of Integer;
 cnt,lim: Integer;
 up     : Boolean=False;
 hp     : array of Single;
 procedure Add(t: Double;rising: Boolean);
 begin
  if ne>=Length(Result) then SetLength(Result,ne*2+65536);
  Result[ne].T:=t;
  Result[ne].Up:=rising;
  inc(ne);
 end;
begin
 Result:=nil;
 ne:=0;
 n:=Length(A.Samples);
 if n<2 then exit;
 SetLength(hp,n);
 //High-pass at about 20 Hz
 hpa:=1/(1+2*Pi*20/A.Rate);
 y:=0; xprev:=A.Samples[0];
 for k:=0 to n-1 do
 begin
  x:=A.Samples[k];
  y:=hpa*(y+x-xprev);
  xprev:=x;
  hp[k]:=y;
 end;
 //Loudness of the whole: the 99th percentile
 for k:=0 to 32768 do hist[k]:=0;
 for k:=0 to n-1 do inc(hist[Min(32768,Round(Abs(hp[k])))]);
 lim:=n div 100;
 cnt:=0;
 k:=32768;
 while(k>0)and(cnt+hist[k]<lim)do begin inc(cnt,hist[k]); dec(k); end;
 floor:=Max(40,k*0.12);
 //The trigger
 env:=0;
 rel:=Exp(-1/(A.Rate*0.01));
 yprev:=0;
 for k:=0 to n-1 do
 begin
  y:=hp[k];
  if Abs(y)>env then env:=Abs(y) else env:=env*rel;
  h:=Max(env*0.3,floor);
  if(not up)and(y>h)then
  begin
   up:=True;
   if y<>yprev then Add(k-1+(h-yprev)/(y-yprev),True) else Add(k,True);
  end
  else
  if up and(y<-h)then
  begin
   up:=False;
   if y<>yprev then Add(k-1+(-h-yprev)/(y-yprev),False) else Add(k,False);
  end;
  yprev:=y;
 end;
 SetLength(Result,ne);
end;

{-------------------------------------------------------------------------------
Commodore: the whole waves between falling edges, into a .tap
-------------------------------------------------------------------------------}
//How sharp the lengths of the whole waves are, measured from one kind of edge:
//minus the entropy of their histogram
function Sharpness(const E: TEdges;up: Boolean;rate: Integer;clock: Double): Double;
var
 hist : array[0..255] of Integer;
 k,first,n,v: Integer;
 p    : Double;
begin
 for k:=0 to 255 do hist[k]:=0;
 first:=-1;
 n:=0;
 for k:=0 to Length(E)-1 do
  if E[k].Up=up then
  begin
   if first>=0 then
   begin
    v:=Round((E[k].T-E[first].T)/rate*clock/8);
    if(v>=1)and(v<=255)then begin inc(hist[v]); inc(n); end;
   end;
   first:=k;
  end;
 Result:=0;
 if n=0 then exit;
 for k:=0 to 255 do
  if hist[k]>0 then
  begin
   p:=hist[k]/n;
   Result:=Result+p*Ln(p);
  end;
end;

//How unlike the two halves of the whole waves are, when the waves start at one
//kind of edge (0: alike). Starting at the right edges, both halves of each wave
//are of the same length; at the wrong ones, each "wave" is the second half of one
//and the first of the next, which differ wherever a short and a longer pulse meet
function Asymmetry(const E: TEdges;up: Boolean;rate: Integer): Double;
var k,n: Integer; h1,h2,lim: Double;
begin
 Result:=0;
 n:=0;
 lim:=rate*0.002; //(halves of up to 2 ms: no silences)
 for k:=0 to Length(E)-3 do
  if(E[k].Up=up)and(E[k+1].Up<>up)and(E[k+2].Up=up)then
  begin
   h1:=E[k+1].T-E[k].T;
   h2:=E[k+2].T-E[k+1].T;
   if(h1>0)and(h2>0)and(h1<lim)and(h2<lim)then
   begin
    Result:=Result+Abs(h1-h2)/(h1+h2);
    inc(n);
   end;
  end;
 if n>0 then Result:=Result/n else Result:=1;
end;

function MakeCBMTap(const E: TEdges;rate: Integer;platform: Byte;ntsc: Boolean;
                    var rep: TAudioReport): TAudioBytes;
var
 up   : Boolean;
 half,prev: Double;
 O    : TByteOut;
 clock,a1,a2: Double;
 k,first: Integer;
 c    : Cardinal;
 v    : Byte;
 sig  : String;
 procedure One(cyc: Double);
 var u: Cardinal;
 begin
  if cyc<8 then cyc:=8;
  u:=Round(cyc/8);
  if(u>=1)and(u<=255)then BOPut(O,u)
  else
  begin
   c:=Min(Round(cyc),$FFFFFF);
   BOPut(O,0); BOPut24(O,c);
  end;
  inc(rep.Blocks);
 end;
begin
 O.B:=nil; O.N:=0;
 clock:=CBMClock(platform,ntsc);
 if platform=2 then begin sig:='C16-TAPE-RAW'; v:=2; end
 else begin sig:='C64-TAPE-RAW'; v:=1; end;
 BOStr(O,sig);
 BOPut(O,v); BOPut(O,platform); if ntsc then BOPut(O,1) else BOPut(O,0);
 BOPut(O,0); BOPut32(O,0);
 if v=2 then
 begin
  //Half waves. A gap (over 20 ms) holds the last half wave before the silence
  //too, as the signal only has an edge again when the sound comes back: that
  //half is given the length of the one before it, so the halves stay in pairs.
  for k:=1 to Length(E)-1 do
  begin
   half:=(E[k].T-E[k-1].T)/rate*clock;
   if(half>clock*0.02)and(k>=2)then
   begin
    prev:=(E[k-1].T-E[k-2].T)/rate*clock;
    if prev<clock*0.02 then
    begin
     //The last half wave, then the gap as a pair of halves (as Commodore .tap
     //files keep it)
     One(prev);
     half:=half-prev;
     One(half/2);
     half:=half-half/2;
    end;
   end;
   One(half);
  end;
 end
 else
 begin
  //Whole waves start at the rising or at the falling edges, depending on how
  //the recording was wired: the right ones have two halves alike (the others
  //mix the halves of two waves). Only when both look the same (a recording
  //much out of shape), the set whose lengths are sharper is taken
  a1:=Asymmetry(E,True,rate);
  a2:=Asymmetry(E,False,rate);
  if Abs(a1-a2)>0.02 then up:=a1<a2
  else up:=Sharpness(E,True,rate,clock)>=Sharpness(E,False,rate,clock);
  first:=-1;
  for k:=0 to Length(E)-1 do
   if E[k].Up=up then
   begin
    if first>=0 then One((E[k].T-E[first].T)/rate*clock);
    first:=k;
   end;
 end;
 //Data size
 c:=O.N-$14;
 O.B[$10]:=c AND $FF; O.B[$11]:=(c shr 8)AND $FF;
 O.B[$12]:=(c shr 16)AND $FF; O.B[$13]:=(c shr 24)AND $FF;
 SetLength(O.B,O.N);
 Result:=O.B;
end;

//CRC of the CPC firmware (CCITT, from $FFFF, inverted)
function CPCSegCRC(const d: TAudioBytes;from,len: Integer): Word;
var i,k: Integer; c: Word;
begin
 c:=$FFFF;
 for i:=from to from+len-1 do
 begin
  c:=c XOR(Word(d[i])shl 8);
  for k:=1 to 8 do
   if(c AND $8000)<>0 then c:=Word((c shl 1)XOR $1021) else c:=Word(c shl 1);
 end;
 Result:=c XOR $FFFF;
end;

{-------------------------------------------------------------------------------
Spectrum and CPC: pilot, sync and data blocks into TZX blocks
-------------------------------------------------------------------------------}
function MakeTZX(const E: TEdges;rate,total: Integer;cpc,keepraw: Boolean;
                 var rep: TAudioReport): TAudioBytes;
const
 TS = 3500000.0;
var
 O        : TByteOut;
 D        : array of Double;   //Half waves, in T-states
 nd,i,j,k,cnt,rawfrom: Integer;
 mean,sum : Double;
 s1,s2    : Double;
 thr,a0,a1: Double;
 n0,n1    : Integer;
 bits     : array of Byte;
 nbits    : Integer;
 data     : TAudioBytes;
 nbytes,lastbits,pausems,x: Integer;
 ok       : Boolean;
 h0,h1    : Double;
 tailpause: Double;
 b0,b1    : Boolean;
 info     : String;
 procedure RawOut(from,upto: Integer);
 var q,c,start: Integer; v: Double; anyp: Boolean;
 begin
  if(not keepraw)or(upto-from<16)then
  begin
   //Only its silences count, as pauses
   v:=0;
   for q:=from to upto-1 do if D[q]>TS*0.05 then v:=v+D[q];
   if v>0 then
   begin
    BOPut(O,$20); BOPut16(O,Min(65535,Round(v/3500)));
   end;
   exit;
  end;
  inc(rep.Raw);
  q:=from;
  while q<upto do
  begin
   if D[q]>TS*0.05 then //Silence: a pause
   begin
    BOPut(O,$20); BOPut16(O,Min(65535,Round(D[q]/3500)));
    inc(q);
    continue;
   end;
   //Up to 255 pulses of no more than 65535 T-states
   start:=O.N;
   BOPut(O,$13); BOPut(O,0);
   c:=0;
   anyp:=False;
   while(q<upto)and(c<255)and(D[q]<=TS*0.05)do
   begin
    BOPut16(O,Min(65535,Max(1,Round(D[q]))));
    inc(c);
    inc(q);
    anyp:=True;
   end;
   O.B[start+1]:=c;
   if not anyp then O.N:=start;
  end;
 end;
 function Near(v,ref,tol: Double): Boolean;
 begin
  Result:=Abs(v-ref)<=ref*tol;
 end;
begin
 O.B:=nil; O.N:=0;
 BOStr(O,'ZXTape!'); BOPut(O,$1A); BOPut(O,1); BOPut(O,20);
 info:='Disc Image Manager: from a sound recording';
 BOPut(O,$30); BOPut(O,Length(info)); BOStr(O,info);
 //Half waves
 //(and from the last edge to the end of the recording: the last half wave)
 nd:=Length(E);
 if nd<2 then begin SetLength(O.B,O.N); exit(O.B); end;
 SetLength(D,nd);
 for i:=0 to nd-2 do D[i]:=(E[i+1].T-E[i].T)/rate*TS;
 D[nd-1]:=Max(0,(total-E[nd-1].T))/rate*TS;
 i:=0;
 rawfrom:=0;
 while i<nd do
 begin
  //A pilot tone: a long run of equal half waves
  ok:=False;
  if(D[i]>=500)and(D[i]<=4000)then
  begin
   mean:=D[i];
   sum:=0;
   cnt:=0;
   j:=i;
   while(j<nd)and(Abs(D[j]-mean)<=mean*0.15)do
   begin
    sum:=sum+D[j];
    inc(cnt);
    mean:=sum/cnt;
    inc(j);
   end;
   ok:=cnt>=200;
  end;
  if not ok then begin inc(i); continue; end;
  //Then two short half waves: the sync
  if j+2>nd then break;
  s1:=D[j]; s2:=D[j+1];
  if(s1>=mean*0.85)or(s2>=mean*0.85)then begin i:=j; continue; end;
  //Then the data: pairs of equal half waves, short (0) or long (1)
  k:=j+2;
  thr:=mean*0.6;
  a0:=0; a1:=0; n0:=0; n1:=0;
  bits:=nil;
  SetLength(bits,(nd-k)div 2+1);
  nbits:=0;
  tailpause:=-1;
  while k+1<nd do
  begin
   h0:=D[k]; h1:=D[k+1];
   //The last half wave of the block runs into the pause after it (there is no
   //edge until the next sound): it is given the length of the first half
   if(h1>mean*2.5)and(h0<=mean*2.5)and(h0>=mean*0.2)then
   begin
    tailpause:=h1-h0;
    h1:=h0;
   end;
   b0:=h0>thr; b1:=h1>thr;
   if b0<>b1 then break;
   if(Abs(h0-h1)>Max(h0,h1)*0.45)then break;
   if b0 then
   begin
    if(n1>4)and(h0>a1/n1*1.6)then break;
    a1:=a1+h0+h1; inc(n1,2);
   end
   else
   begin
    if(n0>4)and(h0<a0/n0*0.45)then break;
    if h0<mean*0.2 then break;
    a0:=a0+h0+h1; inc(n0,2);
   end;
   if(n0>=8)and(n1>=8)then thr:=(a0/n0+a1/n1)/2;
   if h0>mean*2.5 then break;
   bits[nbits]:=Ord(b0);
   inc(nbits);
   inc(k,2);
   if tailpause>=0 then break;
  end;
  if nbits<8 then begin i:=j; continue; end;
  //The sound before it that was not a block
  RawOut(rawfrom,i);
  //The bytes
  nbytes:=(nbits+7)div 8;
  lastbits:=nbits mod 8;
  if lastbits=0 then lastbits:=8;
  SetLength(data,nbytes);
  for x:=0 to nbytes-1 do data[x]:=0;
  for x:=0 to nbits-1 do
   if bits[x]=1 then data[x div 8]:=data[x div 8]OR(1 shl(7-(x mod 8)));
  if n0>0 then a0:=a0/n0 else a0:=thr/1.5;
  if n1>0 then a1:=a1/n1 else a1:=thr*1.5;
  //The pause after it (a long half wave), if there is one
  pausems:=0;
  if tailpause>=0 then pausems:=Min(65535,Round(tailpause/3500))
  else
  if(k<nd)and(D[k]>TS*0.002)then
  begin
   pausems:=Min(65535,Round(D[k]/3500));
   inc(k);
  end;
  //Checksums
  if cpc then
  begin
   //Sync byte, then 256 byte segments each with its CRC, then a short trailer
   //(a block cut short by a drop-out does not end on a segment)
   if(nbytes<259)or(((nbytes-1)mod 258)>8)then inc(rep.BadSums)
   else
   begin
   x:=1;
   while x+258<=nbytes do
   begin
    if CPCSegCRC(data,x,256)<>(data[x+256]shl 8 OR data[x+257]) then
    begin
     inc(rep.BadSums);
     break;
    end;
    inc(x,258);
   end;
   end;
  end
  else
  begin
   b0:=False;
   h0:=0;
   x:=0;
   for cnt:=0 to nbytes-1 do x:=x XOR data[cnt];
   if(x<>0)or(lastbits<>8)then inc(rep.BadSums);
  end;
  inc(rep.Blocks);
  //A standard Spectrum block, or a turbo block with the timings measured
  if(not cpc)and(lastbits=8)and Near(mean,2168,0.08)and Near(a0,855,0.12)
  and Near(a1,1710,0.12)then
  begin
   BOPut(O,$10); BOPut16(O,Max(pausems,1)); BOPut16(O,nbytes);
  end
  else
  begin
   BOPut(O,$11);
   BOPut16(O,Round(mean)); BOPut16(O,Round(s1)); BOPut16(O,Round(s2));
   BOPut16(O,Round(a0)); BOPut16(O,Round(a1));
   BOPut16(O,Min(65535,j-i)); BOPut(O,lastbits); BOPut16(O,pausems);
   BOPut24(O,nbytes);
  end;
  for x:=0 to nbytes-1 do BOPut(O,data[x]);
  i:=k;
  rawfrom:=k;
 end;
 RawOut(rawfrom,nd);
 SetLength(O.B,O.N);
 Result:=O.B;
end;

//CRC of the Acorn cassette filing system (XMODEM: $1021, from 0)
function CFSCRC(const d: TAudioBytes;from,len: Integer): Word;
var i,k: Integer; c: Word;
begin
 c:=0;
 for i:=from to from+len-1 do
 begin
  c:=c XOR(Word(d[i])shl 8);
  for k:=1 to 8 do
   if(c AND $8000)<>0 then c:=Word((c shl 1)XOR $1021) else c:=Word(c shl 1);
 end;
 Result:=c;
end;

{-------------------------------------------------------------------------------
Acorn: the sound into UEF chunks. Half waves are short (2400 Hz) or long (1200
Hz); a long pair is a 0, four short ones a 1. Runs of short ones are the
carrier tone; silences are gaps. The cassette filing system blocks found in the
bytes are counted, and their CRCs checked.
-------------------------------------------------------------------------------}
function MakeUEF(const E: TEdges;rate: Integer;var rep: TAudioReport): TAudioBytes;
var
 O      : TByteOut;
 D      : array of Double; //Half waves, in microseconds
 nd,i,j,k,run,start,bits,b: Integer;
 thr,sumS: Double;
 nS     : Integer;
 data   : TByteOut;  //Bytes of the data chunk being made
 all    : TByteOut;  //All the bytes, to look for the blocks
 info   : String;
 procedure Chunk(id: Integer;const body: TAudioBytes;len: Integer);
 var q: Integer;
 begin
  BOPut16(O,id); BOPut32(O,len);
  for q:=0 to len-1 do BOPut(O,body[q]);
 end;
 procedure FlushData;
 begin
  if data.N=0 then exit;
  Chunk($0100,data.B,data.N);
  data.N:=0;
 end;
 procedure Tone(halves: Integer);
 var t: TAudioBytes;
 begin
  if halves<2 then exit;
  FlushData;
  SetLength(t,2);
  t[0]:=(halves div 2)AND $FF; t[1]:=((halves div 2)shr 8)AND $FF;
  Chunk($0110,t,2);
 end;
 procedure GapUs(us: Double);
 var t: TAudioBytes; n: Integer;
 begin
  FlushData;
  n:=Min(65535,Round(us*2400/1000000));
  if n<1 then exit;
  SetLength(t,2);
  t[0]:=n AND $FF; t[1]:=(n shr 8)AND $FF;
  Chunk($0112,t,2);
 end;
 function Short(x: Integer): Boolean;
 begin
  Result:=(x<nd)and(D[x]<thr)and(D[x]>thr*0.3);
 end;
 function Long(x: Integer): Boolean;
 begin
  Result:=(x<nd)and(D[x]>=thr)and(D[x]<thr*2.2);
 end;
 //A bit at i: 0 = two long halves, 1 = four short ones; -1 if neither
 function ReadBit(var x: Integer): Integer;
 begin
  Result:=-1;
  if Long(x)and Long(x+1) then begin inc(x,2); exit(0); end;
  if Short(x)and Short(x+1)and Short(x+2)and Short(x+3) then begin inc(x,4); exit(1); end;
 end;
 procedure CountBlocks;
 var q,nl,hdr,dl: Integer;
 begin
  q:=0;
  while q<all.N do
  begin
   if all.B[q]<>$2A then begin inc(q); continue; end;
   //Name (up to 10 characters) and its 0
   nl:=0;
   while(q+1+nl<all.N)and(all.B[q+1+nl]<>0)and(nl<=10)do inc(nl);
   if(nl>10)or(q+1+nl+1+17+2>all.N)then begin inc(q); continue; end;
   hdr:=q+1;
   dl:=all.B[hdr+nl+1+10]+all.B[hdr+nl+1+11]*256;
   inc(rep.Blocks);
   if CFSCRC(all.B,hdr,nl+1+17)<>(all.B[hdr+nl+18]shl 8 OR all.B[hdr+nl+19]) then
    inc(rep.BadSums)
   else
    if(dl>0)and(hdr+nl+20+dl+2<=all.N)then
     if CFSCRC(all.B,hdr+nl+20,dl)<>(all.B[hdr+nl+20+dl]shl 8 OR all.B[hdr+nl+21+dl]) then
      inc(rep.BadSums);
   q:=hdr+nl+20+dl+2;
  end;
 end;
begin
 O.B:=nil; O.N:=0;
 data.B:=nil; data.N:=0;
 all.B:=nil; all.N:=0;
 BOStr(O,'UEF File!'); BOPut(O,0); BOPut(O,10); BOPut(O,0);
 info:='Disc Image Manager: from a sound recording';
 BOPut16(O,0); BOPut32(O,Length(info)+1); BOStr(O,info); BOPut(O,0);
 nd:=Length(E)-1;
 if nd<1 then begin SetLength(O.B,O.N); exit(O.B); end;
 SetLength(D,nd);
 for i:=0 to nd-1 do D[i]:=(E[i+1].T-E[i].T)/rate*1000000;
 thr:=312.5; //Between 208 (2400 Hz) and 417 (1200 Hz)
 i:=0;
 while i<nd do
 begin
  //Silence
  if D[i]>2500 then begin GapUs(D[i]); inc(i); continue; end;
  //Carrier: a run of short halves (with the threshold from its length)
  if Short(i) then
  begin
   run:=0; sumS:=0; nS:=0;
   while Short(i+run) do begin sumS:=sumS+D[i+run]; inc(nS); inc(run); end;
   if run>=16 then
   begin
    thr:=sumS/nS*1.5;
    //Its last four halves may be the stop bit of a byte that follows: a start
    //bit (a long pair) right after means bytes
    Tone(run);
    inc(i,run);
    continue;
   end;
  end;
  //Bytes: start bit 0, 8 bits, stop bit 1
  start:=i;
  if ReadBit(i)=0 then
  begin
   b:=0;
   bits:=0;
   for k:=0 to 7 do
   begin
    j:=ReadBit(i);
    if j<0 then break;
    b:=b OR(j shl k);
    inc(bits);
   end;
   if(bits=8)and(ReadBit(i)=1)then
   begin
    BOPut(data,b);
    BOPut(all,b);
    continue;
   end;
  end;
  //Neither: noise, or a damaged byte
  i:=start+1;
 end;
 FlushData;
 CountBlocks;
 SetLength(O.B,O.N);
 Result:=O.B;
end;

{-------------------------------------------------------------------------------
MSX: the 2400 Hz tones give the speed (1200 or 2400 baud); after each tone, the
bytes up to the next tone or silence are a block.
-------------------------------------------------------------------------------}
function MakeMSXCas(const E: TEdges;rate: Integer;var rep: TAudioReport): TAudioBytes;
var
 O      : TByteOut;
 D      : array of Double;
 nd,i,j,k,run,start,b,bits,inblock: Integer;
 thr,sumS: Double;
 function Short(x: Integer): Boolean;
 begin
  Result:=(x<nd)and(D[x]<thr)and(D[x]>thr*0.3);
 end;
 function Long(x: Integer): Boolean;
 begin
  Result:=(x<nd)and(D[x]>=thr)and(D[x]<thr*2.2);
 end;
 function ReadBit(var x: Integer): Integer;
 begin
  Result:=-1;
  if Long(x)and Long(x+1) then begin inc(x,2); exit(0); end;
  if Short(x)and Short(x+1)and Short(x+2)and Short(x+3) then begin inc(x,4); exit(1); end;
 end;
 procedure NewBlock;
 var q: Integer;
 begin
  while(O.N mod 8)<>0 do BOPut(O,0);
  for q:=0 to 7 do BOPut(O,MSXMarkA[q]);
  inc(rep.Blocks);
 end;
begin
 O.B:=nil; O.N:=0;
 nd:=Length(E)-1;
 if nd<1 then exit(nil);
 SetLength(D,nd);
 for i:=0 to nd-1 do D[i]:=(E[i+1].T-E[i].T)/rate*1000000;
 thr:=312.5;
 inblock:=0;
 i:=0;
 while i<nd do
 begin
  if D[i]>2500 then begin inblock:=0; inc(i); continue; end; //Silence
  //A tone: a long run of short halves starts a block
  if Short(i) then
  begin
   run:=0; sumS:=0;
   while Short(i+run) do begin sumS:=sumS+D[i+run]; inc(run); end;
   if run>=200 then
   begin
    thr:=sumS/run*1.5;
    NewBlock;
    inblock:=1;
    inc(i,run);
    continue;
   end;
  end;
  if inblock=0 then begin inc(i); continue; end;
  //A byte: start bit, 8 bits, a stop bit (the second may run into a tone)
  start:=i;
  if ReadBit(i)=0 then
  begin
   b:=0; bits:=0;
   for k:=0 to 7 do
   begin
    j:=ReadBit(i);
    if j<0 then break;
    b:=b or(j shl k);
    inc(bits);
   end;
   if(bits=8)and(ReadBit(i)=1)then
   begin
    BOPut(O,b);
    j:=i;
    if ReadBit(j)=1 then i:=j; //Second stop bit
    continue;
   end;
   inc(rep.BadSums);
  end;
  i:=start+1;
 end;
 SetLength(O.B,O.N);
 Result:=O.B;
end;

{-------------------------------------------------------------------------------
Dragon/CoCo: whole waves (from whichever kind of edge gives the sharper
lengths), long ones 0 and short ones 1, the threshold from the leaders (55: as
many of each). Blocks are found by their sync byte after a leader.
-------------------------------------------------------------------------------}
function MakeDragonCas(const E: TEdges;rate: Integer;var rep: TAudioReport): TAudioBytes;
var
 O        : TByteOut;
 W        : array of Double; //Whole waves, in microseconds
 gap      : array of Boolean; //A silence before this wave
 nw,i,k,first,bitn,t,len,sum,q,lead: Integer;
 up       : Boolean;
 thr,acc  : Double;
 hist     : Word;
 blk      : array[0..258] of Byte;
 lastname : Boolean;
 function GetBit(var x: Integer): Integer;
 begin
  Result:=-1;
  if(x>=nw)or gap[x] then exit;
  if W[x]>thr then Result:=0 else Result:=1;
  //The threshold follows the speed: a short wave is near half a long one
  inc(x);
 end;
 function GetByte(var x: Integer;var v: Byte): Boolean;
 var q,bb: Integer;
 begin
  Result:=False;
  v:=0;
  for q:=0 to 7 do
  begin
   bb:=GetBit(x);
   if bb<0 then exit;
   v:=v or(bb shl q);
  end;
  Result:=True;
 end;
var
 v: Byte;
 ok: Boolean;
begin
 O.B:=nil; O.N:=0;
 Result:=nil;
 up:=Sharpness(E,True,rate,1000000)>=Sharpness(E,False,rate,1000000);
 SetLength(W,2*Length(E)+2); SetLength(gap,2*Length(E)+2);
 nw:=0; first:=-1;
 for i:=0 to Length(E)-1 do
  if E[i].Up=up then
  begin
   if first>=0 then
   begin
    W[nw]:=(E[i].T-E[first].T)/rate*1000000;
    gap[nw]:=W[nw]>3000;
    //A wave cut off by a silence: twice its first half (the silence then
    //comes before the next wave)
    if gap[nw]and(first+1<i)and((E[first+1].T-E[first].T)/rate*1000000<1500)then
    begin
     W[nw]:=2*(E[first+1].T-E[first].T)/rate*1000000;
     gap[nw]:=False;
     inc(nw);
     W[nw]:=99999;
     gap[nw]:=True;
    end;
    inc(nw);
   end;
   first:=i;
  end;
 thr:=625; //Between 417 (2400 Hz) and 833 (1200 Hz)
 lastname:=False;
 i:=0;
 hist:=0;
 bitn:=0;
 while i<nw do
 begin
  if gap[i] then begin hist:=0; bitn:=0; inc(i); continue; end;
  //Bits into a shift register, lowest bit first
  if W[i]>thr then k:=0 else k:=1;
  hist:=(hist shr 1)or(Word(k)shl 15);
  inc(bitn);
  inc(i);
  //55 then 3C: a block
  if(bitn>=16)and(hist=$3C55)then
  begin
   //The threshold from the waves of the leader just read
   acc:=0;
   for q:=Max(0,i-64) to i-17 do acc:=acc+W[q];
   if i-17>Max(0,i-64) then thr:=acc/(i-17-Max(0,i-64)+1);
   k:=i;
   ok:=GetByte(k,v);
   if ok then begin t:=v; ok:=GetByte(k,v); len:=v; end;
   if ok and(t in[0,1,$FF])then
   begin
    sum:=t+len;
    for q:=0 to len-1 do
     if ok then begin ok:=GetByte(k,v); blk[q]:=v; inc(sum,v); end;
    if ok then ok:=GetByte(k,v);
    if ok then
    begin
     inc(rep.Blocks);
     if(sum and $FF)<>v then inc(rep.BadSums);
     //Out: a leader before a name block and the first data after it
     if(t=0)or((t=1)and lastname)then lead:=128 else lead:=1;
     for q:=1 to lead do BOPut(O,$55);
     BOPut(O,$3C); BOPut(O,t); BOPut(O,len);
     for q:=0 to len-1 do BOPut(O,blk[q]);
     BOPut(O,v);
     BOPut(O,$55);
     lastname:=t=0;
     i:=k;
     hist:=0; bitn:=0;
    end;
   end;
  end;
 end;
 SetLength(O.B,O.N);
 Result:=O.B;
end;

function AudioToTape(const A: TAudio;target: TAudioTarget;ntsc,keepraw: Boolean;
                     var tape: TAudioBytes;var rep: TAudioReport): Boolean;
var E: TEdges;
begin
 rep.Blocks:=0; rep.BadSums:=0; rep.Raw:=0;
 rep.Seconds:=0;
 tape:=nil;
 Result:=False;
 if A.Rate<=0 then exit;
 rep.Seconds:=Length(A.Samples)/A.Rate;
 E:=FindEdges(A);
 if Length(E)<16 then exit;
 case target of
  atC64   : tape:=MakeCBMTap(E,A.Rate,0,ntsc,rep);
  atVIC20 : tape:=MakeCBMTap(E,A.Rate,1,ntsc,rep);
  atC16   : tape:=MakeCBMTap(E,A.Rate,2,ntsc,rep);
  atSpectrum: tape:=MakeTZX(E,A.Rate,Length(A.Samples),False,keepraw,rep);
  atCPC   : tape:=MakeTZX(E,A.Rate,Length(A.Samples),True,keepraw,rep);
  atAcorn : tape:=MakeUEF(E,A.Rate,rep);
  atMSX   : tape:=MakeMSXCas(E,A.Rate,rep);
  atDragon: tape:=MakeDragonCas(E,A.Rate,rep);
 end;
 Result:=Length(tape)>0;
end;

function AudioTargetExt(target: TAudioTarget): String;
begin
 case target of
  atSpectrum: Result:='.tzx';
  atCPC     : Result:='.cdt';
  atAcorn   : Result:='.uef';
  atMSX,
  atDragon  : Result:='.cas';
 else Result:='.tap';
 end;
end;

{===============================================================================
 Several recordings of the same tape, combined
===============================================================================}
type
 TChunk = record
  At,Len : Integer; //The whole TZX block
  Id     : Byte;
  DataAt,
  DataLen: Integer; //Its data (0x10/0x11)
  Good   : Boolean;
 end;
 TChunks = array of TChunk;

//Is the data of a block right (Spectrum checksum, or the CRC of each CPC segment)?
function BlockGood(const t: TAudioBytes;at,len: Integer;cpc: Boolean): Boolean;
var x,k: Integer; chk: Byte;
begin
 if cpc then
 begin
  //Sync byte, whole 256 byte segments with their CRC, then a short trailer:
  //a block cut short by a drop-out does not end on a segment
  Result:=(len>=259)and(((len-1)mod 258)<=8);
  if not Result then exit;
  x:=at+1;
  while x+258<=at+len do
  begin
   if CPCSegCRC(t,x,256)<>(t[x+256]shl 8 OR t[x+257]) then exit(False);
   inc(x,258);
  end;
 end
 else
 begin
  chk:=0;
  for k:=at to at+len-1 do chk:=chk XOR t[k];
  Result:=(len>0)and(chk=0);
 end;
end;

//The blocks of a TZX made by MakeTZX
function Chunks(const t: TAudioBytes;cpc: Boolean): TChunks;
var p,n,len: Integer;
begin
 Result:=nil;
 n:=0;
 p:=10;
 while p<Length(t) do
 begin
  case t[p] of
   $10: len:=5+RdLE(t,p+3,2);
   $11: len:=19+RdLE(t,p+16,3);
   $13: len:=2+t[p+1]*2;
   $20: len:=3;
   $30: len:=2+t[p+1];
  else break;
  end;
  SetLength(Result,n+1);
  Result[n].At:=p; Result[n].Len:=Min(len,Length(t)-p); Result[n].Id:=t[p];
  Result[n].DataAt:=0; Result[n].DataLen:=0; Result[n].Good:=True;
  if t[p]=$10 then begin Result[n].DataAt:=p+5; Result[n].DataLen:=len-5; end;
  if t[p]=$11 then begin Result[n].DataAt:=p+19; Result[n].DataLen:=len-19; end;
  if Result[n].DataAt>0 then
   Result[n].Good:=(Result[n].DataAt+Result[n].DataLen<=Length(t))
               and BlockGood(t,Result[n].DataAt,Result[n].DataLen,cpc);
  inc(n);
  inc(p,len);
 end;
end;

{-------------------------------------------------------------------------------
Two recordings of a Spectrum/CPC tape made into one: their data blocks are
lined up (as two texts are compared: same first byte and length, or the same
first byte where one of them is damaged), each pair gives its good copy, and a
good block that only one has (the other lost it in a drop-out) is kept too.
What a damaged block left behind (pulses kept as they are) goes with it.
-------------------------------------------------------------------------------}
function Merge2(const A,B: TAudioBytes;cpc: Boolean;var fixed,added: Integer): TAudioBytes;
var
 ca,cb     : TChunks;
 da,db     : array of Integer;   //The data blocks of each (index into ca/cb)
 na,nb,i,j,z,k: Integer;
 sc        : array of array of Integer;
 pairOf    : array of Integer;   //For each data block of A, its pair in B (-1)
 extraBefore: array of array of Integer; //Blocks only B has, before each of A's
 O         : TByteOut;
 skipraw   : Boolean;
 bi        : Integer;
 function FlagA(x: Integer): Integer; begin Result:=A[ca[da[x]].DataAt]; end;
 function FlagB(x: Integer): Integer; begin Result:=B[cb[db[x]].DataAt]; end;
 function Score(x,y: Integer): Integer;
 begin
  Result:=-1000;
  if FlagA(x)<>FlagB(y) then exit;
  if ca[da[x]].DataLen=cb[db[y]].DataLen then Result:=3
  else if(not ca[da[x]].Good)or(not cb[db[y]].Good)then Result:=1;
 end;
 procedure Put(const T: TAudioBytes;const C: TChunk);
 var q: Integer;
 begin
  for q:=C.At to C.At+C.Len-1 do BOPut(O,T[q]);
 end;
begin
 ca:=Chunks(A,cpc); cb:=Chunks(B,cpc);
 da:=nil; db:=nil;
 for i:=0 to Length(ca)-1 do if ca[i].DataAt>0 then begin SetLength(da,Length(da)+1); da[High(da)]:=i; end;
 for i:=0 to Length(cb)-1 do if cb[i].DataAt>0 then begin SetLength(db,Length(db)+1); db[High(db)]:=i; end;
 na:=Length(da); nb:=Length(db);
 //Line them up
 SetLength(sc,na+1,nb+1);
 for i:=0 to na do sc[i][0]:=-i;
 for j:=0 to nb do sc[0][j]:=-j;
 for i:=1 to na do
  for j:=1 to nb do
  begin
   sc[i][j]:=Max(sc[i-1][j]-1,sc[i][j-1]-1);
   sc[i][j]:=Max(sc[i][j],sc[i-1][j-1]+Score(i-1,j-1));
  end;
 SetLength(pairOf,na);
 SetLength(extraBefore,na+1);
 for i:=0 to na-1 do pairOf[i]:=-1;
 i:=na; j:=nb;
 while(i>0)or(j>0)do
  if(i>0)and(j>0)and(sc[i][j]=sc[i-1][j-1]+Score(i-1,j-1))and(Score(i-1,j-1)>0)then
  begin
   pairOf[i-1]:=j-1;
   dec(i); dec(j);
  end
  else if(i>0)and((j=0)or(sc[i][j]=sc[i-1][j]-1))then dec(i)
  else
  begin
   //Only B has it: before A's block i
   SetLength(extraBefore[i],Length(extraBefore[i])+1);
   extraBefore[i][High(extraBefore[i])]:=j-1;
   dec(j);
  end;
 //Put it together
 O.B:=nil; O.N:=0;
 for z:=0 to 9 do BOPut(O,A[z]);
 skipraw:=False;
 bi:=0; //Data blocks of A seen so far
 for i:=0 to Length(ca)-1 do
 begin
  if(ca[i].Id=$13)and skipraw then continue;
  skipraw:=False;
  if ca[i].DataAt=0 then begin Put(A,ca[i]); continue; end;
  //Good blocks that only B has, before this one (they were lost in A)
  for k:=High(extraBefore[bi]) downto 0 do
   if cb[db[extraBefore[bi][k]]].Good then begin Put(B,cb[db[extraBefore[bi][k]]]); inc(added); end;
  if(not ca[i].Good)and(pairOf[bi]>=0)and cb[db[pairOf[bi]]].Good then
  begin
   Put(B,cb[db[pairOf[bi]]]);
   inc(fixed);
   skipraw:=True;
  end
  else Put(A,ca[i]);
  inc(bi);
 end;
 //Good blocks at the end that only B has
 for k:=High(extraBefore[na]) downto 0 do
  if cb[db[extraBefore[na][k]]].Good then begin Put(B,cb[db[extraBefore[na][k]]]); inc(added); end;
 SetLength(O.B,O.N);
 Result:=O.B;
end;

function MergeTZX(const tapes: array of TAudioBytes;cpc: Boolean;
                  var fixed,stillbad: Integer): TAudioBytes;
var r,added,z: Integer; C: TChunks;
begin
 fixed:=0; stillbad:=0; added:=0;
 Result:=nil;
 if Length(tapes)=0 then exit;
 Result:=Copy(tapes[0]);
 for r:=1 to Length(tapes)-1 do Result:=Merge2(Result,tapes[r],cpc,fixed,added);
 inc(fixed,added);
 C:=Chunks(Result,cpc);
 for z:=0 to Length(C)-1 do if(C[z].DataAt>0)and not C[z].Good then inc(stillbad);
end;

