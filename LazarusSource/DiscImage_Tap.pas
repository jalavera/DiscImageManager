//++++++++++++++++++ Commodore TAP files (raw tape recordings) +++++++++++++++++

{
A TAP holds the length of every pulse recorded from a tape. Read here:
 - files saved by the ROM of the VIC-20 and the C64 (TAP version 0 or 1, one
   value for each whole wave), and of the C16 and Plus/4 (version 2, one value
   for each half wave), both PRG and SEQ
 - files saved with Turbo Tape 64
Anything else on the tape (pauses, noise, other loaders) is kept, untouched, as
'raw' blocks: a tape can be changed without losing what is not understood.
Changed or new files are recorded as the ROM (or Turbo Tape) would do it.
}

const
 //The ROM's short, medium and long pulses, in cycles of each machine
 //(C16/Plus4: whole waves, each recorded as two equal half waves)
 TapCBM: array[0..2,0..2] of Cardinal=((384,528,688),   //C64
                                       (352,512,672),   //VIC-20
                                       (424,848,1696)); //C16, Plus/4
 //Thresholds, relative to the short pulse: short/medium, medium/long, longest
 TapSM : array[0..2] of Double=(1.19,1.23,1.5);
 TapML : array[0..2] of Double=(1.58,1.66,2.83);
 TapMax: array[0..2] of Double=(2.4,2.5,6.0);
 //Where a short pulse can be, in microseconds
 TapSMin: array[0..2] of Double=(220,200,300);
 TapSMax: array[0..2] of Double=(560,520,800);
 //Turbo Tape 64: a 0 and a 1, in cycles
 TTBit0 = 208;
 TTBit1 = 320;

{-------------------------------------------------------------------------------
Is this a TAP?
-------------------------------------------------------------------------------}
function TDiscImage.CDRIsTap: Boolean;
begin
 Result:=(GetMajorFormatNumber=diCommodore)and(GetMinorFormatNumber=6);
end;

function TDiscImage.ID_TAP: Boolean;
var
 sig: String='';
 i  : Integer=0;
begin
 Result:=False;
 if GetDataLength<$14 then exit;
 for i:=0 to 11 do sig:=sig+Chr(ReadByte(i));
 if(sig='C64-TAPE-RAW')or(sig='C16-TAPE-RAW')then
 begin
  ResetVariables;
  FFormat:=diCommodore<<4+6;
  Result:=True;
 end;
end;

{-------------------------------------------------------------------------------
The tape's machine (0 C64, 1 VIC-20, 2 C16/Plus4), video and version
-------------------------------------------------------------------------------}
function TDiscImage.TapPlatform: Byte;
begin
 Result:=0;
 if GetDataLength>=$14 then Result:=ReadByte($0D);
 if Result>2 then Result:=0; //(a PET is timed as a C64)
end;

function TDiscImage.TapNTSC: Boolean;
begin
 Result:=False;
 if GetDataLength>=$14 then Result:=ReadByte($0E)in[1,2];
end;

function TDiscImage.TapVersion: Byte;
begin
 Result:=1;
 if GetDataLength>=$14 then Result:=ReadByte($0C);
end;

function TDiscImage.TapClockHz: Integer;
begin
 if ZXIsTape then begin Result:=3500000; exit; end; //TZX T-states
 case TapPlatform of
  1: if TapNTSC then Result:=1022727 else Result:=1108405;
  2: if TapNTSC then Result:=894886  else Result:=886724;
 else if TapNTSC then Result:=1022730 else Result:=985248;
 end;
end;

function TDiscImage.TapMicroseconds(cyc: Cardinal): Double;
begin
 Result:=cyc*1000000.0/TapClockHz;
end;

{-------------------------------------------------------------------------------
The pulses of the tape: their length in cycles (a whole wave: a version 2 tape
has its two halves added) and where each one is in the file
-------------------------------------------------------------------------------}
procedure TDiscImage.TapPulseList;
var
 p,size: Cardinal;
 n     : Integer=0;
 v     : Byte;
 c     : Cardinal;
 at    : Cardinal;
 function One: Cardinal;
 var b: Byte;
 begin
  b:=ReadByte(p);
  inc(p);
  if b<>0 then Result:=b*8
  else
   if(v>=1)and(p+3<=size)then
   begin
    Result:=ReadByte(p)+ReadByte(p+1)shl 8+ReadByte(p+2)shl 16;
    inc(p,3);
   end
   else Result:=256*8;
 end;
begin
 FTapCyc :=nil;
 FTapPOfs:=nil;
 size:=GetDataLength;
 if size<=$14 then exit;
 v:=TapVersion;
 p:=$14;
 while p<size do
 begin
  at:=p;
  c:=One;
  if(v=2)and(p<size)then inc(c,One);
  if n>=Length(FTapCyc) then
  begin
   SetLength(FTapCyc,n*2+4096);
   SetLength(FTapPOfs,n*2+4096);
  end;
  FTapCyc[n] :=c;
  FTapPOfs[n]:=at;
  inc(n);
 end;
 SetLength(FTapCyc,n);
 SetLength(FTapPOfs,n);
end;

{-------------------------------------------------------------------------------
Find the blocks on the tape, and the files they make
-------------------------------------------------------------------------------}
procedure TDiscImage.TapDecode;
type
 TBools = array of Boolean;
