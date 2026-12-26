//++++++++++++++++++ Spectrum and Amstrad CPC tapes (TAP, TZX, CDT) +++++++++++++

{
 - Spectrum .tap: the blocks the ROM saves, one after the other
 - TZX (Spectrum) and CDT (the same, for the Amstrad CPC): blocks of every
   kind. Those that hold data (standard, turbo, pure data) are read as files;
   all the others (tones, pulses, direct recordings, groups, texts...) are kept
   as they are.
Spectrum files: a header (17 bytes: type, name, length, two parameters) then
the data; data with no header before it is kept as a file of its own
("headerless"). CPC files: each 2K is a header record (64 bytes) and a data
record, in 256 byte segments with a CRC.
}

const
 ZXSig = 'ZXTape!';
 //Spectrum ROM timings (T-states at 3.5 MHz)
 ZXPilot = 2168; ZXSync1 = 667; ZXSync2 = 735; ZXBit0 = 855; ZXBit1 = 1710;
 //Amstrad CPC firmware at 1000 baud (T-states at 3.5 MHz)
 CPCBit0 = 1167; CPCBit1 = 2333; CPCPilotN = 4096;

{-------------------------------------------------------------------------------
Is it a Spectrum/CPC tape?
-------------------------------------------------------------------------------}
function TDiscImage.ZXIsTape: Boolean;
begin
 Result:=(GetMajorFormatNumber=diSinclair)and(GetMinorFormatNumber in[2,3,4]);
end;

//The checksum of a Spectrum block (all its bytes, flag and checksum too, XOR 0)
function ZXChecksumOK(const d: TDIByteArray): Boolean;
var x: Integer; c: Byte;
begin
 c:=0;
 for x:=0 to Length(d)-1 do c:=c XOR d[x];
 Result:=(Length(d)>=2)and(c=0);
end;

//The CRC of a CPC segment
function CPCCRC(const d: TDIByteArray;from,len: Integer): Word;
var x,b: Integer; c: Word;
begin
 c:=$FFFF;
 for x:=from to from+len-1 do
 begin
  c:=c XOR(Word(d[x])shl 8);
  for b:=0 to 7 do
   if(c AND $8000)<>0 then c:=(c shl 1)XOR $1021 else c:=c shl 1;
 end;
 Result:=c XOR $FFFF;
end;

{-------------------------------------------------------------------------------
Identify: TZX/CDT by its signature, a Spectrum .tap by its structure
-------------------------------------------------------------------------------}
function TDiscImage.ID_ZXTape: Boolean;
var
 sig : String='';
 x   : Integer;
 p,l : Cardinal;
 n   : Integer;
 good: Integer;
 d   : TDIByteArray;
begin
 Result:=False;
 if FFormat<>diInvalidImg then exit;
 if GetDataLength<10 then exit;
 for x:=0 to 6 do sig:=sig+Chr(ReadByte(x));
 if(sig=ZXSig)and(ReadByte(7)=$1A)then
 begin
  ResetVariables;
  FFormat:=diSinclair<<4+3;
  ZXParse;
  //A CPC tape: its data starts with a sync byte ($2C, $16), not a flag
  for x:=0 to Length(FZX)-1 do
   if(FZX[x].id=$11)and(Length(FZX[x].data)>258)and(FZX[x].data[0]=$2C)then
   begin
    FFormat:=diSinclair<<4+4;
    break;
   end;
  Result:=True;
  exit;
 end;
 //A .tap: lengths that add up to the whole file, and good checksums
 p:=0;
 n:=0;
 good:=0;
 while p+2<=GetDataLength do
 begin
  l:=Read16b(p);
  if(l<2)or(p+2+l>GetDataLength)then exit;
  if n<4 then
  begin
   SetLength(d,l);
   for x:=0 to l-1 do d[x]:=ReadByte(p+2+x);
   if ZXChecksumOK(d) then inc(good);
  end;
  inc(n);
  inc(p,2+l);
 end;
 if(p<>GetDataLength)or(n=0)or(good=0)then exit;
 ResetVariables;
 FFormat:=diSinclair<<4+2;
 Result:=True;
end;

{-------------------------------------------------------------------------------
The blocks of the tape
-------------------------------------------------------------------------------}
procedure TDiscImage.ZXParse;
var
 p,len,size: Cardinal;
 id        : Byte;
 B         : TZXBlk;
 function R16(o: Cardinal): Cardinal; begin Result:=ReadByte(o)+ReadByte(o+1)shl 8; end;
 function R24(o: Cardinal): Cardinal; begin Result:=R16(o)+ReadByte(o+2)shl 16; end;
 function R32(o: Cardinal): Cardinal; begin Result:=R24(o)+ReadByte(o+3)shl 24; end;
 procedure Blank;
 begin
  B.id:=0; B.raw:=nil; B.data:=nil; B.body:=nil; B.pause:=0;
  B.pilot:=0; B.sync1:=0; B.sync2:=0; B.bit0:=0; B.bit1:=0; B.pilotn:=0;
  B.lastbits:=8; B.kind:=tbRaw; B.good:=True; B.fileno:=-1; B.name:='';
 end;
 procedure Add;
 var x: Cardinal;
 begin
  SetLength(B.raw,len);
  for x:=0 to len-1 do B.raw[x]:=ReadByte(p+x);
  SetLength(FZX,Length(FZX)+1);
  FZX[Length(FZX)-1]:=B;
 end;
 procedure Data(from,count: Cardinal);
 var x: Cardinal;
 begin
  SetLength(B.data,count);
  for x:=0 to count-1 do
   if from+x<size then B.data[x]:=ReadByte(from+x) else B.data[x]:=0;
 end;
