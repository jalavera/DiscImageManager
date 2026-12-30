unit TapeAudio;

{-------------------------------------------------------------------------------
Tapes as sound, and sound as tapes.

 - Reading and writing WAV (PCM 8/16/24/32 bit, float) and FLAC (own decoder
   and encoder: no library needed), as one channel of 16 bit samples.
 - Turning a tape into sound: a Commodore .tap (C64, VIC-20, C16/Plus4), or a
   TZX/CDT/Spectrum .tap (all the TZX blocks that make sound).
 - Turning sound into a tape: the edges of the signal are found (a Schmitt
   trigger whose levels follow the loudness of the signal), then
    - Commodore: every wave goes into a .tap as it is (so turbo loaders are
      kept too); DIM then finds the files in it.
    - Spectrum and Amstrad CPC: the blocks that have a pilot tone, sync and data
      are read as standard (0x10) or turbo (0x11) TZX blocks, with the timings
      measured; what is not recognised can be kept as a direct recording (0x15)
      so that nothing is lost.
-------------------------------------------------------------------------------}

{$MODE objFPC}{$H+}

interface

uses
 Classes, SysUtils, Math, md5, zstream, XZ;

type
 TAudioSamples = array of SmallInt;
 TAudio = record
  Rate   : Integer;        //Samples per second
  Samples: TAudioSamples;  //One channel
 end;
 TAudioBytes = TBytes;
 //A stretch of the tape signal: a level held for a time (in clock cycles)
 TTapeLevel = (tlLow,tlHigh,tlSilent);
 TTapeSpan = record
  Level: TTapeLevel;
  Len  : Double;
 end;
 TTapeSpans = array of TTapeSpan;
 //What sound is turned into
 TAudioTarget = (atC64,atVIC20,atC16,atSpectrum,atCPC,atAcorn,atMSX,atDragon);
 //What was found in the sound
 TAudioReport = record
  Blocks  : Integer; //Blocks recognised (Spectrum/CPC), or pulses (Commodore)
  BadSums : Integer; //Of those, with a wrong checksum or CRC
  Raw     : Integer; //Stretches kept as direct recordings
  Seconds : Double;  //Length of the sound
 end;

//Sound files
function AudioLoad(const filename: String;var A: TAudio;var err: String): Boolean;
function AudioSaveWAV(const filename: String;const A: TAudio;bits: Integer=16): Boolean;
function AudioSaveFLAC(const filename: String;const A: TAudio): Boolean;
function AudioSave(const filename: String;const A: TAudio;bits: Integer=16): Boolean;
function AudioFileName(const filename,ending: String): String;

//Tapes into sound
function TapeSpansCBM(const tap: TAudioBytes;var clock: Double): TTapeSpans;
function TapeSpansTZX(const tzx: TAudioBytes;spectrumtap: Boolean): TTapeSpans;
function SpansToAudio(const S: TTapeSpans;clock: Double;rate: Integer): TAudio;
function TapeToAudio(const tape: TAudioBytes;rate: Integer;var A: TAudio): Boolean;

//Sound into tapes
function AudioToTape(const A: TAudio;target: TAudioTarget;ntsc,keepraw: Boolean;
                     var tape: TAudioBytes;var rep: TAudioReport): Boolean;
function AudioTargetExt(target: TAudioTarget): String;
//Several recordings of a Spectrum/CPC tape: damaged blocks taken from the others
function MergeTZX(const tapes: array of TAudioBytes;cpc: Boolean;
                  var fixed,stillbad: Integer): TAudioBytes;

implementation

{===============================================================================
 Little helpers
===============================================================================}
function Clamp16(v: Double): SmallInt;
begin
 if v>32767 then Result:=32767 else
 if v<-32768 then Result:=-32768 else Result:=Round(v);
end;

function ReadFileBytes(const filename: String;var b: TAudioBytes): Boolean;
var F: TFileStream;
begin
 Result:=False;
 b:=nil;
 try
  F:=TFileStream.Create(filename,fmOpenRead OR fmShareDenyNone);
  try
   SetLength(b,F.Size);
   if Length(b)>0 then F.ReadBuffer(b[0],Length(b));
   Result:=True;
  finally
   F.Free;
  end;
 except
  Result:=False;
 end;
end;

function WriteFileBytes(const filename: String;const b: TAudioBytes;len: Integer): Boolean;
var F: TFileStream;
begin
 Result:=False;
 try
  F:=TFileStream.Create(filename,fmCreate OR fmShareDenyNone);
  try
   if len>0 then F.WriteBuffer(b[0],len);
   Result:=True;
  finally
   F.Free;
  end;
 except
  Result:=False;
 end;