var
 np      : Integer=0;
 pidx    : Integer=0;
 us      : array of Single=nil;
 blocks  : TTapBlockList=nil;
 a,e     : Integer;
 rawstart: Integer=0;
 B       : TTapBlock;
 mean    : Double=0;
 i,j,k   : Integer;
 ttthr   : Double;
 //What a pulse is, from the short one: 0 short, 1 medium, 2 long, 3 too long
 function Cls(u: Single;sref: Double): Integer;
 var r: Double;
 begin
  r:=u/sref;
  if r<TapSM[pidx] then Result:=0
  else if r<TapML[pidx] then Result:=1
  else if r<TapMax[pidx] then Result:=2
  else Result:=3;
 end;
 procedure Add(const X: TTapBlock);
 begin
  SetLength(blocks,Length(blocks)+1);
  blocks[Length(blocks)-1]:=X;
 end;
 function NewBlock(kind: Byte;p1,pn: Integer): TTapBlock;
 begin
  Result.kind  :=kind;
  Result.data  :=nil;
  Result.good  :=True;
  Result.copies:=0;
  Result.p1    :=p1;
  Result.pn    :=pn;
  Result.ofs   :=FTapPOfs[p1];
  if p1+pn<np then Result.len:=FTapPOfs[p1+pn]-Result.ofs
              else Result.len:=GetDataLength-Result.ofs;
  Result.raw   :=nil;
  Result.fileno:=-1;
 end;
 //Pulses that are not a block: a pause, if they are all long
 procedure Flush(upto: Integer);
 var x: Integer; pause: Boolean;
 begin
  if upto<=rawstart then exit;
  pause:=True;
  for x:=rawstart to upto-1 do if us[x]<1500 then pause:=False;
  if pause then Add(NewBlock(tbPause,rawstart,upto-rawstart))
           else Add(NewBlock(tbRaw,rawstart,upto-rawstart));
  rawstart:=upto;
 end;
 //A run of pulses of about the same length: its end, and their average
 function Leader(s: Integer;var en: Integer;var m: Double): Boolean;
 var sum: Double; n,x: Integer;
 begin
  en:=s;
  sum:=0;
  n:=0;
  m:=us[s];
  while(en<np)and(Abs(us[en]-m)<0.2*m)do
  begin
   sum:=sum+us[en];
   inc(n);
   inc(en);
   m:=sum/n;
  end;
  if en=s then en:=s+1;
  //The short pulse: from the end of the leader (the tape may change speed)
  if n>=32 then
  begin
   sum:=0;
   for x:=en-32 to en-1 do sum:=sum+us[x];
   m:=sum/32;
  end;
  Result:=(n>=32)and(m>=TapSMin[pidx])and(m<=TapSMax[pidx]);
 end;
 //A byte at p: 0..255, -1 end of data, -2 not a byte; bad: an error in it
 function CBMByte(var p: Integer;sref: Double;var bad: Boolean): Integer;
 var x,bit,par,v,ca,cb: Integer; ua,ub: Single;
 begin
  Result:=-2;
  bad:=False;
  if p+1>=np then exit;
  if Cls(us[p],sref)<>2 then exit;
  case Cls(us[p+1],sref) of
   0: begin Result:=-1; inc(p,2); exit; end; //Long, short: end of data
   1: ;                                      //Long, medium: a byte
  else exit;
  end;
  if p+19>=np then exit;
  v:=0;
  par:=1;
  for x:=0 to 8 do
  begin
   ua:=us[p+2+x*2];
   ub:=us[p+3+x*2];
   ca:=Cls(ua,sref);
   cb:=Cls(ub,sref);
   if(ca>1)or(cb>1)then exit; //A long one in the bits: lost the byte
   if ca=cb then bad:=True;
   //Which of the two is the shorter copes with uneven tape speed
   if ua<ub then bit:=0 else bit:=1;
   if x<8 then
   begin
    v:=v OR(bit shl x);
    par:=par XOR bit;
   end
   else if bit<>par then bad:=True;
  end;
  inc(p,20);
  Result:=v;
 end;
 //One copy of a block, from p (just after its leader)
 function CBMCopy(var p: Integer;sref: Double;var bytes: TDIByteArray;
                  var bads: TBools;var first: Boolean): Boolean;
 var q,v,n,x: Integer; bad: Boolean;
 begin
  bytes:=nil;
  bads:=nil;
  n:=0;
  q:=p;
  repeat
   v:=CBMByte(q,sref,bad);
   if v>=0 then
   begin
    SetLength(bytes,n+1);
    SetLength(bads,n+1);
    bytes[n]:=v;
    bads[n]:=bad;
    inc(n);
   end;
  until v<0;
  Result:=False;
  if n<11 then exit;
  //The countdown: $89..$81 for the first copy, $09..$01 for the repeat
  for x:=0 to 8 do
   if(bytes[x]AND $7F)<>9-x then exit;
  first:=(bytes[0]AND $80)<>0;
  p:=q;
  Result:=True;
 end;
 //A ROM block (one or two copies) after the leader that starts at s
 function TryCBM(s,en: Integer;sref: Double;var X: TTapBlock): Boolean;
 var
  p,q,e2,t : Integer;
  b1,b2    : TDIByteArray;
  d1,d2    : TBools;
  f1,f2    : Boolean;
  m2       : Double;
  two      : Boolean;
  chk      : Byte;
  y,n      : Integer;
  bad      : Boolean;
 begin
  Result:=False;
  p:=en;
  if not CBMCopy(p,sref,b1,d1,f1) then exit;
  //The repeat: its leader is just after (on a C16, after a medium pulse)
  two:=False;
  b2:=nil;
  d2:=nil;
  if f1 then
   for t:=0 to 2 do
    if(p+t<np)and(not two)then
     if Leader(p+t,e2,m2) then
     begin
      q:=e2;
      if CBMCopy(q,m2,b2,d2,f2) then
       if(not f2)and(Length(b2)=Length(b1))then
       begin
        two:=True;
        p:=q;
       end;
     end;
  //The trailer: the short pulses after it (on a C16, after a medium one)
  //(no more than a trailer has: any more are the next block's leader)
  if(pidx=2)and(p<np)and(Cls(us[p],sref)=1)then inc(p);
  t:=0;
  while(p<np)and(Cls(us[p],sref)=0)and(t<600)do begin inc(p); inc(t); end;
  //Too many: a trailer as the ROM makes it, and the rest to the next block
  if t=600 then
   if pidx=2 then dec(p,600-450) else dec(p,600-$4E);
  X:=NewBlock(tbCBMData,s,p-s);
  if two then X.copies:=2 else X.copies:=1;
  //The best of the two copies, byte by byte
  n:=Length(b1)-10;
  SetLength(X.data,n);
  bad:=False;
  chk:=0;
  for y:=0 to n do
  begin
   if(two)and(d1[9+y])and(not d2[9+y])then
   begin
    if y<n then X.data[y]:=b2[9+y];
    chk:=chk XOR b2[9+y];
   end
   else
   begin
    if y<n then X.data[y]:=b1[9+y];
    chk:=chk XOR b1[9+y];
    if d1[9+y] and((not two)or(d2[9+y]))then bad:=True;
   end;
  end;
  X.good:=(not bad)and(chk=0);
  //If they differ, the good copy wins
  if(two)and(not X.good)then
  begin
   chk:=0;
   bad:=False;
   for y:=9 to Length(b2)-1 do begin chk:=chk XOR b2[y]; if d2[y] then bad:=True; end;
   if(chk=0)and(not bad)then
   begin
    for y:=0 to n-1 do X.data[y]:=b2[9+y];
    X.good:=True;
   end;
  end;
  Result:=True;
 end;
 //Turbo Tape: a byte (eight pulses, the first bit first) at p
 function TTByte(var p: Integer): Integer;
 var x,v: Integer;
 begin
  Result:=-1;
  if p+8>np then exit;
  v:=0;
  for x:=0 to 7 do
  begin
   if(us[p+x]<ttthr*0.45)or(us[p+x]>ttthr*1.75)then exit;
   v:=v shl 1;
   if us[p+x]>ttthr then v:=v OR 1;
  end;
  inc(p,8);
  Result:=v;
 end;
 function TTish(u: Single): Boolean;
 begin
  Result:=(u>100)and(u<420);
 end;
 //A Turbo Tape block starting at s
 function ReadTT(s: Integer;var OutB: TTapBlock): Boolean;
 var al,p,q,cnt,v,x,n,typ,ns,nl: Integer; ms,ml: Double; tmp: TDIByteArray;
 begin
  Result:=False;
  for al:=0 to 7 do
  begin
   ttthr:=263*1000000.0/TapClockHz;
   p:=s+al;
   q:=p;
   cnt:=0;
   while TTByte(q)=2 do inc(cnt);
   if cnt<16 then continue;
   ms:=0; ml:=0; ns:=0; nl:=0;
   for x:=p to q-1 do
    if us[x]<ttthr then begin ms:=ms+us[x]; inc(ns); end
                   else begin ml:=ml+us[x]; inc(nl); end;
   if(ns>0)and(nl>0)then ttthr:=(ms/ns+ml/nl)/2;
   //Past the pilot again, with the new threshold
   q:=p;
   repeat
    p:=q;
    v:=TTByte(q);
   until v<>2;
   q:=p;
   for x:=9 downto 1 do
   begin
    v:=TTByte(q);
    if v<>x then break;
   end;
   if v<>1 then continue;
   typ:=TTByte(q);
   if(typ<0)or(typ>2)then continue;
   OutB.kind:=tbTTData;
   OutB.data:=nil;
   n:=0;
   if typ>0 then
   begin
    OutB.kind:=tbTTHeader;
    SetLength(OutB.data,1);
    OutB.data[0]:=typ;
    n:=1;
   end;
   repeat
    p:=q;
    v:=TTByte(q);
    if v>=0 then
    begin
     SetLength(OutB.data,n+1);
     OutB.data[n]:=v;
     inc(n);
     if(typ>0)and(n=193)then begin p:=q; v:=-1; end;
    end;
   until v<0;
   tmp:=OutB.data;
   OutB:=NewBlock(OutB.kind,s,p-s);
   OutB.data:=tmp;
   Result:=True;
   exit;
  end;
 end;