begin
 FZX:=nil;
 size:=GetDataLength;
 //A Spectrum .tap: all standard blocks
 if GetMinorFormatNumber=2 then
 begin
  p:=0;
  while p+2<=size do
  begin
   Blank;
   len:=R16(p);
   B.id:=$10;
   B.pause:=1000;
   Data(p+2,len);
   len:=len+2;
   //Kept as a TZX block (it is made back into a .tap when saved)
   B.raw:=nil;
   SetLength(B.raw,5+len-2);
   B.raw[0]:=$10; B.raw[1]:=$E8; B.raw[2]:=$03;
   B.raw[3]:=(len-2)AND $FF; B.raw[4]:=((len-2)shr 8)AND $FF;
   if len>2 then Move(B.data[0],B.raw[5],len-2);
   SetLength(FZX,Length(FZX)+1);
   FZX[Length(FZX)-1]:=B;
   inc(p,len);
  end;
  exit;
 end;
 //TZX / CDT
 p:=10;
 while p<size do
 begin
  Blank;
  id:=ReadByte(p);
  B.id:=id;
  case id of
   $10: begin len:=5+R16(p+3); B.pause:=R16(p+1); B.pilot:=ZXPilot; B.sync1:=ZXSync1;
              B.sync2:=ZXSync2; B.bit0:=ZXBit0; B.bit1:=ZXBit1; Data(p+5,R16(p+3)); end;
   $11: begin len:=19+R24(p+16); B.pilot:=R16(p+1); B.sync1:=R16(p+3); B.sync2:=R16(p+5);
              B.bit0:=R16(p+7); B.bit1:=R16(p+9); B.pilotn:=R16(p+11);
              B.lastbits:=ReadByte(p+13); B.pause:=R16(p+14); Data(p+19,R24(p+16)); end;
   $12: len:=5;
   $13: len:=2+ReadByte(p+1)*2;
   $14: begin len:=11+R24(p+8); B.bit0:=R16(p+1); B.bit1:=R16(p+3);
              B.lastbits:=ReadByte(p+5); B.pause:=R16(p+6); Data(p+11,R24(p+8)); end;
   $15: len:=9+R24(p+6);
   $18,$19,$2A,$2B: len:=5+R32(p+1);
   $20: begin len:=3; B.pause:=R16(p+1); end;
   $21,$30: len:=2+ReadByte(p+1);
   $22,$25,$27: len:=1;
   $23,$24: len:=3;
   $26: len:=3+R16(p+1)*2;
   $28,$32: len:=3+R16(p+1);
   $31: len:=3+ReadByte(p+2);
   $33: len:=2+ReadByte(p+1)*3;
   $35: len:=15+R32(p+11);
   $5A: len:=10;
  else len:=5+R32(p+1); //Unknown: a length after the ID
  end;
  if p+len>size then len:=size-p;
  if len=0 then break;
  Add;
  inc(p,len);
 end;
end;

{-------------------------------------------------------------------------------
What each block is, and the files
-------------------------------------------------------------------------------}
procedure TDiscImage.ZXDecode;
var
 i,j,k,nf  : Integer;
 d         : TDIByteArray;
 hdr       : Integer=-1; //Block of a header waiting for its data
 cur       : Integer=-1; //CPC file being read
 nseg,s    : Integer;
 ok        : Boolean;
 payload   : TDIByteArray;
 dl        : Integer;
 cpc       : Boolean;
 function Txt(const b: TDIByteArray;from,count: Integer): String;
 var y: Integer;
 begin
  Result:='';
  for y:=from to from+count-1 do
   if(y<Length(b))and(b[y]>=32)and(b[y]<127)then Result:=Result+Chr(b[y])
   else if(y<Length(b))and(b[y]<>0)then Result:=Result+'?';
  Result:=TrimRight(Result);
 end;
 function NewFile(const name: String;typ: Byte;p1,p2: Cardinal): Integer;
 begin
  Result:=nf;
  SetLength(FZXNames,nf+1);
  SetLength(FZXDatas,nf+1);
  SetLength(FZXTypes,nf+1);
  SetLength(FZXP1,nf+1);
  SetLength(FZXP2,nf+1);
  FZXNames[nf]:=name;
  FZXDatas[nf]:=nil;
  FZXTypes[nf]:=typ;
  FZXP1[nf]:=p1;
  FZXP2[nf]:=p2;
  inc(nf);
 end;