end;

//A growing byte buffer
type
 TByteOut = record
  B: TAudioBytes;
  N: Integer;
 end;

procedure BOPut(var O: TByteOut;v: Byte);
begin
 if O.N>=Length(O.B) then SetLength(O.B,O.N*2+65536);
 O.B[O.N]:=v;
 inc(O.N);
end;

procedure BOPut16(var O: TByteOut;v: Cardinal);
begin
 BOPut(O,v AND $FF); BOPut(O,(v shr 8)AND $FF);
end;

procedure BOPut24(var O: TByteOut;v: Cardinal);
begin
 BOPut16(O,v AND $FFFF); BOPut(O,(v shr 16)AND $FF);
end;

procedure BOPut32(var O: TByteOut;v: Cardinal);
begin
 BOPut16(O,v AND $FFFF); BOPut16(O,(v shr 16)AND $FFFF);
end;

procedure BOStr(var O: TByteOut;const s: String);
var i: Integer;
begin
 for i:=1 to Length(s) do BOPut(O,Ord(s[i]));
end;

function RdLE(const b: TAudioBytes;p,n: Integer): Cardinal;
var i: Integer;
begin
 Result:=0;
 for i:=n-1 downto 0 do
  if p+i<Length(b) then Result:=(Result shl 8)OR b[p+i] else Result:=Result shl 8;
end;

{===============================================================================
 WAV
===============================================================================}
function WAVLoad(const b: TAudioBytes;var A: TAudio;var err: String): Boolean;
var
 p,clen,fmt,ch,bits,align,dpos,dlen,n,i,c,frames: Integer;
 v   : Int64;
 sum : Double;
 fv  : Single;
 dv  : Double;
 lw  : Cardinal;
 q   : QWord;
begin
 Result:=False;
 A.Samples:=nil;
 A.Rate:=0;
 fmt:=0; ch:=0; bits:=0; align:=0; dpos:=-1; dlen:=0;
 p:=12;
 while p+8<=Length(b) do
 begin
  clen:=Integer(RdLE(b,p+4,4));
  if(b[p]=Ord('f'))and(b[p+1]=Ord('m'))and(b[p+2]=Ord('t'))then
  begin
   fmt :=RdLE(b,p+8,2);
   ch  :=RdLE(b,p+10,2);
   A.Rate:=RdLE(b,p+12,4);
   align:=RdLE(b,p+20,2);
   bits:=RdLE(b,p+22,2);
   if(fmt=$FFFE)and(clen>=26)then fmt:=RdLE(b,p+32,2); //Extensible: the sub format
  end;
  if(b[p]=Ord('d'))and(b[p+1]=Ord('a'))and(b[p+2]=Ord('t'))and(b[p+3]=Ord('a'))then
  begin
   dpos:=p+8;
   dlen:=clen;
   //(recorders that never finished the file leave 0 or too much here)
   if(dlen<=0)or(dpos+dlen>Length(b))then dlen:=Length(b)-dpos;
   break;
  end;
  if clen<0 then break;
  p:=p+8+clen+(clen AND 1);
 end;
 if(dpos<0)or(ch<1)or(A.Rate<1000)then begin err:='not a usable WAV file'; exit; end;
 if not(((fmt=1)and(bits in[8,16,24,32]))or((fmt=3)and(bits in[32,64])))then
 begin
  err:='WAV format not supported (PCM 8/16/24/32 bit or float only)';
  exit;
 end;
 if align<ch*(bits div 8) then align:=ch*(bits div 8);
 frames:=dlen div align;
 SetLength(A.Samples,frames);
 for n:=0 to frames-1 do
 begin
  sum:=0;
  for c:=0 to ch-1 do
  begin
   i:=dpos+n*align+c*(bits div 8);
   if fmt=3 then
   begin
    if bits=32 then
    begin
     lw:=RdLE(b,i,4);
     Move(lw,fv,4);
     dv:=fv;
    end
    else
    begin
     q:=QWord(RdLE(b,i,4))OR(QWord(RdLE(b,i+4,4))shl 32);
     Move(q,dv,8);
    end;
    if IsNan(dv) then dv:=0;
    sum:=sum+dv*32767;
   end
   else
    case bits of
     8 : sum:=sum+(b[i]-128)*256;
     16: sum:=sum+SmallInt(RdLE(b,i,2));
     24: begin v:=RdLE(b,i,3); if v>=$800000 then v:=v-$1000000; sum:=sum+v/256; end;
     32: sum:=sum+LongInt(RdLE(b,i,4))/65536;
    end;
  end;
  A.Samples[n]:=Clamp16(sum/ch);
 end;
 Result:=True;