var
 lastprg  : Integer=-1; //File waiting for its data
 lastseq  : Integer=-1; //SEQ file taking data blocks
 lasttt   : Integer=-1;
 nf       : Integer=0;
 start    : Integer;
 endA     : Integer;
 nm       : TDIByteArray;
 want     : Integer=0;
 chk      : Byte;
 xx       : Integer;
 function NewFile(const name: TDIByteArray;typ,enc,htype: Byte): Integer;
 begin
  Result:=nf;
  SetLength(FTapNames,nf+1);
  SetLength(FTapDatas,nf+1);
  SetLength(FTapTypes,nf+1);
  SetLength(FTapEnc,nf+1);
  SetLength(FTapHdrType,nf+1);
  FTapNames[nf]  :=name;
  FTapDatas[nf]  :=nil;
  FTapTypes[nf]  :=typ;
  FTapEnc[nf]    :=enc;
  FTapHdrType[nf]:=htype;
  inc(nf);
 end;
 function Name16(const d: TDIByteArray;from: Integer): TDIByteArray;
 var y: Integer;
 begin
  Result:=nil;
  SetLength(Result,16);
  for y:=0 to 15 do
   if from+y<Length(d) then Result[y]:=d[from+y] else Result[y]:=$20;
  y:=16;
  while(y>0)and((Result[y-1]=$20)or(Result[y-1]=$A0))do dec(y);
  SetLength(Result,y);
 end;
begin
 FTapBlocks :=nil;
 FTapNames  :=nil;
 FTapDatas  :=nil;
 FTapTypes  :=nil;
 FTapEnc    :=nil;
 FTapHdrType:=nil;
 FTapLost   :=0;
 np:=Length(FTapCyc);
 if np=0 then exit;
 pidx:=TapPlatform;
 SetLength(us,np);
 for i:=0 to np-1 do us[i]:=TapMicroseconds(FTapCyc[i]);
 ttthr:=263*1000000.0/TapClockHz;
 //Go along the tape
 a:=0;
 while a<np do
 begin
  //Turbo Tape (C64 only), where a run of short pulses starts
  if(pidx=0)and TTish(us[a])and((a=rawstart)or(not TTish(us[a-1])))then
   if ReadTT(a,B) then
   begin
    Flush(a);
    Add(B);
    a:=B.p1+B.pn;
    rawstart:=a;
    continue;
   end;
  //The ROM: a leader
  if Leader(a,e,mean) then
  begin
   if TryCBM(a,e,mean,B) then
   begin
    Flush(a);
    Add(B);
    a:=B.p1+B.pn;
    rawstart:=a;
    continue;
   end;
  end;
  if e>a then a:=e else inc(a);
 end;
 Flush(np);
 //Headers and data into files
 for i:=0 to Length(blocks)-1 do
  case blocks[i].kind of
   tbCBMData:
   begin
    k:=Length(blocks[i].data);
    //A header: 192 bytes, of type 1, 3 (program), 4 (SEQ) or 5 (end of tape)
    //(unless it is the 192 bytes of data a program header asked for)
    if(k=192)and(blocks[i].data[0]in[1,3,4,5])
    and not((lastprg>=0)and(Length(FTapDatas[lastprg])=0)and(want=192))then
    begin
     blocks[i].kind:=tbCBMHeader;
     if lastprg>=0 then inc(FTapLost); //A program that never had its data
     lastprg:=-1;
     lastseq:=-1;
     nm:=Name16(blocks[i].data,5);
     case blocks[i].data[0] of
      1,3:
      begin
       start:=blocks[i].data[1]+blocks[i].data[2]*$100;
       endA :=blocks[i].data[3]+blocks[i].data[4]*$100;
       want :=endA-start;
       if want<0 then want:=0;
       lastprg:=NewFile(nm,2,1,blocks[i].data[0]);
       SetLength(FTapDatas[lastprg],2);
       FTapDatas[lastprg][0]:=start AND $FF;
       FTapDatas[lastprg][1]:=start shr 8;
       blocks[i].fileno:=lastprg;
       //(the data is still to come)
       FTapDatas[lastprg]:=Copy(FTapDatas[lastprg],0,0);
       SetLength(FTapDatas[lastprg],0);
       blocks[i].data:=blocks[i].data; //(kept: the start address is in it)
      end;
      4:
      begin
       lastseq:=NewFile(nm,1,1,4);
       blocks[i].fileno:=lastseq;
      end;
     end;
     if not blocks[i].good then inc(FTapLost);
    end
    else
    begin
     //A program's data
     if lastprg>=0 then
     begin
      blocks[i].fileno:=lastprg;
      //The header of this file, for the start address
      for j:=i-1 downto 0 do
       if(blocks[j].kind=tbCBMHeader)and(blocks[j].fileno=lastprg)then
       begin
        start:=blocks[j].data[1]+blocks[j].data[2]*$100;
        break;
       end;
      SetLength(FTapDatas[lastprg],2);
      FTapDatas[lastprg][0]:=start AND $FF;
      FTapDatas[lastprg][1]:=start shr 8;
      if want>k then want:=k;
      SetLength(FTapDatas[lastprg],want+2);
      for j:=0 to want-1 do FTapDatas[lastprg][j+2]:=blocks[i].data[j];
      if not blocks[i].good then inc(FTapLost);
      lastprg:=-1;
     end
     else
      //A data block of a SEQ file: $02, then 191 bytes
      if(lastseq>=0)and(k=192)and(blocks[i].data[0]=2)then
      begin
       blocks[i].fileno:=lastseq;
       j:=Length(FTapDatas[lastseq]);
       SetLength(FTapDatas[lastseq],j+191);
       for xx:=0 to 190 do FTapDatas[lastseq][j+xx]:=blocks[i].data[1+xx];
       if not blocks[i].good then inc(FTapLost);
      end
      else inc(FTapLost); //A block on its own
    end;
   end;
   tbTTHeader:
   begin
    if lastprg>=0 then inc(FTapLost);
    lastprg:=-1;
    lastseq:=-1;
    if Length(blocks[i].data)>=6 then
    begin
     start:=blocks[i].data[1]+blocks[i].data[2]*$100;
     endA :=blocks[i].data[3]+blocks[i].data[4]*$100;
     lasttt:=NewFile(Name16(blocks[i].data,6),2,2,blocks[i].data[0]);
     blocks[i].fileno:=lasttt;
     SetLength(FTapDatas[lasttt],0);
     want:=endA-start;
     if want<0 then want:=0;
    end;
   end;
   tbTTData:
   begin
    if lasttt>=0 then
    begin
     blocks[i].fileno:=lasttt;
     for j:=i-1 downto 0 do
      if(blocks[j].kind=tbTTHeader)and(blocks[j].fileno=lasttt)then
      begin
       start:=blocks[j].data[1]+blocks[j].data[2]*$100;
       endA :=blocks[j].data[3]+blocks[j].data[4]*$100;
       break;
      end;
     //The end address may be the last byte, or the one after it: the
     //checksum says which
     k:=Length(blocks[i].data);
     blocks[i].good:=False;
     for xx:=0 to 1 do
      if not blocks[i].good then
      begin
       want:=endA-start+xx;
       if(want>=0)and(want<k)then
       begin
        chk:=0;
        for j:=0 to want-1 do chk:=chk XOR blocks[i].data[j];
        if chk=blocks[i].data[want] then
        begin
         blocks[i].good:=True;
         break;
        end;
       end;
      end;
     if not blocks[i].good then want:=endA-start;
     if want>k then want:=k;
     if want<0 then want:=0;
     blocks[i].data:=Copy(blocks[i].data,0,want);
     SetLength(FTapDatas[lasttt],want+2);
     FTapDatas[lasttt][0]:=start AND $FF;
     FTapDatas[lasttt][1]:=start shr 8;
     for j:=0 to want-1 do FTapDatas[lasttt][j+2]:=blocks[i].data[j];
     if not blocks[i].good then inc(FTapLost);
     lasttt:=-1;
    end
    else inc(FTapLost);
   end;
  end;
 if lastprg>=0 then inc(FTapLost);
 //SEQ files end at their first zero byte
 for i:=0 to nf-1 do
  if FTapTypes[i]=1 then
   for j:=0 to Length(FTapDatas[i])-1 do
    if FTapDatas[i][j]=0 then
    begin
     SetLength(FTapDatas[i],j);
     break;
    end;
 //Programs whose data was never found are left out of the files
 FTapBlocks:=blocks;
 i:=0;
 while i<nf do
 begin
  if(FTapTypes[i]=2)and(Length(FTapDatas[i])<2)then
  begin
   for j:=0 to Length(FTapBlocks)-1 do
    if FTapBlocks[j].fileno=i then FTapBlocks[j].fileno:=-1
    else if FTapBlocks[j].fileno>i then dec(FTapBlocks[j].fileno);
   for j:=i to nf-2 do
   begin
    FTapNames[j]  :=FTapNames[j+1];
    FTapDatas[j]  :=FTapDatas[j+1];
    FTapTypes[j]  :=FTapTypes[j+1];
    FTapEnc[j]    :=FTapEnc[j+1];
    FTapHdrType[j]:=FTapHdrType[j+1];
   end;
   dec(nf);
   SetLength(FTapNames,nf);
   SetLength(FTapDatas,nf);
   SetLength(FTapTypes,nf);
   SetLength(FTapEnc,nf);
   SetLength(FTapHdrType,nf);
  end
  else inc(i);
 end;