begin
 FZXNames:=nil; FZXDatas:=nil; FZXTypes:=nil; FZXP1:=nil; FZXP2:=nil;
 nf:=0;
 FTapLost:=0;
 cpc:=GetMinorFormatNumber=4;
 for i:=0 to Length(FZX)-1 do
 begin
  FZX[i].fileno:=-1;
  d:=FZX[i].data;
  case FZX[i].id of
   $10,$11,$14:
   if Length(d)=0 then FZX[i].kind:=tbZXOther
   else
   if cpc and(FZX[i].id=$11)and(d[0]in[$2C,$16])then
   begin
    //CPC: segments of 256 bytes and a CRC
    nseg:=(Length(d)-1)div 258;
    payload:=nil;
    SetLength(payload,nseg*256);
    ok:=nseg>0;
    for s:=0 to nseg-1 do
    begin
     for k:=0 to 255 do payload[s*256+k]:=d[1+s*258+k];
     if CPCCRC(d,1+s*258,256)<>d[1+s*258+256]shl 8+d[1+s*258+257] then ok:=False;
    end;
    FZX[i].good:=ok;
    if not ok then inc(FTapLost);
    if d[0]=$2C then
    begin
     FZX[i].kind:=tbCPCHeader;
     FZX[i].body:=Copy(payload,0,64);
     FZX[i].name:=Txt(payload,0,16);
     if Length(payload)>=64 then
     begin
      //The first block of a file starts it
      if(payload[23]<>0)or(cur<0)then
       cur:=NewFile(FZX[i].name,payload[18],payload[21]+payload[22]*256,
                    payload[26]+payload[27]*256);
      FZX[i].fileno:=cur;
      hdr:=i;
     end;
    end
    else
    begin
     FZX[i].kind:=tbCPCData;
     dl:=Length(payload);
     if(hdr>=0)and(Length(FZX[hdr].body)>=64)then
      dl:=FZX[hdr].body[19]+FZX[hdr].body[20]*256;
     if dl>Length(payload) then dl:=Length(payload);
     FZX[i].body:=Copy(payload,0,dl);
     if(hdr>=0)and(cur>=0)then
     begin
      FZX[i].fileno:=cur;
      FZXDatas[cur]:=Concat(FZXDatas[cur],FZX[i].body);
      if FZX[hdr].body[17]<>0 then cur:=-1; //Its last block
     end
     else inc(FTapLost);
     hdr:=-1;
    end;
   end
   else
   begin
    //Spectrum
    FZX[i].good:=ZXChecksumOK(d);
    if not FZX[i].good then inc(FTapLost);
    if(d[0]=0)and(Length(d)=19)then
    begin
     FZX[i].kind:=tbZXHeader;
     FZX[i].name:=Txt(d,2,10);
     FZX[i].body:=Copy(d,1,17);
     if hdr>=0 then inc(FTapLost); //A header with no data
     hdr:=i;
    end
    else
    begin
     FZX[i].kind:=tbZXData;
     FZX[i].body:=Copy(d,1,Length(d)-2);
     if hdr>=0 then
     begin
      j:=NewFile(FZX[hdr].name,FZX[hdr].body[0],
                 FZX[hdr].body[13]+FZX[hdr].body[14]*256,
                 FZX[hdr].body[15]+FZX[hdr].body[16]*256);
      FZX[hdr].fileno:=j;
     end
     else
     begin
      //No header: a file of its own (its flag kept as the second parameter)
      j:=NewFile('Headerless '+IntToStr(nf+1),$FF,0,d[0]);
     end;
     FZX[i].fileno:=j;
     FZXDatas[j]:=FZX[i].body;
     hdr:=-1;
    end;
   end;
   $20: FZX[i].kind:=tbPause;
  else FZX[i].kind:=tbZXOther;
  end;
  //Names for the other blocks
  if FZX[i].kind=tbZXOther then
   case FZX[i].id of
    $12: FZX[i].name:='Pure tone';
    $13: FZX[i].name:='Pulse sequence';
    $15: FZX[i].name:='Direct recording';
    $18: FZX[i].name:='CSW recording';
    $19: FZX[i].name:='Generalized data';
    $21: FZX[i].name:='Group: '+Txt(FZX[i].raw,2,FZX[i].raw[1]);
    $22: FZX[i].name:='Group end';
    $23: FZX[i].name:='Jump';
    $24: FZX[i].name:='Loop start';
    $25: FZX[i].name:='Loop end';
    $26: FZX[i].name:='Call sequence';
    $27: FZX[i].name:='Return';
    $28: FZX[i].name:='Select block';
    $2A: FZX[i].name:='Stop the tape (48K)';
    $2B: FZX[i].name:='Signal level';
    $30: FZX[i].name:='Text: '+Txt(FZX[i].raw,2,FZX[i].raw[1]);
    $31: FZX[i].name:='Message: '+Txt(FZX[i].raw,3,FZX[i].raw[2]);
    $32: FZX[i].name:='Archive info';
    $33: FZX[i].name:='Hardware type';
    $35: FZX[i].name:='Custom info';
    $5A: FZX[i].name:='Glue';
   else FZX[i].name:='Block $'+IntToHex(FZX[i].id,2);
   end;
 end;
 if hdr>=0 then if FZX[hdr].kind=tbZXHeader then inc(FTapLost);
end;

{-------------------------------------------------------------------------------
Read the tape into the directory
-------------------------------------------------------------------------------}
function TDiscImage.ZXReadTape: Boolean;
var
 i,k: Integer;
 E  : TDirEntry;
 cpc: Boolean;
begin
 ZXParse;
 ZXDecode;
 cpc:=GetMinorFormatNumber=4;
 FDisc:=nil;
 SetLength(FDisc,1);
 ResetDir(FDisc[0]);
 SetLength(FPartitions,1);
 FPartitions[0].RootName :='A';
 FPartitions[0].DirSep   :=':';
 FPartitions[0].Format   :=FFormat;
 FPartitions[0].TotalSize:=GetDataLength;
 FPartitions[0].FreeSpace:=0;
 FDisc[0].Directory:='A';
 FDisc[0].Parent   :=-1;
 FDisc[0].BeenRead :=True;
 FHasDirs:=False;
 free_space_map:=nil;
 for i:=0 to Length(FZXNames)-1 do
 begin
  ResetDirEntry(E);
  E.Filename:=FZXNames[i];
  if E.Filename='' then E.Filename:='(no name)';
  k:=1;
  while(k<100)and(ZXNameUsed(E.Filename,i))do
  begin
   inc(k);
   E.Filename:=FZXNames[i]+' #'+IntToStr(k);
  end;
  E.Parent:='A';
  E.DirRef:=-1;
  E.Length:=Length(FZXDatas[i]);
  E.LoadAddr:=FZXP1[i];
  E.ExecAddr:=FZXP2[i];
  E.Sector:=i;
  if cpc then
  begin
   E.HeaderType:=diSOFT968;
   case FZXTypes[i]AND $0E of
    0: E.Filetype:='BASIC';
    2: E.Filetype:='Binary';
   else E.Filetype:='AMSDOS';
   end;
   if(FZXTypes[i]AND 1)<>0 then E.Filetype:=E.Filetype+' (protected)';
  end
  else
  begin
   E.HeaderType:=diPLUS3DOS;
   case FZXTypes[i] of
    0  : E.Filetype:='Program';
    1  : E.Filetype:='Number array';
    2  : E.Filetype:='Character array';
    3  : E.Filetype:='Bytes';
    $FF: begin E.Filetype:='Headerless'; E.HeaderType:=diNone; end;
   else E.Filetype:='Type '+IntToStr(FZXTypes[i]);
   end;
  end;
  SetLength(FDisc[0].Entries,i+1);
  FDisc[0].Entries[i]:=E;
 end;
 Result:=True;
end;

function TDiscImage.ZXNameUsed(const name: String;upto: Integer): Boolean;
var x: Integer;
begin
 Result:=False;
 for x:=0 to upto-1 do
  if(x<Length(FDisc[0].Entries))and(FDisc[0].Entries[x].Filename=name)then Result:=True;
end;