end;

function AudioSaveWAV(const filename: String;const A: TAudio;bits: Integer=16): Boolean;
var
 O: TByteOut;
 n,i: Integer;
begin
 if bits<>8 then bits:=16;
 O.B:=nil; O.N:=0;
 n:=Length(A.Samples)*(bits div 8);
 BOStr(O,'RIFF'); BOPut32(O,36+n+(n AND 1)); BOStr(O,'WAVE');
 BOStr(O,'fmt '); BOPut32(O,16); BOPut16(O,1); BOPut16(O,1);
 BOPut32(O,A.Rate); BOPut32(O,A.Rate*(bits div 8)); BOPut16(O,bits div 8); BOPut16(O,bits);
 BOStr(O,'data'); BOPut32(O,n);
 SetLength(O.B,O.N+n+1);
 for i:=0 to Length(A.Samples)-1 do
  if bits=8 then BOPut(O,(A.Samples[i]div 256)+128)
  else BOPut16(O,Word(A.Samples[i]));
 if(n AND 1)=1 then BOPut(O,0);
 Result:=WriteFileBytes(filename,O.B,O.N);
end;

{===============================================================================
 FLAC: bits
===============================================================================}
type
 TBitIn = record
  B  : TAudioBytes;
  Pos: Int64;  //In bits
  Len: Int64;  //In bits
 end;

function BIRead(var R: TBitIn;n: Integer): Cardinal;
var i: Integer; byt: Int64;
begin
 Result:=0;
 for i:=1 to n do
 begin
  byt:=R.Pos shr 3;
  Result:=Result shl 1;
  if byt<Length(R.B) then
   Result:=Result OR((R.B[byt]shr(7-(R.Pos AND 7)))AND 1);
  inc(R.Pos);
 end;
end;

function BIReadSigned(var R: TBitIn;n: Integer): LongInt;
var u: Cardinal;
begin
 if n=0 then exit(0);
 u:=BIRead(R,n);
 if(n<32)and((u shr(n-1))AND 1=1)then Result:=LongInt(u)-(LongInt(1)shl n)
 else Result:=LongInt(u);
end;

function BIUnary(var R: TBitIn): Cardinal;
var byt: Int64;
begin
 Result:=0;
 while R.Pos<R.Len do
 begin
  //Fast path: a whole zero byte
  if((R.Pos AND 7)=0)then
  begin
   byt:=R.Pos shr 3;
   if(byt<Length(R.B))and(R.B[byt]=0)then
   begin
    inc(Result,8);
    inc(R.Pos,8);
    continue;
   end;
  end;
  if BIRead(R,1)=1 then exit;
  inc(Result);
 end;
end;

procedure BIAlign(var R: TBitIn);
begin
 R.Pos:=(R.Pos+7)AND not Int64(7);
end;

type
 TBitOut = record
  O  : TByteOut;
  Acc: Cardinal;
  NB : Integer;
 end;

procedure BWrite(var W: TBitOut;v: Cardinal;n: Integer);
var i: Integer;
begin
 for i:=n-1 downto 0 do
 begin
  W.Acc:=(W.Acc shl 1)OR((v shr i)AND 1);
  inc(W.NB);
  if W.NB=8 then
  begin
   BOPut(W.O,W.Acc AND $FF);
   W.Acc:=0;
   W.NB:=0;
  end;
 end;
end;

procedure BWriteSigned(var W: TBitOut;v: LongInt;n: Integer);
begin
 BWrite(W,Cardinal(v)AND(Cardinal($FFFFFFFF)shr(32-n)),n);
end;

procedure BUnary(var W: TBitOut;q: Cardinal);
begin
 while q>=16 do begin BWrite(W,0,16); dec(q,16); end;
 BWrite(W,1,q+1);
end;

procedure BAlign(var W: TBitOut);
begin
 if W.NB>0 then BWrite(W,0,8-W.NB);
end;

//CRC-8 (poly 7) and CRC-16 (poly $8005) of FLAC frames
function CRC8(const b: TAudioBytes;from,len: Integer): Byte;
var i,k: Integer; c: Byte;
begin
 c:=0;
 for i:=from to from+len-1 do
 begin
  c:=c XOR b[i];
  for k:=1 to 8 do
   if(c AND $80)<>0 then c:=((c shl 1)XOR 7)AND $FF else c:=(c shl 1)AND $FF;
 end;
 Result:=c;