end;

{-------------------------------------------------------------------------------
Decode a TAP into the directory
-------------------------------------------------------------------------------}
procedure TDiscImage.CDRReadTap;
var
 i: Integer=0;
 k: Integer=0;
 E: TDirEntry;
begin
 FDisc:=nil;
 SetLength(FDisc,1);
 ResetDir(FDisc[0]);
 FPartitions[0].DirSep:='\';
 FHasDirs:=False;
 TapPulseList;
 TapDecode;
 Fdisctitle:='';
 FPartitions[0].Name:='';
 FPartitions[0].TotalSize:=GetDataLength;
 FPartitions[0].FreeSpace:=0;
 free_space_map:=nil;
 FDisc[0].Directory:=FPartitions[0].RootName;
 FDisc[0].Title    :=FPartitions[0].RootName;
 FDisc[0].Parent   :=-1;
 FDisc[0].BeenRead :=True;
 for i:=0 to Length(FTapNames)-1 do
 begin
  ResetDirEntry(E);
  E.Filename:=PetToStr(FTapNames[i]);
  k:=1;
  while CDRNameUsed(Self,0,E.Filename,-1) do
  begin
   inc(k);
   E.Filename:=PetToStr(FTapNames[i])+' #'+IntToStr(k);
  end;
  E.Parent       :=FDisc[0].Directory;
  E.ShortFileType:=LeftStr(CDRFileTypes[FTapTypes[i]],3);
  E.Filetype     :=Copy(CDRFileTypes[FTapTypes[i]],4);
  E.Attributes   :='C';
  E.Length       :=Length(FTapDatas[i]);
  if(FTapTypes[i]=2)and(Length(FTapDatas[i])>=2)then
   E.LoadAddr:=FTapDatas[i][0]+FTapDatas[i][1]*$100;
  E.Sector       :=i;
  E.DirRef       :=-1;
  SetLength(FDisc[0].Entries,i+1);
  FDisc[0].Entries[i]:=E;
 end;
end;

{-------------------------------------------------------------------------------
Pulses (cycles, whole waves) into the bytes of this tape's TAP version
-------------------------------------------------------------------------------}
function TDiscImage.TapSerialise(const cyc: TTapCardinals): TDIByteArray;
var
 n,i: Integer;
 v  : Byte;
 procedure Put(b: Byte);
 begin
  if n>=Length(Result) then SetLength(Result,n*2+65536);
  Result[n]:=b;
  inc(n);
 end;
 procedure One(c: Cardinal);
 var u: Cardinal;
 begin
  u:=(c+4)div 8;
  if(u>=1)and(u<=255)then Put(u)
  else
   if v=0 then //Version 0: a zero is about 256 units
   begin
    u:=(c+1024)div 2048;
    if u=0 then u:=1;
    while u>0 do begin Put(0); dec(u); end;
   end
   else
   begin
    Put(0);
    Put(c AND $FF);
    Put((c shr 8)AND $FF);
    Put((c shr 16)AND $FF);
   end;
 end;
begin
 Result:=nil;
 n:=0;
 v:=TapVersion;
 for i:=0 to Length(cyc)-1 do
  if v=2 then //Two half waves
  begin
   One(cyc[i]div 2);
   One(cyc[i]-cyc[i]div 2);
  end
  else One(cyc[i]);
 SetLength(Result,n);
end;

{-------------------------------------------------------------------------------
A block recorded as the ROM does: leader, both copies, trailer, then a pause
(leader: short pulses before it; pause: in ms)
-------------------------------------------------------------------------------}
function TDiscImage.TapEncodeCBM(const data: TDIByteArray;leader: Integer;
                                 pause: Integer;platform: Byte): TTapBlock;
var
 cyc       : TTapCardinals=nil;
 n         : Integer=0;
 S,M,L     : Cardinal;
 cp,x      : Integer;
 chk       : Byte;
 procedure P(c: Cardinal);
 begin
  if n>=Length(cyc) then SetLength(cyc,n*2+65536);
  cyc[n]:=c;
  inc(n);
 end;
 procedure Shorts(count: Integer);
 var y: Integer;
 begin
  for y:=1 to count do P(S);
 end;
 procedure PutByte(v: Byte);
 var y,bit,par: Integer;
 begin
  P(L); P(M);
  par:=1;
  for y:=0 to 8 do
  begin
   if y<8 then
   begin
    bit:=(v shr y)AND 1;
    par:=par XOR bit;
   end
   else bit:=par;
   if bit=0 then begin P(S); P(M); end
            else begin P(M); P(S); end;
  end;
 end;
begin
 if platform>2 then platform:=0;
 S:=TapCBM[platform,0];
 M:=TapCBM[platform,1];
 L:=TapCBM[platform,2];
 Shorts(leader);
 for cp:=0 to 1 do
 begin
  if(cp=1)and(platform<2)then Shorts($4F);
  for x:=9 downto 1 do
   if cp=0 then PutByte($80+x) else PutByte(x);
  chk:=0;
  for x:=0 to Length(data)-1 do
  begin
   PutByte(data[x]);
   chk:=chk XOR data[x];
  end;
  PutByte(chk);
  if platform<2 then begin P(L); P(S); end //End of data
  else
  begin
   P(M);        //A C16 ends its blocks with a medium pulse and short ones
   Shorts(450);
  end;
 end;
 if platform<2 then Shorts($4E);
 //The pause
 if pause>0 then P(Round(pause/1000*TapClockHz));
 SetLength(cyc,n);
 Result.kind  :=tbCBMData;
 Result.data  :=Copy(data);
 Result.good  :=True;
 Result.copies:=2;
 Result.ofs   :=0;
 Result.len   :=0;
 Result.p1    :=0;
 Result.pn    :=n;
 Result.raw   :=TapSerialise(cyc);
 Result.fileno:=-1;