{-------------------------------------------------------------------------------
Blocks for a file
-------------------------------------------------------------------------------}
function TDiscImage.ZXStdBlock(const d: TDIByteArray;pause: Integer): TZXBlk;
begin
 Result.id:=$10;
 Result.data:=Copy(d);
 Result.pause:=pause;
 Result.pilot:=ZXPilot; Result.sync1:=ZXSync1; Result.sync2:=ZXSync2;
 Result.bit0:=ZXBit0; Result.bit1:=ZXBit1; Result.pilotn:=0; Result.lastbits:=8;
 Result.kind:=tbZXData; Result.good:=True; Result.fileno:=-1; Result.name:='';
 Result.raw:=nil; Result.body:=nil;
 SetLength(Result.raw,5+Length(d));
 Result.raw[0]:=$10;
 Result.raw[1]:=pause AND $FF; Result.raw[2]:=(pause shr 8)AND $FF;
 Result.raw[3]:=Length(d)AND $FF; Result.raw[4]:=(Length(d)shr 8)AND $FF;
 if Length(d)>0 then Move(d[0],Result.raw[5],Length(d));
end;

function TDiscImage.ZXCPCRecord(sync: Byte;const payload: TDIByteArray;pause: Integer): TZXBlk;
var
 nseg,s,x: Integer;
 d       : TDIByteArray;
 c       : Word;
 len     : Integer;
begin
 nseg:=(Length(payload)+255)div 256;
 if nseg=0 then nseg:=1;
 d:=nil;
 SetLength(d,1+nseg*258+4);
 FillChar(d[0],Length(d),0);
 d[0]:=sync;
 for s:=0 to nseg-1 do
 begin
  for x:=0 to 255 do
   if s*256+x<Length(payload) then d[1+s*258+x]:=payload[s*256+x];
  c:=CPCCRC(d,1+s*258,256);
  d[1+s*258+256]:=c shr 8;
  d[1+s*258+257]:=c AND $FF;
 end;
 for x:=1 to 4 do d[Length(d)-x]:=$FF; //Trailer
 Result.id:=$11;
 Result.data:=d;
 Result.pause:=pause;
 Result.pilot:=CPCBit1; Result.sync1:=CPCBit0; Result.sync2:=CPCBit0;
 Result.bit0:=CPCBit0; Result.bit1:=CPCBit1; Result.pilotn:=CPCPilotN;
 Result.lastbits:=8;
 Result.kind:=tbCPCData; Result.good:=True; Result.fileno:=-1; Result.name:='';
 len:=Length(d);
 Result.raw:=nil; Result.body:=nil;
 SetLength(Result.raw,19+len);
 Result.raw[0]:=$11;
 Result.raw[1]:=CPCBit1 AND $FF;  Result.raw[2]:=CPCBit1 shr 8;
 Result.raw[3]:=CPCBit0 AND $FF;  Result.raw[4]:=CPCBit0 shr 8;
 Result.raw[5]:=CPCBit0 AND $FF;  Result.raw[6]:=CPCBit0 shr 8;
 Result.raw[7]:=CPCBit0 AND $FF;  Result.raw[8]:=CPCBit0 shr 8;
 Result.raw[9]:=CPCBit1 AND $FF;  Result.raw[10]:=CPCBit1 shr 8;
 Result.raw[11]:=CPCPilotN AND $FF; Result.raw[12]:=CPCPilotN shr 8;
 Result.raw[13]:=8;
 Result.raw[14]:=pause AND $FF; Result.raw[15]:=(pause shr 8)AND $FF;
 Result.raw[16]:=len AND $FF; Result.raw[17]:=(len shr 8)AND $FF; Result.raw[18]:=len shr 16;
 Move(d[0],Result.raw[19],len);
end;

//The blocks of a file: Spectrum (header and data) or CPC (2K records)
function TDiscImage.ZXFileBlocks(const name: String;const data: TDIByteArray;
                                 typ: Byte;p1,p2: Cardinal): TZXBlkList;
var
 h,d     : TDIByteArray;
 x,n,blk : Integer;
 c       : Byte;
 nm      : String;
 procedure Add(const B: TZXBlk);
 begin
  SetLength(Result,Length(Result)+1);
  Result[Length(Result)-1]:=B;
 end;
begin
 Result:=nil;
 if GetMinorFormatNumber=4 then
 begin
  //CPC: 2K at a time, each a header record and a data record
  nm:=Copy(UpperCase(name),1,16);
  n:=(Length(data)+2047)div 2048;
  if n=0 then n:=1;
  for blk:=0 to n-1 do
  begin
   h:=nil;
   SetLength(h,64);
   FillChar(h[0],64,0);
   for x:=1 to Length(nm) do h[x-1]:=Ord(nm[x]);
   h[16]:=blk+1;
   if blk=n-1 then h[17]:=$FF;
   h[18]:=typ;
   x:=Length(data)-blk*2048;
   if x>2048 then x:=2048;
   if x<0 then x:=0;
   h[19]:=x AND $FF; h[20]:=x shr 8;
   h[21]:=(p1+blk*2048)AND $FF; h[22]:=((p1+blk*2048)shr 8)AND $FF;
   if blk=0 then h[23]:=$FF;
   h[24]:=Length(data)AND $FF; h[25]:=(Length(data)shr 8)AND $FF;
   h[26]:=p2 AND $FF; h[27]:=(p2 shr 8)AND $FF;
   Add(ZXCPCRecord($2C,h,15));
   Result[Length(Result)-1].kind:=tbCPCHeader;
   if blk=n-1 then Add(ZXCPCRecord($16,Copy(data,blk*2048,x),2000))
              else Add(ZXCPCRecord($16,Copy(data,blk*2048,x),15));
  end;
  exit;
 end;
 //Spectrum: a header, unless it had none
 if typ<>$FF then
 begin
  h:=nil;
  SetLength(h,19);
  h[0]:=0;
  h[1]:=typ;
  nm:=Copy(name+'          ',1,10);
  for x:=1 to 10 do h[1+x]:=Ord(nm[x]);
  h[12]:=Length(data)AND $FF; h[13]:=(Length(data)shr 8)AND $FF;
  h[14]:=p1 AND $FF; h[15]:=(p1 shr 8)AND $FF;
  h[16]:=p2 AND $FF; h[17]:=(p2 shr 8)AND $FF;
  c:=0;
  for x:=0 to 17 do c:=c XOR h[x];
  h[18]:=c;
  Add(ZXStdBlock(h,1000));
  Result[0].kind:=tbZXHeader;
  c:=$FF;
 end
 else c:=p2 AND $FF; //Headerless: its own flag
 d:=nil;
 SetLength(d,Length(data)+2);
 d[0]:=c;
 if Length(data)>0 then Move(data[0],d[1],Length(data));
 c:=0;
 for x:=0 to Length(d)-2 do c:=c XOR d[x];
 d[Length(d)-1]:=c;
 Add(ZXStdBlock(d,2000));