end;

function CRC16(const b: TAudioBytes;from,len: Integer): Word;
var i,k: Integer; c: Word;
begin
 c:=0;
 for i:=from to from+len-1 do
 begin
  c:=c XOR(Word(b[i])shl 8);
  for k:=1 to 8 do
   if(c AND $8000)<>0 then c:=Word((c shl 1)XOR $8005) else c:=Word(c shl 1);
 end;
 Result:=c;
end;

{===============================================================================
 FLAC: decoder (everything the format allows: fixed and LPC predictors, all
 channel layouts, any bit depth; the channels are mixed into one)
===============================================================================}
function FLACLoad(const b: TAudioBytes;var A: TAudio;var err: String): Boolean;
type
 TI64 = array of Int64;
var
 R          : TBitIn;
 last       : Boolean;
 btype,blen : Integer;
 bps,chans  : Integer;
 total      : Int64;
 outn       : Integer;
 ch         : array of TI64;
 sync,bsc,src,chassign,ssc,fbps,bs,sr,nch,c,i,j: Integer;
 hdrstart   : Int64;
 x          : Cardinal;
 sum        : Double;
 scale      : Double;
 mid        : Int64;
 function ReadSubframe(var s: TI64;n,sbps: Integer): Boolean;
 var
  typ,order,wasted,prec,shift,k,part,porder,param,np,cnt,e,idx,st: Integer;
  coef: array[0..31] of Int64;
  acc : Int64;
  u   : Cardinal;
  q   : Cardinal;
 begin
  Result:=False;
  SetLength(s,n);
  if BIRead(R,1)<>0 then exit;
  typ:=BIRead(R,6);
  wasted:=0;
  if BIRead(R,1)=1 then
  begin
   wasted:=1+BIUnary(R);
   dec(sbps,wasted);
  end;
  order:=0;
  if typ=0 then //Constant
  begin
   acc:=BIReadSigned(R,sbps);
   for k:=0 to n-1 do s[k]:=acc;
  end
  else if typ=1 then //Verbatim
  begin
   for k:=0 to n-1 do s[k]:=BIReadSigned(R,sbps);
  end
  else if(typ>=8)and(typ<=12)or(typ>=32)then
  begin
   if typ>=32 then order:=typ-31 else order:=typ-8;
   if order>n then exit;
   for k:=0 to order-1 do s[k]:=BIReadSigned(R,sbps);
   prec:=0; shift:=0;
   if typ>=32 then
   begin
    prec:=BIRead(R,4)+1;
    if prec=16 then exit;
    shift:=BIReadSigned(R,5);
    if shift<0 then shift:=0;
    for k:=0 to order-1 do coef[k]:=BIReadSigned(R,prec);
   end;
   //The residual
   e:=BIRead(R,2);
   if e>1 then exit;
   porder:=BIRead(R,4);
   np:=1 shl porder;
   idx:=order;
   for part:=0 to np-1 do
   begin
    if e=0 then param:=BIRead(R,4) else param:=BIRead(R,5);
    if part=0 then cnt:=(n shr porder)-order else cnt:=n shr porder;
    if cnt<0 then exit;
    if((e=0)and(param=15))or((e=1)and(param=31))then //Escape: plain numbers
    begin
     param:=BIRead(R,5);
     for k:=1 to cnt do
     begin
      s[idx]:=BIReadSigned(R,param);
      inc(idx);
     end;
    end
    else
     for k:=1 to cnt do
     begin
      q:=BIUnary(R);
      u:=(q shl param)OR BIRead(R,param);
      if(u AND 1)=1 then s[idx]:=-Int64(u shr 1)-1 else s[idx]:=u shr 1;
      inc(idx);
     end;
   end;
   //Restore the signal from the residual
   if typ>=32 then
   begin
    for k:=order to n-1 do
    begin
     acc:=0;
     for st:=0 to order-1 do acc:=acc+coef[st]*s[k-1-st];
     s[k]:=s[k]+SarInt64(acc,shift);
    end;
   end
   else
    case order of
     1: for k:=1 to n-1 do s[k]:=s[k]+s[k-1];
     2: for k:=2 to n-1 do s[k]:=s[k]+2*s[k-1]-s[k-2];
     3: for k:=3 to n-1 do s[k]:=s[k]+3*s[k-1]-3*s[k-2]+s[k-3];
     4: for k:=4 to n-1 do s[k]:=s[k]+4*s[k-1]-6*s[k-2]+4*s[k-3]-s[k-4];
    end;
  end
  else exit; //Reserved
  if wasted>0 then
   for k:=0 to n-1 do s[k]:=s[k]shl wasted;
  Result:=True;
 end;