end;

{-------------------------------------------------------------------------------
A Turbo Tape 64 block: header (data holds the type, then 192 bytes) or data
-------------------------------------------------------------------------------}
function TDiscImage.TapEncodeTT(const data: TDIByteArray;header: Boolean): TTapBlock;
var
 cyc: TTapCardinals=nil;
 n  : Integer=0;
 x  : Integer;
 chk: Byte;
 procedure P(c: Cardinal);
 begin
  if n>=Length(cyc) then SetLength(cyc,n*2+65536);
  cyc[n]:=c;
  inc(n);
 end;
 procedure PutByte(v: Byte);
 var y: Integer;
 begin
  for y:=7 downto 0 do
   if((v shr y)AND 1)=1 then P(TTBit1) else P(TTBit0);
 end;
begin
 //Pilot ($02s), countdown
 if header then for x:=1 to 256*4+247 do PutByte(2)
           else for x:=1 to 256+247 do PutByte(2);
 for x:=9 downto 1 do PutByte(x);
 if header then
 begin
  for x:=0 to 192 do
   if x<Length(data) then PutByte(data[x]) else PutByte($20);
 end
 else
 begin
  PutByte(0); //Data
  chk:=0;
  for x:=0 to Length(data)-1 do
  begin
   PutByte(data[x]);
   chk:=chk XOR data[x];
  end;
  PutByte(chk);
  for x:=1 to 255 do PutByte(0);
  P(Round(2*TapClockHz)); //Two seconds' pause
 end;
 SetLength(cyc,n);
 if header then Result.kind:=tbTTHeader else Result.kind:=tbTTData;
 Result.data  :=Copy(data);
 Result.good  :=True;
 Result.copies:=1;
 Result.ofs   :=0;
 Result.len   :=0;
 Result.p1    :=0;
 Result.pn    :=n;
 Result.raw   :=TapSerialise(cyc);
 Result.fileno:=-1;
end;

{-------------------------------------------------------------------------------
The blocks for a file. typ: 1 SEQ, 2 PRG. enc: 1 ROM, 2 Turbo Tape.
htype: the header's type byte (0 for the usual)
-------------------------------------------------------------------------------}
function TDiscImage.TapFileBlocks(const name,data: TDIByteArray;typ,enc,htype: Byte): TTapBlockList;
var
 hdr      : TDIByteArray=nil;
 body     : TDIByteArray=nil;
 x,start,
 endA,len : Integer;
 platform : Byte;
 hl,dl    : Integer;
 procedure Add(const X: TTapBlock);
 begin
  SetLength(Result,Length(Result)+1);
  Result[Length(Result)-1]:=X;
 end;
begin
 Result:=nil;
 platform:=TapPlatform;
 //Leaders: about 10 seconds for a header, 2.5 for data
 if platform=2 then begin hl:=21000; dl:=5300; end
               else begin hl:=$6A00; dl:=$1A00; end;
 if(typ=2)and(Length(data)<2)then exit;
 if typ=2 then
 begin
  start:=data[0]+data[1]*$100;
  len  :=Length(data)-2;
  endA :=start+len;
  body :=Copy(data,2,len);
 end;
 //Turbo Tape (programs on a C64)
 if(enc=2)and(typ=2)and(platform=0)then
 begin
  SetLength(hdr,193);
  for x:=0 to 192 do hdr[x]:=$20;
  if htype in[1,2] then hdr[0]:=htype
  else if CDRBasicLines(data)>=0 then hdr[0]:=1 else hdr[0]:=2;
  hdr[1]:=start AND $FF; hdr[2]:=start shr 8;
  hdr[3]:=endA AND $FF;  hdr[4]:=(endA shr 8)AND $FF;
  hdr[5]:=0;
  for x:=0 to 15 do if x<Length(name) then hdr[6+x]:=name[x];
  Add(TapEncodeTT(hdr,True));
  Add(TapEncodeTT(body,False));
  exit;
 end;
 //The ROM: a header
 SetLength(hdr,192);
 for x:=0 to 191 do hdr[x]:=$20;
 if typ=2 then
 begin
  //BASIC loads where BASIC is (type 1), anything else where it says (3)
  if htype in[1,3] then hdr[0]:=htype
  else if CDRBasicLines(data)>=0 then hdr[0]:=1 else hdr[0]:=3;
  hdr[1]:=start AND $FF; hdr[2]:=start shr 8;
  hdr[3]:=endA AND $FF;  hdr[4]:=(endA shr 8)AND $FF;
 end
 else
 begin
  hdr[0]:=4; //SEQ: the addresses mean nothing (the tape buffer)
  hdr[1]:=$3C; hdr[2]:=$03; hdr[3]:=$FC; hdr[4]:=$03;
 end;
 for x:=0 to 15 do if x<Length(name) then hdr[5+x]:=name[x];
 Add(TapEncodeCBM(hdr,hl,300,platform));
 Result[0].kind:=tbCBMHeader;
 if typ=2 then
  Add(TapEncodeCBM(body,dl,2000,platform))
 else
 begin
  //SEQ: blocks of $02 and 191 bytes, the file ending with a zero byte
  body:=Copy(data);
  SetLength(body,Length(body)+1);
  body[Length(body)-1]:=0;
  x:=0;
  while x<Length(body) do
  begin
   hdr:=nil;
   SetLength(hdr,192);
   FillChar(hdr[0],192,0);
   hdr[0]:=2;
   for len:=0 to 190 do
    if x+len<Length(body) then hdr[1+len]:=body[x+len];
   inc(x,191);
   if x<Length(body) then Add(TapEncodeCBM(hdr,dl,300,platform))
                     else Add(TapEncodeCBM(hdr,dl,2000,platform));
  end;
 end;
end;

{-------------------------------------------------------------------------------
Make the TAP from these blocks (those from the tape are copied as they are),
then read it again
-------------------------------------------------------------------------------}
procedure TDiscImage.TapRebuild(const blocks: TTapBlockList);
var
 buf  : TDIByteArray=nil;
 n,i  : Integer;
 x    : Cardinal;
 size : Cardinal;
begin
 n:=0;
 for i:=0 to Length(blocks)-1 do
  if blocks[i].ofs=0 then inc(n,Length(blocks[i].raw)) else inc(n,blocks[i].len);
 SetLength(buf,$14+n);
 for x:=0 to $13 do
  if x<GetDataLength then buf[x]:=ReadByte(x) else buf[x]:=0;
 n:=$14;
 for i:=0 to Length(blocks)-1 do
  if blocks[i].ofs=0 then
  begin
   if Length(blocks[i].raw)>0 then Move(blocks[i].raw[0],buf[n],Length(blocks[i].raw));
   inc(n,Length(blocks[i].raw));
  end
  else
  begin
   for x:=0 to blocks[i].len-1 do buf[n+Integer(x)]:=ReadByte(blocks[i].ofs+x);
   inc(n,blocks[i].len);
  end;
 size:=n-$14;
 buf[$10]:=size AND $FF;
 buf[$11]:=(size shr 8)AND $FF;
 buf[$12]:=(size shr 16)AND $FF;
 buf[$13]:=(size shr 24)AND $FF;
 SetDataLength(n);
 for i:=0 to n-1 do WriteByte(buf[i],i);
 ReadCDRDisc;
end;

{-------------------------------------------------------------------------------
The files of a TAP (as for a T64: names, data (PRGs with their load address)
and types)
-------------------------------------------------------------------------------}
function TDiscImage.CDRTapParse(var names,datas: TDIByteArrayList;
                                var types: TDIByteArray): Integer;
var
 i: Integer;