end;

{-------------------------------------------------------------------------------
Make the file again from the blocks, then read it
-------------------------------------------------------------------------------}
procedure TDiscImage.ZXRebuild(const blocks: TZXBlkList);
var
 buf : TDIByteArray=nil;
 n,i : Integer;
 len : Integer;
 sig : String;
begin
 n:=0;
 if GetMinorFormatNumber=2 then
 begin
  //A .tap holds only the data of standard blocks
  for i:=0 to Length(blocks)-1 do
   if blocks[i].id in[$10,$11,$14] then inc(n,2+Length(blocks[i].data));
  SetLength(buf,n);
  n:=0;
  for i:=0 to Length(blocks)-1 do
   if blocks[i].id in[$10,$11,$14] then
   begin
    len:=Length(blocks[i].data);
    buf[n]:=len AND $FF;
    buf[n+1]:=(len shr 8)AND $FF;
    if len>0 then Move(blocks[i].data[0],buf[n+2],len);
    inc(n,2+len);
   end;
 end
 else
 begin
  n:=10;
  for i:=0 to Length(blocks)-1 do inc(n,Length(blocks[i].raw));
  SetLength(buf,n);
  sig:=ZXSig;
  for i:=1 to 7 do buf[i-1]:=Ord(sig[i]);
  buf[7]:=$1A;
  if GetDataLength>=10 then begin buf[8]:=ReadByte(8); buf[9]:=ReadByte(9); end
  else begin buf[8]:=1; buf[9]:=20; end;
  if buf[8]=0 then begin buf[8]:=1; buf[9]:=20; end;
  n:=10;
  for i:=0 to Length(blocks)-1 do
   if Length(blocks[i].raw)>0 then
   begin
    Move(blocks[i].raw[0],buf[n],Length(blocks[i].raw));
    inc(n,Length(blocks[i].raw));
   end;
 end;
 SetDataLength(n);
 for i:=0 to n-1 do WriteByte(buf[i],i);
 ZXReadTape;
end;

{-------------------------------------------------------------------------------
The tape with these files: unchanged ones keep their blocks; changed or new
ones are recorded again; other blocks stay where they are
-------------------------------------------------------------------------------}
procedure TDiscImage.ZXStore(const names: array of String;const datas: TDIByteArrayList;
                             const types: TDIByteArray;const p1s,p2s: array of Cardinal);
var
 nold,nnew,i,j,f,last,ob,nb: Integer;
 map    : array of Integer=nil;
 matched: array of Boolean=nil;
 out    : TZXBlkList=nil;
 gen    : TZXBlkList;
 function Same(o,n: Integer): Boolean;
 begin
  Result:=(FZXNames[o]=names[n])and(FZXTypes[o]=types[n])and(FZXP1[o]=p1s[n])
       and(FZXP2[o]=p2s[n])and(Length(FZXDatas[o])=Length(datas[n]))
       and((Length(datas[n])=0)or(CompareByte(FZXDatas[o][0],datas[n][0],Length(datas[n]))=0));
 end;
 procedure Keep(b: Integer);
 begin
  if(FZX[b].fileno>=0)and(not matched[FZX[b].fileno])then exit;
  SetLength(out,Length(out)+1);
  out[Length(out)-1]:=FZX[b];
 end;
 function FirstB(o: Integer): Integer;
 var y: Integer;
 begin
  Result:=-1;
  for y:=Length(FZX)-1 downto 0 do if FZX[y].fileno=o then Result:=y;
 end;
 function LastB(o: Integer): Integer;
 var y: Integer;
 begin
  Result:=-1;
  for y:=0 to Length(FZX)-1 do if FZX[y].fileno=o then Result:=y;
 end;
begin
 nold:=Length(FZXNames);
 nnew:=Length(names);
 nb:=Length(FZX);
 SetLength(map,nnew);
 SetLength(matched,nold);
 for i:=0 to nold-1 do matched[i]:=False;
 last:=-1;
 for i:=0 to nnew-1 do
 begin
  map[i]:=-1;
  for j:=last+1 to nold-1 do
   if(not matched[j])and Same(j,i) then
   begin
    map[i]:=j; matched[j]:=True; last:=j; break;
   end;
 end;
 ob:=0;
 for i:=0 to nnew-1 do
  if map[i]>=0 then
  begin
   f:=LastB(map[i]);
   while ob<=f do begin Keep(ob); inc(ob); end;
  end
  else
  begin
   //A changed file goes where the one it replaces was
   f:=-1;
   for j:=0 to nold-1 do
    if(not matched[j])and(FirstB(j)>=ob)then
     if(f<0)or(FirstB(j)<FirstB(f))then f:=j;
   if f>=0 then
    for j:=0 to nold-1 do
     if matched[j] and(FirstB(j)>=ob)and(FirstB(j)<FirstB(f))then f:=-1;
   if f>=0 then
   begin
    while ob<FirstB(f) do begin Keep(ob); inc(ob); end;
    while(ob<nb)and(ob<=LastB(f))do inc(ob);
   end
   else
    while(ob<nb)and(FZX[ob].fileno<0)and(FZX[ob].kind in[tbPause,tbZXOther])
    and not(FZX[ob].id in[$10,$11,$14])do begin Keep(ob); inc(ob); end;
   gen:=ZXFileBlocks(names[i],datas[i],types[i],p1s[i],p2s[i]);
   for j:=0 to Length(gen)-1 do
   begin
    SetLength(out,Length(out)+1);
    out[Length(out)-1]:=gen[j];
   end;
  end;
 while ob<nb do begin Keep(ob); inc(ob); end;
 ZXRebuild(out);