begin
 Result:=False;
 A.Samples:=nil;
 A.Rate:=0;
 R.B:=b;
 R.Len:=Int64(Length(b))*8;
 R.Pos:=32; //'fLaC'
 bps:=16; chans:=1; total:=0;
 //Metadata blocks
 repeat
  last:=BIRead(R,1)=1;
  btype:=BIRead(R,7);
  blen:=BIRead(R,24);
  if btype=0 then //STREAMINFO
  begin
   BIRead(R,16); BIRead(R,16); BIRead(R,24); BIRead(R,24);
   A.Rate:=BIRead(R,20);
   chans:=BIRead(R,3)+1;
   bps:=BIRead(R,5)+1;
   total:=Int64(BIRead(R,4))shl 32;
   total:=total OR BIRead(R,32);
   R.Pos:=R.Pos+128; //MD5
  end
  else R.Pos:=R.Pos+Int64(blen)*8;
 until last or(R.Pos>=R.Len);
 if A.Rate<1000 then begin err:='not a usable FLAC file'; exit; end;
 if total>0 then SetLength(A.Samples,total) else SetLength(A.Samples,1 shl 20);
 outn:=0;
 scale:=1;
 if bps>16 then scale:=1/(Int64(1)shl(bps-16));
 if bps<16 then scale:=Int64(1)shl(16-bps);
 SetLength(ch,8);
 //Frames
 while R.Pos+32<R.Len do
 begin
  BIAlign(R);
  hdrstart:=R.Pos;
  sync:=BIRead(R,14);
  if sync<>$3FFE then
  begin
   //Lost: look for the next frame
   R.Pos:=hdrstart+8;
   continue;
  end;
  BIRead(R,1); BIRead(R,1); //Reserved, blocking strategy
  bsc:=BIRead(R,4);
  src:=BIRead(R,4);
  chassign:=BIRead(R,4);
  ssc:=BIRead(R,3);
  BIRead(R,1);
  //Frame/sample number, UTF-8 style
  x:=BIRead(R,8);
  j:=0;
  if(x AND $80)<>0 then
  begin
   while(x AND $40)<>0 do begin inc(j); x:=(x shl 1)AND $FF; end;
   for i:=1 to j do BIRead(R,8);
  end;
  case bsc of
   1: bs:=192;
   2..5: bs:=576 shl(bsc-2);
   6: bs:=BIRead(R,8)+1;
   7: bs:=BIRead(R,16)+1;
   8..15: bs:=256 shl(bsc-8);
  else begin R.Pos:=hdrstart+8; continue; end;
  end;
  sr:=A.Rate;
  case src of
   12: sr:=BIRead(R,8)*1000;
   13: sr:=BIRead(R,16);
   14: sr:=BIRead(R,16)*10;
  end;
  if sr=0 then; //(the stream's rate is used)
  case ssc of
   1: fbps:=8; 2: fbps:=12; 4: fbps:=16; 5: fbps:=20; 6: fbps:=24; 7: fbps:=32;
  else fbps:=bps;
  end;
  BIRead(R,8); //CRC-8 of the header (not checked: a bad frame shows anyway)
  if chassign<8 then nch:=chassign+1 else if chassign<=10 then nch:=2
  else begin R.Pos:=hdrstart+8; continue; end;
  for c:=0 to nch-1 do
  begin
   j:=fbps;
   //The side channel has one bit more
   if((chassign=8)and(c=1))or((chassign=9)and(c=0))or((chassign=10)and(c=1))then inc(j);
   if not ReadSubframe(ch[c],bs,j) then
   begin
    err:='damaged FLAC frame';
    if outn=0 then exit;
    SetLength(A.Samples,outn);
    Result:=True;
    exit;
   end;
  end;
  //Undo the stereo decorrelation
  case chassign of
   8 : for i:=0 to bs-1 do ch[1][i]:=ch[0][i]-ch[1][i];               //left/side
   9 : for i:=0 to bs-1 do ch[0][i]:=ch[0][i]+ch[1][i];               //side/right
   10: for i:=0 to bs-1 do                                            //mid/side
       begin
        mid:=(ch[0][i]shl 1)OR(ch[1][i]AND 1);
        ch[0][i]:=SarInt64(mid+ch[1][i],1);
        ch[1][i]:=SarInt64(mid-ch[1][i],1);
       end;
  end;
  BIAlign(R);
  BIRead(R,16); //CRC-16
  if outn+bs>Length(A.Samples) then SetLength(A.Samples,(outn+bs)*2);
  for i:=0 to bs-1 do
  begin
   sum:=0;
   for c:=0 to nch-1 do sum:=sum+ch[c][i];
   A.Samples[outn]:=Clamp16(sum/nch*scale);
   inc(outn);
  end;
 end;
 SetLength(A.Samples,outn);
 Result:=outn>0;
 if not Result then err:='no sound in the FLAC file';