begin
 Result:=Length(FTapNames);
 SetLength(names,Result);
 SetLength(datas,Result);
 SetLength(types,Result);
 for i:=0 to Result-1 do
 begin
  names[i]:=Copy(FTapNames[i]);
  datas[i]:=Copy(FTapDatas[i]);
  types[i]:=FTapTypes[i];
 end;
end;

{-------------------------------------------------------------------------------
The TAP with these files. Files that are as they were keep their blocks as
they are on the tape; changed or new ones are recorded again; anything that is
not a file (pauses, other loaders) stays where it is.
-------------------------------------------------------------------------------}
procedure TDiscImage.CDRTapStore(const names,datas: TDIByteArrayList;
                                 const types: TDIByteArray);
var
 nold,nnew: Integer;
 map      : array of Integer=nil;  //New file -> old file it is, or -1
 matched  : array of Boolean=nil;  //Old file kept
 i,j,f    : Integer;
 out      : TTapBlockList=nil;
 ob       : Integer=0;
 nb       : Integer;
 last     : Integer;
 gen      : TTapBlockList;
 enc,ht   : Byte;
 function Same(o,n: Integer): Boolean;
 var y: Integer;
 begin
  Result:=False;
  if(Length(FTapNames[o])<>Length(names[n]))or(Length(FTapDatas[o])<>Length(datas[n]))
  or(FTapTypes[o]<>types[n])then exit;
  for y:=0 to Length(names[n])-1 do if FTapNames[o][y]<>names[n][y] then exit;
  for y:=0 to Length(datas[n])-1 do if FTapDatas[o][y]<>datas[n][y] then exit;
  Result:=True;
 end;
 procedure Keep(b: Integer);
 begin
  //Blocks of files that went (or changed) are left out
  if(FTapBlocks[b].fileno>=0)and(not matched[FTapBlocks[b].fileno])then exit;
  SetLength(out,Length(out)+1);
  out[Length(out)-1]:=FTapBlocks[b];
 end;
 function LastBlock(o: Integer): Integer;
 var y: Integer;
 begin
  Result:=-1;
  for y:=0 to Length(FTapBlocks)-1 do if FTapBlocks[y].fileno=o then Result:=y;
 end;
 function FirstBlock(o: Integer): Integer;
 var y: Integer;
 begin
  Result:=-1;
  for y:=Length(FTapBlocks)-1 downto 0 do if FTapBlocks[y].fileno=o then Result:=y;
 end;
begin
 nold:=Length(FTapNames);
 nnew:=Length(names);
 nb  :=Length(FTapBlocks);
 SetLength(map,nnew);
 SetLength(matched,nold);
 for i:=0 to nold-1 do matched[i]:=False;
 //Files that are as they were, in order
 last:=-1;
 for i:=0 to nnew-1 do
 begin
  map[i]:=-1;
  for j:=last+1 to nold-1 do
   if(not matched[j])and Same(j,i) then
   begin
    map[i]:=j;
    matched[j]:=True;
    last:=j;
    break;
   end;
 end;
 for i:=0 to nnew-1 do
  if map[i]>=0 then
  begin
   //Everything up to the end of this file, and what follows that is not a file
   f:=LastBlock(map[i]);
   while ob<=f do begin Keep(ob); inc(ob); end;
  end
  else
  begin
   //A changed file goes where the one it replaces was; a new one after the
   //file before it (and the pause after that)
   enc:=1;
   ht :=0;
   f:=-1;
   for j:=0 to nold-1 do
    if(not matched[j])and(FirstBlock(j)>=ob)then
     if(f<0)or(FirstBlock(j)<FirstBlock(f))then f:=j;
   //Only if it is before the next file that stays
   if f>=0 then
    for j:=0 to nold-1 do
     if matched[j] and(FirstBlock(j)>=ob)and(FirstBlock(j)<FirstBlock(f))then f:=-1;
   if f>=0 then
   begin
    while ob<FirstBlock(f) do begin Keep(ob); inc(ob); end;
    if FTapTypes[f]=types[i] then
    begin
     enc:=FTapEnc[f];
     ht :=FTapHdrType[f];
    end;
    matched[f]:=False; //(its blocks are left out)
    //Its blocks: skipped
    while(ob<nb)and((FTapBlocks[ob].fileno=f)or(FTapBlocks[ob].fileno<0))
    and(ob<=LastBlock(f))do inc(ob);
   end
   else
    while(ob<nb)and(FTapBlocks[ob].fileno<0)
    and(FTapBlocks[ob].kind in[tbPause,tbRaw])do begin Keep(ob); inc(ob); end;
   gen:=TapFileBlocks(names[i],datas[i],types[i],enc,ht);
   for j:=0 to Length(gen)-1 do
   begin
    SetLength(out,Length(out)+1);
    out[Length(out)-1]:=gen[j];
   end;
  end;
 while ob<nb do begin Keep(ob); inc(ob); end;
 TapRebuild(out);
end;

{-------------------------------------------------------------------------------
The blocks, for the tape window
-------------------------------------------------------------------------------}
function TDiscImage.TapBlockCount: Integer;
begin
 if CDRIsTap then Result:=Length(FTapBlocks)
 else if ZXIsTape then Result:=Length(FZX)
 else Result:=0;
end;

function TDiscImage.TapBlock(i: Integer): TTapBlock;
begin
 if ZXIsTape then
 begin
  Result.kind  :=FZX[i].kind;
  if Length(FZX[i].body)>0 then Result.data:=FZX[i].body else Result.data:=FZX[i].data;
  Result.good  :=FZX[i].good;
  Result.copies:=0;
  Result.ofs   :=0;
  Result.len   :=Length(FZX[i].raw);
  Result.p1    :=0;
  Result.pn    :=Length(ZXPulses(i));
  Result.raw   :=nil;
  Result.fileno:=FZX[i].fileno;
  exit;
 end;
 Result:=FTapBlocks[i];
end;

{-------------------------------------------------------------------------------
For the tape window: what the tape is, the three lengths to mark on the graph
(cycles), and the extension of a block taken out on its own
-------------------------------------------------------------------------------}
function TDiscImage.TapDescription: String;
begin
 if ZXIsTape then
 begin
  case GetMinorFormatNumber of
   2: Result:='Spectrum TAP';
   3: Result:='Spectrum TZX';
   4: Result:='Amstrad CPC CDT';
  end;
  exit;
 end;
 case TapPlatform of
  1: Result:='VIC-20';
  2: Result:='C16 / Plus/4';
 else Result:='C64';
 end;
 if TapNTSC then Result:=Result+' NTSC' else Result:=Result+' PAL';
 Result:=Result+', TAP v'+IntToStr(TapVersion);
end;

function TDiscImage.TapGuides(i: Integer): TTapCardinals;
begin
 Result:=nil;
 SetLength(Result,3);
 if ZXIsTape then
 begin
  Result[0]:=855; Result[1]:=1710; Result[2]:=2168; //The Spectrum ROM's
  if(i>=0)and(i<Length(FZX))and(FZX[i].bit0>0)then
  begin
   Result[0]:=FZX[i].bit0;
   Result[1]:=FZX[i].bit1;
   if FZX[i].pilot>0 then Result[2]:=FZX[i].pilot else Result[2]:=FZX[i].bit1;
  end;
  exit;
 end;
 Result[0]:=TapCBM[TapPlatform,0];
 Result[1]:=TapCBM[TapPlatform,1];
 Result[2]:=TapCBM[TapPlatform,2];
end;

function TDiscImage.TapFragmentExt: String;
begin
 Result:='tap';
 if ZXIsTape then
  case GetMinorFormatNumber of
   3: Result:='tzx';
   4: Result:='cdt';
  end;