end;

{-------------------------------------------------------------------------------
Files: write, rename, delete, extract
-------------------------------------------------------------------------------}
procedure TDiscImage.ZXLists(var names: TStringArray;var datas: TDIByteArrayList;
                             var types: TDIByteArray;var p1s,p2s: TTapCardinals);
var i: Integer;
begin
 SetLength(names,Length(FZXNames));
 SetLength(datas,Length(FZXNames));
 SetLength(types,Length(FZXNames));
 SetLength(p1s,Length(FZXNames));
 SetLength(p2s,Length(FZXNames));
 for i:=0 to Length(FZXNames)-1 do
 begin
  names[i]:=FZXNames[i];
  datas[i]:=Copy(FZXDatas[i]);
  types[i]:=FZXTypes[i];
  p1s[i]:=FZXP1[i];
  p2s[i]:=FZXP2[i];
 end;
end;

function TDiscImage.ZXEntry(filename: String): Integer;
var dir,entry: Cardinal;
begin
 Result:=-1;
 if FileExists(filename,dir,entry) then Result:=FDisc[dir].Entries[entry].Sector;
end;

function TDiscImage.ZXWriteFile(file_details: TDirEntry;var buffer: TDIByteArray): Integer;
var
 names : TStringArray;
 datas : TDIByteArrayList;
 types : TDIByteArray;
 p1s,p2s: TTapCardinals;
 n,i   : Integer;
 nm    : String;
 typ   : Byte;
 p1,p2 : Cardinal;
 cpc   : Boolean;
begin
 Result:=-1;
 cpc:=GetMinorFormatNumber=4;
 ZXLists(names,datas,types,p1s,p2s);
 nm:=file_details.Filename;
 if Pos(':',nm)>0 then nm:=Copy(nm,LastDelimiter(':',nm)+1,Length(nm));
 //Its details, from where it came from (a disc or another tape), if any
 p1:=file_details.LoadAddr;
 p2:=file_details.ExecAddr;
 if cpc then
 begin
  nm:=Copy(nm,1,16);
  if file_details.Filetype='BASIC' then typ:=0 else typ:=2;
  if(file_details.HeaderType<>diSOFT968)and(p1=0)then p1:=$4000;
 end
 else
 begin
  nm:=Copy(nm,1,10);
  typ:=3;
  if file_details.Filetype='Program'         then typ:=0;
  if file_details.Filetype='Number array'    then typ:=1;
  if file_details.Filetype='Character array' then typ:=2;
  if file_details.Filetype='Headerless'      then typ:=$FF;
  if file_details.HeaderType<>diPLUS3DOS then
  begin
   if p1=0 then p1:=32768;
   p2:=32768;
  end;
  if typ=$FF then p2:=$FF;
 end;
 //Replacing one of the same name
 n:=Length(names);
 for i:=0 to Length(names)-1 do
  if(i<Length(FDisc[0].Entries))and(FDisc[0].Entries[i].Filename=nm)then n:=i;
 if n=Length(names) then
 begin
  SetLength(names,n+1); SetLength(datas,n+1); SetLength(types,n+1);
  SetLength(p1s,n+1); SetLength(p2s,n+1);
 end;
 names[n]:=nm;
 datas[n]:=Copy(buffer);
 types[n]:=typ;
 p1s[n]:=p1;
 p2s[n]:=p2;
 ZXStore(names,datas,types,p1s,p2s);
 Result:=n;
end;

function TDiscImage.ZXRenameFile(oldfilename: String;var newfilename: String): Integer;
var
 names : TStringArray;
 datas : TDIByteArrayList;
 types : TDIByteArray;
 p1s,p2s: TTapCardinals;
 i     : Integer;
begin
 Result:=-1;
 i:=ZXEntry(oldfilename);
 if i<0 then exit;
 ZXLists(names,datas,types,p1s,p2s);
 if GetMinorFormatNumber=4 then newfilename:=Copy(newfilename,1,16)
                           else newfilename:=Copy(newfilename,1,10);
 names[i]:=newfilename;
 //A headerless block has no name to change: it gets a header
 if types[i]=$FF then begin types[i]:=3; p1s[i]:=32768; p2s[i]:=32768; end;
 ZXStore(names,datas,types,p1s,p2s);
 Result:=i;
end;

function TDiscImage.ZXDeleteFile(filename: String): Boolean;
var
 names : TStringArray;
 datas : TDIByteArrayList;
 types : TDIByteArray;
 p1s,p2s: TTapCardinals;
 i,j   : Integer;
begin
 Result:=False;
 i:=ZXEntry(filename);
 if i<0 then exit;
 ZXLists(names,datas,types,p1s,p2s);
 for j:=i to Length(names)-2 do
 begin
  names[j]:=names[j+1]; datas[j]:=datas[j+1]; types[j]:=types[j+1];
  p1s[j]:=p1s[j+1]; p2s[j]:=p2s[j+1];
 end;
 SetLength(names,Length(names)-1); SetLength(datas,Length(datas)-1);
 SetLength(types,Length(types)-1); SetLength(p1s,Length(p1s)-1); SetLength(p2s,Length(p2s)-1);
 ZXStore(names,datas,types,p1s,p2s);
 Result:=True;
end;

function TDiscImage.ZXExtractFile(filename: String;var buffer: TDIByteArray): Boolean;
var i: Integer;
begin
 Result:=False;
 i:=ZXEntry(filename);
 if(i<0)or(i>=Length(FZXDatas))then exit;
 buffer:=Copy(FZXDatas[i]);
 Result:=True;
end;

{-------------------------------------------------------------------------------
A new, empty, tape: 0 Spectrum .tap, 1 TZX, 2 CPC CDT
-------------------------------------------------------------------------------}
function TDiscImage.ZXNewTape(kind: Byte): Boolean;
var
 sig: String;
 x  : Integer;