end;

{===============================================================================
 FLAC: encoder (one channel, 16 bit; fixed predictors, which suit the square
 waves of a tape very well, and silence as constant subframes)
===============================================================================}
function AudioSaveFLAC(const filename: String;const A: TAudio): Boolean;
const
 BS = 4096;
var
 W        : TBitOut;
 n,start,i,k,order,best,bestorder,porder,bestp,np,part,cnt,par,idx: Integer;
 res      : array[0..4] of array of LongInt;
 bits     : Int64;
 bestbits : Int64;
 cost     : Int64;
 params   : array[0..63] of Integer;
 fine     : array[0..63] of Int64;
 sumabs   : Int64;
 u        : Cardinal;
 allsame  : Boolean;
 framestart,minfs,maxfs,fs: Integer;
 md       : TMDContext;
 dig      : TMDDigest;
 tmp      : array[0..1] of Byte;
 hdr      : TAudioBytes;
 frameno  : Cardinal;
 //Bits for count numbers adding up to sum (folded to unsigned), and the best
 //Rice parameter for them: an estimate, which is enough to choose
 function RiceCost(sum: Int64;count: Integer;var p: Integer): Int64;
 var pp: Integer; c: Int64;
 begin
  Result:=High(Int64);
  p:=0;
  for pp:=0 to 14 do
  begin
   c:=Int64(count)*(pp+1)+(sum shr pp);
   if c<Result then begin Result:=c; p:=pp; end;
  end;
  inc(Result,4);
 end;
 procedure PutUTF8(v: Cardinal);
 begin
  if v<$80 then BWrite(W,v,8)
  else if v<$800 then begin BWrite(W,$C0 OR(v shr 6),8); BWrite(W,$80 OR(v AND $3F),8); end
  else if v<$10000 then
  begin
   BWrite(W,$E0 OR(v shr 12),8); BWrite(W,$80 OR((v shr 6)AND $3F),8);
   BWrite(W,$80 OR(v AND $3F),8);
  end
  else if v<$200000 then
  begin
   BWrite(W,$F0 OR(v shr 18),8); BWrite(W,$80 OR((v shr 12)AND $3F),8);
   BWrite(W,$80 OR((v shr 6)AND $3F),8); BWrite(W,$80 OR(v AND $3F),8);
  end
  else
  begin
   BWrite(W,$F8 OR(v shr 24),8); BWrite(W,$80 OR((v shr 18)AND $3F),8);
   BWrite(W,$80 OR((v shr 12)AND $3F),8); BWrite(W,$80 OR((v shr 6)AND $3F),8);
   BWrite(W,$80 OR(v AND $3F),8);
  end;
 end;