end;

function TDiscImage.TapBlockPulses(i: Integer): TTapCardinals;
begin
 Result:=nil;
 if ZXIsTape then begin Result:=ZXPulses(i); exit; end;
 if(i<0)or(i>=Length(FTapBlocks))then exit;
 Result:=Copy(FTapCyc,FTapBlocks[i].p1,FTapBlocks[i].pn);
end;

function TDiscImage.TapBlockRaw(i: Integer): TDIByteArray;
var
 x: Cardinal;
begin
 Result:=nil;
 if ZXIsTape then
 begin
  if(i>=0)and(i<Length(FZX))then Result:=Copy(FZX[i].raw);
  exit;
 end;
 if(i<0)or(i>=Length(FTapBlocks))then exit;
 SetLength(Result,FTapBlocks[i].len);
 for x:=0 to FTapBlocks[i].len-1 do Result[x]:=ReadByte(FTapBlocks[i].ofs+x);
end;

//A block's pulses, as a TAP of its own (this tape's header)
function TDiscImage.TapBlockAsTap(i: Integer): TDIByteArray;
var
 raw: TDIByteArray;
 x  : Integer;
begin
 Result:=nil;
 if ZXIsTape then begin Result:=ZXBlockAsTap(i); exit; end;
 raw:=TapBlockRaw(i);
 SetLength(Result,$14+Length(raw));
 for x:=0 to $13 do Result[x]:=ReadByte(x);
 if Length(raw)>0 then Move(raw[0],Result[$14],Length(raw));
 Result[$10]:=Length(raw)AND $FF;
 Result[$11]:=(Length(raw)shr 8)AND $FF;
 Result[$12]:=(Length(raw)shr 16)AND $FF;
 Result[$13]:=(Length(raw)shr 24)AND $FF;
end;

function TDiscImage.TapBlockName(i: Integer): String;
var
 nm: TDIByteArray=nil;
 y : Integer;
begin
 Result:='';
 if ZXIsTape then
 begin
  if(i<0)or(i>=Length(FZX))then exit;
  if(FZX[i].fileno>=0)and(FZX[i].fileno<Length(FDisc[0].Entries))then
   Result:=FDisc[0].Entries[FZX[i].fileno].Filename
  else Result:=FZX[i].name;
  exit;
 end;
 if(i<0)or(i>=Length(FTapBlocks))then exit;
 if FTapBlocks[i].fileno>=0 then
  Result:=PetToStr(FTapNames[FTapBlocks[i].fileno])
 else
  if(FTapBlocks[i].kind=tbCBMHeader)and(Length(FTapBlocks[i].data)>=21)then
  begin
   nm:=Copy(FTapBlocks[i].data,5,16);
   y:=16;
   while(y>0)and((nm[y-1]=$20)or(nm[y-1]=$A0))do dec(y);
   SetLength(nm,y);
   Result:=PetToStr(nm);
  end;
end;

function TDiscImage.TapDeleteBlock(i: Integer): Boolean;
var
 L: TTapBlockList;
 j: Integer;
begin
 Result:=False;
 if ZXIsTape then begin Result:=ZXDeleteBlock(i); exit; end;
 if(i<0)or(i>=Length(FTapBlocks))then exit;
 L:=Copy(FTapBlocks);
 for j:=i to Length(L)-2 do L[j]:=L[j+1];
 SetLength(L,Length(L)-1);
 TapRebuild(L);
 Result:=True;
end;

function TDiscImage.TapMoveBlock(i,dir: Integer): Boolean;
var
 L: TTapBlockList;
 T: TTapBlock;
begin
 Result:=False;
 if ZXIsTape then begin Result:=ZXMoveBlock(i,dir); exit; end;
 if(i<0)or(i>=Length(FTapBlocks))or(i+dir<0)or(i+dir>=Length(FTapBlocks))then exit;
 L:=Copy(FTapBlocks);
 T:=L[i];
 L[i]:=L[i+dir];
 L[i+dir]:=T;
 TapRebuild(L);
 Result:=True;
end;

{-------------------------------------------------------------------------------
Put a block, recorded as the ROM does, before block i (at the end if i is the
number of blocks). kind: tbCBMHeader (made 192 bytes) or tbCBMData
-------------------------------------------------------------------------------}
function TDiscImage.TapInsertData(i: Integer;const data: TDIByteArray;kind: Byte): Boolean;
var
 L : TTapBlockList;
 B : TTapBlock;
 d : TDIByteArray;
 j : Integer;
begin
 Result:=False;
 if ZXIsTape then begin Result:=ZXInsertData(i,data,kind=tbCBMHeader); exit; end;
 if(i<0)or(i>Length(FTapBlocks))or(Length(data)=0)then exit;
 d:=Copy(data);
 if kind=tbCBMHeader then
 begin
  j:=Length(d);
  SetLength(d,192);
  for j:=j to 191 do d[j]:=$20;
  if TapPlatform=2 then B:=TapEncodeCBM(d,21000,300,TapPlatform)
                   else B:=TapEncodeCBM(d,$6A00,300,TapPlatform);
 end
 else
  if TapPlatform=2 then B:=TapEncodeCBM(d,5300,2000,TapPlatform)
                   else B:=TapEncodeCBM(d,$1A00,2000,TapPlatform);
 L:=Copy(FTapBlocks);
 SetLength(L,Length(L)+1);
 for j:=Length(L)-1 downto i+1 do L[j]:=L[j-1];
 L[i]:=B;
 TapRebuild(L);
 Result:=True;
end;