begin
 Result:=False;
 if kind>2 then exit;
 FFormat:=diSinclair<<4+2+kind;
 if kind=0 then SetDataLength(0)
 else
 begin
  SetDataLength(10);
  sig:=ZXSig;
  for x:=1 to 7 do WriteByte(Ord(sig[x]),x-1);
  WriteByte($1A,7);
  WriteByte(1,8);
  WriteByte(20,9);
 end;
 FZX:=nil;
 Result:=ZXReadTape;
end;

{-------------------------------------------------------------------------------
The pulses of a block (T-states, at 3.5 MHz), for the graph
-------------------------------------------------------------------------------}
function TDiscImage.ZXPulses(i: Integer): TTapCardinals;
var
 n,x,k,bits: Integer;
 Blk       : TZXBlk;
 procedure P(c: Cardinal);
 begin
  if n>=Length(Result) then SetLength(Result,n*2+4096);
  Result[n]:=c;
  inc(n);
 end;
begin
 Result:=nil;
 n:=0;
 if(i<0)or(i>=Length(FZX))then exit;
 Blk:=FZX[i];
 case Blk.id of
  $10,$11,$14:
  begin
   if Blk.id<>$14 then
   begin
    if Blk.id=$10 then
    begin
     if(Length(Blk.data)>0)and(Blk.data[0]<128)then x:=8063 else x:=3223;
    end
    else x:=Blk.pilotn;
    for k:=1 to x do P(Blk.pilot);
    P(Blk.sync1);
    P(Blk.sync2);
   end;
   for x:=0 to Length(Blk.data)-1 do
   begin
    bits:=8;
    if(x=Length(Blk.data)-1)and(Blk.lastbits in[1..7])then bits:=Blk.lastbits;
    for k:=7 downto 8-bits do
     if((Blk.data[x]shr k)AND 1)=1 then begin P(Blk.bit1); P(Blk.bit1); end
     else begin P(Blk.bit0); P(Blk.bit0); end;
   end;
   if Blk.pause>0 then P(Blk.pause*3500);
  end;
  $12: for x:=1 to Blk.raw[3]+Blk.raw[4]*256 do P(Blk.raw[1]+Blk.raw[2]*256);
  $13: for x:=0 to Blk.raw[1]-1 do P(Blk.raw[2+x*2]+Blk.raw[3+x*2]*256);
  $20: if Blk.pause>0 then P(Blk.pause*3500);
 end;
 SetLength(Result,n);
end;

{-------------------------------------------------------------------------------
The tape window: blocks of a Spectrum/CPC tape
-------------------------------------------------------------------------------}
function TDiscImage.ZXBlockAsTap(i: Integer): TDIByteArray;
var
 sig: String;
 x  : Integer;
begin
 Result:=nil;
 if(i<0)or(i>=Length(FZX))then exit;
 if GetMinorFormatNumber=2 then
 begin
  SetLength(Result,2+Length(FZX[i].raw)-5);
  Result[0]:=FZX[i].raw[3];
  Result[1]:=FZX[i].raw[4];
  if Length(FZX[i].raw)>5 then Move(FZX[i].raw[5],Result[2],Length(FZX[i].raw)-5);
  exit;
 end;
 SetLength(Result,10+Length(FZX[i].raw));
 sig:=ZXSig;
 for x:=1 to 7 do Result[x-1]:=Ord(sig[x]);
 Result[7]:=$1A; Result[8]:=1; Result[9]:=20;
 Move(FZX[i].raw[0],Result[10],Length(FZX[i].raw));
end;

function TDiscImage.ZXDeleteBlock(i: Integer): Boolean;
var L: TZXBlkList; j: Integer;
begin
 Result:=False;
 if(i<0)or(i>=Length(FZX))then exit;
 L:=Copy(FZX);
 for j:=i to Length(L)-2 do L[j]:=L[j+1];
 SetLength(L,Length(L)-1);
 ZXRebuild(L);
 Result:=True;
end;

function TDiscImage.ZXMoveBlock(i,dir: Integer): Boolean;
var L: TZXBlkList; T: TZXBlk;
begin
 Result:=False;
 if(i<0)or(i>=Length(FZX))or(i+dir<0)or(i+dir>=Length(FZX))then exit;
 L:=Copy(FZX);
 T:=L[i]; L[i]:=L[i+dir]; L[i+dir]:=T;
 ZXRebuild(L);
 Result:=True;
end;

//Put a block of data before block i: header or data
function TDiscImage.ZXInsertData(i: Integer;const data: TDIByteArray;header: Boolean): Boolean;
var
 L: TZXBlkList;
 B: TZXBlk;
 d: TDIByteArray;
 x: Integer;
 c: Byte;
begin
 Result:=False;
 if(i<0)or(i>Length(FZX))or(Length(data)=0)then exit;
 if GetMinorFormatNumber=4 then
 begin
  if header then B:=ZXCPCRecord($2C,Copy(data,0,64),15)
            else B:=ZXCPCRecord($16,Copy(data,0,2048),2000);
 end
 else
 begin
  //Spectrum: the flag, the data, the checksum
  d:=nil;
  if header then
  begin
   SetLength(d,19);
   FillChar(d[0],19,$20);
   d[0]:=0;
   for x:=0 to 16 do if x<Length(data) then d[1+x]:=data[x];
  end
  else
  begin
   SetLength(d,Length(data)+2);
   d[0]:=$FF;
   Move(data[0],d[1],Length(data));
  end;
  c:=0;
  for x:=0 to Length(d)-2 do c:=c XOR d[x];
  d[Length(d)-1]:=c;
  B:=ZXStdBlock(d,1000);
 end;
 L:=Copy(FZX);
 SetLength(L,Length(L)+1);
 for x:=Length(L)-1 downto i+1 do L[x]:=L[x-1];
 L[i]:=B;
 ZXRebuild(L);
 Result:=True;
end;

//Put the blocks of another tape (TAP, TZX or CDT) before block i
function TDiscImage.ZXInsertTape(i: Integer;const tape: TDIByteArray): Boolean;
var
 T: TDiscImage;
 L: TZXBlkList;
 x,n: Integer;