begin
 W.O.B:=nil; W.O.N:=0; W.Acc:=0; W.NB:=0;
 //Header and STREAMINFO (sizes and MD5 filled in at the end)
 BOStr(W.O,'fLaC');
 BOPut(W.O,$80); BOPut(W.O,0); BOPut(W.O,0); BOPut(W.O,34);
 for i:=1 to 34 do BOPut(W.O,0);
 for k:=0 to 4 do SetLength(res[k],BS);
 minfs:=MaxInt; maxfs:=0;
 MD5Init(md);
 frameno:=0;
 start:=0;
 while start<Length(A.Samples) do
 begin
  n:=Length(A.Samples)-start;
  if n>BS then n:=BS;
  for i:=0 to n-1 do
  begin
   tmp[0]:=Word(A.Samples[start+i])AND $FF;
   tmp[1]:=Word(A.Samples[start+i])shr 8;
   MD5Update(md,tmp,2);
  end;
  framestart:=W.O.N;
  //Frame header
  BWrite(W,$3FFE,14); BWrite(W,0,1); BWrite(W,0,1);
  if n=BS then BWrite(W,12,4) else BWrite(W,7,4); //4096, or 16 bit size at the end
  BWrite(W,0,4);   //Rate from STREAMINFO
  BWrite(W,0,4);   //Mono
  BWrite(W,4,3);   //16 bit
  BWrite(W,0,1);
  PutUTF8(frameno);
  if n<>BS then BWrite(W,n-1,16);
  BOPut(W.O,0); //(placeholder for the CRC-8, the header is whole bytes)
  W.O.B[W.O.N-1]:=CRC8(W.O.B,framestart,W.O.N-1-framestart);
  //Subframe
  allsame:=True;
  for i:=1 to n-1 do if A.Samples[start+i]<>A.Samples[start] then begin allsame:=False; break; end;
  if allsame then
  begin
   BWrite(W,0,1); BWrite(W,0,6); BWrite(W,0,1);
   BWriteSigned(W,A.Samples[start],16);
  end
  else
  begin
   //Residuals of the fixed predictors, and the cheapest
   for i:=0 to n-1 do
   begin
    res[0][i]:=A.Samples[start+i];
    if i>=1 then res[1][i]:=res[0][i]-res[0][i-1];
    if i>=2 then res[2][i]:=res[1][i]-res[1][i-1];
    if i>=3 then res[3][i]:=res[2][i]-res[2][i-1];
    if i>=4 then res[4][i]:=res[3][i]-res[3][i-1];
   end;
   bestbits:=High(Int64); bestorder:=0; bestp:=0;
   for order:=0 to 4 do
   begin
    if order>=n then break;
    //Sums of the folded residuals in 64 fine partitions (the first samples,
    //which are kept as they are, count as 0)
    for part:=0 to 63 do fine[part]:=0;
    for i:=order to n-1 do
    begin
     if res[order][i]<0 then u:=Cardinal(-2*Int64(res[order][i])-1)
     else u:=Cardinal(2*res[order][i]);
     inc(fine[(i*64)div n],u);
    end;
    for porder:=0 to 6 do
    begin
     np:=1 shl porder;
     if(n<>BS)and(porder>0)then break; //(a short last block: one partition)
     if(n mod np)<>0 then break;
     if(n shr porder)<=order then break;
     bits:=Int64(order)*16;
     for part:=0 to np-1 do
     begin
      cost:=0;
      for k:=part*(64 div np) to (part+1)*(64 div np)-1 do inc(cost,fine[k]);
      if part=0 then cnt:=(n shr porder)-order else cnt:=n shr porder;
      bits:=bits+RiceCost(cost,cnt,par);
     end;
     if bits<bestbits then begin bestbits:=bits; bestorder:=order; bestp:=porder; end;
    end;
   end;
   //Verbatim if nothing is better
   if bestbits>=Int64(n)*16 then
   begin
    BWrite(W,0,1); BWrite(W,1,6); BWrite(W,0,1);
    for i:=0 to n-1 do BWriteSigned(W,A.Samples[start+i],16);
   end
   else
   begin
    order:=bestorder;
    BWrite(W,0,1); BWrite(W,8+order,6); BWrite(W,0,1);
    for i:=0 to order-1 do BWriteSigned(W,A.Samples[start+i],16);
    BWrite(W,0,2);        //Rice, 4 bit parameters
    BWrite(W,bestp,4);
    np:=1 shl bestp;
    for part:=0 to np-1 do
    begin
     if part=0 then begin idx:=order; cnt:=(n shr bestp)-order; end
     else begin idx:=part*(n shr bestp); cnt:=n shr bestp; end;
     sumabs:=0;
     for k:=idx to idx+cnt-1 do
      if res[order][k]<0 then inc(sumabs,-2*Int64(res[order][k])-1)
      else inc(sumabs,2*Int64(res[order][k]));
     RiceCost(sumabs,cnt,par);
     params[part]:=par;
     BWrite(W,par,4);
     for k:=idx to idx+cnt-1 do
     begin
      if res[order][k]<0 then u:=Cardinal(-2*Int64(res[order][k])-1)
      else u:=Cardinal(2*res[order][k]);
      BUnary(W,u shr par);
      if par>0 then BWrite(W,u AND((Cardinal(1)shl par)-1),par);
     end;
    end;
   end;
  end;
  BAlign(W);
  u:=CRC16(W.O.B,framestart,W.O.N-framestart);
  BOPut(W.O,u shr 8); BOPut(W.O,u AND $FF);
  fs:=W.O.N-framestart;
  if fs<minfs then minfs:=fs;
  if fs>maxfs then maxfs:=fs;
  inc(start,n);
  inc(frameno);
 end;
 MD5Final(md,dig);
 //Fill in STREAMINFO
 hdr:=W.O.B;
 i:=8;
 hdr[i]:=BS shr 8; hdr[i+1]:=BS AND $FF;                   //Min block size
 hdr[i+2]:=BS shr 8; hdr[i+3]:=BS AND $FF;                 //Max block size
 if maxfs=0 then minfs:=0;
 hdr[i+4]:=(minfs shr 16)AND $FF; hdr[i+5]:=(minfs shr 8)AND $FF; hdr[i+6]:=minfs AND $FF;
 hdr[i+7]:=(maxfs shr 16)AND $FF; hdr[i+8]:=(maxfs shr 8)AND $FF; hdr[i+9]:=maxfs AND $FF;
 //Rate (20 bits), channels-1 (3), bps-1 (5), total samples (36)
 hdr[i+10]:=(A.Rate shr 12)AND $FF;
 hdr[i+11]:=(A.Rate shr 4)AND $FF;
 hdr[i+12]:=((A.Rate AND $F)shl 4)OR(0 shl 1)OR((15 shr 4)AND 1);
 hdr[i+13]:=((15 AND $F)shl 4)OR((Int64(Length(A.Samples))shr 32)AND $F);
 hdr[i+14]:=(Length(A.Samples)shr 24)AND $FF;
 hdr[i+15]:=(Length(A.Samples)shr 16)AND $FF;
 hdr[i+16]:=(Length(A.Samples)shr 8)AND $FF;
 hdr[i+17]:=Length(A.Samples)AND $FF;
 for k:=0 to 15 do hdr[i+18+k]:=dig[k];
 Result:=WriteFileBytes(filename,hdr,W.O.N);