{-------------------------------------------------------------------------------
Put the pulses of another TAP (a whole file) before block i, as they are (made
to this tape's clock and version)
-------------------------------------------------------------------------------}
function TDiscImage.TapInsertTap(i: Integer;const tapfile: TDIByteArray): Boolean;
var
 cyc  : TTapCardinals=nil;
 n    : Integer=0;
 p    : Integer;
 v    : Byte;
 c    : Cardinal;
 clock: Double;
 plat : Byte;
 ntsc : Boolean;
 L    : TTapBlockList;
 B    : TTapBlock;
 j    : Integer;
 sig  : String;
 function One: Cardinal;
 var b: Byte;
 begin
  b:=tapfile[p];
  inc(p);
  if b<>0 then Result:=b*8
  else
   if(v>=1)and(p+3<=Length(tapfile))then
   begin
    Result:=tapfile[p]+tapfile[p+1]shl 8+tapfile[p+2]shl 16;
    inc(p,3);
   end
   else Result:=256*8;
 end;
begin
 Result:=False;
 if ZXIsTape then begin Result:=ZXInsertTape(i,tapfile); exit; end;
 if(i<0)or(i>Length(FTapBlocks))or(Length(tapfile)<=$14)then exit;
 sig:='';
 for j:=0 to 11 do sig:=sig+Chr(tapfile[j]);
 if(sig<>'C64-TAPE-RAW')and(sig<>'C16-TAPE-RAW')then exit;
 v   :=tapfile[$0C];
 plat:=tapfile[$0D];
 ntsc:=tapfile[$0E]in[1,2];
 case plat of
  1: if ntsc then clock:=1022727 else clock:=1108405;
  2: if ntsc then clock:=894886  else clock:=886724;
 else if ntsc then clock:=1022730 else clock:=985248;
 end;
 p:=$14;
 while p<Length(tapfile) do
 begin
  c:=One;
  if(v=2)and(p<Length(tapfile))then inc(c,One);
  if n>=Length(cyc) then SetLength(cyc,n*2+65536);
  cyc[n]:=Round(c/clock*TapClockHz); //To this tape's clock
  inc(n);
 end;
 SetLength(cyc,n);
 if n=0 then exit;
 B.kind  :=tbRaw;
 B.data  :=nil;
 B.good  :=True;
 B.copies:=0;
 B.ofs   :=0;
 B.len   :=0;
 B.p1    :=0;
 B.pn    :=n;
 B.raw   :=TapSerialise(cyc);
 B.fileno:=-1;
 L:=Copy(FTapBlocks);
 SetLength(L,Length(L)+1);
 for j:=Length(L)-1 downto i+1 do L[j]:=L[j-1];
 L[i]:=B;
 TapRebuild(L);
 Result:=True;
end;

{-------------------------------------------------------------------------------
Compact the tape: take out blocks that belong to no file (what is left of a
file deleted block by block, or a header whose data was lost), short bursts
of noise, and (if asked) everything that is not understood; pauses one after
the other become one, no longer than maxpause seconds (0: as they are).
Returns how many blocks were taken out or shortened.
-------------------------------------------------------------------------------}
function TDiscImage.TapCompact(orphans,noise,unknown: Boolean;maxpause: Double): Integer;
var
 L    : TTapBlockList=nil;
 i    : Integer;
 B    : TTapBlock;
 drop : Boolean;
 pz   : TTapCardinals=nil;
 run  : Cardinal;   //Cycles of pause waiting to go in
 inrun: Integer;    //Blocks in it
 maxc : Cardinal;
 function Cycles(const X: TTapBlock): Cardinal;
 var y: Integer; c: TTapCardinals;
 begin
  Result:=0;
  c:=Copy(FTapCyc,X.p1,X.pn);
  for y:=0 to Length(c)-1 do inc(Result,c[y]);
 end;
 procedure Add(const X: TTapBlock);
 begin
  SetLength(L,Length(L)+1);
  L[Length(L)-1]:=X;
 end;
 //The pauses waiting: one pause, as long as they were (up to maxpause)
 procedure FlushPause;
 var P: TTapBlock;
 begin
  if inrun=0 then exit;
  if(maxc>0)and(run>maxc)then
  begin
   run:=maxc;
   inc(Result);
  end;
  if inrun>1 then inc(Result,inrun-1);
  SetLength(pz,1);
  pz[0]:=run;
  P.kind  :=tbPause;
  P.data  :=nil;
  P.good  :=True;
  P.copies:=0;
  P.ofs   :=0;
  P.len   :=0;
  P.p1    :=0;
  P.pn    :=1;
  P.raw   :=TapSerialise(pz);
  P.fileno:=-1;
  Add(P);
  run:=0;
  inrun:=0;
 end;
begin
 Result:=0;
 if ZXIsTape then begin Result:=ZXCompact(orphans,unknown,maxpause); exit; end;
 if not CDRIsTap then exit;
 maxc:=Round(maxpause*TapClockHz);
 run:=0;
 inrun:=0;
 for i:=0 to Length(FTapBlocks)-1 do
 begin
  B:=FTapBlocks[i];
  drop:=False;
  //Blocks of no file (an end of tape header is kept)
  if orphans and(B.fileno<0)and(B.kind in[tbCBMData,tbTTData,tbTTHeader])then drop:=True;
  if orphans and(B.fileno<0)and(B.kind=tbCBMHeader)then
   if(Length(B.data)=0)or(B.data[0]<>5)then drop:=True;
  //Short bursts of pulses that are not anything (under a tenth of a second)
  if noise and(B.kind=tbRaw)and(Cycles(B)<TapClockHz div 10)then drop:=True;
  //Anything not understood
  if unknown and(B.kind=tbRaw)then drop:=True;
  if drop then
  begin
   inc(Result);
   continue;
  end;
  if B.kind=tbPause then
  begin
   inc(run,Cycles(B));
   inc(inrun);
   //A pause that is kept as it is, if nothing changes it
   if(inrun=1)and((maxc=0)or(run<=maxc))then
    if(i+1>=Length(FTapBlocks))or(FTapBlocks[i+1].kind<>tbPause)then
    begin
     Add(B);
     run:=0;
     inrun:=0;
    end;
   continue;
  end;
  FlushPause;
  Add(B);
 end;
 FlushPause;
 if Result>0 then TapRebuild(L);
end;

{-------------------------------------------------------------------------------
Save the PRG and SEQ files as a TAP, as the ROM (or Turbo Tape) would record
them. platform: 0 = C64, 1 = VIC-20, 2 = C16/Plus4
-------------------------------------------------------------------------------}
function TDiscImage.SaveTAP(filename: String;platform: Byte;ntsc: Boolean;
                            var skipped: Integer;turbo: Boolean=False): Boolean;
var
 T     : TDiscImage;
 F     : TFileStream=nil;
 blocks: TTapBlockList=nil;
 x     : Integer;
 sig   : String;
 pz    : TTapCardinals=nil;
 buf   : TDIByteArray=nil;
 procedure Collect(d: Integer);
 var e,y: Integer; buf: TDIByteArray; gen: TTapBlockList; typ,enc: Byte;
 begin
  for e:=0 to Length(FDisc[d].Entries)-1 do
   if FDisc[d].Entries[e].DirRef>=0 then Collect(FDisc[d].Entries[e].DirRef)
   else
   begin
    typ:=0;
    if FDisc[d].Entries[e].ShortFileType='PRG' then typ:=2;
    if FDisc[d].Entries[e].ShortFileType='SEQ' then typ:=1;
    if(typ>0)
    and(ExtractCDRFile(GetParent(d)+DirSep+FDisc[d].Entries[e].Filename,buf))
    and((typ=1)or((Length(buf)>2)and(buf[0]+buf[1]*$100+Length(buf)-2<=$10000)))then
    begin
     enc:=1;
     if turbo and(typ=2)then enc:=2;
     gen:=T.TapFileBlocks(StrToPet(FDisc[d].Entries[e].Filename),buf,typ,enc,0);
     for y:=0 to Length(gen)-1 do
     begin
      SetLength(blocks,Length(blocks)+1);
      blocks[Length(blocks)-1]:=gen[y];
     end;
    end
    else inc(skipped);
   end;
 end;
begin
 Result:=False;
 skipped:=0;
 if GetMajorFormatNumber<>diCommodore then exit;
 if platform>2 then platform:=0;
 T:=TDiscImage.Create;
 try
  T.FFormat:=diCommodore<<4+6;
  T.SetDataLength($14);
  if platform=2 then sig:='C16-TAPE-RAW' else sig:='C64-TAPE-RAW';
  for x:=1 to 12 do T.WriteByte(Ord(sig[x]),x-1);
  if platform=2 then T.WriteByte(2,$0C) else T.WriteByte(1,$0C); //Version
  T.WriteByte(platform,$0D);
  if ntsc then T.WriteByte(1,$0E) else T.WriteByte(0,$0E);
  for x:=$0F to $13 do T.WriteByte(0,x);
  //Half a second of nothing first
  blocks:=nil;
  SetLength(blocks,1);
  blocks[0]:=T.TapEncodeTT(nil,False);
  blocks[0].kind:=tbPause;
  SetLength(pz,1);
  pz[0]:=Round(0.5*T.TapClockHz);
  blocks[0].raw:=T.TapSerialise(pz);
  blocks[0].pn:=1;
  Collect(0);
  if Length(blocks)<2 then exit;
  T.TapRebuild(blocks);
  try
   F:=TFileStream.Create(filename,fmCreate OR fmShareDenyNone);
   try
    SetLength(buf,T.GetDataLength);
    for x:=0 to Length(buf)-1 do buf[x]:=T.ReadByte(x);
    F.Write(buf[0],Length(buf));
    Result:=True;
   finally
    F.Free;
   end;
  except
   Result:=False;
  end;
 finally
  T.Free;
 end;
end;