begin
 Result:=False;
 if(i<0)or(i>Length(FZX))then exit;
 T:=TDiscImage.Create;
 try
  T.SetDataLength(Length(tape));
  for x:=0 to Length(tape)-1 do T.WriteByte(tape[x],x);
  if not T.ID_ZXTape then exit;
  T.ZXParse;
  n:=Length(T.FZX);
  if n=0 then exit;
  L:=Copy(FZX);
  SetLength(L,Length(L)+n);
  for x:=Length(L)-1 downto i+n do L[x]:=L[x-n];
  for x:=0 to n-1 do L[i+x]:=T.FZX[x];
 finally
  T.Free;
 end;
 ZXRebuild(L);
 Result:=True;
end;

{-------------------------------------------------------------------------------
Compact: take out headers with no data, other blocks (if asked), and make the
pauses no longer than maxpause seconds (and pause blocks one after the other,
one)
-------------------------------------------------------------------------------}
function TDiscImage.ZXCompact(orphans,unknown: Boolean;maxpause: Double): Integer;
var
 L   : TZXBlkList=nil;
 i,ms: Integer;
 B   : TZXBlk;
 maxm: Integer;
begin
 Result:=0;
 maxm:=Round(maxpause*1000);
 for i:=0 to Length(FZX)-1 do
 begin
  B:=FZX[i];
  if orphans and(B.kind=tbZXHeader)and(B.fileno<0)then begin inc(Result); continue; end;
  if orphans and(B.kind in[tbCPCHeader,tbCPCData])and(B.fileno<0)then begin inc(Result); continue; end;
  if unknown and(B.kind=tbZXOther)then begin inc(Result); continue; end;
  //Pause blocks together: one
  if(B.kind=tbPause)and(Length(L)>0)and(L[Length(L)-1].kind=tbPause)then
  begin
   ms:=L[Length(L)-1].pause+B.pause;
   if(maxm>0)and(ms>maxm)then ms:=maxm;
   L[Length(L)-1].pause:=ms;
   L[Length(L)-1].raw[1]:=ms AND $FF;
   L[Length(L)-1].raw[2]:=(ms shr 8)AND $FF;
   inc(Result);
   continue;
  end;
  if maxm>0 then
  begin
   //The pause after a data block, or a pause block
   if(B.id in[$10,$20])and(B.pause>maxm)then
   begin
    B.pause:=maxm;
    B.raw:=Copy(B.raw);
    B.raw[1]:=maxm AND $FF;
    B.raw[2]:=(maxm shr 8)AND $FF;
    inc(Result);
   end;
   if(B.id in[$11,$14])and(B.pause>maxm)then
   begin
    B.pause:=maxm;
    B.raw:=Copy(B.raw);
    if B.id=$11 then begin B.raw[14]:=maxm AND $FF; B.raw[15]:=(maxm shr 8)AND $FF; end
    else begin B.raw[6]:=maxm AND $FF; B.raw[7]:=(maxm shr 8)AND $FF; end;
    inc(Result);
   end;
  end;
  SetLength(L,Length(L)+1);
  L[Length(L)-1]:=B;
 end;
 if Result>0 then ZXRebuild(L);
end;

{-------------------------------------------------------------------------------
Save the files as another Sinclair/Amstrad image. target: 0 CPC Data DSK,
1 CPC System DSK, 2 +3 DSK, 3 PCW 720K DSK, 4 Spectrum TAP, 5 TZX, 6 CPC CDT
-------------------------------------------------------------------------------}
function TDiscImage.SaveSinclairAs(filename: String;target: Byte;var skipped: Integer): Boolean;
var
 T   : TDiscImage;
 e   : Integer;
 buf : TDIByteArray;
 E1  : TDirEntry;
 F   : TFileStream;
 x   : Integer;
 ok  : Boolean;
begin
 Result:=False;
 skipped:=0;
 if(GetMajorFormatNumber<>diSinclair)or(target>6)then exit;
 T:=TDiscImage.Create;
 try
  if target<4 then ok:=T.FormatSpectrum(target) else ok:=T.FormatSpectrum(5+target-4);
  if not ok then exit;
  for e:=0 to Length(FDisc[0].Entries)-1 do
  begin
   E1:=FDisc[0].Entries[e];
   if ExtractFile('A:'+E1.Filename,buf,e) then
   begin
    //Across machines (Spectrum <-> CPC) the details do not carry over
    if(target in[0,1,6])and(E1.HeaderType=diPLUS3DOS)then E1.HeaderType:=diNone;
    if(target in[2,4,5])and(E1.HeaderType=diSOFT968)then E1.HeaderType:=diNone;
    if E1.HeaderType=diNone then E1.Filetype:='';
    //A block with no header has no name: on a disc it gets one
    if(target<4)and ZXIsTape and(E1.Filename.StartsWith('Headerless '))then
     E1.Filename:='BLOCK'+Copy(E1.Filename,12,3)+'.BIN';
    if target>=4 then
    begin
     //A tape takes the name only
     E1.Filename:=Copy(E1.Filename,1,Pos('[',E1.Filename+'[')-1);
    end;
    if T.WriteFile(E1,buf)<0 then inc(skipped);
   end
   else inc(skipped);
  end;
  F:=TFileStream.Create(filename,fmCreate OR fmShareDenyNone);
  try
   buf:=nil;
   SetLength(buf,T.GetDataLength);
   for x:=0 to Length(buf)-1 do buf[x]:=T.ReadByte(x);
   if Length(buf)>0 then F.Write(buf[0],Length(buf));
   Result:=True;
  finally
   F.Free;
  end;
 finally
  T.Free;
 end;
end;

{-------------------------------------------------------------------------------
What a Spectrum/Amstrad image is, as SaveSinclairAs numbers it (0..6)
-------------------------------------------------------------------------------}
function TDiscImage.SinclairKind: Integer;
begin
 Result:=-1;
 if GetMajorFormatNumber<>diSinclair then exit;
 if ZXIsTape then Result:=4+GetMinorFormatNumber-2
 else Result:=FCPM.kind;
end;