end;

{===============================================================================
 Sound files: by their content
===============================================================================}
function AudioLoad(const filename: String;var A: TAudio;var err: String): Boolean;
var b,x: TAudioBytes;
begin
 Result:=False;
 err:='';
 if not ReadFileBytes(filename,b) then begin err:='cannot read the file'; exit; end;
 //Compressed with xz (.wav.xz, .flac.xz): what is inside
 if IsXZ(b) then
 begin
  if not XZDecompress(b,x,err) then begin err:='xz: '+err; exit; end;
  b:=x;
 end;
 if(Length(b)>12)and(b[0]=Ord('R'))and(b[1]=Ord('I'))and(b[2]=Ord('F'))and(b[3]=Ord('F'))
 and(b[8]=Ord('W'))and(b[9]=Ord('A'))and(b[10]=Ord('V'))and(b[11]=Ord('E'))then
  Result:=WAVLoad(b,A,err)
 else
 if(Length(b)>42)and(b[0]=Ord('f'))and(b[1]=Ord('L'))and(b[2]=Ord('a'))and(b[3]=Ord('C'))then
  Result:=FLACLoad(b,A,err)
 else err:='only WAV and FLAC files (or those compressed with xz) can be read';
end;

//The sound file, by the name's ending: .wav, .flac, .wav.xz or .flac.xz (these
//compressed with xz as much as it can be)
function AudioSave(const filename: String;const A: TAudio;bits: Integer=16): Boolean;
var lname,tmp: String; b,x: TAudioBytes;
begin
 lname:=LowerCase(filename);
 if RightStr(lname,3)='.xz' then
 begin
  Result:=False;
  tmp:=GetTempFileName(GetTempDir,'dimxz');
  try
   if RightStr(lname,8)='.flac.xz' then Result:=AudioSaveFLAC(tmp,A)
   else Result:=AudioSaveWAV(tmp,A,bits);
   if Result then Result:=ReadFileBytes(tmp,b);
   if Result then Result:=XZCompress(b,x);
   if Result then Result:=WriteFileBytes(filename,x,Length(x));
  finally
   DeleteFile(tmp);
  end;
 end
 else if ExtractFileExt(lname)='.flac' then Result:=AudioSaveFLAC(filename,A)
 else Result:=AudioSaveWAV(filename,A,bits);
end;

//A name with the sound ending wanted (.wav, .flac, .wav.xz or .flac.xz) in place
//of any of these it has
function AudioFileName(const filename,ending: String): String;
const Ends: array[0..4] of String=('.wav.xz','.flac.xz','.wav','.flac','.xz');
var i: Integer;
begin
 Result:=filename;
 for i:=0 to High(Ends) do
  if LowerCase(RightStr(Result,Length(Ends[i])))=Ends[i] then
  begin
   Result:=LeftStr(Result,Length(Result)-Length(Ends[i]));
   break;
  end;
 Result:=Result+ending;
end;

{$I TapeAudioTape.inc}

end.
